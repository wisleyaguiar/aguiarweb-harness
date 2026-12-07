# Testing

The offline checks (shell, init drift, manifests, the ralph suite, `claude plugin validate --strict`) are listed in [AGENTS.md § Checks](AGENTS.md#checks). CI runs them on every pull request.

This file records what ran on a real host, and what has not run yet. A check that did not run is not a pass.

## Host test record

Add a row for each run. Name the version, the date, and exactly what ran.

| Host | Version | Date | What ran | Result |
|---|---|---|---|---|
| OpenCode | 2.4.5 | 2026-12-06 | `opencode plugin add 'github:wisleyaguiar/aguiarweb-harness#bc-harness--v0.13.0'`: installed at the tag commit `8519ddd`, and the 8 commands loaded once. Added next to the bare spec, it kept both entries (two `bc-harness` plugins) until the bare one was removed. While both entries existed, `opencode plugin check` reported the tag as `check failed` and the bare spec as `update available`, after a docs-only merge on `main`. With the tag alone, `plugin check` reported it `current` and `plugin update` on it found nothing to update (both exit 0). | pass |
| OpenCode | 2.4.5 | 2026-12-06 | `opencode plugin update` on the `github:wisleyaguiar/aguiarweb-harness` install: bc-harness moved to the head of `main` (`605bcc7`, the release merge, `package.json` at 0.13.0), not to the tag commit `8519ddd`, and the 8 commands loaded. The 0.12.0 copies stay in the cache. | pass |
| OpenCode | 2.4.5 | 2026-12-06 | User report: a `/bc-harness-*` command typed in the OpenCode terminal interface worked, with the plugin from the PR #25 branch. After the merge, the plugin installed with `github:wisleyaguiar/aguiarweb-harness` (from `main`) listed the 8 commands in `command.list`. | pass |
| OpenCode | 2.4.5 | 2026-12-05 | Plugin installed from a `git+file://` copy of the repo, in a temp repo with a finished ralph run: `/bc-harness-retro` sent through the server route `session.command`; the session read `skills/bc-harness-retro/SKILL.md` and `commands/retro.md` from the OpenCode install directory and wrote the retrospective. On a local-path install, `command.list` showed the 8 commands. | pass |
| OpenCode | 2.4.5 | 2026-12-05 | Same plugin, local path and git install, in a temp repo with `vendor/bin/sail`: the model received the sail-guard message for `php artisan migrate --pretend` (local path) and `php artisan about` (git install), and `echo hi` ran. Before the `rtk` prefix change, the hook received the command as `rtk php artisan …` on this machine and the guard let it pass: a local RTK plugin rewrites the command in its own `execute.before` hook, which ran first. | pass |
| OpenCode | 2.4.5 | 2026-12-05 | A skill registered with `autoinvoke: false` and called as `@bc-harness-retro` in `opencode run`: the model loaded it in 1 of 8 runs. `opencode run "/bc-harness-retro …"` did not dispatch the command either. This is why the plugin registers commands and the README sends the user to the interface. | fail (design changed) |
| OpenCode | 2.4.5 | 2026-12-05 | `ralph.sh --engine opencode --test-cmd ./check.sh` on a one-phase plan in a temp repo: implementation, gate 2 green, gate 3 confirmed 2/2 tasks from the disposable worktree, one commit, worktree removed. The commit also took `.serena/`, written by an MCP server from the global OpenCode config; gate 3 reported it as `SCOPE: WARN`. | pass |
| OpenCode | 2.4.5 | 2026-12-05 | `opencode run`: exit 0 on success and 1 with `Model unavailable`; a prompt that starts with `--` fails without the `--` separator; TERM on the CLI while a shell command ran stopped the session, with the background service and with `--standalone`; a session started inside a git worktree wrote only there. | pass |
| Antigravity (agy CLI) | 1.5.25 | 2026-12-05 | `agy plugin validate .` with the root `package.json` and `opencode/` | pass, `skills 8 · agents 7 · hooks 1`, the 3 known warnings |
| Local macOS: bash 5 and `/bin/bash` 3.2 | — | 2026-12-05 | `scripts/test-ralph.sh` (367 asserts; new cases 55 and 56 for the opencode engine), `scripts/check-shell.sh`, `scripts/check-init-drift.sh`, `scripts/check-codex-plugin.sh`, `claude plugin validate . --strict` (Claude Code 2.1.337, with the root `package.json`) | pass |
| Claude Code | 2.1.319 | 2026-11-09 | `claude -p` (haiku) with `--setting-sources project,local --strict-mcp-config` in a temp repo, for #17: a skill in `.claude/skills/` was listed and ran through the `Skill` tool (its marker came back); a command in `.claude/commands/` was listed; `bc-harness@beer-and-code` enabled in the project `.claude/settings.json` listed its skills, commands (`init:*` too), and agents, with `mcp_servers: []`; a control run without that `settings.json` listed none of them; skills in `~/.claude/skills/` were absent from both runs | pass |
| Claude Code | 2.1.319 | 2026-11-09 | `claude -p` with `--setting-sources project,local --strict-mcp-config` (and `--mcp-config .mcp.json` before `-p`), OAuth login, in a temp repo: 25 tools, 0 MCP, 0 hooks, no `advisor`; the project `CLAUDE.md` still applied; the user `CLAUDE.md` did not load (control run without the flags did); the prompt after `--mcp-config` was not consumed as a config file; a hook passed with `--settings` and a hook in the project `.claude/settings.json` both fired in the same session, and the `sail-guard` JSON that `ralph.sh` builds blocked `php artisan --version` in a fake Sail repo; `playwright@claude-plugins-official` enabled in a project `.claude/settings.json` loaded, but its MCP server did not; the same server copied into `mcpServers` of the project `.mcp.json` connected (25 playwright tools) | pass |
| Claude Code | 2.1.319 | 2026-11-09 | TaskStop on a background Bash task: TERM to the whole process group, then SIGKILL about 1 s later; a bash parent blocked on a foreground child that ignores TERM never ran its trap. `ralph.sh` (mock claude engine) stopped by TaskStop mid-session in phase 2: `run.tsv` closed as `META status failed` with `ended`, the session got TERM, no process left | pass |
| Local macOS: bash 5 and `/bin/bash` 3.2 | — | 2026-11-09 | `scripts/test-ralph.sh` (355 asserts; case 54 red against the `ralph.sh` before the `bg_wait` change, green with it), `scripts/check-shell.sh`, `scripts/check-init-drift.sh`, `scripts/check-codex-plugin.sh`, `claude plugin validate . --strict` | pass |
| Claude Code | 2.1.319 | 2026-11-09 | `claude -p --output-format stream-json` (haiku, isolated): the `/retro` cost awk read the real `result` event, one row per model (the event repeats the models under `model_usage_since_last_result`) | pass |
| Local macOS: bash 5 and `/bin/bash` 3.2, BSD awk | — | 2026-11-09 | `scripts/test-ralph.sh` (353 asserts; the 2 new cost asserts in case 43 red against the `retro.md` before the cost table, green with it), `scripts/check-shell.sh`, `scripts/check-init-drift.sh`, `scripts/check-codex-plugin.sh`, `claude plugin validate . --strict` | pass |
| Local macOS: bash 5 and `/bin/bash` 3.2 | — | 2026-11-09 | `scripts/test-ralph.sh` (350 asserts; cases 52 and 53 red against the `ralph.sh` before the `BLOCKED`/`SCOPE` change, green with it; the `/retro` block missed `BLOCKED` before its `retro.md` change), `scripts/check-shell.sh`, `scripts/check-init-drift.sh`, `scripts/check-codex-plugin.sh`, `claude plugin validate . --strict` | pass |
| Local macOS: bash 5 and `/bin/bash` 3.2 | — | 2026-11-09 | `scripts/test-ralph.sh` (335 asserts; case 51 red without its `ralph.sh` change, green with it), `scripts/check-shell.sh`, `scripts/check-init-drift.sh`, `scripts/check-codex-plugin.sh`, `claude plugin validate . --strict` | pass |
| GitHub Actions: `check` (Ubuntu) and `bash32` (macOS, `/bin/bash` 3.2) | — | 2026-11-04 | CI on PRs #5–#10 (`wisleyaguiar/aguiarweb-harness`) | pass |
| Local macOS: bash 5 and `/bin/bash` 3.2 | — | 2026-11-04 | `scripts/test-ralph.sh` (327 asserts; case 50 red without its `ralph.sh` change, green with it), `scripts/check-shell.sh`, `scripts/check-init-drift.sh`, `scripts/check-codex-plugin.sh` | pass |
| Claude Code | 2.1.318 | 2026-11-04 | `claude plugin validate . --strict` with `omitClaudeMd` on the three `ai-context-*` agents and the new `plan-reviewer` | pass |
| Antigravity (agy CLI) | 1.5.0 | 2026-11-04 | `agy plugin validate .` with the same changes | pass, `agents 7`, the 3 known warnings (`AGENTS.md`, `commands/`, `hooks/hooks.json`) |
| Antigravity (agy CLI) | 1.4.7 | 2026-10-24 | Workspace skill and a temporary plugin with `disable-model-invocation`: the model does not see the skill; the user runs it as `/<plugin>:<skill>` | pass |
| Codex CLI | 0.164.0 | 2026-10-24 | `codex exec` with bc-harness installed from a local-path marketplace: the sail-guard hook blocked `php artisan --version` | pass |

## Not run live yet

- OpenCode Desktop: a slash command typed there.
- OpenCode: `/bc-harness-init`, `/bc-harness-plan`, and `/bc-harness-ai-context` end to end, with their subagents.
- OpenCode: whether a second install of the same `git+file://` spec refreshes the cached copy. One retry with a new path worked, but it also waited for the commands to load, so the cause was not isolated.
- OpenCode: moving a tag-pinned install to the next release tag (0.13.0 is the first tag with the OpenCode files).
- Codex with the root `package.json` and `opencode/` in the plugin folder.
- `ralph.sh --engine opencode`: a fix cycle, a usage-limit wait (no real limit message seen; the generic pattern applies), `RALPH_VERIFY_MODEL`, and a run on Linux.
- `/init` hopping to an `init:*` command through the Skill tool in Claude Code.
- `/plan` with the planner rules (file actions, reuse, no decision left open), the RIGID coverage check, the position-criterion rule, the small-surface tier, `plan-reviewer` on a `standard` feature, and the ralph readiness list (#17).
- `omitClaudeMd` keeping `CLAUDE.md` and `AGENTS.md` out of an agent's starting context.
- `ralph.sh` writing the regression note on a real run.
- `/ai-context` listing `missing path:` warnings on a real repo.
- `/ai-context` marking a deduced rule `(inferida)`, and `/plan` warning on a stale context tree; the warning's git snippet was checked on a scratch repo only (11 cases, merges and same-second commits included, Bash 3.2 and zsh).
- Codex install from the GitHub marketplace.
