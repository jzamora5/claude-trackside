#!/usr/bin/env bash
# PreCompact: when /trackside:fresh asked for this compaction, gives the summary its instructions, so the user types
# only /compact: Claude Code adds what this prints to the compaction's own instructions. Fresh leaves fresh-<session>,
# and only a /compact the user types counts, within an hour of it, which covers a pause before typing it: an automatic
# compaction, or a /compact later on, isn't the one fresh asked for. The marker becomes compacting-<session>, which
# load.sh and notice.sh read to start the chat over like a clear, and the prompt hook removes at the next message.
. "$(dirname "$0")/lib.sh"
[ "$trigger" = manual ] && [ -f "$st/fresh-$sid" ] || exit 0
if [ -z "$(find "$st/fresh-$sid" -mmin -60 2>/dev/null)" ]; then rm -f "${st:?}/fresh-${sid:?}"; exit 0; fi
mv "$st/fresh-$sid" "$st/compacting-$sid" 2>/dev/null || exit 0
echo "Keep only the current task; the track's files hold the rest."
exit 0
