---
name: rename
description: Rename a track (the user may call a track a workspace) or a whole feature, keeping its chats bound. Run it when the user types /trackside:rename <feature>/<track> <new name> (or <feature> <new name>) or asks in words to rename one; never on your own.
allowed-tools: Bash(bash "${CLAUDE_SKILL_DIR}/../../scripts/where.sh" *) Bash(bash "${CLAUDE_SKILL_DIR}/../../scripts/rename.sh" *)
---
Run each command below exactly as written, one per call: trackside pre-approves them in that form, so they run without permission prompts.

Arguments: $ARGUMENTS

1. Work out what to rename and the new name. "This track" means the one this chat is bound to: `bash "${CLAUDE_SKILL_DIR}/../../scripts/where.sh" "${CLAUDE_PROJECT_DIR}" "${CLAUDE_SESSION_ID}"` prints it. A track's new name stays in its feature. Ask only if either is unclear; ask nothing else. If the user asked in words rather than typing /trackside:rename, first confirm in one line, naming the old and new names and the files outside `.trackside/` that step 3 would change, and wait for their yes.
2. Rename it: `bash "${CLAUDE_SKILL_DIR}/../../scripts/rename.sh" "${CLAUDE_PROJECT_DIR}" "<feature>[/<track>]" "<new name>"`. It moves the folder, updates every reference to it inside `.trackside/`, keeps every chat bound to it and tells each at its next message (chats that took the track's name from trackside's offer, numbered or not, also get the new name; every other chat keeps its name), moves the records trackside keeps for it, refreshes the index, and commits the trackside folder when it has its own git history.
3. Update mentions of the old name outside `.trackside/` yourself, with no further question (for a track, its full name `<feature>/<track>` and its `.trackside/` path; for a feature, its tracks' full names and its `.trackside/<feature>/` path): the project's `CLAUDE.md` files and the user's saved memory notes for this project (the `memory/` folder under `~/.claude/projects/` whose name is the project folder's path with every character other than a letter or digit turned into `-` (so `/Users/me/my.app` is `-Users-me-my-app`)). Don't write anything about the rename in `STATE.md`.
4. Reply in at most three lines: the old and new names, how many chats stayed bound, the new start command (`/trackside:start <feature>/<track>`), and the files outside `.trackside/` you updated.
