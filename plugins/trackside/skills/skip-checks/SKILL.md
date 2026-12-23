---
name: skip-checks
description: Lets the reviews started in reply to this message begin even though the track's Checks before review aren't met. Only the user can run it, by typing /trackside:skip-checks.
disable-model-invocation: true
allowed-tools: Bash(bash "${CLAUDE_SKILL_DIR}/../../scripts/skip-checks.sh" *)
---
Run this command exactly as written: `bash "${CLAUDE_SKILL_DIR}/../../scripts/skip-checks.sh" "${CLAUDE_PROJECT_DIR}" "${CLAUDE_SESSION_ID}"`. trackside pre-approves it in that form, so it runs without a permission prompt.

Then say in one line what it printed, and carry on with the user's request: start the reviews it asks for, or the ones the checks held. The checks apply again from the user's next message.
