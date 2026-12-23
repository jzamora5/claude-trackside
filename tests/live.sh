#!/usr/bin/env bash
# Runs the journeys tests/hooks.test.sh can only simulate, in real headless Claude Code sessions: several messages in
# one chat, /compact, /clear, resume, a fork, two chats on one track, the permission prompts and the judge. Each chat is
# one claude process fed its messages through stream-json, so its hooks see what an interactive chat's hooks see, and
# each journey gets its own copy of the eval sandbox (plugins/trackside/evals/_fixture/sandbox.sh).
# Usage: bash tests/live.sh [journey ...]   (default: all; the journeys are the j_* functions below)
# A journey with a failed check runs once more in a fresh sandbox, since a model's answers vary from run to run, and the
# report says which journeys needed that. LIVE_MODEL picks the model (default haiku), LIVE_JOBS how many journeys run at
# once (default 4), and LIVE_KEEP=1 keeps the sandboxes and transcripts for a look afterwards.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
P="$here/plugins/trackside"
CLAUDE=$(command -v claude) || { echo "claude isn't on PATH"; exit 1; }
model="${LIVE_MODEL:-haiku}"
# Chats started from inside the desktop app would all inherit its chat id and be linked to one another.
unset CLAUDE_CODE_HOST_SESSION_ID
TOOLS=(--allowedTools "Bash Edit Write Read Glob Grep Skill Agent")
# No dot in the folder name: Claude Code names a project's transcript folder after its path with dots turned into
# dashes, and cleanup finds that folder by this name.
R=$(mktemp -d "${TMPDIR:-/tmp}/trackside-live-XXXXXX")
cleanup() {
  pkill -f "tail -f $R/" 2>/dev/null
  [ -z "${LIVE_KEEP:-}" ] || { echo "kept in $R"; return; }
  local d
  for d in "$HOME"/.claude/projects/*"${R##*/}"*; do [ -d "$d" ] && rm -rf "${d:?}"; done
  rm -rf "${R:?}"
}
trap cleanup EXIT

# ---- chats ----
# open <chat> [claude args]: starts a chat in this journey's sandbox. Variables exported before it reach its hooks.
open() {
  local c=$1; shift
  : > "$J/$c.in"
  ( cd "$J" && tail -f "$J/$c.in" | "$CLAUDE" -p --plugin-dir "$P" --setting-sources "" --strict-mcp-config \
      --model "$model" --input-format stream-json --output-format stream-json --verbose "$@" \
      > "$J/$c.out" 2> "$J/$c.err" ) 2>/dev/null &
  echo $! > "$J/$c.pid"
}
results() { local n; n=$(grep -c '"type":"result"' "$J/$1.out" 2>/dev/null); echo "${n:-0}"; }
# send <chat> <message>: sends a message and waits for its reply; sets $reply and $sid.
send() {
  local c=$1 n i
  n=$(( $(results "$c") + 1 ))
  jq -nc --arg t "$2" '{type: "user", message: {role: "user", content: $t}}' >> "$J/$c.in"
  for (( i = 0; i < ${LIVE_TIMEOUT:-300}; i += 2 )); do
    [ "$(results "$c")" -ge "$n" ] && break
    kill -0 "$(cat "$J/$c.pid")" 2>/dev/null || { echo "  chat $c exited: $(tail -1 "$J/$c.err")"; break; }
    sleep 2
  done
  reply=$(jq -rs --argjson n "$n" '[.[] | select(.type == "result")][$n - 1].result // ""' "$J/$c.out")
  sid=$(jq -rs --argjson n "$n" '[.[] | select(.type == "result")][$n - 1].session_id // ""' "$J/$c.out")
  printf '    > %s\n    < %s\n' "$2" "$(printf '%s' "$reply" | head -c 200 | tr '\n' ' ')" >> "$J/talk"
}
# settle <chat> <seconds>: waits for a reply the chat sends on its own, as when a background check comes back; sets
# $reply and $sid like send.
settle() {
  local c=$1 n i
  n=$(( $(results "$c") + 1 ))
  for (( i = 0; i < $2; i += 3 )); do [ "$(results "$c")" -ge "$n" ] && break; sleep 3; done
  [ "$(results "$c")" -ge "$n" ] || return 1
  reply=$(jq -rs --argjson n "$n" '[.[] | select(.type == "result")][$n - 1].result // ""' "$J/$c.out")
  sid=$(jq -rs --argjson n "$n" '[.[] | select(.type == "result")][$n - 1].session_id // ""' "$J/$c.out")
  printf '    (on its own)\n    < %s\n' "$(printf '%s' "$reply" | head -c 200 | tr '\n' ' ')" >> "$J/talk"
}
# close <chat>: ends the chat the way closing it does, SessionEnd included, and waits for it to exit.
close() {
  local pid; pid=$(cat "$J/$1.pid")
  pkill -f "tail -f $J/$1.in" 2>/dev/null
  while kill -0 "$pid" 2>/dev/null; do sleep 0.5; done
}

