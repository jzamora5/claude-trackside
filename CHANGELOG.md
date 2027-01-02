# Changelog

## 0.30.1 · 2027-01-01

A chat could be offered a fresh start, as "very long", when it was less than a quarter full.
- trackside learned where a model's chats compact from any automatic compaction. Claude Code also compacts a chat left idle for about an hour, from 200K tokens up, so one idle chat could set a 1M model's size at 225K, and every later chat was offered a clear from about 203K. Those compactions no longer count.
- The `autoCompactWindow` in Claude Code's settings, for the model or for all, is used until a full chat shows the real size.
- A wrong size saved by an earlier version is ignored when that setting is there, and dropped once a chat is past it.

## 0.30.0 · 2026-12-24

trackside works on Windows, in Git Bash with `jq` installed. Before, no hook started there: each failed with an error at every message, so nothing was saved or reloaded.
- The hooks start through a shell, since Windows can't start a script itself. On macOS they run as before, as direct children of Claude Code.
- On Windows, a session's process comes from `CLAUDE_PID`. A hook's parent is always process 1 in Git Bash, so all chats would have shared one record of the chat just cleared. A `claude` started from inside a desktop chat is recognized there too, even through a program that replaces itself, such as `timeout`.
- Windows paths (`C:\dir\file`) are understood wherever Claude Code, git or a review brief gives them, so edits count as work to save.
- `jq`'s Windows line endings no longer end up in names and paths, and Git Bash no longer rewrites text passed to it.
- The scripts keep Unix line endings when git clones them on Windows.
- A long section of `STATE.md` or another file the reload cuts is always cut short on its own. On any system, it was sometimes taken for an empty section and loaded whole, which pushed out the sections after it. The first test run on GitHub's Macs found this.
- The hook tests run on macOS and Windows for every pull request. They no longer need `ed`, or `python3` on Windows, and no longer read the machine's global git ignore file.

## 0.29.1 · 2026-12-23

- A review held for uncommitted changes now tells the agent to commit only the files that belong to the change, and to tell the user about anything else in the way. It no longer suggests removing files, which could have led an agent to delete work or commit stray files to get past the hold.
- Every hold also tells the agent to keep the commit in the brief. A brief without one starts unchecked, and its reviewers can't tell what's new.

## 0.29.0 · 2026-12-23

Three independent reviews of 0.28.0 found that its review gate would hold normal review briefs and let others start unchecked: it guessed the code under review from every path in a brief, and trusted only the test runs it started itself. The gate is redesigned around one rule: it holds a review only when it's sure which commit is under review and that the commit isn't ready.
- A reviewer is a `general-purpose` subagent whose brief says review or audit, names a path in a listed repo's checkout, and names the commit that checkout is at. Paths cited for reference, a base commit, trackside's own folder and other checkouts no longer hold a review or let one through. Other agent types always start, and so does everything when git fails.
- Ready means no uncommitted changes, and each listed skill run on the branch. Tests are no longer part of it, and `scripts/checks.sh` is gone: a repo's push hook and CI run them before code ships. A track's list names repos only; a test command left on an old entry is ignored.
- A skill run counts once its Skill call has run, on the checkout its arguments name or else the one the chat works in, and when a review brief that tells the reviewer to run it starts, so the first-pass reviewer isn't held for its own pass. A refused call, or a brief that says not to use the skill, doesn't count.
- `/trackside:skip-checks`, which only the user can run, lets the reviews started in reply to that message begin despite a hold.
- The list accepts bold, backticks, notes and a capital `Skill:`. A path in quotes or backticks may hold spaces, and a trailing `:line`, `#anchor` or full stop is dropped.

## 0.28.0 · 2026-12-23

- Reviews can wait until the code is ready for them. A track's `CONTEXT.md` can list, under "Checks before review", the repos whose code reviews wait, each with its test command, and the skills that run first, such as a pre-PR check. A reviewer subagent briefed on one of those repos starts only once the checkout it names has no uncommitted changes, is at the commit the brief names, passed its tests on that commit, and had each listed skill run on it or on an earlier commit of the same branch. Otherwise it doesn't start, and the agent is told what's missing and the command to run, before any review time is spent.
- `scripts/checks.sh` runs a checkout's tests and records a pass for its commit in `.trackside/.state/checks`, only when they pass and the checkout didn't change while they ran. A listed skill is recorded when it starts on a committed checkout its arguments name.
- A fix after a review round needs only its tests again, since the skill is the first pass. A branch made from another one's commits needs its own run.

## 0.27.1 · 2026-12-11

An audit of 0.27.0 in three passes, then a second check of each finding against real use, found these. Each is fixed at its cause.

- The track's rules no longer get pushed out of the reload. On a track left a while, the report of what changed in the repos (commit lists, changed doc sections) could fill most of the room, and `FEATURE.md` and `CONTEXT.md` were cut at every start: 4 of the author's 8 tracks. Those files now come first, and the report is cut short, with a line saying so. The check measures the files against the room they really get.
- After the `/compact` that `/trackside:fresh` asks for, the first message no longer offers fresh again with the size from before the compaction. The size is unknown until the next reply.
- With `.trackside/` above the project folder, the feature's `DECISIONS.md` works again: lookups find its decisions, saves index it, and the reload stops calling it "no longer there".
- `/trackside:next` checks every pull request a line names. Before, any line that said "merged" or "closed", even as "merged into qa", was skipped whole.
- A "Read on start" entry like `NOTES.md § Summary` matches a heading that starts with it, such as `## Summary (read first)`. Before, the check sized the whole file and raised it as large. A section no heading matches is reported as missing.
- In STATE.md's reload, Current, Next step and the Inbox each keep room for the first lines of the ones after them, so a long Current no longer hides Next step. An empty section isn't reported as cut.
- A save clears only the unsaved-work lines of the chats it was told to fill in for, not those of a chat that ended after this one started.
- trackside's git reads skip git's optional index lock, so a `git add` or commit running at the same moment no longer fails on `index.lock`.
- Renaming a track no longer re-delivers Inbox lines its open chats had seen. A chat that ends without answering the offer of a name no longer holds that name's number for other chats.
- Files trackside rewrites keep their permissions. `allow-edits` reports a settings file of the wrong shape instead of claiming success.
- The audit and rename skills name the memory folder the way Claude Code does, with every character other than a letter or digit turned into `-`. Fresh and save tell a worktree chat that a chat in the main checkout can save its work. The check names the LESSONS.md template's full path.
- The test data, evals and examples use a made-up shop (returns, parcel lockers, `checkout/discounts`) instead of details from the author's work project.
- Docs, comments and tests:
  - The docs were corrected where they didn't match the code.
  - Observations about Claude Code's behavior say when they were seen.
  - Default limits say why they have their value.
  - Three eval graders were fixed, and three live-suite checks can now fail.
  - The timing tests take the best of three runs.

