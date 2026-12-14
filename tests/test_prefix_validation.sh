#!/usr/bin/env bash
# tests/test_prefix_validation.sh — prefix 사전 검증 및 오류 명시화 (T1)
# 명세: docs/specs/prefix-validation-spec.md §3 인수 체크리스트 AC-01..AC-12
# 실행: bash tests/test_prefix_validation.sh  (repo root에서)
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

[[ -x "$BIN" ]] || { printf 'FAIL: %s not executable\n' "$BIN"; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# --- stub herdr / opencode: 모든 호출을 파일에 기록 ---
STUB="$WORK/stub"; mkdir -p "$STUB"
HLOG="$WORK/herdr.calls"; OLOG="$WORK/opencode.calls"
: > "$HLOG"; : > "$OLOG"
cat > "$STUB/herdr" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$HLOG"
case "\$1" in
  --version) printf 'herdr 0.0.0-stub\n' ;;
  pane) printf '{"result":{"pane":{"pane_id":"wT:p1"}}}\n' ;;
  agent) printf '{"result":{"agents":[]}}\n' ;;
  *) printf '{}\n' ;;
esac
EOF
cat > "$STUB/opencode" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$OLOG"
printf '{"data":{"id":"ses_stub"}}\n'
EOF
chmod +x "$STUB/herdr" "$STUB/opencode"

new_dir() { # $1=name → 임시 git 저장소 경로 (AGENTS.md 사전 존재)
  local d="$WORK/r/$1"
  mkdir -p "$d"
  git -C "$d" init -q
  printf 'pre-existing\n' > "$d/AGENTS.md"
  printf '%s' "$d"
}

OUT=""; ERR=""; RC=0
run_case() { # $1=dir, 나머지=CLI 인자 (CWD = dir)
  local d="$1"; shift
  local ef="$WORK/err.$RANDOM$RANDOM"
  OUT="$(cd "$d" && PATH="$STUB:$PATH" HERDR_TEAM_LANG=en "$BIN" "$@" 2>"$ef")"
  RC=$?
  ERR="$(cat "$ef")"
  rm -f "$ef"
}
calls() { grep -cF -- "$1" "$2" 2>/dev/null; }
reset_logs() { : > "$HLOG"; : > "$OLOG"; }
no_3dp_files() { # $1=dir → 3dp 산출물/상태 파일 부재 확인
  local d="$1" hit
  hit="$(find "$d" -name '3dp-*' -print 2>/dev/null)"
  if [[ -z "$hit" ]]; then ok "AC-03: 3dp-* 파일 미생성"; else bad "AC-03: 3dp-* 파일 생성됨 ($hit)"; fi
  if [[ -e "$d/.herdr-team/watcher.pid" ]]; then bad "AC-03: watcher.pid 생성됨"; else ok "AC-03: watcher.pid 미생성"; fi
}

echo "== AC-01) 실행 모드: 3dp → exit 2 =="
D1="$(new_dir a1)"
HASH_BEFORE="$(sha256sum "$D1/AGENTS.md" | cut -d' ' -f1)"
reset_logs
run_case "$D1" 3dp --preset dev --kind claude --no-interactive
assert_exit "$RC" 2 "AC-01: 3dp exit 2"
assert_contains "$ERR" "invalid prefix '3dp'" "AC-01: stderr에 invalid prefix"

echo "== AC-02) 부작용 0회: pane split/rename, agent start, opencode 세션 =="
assert_exit "$(calls 'agent start' "$HLOG")" 0 "AC-02: agent start 0회"
assert_exit "$(calls 'pane split' "$HLOG")" 0 "AC-02: pane split 0회"
assert_exit "$(calls 'pane rename' "$HLOG")" 0 "AC-02: pane rename 0회"
assert_exit "$(calls '' "$OLOG")" 0 "AC-02: opencode 세션 요청 0회"

echo "== AC-03) 잔여물 없음: 3dp 산출물·state·AGENTS.md 불변 =="
no_3dp_files "$D1"
if [[ -e "$D1/AGENTS.md" && "$(sha256sum "$D1/AGENTS.md" | cut -d' ' -f1)" == "$HASH_BEFORE" ]]; then
  ok "AC-03: AGENTS.md 해시 불변"
else
  bad "AC-03: AGENTS.md 변경/삭제됨"
fi

echo "== AC-04) 오류 문구: 규칙·추천값 병기 =="
assert_contains "$ERR" '^[a-z][a-z0-9_-]{0,31}$' "AC-04: 정규식 표기"
assert_contains "$ERR" "herdr-team dp3" "AC-04: 추천값 dp3"

