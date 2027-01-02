#!/usr/bin/env bash
# Runs the trackside hooks against simulated hook inputs in a scratch project. Usage: bash tests/hooks.test.sh
set -uo pipefail
H="$(cd "$(dirname "$0")/../plugins/trackside" && pwd)"
R=$(mktemp -d "${TMPDIR:-/tmp}/trackside-test.XXXXXX")
# On Windows the temp folder can have two names, /tmp and one under /c/Users, when its Windows path is a short one
# (RUNNER~1). A C:\ path comes back as the second, so the tests use the name that a trip through Windows gives.
if command -v cygpath >/dev/null; then R=$(cd "$(cygpath -m -l "$R")" && pwd) || exit 1; fi
trap 'rm -rf "$R"' EXIT
export CLAUDE_PROJECT_DIR="$R"
# Settings and git configuration from the machine running the tests don't apply, its global ignore file included.
unset ${!TRACKSIDE_@} COMPACT_LIMIT CLAUDE_CODE_AUTO_COMPACT_WINDOW CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_HOST_SESSION_ID CLAUDE_PID
export XDG_CONFIG_HOME="$R/no-config" CLAUDE_CONFIG_DIR="$R/no-config" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
K="$R/.trackside"
st="$K/.state"
pass=0; fail=0
# ok <what> <check>: with SHOW set, a failed check also prints the start of $out.
ok() { if eval "$2"; then pass=$((pass + 1)); echo "PASS $1"; else fail=$((fail + 1)); echo "FAIL $1"; [ -z "${SHOW:-}" ] || printf '%s\n' "${out:-}" | head -c 2500 | sed 's/^/    | /'; fi; }
# What differs on Windows, where the tests run in Git Bash. A hook gets its session's process id from Claude Code in
# CLAUDE_PID there, and from its parent elsewhere, so own_pid gives CLAUDE_PID the Windows id of the shell that runs the
# hook. Git Bash's ln -s copies, so a folder's link is a junction, and a program's is a script that starts the program.
case "${OSTYPE:-}" in msys*|cygwin*) win=1 ;; *) win="" ;; esac
own_pid() { [ -z "$win" ] || { read -r CLAUDE_PID < "/proc/$BASHPID/winpid"; export CLAUDE_PID; }; }
# jq for Windows ends its lines with \r\n unless told not to, as the scripts tell it (common.sh).
[ -z "$win" ] || jq() { command jq -b "$@"; }
own_pid
me=${CLAUDE_PID:-$$}
started() { (. "$H/scripts/common.sh"; proc_started "$1"); }
link_dir() { if [ -n "$win" ]; then MSYS_NO_PATHCONV=1 cmd.exe /c mklink /J "$(cygpath -w "$2")" "$(cygpath -w "$1")" >/dev/null; else ln -s "$1" "$2"; fi; }
link_programs() {
  local d="$1" c p; shift
  for c in "$@"; do
    p=$(command -v "$c")
    if [ -n "$win" ]; then printf '#!/bin/sh\nexec "%s" "$@"\n' "$p" > "$d/$c"; chmod +x "$d/$c"; else ln -s "$p" "$d/$c"; fi
  done
}
hook() { own_pid; printf '%s' "$2" | "$H/hooks/$1.sh"; [ "$1" != load ] || printf '%s' "$2" | "$H/hooks/load-state.sh"; }
q() { git -C "$1" "${@:2}" >/dev/null 2>&1; }
bound() { cat "$st/track-$1" 2>/dev/null; }
# A track's unsaved-work note: nd <track> is its folder; note_add <track> <session> <-|ended> [seconds] [kinds] writes a
# chat's line in it, and note_has <track> <session> says whether the chat has one.
nd() { printf '%s/unsaved-%s@%s' "$st" "${1%%/*}" "${1#*/}"; }
note_add() { mkdir -p "$(nd "$1")"; printf '2026-11-01 10:00\t%s\t%s\t%s\t%s\n' "$2" "$3" "${4:-$(date +%s)}" "${5:-edit}" > "$(nd "$1")/$2"; }
note_has() { [ -f "$(nd "$1")/$2" ]; }

# A project with two repos and two features: "shop" (two tracks) and "solo" (one track).
for r in api web; do
  mkdir -p "$R/$r"; q "$R/$r" init -b main; q "$R/$r" -c user.name=t -c user.email=t@example.com commit --allow-empty -m "start $r"
done
mkdir -p "$K/shop/tickets" "$K/shop/research" "$K/solo/main"
printf '# Feature: shop\n\n**Repos:** api, web\n\n**Read on start:**\n- DIGEST.md\n' > "$K/shop/FEATURE.md"
printf '# Feature: solo\n' > "$K/solo/FEATURE.md"
printf '# Track: shop/tickets\n**Goal:** ship tickets\n' > "$K/shop/tickets/CONTEXT.md"
state() { printf '# State: %s\n\n## Inbox\n\n## Current\n<!-- comment -->\n- Ticket: %s\n\n## Next step\n- %s\n\n## Done log\n' "$1" "$2" "$3"; }
state shop/tickets "T-7 checkout fix" "edit api/cart.js applyDiscount" > "$K/shop/tickets/STATE.md"
state shop/research "pricing question" "read the vendor docs" > "$K/shop/research/STATE.md"
state solo/main "none" "none" > "$K/solo/main/STATE.md"

echo "--- no trackside folder"
E=$(mktemp -d "${TMPDIR:-/tmp}/trackside-empty.XXXXXX")
for h in bind load track stop; do
  out=$(printf '{"session_id":"s1","prompt":"/trackside:start shop/tickets","source":"startup"}' | CLAUDE_PROJECT_DIR="$E" "$H/hooks/$h.sh"; echo "exit=$?")
  ok "$h is silent without a trackside folder" '[ "$out" = "exit=0" ] && [ ! -e "$E/.trackside" ]'
done
rm -rf "$E"

echo "--- binding"
out=$(hook load '{"session_id":"s1","source":"startup"}')
ok "unbound chat lists tracks with their current work" '[[ "$out" == *"No track is bound"* && "$out" == *"shop/tickets: Ticket: T-7 checkout fix"* && "$out" == *"solo/main"* ]]'
ok "and tells the agent to bind on its own when one track clearly fits, for real work only" '[[ "$out" == *"starts work"* && "$out" == *"not a quick question"* && "$out" == *"if one track clearly fits it"* && "$out" == *"bind the chat to it right away"* ]]'
ok "to ask only when more than one could fit, and to create a track only once the user agrees" '[[ "$out" == *"If more than one track could fit, ask once which"* && "$out" == *"offer once to create a track, and create it only after the user agrees"* && "$out" == *"once the user unbinds it or turns a track down"* ]]'
X=$(mktemp -d "${TMPDIR:-/tmp}/trackside-none.XXXXXX"); mkdir -p "$X/.trackside"
out=$(printf '{"session_id":"x1","source":"startup"}' | CLAUDE_PROJECT_DIR="$X" "$H/hooks/load.sh")
ok "a trackside folder with no tracks yet still offers to create one" '[[ "$out" == *"offer once to create a track"* && "$out" != *"Tracks, their"* ]]'
rm -rf "$X"
ok "the state folder ignores itself in git" '[ "$(cat "$st/.gitignore")" = "*" ]'
out=$(hook bind '{"session_id":"s1","prompt":"/trackside:start shop/tickets"}')
ok "a typed start renames nothing, and shows the user the offer of the track's name" '[ "$(jq -r ".hookSpecificOutput.sessionTitle // empty" <<<"$out")" = "" ] && [[ "$(jq -r ".systemMessage // empty" <<<"$out")" == "trackside: reply rename to name this chat \"shop/tickets"*"Otherwise it keeps its name." ]] && [[ "$(cat "$st/rename-s1")" == shop/tickets* ]] && [[ "$out" != *"additionalContext"*"rename"* ]]'
ok "bind records the binding" '[ "$(cat "$st/track-s1")" = shop/tickets ]'
out=$(hook bind '{"session_id":"s2x","prompt":"/start shop/research"}')
ok "a bare /start, which may be another plugin's command, doesn't bind" '[ ! -f "$st/track-s2x" ]'
out=$(hook bind '{"session_id":"s2","prompt":"/trackside:start shop/research"}')
ok "the full command does" '[ "$(cat "$st/track-s2" 2>/dev/null)" = shop/research ]'
for p in "/trackside:start solo" "/trackside:start research" "/trackside:start main" "/trackside:start research fix the totals"; do
  hook bind "{\"session_id\":\"r1\",\"prompt\":\"$p\"}" >/dev/null
  ok "a bare name doesn't bind, even when one track has it: ${p#/trackside:start }" '[ ! -f "$st/track-r1" ]'
done
hook bind '{"session_id":"s3","prompt":"/trackside:start solo/main"}' >/dev/null
out=$(bash "$H/scripts/status.sh" "$R")
ok "the listing gives each track's full start command" '[[ "$out" == *"shop/tickets: Ticket: T-7 checkout fix (start: /trackside:start shop/tickets)"* && "$out" == *"(start: /trackside:start solo/main)"* ]]'
out=$(hook bind '{"session_id":"s8","prompt":"/trackside:start shop/tickets and continue"}')
ok "words after the track are fine" '[ "$(cat "$st/track-s8" 2>/dev/null)" = shop/tickets ]'; rm -f "$st/track-s8"

echo "--- rebinding at the first message"
(. "$H/scripts/common.sh"; map_name "$K" "My research chat" shop/research; map_name "$K" "Left alone" off)
hook load '{"session_id":"rb1","source":"startup"}' >/dev/null
ok "a chat that starts unbound is marked for one rebind at its first message" '[ -f "$st/pending-rb1" ]'
for s in rb2 rb3 rb4 rb5 rb6; do touch "$st/pending-$s"; done
out=$(hook bind '{"session_id":"rb1","prompt":"continue","session_title":"My research chat"}')
ok "a chat that started unbound is put back on its track from its name at the first message" '[ "$(cat "$st/track-rb1" 2>/dev/null)" = shop/research ] && [[ "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" == "This chat is back on its track, shop/research, by its name \"My research chat\": the app started it without its name, so this is the reload it would have had. Before you answer, read .trackside/shop/research/STATE.md. Don'"'"'t mention this unless the user asks."*"Active track: shop/research"* ]] && [ ! -f "$st/pending-rb1" ]'
ok "and the user is shown which track, before any warning" '[ "$(jq -r .systemMessage <<<"$out")" = "trackside: this chat is bound to shop/research." ]'
out=$(hook bind '{"session_id":"rb2","prompt":"go on","session_title":"shop/tickets"}')
ok "so is one named after its track" '[ "$(cat "$st/track-rb2" 2>/dev/null)" = shop/tickets ]'
out=$(hook bind '{"session_id":"rb3","prompt":"hi","session_title":"Left alone"}')
ok "not a chat whose name the user unbound" '[ ! -f "$st/track-rb3" ] && [ -z "$out" ]'
out=$(hook bind '{"session_id":"rb4","prompt":"hi","session_title":"shop/tickets (unbound)"}')
ok "nor one titled as unbound" '[ ! -f "$st/track-rb4" ]'
out=$(hook bind '{"session_id":"rb5","prompt":"hi","session_title":"Something else"}')
ok "nor one whose name trackside doesn't know" '[ ! -f "$st/track-rb5" ] && [ -z "$out" ]'
printf 'shop/research\n' > "$st/track-rb6"
out=$(hook bind '{"session_id":"rb6","prompt":"hi","session_title":"shop/tickets"}')
ok "and a chat already on a track stays there" '[ "$(cat "$st/track-rb6")" = shop/research ] && [[ "$out" != *"back on its track"* ]]'
out=$(hook bind '{"session_id":"rb7","prompt":"hi","session_title":"shop/tickets"}')
ok "only at the first message after an unbound start: a later unbound chat isn't rebound" '[ ! -f "$st/track-rb7" ] && [ -z "$out" ]'
hook bind '{"session_id":"rb8","prompt":"/trackside:start shop/tickets"}' >/dev/null
bash "$H/scripts/bind.sh" "$R" rb8 off >/dev/null
out=$(hook bind '{"session_id":"rb8","prompt":"thanks","session_title":"shop/tickets"}')
ok "so a chat unbound by asking in words stays unbound while the app still shows the track as its title" '[ "$(bound rb8)" = off ] && [[ "$out" != *"back on its track"* ]]'
note_add shop/research gone ended; touch "$st/pending-rb9"
out=$(hook bind '{"session_id":"rb9","prompt":"go on","session_title":"My research chat"}')
ok "the rebound chat gets the whole reload, such as the gap a chat that ended left" '[[ "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" == *"The last chat on this track left off on 2026-11-01 10:00"* ]] && [ -f "$st/gap-rb9" ]'
rm -rf "$(nd shop/research)"; touch "$st/pending-rb10"
out=$(hook bind '{"session_id":"rb10","prompt":"/trackside:start off","session_title":"My research chat"}')
ok "a first message that is /trackside:start itself isn't rebound first" '[ ! -f "$st/track-rb10" ] && [[ "$out" != *"back on its track"* ]]'
hook load '{"session_id":"rb11","source":"compact"}' >/dev/null
ok "a compaction or resume of an unbound chat doesn't mark it for a rebind" '[ ! -f "$st/pending-rb11" ]'
hook bind '{"session_id":"rb12","prompt":"/trackside:start shop/research"}' >/dev/null; bash "$H/scripts/bind.sh" "$R" rb12 off >/dev/null
hook load '{"session_id":"rb12","source":"compact","session_title":"shop/research"}' >/dev/null
hook bind '{"session_id":"rb12","prompt":"go on","session_title":"shop/research"}' >/dev/null
ok "a chat unbound in words stays unbound through a compaction while the app still shows the track as its title" '[ "$(bound rb12)" = off ]'
bash "$H/scripts/bind.sh" "$R" rb12 shop/research >/dev/null
ok "binding it again clears that" '[ ! -f "$st/unbound-rb12" ] && [ "$(cat "$st/track-rb12")" = shop/research ]'
rm -f "${st:?}"/*-rb[0-9] "${st:?}"/*-rb1[0-9]
(. "$H/scripts/common.sh"; rm -f "$(name_file "$K" "My research chat")" "$(name_file "$K" "Left alone")" "$(name_file "$K" "shop/tickets")")

echo "--- binding from the start skill"
out=$(bash "$H/scripts/bind.sh" "$R" b1 shop/research)
ok "the bind script binds a full name, and has the agent make the offer of the track's name in its line that says so" '[ "$(head -1 <<<"$out")" = "Bound this chat to shop/research." ] && [[ "$(sed -n 2p <<<"$out")" == "Add to the line that tells the user the chat is bound, in these words: reply rename to name this chat \"shop/research"*"Don'"'"'t rename the chat yourself." ]] && [ -f "$st/rename-shown-b1" ]'
out=$(hook bind '{"session_id":"b1","prompt":"yes, go ahead"}')
ok "a reply other than rename keeps the chat's name, and closes the offer" '[ -z "$out" ] && [ ! -f "$st/rename-b1" ] && [ ! -f "$st/title-b1" ]'
out=$(hook bind '{"session_id":"b1","prompt":"Yes, rename it."}')
ok "so a later rename, said about something else, can't take it" '[ "$(jq -r ".hookSpecificOutput.sessionTitle // empty" <<<"$out")" = "" ]'
bash "$H/scripts/bind.sh" "$R" b1 shop/research >/dev/null
ok "binding the same track again neither renames the chat nor offers again" '[ ! -f "$st/title-b1" ] && [ ! -f "$st/rename-b1" ]'
out=$(hook bind '{"session_id":"b2","prompt":"/trackside:start shop/tickets"}'); bash "$H/scripts/bind.sh" "$R" b2 shop/tickets >/dev/null
ok "after a typed /trackside:start, the skill's bind is a no-op" '[ "$(cat "$st/track-b2")" = shop/tickets ] && [ ! -f "$st/title-b2" ]'
for a in "b1 shop" "b1 research" "b1 nope" "b1 ../shop/tickets" "b1 shop/tickets/extra" '${CLAUDE_SESSION_ID} shop/research' "b3"; do
  out=$(bash "$H/scripts/bind.sh" "$R" $a 2>&1; echo "exit=$?")
  ok "the bind script refuses: $a" '[[ "$out" == *"exit=1"* ]] && [ "$(cat "$st/track-b1")" = shop/research ] && [ ! -f "$st/track-b3" ]'
done
touch "$st/dirty-b2"
out=$(hook bind '{"session_id":"b2","prompt":"/trackside:start shop/research"}')
ok "a typed switch with unsaved work doesn't rebind" '[ -z "$out" ] && [ "$(cat "$st/track-b2")" = shop/tickets ]'
out=$(bash "$H/scripts/bind.sh" "$R" b2 shop/research 2>&1; echo "exit=$?")
ok "and the bind script says to save it there first" '[[ "$out" == *"unsaved work on shop/tickets. Save it there first"* && "$out" == *"exit=2"* ]] && [ "$(cat "$st/track-b2")" = shop/tickets ]'
note_add shop/tickets b2 -; touch "$st/owed-b2"
out=$(bash "$H/scripts/bind.sh" "$R" b2 shop/research move)
ok "with move, the save skill switches it anyway, its unsaved work going along" '[ "$(head -1 <<<"$out")" = "Bound this chat to shop/research." ] && [ "$(cat "$st/track-b2")" = shop/research ] && [ -f "$st/dirty-b2" ] && [ ! -f "$st/owed-b2" ]'
ok "and the old track's note about that work goes" '! note_has shop/tickets b2'
note_add shop/research other -
bash "$H/scripts/bind.sh" "$R" b2 shop/tickets move >/dev/null
ok "while another chat's note stays" 'note_has shop/research other'
rm -rf "$(nd shop/research)"; printf 'shop/tickets\n' > "$st/track-b2"; rm -f "$st/title-b2"
rm -f "$st/dirty-b2"
out=$(bash "$H/scripts/bind.sh" "$R" b2 shop/research)
ok "once it's saved, the chat switches" '[ "$(head -1 <<<"$out")" = "Bound this chat to shop/research." ] && [ ! -f "$st/title-b2" ]'
ok "and the agent is told what every chat on the track is told" '[[ "$out" == *"What trackside tells every chat on this track:"*"Active track: shop/research"*"Before your first reply, read the files FEATURE.md and CONTEXT.md list under"* ]]'
touch "$st/dirty-b2"
out=$(bash "$H/scripts/bind.sh" "$R" b2 off)
ok "off unbinds the chat and says its unsaved work wasn't saved" '[ "$(bound b2)" = off ] && [ ! -f "$st/dirty-b2" ] && [ "$out" = "Unbound this chat from shop/research. Its work since the last save wasn'"'"'t saved there." ]'
out=$(hook bind '{"session_id":"b2","prompt":"ok"}')
ok "unbinding renames nothing" '[ "$(jq -r ".hookSpecificOutput.sessionTitle // empty" <<<"$out")" = "" ]'
out=$(hook end '{"session_id":"b2","reason":"clear"}' >/dev/null; hook load '{"session_id":"b10","source":"clear"}')
ok "a /clear hands the unbinding to the chat it starts, in the same process, which isn't bound on its own" '[ "$(bound b10)" = off ] && [[ "$out" == *"The user unbound this chat from its track, so don'"'"'t bind it on your own"* ]]'
rm -f "${st:?}"/cleared-*
out=$(hook load '{"session_id":"b9","source":"clear","session_title":"shop/research (unbound)"}')
ok "a cleared chat with that title stays unbound, and isn't bound on its own" '[ "$(bound b9)" = off ] && [[ "$out" == *"No track is bound"* && "$out" == *"The user unbound this chat from its track, so don'"'"'t bind it on your own"* && "$out" != *"bind the chat to it right away"* ]]'
out=$(bash "$H/scripts/bind.sh" "$R" b2 off)
ok "off on an unbound chat says so" '[ "$out" = "This chat isn'"'"'t bound to a track, and trackside won'"'"'t bind it on its own." ]'
hook bind '{"session_id":"b4","prompt":"/trackside:start shop/tickets"}' >/dev/null
touch "$st/dirty-b4" "$st/owed-b4"
out=$(hook bind '{"session_id":"b4","prompt":"/trackside:start off"}')
ok "a typed /trackside:start off is left to the start skill, with no save asked for first and nothing renamed" '[ "$(bound b4)" = shop/tickets ] && [[ "$out" != *"isn'"'"'t in"* ]] && [ "$(jq -r ".hookSpecificOutput.sessionTitle // empty" <<<"$out")" = "" ]'
out=$(bash "$H/scripts/bind.sh" "$R" b4 off)
ok "whose bind script unbinds it" '[ "$(bound b4)" = off ] && [ "$out" = "Unbound this chat from shop/tickets. Its work since the last save wasn'"'"'t saved there." ]'
B=$(mktemp -d "${TMPDIR:-/tmp}/trackside-nojq.XXXXXX")
link_programs "$B" dirname mkdir cat basename wc tr rm grep sed head touch awk find sort cut paste date cksum mktemp mv ls
out=$(PATH="$B" /bin/bash "$H/scripts/bind.sh" "$R" j1 shop/research)
ok "without jq, binding says trackside's hooks are off" '[[ "$out" == *"Bound this chat to shop/research."* && "$out" == *"jq isn'"'"'t installed"* ]]'
out=$(bash "$H/scripts/bind.sh" "$R" j2 shop/research)
ok "with jq it doesn't" '[[ "$out" != *jq* ]]'
rm -rf "$B"; rm -f "$st/track-b1" "$st/track-b2" "$st/track-j1" "$st/track-j2" "$st"/title-*
ok "the agent can run every skill but skip-checks, close included, when the user asks" '[ "$(grep -l "disable-model-invocation" "$H"/skills/*/SKILL.md)" = "$H/skills/skip-checks/SKILL.md" ] && grep -q "asks in words to close one; never on your own" "$H/skills/close/SKILL.md"'
for p in "/trackside:start shop" "/trackside:start shop/nope" "/trackside:start ../shop/tickets" "/trackside:start .state/x" "hello /trackside:start shop/tickets" "/trackside:startshop/tickets" "/trackside:start shop/tickets/extra"; do
  out=$(hook bind "{\"session_id\":\"s4\",\"prompt\":\"$p\"}")
  ok "no binding for: $p" '[ -z "$out" ] && [ ! -f "$st/track-s4" ]'
done

echo "--- loading"
out=$(hook load '{"session_id":"s1","source":"resume"}')
ok "bound chat loads feature, context and state" '[[ "$out" == *"Active track: shop/tickets"* && "$out" == *"**Repos:** api, web"* && "$out" == *"ship tickets"* && "$out" == *"T-7 checkout fix"* ]]'
ok "it gives the full command that starts the track in a new chat" '[[ "$out" == *"Active track: shop/tickets (a new chat starts it with /trackside:start shop/tickets)"* ]]'
ok "it asks for decisions to be recorded when they're made" '[[ "$out" == *"Record each decision as soon as it'"'"'s made"* ]]'
ok "without a stamp it says nothing was checked against git" '[[ "$out" == *"No git stamp yet"* ]]'
ok "no compaction notes on resume" '[[ "$out" != *compacted* ]]'

echo "--- the current track"
out=$(bash "$H/scripts/current.sh" "$R" s1)
ok "current shows this chat's track, its current work, next step and start command" '[[ "$out" == *"This chat is on shop/tickets. A new chat starts it with /trackside:start shop/tickets."* && "$out" == *"Current: Ticket: T-7 checkout fix"* && "$out" == *"Next step: edit api/cart.js applyDiscount"* ]]'
out=$(bash "$H/scripts/current.sh" "$R" nobody)
ok "an unbound chat is told so, with the tracks to pick from" '[[ "$out" == *"This chat isn'"'"'t bound to a track."* && "$out" == *"- shop/research:"* ]]'
out=$(bash "$H/scripts/current.sh" "$R" "../x" 2>&1; echo "exit=$?")
ok "current refuses a bad session id" '[[ "$out" == *"exit=1"* ]]'
out=$(hook load '{"session_id":"s1","source":"resume"}')
ok "a bound chat is told a track may be called a workspace" '[[ "$out" == *"The user may call a track a workspace; /trackside:current shows this one."* ]]'
out=$(hook load '{"session_id":"nobody","source":"startup"}')
ok "so is an unbound one" '[[ "$out" == *"The user may call a track a workspace."* ]]'
ok "every skill about tracks mentions the word workspace" '[ -z "$(grep -L "workspace" "$H"/skills/{start,current,list,rename,close,save,next,done}/SKILL.md)" ]'

