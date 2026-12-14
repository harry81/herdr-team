#!/usr/bin/env bash
# tests/test_agent_identity.sh — 에이전트 존재 판정 + prefix 충돌 감지 (T1)
# 명세: docs/specs/agent-identity-collision-spec.md §3 인수 체크리스트 AC-01..AC-19
# 실행: bash tests/test_agent_identity.sh  (repo root에서)
# 필요: jq (agent_lookup 판정 원천), git (자동 prefix 추출용 임시 저장소)
export HERDR_TEAM_LANG=en
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$REPO/bin/herdr-team"
PASS=0; FAIL=0

ok()  { PASS=$((PASS+1)); printf 'PASS: %s\n' "$*"; }
bad() { FAIL=$((FAIL+1)); printf 'FAIL: %s\n' "$*"; }
assert_exit() { if [[ "$1" -eq "$2" ]]; then ok "$3"; else bad "$3 (exit=$1, want=$2)"; fi; }
assert_contains() {
  if printf '%s' "$1" | grep -qF -- "$2"; then ok "$3"; else bad "$3 (missing: $2)"; fi
}
assert_not_contains() {
  if printf '%s' "$1" | grep -qF -- "$2"; then bad "$3 (unexpected: $2)"; else ok "$3"; fi
}
assert_count() { # $1=text $2=needle $3=want $4=label
  local n; n="$(printf '%s' "$1" | grep -cF -- "$2")"
  if [[ "$n" -eq "$3" ]]; then ok "$4"; else bad "$4 (count=$n, want=$3)"; fi
}

if ! command -v jq >/dev/null 2>&1; then
  echo "SKIP: jq 없음 → 에이전트 존재 판정/충돌 감지 테스트 생략"
  printf 'RESULT: PASS=%d PASS_SKIP_FAIL=%d\n' "$PASS" "$FAIL"
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# --- 공용 헬퍼: herdr agent list JSON (name:cwd ...; ":" 없으면 cwd="") ---
agent_list_json() {
  local items="" e n c
  for e in "$@"; do
    n="${e%%:*}"; c=""
    [[ "$e" == *:* ]] && c="${e#*:}"
    items+="${items:+,}{\"name\":\"$n\",\"cwd\":\"$c\"}"
  done
  printf '{"result":{"agents":[%s]}}' "$items"
}

STUB="$WORK/stub"; mkdir -p "$STUB"
cat > "$STUB/herdr" <<'STUBEOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${HERDR_CALLS:-/dev/null}"
case "${1:-}" in
  pane)
    case "${2:-}" in
      run) printf '{"ok":true}\n' ;;
      wait-output) printf '{"result":{"matched_line":"__HT_READY_MARKER__"}}\n' ;;
      process-info) printf '{"result":{"process_info":{"shell_pid":42,"foreground_process_group_id":42}}}\n' ;;
      *) printf '{"result":{"pane":{"pane_id":"wT:p1"}}}\n' ;;
    esac ;;
  agent)
    case "${2:-}" in
      list)
        [[ "${HERDR_LIST_FAIL:-0}" == "1" ]] && exit 1
        [[ -n "${HERDR_AGENT_LIST_JSON:-}" ]] && printf '%s\n' "$HERDR_AGENT_LIST_JSON"
        exit 0 ;;
      start) exit 0 ;;
    esac ;;
esac
exit 0
STUBEOF
cat > "$STUB/opencode" <<'STUBEOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${OPENCODE_CALL_LOG:-/dev/null}"
printf '{"data":{"id":"ses_stub"}}\n'
STUBEOF
chmod +x "$STUB/herdr" "$STUB/opencode"

new_repo() { # $1=dir name → path (git 저장소, 빈 AGENTS.md 없음)
  local d="$WORK/r/$1"
  mkdir -p "$d"
  git -C "$d" init -q
  printf '%s' "$d"
}

OUT=""; ERR=""; RC=0; CALLS=""; OCLOG=""
run_bin() { # $1=cwd, 나머지=args. env: JSON, LIST_FAIL
  local d="$1"; shift
  local tag="$RANDOM$RANDOM"
  CALLS="$WORK/calls.$tag"; OCLOG="$WORK/oc.$tag"
  : > "$CALLS"; : > "$OCLOG"
  local ef="$WORK/err.$tag"
  OUT="$(cd "$d" && env -u HERDR_PANE_ID PATH="$STUB:$PATH" HERDR_CALLS="$CALLS" \
    HERDR_AGENT_LIST_JSON="${JSON:-}" HERDR_LIST_FAIL="${LIST_FAIL:-0}" \
    OPENCODE_CALL_LOG="$OCLOG" "$BIN" "$@" 2>"$ef")"
  RC=$?
  ERR="$(cat "$ef")"; rm -f "$ef"
}
calls() { cat "$CALLS" 2>/dev/null || true; }

echo "== AC-01) 부분 문자열 오매칭 제거: dp-pm 존재 + prefix p =="
D="$(new_repo a01)"
JSON="$(agent_list_json dp-pm:/other)"; LIST_FAIL=0
run_bin "$D" p --preset dev --kind agy --no-template --no-interactive
assert_exit "$RC" 0 "AC-01: exit 0"
for n in p-orchestrator p-planner p-worker p-reviewer p-pm; do
  assert_contains "$(calls)" "agent start $n " "AC-01: $n start 호출"
