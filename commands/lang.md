---
description: Tune langlearn — the language-learning layer (status, on/off, add a language, set dose, quiz)
argument-hint: "[status|on|off|add|set|level|intensity|cooldown|max|notice|script|vocab|quiz|stats|export] ..."
allowed-tools: Bash(bash:*)
---

Output of `lang $ARGUMENTS`:

!`bash "${CLAUDE_PLUGIN_ROOT}/bin/lang" $ARGUMENTS 2>&1`

Relay the output above to the user. If it is a usage/help message or an error,
briefly point them at the right command for what they were trying to do. Do not
re-run the command unless the user asks for something different.
