# planner 역할 기본 kind = `claude` + 프로젝트별 오버라이드

- **상태**: 완료(Done) — 구현 및 검증 완료 (2026-12-12)
- **선행 정본**: `docs/specs/role-model-config.md` (planner 모델을 세션 payload 로 지정하는 메커니즘의 근거)
- **대상 버전**: herdr-team `bin/herdr-team` (bash), herdr CLI, claude CLI (`--model` 지원)
- **범위**: `bin/herdr-team` 이 역할별 **실행 스펙(kind + model)** 을 결정하는 지점. 기본값 = planner 는 `claude`, 나머지 역할은 기존과 동일(전역 `--kind`, 모델 무지정). 프로젝트별 오버라이드 파일/CLI 옵션 신설.
- **비범위**: agent md frontmatter 개편(여전히 무효 — `role-model-config.md` E7~E9), 프리셋 목록/문구, 권한 시딩 정책 변경, claude 자체 설정·인증, 세션 누적/전환 정책.

---

## 변경 이력

| 날짜 | 변경 내용 | 비고 |
|---|---|---|
| 2026-12-12 | planner 기본 kind `agy` → `claude` 로 교체 | 전역 기본값만 변경; 프로젝트 로컬 `.herdr-team/roles.conf` 가 이미 `planner = claude` 인 저장소는 무변경 |
| 2026-11-xx | 초안 작성: planner 기본 kind `agy`, 역할별 오버라이드 계층 설계 | — |

---

## 1. 현재 설정 구조 조사 결과 (사실 — 이 저장소 실측)

### 1.1 planner 실행 kind 가 결정되는 단 하나의 지점

| # | 위치 | 사실 |
|---|---|---|
| F1 | `bin/herdr-team:~294` `role_runtime()` 기본 분기 | `role == "planner" && KIND == "opencode"` 이면 `spec="claude"`, 그 외 `spec="inherit"`. **planner kind 의 유일한 정본** |
| F2 | `bin/herdr-team:~1470-1498` `opencode_session_for()` | `role_model` 값을 `provider/model` 로 쪼개 `POST /api/session` payload 의 `model` 에 조건부 삽입(`m==""` 이면 키 생략). 성공 시 `sid` 반환 |
| F3 | `bin/herdr-team` 실 시작 루프 | `kind != opencode` 이면 `herdr agent start <agent> --kind <k> --pane P [-- --model <m>]`. **claude 는 opencode 가 아니므로 세션 없이 직접 기동** |
| F4 | `bin/herdr-team` dry-run 계획 루프 | 실 시작과 동일 분기. opencode 면 `SID_<ROLE>=$(…)` 계획 라인, 비-opencode 면 `--kind <k>` 직접 기동 라인 |
| F5 | `bin/herdr-team:~573` `ht_summary()` | 역할별 kind 편차(예: `planner=claude`)는 전역 kind 와 다를 때만 표기한다 |
| F6 | `templates/{dev,biz,creator,mkt,research}/preset.conf` | `ROLES=` 만 정의. **모델/kind 키 없음** |
| F7 | `bin/herdr-team` kind 해석 | `--kind` > `HERDR_TEAM_KIND` > TUI 메뉴 > `opencode`. **kind 는 전역 단일값** |
| F8 | `bin/herdr-team:56`, `is_known_kind` | `claude` 는 지원 kind 목록에 이미 포함. 별도 검증 불필요 |
| F9 | `.gitignore:2` | `.herdr-team/` 가 **gitignore 대상** → 이 디렉터리에 둔 프로젝트 설정은 로컬 전용(커밋 안 됨) |
| F10 | `bin/herdr-team` `preset_state_file()/active_preset()` | `.herdr-team/preset` 파일이 이미 프로젝트 로컬 상태 저장소로 쓰인다(동일 디렉터리 관례 존재) |
| F11 | `tests/test_agent_session.sh:127,138-143,154-158` (케이스 g/i) | `planner(agy)` 기준 하드 어서션. **기본값 변경 시 이 케이스들은 반드시 갱신 대상** — 2026-12-12 `claude` 기준으로 갱신 완료 |
| F12 | `tests/test_preset.sh:836,841-843` | `planner 기본 kind=agy` 어서션. **기본값 변경 시 갱신 대상** — 2026-12-12 `claude` 기준으로 갱신 완료 |
| F13 | `scripts/testmap.sh:36-37` | `bin/herdr-team` 변경 → 9개 스위트 매핑(T2 정의 근거) |
| F14 | `herdr agent start --help`(실측) | `--model` 플래그 **없음**. 모델은 `-- [AGENT_ARG]...` 로만 전달(예: `-- --model <id>`) |
| F15 | 이 저장소 `.herdr-team/roles.conf` | `planner = claude` 로 이미 설정 — 프로젝트 로컬 오버라이드가 존재하므로 전역 기본값 변경과 무관하게 이 저장소는 claude 로 기동 중 |