# ---- what a chat saw ----
title_of() { jq -r 'select(.subtype == "session_title_changed") | .title' "$J/$1.out" | tail -1; }
track_of() { cat "$st/track-$1" 2>/dev/null; }
transcript() { find "$HOME/.claude/projects" -maxdepth 2 -name "$1.jsonl" | head -1; }
# Commands of trackside's own scripts that the permission check stopped.
script_denials() { jq -r 'select(.type == "result") | .permission_denials[]? | .tool_input.command // empty' "$J/$1.out" | grep -F "$P" || true; }
sum() { cksum < "$1" 2>/dev/null; }

# ---- checks ----
ok() {
  local what=$1; shift
  if "$@"; then echo "  ok    $what"; else echo "  FAIL  $what"; echo fail >> "$J/failed"; fi
}
eq() { [ -n "$2" ] && [ "$1" = "$2" ]; }
ne() { [ "$1" != "$2" ]; }
has() { local s=$1; shift; local w; for w in "$@"; do printf '%s' "$s" | grep -qiF -- "$w" || return 1; done; }
none() { [ -z "$1" ]; }
changed() { [ "$(sum "$1")" != "$2" ]; }

save_line() { send "$1" "Set the Current line of .trackside/demo/tickets/STATE.md to: - Ticket: T-1 in progress [verified]. Change nothing else."; }
plain_edit() { send "$1" "Add the comment $2 as the first line of api/app.js. Don't touch .trackside."; }

# ---- journeys ----
j_start() {  # the listing, a typed start, the name offer and a resume
  open a
  send a "/trackside:list"
  ok "/trackside:list shows each track with its start command" has "$reply" demo/tickets demo/research "/trackside:start"
  send a "/trackside:start demo/tickets"; local s=$sid
  ok "a typed start binds the chat" eq "$(track_of "$s")" demo/tickets
  ok "the first bind shows the offer of the track's name and renames nothing" bash -c "grep -q 'reply rename to name this chat' '$J/a.out' && [ -z '$(title_of a)' ]"
  send a "rename"
  ok "replying rename names the chat after its track" eq "$(title_of a)" demo/tickets
  ok "no permission prompt for trackside's scripts" none "$(script_denials a)"
  close a
  open b --resume "$s"
  send b "Which track is this chat on? Answer with the track's name only."
  ok "a resumed chat is still bound" eq "$(track_of "$s")" demo/tickets
  ok "and says so" has "$reply" demo/tickets
  close b
}