done
assert_not_contains "$OUT$ERR" "p-pm already" "AC-01: p-pm already 미출력"

echo "== AC-02) 이름 외 필드(cwd/terminal_title) 매칭 제거 =="
D="$(new_repo a02)"
JSON='{"result":{"agents":[{"cwd":"/x/t-worker","terminal_title":"t-worker"}]}}'
run_bin "$D" t --preset dev --kind agy --no-template --no-interactive
assert_exit "$RC" 0 "AC-02: exit 0"
assert_contains "$(calls)" "agent start t-worker " "AC-02: t-worker start 호출"

echo "== AC-03) 같은 프로젝트 동일 이름 → start 생략 =="
D="$(new_repo a03)"
JSON="$(agent_list_json "t-worker:$D")"
run_bin "$D" t --preset dev --kind agy --no-template --no-interactive
assert_exit "$RC" 0 "AC-03: exit 0"
assert_not_contains "$(calls)" "agent start t-worker " "AC-03: t-worker start 미호출"
assert_contains "$OUT$ERR" "t-worker already exists - start skipped" "AC-03: agent.log.exists 출력"

echo "== AC-04) agent_lookup 반환 3경로 단위 검증 =="
FNS="$WORK/agent_lookup.sh"
sed -n '/^agent_lookup() {/,/^}/p' "$BIN" > "$FNS"
if [[ -s "$FNS" ]]; then ok "AC-04: agent_lookup 추출"; else bad "AC-04: agent_lookup 추출"; fi
LOOKUP_OUT=""; LOOKUP_RC=0
lookup() { # $1=name; env: JSON, LIST_FAIL
  LOOKUP_OUT="$(HERDR_AGENT_LIST_JSON="${JSON:-}" HERDR_LIST_FAIL="${LIST_FAIL:-0}" PATH="$STUB:$PATH" \
    bash -c '. "$1"; agent_lookup "$2"' _ "$FNS" "$1")"
  LOOKUP_RC=$?
}
JSON="$(agent_list_json "t-worker:/proj/x")"; LIST_FAIL=0
lookup t-worker
assert_exit "$LOOKUP_RC" 0 "AC-04: 정확 일치 → 0"
assert_contains "$LOOKUP_OUT" "/proj/x" "AC-04: 존재 시 cwd 출력"
lookup t-worke
assert_exit "$LOOKUP_RC" 1 "AC-04: 접두 일치(t-worke) → 1"
lookup xt-worker
assert_exit "$LOOKUP_RC" 1 "AC-04: 접미 일치(xt-worker) → 1"
JSON=""
lookup t-worker
assert_exit "$LOOKUP_RC" 1 "AC-04: 빈 출력 → 1"
JSON="garbage"
lookup t-worker
assert_exit "$LOOKUP_RC" 3 "AC-04: 비JSON → 3"
JSON="$(agent_list_json dp-pm:/other)"; LIST_FAIL=1
lookup dp-pm
assert_exit "$LOOKUP_RC" 3 "AC-04: herdr 종료코드 1 → 3"
LIST_FAIL=0

echo "== AC-05) 타 프로젝트 점유 → 사전 충돌 exit 2 =="
D="$(new_repo a05/3d_printer)"
JSON="$(agent_list_json dp-planner:/other/proj)"
run_bin "$D" dp --preset dev --no-interactive
assert_exit "$RC" 2 "AC-05: exit 2"

echo "== AC-06) 충돌 시 부작용 0회 =="
assert_exit "$(grep -cF 'pane split' <<<"$(calls)" || true)" 0 "AC-06: pane split 0회"
assert_exit "$(grep -cF 'pane rename' <<<"$(calls)" || true)" 0 "AC-06: pane rename 0회"
assert_exit "$(grep -cF 'agent start' <<<"$(calls)" || true)" 0 "AC-06: agent start 0회"
assert_exit "$(grep -c . "$OCLOG" || true)" 0 "AC-06: opencode 세션 요청 0회"
if [[ -z "$(find "$D" \( -name 'dp-*' -o -name 'watcher.pid' \) -print 2>/dev/null)" ]]; then
  ok "AC-06: agents/.opencode 산출물·watcher.pid 미생성"
else
  bad "AC-06: 잔여물 생성됨 ($(find "$D" \( -name 'dp-*' -o -name 'watcher.pid' \) -print 2>/dev/null | tr '\n' ' '))"
fi

echo "== AC-07) 충돌 메시지 구성 =="
assert_contains "$ERR" "collides" "AC-07: collides"
assert_contains "$ERR" "dp-planner" "AC-07: 점유 이름"
assert_contains "$ERR" "/other/proj" "AC-07: 점유 cwd"
assert_contains "$ERR" "$D" "AC-07: 이번 실행 경로"
assert_contains "$ERR" "another-prefix" "AC-07: try 안내"

