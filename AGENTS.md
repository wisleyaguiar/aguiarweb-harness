# AGENTS.md

Guidance for coding agents working on this repository: the bc-harness plugin itself, not a project that uses it.

## What this is

A plugin for Claude Code, Codex, Antigravity, and OpenCode, made of Markdown (`commands/`, `agents/`, `skills/`, `profiles/`), Bash (`scripts/`), and one TypeScript entry that OpenCode loads as is (`opencode/index.ts`). There is no build step. The file map is in [README.md § Repository structure](README.md#repository-structure).

The commands run inside the user's project, not here, so they cannot `@`-include files from the plugin root.

## Checks

Run the same checks as CI (`.github/workflows/check.yml`) before you commit:

```bash
scripts/check-shell.sh
scripts/check-init-drift.sh
scripts/check-codex-plugin.sh
scripts/test-ralph.sh
claude plugin validate . --strict
```

## Rules

- Don't add a root `CLAUDE.md`. Claude Code reads this file directly, and `claude plugin validate --strict` (CI) rejects a `CLAUDE.md` at the plugin root.
- Change `README.md` and `README.pt-BR.md` together. They mirror each other.
- `skills/*/SKILL.md` are thin wrappers that read `commands/*.md` and `agents/*.md`. Put behavior in the command or agent, not in the wrapper.
- The routers (`commands/init.md`, `plan.md`, `ai-context.md`) hold no template or interview content. The agents and `commands/init/*.md` own it.
- Scripts must run on macOS Bash 3.2: no `declare -A`, `mapfile`, `${var,,}`, or fractional `read -t`. `test-ralph.sh` greps `ralph.sh`, `ralph-watch.sh`, `sail-guard.sh`, and `check-*.sh` for these, but CI runs on Linux only: the real Bash 3.2 and BSD tools are tested on a Mac before each release.
- Commands never write to git. Only `ralph.sh` commits, once per validated phase. One exception: `/security:recon` adds `/.spec/security/` to `.git/info/exclude` (unless the project already tracks it), so audit files and proofs of concept never reach a remote.
- Commit messages follow Conventional Commits, for example `fix(ralph): ...` or `chore(release): ...`.

## Releases

Installed users get changes only when the version changes. To release:

1. On a Mac with tmux installed, run the checks on the system Bash 3.2. Don't release if one fails:

   ```bash
   (export PATH="/bin:$PATH" RALPH_NO_TIMEOUT_BIN=1
   case "$(bash -c 'echo $BASH_VERSION')" in 3.2*) ;; *) echo "expected Bash 3.2 first in PATH"; exit 1 ;; esac
   scripts/check-init-drift.sh && scripts/check-codex-plugin.sh && scripts/test-ralph.sh)
   ```

2. Move the `[Unreleased]` notes in `CHANGELOG.md` under a new `## [x.y.z] - YYYY-MM-DD` heading.
3. Bump `version` in `.claude-plugin/plugin.json`, `.codex-plugin/plugin.json`, `plugin.json`, and `package.json`, and the `bc-harness--v<version>` tag in the OpenCode install command of both READMEs. Never set a version in `.claude-plugin/marketplace.json`.
4. Commit as `chore(release): bump version to x.y.z`, then run `claude plugin tag` to create the `bc-harness--vx.y.z` tag.
