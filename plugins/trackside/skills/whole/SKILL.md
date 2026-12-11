---
name: whole
description: Keep this chat whole, such as for an audit: trackside stops offering to clear it and continue the track, and stops checking it. Run it when the user types /trackside:whole or asks in words to keep this chat whole; /trackside:whole off undoes it.
allowed-tools: Bash(bash "${CLAUDE_SKILL_DIR}/../../scripts/whole.sh" *)
---
Run each command below exactly as written, one per call: trackside pre-approves them in that form, so they run without permission prompts.

Arguments: $ARGUMENTS

Run `bash "${CLAUDE_SKILL_DIR}/../../scripts/whole.sh" "${CLAUDE_PROJECT_DIR}" "${CLAUDE_SESSION_ID}" on`, with `off` in place of `on` when the arguments or the user ask to undo it, and reply with what it prints.
