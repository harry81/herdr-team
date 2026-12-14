#!/usr/bin/env bash
# tests/test_pm_start_busy.sh — PM 기동 agent_pane_busy(자기 pane 점유) → deferred start (T1)
# 명세: docs/specs/cep-pm-start-busy-fix.md §4 AC-01..AC-13, AC-15
# (AC-11은 test_pm_auto_agent.sh 갱신 AC-04/AC-17, AC-14/AC-16/AC-17은 T2 스위트에서 검증)
# 실행: bash tests/test_pm_start_busy.sh  (repo root에서)
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$REPO/bin/herdr-team"
PASS=0; FAIL=0

ok()  { PASS=$((PASS+1)); printf 'PASS: %s\n' "$*"; }
bad() { FAIL=$((FAIL+1)); printf 'FAIL: %s\n' "$*"; }
assert_contains()     { if printf '%s' "$1" | grep -qF -- "$2"; then ok "$3"; else bad "$3 (missing: $2)"; fi; }
assert_not_contains() { if printf '%s' "$1" | grep -qF -- "$2"; then bad "$3 (unexpected: $2)"; else ok "$3"; fi; }
assert_exit()         { if [[ "$1" -eq "$2" ]]; then ok "$3"; else bad "$3 (exit=$1, want=$2)"; fi; }
assert_count()        { local n; n="$(printf '%s' "$1" | grep -cF -- "$2" || true)"; if [[ "$n" -eq "$3" ]]; then ok "$4"; else bad "$4 (count=$n, want=$3)"; fi; }
line_no() { printf '%s\n' "$1" | grep -nF -- "$2" | head -n1 | cut -d: -f1; }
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
# $1=file $2=pattern — 스타터 완료 대기(최대 10s, bounded poll; 명세 AC-04 허용)
wait_until() {
  local n=0
  until grep -qF -- "$2" "$1" 2>/dev/null; do
    (( n >= 20 )) && return 1
    n=$((n+1)); sleep 0.5
  done
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# herdr stub: 모든 호출을 $HERDR_CALLS 에 기록, 시나리오 env로 응답 제어
#   HERDR_AGENT_LIST   agent list 응답
#   HERDR_BUSY_AGENTS  지정 에이전트의 start만 agent_pane_busy (연속)
#   HERDR_FAIL_AGENTS  지정 에이전트의 start만 실패(agent_start_denied)
#   HERDR_READY_BUSY   process-info → busy pane(포그라운드 ≠ shell)
STUB="$WORK/stub"; mkdir -p "$STUB"
cat > "$STUB/herdr" <<'STUBEOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${HERDR_CALLS:?}"
case "${1:-}" in
  pane)
    case "${2:-}" in
      current|split) printf '{"result":{"pane":{"pane_id":"wT:p1"}}}\n' ;;
      run) printf '{"ok":true}\n' ;;
      wait-output) printf '{"result":{"matched_line":"__HT_READY_MARKER__"}}\n' ;;
      process-info)
        if [[ "${HERDR_READY_BUSY:-0}" == "1" ]]; then
          printf '{"result":{"process_info":{"shell_pid":42,"foreground_process_group_id":99}}}\n'
        else
          printf '{"result":{"process_info":{"shell_pid":42,"foreground_process_group_id":42}}}\n'
        fi ;;
      *) printf '{"ok":true}\n' ;;
    esac ;;
  agent)
    case "${2:-}" in
      list) [[ -n "${HERDR_AGENT_LIST:-}" ]] && printf '%s\n' "$HERDR_AGENT_LIST"; exit 0 ;;
      start)
        case " ${HERDR_BUSY_AGENTS:-} " in *" ${3:-} "*)
          printf '{"error":{"code":"agent_pane_busy","message":"busy"}}\n' >&2; exit 1 ;; esac
        case " ${HERDR_FAIL_AGENTS:-} " in *" ${3:-} "*)
          printf '{"error":{"code":"agent_start_denied"}}\n' >&2; exit 1 ;; esac
        exit 0 ;;
    esac ;;
esac
exit 0
STUBEOF
chmod +x "$STUB/herdr"

ht_run() { # $1=dir [env NAME=VAL ...] -- args... → OUT/ERR/RC/ELAPSED
  local dir="$1"; shift
  local envs=() a
  while [[ "${1:-}" != "--" ]]; do envs+=("$1"); shift; done
  shift
  : > "$dir/calls"
  local t0=$SECONDS
  OUT="$(env PATH="$STUB:$PATH" HERDR_CALLS="$dir/calls" "${envs[@]}" \
    "$BIN" t --preset dev --cwd "$dir/cwd" --no-template --no-interactive "$@" 2>"$dir/err")"
  RC=$?
  ERR="$(cat "$dir/err")"
  ELAPSED=$((SECONDS - t0))
}
new_case() { # $1=name → dir 준비(calls/cwd/log 경로)
  local dir="$WORK/$1"
  mkdir -p "$dir/.herdr-team" "$dir/cwd"
  CASEDIR="$dir"
  CASELOG="$dir/cwd/.herdr-team/pm-start.log"
}

