#!/usr/bin/env bash
# tests/test_agent_session.sh — opencode 세션 사전생성 + `-- --session` 바인딩 / fail-fast 검증
# 실행: bash tests/test_agent_session.sh  (repo root에서)
# fake herdr/opencode 셤으로 세션 생성 실패 경로를 결정적으로 재현한다.
# 로케일 고정(en) — 로케일 커버리지는 tests/test_tui_i18n.sh 담당.
export HERDR_TEAM_LANG=en
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$REPO/bin/herdr-team"
PASS=0; FAIL=0

ok()   { PASS=$((PASS+1)); printf 'PASS: %s\n' "$*"; }
bad()  { FAIL=$((FAIL+1)); printf 'FAIL: %s\n' "$*"; }

assert_contains() { # $1=output $2=needle $3=label
  if printf '%s' "$1" | grep -F -- "$2" >/dev/null; then ok "$3"; else bad "$3 (missing: $2)"; fi
}
assert_not_contains() { # $1=output $2=needle $3=label
  if printf '%s' "$1" | grep -qF -- "$2"; then bad "$3 (unexpected: $2)"; else ok "$3"; fi
}
assert_exit() { # $1=actual $2=expected $3=label
  if [[ "$1" -eq "$2" ]]; then ok "$3"; else bad "$3 (exit=$1, want=$2)"; fi
}

if ! command -v jq >/dev/null 2>&1; then
  echo "SKIP: jq 없음 → opencode 세션 바인딩 테스트 생략"
  printf 'RESULT: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
  exit 0
fi

STUB="$(mktemp -d)"
trap 'rm -rf "$STUB"' EXIT

cat > "$STUB/herdr" <<'STUBEOF'
#!/usr/bin/env bash
case "${1:-}" in
  pane)
    case "${2:-}" in
      run|wait-output) printf '{"result":{"pane":{"pane_id":"wT:p1"}}}\n' ;;  # probe/페이싱: ready로 응답
      process-info) printf '{"result":{"process_info":{"shell_pid":42,"foreground_process_group_id":42}}}\n' ;;
      *) printf '{"result":{"pane":{"pane_id":"wT:p1"}}}\n' ;;
    esac ;;
  agent)
    case "${2:-}" in
      list) exit 1 ;;  # 에이전트 없음 → start 진행
      start) printf '%s\n' "$*" >> "${HERDR_START_LOG:?}"
             if [[ -n "${HERDR_FAIL_AGENT:-}" && "$*" != *"${HERDR_FAIL_AGENT}"* ]]; then exit 0; fi
             exit "${HERDR_START_RC:-0}" ;;
    esac ;;
esac
exit 0
STUBEOF
chmod +x "$STUB/herdr"

cat > "$STUB/opencode" <<'STUBEOF'
#!/usr/bin/env bash
printf 'ENV MSYS2_ARG_CONV_EXCL=%s MSYS_NO_PATHCONV=%s\n' "${MSYS2_ARG_CONV_EXCL-}" "${MSYS_NO_PATHCONV-}" >> "${OPENCODE_ENV_LOG:-/dev/null}"
printf '%s\n' "$*" >> "${OPENCODE_CALL_LOG:?}"
case "${OPENCODE_MODE:-ok}" in
  ok)      printf '{"data":{"id":"ses_fake"}}\n' ;;
  fail)    echo "opencode service unavailable" >&2; exit 1 ;;
  badjson) printf 'not-json\n' ;;
  helpv2)  # v2.1.4 재현: help 에 'opencode api' 리터럴 없음(서브커맨드는 'api' 단독 토큰)
    case "${1:-}" in
      --help) printf 'SUBCOMMANDS\n  api       Make a request to the running server\n' ;;
      *)      printf '{"data":{"id":"ses_fake"}}\n' ;;
    esac ;;
esac
STUBEOF
chmod +x "$STUB/opencode"

# run_case <mode> <logdir> [extra args...] → stdout+stderr는 $dir/out, 종료코드는 전역 RC
run_case() {
  local mode="$1" dir="$2"; shift 2
  CWD_CASE="$(mktemp -d)"
  if [[ -n "${ROLES_CONF:-}" ]]; then
    mkdir -p "$CWD_CASE/.herdr-team"
    printf '%s\n' "$ROLES_CONF" > "$CWD_CASE/.herdr-team/roles.conf"
  fi
  HERDR_START_LOG="$dir/herdr.log" OPENCODE_CALL_LOG="$dir/opencode.log" OPENCODE_MODE="$mode" \
    OPENCODE_ENV_LOG="$dir/env.log" \
    HERDR_START_RC="${HERDR_START_RC:-0}" \
    HERDR_FAIL_AGENT="${HERDR_FAIL_AGENT:-}" \
    HERDR_TEAM_AGENT_START_TIMEOUT_MS="${HERDR_TEAM_AGENT_START_TIMEOUT_MS:-}" \
    PATH="$STUB:$PATH" "$BIN" t --preset dev --cwd "$CWD_CASE" \
    --template-dir "$REPO/templates" --no-interactive "$@" >"$dir/out" 2>&1
  RC=$?
}