echo "== AC-05) --dry-run / --templates-only 도 동일 차단 =="
for mode in --dry-run --templates-only; do
  D="$(new_dir "a5${mode#--}")"
  reset_logs
  run_case "$D" 3dp --preset dev "$mode" --no-interactive
  assert_exit "$RC" 2 "AC-05: $mode exit 2"
  no_3dp_files "$D"
done

echo "== AC-06) 직접 입력 추천값: 42ab → ab42, 123 → myproj =="
D6="$(new_dir a6)"
run_case "$D6" 42ab --preset dev --dry-run --no-interactive
assert_exit "$RC" 2 "AC-06: 42ab exit 2"
assert_contains "$ERR" "herdr-team ab42" "AC-06: 42ab 추천값 ab42"
run_case "$D6" 123 --preset dev --dry-run --no-interactive
assert_exit "$RC" 2 "AC-06: 123 exit 2"
assert_contains "$ERR" "myproj" "AC-06: 123 예시 myproj"

echo "== AC-07) 유효 prefix 통과: dp3, a-b, x =="
D7="$(new_dir a7)"
for p in dp3 a-b x; do
  reset_logs
  run_case "$D7" "$p" --preset dev --dry-run --no-interactive
  assert_exit "$RC" 0 "AC-07: $p dry-run exit 0"
  assert_contains "$OUT" "herdr agent start $p-planner" "AC-07: $p-planner 계획"
done

echo "== AC-08) 단계 B 길이: dev 19자 통과, 20자 실패 =="
D8="$(new_dir a8)"
run_case "$D8" abcdefghijklmnopqrs --preset dev --dry-run --no-interactive
assert_exit "$RC" 0 "AC-08: 19자 prefix 통과"
L20="abcdefghijklmnopqrst"
run_case "$D8" "$L20" --preset dev --dry-run --no-interactive
assert_exit "$RC" 2 "AC-08: 20자 prefix exit 2"
assert_contains "$ERR" "too long" "AC-08: too long 문구"
assert_contains "$ERR" "$L20-orchestrator" "AC-08: 위반 이름 표시"
assert_contains "$ERR" "$(printf '%s' "$L20-orchestrator" | wc -c | tr -d ' ')" "AC-08: 이름 길이(33)"
assert_contains "$ERR" "19" "AC-08: 허용 최대 prefix 길이(19)"

echo "== AC-09) 단계 B는 실제 ROLES 기준 =="
NO_ORCH=""
for c in "$REPO"/templates/*/preset.conf; do
  [[ -f "$c" ]] || continue
  roles="$(sed -n 's/^ROLES="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$c" | head -n1)"
  case " $roles " in *" orchestrator "*) ;; *) NO_ORCH="$(basename "$(dirname "$c")")" ;; esac
done
if [[ -z "$NO_ORCH" ]]; then
  ok "AC-09: N/A (orchestrator 없는 프리셋 없음 — dev만 검증)"
else
  C="$(dirname "$REPO/templates/$NO_ORCH/preset.conf")"
  roles="$(sed -n 's/^ROLES="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$C" | head -n1)"
  L=0
  for r in $roles; do [[ ${#r} -gt $L ]] && L=${#r}; done
  PASS_P="$(printf 'a%.0s' $(seq 1 $((31-L))))"
  FAIL_P="$(printf 'a%.0s' $(seq 1 $((32-L))))"
  D9="$(new_dir a9)"
  run_case "$D9" "$PASS_P" --preset "$NO_ORCH" --dry-run --no-interactive
  assert_exit "$RC" 0 "AC-09: $NO_ORCH 최장역할 $L → ${#PASS_P}자 통과"
  run_case "$D9" "$FAIL_P" --preset "$NO_ORCH" --dry-run --no-interactive
  assert_exit "$RC" 2 "AC-09: $NO_ORCH ${#FAIL_P}자 exit 2"
  assert_contains "$ERR" "$((31-L))" "AC-09: 허용 최대 길이($((31-L))) 표시"
fi

echo "== AC-10) 자동 추출 정규화: 3d-printer → dp =="
D10="$(new_dir 3d-printer)"
run_case "$D10" --preset dev --dry-run --no-interactive
assert_exit "$RC" 0 "AC-10: 자동 추출 exit 0"
assert_contains "$OUT" "prefix auto: 3dp -> dp" "AC-10: 정규화 로그"
assert_contains "$OUT" "dp-planner" "AC-10: dp-planner 계획"
assert_not_contains "$OUT" "3dp-" "AC-10: 계획에 3dp- 없음"

echo "== AC-11) 자동 추출 폴백: 9 → tm =="
D11="$(new_dir 9)"
run_case "$D11" --preset dev --dry-run --no-interactive
assert_exit "$RC" 0 "AC-11: exit 0"
assert_contains "$OUT" "prefix auto: 9 -> tm" "AC-11: 정규화 로그"
assert_contains "$OUT" "tm-planner" "AC-11: tm-planner 계획"

echo "== AC-12) 자동 추출 무변환: herdr-team → ht (로그 없음) =="
D12="$(new_dir herdr-team)"
run_case "$D12" --preset dev --dry-run --no-interactive
assert_exit "$RC" 0 "AC-12: exit 0"
assert_not_contains "$OUT" "prefix auto:" "AC-12: 정규화 로그 미출력"
assert_contains "$OUT" "ht-planner" "AC-12: ht-planner 계획"

echo "-----------------------------"
printf 'RESULT: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