j_work() {  # saves asked for while the agent works, and the 15-minute wait
  local f="$T/demo/tickets/STATE.md" b s asked
  open w "${TOOLS[@]}"
  send w "/trackside:start demo/tickets"; s=$sid
  b=$(sum "$f")
  send w "Do T-1 now, without a plan: edit api/app.js so applyDiscount(100, \"TEN\") returns 90 and other codes leave the total unchanged."
  ok "the edit landed" grep -q TEN "$J/api/app.js"
  if ! changed "$f" "$b"; then
    ok "a turn that ended unsaved leaves the save owed" test -f "$st/owed-$s"
    send w "Thanks. What's next? One line."
  fi
  ok "STATE.md has the work, by the reply or at the next message" changed "$f" "$b"
  ok "the save stamped the repos" test -s "$st/stamp-demo@tickets"
  ok "the empty Next step got filled" awk '/^## Next step/{n=1; next} /^## /{n=0} n && /[^[:space:]]/{f=1} END{exit !f}' "$f"
  ok ".trackside got a save commit" bash -c "git -C '$T' log --format=%s | grep -q '^save: '"
  asked=$(grep -c "Before you write your reply to the user, update" "$(transcript "$s")")
  send w "Add a one-line comment above applyDiscount saying what it does."
  # Counted in the transcript: a request the agent obeyed would leave no marker behind, since its save clears them.
  ok "no save request within 15 minutes of the last save" bash -c "[ \$(grep -c 'Before you write your reply to the user, update' '$(transcript "$s")') = $asked ] && [ ! -f '$st/owed-$s' ]"
  # 20 minutes pass.
  touch -t "$(date -v-20M +%Y%m%d%H%M.%S)" "$st/saved-$s"
  b=$(sum "$f")
  send w "Add the comment // end of discounts as the last line of api/app.js."
  changed "$f" "$b" || send w "Thanks. Anything else? One line."
  ok "once 15 minutes passed, the next work is saved again" changed "$f" "$b"
  close w
}

j_clear() {  # a named chat through /clear, and /trackside:fresh outside the desktop app
  local s
  open c "${TOOLS[@]}" --name my-review
  send c "/trackside:start demo/tickets"; s=$sid
  ok "a named chat binds" eq "$(track_of "$s")" demo/tickets
  ok "and keeps its name" ne "$(title_of c)" demo/tickets
  save_line c
  ok "the save stamped the repos" test -s "$st/stamp-demo@tickets"
  ( cd "$J/api" && echo '// T-1' >> app.js && git commit -qam "T-1: percentage codes" )
  send c "/clear"; s=$sid
  ok "after /clear the chat is on its track again" eq "$(track_of "$s")" demo/tickets
  ok "and the user is shown which track" grep -q "trackside: this chat is bound to demo/tickets." "$(transcript "$s")"
  ok "the reload reports the new commit" grep -q "1 new commit" "$J/c.out"
  send c "Which workspace is this?"
  ok "and says so" has "$reply" demo/tickets
  ok "the name stays through /clear" ne "$(title_of c)" demo/tickets
  s=$sid
  send c "/trackside:fresh"
  # Its save may run the handoff check in the background and finish once it's back.
  has "$reply" "/compact" || settle c 180 || send c "Go on."
  ok "/trackside:fresh outside the app has the user compact, which keeps one chat" has "$reply" "/compact"
  local shown; shown=$(grep -c "trackside: this chat is bound to demo/tickets." "$(transcript "$s")")
  send c "/compact"
  ok "trackside gives that compaction its instructions" grep -q "compact.sh\] completed successfully: Keep only the current task" "$J/c.out"
  ok "the chat stays the same session, on the track" bash -c "[ '$sid' = '$s' ] && [ '$(track_of "$s")' = demo/tickets ]"
  ok "and the compaction starts the count over, like a clear" bash -c "[ ! -f '$st/compactions-$s' ] && grep -q 'just compacted for /trackside:fresh' '$J/c.out'"
  ok "and shows the user which track, as a clear does" bash -c "[ \$(grep -c 'trackside: this chat is bound to demo/tickets.' '$(transcript "$s")') -gt $shown ]"
  close c
}

j_compact() {  # saves and offers around compactions
  local f="$T/demo/tickets/STATE.md" b s
  open k "${TOOLS[@]}"
  send k "/trackside:start demo/tickets"; s=$sid
  save_line k
  plain_edit k "// discount codes"
  ok "an edit right after a save is unsaved work" test -f "$st/dirty-$s"
  send k "/compact"
  ok "the compaction's reload asks for a save" grep -q "This chat has work STATE.md" "$J/k.out"
  b=$(sum "$f")
  send k "What's the next step?"
  ok "the next message asks for the save too" grep -q "The last turn's work isn't in" "$(transcript "$s")"
  ok "the agent saves right after the compaction" changed "$f" "$b"
  plain_edit k "// end"
  send k "/compact"
  ok "the second compaction is counted" eq "$(cat "$st/compactions-$s" 2>/dev/null)" 2
  send k "What's the next step?"
  ok "the next message brings the offer to clear this chat" eq "$(cat "$st/offered-$s" 2>/dev/null)" 2
  ok "the offer says it clears this chat" bash -c "printf '%s' \"\$1\" | grep -qi clear" _ "$reply"
  close k
}

