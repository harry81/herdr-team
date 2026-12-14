# TIL: 2026-12-14 에이전트 존재 판정 개선과 prefix 충돌 감지

## 1. 배경 및 문제 상황
- `herdr-team`은 "이미 그 이름의 에이전트가 있나?"를 `herdr agent list 2>/dev/null | grep -q -- "$agent"`로 판정하고 있었다.
- 증상 1: `dp-pm`이 떠 있는 상태에서 prefix `p`로 실행하면 `p-pm`이 `"dp-pm"`에 매칭되어 start를 생략하고 pane을 빈 셸로 방치.
- 증상 2: 다른 프로젝트(다른 cwd)의 `dp-planner`가 떠 있으면 "already exists"로 생략 → 새 팀의 pane이 빈 셸이 되고, 오케스트레이터 프롬프트가 타 프로젝트 에이전트로 전달.

## 2. 원인 분석 (Root Cause)
- **D1 부분 문자열 매칭**: `grep -q -- "$agent"`는 목록 전체 텍스트에 대한 부분 일치다. `p-pm` ⊂ `dp-pm`, `t-worker` ⊂ `xt-worker`처럼 접두·접미 일치가 모두 존재 판정으로 오인된다.
- **D2 이름 외 필드 매칭**: 같은 이유로 `cwd`(`/x/t-worker`)·`terminal_title`(`t-worker`)에 우연히 문자열이 들어 있어도 매칭된다. 비교 대상이 `herdr agent list` **출력 텍스트 전체**였기 때문.
- **D3 프로젝트 구분 없음**: 에이전트 이름은 herdr workspace 전역 네임스페이스라서, 이름이 같으면 다른 프로젝트의 에이전트도 "이미 존재"로 취급됐다.
- 실측(herdr 0.9.5) `herdr agent list`는 전 workspace 에이전트를 단일 JSON으로 출력하고, `name` 필드는 herdr-team이 시작한 에이전트에만 존재한다. `herdr agent get <target>`은 target 해석 규칙이 문서화돼 있지 않아 판정 원천으로 쓸 수 없다.

## 3. 해결 방안 및 구현 내용
1. **단일 판정 헬퍼 `agent_lookup` (`bin/herdr-team`)**:
   - `jq`로 `.name` **정확 일치**만 본다: `first(.result.agents[]? | select(.name == $n) | (.cwd // ""))`. `.agent`(kind)·`cwd`·`terminal_title`은 비교하지 않는다.
   - 반환 3경로 — `0` 존재(stdout=cwd), `1` 없음, `3` 목록 조회/파싱 불가(herdr 종료코드 비0, 비JSON, jq 부재). 반환 3은 경고 1줄(`agent.warn.list_unavailable`) 후 "없음"으로 관대 처리해 현행 동작을 유지한다.
   - 기존 판정 3곳(`pm_deferred_start` 멱등 검사, ROLES 시작 루프, PM 시작)을 `agent_lookup X >/dev/null`로 교체.
2. **`same_project` — 경로 접두 오판 방지**:
   - 에이전트 cwd가 프로젝트 루트(`CWD_HERDR`)와 **같거나 그 하위**일 때만 같은 프로젝트. 단순 접두 비교가 아니라 `${root}/*` 형태로 매칭해 `<tmp>/proj` vs `<tmp>/proj2`를 구분한다.
   - 상위 경로는 다른 프로젝트로 본다(`$HOME`에서 띄운 에이전트가 모든 프로젝트를 흡수하는 것을 방지). cwd 미보고(`""`)는 판정 불가라 같은 프로젝트로 간주.
3. **사전 충돌 점검 (부작용 이전)**:
   - 위치: #3의 단계 B(전체 이름 검증) **직후**, 템플릿/agents/`.opencode` 쓰기·AGENTS.md writeback·gitignore·권한 병합·`pane split/rename`·watcher·opencode 세션 발급·`agent start` 이전.
   - 대상은 `role_agent`(ROLES 전체) + `${PREFIX}-pm`. 충돌(존재 + 다른 프로젝트)은 **전부 수집한 뒤** 한 번에 출력하고 `exit 2`(첫 건에서 조기 중단하지 않음). 자동 추출 prefix면 `(prefix 'dp' was auto-detected)` 1줄 추가.
   - `--dry-run`에서도 실행(읽기 전용 조회), `--no-start`·`--templates-only`는 기동이 없으므로 생략, herdr 미설치면 무경고 생략.
4. **dry-run 계획 문자열**: 복사해 실행 가능해야 하므로 `herdr agent list | grep -q <name>` → `herdr agent list | jq -e --arg n <name> 'any(.result.agents[]?; .name == $n)' >/dev/null`로 교체(README 예시 포함). jq 프로그램은 single-quote로 감싸 생성해 복사-실행 시 `$n`이 셸 확장되지 않게 했다.
5. **기존 stub JSON 마이그레이션**: `tests/test_pm_auto_agent.sh`·`tests/test_pm_start_busy.sh`의 `HERDR_AGENT_LIST`는 bare 문자열(`t-pm`)이라 새 판정에서는 "비JSON → 조회 불가(3) → 없음"이 되어 기존 기대값이 깨진다. 공용 헬퍼 `agent_list_json <name>:<cwd> ...`를 두 파일에 두고 값만 JSON으로 바꿨다(assert 기대 문자열 수정 0건).

## 4. 검증 및 결과
- **T1** `bash tests/test_agent_identity.sh` (신규, `HERDR_AGENT_LIST_JSON` stub + 호출 기록 + `mktemp -d` git 저장소): Red `PASS=21 FAIL=41` → Green `PASS=62 FAIL=0`. AC-01~AC-19 전부 PASS.
- **T2 scoped**: `test_agent_identity` 62, `test_pm_auto_agent` 24, `test_pm_start_busy` 34, `test_agent_session` 75, `test_prefix_validation` 44, `test_preset` 462, `test_tui_i18n` 377 — 전부 FAIL=0.
- **T3 full regression**: 24개 중 23개 rc=0. `tests/test_tui_layout.sh`만 pre-existing 실패(무변경 HEAD에서 동일 4건 재현) → 회귀 0건.
- AC-20 자기 점검: `git diff -U0 tests/test_pm_auto_agent.sh tests/test_pm_start_busy.sh | grep -E '^[-+].*assert' | wc -l` → `0`.

## 5. 교훈 및 Best Practice
- CLI 목록 판정에서 `grep -q`는 "텍스트에 그 조각이 있나"를 답할 뿐 "그 항목이 있나"를 답하지 않는다. 존재 판정은 반드시 구조화된 필드(JSON)의 **정확 일치**로 해야 한다.
- 판정 함수는 "있음/없음" 2값으로 부족하다. 조회 실패(도구 없음·비JSON·종료코드 비0)를 **세 번째 반환값**으로 분리해야 경고와 관대 처리를 정책대로 결정할 수 있다.
- 경로 비교는 문자열 접두가 아니라 구분자까지 포함한 접두(`root/`)로 해야 `proj`/`proj2` 같은 형제 디렉터리 오판을 막는다.
- 전역 네임스페이스를 공유하는 자원(에이전트 이름)은 **부작용 이전에** 충돌을 검사해야 한다. 충돌은 수집 후 일괄 보고해야 사용자가 한 번에 다른 prefix를 고를 수 있다.
- dry-run 계획 문자열은 문서이자 복사-실행 코드다. 판정 의미가 바뀌면 계획 문자열과 README 예시도 함께 바꿔야 문서가 거짓말하지 않는다.