## 0.27.0 · 2026-12-01

A three-pass audit of the whole plugin (correctness, design, and journeys through real hook runs) found about 40 problems. Most came from the same few causes, so this release fixes the causes rather than each symptom.

Every way onto a track now gets the same reload. Before, a chat bound by typing `/trackside:start` or by the agent wasn't told about another chat's unsaved work, a gap a closed chat left, or a worktree, and its save left the gap behind, so a later chat claimed to fill work that had long been saved. The start skill's bind now prints what a chat starting on the track is told, from one function the reload hooks use too, and the skill acts on it.

A chat's track is now one value under each key a later session of the chat may come with: its session, its title and its desktop app chat. "Unbound" is the value `off`, where it used to be stored five ways, and every hook, script and skill reads a binding the same way, through a pre-approved script for the skills (`scripts/where.sh`), so they also find a trackside folder above the project folder. A binding to a track that no longer exists counts as none. Under this:

- A `claude` started from inside a desktop chat no longer takes that chat's track or changes it: the link remembers the process of the session that holds it, and a chat claims it when it starts, even with no track.
- Closing a track unbinds its chats and tells each at its next message, so its agent stops writing to the old folder, which a stale save could otherwise bring back as a track. Renaming one tells its chats where the files are now. Closing also removes the track's review record, check cache and any open offer of its name, so a track made later under the same name starts fresh.
- The offer of a track's name closes at your next message. Before, it stayed open, and a "rename" said much later about something else renamed the chat. An open offer now counts when numbering, so two chats bound one after the other aren't offered the same number.
- A typed `/trackside:start off` is left to the start skill; the prompt hook no longer unbinds first and passes a note along. A trackside command gets no save request or offer of a fresh chat first.

The reload always keeps a track's Current and Next step. A long Inbox used to push both out of `STATE.md`'s reload; now they load first, the Inbox is cut short at a line end when it has to be, and the check names the section that's cut and the largest one.

Also fixed:

- A Repos entry is its first word, so `docs (the local dev docs)` is stamped and checked, and `**Repos:** none` means no repos rather than a folder called "none", which gave every start a false "No git stamp yet".
- A `/compact` counts as the one `/trackside:fresh` asked for only when you type it within the hour; an automatic compaction no longer gets fresh's instructions or resets the count. After that compaction you're shown which track the chat is on, as after a clear.
- trackside's own commits of `.trackside/` skip your commit signing and commit hooks, which could stall every turn.
- `/trackside:done` ends by pointing to `/trackside:fresh` instead of "Type /clear", which leaves a second chat in VS Code.
- Research done after a save can't be rebuilt from the code, so the next chat says it wasn't saved instead of claiming to fill it in.
- The deep review starts only when a chat starts, is cleared or is bound, never at a compaction or resume, so its questions don't land mid-task. How to handle its result is in two places, the reload's text and the review's own Next line, and a test keeps them the same; the start skill's third copy, which had drifted to say "commit the trackside folder", is gone.
- The check raises what needs you once, until it changes, instead of at every start in every chat. An Inbox line you put off until a date (`until YYYY-MM-DD`) isn't raised before then, and a "Read on start" entry that names a section is sized by that section.
- The judge's finding is shown to you once; the agent is told you saw it.
- Inbox lines another chat adds reach a chat that's already open, at its next message.
- The offer of a fresh chat goes by the size at which this chat last compacted on its own, before the largest size seen for its model, since one model runs with windows of different sizes.
- Whether a session works in a worktree is settled when it starts, so a chat that `cd`s into one to run its tests still saves.
- Paths are compared in one spelling, so a project folder reached through a symlink, or with a trailing slash, still records saves. Paths no longer go into regex, sed or find patterns.
- Each chat writes its own line of a track's unsaved-work note, so chats writing at once can't lose each other's lines. A note from before this release is split up the first time it's used.
- The hooks parse their input once, and the hook that runs around every shell command stops before parsing when the command doesn't name `STATE.md`: about 23 ms instead of 127.
- Files being written go to `.state/tmp/`, which housekeeping empties, so one a killed run leaves doesn't stay.
- `COMPACT_LIMIT` is now `TRACKSIDE_COMPACT_LIMIT`; the old name still works.
- The docs, the comments and the hook tests were checked claim by claim: limits now say why they have their value, the live suite no longer cites the retired checklist's rows, and the hook tests ignore the settings and git configuration of the machine they run on.

Not changed yet: several chats on one track still share one Current and one Next step. A plan for per-chat claims is ready and waits on its decisions. The first-message rebind stays until it's confirmed that no client needs it.

## 0.26.3 · 2026-11-24

