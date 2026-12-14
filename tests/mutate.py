#!/usr/bin/env python3
"""Mutation tests for the scripts: does a test notice when a script is wrong?

    mutate.py TESTS OUT NAME=FILE...

The coverage report (coverage.py) says which lines the tests run. This
says whether they'd notice a line doing something else. One small change
at a time is made to a copy of a script (a mutant): `==` becomes `!=`,
`&&` becomes `||`, a condition is negated, a command is left out. The
tests that run the changed line are then run against it. If one fails,
the mutant is "killed": the tests check what that line does. If they all
pass, it "survived": either the change makes no difference to what the
script does, or no test looks at what that line is for.

TESTS is the folder of .bats files, and each FILE one of the scripts,
called NAME: the one $FRESH_INSTALL or $TOOL_... names, which the tests
are pointed at a mutant of through that same variable.

Set from the environment, since tests/scripts.nix runs this in a build:

    MUTATION_SAMPLE  how many mutants to try, picked at random (all of them)
    MUTATION_SEED    what the picking is seeded with (1): the same seed
                     picks the same mutants, as long as the scripts are the same
    MUTATION_ONLY    a pattern of the mutants to try, matched against
                     "NAME:LINE:OPERATOR" ("deploy:", ":delete$", "fresh-install.sh:1[0-9][0-9]:")
    MUTATION_JOBS    how many to try at once (2)

In OUT: summary.md (the score, and every survivor with its change),
summary.json (the same, and every mutant tried).

Only code is changed, not what's inside quotes (messages, awk and sed
programs) or here-documents: a typo in a message isn't what this is for.
"""

import json
import os
import random
import re
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from coverage import HEREDOC, PREFIX, STRUCTURE, functions, runnable_lines  # noqa: E402

# How long one .bats file may take against one mutant. A mutant can loop
# for good (a `break` that became `continue`): that's a test noticing too.
TIMEOUT = 90


def mask(line, quote):
    """The line with everything inside quotes, and any comment, turned into
    spaces: what's left is code, at the same columns. `quote` is the quote
    left open by the lines before; returns (the quote open at the end, the
    masked line)."""
    out = []
    i = 0
    while i < len(line):
        char = line[i]
        if quote == "'":
            if char == "'":
                quote = ""
            out.append(" ")
        elif quote == '"':
            if char == "\\":
                out.append("  "[: len(line[i : i + 2])])
                i += 2
                continue
            if char == '"':
                quote = ""
            out.append(" ")
        elif char == "\\":
            out.append(line[i : i + 2])
            i += 2
            continue
        elif char == "#" and (i == 0 or line[i - 1] in " \t;(") and line[i - 1 : i] != "$":
            out.append(" " * (len(line) - i))
            break
        elif char == "'" and line[i - 1 : i] == "$":
            # $'...': to the next quote that isn't escaped.
            out.append(" ")
            i += 1
            while i < len(line) and line[i] != "'":
                step = 2 if line[i] == "\\" else 1
                out.append(" " * len(line[i : i + step]))
                i += step
            out.append(" ")
        elif char in "'\"":
            quote = char
            out.append(" ")
        else:
            out.append(char)
        i += 1
    return quote, "".join(out)


def masked_lines(lines):
    """[(masked line, whether it's code at all)]: nothing of a line inside a
    here-document or a string carried over from the line before is."""
    result = []
    quote = ""
    heredoc = None
    for line in lines:
        if heredoc:
            word, tabs = heredoc
            if (line.lstrip("\t") if tabs else line) == word:
                heredoc = None
            result.append((" " * len(line), False))
            continue
        inside = bool(quote)
        quote, code = mask(line, quote)
        if not quote and "<<" in code:
            match = HEREDOC.search(line)
            if match and "<<<" not in line[max(0, match.start() - 1) : match.start() + 3]:
                heredoc = (next(g for g in match.groups()[1:] if g), bool(match.group(1)))
        result.append((code, not inside))
    return result


