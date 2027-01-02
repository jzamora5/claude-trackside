# Shared by the hooks and the helper scripts. Sourced, not run. Functions that print paths use $root, and $proj, the
# project folder the chat started in.

ts_scripts=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# trackside's own git reads (status, diff) run in the user's repos at every start, bind and save. Without this they take
# the repo's index lock to refresh it, and a git add or commit the user or the agent runs at that moment fails.
export GIT_OPTIONAL_LOCKS=0

# On Windows the scripts run in Git Bash, which names its system msys or cygwin, depending on its version. Everything
# that's only for Windows is behind $on_windows, so other systems run none of it.
case "${OSTYPE:-}" in msys*|cygwin*) on_windows=1 ;; *) on_windows="" ;; esac

# jq for Windows ends its lines with \r\n unless told -b, and Git Bash rewrites arguments that look like Unix paths for
# the Windows programs it starts, which would change the text jq is given. With the rewriting off, jq can't open a file
# named by a Unix path, so the scripts give it files on stdin. Without jq there's no wrapper, so "command -v jq" still
# tells whether it's installed.
if [ -n "$on_windows" ] && command -v jq >/dev/null 2>&1; then
  jq() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' command jq -b "$@"; }
fi

keep_dir() { printf '%s/.trackside' "$1"; }

# canon <path>: the path with the symlinks in its folders resolved and no trailing slash, so two spellings of one file
# compare equal. The folders that don't exist yet, as for a file about to be written, are kept as they are. On Windows,
# Claude Code gives C:\dir\file and git C:/dir/file, and both come out as Git Bash's /c/dir/file.
canon() {
  local p="$1" rest="" d orig
  [ -n "$p" ] || return 0
  [ -z "$on_windows" ] || p="${p//\\//}"
  while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do p="${p%/}"; done
  orig=$p
  while [ -n "$p" ] && [ ! -d "$p" ]; do
    [[ "$p" == */* ]] || { printf '%s' "$orig"; return 0; }
    rest="/${p##*/}$rest"
    p="${p%/*}"
  done
  [ -n "$p" ] || p=/
  d=$(CDPATH='' cd -P "$p" 2>/dev/null && pwd) || { printf '%s' "$orig"; return 0; }
  d="${d%/}$rest"
  printf '%s' "${d:-/}"
}

# keep_root <project dir> <working dir>: the folder whose .trackside/ to use: the project dir when it has one, or
# else the nearest .trackside/ at or above the working dir, so a chat that works in another folder than the one it
# started in still finds its trackside folder.
keep_root() {
  local p d
  p=$(canon "$1")
  if [ ! -d "$p/.trackside" ] && [ -n "${2:-}" ]; then
    d=$(canon "$2")
    while [ -n "$d" ] && [ "$d" != / ]; do
      [ -d "$d/.trackside" ] && { printf '%s' "$d"; return; }
      d=$(dirname "$d")
    done
  fi
  printf '%s' "$p"
}

# rel <path>: a path as the agent reads it: relative to the project folder when trackside's folder is in it, since
# that's where the agent's tools resolve a relative path, and absolute when it's in a folder above.
rel() { if [ "$root" = "${proj:-$root}" ]; then printf '%s' "${1#"$root"/}"; else printf '%s' "$1"; fi; }

# replace_with <temp file> <file>: moves a finished temp file over a file the user keeps, with the file's permissions:
# mktemp makes its files readable by their owner only.
replace_with() {
  # GNU's form first: macOS's stat refuses it and prints nothing, while GNU's stat takes -f for something else and prints.
  [ ! -f "$2" ] || chmod "$(stat -c '%a' "$2" 2>/dev/null || stat -f '%Lp' "$2")" "$1" 2>/dev/null
  mv "$1" "$2"
}

# state_tmp <keep>: where files are written before they're moved into place. Housekeeping empties it, so a file a killed
# run leaves behind doesn't stay.
state_tmp() { mkdir -p "$1/.state/tmp" 2>/dev/null && printf '%s/.state/tmp' "$1"; }

# Names are single path segments starting with a letter or digit, so "../x" can't escape the trackside folder
# and trackside's own folders (".state", "_archive") never count as features or tracks.
valid_name() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; }

list_features() {
  local d
  for d in "$1"/*/; do
    [ -d "$d" ] || continue
    valid_name "$(basename "$d")" && basename "$d"
  done
}

# list_tracks <keep> <feature>: a folder counts as a track only once it holds a STATE.md.
list_tracks() {
  local d
  for d in "$1/$2"/*/; do
    [ -f "$d/STATE.md" ] || continue
    valid_name "$(basename "$d")" && basename "$d"
  done
}

# resolve_name <keep> <name>: the track a /trackside:start name means, as <feature>/<track>. Only the full name
# counts: a bare track name doesn't say which feature it belongs to, and could mean another track once one is added.
resolve_name() { if track_exists "$1" "$2"; then printf '%s' "$2"; fi; return 0; }

# track_exists <keep> <name>: true when <name> is a track's full name, <feature>/<track>.
track_exists() { [[ "$2" == */* ]] && valid_name "${2%%/*}" && valid_name "${2#*/}" && [ -f "$1/$2/STATE.md" ]; }

# A chat's binding is in track-<session id>: its track, or "off" once the user unbinds it, so that a compaction, a resume
# or a /clear doesn't bind it again by its name. binding_of <keep> <session id> prints it. A track that no longer
# exists, closed or moved by hand, counts as no binding, so every hook and script agrees the chat isn't on it.
binding_of() {
  local b
  if ! b=$(cat "$1/.state/track-$2" 2>/dev/null); then
    # A chat unbound before 0.27.0 has unbound-<session> instead. Housekeeping removes the last of those 30 days after
    # that release, by 2027-01-01, and then this line can go.
    [ ! -f "$1/.state/unbound-$2" ] || printf off
    return 0
  fi
  if [ "$b" = off ] || track_exists "$1" "$b"; then printf '%s' "$b"; fi
  return 0
}

# valid_binding <keep> <value>: the value when it's "off" or a track's full name.
valid_binding() { if [ "$2" = off ] || track_exists "$1" "$2"; then printf '%s' "$2"; fi; return 0; }

# chat_binding <keep> <session id> <title> [process id after a /clear]: the binding of a chat that starts: its own, else
# the one the chat a /clear just ended handed over, else its desktop app chat's, else the one remembered for its title,
# else the track its title names. Prints a track, "off" or nothing. It only reads, so the SessionStart hooks, which run
# in parallel, agree on it.
chat_binding() {
  local b
  b=$(binding_of "$1" "$2")
  [ -n "$b" ] || [ -z "${4:-}" ] || b=$(valid_binding "$1" "$(cleared_note "$1" "$4")")
  [ -n "$b" ] || b=$(valid_binding "$1" "$(host_value "$1")")
  [ -n "$b" ] || [ -z "$3" ] || b=$(valid_binding "$1" "$(named_track "$1" "$3")")
  [ -n "$b" ] || ! track_exists "$1" "$3" || b="$3"
  printf '%s' "$b"
}

# set_binding <keep> <session id> <track|off>: records the binding under every key a later session of the chat may come
# with: its session id, its title and its desktop app chat.
set_binding() {
  rm -f "${1:?}/.state/unbound-${2:?}"
  printf '%s\n' "$3" > "$1/.state/track-$2"
  title_map "$1" "$2" "$3"
  host_map "$1" "$3"
}

# A chat's other files in .state/ are named <kind>-<session id>. chat_reset <keep> <session id> <group>... removes groups:
#   track: what the chat has on its track: the save requests (nudged, owed), the gap a reload asked it to fill (gap), the
#          Inbox it last saw (inbox) and an open offer of a name (rename, rename-shown).
#   work:  its unsaved work and when it last saved (dirty, saved).
#   cycle: what starts over when the chat is cleared or compacted for /trackside:fresh: its compactions, the last offer of
#          a fresh chat and the judge's runs and finding (compactions, offered, judged, health).
chat_reset() {
  local st="$1/.state" sid="$2" g k ks
  shift 2
  for g in "$@"; do
    case "$g" in
      track) ks="nudged owed gap inbox rename rename-shown" ;;
      work) ks="dirty saved" ;;
      cycle) ks="compactions offered judged health" ;;
      *) continue ;;
    esac
    for k in $ks; do rm -f "${st:?}/$k-${sid:?}"; done
  done
}

# bind_chat <keep> <session id> <name> [move]: binds the chat to the track and prints it. Returns 1 when the name isn't a
# track's full name. Returns 2, printing the current track, when the chat has unsaved work on another track: switching
# would leave that work to be saved into the wrong one. "move" says that work belongs to the new track, so it moves
# with the chat and the old track's note about it goes.
bind_chat() {
  local target before
  target=$(resolve_name "$1" "$3")
  [ -n "$target" ] || return 1
  before=$(binding_of "$1" "$2")
  [ "$before" != off ] || before=""
  if [ -n "$before" ] && [ "$before" != "$target" ] && [ -f "$1/.state/dirty-$2" ] && [ "${4:-}" != move ]; then
    printf '%s' "$before"
    return 2
  fi
  if [ "$before" != "$target" ]; then
    chat_reset "$1" "$2" track
    [ -z "$before" ] || note_drop "$1" "$before" "$2"
  fi
  set_binding "$1" "$2" "$target"
  printf '%s' "$target"
}

