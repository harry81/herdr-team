# prefix 사전 검증 및 오류 명시화 명세

- 이슈: https://github.com/harry81/herdr-team/issues/3
- 대상: `bin/herdr-team`
- 범위: (1) prefix 사전 검증, (2) 자동 추출 prefix 정규화 + 로그, (3) 명시적 오류 메시지
- 범위 외(후속 이슈): `herdr agent start` 호출부 `start_agent()` 단일화 및 herdr `.error.code` 분류 노출

---

## 1. 배경

`herdr-team 3dp` 실행 시 `herdr agent start 3dp-<role>`가 `invalid_agent_name`으로 실패했다.

### 1.1 herdr 에이전트 이름 규칙 (실측)

`herdr agent start <NAME> --kind claude --pane __nonexistent_pane__`로 측정. 이름 검증이 pane 조회보다 먼저 수행되므로 부작용 없음.

| NAME | 결과 |
|------|------|
| `dp3-planner`, `a-b_c`, `x`, `ab-`, `a--b` | 통과 (`agent_pane_not_found`) |
| `3dp-planner`, `A-b`, `a.b`, `ab cd`, `-ab` | `invalid_agent_name` |

herdr 메시지: `agent name must start with a lowercase letter and contain only lowercase letters, digits, '-' or '_' (1-32 characters)`

→ 정규식: `^[a-z][a-z0-9_-]{0,31}$`. 오류 JSON은 stderr, 종료코드 1.

### 1.2 현재 결함

| # | 위치 | 결함 |
|---|------|------|
| D1 | `:715-716` | 위생 처리가 소문자화·문자 치환(`tr -cs 'a-z0-9-' '-'`)·앞뒤 `-` 제거만 수행. 첫 글자 문자 여부·길이 미검증 |
| D2 | `auto_prefix` (`:683`) | 숫자 시작 prefix 생성 가능 (폴더 `3d-printer` → `3dp`) |
| D3 | 시작 루프 (`:2220~`) | 검증 실패가 템플릿 쓰기·pane split·watcher·opencode 세션 발급 이후에 발생 → 잔여물 |
| D4 | `run()` + `agent.err.start_fail` | 원본 JSON + `command failed` + `failed/timed out ... re-run` 출력 → 재시도 불가 오류를 일시 장애처럼 안내 (본 명세는 사전 차단으로 해소, 호출부 분류는 후속) |

---

## 2. 설계

### 2.1 단일 규칙 함수

```bash
# herdr agent name 규칙(1.1)과 동일. 모든 이름 검증의 단일 진실 원천.
valid_agent_name() { [[ "$1" =~ ^[a-z][a-z0-9_-]{0,31}$ ]]; }
HT_AGENT_NAME_MAX=32
```

### 2.2 검증 2단계 (부작용 이전)

**단계 A — 형식 검증** (`:716` 위생 처리 직후, 기존 빈 값 검사 대체·확장)

- 빈 값 → 기존 `parse.prefix.invalid` 유지.
- 첫 글자가 `[a-z]`가 아님 → `parse.prefix.leading` 오류, `exit 2`.

**단계 B — 전체 이름 검증** (ROLES 확정 직후, `:967` `roles.err.empty` 검사 다음)

- 대상: `role_agent "$r"`(ROLES 전체) + `${PREFIX}-pm`.
- 하나라도 `valid_agent_name` 실패 → 가장 긴 위반 이름을 보고하는 `parse.prefix.too_long` 오류, `exit 2`.
- 허용 최대 prefix 길이 = `32 - 1 - max(len(role))` (pm 포함). dev 프리셋 기준 `orchestrator`(12자) → 19자.

**배치 불변식**: 단계 A·B는 다음 어떤 동작보다도 먼저 실행된다.

- 템플릿/`agents/<prefix>-*.md`/`.opencode/agents/*` 쓰기, AGENTS.md writeback
- `.gitignore` 등록, 권한 병합
- `herdr pane split/rename`, watcher 기동, opencode 세션 발급, `herdr agent start`

`--dry-run`, `--templates-only` 모드에서도 동일하게 실행·실패한다.

### 2.3 직접 입력 vs 자동 추출

| 출처 | 처리 |
|------|------|
| 직접 입력 (`PREFIX_ARG` 비어있지 않음) | 기존 위생 처리(소문자화·치환)는 유지하되 **첫 글자/길이 위반은 자동 수정하지 않고 거부**. 추천값을 오류에 포함 |
| 자동 추출 (`auto_prefix`) | **항상 유효값을 산출**. 위반 시 정규화 후 로그로 변환 내역 노출 |

**자동 추출 정규화 규칙** (`auto_prefix` 결과에 적용, 단계 A 이전):

1. 선행 비문자(`[^a-z]`) 제거: `3dp` → `dp`.
2. 결과 길이 < 2 → `tm` (기존 폴백과 동일).
3. 원값과 달라졌으면 로그 1줄: `msg log.prefix.auto_normalized <원값> <결과>` (stdout, `log()` 경유).

자동 추출은 최대 4자이므로 단계 B 길이 위반은 발생하지 않는다(그래도 단계 B는 동일 적용).

**직접 입력 추천값 규칙**:

- 선행 위반: 선행 숫자 묶음을 뒤로 이동 (`3dp` → `dp3`, `42ab` → `ab42`). 문자가 하나도 없으면 (`123`) 추천값 대신 예시 `myproj` 제시.
- 길이 위반: 허용 최대 길이로 절단한 값(끝 `-` 제거).

### 2.4 메시지 키 (MSG_KEYS 등록, 영문 `msg` 테이블 기존 형식)

