# 명세: 계약 기반 가드레일 표준화 (contract-guardrail-spec)

- 근거: `docs/specs/multi-planner-role-architecture.md` 1단계 조치(대안 1 작업 계약 + 계약화 병합 단계 = 구 대안 2·3)
- 적용 대상: `AGENTS.md`, `agents/dev/ht-planner.md`, `agents/dev/ht-worker.md`, `agents/dev/ht-reviewer.md` + §4 판정에 따른 템플릿 정본 7개
- 상태: 명세 전용 — **이번 작업에서 코드·AGENTS.md는 수정하지 않는다** (구현은 ht-worker, 검증은 ht-reviewer)

---

## 1. 계약 3종 정의

| 계약 | 내용 | 사례 근거 (배경 보고서) |
|------|------|------------------------|
| **A — 인수 체크리스트** | planner가 모든 명세에 기계 검증 가능한 통과 기준 체크리스트를 필수 포함. worker는 Red 소재로, reviewer는 합격 기준 1순위로 소비 | 사례 1(검증 없는 스키마 단정), 사례 3(합격 기준 부재로 리뷰 3라운드) |
| **B — worker Fail-Stop** | 동일 원인 2회 실패 = 재시도 예산 소진 → 즉시 중단 + 오케스트레이터 보고 | 사례 2(정책 차단 명령 반복 시도, 컨텍스트 186K) |
| **C — 계약 기준 한정 검증·라운드 캡** | reviewer는 체크리스트 대조 우선, 정밀도류 신규 지적은 1회 병합 후 마지막 라운드 캡, 사실 오류·회귀는 캡 예외 | 사례 3 |

## 2. 삽입 위치와 문안

### 2.1 계약 A — planner 측

**파일 1: `agents/dev/ht-planner.md` / 파일 2: `templates/agents/ROLE-planner.md`** (`{{PREFIX}}` 치환 제외 동일 문안)
- 위치 1: §3 "작업 산출물 형식"의 코드 블록 내, `#### 4. 주의사항 & 엣지 케이스` 항목 **다음**에 추가:

```markdown
#### 5. 인수 체크리스트 (Acceptance Checklist — 필수)
- [ ] AC-1: <기계 검증 가능한 통과 기준 — 명령·파일 경로·grep 패턴 우선>
- [ ] AC-2: <...>
- 외부 스키마·API·수치를 단정한 명제는 반드시 검증 항목으로 전환한다. 검증 없는 단정 금지.
```

- 위치 2: §4 "행동 원칙" 목록 **끝**에 추가:

```markdown
- **인수 체크리스트 필수**: 모든 명세는 통과 기준 체크리스트(§3 §5)를 반드시 포함한다. `ht-worker`(또는 {{PREFIX}}-worker)는 이를 TDD Red 소재로, `ht-reviewer`({{PREFIX}}-reviewer)는 합격 기준 1순위로 소비한다. 체크리스트 없는 명세는 완성 명세가 아니다.
```

> 복사 원칙 주석: 위 역할 명 병기(`ht-worker`(또는 {{PREFIX}}-worker), `ht-reviewer`({{PREFIX}}-reviewer))는 복사 대상에 맞게 그대로 유지한다 — `agents/dev/ht-planner.md`에는 `ht-worker`·`ht-reviewer` 고정형, `templates/agents/ROLE-planner.md`에는 {{PREFIX}} 치환형으로 기입하며, 임의 축약·병기 삭제·단일 형식 통일은 금지한다.

**파일 3: `templates/opencode-agents/ROLE-planner.md`** (thin runtime 파일) — "## 필수 규칙" 목록 **끝**에 1줄 추가:

```markdown
- 명세에는 **인수 체크리스트**(통과 기준, 기계 검증 가능 항목)가 반드시 포함되어야 한다. 체크리스트 없이 명세를 닫지 않는다 (계약 A — `docs/specs/contract-guardrail-spec.md`).
```

### 2.2 계약 B — worker 측

**파일 4: `agents/dev/ht-worker.md` / 파일 5: `templates/agents/ROLE-worker.md`**
- 위치: §2.3 "공통" 블록 **직후, `## 3. 주요 업무 절차` 직전**에 새 소절 추가:

```markdown
### 2.4 Fail-Stop (재시도 예산 — 필수)

1. **동일 원인 2회 실패 = 재시도 예산 소진**: 같은 명령·같은 실패 서명(동일 오류 메시지·동일 테스트 실패)으로 2회 실패하면 재시도하지 않고 즉시 중단한다.
2. **중단 보고**: `[FAIL-STOP]` 보고에 실패 원인, 시도 로그 발췌, 재개 조건(명세 수정 필요/환경 문제/권한 필요 등)을 포함해 Orchestrator({{PREFIX}} 체제의 중재 주체)에 전달한다.
3. **정책 차단의 2분류**:
   - **설정 deny 또는 명시적 Reject**: 정책이 거부한 명령은 재시도하지 않고 1회째에서 즉시 `[FAIL-STOP]` 중단·보고한다.
   - **승인 대기 ask 팝업**: 차단이 아니라 정상 승인 흐름이므로 htw(자동승인) 또는 사용자 승인을 기다린다. 단, 동일 팝업이 2회 연속 미해소되거나 규정 대기 시간을 초과하면 `[FAIL-STOP]` 보고 후 중단한다.
4. **티어링과의 경계**: T2 실패 시 "수정 후 재실행 1회"(§2.1 티어링)는 원인이 변경된 재시도이므로 본 계약 예산과 별개다. 재실패 시 T3 승격 규칙은 그대로 유지된다.
```

**파일 6: `templates/opencode-agents/ROLE-worker.md`** — "## 필수 규칙" 목록 **끝**에 1줄 추가:

```markdown
- **Fail-Stop**: 동일 원인으로 2회 실패하면 재시도를 중단하고 `[FAIL-STOP]`(원인·로그·재개 조건) 보고한다. 권한 정책 차단 명령은 재시도 금지 — 1회째에 중단 보고한다.
```

### 2.3 계약 C — reviewer 측

**파일 7: `agents/dev/ht-reviewer.md` / 파일 8: `templates/agents/ROLE-reviewer.md`**
- 위치: §2-2 "산출물 유형별 검증 기준" **직후, `## 3. 판정 및 피드백 형식` 직전**에 새 소절 추가:

```markdown
## 2-3. 계약 기준 한정 검증 및 라운드 캡 (Contract-Bounded Verification)

1. **체크리스트 대조 우선**: 명세의 인수 체크리스트(계약 A)가 합격 판정의 1순위 기준이다. `[APPROVE]`는 체크리스트 전 항목 통과 **+** §2-1 실행 검증 로그 첨부가 모두 충족될 때만 유효하다.
2. **라운드 캡 (정밀도류 한정)**: 문서 정밀도·표기·인용 위치 같은 신규 지적은 **1회 병합 후 마지막 라운드**로 캡한다 — 캡 라운드에서 지적을 모아 한 번에 전달한다.
3. **캡 예외**: 사실 오류(잘못된 근거·거짓 단정)와 회귀(테스트 실패·동작 파손)는 캡과 무관하게 몇 라운드든 즉시 `[REQUEST CHANGES]` 반송한다.
4. **축소 금지**: 본 캡은 §2-1 실행 검증 의무, §2-2 유형별 검증, 즉시 반송 의무를 축소·우회하지 않는다. `[APPROVE]` 조건(실행 커맨드·로그 첨부)은 동일하게 유지된다.
```

**파일 9: `templates/opencode-agents/ROLE-reviewer.md`** — 규칙 목록 **끝**에 1줄 추가:

```markdown
- **계약 기준 한정 검증**: 명세 인수 체크리스트 대조가 합격 기준 1순위다. 정밀도·표기류 신규 지적은 1회 병합 후 마지막 라운드로 캡하되, 사실 오류·회귀는 캡 예외로 즉시 반송한다. 실행 검증 의무와 즉시 반송 의무는 축소되지 않는다.
```

### 2.4 파이프라인 정본 — AGENTS.md 측

**파일 10: `AGENTS.md` / 파일 11: `templates/dev/AGENTS.md`** (두 파일은 73행으로 동일 구조 — §1.1 항목 5가 마지막 내용 행)
- 위치: §1.1 항목 5 **직후(파일 끝)**에 새 소절 추가:

```markdown
### 1.2 📋 계약 기반 가드레일 (Contract Guardrails — 파이프라인 3계약)

> 정본: `docs/specs/contract-guardrail-spec.md`. 아래 3계약은 모든 태스크 지시·명세·검증에 적용된다.

1. **계약 A — 인수 체크리스트 (Acceptance Checklist)**: `ht-planner`({{PREFIX}}-planner)는 모든 명세에 기계 검증 가능한 통과 기준 체크리스트를 필수로 포함한다. 외부 스키마·API·수치 단정은 검증 항목으로 전환한다(검증 없는 단정 금지). `ht-worker`는 체크리스트를 TDD Red 소재로 소비하고, `ht-reviewer`는 합격 기준 1순위로 대조한다.
2. **계약 B — worker Fail-Stop**: `ht-worker`는 동일 원인으로 2회 실패하면 재시도 예산이 소진된 것으로 보고 즉시 중단하고, 원인·시도 로그·재개 조건을 `[FAIL-STOP]` 보고로 오케스트레이터에 전달한다. 권한 정책 차단 명령은 재시도 금지(1회째 중단).
3. **계약 C — reviewer 계약 기준 한정 검증 및 라운드 캡**: `ht-reviewer`는 명세 인수 체크리스트 대조를 우선한다. 정밀도·문서 표기류 신규 지적은 1회 병합 후 마지막 라운드로 캡한다. 사실 오류·회귀 발견은 캡 예외로 몇 라운드든 반송하며, 실행 검증 의무(§2-1)·즉시 반송 의무는 축소되지 않는다.
```