# (operator, pattern on the masked line, what the match becomes). The
# pattern's group 1 is what gets replaced.
SWAPS = [
    ("equal", r" (==) ", "!="),
    ("equal", r" (!=) ", "=="),
    ("equal", r"\[ [^]]* (=) [^]]*\]", "!="),
    ("empty", r"[\[!&|] (-z) ", "-n"),
    ("empty", r"[\[!&|] (-n) ", "-z"),
    ("and-or", r" (&&) ", "||"),
    # Not `|| true` and `|| :`, which only say a failure doesn't matter:
    # with && they'd say the same of a success.
    ("and-or", r" (\|\|) (?!(true|:)\b)", "&&"),
    ("return", r"\breturn (0)\b", "1"),
    ("return", r"\breturn (1)\b", "0"),
    ("loop", r"(?:^|[ ;])(continue)(?:$|[ ;])", "break"),
    ("loop", r"(?:^|[ ;])(break)(?:$|[ ;])", "continue"),
]
# Inside (( ... )) only: outside, < and > are redirections.
ARITHMETIC = [
    ("compare", r" (<) ", ">="),
    ("compare", r" (>) ", "<="),
    ("compare", r" (>=) ", "<"),
    ("compare", r" (<=) ", ">"),
    ("boundary", r" (<) ", "<="),
    ("boundary", r" (>) ", ">="),
    ("boundary", r" (>=) ", ">"),
    ("boundary", r" (<=) ", "<"),
]
# Lines that are a command of their own and can be left out without
# taking the script's structure with them.
KEEP = re.compile(
    r"^\s*(if|elif|else|then|fi|for|while|until|do|done|case|esac|select|function|local|declare|\{|\}|\(|\))\b"
    r"|;;|\{\s*$|\bthen\s*$|\bdo\s*$|\)\s*$|^\s*[\w:.-]+\s*\(\)|\\$|(\|\||&&|\|)\s*$"
)


def mutants_of(name, lines):
    """Every mutant of one script: (name, line number, operator, the line
    as it becomes)."""
    found = []
    masked = masked_lines(lines)
    runnable, spans = runnable_lines(lines)
    in_span = {number for first, last in spans for number in range(first, last + 1)}
    for number, (line, (code, is_code)) in enumerate(zip(lines, masked), 1):
        if not is_code or not code.strip() or number == 1:
            continue

        def swap(operator, pattern, replacement, text):
            for match in re.finditer(pattern, text):
                start, end = match.span(1)
                found.append((name, number, operator, line[:start] + replacement + line[end:]))

        for operator, pattern, replacement in SWAPS:
            swap(operator, pattern, replacement, code)
        # Arithmetic: the parts of the line between (( and )).
        arithmetic = list(code)
        inside = False
        for i in range(len(code)):
            if code.startswith("((", i):
                inside = True
            elif code.startswith("))", i):
                inside = False
            if not inside:
                arithmetic[i] = "\0"
        for operator, pattern, replacement in ARITHMETIC:
            swap(operator, pattern, replacement, "".join(arithmetic))
        # A test negated: [[ x ]] becomes [[ ! x ]], and the other way.
        for match in re.finditer(r"\[\[ (! )?", code):
            start, end = match.span()
            found.append((name, number, "negate", line[:start] + ("[[ " if match.group(1) else "[[ ! ") + line[end:]))
        # The command left out.
        if number in runnable and number not in in_span and not STRUCTURE.match(code.strip()) and not KEEP.search(code):
            indent = line[: len(line) - len(line.lstrip())]
            found.append((name, number, "delete", indent + ":"))
    return found


def ere(text):
    """text as a literal in the kind of pattern `bats -f` takes."""
    return re.sub(r"([.\[\]{}()*+?^$|\\])", r"\\\1", text)


