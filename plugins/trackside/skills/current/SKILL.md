---
name: current
description: Show which track this chat is on (the user may call a track a workspace), with its current work, next step and start command. Run it when the user types /trackside:current or asks which track or workspace this chat is on.
allowed-tools: Bash(bash "${CLAUDE_SKILL_DIR}/../../scripts/current.sh" *)
---
Run each command below exactly as written, one per call: trackside pre-approves them in that form, so they run without permission prompts.

Run `bash "${CLAUDE_SKILL_DIR}/../../scripts/current.sh" "${CLAUDE_PROJECT_DIR}" "${CLAUDE_SESSION_ID}"` and show what it prints as it is. If the chat isn't bound, add one line: say what you're working on, or run one of the listed start commands.
