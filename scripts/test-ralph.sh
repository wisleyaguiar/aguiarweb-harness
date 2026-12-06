#!/usr/bin/env bash
#
# test-ralph.sh — suite red/green do scripts/ralph.sh com engine mock.
#
# Nenhuma chamada de rede, nenhum token gasto: binarios fake `claude`, `codex`,
# `agy` e `curl` entram no PATH e o comportamento e escolhido por MOCK_SCENARIO
# (engine), MOCK_ROUTE (decisor da rota no claude) e MOCK_API (API de decisao).
#
# Uso: scripts/test-ralph.sh [nome-do-caso]   (exit 0 = tudo verde)

set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# RALPH_BIN permite apontar para uma copia patchada (prova red dos testes).
RALPH="${RALPH_BIN:-$ROOT/scripts/ralph.sh}"
ONLY="${1:-}"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'

ok()   { PASS=$((PASS + 1)); echo -e "  ${GREEN}ok${NC}   $1"; }
bad()  { FAIL=$((FAIL + 1)); echo -e "  ${RED}FAIL${NC} $1"; }

assert_eq() {
  local expected="$1" actual="$2" msg="$3"
  if [ "$expected" = "$actual" ]; then ok "$msg"; else bad "$msg (esperado '$expected', veio '$actual')"; fi
}

assert_contains() {
  local haystack_file="$1" needle="$2" msg="$3"
  if grep -qF "$needle" "$haystack_file"; then ok "$msg"; else bad "$msg (nao achou '$needle')"; fi
}

assert_not_contains() {
  local haystack_file="$1" needle="$2" msg="$3"
  if grep -qF "$needle" "$haystack_file"; then bad "$msg (achou '$needle')"; else ok "$msg"; fi
}

# ---------------------------------------------------------------------------
# Mock engine — vale para claude e codex (dispatch por basename)
# ---------------------------------------------------------------------------

make_mocks() {
  local bin="$1"
  mkdir -p "$bin"

  cat > "$bin/mock-engine" <<'MOCK'
#!/usr/bin/env bash
set -uo pipefail

name=$(basename "$0")
state="${MOCK_STATE:?}"
scenario="${MOCK_SCENARIO:-ok}"
prompt=""
verify=0

bump() {
  local f="$state/$1" n=0
  [ -f "$f" ] && n=$(cat "$f")
  n=$((n + 1))
  echo "$n" > "$f"
  echo "$n"
}

model=""
effort=""
outfmt=""
schema=""
route=0
stdin_txt=""
iso=""

if [ "$name" = "claude" ]; then
  # --json-schema = chamada do decisor da rota: -p sem argumento, prompt no stdin.
  for a in "$@"; do [ "$a" = "--json-schema" ] && route=1; done
  # claude -p real le stdin quando nao e TTY: se o ralph nao redirecionar
  # < /dev/null, o mock engole o stream de quem chamou (ex: manifest do loop).
  [ -t 0 ] || stdin_txt=$(cat)
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -p) if [ "$route" -eq 1 ]; then shift; else prompt="$2"; shift 2; fi ;;
      --allowedTools) [ "$route" -eq 1 ] || verify=1; shift 2 ;;
      --model) model="$2"; shift 2 ;;
      --effort) effort="$2"; shift 2 ;;
      --json-schema) schema="$2"; shift 2 ;;
      --output-format) outfmt="$2"; shift 2 ;;
      --setting-sources) iso+="ss=$2 "; shift 2 ;;
      --strict-mcp-config) iso+="strict "; shift ;;
      --mcp-config) iso+="mcp=$2 "; shift 2 ;;
      --settings) iso+="settings "; settings="$2"; printf '%s' "$2" > "$state/claude_settings"; shift 2 ;;
      *) shift ;;
    esac
  done
  # Uma linha por chamada: "<route|verify|impl> <flags de isolamento>".
  kind=impl; [ "$verify" -eq 1 ] && kind=verify; [ "$route" -eq 1 ] && kind=route
  echo "$kind ${iso:-none}" >> "$state/claude_iso"
  [ -z "${settings:-}" ] || printf '%s' "$settings" > "$state/claude_settings_$kind"
elif [ "$name" = "agy" ]; then
  # agy -p: mesmo risco de stdin do claude -p.
  [ -t 0 ] || cat > /dev/null
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -p) prompt="$2"; shift 2 ;;
      --model) model="$2"; shift 2 ;;
      --output-format) outfmt="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  # Prova de que o verificador agy NAO roda no repo real: registra o cwd.
  grep -q '^RALPH_VERIFY' <<< "$prompt" && pwd -P > "$state/worktree_verify_cwd"
elif [ "$name" = "opencode" ]; then
  # opencode run [flags] -- <prompt>: o prompt e o argumento depois do "--".
  # Sem o "--" no ralph o prompt fica vazio aqui e os casos reprovam.
  [ -t 0 ] || cat > /dev/null
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --model) model="$2"; shift 2 ;;
      --) prompt="${2:-}"; break ;;
      *) shift ;;
    esac
  done
  grep -q '^RALPH_VERIFY' <<< "$prompt" && pwd -P > "$state/worktree_verify_cwd"
else
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --sandbox) [ "$2" = "read-only" ] && verify=1; shift 2 ;;
      --model) model="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  prompt=$(cat)
fi

# --- decisor da rota (--route auto) ------------------------------------------
# Responde uma chave por fase pedida no schema: p1 opus-high, as outras
# haiku-low. MOCK_ROUTE=bad devolve resultado sem structured_output (recusa).
if [ "$route" -eq 1 ]; then
  bump route_calls > /dev/null
  echo "$model|$effort" > "$state/route_model"
  printf '%s' "$stdin_txt" > "$state/route_prompt"
  if [ "${MOCK_ROUTE:-ok}" = "bad" ]; then
    echo '{"type":"result","subtype":"success","is_error":false,"result":"nao sei"}'
    exit 0
  fi
  out=""
  for k in $(grep -o '"p[0-9]*":{' <<< "$schema" | tr -d '":{'); do
    v="haiku-low"; [ "$k" = "p1" ] && v="opus-high"
    out+="${out:+,}\"$k\":\"$v\""
  done
  echo "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"ok\",\"structured_output\":{$out}}"
  exit 0
fi

grep -q '^RALPH_VERIFY' <<< "$prompt" && verify=1

# Grava o modelo pedido para a sessao verificadora (assert do teste de modelo).
if [ "$verify" -eq 1 ] && [ -n "$model" ]; then
  echo "$model" > "$state/verify_model"
fi

# --- verificador independente ------------------------------------------------
# Verifica o CODIGO REAL, como o verificador de verdade: sem arquivo de
# implementacao no repo, a fase esta incompleta.
if [ "$verify" -eq 1 ]; then
  n=$(bump verify_calls)
  # Verificador que desobedece o read-only: a escrita nao pode chegar ao repo.
  [ "$scenario" = "agy-verify-writes" ] && mkdir -p src && echo leak > src/verifier-leak.txt
  tasks=$(grep -cE '^[[:space:]]*- \[[ x]\]' <<< "$prompt")

  implemented=0
  compgen -G "src/impl-*.txt" > /dev/null 2>&1 && implemented=1

  verdicts=""
  if [ "$implemented" -eq 0 ]; then
    for i in $(seq 1 "$tasks"); do verdicts+="TASK $i: INCOMPLETE — nenhum codigo encontrado"$'\n'; done
  elif { [ "$scenario" = "verify-incomplete-once" ] || [ "$scenario" = "verify-scope-late" ]; } && [ "$n" -eq 1 ]; then
    verdicts+="TASK 1: INCOMPLETE — o arquivo nao foi criado"$'\n'
    for i in $(seq 2 "$tasks"); do verdicts+="TASK $i: DONE"$'\n'; done
  elif [ "$scenario" = "verify-blocked" ] && [ "$n" -eq 1 ]; then
    verdicts+="TASK 1: BLOCKED — 'top > base' contradiz blocos que se tocam"$'\n'
    for i in $(seq 2 "$tasks"); do verdicts+="TASK $i: DONE"$'\n'; done
  elif [ "$scenario" = "verify-flip" ] && [ "$n" -le 2 ]; then
    # Chamada 1: falta a task 2. Chamada 2: a correcao entrega a 2 e quebra a 1.
    if [ "$n" -eq 1 ]; then
      verdicts+="TASK 1: DONE"$'\n'"TASK 2: INCOMPLETE — falta o arquivo B"$'\n'
    else
      verdicts+="TASK 1: INCOMPLETE — o arquivo A sumiu"$'\n'"TASK 2: DONE"$'\n'
    fi
  else
    for i in $(seq 1 "$tasks"); do verdicts+="TASK $i: DONE"$'\n'; done
  fi

  # O verificador revisa o proprio veredito num eco posterior: o gate 3 tem que
  # ficar com o ultimo, nao com o primeiro.
  if [ "$scenario" = "codex-echo-revised" ]; then
    printf '%s' "$verdicts"
    printf 'hook: Stop Completed\n'
    echo "TASK 1: INCOMPLETE — revisado no ultimo eco"
    for i in $(seq 2 "$tasks"); do echo "TASK $i: DONE"; done
    exit 0
  fi

  # A correcao do ciclo 2 sai do escopo; a do ciclo 3 volta para dentro.
  if [ "$scenario" = "verify-scope-late" ] && [ "$n" -eq 2 ]; then
    verdicts="SCOPE: WARN — src/outro.txt fora das tasks"$'\n'"$verdicts"
  fi

  # Eixos de aviso: SCOPE fica WARN; STANDARDS e revisado para OK no ultimo eco.
  if [ "$scenario" = "verify-axes-warn" ]; then
    printf 'SCOPE: WARN — src/extra.txt fora das tasks\nSTANDARDS: WARN — rascunho\nSTANDARDS: OK\n%s' "$verdicts"
    exit 0
  fi

  # codex exec ecoa a mensagem final mais de uma vez por turno: o mesmo bloco de
  # vereditos reaparece no log, com ruido do CLI no meio. codex-echo reproduz
  # isso; o gate 3 tem que contar tasks distintas, nao linhas.
  echoes=1
  [ "$scenario" = "codex-echo" ] && echoes=3

  for _ in $(seq 1 "$echoes"); do
    [ "$echoes" -gt 1 ] && printf 'hook: Stop Completed\ntokens used\n46.025\n'
    printf '%s' "$verdicts"
  done
  exit 0
fi

# --- sessao de implementacao -------------------------------------------------
n=$(bump impl_calls)
# Modelo/esforco de cada sessao de implementacao, na ordem ("-" = nao passou).
[ "$name" = "claude" ] && echo "${model:--}/${effort:--}" >> "$state/impl_routes"
# A chave da API de decisao nao pode chegar a sessao do agente.
echo "${RALPH_ROUTE_KEY:-unset}" > "$state/impl_env_key"

# slow-term: sessao longa; registra o TERM que o on_exit do ralph manda a ela.
if [ "$scenario" = "slow-term" ]; then
  trap 'echo TERM >> "$state/engine_term"; exit 143' TERM
  touch "$state/slow_midpoint"
  for _ in 1 2 3 4 5 6; do sleep 1; done
fi

# Custo como no result real: modelUsage por modelo e, depois, o
# model_usage_since_last_result (isca: o /retro nao pode somar de novo).
emit_claude_ok()    { echo '{"type":"result","subtype":"success","is_error":false,"result":"implementado","duration_ms":2000,"duration_api_ms":1000,"total_cost_usd":0.25,"modelUsage":{"claude-sonnet-mock":{"inputTokens":9,"costUSD":0.2},"claude-opus-mock":{"inputTokens":1,"costUSD":0.05}},"model_usage_since_last_result":{"claude-isca-mock":{"costUSD":0.25}}}'; }
emit_claude_limit() { echo "{\"type\":\"result\",\"subtype\":\"error\",\"is_error\":true,\"result\":\"Claude AI usage limit reached|$1\"}"; }

# Reproduz o stream-json real do claude para a lista de tarefas do agente:
# TaskCreate (sem id) -> tool_result com o id -> TaskUpdate por transicao.
# E disso que o ralph tira o progresso por task em tempo real.
emit_stream_tasks() {
  local total="$1" complete_up_to="$2" i
  echo '{"type":"system","subtype":"init","session_id":"mock"}'
  for i in $(seq 1 "$total"); do
    echo "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"TaskCreate\",\"input\":{\"subject\":\"task $i\"}}]}}"
    echo "{\"type\":\"user\",\"tool_use_result\":{\"task\":{\"id\":\"$i\",\"subject\":\"task $i\"}}}"
  done
  for i in $(seq 1 "$total"); do
    echo "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"TaskUpdate\",\"input\":{\"taskId\":\"$i\",\"status\":\"in_progress\"}}]}}"
    echo "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Bash\",\"input\":{\"command\":\"run\",\"description\":\"rodando os testes da task $i\"}}]}}"
    if [ "$i" -le "$complete_up_to" ]; then
      echo "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"TaskUpdate\",\"input\":{\"taskId\":\"$i\",\"status\":\"completed\"}}]}}"
    fi
  done
}

case "$scenario" in
  limit-epoch)
    if [ "$n" -eq 1 ]; then
      emit_claude_limit "$(date +%s)"
      exit 1
    fi
    ;;
  limit-generic)
    if [ "$n" -eq 1 ]; then
      echo "Rate limit reached. Try again later."
      exit 1
    fi
    ;;
  opencode-error)
    # Saida real do opencode 2.4.5 com modelo invalido: uma linha e exit 1.
    echo "Error: Model unavailable: nope/nope"
    exit 1
    ;;
esac

# stall-after-red: escreve no 1o ciclo (teste vermelho), depois trava sem
# escrever nada. already-done: o codigo ja existe em HEAD, o engine nao escreve.
write=1
[ "$scenario" = "empty-diff" ] && write=0
[ "$scenario" = "already-done" ] && write=0
[ "$scenario" = "stall-after-red" ] && [ "$n" -gt 1 ] && write=0

if [ "$write" -eq 1 ]; then
  mkdir -p src
  echo "impl $n" > "src/impl-$n.txt"
  # agy-staged: a mudanca vai para o index — sai de ls-files -o e entra no
  # git diff HEAD. Exercita o apply da copia de verificacao do agy.
  [ "$scenario" = "agy-staged" ] && git add src
fi

if [ "$scenario" = "false-429" ]; then
  # 429 no MEIO do log: e output de teste do projeto, nao limite de uso.
  echo "FAIL tests/HttpClientTest: expected 429 Too Many Requests, got 200"
  for i in $(seq 1 25); do echo "linha de ruido $i"; done
  echo "Suite corrigida. Done."
  exit 0
fi

if [ "$name" = "claude" ]; then
  if [ "$outfmt" = "stream-json" ]; then
    n_tasks=$(grep -cE '^[[:space:]]*- \[[ x]\]' <<< "$prompt")
    if [ "$scenario" = "tool-error" ]; then
      # Uma ferramenta falhou no meio da sessao (grep sem match, teste
      # vermelho, arquivo inexistente): o tool_result vem com is_error=true.
      # E trabalho normal do agente — o engine terminou bem.
      emit_stream_tasks "$n_tasks" "$n_tasks"
      echo '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"grep: sail: No such file","is_error":true,"tool_use_id":"toolu_x"}]}}'
    elif [ "$scenario" = "stream-slow" ]; then
      # Para o exterior a sessao e uma caixa preta que demora: emite a 1a task
      # concluida e a 2a em andamento, SEGURA, e so entao termina. E a janela em
      # que o teste observa o painel a meio caminho.
      emit_stream_tasks 1 1
      echo "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"TaskCreate\",\"input\":{\"subject\":\"task 2\"}}]}}"
      echo "{\"type\":\"user\",\"tool_use_result\":{\"task\":{\"id\":\"2\",\"subject\":\"task 2\"}}}"
      echo "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"TaskUpdate\",\"input\":{\"taskId\":\"2\",\"status\":\"in_progress\"}}]}}"
      touch "$state/slow_midpoint"
      sleep "${MOCK_SLOW_SECS:-4}"
      echo "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"TaskUpdate\",\"input\":{\"taskId\":\"2\",\"status\":\"completed\"}}]}}"
    else
      emit_stream_tasks "$n_tasks" "$n_tasks"
    fi
  fi
  emit_claude_ok
