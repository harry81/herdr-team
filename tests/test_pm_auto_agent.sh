#!/usr/bin/env bash
# tests/test_pm_auto_agent.sh — BASE pane(PM) agy 자동 기동 (T1)
# 명세: docs/specs/pm-agy-auto-agent-spec.md §5 인수 체크리스트 AC-01..AC-17
# 실행: bash tests/test_pm_auto_agent.sh  (repo root에서)
export HERDR_TEAM_LANG=en
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$REPO/bin/herdr-team"
PASS=0; FAIL=0

ok()  { PASS=$((PASS+1)); printf 'PASS: %s\n' "$*"; }
bad() { FAIL=$((FAIL+1)); printf 'FAIL: %s\n' "$*"; }

assert_contains()     { if printf '%s' "$1" | grep -qF -- "$2"; then ok "$3"; else bad "$3 (missing: $2)"; fi; }
assert_not_contains() { if printf '%s' "$1" | grep -qF -- "$2"; then bad "$3 (unexpected: $2)"; else ok "$3"; fi; }
assert_exit()         { if [[ "$1" -eq "$2" ]]; then ok "$3"; else bad "$3 (exit=$1, want=$2)"; fi; }

# herdr agent list JSON 헬퍼 (name:cwd ...; ":" 없으면 cwd="")
agent_list_json() {
  local items="" e n c
  for e in "$@"; do
    n="${e%%:*}"; c=""
    [[ "$e" == *:* ]] && c="${e#*:}"
    items+="${items:+,}{\"name\":\"$n\",\"cwd\":\"$c\"}"
  done
  printf '{"result":{"agents":[%s]}}' "$items"
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# run_dry [--conf "<spec>"] [extra args...] → OUT/ERR/RC (cwd = fresh temp dir)
run_dry() {
  local conf="" dir
  if [[ "${1:-}" == "--conf" ]]; then conf="$2"; shift 2; fi
  dir="$WORK/case$RANDOM$RANDOM"; mkdir -p "$dir/.herdr-team"
  [[ -n "$conf" ]] && printf '%s\n' "$conf" > "$dir/.herdr-team/roles.conf"
  # HERDR_PANE_ID 미설정 고정: 러너가 herdr pane 내부여도 결정적 동기-경로 dry-run 출력
  OUT="$(env -u HERDR_PANE_ID "$BIN" t --preset dev --cwd "$dir" --dry-run --no-template --no-interactive "$@" 2>"$dir/err")"
  RC=$?
  ERR="$(cat "$dir/err")"
}
line_no() { printf '%s\n' "$1" | grep -nF -- "$2" | head -n1 | cut -d: -f1; }

echo "== AC-01) 기본 dry-run: PM --kind agy --pane \"\$BASE\" =="
run_dry
assert_exit "$RC" 0 "AC-01: dry-run exit 0"
PM_START="$(printf '%s\n' "$OUT" | grep -F 'herdr agent start t-pm ' || true)"
assert_contains "$PM_START" 'herdr agent start t-pm --kind agy --pane "$BASE"' "AC-01: t-pm --kind agy --pane \"\$BASE\""

echo "== AC-04/AC-17) 순서: PM 블록은 마지막 역할 start 뒤 (cep-pm-start-busy-fix D2 갱신) =="
L_RENAME="$(line_no "$OUT" 'herdr pane rename "$BASE" "[1] PM"')"
L_PM="$(line_no "$OUT" 'herdr agent start t-pm ')"
L_ORCH="$(line_no "$OUT" 'herdr agent start t-orchestrator ')"
L_REV="$(line_no "$OUT" 'herdr agent start t-reviewer ')"
NEXT1="$(printf '%s\n' "$OUT" | sed -n "$(( ${L_RENAME:-0} + 1 ))p")"
if [[ -n "$L_RENAME" && -n "$L_PM" && -n "$L_REV" && "$L_PM" -gt "$L_REV" && "$L_PM" -gt "$L_ORCH" ]]; then
  ok "AC-04: PM start > 마지막 역할(reviewer) start"
else
  bad "AC-04: PM start($L_PM) > reviewer start($L_REV), orchestrator start($L_ORCH)"
fi
if [[ "$NEXT1" == '+ herdr pane rename "$P_ORCHESTRATOR"'* ]]; then
  ok "AC-17: rename 직후 역할 블록(PM 블록은 역할 start 뒤로 이동)"
else
  bad "AC-17: rename+1='$NEXT1' (PM start line $L_PM, rename $L_RENAME)"
fi

echo "== AC-06) --no-start --dry-run: agent start 계획 0개 =="
run_dry --conf "" --no-start
assert_exit "$RC" 0 "AC-06: exit 0"
assert_not_contains "$OUT" "herdr agent start" "AC-06: start 계획 없음"

echo "== AC-08/AC-09) P1 CLI 오버라이드 =="
run_dry --conf "" --role-model pm=claude
assert_contains "$(printf '%s\n' "$OUT" | grep -F 'herdr agent start t-pm ' || true)" 't-pm --kind claude' "AC-08: --role-model pm=claude"
run_dry --conf "" --role-model pm=agy:gemini-3.8-flash
assert_contains "$(printf '%s\n' "$OUT" | grep -F 'herdr agent start t-pm ' || true)" \
  't-pm --kind agy --pane "$BASE" -- --model gemini-3.8-flash' "AC-09: --role-model pm=agy:model"

echo "== AC-10/AC-11/AC-16) P2 roles.conf =="
run_dry --conf 'pm = claude'
assert_exit "$RC" 0 "AC-10: pm=claude exit 0"
assert_contains "$(printf '%s\n' "$OUT" | grep -F 'herdr agent start t-pm ' || true)" 't-pm --kind claude' "AC-10: pm=claude 적용"
run_dry --conf 'pm = badkind'
assert_exit "$RC" 2 "AC-11: pm=badkind exit 2"
run_dry --conf 'pm = agy'
assert_exit "$RC" 0 "AC-16: pm=agy exit 0"
assert_not_contains "$ERR" "unknown" "AC-16: unknown_key 에러 없음"

echo "== AC-12/AC-13) role_runtime(\"pm\") 내장 기본값 =="
RUNTIME_SRC="$WORK/role_runtime.sh"
sed -n '/^role_runtime() {/,/^}/p' "$BIN" > "$RUNTIME_SRC"
pm_rt() { bash -c 'source "$1"; ROLE_SPEC_ARGS=(); ROLE_FILE_SPECS=(); KIND="$2"; printf "%s|" "$(role_runtime pm)"' _ "$RUNTIME_SRC" "$1"; }
assert_contains "$(pm_rt opencode)" 'agy |' "AC-12: KIND=opencode → 'agy '"
assert_contains "$(pm_rt claude)"   'agy |' "AC-13: KIND=claude → 'agy '"

echo "== AC-14) PM=opencode: 세션 사전생성 계획 =="
run_dry --conf "" --role-model pm=opencode
assert_contains "$OUT" 'SID_PM=$(opencode api post /api/session' "AC-14: SID_PM 세션 계획"

echo "== AC-15) PM opencode → _need_opencode 선행 체크 =="
NEED_BLOCK="$(sed -n '/local _need_opencode=0/,/_need_opencode" -eq 1/p' "$BIN")"
assert_contains "$NEED_BLOCK" 'role_runtime "pm"' "AC-15: pm 포함 need_opencode 판정"

# --- 실행 모드 (stub herdr) — AC-02/03/05/07 ---
if ! command -v jq >/dev/null 2>&1; then
  echo "SKIP: jq 없음 → 실행 모드 검증 생략"
  printf 'RESULT: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
  [[ "$FAIL" -eq 0 ]]
  exit $?
fi

STUB="$WORK/stub"; mkdir -p "$STUB"
cat > "$STUB/herdr" <<'STUBEOF'
#!/usr/bin/env bash
case "${1:-}" in
  pane)
    case "${2:-}" in
      current|split) printf '{"result":{"pane":{"pane_id":"wT:p1"}}}\n' ;;
      run) printf '{"ok":true}\n' ;;
      wait-output) printf '{"result":{"matched_line":"__HT_READY_MARKER__"}}\n' ;;
      process-info) printf '{"result":{"process_info":{"shell_pid":42,"foreground_process_group_id":42}}}\n' ;;
      *) printf '{"result":{"pane":{"pane_id":"wT:p1"}}}\n' ;;
    esac ;;
  agent)
    case "${2:-}" in
      list) [[ -n "${HERDR_AGENT_LIST:-}" ]] && printf '%s\n' "$HERDR_AGENT_LIST"; exit 0 ;;
      start) printf '%s\n' "$*" >> "${HERDR_START_LOG:?}"; exit 0 ;;
    esac ;;
