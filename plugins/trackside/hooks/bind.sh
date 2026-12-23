#!/usr/bin/env bash
# UserPromptSubmit: "/trackside:start <feature>/<track>" binds this chat to the track here, so the offer of the track's
# name is shown with this prompt; the start skill does the rest, and handles "off" and every other name. trackside never
# renames a chat on its own: this hook renames it only when the user replies "rename" to the offer. It passes on what
# changed for this chat since its last message: a track renamed or closed, new Inbox lines, a save the last turn owes,
# and the offer of a fresh chat when its context has grown.
. "$(dirname "$0")/lib.sh"

# A title the user gives a chat after it starts was seen (2026-11) to reach this hook before SessionStart sees it. After
# /clear, a chat with a title finds its track only by it. An unbound chat's title is left alone: other chats may share
# it, and the chat's own "off" already carries over.
if [ -n "$stitle" ] && [ "$stitle" != "$(cat "$st/seen-$sid" 2>/dev/null)" ]; then
  printf '%s\n' "$stitle" > "$st/seen-$sid"
  [ -z "$binding" ] || title_map "$keep" "$sid" "$binding"
fi
# The answer to the offer of a name (offer_name), at the first message after the user saw it: a message that is only
# "rename", in a few forms, takes it, and any other message keeps the chat's name. Either way the offer closes, so a
# "rename" said later about something else can't take it.
renamed=""
if [ -f "$st/rename-$sid" ] && [ -f "$st/rename-shown-$sid" ]; then
  answer=$(printf '%s' "$prompt" | tr 'A-Z' 'a-z' | tr -d '`*"' | sed -E 's/^[[:space:]]*((yes|ok|okay|sure)[,.!]*[[:space:]]+)?//; s/[[:space:].!,]*$//')
  case "$answer" in
    rename|"rename it"|"rename this chat"|"rename please"|"please rename"|"please rename it")
      renamed=$(cat "$st/rename-$sid")
      printf '%s\n' "$renamed" > "$st/seen-$sid"
      [ -z "$binding" ] || map_name "$keep" "$renamed" "$binding" ;;
  esac
  rm -f "${st:?}/rename-${sid:?}" "${st:?}/rename-shown-${sid:?}"
fi
# /trackside:skip-checks lets the reviews started in reply to the user's message begin despite a hold, so the next
# message ends it. Its script runs after this hook, so the message that asks for it isn't affected.
rm -f "${st:?}/skip-${sid:?}"
command_prompt=""
[[ "$prompt" != /trackside:* ]] || command_prompt=1
if [[ "$prompt" =~ ^/trackside:start[[:space:]]+([^[:space:]]+)([[:space:]]|$) ]] && [ "${BASH_REMATCH[1]}" != off ]; then
  before="$binding"
  if target=$(bind_chat "$keep" "$sid" "${BASH_REMATCH[1]}"); then
    binding="$target"
    unbound=""
    offer_name "$keep" "$sid" "$before" "$target"
  fi
fi
# The app can start a cleared chat without its title, so SessionStart found no track for it. The title arrives with
# the first message: rebind from it, and give the agent the reload it would have had, with STATE.md to read. Only at
# that first message, and not when the message is itself a /trackside:start, which binds or unbinds on its own.
rebound=""
notice=""
if [ -f "$st/pending-$sid" ] && [ -z "$binding$unbound" ] && [ -n "$stitle" ] && [[ "$prompt" != /trackside:start* ]]; then
  rb=$(chat_binding "$keep" "$sid" "$stitle")
  if [ -n "$rb" ] && [ "$rb" != off ]; then
    reload=$(jq -n -c --arg s "$sid" --arg t "$stitle" --arg c "$cwd" '{session_id: $s, source: "clear", session_title: $t, cwd: $c}' \
      | "$(dirname "$0")/load.sh" 2>/dev/null)
    inbox_seen "$keep" "$sid" "$rb"
    binding="$rb"
    files="$(rel "$keep/$rb")/STATE.md"
    starts_clean "$keep" "$rb" && files="$files and LESSONS.md"
    notice="trackside: this chat is bound to $rb."
    rebound="This chat is back on its track, $rb, by its name \"$stitle\": the app started it without its name, so this is the reload it would have had. Before you answer, read $files. Don't mention this unless the user asks."$'\n'"$reload"
    if [ "$(bytes "$rebound")" -gt "$cut_over" ]; then
      rebound="$(printf '%s' "$rebound" | lines_within "$cut_to")"$'\n'"[Cut to stay under the hook output limit: read $(rel "$keep/$rb")/CONTEXT.md in full.]"
    fi
  fi
fi
rm -f "${st:?}/pending-${sid:?}" "${st:?}/compacting-${sid:?}"
# An offer of a name from this prompt's /trackside:start, or from a fork's start (load.sh), is shown to the user once.
# The start skill's bind has the agent make its offer instead, in the line that says the chat is bound, since the turn
# that binds has no prompt left to show it at.
asked=""
if [ -s "$st/rename-$sid" ] && [ ! -f "$st/rename-shown-$sid" ]; then
  asked="trackside: $(offer_line "$keep" "$sid")"
  touch "$st/rename-shown-$sid"
fi
# What a rename or close of this chat's track (rename.sh, archive.sh) left for it: a line for the user and one for the
# agent, tab-separated.
told=""
if [ -s "$st/notice-$sid" ]; then
  notice="${notice:+$notice$'\n'}$(cut -f1 "$st/notice-$sid")"
  told=$(cut -f2- "$st/notice-$sid")
  rm -f "${st:?}/notice-${sid:?}"
