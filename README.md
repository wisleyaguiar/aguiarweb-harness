# Beer and Code Harness (`bc-harness`)

> 🇧🇷 [Documentação em português](README.pt-BR.md)

> Fork of [beerandcodeteam/beer-and-code-harness](https://github.com/beerandcodeteam/beer-and-code-harness). Releases (`bc-harness--v*` tags) are published here, in [wisleyaguiar/aguiarweb-harness](https://github.com/wisleyaguiar/aguiarweb-harness); the original repository has no release tags.

A plugin for [Claude Code](https://claude.com/claude-code), [OpenAI Codex](https://developers.openai.com/codex/), [Google Antigravity](https://antigravity.google/), and [OpenCode](https://opencode.ai/) with commands, skills, agents, and scripts that take a project from idea to implementation in a structured way: formal specification, phased planning, and autonomous execution with mechanical validation — while keeping a human in control at every decision point.

The harness is **stack-agnostic**: language, framework, commands, and conventions are defined by the project's own documents (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, the `.spec/` chain), never by the harness.

## Workflow overview

```
 IDEA                                              CODE
   │                                                 ▲
   ▼                                                 │
 /init:project-description  ──┐                      │
 /init:user-stories           │  init chain          │
 /init:database-schema        │  (.spec/init/)       │
 /init:project-phases       ──┘                      │
   │                                                 │
   │            /plan "<feature description>"        │
   │            (.spec/features/<slug>/)             │
   ▼                                                 │
 project-phases.md  or  PHASES.md ────────► scripts/ralph.sh
                                            (autonomous execution
                                             with 4 gates)

 /ai-context ─► AGENTS.md + docs/agents/*  (documents the ALREADY implemented
                                            code; feeds /plan and ralph)
```

Three independent pipelines that fit together:

1. **`/init`** — from zero to a project build plan (description → user stories → schema → phases).
2. **`/plan`** — from a feature description to a formal SPEC + phased plan, ready for execution.
3. **`ralph.sh`** — executes any phase document autonomously, one fresh agent session per phase, with mechanical gates and one commit per completed phase.

Cross-cutting: **`/ai-context`** keeps the context tree (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `docs/agents/*.md`) in sync with the real code.

After a run: **`/retro`** reads what `ralph.sh` left in `.phases/` and ranks the changes that would make the next run pass sooner.

In progress: a **security audit** pipeline. **`/security:recon`** maps the request lifecycle and inventories every entry point into a `ralph.sh`-executable document; **`/security:sandbox`** builds the isolated environment where proofs of concept will run. **`ralph.sh --profile security`** audits each item in a fresh session, with proofs of concept run by ralph inside the sandbox, and on later runs re-analyzes only what changed. **`/security:triage`** consolidates the findings by root cause, records the developer's decisions, and writes `FIXES.md`, which `ralph.sh` applies like any phase document — the next audit run and triage report the fixed findings as resolved.

## Installation

### Claude Code

Add this repository as a marketplace, then install the plugin:

```
/plugin marketplace add wisleyaguiar/aguiarweb-harness
/plugin install bc-harness@beer-and-code
```

From a local clone, pass its path to `/plugin marketplace add` instead.

Commands are namespaced: `/bc-harness:init`, `/bc-harness:plan`, etc. (abbreviated without the namespace throughout this document).

### Codex

Add the Git marketplace and install the plugin:

```bash
codex plugin marketplace add wisleyaguiar/aguiarweb-harness --ref main
codex plugin add bc-harness@beer-and-code
```

Start a new Codex conversation after installation. Open `/hooks` once to review and trust the bundled `sail-guard` hook.

### Antigravity

Install from a local clone (CLI) or drop the folder into `.agents/plugins/` (workspace) or `~/.gemini/config/plugins/` (global):

```bash
git clone https://github.com/wisleyaguiar/aguiarweb-harness.git
agy plugin install ./aguiarweb-harness
```

The root `plugin.json` and `hooks.json` are the Antigravity manifest and hooks; the same `skills/` and `agents/` are loaded, and `sail-guard` runs on `run_command`. Skills have the same names as the Codex column below, with the plugin prefix: `/bc-harness:bc-harness-plan`.

### OpenCode

Requires OpenCode 2.x. Install a release tag from the Git repository:

```bash
opencode plugin add 'github:wisleyaguiar/aguiarweb-harness#bc-harness--v0.16.0'
```

The root `package.json` and `opencode/index.ts` are the OpenCode package. It registers one slash command per workflow, with the names of the Codex column below and a slash: `/bc-harness-plan`. It also runs `sail-guard` before every shell command.

A tag never moves. To get a new release, remove the old spec and add the new tag; a second `opencode plugin add` keeps both installs. A spec without a tag installs the head of `main`, and `opencode plugin update` moves it to the newest commit, released or not.

Type the commands in the OpenCode interface. `opencode run` does not dispatch slash commands: it sends `/bc-harness-plan` to the model as plain text.

| Workflow | Claude Code | Codex |
|---|---|---|
| Init router | `/bc-harness:init` | `$bc-harness-init` |
| Project description | `/bc-harness:init:project-description` | `$bc-harness-init-project-description` |
| User stories | `/bc-harness:init:user-stories` | `$bc-harness-init-user-stories` |
| Data/content model | `/bc-harness:init:database-schema` | `$bc-harness-init-database-schema` |
| Project phases | `/bc-harness:init:project-phases` | `$bc-harness-init-project-phases` |
| Feature planning | `/bc-harness:plan` | `$bc-harness-plan` |
| Agent context | `/bc-harness:ai-context` | `$bc-harness-ai-context` |
| Run retrospective | `/bc-harness:retro` | `$bc-harness-retro` |

The command sections below use the shorter Claude syntax; all hosts execute the same canonical workflow files.

The workflows run only when you call them by name. Claude Code applies this to `/init`, `/plan`, `/ai-context`, and `/retro`; Codex and Antigravity apply it to every skill; OpenCode registers the workflows as commands, which only the user starts. The Antigravity docs don't list `disable-model-invocation`, but Antigravity CLI 1.4.7 honors it; the App and IDE are untested. On every host, `/init` hands off to the next `init` step itself.

`ralph.sh` is a standalone bash script — copy or reference `scripts/ralph.sh` and run it directly in the target project's repository.

**ralph.sh prerequisites:**

- Codex engine: `npm install -g @openai/codex` + `codex login` (ChatGPT or API key)
- Claude engine: `npm install -g @anthropic-ai/claude-code` + `ANTHROPIC_API_KEY`
- Antigravity engine: [Antigravity CLI](https://antigravity.google/docs/cli) (`agy`) installed and signed in
- OpenCode engine: [OpenCode](https://opencode.ai/docs/) 2.x with a provider connected. Sessions run with `--auto` and load your global OpenCode config (plugins, MCP servers); the verifier runs in a disposable git worktree, like the agy one
- Root of a git repository with a **clean** working tree

## Commands

### `/init` — init chain router

Shows the state of the `.spec/init/` artifacts (present / absent / stale) and **invokes the next command in the chain** (one hop per run — re-run `/init` to advance). Writes nothing itself; all authoring lives in the invoked `init:*` command.

The chain, in order:

| # | Artifact | Command | Inputs |
|---|---|---|---|
| 1 | `.spec/init/project-description.md` | `/init:project-description` | — (head of chain) |
| 2 | `.spec/init/user-stories.md` | `/init:user-stories` | project-description |
| 3 | `.spec/init/database-schema.md` | `/init:database-schema` | description + stories |
| 4 | `.spec/init/project-phases.md` | `/init:project-phases` | description + stories + schema |
| — | `.spec/init/design/` | manual (optional) | — |

Every generated artifact carries a **stamp** of its inputs on line 3 (`file@sha256:<12 chars>`). If an input changes later, `/init` detects it and reports the downstream artifact as *stale* — re-running the corresponding command is upsert-safe: it interviews only about the deltas and refreshes the stamp.

- **`/init:project-description`** — interviews the developer, discovers the stack, and produces a structured project description.
- **`/init:user-stories`** — derives structured, testable user stories from the description.
- **`/init:database-schema`** — derives a suggested database schema in DBML.
- **`/init:project-phases`** — plans the build into numbered, agent-ready phases with tasks, acceptance criteria, and feature tests. **This is `ralph.sh`'s default input.** Reads `.spec/init/design/` when present (screen/component refs).

### `/plan` — feature planning pipeline

```
/plan "<feature description or path to a description file>"
```

Produces, under `.spec/features/<slug>/`:

| Artifact | Content |
|---|---|
| `SPEC.md` | Formal specification in GEARS syntax, with RIGID/FLEXIBLE sections, AS IS / TO BE diagrams, and binary acceptance criteria |
| `PLAN.md` | What spans tasks: TO BE diagram, phase table (phases sized for one ralph session), risks, manual prerequisites, open questions, assumptions |
| `PHASES.md` | The tasks — their only copy — in the format `ralph.sh` executes: files, change, coverage, acceptance criterion, tests, and risk per task |
| `openapi.yaml` / `service.proto` / `asyncapi.yaml` | Formal contracts, when the SPEC declares an API surface (conditional) |

Key characteristics:

- **No issue tracker** — the confirmed description + ACs are the source of truth. No Jira.
- **Complexity tier** (`light` / `standard` / `complete`) classified from objective signals (requirement count, size, multi-repo, contracts, messaging), shown with the signal that set it so you can correct it; a small change (≤ 5 files, no schema change, no API route) is `light` whatever its requirement count, and small items (≤ 2 files each) count as one; adjusts SPEC depth, whether the clarifier analysis runs, and contract emission.
- **Human checkpoints** at every step: confirmation of the normalized input, SPEC approval, ambiguity resolution, decomposition sign-off.
- **Clarifier** — when the SPEC has `[NEEDS CLARIFICATION]` markers, each carries its options and a suggestion, and the router asks them directly. With no markers, on `complete` (or when you report doubts), the clarifier first analyzes the SPEC and returns prioritized questions. Either way the clarifier then applies your answers to the SPEC in-place.
- **Fresh-context plan review** (`standard` / `complete`) — `plan-reviewer` reads only what a `ralph.sh` session reads (project docs, init chain, SPEC, PLAN, PHASES), paraphrases the plan, and flags decisions left to the implementer, missing files, and acceptance criteria that cannot be checked. Blockers go back to the planner once, which edits only the named tasks; round 2 re-checks only the round-1 findings. The rest reaches the decomposition checkpoint.
- **Cost controls** — the router only checks which files exist and never reads them. The specifier writes a code map (`.handoff/exploration.md`) that the clarifier and the planner read before the code. SPEC and PLAN anchor code by symbol, never by line number. On Claude Code, the answer-applying clarifier and the planner's fixes run on `sonnet`, unless you asked for other models.
- **Architecture gate** — requires `AGENTS.md` / `docs/agents/` (or warns and flags `architecture_reference_status: missing`). The pipeline never plans silently without architecture context. It also lists the ralph commits made since the last commit that touched the tree, so you decide whether to re-run `/ai-context`; it never blocks.
- **Ralph readiness** — at the decomposition checkpoint, `/plan` asks whether ralph will run the plan with `--engine claude`. If yes, the summary lists what a task needs and the [isolated session](#session-isolation-claude-engine) won't find: an MCP server missing from `.mcp.json`, a skill outside `.claude/skills/` and the project's plugins, a test command. It only suggests; you apply the changes.
- **Never writes application code.** The close-out points at the execution handoff:

```bash
./ralph.sh .spec/features/<slug>/PHASES.md
```

### `/ai-context` — canonical context tree

```
/ai-context [path] [+id] [-id] [--adopt]
```

Generates or refreshes 11 artifacts from the **implemented code** (never reads `.spec/`):

| Artifact | Content |
|---|---|
| `AGENTS.md` | 6 sections: commands, conventions, behavioral rules, setup, references, docs index |
| `CLAUDE.md` | ≤ 400-byte redirect importing `@AGENTS.md` |
| `GEMINI.md` | ≤ 400-byte redirect with `@AGENTS.md` (Gemini CLI import; Antigravity reads `AGENTS.md` natively) |
| `docs/agents/project_overview.md` | Purpose, consumers, macro flow |
| `docs/agents/architecture.md` | Style, layout, layer responsibilities |
| `docs/agents/tech_stack.md` | Language, framework, runtime, test tooling |
| `docs/agents/coding_guidelines.md` | ≥ 3 observed patterns + enforcement |
| `docs/agents/domain_rules.md` | Business rules as implemented |
| `docs/agents/api_contracts.md` | Endpoints, payloads, message formats |
| `docs/agents/data_model.md` | Entities, storage, migrations |
| `docs/agents/dependencies.md` | External services, internal libs, shared infra |

Core rules:

- **Idempotent** — safe upsert; re-running updates only what drifted. In `AGENTS.md` and `docs/agents/`, a re-run checks each fact against the code, keeps the wording of what still holds, and edits only the rest, so the diff shows real changes. A section outside the template is kept and listed; a claim nothing backs is deleted and named in the summary. A rule for agents in `AGENTS.md` sections 2–4 stays unless the code contradicts it.
- **Loss guard** — before writing, it copies the files to a temp dir outside the repo. A file that lost more than 20% of its lines (a same-length rewrite counts), or lost a `##` section, makes it ask you: keep the new file or restore the copy.
- **Keeps your language** — prose follows the language of the existing docs (else the README); headings and markers stay in English.
- **Documents reality (AS IS)** — code, manifests, CI, and configs are the only sources; never invents, never prescribes. A business rule deduced from a pattern, not stated in the code, gets `(inferida)` in `domain_rules.md`; `/plan` confirms it in the code or asks you before it becomes a requirement.
- **Ownership contract** — every generated file carries a banner on line 3. A file without the banner (hand-written) is never clobbered; `--adopt` folds its concrete rules into the generated tree and takes ownership.
- **Preserves `<tag>` blocks** — `<tag>...</tag>` regions on their own lines stay untouched, in place (`CLAUDE.md` and `GEMINI.md`: after the redirect). Third-party tools write them (e.g. Laravel Boost). To protect your own rules in a generated file, wrap them in any tag pair, e.g. `<project-rules>` … `</project-rules>`; this is the sure way past the banner's "Manual edits are overwritten".
- `+id` / `-id` filters generate only a subset (e.g. `/ai-context +AGENTS +architecture`).

### `/retro` — ralph run retrospective

Reads what the last `ralph.sh` run left on disk — `.phases/state/run.tsv`, the fix prompts in `.phases/prompts/` (they carry the real failure cause), and the gate logs in `.phases/logs/` — and lists, by severity, changes to the agent's environment that would make the next run pass sooner:

| Signal | Proposed change |
|---|---|
| Phase `blocked` (`TASK <n>: BLOCKED`) | Rewrite the acceptance criterion the verifier quoted; a fix cycle or a stronger model cannot pass it |
| Phase failed or committed as `wip(phase-N)` | The tasks still open, first in the list |
| Gate 2 skipped (no test command) | Set `test_cmd` in the Stack Profile or pass `--test-cmd` |
| A task stays `INCOMPLETE` across cycles | Split the phase or sharpen the task |
| `STANDARDS: WARN` | A lint rule, hook, or test for a mechanical rule; one line in `AGENTS.md` for a judgement call |
| `SCOPE: WARN` | A missing or loosely worded task |
| The session looked in the wrong files | A navigation pointer in `AGENTS.md`, or re-run `/ai-context` |
| A phase passed only after a step-up, and the cause was not a criterion or scope problem | Raise its `**Route:**` line |

It always ends with a cost table: the time, API time, and cost of each implementation session, split by model (claude engine). A clean run still shows where the money went.

Read-only: it proposes, you apply. It covers the last run only, because `ralph.sh` deletes `.phases/` at the start of each run.

### `/security:recon` — security audit, stage 1: map the surface

```
/security:recon [optional context]
```

Maps the application before any auditing happens — it never looks for vulnerabilities. Produces, under `.spec/security/` (kept out of git through `.git/info/exclude`):

| Artifact | Content |
|---|---|
| `LIFECYCLE.md` | Where requests enter and every path they can take: entrypoints, pipeline stages in execution order, trust boundaries, roles, global mechanisms (mapped to the OWASP Top 10:2025) |
| `enumerate.sh` | Read-only script that lists every entry point, one per line, into `.enum/<kind>.txt` |
| `deps-audit.sh` | Read-only dependency audit of the lockfiles (`composer audit`, `npm audit`, or the stack's equivalent; `osv-scanner` as fallback) into `audit/deps/` — the audit loop runs it before every run |
| `SURFACE.md` | The inventory, in the `ralph.sh` dialect — one `## Phase` per audit item: `[G]` global mechanisms, `[A]` access groups (routes, GraphQL operations, component actions, jobs, consumers, schedules, console commands), `[F]` multi-step flows |
| `ACCESS.md` | Role × entry authorization matrix — the answer key that lets the audit tell a defect from a rule |

Key characteristics:

- **Inventory, not analysis** — every entry states facts only (handler, guards, input names, tags). Each item is audited later, alone, in its own session.
- **Completeness is mechanical** — the router runs `enumerate.sh` itself and `scripts/check-surface.sh` compares its output with the inventory line by line; every divergence must be justified inside the file.
- **Tier is computed, never judged** — derived from each entry's tags (`critical` → `low`). Phases are ordered by tier, so an interrupted audit has already covered the riskiest items.
- **Human checkpoint (CP1)** — the developer confirms roles and entry kinds, then answers only the authorization questions the code cannot answer: a cell inferred from a *missing* check is never assumed to be the rule. Unanswered cells stay `?`.
- **Dependencies are audited, not remembered** — `deps-audit.sh` checks the lockfiles against advisory databases, and the dependency mechanism gets one fixed inventory item whose job is to decide, advisory by advisory, whether the vulnerable code is reachable in this application. Re-running `/security:recon` on an inventory made before this existed offers to add only that (`deps-audit.sh` + the item), without regenerating anything else.
- **Local working copy only** — never touches a deployed environment.

### `/security:sandbox` — security audit, stage 2: isolated sandbox

```
/security:sandbox
```

Builds and validates the disposable environment where proofs of concept will run. Requires the stage-1 artifacts and Docker Compose (the only isolation backend in this version). Produces, under `.spec/security/`:

| Artifact | Content |
|---|---|
| `SANDBOX.md` | The recipe the developer reviews: services, what replaced each external dependency, personas, reset strategy, isolation, limits |
| `sandbox/sandbox.sh` | The machine contract: `up`, `health`, `reset`, `fingerprint`, `exec`, `status`, `down` |
| `sandbox/compose.yaml` | Its own Compose project — never shares containers, networks, volumes, or databases with the dev environment |
| `sandbox/.env.sandbox`, `sandbox/personas.env` | Fake application env and synthetic credentials (two actors per human role, to test access to someone else's resource) |

Key characteristics:

- **Isolation is mechanical, not a promise** — every network is `internal` (no way out), nothing is published to the host, the application source is mounted read-only. `scripts/check-sandbox.sh --live` proves it against the running containers: Docker metadata, an egress probe with a positive control, and a reset proof (mutate → fingerprint changes → reset → fingerprint is back).
- **No real secrets, no real data** — `.env` is never read by an agent; the gate itself compares values and fails if a sandbox credential equals a real one, printing only the key name. Synthetic data only; external services are replaced by fakes inside the sandbox.
- **Human checkpoint (CP2)** — the developer approves the sandbox once. The approval is a hash of the sandbox files: any later change makes it stale and the audit loop refuses to run until it is approved again.

### `/security:triage` — security audit, stage 4: triage and fix plan

```
/security:triage [optional context]
```

Turns the audit's verdicts into decisions, and the decisions into work. Requires `SURFACE.md` and at least one audited phase in `.spec/security/audit/results/`. Runs no proof of concept and changes no application code. Produces, under `.spec/security/`:

| Artifact | Content |
|---|---|
| `triage/inventory.tsv` | Every finding of the audited phases (`CONFIRMED`, `SUSPECT`, `REJECTED`) plus the decided ones that disappeared, each with its state — written by `scripts/check-triage.sh collect` |
| `REPORT.md` | Findings consolidated by root cause: severity from impact × exploitability, confidence, OWASP, cause, impact, exploitation, evidence, suggested fix; a dependency section (each advisory: reachable or not, why, and its root cause); inherited decisions; resolved findings; what the sandbox could not prove; a manual checklist for what lives outside the repository |
| `DECISIONS.tsv` | One decision per finding — `fix`, `accept`, `false-positive`, `investigate` — with its reason, date, the hash of the code it was made against, and its status (`open`/`resolved`). Written only by the script, from the answers given at CP3 |
| `FIXES.md` | One `ralph.sh` phase per root cause to fix: the regression test derived from the proof of concept first, then the minimal correction at the root cause |

Key characteristics:

- **Stable finding key** — check IDs are positional and change when `/security:recon` runs again; a finding is keyed by its check's content (`ckey`, a hash of the entry key or of the item's text) plus its OWASP categories. Decisions survive a regenerated inventory.
- **Root cause, not symptom** — the same missing control at thirty entry points is one item to decide and one fix.
- **Human checkpoint (CP3)** — only root causes with new or returning findings are asked: Fix, Accept risk, False positive, or Investigate. Accept risk and false positive require a reason. Critical and high are asked one by one; medium and below can be decided per severity in bulk; a root cause can be split to decide finding by finding.
- **Decisions are remembered, not trusted forever** — each one records the hash of the code it depended on:

| State | Meaning | Asked at CP3 |
|---|---|---|
| `new` | no decision yet | yes |
| `revalidate` | accepted or false positive, and the code changed since; fix decided, the code changed and the finding persists; under investigation; or resolved earlier and found again | yes, with the previous decision |
| `pending-fix` | fix decided, code unchanged — not applied yet | no — stays in `FIXES.md` |
| `carried` | accepted or false positive, code unchanged | no — listed as inherited |
| `resolved` | had a decision, and the audit no longer finds it | no — listed as resolved |

- **Mechanical gates** — `scripts/check-triage.sh` (`collect`, `report`, `decisions`, `fixes`) validates every artifact: every finding in exactly one root cause, confidence recomputed, evidence cited, inherited and resolved lists exact; every decided fix in exactly one phase, regression test first, every PoC cited. A red artifact goes back to the agent that wrote it (at most 2 cycles) and never reaches the developer or ralph.
- **The full cycle** — until the findings come back resolved:

```
/security:triage                                                  # REPORT.md + CP3 + FIXES.md
./ralph.sh .spec/security/FIXES.md --engine claude --dashboard    # applies the fixes, one commit per phase
bash .spec/security/sandbox/sandbox.sh up
./ralph.sh --profile security --engine claude --dashboard         # incremental re-audit: only what changed
/security:triage                                                  # fixed findings come back as resolved
```

A fix that changes dependencies (a lockfile) or migrations makes the sandbox outdated — rebuild it with `/security:sandbox` before the re-audit. An open fix whose phase is not audited in the current run (`stale` or `missing`) stays out of `FIXES.md`, with a gate warning, until that phase is audited again.

## Stack profiles

The harness is stack-agnostic through **profiles**: data files under `profiles/` (`laravel.md`, `wordpress.md`, `generic.md`) that tell the `init:*` commands where already-done work lives, what the foundation phases mean, and what the data-model artifact documents for that stack. Supporting a new stack means adding one profile file — no command changes.

`/init:project-description` detects the stack, derives a **Stack Profile** block (profile, `data_layer`, `test_cmd`, `run_cmd`), and confirms it with you in the interview. Downstream commands and `scripts/ralph.sh` read that block — declared once, never asked again.

For WordPress (`data_layer: cpt-taxonomy`), `init:database-schema` documents the **content model** (post types, taxonomies, meta, options) instead of a SQL schema; DBML tables appear only for real custom tables, and zero custom tables is valid.

## `scripts/ralph.sh` — execution orchestrator

Reads a phase document, splits it on the `## Phase N: <title>` heading, and feeds each phase to a **fresh** Codex CLI or Claude Code session, with no human interaction from start to finish.

```bash
./scripts/ralph.sh [options] [path-to-file]
```

With no argument, the input resolves in this order: `.spec/init/project-phases.md` → `.spec/project-phases.md` (pre-init layout, with a warning). A feature `PHASES.md` is also valid input.

> **Autonomy and permissions note**: ralph is an unattended orchestrator by design. With the Claude engine, implementation sessions run with `--dangerously-skip-permissions` — the agent can edit files and run commands in the repository without prompting. Run it only in repositories you trust, ideally in a disposable branch or isolated environment (container/VM). Every phase lands as a separate commit, so `git revert`/`git reset` always gets you back. The verification session (gate 3) is restricted to read-only tools (`Read,Glob,Grep`). The agy engine also runs with `--dangerously-skip-permissions`; since agy has no per-call read-only mode, its verifier runs in a disposable git worktree (HEAD + diff + untracked files, without ignored folders such as `vendor/`) and anything it writes is discarded.

### Invariants

1. Every phase **and** every fix cycle runs in a fresh session with a self-contained prompt. Sessions are never reused.
2. Zero questions — fully autonomous execution.
3. A phase is only "complete" when it passes the **4 mechanical gates**, never by the engine's exit code.
4. API usage limit → waits for the reset and re-runs the **same** phase, without consuming a fix cycle.
5. **One commit per completed phase** (`feat(phase-N): <title>`).

### The 4 gates

| Gate | Question | How it decides |
|---|---|---|
| 0 | Did the engine actually finish? | claude: `is_error` in the result JSON; agy: `status` in the JSON output; codex and opencode: exit code |
| 1 | Did the session write code? | Tree signature before/after. **A signal, not a verdict** — an already-implemented phase makes the engine (correctly) write nothing; the signal feeds the fix-cycle cause |
| 2 | Does the test suite pass? | Run **by ralph itself**, outside the agent session — the agent cannot "fake green" |
| 3 | Is each task actually in the code? | Independent read-only verifier session that emits `TASK <n>: DONE/INCOMPLETE/BLOCKED` per task. Runs on every phase by default (`RALPH_VERIFY=always`); on the claude engine it uses a cheap model (`sonnet`). It also emits `SCOPE` (files no task asks for) and `STANDARDS` (`AGENTS.md`/`CLAUDE.md` rules) lines: a `WARN` shows up in the log. From cycle 2 on, `SCOPE: WARN` fails the gate: any file the phase changed that no task names, even one cycle 1 changed. `BLOCKED` means the acceptance criterion contradicts the requirement: the phase ends as `blocked` with no fix cycle, and you fix the criterion in the phase document |

Any red gate → **fix cycle**: a fresh session receives the full phase + the real failure cause (never a generic "tests failed"). When gate 3 fails a task it passed in an earlier cycle, the cause says the last fix broke it. When the tasks list files under `Arquivos:`, the fix session may touch only those, plus the tests they require. Gate 3 `BLOCKED` is the exception: the phase ends with no fix cycle. Default: 3 cycles per phase.

Green gates with a clean tree → the phase was already implemented at HEAD: marked done, no commit.

### Test command detection (gate 2)

First rule that resolves wins: `--test-cmd` → `RALPH_TEST_CMD` → the `test_cmd` row of the **Stack Profile** in `.spec/init/project-description.md` → manifest detection (Laravel Sail → `composer test` → `php artisan test` → `vendor/bin/phpunit` when `phpunit.xml(.dist)` exists → `npm test` → `pytest` → `go test ./...` → `cargo test`) → nothing resolved = gate 2 skipped with a loud warning (gate 3 holds the line alone).

Laravel Sail projects: the suite runs **inside the container** (`vendor/bin/sail test`); stopped containers abort at preflight — every gate 2 would fail and burn fix cycles for nothing.

### Options and variables

| Option | Effect |
|---|---|
| `--engine codex\|claude\|agy\|opencode` | Implementation engine (default: `codex`; `agy` = Antigravity CLI) |
| `--from N` | Starts at phase N (implementation profile: clears progress for phases ≥ N) |
| `--to N` | Stops after phase N — with `--from`, runs a slice (e.g. `--from 34 --to 54`) |
| `--keep-going` | Continues after a phase fails (creates a `wip(phase-N)` commit; default: stop) |
| `--max-cycles N` | Fix cycles per phase (default: 3) |
| `--test-cmd "<cmd>"` | Project test command (gate 2) |
| `--no-verify` | Disables gate 3 |
| `--profile impl\|security` | `impl` (default) implements phases; `security` audits `SURFACE.md` (see below) |
| `--full` | Security profile: ignores the store of analyzed checks and re-analyzes every phase (see incremental re-audit) |
| `--dashboard` | Live panel in the terminal (see below) |
| `--model M` | Implementation model, claude only: `haiku`, `sonnet`, `opus`, or a full model id |
| `--effort E` | Implementation effort, claude only: `low`, `medium`, `high`, `xhigh`, `max` |
| `--route off\|auto` | `auto` picks model and effort for phases that have no flag and no complete hint, before the run (claude only; default: `off`) |

| Variable | Effect |
|---|---|
| `RALPH_TEST_CMD` | Test command (gate 2) |
| `RALPH_VERIFY` | Gate 3: `always` (default) \| `auto` (saves tokens: only when gate 2's verdict isn't enough) \| `off` |
| `RALPH_VERIFY_MODEL` | Verifier model (claude default: `sonnet`) |
| `RALPH_MAX_CYCLES` | Fix cycles per phase (default: 3) |
| `RALPH_MAX_LIMIT_WAITS` | Consecutive usage-limit waits, per phase (default: 20) |
| `RALPH_LIMIT_WAIT_DEFAULT` | Fallback wait in seconds (default: 1800) |
| `RALPH_LIMIT_BUFFER` | Extra seconds after the reset (default: 60) |
| `RALPH_MODEL`, `RALPH_EFFORT`, `RALPH_ROUTE` | Same as `--model`, `--effort`, `--route`; the flag wins |
| `RALPH_ROUTE_API` | `openai` \| `jev`: with `--route auto`, a decision API picks instead of claude |
| `RALPH_ROUTE_KEY` | API key, required with `RALPH_ROUTE_API`. ralph removes it from the environment, so the engine sessions never see it |
| `RALPH_ROUTE_URL` | API endpoint (default per API; `https://` only) |
| `RALPH_ROUTE_MODEL` | The model that decides: `haiku` on claude; `gpt-6-luna` (openai) or `jev-latest` (jev) on the API |
| `RALPH_ISOLATE` | Claude only. `1` (default): sessions skip your `~/.claude/` config (see below). `0`: load it, as before |
| `RALPH_CODE_MODE` | Claude only. `1`: implementation sessions run in [Code Mode](https://code.claude.com/docs/en/code-mode), where Claude writes JavaScript that makes several tool calls in one step. Experimental and off by default; tested on Claude Code 2.1.334. If Code Mode doesn't start, ralph warns and the session uses the ordinary tools |
| `RALPH_ORCA` | Inside an [Orca](https://github.com/stablyai/orca) terminal, progress goes to the pane title and the workspace comment (see [Orca](#orca)). `0`: off. Default `1` |
| `RALPH_PROFILE` | Same as `--profile` |
| `RALPH_POC_TIMEOUT` | Seconds per proof of concept in the security profile (default: 180) |
| `RALPH_DEPS_TIMEOUT` | Seconds for `deps-audit.sh` in the security profile preflight (default: 600) |

During each session, ralph exports `RALPH_ENGINE`, `RALPH_PHASE_TITLE`, `RALPH_PHASE_NUM`, `RALPH_PHASE_TOTAL`, `RALPH_PHASE_ATTEMPT`, and `RALPH_PHASE_MAX_ATTEMPTS` — useful for notification hooks (e.g. n8n).

### Session isolation (claude engine)

With the claude engine, every session (implementation, verifier, route decision, and security) runs isolated from your user config. ralph passes `--setting-sources project,local --strict-mcp-config`, plus `--mcp-config .mcp.json` when the project root has one. Your `~/.claude/` plugins, MCP servers, hooks, settings, agents, `CLAUDE.md`, and `rules/` don't load. The last two need `claudeMdExcludes`, which ralph passes with `--settings`: in a project under your home directory, Claude Code also finds `~/.claude/` by looking in every folder above the project. The project's `CLAUDE.md` and `.claude/` still load, and so does its auto memory (`MEMORY.md`). bc-harness's own `sail-guard` hook still runs: when `sail-guard.sh` sits next to `ralph.sh`, it goes in the same `--settings`. Sessions start faster, carry far fewer tool definitions, and don't follow personal rules that aren't the project's. What to watch:

- Sessions run with `--dangerously-skip-permissions`. A guard hook that lives only in `~/.claude/settings.json` no longer applies: move it to the project's `.claude/settings.json`. The same goes for notification hooks.
- Global rules and agents don't apply in ralph. If a phase needs one, put the rule in the project's `CLAUDE.md` and the agent in the project's `.claude/agents/`.
- A phase that needs an MCP server (a browser, for example) needs it in the project's `.mcp.json`.
- A plugin you installed globally loads when the project enables it in `.claude/settings.json` (`"enabledPlugins": {"name@marketplace": true}`).
- The project's `.claude/skills/` and `.claude/commands/` load, and so do the skills, commands, and agents of a plugin the project enables. Skills in `~/.claude/skills/` don't.
- A plugin's MCP server stays out even then: `--strict-mcp-config` drops it. Copy each server entry from the plugin's `.mcp.json` into `mcpServers` in the project's `.mcp.json`, and replace `${CLAUDE_PLUGIN_ROOT}` with the plugin's installed path.
- `env` and `apiKeyHelper` in `~/.claude/settings.json` don't apply either. If you reach the API through them (a gateway, Bedrock, Vertex), export the variables in your shell or use `RALPH_ISOLATE=0`.
- `RALPH_ISOLATE=0` loads everything, as before.

### Model and effort per phase (claude engine)

With the claude engine, each phase can run on its own model and effort. Codex, Antigravity, and OpenCode run the plain loop: ralph stops at preflight if you pass them `--model`, `--effort`, or `--route`.

Precedence, field by field:

1. `--model`/`--effort` (or `RALPH_MODEL`/`RALPH_EFFORT`). Fixed for the whole run.
2. The `**Route:** sonnet/high` line in the phase preamble, before the first `- [ ]`. `/plan` and `/init:project-phases` write it from the phase's riskiest task.
3. The `--route auto` decision.
4. The engine default.

From cycle 2 on, each fix cycle steps up one level (`haiku` → `sonnet` → `opus`; `low` → … → `max`), except what came from a flag. A phase on the engine default has no level to start from, so it does not step up. The verifier (gate 3) keeps its own cheap model.

`--route auto` decides before the run, for phases with no flag and no complete hint (a partial or invalid `**Route:**` goes to the decision, which fills in what is missing):

| `RALPH_ROUTE_API` | Who decides | What it reads |
|---|---|---|
| empty | One cheap claude call (`haiku`, effort `low`) for all phases, with `--json-schema` | Each phase's preamble and task lines |
| `openai` or `jev` | One API call per phase ([OpenAI Decisions API](https://developers.openai.com/api/docs/guides/decisions) or Jev). A failure, a refusal, a confidence below 0.5, or a timeout (5 s) sends that phase to claude. HTTP 401, 402, or 403 turns the API off for the run | Only the phase title and task titles leave your machine |

Jev through [OpenRouter](https://openrouter.ai/docs/api/api-reference/systemone/submit-a-system-one-request) uses the same format, so only the URL and the key change:

```bash
export RALPH_ROUTE_API=jev
export RALPH_ROUTE_URL=https://openrouter.ai/api/v1/systemone
export RALPH_ROUTE_KEY="$OPENROUTER_API_KEY"
./scripts/ralph.sh --engine claude --route auto
```

Use the `/systemone` endpoint, not the `typesafe/jev-router` model: the router answers the request with the model it picks, so you pay for that model, not for a decision. ralph removes `RALPH_ROUTE_KEY` from the sessions' environment, but an `OPENROUTER_API_KEY` exported in your shell still reaches them.

The decision is saved in `.phases/routing.tsv` and holds while the phase document does not change; to decide again, edit the document or delete that file. A failed decision never stops the run: the phase falls back to the engine default. A usage limit during the decision waits for the reset, like a phase does.

| Feature | claude | codex | agy | opencode |
|---|---|---|---|---|
| `--model`, `--effort`, `**Route:**`, step-up per cycle | yes | no | no | no |
| `--route auto` (claude or API) | yes | no | no | no |
| `Modelo` column in the panel | yes | no | no | no |

### State and progress

Internal work lives in `.phases/` (registered in `.git/info/exclude`, without touching the project's `.gitignore`): split phases, prompts, logs, manifest, and `.progress`. Progress survives across runs, but only for the **same input** (sha256 stamp) — a changed phase document resets progress.

Exit code: `0` = all phases green; `1` = some phase failed or aborted.

### Orca

When ralph runs in a terminal of [Orca](https://github.com/stablyai/orca), it shows its progress there through the `orca` CLI. Outside Orca nothing changes.

| When | Pane title | Workspace comment | Unread dot |
|---|---|---|---|
| A phase starts | `ralph · [2/7] fase 2 · <title>` | same text | — |
| A phase fails or is blocked | `ralph · fase 2: failed` | same text | on |
| A usage limit pauses the run | `ralph · limite de uso, retoma em 12m 0s` | same text | — |
| The run resumes after the limit | `ralph · fase 2 retomada apos o limite de uso` | same text | — |
| The run ends or is interrupted | back to the automatic title | `ralph · concluido em 41m 12s`, `falhou: 2 fase(s)` or `interrompido` | on |

- The workspace comment is **overwritten**. If you keep notes there, set `RALPH_ORCA=0`.
- It is on only when `ORCA_TERMINAL_HANDLE` is set (Orca sets it in its terminals) and `orca` is in the `PATH`.
- The project can live in any folder. The comment needs that folder to be a workspace Orca knows; in any other folder only the pane title changes.
- A failing `orca` call never stops the run.
- Orca's own agent panel shows only `working`, `blocked`, `waiting`, and `done`, so phases and tasks don't fit there. For the full view, run `ralph-watch.sh` in a split pane.

### Security profile (`--profile security`) — security audit, stage 3

```bash
bash .spec/security/sandbox/sandbox.sh up      # the sandbox must be running
./ralph.sh --profile security --engine claude --dashboard
```

Same loop (split, progress, usage-limit waits, dashboard), different work: each `## Phase` of `.spec/security/SURFACE.md` is one audit item. **Never commits.** Output goes to `.spec/security/audit/` (out of git): `findings/phase-NN.md`, `poc/<ID>.sh`, `evidence/<ID>.cycle-C.log`, `results/phase-NN.tsv` (ID, verdict, evidence, note, check key, OWASP, severity hint, dependency hash, PoC), and `store/`, the analyzed checks kept for the next run (below).

It runs with `--engine claude` or `codex` only; `agy` and `opencode` stop at preflight.

Preflight refuses to run unless the sandbox approval (CP2) still matches the sandbox files (same hash as `check-sandbox.sh`) and `sandbox.sh health` answers.

**Dependency audit.** Preflight then runs `.spec/security/deps-audit.sh` on the host (it needs the network to reach the advisory databases; the sandbox has none), into `.spec/security/audit/deps/`, and refuses to go on if the script changed anything in the project. A missing script or tool is a warning, not an abort. The phase holding the dependency-advisory item receives that output: its job is reachability — is the vulnerable version the installed one, is the affected component used, does the condition apply — one `advisory:` line per advisory, with a proof of concept when the sandbox can show it. A changed output (a new advisory, a lockfile update) makes that phase be analyzed again.

**CI hints (optional).** SARIF files placed in `.spec/security/ci/` (Semgrep, gitleaks… downloaded from CI) are indexed in preflight (needs `jq`), and each phase prompt gets the hits for the files it cites — as untrusted hints, never as verdicts. Hints are not dependencies of the store. Reference CI workflow: [`docs/security-ci.md`](docs/security-ci.md).

| Gate | Question | How it decides |
|---|---|---|
| 0 | Did the engine finish? | Same as the implementation profile |
| 1 | Is the analysis complete and did it stay in its lane? | Exactly one `CHECK <ID>: CLEAN\|FINDING\|NA` per item of the phase; `CLEAN`/`FINDING` cite `path:line`. Any edit outside `.spec/security/audit/` **aborts the whole run** (even with `--keep-going`) and is left for a human |
| 2 | Does the proof of concept reproduce? | Run **by ralph**, never the agent: sandbox reset, then the PoC inside the sandbox's `runner` container (internal network). `exit 0` = CONFIRMED, `exit 3` = SUSPECT, anything else = broken PoC → fix cycle. Final reset after the phase |
| 3 | Does the evidence prove the claim? | Independent read-only verifier (claude default: `sonnet`). Rejecting a `CLEAN`/`NA` → fix cycle; rejecting a finding → verdict `REJECTED`, sent to triage |

Final verdict per item: `CLEAN`, `NA`, `CONFIRMED`, `SUSPECT`, `REJECTED`. Findings are the product, not failures: they don't make the exit code 1.

Isolation is mechanical: the analysis session runs **without** `--dangerously-skip-permissions` and without a shell (claude: `Read,Glob,Grep,Write,Edit`, `Bash` denied; codex: `--sandbox workspace-write`). It reads code and writes findings and PoCs; only ralph executes PoCs, and only inside the sandbox. The prompt carries the OWASP Top 10:2025 taxonomy and a checklist per entry tag.

#### Incremental re-audit

Every phase that closes green is archived by content in `.spec/security/audit/store/<ckey>/` — one entry per check, keyed by the same stable check key the triage uses: its findings block, verdict, PoC and evidence, its row of the access matrix, and the sha256 of every file the analysis depended on. On the next run a phase is **reused** — no engine session; findings, PoCs and results are materialized again under the current IDs, and the panel shows the phase done with gates `skip` — when, for every check of the phase: the store has it, the analysis prompt version is the same, its access-matrix row is unchanged, and every dependency still has the same hash. Otherwise the whole phase is analyzed again.

- **Dependencies of a phase** — the files cited in its body (backtick spans that are existing files, `:line` cut off), the files of the findings' `where:` lines, and, with the claude engine, every file the analysis sessions read. `.spec/`, `.phases/` and `.git/` are excluded; a deleted file counts as changed.
- **"Done" means reusable** — in this profile progress is the store, not `.phases/.progress`: running `FIXES.md` through the implementation profile wipes `.phases/`, and the next audit still skips everything the fixes did not touch.
- `--full` ignores the store and analyzes every phase (still archiving); `--from`/`--to` only bound the slice of the run: inside it, the store still applies, so an audit can be done in pieces and a slice can be stopped and resumed without re-analyzing what already finished. The final report and the panel count the reused phases.
- Results written by the previous version (4-column `results/phase-NN.tsv`) are migrated into the store on the first run, when their IDs still match the inventory; the rest is analyzed again.
- **Limitation** — invalidation only sees the files the session read or cited. A change in code it never opened — a global middleware, a framework upgrade, a config file — does not invalidate the phase, and the codex engine records no reads at all, only citations. After a broad change, run with `--full`. Documentation (`*.md`, including `AGENTS.md`/`CLAUDE.md`, which every session reads) and `.env` files never count as dependencies. The exception under `.spec/` is the dependency audit output (`audit/deps/`), which is a dependency of the phase that analyzes it.

## `scripts/ralph-watch.sh` — live panel

ralph publishes run state to `.phases/state/` **always**, with or without `--dashboard`. `ralph-watch.sh` reads that state and draws the panel:

```bash
./scripts/ralph.sh --engine claude --dashboard   # panel in the same terminal
./scripts/ralph-watch.sh /path/to/repo           # panel from another terminal
```

```
┌─────────────────── PROGRESSO ───────────────────┐ ┌──────────────── TRABALHO ATUAL ─────────────────┐
│ Fases  1/2      [███████████░░░░░░░░░░░░]  50%  │ │ Fase:      2 · Interface observável             │
│ Tasks  1/2      [███████████░░░░░░░░░░░░]  50%  │ │ Ciclo:     1/3    Gate: G2                      │
└─────────────────────────────────────────────────┘ └─────────────────────────────────────────────────┘
┌──────┬────────────────────────────────────────────┬────────────────┬───────────┬─────────────────────┐
│ F2   │ Interface observável                       │ ▶ Em execução  │ 1         │ G0 ✓ G1 ✓ G2 ⋯ G3 · │
│ T1   │   ↳ renderizar títulos longos              │ ✓ Concluída    │ –         │ –                   │
│ T2   │   ↳ cobrir falhas de rede com retry        │ ▶ Em execução  │ –         │ –                   │
└──────┴────────────────────────────────────────────┴────────────────┴───────────┴─────────────────────┘
```

When the run has a model or effort per phase (claude engine), the table gains a **Modelo** column before **Tentativa**: `sonnet/high`, with `↑` when a fix cycle stepped it up.

### Where per-task progress comes from

A phase is **one** agent session, so ralph could not know where the session is — unless the session says so. On the claude engine it does:

The session runs with `--output-format stream-json`, which emits events line by line **while** it works. ralph reads that stream and rewrites progress into `.phases/state/live.tsv`, from four sources, in this order of precedence:

1. **Text markers** (primary source). The prompt tells the agent to write, as a standalone line, `RALPH-TASK <n> START` before starting item *n* and `RALPH-TASK <n> DONE` once it is ready. It is plain text: it **depends on no tool at all** — which is what matters, because in a headless session (`claude -p`) task-list tools simply do not exist, even when the agent tries to load them via `ToolSearch`.
2. **The agent's task list**, when the session has one (`TaskCreate`/`TaskUpdate` or `TodoWrite`): its `in_progress`/`completed` transitions become progress.
3. **Observational fallback** — with no marker and no list, ralph infers from what the agent edits. A `/plan` plan declares `Arquivos:` on every item, and it is that match (edited path ↔ file declared by the task) that provides the granularity; without the declaration it falls back to the task's own text. On entering a task the earlier ones count as done — the agent works in order, and not every task has a file of its own.
4. **Sign of life**: as soon as the session opens, task 1 shows as running — never a whole phase frozen at "Pendente".

At the end of the phase, **gate 3 has the last word**: the verifier's `TASK <n>: DONE/INCOMPLETE/BLOCKED` verdict overrides marker, list and inference alike. A task marked done but not in the code shows up as `! Incompleta`.

So: during the phase the panel shows the agent's intent; at the end of the phase it shows the verified truth.

On the **codex**, **agy**, and **opencode** engines there is no equivalent stream — granularity stays per phase, and tasks show as pending until gate 3's verdict.

### Large plans: pinned top, scrolling table

With dozens of tasks the table no longer fits on screen. The panel then keeps **the top pinned** (identification, bars, current work) and scrolls the phase/task table inside a window sized to the terminal — with a scrollbar on the right edge and a footer stating what fell outside:

```
  ▲ 23 above · ▼ 9 below · following the current phase · ↑↓ PgUp/PgDn scroll · f follows the phase
```

The running line — phase and task — is **highlighted end to end**, so it can be spotted at a glance in a full table.

By default the window **follows the current phase**: it shows the whole phase block when it fits, and centers the running task when it doesn't. The keys below take over at any time and also work under `--dashboard`, with the panel embedded in ralph:

| Key | Effect |
|---|---|
| `↑` `↓` or `k` `j` | Scrolls one line |
| `PgUp` `PgDn`, `b` or space | Scrolls one page |
| `Home`/`g` and `End`/`G` | First and last line |
| `f` | Goes back to following the current phase |
| `q` | Quits the panel (standalone mode only; does not stop ralph) |

| Watch option | Effect |
|---|---|
| `--once` | Draws one frame and exits (useful in scripts/CI); full dump, no clipping |
| `--interval N` | Seconds between frames (default: 1) |
| `--no-color` | Disables ANSI |
| `--color` | Forces ANSI even without a terminal (tests, files) |
| `RALPH_WATCH_COLS` | Pins the width, for terminals that don't report it |
| `RALPH_WATCH_LINES` | Pins the height; with `--once` it also enables the scrolling window |

With `--dashboard`, ralph's log lines go to `.phases/logs/ralph.log` (the panel owns the screen) and the final report prints to the terminal on exit. Without `ralph-watch.sh` next to `ralph.sh`, `--dashboard` warns and falls back to log mode — `ralph.sh` stays copyable on its own into another repository.

In the security profile, tasks are the audit checks: a check with a finding shows as `⚑ Achado` and counts as processed, and the PROGRESSO block shows the running findings count (`Achados:`) instead of the test command, plus how many phases were reused from the store.


### Input format contract

Validated at preflight:

- ≥ 1 heading `## Phase N: <title>`
- No `## Phase ...` heading outside that format (a malformed heading silently disappears from the run — preflight aborts before burning tokens)
- Sub-phases as `### Phase N.M:` (do not become their own session)
- Any other `## ` heading ends the previous phase's capture

## Agents

Commands are **thin routers** — all template knowledge lives in the agents:

| Agent | Pipeline | Role |
|---|---|---|
| `specifier` | `/plan` §5 | Confirmed description + ACs → formal SPEC.md (GEARS, RIGID/FLEXIBLE) |
| `clarifier` | `/plan` §6 | Adversarial requirements QA: finds ambiguities, resolves them with the developer's answers |
| `planner` | `/plan` §7 | SPEC → PLAN.md + PHASES.md + contracts; read-only over the code |
| `plan-reviewer` | `/plan` §7 | Fresh-context review of PHASES.md with only what a ralph session reads: paraphrase + what it could not build without guessing |
| `ai-context-inspector` | `/ai-context` §3 | Read-only repo sweep → structured digest |
| `ai-context-core` | `/ai-context` §4 | Digest → `AGENTS.md` + `CLAUDE.md` + `GEMINI.md` |
| `ai-context-docs` | `/ai-context` §4 | Digest → the 8 `docs/agents/*.md` files |
| `security-recon` | `/security:recon` §4 | Request lifecycle map (`LIFECYCLE.md`) + read-only `enumerate.sh` and `deps-audit.sh`; maps, never judges |
| `security-surface` | `/security:recon` §7, §10 | Enumeration → `SURFACE.md` + `ACCESS.md`; applies the developer's CP1 answers in place; adds the dependency-advisory item to an existing inventory |
| `security-sandbox` | `/security:sandbox` | Authors the sandbox (`sandbox.sh`, `compose.yaml`, env, personas) + `SANDBOX.md` |
| `security-triage` | `/security:triage` §3 | Triage inventory → `REPORT.md`: findings grouped by root cause, severity with written criteria; never decides, never invents a finding |
| `security-fixplan` | `/security:triage` §5 | Decided fixes → `FIXES.md`: one phase per root cause, regression test from the PoC first, minimal correction; plans only |

The two `/ai-context` writers run in parallel (disjoint files, read-only digest).

## Repository structure

```
.claude-plugin/plugin.json     Claude plugin manifest
.codex-plugin/plugin.json      Codex plugin manifest
plugin.json, hooks.json        Antigravity plugin manifest and hooks
package.json, opencode/        OpenCode plugin package (slash commands, sail-guard)
commands/
  init.md                      /init (diagnostic router)
  init/                        /init:project-description, user-stories,
                               database-schema, project-phases
  plan.md                      /plan (planning pipeline router)
  ai-context.md                /ai-context (context tree router)
  retro.md                     /retro (ralph run retrospective)
  security/recon.md            /security:recon (security audit, stage 1)
  security/sandbox.md          /security:sandbox (security audit, stage 2)
  security/triage.md           /security:triage (security audit, stage 4)
agents/                        specifier, clarifier, planner, plan-reviewer,
                               ai-context-{inspector,core,docs},
                               security-{recon,surface,sandbox,triage,fixplan}
skills/                        Codex/Antigravity/OpenCode adapters for the 8 public workflows
profiles/                      stack profiles read by the init:* commands
                               (laravel, wordpress, generic)
scripts/
  ralph.sh                     phase-by-phase execution orchestrator
  ralph-watch.sh               live run panel (reads .phases/state/)
  test-ralph.sh                red/green suite for ralph with a mock engine
  check-init-drift.sh          guards against textual drift of the rules
                               duplicated across the init commands
  check-codex-plugin.sh        validates the 4 hosts' manifests and the skills
  check-shell.sh               bash -n + shellcheck over scripts/*.sh
  check-surface.sh             mechanical gate for the security inventory
                               (SURFACE.md + ACCESS.md vs. the enumeration)
  test-check-surface.sh        red/green suite for check-surface.sh
  check-sandbox.sh             mechanical gate for the audit sandbox
                               (static, --live, --approve)
  test-check-sandbox.sh        red/green suite for check-sandbox.sh (fake docker)
  check-triage.sh              mechanical gate for the triage (collect, report,
                               decisions, fixes)
  test-check-triage.sh         red/green suite for check-triage.sh
```

## Development

```bash
scripts/test-ralph.sh        # ralph.sh suite — fake `claude`/`codex` binaries
                             # on PATH, zero network, zero tokens; exit 0 = green
scripts/test-ralph.sh <case> # run a single case
scripts/check-codex-plugin.sh # dual-manifest and Codex skill checks
scripts/test-check-surface.sh  # check-surface.sh suite — one mutation per case,
                               # run once per awk implementation found (gawk, mawk, busybox)
scripts/test-check-sandbox.sh  # check-sandbox.sh suite — fake `docker` on PATH, zero network
scripts/test-check-triage.sh   # check-triage.sh suite — synthetic fixtures, run once per awk (gawk, mawk)
scripts/check-shell.sh       # bash -n over all scripts + shellcheck when available
scripts/check-init-drift.sh  # verbatim anchors for the shared init:* rules
```

[TESTING.md](TESTING.md) records what ran on real hosts (Claude Code, Codex, Antigravity, OpenCode) and what has not run live yet.

About `check-init-drift.sh`: the four `commands/init/*.md` files **intentionally inline** the same interview, language, re-run, and staleness rules — plugin commands must be self-contained at runtime (they execute inside the developer's project, where the plugin root is not reachable via `@`-includes). The cost of that duplication is silent drift; the script makes drift loud.

## Design principles

- **Thin routers, agents own the content** — commands orchestrate, verify artifacts on disk, and report; they never author SPEC/PLAN/docs.
- **Trust, but verify** — every artifact delivered by an agent is mechanically validated (existence, headings, counts) by the router.
- **Reality ≠ intent** — `/ai-context` documents only what is implemented; `.spec/` is invisible to it. The `.spec/` chain documents intent.
- **No git writes from commands** — the developer reviews with `git diff` and commits manually. The only thing that commits is `ralph.sh`, by design (one commit per validated phase).
- **No secrets** — `.env` is never read; env var names come from `.env.example` only.
- **Explicit, never blocking staleness** — sha256 stamps detect outdated inputs; the decision always belongs to the developer.

## License

[MIT](LICENSE)