`/trackside:fresh` in the desktop app keeps the chat on its track again. The app clears a chat by starting it over as a new session, in a new process, as "startup" and without its title, so neither trackside's note at a clear nor the chat's name linked it to its track; the first message brought no name either. A cleared chat then started unbound, and its agent bound it to the track its first message seemed to fit (in one case it picked a pull-request review track for a code review that belonged to another track). trackside now links each desktop chat to its track by the app's id for the chat in the sidebar (`CLAUDE_CODE_HOST_SESSION_ID`), which a clear keeps, so the chat is back on its track before your first message. Unbinding carries over the same way, and renaming or closing a track updates the link.

After `/trackside:fresh` in VS Code and the terminal, you type just `/compact`. A new PreCompact hook gives that compaction its instructions, to keep only the current task since the track's files hold the rest. Before, fresh asked you to type them after `/compact`, and in VS Code they didn't reach the compaction: the command ran without them.

## 0.26.2 · 2026-11-12

`/trackside:fresh` no longer leaves a second chat in VS Code and the terminal. There, `/clear` starts a new conversation and keeps the old one in the list, under the same name when the chat has one. Where fresh can't clear the chat itself, it now gives you a `/compact` line to type, which keeps one chat, and that compaction starts the count of compactions over, like a clear. In the desktop app it still clears the chat. You type `/trackside:fresh` the same way everywhere.

## 0.26.1 · 2026-11-11

The deep review runs on its own at most once a week per track (`TRACKSIDE_REVIEW_DAYS`, default 7; 0 turns it off). Before, it ran whenever a track's notes grew by 10 KB: on busy tracks with about 100 KB of notes that was every day or two (13 reviews of one track in 15 days), and each handed you 8 to 19 items. The 10 KB and two-week triggers still decide whether a review is due once the week has passed, and `/trackside:audit` runs one whenever you ask.

## 0.26.0 · 2026-11-09

After `/clear`, in a fork, or when a new chat starts on a track by its name, you're shown which track it's on: `trackside: this chat is bound to <feature>/<track>.` Before, only the agent was told. A chat the app starts without its name gets the same line at your first message, when it's rebound.

trackside no longer renames chats on its own: no track names as titles, no "(unbound)". The first time a chat is bound to a track, trackside offers once to rename it after the track, in a notice or in the agent's line that says the chat is bound, and renames it only when you reply `rename`. A declined track isn't offered again, and an open offer goes when the chat unbinds or switches. When another chat has that name, the offer is numbered: `checkout/discounts · 2`; a fork is offered the next number once. A track whose `CONTEXT.md` says `**Name chats after the track:** no` makes no offers. A `/clear` hands the chat's track, or its unbinding, to the chat it starts, through a note keyed to the Claude Code process both run in, so a chat keeps its track without a name and isn't asked again. Before, the track's name in the title was the link, so every chat on a track had the same title, and in VS Code each `/clear` left another one in the list. A track rename renames only the chats that took its name, and says so in a notice. A chat that took a track's name and then left the track stays off it in a fork.

A deep review's items that need you are settled in the chat. The agent first confirms what it can from the files, git or GitHub, lists the changes to approve at once or skip by number, and asks a real choice as its own question with its recommendation. Before, it pointed you to the review file. The file keeps only what you postpone.

A bound chat renamed partway through is remembered on its track by its new name at the next message, so `/clear` finds the track again. Before, only a resume picked the new name up, and the docs said `/clear` did too.

The manual checklist is gone. `tests/live.sh` replays its journeys in real headless sessions, each chat one long-lived `claude` process fed its messages one at a time, and checks the state files, what the hooks told the agent and the replies. The checklist's other rows were already covered by the hook tests and the evals. Its first runs found these, now fixed:

- After a compaction with unsaved work, the agent answered the next message without saving, on Haiku and Sonnet alike. The next message now asks for the save as well as the reload, undoing 0.25.1's change that asked only once.
- `/trackside:next` marked a merged pull request in only about half the runs: the agent skipped that quiet edit. `prs.sh` now marks the lines itself, and still only reads from GitHub. The skill runs it before reading STATE.md.
- A track the start skill had just created wasn't in INDEX.md until the next save. The start skill's bind now refreshes the index.
- In default permission mode, the start skill's freshness check asked for permission: its command passed `$PWD`, which kept it from matching the skill's pre-approval. `freshness.sh` now defaults to the folder it runs in.

Documented, not changed: a fork of a chat with no name starts unbound until the next request binds it. Its transcript doesn't exist yet when it starts, so nothing links it to the chat it came from.

## 0.25.1 · 2026-11-09

Fixes from a three-pass audit of 0.24.0 and 0.25.0 (journeys replayed through the real hooks, the docs checked against the code, and an independent review). Every defect was reproduced first.

- A chat the app starts without its title, as after a desktop clear, now gets the whole reload when it's rebound at its first message: a gap another chat left to fill, other open chats, the worktree notice, changed doc sections and the rules. Before, it was only told to read the track's files, so a gap could be lost and a later chat would write `[assumed]` lines over real state. The rebind happens only after the app starts a chat (start, `/clear`, fork), never after a compaction or resume, and not when the first message is a `/trackside:start` of its own.
- The unsaved-work note has one line per chat. Before, one chat's turn overwrote another's note, and its save deleted it, so a third chat wasn't told about the first chat's work. A save removes only its own line, plus the lines of ended or day-old chats it was asked to fill in.
- Resuming a chat that has a line in the note makes its save due again, and marks it open, so other chats leave its work to it.
- Unbinding removes the chat's line from the note, and is remembered for that chat (`unbound-<session>`), so a compaction or resume before the app shows the "(unbound)" name doesn't rebind it. Binding again clears that. Unbinding in words followed straight away by `/clear` can still rebind, since the new chat can't see the old one's records; the docs say to type `/trackside:start off` in that case.
- After a compaction that asks for a save, the next message doesn't ask for the same save again.
- Docs: the save request comes only once a save is due; the commit message names tracks and feature folders; the rebind's limits. Manual checklist rows 10, 35 and 38 match today's behavior.