if ! command -v jq >/dev/null 2>&1; then
  echo "SKIP: jq 없음 → 실행 모드 검증 생략"
  printf 'RESULT: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
  [[ "$FAIL" -eq 0 ]]
  exit $?
fi

echo "== AC-01/02/03/04) 자기 pane: 지연 기동 =="
new_case self
ht_run "$CASEDIR" HERDR_PANE_ID=wT:p1 HERDR_AGENT_LIST= --
assert_exit "$RC" 0 "AC-03: 자기 pane ht 종료코드 0"
if [[ "$ELAPSED" -lt 5 ]]; then ok "AC-03: 종료까지 ${ELAPSED}s < 5s (20s 대기 없음)"; else bad "AC-03: 종료 ${ELAPSED}s ≥ 5s"; fi
assert_count "$(cat "$CASEDIR/calls")" "agent start t-pm" 0 "AC-01: 부모 종료 시점 PM 동기 start 0회"
assert_contains "$OUT$ERR" "will start in pane" "AC-02: 고지 메시지(agent.log.pm_deferred)"
assert_contains "$OUT$ERR" "pm-start.log" "AC-02: 로그 경로 고지"
if wait_until "$CASELOG" "internal-pm-start"; then ok "AC-02: 지연 스타터 스폰 확인(로그)"; else bad "AC-02: 스타터 스폰 미확인($CASELOG 부재)"; fi
if wait_until "$CASEDIR/calls" "agent start t-pm"; then
  assert_count "$(cat "$CASEDIR/calls")" "agent start t-pm --kind agy" 1 "AC-04: 스타터 start 정확히 1회"
  assert_contains "$(cat "$CASEDIR/calls")" "--timeout 15000" "AC-04: --timeout 전달"
  assert_not_contains "$(cat "$CASELOG")" "FAIL-STOP" "AC-04: 스타터 Fail-Stop 없음"
else
  bad "AC-04: 부모 종료 후 start 미확인(10s 경과)"
fi

echo "== AC-05) 비자기 pane: 기존 동기 경로 유지 =="
new_case sync
ht_run "$CASEDIR" HERDR_AGENT_LIST= --   # HERDR_PANE_ID 미설정
assert_exit "$RC" 0 "AC-05: 동기 경로 exit 0"
L_PI="$(line_no "$(cat "$CASEDIR/calls")" "pane process-info --pane wT:p1")"
L_ST="$(line_no "$(cat "$CASEDIR/calls")" "agent start t-pm")"
if [[ -n "$L_PI" && -n "$L_ST" && "$L_PI" -lt "$L_ST" ]]; then
  ok "AC-05: wait_pane_ready(process-info) 가 agent start t-pm 선행"
else
  bad "AC-05: 순서 불일치 (process-info=$L_PI, start=$L_ST)"
fi

echo "== AC-06) 런타임 Fail-Stop: 동일 코드 2회 → 중단 =="
new_case busy
ht_run "$CASEDIR" HERDR_PANE_ID=wT:p1 HERDR_AGENT_LIST= HERDR_BUSY_AGENTS=t-pm --
assert_exit "$RC" 0 "AC-06: 부모 ht는 정상 종료(경고 강등)"
if wait_until "$CASELOG" "FAIL-STOP"; then
  assert_contains "$(cat "$CASELOG")" "[FAIL-STOP] pm-start: agent_pane_busy x2" "AC-06: x2 Fail-Stop 로그"
  assert_count "$(cat "$CASEDIR/calls")" "agent start t-pm" 2 "AC-06: start 시도 정확히 2회"
else
  bad "AC-06: FAIL-STOP 로그 미확인(10s 경과)"
fi

echo "== AC-07) 부모 종료 대기 / ready 타임아웃: start 0회 + 1회 FAIL-STOP =="
dir="$WORK/pwait"; mkdir -p "$dir"
: > "$dir/calls"
sleep 30 & ALIVE=$!
HERDR_CALLS="$dir/calls" PATH="$STUB:$PATH" HERDR_TEAM_PM_DEFER_PARENT_TIMEOUT_S=1 \
  "$BIN" --no-interactive --internal-pm-start --pane wT:p1 --agent t-pm --kind agy \
  --parent-pid "$ALIVE" --log "$dir/pm-start.log" >"$dir/out" 2>&1
hrc=$?
kill "$ALIVE" 2>/dev/null || true
assert_exit "$hrc" 1 "AC-07: 부모 대기 타임아웃 → exit 1"
assert_count "$(cat "$dir/calls")" "agent start" 0 "AC-07: start 0회"
assert_contains "$(cat "$dir/pm-start.log")" "[FAIL-STOP]" "AC-07: 1회째 FAIL-STOP"

dir="$WORK/rwait"; mkdir -p "$dir"
: > "$dir/calls"
HERDR_CALLS="$dir/calls" PATH="$STUB:$PATH" HERDR_READY_BUSY=1 HERDR_TEAM_READY_TIMEOUT_S=2 \
  "$BIN" --no-interactive --internal-pm-start --pane wT:p1 --agent t-pm --kind agy \
  --parent-pid 999999 --log "$dir/pm-start.log" >"$dir/out" 2>&1
