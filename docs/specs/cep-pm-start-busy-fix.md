# cep-pm agent start 실패(agent_pane_busy) 버그 수정 명세

- 대상: `bin/herdr-team` `setup_panes()` PM 기동 블록 (워킹트리 기준 L2137–L2168), dry-run 출력부(L1952–L1965)
- 관련 명세: `pm-agy-auto-agent-spec.md`(PM 자동 기동), `pane-busy-resolution-spec.md`·`pane-ready-flaky-spec.md`(wait_pane_ready), `contract-guardrail-spec.md`(계약 A/B/C)
- 환경: herdr 0.9.5 (`herdr agent start --pane` 도움말: "Existing pane at an interactive shell prompt")

---

## 1. 재현

```
$ ht cep --preset dev          # base pane = w3G:pC 에서 실행
...
herdr agent start cep-pm --kind agy --pane w3G:pC
{"error":{"code":"agent_pane_busy","message":"agent target pane w3G:pC is not an available shell"}}
error: cep-pm agent start failed/timed out (pane w3G:pC) - pane left at shell; re-run or start manually
```

- 역할 에이전트(orchestrator/planner/worker/reviewer)는 정상 기동, **PM만 실패**하고 `exit 1`.

## 2. 원인 분석 (코드 경로)

| # | 사실 | 근거 |
|---|------|------|
| F1 | `base_pane` = `herdr pane current` 결과 = **ht(herdr-team) 프로세스가 실행 중인 pane 자신** | `bin/herdr-team` L1997–L2002 (실패 시 `$HERDR_PANE_ID` fallback — 동일 pane) |
| F2 | PM은 `--pane "$base_pane"` 으로 기동 | L2151–L2162 |
| F3 | `herdr agent start` 는 대상 pane의 foreground가 **interactive shell 프롬프트**일 때만 수락. foreground가 다른 프로세스면 즉시 `agent_pane_busy` | herdr 0.9.5 help, `tests/test_pane_ready.sh` 헤더 R1 실측 |
| F4 | ht 실행 중 base pane의 foreground process group = `bash bin/herdr-team` (셸 아님). ht가 **동기 실행 중인 한** 이 pane은 절대 가용 셸이 될 수 없다 | `pane_shell_foreground()` 판정식(L1311–L1316): pgid ≠ shell_pid |
| F5 | 커밋 `4d3d927` 판: PM 기동 전 `wait_pane_ready "$base_pane"` → F4 때문에 `READY_TIMEOUT_S`(20s)까지 대기 후 `start_abort` (= "timed out") | `git show 4d3d927` |
| F6 | 워킹트리(미커밋) 판: `HERDR_PANE_ID == base_pane` 이면 wait 를 **건너뛰고** 바로 start → F3에 의해 즉시 `agent_pane_busy` → `agent.err.start_fail` → `exit 1` | `git diff bin/herdr-team` L2143 |

**결론(가설 확정):** "대상 pane이 가용 셸이 아닌 상태에서 start가 진행되어 busy 판정"은 맞다. 단 일시적 race가 아니라 **구조적 자기 점유(self-occupancy)** 다. ht는 자기 자신이 foreground로 점유한 pane에 PM을 띄우려 하므로, 기다리면 타임아웃(F5), 안 기다리면 즉시 busy(F6)가 된다. 대기 시간 조정으로는 해결 불가.

부수 결함:
- D1: PM 실패가 `exit 1` 로 ht 전체를 실패 처리 — 이미 기동된 4개 역할이 있는데 종료코드가 실패.
- D2: dry-run 출력(L1952–L1965)은 PM을 역할들 **앞**에, 실행 경로(워킹트리)는 **뒤**에 둔다 → dry-run이 실제 동작을 반영하지 않음. `tests/test_pm_auto_agent.sh` AC-04/AC-17 은 구 순서(PM 먼저)를 단정.

## 3. 수정 설계

### 3.1 결정: 자기 pane이면 "지연 기동(deferred start)"

ht 종료 후 셸 프롬프트가 복귀한 뒤 PM을 띄우는 **분리된 백그라운드 스타터**를 사용한다.

