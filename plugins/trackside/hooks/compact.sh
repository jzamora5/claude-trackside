#!/usr/bin/env bash
# PreCompact: when /trackside:fresh asked for this compaction (fresh-<session>, from the last hour), gives the summary
# its instructions, so the user types only /compact: Claude Code adds what this prints to the compaction's own
# instructions. load.sh then starts the chat over like a clear.
. "$(dirname "$0")/lib.sh"
[ -n "$(find "$st/fresh-$sid" -mmin -60 2>/dev/null)" ] || exit 0
echo "Keep only the current task; the track's files hold the rest."
exit 0
