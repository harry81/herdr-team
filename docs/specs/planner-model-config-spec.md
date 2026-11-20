# planner 역할 기본 모델 = `agy` + 프로젝트별 오버라이드

- **상태**: 제안(Draft) — 구현 전 (worker 투입 가능)
- **선행 정본**: `docs/specs/role-model-config.md` (planner 모델을 세션 payload 로 지정하는 메커니즘의 근거)
- **대상 버전**: herdr-team `bin/herdr-team` (bash), herdr CLI, opencode v2.0.32 (`/api` HttpApi v2), agy CLI (`--model` 지원)
- **범위**: `bin/herdr-team` 이 역할별 **실행 스펙(kind + model)** 을 결정하는 지점. 기본값 = planner 는 `agy`, 나머지 역할은 기존과 동일(전역 `--kind`, 모델 무지정). 프로젝트별 오버라이드 파일/CLI 옵션 신설.
- **비범위**: agent md frontmatter 개편(여전히 무효 — `role-model-config.md` E7~E9), 프리셋 목록/문구, 권한 시딩 정책 변경, agy 자체 설정·인증, 세션 누적/전환 정책.

---

## 1. 현재 설정 구조 조사 결과 (사실 — 이 저장소 실측)

### 1.1 planner 모델이 결정되는 단 하나의 지점

| # | 위치 | 사실 |
|---|---|---|
| F1 | `bin/herdr-team:1453-1458` `role_model()` | `planner) printf 'opencode-go/deepseek-v4-pro'`, 그 외 `''`(무지정). **planner 모델의 유일한 정본** |
| F2 | `bin/herdr-team:1470-1498` `opencode_session_for()` | `role_model` 값을 `provider/model` 로 쪼개 `POST /api/session` payload 의 `model` 에 조건부 삽입(`m==""` 이면 키 생략). 성공 시 `sid` 반환 |
| F3 | `bin/herdr-team:1985-1994` 실 시작 루프 | `KIND == opencode` 일 때만 `opencode_session_for` 호출 후 `herdr agent start <agent> --kind opencode --timeout … --pane … -- --session "$sid"` |
| F4 | `bin/herdr-team:1859-1867` dry-run 계획 루프 | 실 시작과 동일 분기. opencode 면 `+ SID_<ROLE>=$(opencode api post …)` 계획 라인을 출력 |
| F5 | `bin/herdr-team:478-488` `ht_summary()` | 실 실행 완료 요약에 `kind : $KIND` 1개만 표기(역할별 편차 미표기) |
| F6 | `templates/{dev,biz,creator,mkt,research}/preset.conf` | `ROLES=` 만 정의. **모델/kind 키 없음** (`templates/dev/preset.conf:3`) |
| F7 | `bin/herdr-team:831-844` kind 해석 | `--kind` > `HERDR_TEAM_KIND` > TUI 메뉴 > `opencode`. **kind 는 전역 단일값**(역할별 개념 없음) |
| F8 | `bin/herdr-team:56`, `:740-744` `SUPPORTED_KINDS`/`is_known_kind` | `agy` 는 지원 kind 목록에 이미 포함. 별도 검증 불필요 |
| F9 | `.gitignore:2` | `.herdr-team/` 가 **gitignore 대상** → 이 디렉터리에 둔 프로젝트 설정은 로컬 전용(커밋 안 됨) |
| F10 | `bin/herdr-team:867-872` `preset_state_file()/active_preset()` | `.herdr-team/preset` 파일이 이미 프로젝트 로컬 상태 저장소로 쓰인다(동일 디렉터리 관례 존재) |
| F11 | `tests/test_agent_session.sh:133-153` (케이스 g/h/i) | “planner payload = `deepseek-v4-pro`”, “비플래너는 `model` 키 없음”, “dry-run planner 라인에 `deepseek-v4-pro`” 를 **하드 어서션**. 기본값 변경 시 이 3건은 반드시 갱신 대상 |
| F12 | `tests/test_preset.sh:167-215`, `:216-232` | `--kind` 반영·`--agent` 미사용·pane 분할 계약. `--kind claude` 류 출력에 특정 역할이 참여하는지까지는 어서션하지 않음 → 역할별 kind 도입과 직접 충돌 없음 |
| F13 | `scripts/testmap.sh:36-37` | `bin/herdr-team` 변경 → 9개 스위트 매핑(T2 정의 근거) |
| F14 | `agy --help`(실측, 이 머신) | `--model <string>` 지원. 모델 목록: `agy models` (예: `gemini-4-neon-high`, `claude-opus-5-5-high`) |
| F15 | `herdr agent start --help`(실측) | `--model` 플래그 **없음**. 모델은 `-- [AGENT_ARG]...` 로만 전달(예: `-- --model <id>`) |

