# PM 역할 agy 에이전트 자동 기동 명세

## 개요

`ht` 명령어(`herdr-team`) 실행 시 BASE pane(PM)에 `agy` 에이전트가 자동으로 기동되도록
개선하는 설계 명세다. 현재 PM pane은 이름만 `[1] PM`으로 변경되고 에이전트가 기동되지 않는다.

---

## 1. 현재 동작 분석

### 1.1 BASE pane 처리 흐름 (`bin/herdr-team`)

```
herdr-team 실행
  → setup_panes()
    → herdr pane rename "$base_pane" "[1] PM"   # line 2072 (실행모드)
                                                  # line 1948 (dry-run모드)
    → ROLES[] 순회: herdr agent start <agent>     # PM은 ROLES에 포함되지 않음
```

**핵심 관찰:**

| 항목 | 내용 |
|------|------|
| BASE pane | `herdr pane current` 로 취득한 현재 pane (`$base_pane`) |
| PM 처리 | pane rename만 수행; `herdr agent start` 호출 없음 |
| ROLES[] | orchestrator, planner, worker, reviewer 등; `pm` 없음 |
| `role_runtime()` | ROLES[] 원소만 처리; pm 케이스 없음 (line 283–303) |

### 1.2 ROLES[] 에이전트 기동 패턴 (line 2090–2116)

```bash
for role in "${ROLES[@]}"; do
  agent="$(role_agent "$role")"
  _rt="$(role_runtime "$role")"; _rkind="${_rt%% *}"; _rmodel="${_rt#* }"
  if ! herdr agent list 2>/dev/null | grep -q -- "$agent"; then
    wait_pane_ready "${PANE_IDS[$i]}"
    if [[ "$_rkind" == "opencode" ]]; then
      sid="$(opencode_session_for "$agent" "$_rmodel")"
      herdr agent start "$agent" --kind "$_rkind" --pane "${PANE_IDS[$i]}" -- --session "$sid"
    elif [[ -n "$_rmodel" ]]; then
      herdr agent start "$agent" --kind "$_rkind" --pane "${PANE_IDS[$i]}" -- --model "$_rmodel"
    else
      herdr agent start "$agent" --kind "$_rkind" --pane "${PANE_IDS[$i]}"
    fi
  fi
done
```

agy는 `opencode` 가 아니고 기본적으로 model 지정도 없으므로,
PM에 적용되면 마지막 분기(`herdr agent start "$agent" --kind agy --pane "$base_pane"`)를 탄다.

### 1.3 role_runtime() 로직 (line 283–303)

```bash
role_runtime() { # $1=role → "<kind> <model>"
  # P1: CLI --role-model pm=<spec>
  # P2: .herdr-team/roles.conf  pm = <spec>
  # P3: 내장 기본값
  if [[ -z "$spec" ]]; then
    if [[ "$role" == "planner" && "$KIND" == "opencode" ]]; then spec="claude"
    else spec="inherit"
    fi
  fi
  ...
}
```

P3 내장 기본값에서 `planner`만 특수 처리된다. `pm`은 `inherit`(전역 KIND 상속)으로 떨어진다.

### 1.4 dry-run 경로 (line 1956–1975)

dry-run 모드는 `printf '+ ...'` 로 명령을 출력한다. 같은 패턴으로 PM 기동 명령도 출력해야 한다.

### 1.5 PM 에이전트 이름

AGENTS.md, AGENTS.md 생성 템플릿(`bin/herdr-team` line 1614)에서 PM 에이전트는
`${PREFIX}-pm` 패턴으로 명시된다. `role_agent "pm"` 함수가 이를 반환할 수 있어야 한다.

현재 `role_agent()` 는 `ROLES[]`에 없는 역할에 대해 `${PREFIX}-<role>` 을 생성하므로,
`role_agent "pm"` → `${PREFIX}-pm` 이 올바르게 반환된다.

---

## 2. 변경 설계

### 2.1 목표

> `ht` 실행 시 BASE pane(PM)에 `agy` 에이전트가 자동으로 기동된다.
> 전역 KIND, `--no-start`, 중복 기동 방지(이미 존재 시 skip), dry-run 출력 모두 일관되게 동작한다.

### 2.2 PM 기동 종류 결정 — `role_runtime()` 확장

P3 내장 기본값에 `pm` 케이스를 추가한다:

```bash
# 기존 (line 294):
if [[ "$role" == "planner" && "$KIND" == "opencode" ]]; then spec="claude"; else spec="inherit"; fi

# 변경 후:
if   [[ "$role" == "pm"      ]]; then spec="agy"
elif [[ "$role" == "planner" && "$KIND" == "opencode" ]]; then spec="claude"
else spec="inherit"
fi
```

