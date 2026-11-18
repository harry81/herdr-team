#!/usr/bin/env bash
# tests/test_contract_sync.sh — 계약 A/B/C 앵커 문구의 11파일 정본 동시 반영 검증
# 명세: docs/specs/contract-guardrail-spec.md §5.2
# 실행: bash tests/test_contract_sync.sh  (repo root에서)
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf 'PASS: %s\n' "$*"; }
bad() { FAIL=$((FAIL+1)); printf 'FAIL: %s\n' "$*"; }
assert_contains() { if printf '%s' "$1" | grep -qF -- "$2"; then ok "$3"; else bad "$3 (missing: $2)"; fi; }
assert_not_contains() { if printf '%s' "$1" | grep -qF -- "$2"; then bad "$3 (unexpected: $2)"; else ok "$3"; fi; }
assert_equal() { if [[ "$1" == "$2" ]]; then ok "$3"; else bad "$3 ($1 != $2)"; fi; }

AGENTS_DOC="$REPO/AGENTS.md"
TPL_AGENTS="$REPO/templates/dev/AGENTS.md"
PLANNER_DOC="$REPO/agents/dev/ht-planner.md"
WORKER_DOC="$REPO/agents/dev/ht-worker.md"
REVIEWER_DOC="$REPO/agents/dev/ht-reviewer.md"
ROLE_PLANNER="$REPO/templates/agents/ROLE-planner.md"
ROLE_WORKER="$REPO/templates/agents/ROLE-worker.md"
ROLE_REVIEWER="$REPO/templates/agents/ROLE-reviewer.md"
OA_PLANNER="$REPO/templates/opencode-agents/ROLE-planner.md"
OA_WORKER="$REPO/templates/opencode-agents/ROLE-worker.md"
OA_REVIEWER="$REPO/templates/opencode-agents/ROLE-reviewer.md"
FILES=("$AGENTS_DOC" "$TPL_AGENTS" "$PLANNER_DOC" "$WORKER_DOC" "$REVIEWER_DOC" "$ROLE_PLANNER" "$ROLE_WORKER" "$ROLE_REVIEWER" "$OA_PLANNER" "$OA_WORKER" "$OA_REVIEWER")
TIER_MARK='**테스트 티어링 (Fast Loop 원칙)**'

echo "== 1) 대상 11파일 존재 =="
for f in "${FILES[@]}"; do
  if [[ -f "$f" ]]; then ok "contract_doc_존재: ${f#$REPO/}"; else bad "contract_doc_존재: ${f#$REPO/}"; fi
done

echo "== 2) 계약 A — planner 인수 체크리스트 앵커 =="
for f in "$PLANNER_DOC" "$ROLE_PLANNER"; do
  [[ -f "$f" ]] || continue
  T="$(cat "$f")"
  assert_contains "$T" '#### 5. 인수 체크리스트 (Acceptance Checklist — 필수)' "contractA_소절: ${f#$REPO/}"
  assert_contains "$T" 'AC-1: <기계 검증 가능한 통과 기준' "contractA_AC1: ${f#$REPO/}"
  assert_contains "$T" '검증 없는 단정 금지' "contractA_단정금지: ${f#$REPO/}"
  assert_contains "$T" '인수 체크리스트 필수' "contractA_행동원칙: ${f#$REPO/}"
  assert_contains "$T" '합격 기준 1순위로 소비' "contractA_소비주체: ${f#$REPO/}"
  assert_contains "$T" '(또는 {{PREFIX}}-worker)' "contractA_병기: ${f#$REPO/}"
done
assert_contains "$(cat "$OA_PLANNER" 2>/dev/null)" '계약 A — `docs/specs/contract-guardrail-spec.md`' "contractA_런타임thin: ROLE-planner.md"

echo "== 3) 계약 B — worker Fail-Stop 앵커 =="
for f in "$WORKER_DOC" "$ROLE_WORKER"; do
  [[ -f "$f" ]] || continue
  T="$(cat "$f")"
  assert_contains "$T" '### 2.4 Fail-Stop (재시도 예산 — 필수)' "contractB_소절: ${f#$REPO/}"
  assert_contains "$T" '동일 원인 2회 실패 = 재시도 예산 소진' "contractB_예산소진: ${f#$REPO/}"
  assert_contains "$T" '**정책 차단의 2분류**' "contractB_2분류: ${f#$REPO/}"
  assert_contains "$T" '**설정 deny 또는 명시적 Reject**' "contractB_deny: ${f#$REPO/}"
  assert_contains "$T" '**승인 대기 ask 팝업**' "contractB_ask대기: ${f#$REPO/}"
  assert_contains "$T" '동일 팝업이 2회 연속 미해소' "contractB_팝업미해소: ${f#$REPO/}"
  assert_contains "$T" '티어링과의 경계' "contractB_티어경계: ${f#$REPO/}"
  assert_contains "$T" '[FAIL-STOP]' "contractB_보고표식: ${f#$REPO/}"