elif [ "$name" = "agy" ]; then
  if [ "$scenario" = "agy-status-error" ]; then
    echo '{"conversation_id":"mock","status":"ERROR","response":"falhou"}'
  else
    echo '{"conversation_id":"mock","status":"SUCCESS","response":"implementado"}'
  fi
else
  echo "Done."
fi
exit 0
MOCK

  chmod +x "$bin/mock-engine"
  cp "$bin/mock-engine" "$bin/claude"
  cp "$bin/mock-engine" "$bin/codex"
  cp "$bin/mock-engine" "$bin/agy"
  cp "$bin/mock-engine" "$bin/opencode"

  # API de decisao (RALPH_ROUTE_API): grava o pedido e responde por MOCK_API.
  cat > "$bin/curl" <<'CURL'
#!/usr/bin/env bash
state="${MOCK_STATE:?}"
out="" data="" url="" cfg=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -K) [ "$2" = "-" ] && cfg=$(cat); shift 2 ;;
    -o) out="$2"; shift 2 ;;
    -w|-H|--max-time) shift 2 ;;
    --data-binary) data="${2#@}"; shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
f="$state/curl_calls"; n=0
[ -f "$f" ] && n=$(cat "$f")
n=$((n + 1)); echo "$n" > "$f"
grep -q 'Bearer test-key-123' <<< "$cfg" && echo ok > "$state/curl_auth"
cp "$data" "$state/curl_body_$n"
echo "$url" > "$state/curl_url"
case "${MOCK_API:-ok}" in
  401)     echo '{"error":"bad key"}' > "$out"; printf '401'; exit 0 ;;
  402)     echo '{"error":{"code":402,"message":"Insufficient credits"}}' > "$out"; printf '402'; exit 0 ;;
  timeout) printf '000'; exit 28 ;;
  lowconf) body='{"answers":[{"type":"choice","name":"route","choice":"sonnet-high","confidence":0.31}]}' ;;
  refusal) body='{"answers":[{"type":"refusal","name":"route"}]}' ;;
  jev)     body='{"answers":{"route":{"choice":"opus-high","confidence":0.8}}}' ;;
  *)       body='{"answers":[{"type":"choice","name":"route","choice":"sonnet-high","probabilities":[{"value":"sonnet-high","probability":0.9}],"confidence":0.91}]}' ;;
esac
printf '%s\n' "$body" > "$out"
printf '200'
CURL
  chmod +x "$bin/curl"
}

make_testcmd() {
  cat > "$1" <<'TESTCMD'
#!/usr/bin/env bash
set -uo pipefail
state="${MOCK_STATE:?}"
scenario="${MOCK_SCENARIO:-ok}"
# sail test real (docker compose exec) anexa stdin: mesmo risco do claude -p.
[ -t 0 ] || cat > /dev/null
f="$state/test_calls"; n=0
[ -f "$f" ] && n=$(cat "$f")
n=$((n + 1)); echo "$n" > "$f"

if [ "$scenario" = "test-red-once" ] || [ "$scenario" = "stall-after-red" ]; then
  if [ "$n" -eq 1 ]; then
    echo "1 failing test: ExpectedFooTest"
    exit 1
  fi
fi
echo "all green"
exit 0
TESTCMD
  chmod +x "$1"
}

PHASES_FIXTURE='# Test Project — Project Phases

<!-- inputs: project-description.md@sha256:000000000000 -->

## Overview

Projeto de teste.

## Phase 1: Foundation

- [ ] **Task:** cria o arquivo A
  - **Acceptance criteria:**
    - o arquivo existe
- [ ] **Task:** cria o arquivo B
  - **Acceptance criteria:**
    - o arquivo existe

## Phase 2: Feature

- [ ] **Task:** cria o arquivo C
  - **Acceptance criteria:**
    - o arquivo existe

## Open Questions

- nenhuma
'

# Fixture de projeto Laravel + Sail. `sail ps` responde conforme SAIL_UP.
make_sail_fixture() {
  local repo="$1" up="$2"

  touch "$repo/artisan"
  cat > "$repo/composer.json" <<'JSON'
{
  "require-dev": { "laravel/sail": "^1.0" },
  "scripts": { "test": "phpunit" }
}
JSON

  mkdir -p "$repo/vendor/bin"
  cat > "$repo/vendor/bin/sail" <<SAILMOCK
#!/usr/bin/env bash
set -uo pipefail
if [ "\${1:-}" = "ps" ]; then
  if [ "$up" = "up" ]; then
    echo "NAME                IMAGE            STATUS"
    echo "proj-laravel.test-1 sail-8.3/app     Up 2 hours"
    exit 0
  fi
  echo "Sail is not running."
  exit 1
fi
if [ "\${1:-}" = "test" ]; then
  exec "\$MOCK_TEST_CMD"
fi
exit 0
SAILMOCK
  chmod +x "$repo/vendor/bin/sail"
}

# Fixture de project-description com bloco Stack Profile. $2 = valor de test_cmd
# (celula crua da tabela: "\`cmd\`" ou "—").
make_spec_description() {
  local repo="$1" cell="$2"
  cat > "$repo/.spec/init/project-description.md" <<EOF
# Test Project — Project Description

## Tech Stack

### Stack Profile

| key        | value |
|------------|-------|
| profile    | generic |
| data_layer | none |
| test_cmd   | $cell |
| run_cmd    | — |
EOF
}

# new_case <nome> -> ecoa o diretorio do repo fixture
new_case() {
  local name="$1"
  local dir="$TMP/$name"
  mkdir -p "$dir/repo" "$dir/state" "$dir/bin"
  make_mocks "$dir/bin"
  make_testcmd "$dir/test.sh"

  (
    cd "$dir/repo" || exit 1
    git init -q
    git config user.email "test@ralph"
    git config user.name "Ralph Test"
    mkdir -p .spec/init
    printf '%s' "$PHASES_FIXTURE" > .spec/init/project-phases.md
    git add -A
    git commit -q -m "chore: fixture"
  )
  echo "$dir"
}

# run_ralph <dir> <scenario> [args...] -> ecoa o exit code; log em <dir>/out.log
run_ralph() {
  local dir="$1" scenario="$2"; shift 2
  local rc=0
  (
    cd "$dir/repo" || exit 1
    # -u RALPH_TEST_CMD / RALPH_MAX_CYCLES: o dev pode ter essas exportadas no
    # shell (ex: RALPH_TEST_CMD no .zshrc). Herda-las aqui sobrepoe a deteccao
    # por manifest e quebra os casos 13/16 com uma falha que nao existe no ralph.
    env -u RALPH_TEST_CMD -u RALPH_MAX_CYCLES -u RALPH_MAX_LIMIT_WAITS \
    PATH="$dir/bin:$PATH" \
    MOCK_STATE="$dir/state" \
    MOCK_SCENARIO="$scenario" \
    MOCK_TEST_CMD="$dir/test.sh" \
    RALPH_LIMIT_WAIT_DEFAULT=1 \
    RALPH_LIMIT_BUFFER=1 \
    RALPH_VERIFY="${CASE_VERIFY:-}" \
    RALPH_VERIFY_MODEL="${CASE_VERIFY_MODEL:-}" \
    RALPH_MODEL="${CASE_MODEL:-}" \
    RALPH_EFFORT="${CASE_EFFORT:-}" \
    RALPH_ROUTE="${CASE_ROUTE:-}" \
    RALPH_ROUTE_API="${CASE_ROUTE_API:-}" \
    RALPH_ROUTE_KEY="${CASE_ROUTE_KEY:-}" \
    RALPH_ROUTE_URL="${CASE_ROUTE_URL:-}" \
    RALPH_ROUTE_MODEL="" \
    RALPH_ISOLATE="${CASE_ISOLATE:-}" \
    RALPH_CODE_MODE="${CASE_CODE_MODE:-}" \
    MOCK_ROUTE="${CASE_MOCK_ROUTE:-ok}" \
    MOCK_API="${CASE_MOCK_API:-ok}" \
      bash "$RALPH" "$@" > "$dir/out.log" 2>&1
  ) || rc=$?
  echo "$rc"
}

# Igual ao run_ralph, mas PRESERVA RALPH_TEST_CMD do chamador — para exercitar
# de proposito o caso em que a variavel do ambiente vence a deteccao.
run_ralph_env() {
  local dir="$1" scenario="$2"; shift 2
  local rc=0
  (
    cd "$dir/repo" || exit 1
    PATH="$dir/bin:$PATH" \
    MOCK_STATE="$dir/state" \
    MOCK_SCENARIO="$scenario" \
    MOCK_TEST_CMD="$dir/test.sh" \
    RALPH_LIMIT_WAIT_DEFAULT=1 \
    RALPH_LIMIT_BUFFER=1 \
      bash "$RALPH" "$@" > "$dir/out.log" 2>&1
  ) || rc=$?
  echo "$rc"
}

commits() { git -C "$1/repo" rev-list --count HEAD; }

case_enabled() { [ -z "$ONLY" ] || [ "$ONLY" = "$1" ]; }

header() { echo -e "\n${YELLOW}== $1${NC}"; }

# O /bin/bash do macOS e 3.2: arrays associativos fariam o ralph abortar antes
# de iniciar Codex ou Claude. Esta guarda tambem protege os CI Linux mais novos.
if case_enabled bash32-compat; then
  header "0. ralph e ralph-watch permanecem compativeis com Bash 3.2"
  for f in "$RALPH" "$ROOT/scripts/ralph-watch.sh"; do
    assert_not_contains "$f" "declare -A" "$(basename "$f"): sem arrays associativos globais"
    assert_not_contains "$f" "local -A" "$(basename "$f"): sem arrays associativos locais"
    assert_not_contains "$f" "mapfile" "$(basename "$f"): sem mapfile"
    assert_not_contains "$f" "readarray" "$(basename "$f"): sem readarray"
    assert_not_contains "$f" ",,}" "$(basename "$f"): sem \${var,,}"
    # Bash 3.2 recusa `read -t` fracionado ("invalid timeout specification")
    assert_not_contains "$f" " -t 0." "$(basename "$f"): sem read -t fracionado literal"
  done
fi

# ---------------------------------------------------------------------------
# 1. Fase ok de primeira -> 1 commit por fase, progresso gravado
# ---------------------------------------------------------------------------
if case_enabled ok-first; then
  header "1. fase ok de primeira"
  d=$(new_case ok-first)
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "exit 0"
  assert_eq 3 "$(commits "$d")" "2 commits de fase (1 fixture + 2)"
  assert_contains "$d/repo/.phases/.progress" "phase-01.md" "progresso registra phase-01"
  assert_contains "$d/repo/.phases/.progress" "phase-02.md" "progresso registra phase-02"
  assert_eq "feat(phase-2): Feature" "$(git -C "$d/repo" log -1 --pretty=%s)" "mensagem de commit da ultima fase"
  assert_eq 2 "$(cat "$d/state/impl_calls")" "1 sessao de implementacao por fase (2 fases)"
  assert_eq 2 "$(cat "$d/state/verify_calls")" "gate 3 (default always) rodou em toda fase"
fi

# ---------------------------------------------------------------------------
# 2. Gate 2 vermelho 1x -> ciclo de correcao -> verde -> 1 commit so
# ---------------------------------------------------------------------------
if case_enabled test-red-once; then
  header "2. gate 2 vermelho uma vez -> ciclo de correcao"
  d=$(new_case test-red-once)
  rc=$(run_ralph "$d" test-red-once --engine claude --test-cmd "$d/test.sh" --max-cycles 2)
  assert_eq 0 "$rc" "exit 0"
  assert_eq 3 "$(commits "$d")" "1 commit por fase (ciclo intermediario nao commita)"
  assert_contains "$d/out.log" "Gate 2 vermelho" "gate 2 reportado vermelho"
  assert_contains "$d/out.log" "Ciclo de correcao 2/2" "entrou em ciclo de correcao"
  # o prompt de correcao carrega a causa REAL, nao "os testes falharam" generico
  assert_contains "$d/repo/.phases/prompts/phase-01.cycle-2.txt" "ExpectedFooTest" "prompt de correcao carrega a saida do teste"
  assert_contains "$d/repo/.phases/prompts/phase-01.cycle-2.txt" "## Fase a completar" "prompt de correcao e auto-contido (fase inteira)"
  # logs por ciclo, nunca sobrescritos
  test -f "$d/repo/.phases/logs/phase-01.cycle-1.log" && test -f "$d/repo/.phases/logs/phase-01.cycle-2.log" \
    && ok "logs por ciclo preservados" || bad "logs por ciclo preservados"
fi

# ---------------------------------------------------------------------------
# 3. Engine nao escreve nada e a fase esta incompleta -> falha sem commit
#    (gate 1 sinaliza; quem reprova e o verificador, contra o codigo real)
# ---------------------------------------------------------------------------
if case_enabled empty-diff; then
  header "3. engine nao escreve nada + fase incompleta -> falha sem commit"
  d=$(new_case empty-diff)
  rc=$(run_ralph "$d" empty-diff --engine claude --test-cmd "$d/test.sh" --max-cycles 2)
  assert_eq 1 "$rc" "exit 1"
  assert_eq 1 "$(commits "$d")" "nenhum commit criado (sem --allow-empty)"
  assert_contains "$d/out.log" "a sessao nao escreveu nada" "gate 1 sinalizou a sessao vazia"
  assert_contains "$d/out.log" "Gate 3 vermelho" "verificador reprovou contra o codigo real"
  assert_contains "$d/out.log" "Parando na primeira fase que falhou" "politica default = parar"
  assert_contains "$d/repo/.phases/prompts/phase-01.cycle-2.txt" "sem alterar nenhum arquivo" "causa do ciclo cita a sessao vazia"
fi

# ---------------------------------------------------------------------------
# 4. Verificador INCOMPLETE 1x -> ciclo -> DONE -> commit
# ---------------------------------------------------------------------------
if case_enabled verify-incomplete; then
  header "4. verificador INCOMPLETE uma vez -> ciclo -> DONE"
  d=$(new_case verify-incomplete)
  rc=$(run_ralph "$d" verify-incomplete-once --engine claude --test-cmd "$d/test.sh" --max-cycles 2)
  assert_eq 0 "$rc" "exit 0"
  assert_eq 3 "$(commits "$d")" "1 commit por fase"
  assert_contains "$d/out.log" "Gate 3 vermelho" "gate 3 reportado vermelho"
  assert_contains "$d/repo/.phases/prompts/phase-01.cycle-2.txt" "TASK 1: INCOMPLETE" "prompt de correcao carrega as tasks incompletas verbatim"
  test -f "$d/repo/.phases/logs/phase-01.verify-1.log" && ok "log do verificador por ciclo" || bad "log do verificador por ciclo"