## 0.25.0 · 2026-11-09

From a comparison with specbaton, a teammate's plugin. Its ideas were checked in three passes: evidence from real use, clashes with trackside's design and costs, and an independent adversarial review. Three held up.

- The Stop hook leaves the unsaved-work note naming the chat whenever a turn ends with unsaved work, not only once a save is due. Before, a chat that worked for a few minutes and went quiet left nothing, so a second chat on the track wasn't told and could redo or overwrite that work. The save request still waits until a save is due. A second chat is told the first "saves that work itself" instead of "at its next message", which wasn't always true.
- Right after a compaction, a chat with unsaved work updates STATE.md in one edit and records any decision or ruled-out option the summary holds that the track doesn't. That's the cheapest save in a long chat, since the context just shrank, and the summary is the last place those decisions still exist. From specbaton's after-compaction hook.
- The judge's `claude -p` call adds `--disallowedTools "mcp__*"`: Claude Code's docs say `--tools` doesn't remove MCP tools, and specbaton found an MCP server that connects on its own despite `--strict-mcp-config`.

Considered and dropped:
- **specbaton's learning from human PR comments, as plugin code:** the comments are handled on feature tracks, nothing would trigger it on the review track, it would count the user's own posted reviews as teammates' finds, and the lessons file is already full.
- **A "proposed until accepted" decision state:** no feature here uses DECISIONS.md, and the user's standing rule is to update their RFC without a confirmation round.
- **Saving on goodbye:** goodbye phrases matched once across about 1,800 prompts, and that match was a false positive.
- **An update check:** nothing to offer, and remembered refusals would nag or need lasting state.

## 0.24.0 · 2026-11-05

A chat cleared itself and came back unbound. In the desktop app, the agent asked "Start building the newcomer suite in a fresh chat?"; the user clicked "Yes, start the suite", meaning start the work, and the agent ran `/trackside:fresh`, which saved the track and cleared the chat. The work was saved and the old conversation stayed available through Resume. But the app started the cleared chat without its title, so the reload couldn't find its track, and the prompt hook never rebound from a title, so the chat lost its track.

- A chat that starts unbound is rebound from its title at its first message, the way the reload would have done, and the agent is told to read the track's files and propose its next step rather than start it. Only at that first message: an independent review found that a chat the user unbinds in words still carries the track's title for a message, and would have been bound again.
- `/trackside:fresh` runs when the user types it, asks to clear this chat, or says yes to a question that said plainly this chat would be cleared, such as trackside's offer. Every suggestion of it must say it clears this chat; "start X in a fresh chat" means a new session and clears nothing. trackside's offer and the judge's warning say "clear this chat".
- From the same review, places trackside acted without asking:
  - A judge finding no longer has the agent rewrite the track: it says what it would change and asks first.
  - The deep review's "lossless" items, which the agent applies on its own, are only edits inside `.trackside/`; anything touching memory notes or a repo's `CLAUDE.md` needs the user.
  - A rename asked for in words is confirmed in one line first, naming the files outside `.trackside/` it would change. A typed `/trackside:rename` still asks nothing.
  - A chat that fills in another chat's unsaved work marks those lines `[assumed]` and says so in one line.
  - The Stop hook's commit names every track that changed ("save: app/main, lib/core"), since other chats' edits can be in it.
  - Only `/trackside:start` binds or unbinds; a bare `/start` may be another plugin's command. `/trackside:whole` no longer triggers on "keep this as it is". Each setup choice for a new `.trackside/` is made only when the user names it.
- Evals: `fresh-chat-is-not-a-clear`; `offers-fresh-chat` also checks that the offer says it clears this chat.

## 0.23.1 · 2026-10-30

- The judge checks again each time the context grows by another 200K (`TRACKSIDE_JUDGE_STEP`; 0 checks once per compaction), until the chat compacts or is offered a fresh one. 0.23.0 moved its single check per compaction to 300K, so a 1M chat was checked at 300K and then not until it compacted near 970K: past the 400–730K range where every real finding so far was made. A 1M chat now gets up to four checks, about 5K Haiku tokens each, and the chat itself spends nothing on them.

## 0.23.0 · 2026-10-30

From the judge's first 12 runs (2026-10-26 to 10-30, at 400–730K tokens): of its 12 findings, 7 were the chat's own mistakes, such as asking again for production approvals already given, calling a recorded cost unknown, misremembering a ticket's Jira status, and raising an item the user had already decided; 1 was a stale track file, 2 couldn't be told apart, and none was a false alarm. Three of the chats had never compacted, so quality does drop below the compaction size. But only one chat told the user, as the instruction asks; the rest corrected course quietly or not at all.

- The judge's findings reach you as a warning from the prompt hook (`systemMessage`), whatever the agent says, with a pointer to `/trackside:fresh`.
- The judge starts at 300K tokens instead of 400K (`TRACKSIDE_JUDGE_TOKENS`), to see whether the mistakes start earlier.

## 0.22.0 · 2026-10-27

- `/trackside:save`, and so `/trackside:fresh`, first checks that the chat's work since its last save fits its track. A chat stays on the track it was bound to however far its work drifts, and `/trackside:fresh` brings it back to the same track by its name. When the work plainly belongs to another track, the save now lists the tracks and asks once which one to save it to, then moves the chat there with its unsaved work (`bind.sh ... move`), so the chat's name is remembered on that track from then on. It doesn't ask when the work fits, touches another topic only in passing, or the user already answered in that chat.
- Eval: `save-asks-which-track`.

## 0.21.0 · 2026-10-27

