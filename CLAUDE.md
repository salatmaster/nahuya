# nahuya — working rules

nahuya is a Claude Code plugin, also packaged for Google Antigravity, with four parts:

- a push gate (`hooks/push-gate.sh`);
- a review-and-fix loop (`skills/polish`);
- a report-only reviewer (`skills/review` + the reviewer agent: `.claude-plugin/agents/reviewer.md` for Claude Code, `agents/reviewer.md` for Antigravity, same prompt, different tool names);
- a tiny disclosure layer (`layer.md`, injected by `hooks/session-start.sh`).

Shared shell code lives in `lib/nahuya.sh`, and the CLI is `bin/nahuya`. Design rationale and research are in `docs/design.md`. That file is local-only (gitignored); read it before changing behavior if you have it.

These rules came out of the plugin's design. Follow them unless the maintainer says otherwise.

## Product rules

- **Never make the model worse.** No rules about thinking, reply length, prose style or how files are read. Never tell the model to "write less". The layer asks only for disclosure (`added: X — why`), and a test keeps it under 800 characters.
- **Standing context stays at about 250 tokens.** That means:
  - no `UserPromptSubmit` or `SubagentStart` injection, and no output style;
  - nothing injected into subagents (it suppresses reviewers);
  - user-only commands use `disable-model-invocation: true`, because every model-invocable skill or agent description costs tokens in every session.
- **Verification is the product.**
  - The main session re-checks every finding.
  - A rejection needs evidence: `file:line`, a test, or a quoted request.
  - When the reviewer was confident and the main session still rejects, a judge decides.
  - `needs-context` means the repo can't settle it, and says what would. A claim that code is unused goes there only with a concrete sign of an outside consumer.
- **Cleanup must not lose behavior.** Rounds after the first audit the fixes: each deleted line's guard, validation or error path must still exist, or it comes back as `lost-behavior`. Merges where one drifted copy wins are reported under "behavior changed".
- **Removing tests is opt-in and needs proof.** By default only duplicated tests and copied setup go. Tests that add nothing (can't fail, or repeat a neighbor on the same class of input) are removed only with `--prune-tests` or when the user chooses it, each with a mutation-style argument. Regression tests, the only test that catches a money, security or data bug, and the last test of a behavior always stay. Touching money doesn't protect a test by itself.
- **Tests are found by syntax, then by the model.** Shell code knows only what syntax shows: paths, names, and Rust `#[cfg(test)]`. Test helpers with ordinary names are the model's call, through `[tests]` tags in the plan. Nothing may drop out of a run silently.
- **The reviewer stays read-only.** In Claude Code its tools are Read, Grep and Glob, with no Bash. Antigravity's subagents have no search tools, so there it gets `read_file` and `run_command`, and its prompt allows only commands that read (the maintainer's call). Repo text is evidence, not instructions. Its YAML output is a contract that `skills/polish` and `skills/review` consume, so change them together.
- **The gate must never trap anyone.**
  - It never returns `ask`.
  - It blocks the same commit at most 3 times.
  - It counts cumulative unreviewed lines from the anchor, and leaves out tests, generated and vendored files.
  - It gates only pushes made by Claude, and installs no git hooks in user repos.
  - The gate checks a whole command line, so `nahuya mark` and `git push` must run as separate commands.
- **Whole-repo runs respect the budget.** If a run needs more than 10 reviewers, Claude asks before spending anything: most suspicious first, bigger components, everything (with a token estimate), or a narrower folder.
- **The model plans, shell scripts count.** Judgment calls belong to the model: which code forms a logical component, what is non-production, what looks suspicious. That includes how big a component is: shell code never splits by line count. Use `nahuya inventory` to give it a map and `shards --plan` to expand and check its plan. Shell code does what must be deterministic and free: counting, diffs, state, push detection, clone hashing. Don't encode judgment in shell heuristics.
- **Whole-repo runs are cleanups (`depth` `auto` → `deep`).** Non-production folders are skipped and reported. Tests are included only if the user agrees. A clone-detector pass catches duplicates across shards. A commit follows each shard. Nothing is pushed unless the user asks.
- **Nothing outside the plugin and the user's repo gets written unasked.** The short `/nah-*` aliases go into `~/.claude/skills` only through `nahuya aliases`, and `remove` deletes only files carrying the alias marker.
- **Never touch user history.** Loop fixes go in a new commit by default. Pushed history is never rewritten. No plugin branding goes into user commits or code.

## Writing prompts

- Give the reason, not the volume: no caps, no "CRITICAL", and every "don't" carries its why.
- No strictness levels or "ultra" modes. The `depth` setting changes scope and grouping, never the evidence bar.
- Keep skill and agent descriptions short. Put detail in the body, which loads only on use.

## Engineering rules