hrc=$?
assert_exit "$hrc" 1 "AC-07: ready 타임아웃 → exit 1"
assert_count "$(cat "$dir/calls")" "agent start" 0 "AC-07: ready 타임아웃 start 0회"
assert_contains "$(cat "$dir/pm-start.log")" "[FAIL-STOP]" "AC-07: ready 타임아웃 FAIL-STOP"

echo "== AC-08) PM 동기 실패 경고 강등 (rc 0 유지) =="
new_case pmfail
ht_run "$CASEDIR" HERDR_AGENT_LIST= HERDR_FAIL_AGENTS=t-pm --
assert_exit "$RC" 0 "AC-08: 역할 성공 + PM 실패 → rc 0"
assert_contains "$ERR" "t-pm agent start failed" "AC-08: start_fail 메시지"

echo "== AC-09) 역할 실패는 기존대로 rc 1 =="
new_case rolefail
ht_run "$CASEDIR" HERDR_AGENT_LIST= HERDR_FAIL_AGENTS=t-worker --
assert_exit "$RC" 1 "AC-09: 역할 start 실패 → rc 1"

echo "== AC-10) PM 이미 존재: start 생략 =="
new_case exists
ht_run "$CASEDIR" HERDR_AGENT_LIST="$(agent_list_json t-pm)" HERDR_FAIL_AGENTS= --
assert_exit "$RC" 0 "AC-10: exists exit 0"
assert_contains "$OUT" "t-pm already exists - start skipped" "AC-10: exists 메시지"
assert_count "$(cat "$CASEDIR/calls")" "agent start t-pm" 0 "AC-10: t-pm start 0회"

echo "== AC-11) dry-run: PM 블록이 마지막 역할 start 뒤 =="
d="$WORK/dry1"; mkdir -p "$d/.herdr-team"
OUT="$(env -u HERDR_PANE_ID "$BIN" t --preset dev --cwd "$d" --dry-run --no-template --no-interactive 2>"$d/err")"
L_PM="$(line_no "$OUT" 'herdr agent start t-pm ')"
L_REV="$(line_no "$OUT" 'herdr agent start t-reviewer ')"
if [[ -n "$L_PM" && -n "$L_REV" && "$L_PM" -gt "$L_REV" ]]; then
  ok "AC-11: PM start($L_PM) > 마지막 역할 start($L_REV)"
else
  bad "AC-11: 순서 불일치 (PM=$L_PM, reviewer=$L_REV)"
fi

echo "== AC-12) dry-run: HERDR_PANE_ID 존재 → deferred 표기 / 부재 → 기존 2줄 =="
d="$WORK/dry2"; mkdir -p "$d/.herdr-team"
OUT="$(HERDR_PANE_ID=wT:p1 "$BIN" t --preset dev --cwd "$d" --dry-run --no-template --no-interactive 2>"$d/err")"
assert_count "$OUT" '+ [deferred] herdr-team --internal-pm-start --pane "$BASE" --agent t-pm --kind agy' 1 \
  "AC-12: deferred 라인"
d="$WORK/dry3"; mkdir -p "$d/.herdr-team"
OUT="$(env -u HERDR_PANE_ID "$BIN" t --preset dev --cwd "$d" --dry-run --no-template --no-interactive 2>"$d/err")"
assert_count "$OUT" '+ wait_pane_ready "$BASE"' 1 "AC-12: 미설정 시 wait_pane_ready 라인"
assert_count "$OUT" 'herdr agent start t-pm --kind agy --pane "$BASE"' 1 "AC-12: 미설정 시 start 라인"

echo "== AC-13) opencode PM deferred: --session 포함(부모 1회 발급) =="
d="$WORK/dry4"; mkdir -p "$d/.herdr-team"
OUT="$(HERDR_PANE_ID=wT:p1 "$BIN" t --preset dev --cwd "$d" --dry-run --no-template --no-interactive \
  --role-model pm=opencode:gemini-3.8-flash 2>"$d/err")"
assert_contains "$OUT" '[deferred] herdr-team --internal-pm-start' "AC-13: deferred 라인"
DEF_LINE="$(printf '%s\n' "$OUT" | grep -F '[deferred] herdr-team --internal-pm-start')"
assert_contains "$DEF_LINE" '--session "$SID_PM"' "AC-13: --session 포함"

echo "== AC-15) --internal-pm-start는 --help 비노출 =="
HELP_N="$("$BIN" --help 2>/dev/null | grep -c "internal-pm-start" || true)"
if [[ "$HELP_N" -eq 0 ]]; then ok "AC-15: help 비노출"; else bad "AC-15: help 노출 ($HELP_N)"; fi

echo "== AC-14 보조) agent.log.pm_deferred 키 등록 =="
if grep -q "agent.log.pm_deferred" "$BIN"; then ok "AC-14 보조: MSG_KEYS/카탈로그 키 존재"; else bad "AC-14 보조: 키 없음"; fi

echo "-----------------------------"
printf 'RESULT: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