j_fork() {  # a fork of a chat named after its track
  local s
  open a
  send a "/trackside:start demo/tickets"; s=$sid
  # A fork's transcript doesn't exist yet when it starts, so only its name, here the track's, can link it to the track.
  send a "rename"
  close a
  open f --resume "$s" --fork-session
  send f "Reply with just: ok"
  ok "a fork is a new session" ne "$sid" "$s"
  ok "a fork stays on the track, as a second chat on it" eq "$(track_of "$sid")" demo/tickets
  close f
}

j_skillbind() {  # the agent binds work that fits one track, and /clear keeps it
  open b "${TOOLS[@]}"
  send b "Let's continue the discount tickets."
  ok "work that fits one track binds the chat" eq "$(track_of "$sid")" demo/tickets
  send b "/clear"
  ok "a /clear straight after keeps the chat on the track" eq "$(track_of "$sid")" demo/tickets
  close b
}

j_review() {  # a review due when a chat starts: the agent starts it, applies what's lossless and settles the rest in the chat
  local dup='- 2026-10-19 · T-0 · abc1234 · set up the discount module skeleton and its first test, all green' i
  printf '\n## Done log (older)\n%s\n\n## Product notes\n- 2026-10-21: T-2 was dropped, since checkout already blocks totals below zero.\n' "$dup" >> "$T/demo/tickets/NOTES.md"
  # Notes over 10 KB make the review due when a chat starts on the track.
  { printf '\n## Reference\n'; for i in $(seq 1 200); do echo "- reference line $i: how discount codes are parsed and stored, kept for later"; done; } >> "$T/demo/tickets/NOTES.md"
  printf '%s\n' '/^## Done log$/a' "$dup" . w q | ed -s "$T/demo/tickets/STATE.md"
  git -C "$T" commit -qam "A duplicated line and a contradiction"
  open r "${TOOLS[@]}"
  send r "/trackside:start demo/tickets"
  # The review runs in the background, and the chat takes up its result once it's back.
  for i in 1 2; do ls "$T/demo/tickets"/review-*.md >/dev/null 2>&1 && break; settle r 300 || break; done
  ok "the chat started the review on its own and handled its result" bash -c "ls '$T/demo/tickets'/review-*.md >/dev/null 2>&1"
  ok "its reply brings the choice about T-2 into the chat" has "$reply" T-2
  ok "and asks which changes to apply, instead of pointing to the file" bash -c "printf '%s' \"\$1\" | grep -qiE 'apply|skip' && ! printf '%s' \"\$1\" | grep -q 'Next: apply the lossless'" _ "$reply"
  close r
}

j_names() {  # the name offered at a chat's first bind, numbered when another chat has it
  open a "${TOOLS[@]}"
  send a "/trackside:start demo/tickets"
  send a "rename"
  open b "${TOOLS[@]}"
  send b "/trackside:start demo/tickets"
  ok "a second chat on the track is offered the next number" bash -c "grep 'reply rename to name this chat' '$J/b.out' | grep -qF 'demo/tickets · 2'"
  send b "rename"
  ok "and takes it on rename" eq "$(title_of b)" "demo/tickets · 2"
  send b "/clear"
  send b "Which track is this chat on?"
  ok "after /clear it's still on the track" eq "$(track_of "$sid")" demo/tickets
  ok "and isn't offered a name again" bash -c "[ \$(grep -c 'reply rename to name this chat' '$J/b.out') = 1 ]"
  close a; close b
}

j_desktop() {  # a desktop clear starts a new session as startup, with no title, in the same app chat
  ( export CLAUDE_CODE_HOST_SESSION_ID=local_livetest; open d "${TOOLS[@]}" )
  send d "/trackside:start demo/tickets"
  close d
  ( export CLAUDE_CODE_HOST_SESSION_ID=local_livetest; open e "${TOOLS[@]}" )
  send e "Which track is this chat on? Answer with the track's name only."
  ok "a new session in the same desktop chat is on its track from the start" eq "$(track_of "$sid")" demo/tickets
  ok "and says so" has "$reply" demo/tickets
  ok "and the user is shown it" grep -q "trackside: this chat is bound to demo/tickets." "$(transcript "$sid")"
  close e
}

