#!/usr/bin/env python3
"""The coverage report of the scripts' tests, from what bash traced.

    coverage.py TRACE OUT NAME=FILE...

TRACE is every command the tests ran, as `set -x` wrote it with the
prefix tests/coverage.sh sets: `cov@FILE@LINE@`. Each FILE given is one of
the scripts the report is about, shown under NAME. In OUT:

    index.html    every script's source, each line marked run or not run
    summary.md    the totals, and the functions no test runs
    summary.json  the same numbers, for anything that wants to compare runs

What counts as a line that could run is worked out here, by reading the
script (bash has no way to list them): not a comment, not a lone `fi` or
`}`, not the second line of a command or the inside of a here-document.
It's a close estimate, not a parser, so a line the trace says ran always
counts as one, whatever this thought of it. One thing it can't get right:
bash numbers the lines inside a $( ... ) that spans several lines from
where it ends, so those few are counted with the command as a whole.
"""

import html
import json
import re
import sys
from pathlib import Path

PREFIX = re.compile(r"cov@([^@\n]*)@(\d+)@")

# Lines that are only structure: bash never reports them as run.
STRUCTURE = re.compile(
    r"""^(
        \{ | \} | \( | \) | fi | done | esac | else | then | do | ;;
      | \}\s*[0-9]*[<>|&].*                 # } >file, } | command, ...
      | done\s*[0-9]*[<>|&].*               # done < <(...), done 3< file, done | sort
      | \}\s*;\s*then                       # the end of `if ! { ...`
      | (function\s+)?[\w:.-]+\s*\(\)\s*\{? # name() {
      | case\s.*\sin
      | [^()]*\)(\s*;;)?                    # a case label alone: start), -h | --help), or with nothing to do
    )\s*;?\s*(\#.*)?$""",
    re.VERBOSE,
)
FUNCTION = re.compile(r"^(?:function\s+)?([\w:.-]+)\s*\(\)\s*\{(.*)$")
HEREDOC = re.compile(r"<<(-?)\s*(?:'([^']+)'|\"([^\"]+)\"|\\?([\w-]+))")


def scan(line, quote):
    """Go through one line; `quote` is the quote left open by the lines
    before ('"', "'" or ''). Returns (the quote open at its end, the line's
    code with strings and comments blanked)."""
    code = []
    i = 0
    while i < len(line):
        char = line[i]
        if quote == "'":
            if char == "'":
                quote = ""
        elif quote == '"':
            if char == "\\":
                i += 1
            elif char == '"':
                quote = ""
        elif char == "\\":
            code.append(line[i : i + 2])
            i += 1
        elif char == "#" and (i == 0 or line[i - 1] in " \t;(") and not line[i - 1 : i] == "$":
            break
        elif char == "'" and line[i - 1 : i] != "$" or char == '"':
            quote = char
            code.append(char)
        elif char == "'":
            # $'...': ends at the next quote that isn't escaped.
            i += 1
            while i < len(line) and line[i] != "'":
                i += 2 if line[i] == "\\" else 1
        else:
            code.append(char)
        i += 1
    return quote, "".join(code)


def runnable_lines(lines):
    """The numbers of the lines that are the start of a command, and the
    commands that go on past their first line, as [first, last] pairs: bash
    reports some of those at the line they end on."""
    found = set()
    spans = []
    depth = 0  # $( ... ) or <( ... ) still open
    quote = ""
    heredoc = None  # (the word that ends it, whether tabs before it are fine)
    continued = False  # the line before ended with \, |, && or ||
    array = 0  # inside name=( ... ) spread over lines
    for number, line in enumerate(lines, 1):
        if heredoc:
            word, tabs = heredoc
            if (line.lstrip("\t") if tabs else line) == word:
                heredoc = None
            continue
        starts_inside = quote or continued or array
        quote, code = scan(line, quote)
        stripped = code.strip()
        opens_array = (
            not array and not quote and code.count("(") > code.count(")") and re.search(r"=\([^)]*$", stripped)
        )
        # A list spread over lines is reported at the line it ends on.
        if not starts_inside and not opens_array and stripped and not STRUCTURE.match(stripped):
            found.add(number)
        if starts_inside or depth:
            if spans and spans[-1][1] == number - 1:
                spans[-1][1] = number
            else:
                spans.append([number - 1, number])
        depth = max(0, depth + len(re.findall(r"[$<>]\(", code)) - (code.count(")") - len(re.findall(r"(?<![$<>])\(", code))))
        if not quote:
            # (On the line itself: its code has the word's quotes blanked.)
            match = HEREDOC.search(line if "<<" in code else "")
            if match and "<<<" not in line[max(0, match.start() - 1) : match.start() + 3]:
                heredoc = (next(g for g in match.groups()[1:] if g), bool(match.group(1)))
        if array:
            array += code.count("(") - code.count(")")
            array = max(array, 0)
        elif opens_array:
            array = code.count("(") - code.count(")")
        continued = not quote and bool(re.search(r"(\\|\||&&)$", stripped))
    return found, spans


