#!/usr/bin/env bash
# Stop: when a turn ends with work STATE.md doesn't have yet, this leaves a note on the track naming this chat, so
# another chat opened meanwhile leaves the work to it (end.sh marks it once this one ends), even before a save is due.
# When a save is due (TRACKSIDE_SAVE_MINUTES, default 15; 0 means every working turn) it also notes that the save is
# owed. Sending the chat back would put the edits after its reply and push the reply out of view; instead the prompt
# hook asks for the save before the next answer.
# When the trackside folder has its own git history, this also commits what the turn changed there, so the agent never
# spends a call at the chat's full size on it.
. "$(dirname "$0")/lib.sh"
[ "$stop_active" = "true" ] && exit 0
# A desktop chat's link to its track is written by its own session's hooks, which know their process; this refreshes it
# at the end of each turn, so the binding a script changed during the turn is the one a clear of the chat keeps.
[ -z "$binding$unbound" ] || host_map "$keep" "${binding:-off}"
[ -z "$binding" ] || [ -n "$worktree" ] || commit_keep "$keep"
[ -n "$binding" ] && [ -f "$st/dirty-$sid" ] || exit 0
# Claude Code was seen (2026-11) to block edits to the main checkout from a worktree session, and .trackside/ is there:
# asking for an update the chat can't make would only repeat every turn.
[ -z "$worktree" ] || exit 0
note_set "$keep" "$binding" "$sid" -
save_due "$st" "$sid" || exit 0
touch "$st/owed-$sid"
exit 0