**근거:**
- PM은 항상 `agy`가 기본이다(AGENTS.md, `§1`, line 6, 21 참조).
- 전역 KIND가 무엇이든 PM은 `agy`로 고정한다.
- P1(CLI `--role-model pm=<spec>`)·P2(roles.conf `pm = <spec>`) 로 오버라이드 가능하다.

### 2.3 BASE pane에서 PM 에이전트 기동

#### 2.3.1 실행 모드 (line 2080 이후)

`NO_START` 체크 블록 직전에 PM 기동 로직을 추가한다.
`$base_pane` 변수는 이미 선언되어 있으므로 별도 선언 불필요.

```bash
# PM agent start (BASE pane)
if [[ "$NO_START" -eq 0 ]]; then
  local _pm_agent="${PREFIX}-pm"
  local _pm_rt; _pm_rt="$(role_runtime "pm")"
  local _pm_kind="${_pm_rt%% *}" _pm_model="${_pm_rt#* }"
  if ! herdr agent list 2>/dev/null | grep -q -- "$_pm_agent"; then
    wait_pane_ready "$base_pane" || { msg agent.err.start_abort "$_pm_agent" "$base_pane" >&2; exit 1; }
    if [[ "$_pm_kind" == "opencode" ]]; then
      local _pm_sid
      if ! _pm_sid="$(opencode_session_for "$_pm_agent" "$_pm_model")"; then
        msg agent.err.session_abort "$_pm_agent" "0" >&2; exit 1
      fi
      run herdr agent start "$_pm_agent" --kind "$_pm_kind" \
        --timeout "$HT_AGENT_START_TIMEOUT_MS" --pane "$base_pane" -- --session "$_pm_sid"
    elif [[ -n "$_pm_model" ]]; then
      run herdr agent start "$_pm_agent" --kind "$_pm_kind" --pane "$base_pane" -- --model "$_pm_model"
    else
      run herdr agent start "$_pm_agent" --kind "$_pm_kind" --pane "$base_pane"
    fi
  else
    msg agent.log.exists "$_pm_agent"
  fi
fi
```

삽입 위치: `herdr pane rename "$base_pane" "[1] PM"` (line 2072) 이후,
기존 `NO_START` 블록(line 2081) 이전.

#### 2.3.2 dry-run 모드 (line 1948 이후)

dry-run rename 직후(line 1948)에 PM 기동 출력을 추가한다:

```bash
printf '+ herdr pane rename "$BASE" "[1] PM"\n'
# 추가:
if [[ "$NO_START" -eq 0 ]]; then
  local _pm_rt; _pm_rt="$(role_runtime "pm")"
  local _pm_kind="${_pm_rt%% *}" _pm_model="${_pm_rt#* }"
  if [[ "$_pm_kind" == "opencode" ]]; then
    printf '+ SID_PM=$(opencode api post /api/session ... )\n'
    printf '+ wait_pane_ready "$BASE"\n'
    printf '+ herdr agent list | grep -q %s-pm || herdr agent start %s-pm --kind %s --timeout "$HT_AGENT_START_TIMEOUT_MS" --pane "$BASE" -- --session "$SID_PM"\n' \
      "$PREFIX" "$PREFIX" "$_pm_kind"
  elif [[ -n "$_pm_model" ]]; then
    printf '+ wait_pane_ready "$BASE"\n'
    printf '+ herdr agent list | grep -q %s-pm || herdr agent start %s-pm --kind %s --pane "$BASE" -- --model %s\n' \
      "$PREFIX" "$PREFIX" "$_pm_kind" "$_pm_model"
  else
    printf '+ wait_pane_ready "$BASE"\n'
    printf '+ herdr agent list | grep -q %s-pm || herdr agent start %s-pm --kind %s --pane "$BASE"\n' \
      "$PREFIX" "$PREFIX" "$_pm_kind"
  fi
fi
```

#### 2.3.3 `_need_opencode` 플래그 선언 (line 2082)

기존 코드는 ROLES[]만 순회하여 opencode 필요 여부를 결정한다.
PM kind가 opencode로 설정될 경우(roles.conf `pm = opencode` 등)를 대비해 체크를 확장한다:

```bash
# 기존:
for _r in "${ROLES[@]}"; do
  _rt="$(role_runtime "$_r")"
  [[ "${_rt%% *}" == "opencode" ]] && _need_opencode=1
done

# 변경 후: PM 포함
_rt="$(role_runtime "pm")"
[[ "${_rt%% *}" == "opencode" ]] && _need_opencode=1
for _r in "${ROLES[@]}"; do
  ...
done
```