### 1.2 결론(변경 후)

> planner 의 실행 kind 는 `bin/herdr-team:~294` `role_runtime()` 의 기본 분기 한 곳에서만 결정된다.
> `claude` 는 이 저장소에서 **kind**(에이전트 엔진)이며 `opencode` 가 아니므로,
> 기본값이 `claude` 이면 opencode 세션을 생성하지 않고 `herdr agent start … --kind claude` 로 직접 기동한다.
> 프로젝트별 오버라이드는 `.herdr-team/roles.conf` 에 파일을 두는 것이 이 저장소 관례(F9·F10)와 일치하며, 기존 상태 파일을 건드리지 않는다.

---

## 2. 결정: 역할 실행 스펙(`kind[:model]`)과 우선순위 계층

### 2.1 값 문법 (단일 정본)

```
role_spec := <kind>                      # 예: claude          → kind=claude, 모델 인자 없음(엔진 기본 모델)
           | <kind>:<model>              # 예: claude:claude-opus-4-5
           | <provider>/<model>          # 레거시(현행) 문법 = opencode:<provider>/<model>
           | inherit                     # 전역 KIND 를 그대로 상속, 모델 무지정
```

- `kind` 는 `SUPPORTED_KINDS`(`bin/herdr-team:56`) 값만 허용. 위반 시 **즉시 실패(exit 2)**.
- `model` 은 `[A-Za-z0-9._/-]+` 만 허용(쉘/JSON 인젝션 차단).
- `:` 가 없고 `/` 가 있으면 `opencode:` 로 해석 → **현행 레거시 문자열과 100% 호환**(예: `opencode-go/deepseek-v4-pro`).
- `claude` 에서 모델 지정은 `herdr agent start … --kind claude … -- --model <model>`(F14).
  `opencode` 에서 모델 지정은 기존과 동일하게 **세션 payload `model`**(F2, `role-model-config.md` E4·E5).

### 2.2 우선순위 (높음 → 낮음, 역할별 독립 판정)

| 순위 | 계층 | 형식 | 비고 |
|---|---|---|---|
| P1 | 명령행 옵션 | `--role-model <role>=<spec>` (반복 가능), `--planner-model <spec>` (단축) | 같은 역할 중복 지정 시 **마지막 값 승리** |
| P2 | 프로젝트 오버라이드 파일 | `<cwd>/.herdr-team/roles.conf` 의 `<role> = <spec>` | 없는 역할만 다음 계층으로 폴백 |
| P3 | 내장 기본값 | planner: `claude` (단, 아래 §2.3 조건) / 그 외 역할: `inherit` | 코드 상수 1곳 (`bin/herdr-team:~294`) |

**병합 규칙**
- 병합은 **역할 단위 last-non-empty**: 역할마다 P1→P2→P3 순으로 "지정된 첫 값"을 채택한다. 계층 간 값 섞기(부분 병합) 없음.
- 파일에 없는 역할, 빈 값, 주석 라인은 "미지정"으로 간주하고 다음 계층으로 내려간다.
- 잘못된 값(미지원 kind/금지 문자)은 **폴백하지 않고 fail-fast**(exit 2 + 원인 1행). 조용한 기본값 복귀 금지.

### 2.3 기본값 규칙 (전역 kind 와의 충돌 해소)

- 전역 kind(`--kind`/`HERDR_TEAM_KIND`/TUI 선택)는 **base kind** 로 유지되고, `inherit` 역할이 이를 상속한다.
- planner 의 내장 기본값은 **base kind 가 `opencode` 일 때만 `claude`** 이고, 사용자가 다른 base kind 를 명시하면 planner 도 그 kind 를 상속한다.
  - 근거: `--kind codex` 사용자가 "팀 전체 codex" 를 기대하는 기존 계약(README `--kind` 설명, `tests/test_preset.sh:167-175`)을 깨지 않기 위함.
  - 정리 표:

| base kind | planner 기본 | 나머지 역할 |
|---|---|---|
| (미지정, 기본) `opencode` | `claude` | `opencode`, 모델 무지정 |
| `claude` | `claude` | `claude` |
| `codex` / `agy` / 그 외 | 해당 kind 상속 | 해당 kind |

- "claude 를 쓰지 않고 planner 만 opencode 모델 고정" 은 프로젝트 파일 1줄로 복원 가능(§6.2).

### 2.4 데이터 흐름 (변경 후)

```
herdr-team <prefix> --preset dev
  ├─ (1) 인자 파싱: --role-model/--planner-model 수집          ← 신규
  ├─ (2) base kind 해석 (기존 무변경)
  ├─ (3) 프로젝트 파일 로드: <cwd>/.herdr-team/roles.conf       ← 신규
  ├─ (4) 역할 루프마다 role_runtime <role>  → "kind model"
  │        ├─ kind != opencode : herdr agent start <agent> --kind <k> --pane P [-- --model <m>]
  │        └─ kind == opencode : sid=opencode_session_for(agent, model) → start … -- --session <sid>
  └─ (5) dry-run 은 동일 분기를 계획 라인으로만 출력(실행 0회)
```

---

## 3. 프로젝트별 오버라이드 — 스키마와 예시

### 3.1 파일

| 항목 | 값 |
|---|---|
| 경로 | `<cwd>/.herdr-team/roles.conf` (`<cwd>` = `--cwd` 또는 `$PWD`) |
| 형식 | `key = value` 한 줄씩. `#` 로 시작하는 줄과 빈 줄 무시. 선행/후행 공백 트림 |
| key | 역할명(`ROLES` 원소) — `planner`, `worker`, `reviewer`, `orchestrator`, `taskmanager`, `researcher`, `ops` |
| value | §2.1 `role_spec` (`claude`, `claude:<model>`, `<provider>/<model>`, `inherit`) |
| 없음/미지정 | 계층 P3 폴백(planner=`claude`, 나머지 `inherit`) |
| 알 수 없는 key | **fail-fast**(exit 2, 오타 방지). 단 `ROLES` 밖 역할(예: planner 가 없는 preset 의 `planner`)은 경고 1행 후 무시 |
| 파싱 방식 | `source`/`eval` 금지 — read 루프 + 정규식 검증(인젝션 차단) |

> `.herdr-team/` 는 gitignore 대상(F9)이라 커밋되지 않는다(기계 로컬 설정). 팀 공유가 필요하면 별도 후속(§9 OQ-4).

### 3.2 예시

```ini
# <cwd>/.herdr-team/roles.conf
# planner 를 claude 의 특정 모델로
planner = claude:claude-opus-4-5

# planner 를 agy 로 전환(기본값이 아닌 경우)
# planner = agy:gemini-4-neon-high

# worker/reviewer 는 opencode 의 특정 모델 고정
worker   = opencode:opencode-go/deepseek-v4-pro
reviewer = opencode-go/deepseek-v4-pro      # 레거시 문법도 동일 의미

# orchestrator 는 전역 kind 상속, 모델 무지정
orchestrator = inherit

# 관찰용(실행 안 함): 잘못된 kind 는 exit 2
# planner = badkind
```

CLI 등가:

```sh
# 파일 없이 1회성 오버라이드
./bin/herdr-team ht --preset dev --planner-model claude:claude-opus-4-5
./bin/herdr-team ht --preset dev --role-model planner=opencode:opencode-go/deepseek-v4-pro
```

---

## 4. 적용 지점 목록 (파일 / 함수 단위)