def main():
    tests, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2])
    scripts = dict(arg.split("=", 1) for arg in sys.argv[3:])
    variables = {name: variable for name, variable in (pair.split("@") for pair in os.environ["MUTATION_VARIABLES"].split())}
    jobs = int(os.environ.get("MUTATION_JOBS") or 2)
    seed = int(os.environ.get("MUTATION_SEED") or 1)
    sample = int(os.environ.get("MUTATION_SAMPLE") or 0)
    only = os.environ.get("MUTATION_ONLY") or ""

    work = Path(os.environ.get("TMPDIR", "/tmp")) / "mutation"
    shutil.rmtree(work, ignore_errors=True)
    src = work / "src"
    src.mkdir(parents=True)
    base_env = {key: value for key, value in os.environ.items() if not key.startswith(("COVERAGE_", "MUTATION_"))}

    # --- Which tests run which lines: the whole suite once, traced, each
    # test into a file of its own (helpers.bash, common_setup). ---
    for name, path in scripts.items():
        shutil.copy(path, src / name)
        os.chmod(src / name, 0o755)
    trace_env = work / "trace.sh"
    trace_env.write_text('exec {BASH_XTRACEFD}>>"$COVERAGE_TRACE"\nPS4=\'+cov@${BASH_SOURCE-}@${LINENO}@ \'\nset -x\n')
    traces = work / "traces"
    env = dict(
        base_env,
        COVERAGE_SRC=str(src),
        COVERAGE_ENV=str(trace_env),
        COVERAGE_TRACE=str(work / "trace"),
        COVERAGE_TRACES=str(traces),
        FRESH_INSTALL_SOURCE=scripts["fresh-install.sh"],
        FRESH_INSTALL=str(src / "fresh-install.sh"),
    )
    print("Running every test once, to see which ones run which lines...", flush=True)
    started = time.time()
    baseline = subprocess.run(["bats", str(tests)], env=env, capture_output=True, text=True)
    if baseline.returncode:
        print(baseline.stdout[-4000:])
        sys.exit("The tests fail before anything is changed: nothing to measure.")
    print(f"  {time.time() - started:.0f}s", flush=True)

    by_path = {str(src / name): name for name in scripts}
    covering = {}  # (script, line) -> {(bats file, test name)}
    for trace in traces.glob("*/*.trace"):
        test = (trace.parent.name, trace.with_suffix(".name").read_text().rstrip("\n"))
        with trace.open(errors="replace") as file:
            for line in file:
                for path, number in PREFIX.findall(line):
                    if path in by_path:
                        covering.setdefault((by_path[path], int(number)), set()).add(test)

    # --- The mutants. ---
    sources = {name: Path(path).read_text(errors="replace").splitlines() for name, path in scripts.items()}
    candidates = []
    for name, lines in sources.items():
        candidates += mutants_of(name, lines)
    # (Not the ones that change nothing: `:` left out is still `:`.)
    candidates = sorted({m for m in candidates if m[3].strip() != sources[m[0]][m[1] - 1].strip()})
    total = len(candidates)
    if only:
        candidates = [mutant for mutant in candidates if re.search(only, f"{mutant[0]}:{mutant[1]}:{mutant[2]}")]
    if sample and sample < len(candidates):
        candidates = sorted(random.Random(seed).sample(candidates, sample))
    print(f"{total} mutants in all; trying {len(candidates)}, {jobs} at a time.", flush=True)

    def tests_for(name, number):
        """The tests that run the line; for one the trace never names (a
        line inside a $( ) over several lines), the ones that run the
        nearest line before it."""
        while number > 0:
            if (name, number) in covering:
                return covering[(name, number)]
            number -= 1
        return set()

    def attempt(index):
        name, number, operator, changed = candidates[index]
        folder = work / "mutants" / str(index)
        folder.mkdir(parents=True)
        lines = list(sources[name])
        original = lines[number - 1]
        lines[number - 1] = changed
        mutant = folder / name
        mutant.write_text("\n".join(lines) + "\n")
        os.chmod(mutant, 0o755)
        result = {"script": name, "line": number, "operator": operator, "from": original.strip(), "to": changed.strip()}
        # One that isn't a script anymore isn't a mutant.
        if subprocess.run(["bash", "-n", str(mutant)], capture_output=True).returncode:
            shutil.rmtree(folder)
            return dict(result, outcome="invalid")
        selected = tests_for(name, number)
        if not selected:
            shutil.rmtree(folder)
            return dict(result, outcome="no test", tests=0)
        env = dict(base_env, TMPDIR=str(folder))
        env[variables[name]] = str(mutant)
        outcome = "survived"
        by_file = {}
        for file, test in selected:
            by_file.setdefault(file, []).append(test)
        # The files with the fewest tests to run first: quicker to a failure.
        for file in sorted(by_file, key=lambda file: len(by_file[file])):
            pattern = "^(" + "|".join(ere(test) for test in sorted(by_file[file])) + ")$"
            try:
                run = subprocess.run(
                    ["bats", "--abort", "-f", pattern, str(tests / file)], env=env, capture_output=True, timeout=TIMEOUT
                )
            except subprocess.TimeoutExpired:
                outcome = "killed"
                result["by"] = f"{file} (it never finished)"
                break
            if run.returncode:
                outcome = "killed"
                failed = re.search(rb"^not ok \d+ (.*)$", run.stdout, re.MULTILINE)
                result["by"] = f"{file}: {failed.group(1).decode(errors='replace')}" if failed else file
                break
        shutil.rmtree(folder, ignore_errors=True)
        return dict(result, outcome=outcome, tests=len(selected))

    results = []
    started = time.time()
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        for done, result in enumerate(pool.map(attempt, range(len(candidates))), 1):
            results.append(result)
            if done % 25 == 0 or done == len(candidates):
                killed = sum(1 for r in results if r["outcome"] == "killed")
                survived = sum(1 for r in results if r["outcome"] == "survived")
                print(f"  {done}/{len(candidates)}: {killed} killed, {survived} survived ({time.time() - started:.0f}s)", flush=True)

    # --- The report. ---
    def count(outcome, rows=results):
        return sum(1 for r in rows if r["outcome"] == outcome)

    def score(rows):
        decided = count("killed", rows) + count("survived", rows)
        return 100.0 * count("killed", rows) / decided if decided else 100.0

    owner = {}
    for name, lines in sources.items():
        for function, first, last in functions(lines):
            for number in range(first, last + 1):
                owner[(name, number)] = function
    for result in results:
        result["function"] = owner.get((result["script"], result["line"]), "")

    out.mkdir(parents=True, exist_ok=True)
    survivors = [r for r in results if r["outcome"] == "survived"]
    (out / "summary.json").write_text(
        json.dumps(
            {
                "score": round(score(results), 2),
                "mutants": total,
                "tried": len(results),
                "killed": count("killed"),
                "survived": count("survived"),
                "invalid": count("invalid"),
                "seed": seed,
                "sample": sample,
                "results": results,
            },
            indent=2,
        )
        + "\n"
    )

    md = [
        "## The scripts' mutation tests",
        "",
        f"**{score(results):.1f}%** of the changes made to the scripts were noticed by a test: "
        f"{count('killed')} of {count('killed') + count('survived')} mutants killed"
        + (f" (a sample of {len(results)} of the {total}, seed {seed})." if len(results) < total else "."),
        "",
        "| Script | Killed | Survived | Score |",
        "|---|--:|--:|--:|",
    ]
    for name in scripts:
        rows = [r for r in results if r["script"] == name]
        if rows:
            md.append(f"| `{name}` | {count('killed', rows)} | {count('survived', rows)} | {score(rows):.1f}% |")
    md += ["", "| Kind of change | Killed | Survived | Score |", "|---|--:|--:|--:|"]
    for operator in sorted({r["operator"] for r in results}):
        rows = [r for r in results if r["operator"] == operator]
        md.append(f"| {operator} | {count('killed', rows)} | {count('survived', rows)} | {score(rows):.1f}% |")
    if count("invalid") or count("no test"):
        md += ["", f"Left out: {count('invalid')} that weren't valid bash anymore, {count('no test')} on lines no test runs."]
    if survivors:
        md += ["", f"<details><summary>The {len(survivors)} that survived</summary>", ""]
        for r in survivors:
            where = f"{r['script']}:{r['line']}" + (f" ({r['function']})" if r["function"] else "")
            md += [f"- `{where}`, {r['operator']}, run by {r['tests']} test(s):", "  ```", f"  - {r['from']}", f"  + {r['to']}", "  ```"]
        md += ["", "</details>"]
    (out / "summary.md").write_text("\n".join(md) + "\n")

    print(f"{score(results):.1f}% of the mutants killed ({count('killed')} of {count('killed') + count('survived')})")
    for name in scripts:
        rows = [r for r in results if r["script"] == name]
        if rows:
            print(f"  {score(rows):5.1f}%  {name}  ({count('killed', rows)} killed, {count('survived', rows)} survived)")


if __name__ == "__main__":
    main()