echo "== AC-08) 충돌 2건 전부 나열 =="
D="$(new_repo a08)"
JSON="$(agent_list_json dp-planner:/other/p1 dp-pm:/other/p2)"
run_bin "$D" dp --preset dev --no-interactive
assert_exit "$RC" 2 "AC-08: exit 2"
assert_contains "$ERR" "dp-planner" "AC-08: 첫 충돌 나열"
assert_contains "$ERR" "dp-pm" "AC-08: 둘째 충돌 나열"

echo "== AC-09) 자동 추출 prefix 충돌 → auto-detected 안내 =="
D="$(new_repo a09/3d_printer)"
JSON="$(agent_list_json dp-planner:/other/proj)"
run_bin "$D" --preset dev --no-interactive
assert_exit "$RC" 2 "AC-09: exit 2"
assert_contains "$ERR" "was auto-detected" "AC-09: 자동 추출 표시"

echo "== AC-10) 같은 프로젝트 재사용(하위 경로 포함) → exit 0, start 생략 =="
D="$(new_repo a10)"
JSON="$(agent_list_json "dp-planner:$D" "dp-worker:$D/src")"
run_bin "$D" dp --preset dev --kind agy --no-template --no-interactive
assert_exit "$RC" 0 "AC-10: exit 0"
assert_not_contains "$(calls)" "agent start dp-planner " "AC-10: dp-planner start 미호출"
assert_not_contains "$(calls)" "agent start dp-worker " "AC-10: dp-worker start 미호출"

echo "== AC-11) 상위 경로 점유는 다른 프로젝트 → exit 2 =="
D="$(new_repo a11/proj)"
JSON="$(agent_list_json "dp-planner:$WORK/r/a11")"
run_bin "$D" dp --preset dev --no-interactive
assert_exit "$RC" 2 "AC-11: exit 2"

echo "== AC-12) 경로 접두 오판 방지: proj vs proj2 → exit 2 =="
D="$(new_repo a12/proj)"
mkdir -p "$WORK/r/a12/proj2"
JSON="$(agent_list_json "dp-planner:$WORK/r/a12/proj2")"
run_bin "$D" dp --preset dev --no-interactive
assert_exit "$RC" 2 "AC-12: exit 2"

echo "== AC-13) --dry-run 에서도 사전 점검 =="
D="$(new_repo a13/3d_printer)"
JSON="$(agent_list_json dp-planner:/other/proj)"
run_bin "$D" dp --preset dev --dry-run --no-template --no-interactive
assert_exit "$RC" 2 "AC-13: exit 2"

echo "== AC-14) --no-start / --templates-only 는 충돌 점검 생략 =="
D="$(new_repo a14/3d_printer)"
JSON="$(agent_list_json dp-planner:/other/proj)"
run_bin "$D" dp --preset dev --dry-run --no-template --no-interactive --no-start
assert_exit "$RC" 0 "AC-14: --no-start exit 0"
D="$(new_repo a14b/3d_printer)"
run_bin "$D" dp --preset dev --templates-only --no-interactive
assert_exit "$RC" 0 "AC-14: --templates-only exit 0"

echo "== AC-15) 목록 조회 불가(비JSON) → WARN 1회 + 통과 =="
D="$(new_repo a15)"
JSON="garbage"
run_bin "$D" dp --preset dev --kind agy --no-template --no-interactive
assert_exit "$RC" 0 "AC-15: exit 0"
assert_count "$ERR" "WARN: herdr agent list unavailable" 1 "AC-15: WARN 1회"
for n in dp-orchestrator dp-planner dp-worker dp-reviewer dp-pm; do
  assert_contains "$(calls)" "agent start $n " "AC-15: $n start 호출"
done

echo "== AC-16) dry-run 계획: 정확 일치 판정 문자열 =="
D="$(new_repo a16)"
JSON=""
run_bin "$D" dp --preset dev --dry-run --no-template --no-interactive
assert_exit "$RC" 0 "AC-16: dry-run exit 0"
assert_not_contains "$OUT" "grep -q" "AC-16: grep -q 미사용"
assert_contains "$OUT" ".name == \$n" "AC-16: .name == \$n 표기"

echo "== AC-17) README 계획 예시 갱신 =="
assert_not_contains "$(cat "$REPO/README.md")" "herdr agent list | grep -q" "AC-17: README grep -q 제거"

echo "== AC-18) bin/herdr-team 내 agent list + grep -q 0건 =="
assert_exit "$(grep -cE 'agent list.*grep -q' "$BIN" || true)" 0 "AC-18: grep -q 0건"

echo "== AC-19) 신규 메시지 키 6종 MSG_KEYS 등록 =="
MSG_KEYS_SRC="$(grep -m1 '^MSG_KEYS=' "$BIN")"
eval "$MSG_KEYS_SRC"
for k in agent.err.collision agent.err.collision.item agent.err.collision.here \
         agent.err.collision.try agent.err.collision.auto agent.warn.list_unavailable; do
  case " $MSG_KEYS " in
    *" $k "*) ok "AC-19: $k 등록" ;;
    *) bad "AC-19: $k 미등록" ;;
  esac
done

echo "-----------------------------"
printf 'RESULT: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