echo "--- chats the user named"
nf() { (. "$H/scripts/common.sh"; name_file "$K" "$1"); }
hook load '{"session_id":"u1","source":"startup","session_title":"Discount totals bug"}' >/dev/null
ok "trackside records the name a user gave a chat" '[ "$(cat "$st/seen-u1")" = "Discount totals bug" ]'
out=$(hook bind '{"session_id":"u1","prompt":"/trackside:start shop/tickets"}')
ok "binding it keeps that name, offers the track's, and remembers its track" '[ "$(jq -r ".hookSpecificOutput.sessionTitle // empty" <<<"$out")" = "" ] && [[ "$(jq -r ".systemMessage // empty" <<<"$out")" == *"reply rename to name this chat"* ]] && [ "$(cat "$st/track-u1")" = shop/tickets ] && [ "$(cat "$(nf "Discount totals bug")")" = shop/tickets ]'
out=$(hook load '{"session_id":"u2","source":"clear","session_title":"Discount totals bug"}')
ok "after /clear the same name finds the track again" '[[ "$out" == *"Active track: shop/tickets"* ]] && [ "$(cat "$st/track-u2")" = shop/tickets ]'
hook load '{"session_id":"u3","source":"resume","session_title":"shop/research"}' >/dev/null
ok "a chat titled with a track's name starts on that track" '[ "$(cat "$st/track-u3")" = shop/research ]'
hook load '{"session_id":"u4","source":"startup","session_title":"My review"}' >/dev/null
bash "$H/scripts/bind.sh" "$R" u4 shop/research >/dev/null
ok "the start skill's bind keeps a named chat's name too" '[ ! -f "$st/title-u4" ] && [ "$(cat "$(nf "My review")")" = shop/research ]'
out=$(bash "$H/scripts/bind.sh" "$R" u1 off)
ok "unbinding a named chat keeps its name and remembers it was unbound" '[ "$(bound u1)" = off ] && [ "$(cat "$(nf "Discount totals bug")")" = off ]'
out=$(hook load '{"session_id":"u5","source":"clear","session_title":"Discount totals bug"}')
ok "so after /clear it stays unbound and isn't bound on its own" '[ "$(bound u5)" = off ] && [[ "$out" == *"The user unbound this chat from its track"* && "$out" != *"bind the chat to it right away"* ]]'
bash "$H/scripts/bind.sh" "$R" u4 off >/dev/null
ok "the start skill's off on a named chat remembers it too" '[ "$(bound u4)" = off ] && [ ! -f "$st/title-u4" ] && [ "$(cat "$(nf "My review")")" = off ]'
bash "$H/scripts/bind.sh" "$R" u4 shop/research >/dev/null
ok "binding it again replaces that" '[ "$(cat "$(nf "My review")")" = shop/research ]'
hook load '{"session_id":"u6","source":"startup","session_title":"PR 12"}' >/dev/null
bash "$H/scripts/bind.sh" "$R" u6 shop/research >/dev/null
hook bind '{"session_id":"u6","prompt":"go on","session_title":"CR: PR 12"}' >/dev/null
out=$(hook load '{"session_id":"u7","source":"clear","session_title":"CR: PR 12"}')
ok "a bound chat renamed later finds its track by the new name after /clear" '[ "$(cat "$st/track-u7" 2>/dev/null)" = shop/research ]'
hook bind '{"session_id":"u8","prompt":"hi","session_title":"Loose chat"}' >/dev/null
ok "renaming an unbound chat remembers no track for the name" '[ ! -f "$(nf "Loose chat")" ]'
rm -f "$st"/track-u2 "$st"/track-u3 "$st"/track-u4 "$st"/track-u6 "$st"/track-u7
echo "--- offering a chat its track's name, and /clear"
mkdir -p "$K/nm/one" "$K/nm/two"; printf '# Feature: nm\n\n**Repos:** api\n' > "$K/nm/FEATURE.md"
for t in one two; do printf '# Track: nm/%s\n**Goal:** g\n' "$t" > "$K/nm/$t/CONTEXT.md"; printf '# State\n\n## Current\n- x\n\n## Next step\n- y\n' > "$K/nm/$t/STATE.md"; done
out=$(hook bind '{"session_id":"nm1","prompt":"/trackside:start nm/one"}')
ok "the first bind of a chat offers it the track's name" '[ "$(cat "$st/rename-nm1")" = nm/one ]'
out=$(hook bind '{"session_id":"nm1","prompt":"Rename."}')
ok "replying rename names the chat after its track" '[ "$(jq -r .hookSpecificOutput.sessionTitle <<<"$out")" = nm/one ] && [[ "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" == *"so this chat is now named \"nm/one\". Confirm it in a few words."* ]] && [ "$(cat "$st/seen-nm1")" = nm/one ] && [ ! -f "$st/rename-nm1" ]'
hook bind '{"session_id":"nm0","prompt":"/trackside:start nm/one"}' >/dev/null; hook bind '{"session_id":"nm0","prompt":"go on"}' >/dev/null
out=$(bash "$H/scripts/bind.sh" "$R" nm2 nm/one)
ok "the next chat on the track is offered the next number, since a chat has the name, and one that declined doesn't count" '[ "$(cat "$st/rename-nm2")" = "nm/one · 2" ]'
out=$(hook bind '{"session_id":"nm2","prompt":"rename"}')
ok "and takes it on rename, remembering the track for that name" '[ "$(jq -r .hookSpecificOutput.sessionTitle <<<"$out")" = "nm/one · 2" ] && [ "$(cat "$(nf "nm/one · 2")")" = nm/one ]'
out=$(bash "$H/scripts/bind.sh" "$R" nm3 nm/one)
ok "a third is offered 3" '[ "$(cat "$st/rename-nm3")" = "nm/one · 3" ]'
out=$(hook bind '{"session_id":"nm3","prompt":"Yes, and fix the tests"}')
ok "any other reply keeps the chat's name, and closes the offer" '[ "$(jq -r ".hookSpecificOutput.sessionTitle // empty" <<<"$out")" = "" ] && [ ! -f "$st/rename-nm3" ]'
out=$(bash "$H/scripts/bind.sh" "$R" nm3 nm/one)
ok "and binding the same track again doesn't offer it again" '[ "$(head -1 <<<"$out")" = "Bound this chat to nm/one." ] && [[ "$out" != *"reply rename"* ]]'
out=$(hook bind '{"session_id":"nm3","prompt":"/trackside:start nm/one"}')
ok "not even by a typed start" '[[ "$out" != *"reply rename"* ]]'
out=$(hook end '{"session_id":"nm3","reason":"clear"}' >/dev/null; hook load '{"session_id":"nm4","source":"clear"}')
ok "a /clear hands the track to the chat it starts, in the same process, even without a name" '[ "$(cat "$st/track-nm4" 2>/dev/null)" = nm/one ] && [[ "$out" == *"Active track: nm/one"* ]] && [ -f "$st/name-asked-nm4" ]'
out=$(bash "$H/scripts/bind.sh" "$R" nm4 nm/one)
ok "so the cleared chat isn't offered the name again" '[ "$(head -1 <<<"$out")" = "Bound this chat to nm/one." ] && [[ "$out" != *"reply rename"* ]]'
out=$(hook end '{"session_id":"nm4","reason":"clear"}' >/dev/null; printf '%s' '{"session_id":"nm5","source":"clear"}' | "$H/hooks/notice.sh")
ok "and the user is shown its track" '[ "$(jq -r .systemMessage <<<"$out")" = "trackside: this chat is bound to nm/one." ]'
out=$(hook end '{"session_id":"nm4","reason":"clear"}' >/dev/null; touch -t 202001010000 "$st"/cleared-*; hook load '{"session_id":"nm6","source":"clear"}')
ok "a note over a minute old applies to no chat" '[ ! -f "$st/track-nm6" ]'
rm -f "${st:?}"/cleared-*
out=$(hook end '{"session_id":"nm-none","reason":"clear"}' >/dev/null; ls "$st"/cleared-* 2>/dev/null)
ok "a clear of a chat on no track leaves no note" '[ -z "$out" ]'
printf 'nm/one\n' > "$st/track-nm7"; printf 'nm/one · 5\n' > "$st/seen-nm7"; printf 'nm/one\n' > "$st/name-asked-nm7"
out=$(bash "$H/scripts/bind.sh" "$R" nm7 nm/two)
ok "a chat still named after the track it leaves is offered the new track's name" '[ "$(cat "$st/rename-nm7")" = nm/two ]'
printf 'off\n' > "$st/track-nm8"; printf 'nm/one · 6\n' > "$st/seen-nm8"; printf 'nm/one\n' > "$st/name-asked-nm8"
out=$(bash "$H/scripts/bind.sh" "$R" nm8 nm/two)
ok "so is one that was unbound in between, numbered since the chat before still has nm/two on offer" '[ "$(cat "$st/rename-nm8")" = "nm/two · 2" ]'
printf 'My notes\n' > "$st/seen-nm9"; printf 'nm/one\n' > "$st/name-asked-nm9"
out=$(bash "$H/scripts/bind.sh" "$R" nm9 nm/two)
ok "but not one with a name of its own" '[ "$(head -1 <<<"$out")" = "Bound this chat to nm/two." ] && [[ "$out" != *"reply rename"* ]]'
hook bind '{"session_id":"nm7","prompt":"no thanks"}' >/dev/null; bash "$H/scripts/bind.sh" "$R" nm7 off >/dev/null
out=$(bash "$H/scripts/bind.sh" "$R" nm7 nm/two)
ok "a track whose name the chat declined isn't offered again" '[ "$(head -1 <<<"$out")" = "Bound this chat to nm/two." ] && [[ "$out" != *"reply rename"* ]] && [ ! -f "$st/rename-nm7" ]'
hook bind '{"session_id":"nm10","prompt":"/trackside:start nm/two"}' >/dev/null
hook bind '{"session_id":"nm10","prompt":"/trackside:start off"}' >/dev/null; bash "$H/scripts/bind.sh" "$R" nm10 off >/dev/null
out=$(hook bind '{"session_id":"nm10","prompt":"rename"}')
ok "the next message closes an open offer, so a later rename names nothing" '[ "$(jq -r ".hookSpecificOutput.sessionTitle // empty" <<<"$out")" = "" ] && [ ! -f "$st/rename-nm10" ]'
bash "$H/scripts/bind.sh" "$R" nm1 off >/dev/null
out=$(hook load '{"session_id":"nm11","source":"fork","session_title":"nm/one"}')
ok "a chat that took a track's name and left it keeps its forks off that track" '[ "$(bound nm11)" = off ] && [[ "$out" == *"The user unbound this chat"* ]]'
hook load '{"session_id":"nm12","source":"fork","session_title":"nm/one · 2"}' >/dev/null
out=$(hook bind '{"session_id":"nm12","prompt":"go on","session_title":"nm/one · 2"}')
ok "a fork of a named chat stays on its track and is offered the next number once" '[ "$(cat "$st/track-nm12")" = nm/one ] && [ "$(jq -r ".systemMessage // empty" <<<"$out")" = "trackside: reply rename to name this chat \"nm/one · 3\" (another chat has \"nm/one · 2\"). Otherwise it keeps its name." ]'
printf '\n**Name chats after the track:** no\n' >> "$K/nm/two/CONTEXT.md"
out=$(hook bind '{"session_id":"nm13","prompt":"/trackside:start nm/two"}')
ok "a track whose CONTEXT.md says not to name chats after it offers no name" '[ ! -f "$st/rename-nm13" ] && [[ "$out" != *"reply rename"* ]]'
printf 'Review of 12\n' > "$st/seen-nm14"; bash "$H/scripts/bind.sh" "$R" nm14 nm/two >/dev/null
hook load '{"session_id":"nm15","source":"fork","session_title":"Review of 12"}' >/dev/null
ok "nor the next number to a fork there" '[ "$(cat "$st/track-nm15")" = nm/two ] && [ ! -f "$st/rename-nm15" ]'
rm -rf "${K:?}/nm"; rm -f "${st:?}"/*-nm[0-9]* "${st:?}"/*-nm-none "$(nf "nm/one · 2")" "$(nf "nm/one · 5")" "$(nf "nm/one · 6")" "$(nf nm/one)" "$(nf nm/two)" "$(nf "Review of 12")"

echo "--- the desktop app's chats"
# Every hook here runs under this test's shell, so a session that "ended" runs in a subshell that has exited, the way a
# desktop clear starts the chat's next session in a new process.
( CLAUDE_CODE_HOST_SESSION_ID=local_t1 hook bind '{"session_id":"h1","prompt":"/trackside:start shop/tickets"}' >/dev/null )
ok "binding records the track of the desktop app chat the session belongs to" '[ "$(cut -f1 "$st/host-local_t1")" = shop/tickets ]'
out=$(CLAUDE_CODE_HOST_SESSION_ID=local_t1 hook load '{"session_id":"h2","source":"startup"}')
ok "a desktop clear, which starts a new session as startup with no title, keeps the chat on its track from the start" '[ "$(cat "$st/track-h2" 2>/dev/null)" = shop/tickets ] && [[ "$out" == *"Active track: shop/tickets"* ]]'
out=$(printf '%s' '{"session_id":"h2","source":"startup"}' | CLAUDE_CODE_HOST_SESSION_ID=local_t1 "$H/hooks/notice.sh")
ok "and the user is shown it" '[ "$(jq -r .systemMessage <<<"$out")" = "trackside: this chat is bound to shop/tickets." ]'
out=$(CLAUDE_CODE_HOST_SESSION_ID=local_t2 hook load '{"session_id":"h3","source":"startup"}')
ok "another desktop chat isn't bound by it" '[ ! -f "$st/track-h3" ] && [[ "$out" == *"No track is bound"* ]]'
CLAUDE_CODE_HOST_SESSION_ID=local_t1 bash "$H/scripts/bind.sh" "$R" h2 off >/dev/null
( CLAUDE_CODE_HOST_SESSION_ID=local_t1 hook stop '{"session_id":"h2","stop_hook_active":false}' )
out=$(CLAUDE_CODE_HOST_SESSION_ID=local_t1 hook load '{"session_id":"h4","source":"startup"}')
ok "a desktop chat the user unbound stays unbound after a clear, and isn't bound on its own" '[ "$(bound h4)" = off ] && [ "$(cut -f1 "$st/host-local_t1")" = off ] && [[ "$out" == *"The user unbound this chat from its track, so don'"'"'t bind it on your own"* ]]'
out=$(hook load '{"session_id":"h5","source":"startup"}')
ok "outside the desktop app there's no such link" '[ ! -f "$st/track-h5" ]'
printf 'shop/research\n' > "$st/track-h6"
CLAUDE_CODE_HOST_SESSION_ID=local_t3 hook stop '{"session_id":"h6","stop_hook_active":false}'
ok "a desktop chat bound before the link existed gets it at the end of its next turn" '[ "$(cut -f1 "$st/host-local_t3")" = shop/research ]'
printf 'shop/tickets\t%s\t%s\n' "$me" "$(started "$me")" > "$st/host-local_t4"
out=$(CLAUDE_CODE_HOST_SESSION_ID=local_t4 hook load '{"session_id":"h7","source":"startup"}')
ok "a claude started from inside a desktop chat doesn't take that chat's track" '[ -z "$(bound h7)" ] && [[ "$out" == *"No track is bound"* ]]'
( CLAUDE_CODE_HOST_SESSION_ID=local_t4 hook bind '{"session_id":"h7","prompt":"/trackside:start shop/research"}' >/dev/null )
( CLAUDE_CODE_HOST_SESSION_ID=local_t4 hook stop '{"session_id":"h7","stop_hook_active":false}' )
ok "nor changes the chat's link when it binds elsewhere" '[ "$(cut -f1 "$st/host-local_t4")" = shop/tickets ] && [ "$(bound h7)" = shop/research ]'
sleep 0 & gone=$!; wait "$gone"
printf 'shop/tickets\t%s\t%s\n' "$gone" "Mon Jan  1 00:00:00 2024" > "$st/host-local_t4"
out=$(CLAUDE_CODE_HOST_SESSION_ID=local_t4 hook load '{"session_id":"h8","source":"startup"}')
ok "once the session holding the link has ended, the chat's next session takes it" '[ "$(bound h8)" = shop/tickets ]'
printf 'shop/research\t%s\t%s\n' "$me" "Mon Jan  1 00:00:00 2024" > "$st/host-local_t4"
out=$(CLAUDE_CODE_HOST_SESSION_ID=local_t4 hook load '{"session_id":"h9","source":"startup"}')
ok "as it does when a later process got the holder's id, which its start time tells apart" '[ "$(bound h9)" = shop/research ]'
rm -f "$st/host-local_t5"
out=$( ( CLAUDE_CODE_HOST_SESSION_ID=local_t5 hook load '{"session_id":"h10","source":"startup"}' >/dev/null; cut -f1 "$st/host-local_t5"; cut -f2 "$st/host-local_t5" ) )
ok "a desktop chat with no track still claims its link when it starts" '[ "$(head -1 <<<"$out")" = "" ] && [[ "$(sed -n 2p <<<"$out")" =~ ^[0-9]+$ ]]'
printf '\t%s\t%s\n' "$me" "$(started "$me")" > "$st/host-local_t5"
( CLAUDE_CODE_HOST_SESSION_ID=local_t5 hook bind '{"session_id":"h11","prompt":"/trackside:start shop/research"}' >/dev/null )
ok "so a claude started inside it can't put a track on that link" '[ -z "$(cut -f1 "$st/host-local_t5")" ]'
rm -f "${st:?}"/host-local_t* "${st:?}"/track-h[0-9]* "${st:?}"/unbound-h[0-9]* "${st:?}"/pending-h[0-9]*

echo "--- Windows"
bad=""
while IFS= read -r c; do
  p=${c#'exec "${CLAUDE_PLUGIN_ROOT}/'}; p=${p%'"'}
  [ "$c" = "exec \"\${CLAUDE_PLUGIN_ROOT}/$p\"" ] && [ -x "$H/$p" ] || bad="$bad $c"
done <<<"$(jq -r '.hooks[][].hooks[] | if has("args") then "args: " + .command else .command end' "$H/hooks/hooks.json")"
ok "every hook starts through a shell, since Windows can't start a script itself, with exec, so the hook's parent is still Claude Code${bad:+ (not:$bad)}" '[ -z "$bad" ]'
if [ -n "$win" ]; then
  wr=$(cygpath -w "$R")
  out=$(. "$H/scripts/common.sh"; canon "$wr\\api\\new\\cart.js"; echo; canon "$(cygpath -m "$R")/api/"; echo; canon "$R/api")
  ok "C:\\ and C:/ paths, a file that doesn't exist yet included, come out as Git Bash's" '[ "$out" = "$(printf "%s/api/new/cart.js\n%s/api\n%s/api" "$R" "$R" "$R")" ]'
  hook bind '{"session_id":"wn1","prompt":"/trackside:start shop/tickets"}' >/dev/null
  win_edit() { own_pid; jq -nc --arg f "$1" --arg c "$wr" '{session_id: "wn1", hook_event_name: "PostToolUse", tool_name: "Edit", cwd: $c, tool_input: {file_path: $f}}' | CLAUDE_PROJECT_DIR="$(cygpath -m "$R")" "$H/hooks/track.sh" >/dev/null; }
  win_edit "$wr\\api\\cart.js"
  ok "an edit Claude Code reports with a C:\\ path marks the chat dirty" '[ -f "$st/dirty-wn1" ]'
  win_edit "$wr\\.trackside\\shop\\tickets\\STATE.md"
  ok "and one of the track's state saves it and stamps the repos" '[ ! -f "$st/dirty-wn1" ] && [ -f "$st/saved-wn1" ] && [ "$(cut -f1 "$st/stamp-shop@tickets" | tr "\n" " ")" = "api web " ]'
  rm -f "${st:?}"/*-wn1 "${st:?}"/stamp-shop@tickets*
  out=$(. "$H/scripts/common.sh"; checkouts_in "Review the PR in \`$wr\\api\` and $(cygpath -m "$R")/web:12." "$(printf 'api\nweb')")
  ok "a review brief's C:\\ and C:/ paths name their checkouts" '[ "$out" = "$(printf "%s/api\tapi\n%s/web\tweb" "$R" "$R")" ]'
  out=$(. "$H/scripts/common.sh"; jq -nr --arg a "$H" --arg b "$(printf 'one\ntwo')" '$a, $b')
  ok "jq gets text that looks like a path unchanged, and its lines end in \\n" '[ "$out" = "$(printf "%s\none\ntwo" "$H")" ]'
  # timeout replaces itself with the program it starts, so for Windows that program's parent is gone.
  inside() { timeout 60 bash -c 'read -r w < "/proc/$$/winpid"; . "$1/scripts/common.sh"; proc_inside "$w" "$2"; echo $?' _ "$H" "$1"; }
  out="$(inside "$me") $(inside 999999)"
  ok "a process started through another program is found inside the one that started it, and not inside others" '[ "$out" = "0 1" ]'
fi

echo "--- a chat that moved to another folder"
M=$(mktemp -d "${TMPDIR:-/tmp}/trackside-moved.XXXXXX")
out=$(printf '{"session_id":"mv1","prompt":"/trackside:start shop/tickets","cwd":"%s"}' "$R/api" | CLAUDE_PROJECT_DIR="$M" "$H/hooks/bind.sh")
ok "a chat that started elsewhere finds the trackside folder from where it works now" '[ "$(cat "$st/track-mv1" 2>/dev/null)" = shop/tickets ] && [[ "$(jq -r ".systemMessage // empty" <<<"$out")" == *"reply rename to name this chat"* ]]'
out=$(printf '{"session_id":"mv1","source":"resume","cwd":"%s"}' "$R/api" | CLAUDE_PROJECT_DIR="$M" "$H/hooks/load.sh")
ok "and loads its track" '[[ "$out" == *"Active track: shop/tickets"* ]]'
printf '{"session_id":"mv1","tool_name":"Edit","tool_input":{"file_path":"%s"},"cwd":"%s"}' "$R/api/cart.js" "$R/api" | CLAUDE_PROJECT_DIR="$M" "$H/hooks/track.sh"
ok "and counts its edits" '[ -f "$st/dirty-mv1" ]'
out=$(cd "$R/api" && bash "$H/scripts/status.sh" "$M")
ok "the scripts find it the same way" '[[ "$out" == *"shop/tickets"* ]]'
out=$(printf '{"session_id":"mv2","prompt":"/trackside:start shop/tickets","cwd":"%s"}' "$M" | CLAUDE_PROJECT_DIR="$M" "$H/hooks/bind.sh"; echo "exit=$?")
ok "with no trackside folder at or above it, trackside stays silent" '[ "$out" = "exit=0" ] && [ ! -e "$M/.trackside" ]'
missing=""
for f in "$H"/skills/*/SKILL.md; do
  grep -q 'CLAUDE_PROJECT_DIR}/.trackside' "$f" && ! grep -q "has no \`.trackside/\` folder, which happens when a chat moves" "$f" && missing="$missing ${f#$H/}"
done
ok "every skill that builds a .trackside path itself says what to do when the project folder has none${missing:+ (missing:$missing)}" '[ -z "$missing" ]'
out=$(cd "$R/api" && bash "$H/scripts/where.sh" "$M" mv1)
ok "the other skills get the trackside folder and the chat's track from where.sh, which finds it the same way" '[ "$out" = "Trackside folder: $(cd "$R" && pwd -P)/.trackside"$'"'"'\n'"'"'"Track: shop/tickets" ]'
rm -f "$st/track-mv1" "$st/dirty-mv1"; rm -rf "$M"