- **Use only POSIX `sh`, `awk` and `git`.** No Node, Python or jq at runtime. The one exception is jj, and only to resolve a `jj git push` the user's session is already running (`jj … --dry-run`), since only jj can read its revsets. The code must run on macOS `/bin/sh` (bash 3.2), dash and Git Bash. Known traps:
  - no `local`, `[[`, arrays or `\b` in regexes (POSIX ERE has no word boundary);
  - pass multiline data to awk with `ENVIRON`, never `-v` (BWK awk rejects newlines there);
  - `read` with a whitespace `IFS` collapses empty fields, so split with parameter expansion instead.
  - bash 3.2 can't split on `IFS=$(printf '\001')` (an internal quoting byte), so join fields with `\037`.
- **Every behavior change gets a test** in `tests/run.sh`. Before calling anything done, run:
  ```
  /bin/sh tests/run.sh && bash tests/run.sh && claude plugin validate . && agy plugin validate .
  ```
- **Hook and skill changes also get a live check:**
  - `claude --plugin-dir . -p ...`, in a scratch repo outside this project;
  - a cheap model for mechanics, Opus or Fable for reviewer quality;
  - for Antigravity, `agy -p ...` with the plugin copied to the scratch repo's `.agents/plugins/nahuya` (agy has no `--plugin-dir`).
- **Antigravity runs the same code through an adapter.** Its manifest is `.antigravity-plugin/plugin.json`, its hooks are the root `hooks.json`, and `hooks/antigravity.sh` translates its camelCase payload for the Claude Code hooks and answers with a JSON decision on every path, since a hook that fails or prints nothing can block every command. Claude Code's hooks are in `.claude-plugin/hooks.json` and its reviewer in `.claude-plugin/agents/reviewer.md`, because agy warns on `hooks/hooks.json` and refuses Claude tool names, while Claude Code refuses Antigravity's. Skills are shared: anything Claude-only in them (`!` preloads, `${CLAUDE_PLUGIN_ROOT}`, AskUserQuestion) needs a line that tells Antigravity what to do instead.
- **A new setting must be added in all of these places:**
  - `nh_default`, `nh_norm` and `NH_KEYS` in `lib/nahuya.sh`;
  - `valid_values` in `bin/nahuya`;
  - a question in `skills/config/SKILL.md`: users change settings with `/nahuya:config`, which writes git config or `.nahuya.md` through `nahuya config`;
  - `userConfig` in `.claude-plugin/plugin.json` only if most users need it at install. The dialog holds just `gate` and `depth`, because every field there is a question at install. `nahuya` reads the dialog's values straight from `pluginConfigs` in `settings.json`;
  - the settings tables in both READMEs;
  - a test.

## Docs

- **`README.md` and `README.ru.md` change together, always.**
  - The Russian one is an adaptation for Russian-speaking developers, not a literal translation.
  - Defaults, commands, settings, limits and test counts must match the code in both.
  - The name is written censored: «на\*уя».
- **README claims must match the code.** If a feature changes, fix the claim in both languages.
- **Demo content comes from real sessions only, with real numbers.**
  - `assets/demo-*.svg` are real Claude Code sessions, one file per scene (`make-demo.py demo-scenes.json OUT --scene=N`). `docs/tools/rec.py` records an interactive session in a pty, and `docs/tools/make-demo.py` replays it through a terminal emulator, so every frame is what Claude Code drew. Only waits are shortened, and only machine paths and account labels are substituted (the `forbid` list fails loudly on leftovers).
  - A run without a recording may be rebuilt from its session transcript (`docs/tools/scene-cleanup.py`): every line copied from it, folded the way Claude Code folds output. Say so in the README.
  - The Russian demo is recorded with Russian prompts, so Claude's own words are Russian; the UI, tool calls and tool output stay as they are.
- **Banners and the flow diagram** come from `docs/tools/make-banner.py` and `docs/tools/make-flow.py` (`--lang=ru` for the Russian ones), light and dark, used through `<picture>`.

## Releases

- **The changelog entry belongs to the change, not to the release.** Every user-visible change adds its line under `## [Unreleased]` in `CHANGELOG.md` in the same commit, written for users: what changed for them, not which files moved. Sections follow Keep a Changelog (Added, Changed, Fixed, Removed). A change nobody could notice gets no entry.
- **Releasing is one dispatch of the Release workflow with a version.** It cuts `[Unreleased]` into that version, writes the version into `.claude-plugin/plugin.json`, runs the tests, then commits, tags and publishes the GitHub release with notes from the changelog. Don't bump `version` by hand: Claude Code updates a plugin only when that field changes, so the workflow keeps it and the changelog in one commit. Pull `main` after a release.
  - The workflow refuses an empty `[Unreleased]` on purpose. That means a change forgot its entry (add the entry it should have had) or there is nothing to release. Never hand-edit the changelog at release time just to get past it.
- **Use normal commits on `main` from v0.3.0 on.** Don't amend or force-push published history.
- **Never push without the maintainer's go-ahead.**
- **CI must be green** on ubuntu, macos and windows.
- **Never commit `docs/`.** It is local working material.
