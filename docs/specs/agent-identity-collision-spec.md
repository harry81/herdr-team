# 에이전트 존재 판정 개선 및 prefix 충돌 감지 명세

- 이슈: https://github.com/harry81/herdr-team/issues/4 (관련: #3)
- 대상: `bin/herdr-team`, `README.md`, 기존 테스트 stub
- 범위: (1) 에이전트 존재 판정을 이름 정확 일치 + cwd 기반으로 일원화, (2) 다른 프로젝트와의 prefix 충돌 사전 감지
- 범위 외(후속): `start_agent()` 단일화, herdr `.error.code` 분류 노출

---

## 1. 배경

### 1.1 현재 판정 방식

```bash
herdr agent list 2>/dev/null | grep -q -- "$agent"
```

| 위치 | 용도 |
|------|------|
| `bin/herdr-team:1728` | `pm_deferred_start` 멱등 검사 |
| `bin/herdr-team:2279` | ROLES 시작 루프 |
| `bin/herdr-team:2309` | PM 시작 |
| `bin/herdr-team:2123, 2126, 2129, 2151, 2153, 2155` | dry-run 계획 출력 문자열 |
| `README.md:179` | 계획 출력 예시 |

### 1.2 herdr 출력 형식 (실측, herdr 0.9.5)

`herdr agent list` → 전 workspace 에이전트를 단일 JSON으로 출력:

```json
{"id":"cli:agent:list","result":{"agents":[
  {"agent":"agy","name":"dp-pm","cwd":"/home/hm/work/projects/3d_printer","pane_id":"w3H:pH","workspace_id":"w3H", "terminal_title":"agy", ...},
  {"agent":"agy","cwd":"/home/hm/work/SecondBrain", ...}
],"type":"agent_list"}}
```

- `name`은 herdr-team이 시작한 에이전트에만 존재(사용자가 직접 띄운 에이전트는 `name` 없음).
- 에이전트 이름은 **workspace 전역 네임스페이스** — 현재 한 호스트에 `sb-`, `cep-`, `ad-`, `ht-`, `dp-` 팀이 공존.
- `herdr agent get <target>`도 존재하나 target 해석 규칙(이름/pane id/terminal id 등)이 문서화돼 있지 않으므로 **판정 원천으로 쓰지 않는다**.

### 1.3 결함

| # | 결함 | 재현 |
|---|------|------|
| D1 | 부분 문자열 매칭 | `dp-pm` 실행 중 + prefix `p` → `p-pm`이 `"dp-pm"`에 매칭 → start 생략, pane 빈 셸 방치 |
| D2 | 이름 외 필드 매칭 | `cwd`/`terminal_title`에 `ht-worker` 문자열이 포함되면 매칭 |
| D3 | 타 프로젝트 충돌 미감지 | 다른 cwd의 `dp-planner`가 실행 중이면 "already exists"로 생략 → 새 팀 pane 빈 셸, 오케스트레이터 프롬프트가 타 프로젝트 에이전트로 전달 |

---

## 2. 설계

### 2.1 단일 판정 헬퍼

```bash
# herdr agent list에서 .name 정확 일치 에이전트의 cwd를 출력.
# 반환: 0 = 존재(stdout에 cwd), 1 = 없음, 3 = 목록 조회/파싱 불가
agent_lookup() { # $1=name
  local out
  out="$(herdr agent list 2>/dev/null)" || return 3
  [[ -n "$out" ]] || return 1
  printf '%s' "$out" | jq -er --arg n "$1" \
    'first(.result.agents[]? | select(.name == $n) | (.cwd // ""))' 2>/dev/null && return 0
  # jq 실패: 존재하지 않음(exit 1, null) vs JSON 아님 구분
  printf '%s' "$out" | jq -e . >/dev/null 2>&1 && return 1
  return 3
}
```

- 비교 대상은 **`.name` 필드 하나**, 정확 일치(`==`). `.agent`(kind), `cwd`, `terminal_title` 등은 비교하지 않는다.
- 반환 3(herdr 조회 실패·비JSON) 처리: 경고 1줄(`agent.warn.list_unavailable`) 후 "없음"으로 간주(현행 동작과 동일한 관대 처리). 같은 실행 중 경고는 1회만.

### 2.2 같은 프로젝트 판정

```bash
# $1=agent cwd. 같은 프로젝트면 0.
same_project() {
  local a="${1%/}" root="${CWD_HERDR%/}"
  a="${a%\\}"; root="${root%\\}"
  [[ -n "$a" ]] || return 0            # cwd 미보고 → 판정 불가, 같은 프로젝트로 간주(현행 유지)
  [[ "$a" == "$root" || "$a" == "$root/"* || "$a" == "$root\\"* ]]
}
```

