#!/usr/bin/env bash
# Usage: skip-checks.sh <project root> <session id>
# Run only by /trackside:skip-checks, which the user types: the reviews this chat starts before the user's next message
# begin even when the track's Checks before review aren't met (hooks/gate.sh). The prompt hook ends it.
set -uo pipefail
. "$(dirname "$0")/common.sh"
proj=$(canon "${1:?project root}")
sid="${2:-}"
keep=$(keep_dir "$(keep_root "$proj" "$PWD")")
[[ "$sid" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "No valid session id: $sid" >&2; exit 1; }
[ -d "$keep/.state" ] || { echo "No trackside folder here, so there are no checks to skip."; exit 0; }
touch "$keep/.state/skip-$sid"
echo "The reviews started in reply to this message begin without the track's Checks before review."