### 2.4 순서 보장

PM pane은 BASE이므로 분할 완료를 기다릴 필요가 없다.
단, `wait_pane_ready "$base_pane"` 는 shell 초기화 경쟁(agent_pane_busy)을 방지하기 위해 유지한다.

PM 기동은 ROLES[] 기동 **이전**에 완료해야 한다.
Orchestrator가 기동되면서 PM에게 메시지를 보낼 수 있기 때문이다.

**기동 순서:**
```
1. pane split + rename
2. herdr agent start ${PREFIX}-pm  (BASE pane)   ← 추가
3. herdr agent start ${PREFIX}-orchestrator       ← 기존
4. herdr agent start ${PREFIX}-planner            ← 기존
5. ...
```

### 2.5 오버라이드 경로 유지

P1·P2 오버라이드는 `role_runtime()` 에 이미 구현되어 있다.
`pm` 역할을 `role_runtime()` 에 등록하면 아래가 자동으로 동작한다:

| 방법 | 예시 | 결과 |
|------|------|------|
| CLI 플래그 | `--role-model pm=claude` | PM을 claude로 기동 |
| roles.conf | `pm = agy:gemini-3.8-flash` | PM을 agy+특정 모델로 기동 |
| 내장 기본값 | (없음) | PM을 `agy`로 기동 |

### 2.6 `--no-start` 플래그

`NO_START=1` 이면 PM도 기동하지 않는다. 기존 패턴과 동일하게 `NO_START` 체크로 감싸므로 자동 보장된다.

---

## 3. 수정 대상 파일 목록

| 파일 | 변경 위치 | 내용 |
|------|-----------|------|
| `bin/herdr-team` | `role_runtime()` line 293–294 | P3 기본값에 `pm → agy` 케이스 추가 |
| `bin/herdr-team` | line 2072 이후 (실행 모드) | BASE pane PM 에이전트 기동 블록 추가 |
| `bin/herdr-team` | line 1948 이후 (dry-run 모드) | dry-run PM 기동 출력 추가 |
| `bin/herdr-team` | line 2082–2086 (실행 모드 `_need_opencode`) | PM kind opencode 체크 포함 |
| `bin/herdr-team` | `roles_conf_load()` line 316–320 | `pm` 키를 허용 역할 목록에 추가 |

> `roles_conf_load()` 는 현재 `.herdr-team/roles.conf` 에서 `pm` 키를 읽으면
> `roles.err.conf.unknown_key` 로 `exit 2` 한다(line 316–320).
> `pm` 을 허용 역할로 등록하거나 well-known 목록에 추가해야 P2 오버라이드가 동작한다.

---

## 4. 엣지 케이스

| # | 상황 | 기대 동작 |
|---|------|-----------|
| E1 | `--no-start` 플래그 | PM pane rename만 하고 agent start 생략 |
| E2 | `${PREFIX}-pm` 에이전트가 이미 등록된 경우 | `agent.log.exists` 로그 출력 후 skip |
| E3 | `roles.conf` 에 `pm = opencode` 설정 | opencode 세션 생성 후 기동; `_need_opencode` 플래그 선행 체크 |
| E4 | `roles.conf` 에 `pm = inherit` | 전역 `KIND` 상속; KIND=opencode면 opencode로 기동 |
| E5 | `--role-model pm=claude` CLI 오버라이드 | claude로 기동; agy 기본값 무시 |
| E6 | `wait_pane_ready` BASE pane 타임아웃 | `agent.err.start_abort` 출력 후 `exit 1` |
| E7 | `--dry-run` 모드 | printf로 명령 출력만; 실제 기동 없음 |
| E8 | `--templates-only` | pane setup 자체를 건너뜀; PM 기동 없음 (기존 동작 유지) |
| E9 | 단일 pane 레이아웃(linear/2col) | `base_pane` 변수는 항상 존재; 레이아웃 무관하게 PM 기동 |
| E10 | roles.conf에 `pm` 키 작성 시 현재 unknown_key exit 2 | 수정 후: pm 허용 역할로 등록하여 정상 파싱 |
| E11 | PREFIX 미설정 | `role_agent "pm"` → `${PREFIX}-pm`; PREFIX 결정 로직은 기존과 동일 |
| E12 | `agy` kind가 `SUPPORTED_KINDS`에 없는 환경 | `role_spec_validate` 에서 fail-fast (기존 동작 유지) |

---

## 5. 인수 체크리스트