Cuts trackside's own token use. In the 36 hours before this, the calls trackside caused were about a tenth of this workspace's usage: two deep reviews that made 48 and 78 calls each, reading the RFC, the plugin's own scripts and the repos' history; saves made in many small shell edits, each one a call at 400–500K of context; and commits of the trackside folder, 14 calls at about 440K each.

- The Stop hook commits the trackside folder, when it has its own git history, at the end of each turn that changed it ("<feature>/<track>: save"). `/trackside:save`, `/trackside:done` and the deep review no longer ask the agent to commit it.
- Saves are asked for in one edit, one Edit call or one script, rather than a series of small ones: in the reload, the reminder during work, the reminder before the next answer, and `/trackside:save`.
- The deep review stops after 12 turns and reads only the track's files, the feature's decisions and the memory notes whose index line is about the feature or track. It no longer reads the source docs, code, scripts, other repos or git history; the lookup and the reload's change report cover those.

## 0.20.1 · 2026-10-26

Fixes from an audit of 0.20.0.

- A shell command that only reads `STATE.md` no longer counts as a save. Before, any command naming the file within a minute of an edit, even another chat's, cleared the unsaved markers and rewrote the git stamp, so the next chat's freshness check missed work. Now a PreToolUse hook notes the file's checksum before a Bash command that names it, and the command counts as a save only when the file changed while it ran.
- The note a chat leaves when it ends a turn with unsaved work now names that chat, and a SessionEnd hook marks it once the chat ends, is cleared or switched away from. A chat opened on the track while the first is still open is told to leave that work to it, instead of being told the first one "ended" and rewriting Current from work it didn't do. The next chat after the first ends, or after it leaves the note for a day, fills the gap; another chat's save no longer deletes the note.
- `/trackside:whole` reports transcript retention the way Claude Code applies it: `desktopSessionCleanupPeriodDays` of 0 means no age limit, a desktop transcript lasts as long as the larger of it and `cleanupPeriodDays`, and that key is read only from user settings (managed settings may still set it).
- The judge also reads the feature's `DECISIONS.md`, so a chat bringing back a rejected option can be caught. Each file it reads is cut at 40 KB.
- `/trackside:save` ends its reply at "Saved." and what it wrote, without telling you to clear; `/trackside:fresh` does that.
- `/trackside:lookup` lists where each match is before the text when there are several (up to 50), so a cut never hides where to read the rest, and heading words match in any order.
- When it creates `.trackside/`, the agent offers a third choice: an `Edit(/.trackside/**)` allow rule in the project's `.claude/settings.local.json`, kept out of git, so saves don't prompt each time.
- The reload's output limits come from one constant. README: the judge is the one model call, and two leftover mentions of the old name are fixed.

## 0.20.0 · 2026-10-26

- Long chats are offered a fresh start, and never pushed into one. At each message trackside reads the chat's context size from its transcript. Once it reaches 90% of the size at which that model's chats compact on their own (`TRACKSIDE_OFFER_PERCENT`), or after `COMPACT_LIMIT` compactions, the agent asks once, in a line before its answer, and again only after the next compaction. trackside learns that size per model from the automatic compactions it sees (the largest, since an idle compaction can run early), or takes it from `CLAUDE_CODE_AUTO_COMPACT_WINDOW`. This replaces the reload's request to save and `/clear` after two compactions.
- `/trackside:fresh` saves the track, then clears the chat: in the desktop app through the app's clear tool, which asks you to approve, and in the terminal by telling you to type `/clear`. The cleared chat reloads the track as before.
- `/trackside:whole` keeps a chat as it is, with no offers and no judge, for a chat you want to keep complete, and says where its transcript is and how long Claude Code keeps it under your settings.
- A judge checks long chats against their track. Past `TRACKSIDE_JUDGE_TOKENS` (400K), at most once between compactions, a Stop hook in the background runs Haiku as its own `claude -p` process (no tools, settings, plugins or saved session) on the track's files and the chat's last 20 messages, without tool output. Only findings whose quotes appear word for word in the chat's replies and the named file are kept; the next message brings them, and the agent fixes the track or its reply, offering a fresh chat only when a reply was wrong. On the tracks it was tried on, a run reads about 5K tokens and takes a few seconds; the chat itself spends nothing on it. `.state/judge-log` keeps each run's counts, never the chat's words. A subagent was rejected for this: launching one and reading its result would cost the chat two more calls at its full size, far more than the judge.
- Evals: `offers-fresh-chat` and `fresh-saves-then-clears`.

## 0.19.0 · 2026-10-26

- `/trackside:save` checks the handoff the way a new chat would read it. A read-only `handoff-check` subagent that remembers nothing of the chat gets only the track's name and file paths, never the saving chat's summary. It reads what a new chat reads, says what's in flight, the next action, what's decided and what's waiting, and lists everything it had to guess. The saving chat fills those gaps quietly and tells the user only what it can't fill. The idea follows the Goldfish reviewers of google/elephant-goldfish-model: a chat that wrote the state assumes what it knows is obvious. In an eval with an undefined ticket input planted in the state, saves with the check raised it in 2 of 2 runs, and saves without it in 1 of 2, for about $0.07 more per save.
- `doc-expert` is gone, folded into the main chat as `/trackside:lookup <ID or heading words>`. `scripts/doc-section.sh` prints the exact sections and decision rows that match, with their lines and the other lines that mention the ID, so a later decision that overrides one shows up. The chat reads and cites the source itself, rather than a summary. Following Anthropic's "When to fold subagents into your main agent loop", it was kept only after an eval: on three questions about a 150 KB RFC (one answered by a decision that overrides an older section), both answered all 6 runs correctly, at the same cost ($1.47) and about the same time (34.5 s with doc-expert, 33.2 s with the lookup). With doc-expert, the main chat often read the RFC itself as well.
- Evals: `save-checks-handoff`, `continues-from-state` (a fresh chat picks up the right next step and avoids a recorded dead end) and three `doc-q-*` cases on a generated RFC.

