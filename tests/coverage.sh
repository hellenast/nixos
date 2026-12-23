#!/usr/bin/env bash
# The scripts' tests, run with bash writing down every command it runs,
# and from that the report of which lines of the scripts the tests reach
# (tests/coverage.py). tests/scripts.nix runs this, as
#
#   nix build .#scripts-coverage -L
#
# and ./result/index.html is the report (docs/deploying.md).
#
#   coverage.sh TESTS OUT    TESTS: the folder of .bats files
#
# How: every bash a test starts first reads $BASH_ENV, and the one set
# here turns on `set -x` with the trace going to one file and each line
# of it starting with the script and line it's from. The tests' helpers
# (tests/scripts/helpers.bash) point BASH_ENV at it, and run the copies of
# the scripts made here, in one place, so every test's lines add up under
# one name. (kcov does the same with its own pipe, and under bats loses
# most of what's written to it.)
set -euo pipefail

tests=$1 out=$2
work=$(mktemp -d)
src=$work/src
mkdir -p "$src"

names=()
for script in "$FRESH_INSTALL" "$TOOL_DEPLOY" "$TOOL_UPDATES" "$TOOL_PULL" "$TOOL_BAR" "$TOOL_GAMEMODE" "$TOOL_SETTINGS"; do
    name=$(basename "$script")
    name=${name#*-fresh-install.sh}
    name=${name:-fresh-install.sh}
    cp "$script" "$src/$name"
    names+=("$name")
done
chmod -R u+w "$src"

export COVERAGE_SRC=$src COVERAGE_TRACE=$work/trace COVERAGE_ENV=$work/trace.sh
# The tests that run the installer on a made-up machine use a copy with
# the machine's fixed paths redirected (tests/scripts/system.bash), which
# they write over this one.
export FRESH_INSTALL_SOURCE=$FRESH_INSTALL FRESH_INSTALL=$src/fresh-install.sh
: >"$COVERAGE_TRACE"
# ${BASH_SOURCE-}: `bash -c` code has no script, and the installer's
# `set -u` would stop at a bare $BASH_SOURCE.
cat >"$COVERAGE_ENV" <<'TRACE'
exec {BASH_XTRACEFD}>>"$COVERAGE_TRACE"
PS4='+cov@${BASH_SOURCE-}@${LINENO}@ '
set -x
TRACE

bats --print-output-on-failure "$tests"

# The tests ran each script's copy with its PATH and a few paths changed
# (helpers.bash, `testable`; system.bash, `installer_copy`). The report
# shows each one as it's installed: the same lines, by number.
for script in "$TOOL_DEPLOY" "$TOOL_UPDATES" "$TOOL_PULL" "$TOOL_BAR" "$TOOL_GAMEMODE" "$TOOL_SETTINGS"; do
    cp "$script" "$src/$(basename "$script")"
done
cp "$FRESH_INSTALL_SOURCE" "$src/fresh-install.sh"

args=()
for name in "${names[@]}"; do args+=("$name=$src/$name"); done
python3 "$(dirname "${BASH_SOURCE[0]}")/coverage.py" "$COVERAGE_TRACE" "$out" "${args[@]}"