(단, `templates/dev/AGENTS.md`에는 `{{PREFIX}}` 치환 문구를 `ht-` 고정 문구로 유지한다 — 동 템플릿이 dev 프리셋 전용이며 `herdr-team {{PREFIX}}` 치환은 상위 레벨에서 수행되기 때문이다. root `AGENTS.md`는 `ht-` 고정으로 그대로 사용.)

## 3. 기존 규칙과의 충돌 검증 (요구사항 2)

| 기존 규칙 | 검증 결과 | 근거 |
|-----------|-----------|------|
| 120초 대기 상한 (§1.1-3) | **충돌 없음** — 계약은 herdr `--timeout` 대기 값에 손대지 않는다. Fail-Stop은 agent 내부 재시도 예산(횟수)이고, 대기 타임아웃은 오케스트레이터 CLI 파라미터로 별개 계층이다 | 계약 B 문안에 timeout 언급 없음 |
| T1/T2/T3 티어링 (§1.1-5) | **충돌 없음·명시적 경계 포함** — 계약 B 4항이 "T2 수정 후 재실행 1회는 원인 변경 재시도라 별개, 재실패 시 T3 승격 유지"를 명시. 티어링 단락 1줄도 수정하지 않음(§2의 삽입은 모두 새 블록) | 티어링 단락은 test_template_sync가 md5로 7위치 동일성 강제 — 손대면 회귀 |
| 역할별 쓰기 권한 (§1.1 scoped) | **충돌 없음** — 계약 A 산출물은 planner의 `docs/specs/*.md` 허용 범위 내. reviewer 기록은 리포트(임시 쓰기 허용)로 충분. 신규 쓰기 권한 요구 없음 | AGENTS.md §1.1 Scoped Permissions |
| reviewer 실행 검증 의무 (§2-1) | **축소 없음 — 계약 C 1·4항이 명시적으로 보존** — `[APPROVE]` 조건(실행 커맨드·로그 첨부) 동일 유지, 캡은 정밀도류에만 적용, 사실 오류·회귀는 캡 예외 | ht-reviewer.md §2-1 "정적 리뷰만으로 APPROVE 금지" |
| 즉시 반송 의무 (파이프라인 회귀) | **축소 없음** — 계약 C 3항이 캡 예외로 반송 유지 명시 | AGENTS.md 다이어그램 "REQUEST CHANGES 시 즉시 반송" |

## 4. 다위치 정본 동기화 판정 (요구사항 3)

**확인된 관례 (사실)**: `tests/test_template_sync.sh`는 티어링 문구를 **7위치**(`AGENTS.md`, `agents/dev/ht-worker.md`, `agents/dev/ht-reviewer.md`, `templates/agents/ROLE-{worker,reviewer}.md`, `templates/opencode-agents/ROLE-{worker,reviewer}.md`)에 대해 (a) 존재·문구 검증, (b) 문구 라인 md5 동일성 강제한다. §4b는 템플릿을 "시딩 원본"으로, `.opencode/agents/*`를 "런타임 생성물"로 구분하며, 과거(반송1) 시딩 경로 누락으로 구 조항이 런타임 pane에 잔존한 버그가 있었다.

**판정: 이번 범위에 템플릿 정본 7개를 포함한다.**