# unbind_chat <keep> <session id> [closed]: unbinds the chat, dropping its unsaved work, and prints the track it was on,
# if any. The binding becomes "off", so trackside doesn't bind the chat on its own again. With "closed", for a chat
# whose track was closed, the binding is only removed: the user didn't turn tracks down for that chat.
unbind_chat() {
  local before
  before=$(binding_of "$1" "$2")
  [ "$before" != off ] || before=""
  [ -z "$before" ] || note_drop "$1" "$before" "$2"
  chat_reset "$1" "$2" track work
  if [ "${3:-}" = closed ]; then
    rm -f "${1:?}/.state/track-${2:?}"
  else
    set_binding "$1" "$2" off
  fi
  printf '%s' "$before"
}

# title_map <keep> <session id> <track|off>: remembers the binding for the chat's title, whatever the title, so a fork, or a
# chat a /clear starts with that title, follows where the user left it.
title_map() {
  local t
  t=$(cat "$1/.state/seen-$2" 2>/dev/null)
  [ -z "$t" ] || map_name "$1" "$t" "$3"
  return 0
}

# A /clear starts a new session with no link to the one it ends, except that in the terminal both run in the same Claude
# Code process ($claude_pid, hooks/lib.sh). end.sh leaves cleared-<process id> with the binding. cleared_note <keep>
# <process id> prints it while it's under a minute old: the next session starts within seconds, and the note of an
# earlier clear in the same process must not apply.
cleared_note() {
  local f="$1/.state/cleared-$2"
  [ -n "$2" ] && [ -n "$(find "$f" -mmin -1 2>/dev/null)" ] && cat "$f"
  return 0
}

# proc_started <process id>: when the process started, or nothing when it isn't running. Git Bash's ps knows neither
# start times nor Windows process ids, so on Windows this asks PowerShell, which takes 0.3 s (measured 2026-12-24).
proc_started() {
  if [ -n "$on_windows" ]; then
    powershell.exe -NoProfile -NonInteractive -Command \
      "\$p = Get-Process -Id $1 -ErrorAction SilentlyContinue; if (\$p) { \$p.StartTime.ToFileTimeUtc() }" 2>/dev/null </dev/null | tr -d '\r'
  else
    ps -o lstart= -p "$1" 2>/dev/null
  fi
}

# proc_inside <process id> <other id>: true when the other process is one of its ancestors. A process tree is a few
# levels deep, so the walk stops early. On Windows a program started through one that replaces itself, such as timeout,
# has a parent that's gone (seen 2026-12), but Git Bash's own process table still has the link, so each step takes that
# one first. It adds a level or two for each program started, hence the longer walk; it takes 0.7 s.
proc_inside() {
  local p="$1" i links
  if [ -n "$on_windows" ]; then
    # Rows are PID PPID PGID WINPID and more, after a letter for some states.
    links=$(ps -ae 2>/dev/null | awk 'NR > 1 { o = ($1 ~ /^[0-9]+$/) ? 0 : 1; win[$(1 + o)] = $(4 + o); up[$(1 + o)] = $(2 + o) }
      END { for (p in win) if (up[p] > 1 && (up[p] in win)) printf "%d=%d;", win[p], win[up[p]] }')
    powershell.exe -NoProfile -NonInteractive -Command "\$up = @{$links}; \$i = $1
      foreach (\$n in 1..20) {
        if (\$up.ContainsKey(\$i)) { \$i = \$up[\$i] }
        else { \$q = Get-CimInstance Win32_Process -Filter \"ProcessId=\$i\"; if (!\$q) { break }; \$i = [int]\$q.ParentProcessId }
        \$i
        if (\$i -eq $2) { break }
      }" 2>/dev/null </dev/null | tr -d '\r' | grep -x "$2" >/dev/null
    return
  fi
  for i in 1 2 3 4 5 6 7 8; do
    p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
    [[ "$p" =~ ^[0-9]+$ ]] && [ "$p" -gt 1 ] || return 1
    [ "$p" != "$2" ] || return 0
  done
  return 1
}

# In the desktop app, clearing a chat was seen (2026-11-24) to start a new session in a new process, with no title,
# while the app's id for the chat in its sidebar, CLAUDE_CODE_HOST_SESSION_ID, stayed the same. So trackside also keeps
# a desktop chat's binding under that id, in host-<id>: the binding (empty while the chat has none), and the process id
# and start time of the Claude Code session holding the link. A claude started from inside the chat inherits the id, so
# it neither reads nor changes the link while the session holding it is alive and one of its ancestors; the start time
# tells a live holder from a later process that got its id. Only hooks write the link, since only a hook knows its
# session's process ($claude_pid): SessionStart claims it, and the Stop hook rewrites it at the end of each turn, so a
# binding a script changed reaches it before the chat can be cleared.
host_file() {
  local h="${CLAUDE_CODE_HOST_SESSION_ID:-}"
  [[ "$h" =~ ^[A-Za-z0-9._-]+$ ]] && printf '%s/.state/host-%s' "$1" "$h"
}

# host_mine <keep>: true when this session ($claude_pid) may read and change its desktop chat's link: the chat has an id,
# and no session holds the link or the one holding it isn't an ancestor of this one.
host_mine() {
  local f holder started
  f=$(host_file "$1") && [ -n "${claude_pid:-}" ] || return 1
  # cut, not read: read drops an empty first field, as a chat with no binding writes.
  holder=$(cut -f2 "$f" 2>/dev/null)
  started=$(cut -f3 "$f" 2>/dev/null)
  [[ "${holder:-}" =~ ^[0-9]+$ ]] && [ "$holder" != "$claude_pid" ] || return 0
  [ "$(proc_started "$holder")" = "${started:-}" ] || return 0
  ! proc_inside "$claude_pid" "$holder"
}

# host_value <keep>, host_map <keep> <track|off>: read and write this session's desktop chat link.
host_value() { host_mine "$1" && cut -f1 "$(host_file "$1")" 2>/dev/null; return 0; }
host_map() {
  local f started=""
  host_mine "$1" || return 0
  f=$(host_file "$1")
  # The Stop hook rewrites the link after every turn, so on Windows a session that holds it keeps the start time it has.
  [ -z "$on_windows" ] || [ "$(cut -f2 "$f" 2>/dev/null)" != "$claude_pid" ] || started=$(cut -f3 "$f")
  [ -n "$started" ] || started=$(proc_started "$claude_pid")
  printf '%s\t%s\t%s\n' "$2" "$claude_pid" "$started" > "$f"
}

# Naming. trackside never renames a chat on its own: the first time a chat is bound, and when it moves to another track
# while it still has the name offered for the track it leaves, the user is offered the track's name, numbered when
# another chat has it. seen-<session> is the chat's title as trackside last saw it, name-asked-<session> the track whose
# name it was last offered (or that it started on), and rename-<session> an open offer, which the user sees once
# (rename-shown-<session>) and can take only with the next message.

# name_offer <keep> <session id> <name> [fork]: <name>, or "<name> · N" with the lowest N that no other chat has as its
# title or in an open offer. Prints nothing when this chat already has <name>, unless it's a fork, which has its
# parent's.
name_offer() {
  local st="$1/.state" want="$3" n=1
  [ -n "${4:-}" ] || [ "$(cat "$st/seen-$2" 2>/dev/null)" != "$want" ] || return 0
  while [ -n "$(others_with "$st" "$2" "$want" seen- rename-)" ]; do
    n=$((n + 1))
    want="$3 · $n"
  done
  printf '%s' "$want"
}

# others_with <state dir> <session id> <name> <kind>...: the files of the given kinds, other chats' only, that hold exactly
# <name>. A kind with no files at all makes grep fail, and the hooks run with pipefail, so its status is ignored.
others_with() {
  local st="$1" sid="$2" name="$3" k
  shift 3
  for k in "$@"; do
    { grep -lxF -- "$name" "$st/$k"* 2>/dev/null || :; } | { grep -vxF -e "$st/$k$sid" || :; }
  done
}

# offer_name <keep> <session id> <track before> <track>: records the offer of <track>'s name when the chat moves to a
# track it wasn't offered: the first time it's bound, or while its title is still the name of the track it was offered
# last. Returns 1 when there's nothing to offer.
offer_name() {
  local st="$1/.state" asked cur want
  [ "$3" != "$4" ] && names_chats "$1" "$4" || return 1
  if [ -f "$st/name-asked-$2" ]; then
    asked=$(cat "$st/name-asked-$2")
    cur=$(cat "$st/seen-$2" 2>/dev/null)
    cur=${cur% · [0-9]*}
    [ "$asked" != "$4" ] && [ "$cur" = "$asked" ] || return 1
  fi
  printf '%s\n' "$4" > "$st/name-asked-$2"
  want=$(name_offer "$1" "$2" "$4")
  [ -n "$want" ] || return 1
  printf '%s\n' "$want" > "$st/rename-$2"
  rm -f "${st:?}/rename-shown-${2:?}"
}

# offer_line <keep> <session id>: the line that offers the chat the name in rename-<session>, saying, when it's
# numbered, which name another chat has: this chat's own when they share it, as a fork does, else the unnumbered one.
offer_line() {
  local st="$1/.state" want base cur
  want=$(cat "$st/rename-$2" 2>/dev/null)
  [ -n "$want" ] || return 0
  base=${want% · [0-9]*}
  cur=$(cat "$st/seen-$2" 2>/dev/null)
  [ -z "$cur" ] || [ -z "$(others_with "$st" "$2" "$cur" seen-)" ] || base=$cur
  if [ "$base" != "$want" ]; then
    printf 'reply rename to name this chat "%s" (another chat has "%s"). Otherwise it keeps its name.' "$want" "$base"
  else
    printf 'reply rename to name this chat "%s" after its track. Otherwise it keeps its name.' "$want"
  fi
}

# name_file <keep> <title>: where trackside remembers the binding of a chat with this title.
name_file() { printf '%s/.state/named-%s' "$1" "$(printf '%s' "$2" | cksum | tr ' ' '-')"; }

# map_name <keep> <title> <track|off>, named_track <keep> <title>.
map_name() { [ -z "$2" ] || printf '%s\n' "$3" > "$(name_file "$1" "$2")"; }
named_track() { [ -z "$2" ] || cat "$(name_file "$1" "$2")" 2>/dev/null || true; }

# starts_clean <keep> <feature>/<track>: true for a track whose CONTEXT.md says each item starts clean, so only
# CONTEXT.md and LESSONS.md carry over from one item to the next.
starts_clean() { grep -qiE '^\*\*Each item starts clean:\*\*[[:space:]]*yes' "$1/$2/CONTEXT.md" 2>/dev/null; }

# names_chats <keep> <feature>/<track>: false for a track whose CONTEXT.md says "**Name chats after the track:** no",
# such as one whose own rules name its chats, so trackside offers its chats no name.
names_chats() { ! grep -qiE '^\*\*Name chats after the track:\*\*[[:space:]]*no' "$1/$2/CONTEXT.md" 2>/dev/null; }

# save_due <state dir> <session id>: true once TRACKSIDE_SAVE_MINUTES (default 15; 0 means always) have passed since
# this chat last saved its track, or when it hasn't saved yet. Each save is a call at the chat's full size, so the
# default trades a quarter hour of work at risk against a save or two an hour. The clock is this chat's own last save:
# another chat editing the same STATE.md, for example to add an Inbox line, says nothing about this chat's work.
save_due() {
  local mins="${TRACKSIDE_SAVE_MINUTES:-15}"
  [[ "$mins" =~ ^[0-9]+$ ]] || mins=15
  [ "$mins" = 0 ] || [ ! -f "$1/saved-$2" ] || [ -n "$(find "$1/saved-$2" -mmin +"$mins" 2>/dev/null)" ]
}

# mark_work <state dir> <session id> <edit|research>: records unsaved work of that kind. Edits can be rebuilt from git
# and the code; research (web pages, searches, subagents) can't.
mark_work() { grep -qx "$3" "$1/dirty-$2" 2>/dev/null || printf '%s\n' "$3" >> "$1/dirty-$2"; }

# A track's unsaved-work note is a folder in .state/, unsaved-<feature>@<track>/, with a file per chat that has work
# STATE.md doesn't have yet. Each file is one line: the date, the session id, "-" while the chat is open or "ended", the
# time in seconds and the kinds of work, comma-separated. Each chat writes and removes only its own file, so chats
# writing at once can't lose each other's lines.
note_dir() {
  local d old f
  d="$1/.state/unsaved-${2%%/*}@${2#*/}"
  # A note from before 0.27.0 is one file for the track; it's split into the folder the first time it's used.
  old="$(stamp_file "$1" "$2").unsaved"
  if [ -f "$old" ] && mkdir -p "$d" 2>/dev/null; then
    awk -F'\t' -v d="$d" '{ s = ($2 ~ /^[A-Za-z0-9._-]+$/) ? $2 : "old-" NR; f = d "/" s
      printf "%s\t%s\t%s\t%s\tedit\n", $1, s, ($4 == "" ? "ended" : $3), ($4 == "" ? 0 : $4) > f; close(f) }' "$old" &&
      rm -f "${old:?}"
  fi
  printf '%s' "$d"
}

# note_set <keep> <track> <session id> <-|ended>: writes or replaces this chat's line.
note_set() {
  local d tmp kinds
  d=$(note_dir "$1" "$2")
  mkdir -p "$d" 2>/dev/null || return 0
  kinds=$(grep -xE 'edit|research' "$1/.state/dirty-$3" 2>/dev/null | sort -u | paste -sd, -)
  tmp=$(mktemp "$(state_tmp "$1")/note.XXXXXX") || return 0
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date +%Y-%m-%d\ %H:%M)" "$3" "$4" "$(date +%s)" "${kinds:-edit}" > "$tmp" && mv "$tmp" "$d/$3"
}

