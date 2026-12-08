#!/bin/sh
# Antigravity adapter for nahuya's hooks (hooks.json at the plugin root runs it).
# Antigravity sends camelCase JSON and reads its answer as JSON on stdout, and a
# hook that fails or prints no decision may block the tool call, so every path
# of the gate prints a decision. The checks themselves are the Claude Code hooks.
#   antigravity.sh session   SessionStart: the layer, as an injected system message
#   antigravity.sh gate      PreToolUse on run_command: the push gate

dir=$(cd "$(dirname "$0")" && pwd)
allow() { printf '{"decision":"allow"%s}\n' "${1:+,\"reason\":$1}"; exit 0; }

if [ "${1-}" = session ]; then
  cat > /dev/null
  . "$dir/../lib/nahuya.sh" || exit 0
  root=$(cd "$dir/.." && pwd)
  # Skills call the CLI as `nahuya`, which Claude Code puts on PATH; Antigravity doesn't.
  text=$(cat "$dir/../layer.md"; printf '\n(nahuya) Where nahuya skills run `nahuya`, run `sh "%s/bin/nahuya"`.' "$root")
  printf '{"injectSteps":[{"systemMessage":{"systemMessage":%s}}]}\n' "$(printf '%s' "$text" | nh_json_quote)"
  exit 0
fi

input=$(cat)
case $input in *git*|*gh*|*jj*) ;; *) allow ;; esac
. "$dir/../lib/nahuya.sh" 2>/dev/null || allow
cmd=$(printf '%s' "$input" | nh_json_str CommandLine)
[ -n "$cmd" ] || allow
cwd=$(printf '%s' "$input" | nh_json_str Cwd)
[ -n "$cwd" ] || cwd=$(printf '%s' "$input" | nh_json_str cwd)
# The hook itself runs in the plugin's folder, so without a cwd there is no repo to check.
[ -n "$cwd" ] || allow
out=$(printf '{"tool_input":{"command":%s},"cwd":%s}\n' "$(printf '%s' "$cmd" | nh_json_quote)" "$(printf '%s' "$cwd" | nh_json_quote)" |
  sh "$dir/push-gate.sh" 2>&1)
if [ $? -eq 2 ]; then
  printf '{"decision":"deny","reason":%s}\n' "$(printf '%s' "$out" | nh_json_quote)"
  exit 0
fi
note=$(printf '%s' "$out" | nh_json_str systemMessage)
[ -n "$note" ] && allow "$(printf '%s' "$note" | nh_json_quote)"
allow