```
setup_panes()
  ├─ ROLES[] 기동 (변경 없음)
  └─ PM 기동
       ├─ base_pane ≠ self_pane  → 기존 동기 경로: wait_pane_ready → agent start
       └─ base_pane == self_pane → pm_deferred_start (백그라운드 분리) 후 ht 정상 종료(exit 0)
                                     └─ [detached] 부모 PID($$) 종료 대기
                                         → wait_pane_ready base_pane (셸 foreground 확정)
                                         → herdr agent start <prefix>-pm --kind <kind> --pane base_pane [...]
                                         → 결과를 로그 파일에 기록
```

- `self_pane` 판정: `${HERDR_PANE_ID:-}` 가 비어있지 않고 `== base_pane`. (`herdr pane current` 가 성공했는데 `HERDR_PANE_ID` 가 비어있으면 동기 경로 유지.)
- 기각 대안:
  - 대기 시간 증가 — F4로 무의미.
  - `exec herdr agent start` — foreground가 herdr CLI로 바뀔 뿐 셸이 아니므로 동일하게 busy.
  - PM 전용 신규 pane 분할 — 레이아웃·`[1] PM` 규약(pm-agy-auto-agent-spec) 변경 범위가 큼.

### 3.2 구현 지침

1. **내부 서브커맨드** `herdr-team --internal-pm-start` 추가(사용자 help 비노출). 인자:
   `--pane <ID> --agent <NAME> --kind <KIND> [--model <M>] [--session <SID>] --parent-pid <PID> --log <PATH>`.
   - 동일 스크립트 재호출로 `wait_pane_ready`/`run`/`msg` 를 재사용한다(로직 중복 금지).
   - 처리 순서: (a) `kill -0 <PID>` 가 실패할 때까지 대기, 상한 `HERDR_TEAM_PM_DEFER_PARENT_TIMEOUT_S`(기본 30s) — **sleep 루프 대신** `herdr pane wait-output ... --timeout 500` 페이싱(기존 wait_pane_ready 관례) 사용 가능; (b) `wait_pane_ready <pane>`; (c) `herdr agent list` 에 이미 있으면 `agent.log.exists` 후 종료 0; (d) `herdr agent start ... --timeout "$HT_AGENT_START_TIMEOUT_MS"`.
2. **스폰** (`pm_deferred_start`): `nohup "$SCRIPT_PATH" --internal-pm-start ... >>"$LOG" 2>&1 </dev/null &` 후 `disown`. `setsid` 가 있으면 앞에 붙이고, 없으면(Git Bash/Windows) 생략.
   - 로그 경로: `$CWD/.herdr-team/pm-start.log` (디렉터리 없으면 생성).
   - opencode kind 인 경우 세션 ID(`opencode_session_for`)는 **스폰 전 부모에서** 발급해 `--session` 으로 전달.
3. **사용자 고지**: 스폰 직후 msg 키 `agent.log.pm_deferred` 출력 — en: `info: %s will start in pane %s after ht exits (log: %s)`, ko 동등 문구. `MSG_KEYS` 에 등록(i18n 테스트 대상).
4. **D1 수정**: PM 기동 실패(동기 경로 포함)는 `msg agent.err.start_fail` 출력 후 **경고로 강등**, ht 종료코드는 0 유지. 역할(ROLES[]) 실패는 기존대로 `exit 1`.
5. **D2 수정**: dry-run 출력 순서를 실행 경로와 일치시킨다 — PM 블록을 ROLES[] start 루프 **뒤**로 이동. 자기 pane 케이스 표기는 dry-run에서 다음 한 줄로 고정:
   `+ [deferred] herdr-team --internal-pm-start --pane "$BASE" --agent <prefix>-pm --kind <kind> ...`
   (dry-run은 HERDR_PANE_ID 와 무관하게 결정적으로 출력하기 위해 `HERDR_PANE_ID` 존재 시 deferred, 부재 시 기존 `wait_pane_ready "$BASE"` + start 2줄.)
   `tests/test_pm_auto_agent.sh` AC-04/AC-17 기대값을 새 순서로 갱신한다(테스트 수정은 worker 소관).
6. 기존 `wait_pane_ready`, `pane_shell_foreground`, ROLES[] 루프는 **변경 금지**.

### 3.3 계약 B — Fail-Stop 반영