| # | 파일:함수(라인) | 변경 | 이유 |
|---|---|---|---|
| C1 | `bin/herdr-team` 전역 | `ROLE_SPEC_ARGS=()` 등 P1 입력 저장 변수 추가 | CLI 수집 |
| C2 | `bin/herdr-team` 인자 파싱 | `--role-model <role>=<spec>`, `--planner-model <spec>` 추가. 값 누락·형식 오류는 기존 `parse.opt.missing.*` 관례로 exit 2 | 옵션 진입점 |
| C3 | `bin/herdr-team` 메시지 카탈로그 | `parse.opt.missing.role_model`, `roles.err.spec.invalid`, `roles.err.conf.unknown_key`, `roles.warn.conf.out_of_preset` 키 추가(`_msg_en` 1곳) | 기존 출력 계약(단일 카탈로그) 준수 |
| C4 | `bin/herdr-team:~294` `role_runtime()` 기본 분기 | `spec="agy"` → `spec="claude"` (1행 변경) | **전역 기본값 변경의 유일한 코드 변경점** |
| C5 | `bin/herdr-team:~391,394` `usage()` | `planner=agy` → `planner=claude` 기본값 표기 갱신 (2행) | 사용자 계약 문서화 |
| C6 | `bin/herdr-team:~573` `ht_summary()` 주석 | `예: planner=agy` → `예: planner=claude` (주석 1행) | 코드 주석 일관성 |
| C7 | `bin/herdr-team` dry-run/실 시작 루프 | 역할별 `role_runtime` 분기: `kind != opencode` → `--kind <k>` 직접 기동, `kind == opencode` → 기존 세션 경로 | claude 는 opencode 가 아니므로 세션 불필요 |
| C8 | `tests/test_role_runtime.sh` | T1 스위트 전체: `agy` 기대값 → `claude` 기대값 갱신 | 기본값 계약 반영 |
| C9 | `tests/test_agent_session.sh:127,138-143,154-158` (케이스 g/i) | `--kind agy` → `--kind claude`, `opencode.log` 미생성 조건은 동일 | 기존 어서션이 새 계약과 모순 |
| C10 | `tests/test_preset.sh:836,841-843` | `kind=agy` → `kind=claude` 어서션 갱신, 주석 명세 참조 갱신 | 기존 어서션 갱신 |
| C11 | `README.md:~176,389,391-392` | `--kind agy` / `planner starts on agy` → `claude` | 사용자 문서 |
| C12 | `README.ko.md:~171,369-371` | `--kind agy` / `planner 기본 agy` → `claude` | 사용자 문서 |
| C13 | **무변경**: `templates/**`, `agents/**`, `.opencode/**`, `AGENTS.md`, `preset.conf`, `scripts/testmap.sh` | — | `preset.conf` 에 모델을 두면 복사본 staleness 문제(role-model-config §7.1). `bin/herdr-team` 단일 정본 유지 |

---

## 5. 인수 체크리스트 (기계 검증)

> 실행 위치: 저장소 루트. `BIN=./bin/herdr-team`. 모든 검증은 종료 코드/stdout 문자열로 판정한다.
> `--no-template` 을 사용해 템플릿 단계 부작용을 배제하고, 비-dry-run 검증은 `--cwd $(mktemp -d)` 로 저장소 오염을 막는다.
> 사전 조건: `jq`, `herdr`(stub 가능) 존재. AC-9·AC-10 은 `tests/test_agent_session.sh` 의 stub herdr/opencode 를 재사용한다.
> **주의**: 이 저장소 자체 `.herdr-team/roles.conf` 에 `planner = claude` 가 있으므로 `--cwd` 로 별도 임시 디렉터리를 사용할 것.