### 1.2 결론(현행)

> planner 모델은 `bin/herdr-team` 의 `role_model()` 한 곳에서만 결정되고, 값은 **opencode 세션 payload** 로만 소비된다.
> `agy` 는 이 저장소에서 **provider/model 이 아니라 kind**(에이전트 엔진, `bin/herdr-team:56`)다. 따라서 “planner 기본값 = agy” 는
> **planner 역할을 `kind=agy` 로 기동**하는 것과 같고, 이는 현행 전역 `KIND` 구조를 역할별로 확장해야 성립한다.
> 프로젝트별 오버라이드는 `.herdr-team/` 에 파일을 두는 것이 이 저장소 관례(F9·F10)와 일치하며, 기존 상태 파일을 건드리지 않는다.

---

## 2. 결정: 역할 실행 스펙(`kind[:model]`)과 우선순위 계층

### 2.1 값 문법 (단일 정본)

```
role_spec := <kind>                      # 예: agy            → kind=agy, 모델 인자 없음(엔진 기본 모델)
           | <kind>:<model>              # 예: agy:gemini-4-neon-high
           | <provider>/<model>          # 레거시(현행) 문법 = opencode:<provider>/<model>
           | inherit                     # 전역 KIND 를 그대로 상속, 모델 무지정
```

- `kind` 는 `SUPPORTED_KINDS`(`bin/herdr-team:56`) 값만 허용. 위반 시 **즉시 실패(exit 2)**.
- `model` 은 `[A-Za-z0-9._/-]+` 만 허용(쉘/JSON 인젝션 차단).
- `:` 가 없고 `/` 가 있으면 `opencode:` 로 해석 → **현행 `role_model()` 문자열과 100% 호환**(예: `opencode-go/deepseek-v4-pro`).
- `agy` 에서 모델 지정은 `herdr agent start … --kind agy … -- --model <model>`(F15).
  `opencode` 에서 모델 지정은 기존과 동일하게 **세션 payload `model`**(F2, `role-model-config.md` E4·E5).

### 2.2 우선순위 (높음 → 낮음, 역할별 독립 판정)

| 순위 | 계층 | 형식 | 비고 |
|---|---|---|---|
| P1 | 명령행 옵션 | `--role-model <role>=<spec>` (반복 가능), `--planner-model <spec>` (단축) | 같은 역할 중복 지정 시 **마지막 값 승리** |
| P2 | 프로젝트 오버라이드 파일 | `<cwd>/.herdr-team/roles.conf` 의 `<role> = <spec>` | 없는 역할만 다음 계층으로 폴백 |
| P3 | 내장 기본값 | planner: `agy` (단, 아래 §2.3 조건) / 그 외 역할: `inherit` | 코드 상수 1곳 |

**병합 규칙**
- 병합은 **역할 단위 last-non-empty**: 역할마다 P1→P2→P3 순으로 “지정된 첫 값”을 채택한다. 계층 간 값 섞기(부분 병합) 없음.
- 파일에 없는 역할, 빈 값, 주석 라인은 “미지정”으로 간주하고 다음 계층으로 내려간다.
- 잘못된 값(미지원 kind/금지 문자)은 **폴백하지 않고 fail-fast**(exit 2 + 원인 1행). 조용한 기본값 복귀 금지.

