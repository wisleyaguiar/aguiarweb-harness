---
description: Retrospective on the last scripts/ralph.sh run — reads .phases/state/, .phases/prompts/ and .phases/logs/ and ranks changes to the agent's environment (phase document, test command, checks, AGENTS.md) that would make the next run smoother. Read-only; writes nothing.
allowed-tools: Read, Glob, Grep, Bash
disable-model-invocation: true
---

# retro

You run a retrospective on the last `scripts/ralph.sh` run in this repository. You read what the run left on disk, find where it lost fix cycles or drifted, and propose changes to the agent's **environment** — the phase document, the test command, mechanical checks, `AGENTS.md`/`CLAUDE.md` — so the next run passes sooner. You propose; the developer picks what to apply.

## Sources

ralph deletes `.phases/` at the start of every run, so everything below belongs to the **last run only**. A phase done in an earlier run shows as `done` with attempt `0`, one before `--from N` as `skipped`; neither has logs.

| Source | What it holds |
|---|---|
| `.phases/state/run.tsv` | Tab-separated. `META <key> <value>` — `status`, `engine`, `input`, `test_cmd` (`—` = none resolved), `last_error`<br>`PHASE <n> <status> <attempt> <gates> <title>` — status `blocked` = gate 3 found a criterion that contradicts the requirement, and the phase ended with no fix cycle; `<gates>` is 4 words, gates 0–3, each `pending`/`run`/`pass`/`fail`/`skip`, **last cycle only**<br>`TASK <phase> <i> <status> <title>`<br>`ROUTE <phase> <model> <effort> <source>` — claude engine only, **last cycle only**; `-` = engine default; source `flag`/`plano`/`engine`/`engine*`/`openai`/`jev`, or `ciclo` when a fix cycle stepped it up |
| `.phases/manifest.txt` | `<slug>.md\|<n>\|<title>` — maps a phase number to the `<slug>` the files below are named after |
| `.phases/prompts/<slug>.cycle-<N>.txt`, N ≥ 2 | the fix prompt; its `## Motivo da falha (<gate>)` block is the real cause cycle N−1 failed |
| `.phases/logs/<slug>.verify-<N>.log` | gate 3 verdicts: `TASK <n>: DONE`/`INCOMPLETE — …`/`BLOCKED — …`, `SCOPE: OK`/`WARN — …`, `STANDARDS: OK`/`WARN — …`. Codex echoes them more than once; the last one wins |
| `.phases/logs/<slug>.test-<N>.log` | gate 2 output |
| `.phases/logs/<slug>.cycle-<N>.log` | the engine session — large; grep it, read only the lines you need. On the claude engine its last `"type":"result"` line holds `duration_ms`, `duration_api_ms`, `total_cost_usd`, and `modelUsage` (cost per model) |
| `git log --oneline --grep '^wip(phase-'` | phases committed incomplete under `--keep-going` |

## Flow

### 1 — Locate the run

```bash
cat .phases/state/run.tsv 2>/dev/null || echo "no run state"
```

No `run.tsv` → report `No ralph.sh run found here — run scripts/ralph.sh first.` and stop.

### 2 — Collect the friction

```bash
grep -v '^#' .phases/manifest.txt
awk '/^## Motivo da falha/{p=1; print "== " FILENAME} /^## Fase a completar/{p=0} p' .phases/prompts/*.cycle-*.txt 2>/dev/null
# the verifier can echo or revise a verdict: keep the last one per task and axis
awk '{ sub(/^[ \t]+/, "") }
     /^(TASK [0-9]+|SCOPE|STANDARDS): / { last[FILENAME SUBSEP substr($0, 1, index($0, ":"))] = FILENAME ": " $0 }
     END { for (k in last) if (last[k] ~ /: (INCOMPLETE|BLOCKED|WARN)/) print last[k] }' .phases/logs/*.verify-*.log 2>/dev/null | sort
git log --oneline --grep '^wip(phase-'
# cost of each implementation session: the last `result` event of its cycle log (claude engine only)
# shortcut: assumes modelUsage entries hold no nested object (true on Claude Code 2.1.319); widen if one appears
awk 'FNR == 1 { f[++n] = FILENAME }
     index($0, "\"type\":\"result\"") { last[FILENAME] = $0 }
     function num(k) { return match(r, "\"" k "\":[0-9.eE+-]+") ? substr(r, RSTART + length(k) + 3, RLENGTH - length(k) - 3) + 0 : 0 }
     END { for (i = 1; i <= n; i++) if (f[i] in last) {
             r = last[f[i]]; m = ""; s = ""; mu = index(r, "\"modelUsage\":{")
             if (mu) { s = substr(r, mu + 14); s = substr(s, 1, index(s, "}}")) }
             while (match(s, /"[^"]+":[{][^{}]*"costUSD":[0-9.eE+-]+/)) {
               e = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
               split(e, p, "\""); c = e; sub(/.*"costUSD":/, "", c); m = m sprintf("  %s $%.2f", p[2], c) }
             d = num("duration_ms"); a = num("duration_api_ms"); c = num("total_cost_usd"); td += d; ta += a; tc += c; rows++
             printf "%s  %.0fs  api %.0fs  $%.2f%s\n", f[i], d / 1000, a / 1000, c, m }
           if (rows) printf "total  %.0fs  api %.0fs  $%.2f\n", td / 1000, ta / 1000, tc }' .phases/logs/*.cycle-*.log 2>/dev/null || true
```