**(a) worker 구현 절차 (파이프라인 계약 B)**
- 동일 원인으로 2회 실패(예: 같은 AC가 같은 이유로 2회 Red 유지, 같은 herdr 에러 코드 2회) 시 즉시 중단하고 아래 형식으로 보고:
  ```
  [FAIL-STOP] cep-pm-start-busy-fix
  원인: <에러 코드/메시지 원문>
  시도: 1) <조치> → <결과>  2) <조치> → <결과>
  재개 조건: <필요한 결정/환경>
  ```
- 설정 deny·명시적 Reject: 1회째 즉시 중단·보고. 승인 대기 ask 팝업은 정상 흐름으로 대기하되 동일 팝업 2회 연속 미해소/시간 초과 시 보고 후 중단.
- 라이브 herdr 검증(AC-L*)이 환경 부재로 불가하면 재시도하지 말고 `[FAIL-STOP]` 대신 "라이브 미검증" 으로 명시 후 reviewer 단계로 넘긴다.

**(b) 런타임 동작에도 동일 원칙 적용 (재시도 예산 2)**
- 지연 스타터는 `agent start` 를 최대 2회 시도한다. 2회째도 **동일 에러 코드**(예: `agent_pane_busy`)면 재시도 중단, 로그에 `[FAIL-STOP] pm-start: <code> x2 — pane <ID>; run: herdr agent start <agent> --kind <kind> --pane <ID>` 기록 후 종료코드 1.
- 부모 종료 대기 또는 `wait_pane_ready` 타임아웃은 재시도 없이 1회째 즉시 `[FAIL-STOP]` 기록(원인이 환경 점유라 재시도 무의미).
- 무한 대기 금지: 모든 대기 상한 합 ≤ `30s + READY_TIMEOUT_S + 2×HT_AGENT_START_TIMEOUT_MS/1000`.

## 4. 인수 체크리스트 (계약 A — 기계 검증)

신규 테스트 파일: `tests/test_pm_start_busy.sh` (herdr 는 PATH 선두 stub 스크립트로 모킹; stub은 호출 인자를 `$WORK/herdr.calls` 에 기록하고 시나리오 env로 응답 제어). `scripts/testmap.sh` 의 `bin/herdr-team` 매핑에 본 스위트와 `tests/test_pm_auto_agent.sh` 추가.