# note_lines <keep> <track> <left|open>: the lines of chats that left work behind (ended, or no turn for a day, after
# which a chat left open is most likely forgotten), or the others.
note_lines() {
  local d
  d=$(note_dir "$1" "$2")
  [ -d "$d" ] || return 0
  find "$d" -type f -exec cat {} + 2>/dev/null |
    awk -F'\t' -v now="$(date +%s)" -v want="$3" '{ left = ($3 == "ended" || now - $4 > 86400) } (want == "left") == left'
}

# note_drop <keep> <track> <session id|left>: removes this chat's line, or with "left" the lines of chats that left work
# behind. The folder goes with its last line.
note_drop() {
  local d s
  d=$(note_dir "$1" "$2")
  [ -d "$d" ] || return 0
  if [ "$3" = left ]; then
    note_lines "$1" "$2" left | cut -f2 | while IFS= read -r s; do
      [[ "$s" =~ ^[A-Za-z0-9._-]+$ ]] && rm -f "${d:?}/$s"
    done
  else
    rm -f "${d:?}/${3:?}"
  fi
  rmdir "$d" 2>/dev/null
  return 0
}

compactions() { local c; c=$(cat "$1/compactions-$2" 2>/dev/null); [[ "$c" =~ ^[0-9]+$ ]] && echo "$c" || echo 0; }