fi

# ---------------------------------------------------------------------------
# 5. Limite com epoch -> espera -> re-executa a MESMA fase sem consumir ciclo
# ---------------------------------------------------------------------------
if case_enabled limit-epoch; then
  header "5. limite com epoch -> espera -> mesma fase"
  d=$(new_case limit-epoch)
  # --max-cycles 1: se a espera consumisse um ciclo, a fase falharia
  rc=$(run_ralph "$d" limit-epoch --engine claude --test-cmd "$d/test.sh" --max-cycles 1)
  assert_eq 0 "$rc" "exit 0 (limite nao consome ciclo)"
  assert_eq 3 "$(commits "$d")" "fases commitadas apos a espera"
  assert_contains "$d/out.log" "Limite de uso atingido" "limite detectado"
  assert_contains "$d/out.log" "Reset previsto para" "epoch de reset extraido do log"
fi

# ---------------------------------------------------------------------------
# 6. Limite generico sem epoch -> fallback wait
# ---------------------------------------------------------------------------
if case_enabled limit-generic; then
  header "6. limite generico sem epoch -> fallback"
  d=$(new_case limit-generic)
  rc=$(run_ralph "$d" limit-generic --engine codex --test-cmd "$d/test.sh" --max-cycles 1)
  assert_eq 0 "$rc" "exit 0"
  assert_contains "$d/out.log" "Sem horario de reset no output" "usou o fallback de espera"
  assert_eq 3 "$(commits "$d")" "fases commitadas apos a espera"
fi

# ---------------------------------------------------------------------------
# 7. "429 Too Many Requests" no MEIO do log -> NAO dispara espera (regressao)
# ---------------------------------------------------------------------------
if case_enabled false-429; then
  header "7. 429 no meio do log nao dispara espera"
  d=$(new_case false-429)
  start=$(date +%s)
  rc=$(run_ralph "$d" false-429 --engine codex --test-cmd "$d/test.sh" --max-cycles 1)
  elapsed=$(($(date +%s) - start))
  assert_eq 0 "$rc" "exit 0"
  assert_not_contains "$d/out.log" "Limite de uso atingido" "nao interpretou 429 de teste como limite"
  assert_contains "$d/repo/.phases/logs/phase-01.cycle-1.log" "429 Too Many Requests" "o 429 realmente estava no log"
  [ "$elapsed" -lt 5 ] && ok "sem espera (${elapsed}s)" || bad "sem espera (${elapsed}s)"
fi

# ---------------------------------------------------------------------------
# 8. Segunda execucao com mesmo input -> fases feitas puladas (resume vivo)
# ---------------------------------------------------------------------------
if case_enabled resume; then
  header "8. resume: segunda execucao pula fases feitas"
  d=$(new_case resume)
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "primeira execucao verde"
  before=$(commits "$d")
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "segunda execucao verde"
  assert_eq "$before" "$(commits "$d")" "nenhum commit novo"
  assert_contains "$d/out.log" "Progresso anterior preservado" "progresso preservado (input inalterado)"
  assert_contains "$d/out.log" "(ja completada)" "fases puladas"
fi

# ---------------------------------------------------------------------------
# 9. Input mutado entre execucoes -> progresso invalidado com aviso
# ---------------------------------------------------------------------------
if case_enabled resume-invalidated; then
  header "9. input mutado -> progresso invalidado"
  d=$(new_case resume-invalidated)
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "primeira execucao verde"
  before=$(commits "$d")
  (
    cd "$d/repo" || exit 1
    printf '\n## Phase 3: Extra\n\n- [ ] **Task:** cria o arquivo D\n  - **Acceptance criteria:**\n    - o arquivo existe\n' >> .spec/init/project-phases.md
    git add -A && git commit -q -m "chore: nova fase"
  )
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "segunda execucao verde"
  assert_contains "$d/out.log" "progresso zerado" "progresso invalidado com aviso"
  assert_eq $((before + 4)) "$(commits "$d")" "3 fases re-executadas + commit da mutacao"
fi

# ---------------------------------------------------------------------------
# 10. Arvore suja no preflight -> abort antes de qualquer sessao
# ---------------------------------------------------------------------------
if case_enabled dirty-tree; then
  header "10. arvore suja -> abort no preflight"
  d=$(new_case dirty-tree)
  echo "trabalho nao commitado" > "$d/repo/rascunho.txt"
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh")
  assert_eq 1 "$rc" "exit 1"
  assert_contains "$d/out.log" "Arvore de trabalho suja" "abortou com instrucao"
  test -f "$d/state/impl_calls" && bad "nenhuma sessao de engine iniciada" || ok "nenhuma sessao de engine iniciada"
fi

# ---------------------------------------------------------------------------
# 11. Contrato de formato do input -> abort antes de gastar token
# ---------------------------------------------------------------------------
if case_enabled bad-format; then
  header "11. heading de fase torto -> abort no preflight"
  d=$(new_case bad-format)
  (
    cd "$d/repo" || exit 1
    # sed -i sem sufixo e GNU-ism: no BSD (macOS) ele consome o script como
    # sufixo de backup, falha e deixa o arquivo intacto — a fixture nunca ficava
    # torta e o caso passava por engano.
    sed 's/^## Phase 2: Feature$/## Phase Two — Feature/' .spec/init/project-phases.md > phases.tmp
    mv phases.tmp .spec/init/project-phases.md
    grep -q '^## Phase Two' .spec/init/project-phases.md || { echo "fixture nao ficou torta"; exit 1; }
    git add -A && git commit -q -m "chore: heading torto"
  )
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh")
  # "## Phase Two" nao casa com '^## Phase [0-9]+: ' -> heading malformado
  assert_eq 1 "$rc" "exit 1"
  assert_contains "$d/out.log" "Contrato de formato violado" "abortou por formato invalido"
  test -f "$d/state/impl_calls" && bad "nenhuma sessao de engine iniciada" || ok "nenhuma sessao de engine iniciada"
fi

# ---------------------------------------------------------------------------
# 12. Ciclo de correcao que nao escreve nada, mas o codigo do ciclo anterior
#     esta completo e verde -> a fase passa (o verificador manda, nao o diff)
# ---------------------------------------------------------------------------
if case_enabled stall-after-red; then
  header "12. ciclo sem escrita + codigo completo -> gate 3 decide, fase passa"
  d=$(new_case stall-after-red)
  rc=$(run_ralph "$d" stall-after-red --engine claude --test-cmd "$d/test.sh" --max-cycles 2)
  assert_eq 0 "$rc" "exit 0"
  # o mock so escreve na 1a sessao: fase 1 commita apos o ciclo 2; fase 2 cai
  # no caminho "ja implementada" (o verificador ve o codigo e aprova)
  assert_eq 2 "$(commits "$d")" "1 commit (fase 1); fase 2 nao tinha o que commitar"
  assert_contains "$d/out.log" "Gate 2 vermelho" "o ciclo comecou por um gate 2 vermelho"
  assert_contains "$d/out.log" "a sessao nao escreveu nada" "gate 1 sinalizou a sessao vazia do ciclo 2"
  assert_contains "$d/out.log" "feat(phase-1)" "fase 1 commitada apos o ciclo de correcao"
fi

# ---------------------------------------------------------------------------
# 17. Fase JA implementada em HEAD (run anterior commitada) -> reconhecida
#     sem commit, sem falhar. Regressao do bug real: o engine nao escreve
#     porque nao ha o que escrever, e o gate 1 reprovava isso.
# ---------------------------------------------------------------------------
if case_enabled already-done; then
  header "17. fase ja implementada em HEAD -> reconhecida sem commit"
  d=$(new_case already-done)
  # simula a run anterior: codigo implementado e commitado a mao, progress vazio
  mkdir -p "$d/repo/src"
  echo "impl previo" > "$d/repo/src/impl-1.txt"
  git -C "$d/repo" add -A && git -C "$d/repo" commit -q -m "feat: trabalho da run anterior"
  before=$(commits "$d")

  rc=$(run_ralph "$d" already-done --engine claude --test-cmd "$d/test.sh" --max-cycles 1)
  assert_eq 0 "$rc" "exit 0 (nao reprova fase ja implementada)"
  assert_contains "$d/out.log" "JA IMPLEMENTADA" "reconheceu a fase como feita"
  assert_eq "$before" "$(commits "$d")" "nenhum commit criado (nada a commitar)"
  assert_contains "$d/repo/.phases/.progress" "phase-01.md" "progresso registra a fase"
  assert_contains "$d/repo/.phases/.progress" "phase-02.md" "progresso registra a fase seguinte"
fi

# ---------------------------------------------------------------------------
# 18. Fase falhou -> avisa que o trabalho parcial ficou na arvore
# ---------------------------------------------------------------------------
if case_enabled dirty-after-fail; then
  header "18. fase falhou com trabalho na arvore -> instrui o dev"
  d=$(new_case dirty-after-fail)
  # verify-incomplete-once com 1 ciclo: escreve, testes verdes, verificador reprova
  rc=$(run_ralph "$d" verify-incomplete-once --engine claude --test-cmd "$d/test.sh" --max-cycles 1)
  assert_eq 1 "$rc" "exit 1"
  assert_eq 1 "$(commits "$d")" "nenhum commit"
  assert_contains "$d/out.log" "trabalho parcial desta fase ficou na arvore" "avisou sobre a arvore suja"
  assert_contains "$d/out.log" "git clean -fd" "deu a saida de descarte"
fi

# ---------------------------------------------------------------------------
# 19. --no-verify desliga o gate 3 mesmo no caminho suspeito (sessao sem
#     escrita). Escolha explicita do dev: o ralph confia no gate 2 sozinho.
# ---------------------------------------------------------------------------
if case_enabled no-verify; then
  header "19. --no-verify desliga o gate 3 ate no caminho suspeito"
  d=$(new_case no-verify)
  rc=$(run_ralph "$d" empty-diff --engine claude --test-cmd "$d/test.sh" --max-cycles 1 --no-verify)
  assert_eq 0 "$rc" "exit 0 (gate 2 verde decide sozinho)"
  assert_contains "$d/out.log" "Gate 3 pulado (--no-verify)" "skip explicito logado"
  assert_contains "$d/out.log" "Gate 2 verde contra o codigo em HEAD" "mensagem nao menciona gate 3 (nao rodou)"
  test -f "$d/state/verify_calls" && bad "nenhuma sessao verificadora gasta" || ok "nenhuma sessao verificadora gasta"
fi