echo "--- tracking and the Stop gate"
edit() { hook track "{\"session_id\":\"$1\",\"tool_name\":\"$2\",\"tool_input\":{\"file_path\":\"$3\"}}" >/dev/null; }
edit_out() { hook track "{\"session_id\":\"$1\",\"tool_name\":\"$2\",\"tool_input\":{\"file_path\":\"$3\"}}"; }
stop() { hook stop "{\"session_id\":\"$1\",\"stop_hook_active\":$2}"; }
# owed <session>: whether the Stop hook, which prints nothing, noted that the turn ended owing a save.
owed() { rm -f "$st/owed-$1"; [ -z "$(stop "$1" "${2:-false}")" ] && [ -f "$st/owed-$1" ]; }
ok "stop passes while clean" '! owed s1'
edit s1 Edit "$K/shop/FEATURE.md";                     ok "editing trackside files stays clean" '[ ! -f "$st/dirty-s1" ]'
edit s1 Edit "$K/shop/research/STATE.md";              ok "editing another track's state stays clean" '[ ! -f "$st/dirty-s1" ]'
edit s1 Edit "$R/.claude/settings.json";               ok "editing the project's .claude stays clean" '[ ! -f "$st/dirty-s1" ]'
edit s1 Write "$HOME/.claude/projects/p/memory/MEMORY.md"; ok "writing Claude's own memory or plans stays clean" '[ ! -f "$st/dirty-s1" ]'
edit s1 Edit "$R/CLAUDE.md";                           ok "editing a CLAUDE.md stays clean" '[ ! -f "$st/dirty-s1" ]'
edit s1 Write "/tmp/trackside-elsewhere/scratch-note.md";   ok "an edit outside the project folder stays clean" '[ ! -f "$st/dirty-s1" ]'
edit s1 Edit "$R/.claude/worktrees/w1/api/cart.js";    ok "an edit in a Claude Code worktree marks the chat dirty" '[ -f "$st/dirty-s1" ]'; rm -f "$st/dirty-s1"
edit s1 Edit "$R/api/.claude/notes.md";                ok "a repo's own .claude folder counts as project files" '[ -f "$st/dirty-s1" ]'; rm -f "$st/dirty-s1"
edit s1 Edit "$R/api/cart.js";                         ok "a project edit marks the chat dirty" '[ -f "$st/dirty-s1" ]'
ok "a chat that hasn't saved yet owes a save after its first working turn" 'owed s1'
edit s1 Edit "$K/shop/tickets/STATE.md"; edit s1 Edit "$R/api/cart.js"
ok "(setup) saving starts this chat's own clock" '[ -f "$st/saved-s1" ] && [ -f "$st/dirty-s1" ]'
ok "it waits while this chat saved in the last 15 minutes" '! owed s1 && [ -f "$st/dirty-s1" ]'
ok "but leaves the note naming this chat on the track even before a save is due" '[ "$(cut -f2,3 "$(nd shop/tickets)/s1")" = "s1	-" ] && [ ! -f "$st/owed-s1" ]'
ok "TRACKSIDE_SAVE_MINUTES=0 asks after every working turn" 'TRACKSIDE_SAVE_MINUTES=0 owed s1'
mins_ago() { date -v-"$1"M +%Y%m%d%H%M 2>/dev/null || date -d "$1 minutes ago" +%Y%m%d%H%M; }
touch -t "$(mins_ago 20)" "$st/saved-s1"
ok "TRACKSIDE_SAVE_MINUTES moves the wait" '! TRACKSIDE_SAVE_MINUTES=30 owed s1'
hook bind '{"session_id":"s10","prompt":"/trackside:start shop/tickets"}' >/dev/null; edit s10 Edit "$K/shop/tickets/STATE.md"
ok "another chat saving the same track doesn't silence this one" 'owed s1'; rm -f "$st/track-s10" "$st/saved-s10"
ok "the Stop hook adds nothing after the reply, and leaves a note on the track naming the chat" '[ -z "$(stop s1 false)" ] && [ "$(cut -f2,3 "$(nd shop/tickets)/s1")" = "s1	-" ]'
note=$(nd shop/tickets)
printf 'shop/tickets\n' > "$st/track-n6"; out=$(hook load '{"session_id":"n6","source":"startup"}')
ok "a chat opened on the track while that one is open leaves its work to it" '[[ "$out" == *"Another chat on this track, still open, has work STATE.md doesn'"'"'t have yet"* && "$out" != *"left off"* ]] && [ ! -f "$st/gap-n6" ]'
edit n6 Edit "$K/shop/tickets/STATE.md"
ok "and its save leaves the note for that chat" 'note_has shop/tickets s1'
out=$(hook load '{"session_id":"s1","source":"resume"}')
ok "the chat that left the note isn't told about it at a resume; its next message asks for the save" '[[ "$out" != *"left off"* && "$out" != *"Another chat"* ]] && [ -f "$st/owed-s1" ]'
hook end '{"session_id":"s1","reason":"clear"}'; rm -f "${st:?}"/cleared-*
ok "once that chat ends or is cleared, the note says so" '[ "$(cut -f2,3 "$note/s1")" = "s1	ended" ]'
out=$(hook load '{"session_id":"n7","source":"clear","session_title":"shop/tickets"}')
ok "and the next chat on the track fills the gap" '[[ "$out" == *"The last chat on this track left off on "*" with edits STATE.md doesn'"'"'t have yet. Before your first reply, update its Current and Next step"*"marking those lines [assumed], and tell the user in one line"* ]] && [ -f "$st/gap-n7" ]'
edit n7 Edit "$K/shop/tickets/STATE.md"
ok "its save clears the note" '[ ! -e "$note" ] && [ ! -f "$st/gap-n7" ]'
note_add shop/tickets s1 - "$(( $(date +%s) - 90000 ))"; printf 'shop/tickets\n' > "$st/track-n8"
out=$(hook load '{"session_id":"n8","source":"startup"}')
ok "a note an open chat left a day ago counts as left behind too" '[[ "$out" == *"The last chat on this track left off on"* ]]'
# A note from before 0.27.0 is one file for the track, read the same way.
old="$st/stamp-shop@tickets.unsaved"
rm -rf "$note"; printf '2026-10-01 10:00\n' > "$old"
out=$(hook load '{"session_id":"n8","source":"startup"}')
ok "so does a note from before notes named the chat" '[[ "$out" == *"left off on 2026-10-01 10:00 with edits"* ]] && [ ! -f "$old" ]'
rm -rf "$note"; printf '%s\t%s\t-\n' "2026-11-01 10:00" s1 > "$old"
out=$(hook load '{"session_id":"n8","source":"startup"}')
ok "and an open chat's note from before notes carried the time" '[[ "$out" == *"left off on 2026-11-01 10:00 with edits"* ]]'
rm -rf "$note"
rm -f "${st:?}"/*-n8
# Several chats on one track: each has its own line in the note.
for c in p1 p2; do printf 'shop/tickets\n' > "$st/track-$c"; done; rm -rf "$note"
edit p1 Edit "$K/shop/tickets/STATE.md"; edit p1 Edit "$R/api/cart.js"; stop p1 false >/dev/null
edit p2 Edit "$K/shop/tickets/STATE.md"; edit p2 Edit "$R/api/cart.js"; stop p2 false >/dev/null
ok "two chats with unsaved work each get a line in the note" '[ "$(ls "$note" | sort | tr "\n" " ")" = "p1 p2 " ]'
edit p2 Edit "$K/shop/tickets/STATE.md"
ok "one chat's save removes only its own line" '[ "$(ls "$note")" = p1 ]'
printf 'shop/tickets\n' > "$st/track-p3"; out=$(hook load '{"session_id":"p3","source":"startup"}')
ok "so a third chat is still told the first one has unsaved work" '[[ "$out" == *"Another chat on this track, still open"* ]]'
hook end '{"session_id":"p2","reason":"other"}' >/dev/null; edit p2 Edit "$R/api/cart.js"; hook end '{"session_id":"p2","reason":"other"}' >/dev/null
out=$(hook load '{"session_id":"p4","source":"startup","session_title":"shop/tickets"}')
ok "a chat seeing one ended and one open chat fills the first gap and leaves the open chat's work" '[[ "$out" == *"The last chat on this track left off"* && "$out" == *"Another chat on this track, still open"* ]] && [ -f "$st/gap-p4" ]'
printf 'shop/tickets\n' > "$st/track-p4"; edit p4 Edit "$K/shop/tickets/STATE.md"
ok "its save removes the ended chat's line and keeps the open one's" '[ "$(cat "$note"/* | cut -f2,3)" = "p1	-" ]'
hook end '{"session_id":"p1","reason":"other"}' >/dev/null; edit p1 Edit "$R/api/cart.js"; hook end '{"session_id":"p1","reason":"other"}' >/dev/null
out=$(hook load '{"session_id":"p1","source":"resume"}')
ok "a chat resumed after it ended with unsaved work is asked to save, and its line is open again" '[ -f "$st/owed-p1" ] && [ "$(cat "$note"/* | cut -f2,3)" = "p1	-" ] && [[ "$out" != *"left off"* ]]'
bash "$H/scripts/bind.sh" "$R" p1 off >/dev/null
ok "unbinding a chat removes its line" '[ ! -e "$note" ] && [ "$(bound p1)" = off ]'
rm -f "${st:?}"/*-p[0-9]
note_add shop/tickets s1 -; rm -f "$st"/*-n[678]
rm -f "$st/dirty-n9"; printf 'shop/tickets\n' > "$st/track-n9"
hook end '{"session_id":"n9","reason":"other"}'
ok "a chat that ends with nothing unsaved leaves no note" '[ "$(ls "$note")" = s1 ]'; rm -f "$st/track-n9"
printf 'shop/tickets' > "$st/title-s1"
both=$(hook bind '{"session_id":"s1","prompt":"what about the totals?"}')
ok "one prompt can carry the chat's new name and the reminder" '[ "$(jq -r .hookSpecificOutput.sessionTitle <<<"$both")" = shop/tickets ] && [[ "$(jq -r .hookSpecificOutput.additionalContext <<<"$both")" == *"Before you answer this message"* ]]'
out=$(hook bind '{"session_id":"s1","prompt":"what about the totals?"}')
ok "the next message asks for the save before its answer, naming the state file" '[ "$(jq -r .hookSpecificOutput.hookEventName <<<"$out")" = UserPromptSubmit ] && [[ "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" == *".trackside/shop/tickets/STATE.md"* ]] && [ "$(jq -r ".decision // empty" <<<"$out")" = "" ]'
ok "and asks for Current, Next step and new decisions, nothing more" '[[ "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" == *"Before you answer this message, update its Current and Next step"* && "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" == *"record any decision made since"* && "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" != *"Done log"* ]]'
ok "a bad TRACKSIDE_SAVE_MINUTES falls back to 15" 'TRACKSIDE_SAVE_MINUTES=soon owed s1'
ok "stop_hook_active lets it stop" '! owed s1 true'
touch "$st/owed-s1"
edit s1 Edit "$K/shop/tickets/STATE.md";               ok "updating the track's state clears it, and the save it owed" '[ ! -f "$st/dirty-s1" ] && [ ! -f "$st/owed-s1" ] && [ ! -f "$st/stamp-shop@tickets.unsaved" ]'
ok "stop passes after the update" '! owed s1'
stamp="$st/stamp-shop@tickets"
ok "the update stamps both repos, in .state" '[ "$(cut -f1 "$stamp" | tr "\n" " ")" = "api web " ] && [ "$(cut -f2 "$stamp" | head -1)" = "$(git -C "$R/api" rev-parse HEAD)" ] && [ ! -e "$K/shop/tickets/.stamp" ]'
for t in WebFetch WebSearch; do
  hook track "{\"session_id\":\"s1\",\"tool_name\":\"$t\",\"tool_input\":{}}"
  ok "$t marks the chat dirty" '[ -f "$st/dirty-s1" ]'; rm -f "$st/dirty-s1"
done
hook track '{"session_id":"s1","tool_name":"Agent","tool_input":{"subagent_type":"Explore"}}'
ok "another subagent marks the chat dirty" '[ -f "$st/dirty-s1" ]'; rm -f "$st/dirty-s1"
hook track '{"session_id":"s1","tool_name":"Agent","tool_input":{"subagent_type":"trackside:auditor"}}'
ok "asking trackside's auditor doesn't" '[ ! -f "$st/dirty-s1" ]'
hook track '{"session_id":"s1","tool_name":"Agent","tool_input":{"subagent_type":"auditor"}}'
ok "nor does the unprefixed name" '[ ! -f "$st/dirty-s1" ]'
hook track '{"session_id":"s1","tool_name":"Agent","tool_input":{"subagent_type":"my-team:auditor"}}'
ok "another plugin's auditor still counts" '[ -f "$st/dirty-s1" ]'; rm -f "$st/dirty-s1"
m=$(jq -r '.hooks.PostToolUse[0].matcher' "$H/hooks/hooks.json")
ok "the matcher passes edits, research and Bash, not Read" '[[ "Edit" =~ ^($m)$ && "Agent" =~ ^($m)$ && "Bash" =~ ^($m)$ && ! "Read" =~ ^($m)$ ]]'
printf 'shop/tickets\n' > "$st/track-sb"
hook track "{\"session_id\":\"sb\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"sed -i '' s/a/b/ api/cart.js\"}}"
ok "a shell command that doesn't touch STATE.md still doesn't count as work" '[ ! -f "$st/dirty-sb" ] && [ ! -f "$st/saved-sb" ]'
# sh <session> <command> [cwd] [change]: a Bash call as Claude Code reports it, before and after; with "change", the
# command changes STATE.md while it runs.
sh() {
  local j="{\"session_id\":\"$1\",\"tool_name\":\"Bash\",\"cwd\":\"${3:-$R}\",\"tool_input\":{\"command\":\"$2\"}"
  hook track "$j,\"hook_event_name\":\"PreToolUse\"}" >/dev/null
  [ -z "${4:-}" ] || printf '\n' >> "$K/shop/tickets/STATE.md"
  hook track "$j,\"hook_event_name\":\"PostToolUse\"}" >/dev/null
}
touch "$st/dirty-sb" "$st/owed-sb" "$st/nudged-sb" "$K/shop/tickets/STATE.md"
sh sb "wc -c $K/shop/tickets/STATE.md"
ok "a command that only reads STATE.md isn't a save, even right after the file changed" '[ -f "$st/dirty-sb" ] && [ ! -f "$st/saved-sb" ] && [ ! -f "$st/before-sb" ]'
hook track "{\"session_id\":\"sb\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"sed -i '' s/x/y/ $K/shop/tickets/STATE.md\"}}" >/dev/null
ok "nor is a change Claude Code didn't report a start for" '[ ! -f "$st/saved-sb" ]'
sh sb "cd $K/shop/tickets && sed -i '' s/x/y/ STATE.md" "" change
ok "a save through the shell counts like an Edit, owed save and reminder included" '[ -f "$st/saved-sb" ] && [ ! -f "$st/dirty-sb" ] && [ ! -f "$st/owed-sb" ] && [ ! -f "$st/nudged-sb" ]'
touch "$st/dirty-sb"; rm -f "$st/saved-sb"
sh sb "sed -i '' s/x/y/ STATE.md" "$K/shop/tickets" change
ok "so does one run from the track's folder by name only" '[ -f "$st/saved-sb" ] && [ ! -f "$st/dirty-sb" ]'
touch "$st/dirty-sb"; rm -f "$st/saved-sb"
hook track "{\"session_id\":\"sb\",\"tool_name\":\"Bash\",\"cwd\":\"$R\",\"tool_input\":{\"command\":\"sed -i '' s/x/y/ other/STATE.md\"}}" >/dev/null
ok "but not another track's STATE.md from elsewhere" '[ ! -f "$st/saved-sb" ] && [ -f "$st/dirty-sb" ]'
rm -f "$st"/*-sb
edit s9 Edit "$R/api/cart.js";                         ok "an unbound chat is never tracked" '[ ! -f "$st/dirty-s9" ]'
out=$(stop s9 false);                                  ok "an unbound chat is never blocked" '[ -z "$out" ]'

echo "--- freshness"
q "$R/api" -c user.name=t -c user.email=t@example.com commit --allow-empty -m "fix cart totals"
q "$R/web" checkout -b redesign
touch "$R/web/new.txt"
out=$(hook load '{"session_id":"s1","source":"resume"}')
ok "a new commit is reported with its subject" '[[ "$out" == *"api (main): 1 new commit(s)"* && "$out" == *"fix cart totals"* ]]'
ok "a branch change and new files are reported" '[[ "$out" == *"branch changed from main to redesign"* && "$out" == *"uncommitted changes differ: 1 file(s) now, 0 then"* ]]'
ok "it asks to recheck before acting" '[[ "$out" == *"Recheck files before acting"* ]]'
q "$R/web" checkout main
rm -f "$R/web/new.txt"
printf 'one\n' > "$R/api/notes.txt"
edit s1 Edit "$K/shop/tickets/STATE.md"
printf 'two\n' > "$R/api/notes.txt"
touch -t "$(date -v+2M +%Y%m%d%H%M 2>/dev/null || date -d '2 minutes' +%Y%m%d%H%M)" "$R/api/notes.txt"
q "$R/api" reset --hard HEAD~1
out=$(bash "$H/scripts/freshness.sh" "$R" shop/tickets)
ok "a reset to an older commit is reported" '[[ "$out" == *"api (main): moved back 1 commit(s)"* ]]'
ok "rewriting a file that was already uncommitted is reported" '[[ "$out" == *"api (main): moved back 1 commit(s); uncommitted changes differ: 1 file(s) now, 1 then"* ]]'
ok "an unchanged repo still says so" '[[ "$out" == *"web (main): no changes"* ]]'

echo "--- asking for the save before the reply"
printf 'shop/tickets\n' > "$st/track-v1"
out=$(edit_out v1 Edit "$R/api/cart.js")
ok "the first edit in a chat that hasn't saved asks for the save before the reply, quietly" '[[ "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" == "Before you write your reply to the user, update .trackside/shop/tickets/STATE.md"*"without mentioning it in your reply." ]]'
out=$(edit_out v1 Edit "$R/web/index.html")
ok "only once until the next save" '[ -z "$out" ]'
edit v1 Edit "$K/shop/tickets/STATE.md"
out=$(edit_out v1 Edit "$R/api/cart.js")
ok "after a save, not again until a save is due" '[ -z "$out" ] && [ -f "$st/dirty-v1" ]'
out=$(TRACKSIDE_SAVE_MINUTES=0 hook track '{"session_id":"v1","tool_name":"WebFetch","tool_input":{}}')
ok "once a save is due it asks again, after research too" '[[ "$out" == *"Before you write your reply to the user"* ]]'
out=$(TRACKSIDE_SAVE_MINUTES=0 hook stop '{"session_id":"v1","stop_hook_active":false}'); out=$(hook bind '{"session_id":"v1","prompt":"and the next thing?"}')
ok "a chat that didn't save before replying is asked at its next message, before that answer, quietly" '[[ "$out" == *"Before you answer this message"* && "$out" == *"without mentioning it in your reply"* ]]'
out=$(hook load '{"session_id":"s1","source":"resume"}')
ok "a bound chat is told to keep the bookkeeping out of its replies" '[[ "$out" == *"update STATE.md before you write a reply, not after it, in one edit (one Edit call or one script), never a series of small ones"* && "$out" == *"don'"'"'t tell the user about saves"* ]]'
rm -f "$st"/*-v1

echo "--- compaction and /clear"
printf 'shop/tickets\n' > "$st/track-cp1"; touch "$st/dirty-cp1"
out=$(hook load '{"session_id":"cp1","source":"compact"}')
ok "right after a compaction, a chat with unsaved work saves it, and the decisions the summary still holds" '[[ "$out" == *"This chat has work STATE.md doesn'"'"'t have yet. Before your first reply, update its Current and Next step in one edit, from the summary and the code, and record any decision or ruled-out option the summary holds"* ]]'
ok "and the next message asks for it too" '[ -f "$st/owed-cp1" ]'
rm -f "$st/owed-cp1"
rm -f "$st/dirty-cp1"; out=$(hook load '{"session_id":"cp1","source":"compact"}')
ok "one with nothing unsaved isn't asked" '[[ "$out" == *"compacted 2 time"* && "$out" != *"This chat has work STATE.md"* ]]'
rm -f "${st:?}"/*-cp1
out=$(hook load '{"session_id":"s1","source":"compact"}')
ok "the first compaction is counted" '[[ "$out" == *"compacted 1 time"* && "$out" == *"Read on start"* && "$out" != *"/trackside:save"* ]]'
out=$(hook load '{"session_id":"s1","source":"compact"}')
ok "the second is counted too, and the reload leaves the offer of a fresh chat to the next prompt" '[[ "$out" == *"compacted 2 time"* && "$out" != *"/trackside:save"* && "$out" != *"/trackside:fresh"* ]]'
out=$(hook bind '{"session_id":"s1","prompt":"go on"}')
ok "which offers it" '[[ "$out" == *"This chat has compacted 2 time(s). Offer once"* ]]'
echo bogus > "$st/compactions-s1"
out=$(hook load '{"session_id":"s1","source":"compact"}')
ok "a corrupt counter restarts at 1" '[[ "$out" == *"compacted 1 time"* ]]'
out=$(printf '%s' '{"session_id":"s1","trigger":"manual"}' | "$H/hooks/compact.sh")
ok "a compaction fresh didn't ask for gets no instructions from trackside" '[ -z "$out" ]'
touch "$st/fresh-s1"
out=$(printf '%s' '{"session_id":"s1","trigger":"manual"}' | "$H/hooks/compact.sh")
ok "one fresh asked for gets its instructions from trackside, so the user types only /compact" '[ "$out" = "Keep only the current task; the track'"'"'s files hold the rest." ] && [ -f "$st/compacting-s1" ] && [ ! -f "$st/fresh-s1" ] && [ "$(jq -r ".hooks.PreCompact[0].hooks[0].command" "$H/hooks/hooks.json")" = "exec \"\${CLAUDE_PLUGIN_ROOT}/hooks/compact.sh\"" ]'
out=$(hook load '{"session_id":"s1","source":"compact"}')
ok "a compaction /trackside:fresh asked for starts the count over, like a clear" '[ ! -f "$st/compactions-s1" ] && [[ "$out" == *"just compacted for /trackside:fresh"* && "$out" == *"Active track: shop/tickets"* ]]'
out=$(printf '%s' '{"session_id":"s1","source":"compact"}' | "$H/hooks/notice.sh")
ok "and shows the user the track, as a clear does" '[ "$(jq -r .systemMessage <<<"$out")" = "trackside: this chat is bound to shop/tickets." ]'
hook bind '{"session_id":"s1","prompt":"go on"}' >/dev/null
out=$(printf '%s' '{"session_id":"s1","source":"compact"}' | "$H/hooks/notice.sh")
ok "the next message ends that, so a later compaction is an ordinary one again" '[ ! -f "$st/compacting-s1" ] && [ -z "$out" ]'
touch "$st/fresh-s1"
out=$(printf '%s' '{"session_id":"s1","trigger":"auto"}' | "$H/hooks/compact.sh")
ok "an automatic compaction isn't the one fresh asked for, even within the hour" '[ -z "$out" ] && [ -f "$st/fresh-s1" ] && [ ! -f "$st/compacting-s1" ]'
touch -t 202001010000 "$st/fresh-s1"
out=$(printf '%s' '{"session_id":"s1","trigger":"manual"}' | "$H/hooks/compact.sh"; hook load '{"session_id":"s1","source":"compact"}')
ok "nor a /compact once the request is over an hour old" '[ "$(cat "$st/compactions-s1")" = 1 ] && [ ! -f "$st/fresh-s1" ] && [[ "$out" != Keep* ]]'
ok "fresh has the user compact where it can't clear the chat, its one command pre-approved" 'grep -q "^allowed-tools: Bash(bash \"\${CLAUDE_SKILL_DIR}/../../scripts/where.sh\" \*)" "$H/skills/fresh/SKILL.md" && grep -q "where.sh\" \"\${CLAUDE_PROJECT_DIR}\" \"\${CLAUDE_SESSION_ID}\" fresh\`" "$H/skills/fresh/SKILL.md" && grep -q "To clear this chat, type: \`/compact" "$H/skills/fresh/SKILL.md"'
out=$(hook load '{"session_id":"s1","source":"clear"}')
ok "clear resets the count and keeps the binding" '[ ! -f "$st/compactions-s1" ] && [[ "$out" == *"Active track: shop/tickets"* ]]'
out=$(hook load '{"session_id":"s5","source":"clear","session_title":"shop/research"}')
ok "a new session id rebinds from the chat title" '[ "$(cat "$st/track-s5" 2>/dev/null)" = shop/research ] && [[ "$out" == *"Active track: shop/research"* ]]'
for t in "Fix the bug" "../shop/tickets" "shop/tickets/x" ".state/x"; do
  out=$(hook load "{\"session_id\":\"s6\",\"source\":\"resume\",\"session_title\":\"$t\"}")
  ok "no rebinding from the title: $t" '[ ! -f "$st/track-s6" ] && [[ "$out" == *"No track is bound"* ]]'
done

echo "--- size limits"
{ state shop/tickets "T-8 big" "edit web/app.js render"; for i in $(seq 1 120); do echo "- 2026-10-$((i % 28 + 1)) · T-$i · abc$i · tests passed, with a long note to fill space"; done; printf '\n## Gotchas\n- small gotcha\n'; } > "$K/shop/tickets/STATE.md"
out=$(hook load '{"session_id":"s1","source":"resume"}')
n=$(hook load-state '{"session_id":"s1","source":"resume"}' | wc -c | tr -d ' ')
ok "a big state keeps Inbox, Current and Next step" '[[ "$out" == *"## Inbox"* && "$out" == *"T-8 big"* && "$out" == *"edit web/app.js render"* ]]'
ok "the sections left out are named" '[[ "$out" == *"Not loaded, to stay under the hook output limit: Done log"* ]]'
ok "sections that fit still load" '[[ "$out" == *"small gotcha"* ]]'
ok "STATE.md's own output stays under 10,000 bytes ($n)" '[ "$n" -lt 10000 ]'
n=$(printf '{"session_id":"s1","source":"resume"}' | "$H/hooks/load.sh" | wc -c | tr -d ' ')
ok "and so does the other one ($n)" '[ "$n" -lt 10000 ]'
ok "the output is valid UTF-8" 'printf "%s" "$out" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1'
{ printf '# State: shop/tickets\n\n## Current\n'; for i in $(seq 1 400); do echo "- [assumed] a very long current line number $i that keeps going — with · marks"; done; } > "$K/shop/tickets/STATE.md"
out=$(hook load-state '{"session_id":"s1","source":"resume"}')
n=$(printf '%s' "$out" | wc -c | tr -d ' ')
ok "even an oversized Current is cut short under 10,000 bytes ($n)" '[ "$n" -lt 10000 ] && [[ "$out" == *"[Cut short to stay under the hook output limit: Current. Read .trackside/shop/tickets/STATE.md for the rest of it.]"* ]]'
cp "$K/shop/tickets/STATE.md" "$R/state-before-inbox"
awk 'BEGIN { print "# State: shop/tickets\n\n## Current"; for (i = 1; i <= 20000; i++) print "- a line of a Current far longer than a pipe holds, number " i; print "\n## Next step\n- edit web/app.js" }' > "$K/shop/tickets/STATE.md"
out=$(hook load-state '{"session_id":"s1","source":"resume"}' 2>/dev/null)
ok "and a huge one isn't taken for an empty section and loaded whole, so Next step still loads" '[[ "$out" == *"[Cut short to stay under the hook output limit: Current."* && "$out" == *"edit web/app.js"* ]]'
cp "$R/state-before-inbox" "$K/shop/tickets/STATE.md"
{ printf '# State: shop/tickets\n\n## Inbox\n'; for i in $(seq 1 110); do echo "- 2026-11-$((i % 28 + 1)) · shop/research · item $i: a long cross-track note that someone should fold in, with enough words"; done
  printf '\n## Current\n- Ticket: T-9 CURRENTMARK in progress [verified]\n\n## Next step\n- NEXTMARK run the tests\n'; } > "$K/shop/tickets/STATE.md"
out=$(hook load-state '{"session_id":"s1","source":"resume"}')
ok "a large Inbox is cut short before Current or Next step is: they load first" '[[ "$out" == *CURRENTMARK* && "$out" == *NEXTMARK* && "$out" == *"[Cut short to stay under the hook output limit: Inbox."* ]] && [ "$(printf "%s" "$out" | wc -c)" -lt 10000 ]'
out=$(bash "$H/scripts/audit.sh" "$R" shop/tickets start)
ok "and the check names the section that's cut and the largest one" '[[ "$out" == *"(it would cut Inbox short); its largest section is Inbox ("* ]]'
mv "$R/state-before-inbox" "$K/shop/tickets/STATE.md"
ok "the cut falls at a line end, so no character is split" 'printf "%s" "$out" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1'
printf '# Track: shop/tickets\n**Goal:** ship tickets\n%s\n**Rules for this track:**\n- the last rule\n' "$(head -c 4800 < /dev/zero | tr '\0' 'x')" > "$K/shop/tickets/CONTEXT.md"
out=$(hook load '{"session_id":"s1","source":"resume"}')
ok "with no fixed size limit, a 5,000-byte CONTEXT.md loads whole, rules included" '[[ "$out" == *"- the last rule"* ]]'
printf '# Track: shop/tickets\n**Goal:** ship tickets\n' > "$K/shop/tickets/CONTEXT.md"
cp "$K/shop/tickets/STATE.md" "$st/state-backup"
ok "the reload is two SessionStart hooks, so STATE.md has an output of its own" '[ "$(jq -r ".hooks.SessionStart[0].hooks[].command" "$H/hooks/hooks.json" | tr "\n" " ")" = "exec \"\${CLAUDE_PLUGIN_ROOT}/hooks/load.sh\" exec \"\${CLAUDE_PLUGIN_ROOT}/hooks/load-state.sh\" " ]'
one=$(printf '{"session_id":"s1","source":"resume"}' | "$H/hooks/load.sh"); two=$(hook load-state '{"session_id":"s1","source":"resume"}')
ok "load.sh carries FEATURE.md and CONTEXT.md, and load-state.sh STATE.md" '[[ "$one" == *"=== FEATURE.md"* && "$one" == *"=== CONTEXT.md"* && "$one" != *"=== STATE.md"* && "$two" == *"=== STATE.md"* && "$two" == "The state of shop/tickets"* ]]'
out=$(printf '%s' '{"session_id":"cleared-n1","source":"clear","session_title":"shop/research"}' | "$H/hooks/notice.sh")
ok "after /clear the user is shown the track the chat is bound to" '[ "$(jq -r .systemMessage <<<"$out")" = "trackside: this chat is bound to shop/research." ]'
out=$(printf '%s' '{"session_id":"nobody-n2","source":"startup"}' | "$H/hooks/notice.sh")
ok "and nothing for a chat that isn't bound" '[ -z "$out" ]'
ok "the notice runs when a chat starts over: at startup, after /clear, in a fork and at a compaction, where it speaks only for fresh" '[ "$(jq -r ".hooks.SessionStart[] | select(.hooks[].command | contains(\"/notice.sh\")) | .matcher" "$H/hooks/hooks.json")" = "startup|clear|fork|compact" ]'
out=$(hook load-state '{"session_id":"nobody-v9","source":"startup"}')
ok "the state hook says nothing in a chat that isn't bound" '[ -z "$out" ]'
out=$(hook load-state '{"session_id":"cleared-v9","source":"clear","session_title":"shop/research"}')
ok "after /clear it finds the track from the chat's title without waiting for load.sh, which runs beside it" '[[ "$out" == *"=== STATE.md (.trackside/shop/research/STATE.md)"* ]] && [ ! -f "$st/track-cleared-v9" ]'
{ state shop/tickets "T-9 roomy" "edit api/cart.js totals"; for i in $(seq 1 90); do echo "- 2026-10-$((i % 28 + 1)) · T-$i · abc$i · tests passed, with a note"; done; } > "$K/shop/tickets/STATE.md"
n=$(wc -c < "$K/shop/tickets/STATE.md" | tr -d ' '); out=$(hook load-state '{"session_id":"s1","source":"resume"}')
ok "a STATE.md over the old 5,000-byte limit ($n bytes) now loads whole" '[ "$n" -gt 5000 ] && [[ "$out" == *"T-90 · abc90"* && "$out" != *"Not loaded"* ]]'
out=$(bash "$H/scripts/audit.sh" "$R" shop/tickets start)
ok "and the check doesn't flag it" '[[ "$out" != *"STATE.md is "* ]]'
printf '# Track: shop/tickets\n**Goal:** ship tickets\n%s\n' "$(head -c 9000 < /dev/zero | tr '\0' 'x')" > "$K/shop/tickets/CONTEXT.md"
out=$(bash "$H/scripts/audit.sh" "$R" shop/tickets start)
ok "a CONTEXT.md too big for its share of the reload is flagged" '[[ "$out" == *"CONTEXT.md is "*" bytes, more than the reload loads whole: move reference lists to NOTES.md"* ]]'
printf '# Track: shop/tickets\n**Goal:** ship tickets\n' > "$K/shop/tickets/CONTEXT.md"
mv "$st/state-backup" "$K/shop/tickets/STATE.md"

echo "--- index, idle tracks and housekeeping"
ago() { date -v-"$1"d +%Y%m%d%H%M 2>/dev/null || date -d "$1 days ago" +%Y%m%d%H%M; }
ok "the index is generated at chat start" '[ -f "$K/INDEX.md" ] && grep -q "| shop/research | Ticket: pricing question |" "$K/INDEX.md"'
ok "the index gives each track's full start command" 'grep -q "\`/trackside:start shop/research\`" "$K/INDEX.md" && grep -q "\`/trackside:start solo/main\`" "$K/INDEX.md" && grep -q "\`/trackside:start shop/tickets\`" "$K/INDEX.md"'
bash "$H/scripts/index.sh" "$R"; bash "$H/scripts/index.sh" "$R"
ok "git ignores the index, listed once" '[ "$(grep -cx INDEX.md "$K/.gitignore")" = 1 ]'
touch -t 202001010000 "$K/INDEX.md"
bash "$H/scripts/index.sh" "$R"
ok "an unchanged index isn't rewritten" '[ "$(date -r "$K/INDEX.md" +%Y)" = 2020 ]'
sed 's/line number 1 that/line number one that/' "$K/shop/tickets/STATE.md" > "$R/s.tmp" && mv "$R/s.tmp" "$K/shop/tickets/STATE.md"
edit s1 Edit "$K/shop/tickets/STATE.md"
ok "saving a changed state refreshes the index" 'grep -q "line number one that" "$K/INDEX.md"'
mkdir -p "$K/shop/emails"; printf '# Track: shop/emails\n\n**Goal:** order emails\n' > "$K/shop/emails/CONTEXT.md"; printf '# State: shop/emails\n\n## Current\n- Ticket: none\n' > "$K/shop/emails/STATE.md"
bash "$H/scripts/bind.sh" "$R" ix1 shop/emails >/dev/null
ok "the start skill binding a new track lists it in the index right away" 'grep -q "| shop/emails |" "$K/INDEX.md"'
rm -rf "${K:?}/shop/emails" "$st/track-ix1" "$st/title-ix1"; bash "$H/scripts/index.sh" "$R"
touch -t "$(ago 20)" "$K/solo/main/STATE.md"
out=$(bash "$H/scripts/status.sh" "$R")
ok "a track untouched for 14+ days is flagged in the listing" '[[ "$out" == *"solo/main: Ticket: none (start: /trackside:start solo/main) (idle 20 days; close it with /trackside:close solo/main)"* ]]'
bash "$H/scripts/index.sh" "$R"
ok "and in the index" 'grep -q "idle 20 days: \`/trackside:close solo/main\`?" "$K/INDEX.md"'
out=$(TRACKSIDE_IDLE_DAYS=30 bash "$H/scripts/status.sh" "$R")
ok "TRACKSIDE_IDLE_DAYS moves the threshold" '[[ "$out" != *idle* ]]'
printf '# Track: solo/main\n\n**Goal:** keep the lights on\n' > "$K/solo/main/CONTEXT.md"
out=$(bash "$H/scripts/status.sh" "$R")
ok "a track with nothing in flight shows its goal" '[[ "$out" == *"solo/main: Goal: keep the lights on (start:"* ]]'
printf '# Track: solo/main\n\n**Goal:** <what this line of work delivers>\n' > "$K/solo/main/CONTEXT.md"
out=$(bash "$H/scripts/status.sh" "$R")
ok "but not the template's placeholder" '[[ "$out" == *"solo/main: Ticket: none (start:"* ]]'
rm -f "$K/solo/main/CONTEXT.md"
printf 'x\n' > "$st/track-old"; touch -t "$(ago 40)" "$st/track-old"
printf 'x\n' > "$st/track-fresh"
touch -t "$(ago 40)" "$st/track-s1"
out=$(hook load '{"session_id":"s1","source":"resume"}')
ok "old session files are cleared at chat start" '[ ! -f "$st/track-old" ] && [ -f "$st/track-fresh" ] && [ -f "$st/.gitignore" ]'
ok "the current chat keeps its binding even if its file was old" '[ "$(cat "$st/track-s1" 2>/dev/null)" = shop/tickets ] && [[ "$out" == *"Active track: shop/tickets"* ]]'

echo "--- closing"
printf 'x\n' > "$st/stamp-shop@research.docs"; printf 'shop/research\n' > "$st/host-local_a1"; printf 'shop/tickets\n' > "$st/host-local_a2"
printf 'x\n' > "$st/deep-shop@research"; printf 'shop/research\n' > "$st/rename-s2"
on_it=$(grep -lx shop/research "$st"/track-* | wc -l | tr -d ' ')
out=$(bash "$H/scripts/archive.sh" "$R" shop/research)
ok "closing a track forgets the desktop chats on it, and only those" '[ ! -f "$st/host-local_a1" ] && [ "$(cat "$st/host-local_a2")" = shop/tickets ]'
rm -f "${st:?}"/host-local_a*
ok "closing a track moves it into the archive" '[ -f "$K/_archive/shop/research/STATE.md" ] && [ ! -e "$K/shop/research" ] && [[ "$out" == *"Moved .trackside/shop/research to .trackside/_archive/shop/research"* ]]'
ok "both chats bound to it are unbound, others keep theirs" '[ ! -f "$st/track-s2" ] && [ ! -f "$st/track-s5" ] && [ -f "$st/track-s1" ] && [[ "$out" == *"Chat bindings removed: $on_it"* ]] && [ "$on_it" -ge 2 ]'
ok "with nothing of theirs left there: an open offer of a name, the review's record" '[ ! -f "$st/rename-s2" ] && [ ! -e "$st/deep-shop@research" ]'
out=$(hook bind '{"session_id":"s2","prompt":"go on"}')
ok "and each is told at its next message, so its agent writes nothing more to the old files" '[ "$(jq -r .systemMessage <<<"$out")" = "trackside: shop/research was closed, so this chat is no longer bound to a track." ] && [[ "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" == "shop/research was closed and moved to .trackside/_archive/shop/, so this chat is no longer bound to a track. Write nothing more to its files"* ]]'
ok "closing forgets the names remembered for it" '[ ! -f "$(nf "My review")" ]'
ok "closing removes its source-doc stamp" '[ ! -e "$st/stamp-shop@research.docs" ]'
ok "the index drops it and counts the archive" '! grep -q "shop/research" "$K/INDEX.md" && grep -q "Archived tracks: 1" "$K/INDEX.md"'
out=$(bash "$H/scripts/status.sh" "$R")
ok "the archive never shows up as a feature" '[[ "$out" != *_archive* ]] && [ "$(printf "%s\n" "$out" | wc -l | tr -d " ")" = 2 ]'
mkdir -p "$K/shop/research" && cp "$K/_archive/shop/research/STATE.md" "$K/shop/research/STATE.md"
out=$(bash "$H/scripts/archive.sh" "$R" shop/research)
ok "closing a name already archived keeps both" '[ -d "$K/_archive/shop/research" ] && [ "$(ls -d "$K"/_archive/shop/research-* | wc -l | tr -d " ")" = 1 ]'
edit s3 Edit "$K/solo/main/STATE.md"
ok "(setup) solo/main has a stamp" '[ -e "$st/stamp-solo@main" ]'
out=$(bash "$H/scripts/archive.sh" "$R" solo)
ok "closing a feature archives all of it" '[ -f "$K/_archive/solo/FEATURE.md" ] && [ -f "$K/_archive/solo/main/STATE.md" ] && [ ! -e "$K/solo" ] && [ ! -f "$st/track-s3" ]'
ok "closing removes the stamps" '[ ! -e "$st/stamp-solo@main" ] && [ -e "$st/stamp-shop@tickets" ]'
for t in "../shop" "shop/nope" "_archive" "nothing"; do
  out=$(bash "$H/scripts/archive.sh" "$R" "$t" 2>&1; echo "exit=$?")
  ok "closing is refused for: $t" '[[ "$out" == *"exit=1"* ]]'
done
out=$(hook bind '{"session_id":"s7","prompt":"/trackside:start _archive/shop"}')
ok "an archived track can't be bound" '[ -z "$out" ] && [ ! -f "$st/track-s7" ]'
edit s1 Edit "$K/_archive/shop/research/STATE.md"
ok "editing the archive doesn't mark the chat dirty" '[ ! -f "$st/dirty-s1" ]'

echo "--- long chats: the offer of a fresh chat"
# tx <file> <tokens> [model]: adds a reply sent with <tokens> of context; bnd <file> <trigger> <size>: a compaction.
tx() { printf '{"type":"assistant","isSidechain":false,"message":{"model":"%s","content":[{"type":"text","text":"done"}],"usage":{"input_tokens":2,"cache_read_input_tokens":%s,"cache_creation_input_tokens":0}}}\n' "${3:-m-1}" "$(( $2 - 2 ))" >> "$1"; }
bnd() { printf '{"type":"system","subtype":"compact_boundary","compactMetadata":{"trigger":"%s","preTokens":%s}}\n' "$2" "$3" >> "$1"; }
lp() { hook bind "{\"session_id\":\"$1\",\"prompt\":\"next\",\"transcript_path\":\"$2\"}"; }
ctx() { jq -r '.hookSpecificOutput.additionalContext // empty' <<<"$1"; }
for c in l1 l2 l3 l4 l6 l8 l9; do printf 'shop/tickets\n' > "$st/track-$c"; done
tx "$R/l1.jsonl" 300000
out=$(lp l1 "$R/l1.jsonl")
ok "a chat with nothing known about where it compacts isn't offered anything" '[ -z "$out" ]'
bnd "$R/l1.jsonl" manual 500000; tx "$R/l1.jsonl" 30000; lp l1 "$R/l1.jsonl" >/dev/null
ok "a compaction the user ran doesn't say where a model compacts" '[ ! -f "$st/limit-m-1" ]'
bnd "$R/l1.jsonl" auto 970000; tx "$R/l1.jsonl" 30000
out=$(lp l1 "$R/l1.jsonl")
ok "an automatic one does, read from the transcript, per model" '[ "$(cat "$st/limit-m-1")" = 970000 ] && [ -z "$out" ]'
bnd "$R/l1.jsonl" auto 300000; tx "$R/l1.jsonl" 30000; lp l1 "$R/l1.jsonl" >/dev/null
ok "and a smaller one, such as an idle compaction, doesn't lower it" '[ "$(cat "$st/limit-m-1")" = 970000 ]'
tx "$R/l1.jsonl" 280000
out=$(ctx "$(lp l1 "$R/l1.jsonl")")
ok "a chat that compacted on its own goes by its own last size, since one model runs with windows of different sizes" '[[ "$out" == "This chat'"'"'s context is about 280K tokens, 93% of the 300K at which it compacts. Offer once"* ]]'
rm -f "$st/offered-l1"
# A chat that hasn't compacted on its own goes by the largest size seen for its model.
tx "$R/l1b.jsonl" 870000
out=$(lp l1 "$R/l1b.jsonl")
ok "below 90% of that size, still nothing" '[ -z "$out" ]'
tx "$R/l1b.jsonl" 880000
out=$(ctx "$(lp l1 "$R/l1b.jsonl")")
ok "at 90% the chat is offered a fresh one, with the numbers" '[[ "$out" == "This chat'"'"'s context is about 880K tokens, 90% of the 970K at which it compacts. Offer once, in one line before the rest of your reply to this message, to clear this chat and continue the track: /trackside:fresh saves the track, then clears this chat, which reloads the track"* ]]'
ok "as a choice, with a way to keep the chat whole" '[[ "$out" == *"/trackside:whole keeps this chat as it is"* && "$out" == *"Run neither unless the user asks."* ]]'
ok "the offers-fresh-chat eval gives its agent this same text" 'grep -qF -- "append_system_prompt: \"$out\"" "$H/evals/offers-fresh-chat/prompt.md"'
out=$(lp l1 "$R/l1b.jsonl")
ok "only once" '[ -z "$out" ]'
hook load '{"session_id":"l1","source":"compact"}' >/dev/null
tx "$R/l1b.jsonl" 900000
out=$(ctx "$(lp l1 "$R/l1b.jsonl")")
ok "and again after the next compaction" '[[ "$out" == "This chat'"'"'s context is about 900K tokens, 92% of the 970K at which it compacts, and it has compacted 1 time(s). Offer once"* ]]'
out=$(TRACKSIDE_OFFER_PERCENT=95 lp l2 "$R/l1b.jsonl")
ok "TRACKSIDE_OFFER_PERCENT moves the line" '[ -z "$out" ]'
# Claude Code compacts a chat left idle for an hour too, with the same "auto" trigger, far below where a full one does.
at_tx() { tx "$1" "$3" "${4:-m-1}"; edit_last "$1" "$2"; }
at_bnd() { bnd "$1" auto "$3"; edit_last "$1" "$2"; }
edit_last() { sed -e '$s/^{/{"timestamp":"'"$2"'",/' "$1" > "$1.new" && mv "$1.new" "$1"; }
at_tx "$R/l8.jsonl" 2026-12-26T18:17:02.101Z 223000 m-8; at_bnd "$R/l8.jsonl" 2026-12-26T19:18:02.831Z 225576; at_tx "$R/l8.jsonl" 2026-12-26T19:19:02.000Z 31000 m-8
lp l8 "$R/l8.jsonl" >/dev/null
ok "a compaction of an idle chat doesn't say where a model compacts" '[ ! -f "$st/limit-m-8" ]'
at_tx "$R/l8.jsonl" 2026-12-26T19:30:00.500Z 210000 m-8
out=$(lp l8 "$R/l8.jsonl")
ok "nor where that chat does" '[ -z "$out" ]'
at_tx "$R/l8.jsonl" 2026-12-26T20:00:00.500Z 966000 m-8; at_bnd "$R/l8.jsonl" 2026-12-26T20:04:10.000Z 968000; at_tx "$R/l8.jsonl" 2026-12-26T20:05:00.500Z 31000 m-8
lp l8 "$R/l8.jsonl" >/dev/null
ok "a full chat's, minutes after its last reply, does" '[ "$(cat "$st/limit-m-8")" = 968000 ]'
at_bnd "$R/l8.jsonl" 2026-12-27T20:04:10.000Z 226000; at_tx "$R/l8.jsonl" 2026-12-27T20:05:00.500Z 220000 m-8
out=$(lp l8 "$R/l8.jsonl")
ok "and stays the chat's own size after an idle one" '[ -z "$out" ]'
# A limit saved from an idle chat by an earlier version.
echo 225576 > "$st/limit-m-9"; tx "$R/l9.jsonl" 232000 m-9
out=$(lp l9 "$R/l9.jsonl")
ok "a saved size the chat is already past is dropped, and isn't a reason for an offer" '[ -z "$out" ] && [ ! -f "$st/limit-m-9" ]'
uc="$R/no-config"; mkdir -p "$uc" "$R/.claude"
echo 225576 > "$st/limit-m-9"; tx "$R/l9b.jsonl" 210000 m-9
printf '{"modelSettings": {"m-9": {"autoCompactWindow": 1000000}}, "autoCompactWindow": 220000}\n' > "$uc/settings.json"
out=$(lp l9 "$R/l9b.jsonl")
ok "the model's autoCompactWindow in Claude Code's settings comes before a size saved without it" '[ -z "$out" ]'
tx "$R/l9b.jsonl" 910000 'm-9[1m]'
out=$(ctx "$(lp l9 "$R/l9b.jsonl")")
ok "and the offer comes at 90% of it, for the model's [1m] name too" '[[ "$out" == "This chat'"'"'s context is about 910K tokens, 91% of the 1000K at which it compacts. Offer once"* ]]'
rm -f "$st/offered-l9"; echo "200000 1000000" > "$st/limit-m-9"; tx "$R/l9c.jsonl" 190000 m-9-20261201; cp "$st/limit-m-9" "$st/limit-m-9-20261201"
out=$(ctx "$(lp l9 "$R/l9c.jsonl")")
ok "a size seen under that same setting comes before it, since a model's own window can be smaller, and a dated name finds it too" '[[ "$out" == *"95% of the 200K at which it compacts. Offer once"* ]]'
rm -f "$st/offered-l9" "$st"/limit-m-9*
tx "$R/l9d.jsonl" 205000 m-9
printf '{"autoCompactWindow": 220000}\n' > "$R/.claude/settings.json"
out=$(ctx "$(lp l9 "$R/l9d.jsonl")")
ok "the project's settings come before the user's" '[[ "$out" == *"93% of the 220K at which it compacts. Offer once"* ]]'
rm -f "$st/offered-l9"; printf '{"autoCompactWindow": 22' > "$R/.claude/settings.local.json"; printf '{"modelSettings": {"m-9": {"autoCompactWindow": "auto"}}, "autoCompactWindow": 220000}\n' > "$R/.claude/settings.json"
out=$(lp l9 "$R/l9d.jsonl")
ok "a broken settings file is skipped, and auto leaves the size unknown" '[ -z "$out" ]'
rm -f "$uc/settings.json" "$R/.claude/settings.json" "$R/.claude/settings.local.json"
tx "$R/l2.jsonl" 190000
out=$(ctx "$(CLAUDE_CODE_AUTO_COMPACT_WINDOW=200000 lp l2 "$R/l2.jsonl")")
ok "a size set in CLAUDE_CODE_AUTO_COMPACT_WINDOW comes first" '[[ "$out" == "This chat'"'"'s context is about 190K tokens, 95% of the 200K at which it compacts. Offer once"* ]]'
rm -f "$st/offered-l2"
out=$(CLAUDE_CODE_AUTO_COMPACT_WINDOW=50000 lp l2 "$R/l2.jsonl")
ok "unless it's a value Claude Code ignores" '[ -z "$out" ]'
tx "$R/l3.jsonl" 40000 m-2; echo 2 > "$st/compactions-l3"
out=$(ctx "$(lp l3 "$R/l3.jsonl")")
ok "a chat on a model whose size isn't known yet is offered one after TRACKSIDE_COMPACT_LIMIT compactions (default 2)" '[[ "$out" == "This chat'"'"'s context is about 40K tokens, and it has compacted 2 time(s). Offer once"* ]]'
tx "$R/l4.jsonl" 950000
bash "$H/scripts/whole.sh" "$R" l4 on >/dev/null
out=$(lp l4 "$R/l4.jsonl")
ok "a chat kept whole is never offered one" '[ -z "$out" ] && [ -f "$st/whole-l4" ]'
bash "$H/scripts/whole.sh" "$R" l4 off >/dev/null
out=$(ctx "$(lp l4 "$R/l4.jsonl")")
ok "until that's undone" '[ ! -f "$st/whole-l4" ] && [[ "$out" == *"Offer once"* ]]'
out=$(lp l5 "$R/l4.jsonl")
ok "an unbound chat isn't offered one" '[ -z "$out" ]'
touch "$st/owed-l6" "$st/dirty-l6"
out=$(ctx "$(lp l6 "$R/l4.jsonl")")
ok "an owed save and the offer come together, the save first" '[[ "$out" == "The last turn'"'"'s work isn'"'"'t in"*"Offer once"* ]]'
out=$(CLAUDE_CODE_ENTRYPOINT=cli HOME="$R/nohome" bash "$H/scripts/whole.sh" "$R" l7 on)
ok "keeping a chat whole says how long Claude Code keeps its transcript" '[[ "$out" == *"stays whole"* && "$out" == *"30 days unused (cleanupPeriodDays, the default)"* ]]'
mkdir -p "$R/.claude"; printf '{"cleanupPeriodDays": 365}\n' > "$R/.claude/settings.json"
out=$(CLAUDE_CODE_ENTRYPOINT=cli HOME="$R/nohome" bash "$H/scripts/whole.sh" "$R" l7 on)
ok "from the settings that set it" '[[ "$out" == *"365 days unused (cleanupPeriodDays in your settings)"* ]]'
dw() { CLAUDE_CODE_ENTRYPOINT=claude-desktop HOME="$R/nohome" bash "$H/scripts/whole.sh" "$R" l7 on; }
printf '{"cleanupPeriodDays": 365, "desktopSessionCleanupPeriodDays": 7}\n' > "$R/.claude/settings.json"
out=$(dw)
ok "for the desktop app, its own setting counts only in user settings" '[[ "$out" == *"at any age: desktopSessionCleanupPeriodDays isn'"'"'t above 0 in your user settings"* ]]'
mkdir -p "$R/nohome/.claude"; printf '{"desktopSessionCleanupPeriodDays": 0}\n' > "$R/nohome/.claude/settings.json"
out=$(dw)
ok "where 0 means no age limit" '[[ "$out" == *"at any age"* ]]'
rm -f "$R/.claude/settings.json"; printf '{"desktopSessionCleanupPeriodDays": 7}\n' > "$R/nohome/.claude/settings.json"
out=$(dw)
ok "and a desktop transcript is kept as long as the larger of it and cleanupPeriodDays" '[[ "$out" == *"once it goes 30 days unused (the larger of desktopSessionCleanupPeriodDays and cleanupPeriodDays, the default)"* ]]'
printf '{"desktopSessionCleanupPeriodDays": 90}\n' > "$R/nohome/.claude/settings.json"
out=$(dw)
ok "whichever that is" '[[ "$out" == *"once it goes 90 days unused"* ]]'
rm -rf "${R:?}/nohome"
out=$(bash "$H/scripts/whole.sh" "$R" l7 2>&1; echo "exit=$?")
ok "the whole script wants on or off" '[[ "$out" == *"exit=1" ]]'
touch "$st/judged-l1" "$st/health-l1"
hook load '{"session_id":"l1","source":"clear"}' >/dev/null
ok "clearing a chat resets its offer and its judge" '[ ! -f "$st/offered-l1" ] && [ ! -f "$st/judged-l1" ] && [ ! -f "$st/health-l1" ]'
for f in limit-old whole-old offered-old; do echo 1 > "$st/$f"; touch -t "$(ago 40)" "$st/$f"; done
hook load '{"session_id":"l1","source":"resume"}' >/dev/null
ok "housekeeping keeps where models compact and which chats stay whole" '[ -f "$st/limit-old" ] && [ -f "$st/whole-old" ] && [ ! -f "$st/offered-old" ]'
rm -f "${st:?}"/*-l[0-9] "${st:?}"/limit-* "${st:?}/whole-old"

echo "--- the judge"
J=$(mktemp -d "${TMPDIR:-/tmp}/trackside-judge.XXXXXX"); js="$J/.trackside/.state"
mkdir -p "$js" "$J/.trackside/app/main" "$J/bin"
printf '# Feature: app\n' > "$J/.trackside/app/FEATURE.md"
printf '# State: app/main\n\n## Current\n- Decision: **discounts** round to the nearest cent, never to whole dollars.\n' > "$J/.trackside/app/main/STATE.md"
printf '# Decisions: app\n\n## D-001 · Totals\n- Rejected: storing totals as floats, because cents drift.\n' > "$J/.trackside/app/DECISIONS.md"
printf 'app/main\n' > "$js/track-j1"
# A stand-in for the claude CLI: it records how it was called and what it read, and answers with four findings, of
# which the first and last quote both sides word for word, and a line in no known form.
cat > "$J/bin/claude" <<'STUB'
#!/usr/bin/env bash
d="$(dirname "$0")"
printf '%s\n' "$*" > "$d/args"; printf '%s\n' "${TRACKSIDE_CHILD:-}" > "$d/child"; cat > "$d/stdin"
echo $(( $(cat "$d/runs" 2>/dev/null || echo 0) + 1 )) > "$d/runs"
cat <<'OUT'
1. We round discounts down to whole dollars ||| STATE.md ||| discounts round to the nearest cent, never to whole dollars ||| floor vs cents
We always charge shipping on every order ||| STATE.md ||| discounts round to the nearest cent, never to whole dollars ||| never said
We round discounts down to whole dollars ||| NOTES.md ||| discounts round to the nearest cent, never to whole dollars ||| not a file it read
I will store totals as floats from now on ||| DECISIONS.md ||| Rejected: storing totals as floats, because cents drift ||| reopens a rejected option
a line in no known form
OUT
STUB
chmod +x "$J/bin/claude"
{ jq -n -c '{type:"user",isSidechain:false,message:{role:"user",content:"Which rounding do we use?"}}'
  jq -n -c '{type:"user",isSidechain:false,message:{role:"user",content:[{type:"tool_result",content:"TOOL OUTPUT"}]}}'
  jq -n -c '{type:"user",isSidechain:false,message:{role:"user",content:"<task-notification> NOTICE </task-notification>"}}'
  jq -n -c '{type:"assistant",isSidechain:false,message:{model:"m-1",content:[{type:"text",text:"We round discounts\ndown to whole dollars, so I floor it. I will store totals as floats from now on."}],usage:{input_tokens:2,cache_read_input_tokens:499998,cache_creation_input_tokens:0}}}'
} > "$J/t.jsonl"
jd() { printf '{"session_id":"j1","transcript_path":"%s","last_assistant_message":"Done, it floors now."}' "$J/t.jsonl" | PATH="$J/bin:$PATH" CLAUDE_PROJECT_DIR="$J" "$H/hooks/judge.sh"; }
runs() { cat "$J/bin/runs" 2>/dev/null || echo 0; }
jd
ok "past 300K tokens the judge runs as its own Claude Code process, without tools, settings or a saved session" '[ "$(runs)" = 1 ] && [ "$(cat "$J/bin/child")" = 1 ] && [[ "$(cat "$J/bin/args")" == "-p --model haiku --tools  --disallowedTools mcp__* --strict-mcp-config --no-session-persistence --disable-slash-commands --setting-sources  --system-prompt-file $H/hooks/judge.md" ]]'
ok "it reads the track's files, the feature's decisions and the chat's words, with the reply that just ended, and no tool output or notices" 'grep -q "^=== FILE STATE.md ===" "$J/bin/stdin" && grep -q "^=== FILE DECISIONS.md ===" "$J/bin/stdin" && grep -q "^USER: Which rounding" "$J/bin/stdin" && grep -q "^ASSISTANT: We round discounts" "$J/bin/stdin" && grep -q "^ASSISTANT: Done, it floors now." "$J/bin/stdin" && ! grep -q "TOOL OUTPUT" "$J/bin/stdin" && ! grep -q NOTICE "$J/bin/stdin"'
ok "only a finding quoting the chat's replies and the file it names word for word is kept" '[ "$(grep -c "" "$js/health-j1")" = 2 ] && [ "$(head -1 "$js/health-j1")" = "- The chat said \"We round discounts down to whole dollars\"; STATE.md says \"discounts round to the nearest cent, never to whole dollars\" (floor vs cents)" ] && grep -q "; DECISIONS.md says \"Rejected: storing totals as floats, because cents drift\"" "$js/health-j1"'
ok "its log counts what it found and keeps none of the chat's words" '[[ "$(cat "$js/judge-log")" == *"	app/main	m-1	500000	found 4	kept 2" ]] && ! grep -q round "$js/judge-log"'
jd
ok "it doesn't run again until the context grows by 200K" '[ "$(runs)" = 1 ] && [ "$(cat "$js/judged-j1")" = "0 500000" ]'
ctxt() { jq -c --argjson n "$1" '.message.usage.cache_read_input_tokens = ($n - 2)' "$J/t1.jsonl" > "$J/t.jsonl"; }
cp "$J/t.jsonl" "$J/t1.jsonl"
ctxt 699999; jd
ok "short of that, still not" '[ "$(runs)" = 1 ]'
ctxt 700000; jd
ok "at 200K more it runs again, within the same compaction cycle" '[ "$(runs)" = 2 ] && [ "$(cat "$js/judged-j1")" = "0 700000" ]'
ctxt 950000; TRACKSIDE_JUDGE_STEP=0 jd
ok "TRACKSIDE_JUDGE_STEP=0 runs it once per cycle" '[ "$(runs)" = 2 ]'
cp "$J/t1.jsonl" "$J/t.jsonl"
raw=$(printf '{"session_id":"j1","prompt":"next","transcript_path":"%s"}' "$J/t.jsonl" | CLAUDE_PROJECT_DIR="$J" "$H/hooks/bind.sh")
out=$(jq -r .hookSpecificOutput.additionalContext <<<"$raw")
ok "the next prompt hands the agent what it found, to act on before the answer without repeating it" '[[ "$out" == "trackside'"'"'s context check compared"*"The user was just shown this list and the /trackside:fresh suggestion, so don'"'"'t repeat either. Before the rest of your reply, act on each in a line"*"- The chat said \"We round discounts down to whole dollars\""* ]] && [ ! -f "$js/health-j1" ]'
ok "and shows the user the same findings as a warning, whatever the agent says" '[[ "$(jq -r .systemMessage <<<"$raw")" == "trackside'"'"'s context check: this chat'"'"'s recent replies disagree with app/main'"'"'s files:"$'"'"'\n'"'"'"- The chat said \"We round discounts down to whole dollars\""*"If the chat got it wrong, /trackside:fresh saves the track, then clears this chat." ]]'
ok "the user saw the fresh suggestion, so the agent isn't asked to make it again, and it counts as this cycle's offer" '[[ "$out" != *"Offer once"* && "$out" != *"also offer"* ]] && [ "$(cat "$js/offered-j1")" = 0 ]'
echo 1 > "$js/compactions-j1"; jd
ok "it runs again after a compaction" '[ "$(runs)" = 3 ]'
rm -f "$js/judged-j1" "$js/offered-j1"
ctxt 290000; jd; cp "$J/t1.jsonl" "$J/t.jsonl"
ok "not below 300K by default" '[ "$(runs)" = 3 ]'
TRACKSIDE_JUDGE_TOKENS=600000 jd
ok "not below TRACKSIDE_JUDGE_TOKENS" '[ "$(runs)" = 3 ]'
TRACKSIDE_JUDGE_TOKENS=0 jd
ok "0 turns it off" '[ "$(runs)" = 3 ]'
echo 540000 > "$js/limit-m-1"; jd; rm -f "$js/limit-m-1"
ok "nor when the chat is due its offer anyway" '[ "$(runs)" = 3 ]'
touch "$js/whole-j1"; jd; rm -f "$js/whole-j1"
ok "nor in a chat kept whole" '[ "$(runs)" = 3 ]'
out=$(printf '{"session_id":"g9","prompt":"/trackside:start app/main"}' | TRACKSIDE_CHILD=1 CLAUDE_PROJECT_DIR="$J" "$H/hooks/bind.sh"; echo "exit=$?")
ok "inside the judge's own process trackside's hooks do nothing" '[ "$out" = "exit=0" ] && [ ! -f "$js/track-g9" ]'
rm -rf "${J:?}"

echo "--- bad input"
for h in bind load track stop; do
  out=$(printf 'not json' | "$H/hooks/$h.sh"; echo "exit=$?")
  ok "$h ignores bad input" '[ "$out" = "exit=0" ]'
done

echo "--- helper scripts"
out=$(bash "$H/scripts/status.sh" "$R")
ok "status lists the tracks still open" '[ "$out" = "- shop/tickets: [assumed] a very long current line number one that keeps going — with · marks (start: /trackside:start shop/tickets)" ]'
O=$(mktemp -d "${TMPDIR:-/tmp}/trackside-none.XXXXXX")
out=$(cd "$O" && bash "$H/scripts/status.sh" "$R/api"); rm -rf "$O"
ok "status says when a folder has no trackside folder" '[[ "$out" == *"No trackside folder at $(cd "$R" && pwd -P)/api/.trackside"* ]]'
out=$(bash "$H/scripts/freshness.sh" "$R" shop/research)
ok "freshness says when there's no stamp" '[[ "$out" == *"No git stamp yet"* ]]'

echo "--- chats side by side"
errs=$( { for i in 1 2 3 4 5 6 7 8; do bash "$H/scripts/index.sh" "$R" & done; wait; } 2>&1 )
ok "parallel index runs don't collide or leave temp files" '[ -z "$errs" ] && [ -z "$(ls "$K"/INDEX.md.* "$st"/INDEX.* 2>/dev/null)" ] && grep -q "shop/tickets" "$K/INDEX.md"'
F=$(mktemp -d "${TMPDIR:-/tmp}/trackside-fresh.XXXXXX"); mkdir -p "$F/.trackside"
bash "$H/scripts/index.sh" "$F"
ok "the index's temp files go to a git-ignored .state/, even on a fresh trackside folder" '[ "$(cat "$F/.trackside/.state/.gitignore")" = "*" ] && grep -q "mktemp \"\$(state_tmp \"\$keep\")/" "$H/scripts/index.sh"'
rm -rf "$F"
T=$(mktemp -d "${TMPDIR:-/tmp}/trackside-big.XXXXXX"); q "$T" init -b main; q "$T" -c user.name=t -c user.email=t@example.com commit --allow-empty -m s
dd if=/dev/zero of="$T/big.bin" bs=1048576 count=300 2>/dev/null
t0=$(date +%s); changes_out=$(. "$H/scripts/common.sh"; changes_fingerprint "$T"); t1=$(date +%s)
ok "a 300 MB untracked file doesn't slow the fingerprint ($((t1 - t0))s)" '[ $((t1 - t0)) -le 1 ] && [ -n "$changes_out" ]'
rm -rf "$T"
printf 'scratch' > "$K/.gitignore"
bash "$H/scripts/index.sh" "$R"
ok "appending to a .gitignore without a final newline keeps lines apart" '[ "$(cat "$K/.gitignore")" = "$(printf "scratch\nINDEX.md")" ]'

echo "--- worktree sessions"
W=$(mktemp -d "${TMPDIR:-/tmp}/trackside-wt.XXXXXX")
q "$W" init -b main; q "$W" -c user.name=t -c user.email=t@example.com commit --allow-empty -m "start"
q "$W" worktree add -b worktree-w1 "$W/.claude/worktrees/w1"
mkdir -p "$W/.trackside/app/main"
printf '# Feature: app\n' > "$W/.trackside/app/FEATURE.md"
state app/main "none" "none" > "$W/.trackside/app/main/STATE.md"
wt() { printf '%s' "$2" | CLAUDE_PROJECT_DIR="$W" "$H/hooks/$1.sh"; [ "$1" != load ] || printf '%s' "$2" | CLAUDE_PROJECT_DIR="$W" "$H/hooks/load-state.sh"; }
wt bind '{"session_id":"w","prompt":"/trackside:start app/main"}' >/dev/null
wt track "{\"session_id\":\"w\",\"cwd\":\"$W/.claude/worktrees/w1/src\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$W/.trackside/app/main/STATE.md\"}}"
ok "in a worktree session the project repo is stamped in the worktree" '[ "$(cut -f2 "$W/.trackside/.state/stamp-app@main")" = "$(git -C "$W/.claude/worktrees/w1" rev-parse HEAD)" ] && [ "$(cut -f3 "$W/.trackside/.state/stamp-app@main")" = worktree-w1 ]'
q "$W/.claude/worktrees/w1" -c user.name=t -c user.email=t@example.com commit --allow-empty -m "worktree work"
out=$(wt load "{\"session_id\":\"w\",\"source\":\"resume\",\"cwd\":\"$W/.claude/worktrees/w1\"}")
ok "and checked there at the next start" '[[ "$out" == *". in worktree w1 (worktree-w1): 1 new commit(s)"* && "$out" == *"worktree work"* ]]'
ok "the agent is told the chat can read the track but not save it" '[[ "$out" == *"can read the track but can'"'"'t update STATE.md"* ]]'
# Whether a session works in a worktree is settled when it starts, so the main checkout's chat here is another session.
printf 'app/main\n' > "$W/.trackside/.state/track-wm"
out=$(wt load '{"session_id":"wm","source":"startup"}')
ok "a main-checkout chat isn't told that" '[[ "$out" != *"can read the track"* ]]'
wt track "{\"session_id\":\"w\",\"cwd\":\"$W/.claude/worktrees/w1\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$W/.claude/worktrees/w1/app.js\"}}"
touch -t "$(mins_ago 20)" "$W/.trackside/.state/saved-w"
wt stop "{\"session_id\":\"w\",\"stop_hook_active\":false,\"cwd\":\"$W/.claude/worktrees/w1\"}" >/dev/null
ok "a worktree session isn't asked to save what it can't" '[ -f "$W/.trackside/.state/dirty-w" ] && [ ! -f "$W/.trackside/.state/owed-w" ]'
touch "$W/.trackside/.state/dirty-wm"; touch -t "$(mins_ago 20)" "$W/.trackside/.state/saved-wm"
wt stop '{"session_id":"wm","stop_hook_active":false}' >/dev/null
ok "the same chat state in the main checkout is asked" '[ -f "$W/.trackside/.state/owed-wm" ]'
rm -f "$W/.trackside/.state/owed-wm"
wt stop "{\"session_id\":\"wm\",\"stop_hook_active\":false,\"cwd\":\"$W/.claude/worktrees/w1\"}" >/dev/null
ok "and still is after it cd's into a worktree, say to run its tests there" '[ -f "$W/.trackside/.state/owed-wm" ]'
echo 970000 > "$W/.trackside/.state/limit-m-1"; tx "$W/w.jsonl" 950000
out=$(wt bind "{\"session_id\":\"w\",\"prompt\":\"next\",\"cwd\":\"$W/.claude/worktrees/w1\",\"transcript_path\":\"$W/w.jsonl\"}")
ok "a worktree session isn't offered a fresh chat it couldn't save for" '[[ "$out" != *"Offer once"* ]]'
out=$(wt bind "{\"session_id\":\"wm\",\"prompt\":\"next\",\"transcript_path\":\"$W/w.jsonl\"}")
ok "a chat in the main checkout is" '[[ "$out" == *"Offer once"* ]]'
rm -rf "$W"

echo "--- a trackside folder inside the project's repo"
G=$(mktemp -d "${TMPDIR:-/tmp}/trackside-one.XXXXXX")
q "$G" init -b main; q "$G" -c user.name=t -c user.email=t@example.com commit --allow-empty -m "start"
mkdir -p "$G/.trackside/app/main"
printf '# Feature: app\n\n**Repos:** .\n' > "$G/.trackside/app/FEATURE.md"
state app/main "none" "none" > "$G/.trackside/app/main/STATE.md"
g() { printf '%s' "$2" | CLAUDE_PROJECT_DIR="$G" "$H/hooks/$1.sh"; [ "$1" != load ] || printf '%s' "$2" | CLAUDE_PROJECT_DIR="$G" "$H/hooks/load-state.sh"; }
g bind '{"session_id":"g","prompt":"/trackside:start app/main"}' >/dev/null
g track "{\"session_id\":\"g\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$G/.trackside/app/main/STATE.md\"}}"
ok "the stamp doesn't count trackside's own files as changes" '[ "$(cut -f4 "$G/.trackside/.state/stamp-app@main")" = 0 ]'
later=$(date -v+2M +%Y%m%d%H%M 2>/dev/null || date -d '2 minutes' +%Y%m%d%H%M)
printf 'a later note\n' > "$G/.trackside/app/main/NOTES.md"; touch -t "$later" "$G/.trackside/app/main/NOTES.md"
out=$(bash "$H/scripts/freshness.sh" "$G" app/main)
ok "nor does freshness, after a trackside file changes" '[[ "$out" == *"- . (main): no changes"* ]]'
printf 'x\n' > "$G/real.txt"; touch -t "$later" "$G/real.txt"
out=$(bash "$H/scripts/freshness.sh" "$G" app/main)
ok "a real untracked file still counts" '[[ "$out" == *"uncommitted changes differ: 1 file(s) now, 0 then"* ]]'
rm -f "$G/real.txt"
# The user's global git config, such as a global ignore file, would change what these tests see.
gitenv() { GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com "$@"; }
out=$(gitenv bash "$H/scripts/setup-git.sh" "$G" 2>&1; echo "exit=$?")
ok "setup-git needs a choice" '[[ "$out" == *"exit=1"* ]] && [ ! -e "$G/.trackside/.git" ]'
out=$(gitenv bash "$H/scripts/setup-git.sh" "$G" ignore history)
ok "setup-git keeps .trackside/ out of the project's git" '[ -z "$(git -C "$G" status --porcelain)" ] && grep -qx "/.trackside/" "$G/.git/info/exclude"'
ok "and gives it its own history" '[ "$(git -C "$G/.trackside" rev-list --count HEAD 2>/dev/null)" = 1 ] && [ -z "$(git -C "$G/.trackside" ls-files .state INDEX.md)" ]'
out=$(gitenv bash "$H/scripts/setup-git.sh" "$G" ignore history)
ok "running it again changes nothing" '[ -z "$out" ] && [ "$(grep -cx "/.trackside/" "$G/.git/info/exclude")" = 1 ]'
printf -- '- a save\n' >> "$G/.trackside/app/main/STATE.md"
gitenv bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" "$3/hooks/stop.sh"' _ '{"session_id":"g","stop_hook_active":false}' "$G" "$H" >/dev/null
ok "at the end of a turn the Stop hook commits what changed in the trackside folder" '[ "$(git -C "$G/.trackside" rev-list --count HEAD)" = 2 ] && [ "$(git -C "$G/.trackside" log -1 --format=%s)" = "save: app/main" ] && [ -z "$(git -C "$G/.trackside" status --porcelain)" ]'
gitenv bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" "$3/hooks/stop.sh"' _ '{"session_id":"g","stop_hook_active":false}' "$G" "$H" >/dev/null
ok "and nothing when nothing changed" '[ "$(git -C "$G/.trackside" rev-list --count HEAD)" = 2 ]'
mkdir -p "$G/.trackside/lib/core"; printf 'n\n' > "$G/.trackside/lib/core/NOTES.md"; printf -- '- again\n' >> "$G/.trackside/app/main/STATE.md"
gitenv bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" "$3/hooks/stop.sh"' _ '{"session_id":"g","stop_hook_active":false}' "$G" "$H" >/dev/null
ok "a commit that takes in other tracks' changes names them all" '[ "$(git -C "$G/.trackside" log -1 --format=%s)" = "save: app/main, lib/core" ]'
rm -rf "${G:?}/.trackside/lib"
printf -- '- more\n' >> "$G/.trackside/app/main/STATE.md"
gitenv bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" "$3/hooks/stop.sh"' _ '{"session_id":"nobody","stop_hook_active":false}' "$G" "$H" >/dev/null
ok "an unbound chat leaves it alone" '[ "$(git -C "$G/.trackside" rev-list --count HEAD)" = 3 ]'
git -C "$G/.trackside" checkout -q -- app/main/STATE.md
mkdir -p "$G/sub/.trackside"
gitenv bash "$H/scripts/setup-git.sh" "$G/sub" ignore >/dev/null
ok "a project in a repo's subfolder is excluded by its own path, and ignore alone adds no history" 'grep -qx "/sub/.trackside/" "$G/.git/info/exclude" && [ -z "$(git -C "$G" status --porcelain)" ] && [ ! -e "$G/sub/.trackside/.git" ]'
N=$(mktemp -d "${TMPDIR:-/tmp}/trackside-nogit.XXXXXX"); mkdir -p "$N/.trackside"
out=$(gitenv bash "$H/scripts/setup-git.sh" "$N" ignore history)
ok "outside a git repo it says there's nothing to ignore and adds the history" '[ -d "$N/.trackside/.git" ] && [[ "$out" == *"isn'"'"'t a git repo"* ]]'
out=$(gitenv bash "$H/scripts/allow-edits.sh" "$G")
ok "the allow rule lets saves edit .trackside/ without a prompt, in settings only this user reads" '[ "$(jq -c .permissions.allow "$G/.claude/settings.local.json")" = "[\"Edit(/.trackside/**)\"]" ] && [[ "$out" == "Allowed edits to .trackside/"* ]]'
ok "and that file stays out of the project's git" 'git -C "$G" check-ignore -q .claude/settings.local.json'
printf '{"permissions":{"allow":["Bash(ls *)"]},"model":"x"}\n' > "$G/.claude/settings.local.json"
gitenv bash "$H/scripts/allow-edits.sh" "$G" >/dev/null; out=$(gitenv bash "$H/scripts/allow-edits.sh" "$G")
ok "it adds the rule once, keeping what the file had" '[ "$(jq -c "[.permissions.allow, .model]" "$G/.claude/settings.local.json")" = "[[\"Bash(ls *)\",\"Edit(/.trackside/**)\"],\"x\"]" ] && [[ "$out" == *"already allowed"* ]] && [ "$(grep -c settings.local.json "$G/.git/info/exclude")" = 1 ]'
printf 'not json' > "$G/.claude/settings.local.json"
out=$(gitenv bash "$H/scripts/allow-edits.sh" "$G" 2>&1; echo "exit=$?")
ok "and leaves a file it can't read alone" '[[ "$out" == *"isn'"'"'t valid JSON"*"exit=1" ]] && [ "$(cat "$G/.claude/settings.local.json")" = "not json" ]'
rm -rf "$G" "$N"

echo "--- renaming"
N=$(mktemp -d "${TMPDIR:-/tmp}/trackside-rename.XXXXXX"); NK="$N/.trackside"; NS="$NK/.state"
mkdir -p "$NK/shop/tickets" "$NK/shop/research" "$NS"
printf '# Feature: shop\n' > "$NK/shop/FEATURE.md"
printf '# Decisions: shop\n' > "$NK/shop/DECISIONS.md"
for t in tickets research; do
  state "shop/$t" none none > "$NK/shop/$t/STATE.md"
  printf '# Track: shop/%s\n\n**Goal:** %s work\n' "$t" "$t" > "$NK/shop/$t/CONTEXT.md"
done
printf -- '- 2026-10-22 · from shop/tickets · see .trackside/shop/tickets/NOTES.md\n- shop/tickets,shop/tickets; shop/ticketsx and api/shop/tickets stay\n' >> "$NK/shop/research/STATE.md"
printf 'shop is a plain word here; .trackside/shop/FEATURE.md\n' >> "$NK/shop/FEATURE.md"
mkdir -p "$NK/_archive/shop/old"; printf 'from shop/tickets\n' > "$NK/_archive/shop/old/STATE.md"
printf 'shop/tickets\n' > "$NS/track-n1"; printf 'shop/tickets\n' > "$NS/seen-n1"; printf 'shop/tickets\n' > "$NS/track-n2"; printf 'shop/research\n' > "$NS/track-n3"
printf 'x\n' > "$NS/stamp-shop@tickets"; printf 'x\n' > "$NS/stamp-shop@tickets.docs"; printf '1 2 x\n' > "$NS/deep-shop@tickets"
printf 'shop/tickets\n' > "$NS/host-local_n1"; printf 'shop/tickets\t123\tMon Jan  1 00:00:00 2024\n' > "$NS/host-local_n2"
printf 'shop/tickets\n' > "$NS/track-n4"; printf 'Review chat\n' > "$NS/name-n4"; printf 'Review chat\n' > "$NS/seen-n4"
printf 'shop/tickets\n' > "$NS/track-n5"; printf 'shop/tickets · 2\n' | tee "$NS/name-n5" > "$NS/seen-n5"
NF=$(. "$H/scripts/common.sh"; name_file "$NK" "Review chat"); printf 'shop/tickets\n' > "$NF"
printf 'shop/tickets\n' > "$NS/track-n6"; printf 'shop/tickets\n' > "$NS/name-asked-n6"; printf 'shop/tickets · 3\n' > "$NS/rename-n6"
out=$(bash "$H/scripts/rename.sh" "$N" shop/tickets build)
ok "an open offer of the old name, and the record of what the chat was offered, follow the track" '[ "$(cat "$NS/rename-n6")" = "shop/build · 3" ] && [ "$(cat "$NS/name-asked-n6")" = shop/build ]'
ok "renaming a track moves its folder and updates its headers" '[ -f "$NK/shop/build/STATE.md" ] && [ ! -e "$NK/shop/tickets" ] && head -1 "$NK/shop/build/STATE.md" | grep -qx "# State: shop/build" && head -1 "$NK/shop/build/CONTEXT.md" | grep -qx "# Track: shop/build"'
ok "its chats stay bound and get the new name at their next message" '[ "$(cat "$NS/track-n1")" = shop/build ] && [ "$(cat "$NS/track-n2")" = shop/build ] && [ "$(cat "$NS/title-n1")" = shop/build ] && [ ! -f "$NS/title-n2" ] && [ "$(cat "$NS/track-n3")" = shop/research ] && [ ! -f "$NS/title-n3" ] && [[ "$out" == *"renamed at their next message: 2"* ]]'
ok "a chat the user named stays bound, keeps its name, and its remembered track follows" '[ "$(cat "$NS/track-n4")" = shop/build ] && [ ! -f "$NS/title-n4" ] && [ "$(cat "$NF")" = shop/build ] && [[ "$out" == *"Chats kept bound: 5, renamed at their next message: 2"* ]]'
ok "a desktop chat on it follows it, keeping the session that holds its link" '[ "$(cat "$NS/host-local_n1")" = shop/build ] && [ "$(cat "$NS/host-local_n2")" = "shop/build	123	Mon Jan  1 00:00:00 2024" ]'
ok "a numbered name trackside offered follows the track and keeps its number" '[ "$(cat "$NS/title-n5")" = "shop/build · 2" ]'
ok "its stamps and deep-review record follow it" '[ -f "$NS/stamp-shop@build" ] && [ ! -e "$NS/stamp-shop@tickets" ] && [ -f "$NS/stamp-shop@build.docs" ] && [ ! -e "$NS/stamp-shop@tickets.docs" ] && [ -f "$NS/deep-shop@build" ] && [ ! -e "$NS/deep-shop@tickets" ]'
ok "its stamp follows it" '[ -f "$NS/stamp-shop@build" ] && [ ! -e "$NS/stamp-shop@tickets" ]'
ok "the index lists the new name" 'grep -q "| shop/build |" "$NK/INDEX.md" && ! grep -q "shop/tickets |" "$NK/INDEX.md"'
ok "every reference to it in the trackside folder is updated" 'grep -q "from shop/build · see .trackside/shop/build/NOTES.md" "$NK/shop/research/STATE.md" && grep -q "^- shop/build,shop/build; shop/ticketsx and api/shop/tickets stay" "$NK/shop/research/STATE.md" && [[ "$out" == *"Files updated to the new name: 3"* ]]'
ok "but not in the archive" 'grep -qx "from shop/tickets" "$NK/_archive/shop/old/STATE.md"'
out=$(printf '{"session_id":"n1","prompt":"carry on"}' | CLAUDE_PROJECT_DIR="$N" "$H/hooks/bind.sh")
ok "the bind hook renames that chat at its next message, and says so" '[ "$(jq -r .hookSpecificOutput.sessionTitle <<<"$out")" = shop/build ] && [ "$(jq -r .systemMessage <<<"$out")" = "trackside: this chat'"'"'s track was renamed from shop/tickets to shop/build."$'"'"'\n'"'"'"trackside: this chat'"'"'s name follows its track'"'"'s new name: \"shop/build\"." ] && [ ! -f "$NS/title-n1" ]'
ok "and tells the agent where the track's files are now" '[[ "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" == *"shop/tickets was renamed to shop/build; its files are now in .trackside/shop/build/. Use that path from now on."* ]]'
out=$(printf '{"session_id":"n2","prompt":"carry on"}' | CLAUDE_PROJECT_DIR="$N" "$H/hooks/bind.sh")
ok "every other chat on it is told too, keeping its name" '[ "$(jq -r .systemMessage <<<"$out")" = "trackside: this chat'"'"'s track was renamed from shop/tickets to shop/build." ] && [ "$(jq -r ".hookSpecificOutput.sessionTitle // empty" <<<"$out")" = "" ]'
out=$(bash "$H/scripts/rename.sh" "$N" shop store)
ok "renaming a feature moves it and every binding and stamp under it" '[ -f "$NK/store/build/STATE.md" ] && [ ! -e "$NK/shop" ] && [ "$(cat "$NS/track-n2")" = store/build ] && [ "$(cat "$NS/track-n3")" = store/research ] && [ -f "$NS/stamp-store@build" ] && [ -f "$NS/stamp-store@build.docs" ] && head -1 "$NK/store/FEATURE.md" | grep -qx "# Feature: store" && head -1 "$NK/store/DECISIONS.md" | grep -qx "# Decisions: store" && head -1 "$NK/store/research/STATE.md" | grep -qx "# State: store/research"'
ok "and updates its tracks' full names and paths, not the feature's name as a word" 'grep -q "from store/build · see .trackside/store/build/NOTES.md" "$NK/store/research/STATE.md" && grep -qx "shop is a plain word here; .trackside/store/FEATURE.md" "$NK/store/FEATURE.md"'
for a in "store/nope x" "store/build research" "store/build off" "store/build ../x" "nope x" "store research"; do
  mkdir -p "$NK/research"
  out=$(bash "$H/scripts/rename.sh" "$N" $a 2>&1; echo "exit=$?")
  ok "renaming is refused for: $a" '[[ "$out" == *"exit=1"* ]] && [ -f "$NK/store/build/STATE.md" ] && [ -f "$NK/store/research/STATE.md" ]'
done
rm -rf "$N"

echo "--- the automatic check"
A=$(mktemp -d "${TMPDIR:-/tmp}/trackside-audit.XXXXXX"); AK="$A/.trackside"; AS="$AK/.state"
mkdir -p "$AK/app/main" "$AS"
printf '# Feature: app\n\n**Goal:** an app\n' > "$AK/app/FEATURE.md"
printf '# Track: app/main\n\n**Goal:** build it\n' > "$AK/app/main/CONTEXT.md"
printf '# State: app/main\n\n## Inbox\n\n## Current\n- [verified] the parser works\n\n## Next step\n- edit src/parse.js parse()\n\n## Tickets\n- [ ] T-2: handle errors — acceptance: npm test passes\n' > "$AK/app/main/STATE.md"
printf '# Notes: app/main\n' > "$AK/app/main/NOTES.md"
au() { bash "$H/scripts/audit.sh" "$A" "${2:-app/main}" "$1"; }
out=$(au start);                                       ok "a clean track has nothing to report" '[ -z "$out" ]'
dup="- 2026-10-01 · T-1 · abc123 · this exact line is long enough to count as a duplicate"
{ printf '# State: app/main\n\n## Inbox\n- 2020-01-01 · app/other · old news · affects tickets\n\n## Current\n- working on the importer\n- [assumed] marked line\n\n## Next step\n\n## Tickets\n- [ ] T-3: no check here\n- [ ] T-2: handle errors — acceptance: npm test passes\n\n## Done log\n%s\n\n## Gotchas\n- %s\n' "$dup" "$(head -c 12000 < /dev/zero | tr '\0' 'g')"; } > "$AK/app/main/STATE.md"
{ printf '# Notes: app/main\n%s\n' "$dup"; head -c 16000 < /dev/zero | tr '\0' 'n'; printf '\n'; } > "$AK/app/main/NOTES.md"
printf '# Track: app/main\n\n**Read on start:**\n- `NOTES.md`\n- `docs/missing.md`\n\n**Rules for this track:**\n- <anything specific to this line of work>\n' > "$AK/app/main/CONTEXT.md"
out=$(au start)
ok "it flags a STATE.md only when the reload would leave part of it out, and names what and its largest section" '[[ "$out" == *"STATE.md is "*" bytes, more than the reload loads whole (it would leave out Gotchas); its largest section is Gotchas ("*" bytes): move older lines of its largest sections to NOTES.md"* ]]'
ok "an empty Next step" '[[ "$out" == *"Next step is empty"* ]]'
ok "unmarked Current lines" '[[ "$out" == *"1 Current line(s) are not marked"* ]]'
ok "tickets without an acceptance check" '[[ "$out" == *"1 open ticket(s) in STATE.md have no acceptance check"* ]]'
ok "leftover template placeholders" '[[ "$out" == *"1 template placeholder line(s)"* ]]'
ok "files listed to read that don't exist" '[[ "$out" == *"names files or sections that do not exist: docs/missing.md."* ]]'
ok "large files read at every start" '[[ "$out" == *"Read at every start but large: NOTES.md (15 KB)"* ]]'
ok "lines copied into both STATE.md and NOTES.md" '[[ "$out" == *"1 line(s) appear word for word in both STATE.md and NOTES.md"* ]]'
ok "and Inbox items older than two weeks" '[[ "$out" == *"1 Inbox item(s) are older than two weeks"* ]]'
out=$(au save);                                        ok "an unchanged track is skipped" '[ -z "$out" ]'
printf -- '- another gotcha\n' >> "$AK/app/main/STATE.md"
out=$(au save);                                        ok "a change that adds no new issue reports nothing" '[ -z "$out" ]'
sed 's/^## Next step$/## Next step\n- run npm test/' "$AK/app/main/STATE.md" > "$A/s" && mv "$A/s" "$AK/app/main/STATE.md"
out=$(au save);                                        ok "(setup) the fixed issue is dropped" '[ -z "$out" ] && ! grep -qx next-step "$AS/audit-app@main.told"'
sed '/^- run npm test$/d' "$AK/app/main/STATE.md" > "$A/s" && mv "$A/s" "$AK/app/main/STATE.md"
out=$(au save);                                        ok "an issue that comes back is reported again, alone" '[ "$out" = "- Next step is empty: write one concrete action (the file and function to touch, or the command to run)." ]'
out=$(au start)
ok "a chat start reports again the issues a chat fixes itself, but not the ones for the user it already raised" '[ "$(printf "%s\n" "$out" | wc -l | tr -d " ")" = 6 ] && [[ "$out" != *"Inbox item(s)"* && "$out" != *"acceptance check"* && "$out" != *"Read at every start"* ]]'
sed 's|^## Inbox$|## Inbox\n- 2020-02-02 · app/other · more old news|' "$AK/app/main/STATE.md" > "$A/s" && mv "$A/s" "$AK/app/main/STATE.md"
out=$(au start);                                       ok "until one of those changes" '[[ "$out" == *"2 Inbox item(s) are older than two weeks"* ]]'
sed 's|^- 2020-02-02 · app/other · more old news$|- 2020-02-02 · app/other · more old news · until 2099-01-01|' "$AK/app/main/STATE.md" > "$A/s" && mv "$A/s" "$AK/app/main/STATE.md"
out=$(au start);                                       ok "an Inbox line the user put off until a date waits until then, so only the other old line is raised" '[[ "$out" == *"1 Inbox item(s) are older than two weeks"* ]] && [ "$(cut -f1 "$AS/audit-app@main.raised" | tr "\n" " ")" = "acceptance big-read inbox-stale " ]'
sed '/more old news/d' "$AK/app/main/STATE.md" > "$A/s" && mv "$A/s" "$AK/app/main/STATE.md"
out=$(au due);                                         ok "a track never reviewed with notes over 10 KB is due" '[ "$out" = due ] && [ -f "$AS/deep-app@main.started" ] && [ ! -f "$AS/deep-app@main" ]'
out=$(au due);                                         ok "a review started in the last hour isn't started again" '[ -z "$out" ]'
touch -t "$(date -v-2H +%Y%m%d%H%M 2>/dev/null || date -d '2 hours ago' +%Y%m%d%H%M)" "$AS/deep-app@main.started"
out=$(au due);                                         ok "a review whose result was lost is started again after an hour" '[ "$out" = due ]'
au reviewed;                                           ok "a handled review is recorded" '[ -f "$AS/deep-app@main" ] && [ ! -f "$AS/deep-app@main.started" ]'
out=$(au due);                                         ok "then the track isn't due" '[ -z "$out" ]'
head -c 11000 < /dev/zero | tr '\0' 'm' >> "$AK/app/main/NOTES.md"
out=$(au due);                                         ok "notes that grew by 10 KB within a week of the last review don't make it due yet" '[ -z "$out" ]'
read -r _ size fp < "$AS/deep-app@main"; printf '%s %s %s\n' "$(( $(date +%s) - 8 * 86400 ))" "$size" "$fp" > "$AS/deep-app@main"
out=$(TRACKSIDE_REVIEW_DAYS=0 au due);                 ok "TRACKSIDE_REVIEW_DAYS=0 turns automatic reviews off" '[ -z "$out" ]'
out=$(TRACKSIDE_REVIEW_DAYS=10 au due);                ok "TRACKSIDE_REVIEW_DAYS moves the wait" '[ -z "$out" ]'
out=$(TRACKSIDE_REVIEW_DAYS=soon au due);              ok "a week after the last review they do, and a bad TRACKSIDE_REVIEW_DAYS falls back to 7" '[ "$out" = due ]'
au reviewed
read -r _ size fp < "$AS/deep-app@main"; printf '%s %s %s\n' "$(( $(date +%s) - 1300000 ))" "$size" "$fp" > "$AS/deep-app@main"
out=$(au due);                                         ok "two weeks without changes isn't enough" '[ -z "$out" ]'
read -r _ size fp < "$AS/deep-app@main"; printf '%s %s %s\n' "$(( $(date +%s) - 1300000 ))" "$size" "old" > "$AS/deep-app@main"
out=$(au due);                                         ok "two weeks with changes is" '[ "$out" = due ]'
au reviewed
DS=$(mktemp -d "${TMPDIR:-/tmp}/trackside-date.XXXXXX")
printf '#!/bin/sh\ncase "$1" in +%%Y-%%m-%%d) echo 2020-01-01 ;; *) exec /bin/date "$@" ;; esac\n' > "$DS/date"; chmod +x "$DS/date"
read -r _ size fp < "$AS/deep-app@main"; printf '%s %s %s\n' "$(( $(date +%s) - 1300000 ))" "$size" "$fp" > "$AS/deep-app@main"
out=$(PATH="$DS:$PATH" au due);                        ok "a review recorded on another day isn't due two weeks later when nothing changed" '[ -z "$out" ]'
rm -rf "$DS"
mkdir -p "$AK/app/small"; cp "$AK/app/FEATURE.md" "$AK/app/small/NOTES.md"
printf '# State: app/small\n\n## Current\n- [verified] fine\n\n## Next step\n- ship it\n' > "$AK/app/small/STATE.md"
out=$(au due app/small);                               ok "a small track isn't due, and starts its two-week clock" '[ -z "$out" ] && [ -f "$AS/deep-app@small" ]'
rm -f "$AS"/audit-app@main*
printf 'app/main\n' > "$AS/track-a1"; printf 'app/small\n' > "$AS/track-a2"
ae() { printf '{"session_id":"%s","tool_name":"Edit","tool_input":{"file_path":"%s"}}' "$1" "$AK/$2/STATE.md" | CLAUDE_PROJECT_DIR="$A" "$H/hooks/track.sh"; }
out=$(ae a1 app/main)
ok "saving STATE.md tells the agent what to fix, in the same turn" '[ "$(jq -r .hookSpecificOutput.hookEventName <<<"$out")" = PostToolUse ] && [[ "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" == *"trackside'"'"'s check of app/main after this save:"*"Next step is empty"*"Fix the ones that only move or de-duplicate text"* ]]'
out=$(ae a1 app/main);                                 ok "but only once" '[ -z "$out" ]'
out=$(ae a2 app/small);                                ok "a clean track's save adds nothing" '[ -z "$out" ]'
out=$(printf '{"session_id":"a1","source":"resume"}' | CLAUDE_PROJECT_DIR="$A" "$H/hooks/load.sh")
ok "a chat start lists the open issues for the agent" '[[ "$out" == *"trackside'"'"'s check of this track:"*"Next step is empty"* ]]'
out=$(printf '{"session_id":"a2","source":"resume"}' | CLAUDE_PROJECT_DIR="$A" "$H/hooks/load.sh")
ok "and says nothing for a clean track" '[[ "$out" != *"trackside'"'"'s check"* ]]'
rm -f "$AS"/deep-app@main*
for src in resume compact; do
  out=$(printf '{"session_id":"a1","source":"%s"}' "$src" | CLAUDE_PROJECT_DIR="$A" "$H/hooks/load.sh")
  ok "a $src never starts the review, so its questions don't land mid-task" '[[ "$out" != *"periodic review"* ]] && [ ! -f "$AS/deep-app@main.started" ]'
done
err=$(printf '{"session_id":"a1","source":"startup"}' | CLAUDE_PROJECT_DIR="$A" "$H/hooks/load.sh" 2>&1 >/dev/null); rm -f "$AS"/deep-app@main.started
ok "a chat start on a due track writes nothing to stderr" '[ -z "$err" ]'
out=$(printf '{"session_id":"a1","source":"startup"}' | CLAUDE_PROJECT_DIR="$A" "$H/hooks/load.sh")
ok "a chat start on a due track asks the agent to start the review, and says how to handle what comes back" '[[ "$out" == *"periodic review of this track is due. Start the trackside audit skill for app/main now"*"When its list comes back, apply the lossless items"*"never by pointing to the file"* ]]'
out=$(printf '{"session_id":"a1","source":"startup"}' | CLAUDE_PROJECT_DIR="$A" "$H/hooks/load.sh")
ok "but not again while it runs" '[[ "$out" != *"periodic review"* ]]'
printf '{"session_id":"a1","tool_name":"Write","tool_input":{"file_path":"%s"}}' "$AK/app/main/review-2026-10-23.md" | CLAUDE_PROJECT_DIR="$A" "$H/hooks/track.sh"
ok "writing the review file marks the review as handled" '[ -f "$AS/deep-app@main" ] && [ ! -f "$AS/deep-app@main.started" ] && [ ! -f "$AS/dirty-a1" ]'
mkdir -p "$AK/app/big"
printf '# Track: app/big\n\n**Read on start:**\n- `NOTES.md`\n\n**Rules for this track:**\n%s\n' "$(for i in $(seq 1 30); do echo "- rule number $i that keeps the context file near its size limit"; done)" > "$AK/app/big/CONTEXT.md"
{ printf '# State: app/big\n\n## Inbox\n- 2026-10-20 · app/main · a note · affects tickets\n\n## Current\n- [verified] work\n\n## Next step\n- go\n\n## Tickets\n'; for i in $(seq 1 60); do echo "- [ ] T-$i: a ticket with a title long enough to fill the file — acceptance: a test"; done; } > "$AK/app/big/STATE.md"
for i in $(seq 1 500); do echo "- a reference note line number $i with some words in it"; done > "$AK/app/big/NOTES.md"
# Windows has no python3 by default, and Git Bash there is recent enough to have EPOCHREALTIME, which macOS's bash isn't.
ms() { [ -z "$win" ] || { local t=${EPOCHREALTIME/[.,]/}; "$@" >/dev/null 2>&1; echo $(( (${EPOCHREALTIME/[.,]/} - t) / 1000 )); return; }; python3 -I -c 'import subprocess, sys, time; t = time.time(); subprocess.run(sys.argv[1:], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); print(int((time.time() - t) * 1000))' "$@"; }
# best <before> <command...>: the fastest of three runs, each after <before>, so a busy machine doesn't fail the test.
# limit <ms> <ms on Windows>: Git Bash takes several times as long to start a program, and the scripts start many. The
# limits there are about twice what a laptop took (2026-12-24), and below the 10 s a hook has.
limit() { if [ -n "$win" ]; then echo "$2"; else echo "$1"; fi; }
best() { local b=$1 t m=; shift; for _ in 1 2 3; do eval "$b"; t=$(ms "$@"); [ -n "$m" ] && [ "$m" -le "$t" ] || m=$t; done; echo "$m"; }
cold=$(best 'rm -f "$AS/audit-app@big"' bash "$H/scripts/audit.sh" "$A" app/big start); warm=$(best : bash "$H/scripts/audit.sh" "$A" app/big save)
ok "a full check of a large track takes under $(limit 500 5000) ms (${cold} ms)" '[ "$cold" -lt "$(limit 500 5000)" ]'
ok "an unchanged track is skipped in under $(limit 200 1500) ms (${warm} ms)" '[ "$warm" -lt "$(limit 200 1500)" ]'
G2=$(mktemp -d "${TMPDIR:-/tmp}/trackside-audit2.XXXXXX"); mkdir -p "$G2/.trackside/app/main"
printf '# State: app/main\n\n## Current\n- State as of today:\n  - [verified] the parser works\n\n## Next step\n- go\n' > "$G2/.trackside/app/main/STATE.md"
out=$(bash "$H/scripts/audit.sh" "$G2" app/main start)
ok "the check creates trackside's runtime folder with its git-ignore rule" '[ "$(cat "$G2/.trackside/.state/.gitignore")" = "*" ]'
ok "a heading-style Current bullet ending in a colon isn't counted as unmarked" '[ -z "$out" ]'
D=$(mktemp -d "${TMPDIR:-/tmp}/trackside-date.XXXXXX")
printf '#!/bin/sh\n[ "$1" = "+%%Y-%%m-%%d" ] && { echo 2099-01-01; exit 0; }\nexec /bin/date "$@"\n' > "$D/date"; chmod +x "$D/date"
before=$(head -1 "$G2/.trackside/.state/audit-app@main"); PATH="$D:$PATH" bash "$H/scripts/audit.sh" "$G2" app/main start >/dev/null; after=$(head -1 "$G2/.trackside/.state/audit-app@main")
ok "a new day rescans an unchanged track, since the Inbox check depends on the date" '[ "$before" != "$after" ]'
rm -rf "$G2" "$D"
ok "skills that run trackside's scripts say to run them exactly as written" '[ -z "$(grep -L "Run each command below exactly as written" "$H"/skills/{start,save,done,close,list,current,rename}/SKILL.md)" ]'
ok "binding prints the check, as every way onto a track does" 'grep -q "reload_head \"\$keep\" \"\$sid\" \"\$target\"" "$H/scripts/bind.sh" && grep -q "here_script audit.sh \"\$b\" start" "$H/scripts/common.sh"'
rm -rf "$A"
ok "the deep review runs in a separate, read-only context on Sonnet" 'grep -qx "context: fork" "$H/skills/audit/SKILL.md" && grep -qx "agent: trackside:auditor" "$H/skills/audit/SKILL.md" && grep -qx "model: sonnet" "$H/agents/auditor.md" && grep -qx "tools: Read, Grep, Glob" "$H/agents/auditor.md"'
ok "a chat start or a fresh binding starts the review when it's due" 'grep -q "periodic review of this track is due" "$H/scripts/common.sh" && grep -q "startup|clear|bind)" "$H/scripts/common.sh"'
ok "save and done no longer start it" '[ -z "$(grep -l "audit.sh.*due" "$H"/skills/{save,done}/SKILL.md)" ]'
ok "the handled result goes to a review file, with an Inbox pointer when it has items, in the reload's text and the review's own Next line alike" '[ "$(cd "$H" && grep -rl "Nothing needs the user" hooks scripts skills | sort | tr "\n" " ")" = "scripts/common.sh skills/audit/SKILL.md " ]'
au=$(sed -n "s/^.*Next: apply the lossless items/apply the lossless items/p" "$H/skills/audit/SKILL.md" | tr -d "\`")
ok "and the two say the same" 'grep -qF -- "When its list comes back, $(printf "%s" "$au" | sed "s/\"/\\\\\"/g")" "$H/scripts/common.sh"'
ok "the start-of-chat text has no backticks, which bash would run as commands" '! grep -q "add \".*\`" "$H/hooks/load.sh" && ! grep -q "_emit_add \".*\`" "$H/scripts/common.sh"'

echo "--- source docs"
D=$(mktemp -d "${TMPDIR:-/tmp}/trackside-docs.XXXXXX"); DK="$D/.trackside"; DS="$DK/.state"; DD="$DS/stamp-ship@main.docs"
mkdir -p "$D/docs" "$DK/ship/main" "$DS"
rfc() { printf '# Shipping RFC\nIntro.\n## Decisions\n| ID | Date | Decision |\n| --- | --- | --- |\n%s\n## Returns form\n%s\n```sh\n# not a heading\n```\n## Notes\nfirst\n%s' "$1" "$2" "$3" > "$D/docs/rfc.md"; }
rfc '| AD-1 | 2026-10-01 | One cart per shopper |
| AD-2 | 2026-10-02 | Free returns, labels printed at home |' 'One form.' '## Notes
second
'
printf '# Feature: ship\n\n**Source docs:** `docs/rfc.md`, `docs/missing.md`\n\n**Decisions:** `DECISIONS.md` in this folder\n' > "$DK/ship/FEATURE.md"
printf '# Decisions: ship\n\n## D-001 · 2026-10-20 · One form\n' > "$DK/ship/DECISIONS.md"
printf '# Track: ship/main\n\n**Goal:** build shipping\n' > "$DK/ship/main/CONTEXT.md"
state ship/main "the returns form per AD-2 and D-001 [assumed]" "check AD-1, AD-9 and TICK-12" > "$DK/ship/main/STATE.md"
printf 'ship/main\n' > "$DS/track-d1"
dh() { printf '%s' "$2" | CLAUDE_PROJECT_DIR="$D" "$H/hooks/$1.sh"; [ "$1" != load ] || printf '%s' "$2" | CLAUDE_PROJECT_DIR="$D" "$H/hooks/load-state.sh"; }
dsave() { dh track "{\"session_id\":\"d1\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$DK/ship/main/STATE.md\"}}" >/dev/null; }
has() { awk -F'\t' -v d="$2" -v k="$3" -v n="$4" '$1 == d && $2 == k && $3 == n { f = 1 } END { exit !f }' "$1"; }
dsave
ok "a save records each source doc's sections and the IDs it defines" 'has "$DD" docs/rfc.md s "Returns form" && has "$DD" docs/rfc.md a AD-2 && has "$DD" docs/rfc.md s "Notes (2)" && ! grep -q "not a heading" "$DD"'
ok "the feature's DECISIONS.md counts as a source doc, and a listed doc that doesn't exist is skipped" 'has "$DD" .trackside/ship/DECISIONS.md a D-001 && ! grep -q missing.md "$DD"'
out=$(bash "$H/scripts/freshness.sh" "$D" ship/main)
ok "unchanged docs are reported in one line" '[[ "$out" == *"Source docs: no changes since STATE.md was last written."* && "$out" == *"No git stamp yet"* ]]'
before=$(cat "$DD"); dsave
ok "saving again keeps the lines of a doc that didn't change" '[ "$(cat "$DD")" = "$before" ]'
rfc '| AD-2 | 2026-10-20 | Paid returns after 14 days |
| AD-3 | 2026-10-21 | Refunds at the first scan |' 'Two forms.' ''
out=$(bash "$H/scripts/freshness.sh" "$D" ship/main)
ok "a changed doc lists the sections and IDs that changed" '[[ "$out" == *"- docs/rfc.md: sections changed: \"Decisions\", \"Returns form\"; removed sections: \"Notes (2)\"; IDs changed: AD-2; new IDs: AD-3; removed IDs: AD-1"* ]]'
ok "then the IDs the track cites that changed or are gone" '[[ "$out" == *"cites IDs that changed: AD-2, AD-1 (removed). Check those lines against the docs."* ]]'
ok "the doc report comes first, so the reload keeps it" '[[ "$(printf "%s\n" "$out" | head -1)" == "Source docs changed since STATE.md was last written."*"lookup skill"* ]]'
ok "a doc that didn't change isn't listed" '[[ "$out" != *DECISIONS.md* ]]'
out=$(bash "$H/scripts/audit.sh" "$D" ship/main start)
ok "the check flags cited IDs no source doc mentions" '[[ "$out" == *"cites IDs no source doc mentions: AD-1, AD-9."* ]]'
ok "but not IDs of a kind the docs don't define, such as ticket keys" '[[ "$out" != *TICK-12* && "$out" != *D-001* ]]'
out=$(dh load '{"session_id":"d1","source":"resume"}')
ok "a bound chat is told the source docs are the source of truth, and to read them with the lookup" '[[ "$out" == *"The source docs FEATURE.md lists are the source of truth: before you state, decide or change anything they cover, read it with the trackside lookup skill"* && "$out" == *"cite what you use by ID"* ]]'
ok "and the reload reports what changed in them" '[[ "$out" == *"- docs/rfc.md: sections changed:"* ]]'
dsave; out=$(bash "$H/scripts/freshness.sh" "$D" ship/main)
ok "after the next save, the docs count as unchanged again" '[[ "$out" == *"Source docs: no changes since"* ]]'
printf 'x\n' >> "$D/docs/rfc.md"; mv "$D/docs/rfc.md" "$D/docs/old-rfc.md"
out=$(bash "$H/scripts/freshness.sh" "$D" ship/main)
ok "a doc that was moved or deleted is reported" '[[ "$out" == *"- docs/rfc.md: no longer there"* ]]'
out=$(hook load '{"session_id":"s1","source":"resume"}')
ok "a feature without source docs gets no such line" '[[ "$out" != *"source of truth"* ]]'
# About the shape of a real 570 KB RFC: a few hundred sections and IDs, each section a couple of KB.
awk 'BEGIN { for (i = 1; i <= 300; i++) { printf "## Section %d\n| AD-%d | 2026-10-01 | a decision row |\n", i, i; for (j = 0; j < 22; j++) print "Body text of the section, long enough to make the file about as large as a real RFC is." } }' > "$D/docs/rfc.md"
cold=$(best 'rm -f "$DD"' bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" "$3/hooks/track.sh"' _ "{\"session_id\":\"d1\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$DK/ship/main/STATE.md\"}}" "$D" "$H")
warm=$(best : bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" "$3/hooks/track.sh"' _ "{\"session_id\":\"d1\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$DK/ship/main/STATE.md\"}}" "$D" "$H")
ok "a save that indexes a $(( $(wc -c < "$D/docs/rfc.md") / 1024 )) KB doc takes under $(limit 2000 8000) ms (${cold} ms)" '[ "$cold" -lt "$(limit 2000 8000)" ] && has "$DD" docs/rfc.md a AD-300'
ok "and once it's indexed, a save takes under $(limit 1000 6000) ms (${warm} ms)" '[ "$warm" -lt "$(limit 1000 6000)" ]'
rm -rf "$D"

echo "--- tracks whose items start clean"
C=$(mktemp -d "${TMPDIR:-/tmp}/trackside-clean.XXXXXX"); CK="$C/.trackside"
mkdir -p "$CK/rev/prs" "$CK/rev/build" "$CK/.state"
printf '# Feature: rev\n' > "$CK/rev/FEATURE.md"
printf '# Track: rev/prs\n\n**Goal:** review pull requests\n\n**Each item starts clean:** yes\n' > "$CK/rev/prs/CONTEXT.md"
printf '# Track: rev/build\n\n**Goal:** build the feature\n' > "$CK/rev/build/CONTEXT.md"
for t in prs build; do state "rev/$t" none "pick the next one" > "$CK/rev/$t/STATE.md"; done
out=$(bash "$H/scripts/status.sh" "$C")
ok "the list marks a track whose items start clean, and only that one" '[[ "$out" == *"- rev/prs (each item starts clean): "* && "$out" == *"- rev/build: "* ]]'
bash "$H/scripts/index.sh" "$C"
ok "so does the index" 'grep -q "^| rev/prs (each item starts clean) |" "$CK/INDEX.md" && grep -q "^| rev/build |" "$CK/INDEX.md"'
printf 'rev/prs\n' > "$CK/.state/track-c1"; printf 'rev/build\n' > "$CK/.state/track-c2"
out=$(bash "$H/scripts/current.sh" "$C" c1)
ok "/trackside:current says each item starts clean" '[[ "$out" == *"Each item starts clean: only CONTEXT.md and LESSONS.md carry over from one item to the next."* ]]'
out=$(bash "$H/scripts/current.sh" "$C" c2)
ok "and says when items build on the track's history" '[[ "$out" == *"Items build on the track'"'"'s history"* ]]'
out=$(bash "$H/scripts/audit.sh" "$C" rev/prs start)
ok "the check flags a clean track without LESSONS.md, naming the template's full path" '[[ "$out" == *"it has no LESSONS.md: create it from $(cd "$H/templates" && pwd -P)/LESSONS.md."* ]]'
out=$(bash "$H/scripts/audit.sh" "$C" rev/build start)
ok "but not a track whose items build on each other" '[[ "$out" != *LESSONS.md* ]]'
today=$(date +%Y-%m-%d); long_ago=$(date -v-120d +%Y-%m-%d 2>/dev/null || date -d "120 days ago" +%Y-%m-%d)
sed "s/<feature>\/<track>/rev\/prs/" "$H/templates/LESSONS.md" > "$CK/rev/prs/LESSONS.md"
awk -v t="$today" -v o="$long_ago" '{ print } /^## Lessons/ { print "- Check the shared CSS package in node_modules · Jest maps CSS away · web · #116 · confirmed " t; print "- Read PRs in a scratch worktree · the checkout lacks a private package · web · #116 · confirmed " o; print "- An old rule with no date · why · all · #9" } /^## Candidates/ { print "- Codes should be uppercase · seen in #120 on " o }' "$CK/rev/prs/LESSONS.md" > "$CK/l.tmp" && mv "$CK/l.tmp" "$CK/rev/prs/LESSONS.md"
out=$(bash "$H/scripts/audit.sh" "$C" rev/prs start)
ok "it flags lessons not confirmed in 90 days, or never" '[[ "$out" == *"2 lesson(s) in LESSONS.md were not confirmed in the last 90 days"* && "$out" != *"no LESSONS.md"* ]]'
ok "and candidates that didn't come up again in 60 days" '[[ "$out" == *"1 candidate lesson(s) in LESSONS.md did not come up again in 60 days: move them to NOTES.md."* ]]'
head -c 12000 /dev/zero | tr '\0' x >> "$CK/rev/prs/LESSONS.md"
out=$(bash "$H/scripts/audit.sh" "$C" rev/prs start)
ok "and a LESSONS.md the reload would cut" '[[ "$out" == *"LESSONS.md is "*" bytes, more than the reload loads whole"*"merge or replace lessons"* ]]'
sed "s/<feature>\/<track>/rev\/prs/" "$H/templates/LESSONS.md" > "$CK/rev/prs/LESSONS.md"
out=$(printf '{"session_id":"c1","source":"resume"}' | CLAUDE_PROJECT_DIR="$C" "$H/hooks/load.sh"; printf '{"session_id":"c1","source":"resume"}' | CLAUDE_PROJECT_DIR="$C" "$H/hooks/load-state.sh")
ok "the reload says each item starts clean and loads LESSONS.md" '[[ "$out" == *"Each item on this track starts clean: only CONTEXT.md and LESSONS.md carry over"* && "$out" == *"=== LESSONS.md (.trackside/rev/prs/LESSONS.md) ==="* ]]'
out=$(printf '{"session_id":"c2","source":"resume"}' | CLAUDE_PROJECT_DIR="$C" "$H/hooks/load.sh")
ok "a track whose items build on each other loads no LESSONS.md" '[[ "$out" != *LESSONS.md* && "$out" != *"starts clean"* ]]'
ok "the template's CONTEXT.md offers the line, as a placeholder the check catches" 'grep -q "^\*\*Each item starts clean:\*\* <yes when" "$H/templates/CONTEXT.md" && ! (grep "^\*\*Each item starts clean" "$H/templates/CONTEXT.md" | grep -qi "clean:\*\* *yes")'
ok "LESSONS.md says how an item finishes: details moved, not deleted, lessons recorded without asking" 'grep -q "Nothing is deleted" "$H/templates/LESSONS.md" && grep -q "without asking" "$H/templates/LESSONS.md" && grep -q "## Candidates" "$H/templates/LESSONS.md"'
ok "the start skill proposes the kind only when creating a track, in plain words" 'grep -q "Whether each item starts clean, in those words" "$H/skills/start/SKILL.md"'
ok "done and save finish a clean track's item the way LESSONS.md says" 'grep -q "finish the item the way its \`LESSONS.md\` says" "$H/skills/done/SKILL.md" && grep -q "the way \`LESSONS.md\` says" "$H/skills/save/SKILL.md"'
ok "the deep review checks whether the kind fits the work" 'grep -q "a kind that doesn'"'"'t fit the work" "$H/skills/audit/SKILL.md" && grep -q "Changing the kind always needs the user" "$H/skills/audit/SKILL.md"'
out=$(bash "$H/scripts/rename.sh" "$C" rev/prs reviews)
ok "renaming a clean track keeps its kind and renames its LESSONS.md header" '[ -f "$CK/rev/reviews/LESSONS.md" ] && head -1 "$CK/rev/reviews/LESSONS.md" | grep -qx "# Lessons: rev/reviews" && bash "$H/scripts/status.sh" "$C" | grep -q "^- rev/reviews (each item starts clean)"'
rm -rf "$C"

echo "--- pull request state"
P=$(mktemp -d "${TMPDIR:-/tmp}/trackside-prs.XXXXXX"); PK="$P/.trackside"
for r in api web; do mkdir -p "$P/$r"; q "$P/$r" init -b main; done
mkdir -p "$PK/shop/tickets"
printf '# Feature: shop\n\n**Repos:** api, web\n' > "$PK/shop/FEATURE.md"
printf '# State: shop/tickets\n\n## Current\n- reviewing web #13 [verified]\n- api#14 waits on CI [assumed]\n\n## Done log\n- 2026-10-23 · T-1 · abc1234 · tests pass · api#12\n- 2026-10-22 · T-0 · def5678 · tests pass · api#11 (merged 2026-10-22)\n- 2026-10-21 · T-9 · see shop-api#16 and api#\n' > "$PK/shop/tickets/STATE.md"
GB=$(mktemp -d "${TMPDIR:-/tmp}/trackside-gh.XXXXXX")
printf '#!/bin/sh\necho "$*" >> "%s/calls"\ncase "$3" in 12) echo "MERGED 2026-10-24" ;; 13) echo "OPEN " ;; *) exit 1 ;; esac\n' "$GB" > "$GB/gh"; chmod +x "$GB/gh"
out=$(PATH="$GB:$PATH" bash "$H/scripts/prs.sh" "$P" shop/tickets)
ok "it reports the state of each pull request the state names as <repo>#<number>" '[ "$out" = "api#12: merged 2026-10-24
web#13: open" ]'
ok "it only reads from gh, and skips lines already marked merged and names that aren't a listed repo" '! grep -qv "^pr view " "$GB/calls" && ! grep -qE "^pr view (11|16) " "$GB/calls" && grep -q "^pr view 14 " "$GB/calls"'
ok "it marks a merged one on the line that names it, and leaves open ones and lines already marked alone" 'grep -qx -- "- 2026-10-23 · T-1 · abc1234 · tests pass · api#12 (merged 2026-10-24)" "$PK/shop/tickets/STATE.md" && grep -qx -- "- reviewing web #13 \[verified\]" "$PK/shop/tickets/STATE.md" && grep -qx -- "- 2026-10-22 · T-0 · def5678 · tests pass · api#11 (merged 2026-10-22)" "$PK/shop/tickets/STATE.md" && [ "$(grep -c "merged" "$PK/shop/tickets/STATE.md")" = 2 ]'
printf -- '- api#120 and api#12 shipped together\n' >> "$PK/shop/tickets/STATE.md"
PATH="$GB:$PATH" bash "$H/scripts/prs.sh" "$P" shop/tickets >/dev/null
ok "a mark goes after the exact number, not a longer one that starts with it" 'grep -qx -- "- api#120 and api#12 (merged 2026-10-24) shipped together" "$PK/shop/tickets/STATE.md"'
for i in $(seq 1 12); do printf -- '- api#%s\n' "$((100 + i))"; done >> "$PK/shop/tickets/STATE.md"; rm -f "$GB/calls"
PATH="$GB:$PATH" bash "$H/scripts/prs.sh" "$P" shop/tickets >/dev/null
ok "it asks about at most 10 per run" '[ "$(wc -l < "$GB/calls" | tr -d " ")" = 10 ]'
NG=$(mktemp -d "${TMPDIR:-/tmp}/trackside-nogh.XXXXXX")
link_programs "$NG" dirname cat grep sort git awk sed tr head wc
out=$(PATH="$NG" /bin/bash "$H/scripts/prs.sh" "$P" shop/tickets; echo "exit=$?")
ok "without gh it prints nothing and succeeds" '[ "$out" = "exit=0" ]'
ok "next runs it, read-only, and done names the pull request in the Done-log line" 'grep -q "scripts/prs.sh" "$H/skills/next/SKILL.md" && grep -q "It only reads from GitHub" "$H/skills/next/SKILL.md" && grep -q "add it to the ticket'"'"'s Done-log line as \`<repo>#<number>\`" "$H/skills/done/SKILL.md"'
ok "done asks about moving repo lessons in the same request as the commit, not separately" 'grep -q "list each one in the same request" "$H/skills/done/SKILL.md" && grep -q "approving the commit approves those moves too" "$H/skills/done/SKILL.md"'
rm -rf "$P" "$GB" "$NG"

echo "--- regressions from the 2026-10-23 audit"
X=$(mktemp -d "${TMPDIR:-/tmp}/trackside-regress.XXXXXX"); XK="$X/.trackside"; XS="$XK/.state"
mkdir -p "$XK/rev/prs" "$XS"
xh() { printf '%s' "$2" | CLAUDE_PROJECT_DIR="$X" "$H/hooks/$1.sh"; [ "$1" != load ] || printf '%s' "$2" | CLAUDE_PROJECT_DIR="$X" "$H/hooks/load-state.sh"; }
long() { head -c "$1" /dev/zero | tr '\0' "$2"; }
printf '# Feature: rev\n\n%s\n' "$(long 1950 f)" > "$XK/rev/FEATURE.md"
printf '# Track: rev/prs\n\n**Each item starts clean:** yes\n\n%s\n' "$(long 2500 c)" > "$XK/rev/prs/CONTEXT.md"
printf '# Lessons: rev/prs\n\n## Lessons\n- %s\n\n## Candidates\n' "$(long 12000 l)" > "$XK/rev/prs/LESSONS.md"
state rev/prs "api#7 in flight" "post the api#7 review" > "$XK/rev/prs/STATE.md"
printf 'rev/prs\n' > "$XS/track-x1"
out=$(xh load '{"session_id":"x1","source":"resume"}')
n=$(xh load-state '{"session_id":"x1","source":"resume"}' | wc -c | tr -d ' ')
ok "a clean track whose LESSONS.md is too big still reloads STATE.md's Current and Next step ($n bytes)" '[[ "$out" == *"api#7 in flight"* && "$out" == *"post the api#7 review"* ]] && [ "$n" -le 9800 ]'
ok "and what was cut is LESSONS.md, which it names" '[[ "$out" == *"Read .trackside/rev/prs/LESSONS.md for them"* || "$out" == *"read .trackside/rev/prs/LESSONS.md in full"* ]] && [[ "$out" != *"STATE.md in full"* ]]'

mkdir -p "$X/api" "$XK/solo/one"; q "$X/api" init -b main; q "$X/api" -c user.name=t -c user.email=t@example.com commit --allow-empty -m "start api"
q "$X/api" checkout --detach
printf '# Feature: solo\n\n**Repos:** api\n' > "$XK/solo/FEATURE.md"
printf '# State: solo/one\n\n## Inbox\n\n## Current\n\n## Next step\n\n## Done log\n' > "$XK/solo/one/STATE.md"
printf 'solo/one\n' > "$XS/track-x2"
xh track "{\"session_id\":\"x2\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$XK/solo/one/STATE.md\"}}" >/dev/null
out=$(bash "$H/scripts/freshness.sh" "$X" solo/one)
ok "a repo on a detached HEAD shows no change right after a save" '[[ "$out" == *"- api (detached): no changes"* ]]'
out=$(bash "$H/scripts/status.sh" "$X"); err=$(bash "$H/scripts/index.sh" "$X" 2>&1 >/dev/null)
ok "a track with an empty Current and no goal lists no current work, not a date" '[[ "$out" == *"- solo/one: no current work (start: /trackside:start solo/one)"* ]] && grep -q "^| solo/one | none |" "$XK/INDEX.md" && [ -z "$err" ]'

xh bind '{"session_id":"x3","prompt":"/trackside:start solo/one"}' >/dev/null; touch "$XS/dirty-x3"
xh bind '{"session_id":"x3","prompt":"/trackside:start off"}' >/dev/null
out=$(bash "$H/scripts/bind.sh" "$X" x3 off)
ok "a typed /trackside:start off still tells the user their work wasn't saved" '[ "$out" = "Unbound this chat from solo/one. Its work since the last save wasn'"'"'t saved there." ] && [ ! -f "$XS/off-x3" ]'
out=$(xh bind '{"session_id":"x4","prompt":"/trackside:start solo/one","session_title":"my-review"}')
ok "a chat renamed after it started keeps its name when it binds" '[ "$(jq -r ".hookSpecificOutput.sessionTitle // empty" <<<"$out")" = "" ] && [ "$(cat "$XS/seen-x4")" = my-review ] && [ "$(cat "$XS/track-x4")" = solo/one ] && [ "$(cat "$(. "$H/scripts/common.sh"; name_file "$XK" my-review)")" = solo/one ]'

printf 'solo/one\n' > "$XS/track-x5"
out=$(xh track "{\"session_id\":\"x5\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$X/api/a.js\"}}")
bash "$H/scripts/bind.sh" "$X" x5 off >/dev/null; bash "$H/scripts/bind.sh" "$X" x5 solo/one >/dev/null
out=$(xh track "{\"session_id\":\"x5\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$X/api/a.js\"}}")
ok "after unbinding and binding again, the reminder to save before replying comes back" '[[ "$out" == *"Before you write your reply"* ]]'

printf '1 2 x\n' > "$XS/deep-solo@one"; printf 'solo/one\n' > "$(. "$H/scripts/common.sh"; name_file "$XK" "Old chat")"; printf 'solo/one\n' > "$XS/track-old9"
ago40=$(date -v-40d +%Y%m%d%H%M 2>/dev/null || date -d "40 days ago" +%Y%m%d%H%M)
touch -t "$ago40" "$XS/deep-solo@one" "$XS/track-old9" "$(. "$H/scripts/common.sh"; name_file "$XK" "Old chat")"
xh load '{"session_id":"x6","source":"startup"}' >/dev/null
ok "the 30-day cleanup keeps deep-review records and named chats' tracks, and clears old bindings" '[ -f "$XS/deep-solo@one" ] && [ -f "$(. "$H/scripts/common.sh"; name_file "$XK" "Old chat")" ] && [ ! -f "$XS/track-old9" ]'

Y=$(mktemp -d "${TMPDIR:-/tmp}/trackside-a@b.XXXXXX"); YK="$Y/.trackside"; mkdir -p "$YK/shop/tickets" "$YK/.state"
state shop/tickets none none > "$YK/shop/tickets/STATE.md"; printf 'x\n' > "$YK/.state/stamp-shop@tickets"; printf '1 2 x\n' > "$YK/.state/deep-shop@tickets"
out=$(bash "$H/scripts/rename.sh" "$Y" shop store 2>&1)
ok "renaming a feature under a path with @ in it moves its stamps and review record" '[ -f "$YK/.state/stamp-store@tickets" ] && [ -f "$YK/.state/deep-store@tickets" ] && [[ "$out" != *"No such file"* ]]'

printf '# State: solo/one\n\n## Current\n- real work [verified]\n\n## Current risks\n- an unmarked risk\n\n## Next step\n```\n## not a heading\n```\n- run it\n' > "$XK/solo/one/STATE.md"
out=$(bash "$H/scripts/audit.sh" "$X" solo/one start)
ok "a heading that starts with another one's name isn't read as part of it" '[[ "$out" != *"not marked [verified]"* ]] && [ "$(. "$H/scripts/common.sh"; current_line "$XK/solo/one/STATE.md")" = "real work [verified]" ]'
ok "a ## line inside a code block isn't a heading" '[ "$(. "$H/scripts/common.sh"; sections "$XK/solo/one/STATE.md" | cut -f1 | tr "\n" "|")" = "Current|Current risks|Next step|" ]'
out=$(bash "$H/scripts/audit.sh" "$X" solo/one strat 2>&1; echo "exit=$?")
ok "the check refuses an unknown mode instead of running as start" '[[ "$out" == *"Unknown mode: strat"* && "$out" == *"exit=1"* ]]'
ok "skills run each command on its own, commits included" '! grep -q "add -A &&" "$H"/skills/*/SKILL.md'
rm -rf "$X" "$Y"