# context_usage <transcript>: "<tokens> <model> <compaction size>" for the main chat, read from the end of its
# transcript: the context its last reply was sent with, its model, and the size at which it last compacted because it was
# full (0 when that isn't in the last 3 MB). Claude Code also compacts a chat left idle for about an hour, from 200K
# tokens up and under the same "auto" trigger (documented; seen 2026-12), which says nothing about where a full one
# does, so an automatic compaction half an hour or more after the last reply isn't counted. Prints nothing when no reply
# is in those 3 MB. Tokens are 0 while the last compaction comes after the last reply: the reply's size is from before
# it, and in real transcripts a /compact writes no reply before the next message. Transcripts reach tens of megabytes,
# and this runs at every message, so it reads only the end, which holds the last reply many times over.
context_usage() {
  [ -f "$1" ] || return 0
  tail -c 3000000 "$1" 2>/dev/null | grep -E '"type":"assistant"|"subtype":"compact_boundary"' |
    jq -R -s -r '[split("\n")[] | fromjson? | select(.isSidechain != true)] as $l
      | ([$l | to_entries[] | select(.value.type == "assistant" and .value.message.usage != null and .value.message.model != "<synthetic>")] | last) as $ae
      | ([$l | to_entries[] | select(.value.subtype == "compact_boundary")] | last) as $be
      | def secs: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
        # since: when the last reply before this point was sent; with no reply known before it, it is taken as idle.
        def idle($since): .timestamp as $at | if $at == null then false elif $since == null then true
          else (try (($at | secs) - ($since | secs) >= 1800) catch true) end;
      (reduce $l[] as $x ({since: null, size: 0};
          if $x.type == "assistant" then (if $x.message.usage != null and $x.message.model != "<synthetic>" then .since = $x.timestamp else . end)
          elif $x.subtype == "compact_boundary" and $x.compactMetadata.trigger == "auto" then
            .since as $since | if ($x | idle($since)) then . else .size = ($x.compactMetadata.preTokens // 0) end
          else . end) | .size) as $full
      | if $ae == null then empty else $ae.value as $a
        | (if $be != null and $be.key > $ae.key then 0
           else ([$a.message.usage | .input_tokens, .cache_read_input_tokens, .cache_creation_input_tokens | numbers] | add // 0) end) as $t
        | "\($t) \($a.message.model | gsub("[^A-Za-z0-9._-]"; "_")) \($full)"
        end' 2>/dev/null
}

# min_window: the smallest context size trackside treats as where a chat compacts, from a compaction it saw or from
# CLAUDE_CODE_AUTO_COMPACT_WINDOW. An automatic compaction far below the windows Claude Code runs with wasn't the window
# filling up, and a window setting that small would have the offer of a fresh chat come almost at once.
min_window=100000

# window_setting <project dir> <model>: the autoCompactWindow in Claude Code's settings for the model, a size or "auto":
# the first of the project's local settings, its shared ones and the user's that has one, where a model's own entry
# comes before the one for every model. Entries go by a model's name without its date or [1m]. Managed settings aren't read.
window_setting() {
  local m="${2%_1m_}" f
  [[ "$m" =~ ^(.+)-[0-9]{8}$ ]] && m=${BASH_REMATCH[1]}
  # Each file ends with a separator JSON can't hold, so one jq call reads them all and a broken one is skipped.
  for f in "$1/.claude/settings.local.json" "$1/.claude/settings.json" "${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}/settings.json"; do
    [ ! -f "$f" ] || { cat "$f"; printf '\036'; }
  done 2>/dev/null | jq -R -s -r --arg m "$m" \
    '[split("\u001e")[] | fromjson? | (.modelSettings[$m].autoCompactWindow? // .autoCompactWindow?) // empty] | first // empty' 2>/dev/null
}

# learn_limit <state dir> <model> <this chat's last compaction size> <tokens> <window setting>: keeps the largest size at
# which a full chat on the model compacted in limit-<model>, with the setting it ran under, since a size from another
# setting says nothing about this one. A chat that is past it shows it was wrong, so it's removed: before 0.30.1 it could
# come from a chat that was only idle.
learn_limit() {
  local old="" set="" size="${3:-}" now="${4:-}"
  read -r old set 2>/dev/null < "$1/limit-$2" || true
  [[ "$old" =~ ^[0-9]+$ ]] && [ "$set" = "$5" ] || old=0
  if [ "$old" -gt 0 ] && [[ "$now" =~ ^[0-9]+$ ]] && [ "$now" -gt "$old" ]; then rm -f "$1/limit-$2"; old=0; fi
  [[ "$size" =~ ^[0-9]+$ ]] && [ "$size" -ge "$min_window" ] && [ "$size" -gt "$old" ] || return 0
  echo "$size${5:+ $5}" > "$1/limit-$2"
}

# compact_point <state dir> <model> <this chat's last compaction size> <tokens> <window setting>: the context size at
# which the chat compacts on its own: CLAUDE_CODE_AUTO_COMPACT_WINDOW when it holds a value Claude Code accepts, else the
# size this chat last compacted at when full, else the largest one seen for the model under the same setting, else the
# setting. A chat's own size comes first because one model runs with windows of different sizes, and sizes seen come
# before the setting because Claude Code caps that at the model's context window. A size the chat has already passed
# isn't where it compacts. Prints nothing until one is known.
compact_point() {
  local w="${CLAUDE_CODE_AUTO_COMPACT_WINDOW:-}" now="${4:-0}" old="" set=""
  [[ "$now" =~ ^[0-9]+$ ]] || now=0
  if [[ "$w" =~ ^[0-9]+$ ]] && [ "$w" -ge "$min_window" ]; then echo "$w"; return; fi
  if [[ "${3:-}" =~ ^[0-9]+$ ]] && [ "$3" -ge "$min_window" ] && [ "$3" -ge "$now" ]; then echo "$3"; return; fi
  read -r old set 2>/dev/null < "$1/limit-$2" || true
  if [[ "$old" =~ ^[0-9]+$ ]] && [ "$set" = "${5:-}" ] && [ "$old" -ge "$now" ]; then echo "$old"; return; fi
  if [[ "${5:-}" =~ ^[0-9]+$ ]] && [ "$5" -ge "$min_window" ]; then echo "$5"; fi
}

# size_due <state dir> <session id> <tokens> <model> <this chat's last compaction size> <window setting>: true once the
# chat has compacted TRACKSIDE_COMPACT_LIMIT times (default 2), or its context has reached TRACKSIDE_OFFER_PERCENT
# (default 90) of where it compacts. After a second compaction the chat works from a summary of a summary, and at 90% a
# reply or two remain before it compacts on its own. COMPACT_LIMIT, the setting's name before 0.27.0, still works.
size_due() {
  local lim="${TRACKSIDE_COMPACT_LIMIT:-${COMPACT_LIMIT:-2}}" pct="${TRACKSIDE_OFFER_PERCENT:-90}" cp
  [[ "$lim" =~ ^[0-9]+$ ]] || lim=2
  [[ "$pct" =~ ^[0-9]+$ ]] || pct=90
  [ "$(compactions "$1" "$2")" -ge "$lim" ] && return 0
  cp=$(compact_point "$1" "$4" "${5:-}" "$3" "${6:-}")
  [[ "$cp" =~ ^[0-9]+$ ]] && [[ "$3" =~ ^[0-9]+$ ]] && [ $(( $3 * 100 )) -ge $(( cp * pct )) ]
}

# chat_messages <transcript>: the main chat's last 20 messages, one JSON object each, {r: USER or ASSISTANT, x: its
# text, cut at 1500 characters}, without tool calls, tool output, summaries, background-task notices or context hooks
# added. That's the recent discussion the judge checks, in about 30K characters at most, which keeps its run on a small
# model cheap.
chat_messages() {
  tail -c 3000000 "$1" 2>/dev/null | jq -R -c 'fromjson?
    | select((.type == "user" or .type == "assistant") and .isSidechain != true and .isMeta != true and .isCompactSummary != true)
    | {r: (if .type == "user" then "USER" else "ASSISTANT" end),
       x: (.message.content | if type == "string" then . else ([.[]? | select(.type == "text") | .text] | join("\n")) end)}
    | select(.x != "" and (.x | test("^<(task-notification|local-command-)") | not)) | .x |= .[0:1500]' 2>/dev/null |
    tail -n 20
}

# sections <file>: one line per "## " heading outside code fences: its name, its line and the last line of its
# section, tab-separated; a heading with no name is named "-", so no field is ever empty.
sections() {
  awk '/^(```|~~~)/ { fence = !fence }
       !fence && /^## / { if (n) print name "\t" s "\t" NR - 1; name = substr($0, 4); sub(/[[:space:]]+$/, "", name)
                          if (name == "") name = "-"; s = NR; n = 1 }
       END { if (n) print name "\t" s "\t" NR }' "$1" 2>/dev/null
}

# section <file> <heading>: the lines under the heading named exactly "## <heading>".
section() {
  local name s e
  while IFS=$'\t' read -r name s e; do
    if [ "$name" = "$2" ]; then sed -n "$((s + 1)),${e}p" "$1"; return 0; fi
  done < <(sections "$1")
  return 0
}

# section_named <file> <name>: the lines under the "## " heading a "Read on start" entry names, as in "`NOTES.md` §
# Summary": the heading named exactly that, else the first one that starts with it, such as "## Summary (read first)".
# Returns 1 when there's none.
section_named() {
  local name s e hit=""
  while IFS=$'\t' read -r name s e; do
    if [ "$name" = "$2" ]; then hit="$s $e"; break; fi
    [ -n "$hit" ] || case "$name" in "$2 "*|"$2("*|"$2:"*) hit="$s $e" ;; esac
  done < <(sections "$1")
  [ -n "$hit" ] || return 1
  sed -n "$(( ${hit% *} + 1 )),${hit#* }p" "$1"
}

# section_line <STATE.md> <heading>: the first entry under "## <heading>", skipping comments and blank lines, cut at 140
# characters so it fits one line of the track listing.
section_line() {
  section "$1" "$2" | awk '$0 !~ /^[[:space:]]*(<!--.*-->)?[[:space:]]*$/ { sub(/^[[:space:]]*[-*][[:space:]]*/, ""); print; exit }' | cut -c1-140
}

current_line() { section_line "$1" Current; }

# inbox_lines <STATE.md>: the entries under its Inbox heading, without comments and blank lines.
inbox_lines() { section "$1" Inbox | grep -vE '^[[:space:]]*(<!--.*-->)?[[:space:]]*$'; return 0; }

# inbox_seen <keep> <session id> <track>: records the Inbox as the chat saw it, at a reload, a bind and its own saves,
# after a line with STATE.md's checksum then.
inbox_seen() { { cksum < "$1/$3/STATE.md"; inbox_lines "$1/$3/STATE.md"; } > "$1/.state/inbox-$2" 2>/dev/null; return 0; }

# inbox_new <keep> <session id> <track>: the Inbox entries added since the chat last saw it, which then count as seen.
# The Inbox is read only when STATE.md's checksum changed since; its time can't tell, being in whole seconds.
inbox_new() {
  local f="$1/.state/inbox-$2" s="$1/$3/STATE.md" now sum
  [ -f "$f" ] || return 0
  sum=$(cksum < "$s" 2>/dev/null)
  [ "$sum" != "$(head -1 "$f")" ] || return 0
  now=$(inbox_lines "$s")
  printf '%s\n' "$now" | { grep -vxF -f <(tail -n +2 "$f") || :; } | { grep . || :; }
  { printf '%s\n' "$sum"; printf '%s\n' "$now"; } > "$f"
  return 0
}

# age_days <file>: whole days since the file last changed.
age_days() {
  local m
  m=$(date -r "$1" +%s 2>/dev/null) || { echo 0; return; }
  echo $(( ($(date +%s) - m) / 86400 ))
}

# goal_line <CONTEXT.md>: the text of its **Goal:** line, unless that's still the template's placeholder, cut like
# section_line.
goal_line() {
  sed -n 's/^\*\*Goal:\*\*[[:space:]]*//p' "$1" 2>/dev/null | head -1 | grep -v '^<' | cut -c1-140
}

# track_rows <keep>: one line per track: feature, track, current work (or its goal when nothing is in flight,
# so a new chat can still tell what the track is for), last update, days since.
track_rows() {
  local f t s work goal
  for f in $(list_features "$1"); do
    for t in $(list_tracks "$1" "$f"); do
      s="$1/$f/$t/STATE.md"
      work=$(current_line "$s" | tr '\t' ' ')
      if [[ "$(printf '%s' "$work" | tr 'A-Z' 'a-z')" =~ ^((ticket:[[:space:]]*)?none([^a-z]|$)|$) ]]; then
        goal=$(goal_line "$1/$f/$t/CONTEXT.md" | tr '\t' ' ')
        [ -n "$goal" ] && work="Goal: $goal"
      fi
      # Empty fields are written as "-": two tabs in a row would read as one, shifting the fields after them.
      printf '%s\t%s\t%s\t%s\t%s\n' "$f" "$t" "${work:--}" "$(date -r "$s" +%Y-%m-%d 2>/dev/null || echo -)" "$(age_days "$s")"
    done
  done
}

# listed <file> <label>: the backticked entries after "**<label>:**", on its line and the list under it.
listed() {
  awk -v l="**$2:**" 'index($0, l) { c = 1; print; next } c && /^[[:space:]]*-/ { print; next } { c = 0 }' "$1" 2>/dev/null \
    | grep -oE '`[^`]+`' | tr -d '`'
}

# listed_at <file> <label> <base> <kind>: listed's entries, one per line as "<entry>\t<section>\t<base>\t<kind>", where
# <section> is the heading an entry names after it, as in "`NOTES.md` § Summary", or "-".
listed_at() {
  awk -v l="**$2:**" 'index($0, l) { c = 1; print; next } c && /^[[:space:]]*-/ { print; next } { c = 0 }' "$1" 2>/dev/null |
    awk -v base="$3" -v kind="$4" '{
      line = $0
      while (match(line, /`[^`]+`/)) {
        p = substr(line, RSTART + 1, RLENGTH - 2); line = substr(line, RSTART + RLENGTH); sect = "-"
        if (match(line, /^[ \t]*§[ \t]*/)) {
          rest = substr(line, RLENGTH + 1); sub(/[(;,`].*/, "", rest); sub(/[ \t]+$/, "", rest)
          if (rest != "") sect = rest
        }
        print p "\t" sect "\t" base "\t" kind
      }
    }'
}

