#!/usr/bin/env bash
# SessionStart (startup|clear|fork|compact), beside load.sh: shows the user which track a chat that starts over is on, so
# after /clear, or the compaction /trackside:fresh asked for, they can see it's back on its track. Only the agent sees
# load.sh's reload. It works out the binding the way load-state.sh does, since the hooks run in parallel.
. "$(dirname "$0")/lib.sh"
[ "$src" != compact ] || [ -f "$st/compacting-$sid" ] || exit 0
binding=$(chat_binding "$keep" "$sid" "$stitle" "$([ "$src" != clear ] || printf '%s' "$claude_pid")")
[ -n "$binding" ] && [ "$binding" != off ] || exit 0
jq -n --arg m "trackside: this chat is bound to $binding." '{systemMessage: $m}'
exit 0