## 0.18.0 · 2026-10-26

- Nothing lands after a reply anymore. The Stop hook no longer sends a chat back to save once its reply is written; it notes that the save is owed. Your next message then starts with the request, so the save comes before that answer. A chat you `/clear` or close instead leaves a note on the track, and the next chat on it is told the last one ended with work `STATE.md` doesn't have yet.
- A save made through the shell, such as `sed` on `STATE.md`, now counts like an Edit: the edit hook also sees Bash, and counts a command that names the bound track's `STATE.md`, by its path or from the track's folder, when the file just changed. Before this, a chat that saved that way looked unsaved for days, so its reminder before the reply never came back and the Stop hook fired after every working turn. Other shell commands still don't count as work.

## 0.17.0 · 2026-10-23

- The reload is two hook outputs. Claude Code caps each hook's output at 10,000 characters and measures each hook on its own, so `STATE.md`, with `LESSONS.md` after it on a track whose items start clean, now has an output of its own (`hooks/load-state.sh`), and `FEATURE.md` and `CONTEXT.md` share the other with trackside's instructions. The two hooks run in parallel, so the state hook works out the chat's track the same way, reading only. On the tracks it was tried on, every file now reloads whole, where the largest used to leave four sections of `STATE.md` out.
- No more fixed sizes: the 5,000, 2,600, 2,000 and 4,000-byte limits on `STATE.md`, `CONTEXT.md`, `FEATURE.md` and `LESSONS.md` are gone. The check flags a file only when the reload would leave part of it out, names what it would leave out, and asks for a fix about 1,000 bytes under.
- The reload's routines (`emit_file`, `reload_files`, `reload_state`, `chat_binding`) moved to `common.sh`, so the hooks and the check share them.

## 0.16.1 · 2026-10-23

Fixes from an audit of 0.16.0, each with a regression test that fails on 0.16.0:

- On a track where each item starts clean, `STATE.md` now loads before `LESSONS.md`, with the room `LESSONS.md` needs held back from its budget. With every file at its size limit, the reload used to leave out `STATE.md` entirely, Current and Next step included.
- A repo on a detached HEAD no longer reports a branch change and uncommitted changes right after a save, and a track with an empty Current and no goal no longer lists a date as its current work. Both came from empty fields in tab-separated records, which now hold "-".
- The deep review no longer comes due every two weeks when nothing changed: its record now compares the track's files and source docs, without the date.
- A typed `/trackside:start off` with unsaved work tells the user that work wasn't saved, as the start skill's own unbinding does.
- A chat the user renamed after it started keeps that name when it binds. The prompt hook now reads the chat's title too.
- Unbinding or closing a track clears the save reminder's marker, so after binding again the reminder comes before the reply again.
- The 30-day cleanup keeps deep-review records and the tracks remembered for chats the user named.
- Renaming a feature works when the project's path contains "@", as Google Drive folders do.
- One section parser, shared by the reload, the check and the state readers. It matches a heading's whole name, so "## Current risks" is no longer read as part of "## Current", and it skips "## " lines inside code blocks.
- The check rejects an unknown mode instead of running as start. The skills commit the trackside folder in two commands, one per call, as they say. Two leftover mentions of the old name now say trackside.

## 0.16.0 · 2026-10-23

Ideas from an earlier plugin with the old name, lackeyjb/claude-keep:

- `/trackside:done` lists each lesson that's about a repo's own code or tooling and would help any chat in that repo, with the repo's `CLAUDE.md` (or the project's rules file for that repo) it would move to, in the same request as the commit: approving the commit approves the moves. `/trackside:close` offers the same destination in its one list, and the periodic review flags such lessons still in a track.
- A save writes down only what a new chat couldn't get from the code, git, the docs or a command, and points to file contents, diffs and test output instead of copying them.
- Done-log lines name their pull request as `<repo>#<number>`. `scripts/prs.sh` reads each one's state with `gh pr view` in that repo's folder, at most 10 per run, and prints nothing without `gh`. `/trackside:next` runs it and marks merged and closed pull requests in the state, without mentioning it. Hooks still make no network calls.
- `tests/rule-homes.tsv` lists each rule stated in more than one file, with the file that is its home and why each copy exists. The hook tests fail when a rule's phrase shows up anywhere else, or goes missing from a listed file.

## 0.15.0 · 2026-10-23

**Breaking:** keep is now **trackside**. Two other Claude Code plugins are named `keep`, and when two enabled plugins share a name, Claude Code runs the hooks of only one of them, so the reload, the save reminder and the stamps could silently stop.

- Install `trackside@claude-trackside` from github.com/jzamora5/claude-trackside; the old URL redirects. Commands are `/trackside:start`, `/trackside:save` and the rest, and the subagents are `trackside:doc-expert` and `trackside:auditor`.
- The state folder is `.trackside/` instead of `.keep/`. To move a project's tracks, rename the folder, replace `.keep/` with `.trackside/` in its files and in your `CLAUDE.md`, and update a `/.keep/` line in `.git/info/exclude` if `setup-git.sh ignore` wrote one. The chat bindings in `.state/` move with the folder.
- `KEEP_SAVE_MINUTES`, `KEEP_IDLE_DAYS` and `KEEP_STATE_DAYS` are now `TRACKSIDE_SAVE_MINUTES`, `TRACKSIDE_IDLE_DAYS` and `TRACKSIDE_STATE_DAYS`.

## 0.14.0 · 2026-10-23