# source_docs <keep> <feature>: the feature's source docs that exist, and its DECISIONS.md, relative to $root.
source_docs() {
  local p
  {
    listed "$1/$2/FEATURE.md" "Source docs" | while IFS= read -r p; do
      case "$p" in *'<'*|*'*'*|*' '*) continue ;; esac
      [ -f "$root/$p" ] && printf '%s\n' "$p"
    done
    [ ! -f "$1/$2/DECISIONS.md" ] || printf '%s/%s/DECISIONS.md\n' "${1#"$root"/}" "$2"
  } | awk 'NF && !seen[$0]++'
}

# ids_in <file>...: the IDs, such as AD-28 or CP-041, that the files mention.
ids_in() { cat "$@" 2>/dev/null | grep -oE '[A-Z]+-[0-9]+' | sort -u; }

# doc_index <file> <scratch dir>: "f<TAB>-<TAB><checksum>" for the whole file and, for Markdown, one line per
# heading section ("s<TAB><heading><TAB><checksum>") and per ID it defines ("a<TAB><ID><TAB><checksum>"). A
# section runs to the next heading of any level, so an edit shows up only in the section it's in.
doc_index() {
  local d
  printf 'f\t-\t%s\n' "$(cksum < "$1" | tr ' ' '-')"
  case "$1" in *.md|*.markdown) ;; *) return 0 ;; esac
  d=$(mktemp -d "$2/idx.XXXXXX") || return 0
  LC_ALL=C awk -v d="$d" '
    function section(k) { if (out) close(out); n++; out = sprintf("%s/%06d", d, n); printf "%06d\ts\t%s\n", n, k > (d "/keys") }
    BEGIN { section("(before the first heading)") }
    /^(```|~~~)/ { fence = !fence }
    !fence && /^#+[ \t]/ {
      k = $0; sub(/^#+[ \t]+/, "", k); sub(/[ \t]+#*[ \t]*$/, "", k); gsub(/\t/, " ", k)
      if (++seen[k] > 1) k = k " (" seen[k] ")"
      section(k)
      if (match(k, /[A-Z]+-[0-9]+/)) printf "%06d\ta\t%s\n", n, substr(k, RSTART, RLENGTH) > (d "/keys")
    }
    { print > out }
    !fence && /^\|[ \t]*\**[A-Z]+-[0-9]+/ && match($0, /[A-Z]+-[0-9]+/) {
      id = substr($0, RSTART, RLENGTH); f = d "/a_" id
      print >> f; close(f)
      if (!(id in ids)) { ids[id]; printf "a_%s\ta\t%s\n", id, id > (d "/keys") }
    }' "$1"
  awk 'NR == FNR { sum[$3] = $1 "-" $2; next } { split($0, p, "\t"); print p[2] "\t" p[3] "\t" sum[p[1]] }' \
    <(cd "$d" && cksum [0-9]* a_* 2>/dev/null) "$d/keys"
  rm -r "${d:?}"
}

# repos_of <FEATURE.md>: the folders on its "Repos:" line, one per comma-separated entry, or "." for the project root
# when there's no such line. An entry is its first word, so a note after it, such as "docs (the local dev docs)", isn't
# part of the folder. "none" or "-" means the feature has no repos.
repos_of() {
  local line
  line=$(grep -m1 -iE '^[-*[:space:]]*(\*\*)?repos:' "$1" 2>/dev/null \
    | sed -E 's/^[^:]*:[[:space:]]*(\*\*)?[[:space:]]*//; s/`//g; s/\([^)]*\)//g')
  [ -n "$line" ] || line="."
  printf '%s\n' "$line" | tr ',' '\n' | awk '{ sub(/\/+$/, "", $1) } $1 != "" && tolower($1) != "none" && $1 != "-" { print $1 }'
}

# The reload. Claude Code caps each hook's output at 10,000 characters, measured hook by hook, so the
# reload is two outputs: load.sh's messages with FEATURE.md and CONTEXT.md, and load-state.sh's STATE.md, with
# LESSONS.md after it on a track whose items start clean. Each part stays under reload_budget, counted in bytes (never
# fewer than characters); cuts fall at line ends, and a file that doesn't fit loses whole sections, which are named.
hook_limit=10000
# The budgets count the files' sections; the 700 bytes left are for what they don't count: each file's title line, the
# notes on what was left out and the line that introduces the state.
reload_budget=$(( hook_limit - 700 ))
# An output still over cut_over is cut to cut_to, which leaves room for the line that says so.
cut_over=$(( hook_limit - 200 ))
cut_to=$(( hook_limit - 400 ))
# The room a section cut short keeps for the line that says so.
cut_note=200
# list_floor: the room each section STATE.md always loads keeps from the ones before it: enough for its first lines,
# which hold its point.
list_floor=1000

_emit_add() { o+="$1"$'\n'; }

