# TIL: 2026-12-14 prefix 사전 검증과 herdr agent name 규칙

## 1. 배경 및 문제 상황
- **증상**: `herdr-team 3dp` 실행 시 `herdr agent start 3dp-<role>`가 `invalid_agent_name`으로 실패.
- 실패 시점이 템플릿 쓰기·`agents/<prefix>-*.md` 생성·AGENTS.md writeback·`.gitignore` 등록·`pane split/rename`·watcher 기동·opencode 세션 발급 **이후**였기 때문에, 실행할 때마다 잔여물이 남고 재시도해도 같은 지점에서 다시 실패했다.
- 원본 JSON과 `command failed` / `re-run` 문구만 노출되어, 재시도로 풀 수 없는 오류가 일시 장애처럼 안내됐다.

## 2. 원인 분석 (Root Cause)
- **herdr 에이전트 이름 규칙 (실측)**: `herdr agent start <NAME> --kind claude --pane __nonexistent_pane__`로 측정(이름 검증이 pane 조회보다 먼저 수행되어 부작용 없음).
  - 통과: `dp3-planner`, `a-b_c`, `x`, `ab-`, `a--b` → `agent_pane_not_found`
  - 거부: `3dp-planner`, `A-b`, `a.b`, `ab cd`, `-ab` → `invalid_agent_name`
  - herdr 메시지: `agent name must start with a lowercase letter and contain only lowercase letters, digits, '-' or '_' (1-32 characters)`
  - → 정규식 `^[a-z][a-z0-9_-]{0,31}$`.
- **D1 (위생 처리)**: 소문자화·문자 치환(`tr -cs 'a-z0-9-' '-'`)·앞뒤 `-` 제거만 수행. 첫 글자 문자 여부·길이를 검증하지 않아 `3dp`, `-ab` 같은 값이 그대로 통과.
- **D2 (`auto_prefix`)**: 폴더 `3d-printer` → `3dp`처럼 숫자로 시작하는 prefix를 생성할 수 있었음(자동 추출 경로가 규칙을 위반).
- **D3 (검증 위치)**: 검증이 모든 부작용 뒤에 있었으므로 실패 시 잔여물이 남음.

## 3. 해결 방안 및 구현 내용
1. **단일 규칙 함수 (`bin/herdr-team`)**:
   - `HT_AGENT_NAME_MAX=32`, `valid_agent_name() { [[ "$1" =~ ^[a-z][a-z0-9_-]{0,31}$ ]]; }` — 모든 이름 검증의 단일 진실 원천.
2. **2단계 검증 + 배치 불변식**:
   - **단계 A(형식)**: 위생 처리 직후, 첫 글자가 `[a-z]`가 아니면 `parse.prefix.leading` + `exit 2`. 빈 값은 기존 `parse.prefix.invalid` 유지.
   - **단계 B(전체 이름)**: `ROLES` 확정 직후, `role_agent "$r"`(ROLES 전체) + `${PREFIX}-pm`을 검사하고 가장 긴 위반 이름을 보고(`parse.prefix.too_long`, `exit 2`). 허용 최대 prefix 길이 = `32 - 1 - max(len(role))` (dev 프리셋 `orchestrator`(12자) → 19자).
   - 두 단계는 템플릿/agents/`.opencode/agents` 쓰기, AGENTS.md writeback, gitignore 등록, 권한 병합, `pane split/rename`, watcher 기동, opencode 세션 발급, `agent start`보다 **먼저** 실행되며 `--dry-run`·`--templates-only`에서도 동일하게 차단한다.
3. **직접 입력 vs 자동 추출**:
   - 직접 입력: 기존 위생 처리는 유지하되 첫 글자/길이 위반은 자동 수정하지 않고 거부하고 추천값을 함께 제시(`3dp` → `herdr-team dp3`, `42ab` → `ab42`, 문자 없는 `123` → 예시 `myproj`).
   - `auto_prefix` 정규화: 선행 비문자(`[^a-z]`) 제거(`3dp` → `dp`) → 결과 2자 미만이면 `tm` → 원값과 달라졌으면 `prefix auto: <원값> -> <결과>` 1줄 로그. 무변환(`herdr-team` → `ht`)이면 로그 없음(기존 출력 불변).
4. **메시지 키 6종 추가**: `parse.prefix.leading`, `parse.prefix.too_long`, `parse.prefix.rule`, `parse.prefix.try`, `parse.prefix.try_len`, `log.prefix.auto_normalized` — `MSG_KEYS`와 `_msg_en` 양쪽 등록(키집합·키수·서식 미치환 검사 통과).
   - `log()` 정의가 prefix 블록보다 뒤에 있어 호출 불가였으므로 동일 1줄 정의를 prefix 검증 블록 앞으로 이동.

## 4. 검증 및 결과
- **T1** `bash tests/test_prefix_validation.sh` (신규, stub `herdr`/`opencode` + `mktemp -d` 임시 git 저장소): Red `PASS=20 FAIL=24` → Green `PASS=44 FAIL=0` (1.6s). AC-01~AC-12 전부 PASS, AC-09는 모든 프리셋에 `orchestrator`가 있어 명세대로 N/A 기록.
- **T2 scoped 회귀**: `test_preset.sh` 462, `test_pm_auto_agent.sh` 24, `test_safe_onboarding.sh` 131, `test_templates_only.sh` 22, `test_tui_i18n.sh` 365 — 전부 FAIL=0.
- **T3 full regression**: 23개 중 22개 PASS. `tests/test_tui_layout.sh`만 pre-existing 실패(HEAD 베이스라인에서도 동일, 본 변경과 무관).

## 5. 교훈 및 Best Practice
- 외부 CLI의 이름 규칙은 문서가 아니라 **실측으로 확정**하고(부작용 없는 probe 명령 활용), 그 규칙을 단일 함수로 두어 모든 검증 경로가 같은 진실을 참조하게 해야 한다.
- 검증은 "어디서" 하는지가 "무엇을" 검증하는지만큼 중요하다. 부작용 이전에 배치하지 않으면 실패 한 번에 잔여물이 쌓이고, 그 잔여물이 다음 실행의 원인 불명 오류가 된다.
- 사용자 입력과 자동 추출은 실패 정책이 달라야 한다. 직접 입력은 추천값과 함께 **거부**하고, 자동 추출은 **항상 유효값을 산출**한 뒤 변환 내역을 로그로 남겨 조용한 값 변형을 막는다.
- 오류 메시지에 규칙·추천값·허용 길이를 함께 노출하면 "재시도해도 안 되는 오류"를 한 번에 자가 수정 가능한 오류로 바꿀 수 있다.