fi
# Inbox lines another chat added since this one last read the track, so a decision handed over reaches a chat that's
# already working.
inbox=""
if [ -n "$binding" ] && [ -z "$rebound" ]; then
  new=$(inbox_new "$keep" "$sid" "$binding")
  [ -z "$new" ] || inbox="New in $binding's Inbox since this chat last read it:"$'\n'"$new"$'\n'"Take it into account where it affects the work, and fold it in at your next save."
fi
# A save the last turn ended without is asked for before this answer, never after the last one. A trackside command
# handles the track itself, so it gets neither this nor an offer of a fresh chat.
owed=""
if [ -n "$binding" ] && [ -z "$command_prompt" ] && [ -f "$st/owed-$sid" ] && [ -f "$st/dirty-$sid" ] && [ -z "$worktree" ]; then
  owed="The last turn's work isn't in $(rel "$keep/$binding")/STATE.md yet. Before you answer this message, update its Current and Next step, a line each, marked [verified] or [assumed], and record any decision made since where FEATURE.md says decisions go, in one edit each, without mentioning it in your reply."
  touch "$st/nudged-$sid"
fi
# A chat is offered a fresh one at most once each time it compacts: when its context nears the size at which it
# compacts (size_due), or when the judge (judge.sh) found its replies disagree with the track. A chat kept whole, or
# one in a worktree, which can't save, is never offered.
offer=""
warn=""
if [ -n "$binding" ] && [ -z "$command_prompt" ] && [ -z "$worktree" ] && [ ! -f "$st/whole-$sid" ]; then
  read -r tokens model point <<<"$(context_usage "$transcript")"
  if [[ "${point:-}" =~ ^[0-9]+$ ]] && [ "$point" -ge "$min_window" ] && [ -n "$model" ]; then
    old=$(cat "$st/limit-$model" 2>/dev/null); [[ "$old" =~ ^[0-9]+$ ]] || old=0
    [ "$point" -le "$old" ] || echo "$point" > "$st/limit-$model"
  fi
  c=$(compactions "$st" "$sid")
  due=""; [ "$(cat "$st/offered-$sid" 2>/dev/null)" = "$c" ] || due=1
  found=$(cat "$st/health-$sid" 2>/dev/null || true); rm -f "${st:?}/health-${sid:?}"
  fresh="once, in one line before the rest of your reply to this message, to clear this chat and continue the track: /trackside:fresh saves the track, then clears this chat, which reloads the track; /trackside:whole keeps this chat as it is with no more offers, for a chat to keep complete, such as for an audit; otherwise trackside asks again after the next compaction. Run neither unless the user asks."
  if [ -n "$found" ]; then
    # The agent doesn't always pass findings on, so the user is shown them, and the agent is told they were.
    warn="trackside's context check: this chat's recent replies disagree with $binding's files:"$'\n'"$found"$'\n'"If the chat got it wrong, /trackside:fresh saves the track, then clears this chat."
    offer="trackside's context check compared this chat's recent replies with the track's files and found the disagreements below. The user was just shown this list and the /trackside:fresh suggestion, so don't repeat either. Before the rest of your reply, act on each in a line: if a reply of yours was wrong, correct it; if the track looks out of date, say what you'd change in it and ask before editing it, since it holds decisions the user made."$'\n'"$found"
  elif [ -n "$due" ] && size_due "$st" "$sid" "${tokens:-}" "${model:-}" "${point:-}"; then
    if [[ "${tokens:-}" =~ ^[0-9]+$ ]] && [ "$tokens" -gt 0 ]; then
      offer="This chat's context is about $((tokens / 1000))K tokens"
      cp=$(compact_point "$st" "$model" "${point:-}")
      [[ "$cp" =~ ^[1-9][0-9]*$ ]] && offer+=", $((tokens * 100 / cp))% of the $((cp / 1000))K at which it compacts"
      [ "$c" = 0 ] || offer+=", and it has compacted $c time(s)"
    else
      offer="This chat has compacted $c time(s)"
    fi
    offer+=". Offer $fresh"
  fi
  [ -z "$offer" ] || [ -z "$due" ] || echo "$c" > "$st/offered-$sid"
fi
context="$rebound"
add_context() { [ -z "$1" ] || context="${context:+$context$'\n'}$1"; }
add_context "$told"
[ -z "$renamed" ] || add_context "The user's message \"rename\" answered trackside's offer, so this chat is now named \"$renamed\". Confirm it in a few words."
add_context "$inbox"
add_context "$owed"
add_context "$offer"
# A name the chat took from trackside follows its track's rename (rename.sh). Only a hook can rename a chat, so the
# script leaves the new name here for the next prompt.
title=""
if [ -s "$st/title-$sid" ]; then
  title=$(cat "$st/title-$sid")
  printf '%s\n' "$title" > "$st/seen-$sid"
  [ -z "$binding" ] || map_name "$keep" "$title" "$binding"
  notice="${notice:+$notice$'\n'}trackside: this chat's name follows its track's new name: \"$title\"."
fi
[ -z "$renamed" ] || title="$renamed"
rm -f "${st:?}/title-${sid:?}"
[ -z "$asked" ] || notice="${notice:+$notice$'\n'}$asked"
[ -n "$title$context$notice" ] || exit 0
[ -z "$notice" ] || warn="$notice${warn:+$'\n'$warn}"
jq -n --arg t "$title" --arg c "$context" --arg w "$warn" \
  '(if $w != "" then {systemMessage: $w} else {} end) + {hookSpecificOutput: ({hookEventName: "UserPromptSubmit"} + (if $t != "" then {sessionTitle: $t} else {} end) + (if $c != "" then {additionalContext: $c} else {} end))}'
exit 0