esac
exit 0
STUBEOF
chmod +x "$STUB/herdr"

# run_real <case-dir> [args...] → RC/OUT/ERR, 종료코드 0 기대
run_real() {
  local dir="$1"; shift
  mkdir -p "$dir/.herdr-team" "$dir/cwd"
  [[ -n "${ROLES_CONF:-}" ]] && printf '%s\n' "$ROLES_CONF" > "$dir/.herdr-team/roles.conf"
  OUT="$(env -u HERDR_PANE_ID PATH="$STUB:$PATH" HERDR_START_LOG="$dir/starts" HERDR_AGENT_LIST="${HERDR_AGENT_LIST:-}" \
    "$BIN" t --preset dev --cwd "$dir/cwd" --no-template --no-interactive --kind agy "$@" 2>"$dir/err")"
  RC=$?
  ERR="$(cat "$dir/err")"
  STARTS="$(cat "$dir/starts" 2>/dev/null || true)"
}

echo "== AC-02/AC-03) 실행: t-pm 기동 + kind agy =="
ROLES_CONF="" HERDR_AGENT_LIST="" run_real "$WORK/run1"
assert_exit "$RC" 0 "AC-02: 실행 exit 0"
assert_contains "$STARTS" "agent start t-pm --kind agy" "AC-02/03: t-pm --kind agy 기동"

echo "== AC-05) 실행: --no-start → t-pm 미기동 =="
ROLES_CONF="" HERDR_AGENT_LIST="" run_real "$WORK/run2" --no-start
assert_exit "$RC" 0 "AC-05: --no-start exit 0"
assert_not_contains "$STARTS" "agent start t-pm" "AC-05: t-pm 미기동"

echo "== AC-07) 실행: t-pm 이미 존재 → skip 로그 + 무에러 =="
ROLES_CONF="" HERDR_AGENT_LIST="$(agent_list_json t-pm)" run_real "$WORK/run3"
assert_exit "$RC" 0 "AC-07: 재실행 exit 0"
assert_contains "$OUT" "t-pm already exists - start skipped" "AC-07: skip 로그"
assert_not_contains "$STARTS" "agent start t-pm" "AC-07: t-pm start 생략"

echo "-----------------------------"
printf 'RESULT: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