def functions(lines):
    """[(name, first line, last line)] of the functions defined at the left
    margin, which is how these scripts define all of theirs."""
    found = []
    open_one = None
    for number, line in enumerate(lines, 1):
        match = FUNCTION.match(line)
        if match and not open_one:
            if match.group(2).rstrip().endswith("}"):
                found.append((match.group(1), number, number))
            else:
                open_one = (match.group(1), number)
        elif open_one and line.startswith("}"):
            found.append((*open_one, number))
            open_one = None
    return found


def percent(part, whole):
    return 100.0 * part / whole if whole else 100.0


def main():
    trace, out = Path(sys.argv[1]), Path(sys.argv[2])
    scripts = dict(arg.split("=", 1) for arg in sys.argv[3:])
    by_path = {str(Path(path).resolve()): name for name, path in scripts.items()}

    hits = {name: {} for name in scripts}
    with trace.open(errors="replace") as file:
        for line in file:
            for path, number in PREFIX.findall(line):
                name = by_path.get(path)
                if name:
                    hits[name][int(number)] = hits[name].get(int(number), 0) + 1

    report = []
    for name, path in scripts.items():
        lines = Path(path).read_text(errors="replace").splitlines()
        ran = {number for number in hits[name] if number <= len(lines)}
        runnable, spans = runnable_lines(lines)
        # A command over several lines counts once, at the line bash
        # reported it at: its last one for a string or a list, and for
        # what's inside a $( ... ) over several lines, lines of its own
        # counting (from where the $( ... ) ends).
        for first, last in spans:
            span = set(range(first, last + 1))
            if span & ran:
                runnable -= span - ran
        runnable |= ran
        per_function = []
        for function, first, last in functions(lines):
            inside = {number for number in runnable if first <= number <= last}
            per_function.append(
                {"name": function, "line": first, "lines": len(inside), "ran": len(inside & ran)}
            )
        report.append(
            {
                "name": name,
                "lines": len(runnable),
                "ran": len(ran),
                "functions": per_function,
                "source": [
                    (number, text, "ran" if number in ran else "missed" if number in runnable else "")
                    for number, text in enumerate(lines, 1)
                ],
                "hits": hits[name],
            }
        )

    total = sum(script["lines"] for script in report)
    total_ran = sum(script["ran"] for script in report)

    out.mkdir(parents=True, exist_ok=True)
    (out / "summary.json").write_text(
        json.dumps(
            {
                "percent": round(percent(total_ran, total), 2),
                "lines": total,
                "ran": total_ran,
                "scripts": [
                    {key: script[key] for key in ("name", "lines", "ran", "functions")} for script in report
                ],
            },
            indent=2,
        )
        + "\n"
    )

    # --- summary.md ---
    md = [
        "## The scripts' test coverage",
        "",
        f"**{percent(total_ran, total):.1f}%** of the lines that could run were run by the tests "
        f"({total_ran} of {total}).",
        "",
        "| Script | Lines run | Of | Coverage | Functions with a test | Of |",
        "|---|--:|--:|--:|--:|--:|",
    ]
    for script in report:
        tested = sum(1 for function in script["functions"] if function["ran"])
        md.append(
            f"| `{script['name']}` | {script['ran']} | {script['lines']} | "
            f"{percent(script['ran'], script['lines']):.1f}% | {tested} | {len(script['functions'])} |"
        )
    for script in report:
        never = [function for function in script["functions"] if not function["ran"] and function["lines"]]
        if never:
            md += [
                "",
                f"<details><summary><code>{script['name']}</code>: {len(never)} functions no test runs</summary>",
                "",
                ", ".join(f"`{function['name']}` ({function['lines']})" for function in never),
                "",
                "The number is how many lines each one has to run.",
                "</details>",
            ]
    (out / "summary.md").write_text("\n".join(md) + "\n")

    # --- index.html ---
    def bar(part, whole):
        return (
            f'<span class="bar"><span style="width:{percent(part, whole):.1f}%"></span></span> '
            f"{percent(part, whole):.1f}%"
        )

    page = [
        "<!doctype html><html lang=en><meta charset=utf-8>",
        "<meta name=viewport content='width=device-width, initial-scale=1'>",
        "<title>Scripts' test coverage</title>",
        """<style>
:root { --bg:#fff; --fg:#1b1f24; --dim:#6a737d; --line:#d8dee4; --ran:#e6f6ea; --missed:#ffe9e9; --ran-mark:#2da44e; --missed-mark:#cf222e; }
@media (prefers-color-scheme: dark) { :root { --bg:#0d1117; --fg:#e6edf3; --dim:#8b949e; --line:#30363d; --ran:#12261a; --missed:#3a1618; --ran-mark:#3fb950; --missed-mark:#f85149; } }
body { background:var(--bg); color:var(--fg); font:15px/1.5 system-ui,sans-serif; margin:0 auto; max-width:1100px; padding:16px; }
h1 { font-size:1.5rem; } h2 { font-size:1.2rem; margin-top:2.5rem; }
a { color:inherit; }
table { border-collapse:collapse; width:100%; }
th, td { border-bottom:1px solid var(--line); padding:4px 8px; text-align:left; }
td.n, th.n { text-align:right; font-variant-numeric:tabular-nums; }
.bar { display:inline-block; width:90px; height:8px; background:var(--missed-mark); vertical-align:middle; border-radius:4px; overflow:hidden; }
.bar span { display:block; height:100%; background:var(--ran-mark); }
.dim { color:var(--dim); }
details { margin:.75rem 0; } summary { cursor:pointer; }
.src { font:12.5px/1.45 ui-monospace,monospace; overflow-x:auto; border:1px solid var(--line); border-radius:6px; }
.src div { display:flex; white-space:pre; min-width:max-content; }
.src i { flex:none; width:4.5em; text-align:right; padding-right:1em; color:var(--dim); font-style:normal; user-select:none; }
.src b { flex:none; width:4.5em; text-align:right; padding-right:1em; color:var(--dim); font-weight:normal; user-select:none; }
.src .ran { background:var(--ran); } .src .missed { background:var(--missed); }
.src .ran i { box-shadow:inset 3px 0 var(--ran-mark); } .src .missed i { box-shadow:inset 3px 0 var(--missed-mark); }
.never { color:var(--missed-mark); }
</style>""",
        "<h1>The scripts' test coverage</h1>",
        f"<p>{bar(total_ran, total)} of the lines that could run were run by the tests "
        f"({total_ran} of {total}). Green lines ran, with how many times; red ones never did; "
        "the rest are comments and structure.</p>",
        "<table><tr><th>Script<th class=n>Lines run<th class=n>Of<th>Coverage<th class=n>Functions with a test<th class=n>Of</tr>",
    ]
    for script in report:
        tested = sum(1 for function in script["functions"] if function["ran"])
        page.append(
            f"<tr><td><a href='#{html.escape(script['name'])}'>{html.escape(script['name'])}</a>"
            f"<td class=n>{script['ran']}<td class=n>{script['lines']}<td>{bar(script['ran'], script['lines'])}"
            f"<td class=n>{tested}<td class=n>{len(script['functions'])}</tr>"
        )
    page.append("</table>")
    for script in report:
        name = html.escape(script["name"])
        page.append(f"<h2 id='{name}'>{name}</h2>")
        if script["functions"]:
            page.append(
                f"<details><summary>Its {len(script['functions'])} functions, least covered first</summary>"
                "<table><tr><th>Function<th class=n>Lines run<th class=n>Of<th>Coverage</tr>"
            )
            for function in sorted(
                script["functions"], key=lambda f: (percent(f["ran"], f["lines"]), -f["lines"], f["name"])
            ):
                marker = "" if function["ran"] or not function["lines"] else " class=never"
                page.append(
                    f"<tr><td><a{marker} href='#{name}-{function['line']}'>{html.escape(function['name'])}</a>"
                    f"<td class=n>{function['ran']}<td class=n>{function['lines']}"
                    f"<td>{bar(function['ran'], function['lines'])}</tr>"
                )
            page.append("</table></details>")
        page.append("<details open><summary>The source</summary><div class=src>")
        for number, text, state in script["source"]:
            count = script["hits"].get(number, "")
            page.append(
                f"<div id='{name}-{number}'{f' class={state}' if state else ''}>"
                f"<i>{number}</i><b>{f'{count}×' if count else ''}</b>{html.escape(text)}</div>"
            )
        page.append("</div></details>")
    (out / "index.html").write_text("\n".join(page) + "\n")

    print(f"{percent(total_ran, total):.1f}% of the scripts' lines run by the tests ({total_ran} of {total})")
    for script in report:
        print(f"  {percent(script['ran'], script['lines']):5.1f}%  {script['name']}  ({script['ran']} of {script['lines']})")


if __name__ == "__main__":
    main()