| AC | 시나리오 | 검증 명령 | 통과 기준 |
|---|---|---|---|
| AC-1 | 기본값: planner 는 claude | `D=$(mktemp -d) && OUT=$($BIN t --preset dev --dry-run --no-template --no-interactive --cwd "$D")` | `$OUT` 에 `t-planner --kind claude` 포함 |
| AC-2 | 기본값: planner 는 opencode 세션을 만들지 않음 | 위 `$OUT` | `SID_PLANNER` 문자열 **없음** (`grep -c 'SID_PLANNER'` = 0) |
| AC-3 | 기본값: 나머지 역할 불변 | 위 `$OUT` | `SID_ORCHESTRATOR`, `SID_WORKER`, `SID_REVIEWER` 각 1회 존재, 세 라인 모두 `-- --session` 포함 |
| AC-4 | 파일 오버라이드(claude 모델) | `d=$(mktemp -d) && mkdir -p "$d/.herdr-team" && printf 'planner = claude:claude-opus-4-5\n' > "$d/.herdr-team/roles.conf" && $BIN t --preset dev --cwd "$d" --dry-run --no-template --no-interactive` | planner 라인에 `--kind claude` 와 `-- --model claude-opus-4-5` 동시 포함 |
| AC-5 | 파일 오버라이드(opencode 모델) → 세션 payload 전달 | `d=$(mktemp -d) && mkdir -p "$d/.herdr-team" && printf 'planner = opencode:opencode-go/deepseek-v4-pro\n' > "$d/.herdr-team/roles.conf" && $BIN t --preset dev --cwd "$d" --dry-run --no-template --no-interactive` | `SID_PLANNER` 라인에 `model:{providerID:"opencode-go",id:"deepseek-v4-pro"}` 포함, planner start 라인은 `--kind opencode` + `-- --session "$SID_PLANNER"` |
| AC-6 | CLI 우선순위 | AC-5 의 `--cwd` 호출에 `--planner-model claude:claude-opus-4-5` 추가 | planner 가 `--kind claude` + `-- --model claude-opus-4-5` (파일 값 무시), `SID_PLANNER` 없음 |
| AC-7 | 레거시 문법 호환 | `printf 'planner = opencode-go/deepseek-v4-pro\n'` 로 AC-5 반복 | AC-5 와 동일 결과(`providerID`/`id` 분해 성공) |
| AC-8 | 잘못된 spec fail-fast | `printf 'planner = badkind\n'` 로 AC-5 반복 후 종료 코드 확인 | exit 2 + stderr 에 `badkind` 포함, pane 분할 계획 미출력 |
| AC-9 | 실모드: claude 기동 인자 | `tests/test_agent_session.sh` stub 재사용 케이스에서 `herdr.log` 확인 | `herdr.log` 의 `t-planner` 라인에 `--kind claude` 존재, `opencode.log` 에 `t-planner` 호출 **없음** |
| AC-10 | 실모드: 오버라이드 모델이 세션 payload 로 | 같은 stub 에서 `roles.conf` (= `planner = opencode:opencode-go/deepseek-v4-pro`) 로 실행 | `opencode.log` 의 `t-planner` 라인에 `"model":{"providerID":"opencode-go","id":"deepseek-v4-pro"}` 포함, `herdr.log` 에 `-- --session ses_fake` |
| AC-11 | base kind 우선(§2.3) | `D=$(mktemp -d) && $BIN t --preset dev --kind codex --dry-run --no-template --no-interactive --cwd "$D"` | 모든 역할(planner 포함) 라인이 `--kind codex`, `--kind claude` 없음, `SID_*` 계획 없음 |
| AC-12 | 비파괴 | `D=$(mktemp -d) && $BIN t --preset dev --no-start --dry-run --no-template --no-interactive --cwd "$D"` | 종료 0, `herdr agent start` 계획 라인 없음, `git status --short` 변화 없음 |

---

## 6. 하위 호환 & 마이그레이션

### 6.1 의도된 동작 변경 (1건)

- **planner 기본값이 `agy` → `claude` 로 변경된다.** 이는 요구사항 그 자체이므로 회귀가 아니라 계약 변경으로 취급한다(README/help 동시 갱신 = C5·C11·C12).
- `claude` 도 `agy` 와 마찬가지로 opencode 가 아니므로 opencode 세션을 생성하지 않는다는 성질은 동일하다.
- 그 외 모든 역할은 기본 동작 불변: `--kind` 전역값 상속, 모델 무지정(=프로젝트 opencode 기본 모델), 세션 payload 형태 동일.
- 이미 존재하는 pane/agent 는 `herdr agent list | grep -q` 로 start 가 생략되므로 **재실행만으로는 기존 planner 세션이 바뀌지 않는다**(`role-model-config.md` §6.2). 새 세션/팀 재기동 시 반영된다.

### 6.2 기존 동작(agy/opencode) 유지 처리

- **자동 마이그레이션 없음.** 대신 1줄 opt-out 을 문서화한다:

```ini
# <cwd>/.herdr-team/roles.conf — agy 로 되돌리기
planner = agy

# 또는 예전 opencode 모델 고정
planner = opencode:opencode-go/deepseek-v4-pro
```