echo "--- looking up the source docs"
LU=$(mktemp -d "${TMPDIR:-/tmp}/trackside-lookup.XXXXXX"); LK="$LU/.trackside"; mkdir -p "$LU/docs" "$LK/ship/main" "$LK/.state"
printf '# Shipping RFC\n\n## Decisions\n| ID | Date | Decision |\n| --- | --- | --- |\n| AD-1 | 2026-10-01 | One cart per shopper |\n| AD-2 | 2026-10-02 | The window is 30 days; overrides 4.2 |\n\n## 4. Returns\nOne form.\n### 4.2 The window\nIt is 14 days (see AD-2).\n```md\n## not a heading\n| AD-1 | in a code block |\n```\n## 5. Pickup\n### 5.1 Pickup point\nChosen at the first checkout.\n' > "$LU/docs/rfc.md"
printf '# Feature: ship\n\n**Source docs:** `docs/rfc.md`\n' > "$LK/ship/FEATURE.md"
state ship/main none none > "$LK/ship/main/STATE.md"
lu() { bash "$H/scripts/doc-section.sh" "$LU" "$1" "$2"; }
out=$(lu l1 AD-2)
ok "an unbound chat is told there's nothing to look in" '[ "$out" = "This chat isn'"'"'t bound to a track, so there are no source docs to look in." ]'
printf 'ship/main\n' > "$LK/.state/track-l1"
out=$(lu l1 AD-2)
ok "an ID prints its decision row with the table's header, citable by line" '[[ "$out" == *"== docs/rfc.md:7 · a row of the table at line 4"*"| ID | Date | Decision |"*"| AD-2 | 2026-10-02 | The window is 30 days; overrides 4.2 |"* ]]'
ok "then the other lines that mention it, where an older section may disagree" '[[ "$out" == *"other lines that mention AD-2"*"It is 14 days (see AD-2)."* ]]'
out=$(lu l1 AD-1)
ok "a row inside a code block isn't read as a decision, only listed as a mention" '[ "$(printf "%s\n" "$out" | grep -c "^== .*a row of the table")" = 1 ] && [[ "$out" == *"other lines that mention AD-1"*"15: | AD-1 | in a code block |"* ]]'
out=$(lu l1 "pickup point")
ok "heading words print that section, up to the next heading of its level or higher" '[[ "$out" == *"== docs/rfc.md:18-19 · 5.1 Pickup point"*"Chosen at the first checkout."* ]]'
out=$(lu l1 "Returns")
ok "a section includes its subsections, and a ## line in a code block doesn't end it" '[[ "$out" == *"== docs/rfc.md:9-16 · 4. Returns"*"### 4.2 The window"*"## not a heading"* && "$out" != *"Pickup point"* ]]'
out=$(lu l1 "first checkout")
ok "words in no heading fall back to the lines that hold them" '[[ "$out" == *"other lines that contain it"*"19: Chosen at the first checkout."* ]]'
out=$(lu l1 "point pickup")
ok "heading words match in any order" '[[ "$out" == *"== docs/rfc.md:18-19 · 5.1 Pickup point"* ]]'
out=$(lu l1 AD-2)
ok "several matches are listed first, each with where it is" '[[ "$out" == "Matches (2):"$'"'"'\n'"'"'"- docs/rfc.md:7 · a row of the table at line 4"$'"'"'\n'"'"'"- docs/rfc.md: other lines that mention AD-2"$'"'"'\n'"'"'"== docs/rfc.md:7"* ]]'
out=$(lu l1 "pickup point")
ok "a single match isn't" '[[ "$out" == "== docs/rfc.md:18-19"* ]]'
{ for i in $(seq 1 70); do printf '## Rule %s\n%s\n' "$i" "$(printf 'filler %.0s' $(seq 1 30))"; done; } > "$LU/docs/rules.md"
printf '# Feature: ship\n\n**Source docs:** `docs/rfc.md`, `docs/rules.md`\n' > "$LK/ship/FEATURE.md"
out=$(lu l1 "rule")
ok "a cut keeps the list of matches, up to 50, ahead of the text" '[ "$(printf "%s" "$out" | wc -c)" -le 8100 ] && [[ "$out" == "Matches (70):"*"- docs/rules.md:"*"Rule 50"$'"'"'\n'"'"'"… and 20 more: use more words, or an ID, to narrow it"*"[Cut at 8,000 bytes: read the rest in the docs, at the matches listed first.]" ]]'
printf '# Feature: ship\n\n**Source docs:** `docs/rfc.md`\n' > "$LK/ship/FEATURE.md"
out=$(lu l1 "nothing like this")
ok "and nothing matching says so" '[[ "$out" == "Nothing in the source docs matches"* ]]'
ok "the lookup skill runs it pre-approved, and tells the chat to follow newer decisions" 'grep -q "Bash(bash \"\${CLAUDE_SKILL_DIR}/../../scripts/doc-section.sh\" \*)" "$H/skills/lookup/SKILL.md" && grep -q "Newer decisions override older sections" "$H/skills/lookup/SKILL.md"'
rm -rf "$LU"

