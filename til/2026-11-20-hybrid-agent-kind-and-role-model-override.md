# TIL: 2026-11-20 멀티 에이전트 역할별 실행 스펙(Kind/Model) 분리 및 프로젝트별 오버라이드 계층 설계

## 1. 배경 및 문제 상황
- **기존 구조의 한계**:
  - `herdr-team`은 전역 단일 `--kind`(기본: `opencode`)로 모든 역할 pane(`orchestrator`, `planner`, `worker`, `reviewer`)을 일괄 기동함.
  - OpenCode v2의 세션 사전 생성 경로(`POST /api/session`)를 통해 `planner`만 `opencode-go/deepseek-v4-pro`로 하드코딩 지정되어 있었음.
  - 사용자는 기획/설계 단계의 `planner`를 `agy`(Google Antigravity) 엔진으로 기동하는 **하이브리드 팀 구조**를 기본으로 원하며, 프로젝트마다 다른 모델/엔진으로 유연하게 교체할 수 있는 프로젝트별 설정 체계를 필요로 함.

## 2. 핵심 원인 및 아키텍처 분석
- **Kind vs Model의 개념적 분리**:
  - `agy`는 단순한 LLM 모델 식별자가 아닌, 독립된 에이전트 CLI 엔진(`kind`)임.
  - 따라서 단순 `model` 교체뿐만 아니라, 역할별로 기동 엔진(`kind`) 자체가 달라지는 **역할별 런타임 스펙(`kind[:model]`) 분리**가 필수적임.
- **우선순위 계층(Precedence Hierarchy) 부재**:
  - 하드코딩된 값 대신 `CLI 인자` > `프로젝트 로컬 설정` > `내장 기본값`의 명확한 우선순위와 Fallback 규칙이 요구됨.
  - 프로젝트 설정은 Git 저장소를 오염시키지 않도록 기존 `.gitignore` 대상인 `.herdr-team/` 관례를 준수해야 함.

## 3. 해결 방안 및 구현 내용

### 1) 역할 실행 스펙 문법 표준화 (`kind[:model]`)
- `<kind>`: 엔진 기본 모델로 기동 (예: `agy`)
- `<kind>:<model>`: 특정 모델 지정 기동 (예: `agy:gemini-3.8-flash`, `opencode:opencode-go/deepseek-v4-pro`)
- `<provider>/<model>`: 레거시 호환 문법 (자동으로 `opencode:<provider>/<model>`로 해석)
- `inherit`: 전역 기본 kind 상속 및 모델 무지정

### 2) 우선순위 계층 정의 (Last-Non-Empty Resolution)
1. **P1 (CLI 플래그)**: `--planner-model <spec>` 또는 `--role-model <role>=<spec>` (반복 지정 가능)
2. **P2 (프로젝트 설정 파일)**: `.herdr-team/roles.conf` (`<role> = <spec>` 포맷)
3. **P3 (내장 기본값)**: `planner`는 기본 base kind가 `opencode`일 때 `agy`로 승격 기동, 나머지 역할은 `inherit`

### 3) 역할별 차별화 기동 및 안전성 가드레일
- `kind == opencode`: 기존과 같이 `opencode api post /api/session`으로 payload에 `model` 주입하여 사전 세션 생성 후 세션 ID 전달.
- `kind != opencode` (예: `agy`): `wait_pane_ready` 후 `herdr agent start <agent> --kind <kind> ... [-- --model <model>]`로 기동.
- **Fail-Fast 유효성 검증**: 미지원 kind나 금지된 특수문자가 포함된 경우 조용히 폴백하지 않고 `exit 2`로 즉시 중단하여 설정 오류 방지.
- **Payload 3단 분기 버그 픽스**: `openrouter/anthropic/claude-3.5-sonnet` 등 3단 구분자 모델 파싱 시 `model.id`가 잘려나가던 문제를 정규식/슬라이싱 정교화로 해결.

## 4. 검증 및 결과
- **T1 단위 테스트**: `test_agent_session.sh` (75 cases), `test_role_runtime.sh` (44 cases) All PASS.
- **T2 Scoped 회귀 테스트**: `scripts/testmap.sh`에 매핑된 11개 스위트 총 1,228개 테스트 전체 통과 (0 fail).
- **명세 인수 체크리스트(AC-1 ~ AC-12)** 전건 검증 완료.

## 5. 교훈 (Best Practice)
- 멀티 에이전트 환경에서 각 역할의 성격(기획, 코딩, 리뷰)에 맞춰 특화된 엔진(예: 기획은 agy, 구현/리뷰는 opencode)을 하이브리드로 조합하면 팀 효율을 극대화할 수 있다.
- 역할별 런타임 스펙을 다룰 때는 `kind`와 `model`의 직교성을 고려한 확장성 있는 문법 체계(`<kind>[:<model>]`)와 명확한 오버라이드 계층을 구축해야 유지보수가 용이하다.
