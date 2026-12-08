---
name: skip
description: Skip nahuya review of the commits up to the current HEAD, so the push gate stops counting them.
disable-model-invocation: true
---

!`sh "${CLAUDE_PLUGIN_ROOT}/bin/nahuya" skip`

If the line above is a command rather than its output (Antigravity shows it as
written), run `nahuya skip` and use its output.

Tell the user in one line what the output says. If a push was blocked
earlier in this session, run it again.