# ---------------------------------------------------------------------------
# 20. RALPH_VERIFY=auto (opt-in): caminho feliz (sessao escreveu + suite verde)
#     pula o gate 3; a fase ainda commita.
# ---------------------------------------------------------------------------
if case_enabled verify-auto; then
  header "20. RALPH_VERIFY=auto pula o gate 3 no caminho feliz"
  d=$(new_case verify-auto)
  rc=$(CASE_VERIFY=auto run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "exit 0"
  assert_eq 3 "$(commits "$d")" "fases commitadas"
  assert_contains "$d/out.log" "Gate 3 pulado: a sessao escreveu codigo" "skip logado com a causa"
  test -f "$d/state/verify_calls" && bad "nenhuma sessao verificadora gasta" || ok "nenhuma sessao verificadora gasta"
fi

# ---------------------------------------------------------------------------
# 21. Verificador roda com modelo barato: sonnet por default no claude,
#     RALPH_VERIFY_MODEL sobrepoe.
# ---------------------------------------------------------------------------
if case_enabled verify-model; then
  header "21. verificador usa modelo barato (sonnet default, env sobrepoe)"
  d=$(new_case verify-model)
  # fase ja implementada em HEAD: sessao nao escreve -> gate 3 roda em auto
  mkdir -p "$d/repo/src"
  echo "impl previo" > "$d/repo/src/impl-1.txt"
  git -C "$d/repo" add -A && git -C "$d/repo" commit -q -m "feat: trabalho previo"
  rc=$(run_ralph "$d" already-done --engine claude --test-cmd "$d/test.sh" --max-cycles 1)
  assert_eq 0 "$rc" "exit 0"
  assert_eq "sonnet" "$(cat "$d/state/verify_model" 2>/dev/null)" "verify chamado com --model sonnet"
  assert_contains "$d/out.log" "modelo: sonnet" "log do gate 3 informa o modelo"

  d2=$(new_case verify-model-override)
  mkdir -p "$d2/repo/src"
  echo "impl previo" > "$d2/repo/src/impl-1.txt"
  git -C "$d2/repo" add -A && git -C "$d2/repo" commit -q -m "feat: trabalho previo"
  rc=$(CASE_VERIFY_MODEL=haiku run_ralph "$d2" already-done --engine claude --test-cmd "$d2/test.sh" --max-cycles 1)
  assert_eq 0 "$rc" "exit 0 (override)"
  assert_eq "haiku" "$(cat "$d2/state/verify_model" 2>/dev/null)" "RALPH_VERIFY_MODEL sobrepoe o default"
fi

# ---------------------------------------------------------------------------
# 13. Laravel Sail com containers de pe -> gate 2 usa `vendor/bin/sail test`
#     (e NAO `composer test`, que rodaria no host sem PHP nem banco)
# ---------------------------------------------------------------------------
if case_enabled sail-up; then
  header "13. Laravel Sail up -> gate 2 roda sail test"
  d=$(new_case sail-up)
  make_sail_fixture "$d/repo" up
  git -C "$d/repo" add -A && git -C "$d/repo" commit -q -m "chore: sail"
  rc=$(run_ralph "$d" ok --engine claude)   # sem --test-cmd: exercita a deteccao
  assert_eq 0 "$rc" "exit 0"
  assert_contains "$d/out.log" "comando de teste (detectado): vendor/bin/sail test" "detectou sail test"
  assert_not_contains "$d/out.log" "composer test" "composer test nao foi escolhido"
  assert_contains "$d/out.log" "Sail: containers de pe" "checou containers no preflight"
  # base = 2 commits (fixture + chore: sail) + 2 fases
  assert_eq 4 "$(commits "$d")" "fases commitadas (gate 2 rodou de verdade)"
  assert_eq 2 "$(cat "$d/state/test_calls")" "a suite rodou 1x por fase, via sail"
  # o agente precisa saber qual runner usar, senao roda php artisan test no host
  assert_contains "$d/repo/.phases/prompts/phase-01.cycle-1.txt" "vendor/bin/sail test" "prompt informa o comando de teste"
  assert_contains "$d/repo/.phases/prompts/phase-01.cycle-1.txt" "Nunca rode essas ferramentas no host" "prompt avisa sobre o container"
fi

# ---------------------------------------------------------------------------
# 14. Sail com containers parados -> abort no preflight, zero tokens
# ---------------------------------------------------------------------------
if case_enabled sail-down; then
  header "14. Laravel Sail down -> abort no preflight"
  d=$(new_case sail-down)
  make_sail_fixture "$d/repo" down
  git -C "$d/repo" add -A && git -C "$d/repo" commit -q -m "chore: sail"
  rc=$(run_ralph "$d" ok --engine claude)
  assert_eq 1 "$rc" "exit 1"
  assert_contains "$d/out.log" "containers nao estao de pe" "abortou com a causa"
  assert_contains "$d/out.log" "vendor/bin/sail up -d" "instruiu como subir o ambiente"
  assert_eq 2 "$(commits "$d")" "nenhum commit de fase"
  test -f "$d/state/impl_calls" && bad "nenhuma sessao de engine iniciada" || ok "nenhuma sessao de engine iniciada"
fi

# ---------------------------------------------------------------------------
# 15. --test-cmd sobrepoe a deteccao de Sail
# ---------------------------------------------------------------------------
if case_enabled sail-override; then
  header "15. --test-cmd sobrepoe a deteccao de Sail"
  d=$(new_case sail-override)
  make_sail_fixture "$d/repo" down   # containers parados, mas o cmd nao usa sail
  git -C "$d/repo" add -A && git -C "$d/repo" commit -q -m "chore: sail"
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "exit 0 (nao checa containers para cmd sem sail)"
  assert_contains "$d/out.log" "comando de teste (--test-cmd)" "override respeitado"
  assert_eq 4 "$(commits "$d")" "fases commitadas"
fi

# ---------------------------------------------------------------------------
# 16. Laravel sem Sail -> composer test (regressao: nao vira sail test)
# ---------------------------------------------------------------------------
if case_enabled laravel-no-sail; then
  header "16. Laravel sem Sail -> composer test"
  d=$(new_case laravel-no-sail)
  touch "$d/repo/artisan"
  printf '{ "scripts": { "test": "phpunit" } }\n' > "$d/repo/composer.json"
  git -C "$d/repo" add -A && git -C "$d/repo" commit -q -m "chore: laravel"
  # nao roda ate o fim: so precisamos do preflight resolvendo o comando
  run_ralph "$d" empty-diff --engine claude --max-cycles 1 > /dev/null
  assert_contains "$d/out.log" "comando de teste (detectado): composer test" "sem sail -> composer test"
  assert_not_contains "$d/out.log" "Sail" "nao mencionou Sail"
fi

# ---------------------------------------------------------------------------
# 22. Estado observavel publicado: fases E tasks, com os titulos reais
# ---------------------------------------------------------------------------
if case_enabled state-published; then
  header "22. estado publicado em .phases/state/run.tsv"
  d=$(new_case state-published)
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "exit 0"
  s="$d/repo/.phases/state/run.tsv"
  test -f "$s" && ok "run.tsv criado" || bad "run.tsv criado"
  assert_contains "$s" "$(printf 'META\tstatus\tfinished')" "status final do run"
  assert_contains "$s" "$(printf 'META\tengine\tclaude')" "engine no estado"
  assert_contains "$s" "$(printf 'PHASE\t1\tdone')" "fase 1 concluida"
  assert_contains "$s" "$(printf 'PHASE\t2\tdone')" "fase 2 concluida"
  # o titulo da task vem do item `- [ ]`, sem o ruido de markdown
  assert_contains "$s" "$(printf 'TASK\t1\t1\tdone\tcria o arquivo A')" "task 1 da fase 1 com titulo limpo"
  assert_contains "$s" "$(printf 'TASK\t1\t2\tdone\tcria o arquivo B')" "task 2 da fase 1"
  assert_contains "$s" "$(printf 'TASK\t2\t1\tdone\tcria o arquivo C')" "task da fase 2"
  assert_not_contains "$s" '**Task:**' "markdown removido do titulo"
fi

# ---------------------------------------------------------------------------
# 23. Watcher do stream traduz a lista de tarefas do agente (teste de unidade)
#     E o mecanismo que da progresso por task: sem ele o painel so sabe
#     "fase em execucao".
# ---------------------------------------------------------------------------
if case_enabled stream-watch; then
  header "23. watcher traduz TaskCreate/TaskUpdate do stream em estado por task"
  d="$TMP/stream-watch"
  mkdir -p "$d"

  # Stream com 3 tarefas: a 1a concluida, a 2a em andamento, a 3a intocada.
  cat > "$d/stream.jsonl" <<'STREAM'
{"type":"system","subtype":"init","session_id":"x"}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"TaskCreate","input":{"subject":"alfa"}}]}}
{"type":"user","tool_use_result":{"task":{"id":"1","subject":"alfa"}}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"TaskCreate","input":{"subject":"beta"}}]}}
{"type":"user","tool_use_result":{"task":{"id":"2","subject":"beta"}}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"TaskCreate","input":{"subject":"gama"}}]}}
{"type":"user","tool_use_result":{"task":{"id":"3","subject":"gama"}}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"TaskUpdate","input":{"taskId":"1","status":"in_progress"}}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"TaskUpdate","input":{"taskId":"1","status":"completed"}}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"TaskUpdate","input":{"taskId":"2","status":"in_progress"}}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"npm test","description":"rodando a suite"}}]}}
{"type":"result","subtype":"success","is_error":false}
STREAM

  (
    RALPH_LIB_ONLY=1
    export RALPH_LIB_ONLY
    # shellcheck disable=SC1090
    source "$RALPH" 2>/dev/null
    set +e
    stream_watch "$d/live.tsv" 7 1 < "$d/stream.jsonl" > /dev/null
  )

  assert_contains "$d/live.tsv" "$(printf 'PHASE\t7')" "live.tsv aponta a fase corrente"
  assert_contains "$d/live.tsv" "$(printf 'LIVE\t1\tdone')" "task 1 concluida"
  assert_contains "$d/live.tsv" "$(printf 'LIVE\t2\trunning')" "task 2 em execucao"
  assert_contains "$d/live.tsv" "$(printf 'LIVE\t3\tpending')" "task 3 ainda pendente"
  assert_contains "$d/live.tsv" "rodando a suite" "atividade corrente vem do tool_use"
fi

# ---------------------------------------------------------------------------
# 24. Veredito do gate 3 sobrepoe o que a sessao achou que fez: a task que o
#     verificador reprovou fica INCOMPLETE no estado, nao "concluida".
# ---------------------------------------------------------------------------
if case_enabled state-verify-truth; then
  header "24. gate 3 corrige o status por task no estado"
  d=$(new_case state-verify-truth)
  rc=$(run_ralph "$d" verify-incomplete-once --engine claude --test-cmd "$d/test.sh" --max-cycles 1)
  assert_eq 1 "$rc" "exit 1 (fase reprovada pelo gate 3)"
  s="$d/repo/.phases/state/run.tsv"
  assert_contains "$s" "$(printf 'TASK\t1\t1\tincomplete')" "task reprovada pelo verificador"
  assert_contains "$s" "$(printf 'TASK\t1\t2\tdone')" "task aprovada pelo verificador"
  assert_contains "$s" "$(printf 'PHASE\t1\tfailed')" "fase marcada como falha"
  assert_contains "$s" "$(printf 'META\tstatus\tfailed')" "run marcado como falho"
fi

# ---------------------------------------------------------------------------
# 25. ralph-watch.sh --once renderiza o estado de um run real
# ---------------------------------------------------------------------------
if case_enabled watch-render; then
  header "25. ralph-watch.sh --once renderiza o painel"
  d=$(new_case watch-render)
  run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" > /dev/null
  RALPH_WATCH_COLS=110 "$ROOT/scripts/ralph-watch.sh" --once --no-color "$d/repo" > "$d/panel.txt" 2>&1
  assert_eq 0 "$?" "renderizou sem erro"
  assert_contains "$d/panel.txt" "RALPH" "cabecalho"
  assert_contains "$d/panel.txt" "Foundation" "titulo da fase 1"
  assert_contains "$d/panel.txt" "cria o arquivo A" "titulo da task"
  assert_contains "$d/panel.txt" "Concluída" "status por linha"
  assert_contains "$d/panel.txt" "G0" "coluna de gates"

  # sem estado nenhum -> erro claro, nao stack trace
  mkdir -p "$TMP/empty-repo"
  "$ROOT/scripts/ralph-watch.sh" --once --no-color "$TMP/empty-repo" > "$d/empty.txt" 2>&1
  rc=$?
  assert_eq 1 "$rc" "sai 1 sem estado"
  assert_contains "$d/empty.txt" "Nenhum estado" "mensagem de estado ausente"
fi

# ---------------------------------------------------------------------------
# 26. --dashboard sem o ralph-watch.sh ao lado -> degrada com aviso, nao morre
#     (o ralph.sh continua sendo copiavel sozinho para outro repo)
# ---------------------------------------------------------------------------
if case_enabled dashboard-degrade; then
  header "26. --dashboard sem ralph-watch.sh -> aviso e segue"
  d=$(new_case dashboard-degrade)
  cp "$RALPH" "$d/ralph-solo.sh"
  rc=$(RALPH="$d/ralph-solo.sh" run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --dashboard)
  assert_eq 0 "$rc" "exit 0 (run completo mesmo sem o painel)"
  assert_contains "$d/out.log" "nao existe" "avisou que o painel nao esta disponivel"
  assert_contains "$d/out.log" "estado continua publicado" "apontou o caminho alternativo"
  assert_eq 3 "$(commits "$d")" "fases commitadas normalmente"
fi

# ---------------------------------------------------------------------------
# 27. O requisito central: DURANTE a fase, com a sessao ainda aberta, a task 1
#     aparece concluida, a task 2 em execucao e a FASE em execucao. Sem isto o
#     progresso so apareceria de uma vez, no fim da fase.
# ---------------------------------------------------------------------------
if case_enabled live-progress; then
  header "27. progresso por task visivel com a fase ainda em execucao"
  d=$(new_case live-progress)

  (
    cd "$d/repo" || exit 1
    env -u RALPH_TEST_CMD -u RALPH_MAX_CYCLES \
    PATH="$d/bin:$PATH" MOCK_STATE="$d/state" MOCK_SCENARIO=stream-slow \
    MOCK_TEST_CMD="$d/test.sh" MOCK_SLOW_SECS=6 RALPH_VERIFY=off \
      bash "$RALPH" --engine claude --test-cmd "$d/test.sh" > "$d/out.log" 2>&1
  ) &
  ralph_pid=$!

  # Espera o mock anunciar que esta no meio da fase, entao fotografa o estado.
  snap=""
  for _ in $(seq 1 100); do
    if [ -f "$d/state/slow_midpoint" ]; then
      sleep 0.5
      snap=$(cat "$d/repo/.phases/state/live.tsv" 2>/dev/null)
      break
    fi
    sleep 0.2
  done

  phase_snap=$(grep -E '^PHASE[[:space:]]+1[[:space:]]' "$d/repo/.phases/state/run.tsv" 2>/dev/null || true)
  panel=$(RALPH_WATCH_COLS=110 "$ROOT/scripts/ralph-watch.sh" --once --no-color "$d/repo" 2>&1 || true)

  wait "$ralph_pid" 2>/dev/null
  ralph_rc=$?

  printf '%s\n' "$snap" > "$d/snap.tsv"
  printf '%s\n' "$panel" > "$d/panel-live.txt"

  assert_contains "$d/snap.tsv" "$(printf 'LIVE\t1\tdone')" "no meio da fase: task 1 ja concluida"
  assert_contains "$d/snap.tsv" "$(printf 'LIVE\t2\trunning')" "no meio da fase: task 2 em execucao"
  case "$phase_snap" in
    *running*) ok "no meio da fase: a fase segue em execucao" ;;
    *)         bad "no meio da fase: a fase segue em execucao (veio '$phase_snap')" ;;
  esac
  # o painel renderizado no mesmo instante mostra os tres estados juntos
  assert_contains "$d/panel-live.txt" "Em execução" "painel mostra algo em execucao"
  assert_contains "$d/panel-live.txt" "Concluída" "painel mostra a task ja concluida"
  assert_eq 0 "$ralph_rc" "o run terminou verde depois disso"
fi

# ---------------------------------------------------------------------------
# 28. REGRESSAO: ferramenta que falha DENTRO da sessao nao pode reprovar o
#     gate 0. Com stream-json o log carrega a conversa inteira, e um
#     tool_result de comando que retornou != 0 traz "is_error":true — varrer o
#     log todo reprovava a fase por causa de um grep sem match.
# ---------------------------------------------------------------------------
if case_enabled gate0-tool-error; then
  header "28. tool_result com is_error nao reprova o gate 0"
  d=$(new_case gate0-tool-error)
  rc=$(run_ralph "$d" tool-error --engine claude --test-cmd "$d/test.sh" --max-cycles 1)
  assert_eq 0 "$rc" "exit 0 (o engine terminou bem)"
  assert_not_contains "$d/out.log" "Gate 0 vermelho" "gate 0 nao reprovou"
  assert_eq 3 "$(commits "$d")" "fases commitadas"
  # o log realmente continha o is_error da ferramenta
  assert_contains "$d/repo/.phases/logs/phase-01.cycle-1.log" '"is_error":true' "o tool_result com erro estava no log"
fi

# ---------------------------------------------------------------------------
# 29. Comando de teste inexistente -> abort no preflight, zero tokens.
#     Caso real: RALPH_TEST_CMD com sail exportado no shell do dev vence a
#     deteccao em QUALQUER projeto; sem este check, todo gate 2 falhava e
#     queimava os 3 ciclos de cada fase.
# ---------------------------------------------------------------------------
if case_enabled test-cmd-missing; then
  header "29. comando de teste inexistente -> abort no preflight"
  d=$(new_case test-cmd-missing)
  rc=$(RALPH_TEST_CMD="vendor/bin/sail composer test:parallel" \
       run_ralph_env "$d" ok --engine claude)
  assert_eq 1 "$rc" "exit 1"
  assert_contains "$d/out.log" "nao executavel" "abortou com a causa"
  assert_contains "$d/out.log" "RALPH_TEST_CMD" "identificou a origem do comando"
  assert_contains "$d/out.log" "env -u RALPH_TEST_CMD" "deu a saida"
  assert_eq 1 "$(commits "$d")" "nenhum commit de fase"
  test -f "$d/state/impl_calls" && bad "nenhuma sessao de engine iniciada" || ok "nenhuma sessao de engine iniciada"
fi

# ---------------------------------------------------------------------------
# 30. Modelo que NAO usa a lista de tarefas: o painel ainda mostra progresso,
#     inferido dos arquivos que o agente escreve. Sem a reserva, uma fase
#     inteira ficava com todas as tasks "pendentes".
# ---------------------------------------------------------------------------
if case_enabled task-fallback; then
  header "30. progresso inferido quando o agente nao usa a lista de tarefas"
  d="$TMP/task-fallback"
  mkdir -p "$d/.phases"

  cat > "$d/.phases/phase-07.md" <<'PH'
## Phase 7: Exemplo

- [ ] **Task:** criar `src/Money.php` com a classe Money
- [ ] **Task:** criar `tests/MoneyTest.php` cobrindo Money
- [ ] **Task:** atualizar o README
PH

  # Stream sem NENHUM TaskCreate/TaskUpdate — so escrita de arquivos.
  cat > "$d/stream.jsonl" <<'STREAM'
{"type":"system","subtype":"init","session_id":"x"}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"/repo/src/Money.php","content":"..."}}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"/repo/tests/MoneyTest.php","content":"..."}}]}}
{"type":"result","subtype":"success","is_error":false}
STREAM

  (
    RALPH_LIB_ONLY=1
    export RALPH_LIB_ONLY
    # shellcheck disable=SC1090
    source "$RALPH" 2>/dev/null
    set +e
    PHASES_DIR="$d/.phases"
    stream_watch "$d/live.tsv" 7 1 phase-07.md < "$d/stream.jsonl" > /dev/null
  )

  assert_contains "$d/live.tsv" "$(printf 'LIVE\t1\tdone')" "task 1 dada por concluida ao passar para a seguinte"
  assert_contains "$d/live.tsv" "$(printf 'LIVE\t2\trunning')" "task 2 em execucao (arquivo sendo escrito)"
  assert_not_contains "$d/live.tsv" "$(printf 'LIVE\t3\t')" "task 3 intocada continua fora do estado"

  # E quando o agente USA a lista, ela manda: a inferencia e descartada.
  cat > "$d/stream2.jsonl" <<'STREAM'
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"/repo/src/Money.php","content":"..."}}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"TaskCreate","input":{"subject":"criar Money"}}]}}
{"type":"user","tool_use_result":{"task":{"id":"1","subject":"criar Money"}}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"TaskUpdate","input":{"taskId":"1","status":"in_progress"}}]}}
{"type":"result","subtype":"success","is_error":false}
STREAM

  (
    RALPH_LIB_ONLY=1
    export RALPH_LIB_ONLY
    # shellcheck disable=SC1090
    source "$RALPH" 2>/dev/null
    set +e
    PHASES_DIR="$d/.phases"
    stream_watch "$d/live2.tsv" 7 1 phase-07.md < "$d/stream2.jsonl" > /dev/null
  )
  assert_contains "$d/live2.tsv" "$(printf 'LIVE\t1\trunning')" "a lista do agente sobrepoe a inferencia"