- 파일이 없는 프로젝트: 별도 작업 없이 새 기본값(claude)을 받는다.
- 파일이 있는 프로젝트(`planner = claude` 포함 — 이 저장소 포함): 파일이 우선이므로 **재실행만으로 동작이 바뀌지 않는다**.
- 기존 `preset.conf`/`agents/**`/`.opencode/**`/`AGENTS.md` 를 읽거나 쓰지 않으므로 FORCE 재시딩·사용자 편집 보존 정책(R5)과 충돌하지 않는다.

### 6.3 프리셋 전환·prune

- 모델/스펙은 어떤 생성물에도 저장되지 않으므로 prune 대상/잔재가 없다(파일 1개, 사용자 소유).
- 역할명 기준 해석이라 dev→biz 전환 시 남은 `worker` 키는 정상 적용, `planner` 키는 경고 후 무시.

---

## 7. 테스트 계획

### 7.1 T1 — 단위 검증 (`tests/test_role_runtime.sh`, CLI/dry-run 만 사용)

| ID | 검증 | 방법 |
|---|---|---|
| T1-a | spec 파싱 4형태 | `claude`, `claude:m`, `opencode:p/m`, `p/m`, `inherit` 각각 dry-run 출력 확인 |
| T1-b | 우선순위 P1>P2>P3 | 파일 값 + CLI 값 동시 지정 → CLI 승리 |
| T1-c | 역할 독립성 | 파일에 worker 만 지정 → planner 는 여전히 claude, worker 만 변경 |
| T1-d | 검증 실패 | 미지원 kind / 공백 포함 값 / `;`·`$`·백틱 포함 값 → exit 2, 실행 계획 0줄 |
| T1-e | 파일 부재 | `.herdr-team/roles.conf` 없음 → 무경고, 기본값 동작 |
| T1-f | 레거시 문법 | `opencode-go/deepseek-v4-pro` = `opencode:…` 와 동일 출력 |
| T1-g | base kind 규칙(§2.3) | `--kind codex` / `--kind agy` / 미지정 3케이스 표 일치 |

실행: `bash tests/test_role_runtime.sh` (목표 5초 이내, 네트워크·실제 herdr 불필요 — dry-run 만 사용).

### 7.2 T2 — 범위 회귀 (worker 실행, 태스크 완료 시 1회)

`scripts/testmap.sh` 가 `bin/herdr-team` 변경에 매핑하는 스위트(F13)를 그대로 사용한다:

```sh
. scripts/testmap.sh >/dev/null 2>&1 || true
SUITES="$(scripts/testmap.sh --mode json | jq -r '.suites[]')"   # bin/herdr-team 매핑분
for s in $SUITES; do bash "$s" || exit 1; done
```

기대: 기존 스위트 전부 PASS. **C8~C10 에서 갱신한 테스트들은 새 계약(planner=claude) 기준으로 PASS**.
`bin/herdr-team` 은 core 경로(`scripts/testmap.sh:77`)이므로 push/CI 노드에서 T3 승격 대상이다(worker 는 T2까지만).

### 7.3 T3 — (push/CI 노드) 전체 스위트 1회, reviewer/CI 담당. worker 임의 실행 금지.

---

## 8. Task Breakdown (ht-worker 즉시 구현 가능)

### TB-1 — `bin/herdr-team`: 기본값 1행 변경
- 파일: `bin/herdr-team:~294` `role_runtime()` 기본 분기
- 내용: `spec="agy"` → `spec="claude"` (C4). **코드 변경의 유일한 핵심 1행**.
- 완료: AC-1·AC-2 PASS, `grep -c 'spec="claude"' bin/herdr-team` = 1.

### TB-2 — `bin/herdr-team`: usage/주석 갱신
- 내용: C5(`usage()` ~391·394행 기본값 표기), C6(`ht_summary()` ~573행 주석).
- 완료: `$BIN --help` 출력에 `planner runs on kind=claude` 포함, `agy` 표기 없음.

### TB-3 — `bin/herdr-team`: 시작/계획 루프 역할별 분기 (기존 구현 확인·보완)
- 내용: C7. `role_runtime` 반환이 `claude` 인 경우 opencode 세션 경로가 아닌 직접 기동 경로를 타는지 확인.
- 완료: AC-3·AC-9 PASS.

