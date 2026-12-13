#!/usr/bin/env bash
# tests/test_role_runtime.sh — 역할 실행 스펙(kind+model) 해석/우선순위/검증 (T1)
# 명세: docs/specs/planner-model-config-spec.md §7.1
# 실행: bash tests/test_role_runtime.sh  (repo root에서, herdr/jq 불필요 — dry-run 만)
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$REPO/bin/herdr-team"
PASS=0; FAIL=0

ok()   { PASS=$((PASS+1)); printf 'PASS: %s\n' "$*"; }
bad()  { FAIL=$((FAIL+1)); printf 'FAIL: %s\n' "$*"; }

assert_contains() { # $1=output $2=needle $3=label
  if printf '%s' "$1" | grep -qF -- "$2"; then ok "$3"; else bad "$3 (missing: $2)"; fi
}
assert_not_contains() {
  if printf '%s' "$1" | grep -qF -- "$2"; then bad "$3 (unexpected: $2)"; else ok "$3"; fi
}
assert_exit() { # $1=actual $2=expected $3=label
  if [[ "$1" -eq "$2" ]]; then ok "$3"; else bad "$3 (exit=$1, want=$2)"; fi
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# run_dry [--conf "<spec>"] [extra args...] → OUT/ERR/RC (cwd = fresh temp dir)
run_dry() {
  local conf="" dir
  if [[ "${1:-}" == "--conf" ]]; then conf="$2"; shift 2; fi
  dir="$WORK/case$RANDOM$RANDOM"; mkdir -p "$dir/.herdr-team"
  [[ -n "$conf" ]] && printf '%s\n' "$conf" > "$dir/.herdr-team/roles.conf"
  OUT="$("$BIN" t --preset dev --cwd "$dir" --dry-run --no-template --no-interactive "$@" 2>"$dir/err")"
  RC=$?
  ERR="$(cat "$dir/err")"
}

start_line() { # $1=output $2=role → 해당 역할 start 계획 라인(없으면 빈 문자열)
  printf '%s\n' "$1" | grep -F "herdr agent start t-$2 " || true
}

echo "== T1-a) 기본값: planner=claude, 나머지 opencode 세션 =="
run_dry
assert_exit "$RC" 0 "default: exit 0"
assert_contains "$(start_line "$OUT" planner)" "t-planner --kind claude" "default: planner --kind claude"
assert_not_contains "$OUT" "SID_PLANNER" "default: planner 세션 계획 없음"
for r in orchestrator worker reviewer; do
  assert_contains "$(start_line "$OUT" "$r")" "-- --session" "default: t-$r 세션 바인딩"
done

echo "== T1-a2) spec 4형태 파싱 =="
run_dry --conf 'worker = agy'
assert_contains "$(start_line "$OUT" worker)" "t-worker --kind agy" "spec: agy"
assert_not_contains "$(start_line "$OUT" worker)" "--model" "spec: agy 모델 인자 없음"
run_dry --conf 'worker = agy:gemini-4-neon-high'
assert_contains "$(start_line "$OUT" worker)" "t-worker --kind agy" "spec: agy:model kind"
assert_contains "$(start_line "$OUT" worker)" "-- --model gemini-4-neon-high" "spec: agy:model 인자"
run_dry --conf 'worker = opencode:opencode-go/deepseek-v4-pro'
assert_contains "$(start_line "$OUT" worker)" "t-worker --kind opencode" "spec: opencode:p/m kind"
assert_contains "$OUT" 'model:{providerID:"opencode-go",id:"deepseek-v4-pro"}' "spec: opencode:p/m payload"
run_dry --conf 'worker = inherit'
assert_contains "$(start_line "$OUT" worker)" "t-worker --kind opencode" "spec: inherit(기본 kind)"
assert_not_contains "$(start_line "$OUT" worker)" "--model" "spec: inherit 모델 무지정"

echo "== T1-b) 우선순위 P1 > P2 > P3 =="
run_dry --conf 'planner = opencode:opencode-go/deepseek-v4-pro' --planner-model agy:gemini-4-neon-high
assert_contains "$(start_line "$OUT" planner)" "-- --model gemini-4-neon-high" "priority: CLI 승리(모델)"
assert_contains "$(start_line "$OUT" planner)" "--kind agy" "priority: CLI 승리(kind)"
assert_not_contains "$OUT" "SID_PLANNER" "priority: 파일 값 무시(세션 없음)"
run_dry --role-model planner=agy:model-a --role-model planner=agy:model-b
assert_contains "$(start_line "$OUT" planner)" "-- --model model-b" "priority: 동일 역할 중복 CLI last-wins"

echo "== T1-c) 역할 독립성: 파일에 worker 만 지정 =="
run_dry --conf 'worker = agy'
assert_contains "$(start_line "$OUT" planner)" "t-planner --kind claude" "independence: planner 기본 유지"
assert_contains "$(start_line "$OUT" worker)" "t-worker --kind agy" "independence: worker 만 변경"

echo "== T1-d) 검증 실패 → exit 2, 계획 0줄 =="
run_dry --conf 'planner = badkind'
assert_exit "$RC" 2 "invalid_kind: exit 2"
assert_contains "$ERR" "badkind" "invalid_kind: 원인 메시지"
assert_not_contains "$OUT" "herdr pane split" "invalid_kind: 계획 미출력"
run_dry --conf 'planner = agy:bad model'
assert_exit "$RC" 2 "invalid_space: exit 2"
run_dry --conf 'planner = agy:a;b'
assert_exit "$RC" 2 "invalid_semicolon: exit 2"
run_dry --conf 'planner = agy:a$b'
assert_exit "$RC" 2 "invalid_dollar: exit 2"
run_dry --conf 'planner = agy:a`b`'
assert_exit "$RC" 2 "invalid_backtick: exit 2"
run_dry --role-model planner=badkind
assert_exit "$RC" 2 "invalid_cli_spec: exit 2"

echo "== T1-e) 파일 부재 → 무경고 기본값 =="
run_dry
assert_not_contains "$ERR" "WARN" "no_conf: 경고 없음"
assert_contains "$(start_line "$OUT" planner)" "t-planner --kind claude" "no_conf: 기본값"

echo "== T1-f) 레거시 문법 = opencode: 문법 =="
run_dry --conf 'planner = opencode-go/deepseek-v4-pro'
LEGACY_SID="$(printf '%s\n' "$OUT" | grep -F 'SID_PLANNER' | grep -oF 'model:{providerID:"opencode-go",id:"deepseek-v4-pro"}')"
run_dry --conf 'planner = opencode:opencode-go/deepseek-v4-pro'
COLON_SID="$(printf '%s\n' "$OUT" | grep -F 'SID_PLANNER' | grep -oF 'model:{providerID:"opencode-go",id:"deepseek-v4-pro"}')"
if [[ -n "$LEGACY_SID" && "$LEGACY_SID" == "$COLON_SID" ]]; then ok "legacy_syntax: 동일 계획 출력"; else bad "legacy_syntax: 동일 계획 출력"; fi

echo "== T1-g) base kind 규칙 =="
# PM은 KIND 무관 agy 고정(pm-agy-auto-agent-spec) → 역할 기동 라인만 비교
role_starts() { printf '%s\n' "$1" | grep -F 'herdr agent start' | grep -vF 'herdr agent start t-pm '; }
run_dry --kind codex
assert_not_contains "$(role_starts "$OUT")" "-kind agy" "base_kind codex: agy 없음"
CODEX_LINES="$(role_starts "$OUT" | grep -c -F 'herdr agent start')"
CODEX_OK="$(printf '%s\n' "$OUT" | grep -F 'herdr agent start' | grep -c -F -- '--kind codex' || true)"
assert_exit "$CODEX_OK" "$CODEX_LINES" "base_kind codex: 전 역할 codex"
assert_not_contains "$OUT" "SID_" "base_kind codex: 세션 계획 없음"
run_dry --kind agy
AGY_LINES="$(role_starts "$OUT" | grep -c -F -- '--kind agy' || true)"
assert_exit "$AGY_LINES" "$CODEX_LINES" "base_kind agy: 전 역할 agy"
run_dry
assert_contains "$(start_line "$OUT" planner)" "t-planner --kind claude" "base_kind 기본: planner claude"

echo "== T1-h) roles.conf key 검증 =="
run_dry --conf 'foo = agy'
assert_exit "$RC" 2 "unknown_key: exit 2"
assert_contains "$ERR" "foo" "unknown_key: 원인 메시지"
run_dry --conf 'researcher = agy'
assert_exit "$RC" 0 "out_of_preset: exit 0"
assert_contains "$ERR" "researcher" "out_of_preset: 경고 1행"
assert_not_contains "$OUT" "t-researcher" "out_of_preset: 실행 안 함"
run_dry --conf '# comment
planner = agy:model-x

worker ='
assert_exit "$RC" 0 "comments_blank: exit 0"
assert_contains "$(start_line "$OUT" planner)" "-- --model model-x" "comments_blank: 주석/빈 줄 무시"
assert_contains "$(start_line "$OUT" worker)" "t-worker --kind opencode" "comments_blank: 빈 값은 미지정(기본 상속)"

echo "-----------------------------"
printf 'RESULT: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