fi

# ---------------------------------------------------------------------------
# 31. REGRESSAO: task do MEIO que nao cita arquivo nenhum. Caso real — "adicionar
#     as operacoes plus/minus/times a App\Money" acontece dentro do arquivo da
#     task anterior. Ela nao pode ficar pendente ate o fim da fase e depois
#     saltar direto para concluida, como se nunca tivesse rodado.
# ---------------------------------------------------------------------------
if case_enabled task-fallback-middle; then
  header "31. task do meio sem arquivo proprio nao fica para tras"
  d="$TMP/task-fallback-middle"
  mkdir -p "$d/.phases"

  cat > "$d/.phases/phase-09.md" <<'PH'
## Phase 9: Money

- [ ] **Task:** criar `src/Money.php` com a classe `App\Money`
- [ ] **Task:** adicionar as operações `plus`, `minus` e `times` a `App\Money`
- [ ] **Task:** criar `tests/MoneyTest.php` cobrindo `App\Money`
PH

  # O agente escreveu 2 arquivos para 3 tasks — exatamente o run real.
  cat > "$d/stream.jsonl" <<'STREAM'
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"/repo/src/Money.php","content":"..."}}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"/repo/tests/MoneyTest.php","content":"..."}}]}}
{"type":"result","subtype":"success","is_error":false}
STREAM

  (
    RALPH_LIB_ONLY=1
    export RALPH_LIB_ONLY
    # shellcheck disable=SC1090
    source "$RALPH" 2>/dev/null
    set +e
    PHASES_DIR="$d/.phases"
    stream_watch "$d/live.tsv" 9 1 phase-09.md < "$d/stream.jsonl" > /dev/null
  )

  assert_contains "$d/live.tsv" "$(printf 'LIVE\t1\tdone')" "task 1 concluida"
  assert_contains "$d/live.tsv" "$(printf 'LIVE\t2\tdone')" "task 2 (sem arquivo proprio) NAO ficou pendente"
  assert_contains "$d/live.tsv" "$(printf 'LIVE\t3\trunning')" "task 3 em execucao"
fi

# ---------------------------------------------------------------------------
# 32. A barra de tasks mede o run inteiro, nao so a fase corrente.
# ---------------------------------------------------------------------------
if case_enabled watch-task-total; then
  header "32. barra de tasks conta todas as fases"
  d=$(new_case watch-task-total)
  run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" > /dev/null
  # fixture: fase 1 com 2 tasks + fase 2 com 1 task = 3 no total
  RALPH_WATCH_COLS=110 "$ROOT/scripts/ralph-watch.sh" --once --no-color "$d/repo" > "$d/panel.txt" 2>&1
  assert_contains "$d/panel.txt" "Tasks  3/3" "total soma as tasks de todas as fases"
  assert_contains "$d/panel.txt" "Fases  2/2" "total de fases"
fi

# ---------------------------------------------------------------------------
# 33. Plano grande: o painel cabe na altura do terminal, o topo NAO some e a
#     janela da tabela segue a fase corrente.
#     Estado sintetico: o painel e um leitor puro, entao basta escrever o TSV.
# ---------------------------------------------------------------------------
if case_enabled watch-scroll; then
  header "33. janela rolante mantem o cabecalho e segue a fase corrente"
  d="$TMP/watch-scroll"
  mkdir -p "$d/repo/.phases/state"
  {
    printf 'META\tproject\tbig\n'
    printf 'META\tengine\tclaude\n'
    printf 'META\tstatus\trunning\n'
    printf 'META\tstarted\t%s\n' "$(date +%s)"
    printf 'META\trun\ttest-run\n'
    printf 'META\tpid\t1\n'
    printf 'META\tphase_cur\t8\n'
    for p in $(seq 1 12); do
      st=pending; gates="pending pending pending pending"
      [ "$p" -lt 8 ] && { st="done"; gates="pass pass pass pass"; }
      [ "$p" -eq 8 ] && { st=running; gates="pass pass run pending"; }
      printf 'PHASE\t%s\t%s\t1\t%s\tFase numero %s\n' "$p" "$st" "$gates" "$p"
      for t in $(seq 1 4); do
        tst=pending
        [ "$p" -lt 8 ] && tst="done"
        printf 'TASK\t%s\t%s\t%s\tTask %s da fase %s\n' "$p" "$t" "$tst" "$t" "$p"
      done
    done
  } > "$d/repo/.phases/state/run.tsv"

  RALPH_WATCH_COLS=110 RALPH_WATCH_LINES=30 \
    "$ROOT/scripts/ralph-watch.sh" --once --no-color "$d/repo" > "$d/panel.txt" 2>&1

  lines=$(wc -l < "$d/panel.txt")
  if [ "$lines" -le 30 ]; then ok "painel cabe em 30 linhas ($lines)"
  else bad "painel estourou a altura ($lines linhas para 30)"; fi

  assert_contains "$d/panel.txt" "RALPH" "cabecalho continua visivel"
  assert_contains "$d/panel.txt" "Fases  7/12" "barra de progresso continua visivel"
  assert_contains "$d/panel.txt" "Fase numero 8" "fase corrente dentro da janela"
  assert_contains "$d/panel.txt" "acima" "rodape indica o que ficou fora"
  assert_not_contains "$d/panel.txt" "Fase numero 1 " "fase distante ficou fora da janela"

  # sem altura fixada, --once segue sendo dump completo (contrato dos scripts)
  RALPH_WATCH_COLS=110 "$ROOT/scripts/ralph-watch.sh" --once --no-color "$d/repo" > "$d/full.txt" 2>&1
  assert_contains "$d/full.txt" "Fase numero 1 " "dump completo mantem a primeira fase"
  assert_contains "$d/full.txt" "Fase numero 12" "dump completo mantem a ultima fase"

  # plano curto: sem corte, sem rodape de rolagem
  RALPH_WATCH_COLS=110 RALPH_WATCH_LINES=80 \
    "$ROOT/scripts/ralph-watch.sh" --once --no-color "$d/repo" > "$d/tall.txt" 2>&1
  assert_contains "$d/tall.txt" "Fase numero 1 " "terminal alto mostra tudo"
  assert_not_contains "$d/tall.txt" "acima ·" "sem rodape de rolagem quando tudo cabe"
fi

# ---------------------------------------------------------------------------
# 34. A linha em execucao fica realcada de ponta a ponta.
#     \033[0m zera tambem o fundo: sem reinjetar o realce depois de cada reset,
#     o destaque pintava so o primeiro separador e sumia na pratica.
# ---------------------------------------------------------------------------
if case_enabled watch-hilite; then
  header "34. realce da linha em execucao cobre a linha inteira"
  d="$TMP/watch-hilite"
  mkdir -p "$d/repo/.phases/state"
  {
    printf 'META\tproject\thl\n'
    printf 'META\tstatus\trunning\n'
    printf 'META\tstarted\t%s\n' "$(date +%s)"
    printf 'META\tphase_cur\t2\n'
    printf 'PHASE\t1\tdone\t1\tpass pass pass pass\tFase pronta\n'
    printf 'TASK\t1\t1\tdone\tTask pronta\n'
    printf 'PHASE\t2\trunning\t1\tpass pass run pending\tFase viva\n'
    printf 'TASK\t2\t1\tdone\tTask pronta da fase viva\n'
    printf 'TASK\t2\t2\trunning\tTask em execucao agora\n'
    printf 'PHASE\t3\tpending\t0\tpending pending pending pending\tFase futura\n'
  } > "$d/repo/.phases/state/run.tsv"

  RALPH_WATCH_COLS=110 "$ROOT/scripts/ralph-watch.sh" --once --color "$d/repo" > "$d/color.txt" 2>&1

  # Cada reset dentro da linha e seguido de um novo realce; o unico reset sem
  # realce depois e o do fim da linha. Logo: #realces == #resets.
  # tail -1: "Fase viva" tambem aparece no painel TRABALHO ATUAL, acima da
  # tabela — a linha que interessa e a ultima.
  hl_balanced() { # <trecho da linha> -> "resets realces"
    grep -a "$1" "$d/color.txt" | tail -1 \
      | awk 'BEGIN{esc=sprintf("%c",27)}
             { r=gsub(esc"\\[0m",""); h=gsub(esc"\\[48;5;53m",""); print r" "h }'
  }

  assert_eq "$(echo "$(hl_balanced 'Fase viva')" | cut -d' ' -f1)" \
            "$(echo "$(hl_balanced 'Fase viva')" | cut -d' ' -f2)" \
            "fase em execucao: realce reaplicado apos cada reset"
  assert_eq "$(echo "$(hl_balanced 'Task em execucao agora')" | cut -d' ' -f1)" \
            "$(echo "$(hl_balanced 'Task em execucao agora')" | cut -d' ' -f2)" \
            "task em execucao: realce reaplicado apos cada reset"

  # o realce nao vaza para as linhas paradas
  assert_eq "0" "$(echo "$(hl_balanced 'Fase futura')" | cut -d' ' -f2)" \
            "linha pendente sem realce"
  assert_eq "0" "$(echo "$(hl_balanced 'Task pronta da fase viva')" | cut -d' ' -f2)" \
            "task concluida sem realce"

  # mais de um caractere realcado: o bug antigo pintava so o separador inicial
  wide=$(grep -a "Task em execucao agora" "$d/color.txt" | tail -1 \
    | awk 'BEGIN{esc=sprintf("%c",27)} { print gsub(esc"\\[48;5;53m","") }')
  if [ "${wide:-0}" -ge 4 ]; then ok "realce atravessa as colunas da linha ($wide trechos)"
  else bad "realce cobriu poucos trechos da linha (${wide:-0})"; fi
fi

# ---------------------------------------------------------------------------
# 35. REGRESSAO (run real): sessao headless sem NENHUMA ferramenta de lista de
#     tarefas — o agente tenta carregar TaskCreate/TodoWrite com ToolSearch e
#     elas nao existem. O progresso tem que sair dos arquivos que a propria
#     task declara em "Arquivos:", senao a fase inteira fica "Pendente" e so
#     muda no gate 3.
# ---------------------------------------------------------------------------
if case_enabled live-declared-files; then
  header "35. progresso pelos arquivos declarados, sem lista de tarefas"
  d="$TMP/live-declared-files"
  mkdir -p "$d/.phases"

  cat > "$d/.phases/phase-02.md" <<'PH'
## Phase 2: Schema, model e escrita

Espelhar `app/Models/ProductFiscalSetting.php` e `app/Services/Catalog/SaveProductFiscalSettingsService.php`.

- [ ] T03 — Migração `service_fiscal_settings` (aditiva)
      Arquivos: `database/migrations/tenant/2026_08_15_120000_create_service_fiscal_settings_table.php`
      Mudança: `iss_rate` `decimal(5,2)` como em `services.iss_rate`
- [ ] T04 — Model `ServiceFiscalSetting`, factory e relação
      Arquivos: `app/Models/ServiceFiscalSetting.php`, `database/factories/ServiceFiscalSettingFactory.php`
      Mudança: espelha `app/Models/ProductFiscalSetting.php`
- [ ] T05 — `SaveServiceFiscalSettingsService`
      Arquivos: `app/Services/Catalog/SaveServiceFiscalSettingsService.php`
- [ ] T06 — Testes
      Arquivos: `tests/Feature/Catalog/ServiceFiscalSettingsTest.php`
PH

  # Stream do run real: ToolSearch nao acha lista de tarefas; so Read/Edit/Write.
  cat > "$d/stream.jsonl" <<'STREAM'
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"ToolSearch","input":{"query":"select:TaskCreate,TaskUpdate"}}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"ToolSearch","input":{"query":"select:TodoWrite"}}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/repo/app/Models/ProductFiscalSetting.php"}}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"/repo/database/migrations/tenant/2026_08_15_120000_create_service_fiscal_settings_table.php","content":"..."}}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"/repo/app/Models/ServiceFiscalSetting.php","content":"..."}}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"/repo/app/Services/Catalog/SaveServiceFiscalSettingsService.php","content":"..."}}]}}
STREAM

  (
    RALPH_LIB_ONLY=1
    export RALPH_LIB_ONLY
    # shellcheck disable=SC1090
    source "$RALPH" 2>/dev/null
    set +e
    PHASES_DIR="$d/.phases"
    stream_watch "$d/live.tsv" 2 1 phase-02.md < "$d/stream.jsonl" > /dev/null
  )

  assert_contains "$d/live.tsv" "$(printf 'LIVE\t1\tdone')" "task 1 (migração) concluida"
  assert_contains "$d/live.tsv" "$(printf 'LIVE\t2\tdone')" "task 2 (model) concluida"
  assert_contains "$d/live.tsv" "$(printf 'LIVE\t3\trunning')" "task 3 (service) em execucao"
  assert_not_contains "$d/live.tsv" "$(printf 'LIVE\t4\tdone')" "task 4 (testes) ainda nao concluida"

  # o Read do arquivo-espelho citado no preambulo nao pode empurrar o progresso
  (
    RALPH_LIB_ONLY=1
    export RALPH_LIB_ONLY
    # shellcheck disable=SC1090
    source "$RALPH" 2>/dev/null
    set +e
    PHASES_DIR="$d/.phases"
    head -3 "$d/stream.jsonl" | stream_watch "$d/early.tsv" 2 1 phase-02.md > /dev/null
  )
  assert_contains "$d/early.tsv" "$(printf 'LIVE\t1\trunning')" "antes da 1a escrita: task 1 em execucao"
  assert_not_contains "$d/early.tsv" "$(printf 'LIVE\t2\t')" "leitura de arquivo-espelho nao promove task"
fi

# ---------------------------------------------------------------------------
# 36. Protocolo textual: o agente anuncia a task em linhas RALPH-TASK. Nao
#     depende de ferramenta nenhuma, entao funciona em sessao headless — e tem
#     precedencia sobre o palpite baseado em arquivo.
# ---------------------------------------------------------------------------
if case_enabled live-markers; then
  header "36. marcadores RALPH-TASK comandam o progresso"
  d="$TMP/live-markers"
  mkdir -p "$d/.phases"

  cat > "$d/.phases/phase-03.md" <<'PH'
## Phase 3: API

- [ ] T01 — Endpoint de leitura
      Arquivos: `app/Http/Controllers/ReadController.php`
- [ ] T02 — Endpoint de escrita
      Arquivos: `app/Http/Controllers/WriteController.php`
- [ ] T03 — Testes de contrato
      Arquivos: `tests/Feature/ApiContractTest.php`