### 2.3 기본값 규칙 (전역 kind 와의 충돌 해소)

- 전역 kind(`--kind`/`HERDR_TEAM_KIND`/TUI 선택)는 **base kind** 로 유지되고, `inherit` 역할이 이를 상속한다.
- planner 의 내장 기본값은 **base kind 가 `opencode` 일 때만 `agy`** 이고, 사용자가 다른 base kind 를 명시하면 planner 도 그 kind 를 상속한다.
  - 근거: `--kind codex` 사용자가 “팀 전체 codex” 를 기대하는 기존 계약(README `--kind` 설명, `tests/test_preset.sh:167-175`)을 깨지 않기 위함.
  - 정리 표:

| base kind | planner 기본 | 나머지 역할 |
|---|---|---|
| (미지정, 기본) `opencode` | `agy` | `opencode`, 모델 무지정 |
| `agy` | `agy` | `agy` |
| `claude` / `codex` / 그 외 | 해당 kind 상속 | 해당 kind |

- “agy 를 쓰지 않고 예전처럼 planner 만 opencode 모델 고정” 은 프로젝트 파일 1줄로 복원 가능(§6.2).

### 2.4 데이터 흐름 (변경 후)

```
herdr-team <prefix> --preset dev
  ├─ (1) 인자 파싱: --role-model/--planner-model 수집          ← 신규
  ├─ (2) base kind 해석 (기존 :831-844, 무변경)
  ├─ (3) 프로젝트 파일 로드: <cwd>/.herdr-team/roles.conf       ← 신규
  ├─ (4) 역할 루프마다 role_runtime <role>  → "kind model"
  │        ├─ kind != opencode : wait_pane_ready → herdr agent start <agent> --kind <k> --pane P [-- --model <m>]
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
| value | §2.1 `role_spec` (`agy`, `agy:<model>`, `<provider>/<model>`, `inherit`) |
| 없음/미지정 | 계층 P3 폴백(planner=`agy`, 나머지 `inherit`) |
| 알 수 없는 key | **fail-fast**(exit 2, 오타 방지). 단 `ROLES` 밖 역할(예: planner 가 없는 preset 의 `planner`)은 경고 1행 후 무시 |
| 파싱 방식 | `source`/`eval` 금지 — read 루프 + 정규식 검증(인젝션 차단) |

> `.herdr-team/` 는 gitignore 대상(F9)이라 커밋되지 않는다(기계 로컬 설정). 팀 공유가 필요하면 별도 후속(§9 OQ-4).

### 3.2 예시

```ini
# <cwd>/.herdr-team/roles.conf
# planner 를 agy 의 특정 모델로
planner = agy:gemini-4-neon-high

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
./bin/herdr-team ht --preset dev --planner-model agy:gemini-4-neon-high
./bin/herdr-team ht --preset dev --role-model planner=opencode:opencode-go/deepseek-v4-pro
```

---

## 4. 적용 지점 목록 (파일 / 함수 단위)

| # | 파일:함수(라인) | 변경 | 이유 |
|---|---|---|---|
| C1 | `bin/herdr-team` 전역(:21-22 인근) | `ROLE_SPEC_ARGS=()` 등 P1 입력 저장 변수 추가 | CLI 수집 |
| C2 | `bin/herdr-team` 인자 파싱(:379-405) | `--role-model <role>=<spec>`, `--planner-model <spec>` 추가. 값 누락·형식 오류는 기존 `parse.opt.missing.*` 관례로 exit 2 | 옵션 진입점 |
| C3 | `bin/herdr-team` 메시지 카탈로그(:89-200) | `parse.opt.missing.role_model`, `roles.err.spec.invalid`, `roles.err.conf.unknown_key`, `roles.warn.conf.out_of_preset` 키 추가(`_msg_en` 1곳) | 기존 출력 계약(단일 카탈로그) 준수 |
| C4 | `bin/herdr-team` 신규 `roles_conf_file()`/`role_spec_validate()`/`role_runtime()` (:1453 인근, `role_model()` 대체) | ① `<cwd>/.herdr-team/roles.conf` 파서(파일 없으면 무동작) ② spec 정규식 검증 ③ P1→P2→P3 해석 후 `"<kind> <model>"` 반환 | 모델/엔진 결정 단일 정본 |
| C5 | `bin/herdr-team:1453-1458` `role_model()` | **삭제**하거나 `role_runtime` 의 opencode 분기로 흡수. 모델 문자열을 다른 파일에 복제하지 않는다 | 정본 1곳 유지 |
| C6 | `bin/herdr-team:1470-1498` `opencode_session_for()` | 인자를 `agent model` 로 확장(`"$2"` = model). `role_model` 호출 제거, 빈 값이면 `model` 키 생략(현행 유지) | 세션 payload 에 해석된 모델 전달 |
| C7 | `bin/herdr-team:1855-1869` dry-run 계획 루프 | 역할별 `role_runtime` 분기로 재작성: `kind != opencode` → `start <agent> --kind <k> --pane "$P_<ROLE>"` (+`-- --model <m>`), `kind == opencode` → 기존 `SID_` 라인 + `-- --session` | `--dry-run` 계약(식별 가능한 계획) |
| C8 | `bin/herdr-team:1976-2001` 실 시작 루프 | 위와 동일 분기. `need_cmd opencode` 를 `opencode 역할이 하나라도 있을 때`로 조건화. 세션 생성/sid 파싱/fail-fast 메시지는 현행 유지 | 실제 기동 |
| C9 | `bin/herdr-team:300-375` `usage()` | `--role-model`, `--planner-model`, 오버라이드 파일 경로, 기본값(planner=agy) 3–5줄 추가 | 사용자 계약 문서화 |
| C10 | `tests/test_agent_session.sh:133-153` (g/h/i) | 기본값 변경 반영(planner 는 `--kind agy` 기동, opencode 세션 없음) + 오버라이드 케이스 신설 | 기존 어서션이 새 계약과 모순 |
| C11 | `tests/test_role_runtime.sh` (신규) | §7.1 T1 스위트 | 파서/우선순위/검증 단위 검증 |
| C12 | `README.ko.md:368`, `README.md:388` | “역할별 모델” 1–2줄을 새 기본값 + 오버라이드 파일/옵션으로 교체 | 사용자 문서 |
| C13 | **무변경**: `templates/**`, `agents/**`, `.opencode/**`, `AGENTS.md`, `preset.conf`, `scripts/testmap.sh` | — | `preset.conf` 에 모델을 두면 복사본 staleness 문제(role-model-config §7.1). `bin/herdr-team` 단일 정본 유지 |

---

## 5. 인수 체크리스트 (기계 검증)

> 실행 위치: 저장소 루트. `BIN=./bin/herdr-team`. 모든 검증은 종료 코드/stdout 문자열로 판정한다.
> `--no-template` 을 사용해 템플릿 단계 부작용을 배제하고, 비-dry-run 검증은 `--cwd $(mktemp -d)` 로 저장소 오염을 막는다.
> 사전 조건: `jq`, `herdr`(stub 가능) 존재. AC-9·AC-10 은 `tests/test_agent_session.sh` 의 stub herdr/opencode 를 재사용한다.

| AC | 시나리오 | 검증 명령 | 통과 기준 |
|---|---|---|---|
| AC-1 | 기본값: planner 는 agy | `OUT=$($BIN t --preset dev --dry-run --no-template --no-interactive)` | `$OUT` 에 `t-planner --kind agy` 포함 |
| AC-2 | 기본값: planner 는 opencode 세션을 만들지 않음 | 위 `$OUT` | `SID_PLANNER` 문자열 **없음** (`grep -c 'SID_PLANNER'` = 0) |
| AC-3 | 기본값: 나머지 역할 불변 | 위 `$OUT` | `SID_ORCHESTRATOR`, `SID_WORKER`, `SID_REVIEWER` 각 1회 존재, 세 라인 모두 `-- --session` 포함 |
| AC-4 | 파일 오버라이드(agy 모델) | `d=$(mktemp -d) && mkdir -p "$d/.herdr-team" && printf 'planner = agy:gemini-4-neon-high\n' > "$d/.herdr-team/roles.conf" && $BIN t --preset dev --cwd "$d" --dry-run --no-template --no-interactive` | planner 라인에 `--kind agy` 와 `-- --model gemini-4-neon-high` 동시 포함 |
| AC-5 | 파일 오버라이드(opencode 모델) → 세션 payload 전달 | `d=$(mktemp -d) && mkdir -p "$d/.herdr-team" && printf 'planner = opencode:opencode-go/deepseek-v4-pro\n' > "$d/.herdr-team/roles.conf" && $BIN t --preset dev --cwd "$d" --dry-run --no-template --no-interactive` | `SID_PLANNER` 라인에 `model:{providerID:"opencode-go",id:"deepseek-v4-pro"}` 포함, planner start 라인은 `--kind opencode` + `-- --session "$SID_PLANNER"` |
| AC-6 | CLI 우선순위 | AC-5 의 `--cwd` 호출에 `--planner-model agy:gemini-4-neon-high` 추가 | planner 가 `--kind agy` + `-- --model gemini-4-neon-high` (파일 값 무시), `SID_PLANNER` 없음 |
| AC-7 | 레거시 문법 호환 | `printf 'planner = opencode-go/deepseek-v4-pro\n'` 로 AC-5 반복 | AC-5 와 동일 결과(`providerID`/`id` 분해 성공) |
| AC-8 | 잘못된 spec fail-fast | `printf 'planner = badkind\n'` 로 AC-5 반복 후 종료 코드 확인 | exit 2 + stderr 에 `badkind` 포함, pane 분할 계획 미출력 |
| AC-9 | 실모드: agy 기동 인자 | `tests/test_agent_session.sh` stub 재사용 케이스에서 `herdr.log` 확인(§7.1 TB-3) | `herdr.log` 의 `t-planner` 라인에 `--kind agy` 존재, `opencode.log` 에 `t-planner` 호출 **없음** |
| AC-10 | 실모드: 오버라이드 모델이 세션 payload 로 | 같은 stub 에서 `roles.conf` (= `planner = opencode:opencode-go/deepseek-v4-pro`) 로 실행 | `opencode.log` 의 `t-planner` 라인에 `"model":{"providerID":"opencode-go","id":"deepseek-v4-pro"}` 포함, `herdr.log` 에 `-- --session ses_fake` |
| AC-11 | base kind 우선(§2.3) | `$BIN t --preset dev --kind codex --dry-run --no-template --no-interactive` | 모든 역할(planner 포함) 라인이 `--kind codex`, `-kind agy` 없음, `SID_*` 계획 없음 |
| AC-12 | 비파괴 | `$BIN t --preset dev --no-start --dry-run --no-template --no-interactive` | 종료 0, `herdr agent start` 계획 라인 없음, `git status --short` 변화 없음 |

---

## 6. 하위 호환 & 마이그레이션

### 6.1 의도된 동작 변경 (1건)

- **planner 기본값이 `opencode-go/deepseek-v4-pro` → `agy` 로 변경된다.** 이는 요구사항 그 자체이므로 회귀가 아니라 계약 변경으로 취급한다(README/help 동시 갱신 = C9·C12).
- 그 외 모든 역할은 기본 동작 불변: `--kind` 전역값 상속, 모델 무지정(=프로젝트 opencode 기본 모델), 세션 payload 형태 동일.
- 이미 존재하는 pane/agent 는 `herdr agent list | grep -q` 로 start 가 생략되므로 **재실행만으로는 기존 planner 세션이 바뀌지 않는다**(`role-model-config.md` §6.2). 새 세션/팀 재기동 시 반영된다.

### 6.2 기존 기본값 사용자(=deepseek-v4-pro 유지) 처리

- **자동 마이그레이션 없음.** 대신 1줄 opt-out 을 문서화한다:

```ini
# <cwd>/.herdr-team/roles.conf — 예전 기본값 고정
planner = opencode:opencode-go/deepseek-v4-pro
```

- 파일이 없는 프로젝트: 별도 작업 없이 새 기본값(agy)을 받는다. 파일이 있는 프로젝트: 파일이 우선이므로 **재실행만으로 동작이 바뀌지 않는다**.
- 기존 `preset.conf`/`agents/**`/`.opencode/**`/`AGENTS.md` 를 읽거나 쓰지 않으므로 FORCE 재시딩·사용자 편집 보존 정책(R5)과 충돌하지 않는다.
- 파일 포맷은 신규이므로 구버전 파일 호환 문제 없음. 알 수 없는 key 만 fail-fast 이며, `ROLES` 밖 역할은 경고 후 무시(프리셋 전환 시 `planner` 항목이 남아 있어도 실행 실패 없음).

### 6.3 프리셋 전환·prune

- 모델/스펙은 어떤 생성물에도 저장되지 않으므로 prune 대상/잔재가 없다(파일 1개, 사용자 소유).
- 역할명 기준 해석이라 dev→biz 전환 시 남은 `worker` 키는 정상 적용, `planner` 키는 경고 후 무시.

---

## 7. 테스트 계획

### 7.1 T1 — 단위 검증 (신규 `tests/test_role_runtime.sh`, `bin/herdr-team` 소스 없이 CLI/dry-run 만 사용)

| ID | 검증 | 방법 |
|---|---|---|
| T1-a | spec 파싱 4형태 | `agy`, `agy:m`, `opencode:p/m`, `p/m`, `inherit` 각각 dry-run 출력 확인 |
| T1-b | 우선순위 P1>P2>P3 | 파일 값 + CLI 값 동시 지정 → CLI 승리 |
| T1-c | 역할 독립성 | 파일에 worker 만 지정 → planner 는 여전히 agy, worker 만 변경 |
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

기대: 기존 스위트 전부 PASS. **C10 에서 갱신한 `tests/test_agent_session.sh` g/h/i 는 새 계약(planner=agy) 기준으로 PASS**.
`bin/herdr-team` 은 core 경로(`scripts/testmap.sh:77`)이므로 push/CI 노드에서 T3 승격 대상이다(worker 는 T2까지만).

### 7.3 T3 — (push/CI 노드) 전체 스위트 1회, reviewer/CI 담당. worker 임의 실행 금지.

---

## 8. Task Breakdown (ht-worker 즉시 구현 가능)

### TB-1 — `bin/herdr-team`: role_runtime 해석기 + 파서
- 파일: `bin/herdr-team` (신규 함수는 `role_model()` 자리, 현행 :1453-1458)
- 내용: `roles_conf_file()`, `role_spec_validate()`, `role_runtime()`; `role_model()` 제거 및 호출부 정리.
- 완료: T1-a~g PASS. 파일 부재 시 기존 동작(단 planner 기본만 agy) 유지.

### TB-2 — `bin/herdr-team`: CLI 옵션 + 메시지 + help
- 내용: C1·C2·C3·C9. `--role-model` 반복/마지막 승리, `--planner-model` 단축, usage 3–5줄.
- 완료: AC-6·AC-8, `$BIN --help` 에 두 옵션 및 파일 경로 표기.

### TB-3 — `bin/herdr-team`: 시작/계획 루프 역할별 분기
- 내용: C6·C7·C8. 세션 생성은 opencode 역할에만, 비-opencode 는 `-- --model` passthrough.
- 완료: AC-1~AC-5, AC-7, AC-9~AC-12.

### TB-4 — 테스트 갱신/신규
- 내용: C10(g/h/i 를 새 계약으로), C11(`tests/test_role_runtime.sh`).
- 완료: T1 전건 PASS, `bash tests/test_agent_session.sh` PASS, Red→Green 흔적을 보고에 남김.

### TB-5 — 문서
- 내용: C12(README 2곳 1–2줄), `role-model-config.md` 상단에 “planner 기본값은 `planner-model-config-spec.md` 로 대체” 1줄 포인터.
- 완료: 두 README 문구 일치, 링크/마크다운 파손 없음.

---

## 9. 엣지 케이스와 열린 질문

### 9.1 엣지 케이스

1. **모델 오타** — agy/opencode 모두 존재하지 않는 모델을 기동 시점에 검증하지 않는다(무증상 실패 가능). 완화: T1-b/f 가 전달 문자열을 정확히 어서션(상수 오타는 테스트에서 잡힘). 런타임 검증은 비범위.
2. **`.herdr-team/roles.conf` 가 gitignore 대상** — 팀 공유 불가. 의도된 트레이드오프(로컬 인증·모델 선호). OQ-4.
3. **planner 가 agy 인 프로젝트에서 opencode 권한 시딩 무의미** — `setup_permissions` 는 opencode 전용이며 planner 는 그 게이트를 받지 않는다. 보안 회귀 여부는 OQ-2.
4. **역할 문서 주입** — `.opencode/agents/<prefix>-planner.md` 는 agy 에 로드되지 않는다. planner 역할 규칙은 기존 관례대로 프롬프트 주입에 의존(AGENTS.md “첫 prompt 주입은 보조 수단”). 파일은 다른 역할/kind 복귀용으로 계속 시딩(무변경).
5. **`--no-start` / `--dry-run`** — 실행 0회 유지(AC-12). 계획만 역할별 kind/model 반영.
6. **planner 가 없는 preset** — planner 키는 경고 후 무시, `role_runtime planner` 호출 자체가 없음.
7. **prefix/역할명 위생** — role 은 `ROLES` 값만 허용하고 spec 은 정규식 검증 → 셸 인젝션 표면 증가 없음. `source`/`eval` 금지.
8. **`jq` 부재** — opencode 역할이 없으면 payload 생성이 필요 없어지지만, 기존 precheck 계약은 그대로(무변경).
9. **동일 역할 중복 CLI 지정** — 마지막 값 승리(문서화). 경고 없음.
10. **모델 variant 문법(`#`)** — 미지원 유지(`role-model-config.md` shortcut 주석). 필요 시 후속.

### 9.2 열린 질문

| ID | 질문 | 현 명세의 잠정 결정 | 확정 방법 |
|---|---|---|---|
| OQ-1 | “planner 모델 = agy” 를 **kind 전환**으로 해석하는 것이 맞는가? (저장소에서 agy 는 kind이며 provider/model 이 아님) | kind 전환으로 설계(§1.2) | PM 1줄 확인 |
| OQ-2 | planner 를 agy 로 두면 opencode 권한 시딩의 적용을 못 받는다. 허용 가능한가? | 허용(프롬프트 기반 규율 유지) | PM/보안 검토 |
| OQ-3 | `--kind` 명시 시 planner 도 따르게 할지(§2.3), 아니면 역할 지정이 항상 우선할지 | base kind 우선(§2.3) | PM 결정 |
| OQ-4 | 오버라이드 파일을 커밋 가능한 경로(`./herdr-team.conf`)로 승격할 필요가 있는가? | 로컬 `.herdr-team/roles.conf` 단일 | 팀 사용 후 재검토 |
| OQ-5 | agy 기본 모델을 명시적으로 고정할지(예: `agy:gemini-4-neon-high`), 엔진 기본에 맡길지 | 엔진 기본(`agy`) | agy 인증/모델 가용성 확인 후 |
| OQ-6 | watcher/권한 자동 승인(`--watcher`)이 agy planner 에도 동작해야 하는가 | 비범위(현행 유지) | 후속 명세 |
