#!/usr/bin/env bash
# The scripts' mutation tests (tests/mutate.py): fresh-install.sh, deploy,
# succubi-updates, succubi-pull, deploy-from-bar, steam-gamemode and succubi-settings
# changed a little, one change at a time, to see whether a test notices each one.
#
#   tests/mutation.sh                 a sample: 100 mutants, a new seed
#   tests/mutation.sh -n 300          a bigger one
#   tests/mutation.sh -s SEED         the sample a run with SEED tried
#   tests/mutation.sh --all           every mutant (a few hours)
#   tests/mutation.sh -o PATTERN      only the mutants whose
#                                     "SCRIPT:LINE:KIND" matches, all of them:
#                                     -o '^deploy:', -o ':delete$',
#                                     -o '^fresh-install.sh:13[0-9][0-9]:'
#   tests/mutation.sh -r DIR          where the report goes (./result-mutation)
#   tests/mutation.sh -j N            N mutants at a time (a quarter of the
#                                     cores: each one runs tests of its own,
#                                     and one per core takes the whole machine)
#
# It runs as a Nix build, like the tests themselves: a mutant is the
# installer with a line changed, and what a changed line does with `rm`
# or `chmod` is nobody's guess. In there it can reach nothing of this
# machine's.
#
# The report is summary.md: the share of mutants a test noticed, and each
# one none did, with its change. Those are either changes that make no
# difference, or lines whose purpose no test checks.

set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
sample=100 seed='' only='' result=result-mutation
jobs=$(($(nproc) / 4))
if ((jobs < 1)); then jobs=1; fi

while (($#)); do
    case $1 in
        -n | --sample) sample=${2-} && shift ;;
        -s | --seed) seed=${2-} && shift ;;
        -o | --only) only=${2-} sample=0 && shift ;;
        -r | --result) result=${2-} && shift ;;
        -j | --jobs) jobs=${2-} && shift ;;
        --all) sample=0 ;;
        -h | --help)
            sed -n '2,/^$/{ s/^# \{0,1\}//; p }' "${BASH_SOURCE[0]}"
            exit 0
            ;;
        *) echo "Unknown option $1 (see --help)." >&2 && exit 2 ;;
    esac
    shift
done
[[ $sample =~ ^[0-9]+$ ]] || { echo "-n needs a number of mutants." >&2; exit 2; }
[[ $jobs =~ ^[1-9][0-9]*$ ]] || { echo "-j needs a number of mutants to try at a time." >&2; exit 2; }
if [[ -z $seed ]]; then seed=$(od -An -N4 -tu4 /dev/urandom | tr -d ' '); fi
[[ $seed =~ ^[0-9]+$ ]] || { echo "The seed is a number." >&2; exit 2; }
[[ $only != *[\"\\]* ]] || { echo "The pattern can't have a quote or a backslash in it." >&2; exit 2; }

if ((sample)); then echo "Seed $seed: tests/mutation.sh -n $sample -s $seed tries the same mutants again."; fi
# --impure: the flake is read from this folder as it is, changes included.
nix --extra-experimental-features 'nix-command flakes' build --impure -L -o "$result" --expr \
    "(builtins.getFlake \"$repo\").packages.\${builtins.currentSystem}.scripts-mutation.override { sample = $sample; seed = $seed; only = \"$only\"; jobs = $jobs; }"
echo
echo "The report: $result/summary.md"