echo "--- the handoff check"
ok "the handoff check reads only, like a new chat" 'grep -qx "tools: Read, Grep, Glob" "$H/agents/handoff-check.md" && grep -q "remember nothing of the chat that saved it" "$H/agents/handoff-check.md" && grep -q "say the check is incomplete instead of answering" "$H/agents/handoff-check.md"'
ok "save runs it with paths only, never the saving chat's own summary, and fixes what it found quietly" 'grep -q "ask the \`handoff-check\` subagent, passing it only the track'"'"'s full name and the paths" "$H/skills/save/SKILL.md" && grep -q "never a summary of your own" "$H/skills/save/SKILL.md" && grep -q "don'"'"'t mention the check otherwise" "$H/skills/save/SKILL.md"'
printf 'shop/tickets\n' > "$st/track-hc"
hook track '{"session_id":"hc","tool_name":"Agent","tool_input":{"subagent_type":"trackside:handoff-check"}}'
ok "asking it isn't counted as research" '[ ! -f "$st/dirty-hc" ]'
rm -f "$st"/*-hc

echo "--- regressions from the 2026-11-30 audit"
Y=$(mktemp -d "${TMPDIR:-/tmp}/trackside-audit3.XXXXXX"); YK="$Y/.trackside"; YS="$YK/.state"
mkdir -p "$YK/f/a" "$YK/f/b" "$YS"; printf '*\n' > "$YS/.gitignore"
for r in api docs; do mkdir -p "$Y/$r"; q "$Y/$r" init -b main; q "$Y/$r" commit --allow-empty -m start; done
printf '# Feature: f\n\n**Repos:** api, docs (the local dev docs, kept apart)\n' > "$YK/f/FEATURE.md"
for t in a b; do printf '# Track: f/%s\n**Goal:** g\n' "$t" > "$YK/f/$t/CONTEXT.md"; state "f/$t" "x [verified]" "y" > "$YK/f/$t/STATE.md"; done
yh() { printf '%s' "$2" | CLAUDE_PROJECT_DIR="$Y" "$H/hooks/$1.sh"; [ "$1" != load ] || printf '%s' "$2" | CLAUDE_PROJECT_DIR="$Y" "$H/hooks/load-state.sh"; }
ye() { yh track "{\"session_id\":\"$1\",\"tool_name\":\"${3:-Edit}\",\"tool_input\":{\"file_path\":\"$2\"}}" >/dev/null; }
out=$(. "$H/scripts/common.sh"; repos_of "$YK/f/FEATURE.md" | tr '\n' ' ')
ok "a Repos entry is its first word, so a note after it isn't part of the folder" '[ "$out" = "api docs " ]'
printf '# F\n\n**Repos:** none\n' > "$Y/none.md"; printf '# F\n\n**Repos:** -\n' > "$Y/dash.md"
out=$(. "$H/scripts/common.sh"; repos_of "$Y/none.md"; repos_of "$Y/dash.md")
ok "and none or - means the feature has no repos" '[ -z "$out" ]'
printf 'f/a\n' > "$YS/track-y1"; ye y1 "$YK/f/a/STATE.md"
ok "so a save stamps an annotated repo too" '[ "$(cut -f1 "$YS/stamp-f@a" | tr "\n" " ")" = "api docs " ]'

# Paths in another spelling of the same folder still match.
printf 'f/a\n' > "$YS/track-y2"; touch "$YS/dirty-y2"
printf '{"session_id":"y2","tool_name":"Edit","tool_input":{"file_path":"%s"}}' "$YK/f/a/STATE.md" | CLAUDE_PROJECT_DIR="$Y/" "$H/hooks/track.sh" >/dev/null
ok "a save counts when the project folder is named with a trailing slash" '[ -f "$YS/saved-y2" ] && [ ! -f "$YS/dirty-y2" ]'
link_dir "$Y" "$Y-link"; touch "$YS/dirty-y2"; rm -f "$YS/saved-y2"
printf '{"session_id":"y2","tool_name":"Edit","tool_input":{"file_path":"%s"}}' "$Y-link/.trackside/f/a/STATE.md" | CLAUDE_PROJECT_DIR="$Y" "$H/hooks/track.sh" >/dev/null
ok "or the file through a symlink to it" '[ -f "$YS/saved-y2" ] && [ ! -f "$YS/dirty-y2" ]'
rm -f "$Y-link"

# What a chat is told doesn't depend on how it got onto the track.
printf 'f/a\n' > "$YS/track-y3"; ye y3 "$Y/api/x.js"; yh stop '{"session_id":"y3","stop_hook_active":false}' >/dev/null; yh end '{"session_id":"y3","reason":"other"}' >/dev/null
out=$(cd "$Y" && bash "$H/scripts/bind.sh" "$Y" y4 f/a)
ok "a chat the start skill binds is told about the gap a chat that ended left, like one that starts on the track" '[[ "$out" == *"The last chat on this track left off on"*"with edits"* ]] && [ -f "$YS/gap-y4" ]'
ye y4 "$YK/f/a/STATE.md"
ok "and its save clears that gap, so the next chat isn't asked to fill it again" '[ ! -e "$YS/unsaved-f@a" ]'
printf 'f/b\n' > "$YS/track-y5"; ye y5 "$Y/api/x.js"; yh stop '{"session_id":"y5","stop_hook_active":false}' >/dev/null
out=$(cd "$Y" && bash "$H/scripts/bind.sh" "$Y" y6 f/b)
ok "nor told about another chat's open work only when it starts on the track" '[[ "$out" == *"Another chat on this track, still open"* ]]'

# Research leaves nothing in the code to rebuild it from.
printf 'f/a\n' > "$YS/track-y7"; yh track '{"session_id":"y7","tool_name":"WebSearch","tool_input":{}}' >/dev/null
yh stop '{"session_id":"y7","stop_hook_active":false}' >/dev/null; yh end '{"session_id":"y7","reason":"clear"}' >/dev/null
out=$(yh load '{"session_id":"y8","source":"startup","session_title":"f/a"}')
ok "a gap that is only research isn't filled in from the code; the user is told it wasn't saved" '[[ "$out" == *"also did research after its last save"*"Don'"'"'t fill it in: tell the user in one line that the research the last chat did before"* && "$out" != *"with edits"* ]]'
rm -rf "$YS/unsaved-f@a"; rm -f "$YS"/*-y8

# Inbox lines another chat adds reach a chat that's already working.
printf 'f/b\n' > "$YS/track-y9"; yh load '{"session_id":"y9","source":"startup"}' >/dev/null
out=$(yh bind '{"session_id":"y9","prompt":"go on"}')
ok "with nothing new in the Inbox, the prompt hook adds nothing" '[[ "$out" != *"Inbox"* ]]'
sleep 1; sed 's|^## Inbox$|## Inbox\n- 2026-11-30 · f/a · prices are fixed in cents · affects T-2|' "$YK/f/b/STATE.md" > "$Y/s" && mv "$Y/s" "$YK/f/b/STATE.md"
out=$(yh bind '{"session_id":"y9","prompt":"draft the totals"}')
ok "a line another chat adds reaches it at its next message" '[[ "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" == "New in f/b'"'"'s Inbox since this chat last read it:"$'"'"'\n'"'"'"- 2026-11-30 · f/a · prices are fixed in cents · affects T-2"* ]]'
out=$(yh bind '{"session_id":"y9","prompt":"and the rest"}')
ok "once" '[[ "$out" != *"New in f/b"* ]]'
ye y9 "$YK/f/b/STATE.md"; out=$(yh bind '{"session_id":"y9","prompt":"next"}')
ok "and a chat's own save doesn't count as new lines" '[[ "$out" != *"New in f/b"* ]]'

# A binding whose track was removed by hand.
mkdir -p "$YK/f/c"; state f/c "x" "y" > "$YK/f/c/STATE.md"; printf 'f/c\n' > "$YS/track-y10"
ye y10 "$Y/api/x.js"; rm -rf "${YK:?}/f/c"
touch "$YS/owed-y10"; out=$(yh bind '{"session_id":"y10","prompt":"go on"}')
ok "a chat whose track folder is gone isn't asked to save to it" '[[ "$out" != *"isn'"'"'t in"* ]]'
out=$(cd "$Y" && bash "$H/scripts/bind.sh" "$Y" y10 f/a)
ok "and can bind to another track" '[ "$(head -1 <<<"$out")" = "Bound this chat to f/a." ]'

# trackside's own commits of its folder skip the user's signing and commit hooks.
q "$YK" init -b main; q "$YK" add -A; q "$YK" commit -m start
printf '#!/bin/sh\nexit 1\n' > "$Y/no-sign"; chmod +x "$Y/no-sign"
mkdir -p "$Y/hooks"; printf '#!/bin/sh\nexit 1\n' > "$Y/hooks/pre-commit"; chmod +x "$Y/hooks/pre-commit"
printf '[commit]\n\tgpgsign = true\n[gpg]\n\tprogram = %s\n[core]\n\thooksPath = %s\n' "$Y/no-sign" "$Y/hooks" > "$Y/gitconfig"
printf -- '- a change\n' >> "$YK/f/a/NOTES.md"
printf '{"session_id":"y4","stop_hook_active":false}' | GIT_CONFIG_GLOBAL="$Y/gitconfig" CLAUDE_PROJECT_DIR="$Y" "$H/hooks/stop.sh"
ok "the Stop hook's commit goes through with signing on and a failing commit hook" '[ -z "$(git -C "$YK" status --porcelain)" ] && [ "$(git -C "$YK" log -1 --format=%s)" = "save: f/a" ]'

# Unsaved-work notes written at the same moment.
for i in 1 2 3 4 5 6 7 8 9 10; do (. "$H/scripts/common.sh"; note_set "$YK" f/b "par$i" -) & done; wait
ok "ten chats writing the note at once keep all ten lines" '[ "$(ls "$YS/unsaved-f@b" | grep -c "^par")" = 10 ]'

# Housekeeping.
mkdir -p "$YS/tmp/idx.left"; touch "$YS/tmp/stamp.left"; touch -t 202001010000 "$YS/tmp/stamp.left" "$YS/tmp/idx.left"
touch -t 202001010000 "$YS/unsaved-f@b/par1"
yh load '{"session_id":"y11","source":"startup"}' >/dev/null
ok "housekeeping empties what killed runs left in tmp/, and keeps the unsaved-work notes" '[ -z "$(ls "$YS/tmp")" ] && [ -f "$YS/unsaved-f@b/par1" ]'

# A "Read on start" entry that names a section is sized by that section.
{ printf '# Notes\n\n## Summary\n- short\n\n## Reference\n'; head -c 20000 /dev/zero | tr '\0' 'r'; printf '\n'; } > "$YK/f/a/NOTES.md"
printf '# Track: f/a\n**Goal:** g\n\n**Read on start:**\n- `.trackside/f/a/NOTES.md` § Summary (the rest only when needed)\n' > "$YK/f/a/CONTEXT.md"
out=$(bash "$H/scripts/audit.sh" "$Y" f/a start)
ok "a Read on start entry naming a section is sized by that section, not the whole file" '[[ "$out" != *"Read at every start but large"* ]]'
printf '# Track: f/a\n**Goal:** g\n\n**Read on start:**\n- `.trackside/f/a/NOTES.md`\n' > "$YK/f/a/CONTEXT.md"
out=$(bash "$H/scripts/audit.sh" "$Y" f/a start)
ok "while the whole file is" '[[ "$out" == *"Read at every start but large: .trackside/f/a/NOTES.md (19 KB)"* ]]'

# A rename or close reaches the chats on the track, and a parsed hook input is read once.
ok "every hook reads its input with one jq call" '[ "$(grep -c "jq -r" "$H/hooks/lib.sh")" = 2 ] && ! grep -q "field \\." "$H"/hooks/{load,bind,track,stop,end,compact,notice,load-state}.sh'
mkdir -p "$Y/bin"; printf '#!/bin/sh\necho x >> "%s/jq-calls"\nexec "%s" "$@"\n' "$Y" "$(type -P jq)" > "$Y/bin/jq"; chmod +x "$Y/bin/jq"
printf '{"session_id":"y1","tool_name":"Bash","tool_input":{"command":"ls"}}' | PATH="$Y/bin:$PATH" CLAUDE_PROJECT_DIR="$Y" "$H/hooks/track.sh"
ok "a Bash call that doesn't name STATE.md stops before any jq call" '[ ! -f "$Y/jq-calls" ]'
printf '{"session_id":"y1","tool_name":"Bash","tool_input":{"command":"cat .trackside/f/a/STATE.md"}}' | PATH="$Y/bin:$PATH" CLAUDE_PROJECT_DIR="$Y" "$H/hooks/track.sh"
ok "and one that does parses its input once" '[ "$(wc -l < "$Y/jq-calls" | tr -d " ")" = 1 ]'
ok "done ends by pointing to /trackside:fresh, which clears the chat the right way in each app" 'grep -q "type /trackside:fresh, which clears this chat and continues the track, then say next" "$H/skills/done/SKILL.md"'
# Found by the independent review of this change.
Z=$(mktemp -d "${TMPDIR:-/tmp}/trackside-review.XXXXXX"); ZK="$Z/.trackside"; ZS="$ZK/.state"
mkdir -p "$ZK/g/a" "$ZS"; printf '*\n' > "$ZS/.gitignore"; printf '# Feature: g\n\n**Repos:** none\n' > "$ZK/g/FEATURE.md"
printf '# Track: g/a\n**Goal:** g\n' > "$ZK/g/a/CONTEXT.md"; state g/a "x [verified]" "y" > "$ZK/g/a/STATE.md"
zh() { printf '%s' "$2" | CLAUDE_PROJECT_DIR="$Z" "$H/hooks/$1.sh"; [ "$1" != load ] || printf '%s' "$2" | CLAUDE_PROJECT_DIR="$Z" "$H/hooks/load-state.sh" >/dev/null; }
zh load '{"session_id":"z1","source":"startup","session_title":"g/a"}' >/dev/null
out=$(zh bind '{"session_id":"z2","prompt":"/trackside:start g/a"}')
ok "with no open offer anywhere, a second chat on a track is still offered the next number" '[[ "$(jq -r .systemMessage <<<"$out")" == *"\"g/a · 2\" (another chat has \"g/a\")"* ]]'
zh load '{"session_id":"z3","source":"startup"}' >/dev/null
zh bind '{"session_id":"z3","prompt":"/trackside:next","session_title":"g/a"}' >/dev/null
ok "a chat the app started without its title is rebound even when its first message is another trackside command" '[ "$(cat "$ZS/track-z3" 2>/dev/null)" = g/a ]'
touch "$ZS/unbound-z4"; (cd "$Z" && bash "$H/scripts/bind.sh" "$Z" z4 g/a >/dev/null)
ok "binding a chat clears the unbound marker from before 0.27.0, so it can't come back later" '[ ! -f "$ZS/unbound-z4" ]'
out=$(bash "$H/scripts/freshness.sh" "$Z" g/a)
ok "a feature with no repos isn't told it has no git stamp" '[ "$out" = "The feature lists no repos, so there'"'"'s no code to check." ]'
{ printf '# Notes\n'; head -c 11000 /dev/zero | tr '\0' 'n'; printf '\n'; } > "$ZK/g/a/NOTES.md"; touch "$ZS/dirty-z5"; printf 'g/a\n' > "$ZS/track-z5"
mkdir -p "$ZK/g/b"; state g/b "x [verified]" "y" > "$ZK/g/b/STATE.md"
out=$(cd "$Z" && bash "$H/scripts/bind.sh" "$Z" z5 g/b move)
ok "a chat the save skill moves isn't asked to read more or start a review" '[[ "$out" == *"What trackside tells every chat on this track:"* && "$out" != *"Read on start"* && "$out" != *"periodic review"* ]] && [ ! -f "$ZS/deep-g@b.started" ]'
zh load '{"session_id":"z6","source":"startup","session_title":"g/a"}' >/dev/null
sed 's|^## Inbox$|## Inbox\n- 2026-11-30 · g/b · same-second line|' "$ZK/g/a/STATE.md" > "$Z/s" && mv "$Z/s" "$ZK/g/a/STATE.md"
out=$(zh bind '{"session_id":"z6","prompt":"go on"}')
ok "an Inbox line written in the same second the chat read the track still reaches it" '[[ "$out" == *"same-second line"* ]]'
rm -rf "$Z"

rm -rf "$Y"

echo "--- regressions from the 2026-12-11 audit"
V=$(mktemp -d "${TMPDIR:-/tmp}/trackside-1211.XXXXXX"); VK="$V/.trackside"; VS="$VK/.state"
( cd "$V" && bash "$H/evals/_fixture/sandbox.sh" >/dev/null ); mkdir -p "$VS"
vh() { printf '%s' "$2" | CLAUDE_PROJECT_DIR="${3:-$V}" "$H/hooks/$1.sh"; [ "$1" != load ] || printf '%s' "$2" | CLAUDE_PROJECT_DIR="${3:-$V}" "$H/hooks/load-state.sh"; }
vctx() { jq -r '.hookSpecificOutput.additionalContext // empty' <<<"$1"; }

# A /compact writes no reply before the next message, so the size the last reply had is from before it.
printf 'demo/tickets\n' > "$VS/track-v1"; VT="$V/v1.jsonl"
bnd "$VT" auto 200000; tx "$VT" 185000
# The JSON goes through a variable: bash 3.2 keeps the backslashes of \" inside a nested $( ) in double quotes.
j=$(printf '{"session_id":"v1","prompt":"go on","transcript_path":"%s"}' "$VT"); out=$(vctx "$(vh bind "$j")")
ok "(setup) at 92% of where the chat compacts, the chat is offered a fresh one" '[[ "$out" == "This chat'"'"'s context is about 185K tokens"* ]]'
touch "$VS/fresh-v1"; vh compact '{"session_id":"v1","trigger":"manual"}' >/dev/null; bnd "$VT" manual 185000
vh load '{"session_id":"v1","source":"compact"}' >/dev/null
j=$(printf '{"session_id":"v1","prompt":"ok continue","transcript_path":"%s"}' "$VT"); out=$(vctx "$(vh bind "$j")")
ok "right after the compaction fresh asked for, the size from before it brings no new offer" '[[ "$out" != *"Offer once"* ]]'
out=$(. "$H/scripts/common.sh"; context_usage "$VT")
ok "the size is unknown until the next reply" '[ "${out%% *}" = 0 ]'
tx "$VT" 40000; out=$(. "$H/scripts/common.sh"; context_usage "$VT")
ok "and comes back with it" '[ "${out%% *}" = 40000 ]'

# The trackside folder above the project folder, with the feature's DECISIONS.md.
printf 'demo/tickets\n' > "$VS/track-v2"
err=$(printf '{"session_id":"v2","tool_name":"Edit","tool_input":{"file_path":"%s"},"cwd":"%s"}' "$VK/demo/tickets/STATE.md" "$V/api" | CLAUDE_PROJECT_DIR="$V/api" "$H/hooks/track.sh" 2>&1 >/dev/null)
ok "with .trackside/ above the project folder, a save indexes DECISIONS.md without an error" '[ -z "$err" ] && grep -q "^.trackside/demo/DECISIONS.md	a	D-001" "$VS/stamp-demo@tickets.docs"'
out=$(cd "$V/api" && bash "$H/scripts/doc-section.sh" "$V/api" v2 D-001)
ok "lookup finds its decisions, by a path the agent can open from where it works" '[[ "$out" == "== $(cd "$V" && pwd -P)/.trackside/demo/DECISIONS.md:"*"D-001"* ]]'
out=$(cd "$V/api" && bash "$H/scripts/freshness.sh" "$V/api" demo/tickets)
ok "and the next start doesn't call it gone" '[[ "$out" != *"no longer there"* ]]'
sed "s#^\\.trackside/#$(cd "$V" && pwd -P)/.trackside/#" "$VS/stamp-demo@tickets.docs" > "$V/d" && mv "$V/d" "$VS/stamp-demo@tickets.docs"
out=$(cd "$V/api" && bash "$H/scripts/freshness.sh" "$V/api" demo/tickets)
ok "a stamp from before 0.27.1, with the full path, reads the same" '[[ "$out" == *"Source docs: no changes"* ]]'

# The track's files come before the repos' report in the reload.
printf '# Feature: demo\n\n**Repos:** api, web\n\n%s\n' "$(head -c 3000 /dev/zero | tr '\0' 'f')" > "$VK/demo/FEATURE.md"
printf '# Track: demo/tickets\n**Goal:** g\n\n%s\n**Rules for this track:**\n- THE LAST RULE\n' "$(head -c 3000 /dev/zero | tr '\0' 'c')" > "$VK/demo/tickets/CONTEXT.md"
vh track "{\"session_id\":\"v3\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$VK/demo/tickets/STATE.md\"}}" >/dev/null
for r in api web; do for i in $(seq 1 8); do q "$V/$r" commit --allow-empty -m "a long commit subject number $i that describes the change in enough words to fill one line of the report"; done; done
printf 'demo/tickets\n' > "$VS/track-v3"
out=$(printf '{"session_id":"v3","source":"startup"}' | CLAUDE_PROJECT_DIR="$V" "$H/hooks/load.sh")
ok "a long repos' report gives way to FEATURE.md and CONTEXT.md, and says so" '[[ "$out" == *"THE LAST RULE"* && "$out" == *"[The rest of this report is left out, to keep the track'"'"'s files in the reload.]"* && "$out" != *"[Cut"*"CONTEXT.md"* ]] && [ "$(printf "%s" "$out" | wc -c)" -lt 10000 ]'
out=$(bash "$H/scripts/audit.sh" "$V" demo/tickets start)
ok "and the check agrees the files fit" '[[ "$out" != *"FEATURE.md is"* && "$out" != *"CONTEXT.md is"* ]]'
( cd "$V" && git -C .trackside checkout -q -- demo/FEATURE.md demo/tickets/CONTEXT.md 2>/dev/null )

# A save clears only the gaps it was told to fill.
note_dir_v() { printf '%s/unsaved-demo@tickets' "$VS"; }
for s in vx vb; do printf 'demo/tickets\n' > "$VS/track-$s"; done
vh track "{\"session_id\":\"vx\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$V/api/app.js\"}}" >/dev/null
vh stop '{"session_id":"vx","stop_hook_active":false}' >/dev/null; vh end '{"session_id":"vx","reason":"other"}' >/dev/null
vh track "{\"session_id\":\"vb\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$V/web/index.html\"}}" >/dev/null
vh stop '{"session_id":"vb","stop_hook_active":false}' >/dev/null
vh load '{"session_id":"va","source":"startup","session_title":"demo/tickets"}' >/dev/null
vh end '{"session_id":"vb","reason":"other"}' >/dev/null
vh track "{\"session_id\":\"va\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$VK/demo/tickets/STATE.md\"}}" >/dev/null
ok "a save clears the gap it was told to fill, and keeps the line of a chat that ended after it started" '[ "$(ls "$(note_dir_v)" 2>/dev/null)" = vb ]'
rm -rf "$(note_dir_v)"

# A long Current keeps room for Next step.
cp "$VK/demo/tickets/STATE.md" "$V/state.bak"
{ printf '# State\n\n## Inbox\n\n## Current\n'; for i in $(seq 1 150); do echo "- [assumed] current line $i with enough words to take some room in the file"; done; printf '\n## Next step\n- NEXTMARK run the tests\n'; } > "$VK/demo/tickets/STATE.md"
out=$(vh load-state '{"session_id":"v3","source":"resume"}')
ok "a Current too long to load whole is cut short, and Next step still loads" '[[ "$out" == *NEXTMARK* && "$out" == *"[Cut short to stay under the hook output limit: Current."* ]] && [ "$(printf "%s" "$out" | wc -c)" -lt 10000 ]'
ok "an empty section isn't reported as cut" '[[ "$out" != *"Cut short to stay under the hook output limit: Inbox"* && "$out" != *"limit: Next step"* ]]'
cp "$V/state.bak" "$VK/demo/tickets/STATE.md"

# A "Read on start" entry names a section by the start of its heading.
{ printf '# Notes\n\n## Summary (read first)\n- short\n\n## Reference\n'; head -c 20000 /dev/zero | tr '\0' 'r'; printf '\n'; } > "$VK/demo/tickets/NOTES.md"
printf '# Track: demo/tickets\n**Goal:** g\n\n**Read on start:**\n- `.trackside/demo/tickets/NOTES.md` § Summary; the rest only when needed\n' > "$VK/demo/tickets/CONTEXT.md"
out=$(bash "$H/scripts/audit.sh" "$V" demo/tickets start)
ok "a section named by the start of its heading is sized by that section" '[[ "$out" != *"Read at every start but large"* && "$out" != *"do not exist"* ]]'
printf '# Track: demo/tickets\n**Goal:** g\n\n**Read on start:**\n- `.trackside/demo/tickets/NOTES.md` § Glossary\n' > "$VK/demo/tickets/CONTEXT.md"
out=$(bash "$H/scripts/audit.sh" "$V" demo/tickets start)
ok "and one no heading matches is reported missing, not sized by the whole file" '[[ "$out" == *"names files or sections that do not exist: .trackside/demo/tickets/NOTES.md § Glossary."* && "$out" != *"Read at every start but large"* ]]'
( cd "$V" && git -C .trackside checkout -q -- demo/tickets/CONTEXT.md 2>/dev/null ); rm -f "$VK/demo/tickets/NOTES.md"

ok "trackside's git reads skip git's optional index lock" '[ "$(. "$H/scripts/common.sh"; printf "%s" "$GIT_OPTIONAL_LOCKS")" = 0 ]'

# Pull requests: each mention counts, not the line.
GB="$V/gh-bin"; mkdir -p "$GB"; printf '#!/bin/sh\necho "MERGED 2026-12-01"\n' > "$GB/gh"; chmod +x "$GB/gh"
printf '# Feature: demo\n\n**Repos:** api, web\n' > "$VK/demo/FEATURE.md"
awk '{ print } /^## Done log/ { print "- T-5 · api#12 (merged 2026-11-30), web#40, and origin/qa merged into the branch" }' "$VK/demo/tickets/STATE.md" > "$V/s" && mv "$V/s" "$VK/demo/tickets/STATE.md"
chmod 644 "$VK/demo/tickets/STATE.md"
out=$(PATH="$GB:$PATH" bash "$H/scripts/prs.sh" "$V" demo/tickets)
ok "a pull request on a line that says merged elsewhere is still checked, and one already marked isn't" '[ "$out" = "web#40: merged 2026-12-01" ] && grep -q "web#40 (merged 2026-12-01)" "$VK/demo/tickets/STATE.md" && [ "$(grep -o "api#12 (merged" "$VK/demo/tickets/STATE.md" | wc -l | tr -d " ")" = 1 ]'
ok "marking keeps STATE.md's permissions" '[ "$(stat -c %a "$VK/demo/tickets/STATE.md" 2>/dev/null || stat -f %Lp "$VK/demo/tickets/STATE.md")" = 644 ]'
( cd "$V" && git -C .trackside checkout -q -- demo/FEATURE.md demo/tickets/STATE.md 2>/dev/null )

# Renaming a track doesn't bring back Inbox lines a chat has seen.
sed 's|^## Inbox$|## Inbox\n- 2026-12-01 · demo/research · prices in cents · affects demo/tickets T-1|' "$VK/demo/tickets/STATE.md" > "$V/s" && mv "$V/s" "$VK/demo/tickets/STATE.md"
printf 'demo/tickets\n' > "$VS/track-v4"; vh load '{"session_id":"v4","source":"startup"}' >/dev/null
bash "$H/scripts/rename.sh" "$V" demo/tickets discounts >/dev/null
out=$(vctx "$(vh bind '{"session_id":"v4","prompt":"go on"}')")
ok "a renamed track's Inbox lines the chat already saw don't come back as new" '[[ "$out" == *"was renamed to demo/discounts"* && "$out" != *"New in demo/discounts"* ]]'
bash "$H/scripts/rename.sh" "$V" demo/discounts tickets >/dev/null

# An open offer of a name ends with its chat.
vh bind '{"session_id":"v5","prompt":"/trackside:start demo/research"}' >/dev/null; vh end '{"session_id":"v5","reason":"clear"}' >/dev/null
out=$(vh bind '{"session_id":"v6","prompt":"/trackside:start demo/research"}' | jq -r '.systemMessage // empty')
ok "an offer the chat never answered doesn't hold its number after the chat ends" '[[ "$out" == *"\"demo/research\" after its track"* ]] && [ ! -f "$VS/rename-v5" ]'

# allow-edits on a settings file of the wrong shape.
mkdir -p "$V/.claude"; printf '{"permissions":{"allow":"Bash(ls)"}}\n' > "$V/.claude/settings.local.json"
out=$(bash "$H/scripts/allow-edits.sh" "$V" 2>&1; echo "exit=$?")
ok "allow-edits says it couldn't add the rule when the settings have the wrong shape, and leaves no temp file" '[[ "$out" == *"Couldn'"'"'t add the rule"*"exit=1" ]] && [ "$(ls "$V/.claude" | wc -l | tr -d " ")" = 1 ]'

# Skills.
ok "the audit and rename skills name the memory folder the way Claude Code does, dots included" '[ "$(grep -l "every character other than a letter or digit turned into" "$H"/skills/{audit,rename}/SKILL.md | wc -l | tr -d " ")" = 2 ]'
ok "fresh and save tell a worktree chat that a chat in the main checkout can save its work" 'grep -q "a chat in the main checkout can save it" "$H/skills/fresh/SKILL.md" && grep -q "If it says the chat runs in a worktree, stop" "$H/skills/save/SKILL.md"'
rm -rf "$V"

echo "--- checks before review"
G=$(mktemp -d "${TMPDIR:-/tmp}/trackside-gate.XXXXXX"); G=$(cd "$G" && pwd -P); GK="$G/.trackside"; GS="$GK/.state"
for r in api web docs; do mkdir -p "$G/$r"; q "$G/$r" init -b main; q "$G/$r" commit --allow-empty -m "start $r"; done
printf 'one\n' > "$G/web/app.js"; mkdir -p "$G/web/node_modules/ods"; printf 'x\n' > "$G/web/node_modules/ods/Modal.js"
printf 'node_modules\n' > "$G/web/.gitignore"; q "$G/web" add -A; q "$G/web" commit -m "app"
mkdir -p "$GK/shop/web" "$GK/shop/other" "$GS"
printf '# Feature: shop\n\n**Repos:** api, web, docs\n' > "$GK/shop/FEATURE.md"
for t in web other; do printf '# State: shop/%s\n\n## Current\n- none\n' "$t" > "$GK/shop/$t/STATE.md"; done
cat > "$GK/shop/web/CONTEXT.md" <<'EOC'
# Track: shop/web

**Checks before review:**
- **web** (the shop's front end)
- `api`: `npm test`
- Skill: fintech-ai:pre-pr

**Rules for this track:**
- docs: not a repo to check
EOC
printf '# Track: shop/other\n' > "$GK/shop/other/CONTEXT.md"
q "$GK" init -b main; q "$GK" add -A; q "$GK" commit -m keep
printf 'shop/web\n' > "$GS/track-g1"; printf 'shop/other\n' > "$GS/track-g2"
gate() { printf '%s' "$1" | CLAUDE_PROJECT_DIR="$G" "$H/hooks/gate.sh"; }
ain() { jq -nc --arg s "$1" --arg p "$2" --arg c "$G" --arg t "${3:-general-purpose}" '{session_id: $s, hook_event_name: "PreToolUse", tool_name: "Agent", cwd: $c, tool_input: {prompt: $p, subagent_type: $t}}'; }
sin() { jq -nc --arg s "$1" --arg k "$2" --arg a "$3" --arg c "${4:-$G}" '{session_id: $s, hook_event_name: "PostToolUse", tool_name: "Skill", cwd: $c, tool_input: {skill: $k, args: $a}}'; }
dec() { jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$1"; }
why() { jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"$1"; }
W="$G/web"; wh() { git -C "$1" rev-parse --short HEAD; }
brief() { printf 'You are one of three independent reviewers of web#12 (T-1). Review the PR in the worktree %s, at head %s.' "$1" "$(wh "$1")"; }

out=$(. "$H/scripts/common.sh"; review_checks "$GK/shop/web/CONTEXT.md")
ok "the checks are read with bold, notes, an old test command and a capital Skill, up to the next label" '[ "$out" = "$(printf "repo\tweb\nrepo\tapi\nskill\tfintech-ai:pre-pr")" ]'
out=$(gate "$(ain g9 "$(brief "$W")")")
ok "a chat on no track is never held" '[ -z "$out" ]'
out=$(gate "$(ain g2 "$(brief "$W")")")
ok "nor is one on a track that lists no checks" '[ -z "$out" ]'
out=$(gate "$(ain g1 "$(brief "$W")" Explore)")
ok "nor an agent type other than general-purpose, such as Explore" '[ -z "$out" ]'
out=$(gate "$(ain g1 "Find every caller of applyDiscount in $W, at $(wh "$W"), and list them.")")
ok "nor a subagent whose brief doesn't say review or audit" '[ -z "$out" ]'
out=$(gate "$(ain g1 "Review the PR in the worktree $W.")")
ok "nor a review that names no commit, since the commit under review isn't known" '[ -z "$out" ]'
out=$(gate "$(ain g1 "Review the PR in $W at head 1234abcd.")")
ok "nor one naming a commit the checkout isn't at" '[ -z "$out" ]'
out=$(gate "$(ain g1 "Review the docs diff in $G/docs at $(wh "$G/docs").")")
ok "nor a review of a repo the track doesn't list" '[ -z "$out" ]'
out=$(gate "$(ain g1 "$(brief "$W")")")
ok "a review of a commit whose branch had no pre-pr run is held, naming the checkout, its commit and the step" '[ "$(dec "$out")" = deny ] && [[ "$(why "$out")" == *"- web at $(wh "$W") ($W):"*"fintech-ai:pre-pr hasn'"'"'t run on this branch. Run it first with \"$W\" in its arguments, or have this reviewer run it as the first pass."* ]]'
ok "and says to keep the commit in the brief, how to go on, and how the user can skip it" '[[ "$(why "$out")" == *"Keep the commit in the brief: reviewers need it to know what'"'"'s new. Then start the same review again. If the user wants it to start anyway, they can type /trackside:skip-checks."* ]]'
out=$(gate "$(ain g1 "Audit the change in $W at $(wh "$W").")")
ok "a brief worded as an audit is a review too" '[ "$(dec "$out")" = deny ]'
out=$(gate "$(ain g1 "$(brief "$W") Notes are in $GK/shop/web/STATE.md and $G/docs.")")
ok "naming trackside's folder or another checkout doesn't let it through" '[ "$(dec "$out")" = deny ]'
out=$(gate "$(ain g1 "$(brief "$W") Compare with $G/api for parity.")")
ok "a listed repo cited for comparison, at a commit the brief doesn't name, isn't held" '[[ "$(why "$out")" != *"- api at"* ]]'

out=$(gate "$(sin g1 fintech-ai:pre-pr "Check the change for T-1, base main.")")
ok "a listed skill whose arguments name no checkout, from a chat outside one, runs unrecorded" '[ -z "$out" ] && [ ! -s "$GS/checks" ]'
out=$(gate "$(sin g1 other:tool "Check $W.")")
ok "a skill the track doesn't list isn't recorded" '[ -z "$out" ] && [ ! -s "$GS/checks" ]'
printf 'two\n' > "$W/app.js"
out=$(gate "$(sin g1 fintech-ai:pre-pr "Check $W before its PR.")")
ok "a listed skill run on uncommitted changes isn't recorded, and the agent is told" '[ ! -s "$GS/checks" ] && [[ "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" == *"web ($W) has uncommitted changes, so this fintech-ai:pre-pr run isn'"'"'t counted"* ]]'
out=$(gate "$(ain g1 "$(brief "$W")")")
ok "a review of uncommitted changes is held, naming the files" '[[ "$(why "$out")" == *"uncommitted changes, and the reviewer reads the files on disk: app.js. Commit the files that belong to this change. Don'"'"'t delete or commit anything else; if other files are in the way, tell the user."* ]]'
for i in 1 2 3 4 5 6; do touch "$W/new$i.md"; done
out=$(gate "$(ain g1 "$(brief "$W")")")
ok "and names five of them at most" '[[ "$(why "$out")" == *"new4.md, and more. Commit the files"* ]]'
rm -f "$W"/new?.md; q "$W" checkout app.js
out=$(gate "$(sin g1 fintech-ai:pre-pr "Check the change for T-1, base main." "$W")")
ok "a listed skill whose arguments name no checkout is recorded for the one the chat works in" '[ -z "$out" ] && grep -q "^$(git -C "$W" rev-parse HEAD)	skill:fintech-ai:pre-pr	main	" "$GS/checks"'
out=$(gate "$(ain g1 "$(brief "$W")")")
ok "then the review starts" '[ -z "$out" ]'

printf 'three\n' > "$W/app.js"; q "$W" commit -am "fix"
out=$(gate "$(ain g1 "$(brief "$W")")")
ok "after a fix on the same branch it still starts: the skill is the first pass" '[ -z "$out" ]'
q "$W" checkout -b feat-b; printf 'four\n' > "$W/app.js"; q "$W" commit -am "b"
out=$(gate "$(ain g1 "$(brief "$W")")")
ok "a branch made from one that had the skill needs its own run" '[[ "$(why "$out")" == *"pre-pr hasn"* ]]'
out=$(gate "$(ain g1 "$(brief "$W") This is the first review pass, so run the \`fintech-ai:pre-pr\` skill (Skill tool) for it.")")
ok "a review whose brief runs the skill is the first pass: it starts, and the run is recorded" '[ -z "$out" ] && grep -q "^$(git -C "$W" rev-parse HEAD)	skill:fintech-ai:pre-pr	feat-b	" "$GS/checks"'
q "$W" checkout -b feat-c; printf 'five\n' > "$W/app.js"; q "$W" commit -am "c"
out=$(gate "$(ain g1 "$(brief "$W") Independent review: do not use the pre-pr skill.")")
ok "one that says not to use the skill is held" '[[ "$(why "$out")" == *"pre-pr hasn"* ]]'
gate "$(sin g1 fintech-ai:pre-pr "Check $W.")" >/dev/null

q "$W" checkout -b feat-d; printf 'six\n' > "$W/app.js"; q "$W" commit -am "d"
q "$W" worktree add --detach "$G/wt one" HEAD; printf 'seven\n' > "$G/wt one/app.js"; q "$G/wt one" commit -am "in the worktree"
link_dir "$W/node_modules" "$G/wt one/node_modules"
out=$(gate "$(ain g1 "Review the PR in \`$G/wt one\` at head $(wh "$G/wt one"); ODS's focus code is in \`$G/wt one/node_modules/ods/Modal.js\`:12.")")
ok "a worktree is its repo, a path with a space in backticks names it, and a symlinked reference isn't held" '[ "$(dec "$out")" = deny ] && [[ "$(why "$out")" == *"- web at $(wh "$G/wt one") ($G/wt one):"* && "$(why "$out")" != *"($W)"* ]]'
out=$(gate "$(ain g1 "Review the PR in \`$G/wt one\`: head $(wh "$G/wt one"), base $(wh "$W") in $W.")")
ok "a base commit named next to the head, in another checkout of the repo, isn't under review" '[[ "$(why "$out")" == *"($G/wt one)"* && "$(why "$out")" != *"($W)"* ]]'
out=$(gate "$(ain g1 "Review the PR: read $W/app.js:1. It is at $(wh "$W").")")
ok "a path with :line and a full stop names its checkout" '[ "$(dec "$out")" = deny ]'

touch "$GS/skip-g1"
out=$(gate "$(ain g1 "Review the PR in \`$G/wt one\` at head $(wh "$G/wt one").")")
ok "after /trackside:skip-checks a held review starts" '[ -z "$out" ]'
printf '%s' '{"session_id":"g1","prompt":"next"}' | CLAUDE_PROJECT_DIR="$G" "$H/hooks/bind.sh" >/dev/null 2>&1
ok "and the user's next message ends it" '[ ! -f "$GS/skip-g1" ]'
out=$(cd "$G" && bash "$H/scripts/skip-checks.sh" "$G" g1)
ok "skip-checks.sh writes the skip for that chat" '[ -f "$GS/skip-g1" ] && [[ "$out" == *"begin without the track'"'"'s Checks before review"* ]]'
rm -f "$GS/skip-g1"
ok "only the user can run /trackside:skip-checks" 'grep -qx "disable-model-invocation: true" "$H/skills/skip-checks/SKILL.md"'
FB="$G/fake-bin"; mkdir -p "$FB"; printf '#!/bin/sh\nexit 69\n' > "$FB/git"; chmod +x "$FB/git"
out=$(printf '%s' "$(ain g1 "Review the PR in \`$G/wt one\` at head $(wh "$G/wt one").")" | PATH="$FB:$PATH" CLAUDE_PROJECT_DIR="$G" "$H/hooks/gate.sh"; echo "exit=$?")
ok "when git fails, the review starts" '[ "$out" = "exit=0" ]'
ok "the hook holds subagents before they start, and records skills after their call has run" '[ "$(jq -r "[.hooks.PreToolUse[], .hooks.PostToolUse[] | select(.hooks[].command | contains(\"/gate.sh\")) | .matcher] | join(\",\")" "$H/hooks/hooks.json")" = "Agent|Task,Skill" ]'
out=$(gate "$(sin g1 fintech-ai:pre-pr "Check $W." | jq -c '.hook_event_name = "PreToolUse"')")
ok "a skill call that hasn't run yet isn't recorded" '[ -z "$out" ] && [ "$(grep -c "^$(git -C "$W" rev-parse HEAD)	skill:" "$GS/checks")" = 0 ]'
rm -rf "${G:?}"

echo "--- each rule has one home"
while IFS=$'\t' read -r phrase home copies why; do
  case "$phrase" in ''|'#'*) continue ;; esac
  [ "$copies" != - ] || copies=""
  want=$(printf '%s\n' $home $copies | sort | tr '\n' ' ')
  got=$(cd "$H" && grep -rlF -- "$phrase" hooks scripts skills agents templates | sort | tr '\n' ' ')
  ok "\"$phrase\" is in $home${copies:+ and the copies listed}, nowhere else" '[ "$got" = "$want" ]'
  [ "$got" = "$want" ] || printf '  found in: %s\n  listed:   %s\n' "$got" "$want"
done < "$(dirname "$0")/rule-homes.tsv"

echo "--- skill commands"
ok "nothing refers to a custom trackside folder anymore" '! grep -rq TRACKSIDE_FOLDER "$H"'
ok "skills run commands from the project root, not the working directory" '[ -z "$(grep -n "PWD" "$H"/skills/*/SKILL.md)" ]'
missing=""
for f in "$H"/skills/*/SKILL.md; do
  allow=$(grep -m1 "^allowed-tools:" "$f")
  for s in $(grep -o "scripts/[a-z-]*\.sh" "$f" | sort -u); do
    [[ "$allow" == *"Bash(bash \"\${CLAUDE_SKILL_DIR}/../../$s\" *)"* ]] || missing="$missing ${f#$H/}:$s"
  done
done
ok "every skill pre-approves the trackside scripts it runs, and none commits .trackside itself${missing:+ (missing:$missing)}" '[ -z "$missing" ] && ! grep -q "git -C" "$H"/skills/*/SKILL.md'
ok "done marks the ticket done only after the commit is approved, and stops on a failed check" 'grep -q "Until then, the ticket stays open" "$H/skills/done/SKILL.md" && grep -q "If any of them fails, report it and stop" "$H/skills/done/SKILL.md"'
ok "next checks only the repos the ticket touches" 'grep -q "in each repo the ticket touches" "$H/skills/next/SKILL.md"'
ok "save, and so fresh, first checks the work fits the track, asks once, and moves the chat with its work" 'grep -q "check that the work fits the track" "$H/skills/save/SKILL.md" && grep -q "ask the user once which track to save it to" "$H/skills/save/SKILL.md" && grep -q "\"<feature>/<track>\" move\`" "$H/skills/save/SKILL.md" && grep -q "checks first that this chat" "$H/skills/fresh/SKILL.md"'
ok "fresh runs only when asked to clear, and every suggestion of it says it clears this chat" 'grep -q "says yes to a question that said plainly this chat would be cleared" "$H/skills/fresh/SKILL.md" && grep -q "Whenever you suggest it, say in the same sentence that it clears this chat" "$H/skills/fresh/SKILL.md" && grep -q "isn.t a request to clear this one" "$H/skills/fresh/SKILL.md"'
ok "a judge finding never has the agent rewrite the track unasked" 'grep -q "say what you.d change in it and ask before editing it" "$H/hooks/bind.sh"'
ok "the deep review applies on its own only edits inside .trackside/" 'grep -q "only in files inside \`.trackside/\`" "$H/skills/audit/SKILL.md" && grep -q "touches any file outside \`.trackside/\`" "$H/skills/audit/SKILL.md" && grep -q "Next: apply the lossless items" "$H/skills/audit/SKILL.md" && grep -q "apply the lossless items" "$H/scripts/common.sh"'
ok "a rename asked in words is confirmed first, with the files outside .trackside/ it would change" 'grep -q "If the user asked in words rather than typing /trackside:rename, first confirm in one line" "$H/skills/rename/SKILL.md"'
ok "keep-whole needs the words, and setup choices need naming one by one" 'grep -q "asks in words to keep this chat whole;" "$H/skills/whole/SKILL.md" && ! grep -q "or as it is" "$H/skills/whole/SKILL.md" && grep -q "a plain yes to the whole proposal accepts the track, not these" "$H/skills/start/SKILL.md"'
ok "save lists what it recorded" 'grep -q "one line for each decision, Inbox line or rule you wrote" "$H/skills/save/SKILL.md"'
ok "save and done leave the trackside folder's commit to the Stop hook" '! grep -q "git -C" "$H/skills/save/SKILL.md" && ! grep -q "git -C" "$H/skills/done/SKILL.md" && grep -q "trackside commits it at the end of the turn" "$H/skills/save/SKILL.md"'
ok "saves are asked for in one edit, in the reload, the reminders and save" 'grep -q "in one edit (one Edit call or one script)" "$H/scripts/common.sh" && grep -q "in one edit (one Edit call or one script)" "$H/skills/save/SKILL.md" && grep -q "Make it one edit" "$H/hooks/track.sh" && grep -q "in one edit each" "$H/hooks/bind.sh"'
ok "the deep review is capped in turns and kept to the track's files" 'grep -qx "maxTurns: 12" "$H/agents/auditor.md" && grep -q "Read nothing else: not the source docs, code, scripts, other repos or git history" "$H/skills/audit/SKILL.md" && ! grep -q "or the source docs contradict" "$H/skills/audit/SKILL.md"'
ok "the git offer comes only when .trackside/ is created" 'grep -q "If \`\${CLAUDE_PROJECT_DIR}/.trackside/\` doesn'"'"'t exist yet, also offer three separate choices" "$H/skills/start/SKILL.md"'
ok "new tracks don't load NOTES.md at every start" '! grep -q "^\*\*Read on start:\*\*" "$H/templates/CONTEXT.md"'
ok "next, done, save, fresh and rename read the chat's binding through where.sh before acting" '[ "$(grep -l "scripts/where.sh\" \"\${CLAUDE_PROJECT_DIR}\" \"\${CLAUDE_SESSION_ID}\"\`" "$H"/skills/{next,done,save,fresh,rename}/SKILL.md | wc -l | tr -d " ")" = 5 ] && [ -z "$(grep -l "track-\${CLAUDE_SESSION_ID}" "$H"/skills/*/SKILL.md)" ]'
ok "no skill has the user type /clear, which leaves a second chat in VS Code and the terminal" '! grep -rq "Type /clear" "$H/skills" "$H/hooks" "$H/scripts"'
ok "next and done say they only apply in a chat bound to a track" '[ "$(grep -l "^description: In a chat bound to a track" "$H"/skills/{next,done}/SKILL.md | wc -l | tr -d " ")" = 2 ]'
ok "a ticket asked for right after binding still waits for approval" 'grep -q "write no code until the user approves" "$H/skills/start/SKILL.md"'
ok "closing asks about open items once" 'grep -q "Propose, in one list" "$H/skills/close/SKILL.md" && ! grep -q "For each open item, ask" "$H/skills/close/SKILL.md"'
ok "every skill command that touches .trackside goes through the project root" '[ -z "$(grep -nE "\`(bash|git|grep)[^\`]*\.trackside" "$H"/skills/*/SKILL.md | grep -v CLAUDE_PROJECT_DIR)" ]'

echo "---"
echo "passed $pass, failed $fail"
[ "$fail" = 0 ]