| 대상 | 판정 | 근거 |
|------|------|------|
| `templates/dev/AGENTS.md` | **포함** | root `AGENTS.md`의 dev 프리셋 시딩 원본(73행 동일 구조). 누락 시 다음 `herdr-team ht --preset dev` 생성물에서 계약 소멸 — 티어링(§5 diagram 잔재 검증)과 같은 위험 |
| `templates/agents/ROLE-{planner,worker,reviewer}.md` + `templates/opencode-agents/ROLE-{planner,worker,reviewer}.md` (6개) | **포함** | 계약 B·C는 pane 시스템 프롬프트 수준에서 강제되어야 의미가 있다. agents/dev 정본만 고치면 런타임 시딩 pane에는 계약이 없는 불일치 발생 — 반송1 버그와 동일한 실패 클래스. 검증 관례(7위치 md5)가 이미 존재해 확장 비용 낮음 |
| `templates/AGENTS.md` (제네릭 3인 PM 체제) | **후속** | 오케스트레이터 개념이 없는 PM 중재 모델 — 계약 문구의 중재 주체·역할 치환을 그대로 이식 불가. 재작성 필요, 별도 검토 |
| `templates/{biz,creator,pkm,research,mkt}/AGENTS.md`, `templates/pkm/agents/ROLE-*.md` 등 프리셋 변형 | **후속** | dev 계약이 각 프리셋의 권한 구조·파이프라인 형태와 정합한지 별도 검증 필요(예: biz는 worker 권한 구조가 다름). 문구 복사가 아니라 정합성 검증이 선행되어야 함 |

## 5. 검증 방법 (요구사항 4)

### 5.1 삽입 검증 grep (구현 직후 repo root에서 단독 실행)

```bash
grep -nF "인수 체크리스트 (Acceptance Checklist — 필수)" agents/dev/ht-planner.md templates/agents/ROLE-planner.md
grep -nF "인수 체크리스트 필수" agents/dev/ht-planner.md templates/agents/ROLE-planner.md
grep -nF "인수 체크리스트" templates/opencode-agents/ROLE-planner.md
grep -nF "Fail-Stop (재시도 예산 — 필수)" agents/dev/ht-worker.md templates/agents/ROLE-worker.md
grep -nF "Fail-Stop" templates/opencode-agents/ROLE-worker.md
grep -nF "계약 기준 한정 검증 및 라운드 캡" agents/dev/ht-reviewer.md templates/agents/ROLE-reviewer.md
grep -nF "계약 기준 한정 검증" templates/opencode-agents/ROLE-reviewer.md
grep -nF "캡 예외" agents/dev/ht-reviewer.md templates/agents/ROLE-reviewer.md
grep -nF "계약 기반 가드레일" AGENTS.md templates/dev/AGENTS.md
```

음성 검증(잔재·중복 방지):

```bash
grep -cF "테스트 티어링 (Fast Loop 원칙)" AGENTS.md agents/dev/ht-planner.md agents/dev/ht-worker.md agents/dev/ht-reviewer.md
# 기대: AGENTS.md/worker/reviewer = 1 (계약 삽입으로 중복 생성되면 회귀), planner = 0
grep -nF "[FAIL-STOP]" agents/dev/ht-worker.md templates/agents/ROLE-worker.md templates/opencode-agents/ROLE-worker.md
grep -cF "[FAIL-STOP]" AGENTS.md  # 기대: 1 (계약 B 정의 1곳)
```

### 5.2 회귀 테스트 목록

| 테스트 | 목적 | 기대 |
|--------|------|------|
| `bash tests/test_template_sync.sh` | 티어링 7위치 md5 동일성·구 조항 잔재 | **PASS 유지** — 계약 삽입은 새 블록이며 티어링 단락을 손대지 않는다. `grep -c` 기대값으로 계약 삽입이 티어링 단락을 중복 생성하지 않음을 검증 |
| `tests/test_contract_sync.sh` (**신규, ht-worker TDD 작성**) | 계약 A/B/C 앵커 문구가 §5.1 파일 집합에 존재하는지 — 티어링 검증을 모방한 정본 동시 반영 검증 | PASS. 구조: (1) 대상 11파일 존재, (2) 앵커 문구 존재, (3) `AGENTS.md`↔`templates/dev/AGENTS.md` 계약 소절 문구 동일성(md5), (4) 음성 검증(티어링 중복 없음, `[full-regression]` 재도입 없음) |
| `bash tests/test_watcher.sh`, `bash tests/test_watcher_start.sh` | 코드 회귀 — 본 명세는 문서·템플릿만 다루므로 영향 없음 | PASS 유지 (실행 불필요 — reviewer 판단용 대조군) |

### 5.3 적용 절차 요약 (ht-worker 지시용)

1. §2의 11개 파일에 계약 블록 삽입(순서 무관, 문안 전부 복사 — 임의 요약 금지).
2. `bash tests/test_template_sync.sh` → PASS 확인.
3. `tests/test_contract_sync.sh` 신규 작성(TDD Red: 앵커 문구 부재 실패 → 삽입 후 Green) → PASS.
4. `[T2 scoped] bash tests/test_template_sync.sh` 고지 형식으로 완료 보고.
