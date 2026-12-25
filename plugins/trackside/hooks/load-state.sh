#!/usr/bin/env bash
# SessionStart, beside load.sh: the bound track's STATE.md, and its LESSONS.md on a track whose items start clean, in a
# hook output of their own, so the state doesn't share load.sh's budget. The two hooks run in parallel, so this works
# out the binding the way load.sh does instead of waiting for load.sh to write it. It also records the Inbox the chat
# was shown (inbox-<session>), so the prompt hook can pass on lines added later.
. "$(dirname "$0")/lib.sh"
binding=$(chat_binding "$keep" "$sid" "$stitle" "$([ "$src" != clear ] || printf '%s' "$claude_pid")")
[ -n "$binding" ] && [ "$binding" != off ] || exit 0
inbox_seen "$keep" "$sid" "$binding"
reload_state "$keep" "$binding"
exit 0
