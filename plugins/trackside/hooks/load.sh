#!/usr/bin/env bash
# SessionStart (startup|resume|clear|compact|fork): reload the bound track's FEATURE.md and CONTEXT.md, with
# trackside's instructions (reload_head), and report what changed in the feature's repos since STATE.md was written;
# load-state.sh reloads STATE.md beside it. An unbound chat gets the list of tracks instead. Compactions are counted
# for the prompt hook, which offers a fresh chat when one is due.
. "$(dirname "$0")/lib.sh"

out=""
add() { out+="$1"$'\n'; }

# trackside titled the chats a user unbound "<track> (unbound)" before 0.26.0; such a title still means "off" after
# /clear. This records that once per title; it can go once no chat titled that way is still in use.
[[ "$stitle" != *" (unbound)" ]] || [ -n "$(named_track "$keep" "$stitle")" ] || map_name "$keep" "$stitle" off
binding=$(chat_binding "$keep" "$sid" "$stitle" "$([ "$src" != clear ] || printf '%s' "$claude_pid")")
[ -z "$stitle" ] || printf '%s\n' "$stitle" > "$st/seen-$sid"
[ -f "$st/wt-$sid" ] || printf '%s\n' "$worktree" > "$st/wt-$sid"
# A chat with no binding still claims its desktop link, so a claude started from inside it can't take the link over.
if [ -n "$binding" ]; then set_binding "$keep" "$sid" "$binding"; else host_map "$keep" ""; fi
unbound=""
[ "$binding" != off ] || { binding=""; unbound=1; }
# A chat that starts on its track continues a chat that was on it, so it isn't offered the track's name, except a fork,
# which is a second chat with the same name and is offered the next number once.
if [ -n "$binding" ]; then
  [ -f "$st/name-asked-$sid" ] || printf '%s\n' "$binding" > "$st/name-asked-$sid"
  if [ "$src" = fork ] && [ -n "$stitle" ] && [ ! -f "$st/rename-$sid" ] && names_chats "$keep" "$binding"; then
    want=$(name_offer "$keep" "$sid" "${stitle% · [0-9]*}" fork)
    if [ -n "$want" ] && [ "$want" != "$stitle" ]; then
      printf '%s\n' "$want" > "$st/rename-$sid"
      rm -f "${st:?}/rename-shown-${sid:?}"
    fi
  fi
fi
# A compaction /trackside:fresh asked for (compact.sh) starts the chat over like a clear, so it doesn't count toward the
# next offer of a fresh chat.
if [ "$src" = clear ] || { [ "$src" = compact ] && [ -f "$st/compacting-$sid" ]; }; then
  chat_reset "$keep" "$sid" cycle
elif [ "$src" = compact ]; then
  echo "$(( $(compactions "$st" "$sid") + 1 ))" > "$st/compactions-$sid"
fi

# Housekeeping: runtime files of old sessions only pile up, and a resumed chat rebinds from its title. Kept: stamps and
# unsaved-work notes, the deep-review records, the bindings remembered for chats' titles and desktop app chats, chats
# kept whole and where each model compacts. They matter most after a long pause, and closing a track removes its own.
# Files being written live seconds, so one in tmp/ an hour old was left by a run that was killed.
(cd "$st" && find . -type f ! -name .gitignore ! -name 'stamp-*' ! -path './unsaved-*' ! -name 'deep-*' ! -name 'named-*' \
  ! -name 'host-*' ! -name 'whole-*' ! -name 'limit-*' -mtime +"${TRACKSIDE_STATE_DAYS:-30}" -exec rm -f {} + 2>/dev/null)
[ ! -d "$st/tmp" ] || (cd "$st/tmp" && find . -mindepth 1 -maxdepth 1 -mmin +60 -exec rm -rf {} + 2>/dev/null)
# A chat the app started without its title may only lack it: the prompt hook may rebind it at its first message. A
# compaction or resume keeps the chat, so an unbound one there was unbound on purpose.
case "$binding:$unbound:$src" in
  ::startup|::clear|::fork) touch "$st/pending-$sid" ;;
  *) rm -f "${st:?}/pending-${sid:?}" ;;
esac
bash "$ts_scripts/index.sh" "$root" 2>/dev/null

if [ -z "$binding" ]; then
  add "No track is bound to this chat. The user may call a track a workspace."
  list=$(bash "$ts_scripts/status.sh" "$root" 2>/dev/null)
  if [[ "$list" == "- "* ]]; then
    add "Tracks, their current work or goal, and how to start each:"
    add "$list"
  fi
  if [ -n "$unbound" ]; then
    add "The user unbound this chat from its track, so don't bind it on your own. If they ask to use a track, run the trackside start skill (/trackside:start) with its full name, <feature>/<track>."
  else
    add "When a message of the user starts work (a change, a review, research or a ticket, not a quick question): if one track clearly fits it, because its name, goal or current work is about that work and no other track's is, bind the chat to it right away by running the trackside start skill (/trackside:start) with the track's full name, <feature>/<track>, and carry on with what they asked. If more than one track could fit, ask once which, listing them. If none fits, offer once to create a track, and create it only after the user agrees, by running the trackside start skill with no name. Don't bind again in this chat once the user unbinds it or turns a track down. Otherwise just answer."
  fi
  printf '%s' "$out" | lines_within "$reload_budget"
  exit 0
fi

# The track's files come first in the room: the repos' report gives way to them.
need=$(( $(fsize "$keep/${binding%%/*}/FEATURE.md") + $(fsize "$keep/$binding/CONTEXT.md") + 200 ))
out=$(reload_head "$keep" "$sid" "$binding" "$src" "$cwd" $(( reload_budget - need )))$'\n'
out+="$(reload_files "$keep" "$binding" $(( reload_budget - $(bytes "$out") - 200 )))"$'\n'
if [ "$(bytes "$out")" -gt "$cut_over" ]; then
  out="$(printf '%s' "$out" | lines_within "$cut_to")"$'\n'"[Cut to stay under the hook output limit: read $(rel "$keep/$binding")/CONTEXT.md in full.]"
fi
printf '%s' "$out"
exit 0