# PM(pm-agy-auto-agent-spec)은 역할 기동 이전에 시작되므로 실패-전파 단언은 역할 라인만 본다.
role_starts_log() { grep -v 'agent start t-pm ' "$1/herdr.log" 2>/dev/null || true; }

echo "== a) 정상: 세션 생성 후 -- --session ses_fake 로 시작 =="
D1="$(mktemp -d)"; run_case ok "$D1"
assert_exit "$RC" 0 "session_ok: exit 0"
assert_contains "$(cat "$D1/opencode.log" 2>/dev/null)" "api post /api/session" "session_ok: 세션 생성 호출"
assert_contains "$(cat "$D1/herdr.log" 2>/dev/null)" "-- --session ses_fake" "session_ok: -- --session 바인딩"
assert_not_contains "$(cat "$D1/herdr.log" 2>/dev/null)" "-- --agent" "session_ok: --agent 미사용"
rm -rf "$D1" "$CWD_CASE"

echo "== b) 세션 생성 실패(비정상 종료) → fail-fast =="
D2="$(mktemp -d)"; run_case fail "$D2"
if [[ "$RC" -ne 0 ]]; then ok "session_fail: exit != 0"; else bad "session_fail: exit != 0 (rc=0)"; fi
assert_contains "$(cat "$D2/out")" "session creation failed" "session_fail: 원인 메시지"
assert_contains "$(cat "$D2/out")" "panes already created" "session_fail: 생성된 pane 정리 안내"
assert_contains "$(cat "$D2/out")" "MSYS2_ARG_CONV_EXCL=/api" "session_fail: MSYS 변환 방어 힌트"
assert_not_contains "$(role_starts_log "$D2")" "agent start" "session_fail: agent start 미실행"
assert_not_contains "$(cat "$D2/herdr.log" 2>/dev/null)" "--agent" "session_fail: --agent 미사용"
assert_not_contains "$(cat "$D2/herdr.log" 2>/dev/null)" "--model" "session_fail: --model 미사용"
rm -rf "$D2" "$CWD_CASE"

echo "== c) 잘못된 JSON 응답 → sid 파싱 실패 fail-fast =="
D3="$(mktemp -d)"; run_case badjson "$D3"
if [[ "$RC" -ne 0 ]]; then ok "session_badjson: exit != 0"; else bad "session_badjson: exit != 0 (rc=0)"; fi
assert_contains "$(cat "$D3/out")" "session id parse failed" "session_badjson: 원인 메시지"
assert_not_contains "$(role_starts_log "$D3")" "agent start" "session_badjson: agent start 미실행"
assert_not_contains "$(cat "$D3/herdr.log" 2>/dev/null)" "--agent" "session_badjson: --agent 미사용"
assert_not_contains "$(cat "$D3/herdr.log" 2>/dev/null)" "--model" "session_badjson: --model 미사용"
rm -rf "$D3" "$CWD_CASE"

echo "== d) --no-start 면제: 세션 생성 호출 없음, exit 0 =="
D4="$(mktemp -d)"; run_case fail "$D4" --no-start
assert_exit "$RC" 0 "session_no_start: exit 0"
if [[ ! -f "$D4/opencode.log" ]]; then ok "session_no_start: opencode 미호출"; else bad "session_no_start: opencode 미호출"; fi
rm -rf "$D4" "$CWD_CASE"

echo "== e) --dry-run 면제: 실행 없이 계획만, exit 0 =="
D5="$(mktemp -d)"; run_case fail "$D5" --dry-run
assert_exit "$RC" 0 "session_dryrun: exit 0"
if [[ ! -f "$D5/opencode.log" ]]; then ok "session_dryrun: opencode 미호출"; else bad "session_dryrun: opencode 미호출"; fi
assert_contains "$(cat "$D5/out")" "SID_ORCHESTRATOR" "session_dryrun: SID 계획 출력"
assert_not_contains "$(cat "$D5/out")" "SID_PLANNER" "session_dryrun: planner(claude) 세션 계획 없음"
assert_contains "$(cat "$D5/out")" "-- --session" "session_dryrun: 세션 바인딩 계획"
rm -rf "$D5" "$CWD_CASE"

