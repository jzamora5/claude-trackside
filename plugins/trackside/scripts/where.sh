#!/usr/bin/env bash
# Usage: where.sh <project root> <session id> [fresh]
# Prints the trackside folder a chat uses and the track it's bound to, so the skills don't build those paths
# themselves: the folder can be above the one the chat started in. With "fresh", it also marks the chat for the
# compaction /trackside:fresh asks the user to type (hooks/compact.sh).
set -uo pipefail
. "$(dirname "$0")/common.sh"
proj=$(canon "${1:?project root}")
root=$(keep_root "$proj" "$PWD")
sid="${2:-}"
keep=$(keep_dir "$root")
[[ "$sid" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "No valid session id: $sid" >&2; exit 1; }
[ -d "$keep" ] || { echo "No trackside folder here or above, so this chat isn't on a track."; exit 0; }
b=$(binding_of "$keep" "$sid")
[ "$b" != off ] || b=""
echo "Trackside folder: $keep"
if [ -n "$b" ]; then echo "Track: $b"; else echo "Track: none, this chat isn't bound to one"; fi
if [ -f "$keep/.state/wt-$sid" ]; then wt=$(cat "$keep/.state/wt-$sid"); else wt=$(worktree_root "$root" "$(canon "$PWD")"); fi
[ -z "$wt" ] || echo "This chat runs in a Claude Code worktree, so it can't update the track's files."
if [ "${3:-}" = fresh ] && [ -n "$b" ] && [ -z "$wt" ]; then
  touch "$keep/.state/fresh-$sid"
  echo "Marked for the compaction /trackside:fresh asks for."
fi
exit 0