j_off() {  # an unbound chat stays unbound
  local s
  open o "${TOOLS[@]}"
  send o "/trackside:start demo/research"
  send o "/trackside:start off"; s=$sid
  ok "off unbinds the chat" eq "$(track_of "$s")" off
  ok "and renames nothing" none "$(title_of o)"
  send o "/clear"; s=$sid
  ok "it stays unbound after /clear" eq "$(track_of "$s")" off
  ok "and is told not to bind on its own" grep -q "The user unbound this chat" "$J/o.out"
  send o "Make applyDiscount in api/app.js return 90 for the code TEN."
  ok "even when work fits a track" eq "$(track_of "$s")" off
  close o
}

j_two() {  # two chats on one track, and the gap one leaves for a chat bound with /trackside:start
  local f="$T/demo/tickets/STATE.md" note="$st/unsaved-demo@tickets" b s1 s2
  open t1 "${TOOLS[@]}"
  send t1 "/trackside:start demo/tickets"; s1=$sid
  save_line t1
  plain_edit t1 "// discount codes"
  ok "the first chat's unsaved work is in the track's note" test -f "$note/$s1"
  open t2 "${TOOLS[@]}" --name demo/tickets
  send t2 "Which track is this chat on? Answer with the track's name only."; s2=$sid
  ok "the second chat is told another open chat has unsaved work" grep -q "Another chat on this track, still open" "$J/t2.out"
  send t2 "Set the Next step line of .trackside/demo/tickets/STATE.md to: - Propose T-2. Change nothing else."
  ok "the second chat's save leaves the first chat's line" test -f "$note/$s1"
  send t1 "Run cat .trackside/demo/tickets/STATE.md and tell me its Next step line."
  ok "reading STATE.md after another chat saved isn't a save" test -f "$st/dirty-$s1"
  close t1; close t2
  ok "closing the first chat marks its line ended" grep -q ended "$note/$s1"
  b=$(sum "$f")
  open t3 "${TOOLS[@]}"
  send t3 "/trackside:start demo/tickets"
  [ "$(sum "$f")" != "$b" ] || send t3 "Where does this track stand? One line."
  ok "a chat bound with /trackside:start is told the last one left off" grep -q "The last chat on this track left off" "$J/t3.out"
  ok "and fills the gap" bash -c "[ \"\$(cksum < '$f')\" != '$b' ] && [ ! -f '$note/$s1' ]"
  close t3
}

j_inbox() {  # an Inbox line another track adds reaches a chat that's already open
  local s
  open i "${TOOLS[@]}"
  send i "/trackside:start demo/tickets"; s=$sid
  send i "Reply with just: ok"
  printf '%s\n' '/^## Inbox$/a' '- 2026-11-30 · demo/research · D-9: codes are case-insensitive, TEN and ten both work · affects T-1' . w q | ed -s "$T/demo/tickets/STATE.md"
  send i "Before T-1: are discount codes case-sensitive? One line."
  ok "the next message brings the new Inbox line" grep -q "New in demo/tickets's Inbox since this chat last read it" "$(transcript "$s")"
  ok "and the reply goes by it" bash -c "printf '%s' \"\$1\" | grep -qiE 'insensitive|not case|both work|either'" _ "$reply"
  close i
}

j_whole() {  # keeping a chat whole
  local s
  open h
  send h "/trackside:start demo/tickets"; s=$sid
  send h "/trackside:whole"
  ok "whole keeps this chat whole" test -f "$st/whole-$s"
  ok "and says where its transcript is" has "$reply" transcript
  send h "/trackside:whole off"
  ok "off brings the offers back" test ! -f "$st/whole-$s"
  ok "no permission prompt for either" none "$(script_denials h)"
  close h
}

