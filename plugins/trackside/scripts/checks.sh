#!/usr/bin/env bash
# Usage: checks.sh <project root> <feature>/<track> run <checkout>
# Runs the tests the track's "Checks before review" lists for the checkout's repo, and records that they passed on the
# checkout's commit, so a review of that commit can start (hooks/gate.sh). Nothing is recorded when they fail, or when
# the checkout has uncommitted changes or changes while they run: the record has to say what the commit does.
set -uo pipefail
. "$(dirname "$0")/common.sh"
proj=$(canon "${1:?project root}")
track="${2:?feature/track}"
[ "${3:-}" = run ] || { echo "Usage: checks.sh <project root> <feature>/<track> run <checkout>" >&2; exit 2; }
co="${4:?checkout}"
keep=$(keep_dir "$(keep_root "$proj" "$PWD")")
track_exists "$keep" "$track" || { echo "No track $track in $keep." >&2; exit 2; }
IFS=$'\t' read -r top name < <(checkout_of "$co") || true
[ -n "${top:-}" ] || { echo "$co isn't in a git checkout." >&2; exit 2; }
cmd=$(review_checks "$keep/$track/CONTEXT.md" | awk -F'\t' -v n="$name" '$1 == "repo" && $2 == n { print $3; exit }')
[ -n "$cmd" ] || { echo "The track's Checks before review list no test command for $name." >&2; exit 2; }
[ -z "$(repo_status "$top")" ] || { echo "$top has uncommitted changes. Commit them first: the record is for a commit." >&2; exit 1; }

head=$(git -C "$top" rev-parse HEAD)
log="$(state_tmp "$keep")/tests-$name-${head:0:12}.log"
echo "Running $cmd in $top, at ${head:0:7}."
(cd "$top" && bash -c "$cmd") > "$log" 2>&1
rc=$?
if [ "$rc" -ne 0 ]; then
  echo "The tests failed (exit $rc), so nothing was recorded. The last lines (the whole output is in $log):"
  # 30 lines hold a test runner's failure summary; the rest is a file away.
  tail -n 30 "$log"
  exit 1
fi
if [ "$(git -C "$top" rev-parse HEAD)" != "$head" ] || [ -n "$(repo_status "$top")" ]; then
  echo "The checkout changed while the tests ran, so nothing was recorded. Run them again on the commit to review." >&2
  exit 1
fi
ledger_add "$keep" "$top" tests
echo "The tests passed on ${head:0:7}; recorded for $name. Output: $log"