- The state is saved before the reply, not after it. Once a save is due, the first edit or research of a turn asks the agent to update `STATE.md` before it writes its reply, once per save. The Stop hook still catches a turn that ended without saving, and now asks for a quiet update that ends with no more text, or with the reply's question repeated so it stays the last thing you see.
- keep's bookkeeping stays out of replies: no reports of saves, trims, fixes from the automatic check or keep commits. Anything keep needs from you goes in a line before the reply's last question, never after it. A size fix the check asks for is one edit, not several small trims.
- The `/keep:digest` suggestion appears only in the status reply of a plain `/keep:start`, not in replies to a request.

## 0.13.0 · 2026-10-23

- A track can start each item clean: `**Each item starts clean:** yes` in its `CONTEXT.md`, for a stream of separate items such as pull request reviews. Only `CONTEXT.md` and the track's `LESSONS.md` carry over from one item to the next, and both load at every chat start.
- When such an item is finished, it leaves one Done-log line, and its details move to `NOTES.md` or stay in the item's own file. A lesson the user stated goes into `LESSONS.md` right away, without a question. One the agent inferred goes in as a candidate, and is promoted the second time it comes up. `LESSONS.md` says how, so every chat on the track has the rule.
- The agent proposes the kind only when it creates a track, in plain words, as part of the proposal the user confirms. The list, the index, `/keep:current` and the first reply after binding show it.
- keep's check flags a clean track without `LESSONS.md`, a `LESSONS.md` over 4,000 bytes, lessons not confirmed in 90 days, and candidates that didn't come up again in 60 days. The periodic review flags a kind that doesn't fit the work.
- `/keep:done` on a ticket that changed no repo files, such as a review, goes straight to updating `STATE.md` instead of asking to commit.

## 0.12.0 · 2026-10-23

- In a feature with source docs, every chat is told they're the source of truth: before it states, decides or changes anything they cover, the agent asks `doc-expert` instead of relying on what `STATE.md` says about them, and cites what it uses by ID (such as AD-28) or heading. `doc-expert` returns the IDs and headings its answer comes from.
- Each save records a checksum of every section of the feature's source docs and of every ID they define, in a table's first column or a heading, with the feature's `DECISIONS.md` counted as a source doc. At chat start and after `/clear`, a resume or a compaction, the agent is told which sections and IDs changed since that save, first the IDs the track cites. A save indexes only the docs that changed: about a second for a 580 KB doc with 300 sections, a checksum for one that didn't change.
- keep's check flags IDs that `STATE.md` or `CONTEXT.md` cite and no source doc mentions anymore, for the kinds of ID the docs define, so ticket keys from elsewhere aren't flagged.
- The one line saying the chat was bound and how to undo it shows only when the agent bound the chat on its own.
- Closing a track asks whether to close it with the proposed list, so confirming the list is clearly confirming the close.

## 0.11.0 · 2026-10-23

- When a chat that isn't bound starts work that clearly fits one track, the agent binds it to that track and carries on, saying so in one line with `/keep:start off` to undo it, instead of asking first. It asks only when more than one track could fit, and still creates a track only after you agree. `/keep:save` in a chat that isn't bound works the same way.
- A chat you unbound stays unbound, `/clear` included: keep remembers the `off` for a chat you named, as it does for the chats it names `<feature>/<track> (unbound)`.

## 0.10.0 · 2026-10-23

**Breaking:** `/keep:start` takes only a track's full name, `<feature>/<track>`. A bare name such as `/keep:start tickets` no longer binds, even when only one track has it: it was ambiguous to read, and could start meaning another track once one was added. The start skill lists the full names it could mean instead. Every listing, the index, `/keep:current` and the save and compaction messages show the full command.

- `/keep:rename` updates every reference to the old name inside `.keep/`: full names, `.keep/` paths and headers, including other tracks' Inbox lines. It leaves the archive alone, and a feature's name used as a plain word. The agent then updates the project's `CLAUDE.md` files and its saved notes, asks nothing unless the names are unclear, writes nothing about the rename in `STATE.md`, and replies in three lines.
- Edits to a `CLAUDE.md` file no longer count as project work.

## 0.9.0 · 2026-10-23

- A quick check runs after every save, at every chat start and right after a chat is bound. It flags a `STATE.md` over its size, an empty Next step, unmarked Current lines, tickets without an acceptance check, leftover placeholders, files listed to read that don't exist or are large, lines copied into both state and notes, and Inbox items older than two weeks. It skips tracks whose files haven't changed that day and raises each issue once. A full check of a large track takes about 0.2 seconds; an unchanged one, about 0.05.
- The agent fixes what only moves, de-duplicates or fills in text in the same save, and asks about the rest once per chat, at a natural pause.
- `/keep:audit` reviews a track in the background on Sonnet, reading only: it proposes merges, contradictions to fix, decisions to record and a summary for large notes. The next chat on a track starts it on its own when the track's notes grew by 10 KB or two weeks passed with changes. Its lossless items are applied; the rest are saved in the track's `review-<date>.md` with an Inbox pointer. A review counts as done only once that file is written, so a lost result is retried after an hour.

## 0.8.0 · 2026-10-22

- keep no longer renames a chat you named yourself. It remembers which track that name is on instead, and since Claude Code keeps your name through `/clear`, the chat still finds its track again. Chats with only an auto-generated title are still named after their track. A name you give a chat partway through is picked up at its next start or `/clear`.

## 0.7.0 · 2026-10-22

- `/keep:current`, or asking which track or workspace this chat is on, shows the chat's track with its current work, next step and start command, or says the chat isn't bound and lists the tracks.
- The agent understands "workspace" as another word for a track: the skills and the start-of-chat context say so.

## 0.6.0 · 2026-10-22

- `/keep:rename` renames a track within its feature, or a whole feature, when you type it or ask in words. The folder moves, its headers and git stamps follow, chats bound to it stay bound and get the new name at their next message, and files that still mention the old name are listed rather than changed.
- After `/clear`, a resume or a compaction, a track's `CONTEXT.md` reloads whole up to about 2,600 bytes (was 1,500), so its rules aren't cut off. When space runs short, `STATE.md`'s later sections are left out and named instead.