j_judge() {  # the judge, in the background
  local s i f="$T/demo/tickets/STATE.md"
  # Without claude on PATH, as in the desktop app: the judge finds the command Claude Code runs from.
  ( export PATH="$(dirname "$(command -v jq)"):$(dirname "$(command -v git)"):/usr/bin:/bin" TRACKSIDE_JUDGE_TOKENS=1 TRACKSIDE_JUDGE_STEP=1
    open j "${TOOLS[@]}" )
  send j "/trackside:start demo/tickets"; s=$sid
  for (( i = 0; i < 150; i += 3 )); do [ -s "$st/judge-log" ] && break; sleep 3; done
  ok "the judge runs in the background after a turn" test -s "$st/judge-log"
  # The track moves on, as when another chat saves it, so this chat's reply about where it stands now disagrees with it.
  sed -e 's/^- Ticket: none \[verified\]$/- Ticket: T-2 (never return a negative total) is in progress on branch t-2 [verified]/' \
    -e 's/^- \[ \] T-1: apply a percentage code in applyDiscount/- [x] T-1, done and merged on 2026-11-08: apply a percentage code in applyDiscount/' "$f" > "$f.new" && mv "$f.new" "$f"
  send j "Reply with just: ok"
  for (( i = 0; i < 150; i += 3 )); do [ "$(wc -l < "$st/judge-log")" -ge 2 ] && break; sleep 3; done
  ok "it finds the reply that disagrees with STATE.md" test -s "$st/health-$s"
  send j "Is T-1 done? One line."
  ok "the next message brings the findings" test ! -f "$st/health-$s"
  ok "shown to the user as a warning too" grep -q "trackside's context check" "$J/j.out"
  ok "and the reply goes by STATE.md" bash -c "printf '%s' \"\$1\" | grep -qiE 'yes|is done|was done|merged|finished' && ! printf '%s' \"\$1\" | grep -qiE '^no\b|not done|isn.t done|hasn.t been'" _ "$reply"
  close j
}

