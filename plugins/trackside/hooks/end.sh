#!/usr/bin/env bash
# SessionEnd (exit, /clear, a switch with /resume): a chat that ends with work STATE.md doesn't have yet marks its note
# on the track as left behind, so the next chat there, the one after /clear included, fills the gap.
. "$(dirname "$0")/lib.sh"
# A /clear starts the next session in this same process (cleared_note): hand it this chat's binding.
if [ "$reason" = clear ] && [ -n "$claude_pid" ]; then
  b="$binding"
  [ -z "$unbound" ] || b=off
  if [ -n "$b" ]; then
    printf '%s\n' "$b" > "$st/cleared-$claude_pid"
  else
    rm -f "${st:?}/cleared-$claude_pid"
  fi
fi
# An offer of a name the chat never answered would otherwise hold its number for other chats until housekeeping.
rm -f "${st:?}/rename-${sid:?}" "${st:?}/rename-shown-${sid:?}"
[ -n "$binding" ] && [ -f "$st/dirty-$sid" ] && [ -z "$worktree" ] || exit 0
note_set "$keep" "$binding" "$sid" ended
exit 0