echo "== f) kind 게이팅: opencode 아닌 kind는 세션 생성 없음 =="
D6="$(mktemp -d)"; run_case fail "$D6" --kind codex
assert_exit "$RC" 0 "session_kind_gate: exit 0"
if [[ ! -f "$D6/opencode.log" ]]; then ok "session_kind_gate: opencode 미호출"; else bad "session_kind_gate: opencode 미호출"; fi
assert_not_contains "$(cat "$D6/out")" "api post /api/session" "session_kind_gate: 세션 계획 미출력"
rm -rf "$D6" "$CWD_CASE"

echo "== g) 실모드 planner: kind=claude 기동(opencode 세션 없음) =="
D7="$(mktemp -d)"; run_case ok "$D7"
assert_exit "$RC" 0 "planner_claude: exit 0"
LOG7H="$(cat "$D7/herdr.log" 2>/dev/null)"
assert_contains "$(printf '%s' "$LOG7H" | grep -F 't-planner')" "--kind claude" "planner_claude: --kind claude 기동"
assert_not_contains "$(cat "$D7/opencode.log" 2>/dev/null)" "t-planner" "planner_claude: opencode 세션 미생성"
rm -rf "$D7" "$CWD_CASE"

echo "== h) 실모드 비플래너 payload: model 키 생략 =="
D8="$(mktemp -d)"; run_case ok "$D8"
LOG8="$(cat "$D8/opencode.log" 2>/dev/null)"
for _r in worker reviewer orchestrator; do
  assert_not_contains "$(printf '%s' "$LOG8" | grep -F "t-$_r")" '"model"' "model_payload: t-$_r 무지정"
done
rm -rf "$D8" "$CWD_CASE"

echo "== i) dry-run 계획: planner 는 claude, 모델 없는 역할은 세션만 =="
D9="$(mktemp -d)"; run_case fail "$D9" --dry-run
OUT9="$(cat "$D9/out")"
assert_contains "$(printf '%s\n' "$OUT9" | grep -F 't-planner')" "--kind claude" "role_dryrun: planner --kind claude"
assert_not_contains "$OUT9" "SID_PLANNER" "role_dryrun: planner 세션 없음"
assert_not_contains "$(printf '%s' "$OUT9" | grep -F 'SID_WORKER')" "deepseek-v4-pro" "role_dryrun: worker 모델 미표시"
rm -rf "$D9" "$CWD_CASE"

echo "== j) api 지원 판별은 실행 rc 기반: help 포맷에 'opencode api' 리터럴 없어도 지원 =="
D10="$(mktemp -d)"; run_case helpv2 "$D10"
assert_exit "$RC" 0 "api_probe: exit 0"
LOG10="$(cat "$D10/opencode.log" 2>/dev/null)"
assert_contains "$LOG10" "api post /api/session" "api_probe: 세션 생성 호출"
assert_contains "$(cat "$D10/herdr.log" 2>/dev/null)" "-- --session ses_fake" "api_probe: -- --session 바인딩"
assert_not_contains "$(cat "$D10/herdr.log" 2>/dev/null)" "-- --agent" "api_probe: --agent 미사용"
PROBE_N="$(printf '%s\n' "$LOG10" | grep -c -- '--help')"
assert_exit "$PROBE_N" 1 "api_probe: --help 프루브 1회(캐시)"
rm -rf "$D10" "$CWD_CASE"

echo "== k) herdr agent start 실패 → --timeout 명시 + 명시 종료 =="
D11="$(mktemp -d)"; HERDR_START_RC=1 HERDR_FAIL_AGENT=t-orchestrator run_case ok "$D11"
if [[ "$RC" -ne 0 ]]; then ok "start_fail: exit != 0"; else bad "start_fail: exit != 0 (rc=0)"; fi
assert_contains "$(cat "$D11/out")" "agent start failed/timed out" "start_fail: 안내 메시지"
assert_contains "$(cat "$D11/herdr.log" 2>/dev/null)" "--timeout 15000 --pane" "start_fail: --timeout 은 --pane 앞"
rm -rf "$D11" "$CWD_CASE"

echo "== l) 시작 타임아웃 env 검증: 비숫자/소수는 기본값, 0/음수는 하한 클램프 =="
for _t in abc 1.5 0 -5; do
  case "$_t" in abc|1.5) _want=15000 ;; *) _want=1 ;; esac
  D12="$(mktemp -d)"
  HERDR_TEAM_AGENT_START_TIMEOUT_MS="$_t" run_case ok "$D12"
  assert_exit "$RC" 0 "timeout_env: $_t exit 0"
  assert_contains "$(cat "$D12/herdr.log" 2>/dev/null)" "--timeout $_want --pane" "timeout_env: $_t -> $_want"
  assert_not_contains "$(cat "$D12/out")" "syntax error" "timeout_env: $_t stderr 무오염"
  assert_not_contains "$(cat "$D12/out")" "unbound variable" "timeout_env: $_t unbound 없음"
  rm -rf "$D12" "$CWD_CASE"
