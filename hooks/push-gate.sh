#!/bin/sh
# nahuya pre-push gate (PreToolUse on Bash).
# Exit 0 lets the command run; exit 2 blocks it and stderr goes to Claude.
# Any unexpected failure lets the command run: the gate must never break a session.

NH_ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 0
. "$NH_ROOT/lib/nahuya.sh" || exit 0

input=$(cat)
case $input in *git*|*gh*) ;; *) exit 0 ;; esac
cmd=$(printf '%s' "$input" | nh_json_str command)
case $cmd in *git*|*gh*) ;; *) exit 0 ;; esac
cwd=$(printf '%s' "$input" | nh_json_str cwd)
[ -n "$cwd" ] || cwd=$PWD

aliases=$(cd "$cwd" 2>/dev/null && git config --get-regexp '^alias\.' 2>/dev/null |
  awk '/push/ { sub(/^alias\./, "", $1); printf "%s ", $1 }')
pushes=$(nh_detect_pushes "$cmd" "$aliases")
[ -n "$pushes" ] || exit 0

# What a `jj git push` with arguments $2 (joined by \037) would send from $1:
# "bookmark<TAB>commit" per bookmark it adds or moves, exit 1 if jj failed.
# --dry-run changes nothing.
jj_targets() (
  cd "$1" 2>/dev/null || exit 0
  ifs=$IFS; IFS=$(printf '\037'); set -f
  # shellcheck disable=SC2086
  set -- $2
  IFS=$ifs; set +f
  out=$(jj "$@" --dry-run --color=never 2>&1) || exit 1
  printf '%s\n' "$out" | awk '
    $1 == "bookmark:" && $3 ~ /^\[(add|move)$/ { h = $NF; sub(/\]$/, "", h); print $2 "\t" h }
    $1 ~ /^(Add|Move)$/ && $2 == "bookmark" || $2 ~ /^(forward|backward|sideways)$/ && $3 == "bookmark" {
      print ($2 == "bookmark" ? $3 : $4) "\t" $NF }'
)

# One push target: returns 2 to block (message on stderr), 0 to allow.
# $3: the branch (a jj bookmark) being pushed; $4: jj (resolved by jj), jj? (not).
gate() (
  nh_enter_repo "$1" || exit 0
  [ "$(nh_cfg gate)" = on ] || exit 0
  nh_resolve_tip "$2" || exit 0
  # jj keeps git's HEAD detached, so `nahuya mark` keeps one anchor for the repo;
  # the bookmark still decides which earlier pushes are this branch's own.
  anchor=$(nh_anchor "$NH_TIP" "$NH_BRANCH") || exit 0
  added=$(nh_count_added "$anchor" "$NH_TIP" "${3:-$NH_BRANCH}")
  # The hook runs before the command, so in `git commit … && git push` the commit
  # doesn't exist yet. Count the work that command is about to commit too: new
  # files only if it runs `git add`, since a bare commit never picks them up.
  # jj tracks new files itself, and its working copy is a commit that a push can
  # carry, so when jj couldn't say what goes out, count the working copy too.
  pending=0
  if [ "$NH_TIP" = "$(git rev-parse -q --verify HEAD 2>/dev/null)" ]; then
    case $4:$cmd in
      jj\?:*|jj:*commit*|jj:*squash*) pending=$(nh_count_uncommitted) ;;
      jj:*) ;;
      *commit*) case $cmd in *" add "*|*" add"|*" stage "*) pending=$(nh_count_uncommitted) ;; *) pending=$(nh_count_uncommitted tracked) ;; esac ;;
    esac
  fi
  added=$((${added:-0} + ${pending:-0}))
  threshold=$(nh_cfg threshold)
  [ "${added:-0}" -ge "$threshold" ] 2>/dev/null || exit 0

  # Loop guard: never block the same commit more than 3 times.
  count=0
  if [ -f "$NH_STATE/blocks" ]; then
    read -r sha n < "$NH_STATE/blocks"
    [ "$sha" = "$NH_TIP" ] && count=${n:-0}
  fi
  if [ "$count" -ge 3 ]; then
    # Move the anchor too, or every later commit would start three more blocks.
    rm -f "$NH_STATE/blocks"
    mkdir -p "$NH_STATE/anchors" && printf '%s\n' "$NH_TIP" > "$NH_STATE/anchors/$(nh_branch_key "$NH_BRANCH")"
    msg="nahuya: letting this push through unreviewed: it was blocked 3 times at $(nh_short "$NH_TIP") without a completed review. The gate counts only commits after it from now on."
    printf '{"systemMessage":"%s","hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"%s"}}\n' "$msg" "$msg"
    exit 0
  fi
  printf '%s %s\n' "$NH_TIP" "$((count + 1))" > "$NH_STATE/blocks"

  cat >&2 <<EOF
nahuya: push blocked, nothing in this command ran. $added unreviewed added lines of non-test code since $(nh_short "$anchor")$([ "$pending" -gt 0 ] && echo ", $pending of them not committed yet") (threshold $threshold).
Commit anything the blocked command was going to commit, then run the nahuya:polish skill with no arguments. It re-runs the push when it finishes.$([ -n "$4" ] && printf '\n%s' "This is a jj repo: if the code being pushed is in the working-copy commit (@), run \`jj new\` first, so the review sees it as committed.")
If most of these lines are code that doesn't ship (one-off scripts, experiments), stop instead and tell the user which folders. Suggest they add them to \`exclude:\` in .nahuya.md at the repo root, which leaves them out from now on. Editing that file is their call, so don't edit it yourself.
Skipping review is the user's call (/nahuya:skip), so don't work around the gate. If you are a subagent, stop and report this to your caller.
EOF
  exit 2
)

status=0
while IFS= read -r line; do
  [ -n "$line" ] || continue
  dir=${line%%"$NH_TAB"*}; tip=${line#*"$NH_TAB"}
  case $dir in
    '') target=$cwd ;;
    /*|[A-Za-z]:*) target=$dir ;;
    *) target=$cwd/$dir ;;
  esac
  case $tip in
    jj:*)
      # When jj fails, or an earlier part of the command changes what the push
      # will see, count everything up to the working copy instead.
      case $cmd in
        *"jj bookmark"*|*"jj b "*|*"jj commit"*|*"jj ci"*|*"jj describe"*|*"jj desc"*|*"jj squash"*|*"jj new"*|*"jj edit"*|*"jj rebase"*|*"jj abandon"*)
          targets="${NH_TAB}HEAD${NH_TAB}?" ;;
        *) targets=$(jj_targets "$target" "${tip#jj:}") || targets="${NH_TAB}HEAD${NH_TAB}?" ;;
      esac
      [ -n "$targets" ] || continue
      while IFS= read -r t; do
        b=${t%%"$NH_TAB"*}; sha=${t#*"$NH_TAB"}; how=jj
        case $sha in *"$NH_TAB"*) how=jj?; sha=${sha%%"$NH_TAB"*} ;; esac
        gate "$target" "$sha" "$b" "$how"
        [ $? -eq 2 ] && { status=2; break; }
      done <<EOT
$targets
EOT
      ;;
    *) gate "$target" "$tip"; [ $? -eq 2 ] && status=2 ;;
  esac
  [ $status -eq 2 ] && break
done <<EOF
$pushes
EOF
exit $status