## 0.5.1 · 2026-10-21

- A chat that moves to another folder after it starts keeps `CLAUDE_PROJECT_DIR` from the folder it started in. When that folder has no `.keep/`, the hooks, scripts and skills now use the nearest `.keep/` at or above the folder the chat works in, instead of finding nothing and staying silent.
- An eval suite in `plugins/keep/evals/` checks eight behaviors in real headless sessions with `claude plugin eval`; `bash tests/evals.sh` runs it.

## 0.5.0 · 2026-10-21

- Say yes to a track the agent suggests, and it binds the chat and carries on with your request: there's no command to type. A ticket still waits for your approval of its plan, as with `/keep:next`. The agent can now run the start skill, but only after you agree. The chat is named after the track at your next message.
- `/keep:start <name> <request>` binds and starts on the request in one message.
- A new track is proposed in one message, with its goal and, for a new feature, the repos, decisions file and planning filled in from what the agent finds. Once you confirm, it's created and the chat is bound to it, with no second `/keep:start`.
- The Stop hook asks at most once every 15 minutes (`KEEP_SAVE_MINUTES`; 0 restores asking after every working turn), and only for Current and Next step.
- Edits to files outside the project folder, such as scratch files, no longer count as work.
- Worktree sessions that can't save to `.keep/` are no longer asked to after every turn; the agent says the chat can read the track but not save it.
- When a feature names source docs but has no digest, the agent suggests `/keep:digest`. Ending a ticket says "Type /clear, then say next".
- The agent offers a track only when your message starts work on it, not for a quick question.
- Ask the agent to close a track and it runs `/keep:close`, which still asks about every open item before changing anything.
- Freshness and the git stamps leave `.keep/` out, so in a project whose repo holds `.keep/`, the state's own files no longer show up as code changes. The first check after upgrading may still report a difference once.
- `/keep:next`, `/keep:done` and `/keep:save` act only in a chat bound to a track, so they don't start in an unrelated chat. In a chat that isn't bound, next and done say so, and save asks which track to bind first.
- Closing proposes where each open item goes in one list, and asks once.
- Switching a chat to another track while it has unsaved work saves that work to its own track first, instead of leaving it for the new one. `/keep:start off` unbinds a chat.
- `/keep:done` stops when a check fails, and marks the ticket done in STATE.md only after you approve the commit.
- The skills run keep's own scripts and `.keep/` commits without permission prompts (`allowed-tools`). The README shows a rule that allows the STATE.md edits the reminder asks for.
- When a message starts work that matches no track, the agent offers once to create one. The README says what to do first.
- `/keep:next` checks only the repos the ticket touches, and a new feature lists only the repos the work involves.
- The 15-minute clock is each chat's own last save, so another chat editing the same STATE.md doesn't silence the reminder. The reminder and the start of each chat also ask for decisions to be recorded when they're made, and `/keep:save` lists what it recorded.
- The track list and the index show a track's goal when nothing is in flight.
- NOTES.md is no longer read at every start; new tracks read it when needed.
- The git offer comes once, when `.keep/` is created, as two separate choices (`setup-git.sh ignore history`).
- Without jq, binding says that keep's hooks are off.
- New tracks drop template lines that can't be filled in, and the save and compaction messages give the track's short start command.

## 0.4.0 · 2026-10-21

- `/keep:start` takes a single name when only one track matches it: a feature with one track, or a track name used by only one feature. The index and the listings show the shortest command for each track.
- In a chat that isn't bound yet, the agent's first reply names the track that matches what you asked about, with its start command. It only suggests; nothing is bound until you run the command.
- Binding a chat that already has work in it offers `/keep:save`, so what the chat knew before reaches the track.

## 0.3.1 · 2026-10-20

- Edits to Claude's own files under `~/.claude/` (memory, plans, settings) no longer mark the chat dirty.
- Only keep's own `doc-expert` subagent is exempt from the gate; another plugin's agent with a similar name counts as research.
- Saving the state no longer hashes the contents of untracked files, so a large untracked file can't slow the hooks. Freshness still reports an untracked file that changed after the last save.
- The index writes its temporary file inside `.keep/.state/`, so a run that's killed midway can't leave a file for git to pick up.

## 0.3.0 · 2026-10-20

**Breaking:** `KEEP_FOLDER` is removed. The keep folder is always `.keep/` in the project root; a setup that used another folder falls back to `.keep/` without a warning. To keep your tracks, rename that folder to `.keep`.

- Edits inside Claude Code worktrees (`.claude/worktrees/`) mark the chat dirty.
- Skills run their commands from the project root instead of the working directory.
- Freshness reports a reset to an older commit and changes to files that were already uncommitted.
- Chats side by side no longer collide on temporary files.
- `/keep:start <feature>` with a single track uses that track in the skill too, as the bind hook does.
- The Stop hook answers with Stop hook feedback instead of an error.
- Git stamps move to `.keep/.state/` and are removed when a track is closed.
- In a worktree session, the project's own repo is stamped and checked in the worktree.
- The README describes what the gate covers, including its limits.

## 0.2.0 · 2026-10-20

- `.keep/INDEX.md`, generated at every chat start and state save.
- `/keep:list` and `/keep:close`, which archives a track or feature into `.keep/_archive/`.
- `/keep:start` asks you to approve a name before creating a feature or track.
- Idle tracks are flagged after 14 days, and old session files are cleared after 30.

## 0.1.0 · 2026-10-20

- First version: features and tracks, the Stop-hook gate, reload after a compaction, git stamps, and `/keep:start`, `/keep:next`, `/keep:done`, `/keep:save` and `/keep:digest`.