A phase has friction when its attempt is above 1, its status is `failed` or `blocked`, a gate reads `fail`, a task is not `done`, or a verify log of it carries a `WARN`. Open the test log or grep the cycle log of that phase only when the cause above does not explain it.

Done when every phase with friction has its cause written down next to the source path it came from.

### 3 — Classify

Turn each cause into one candidate. First match wins:

| Signal | Candidate |
|---|---|
| Phase `blocked`, or `TASK <n>: BLOCKED` | The acceptance criterion contradicts the requirement, so no fix cycle or model could pass it. Rewrite the criterion the verifier quoted in the phase document, then re-run. Not a code or model problem. |
| Phase `failed`, or a `wip(phase-N)` commit | Unfinished work. Name the tasks still open; they come first in the report. |
| `test_cmd` is `—` (gate 2 `skip` on every phase) | No test command resolved, so gate 3 held the line alone. Set `test_cmd` in the Stack Profile of `.spec/init/project-description.md`, or pass `--test-cmd`. |
| Gate 2 `fail` | Read the test log: a real bug the next cycle fixed, a flaky test, or a service, seed, or fixture the session could not reach (information access). |
| `TASK <n>: INCOMPLETE` across cycles | The phase or task is too big or too vague. Split the phase (10–15 tasks, one session) or sharpen the task in the phase document. |
| `STANDARDS: WARN` | A convention the implementer missed. A **mechanical** rule (banned API, import shape, file location, naming pattern) becomes a lint rule, hook, or test, which gate 2 then enforces on every phase. A **judgement** rule becomes one line in `AGENTS.md`/`CLAUDE.md`. |
| `SCOPE: WARN` | The session touched files no task names: a task is missing from the phase document, or its wording is too loose. From cycle 2 on it fails gate 3, even for a file cycle 1 changed. |
| The cycle log shows the session searching for, or editing, the wrong files | A missing **navigation pointer**: add one line to `AGENTS.md` naming the file, or re-run `/ai-context`. |
| Gate 0 `fail` | The engine crashed or hit a limit. Environment, not instructions: note it, lowest severity. |
| `ROUTE … ciclo` on a phase that passed, with no `SCOPE: WARN` in its verify logs and no `## Motivo da falha` whose criterion the fix met only by breaking the requirement or editing a file no task names | The phase only passed after ralph stepped the model or effort up. Raise its `**Route:**` line in the phase document to the level that passed, so the next run starts there. When either holds, the stronger model only got around a criterion or scope problem: keep the route and fix the criterion or the task wording (rows above). |

Before you propose a line for `AGENTS.md`/`CLAUDE.md`, read the file. A rule it already states means its wording failed: propose sharpening that line, not adding a second one. A line that would not change what the agent does by default is a **no-op**: drop the candidate.

### 4 — Report

Order candidates by severity: unfinished work, then cycles lost (most first), then warnings. One block per candidate:

- **Signal** — what happened, with the source path (e.g. `.phases/logs/03-auth.verify-2.log`).
- **Change** — the file to edit and the edit itself, in one or two lines.
- **Kind** — `phase document` / `test command` / `check` / `AGENTS.md` / `information access` / `engine`.

No phase has friction → report `Clean run — every phase passed on its first cycle with no warnings.`

Always end with a **Cost** table, even on a clean run: one row per cycle log from the cost lines of step 2 (phase from the manifest, cycle, duration, API time, cost, cost per model), then the total. A clean run can still spend most of its money on fixed cost or on a model no `**Route:**` named. Gate 3 verifier sessions log plain text, so they are not in it. No cost lines → say the engine left no cost data (codex, agy, and opencode do not) and skip the table.

## Rules

- **Read-only** — every change is a proposal; the developer applies it. Never Write, Edit, stage, or commit.
- **Evidence or nothing** — each candidate names the file its signal came from.
- **No secrets** — never read `.env` or equivalents.
