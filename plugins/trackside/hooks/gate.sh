#!/usr/bin/env bash
# PreToolUse (Agent|Task) and PostToolUse (Skill): on a track whose CONTEXT.md lists "Checks before review", a reviewer subagent starts
# only once the commit it reviews is ready: nothing uncommitted in its checkout, and each listed skill run on its
# branch. It holds only when it's sure which commit is under review; when it isn't, it says nothing. A listed skill is
# recorded once its Skill call has run, so a call that's refused or names no real skill doesn't count (.state/checks).
input=$(cat)
. "$(dirname "$0")/lib.sh"
[ -n "$binding" ] || exit 0
cfg=$(review_checks "$keep/$binding/CONTEXT.md")
names=$(awk -F'\t' '$1 == "repo" { print $2 }' <<<"$cfg")
skills=$(awk -F'\t' '$1 == "skill" { print $2 }' <<<"$cfg")
[ -n "$names" ] || exit 0

# record <checkouts> <skill>: records the skill on each committed checkout, and prints a note for the others.
record() {
  local top name
  while IFS=$'\t' read -r top name _; do
    [ -n "$top" ] || continue
    if [ -n "$(repo_status "$top")" ]; then
      printf ' %s (%s) has uncommitted changes, so this %s run isn'"'"'t counted for its commit.' "$name" "$top" "$2"
    else
      ledger_add "$keep" "$top" "skill:$2"
    fi
  done <<<"$1"
}

if [ "$tool" = Skill ] && [ "$event" = PostToolUse ]; then
  s=$(field .tool_input.skill); want=""
  while IFS= read -r k; do
    [ -n "$k" ] && { [ "$s" = "$k" ] || [ "${s##*:}" = "$k" ]; } && want=$k
  done <<<"$skills"
  [ -n "$want" ] || exit 0
  # The checkout its arguments name, or else the one the chat works in.
  cos=$(checkouts_in "$(field .tool_input.args)" "$names")
  [ -n "$cos" ] || cos=$(checkout_of "${cwd:-$proj}" | names="$names" awk -F'\t' 'BEGIN { n = split(ENVIRON["names"], a, "\n"); for (i = 1; i <= n; i++) want[a[i]] } $2 in want')
  note=$(record "$cos" "$want")
  [ -z "$note" ] || jq -n --arg c "trackside:$note" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $c}}'
  exit 0
fi

case "$tool" in Agent|Task) ;; *) exit 0 ;; esac
# Other agent types, such as Explore, Plan or a plugin's own agents, don't review a finished commit.
case "$agent" in ""|general-purpose) ;; *) exit 0 ;; esac
brief=$(field .tool_input.prompt)
lc=$(printf '%s' "$brief" | tr '[:upper:]' '[:lower:]')
re_review='(^|[^a-z])(review|audit)'
[[ "$lc" =~ $re_review ]] || exit 0
targets=$(review_targets "$brief" "$names")
[ -n "$targets" ] || exit 0
[ ! -f "$st/skip-$sid" ] || exit 0

todo="" first=""
while IFS= read -r k; do [ -n "$k" ] && runs_skill "$brief" "$k" && first="$first$k"$'\n'; done <<<"$skills"
while IFS=$'\t' read -r top name head; do
  items=""
  dirty=$(repo_status "$top")
  [ -z "$dirty" ] || items="$items
  - It has uncommitted changes, and the reviewer reads the files on disk: $(printf '%s\n' "$dirty" | head -n 5 | cut -c4- | paste -sd, - | sed 's/,/, /g')$([ "$(printf '%s\n' "$dirty" | wc -l)" -le 5 ] || printf ', and more'). Commit the files that belong to this change. Don't delete or commit anything else; if other files are in the way, tell the user."
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    printf '%s' "$first" | grep -qxF -- "$k" && continue
    skill_ran "$keep" "$top" "$k" || items="$items
  - $k hasn't run on this branch. Run it first with \"$top\" in its arguments, or have this reviewer run it as the first pass."
  done <<<"$skills"
  [ -z "$items" ] || todo="$todo
- $name at ${head:0:7} ($top):$items"
done <<<"$targets"
if [ -z "$todo" ]; then
  # This review is the first pass for the skills its brief runs.
  while IFS= read -r k; do [ -n "$k" ] && record "$targets" "$k" >/dev/null; done <<<"$first"
  exit 0
fi
jq -n --arg r "trackside: this review can't start yet. The track's Checks before review ($(rel "$keep/$binding")/CONTEXT.md) aren't met for the commit it reviews:$todo
Keep the commit in the brief: reviewers need it to know what's new. Then start the same review again. If the user wants it to start anyway, they can type /trackside:skip-checks." \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