| 키 | 출력 (stderr, `$2..`) |
|----|------|
| `parse.prefix.leading` | `error: invalid prefix '%s': must start with a lowercase letter (a-z)` |
| `parse.prefix.too_long` | `error: prefix '%s' too long: agent name '%s' is %s chars (max 32)` |
| `parse.prefix.rule` | `  rule: agent names are <prefix>-<role> and must match ^[a-z][a-z0-9_-]{0,31}$ (herdr)` |
| `parse.prefix.try` | `  try : herdr-team %s` |
| `parse.prefix.try_len` | `  try : a prefix of %s chars or fewer for preset '%s' (e.g. %s)` |
| `log.prefix.auto_normalized` | `prefix auto: %s -> %s (agent names must start with a letter)` |

`parse.prefix.leading`/`too_long`의 `%s`(입력값)는 **사용자 원입력**(`PREFIX_ARG`)을 표시한다. 위생 처리로 값이 바뀐 경우 원입력과 위생 처리값을 함께 보이도록 `'%s' (normalized: '%s')` 형태 허용.

출력 예:

```
error: invalid prefix '3dp': must start with a lowercase letter (a-z)
  rule: agent names are <prefix>-<role> and must match ^[a-z][a-z0-9_-]{0,31}$ (herdr)
  try : herdr-team dp3
```

### 2.5 비변경 사항

- 기존 위생 처리의 `_` → `-` 치환은 유지(별도 판단 사항, 본 범위 외).
- `herdr agent start` 실패 처리·메시지(`agent.err.start_fail`)는 변경하지 않음(후속).
- 유효 prefix의 기존 동작·출력은 변하지 않음(자동 정규화가 일어나지 않은 경우 신규 로그 없음).

---

## 3. 인수 체크리스트 (Acceptance Checklist)

테스트 파일: `tests/test_prefix_validation.sh` (신규). herdr·opencode는 PATH 선두 stub으로 대체하고 호출 인자를 파일에 기록한다(기존 `tests/test_pm_auto_agent.sh` stub 패턴 준용). 각 케이스는 임시 git 저장소(`mktemp -d`)를 CWD로 사용한다.

- [ ] **AC-01** `herdr-team 3dp --preset dev --kind claude` (실행 모드, stub herdr) → 종료코드 `2`.
- [ ] **AC-02** AC-01에서 stub 기록에 `agent start`, `pane split`, `pane rename` 호출이 0회, opencode 세션 요청 0회.
- [ ] **AC-03** AC-01 후 CWD에 `agents/3dp-*.md`, `.opencode/agents/3dp-*.md`, `.herdr-team/watcher.pid`가 존재하지 않고, AGENTS.md가 생성·변경되지 않음(사전 존재 시 해시 동일).
- [ ] **AC-04** AC-01 stderr에 `invalid prefix '3dp'`, `^[a-z][a-z0-9_-]{0,31}$`, `herdr-team dp3`가 모두 포함.
- [ ] **AC-05** `--dry-run` 및 `--templates-only` 각각에서 `3dp` → 종료코드 `2`, AC-03의 파일 미생성 동일.
- [ ] **AC-06** 추천값: `42ab` → stderr에 `herdr-team ab42`; `123` → 종료코드 `2`, stderr에 `myproj`.
- [ ] **AC-07** `dp3`, `a-b`, `x` → 단계 A·B 통과(`--dry-run` 종료코드 `0`), stdout 계획에 `herdr agent start dp3-planner` 등 포함.
- [ ] **AC-08** dev 프리셋에서 19자 prefix(`abcdefghijklmnopqrs`) → `--dry-run` 종료코드 `0`; 20자(`abcdefghijklmnopqrst`) → 종료코드 `2`, stderr에 `too long`, `abcdefghijklmnopqrst-orchestrator`, `33`, `19` 포함.
- [ ] **AC-09** 단계 B는 실제 ROLES 기준: orchestrator 없는 프리셋(존재 시)에서 허용 최대 길이가 그 프리셋의 최장 역할로 계산됨(최장 역할 길이 L에 대해 `31-L`자 통과, `32-L`자 실패). 해당 프리셋이 없으면 `--role-model`과 무관하게 dev만 검증하고 본 항목은 N/A 기록.
- [ ] **AC-10** 자동 추출: git 저장소 디렉터리명 `3d-printer`에서 prefix 없이 `--dry-run` → 종료코드 `0`, stdout에 `prefix auto: 3dp -> dp` 로그, 계획에 `dp-planner` 포함, `3dp-` 문자열 없음.
- [ ] **AC-11** 자동 추출 폴백: 디렉터리명 `9` → prefix `tm`, 정규화 로그 출력.
- [ ] **AC-12** 자동 추출 무변환(디렉터리명 `herdr-team` → `ht`)은 `prefix auto:` 로그 미출력, 기존 출력 불변.
- [ ] **AC-13** 신규 키 6종이 `MSG_KEYS`에 등록되고 `tests/test_tui_i18n.sh` PASS.
- [ ] **AC-14** 기존 회귀: `tests/test_preset.sh`, `tests/test_pm_auto_agent.sh`, `tests/test_safe_onboarding.sh`, `tests/test_templates_only.sh` PASS (T2 scoped, `scripts/testmap.sh` 매핑 기준).

## 4. 태스크 분해

1. (Red) `tests/test_prefix_validation.sh` 작성 — AC-01~AC-12.
2. `valid_agent_name()` + 단계 A 구현, 신규 msg 키 추가 (AC-01~07, 13).
3. 단계 B(ROLES 확정 후) 구현 (AC-08, 09).
4. `auto_prefix` 정규화 + 로그 (AC-10~12).
5. 단계 A·B 위치가 모든 부작용 이전인지 확인 (AC-02, 03, 05).
6. T2 scoped 회귀 (AC-14). blast radius는 `bin/herdr-team` → `docs/specs/test-tiering-spec.md` 규칙에 따름.