# emit_file <title> <file> <budget> [sections that always load, most important first...]: the file under a
# "=== <title> ===" line, whole when it fits the budget. Otherwise the listed sections come first, in the order given,
# each in the room the ones before it left, so when they don't all fit, the last ones are cut short at a line end and
# the first ones never are. The other sections follow in file order while they fit, and a line names the ones left out.
# Sections print in the file's order.
emit_file() {
  local title="$1" f="$2" b="$3" o="" i j k n used size pre left want name s e room reserve later
  local -a names starts ends inc pick
  shift 3
  _emit_add ""
  if [ ! -f "$f" ]; then _emit_add "=== $title: missing ($(rel "$f")) ==="; printf '%s' "$o"; return; fi
  _emit_add "=== $title ($(rel "$f")) ==="
  if [ "$(wc -c < "$f" | tr -d ' ')" -le "$b" ]; then _emit_add "$(cat "$f")"; printf '%s' "$o"; return; fi
  names=(); starts=(); ends=(); inc=()
  while IFS=$'\t' read -r name s e; do
    [ -n "$name" ] || continue
    names+=("$name"); starts+=("$s"); ends+=("$e"); inc+=(0)
  done < <(sections "$f")
  n=${#names[@]}
  if [ "$n" -eq 0 ]; then
    _emit_add "$(lines_within "$(( b > 0 ? b : 0 ))" < "$f")"
    _emit_add "[Cut to stay under the hook output limit: read $(rel "$f") for the rest.]"
    printf '%s' "$o"; return
  fi
  pre=""
  [ "${starts[0]}" -gt 1 ] && pre=$(sed -n "1,$(( starts[0] - 1 ))p" "$f")
  used=$(bytes "$pre")
  # inc: 0 leaves the section out, -1 loads all of it, and a positive number loads that many bytes of it.
  pick=()
  for want in "$@"; do
    for ((i = 0; i < n; i++)); do [ "${names[$i]}" != "$want" ] || pick+=("$i"); done
  done
  # Each listed section leaves the ones after it room for their first list_floor bytes, so a long one can't push the
  # next out entirely. An empty section always loads, and is never reported as cut.
  for ((k = 0; k < ${#pick[@]}; k++)); do
    i=${pick[$k]}
    [ "${inc[$i]}" = 0 ] || continue
    size=$(sed -n "${starts[$i]},${ends[$i]}p" "$f" | wc -c)
    # Not grep -q: it stops at the first match, sed then fails on the closed pipe, and with pipefail a long section would
    # count as empty.
    if ! sed -n "$(( starts[i] + 1 )),${ends[$i]}p" "$f" | grep -vE '^[[:space:]]*(<!--.*-->)?[[:space:]]*$' >/dev/null; then
      inc[$i]=-1
      used=$(( used + size ))
      continue
    fi
    reserve=0
    for ((j = k + 1; j < ${#pick[@]}; j++)); do
      later=$(sed -n "${starts[${pick[$j]}]},${ends[${pick[$j]}]}p" "$f" | wc -c)
      reserve=$(( reserve + (later < list_floor ? later : list_floor) ))
    done
    if [ $(( used + size + reserve )) -le "$b" ]; then
      inc[$i]=-1
      used=$(( used + size ))
    else
      room=$(( b - used - reserve - cut_note ))
      inc[$i]=$(( room > 1 ? room : 1 ))
      used=$(( used + inc[i] + cut_note ))
    fi
  done
  for ((i = 0; i < n; i++)); do
    [ "${inc[$i]}" = 0 ] || continue
    size=$(sed -n "${starts[$i]},${ends[$i]}p" "$f" | wc -c)
    if [ $(( used + size )) -le "$b" ]; then
      inc[$i]=-1
      used=$(( used + size ))
    fi
  done
  [ -n "$pre" ] && _emit_add "$pre"
  left=""
  for ((i = 0; i < n; i++)); do
    if [ "${inc[$i]}" = -1 ]; then
      _emit_add "$(sed -n "${starts[$i]},${ends[$i]}p" "$f")"
    elif [ "${inc[$i]}" -gt 0 ]; then
      _emit_add "$(sed -n "${starts[$i]},${ends[$i]}p" "$f" | lines_within "${inc[$i]}")"
      _emit_add "[Cut short to stay under the hook output limit: ${names[$i]}. Read $(rel "$f") for the rest of it.]"
    else
      left="${left:+$left, }${names[$i]}"
    fi
  done
  [ -n "$left" ] && _emit_add "[Not loaded, to stay under the hook output limit: $left. Read $(rel "$f") for them.]"
  printf '%s' "$o"
}

# fsize <file>: its size in bytes, 0 when it's missing.
fsize() { if [ -f "$1" ]; then wc -c < "$1" | tr -d ' '; else echo 0; fi; }

# reload_files <keep> <track> <room>: FEATURE.md and CONTEXT.md for the first reload output, in <room> bytes. When
# both don't fit, FEATURE.md gets what CONTEXT.md leaves, but never less than half.
reload_files() {
  local fdir="$1/${2%%/*}" tdir="$1/$2" room="$3" fb a
  fb=$room
  if [ $(( $(fsize "$fdir/FEATURE.md") + $(fsize "$tdir/CONTEXT.md") )) -gt "$room" ]; then
    fb=$(( room - $(fsize "$tdir/CONTEXT.md") ))
    [ "$fb" -ge $(( room / 2 )) ] || fb=$(( room / 2 ))
  fi
  a=$(emit_file "FEATURE.md" "$fdir/FEATURE.md" "$fb")
  printf '%s\n' "$a"
  emit_file "CONTEXT.md" "$tdir/CONTEXT.md" $(( room - $(bytes "$a") - 100 ))
}

# reload_state <keep> <track>: the second reload output: STATE.md, whose Current and Next step always load, and then its
# Inbox, cut short if it has to be; the room LESSONS.md needs, up to half, is held back from STATE.md's budget.
reload_state() {
  local tdir="$1/$2" last held=0 o
  last="$tdir/STATE.md"
  if starts_clean "$1" "$2" && [ -f "$tdir/LESSONS.md" ]; then
    last="$tdir/LESSONS.md"
    held=$(fsize "$last")
    [ "$held" -le $(( reload_budget / 2 )) ] || held=$(( reload_budget / 2 ))
  fi
  o="The state of $2, the track this chat is on:"$'\n'
  o+="$(emit_file "STATE.md" "$tdir/STATE.md" $(( reload_budget - 200 - held )) "Current" "Next step" "Inbox")"$'\n'
  [ "$last" = "$tdir/STATE.md" ] || o+="$(emit_file "LESSONS.md" "$last" $(( reload_budget - $(bytes "$o") - 100 )))"$'\n'
  if [ "$(bytes "$o")" -gt "$cut_over" ]; then
    o="$(printf '%s' "$o" | lines_within "$cut_to")"$'\n'"[Cut to stay under the hook output limit: read $(rel "$last") in full.]"
  fi
  printf '%s' "$o"
}

# The stamp is local runtime state: it describes this machine's checkouts, so it stays out of git.
stamp_file() { printf '%s/.state/stamp-%s@%s' "$1" "${2%%/*}" "${2#*/}"; }

# track_records <keep> <feature>/<track>: the records trackside keeps for a track in .state/, by name: its git and docs
# stamps, its unsaved-work note, its deep review's record and its check's cache. Renaming a track moves them and closing
# it removes them, so a track made later under the same name starts with none.
track_records() {
  local k="${2%%/*}@${2#*/}" x
  for x in "stamp-$k" "stamp-$k.docs" "stamp-$k.unsaved" "unsaved-$k" "deep-$k" "deep-$k.started" \
    "audit-$k" "audit-$k.told" "audit-$k.raised"; do
    [ ! -e "$1/.state/$x" ] || printf '%s\n' "$x"
  done
}

# here_script <script> <args>...: runs one of trackside's scripts for the project folder the chat started in, from the
# folder it works in, so the script finds a trackside folder above the project folder the same way and prints paths as
# the agent reads them. Needs $proj and $cwd.
here_script() { local s="$1"; shift; (cd "${cwd:-$proj}" 2>/dev/null; bash "$ts_scripts/$s" "$proj" "$@" 2>/dev/null); }

# reload_rules <keep> <track>: the rules every chat on a track is told first. They're the fixed part of reload_head,
# so the check can size the track's files against them.
reload_rules() {
  local o="" fdir="$1/${2%%/*}" tdir="$1/$2" b="$2" keep="$1"
  _emit_add "Active track: $b (a new chat starts it with /trackside:start $b). Its files: $(rel "$fdir")/FEATURE.md, plus CONTEXT.md, STATE.md and NOTES.md in $(rel "$tdir")/."
  _emit_add "The user may call a track a workspace; /trackside:current shows this one."
  _emit_add "STATE.md is the handoff for the next chat and must stay current. Record each decision as soon as it's made, with the options rejected and why, where FEATURE.md says decisions go. Write down only what a new chat couldn't get from the code, git, the docs or a command: no copied file contents, diffs or test output; point to them instead."
  _emit_add "Keep trackside's bookkeeping out of your replies: update STATE.md before you write a reply, not after it, in one edit (one Edit call or one script), never a series of small ones, since every call re-reads the whole chat; and don't tell the user about saves, fixes the automatic check asked for, or commits of the trackside folder. Mention trackside only when the user has to decide something, in a line before the rest of your reply, never after a question you ask."
  [ -z "$(source_docs "$keep" "${b%%/*}")" ] || _emit_add "The source docs FEATURE.md lists are the source of truth: before you state, decide or change anything they cover, read it with the trackside lookup skill (/trackside:lookup <ID or heading words>), which prints the exact text, instead of trusting what STATE.md says, and cite what you use by ID (such as AD-28) or heading."
  printf '%s' "$o"
}

# report_floor: the least room the repos' report keeps, for its first lines, which say whether the source docs and the
# repos changed at all.
report_floor=600

# files_room <keep> <track>: the room the reload's first output leaves for FEATURE.md and CONTEXT.md once the rules and
# the shortest repos' report are in. The check's list and a due review come on top, rarely, and then take room from the
# report first.
files_room() { echo $(( reload_budget - $(bytes "$(reload_rules "$1" "$2")") - report_floor - 200 )); }

# reload_head <keep> <session id> <track> <how> <cwd> [room]: what trackside tells a chat that starts on a track or is
# bound to one, before the track's files. <how> is the SessionStart source (startup, resume, clear, compact or fork),
# bind for a chat the start skill binds, or move for one the save skill moves with its work, which is saving, perhaps
# right before a clear, so it isn't asked to read more or start a review. Every way onto a track gets this, so what a
# chat is told doesn't depend on how it got there. It also takes up the track's unsaved-work note for the chat: the gap
# it's asked to fill is recorded in gap-<session>, with the chats it fills in for, so its next save clears their lines
# and no others, and its own line at a resume makes its save owed again. With <room>, in bytes, the repos' report is cut
# to what's left of it, so the track's files, which the reload prints after this, keep their room. Needs $root, $proj
# and $worktree.
reload_head() {
  local keep="$1" sid="$2" b="$3" how="$4" cwd="$5" room="${6:-}" st="$1/.state" o="" left open when kinds issues report due tail
  o=$(reload_rules "$keep" "$b")$'\n'
  if [ -z "$worktree" ]; then
    if [ -f "$st/dirty-$sid" ] && [ -f "$(note_dir "$keep" "$b")/$sid" ]; then
      note_set "$keep" "$b" "$sid" -
      touch "$st/owed-$sid"
    fi
    left=$(note_lines "$keep" "$b" left | awk -F'\t' -v s="$sid" '$2 != s')
    open=$(note_lines "$keep" "$b" open | awk -F'\t' -v s="$sid" '$2 != s')
    if [ -n "$left" ]; then
      when=$(printf '%s\n' "$left" | cut -f1 | sort | tail -1)
      kinds=",$(printf '%s\n' "$left" | cut -f5 | paste -sd, -),"
      if [[ "$kinds" == *,edit,* ]]; then
        _emit_add "The last chat on this track left off on $when with edits STATE.md doesn't have yet. Before your first reply, update its Current and Next step from what changed (below) and the code, marking those lines [assumed], and tell the user in one line that you filled in work the last chat left unsaved."
      fi
      if [[ "$kinds" == *,research,* ]]; then
        _emit_add "The last chat on this track also did research after its last save, such as web searches, pages or subagents, that STATE.md doesn't have and the code can't show. Don't fill it in: tell the user in one line that the research the last chat did before $when wasn't saved."
      fi
      printf '%s\n' "$left" | cut -f2 > "$st/gap-$sid"
    fi
    [ -z "$open" ] || _emit_add "Another chat on this track, still open, has work STATE.md doesn't have yet (its last turn ended $(printf '%s\n' "$open" | cut -f1 | sort | tail -1)). It saves that work itself, so don't fill it in from here."
  fi
  ! starts_clean "$keep" "$b" || _emit_add "Each item on this track starts clean: only CONTEXT.md and LESSONS.md carry over from one item to the next. LESSONS.md says how to finish an item."
  [ -z "$worktree" ] || _emit_add "This chat runs in a Claude Code worktree, and Claude Code blocks edits to the main checkout, where $(rel "$keep")/ is. So this chat can read the track but can't update STATE.md, and isn't asked to. Say so in your first reply, so the user knows this chat's work won't reach the track."
  if [ "$how" = compact ]; then
    if [ -f "$st/compacting-$sid" ]; then
      _emit_add "This chat was just compacted for /trackside:fresh; the track's files reloaded with this are authoritative over the summary."
    else
      _emit_add "This chat has been compacted $(compactions "$st" "$sid") time(s); the track's files reloaded with this are authoritative over the summary."
    fi
    # Right after a compaction the context is at its smallest, so a save costs the least it ever will in this chat, and
    # the summary is the last place this session's recent decisions still exist. The request also comes with the next
    # message (owed): in live runs (2026-11), agents answered that message without acting on the reload's request alone.
    if [ -f "$st/dirty-$sid" ] && [ -z "$worktree" ]; then
      touch "$st/owed-$sid"
      _emit_add "This chat has work STATE.md doesn't have yet. Before your first reply, update its Current and Next step in one edit, from the summary and the code, and record any decision or ruled-out option the summary holds that the track doesn't, without mentioning it."
    fi
  fi
  case "$how" in
    resume|move) ;;
    compact) _emit_add "Re-read the files FEATURE.md and CONTEXT.md list under \"Read on start\"; the summary may have dropped them." ;;
    *) _emit_add "Before your first reply, read the files FEATURE.md and CONTEXT.md list under \"Read on start\"." ;;
  esac
  # A busy repo's commit list adds little past its first lines, so the report keeps at most 25 of them; the source
  # docs come first in it.
  report=$(here_script freshness.sh "$b" "$cwd" | head -n 25)
  tail=""
  if [ -z "$worktree" ]; then
    issues=$(here_script audit.sh "$b" start)
    [ -z "$issues" ] || tail+=$'\n'"trackside's check of this track:"$'\n'"$issues"$'\n'"Fix the ones that only move or de-duplicate text, or fill in what's missing, in your first save. Mention the ones that need the user once in this chat, at a natural pause, never before answering what they asked."$'\n'
    # The deep review starts only with a chat, never at a compaction or resume, so its questions don't land mid-task.
    # Its handling is spelled out here rather than left to the review's own "Next:" line: that line is the reviewer's
    # output, which the chat reads as data, and in live runs (2026-11) it didn't act on it.
    case "$how" in
      startup|clear|bind)
        due=$(here_script audit.sh "$b" due)
        [ "$due" != due ] || tail+=$'\n'"trackside's periodic review of this track is due. Start the trackside audit skill for $b now, without waiting for the user; it runs in the background on a cheaper model and reads only. When its list comes back, apply the lossless items; write the others to the track's review-<date>.md (or \"Nothing needs the user.\"; writing the file marks the review as handled), with an Inbox line pointing to it when it has items; then, at a natural pause, settle the other items with the user in the chat, never by pointing to the file: first confirm what the files, git or gh can, so each line states facts; list the changes in plain words, one line each saying what you'd change and why, and ask once whether to apply them all or which to skip; ask a choice only the user can make, such as moving notes to another track, as its own question with your recommendation. Apply what they approve, and keep in the file, with its Inbox line, only what they postpone, adding \"until YYYY-MM-DD\" to that line when they put it off to a date."$'\n' ;;
    esac
  fi
  if [ -n "$room" ]; then
    room=$(( room - $(bytes "$o") - $(bytes "$tail") - 200 ))
    [ "$room" -ge "$report_floor" ] || room=$report_floor
    if [ "$(bytes "$report")" -gt "$room" ]; then
      report="$(printf '%s\n' "$report" | lines_within "$room")"$'\n'"[The rest of this report is left out, to keep the track's files in the reload.]"
    fi
  fi
  _emit_add ""
  _emit_add "$report"
  [ -z "$tail" ] || _emit_add "${tail%$'\n'}"
  printf '%s' "$o"
}

# worktree_root <root> <cwd>: the Claude Code worktree (under .claude/worktrees/) a session works in, if any.
worktree_root() {
  local rest
  case "$2" in
    "$1"/.claude/worktrees/?*)
      rest="${2#"$1"/.claude/worktrees/}"
      printf '%s/.claude/worktrees/%s' "$1" "${rest%%/*}" ;;
  esac
}

# repo_dir <root> <repo> <worktree>: where to read a repo listed in FEATURE.md. In a worktree session the
# project's own repo (".") is read in the worktree, since that's the checkout being edited.
repo_dir() {
  if [ "$2" = "." ]; then printf '%s' "${3:-$1}"; else printf '%s/%s' "$1" "$2"; fi
}

# commit_keep <keep> [message]: commits everything in the trackside folder when it has its own git history, by default
# with a message naming every track that changed, since other chats' and the user's edits may be in the same commit.
# It's trackside's own bookkeeping, so the user's signing and commit hooks, meant for their work, don't run: a signing
# prompt or a slow hook would stall every turn.
commit_keep() {
  local msg="${2:-}"
  [ -d "$1/.git" ] && [ -n "$(git -C "$1" status --porcelain 2>/dev/null)" ] || return 0
  git -C "$1" add -A >/dev/null 2>&1 || return 0
  [ -n "$msg" ] || msg="save: $(git -C "$1" diff --cached --name-only 2>/dev/null | awk -F/ '{ print (NF > 2 ? $1 "/" $2 : $1) }' | sort -u | paste -sd, - | sed 's/,/, /g')"
  git -C "$1" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit --no-verify -q -m "$msg" >/dev/null 2>&1
  return 0
}

# repo_status <dir>: git status of a repo, leaving out trackside's own folder, which isn't project work even when
# it sits inside the project's repo.
repo_status() { git -C "$1" status --porcelain -- ':(exclude).trackside' 2>/dev/null; }

# changes_fingerprint <dir>: changes when tracked changes or the list of untracked files changes, not only
# the number of files. Untracked contents aren't hashed, so a large untracked file can't slow the hooks;
# untracked_newer covers rewrites of those.
changes_fingerprint() {
  { repo_status "$1"; git -C "$1" diff HEAD -- ':(exclude).trackside' 2>/dev/null; } | git hash-object --stdin 2>/dev/null
}

# untracked_newer <dir> <file>: the first untracked file modified after <file>, if any.
untracked_newer() {
  git -C "$1" ls-files --others --exclude-standard -z -- ':(exclude).trackside' 2>/dev/null \
    | (cd "$1" && xargs -0 sh -c '[ "$#" -gt 0 ] || exit 0; find "$@" -prune -newer "$0" -print' "$2" 2>/dev/null) | head -1
}

# lines_within <bytes>: copy whole lines from stdin while they fit, so a cut never splits a character.
lines_within() { LC_ALL=C awk -v b="$1" '{ n += length($0) + 1; if (n > b) exit; print }'; }

bytes() { printf '%s' "$1" | wc -c | tr -d ' '; }

# Checks before review. A track's CONTEXT.md can list, under "**Checks before review:**", the repos whose code reviews
# wait for them and the skills that must have run on a branch first, such as a pre-PR check:
#   - organizer-next
#   - skill: fintech-ai:pre-pr
# review_checks <CONTEXT.md>: "repo<TAB><name>" or "skill<TAB><name>", one per entry. An entry is its first word, so bold,
# backticks and a note after it, the ways such lists get written, don't change what it names.
review_checks() {
  awk '
    /^[[:space:]]*(#+[[:space:]]+)?(\*\*)?[Cc]hecks before review/ { on = 1; next }
    on && /^[[:space:]]*[-*][[:space:]]/ {
      l = $0; sub(/^[[:space:]]*[-*][[:space:]]+/, "", l); gsub(/[`*]/, "", l)
      k = l; v = ""
      i = index(l, ":"); if (i) { k = substr(l, 1, i - 1); v = substr(l, i + 1) }
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", k); gsub(/^[[:space:]]+/, "", v)
      if (tolower(k) == "skill") { split(v, w, /[[:space:]]+/); if (w[1] != "") print "skill\t" w[1] }
      else { split(k, w, /[[:space:]]+/); if (w[1] != "") print "repo\t" w[1] }
      next
    }
    on && NF { on = 0 }' "$1" 2>/dev/null
}

# checkout_of <path>: "<top level><TAB><repo name>" for the git checkout a path is in. A repo is named by the folder of
# its main checkout, so its worktrees, wherever they are, have the same name.
checkout_of() {
  local d="$1" top common
  [ -d "$d" ] || d=$(dirname "$d")
  top=$(git -C "$d" rev-parse --show-toplevel 2>/dev/null) || return 1
  common=$(git -C "$d" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
  [ "${common%/.git}" != "$common" ] || return 1
  common=${common%/.git}
  printf '%s\t%s\n' "$(canon "$top")" "${common##*/}"
}

# checkouts_in <text> <repo names, one per line>: the checkouts of those repos the text names a path in, once each. A
# path is absolute, bare or in quotes or backticks (where it may hold spaces), taken without a trailing :line, #anchor
# or punctuation. Only the first 50 paths are looked at: each costs a git call or two, about 40 ms (measured 2026-12-23),
# and the hook has 10 s. On Windows, C:\dir and C:/dir are read as /c/dir first.
checkouts_in() {
  local p text="$1"
  [ -z "$on_windows" ] || text=$(printf '%s\n' "$1" | sed -E 's#(^|[^A-Za-z0-9])([A-Za-z]):[\\/]+#\1/\L\2\E/#g; s#\\+#/#g')
  { printf '%s\n' "$text" | grep -oE '`/[^`]+`|"/[^"]+"' | sed -E 's/^[`"]//; s/[`"]$//'
    printf '%s\n' "$text" | grep -oE '/[^][[:space:]"'"'"'`<>(){}|,;*]+'; } \
    | sed -E 's/#.*$//; s/[.:!?]+$//; s/(:[0-9]+)+$//; s/[.:!?]+$//' | awk 'NF && !seen[$0]++' | head -n 50 \
    | while IFS= read -r p; do [ -e "$p" ] && checkout_of "$p"; done \
    | names="$2" awk -F'\t' 'BEGIN { n = split(ENVIRON["names"], a, "\n"); for (i = 1; i <= n; i++) want[a[i]] } ($2 in want) && !seen[$1]++'
}

# review_targets <text> <repo names>: the commits under review, "<top level><TAB><repo><TAB><commit>": each checkout of
# a listed repo the text names a path in, when the text also names that checkout's commit. A checkout whose commit is
# an earlier commit of another one named in the same repo is the base, so it isn't under review.
review_targets() {
  local ids rows="" top name head id t n h base
  ids=$(printf '%s\n' "$1" | grep -oiwE '[0-9a-f]{7,40}' | tr '[:upper:]' '[:lower:]' | awk '!seen[$0]++')
  [ -n "$ids" ] || return 0
  while IFS=$'\t' read -r top name; do
    [ -n "$top" ] || continue
    head=$(git -C "$top" rev-parse HEAD 2>/dev/null) || continue
    while IFS= read -r id; do
      [ "${head#"$id"}" = "$head" ] || { rows="$rows$top	$name	$head"$'\n'; break; }
    done <<<"$ids"
  done <<<"$(checkouts_in "$1" "$2")"
  while IFS=$'\t' read -r top name head; do
    [ -n "$top" ] || continue
    base=""
    while IFS=$'\t' read -r t n h; do
      [ -n "$t" ] && [ "$n" = "$name" ] && [ "$h" != "$head" ] \
        && git -C "$top" merge-base --is-ancestor "$head" "$h" 2>/dev/null && { base=1; break; }
    done <<<"$rows"
    [ -n "$base" ] || printf '%s\t%s\t%s\n' "$top" "$name" "$head"
  done <<<"$rows"
}

# branch_at <checkout>: its branch, or for a detached checkout the first branch at its commit.
branch_at() {
  git -C "$1" symbolic-ref -q --short HEAD 2>/dev/null \
    || git -C "$1" for-each-ref --points-at HEAD --format='%(refname:short)' refs/heads 2>/dev/null | head -n 1
}

# The skills that ran, one line each: commit, "skill:<name>", branch, time, checkout. Recorded when a run starts:
# when its Skill call has run, or when a review brief that runs it starts.
ledger() { printf '%s/.state/checks' "$1"; }
ledger_add() {
  local sha br
  sha=$(git -C "$2" rev-parse HEAD 2>/dev/null) || return 1
  br=$(branch_at "$2")
  printf '%s\t%s\t%s\t%s\t%s\n' "$sha" "$3" "${br:--}" "$(date +%s)" "$2" >> "$(ledger "$1")"
}

# skill_ran <keep> <checkout> <skill>: the skill ran on the checkout's commit, or on an earlier commit of the same
# branch: it's the first pass, and the passes after it are reviews. The branch has to match, since a merged branch's
# commits are also earlier commits of every branch made from it later.
skill_ran() {
  local head br sha c b
  head=$(git -C "$2" rev-parse HEAD 2>/dev/null) || return 1
  [ -f "$(ledger "$1")" ] || return 1
  br=$(branch_at "$2")
  while IFS=$'\t' read -r sha c b _; do
    [ "$c" = "skill:$3" ] || continue
    [ "$sha" = "$head" ] && return 0
    [ -n "$br" ] && [ "$b" = "$br" ] && git -C "$2" merge-base --is-ancestor "$sha" "$head" 2>/dev/null && return 0
  done < "$(ledger "$1")"
  return 1
}

# runs_skill <text> <skill>: a sentence of the text tells the reader to run the skill: it names the skill, by its full
# name or as "<name> skill", with run, invoke, use or start, and has no negation. Most briefs that name pre-pr say not
# to use it, so naming it isn't enough.
runs_skill() {
  local s short
  s=$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]'); short="${s##*:}"
  printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]' | tr -d '`*' | tr '\n' ' ' | sed 's/[.;!?] /\
/g' | awk -v s="$s" -v sk="$short skill" '
    (index($0, s) || index($0, sk)) && /(^|[^a-z])(run|invok|using|start|use([^a-z]|$))/ \
      && !/(^|[^a-z])(not|never|without|no)([^a-z]|$)|n('"'"'|’)t([^a-z]|$)/ { found = 1 }
    END { exit !found }'
}