PH

  cat > "$d/stream.jsonl" <<'STREAM'
{"type":"assistant","message":{"content":[{"type":"text","text":"Vou começar.\n\nRALPH-TASK 1 START"}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"/repo/app/Http/Controllers/ReadController.php","content":"..."}}]}}
{"type":"assistant","message":{"content":[{"type":"text","text":"RALPH-TASK 1 DONE"}]}}
{"type":"assistant","message":{"content":[{"type":"text","text":"RALPH-TASK 2 START"}]}}
STREAM

  (
    RALPH_LIB_ONLY=1
    export RALPH_LIB_ONLY
    # shellcheck disable=SC1090
    source "$RALPH" 2>/dev/null
    set +e
    PHASES_DIR="$d/.phases"
    stream_watch "$d/live.tsv" 3 1 phase-03.md < "$d/stream.jsonl" > /dev/null
  )

  assert_contains "$d/live.tsv" "$(printf 'LIVE\t1\tdone')" "task 1 fechada pelo marcador DONE"
  assert_contains "$d/live.tsv" "$(printf 'LIVE\t2\trunning')" "task 2 aberta pelo marcador START"
  assert_not_contains "$d/live.tsv" "$(printf 'LIVE\t3\t')" "task 3 intocada"

  # marcador de START pula tasks: as anteriores contam como feitas
  cat > "$d/jump.jsonl" <<'STREAM'
{"type":"assistant","message":{"content":[{"type":"text","text":"RALPH-TASK 3 START"}]}}
STREAM
  (
    RALPH_LIB_ONLY=1
    export RALPH_LIB_ONLY
    # shellcheck disable=SC1090
    source "$RALPH" 2>/dev/null
    set +e
    PHASES_DIR="$d/.phases"
    stream_watch "$d/jump.tsv" 3 1 phase-03.md < "$d/jump.jsonl" > /dev/null
  )
  assert_contains "$d/jump.tsv" "$(printf 'LIVE\t2\tdone')" "START da task 3 fecha as anteriores"
  assert_contains "$d/jump.tsv" "$(printf 'LIVE\t3\trunning')" "task 3 em execucao"

  # o texto do PROMPT usa <n> literal: nunca pode virar um marcador
  cat > "$d/prompt.jsonl" <<'STREAM'
{"type":"user","message":{"content":"    RALPH-TASK <n> START     antes de comecar o item n"}}
STREAM
  (
    RALPH_LIB_ONLY=1
    export RALPH_LIB_ONLY
    # shellcheck disable=SC1090
    source "$RALPH" 2>/dev/null
    set +e
    # shellcheck disable=SC2034 # lido pelas funcoes do ralph.sh (source acima)
    PHASES_DIR="$d/.phases"
    stream_watch "$d/prompt.tsv" 3 1 phase-03.md < "$d/prompt.jsonl" > /dev/null
  )
  assert_contains "$d/prompt.tsv" "$(printf 'LIVE\t1\trunning')" "eco do prompt nao move o progresso"
  assert_not_contains "$d/prompt.tsv" "$(printf 'LIVE\t2\t')" "eco do prompt nao cria tasks"
fi

# ---------------------------------------------------------------------------
# 37. REGRESSAO do desenho: o quadro nunca pode rolar a tela nem deixar pedaco
#     do quadro anterior por baixo do novo.
#
#     Os dois defeitos eram um mecanismo em cadeia. Primeiro o quadro estourava
#     a altura (o piso de 3 linhas de tabela mantinha 20 linhas de painel mesmo
#     numa tela de 12) e o terminal ROLAVA. Dali em diante o \033[H escrevia numa
#     tela deslocada, e como o \033[J so limpa do fim do quadro para baixo, as
#     tres linhas em branco do cabecalho e o "RALPH" — curto — nao apagavam o que
#     havia embaixo: o topo ficava com um "RALPHks 19/32", metade quadro novo e
#     metade quadro velho, ate alguem redimensionar a janela.
# ---------------------------------------------------------------------------
if case_enabled watch-frame; then
  header "37. o quadro respeita a altura da tela e limpa cada linha"
  WATCH="$ROOT/scripts/ralph-watch.sh"

  # -- unidade: clamp_lines nunca devolve mais linhas do que o teto ------------
  (
    RALPH_LIB_ONLY=1
    export RALPH_LIB_ONLY RALPH_WATCH_COLS=110
    # shellcheck disable=SC1090
    source "$WATCH" 2>/dev/null
    out=""
    clamp_lines out "$(printf 'a\nb\nc\nd\ne')" 3
    printf '%s' "$out" > "$TMP/clamp3.txt"
    clamp_lines out "$(printf 'a\nb')" 9
    printf '%s' "$out" > "$TMP/clamp9.txt"
  )
  n=$(wc -l < "$TMP/clamp3.txt")
  # 3 linhas sem \n final = 2 quebras: e o que ocupa exatamente 3 linhas da tela
  if [ "$n" -eq 2 ]; then ok "clamp_lines corta no teto de linhas"
  else bad "clamp_lines devolveu $n quebras, esperado 2"; fi
  assert_contains "$TMP/clamp3.txt" "c" "clamp_lines mantem as linhas de cima"
  assert_not_contains "$TMP/clamp3.txt" "d" "clamp_lines descarta o excedente"
  assert_contains "$TMP/clamp9.txt" "b" "clamp_lines nao mexe no que ja cabe"

  # -- integracao: painel real num terminal baixo -----------------------------
  # tmux e o unico jeito de ver a tela como o terminal a monta (rolagem inclusa).
  # Ausencia nao falha o check, mesma politica do shellcheck no check-shell.sh.
  if command -v tmux > /dev/null 2>&1; then
    d="$TMP/watch-frame"
    mkdir -p "$d/repo/.phases/state"
    {
      printf 'META\tproject\tframe\n'
      printf 'META\tengine\tclaude\n'
      printf 'META\tstatus\trunning\n'
      printf 'META\tstarted\t%s\n' "$(date +%s)"
      printf 'META\trun\tframe-run\n'
      printf 'META\tpid\t1\n'
      printf 'META\tphase_cur\t1\n'
      for p in $(seq 1 10); do
        printf 'PHASE\t%s\trunning\t1\tpass pass run pending\tFase numero %s\n' "$p" "$p"
        for t in $(seq 1 3); do
          printf 'TASK\t%s\t%s\tpending\tTask %s da fase %s\n' "$p" "$t" "$t" "$p"
        done
      done
    } > "$d/repo/.phases/state/run.tsv"

    # --embedded desenha na tela normal, sem tela alternativa: e o modo do
    # --dashboard e o unico onde o pane guarda o que foi realmente desenhado.
    tmux kill-session -t ralph-frame-test 2>/dev/null || true
    tmux new-session -d -s ralph-frame-test -x 120 -y 16 \
      "bash '$WATCH' --embedded --interval 1 '$d/repo'" 2>/dev/null || true
    sleep 4
    tmux capture-pane -p -t ralph-frame-test > "$d/pane.txt" 2>/dev/null || true
    tmux kill-session -t ralph-frame-test 2>/dev/null || true

    # O topo do painel tem de estar no topo da TELA. Rolagem empurra o "RALPH"
    # para fora e a primeira linha passa a ser um trecho do meio do quadro.
    if [ -s "$d/pane.txt" ]; then
      head_txt=$(head -3 "$d/pane.txt")
      if printf '%s' "$head_txt" | grep -q 'RALPH'; then
        ok "tela baixa: o topo do painel nao rolou para fora"
      else
        bad "tela baixa: o topo rolou (primeiras linhas: $(head -1 "$d/pane.txt" | cut -c1-40))"
      fi
      lines=$(grep -c '' "$d/pane.txt")
      if [ "$lines" -le 16 ]; then ok "tela baixa: painel dentro das 16 linhas ($lines)"
      else bad "tela baixa: painel ocupou $lines linhas de 16"; fi
    else
      ok "tmux nao devolveu pane (ambiente sem tty) — integracao pulada"
    fi
  else
    ok "tmux ausente — integracao do quadro pulada"
  fi
fi