done
VER_OUT="$(HERDR_TEAM_AGENT_START_TIMEOUT_MS=abc "$BIN" --version 2>&1)"; VER_RC=$?
assert_exit "$VER_RC" 0 "timeout_env: --version exit 0 (비숫자)"
assert_contains "$VER_OUT" "herdr-team v" "timeout_env: --version 정상 출력"

echo "== m) MSYS 슬래시 변환 방어: 세션 호출에만 MSYS2_ARG_CONV_EXCL=/api =="
D13="$(mktemp -d)"; run_case ok "$D13"
ENV_M="$(cat "$D13/env.log" 2>/dev/null)"
assert_contains "$ENV_M" "ENV MSYS2_ARG_CONV_EXCL=/api MSYS_NO_PATHCONV=" "msys_conv: 세션 호출에 방어 변수"
assert_not_contains "$ENV_M" "MSYS2_ARG_CONV_EXCL=/api/" "msys_conv: 값은 정확히 /api(과잉값 불허)"
assert_not_contains "$ENV_M" "MSYS_NO_PATHCONV=1" "msys_conv: MSYS_NO_PATHCONV 미사용"
rm -rf "$D13" "$CWD_CASE"

echo "== n) 스코핑 + Linux 비회귀 가드: 프루브 미노출 / argv 무손상 / 외부 누출 없음 =="
D14="$(mktemp -d)"; run_case ok "$D14"
PROBE_ENV="$(sed -n '1p' "$D14/env.log" 2>/dev/null)"
assert_contains "$(sed -n '1p' "$D14/opencode.log" 2>/dev/null)" "api --help" "msys_scope: 1번째 호출은 api 프루브"
assert_not_contains "$PROBE_ENV" "MSYS2_ARG_CONV_EXCL=/api" "msys_scope: 프루브 호출에 방어 변수 미노출"
assert_contains "$(cat "$D14/opencode.log" 2>/dev/null)" "/api/session" "msys_scope: argv /api/session 리터럴 도달"
if [[ -z "${MSYS2_ARG_CONV_EXCL-}" ]]; then ok "msys_scope: 테스트 프로세스로 변수 누출 없음"; else bad "msys_scope: 테스트 프로세스로 변수 누출 없음"; fi
rm -rf "$D14" "$CWD_CASE"

echo "== o) 값 불변식: 세션 호출 수만큼 모두 동일한 /api =="
D15="$(mktemp -d)"; run_case ok "$D15"
DEF_N="$(grep -c -F 'ENV MSYS2_ARG_CONV_EXCL=/api MSYS_NO_PATHCONV=' "$D15/env.log" 2>/dev/null || true)"
SESS_N="$(grep -c -F 'api post /api/session' "$D15/opencode.log" 2>/dev/null || true)"
assert_exit "$SESS_N" 3 "msys_value: opencode 역할 수(3)만큼 세션 호출"
assert_exit "$DEF_N" "$SESS_N" "msys_value: 세션 호출마다 동일한 /api"
rm -rf "$D15" "$CWD_CASE"

echo "== p) roles.conf 오버라이드: 실 시작 경로 payload/세션 전달 =="
D16="$(mktemp -d)"
ROLES_CONF='planner = opencode:opencode-go/deepseek-v4-pro' run_case ok "$D16"
assert_exit "$RC" 0 "conf_payload: exit 0"
LOG16="$(cat "$D16/opencode.log" 2>/dev/null)"
assert_contains "$(printf '%s' "$LOG16" | grep -F 't-planner')" \
  '"model":{"providerID":"opencode-go","id":"deepseek-v4-pro"}' "conf_payload: providerID/id 분해"
assert_contains "$(cat "$D16/herdr.log" 2>/dev/null)" \
  "-- --session ses_fake" "conf_payload: herdr start 세션 인자"
rm -rf "$D16" "$CWD_CASE"

echo "== q) 슬래시 3단 model: id 는 두 번째 이후 전체 결합 =="
D17="$(mktemp -d)"
ROLES_CONF='planner = opencode:openrouter/anthropic/claude-3.5-sonnet' run_case ok "$D17"
assert_exit "$RC" 0 "model_3seg: exit 0"
assert_contains "$(cat "$D17/opencode.log" 2>/dev/null | grep -F 't-planner')" \
  '"model":{"providerID":"openrouter","id":"anthropic/claude-3.5-sonnet"}' "model_3seg: id 전체 결합"
rm -rf "$D17" "$CWD_CASE"

echo "-----------------------------"
printf 'RESULT: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