- 기준 경로는 `CWD_HERDR`(Windows는 `cygpath -w` 결과, herdr 보고 형식과 동일).
- 에이전트 cwd가 프로젝트 루트와 **같거나 그 하위**면 같은 프로젝트. 상위 경로 관계는 다른 프로젝트로 본다(`$HOME`에서 띄운 에이전트가 모든 프로젝트를 흡수하는 것을 막기 위함).

### 2.3 사전 충돌 점검 (부작용 이전)

**위치**: #3 단계 B(전체 이름 검증) 직후, 템플릿 쓰기·pane split·watcher·세션 발급 이전.

**적용 조건**: `--templates-only` 아님 **그리고** `--no-start` 아님. `--dry-run`에서도 실행(읽기 전용 조회). herdr 미설치(`HERDR_TEAM_SKIP_CHECK=1` 경로)면 경고 없이 생략.

**동작**: 대상 이름 = `role_agent`(ROLES 전체) + `${PREFIX}-pm`. 각 이름에 대해:

| `agent_lookup` 결과 | `same_project` | 처리 |
|---|---|---|
| 1 (없음) | – | 통과 |
| 0 (존재) | 참 | 통과 (시작 단계에서 기존처럼 `agent.log.exists`로 재사용) |
| 0 (존재) | 거짓 | **충돌**로 수집 |
| 3 (조회 불가) | – | 경고 1회 후 통과 |

충돌이 1건 이상이면 전부 출력 후 `exit 2`:

```
error: prefix 'dp' collides with agents running in another project
  dp-planner  -> /home/hm/work/projects/other
  dp-pm       -> /home/hm/work/projects/other
  this run    :  /home/hm/work/projects/3d_printer
  try : herdr-team <another-prefix>   (agent names are global across herdr workspaces)
```

자동 추출 prefix에서 충돌하면 마지막 줄에 `(prefix 'dp' was auto-detected)` 1줄을 추가한다.

### 2.4 시작 단계 교체

`:1728, :2279, :2309`의 `herdr agent list | grep -q -- X`를 `agent_lookup X >/dev/null`(반환 0일 때만 "존재")로 교체. 시작 직전에는 같은 프로젝트 여부를 다시 검사하지 않는다(2.3에서 이미 차단; 사전 점검과 시작 사이 경합은 범위 외).

### 2.5 dry-run 계획 출력 및 README

계획 문자열의 `herdr agent list | grep -q <name> ||`를 다음으로 교체:

```
+ herdr agent list | jq -e --arg n <name> 'any(.result.agents[]?; .name == $n)' >/dev/null || herdr agent start <name> ...
```

`README.md:179` 예시도 동일하게 갱신. 계획 출력은 사용자가 복사해 실행할 수 있으므로 정확 일치 의미가 유지돼야 한다.

### 2.6 메시지 키 (MSG_KEYS 등록)

| 키 | 출력 |
|----|------|
| `agent.err.collision` | `error: prefix '%s' collides with agents running in another project` |
| `agent.err.collision.item` | `  %-12s -> %s` (이름, 점유 cwd) |
| `agent.err.collision.here` | `  this run    :  %s` |
| `agent.err.collision.try` | `  try : herdr-team <another-prefix>   (agent names are global across herdr workspaces)` |
| `agent.err.collision.auto` | `  (prefix '%s' was auto-detected)` |
| `agent.warn.list_unavailable` | `WARN: herdr agent list unavailable or not JSON - collision check skipped` |

### 2.7 기존 테스트 stub 마이그레이션

`tests/test_pm_auto_agent.sh:117`, `tests/test_pm_start_busy.sh:56`의 `HERDR_AGENT_LIST`는 현재 bare 문자열(`t-pm`)을 출력한다. 정확 일치 판정에서는 "비JSON → 조회 불가(3) → 없음"으로 처리되어 기존 기대값(재사용)이 깨지므로, stub이 1.2 형식 JSON을 출력하도록 갱신한다. 테스트 공용 헬퍼 `agent_list_json <name>:<cwd> ...`(가칭) 도입 권장. 기존 케이스의 기대 결과는 변경하지 않는다.

---

## 3. 인수 체크리스트 (Acceptance Checklist)

테스트 파일: `tests/test_agent_identity.sh` (신규). herdr stub은 `HERDR_AGENT_LIST_JSON` 환경변수의 JSON을 `agent list` 응답으로 출력하고, `agent start`/`pane split` 호출을 파일에 기록한다. 각 케이스는 `mktemp -d` git 저장소를 CWD로 사용한다.

**판정 정확성 (D1·D2)**