### TB-4 — 테스트 갱신
- 내용: C8(`tests/test_role_runtime.sh` — `agy` 기대값 → `claude`), C9(`tests/test_agent_session.sh` g/i), C10(`tests/test_preset.sh` ~836·841·843행).
- 완료: T1 전건 PASS, `bash tests/test_agent_session.sh` PASS, `bash tests/test_preset.sh` PASS. Red→Green 흔적을 보고에 남김.

### TB-5 — 문서/README 갱신
- 내용: C11(`README.md` ~176·389·391·392행), C12(`README.ko.md` ~171·369·370·371행). `role-model-config.md` 상단 대체 안내 `agy` → `claude` 갱신(본 명세에서 이미 완료).
- 완료: 두 README 에 `planner … claude` 표기, `planner … agy` 기본값 표기 없음, 마크다운 파손 없음.

---

## 9. 엣지 케이스와 열린 질문

### 9.1 엣지 케이스

1. **모델 오타** — claude/opencode 모두 존재하지 않는 모델을 기동 시점에 검증하지 않는다(무증상 실패 가능). 완화: T1-b/f 가 전달 문자열을 정확히 어서션(상수 오타는 테스트에서 잡힘). 런타임 검증은 비범위.
2. **`.herdr-team/roles.conf` 가 gitignore 대상** — 팀 공유 불가. 의도된 트레이드오프(로컬 인증·모델 선호). OQ-4.
3. **planner 가 claude 인 프로젝트에서 opencode 권한 시딩 무의미** — `setup_permissions` 는 opencode 전용이며 planner 는 그 게이트를 받지 않는다. 보안 회귀 여부는 OQ-2.
4. **역할 문서 주입** — `.opencode/agents/<prefix>-planner.md` 는 claude 에 로드되지 않는다. planner 역할 규칙은 기존 관례대로 프롬프트 주입에 의존. 파일은 다른 역할/kind 복귀용으로 계속 시딩(무변경).
5. **`--no-start` / `--dry-run`** — 실행 0회 유지(AC-12). 계획만 역할별 kind/model 반영.
6. **planner 가 없는 preset** — planner 키는 경고 후 무시, `role_runtime planner` 호출 자체가 없음.
7. **prefix/역할명 위생** — role 은 `ROLES` 값만 허용하고 spec 은 정규식 검증 → 셸 인젝션 표면 증가 없음. `source`/`eval` 금지.
8. **`jq` 부재** — opencode 역할이 없으면 payload 생성이 필요 없어지지만, 기존 precheck 계약은 그대로(무변경).
9. **동일 역할 중복 CLI 지정** — 마지막 값 승리(문서화). 경고 없음.
10. **모델 variant 문법(`#`)** — 미지원 유지(`role-model-config.md` shortcut 주석). 필요 시 후속.

### 9.2 열린 질문

| ID | 질문 | 현 명세의 잠정 결정 | 확정 방법 |
|---|---|---|---|
| OQ-1 | "planner 기본값 = claude" 를 **kind 전환**으로 해석하는 것이 맞는가? (저장소에서 claude 는 kind이며 provider/model 이 아님) | kind 전환으로 설계(§1.2) | PM 확인 완료(2026-12-12 변경 이력) |
| OQ-2 | planner 를 claude 로 두면 opencode 권한 시딩의 적용을 못 받는다. 허용 가능한가? | 허용(프롬프트 기반 규율 유지) | PM/보안 검토 |
| OQ-3 | `--kind` 명시 시 planner 도 따르게 할지(§2.3), 아니면 역할 지정이 항상 우선할지 | base kind 우선(§2.3) | PM 결정 |
| OQ-4 | 오버라이드 파일을 커밋 가능한 경로(`./herdr-team.conf`)로 승격할 필요가 있는가? | 로컬 `.herdr-team/roles.conf` 단일 | 팀 사용 후 재검토 |
| OQ-5 | claude 기본 모델을 명시적으로 고정할지(예: `claude:claude-opus-4-5`), 엔진 기본에 맡길지 | 엔진 기본(`claude`) | claude 인증/모델 가용성 확인 후 |
| OQ-6 | watcher/권한 자동 승인(`--watcher`)이 claude planner 에도 동작해야 하는가 | 비범위(현행 유지) | 후속 명세 |