# ---------------------------------------------------------------------------
# 38. Engine agy: impl em JSON (gate 0 le "status"), verificador em worktree
#     descartavel — o que ele escreve nao chega ao repo nem ao commit
# ---------------------------------------------------------------------------
if case_enabled agy-ok; then
  header "38. engine agy: verificador isolado, escrita do verificador descartada"
  d=$(new_case agy-ok)
  rc=$(run_ralph "$d" agy-verify-writes --engine agy --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "exit 0"
  assert_eq 3 "$(commits "$d")" "1 commit por fase (2 fases)"
  assert_eq 2 "$(cat "$d/state/verify_calls")" "gate 3 rodou em toda fase (viu os nao-rastreados na copia)"
  [ ! -e "$d/repo/src/verifier-leak.txt" ] && ok "escrita do verificador nao vazou para o repo" \
    || bad "escrita do verificador nao vazou para o repo"
  assert_not_contains_cmd=$(git -C "$d/repo" log --all --name-only --pretty=format: | grep -c verifier-leak || true)
  assert_eq 0 "$assert_not_contains_cmd" "escrita do verificador fora de todo commit"
  [ "$(cat "$d/state/worktree_verify_cwd")" != "$(cd "$d/repo" && pwd -P)" ] && ok "verificador rodou fora do repo real" \
    || bad "verificador rodou fora do repo real"
  assert_eq 1 "$(git -C "$d/repo" worktree list | grep -c .)" "worktree de verificacao removida"
fi

if case_enabled agy-staged; then
  header "40. engine agy: mudanca rastreada chega a copia via git apply"
  d=$(new_case agy-staged)
  rc=$(run_ralph "$d" agy-staged --engine agy --test-cmd "$d/test.sh" --max-cycles 1)
  assert_eq 0 "$rc" "exit 0"
  assert_eq 3 "$(commits "$d")" "1 commit por fase (verificador viu o diff rastreado)"
  assert_not_contains "$d/out.log" "falha ao montar a copia" "copia montada sem erro"
fi

if case_enabled agy-status-error; then
  header "39. engine agy: status != SUCCESS reprova no gate 0"
  d=$(new_case agy-status-error)
  rc=$(run_ralph "$d" agy-status-error --engine agy --test-cmd "$d/test.sh" --max-cycles 1)
  assert_eq 1 "$rc" "exit 1"
  assert_eq 1 "$(commits "$d")" "nenhum commit"
  assert_contains "$d/out.log" "status SUCCESS" "gate 0 citou o status do agy"
fi

# ---------------------------------------------------------------------------
# 55. Engine opencode: prompt depois do "--", verificador na mesma worktree
#     descartavel do agy
# 56. Engine opencode: o gate 0 e o exit code
# ---------------------------------------------------------------------------
if case_enabled opencode-ok; then
  header "55. engine opencode: verificador isolado, escrita do verificador descartada"
  d=$(new_case opencode-ok)
  rc=$(run_ralph "$d" agy-verify-writes --engine opencode --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "exit 0"
  assert_eq 3 "$(commits "$d")" "1 commit por fase (2 fases)"
  assert_eq 2 "$(cat "$d/state/verify_calls")" "gate 3 rodou em toda fase"
  [ ! -e "$d/repo/src/verifier-leak.txt" ] && ok "escrita do verificador nao vazou para o repo" \
    || bad "escrita do verificador nao vazou para o repo"
  [ "$(cat "$d/state/worktree_verify_cwd")" != "$(cd "$d/repo" && pwd -P)" ] && ok "verificador rodou fora do repo real" \
    || bad "verificador rodou fora do repo real"
  assert_eq 1 "$(git -C "$d/repo" worktree list | grep -c .)" "worktree de verificacao removida"
fi

if case_enabled opencode-error; then
  header "56. engine opencode: exit != 0 reprova no gate 0"
  d=$(new_case opencode-error)
  rc=$(run_ralph "$d" opencode-error --engine opencode --test-cmd "$d/test.sh" --max-cycles 1)
  assert_eq 1 "$rc" "exit 1"
  assert_eq 1 "$(commits "$d")" "nenhum commit"
  assert_contains "$d/out.log" "saiu com codigo 1" "gate 0 citou o exit code"
fi

# ---------------------------------------------------------------------------
# 41. Eixos SCOPE/STANDARDS do gate 3 viram aviso, nunca reprovam
# ---------------------------------------------------------------------------
if case_enabled verify-axes; then
  header "41. gate 3: SCOPE/STANDARDS so avisam"
  d=$(new_case verify-axes)
  rc=$(run_ralph "$d" verify-axes-warn --engine claude --test-cmd "$d/test.sh" --max-cycles 1)
  assert_eq 0 "$rc" "exit 0 (aviso nao reprova)"
  assert_eq 3 "$(commits "$d")" "1 commit por fase"
  assert_contains "$d/out.log" "Gate 3 (aviso) — SCOPE: WARN" "aviso de escopo exibido"
  assert_not_contains "$d/out.log" "Gate 3 (aviso) — STANDARDS" "ultimo eco vence: STANDARDS revisado para OK"
  assert_contains "$d/repo/.phases/prompts/phase-01.verify-1.txt" "src/impl-1.txt" "prompt lista os arquivos alterados"
fi

# ---------------------------------------------------------------------------
# 42. ralph-watch indexa fase e task por inteiro (Bash 3.2 nao tem -A): numero
#     com zero a esquerda nao vira octal e linha com numero invalido e ignorada.
# ---------------------------------------------------------------------------
if case_enabled watch-int-keys; then
  header "42. ralph-watch aceita fase 08 e ignora numero invalido"
  d="$TMP/watch-int-keys"
  mkdir -p "$d/repo/.phases/state"
  {
    printf 'META\tstatus\trunning\n'
    printf 'META\tphase_cur\t08\n'
    printf 'META\tbad-key\tx\n'
    printf 'PHASE\tabc\tdone\t1\t\tFase lixo\n'
    printf 'PHASE\t08\trunning\t1\tpass run pending pending\tFase oito\n'
    printf 'TASK\t08\t01\trunning\tTask um\n'
    printf 'TASK\t08\tx\tdone\tTask lixo\n'
  } > "$d/repo/.phases/state/run.tsv"
  printf 'PHASE\t08\nLIVE\t1\tdone\n' > "$d/repo/.phases/state/live.tsv"

  RALPH_WATCH_COLS=110 "$ROOT/scripts/ralph-watch.sh" --once --no-color "$d/repo" > "$d/panel.txt" 2> "$d/err.txt"
  assert_eq 0 "$?" "painel desenhou"
  assert_eq "" "$(cat "$d/err.txt")" "nada no stderr"
  assert_contains "$d/panel.txt" "Fase:      8 · Fase oito" "phase_cur 08 acha a fase 8"
  assert_contains "$d/panel.txt" "Task um" "task 01 vira task 1"
  assert_contains "$d/panel.txt" "Tasks  1/1" "live.tsv marcou a task 1 como concluida"
  assert_not_contains "$d/panel.txt" "lixo" "linhas com numero invalido ignoradas"
fi

# ---------------------------------------------------------------------------
# 43. /retro le o que o ralph deixa em .phases/: roda o bloco do passo 2 de
#     commands/retro.md num run real. Quebra se nomes ou cabecalhos mudarem.
# ---------------------------------------------------------------------------
if case_enabled retro-sources; then
  header "43. /retro acha a causa e o ultimo veredito em .phases/"
  retro_block=$(awk '/^### 2 /{s=1} s && p && /^```$/{exit} s && p{print} s && /^```bash$/{p=1}' "$ROOT/commands/retro.md")

  d=$(new_case retro-sources)
  run_ralph "$d" verify-incomplete-once --engine claude --test-cmd "$d/test.sh" --max-cycles 2 > /dev/null
  (cd "$d/repo" && bash -c "$retro_block") > "$d/retro.txt" 2>&1
  assert_contains "$d/retro.txt" "phase-01.md|1|" "manifest mapeia fase para slug"
  assert_contains "$d/retro.txt" "== .phases/prompts/phase-01.cycle-2.txt" "acha o prompt de correcao"
  assert_contains "$d/retro.txt" ".phases/logs/phase-01.verify-1.log: TASK 1: INCOMPLETE" "acha a task incompleta no log do gate 3"
  assert_contains "$d/retro.txt" ".phases/logs/phase-01.cycle-1.log  2s  api 1s  \$0.25  claude-sonnet-mock \$0.20  claude-opus-mock \$0.05" "custo por sessao e por modelo"
  assert_contains "$d/retro.txt" "total  6s  api 3s  \$0.75" "total das 3 sessoes"
  assert_not_contains "$d/retro.txt" "claude-isca-mock" "nao soma model_usage_since_last_result"

  d=$(new_case retro-axes)
  run_ralph "$d" verify-axes-warn --engine claude --test-cmd "$d/test.sh" --max-cycles 1 > /dev/null
  (cd "$d/repo" && bash -c "$retro_block") > "$d/retro.txt" 2>&1
  assert_contains "$d/retro.txt" "phase-01.verify-1.log: SCOPE: WARN" "acha o aviso de escopo"
  assert_not_contains "$d/retro.txt" "STANDARDS" "ultimo eco vence: STANDARDS revisado para OK"

  d=$(new_case retro-blocked)
  run_ralph "$d" verify-blocked --engine claude --test-cmd "$d/test.sh" --max-cycles 2 > /dev/null
  (cd "$d/repo" && bash -c "$retro_block") > "$d/retro.txt" 2>&1
  assert_contains "$d/retro.txt" "phase-01.verify-1.log: TASK 1: BLOCKED" "acha a task bloqueada"
fi

# ---------------------------------------------------------------------------
# Rota por fase (so engine claude): modelo e esforco por flag, dica no plano,
# escalada no ciclo de correcao, decisao --route auto pela engine ou por API.
# ---------------------------------------------------------------------------

# add_route_hint <repo> <fase> <valor> — `**Route:** <valor>` no preambulo da fase.
add_route_hint() {
  local f="$1/.spec/init/project-phases.md"
  awk -v ph="## Phase $2:" -v v="$3" '{ print } index($0, ph) == 1 { print ""; print "**Route:** " v }' "$f" > "$f.tmp" \
    && mv "$f.tmp" "$f"
  git -C "$1" add -A && git -C "$1" commit -q -m "chore: route hint"
}

# route_line <dir> <fase> -> "modelo esforco origem" do registro ROUTE do run.tsv
route_line() { awk -F'\t' -v n="$2" '$1 == "ROUTE" && $2 == n { print $3, $4, $5 }' "$1/repo/.phases/state/run.tsv"; }

# ---------------------------------------------------------------------------
# 44. --model/--effort chegam a implementacao; o verificador fica no dele;
#     flag vence env.
# ---------------------------------------------------------------------------
if case_enabled route-flags; then
  header "44. --model/--effort na implementacao, nao no verificador"
  d=$(new_case route-flags)
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --model opus --effort high)
  assert_eq 0 "$rc" "exit 0"
  assert_eq "opus/high" "$(sed -n 1p "$d/state/impl_routes")" "fase 1 roda com opus/high"
  assert_eq "opus/high" "$(sed -n 2p "$d/state/impl_routes")" "fase 2 roda com opus/high"
  assert_eq "sonnet" "$(cat "$d/state/verify_model" 2>/dev/null)" "verificador continua no sonnet"
  assert_eq "opus high flag" "$(route_line "$d" 1)" "ROUTE no run.tsv com origem flag"
  assert_contains "$d/out.log" "Modelo: opus, esforco: high (flag)" "log informa a rota"

  d=$(new_case route-flags-env)
  rc=$(CASE_MODEL=haiku CASE_EFFORT=low run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --model sonnet)
  assert_eq 0 "$rc" "exit 0 (env)"
  assert_eq "sonnet/low" "$(sed -n 1p "$d/state/impl_routes")" "flag vence RALPH_MODEL; RALPH_EFFORT vale sem flag"

  # so o modelo: o esforco vazio vira "-" no run.tsv (tab seguido colapsaria)
  d=$(new_case route-flags-model)
  run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --model opus > /dev/null
  assert_eq "opus/-" "$(sed -n 1p "$d/state/impl_routes")" "so --model: sem --effort"
  assert_eq "opus - flag" "$(route_line "$d" 1)" "esforco vazio vira '-' no ROUTE"
  RALPH_WATCH_COLS=120 "$ROOT/scripts/ralph-watch.sh" --once --no-color "$d/repo" > "$d/panel.txt" 2>&1
  assert_contains "$d/panel.txt" "opus/–" "painel mostra o esforco default como –"

  d=$(new_case route-flags-none)
  run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" > /dev/null
  assert_eq "-/-" "$(sed -n 1p "$d/state/impl_routes")" "sem rota: nada de --model/--effort"
  assert_not_contains "$d/repo/.phases/state/run.tsv" "ROUTE" "sem rota: nenhum registro ROUTE"
fi

# ---------------------------------------------------------------------------
# 45. Rota e so do claude; valores invalidos param no preflight.
# ---------------------------------------------------------------------------
if case_enabled route-preflight; then
  header "45. rota so no claude; valores invalidos param no preflight"
  d=$(new_case route-codex)
  rc=$(run_ralph "$d" ok --engine codex --test-cmd "$d/test.sh" --model gpt-x)
  assert_eq 1 "$rc" "codex com --model -> exit 1"
  assert_contains "$d/out.log" "so do engine claude" "mensagem clara"
  assert_eq "" "$(cat "$d/state/impl_calls" 2>/dev/null)" "nenhuma sessao iniciada"

  d=$(new_case route-agy-env)
  rc=$(CASE_ROUTE=auto run_ralph "$d" ok --engine agy --test-cmd "$d/test.sh")
  assert_eq 1 "$rc" "agy com RALPH_ROUTE=auto -> exit 1"

  d=$(new_case route-bad-effort)
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --effort turbo)
  assert_eq 1 "$rc" "--effort turbo -> exit 1"
  assert_contains "$d/out.log" "Valor invalido para --effort" "aponta o esforco invalido"

  d=$(new_case route-bad-mode)
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route sempre)
  assert_eq 1 "$rc" "--route sempre -> exit 1"

  d=$(new_case route-api-nokey)
  rc=$(CASE_ROUTE_API=openai run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto)
  assert_eq 1 "$rc" "API sem RALPH_ROUTE_KEY -> exit 1"
  assert_contains "$d/out.log" "RALPH_ROUTE_KEY" "pede a chave"

  d=$(new_case route-api-badkey)
  rc=$(CASE_ROUTE_API=openai CASE_ROUTE_KEY='abc"def' run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto)
  assert_eq 1 "$rc" "chave com aspas -> exit 1"
  assert_contains "$d/out.log" "caractere invalido" "aponta a chave invalida"

  d=$(new_case route-api-http)
  rc=$(CASE_ROUTE_API=openai CASE_ROUTE_KEY=test-key-123 CASE_ROUTE_URL=http://example.com \
    run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto)
  assert_eq 1 "$rc" "URL sem https -> exit 1"

  d=$(new_case route-api-off)
  rc=$(CASE_ROUTE_API=openai CASE_ROUTE_KEY=test-key-123 run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "RALPH_ROUTE_API com --route off -> segue"
  assert_contains "$d/out.log" "RALPH_ROUTE_API ignorado" "avisa que a API ficou de fora"
  assert_eq "" "$(cat "$d/state/curl_calls" 2>/dev/null)" "nenhuma chamada a API"
fi

# ---------------------------------------------------------------------------
# 46. Dica **Route:** do plano; o ciclo de correcao sobe um degrau; flag fica.
# ---------------------------------------------------------------------------
if case_enabled route-plan; then
  header "46. dica do plano e escalada no ciclo de correcao"
  d=$(new_case route-plan)
  add_route_hint "$d/repo" 1 "sonnet/medium"
  rc=$(run_ralph "$d" test-red-once --engine claude --test-cmd "$d/test.sh" --max-cycles 2)
  assert_eq 0 "$rc" "exit 0"
  assert_eq "sonnet/medium" "$(sed -n 1p "$d/state/impl_routes")" "ciclo 1 usa a dica do plano"
  assert_eq "opus/high" "$(sed -n 2p "$d/state/impl_routes")" "ciclo 2 sobe um degrau"
  assert_eq "-/-" "$(sed -n 3p "$d/state/impl_routes")" "fase sem dica segue no default"
  assert_eq "opus high ciclo" "$(route_line "$d" 1)" "ROUTE marca a escalada"
  assert_eq "sonnet" "$(cat "$d/state/verify_model" 2>/dev/null)" "verificador nao escala"

  RALPH_WATCH_COLS=120 "$ROOT/scripts/ralph-watch.sh" --once --no-color "$d/repo" > "$d/panel.txt" 2>&1
  assert_contains "$d/panel.txt" "Modelo" "painel ganha a coluna Modelo"
  assert_contains "$d/panel.txt" "opus/high ↑" "painel mostra a escalada"
  RALPH_WATCH_COLS=80 "$ROOT/scripts/ralph-watch.sh" --once --no-color "$d/repo" > "$d/narrow.txt" 2>&1
  assert_not_contains "$d/narrow.txt" "Modelo" "terminal estreito esconde a coluna em vez de estourar"
  assert_eq "$(grep -F 'Foundation' "$d/panel.txt" | grep -o '│' | wc -l | tr -d ' ')" \
    "$(grep -F 'cria o arquivo A' "$d/panel.txt" | grep -o '│' | wc -l | tr -d ' ')" \
    "linha de task tem as mesmas colunas da fase"
  assert_eq "$(grep -F 'Fase / Task' "$d/panel.txt" | grep -o '│' | wc -l | tr -d ' ')" \
    "$(grep -F 'Foundation' "$d/panel.txt" | grep -o '│' | wc -l | tr -d ' ')" \
    "cabecalho tem as mesmas colunas da linha"

  d=$(new_case route-plan-pinned)
  add_route_hint "$d/repo" 1 "sonnet/medium"
  run_ralph "$d" test-red-once --engine claude --test-cmd "$d/test.sh" --max-cycles 2 --effort low > /dev/null
  assert_eq "sonnet/low" "$(sed -n 1p "$d/state/impl_routes")" "flag de esforco vence a dica"
  assert_eq "opus/low" "$(sed -n 2p "$d/state/impl_routes")" "ciclo 2 sobe o modelo, nao o esforco da flag"

  d=$(new_case route-plan-bad)
  add_route_hint "$d/repo" 1 "gpt/turbo"
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "dica invalida nao para o run"
  assert_contains "$d/out.log" "modelo 'gpt' do **Route:** ignorado" "avisa a dica invalida"
  assert_eq "-/-" "$(sed -n 1p "$d/state/impl_routes")" "dica invalida e ignorada"

  d=$(new_case route-plan-codex)
  add_route_hint "$d/repo" 1 "opus/high"
  rc=$(run_ralph "$d" ok --engine codex --test-cmd "$d/test.sh")
  assert_eq 0 "$rc" "codex com dica no plano segue"
  assert_contains "$d/out.log" "Dicas **Route:** do plano ignoradas" "avisa que a dica e so do claude"
fi

# ---------------------------------------------------------------------------
# 47. --route auto sem API: a engine decide todas as fases numa chamada so.
# ---------------------------------------------------------------------------
if case_enabled route-auto; then
  header "47. --route auto: decisao em lote pela engine"
  d=$(new_case route-auto)
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto)
  assert_eq 0 "$rc" "exit 0"
  assert_eq 1 "$(cat "$d/state/route_calls" 2>/dev/null)" "uma chamada de decisao para todas as fases"
  assert_eq "haiku|low" "$(cat "$d/state/route_model" 2>/dev/null)" "decisor barato: haiku, esforco low"
  assert_contains "$d/state/route_prompt" "### p2 — Feature" "prompt chega pelo stdin com as fases"
  assert_eq "opus/high" "$(sed -n 1p "$d/state/impl_routes")" "fase 1 com a escolha da engine"
  assert_eq "haiku/low" "$(sed -n 2p "$d/state/impl_routes")" "fase 2 com a escolha da engine"
  assert_eq "haiku low engine" "$(route_line "$d" 2)" "ROUTE com origem engine"

  # Mesmo documento com a fase 2 pendente: o re-run LE a decisao gravada em vez
  # de pagar outra. A fase 2 tem que ficar pendente, senao o re-run pula tudo
  # e o teste passaria sem o routing.tsv ser lido.
  d=$(new_case route-auto-resume)
  printf '%s\n' '#!/usr/bin/env bash' '[ -t 0 ] || cat > /dev/null' \
    'if [ -f src/impl-2.txt ]; then echo "fase 2 vermelha"; exit 1; fi' 'echo "all green"' > "$d/test-p2-red.sh"
  chmod +x "$d/test-p2-red.sh"
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test-p2-red.sh" --route auto --max-cycles 1)
  assert_eq 1 "$rc" "run 1 para na fase 2"
  # descarta o trabalho parcial da fase 2; .phases/ fica (esta no info/exclude)
  git -C "$d/repo" clean -fdq
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto)
  assert_eq 0 "$rc" "run 2 termina"
  assert_eq 1 "$(cat "$d/state/route_calls" 2>/dev/null)" "run 2 nao decide de novo"
  assert_eq "haiku/low" "$(tail -n 1 "$d/state/impl_routes")" "fase 2 retoma com a rota gravada"

  d=$(new_case route-auto-hint)
  add_route_hint "$d/repo" 1 "sonnet/medium"
  run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto > /dev/null
  assert_not_contains "$d/state/route_prompt" "### p1" "fase com dica nao vai ao decisor"
  assert_eq "sonnet/medium" "$(sed -n 1p "$d/state/impl_routes")" "dica do plano vence o --route auto"

  # dica parcial: vai ao decisor, que preenche so o que falta (campo a campo)
  d=$(new_case route-auto-partial)
  add_route_hint "$d/repo" 1 "sonnet"
  run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto > /dev/null
  assert_contains "$d/state/route_prompt" "### p1" "fase com dica parcial vai ao decisor"
  assert_eq "sonnet/high" "$(sed -n 1p "$d/state/impl_routes")" "modelo da dica, esforco da decisao"

  d=$(new_case route-auto-bad)
  rc=$(CASE_MOCK_ROUTE=bad run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto)
  assert_eq 0 "$rc" "decisao sem structured_output nao para o run"
  assert_contains "$d/out.log" "sem decisao valida" "avisa a falha"
  assert_eq "-/-" "$(sed -n 1p "$d/state/impl_routes")" "fase cai no default"
fi