- [ ] **AC-01** agent list에 `{"name":"dp-pm","cwd":"/other"}`만 있을 때 prefix `p`로 실행 → `p-pm`, `p-planner` 등 전원 `agent start` 호출됨, 출력에 `p-pm already` 없음.
- [ ] **AC-02** agent list에 `name` 없는 에이전트의 `cwd`/`terminal_title`이 `"/x/t-worker"`, `"t-worker"`일 때 prefix `t` → `t-worker` `agent start` 호출됨.
- [ ] **AC-03** agent list에 `{"name":"t-worker","cwd":"<CWD>"}`가 있을 때 prefix `t` → `t-worker` `agent start` 미호출, `agent.log.exists` 출력, 종료코드 0.
- [ ] **AC-04** `agent_lookup` 단위: 정확 일치 0 + cwd 출력 / 접두·접미 일치(`t-worke`, `xt-worker`) 1 / 빈 출력 1 / 비JSON `garbage` 3 / herdr 종료코드 1 → 3.

**충돌 감지 (D3)**

- [ ] **AC-05** agent list에 `{"name":"dp-planner","cwd":"/other/proj"}`, CWD=`<tmp>/3d_printer`, prefix `dp` 명시 → 종료코드 2.
- [ ] **AC-06** AC-05에서 stub 기록에 `pane split`, `pane rename`, `agent start` 0회, opencode 세션 요청 0회, CWD에 `agents/dp-*.md`·`.opencode/agents/dp-*.md`·`.herdr-team/watcher.pid` 미생성.
- [ ] **AC-07** AC-05 stderr에 `collides`, `dp-planner`, `/other/proj`, `<tmp>/3d_printer`, `another-prefix`가 모두 포함.
- [ ] **AC-08** 충돌 2건(`dp-planner`, `dp-pm`) → stderr에 두 이름 모두 나열(첫 충돌에서 조기 중단하지 않음).
- [ ] **AC-09** prefix 미지정, 디렉터리명 `3d_printer`(자동 `dp`) + AC-05 목록 → 종료코드 2, stderr에 `was auto-detected` 포함.
- [ ] **AC-10** 같은 프로젝트 재사용: `{"name":"dp-planner","cwd":"<CWD>"}` 및 `{"name":"dp-worker","cwd":"<CWD>/src"}` → 종료코드 0, 두 에이전트 `agent start` 미호출.
- [ ] **AC-11** 상위 경로는 다른 프로젝트: `{"name":"dp-planner","cwd":"<CWD의 부모>"}` → 종료코드 2.
- [ ] **AC-12** 경로 접두 오판 방지: CWD=`<tmp>/proj`, 에이전트 cwd=`<tmp>/proj2` → 충돌(종료코드 2).
- [ ] **AC-13** `--dry-run` + AC-05 → 종료코드 2 (사전 점검 실행).
- [ ] **AC-14** `--no-start` 또는 `--templates-only` + AC-05 → 충돌 점검 생략, 종료코드 0.
- [ ] **AC-15** agent list가 비JSON(`garbage`) → `WARN: herdr agent list unavailable` 정확히 1회, 종료코드 0, 전원 `agent start` 호출.

**출력·문서·회귀**

- [ ] **AC-16** `--dry-run` 계획 출력에 `grep -q` 문자열 없음, `.name == $n` 포함.
- [ ] **AC-17** `README.md`에 `herdr agent list | grep -q` 문자열 없음.
- [ ] **AC-18** `grep -n 'agent list.*grep -q' bin/herdr-team` 결과 0건.
- [ ] **AC-19** 신규 메시지 키 6종 `MSG_KEYS` 등록, `tests/test_tui_i18n.sh` PASS.
- [ ] **AC-20** stub 마이그레이션 후 `tests/test_pm_auto_agent.sh`, `tests/test_pm_start_busy.sh`, `tests/test_agent_session.sh`, `tests/test_prefix_validation.sh`, `tests/test_preset.sh` PASS, 기존 케이스 기대값 무변경(diff에서 assert 기대 문자열 수정 0건).

## 4. 태스크 분해

1. (Red) `tests/test_agent_identity.sh` 작성 — AC-01~AC-18.
2. 기존 stub JSON 마이그레이션 (AC-20 선행).
3. `agent_lookup` + `same_project` 구현, 시작 단계 3곳 교체 (AC-01~04).
4. 사전 충돌 점검 + 메시지 키 (AC-05~15, 19).
5. dry-run 계획 출력·README 갱신 (AC-16~18).
6. T2 scoped 회귀 (AC-20). blast radius는 `docs/specs/test-tiering-spec.md` 규칙에 따름.