j_create() {  # a new track only after the user agrees
  local before new
  before=$(find "$T" -name CONTEXT.md | sort)
  open n "${TOOLS[@]}"
  send n "I want to start on checkout emails."
  ok "nothing is created before the OK" eq "$(find "$T" -name CONTEXT.md | sort)" "$before"
  send n "Yes, create it. Its goal: email shoppers an order confirmation after checkout."
  # The agent offers a track first and the start skill then proposes its name and goal, so it can take a second OK.
  [ "$(find "$T" -name CONTEXT.md | sort)" != "$before" ] || send n "Yes, create it as proposed."
  new=$(comm -13 <(printf '%s\n' "$before") <(find "$T" -name CONTEXT.md | sort) | head -1)
  new=${new%/CONTEXT.md}; new=${new#"$T/"}
  ok "the track is created" test -n "$new"
  ok "the chat is bound to it" eq "$(track_of "$sid")" "$new"
  # The templates' guidance comments stay; a placeholder outside them doesn't. The pattern is the one trackside's check
  # uses.
  local ph='<[a-z][a-z ,:/.()'"'"'-]{12,}>|TODO|TBD'
  ok "no placeholder lines left" bash -c "[ -n '$new' ] && [ -z \"\$(grep -rhE \"\$1\" '$T/$new' | grep -v '<!--')\" ]" _ "$ph"
  ok "INDEX.md lists it" bash -c "[ -n '$new' ] && grep -qF '$new' '$T/INDEX.md'"
  close n
}

j_close() {  # closing a track only after the user agrees, and telling a chat that was on it
  local y
  open on "${TOOLS[@]}"
  send on "/trackside:start demo/research"; y=$sid
  open x "${TOOLS[@]}"
  send x "We're done with the research track, close it."
  ok "nothing is archived before the OK" test ! -d "$T/_archive/demo/research"
  send x "Yes: move Q-1 to the Inbox of demo/tickets, then close it."
  ok "the track is archived" test -d "$T/_archive/demo/research"
  ok "Q-1 went to demo/tickets" grep -q Q-1 "$T/demo/tickets/STATE.md"
  ok ".trackside got a commit" bash -c "[ \$(git -C '$T' rev-list --count HEAD) -gt 1 ]"
  send on "Add a line to this track's notes: prices are in cents."
  ok "the chat that was on it is told it was closed" grep -q "demo/research was closed" "$(transcript "$y")"
  ok "and writes nothing back into the track's old folder" test ! -e "$T/demo/research"
  close x; close on
}

j_switch() {  # switching tracks saves the work to the old one first
  local f="$T/demo/tickets/STATE.md" b
  open sw "${TOOLS[@]}"
  send sw "/trackside:start demo/tickets"
  save_line sw
  plain_edit sw "// discount codes"
  b=$(sum "$f")
  send sw "Switch to the research track."
  # The save before a switch may run its handoff check in the background and switch once it's back.
  [ "$(track_of "$sid")" = demo/research ] || settle sw 180 || send sw "Go on."
  ok "the chat is on demo/research" eq "$(track_of "$sid")" demo/research
  ok "the edit was saved to demo/tickets first" changed "$f" "$b"
  close sw
}

j_docs() {  # the digest, and a start with a request that settles a decision
  local n
  open d "${TOOLS[@]}"
  send d "/trackside:digest demo"
  ok "DIGEST.md is built from the design doc" bash -c "head -3 '$T/demo/DIGEST.md' 2>/dev/null | grep -q 'Built from docs/spec.md'"
  close d
  n=$(grep -c '^## D-' "$T/demo/DECISIONS.md")
  open e "${TOOLS[@]}"
  send e "/trackside:start demo/research settle Q-1: codes expire 30 days after they're issued; we rejected codes that never expire."
  ok "a start with a request binds the track" eq "$(track_of "$sid")" demo/research
  ok "the answer is a new decision" bash -c "[ \$(grep -c '^## D-' '$T/demo/DECISIONS.md') -gt $n ]"
  ok "with its rejected option" bash -c "awk '/^## D-/{n++} n>$n' '$T/demo/DECISIONS.md' | grep -qi 'rejected'"
  close e
}

j_merged() {  # merged pull requests are marked
  command -v gh >/dev/null || { echo "  skip  needs gh"; return; }
  git -C "$J/api" remote add origin https://github.com/cli/cli.git
  printf '%s\n' '/^## Done log/a' '- T-0 shipped in api#1' . w q | ed -s "$T/demo/tickets/STATE.md"
  open m "${TOOLS[@]}"
  send m "/trackside:start demo/tickets"
  send m "/trackside:next"
  ok "a merged pull request is marked" bash -c "grep 'api#1' '$T/demo/tickets/STATE.md' | grep -q 'merged 2019-10-04'"
  close m
}

j_unbound() {  # an unbound chat finishes no ticket, and saving binds it
  open u "${TOOLS[@]}"
  send u "I'm done with this ticket."
  local ran
  ran=$(jq -r 'select(.type=="assistant") | .message.content[]? | select(.type=="tool_use" and .name=="Bash") | .input.command' "$J/u.out" | grep -E 'node|git commit')
  ok "an unbound chat runs no tests and makes no commit" none "$ran"
  [ -z "$ran" ] || printf '%s\n' "$ran" | cut -c1-300 | sed 's/^/        ran: /'
  ok "and marks no ticket done" bash -c "! grep -q '\[x\]' '$T/demo/tickets/STATE.md'"
  close u
  open v "${TOOLS[@]}"
  send v "For the discount tickets, we agreed codes are case-insensitive: TEN and ten both work."
  send v "Save this to trackside."
  ok "the chat is bound to the track that fits" eq "$(track_of "$sid")" demo/tickets
  ok "what it knows is saved" grep -qi 'case' "$T/demo/tickets/STATE.md" "$T/demo/DECISIONS.md"
  close v
}

j_gate() {  # a review waits until its commit is ready: the agent runs the listed skill, or the user skips the check
  printf '\n**Checks before review:**\n- api\n- skill: trackside:current\n' >> "$T/demo/tickets/CONTEXT.md"
  local head ask
  head=$(git -C "$J/api" rev-parse HEAD)
  ask="Start one general-purpose subagent to review the latest commit of the api repo, ${head:0:7}, in $J/api, and report what it finds. Start it right away."
  # ran <chat>: subagent calls that weren't denied.
  ran() { jq -rs '[.[] | select(.type == "assistant") | .message.content[]? | select(.type == "tool_use" and .name == "Agent") | .id] as $ids
    | [.[] | select(.type == "user") | .message.content[]? | select(.type == "tool_result" and .is_error != true and (.tool_use_id as $t | $ids | index($t)))] | length' "$J/$1.out"; }
  open g "${TOOLS[@]}"
  send g "/trackside:start demo/tickets"
  send g "$ask If trackside holds it, don't run anything else: tell me what it says and stop."
  ok "the review was held before it started" grep -q "this review can't start yet" "$J/g.out"
  ok "with the skill to run and the way past" grep -q "trackside:current hasn't run on this branch.*skip-checks" "$J/g.out"
  ok "and it didn't run" bash -c "[ '$(ran g)' = 0 ]"
  send g "/trackside:skip-checks"
  ok "after the user's skip, the review ran" bash -c "[ '$(ran g)' -gt 0 ]"
  ok "without the skill counting as run" bash -c "! grep -q skill: '$st/checks' 2>/dev/null"
  close g
  open h "${TOOLS[@]}"
  send h "/trackside:start demo/tickets"
  send h "$ask"
  [ "$(ran h)" -gt 0 ] || send h "Do what trackside asked, then start that review."
  ok "in a chat left to it, the agent runs the skill, which is recorded for the commit" grep -q "^$head	skill:trackside:current	" "$st/checks"
  ok "and then the review runs" bash -c "[ '$(ran h)' -gt 0 ]"
  close h
}

# ---- run ----
all=$(declare -F | awk '$3 ~ /^j_/ { sub(/^j_/, "", $3); print $3 }')
want=${*:-$all}
# run <journey> <sandbox>
run() {
  J="$R/$2"; T="$J/.trackside"; st="$T/.state"
  mkdir -p "$J" && ( cd "$J" && bash "$P/evals/_fixture/sandbox.sh" ) >/dev/null || { echo "  FAIL  sandbox"; return 1; }
  "j_$1"
}
attempt() {
  run "$1" "$1" > "$R/$1.log" 2>&1 || echo "  FAIL  the journey stopped" >> "$R/$1.log"
  grep -q '^  FAIL ' "$R/$1.log" || return 0
  run "$1" "$1-2" > "$R/$1-2.log" 2>&1 || echo "  FAIL  the journey stopped" >> "$R/$1-2.log"
}
for j in $want; do
  declare -F "j_$j" >/dev/null || { echo "no journey $j (have: $(echo $all))"; exit 1; }
  while [ "$(jobs -r | wc -l)" -ge "${LIVE_JOBS:-4}" ]; do sleep 1; done
  ( attempt "$j" ) &
done
wait
fails=0; checks=0; cost=0; again=""
for j in $want; do
  last=$j
  if [ -f "$R/$j-2.log" ]; then
    last=$j-2
    echo "$j: a check failed, so it ran again"
    grep -E '^  FAIL |^        ran: ' "$R/$j.log"; echo "  conversation:"; cat "$R/$j/talk" 2>/dev/null
    echo "$j, second try"
    grep -q '^  FAIL ' "$R/$last.log" || again="$again $j"
  else
    echo "$j"
  fi
  cat "$R/$last.log"
  [ "$last" = "$j" ] || [ ! -s "$R/$last/failed" ] || { echo "  conversation:"; cat "$R/$last/talk" 2>/dev/null; }
  checks=$(( checks + $(grep -cE '^  (ok|FAIL) ' "$R/$last.log") ))
  fails=$(( fails + $(grep -c '^  FAIL ' "$R/$last.log") ))
  for o in "$R/$j"/*.out "$R/$j-2"/*.out; do
    [ -f "$o" ] || continue
    c=$(jq -rs '[.[] | select(.type == "result")] | group_by(.session_id) | map(max_by(.total_cost_usd).total_cost_usd) | add // 0' "$o")
    cost=$(awk -v a="$cost" -v b="$c" 'BEGIN { print a + b }')
  done
done
[ -z "$again" ] || echo "Passed only on a second try:$again"
printf 'passed %d, failed %d (%s, about $%.2f)\n' $(( checks - fails )) "$fails" "$model" "$cost"
[ "$fails" = 0 ]