# ---------------------------------------------------------------------------
# 48. --route auto com RALPH_ROUTE_API: a API decide; falha cai na engine.
# ---------------------------------------------------------------------------
if case_enabled route-api; then
  header "48. --route auto com API de decisao (OpenAI/Jev)"
  d=$(new_case route-api)
  rc=$(CASE_ROUTE_API=openai CASE_ROUTE_KEY=test-key-123 run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto)
  assert_eq 0 "$rc" "exit 0"
  assert_eq 2 "$(cat "$d/state/curl_calls" 2>/dev/null)" "uma chamada por fase"
  assert_eq "" "$(cat "$d/state/route_calls" 2>/dev/null)" "engine nao decide quando a API responde"
  assert_eq "sonnet/high" "$(sed -n 1p "$d/state/impl_routes")" "fase usa a escolha da API"
  assert_eq "sonnet high openai" "$(route_line "$d" 1)" "ROUTE com origem openai"
  assert_eq "ok" "$(cat "$d/state/curl_auth" 2>/dev/null)" "chave vai no header pelo stdin"
  assert_eq "https://api.openai.com/v1/decisions" "$(cat "$d/state/curl_url")" "URL padrao da OpenAI"
  assert_contains "$d/state/curl_body_1" '"questions":[{"type":"choice","name":"route"' "corpo no formato da Decisions API"
  assert_contains "$d/state/curl_body_1" "cria o arquivo A" "manda o titulo das tasks"
  assert_not_contains "$d/state/curl_body_1" "o arquivo existe" "nunca o corpo das tasks"
  if grep -rqF "test-key-123" "$d/repo/.phases" 2>/dev/null; then bad "chave vazou para .phases/"; else ok "chave nao aparece em .phases/"; fi
  assert_eq "unset" "$(cat "$d/state/impl_env_key" 2>/dev/null)" "chave nao chega ao ambiente da sessao"

  d=$(new_case route-api-lowconf)
  CASE_ROUTE_API=openai CASE_ROUTE_KEY=test-key-123 CASE_MOCK_API=lowconf \
    run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto > /dev/null
  assert_contains "$d/out.log" "confianca 0.31 (< 0.5)" "confianca baixa e recusada"
  assert_eq 1 "$(cat "$d/state/route_calls" 2>/dev/null)" "engine decide as fases que sobraram"
  assert_eq "opus high engine*" "$(route_line "$d" 1)" "origem engine* quando a API falhou"

  d=$(new_case route-api-401)
  CASE_ROUTE_API=openai CASE_ROUTE_KEY=test-key-123 CASE_MOCK_API=401 \
    run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto > /dev/null
  assert_eq 1 "$(cat "$d/state/curl_calls" 2>/dev/null)" "401 desliga a API no resto do run"
  assert_contains "$d/out.log" "recusou o pedido (HTTP 401" "avisa a chave recusada"
  assert_eq "haiku/low" "$(sed -n 2p "$d/state/impl_routes")" "engine decide no lugar"

  # 402 = sem credito na OpenRouter: tambem desliga a API em vez de tentar fase a fase
  d=$(new_case route-api-402)
  CASE_ROUTE_API=jev CASE_ROUTE_KEY=test-key-123 CASE_MOCK_API=402 \
    CASE_ROUTE_URL=https://openrouter.ai/api/v1/systemone \
    run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto > /dev/null
  assert_eq 1 "$(cat "$d/state/curl_calls" 2>/dev/null)" "402 desliga a API no resto do run"
  assert_eq "https://openrouter.ai/api/v1/systemone" "$(cat "$d/state/curl_url")" "RALPH_ROUTE_URL troca o endpoint"
  assert_contains "$d/out.log" "HTTP 402" "avisa a falta de credito"

  d=$(new_case route-api-refusal)
  rc=$(CASE_ROUTE_API=openai CASE_ROUTE_KEY=test-key-123 CASE_MOCK_API=refusal \
    run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto)
  assert_eq 0 "$rc" "refusal nao para o run"
  assert_contains "$d/out.log" "nao deu uma opcao valida" "refusal cai na engine"

  d=$(new_case route-api-timeout)
  CASE_ROUTE_API=openai CASE_ROUTE_KEY=test-key-123 CASE_MOCK_API=timeout \
    run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto > /dev/null
  assert_contains "$d/out.log" "nao respondeu (HTTP 000)" "timeout cai na engine"

  d=$(new_case route-api-jev)
  CASE_ROUTE_API=jev CASE_ROUTE_KEY=test-key-123 CASE_MOCK_API=jev \
    run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto > /dev/null
  assert_eq "https://api.typesafe.ai/v1/systemone" "$(cat "$d/state/curl_url")" "URL padrao do Jev"
  assert_contains "$d/state/curl_body_1" '"criteria":{"haiku-low"' "corpo no formato do Jev"
  assert_eq "opus/high" "$(sed -n 1p "$d/state/impl_routes")" "fase usa a escolha do Jev"
fi

# ---------------------------------------------------------------------------
# 49. json_escape: aspas, barra invertida e quebra de linha viram JSON valido.
# ---------------------------------------------------------------------------
if case_enabled route-json-escape; then
  header "49. json_escape e ladder_up no Bash do sistema"
  # O texto vai por variavel: source repassa os argumentos ao parser do ralph.
  out=$(RALPH_LIB_ONLY=1 ESC_IN='a "b" c\d'$'\n''e' bash -c 'source "$1" 2>/dev/null; json_escape "$ESC_IN"' _ "$RALPH")
  assert_eq 'a \"b\" c\\d e' "$out" "escapa aspas e barra, achata a quebra de linha"
  out=$(RALPH_LIB_ONLY=1 bash -c 'source "$1" 2>/dev/null
    printf "%s %s %s %s" "$(ladder_up haiku "$MODELS" 1)" "$(ladder_up sonnet "$MODELS" 5)" \
      "$(ladder_up claude-opus-5-5 "$MODELS" 1)" "$(ladder_up high "$EFFORTS" 2)"' _ "$RALPH")
  assert_eq "sonnet opus claude-opus-5-5 max" "$out" "escada sobe, para no topo, id completo nao muda"
fi

# ---------------------------------------------------------------------------
# 50. Task que o verificador deu DONE e a correcao seguinte quebrou: o prompt
#     do proximo ciclo diz que foi regressao. A fonte e o verify log anterior.
# ---------------------------------------------------------------------------
if case_enabled verify-regression; then
  header "50. task DONE que volta a INCOMPLETE vira aviso de regressao"
  d=$(new_case verify-regression)
  rc=$(run_ralph "$d" verify-flip --engine claude --test-cmd "$d/test.sh" --max-cycles 3)
  p="$d/repo/.phases/prompts/phase-01"
  assert_eq 0 "$rc" "exit 0"
  assert_eq 3 "$(commits "$d")" "1 commit por fase"
  assert_contains "$p.cycle-2.txt" "TASK 2: INCOMPLETE" "ciclo 2 carrega a task que faltava"
  assert_not_contains "$p.cycle-2.txt" "Regressao" "ciclo 2 sem aviso: nada que estava DONE caiu"
  assert_contains "$p.cycle-3.txt" "Regressao: a task 1 estava DONE no ciclo 1" "ciclo 3 avisa que a correcao quebrou a task 1"
  assert_not_contains "$p.cycle-3.txt" "a task 2 estava DONE" "so a task regredida entra no aviso"
fi

# ---------------------------------------------------------------------------
# 51. Engine claude isolado do ~/.claude do usuario em toda chamada (rota,
#     implementacao, verificador); .mcp.json do projeto entra; RALPH_ISOLATE=0
#     desliga.
# ---------------------------------------------------------------------------
if case_enabled claude-isolate; then
  header "51. sessoes claude isoladas da config do usuario"
  d=$(new_case claude-isolate)
  rc=$(run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto)
  f="$d/state/claude_iso"
  assert_eq 0 "$rc" "exit 0"
  assert_eq 1 "$(grep -c '^route ' "$f")" "rota chamada uma vez"
  assert_eq 2 "$(grep -c '^impl ' "$f")" "implementacao chamada por fase"
  assert_eq 2 "$(grep -c '^verify ' "$f")" "verificador chamado por fase"
  assert_eq 0 "$(grep -vc ' ss=project,local strict settings $' "$f")" "toda chamada com --setting-sources project,local --strict-mcp-config e o sail-guard"
  assert_eq '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"\"'"$ROOT"'/scripts/sail-guard.sh\""}]}]}}' \
    "$(cat "$d/state/claude_settings")" "--settings registra o sail-guard ao lado do ralph.sh"

  d=$(new_case claude-isolate-mcp)
  echo '{"mcpServers":{}}' > "$d/repo/.mcp.json"
  git -C "$d/repo" add -A && git -C "$d/repo" commit -q -m "chore: mcp"
  run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto > /dev/null
  f="$d/state/claude_iso"
  assert_eq 0 "$(grep -vc ' ss=project,local strict mcp=.mcp.json settings $' "$f")" "com .mcp.json: toda chamada passa --mcp-config .mcp.json"

  d=$(new_case claude-isolate-off)
  CASE_ISOLATE=0 run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto > /dev/null
  f="$d/state/claude_iso"
  assert_eq 5 "$(grep -c ' none$' "$f")" "RALPH_ISOLATE=0: nenhuma flag de isolamento"

  # RALPH_CODE_MODE=1: env no mesmo --settings do hook, so na implementacao.
  d=$(new_case claude-code-mode)
  CASE_CODE_MODE=1 run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto > /dev/null
  hook='"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"\"'"$ROOT"'/scripts/sail-guard.sh\""}]}]}'
  assert_eq "{$hook,\"env\":{\"CLAUDE_CODE_EXPERIMENTAL_CODE_MODE\":\"1\"}}" \
    "$(cat "$d/state/claude_settings_impl")" "RALPH_CODE_MODE=1: implementacao leva hook e env num so --settings"
  assert_eq "{$hook}" "$(cat "$d/state/claude_settings_verify")" "RALPH_CODE_MODE=1: verificador sem Code Mode"

  d=$(new_case claude-code-mode-noiso)
  CASE_CODE_MODE=1 CASE_ISOLATE=0 run_ralph "$d" ok --engine claude --test-cmd "$d/test.sh" --route auto > /dev/null
  assert_eq '{"env":{"CLAUDE_CODE_EXPERIMENTAL_CODE_MODE":"1"}}' \
    "$(cat "$d/state/claude_settings_impl")" "RALPH_CODE_MODE=1 com RALPH_ISOLATE=0: so o env"
fi

# ---------------------------------------------------------------------------
# 52. Verificador BLOCKED (criterio contradiz o requisito) -> fase bloqueada sem
#     ciclo de correcao; run.tsv e painel mostram blocked.
# ---------------------------------------------------------------------------
if case_enabled verify-blocked; then
  header "52. gate 3 BLOCKED encerra a fase sem ciclo de correcao"
  d=$(new_case verify-blocked)
  rc=$(run_ralph "$d" verify-blocked --engine claude --test-cmd "$d/test.sh" --max-cycles 3)
  assert_eq 1 "$rc" "exit 1"
  assert_eq 1 "$(cat "$d/state/impl_calls")" "uma sessao de implementacao"
  assert_eq 1 "$(cat "$d/state/verify_calls")" "um verificador"
  test ! -f "$d/repo/.phases/prompts/phase-01.cycle-2.txt" && ok "nenhum ciclo de correcao" || bad "nenhum ciclo de correcao"
  assert_eq 1 "$(commits "$d")" "nenhum commit"
  assert_contains "$d/out.log" "BLOQUEADA no ciclo 1" "fase reportada como bloqueada"
  assert_contains "$d/repo/.phases/state/run.tsv" "$(printf 'PHASE\t1\tblocked\t')" "run.tsv: fase blocked"
  assert_contains "$d/repo/.phases/state/run.tsv" "$(printf 'TASK\t1\t1\tblocked\t')" "run.tsv: task 1 blocked"
  RALPH_WATCH_COLS=110 "$ROOT/scripts/ralph-watch.sh" --once --no-color "$d/repo" > "$d/panel.txt" 2>&1
  assert_contains "$d/panel.txt" "⊗ Bloqueada" "painel mostra a fase bloqueada"
fi

# ---------------------------------------------------------------------------
# 53. SCOPE: WARN reprova do ciclo 2 em diante (no ciclo 1 segue aviso, caso 41);
#     o prompt de correcao limita os arquivos aos das tasks.
# ---------------------------------------------------------------------------
if case_enabled verify-scope-late; then
  header "53. gate 3: SCOPE WARN reprova do ciclo 2 em diante"
  d=$(new_case verify-scope-late)
  rc=$(run_ralph "$d" verify-scope-late --engine claude --test-cmd "$d/test.sh" --max-cycles 3)
  assert_eq 0 "$rc" "exit 0 (o ciclo 3 volta ao escopo)"
  assert_eq 3 "$(commits "$d")" "1 commit por fase"
  assert_contains "$d/repo/.phases/prompts/phase-01.cycle-3.txt" "SCOPE: WARN — src/outro.txt" "ciclo 2 reprovado por escopo: a causa vai ao ciclo 3"
  assert_not_contains "$d/out.log" "Gate 3 (aviso) — SCOPE" "no ciclo 2 SCOPE nao e so aviso"
  assert_contains "$d/repo/.phases/prompts/phase-01.cycle-2.txt" "Altere so os arquivos que as tasks da fase pedem" "prompt de correcao limita os arquivos"
fi

# ---------------------------------------------------------------------------
# 54. TERM no meio da sessao (o TaskStop do Claude Code manda TERM e SIGKILL
#     ~1 s depois): o trap roda na hora, o run.tsv fecha como failed e a
#     sessao recebe TERM. Com o engine em primeiro plano o trap esperava ela.
# ---------------------------------------------------------------------------
if case_enabled stop-mid-session; then
  header "54. TERM no meio da sessao fecha o run.tsv na hora e para o engine"
  d=$(new_case stop-mid-session)
  (
    cd "$d/repo" || exit 1
    exec env -u RALPH_TEST_CMD -u RALPH_MAX_CYCLES \
      PATH="$d/bin:$PATH" MOCK_STATE="$d/state" MOCK_SCENARIO=slow-term \
      MOCK_TEST_CMD="$d/test.sh" RALPH_VERIFY=off \
      bash "$RALPH" --engine claude --test-cmd "$d/test.sh" > "$d/out.log" 2>&1
  ) &
  ralph_pid=$!
  for _ in $(seq 1 100); do [ -f "$d/state/slow_midpoint" ] && break; sleep 0.2; done
  kill -TERM "$ralph_pid" 2>/dev/null
  # ate 3 s (o ralph antigo so fecha quando a sessao de 6 s acaba)
  for _ in $(seq 1 15); do
    cp "$d/repo/.phases/state/run.tsv" "$d/snap.tsv" 2>/dev/null || : > "$d/snap.tsv"
    grep -q "$(printf 'META\tstatus\tfailed')" "$d/snap.tsv" && break
    sleep 0.2
  done
  wait "$ralph_pid" 2>/dev/null
  # o mock so roda o trap quando o `sleep 1` dele acaba
  for _ in $(seq 1 15); do [ -f "$d/state/engine_term" ] && break; sleep 0.2; done
  assert_contains "$d/snap.tsv" "$(printf 'META\tstatus\tfailed')" "ate 3 s depois do TERM o run.tsv ja diz failed"
  if [ -f "$d/state/engine_term" ]; then ok "a sessao recebeu TERM (nao fica orfa editando o repo)"; else bad "a sessao recebeu TERM (nao fica orfa editando o repo)"; fi
fi

# ---------------------------------------------------------------------------
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
if [ "$FAIL" -eq 0 ]; then
  echo -e "${GREEN}TODOS VERDES: $PASS asserts${NC}"
else
  echo -e "${RED}FALHAS: $FAIL${NC} / verdes: $PASS"
fi
exit $((FAIL > 0 ? 1 : 0))
