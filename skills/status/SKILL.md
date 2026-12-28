---
name: status
description: Show whether Bouncopus is running and what is missing
disable-model-invocation: true
allowed-tools: Bash
---

!`"${CLAUDE_PLUGIN_ROOT}/scripts/bouncopus" "${CLAUDE_PLUGIN_DATA}" status`

Tell the user the output above in one or two short sentences, in their language. Do not run anything else.