> **기계 검증 가능 조건만 기재한다.** 각 항목은 `herdr-team` 실행 또는 dry-run 출력으로 단언 가능하다.

### 5.1 기본 기동 (agy 자동 적용)

- [ ] **AC-01** `herdr-team <prefix> --dry-run` 출력에
  `herdr agent start <prefix>-pm --kind agy --pane "$BASE"` 가 포함된다.
- [ ] **AC-02** `herdr-team <prefix>` 실행 후
  `herdr agent list` 결과에 `<prefix>-pm` 이 포함된다.
- [ ] **AC-03** `<prefix>-pm` 에이전트의 kind가 `agy` 임을 `herdr agent list` 에서 확인할 수 있다.
- [ ] **AC-04** PM 에이전트 기동이 ROLES[] 순회(orchestrator 등) **이전**에 완료된다.
  (dry-run 출력 순서로 검증: PM start 라인이 orchestrator start 라인보다 위에 있음)

### 5.2 `--no-start` 플래그

- [ ] **AC-05** `herdr-team <prefix> --no-start` 실행 후
  `herdr agent list` 에 `<prefix>-pm` 이 나타나지 않는다.
- [ ] **AC-06** `herdr-team <prefix> --no-start --dry-run` 출력에
  `herdr agent start` 가 포함되지 않는다.

### 5.3 중복 기동 방지

- [ ] **AC-07** `<prefix>-pm` 에이전트가 이미 등록된 상태에서 `herdr-team <prefix>` 재실행 시
  `already exists - start skipped` 로그가 출력되고 에러 없이 완료된다.

### 5.4 P1 CLI 오버라이드

- [ ] **AC-08** `herdr-team <prefix> --role-model pm=claude --dry-run` 출력에
  `herdr agent start <prefix>-pm --kind claude` 가 포함된다.
- [ ] **AC-09** `herdr-team <prefix> --role-model pm=agy:gemini-3.8-flash --dry-run` 출력에
  `herdr agent start <prefix>-pm --kind agy --pane "$BASE" -- --model gemini-3.8-flash` 가 포함된다.

### 5.5 P2 roles.conf 오버라이드

- [ ] **AC-10** `.herdr-team/roles.conf` 에 `pm = claude` 를 작성하고
  `herdr-team <prefix> --dry-run` 실행 시 출력에
  `herdr agent start <prefix>-pm --kind claude` 가 포함된다.
- [ ] **AC-11** `.herdr-team/roles.conf` 에 `pm = <unknown_kind>` 를 작성하고
  `herdr-team <prefix>` 실행 시 exit code 2 로 종료된다.

### 5.6 role_runtime() 내장 기본값

- [ ] **AC-12** 전역 KIND=`opencode` 이고 역할 오버라이드 없을 때,
  `role_runtime "pm"` 출력이 `agy ` (agy + 공백 + 빈 model)이다.
- [ ] **AC-13** 전역 KIND=`claude` 이고 역할 오버라이드 없을 때,
  `role_runtime "pm"` 출력이 `agy ` 이다. (PM은 KIND 무관 agy 고정)

### 5.7 opencode PM 케이스 (오버라이드 시)

- [ ] **AC-14** `--role-model pm=opencode` 지정 시 PM 기동 전에
  `opencode api post /api/session` 호출이 dry-run 출력에 포함된다.
- [ ] **AC-15** PM kind가 `opencode` 일 때 `_need_opencode=1` 플래그가 설정되어
  `need_cmd opencode` 가 호출된다.

### 5.8 roles.conf에서 pm 키 허용

- [ ] **AC-16** `roles.conf` 에 `pm = agy` 를 작성해도 `exit 2` 없이 파싱된다.

### 5.9 dry-run 출력 완전성

- [ ] **AC-17** `--dry-run` 출력에서 PM rename 라인(`herdr pane rename "$BASE" "[1] PM"`)
  직후에 PM agent start 라인이 위치한다.

---

## 6. 참고 파일

| 파일 | 관련 내용 |
|------|-----------|
| `bin/herdr-team` line 283–303 | `role_runtime()` 현재 구현 |
| `bin/herdr-team` line 2072–2116 | 실행 모드 pane rename + agent start |
| `bin/herdr-team` line 1948–1975 | dry-run 모드 |
| `bin/herdr-team` line 305–326 | `roles_conf_load()` |
| `AGENTS.md` line 6, 21 | PM (agy) 역할 명세 |
| `til/2026-11-20-hybrid-agent-kind-and-role-model-override.md` | P1/P2/P3 우선순위 체계 |
| `docs/specs/role-model-config.md` | 역할별 모델 설정 전체 명세 |
