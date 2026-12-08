---
name: aliases
description: Install or remove the short /nah-review, /nah-polish, /nah-skip and /nah-stats commands.
argument-hint: "[install | remove]  default: install"
disable-model-invocation: true
---

!`sh "${CLAUDE_PLUGIN_ROOT}/bin/nahuya" aliases $ARGUMENTS`

Show the output above to the user as is.

If the line above is a command rather than its output, this is Antigravity, where
the aliases don't work. Tell the user to use the full names there
(`/nahuya:review`, `/nahuya:polish`, `/nahuya:skip`), and run nothing.