done
assert_contains "$(cat "$OA_WORKER" 2>/dev/null)" '**Fail-Stop**' "contractB_런타임thin: ROLE-worker.md"
assert_contains "$(cat "$OA_WORKER" 2>/dev/null)" 'ask 팝업' "contractB_런타임ask: ROLE-worker.md"
assert_contains "$(cat "$OA_WORKER" 2>/dev/null)" '[FAIL-STOP]' "contractB_런타임표식: ROLE-worker.md"

echo "== 4) 계약 C — reviewer 한정 검증·라운드 캡 앵커 =="
for f in "$REVIEWER_DOC" "$ROLE_REVIEWER"; do
  [[ -f "$f" ]] || continue
  T="$(cat "$f")"
  assert_contains "$T" '## 2-3. 계약 기준 한정 검증 및 라운드 캡 (Contract-Bounded Verification)' "contractC_소절: ${f#$REPO/}"
  assert_contains "$T" '체크리스트 대조 우선' "contractC_대조우선: ${f#$REPO/}"
  assert_contains "$T" '**라운드 캡 (정밀도류 한정)**' "contractC_캡: ${f#$REPO/}"
  assert_contains "$T" '**캡 예외**' "contractC_캡예외: ${f#$REPO/}"
  assert_contains "$T" '**축소 금지**' "contractC_축소금지: ${f#$REPO/}"
done
assert_contains "$(cat "$OA_REVIEWER" 2>/dev/null)" '**계약 기준 한정 검증**' "contractC_런타임thin: ROLE-reviewer.md"

echo "== 5) 파이프라인 계약 소절 존재 + AGENTS.md↔templates/dev/AGENTS.md 동일성(md5) =="
HASHES=()
for f in "$AGENTS_DOC" "$TPL_AGENTS"; do
  [[ -f "$f" ]] || continue
  T="$(cat "$f")"
  assert_contains "$T" '### 1.2 📋 계약 기반 가드레일 (Contract Guardrails — 파이프라인 3계약)' "contractP_소절: ${f#$REPO/}"
  assert_contains "$T" '**계약 A — 인수 체크리스트 (Acceptance Checklist)**' "contractP_A: ${f#$REPO/}"
  assert_contains "$T" '**계약 B — worker Fail-Stop**' "contractP_B: ${f#$REPO/}"
  assert_contains "$T" '**계약 C — reviewer 계약 기준 한정 검증 및 라운드 캡**' "contractP_C: ${f#$REPO/}"
  SEC="$(sed -n '/^### 1\.2 /,$p' "$f")"
  HASHES+=("$(printf '%s' "$SEC" | md5sum | awk '{print $1}')")
  if [[ -n "$SEC" ]]; then ok "contractP_소절추출: ${f#$REPO/}"; else bad "contractP_소절추출: ${f#$REPO/}"; fi
done
assert_equal "${HASHES[1]:-x}" "${HASHES[0]:-y}" "contractP_소절_동일성(AGENTS.md↔templates/dev)"

echo "== 6) 음성 검증 — 티어링 중복 없음 / 구 고지형식 재도입 없음 =="
assert_equal "$(grep -cF "$TIER_MARK" "$AGENTS_DOC" 2>/dev/null)" "1" "neg_티어문구_중복없음: AGENTS.md"
assert_equal "$(grep -cF "$TIER_MARK" "$WORKER_DOC" 2>/dev/null)" "1" "neg_티어문구_중복없음: ht-worker.md"
assert_equal "$(grep -cF "$TIER_MARK" "$REVIEWER_DOC" 2>/dev/null)" "1" "neg_티어문구_중복없음: ht-reviewer.md"
assert_equal "$(grep -cF "$TIER_MARK" "$PLANNER_DOC" 2>/dev/null)" "0" "neg_티어문구_미도입: ht-planner.md"
assert_equal "$(grep -cF '[FAIL-STOP]' "$AGENTS_DOC" 2>/dev/null)" "1" "neg_FAILSTOP_정의1곳: AGENTS.md"
for f in "${FILES[@]}"; do
  [[ -f "$f" ]] || continue
  T="$(cat "$f")"
  assert_not_contains "$T" '[full-regression] 결과를 고지' "neg_구고지_삭제: ${f#$REPO/}"
  assert_not_contains "$T" '[full-regression] pytest -q' "neg_구고지2_삭제: ${f#$REPO/}"
done

echo "-----------------------------"
printf 'RESULT: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
