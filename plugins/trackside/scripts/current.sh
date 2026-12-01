#!/usr/bin/env bash
# Usage: current.sh <project root> <session id>
# Prints the track this chat is bound to, with its current work, next step and start command, or says the chat
# isn't bound and lists the tracks.
set -uo pipefail
. "$(dirname "$0")/common.sh"
proj=$(canon "${1:?project root}")
root=$(keep_root "$proj" "$PWD")
sid="${2:-}"
keep=$(keep_dir "$root")
[[ "$sid" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "No valid session id: $sid" >&2; exit 1; }
[ -d "$keep" ] || { echo "No trackside folder at $keep, so this chat isn't on a track."; exit 0; }

b=$(binding_of "$keep" "$sid")
if [ -z "$b" ] || [ "$b" = off ]; then
  echo "This chat isn't bound to a track."
  bash "$(dirname "$0")/status.sh" "$root"
  exit 0
fi
s="$keep/$b/STATE.md"
echo "This chat is on $b. A new chat starts it with /trackside:start $b."
if starts_clean "$keep" "$b"; then
  echo "Each item starts clean: only CONTEXT.md and LESSONS.md carry over from one item to the next."
else
  echo "Items build on the track's history: its Done log, Dead ends and Gotchas carry over."
fi
echo "Current: $(current_line "$s" | grep . || echo "nothing written yet")"
echo "Next step: $(section_line "$s" "Next step" | grep . || echo "none written yet")"