| ID | 기준 | 검증 명령 / 판정 |
|----|------|-----------------|
| AC-01 | 자기 pane(HERDR_PANE_ID==current)일 때 PM 동기 `agent start --pane <base>` 를 **호출하지 않는다** | stub 시나리오 self; `grep -c 'agent start t-pm' herdr.calls` 가 부모 종료 시점에 `0` |
| AC-02 | 자기 pane일 때 지연 스타터가 스폰되고 고지 메시지 출력 | ht stdout/stderr 에 `will start in pane` 포함 & `ps`/로그에 `--internal-pm-start` 존재 |
| AC-03 | 자기 pane일 때 ht 종료코드 0, 종료까지 ≤ 기존 대비 +2s (20s 대기 없음) | `rc==0` & 경과시간 `< 5s` (stub 즉시 응답) |
| AC-04 | 지연 스타터는 부모 종료 후 `wait_pane_ready` 성공 시 `agent start t-pm --kind agy --pane <base> --timeout <ms>` 를 정확히 1회 호출 | 부모 종료 후 로그 완료 대기(최대 10s, wait-output 페이싱 또는 테스트 측 bounded poll) → `grep -c` == `1` |
| AC-05 | 비자기 pane(HERDR_PANE_ID 비어있거나 다름)은 기존 동기 경로: `wait_pane_ready` → `agent start` 순서 유지 | stub 호출 로그에서 `pane process-info --pane <base>` 라인 번호 < `agent start t-pm` 라인 번호 |
| AC-06 | 런타임 Fail-Stop: stub이 `agent_pane_busy` 를 연속 반환하면 start 시도 **정확히 2회** 후 중단, 로그에 `[FAIL-STOP] pm-start: agent_pane_busy x2` | `grep -c 'agent start t-pm' == 2` & `grep -F '[FAIL-STOP] pm-start: agent_pane_busy x2' pm-start.log` |
| AC-07 | 부모 종료 대기/ready 타임아웃 시 start 0회 + 1회째 `[FAIL-STOP]` | `HERDR_TEAM_PM_DEFER_PARENT_TIMEOUT_S=1` + 살아있는 가짜 PID → `grep -c 'agent start' == 0` & 로그 `[FAIL-STOP]` |
| AC-08 | PM 실패(동기 경로)는 경고 강등: 역할 기동 성공 시 ht `rc==0`, stderr에 `cep-pm`/`t-pm agent start failed` 포함 | stub: PM start만 rc=1 → `rc==0` |
| AC-09 | 역할(ROLES[]) start 실패는 기존대로 `rc==1` (회귀 방지) | stub: `t-worker` start rc=1 → `rc==1` |
| AC-10 | 이미 `herdr agent list` 에 `t-pm` 존재 시 start 0회, `agent.log.exists` 출력 | stub list에 t-pm 포함 → `grep -c 'agent start t-pm' == 0` |
| AC-11 | dry-run: PM 블록이 마지막 역할 `agent start` 라인보다 **뒤** | `bash tests/test_pm_auto_agent.sh` 의 갱신된 AC-04/AC-17 PASS |
| AC-12 | dry-run + `HERDR_PANE_ID` 설정 시 `+ [deferred] herdr-team --internal-pm-start --pane "$BASE" --agent t-pm --kind agy` 라인 출력; 미설정 시 `wait_pane_ready "$BASE"` + start 라인 | `grep -F` 각각 1건 |
| AC-13 | opencode PM(`--role-model pm=opencode:<m>`)의 deferred 인자에 `--session` 포함, 세션 발급은 부모에서 1회 | dry-run 라인에 `--session` 포함 |
| AC-14 | msg 키 `agent.log.pm_deferred` 가 `MSG_KEYS` 및 en/ko 양쪽에 정의 | `bash tests/test_tui_i18n.sh` PASS |
| AC-15 | `--internal-pm-start` 는 `--help` 출력에 나타나지 않음 | `bin/herdr-team --help \| grep -c internal-pm-start` == `0` |
| AC-16 | `wait_pane_ready`/`pane_shell_foreground` 본문 무변경 | `git diff -U0 bin/herdr-team` 에 해당 함수 hunk 없음 & `bash tests/test_pane_ready.sh` PASS |
| AC-17 | T2 scoped 회귀 통과 | `scripts/testmap.sh` 산출 스위트 전부 `FAIL=0`; 고지 형식 `[T2 scoped] <command> → N passed in T s` |
| AC-L1 (라이브, reviewer) | 실제 herdr 0.9.5 세션에서 `ht cep --preset dev` 실행 → ht 종료 후 `herdr agent list` 에 `cep-pm`(kind agy) 등록, base pane이 agy 프롬프트 | `herdr agent list` 출력에 `cep-pm` 1건 & `pm-start.log` 에 성공 라인 |
| AC-L2 (라이브, reviewer) | 재실행(멱등): 이미 cep-pm 존재 시 중복 start 없음 | `pm-start.log` 또는 stdout 에 exists 메시지, agent list의 cep-pm 1건 |

## 5. Task Breakdown (worker, TDD)

1. **Red**: `tests/test_pm_start_busy.sh` + herdr stub 작성, AC-01~AC-13·AC-15 실패 확인. `tests/test_pm_auto_agent.sh` AC-04/AC-17 기대 순서 갱신.
2. **Green-1**: `--internal-pm-start` 파서 + 처리 함수(부모 대기 → wait_pane_ready → exists 체크 → start 최대 2회, Fail-Stop 로그).
3. **Green-2**: `pm_deferred_start` 스폰 + self_pane 분기 + `agent.log.pm_deferred` i18n.
4. **Green-3**: PM 실패 경고 강등(D1), dry-run 순서/표기 정합(D2).
5. **T2**: `scripts/testmap.sh` 매핑 추가 후 scoped 회귀 1회(실패 시 수정 후 1회 재실행, 재실패 시 T3 승격 보고).
6. 각 단계에서 §3.3(a) Fail-Stop 규칙 준수.

## 6. 범위 외

- herdr 본체의 `agent_pane_busy` 판정 로직 변경.
- 레이아웃(PM pane 위치/번호) 변경.
- 커밋/푸시(오케스트레이터·사용자 결정).
