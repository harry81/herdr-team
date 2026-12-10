### [기획/설계 명세서]

#### 1. 요구사항 요약 & 목표
- **배경**: Herdr에서 동일 디렉토리에 여러 탭을 띄워 각 탭마다 서로 다른 `{{PREFIX}}` 팀을 동시에 운영할 때, 에이전트 간 협업이 자기 탭과 자기 `{{PREFIX}}`를 벗어나 다른 탭이나 다른 팀의 에이전트를 호출하는 사고를 방지해야 한다.
- **목표**: 팀 정의서(`AGENTS.md` 계열) 및 오케스트레이터 역할 정의(`ROLE-orchestrator.md` 계열) 템플릿 9개에 **탭·prefix 완전 분리 규칙**을 일관되게 추가한다.
- **대상 파일 (9개)**:
  1. `templates/AGENTS.md`
  2. `templates/dev/AGENTS.md`
  3. `templates/pkm/AGENTS.md`
  4. `templates/mkt/AGENTS.md`
  5. `templates/research/AGENTS.md`
  6. `templates/creator/AGENTS.md`
  7. `templates/biz/AGENTS.md`
  8. `templates/opencode-agents/ROLE-orchestrator.md`
  9. `templates/pkm/agents/ROLE-orchestrator.md`
- **필수 규칙 내용**:
  1. 에이전트는 자기 `{{PREFIX}}`와 현재 탭에 속한 에이전트에게만 요청한다.
  2. 다른 탭에 속한 에이전트 호출은 절대 금지다.
  3. 다른 prefix 에이전트 호출은 절대 금지다.
  4. `herdr agent list`로 조회할 때는 자기 `{{PREFIX}}` 이름과 자기 탭 ID로 대상을 식별·필터링한다. 유사한 이름이라도 다른 prefix나 다른 탭이면 대상에서 제외한다.
  5. `ROLE-orchestrator` 2개 파일은 필수 규칙 섹션에도 이 분리 규칙을 반영한다.

#### 2. 아키텍처 & 데이터 흐름 (파일별 삽입 위치 및 문체)
- **플레이스홀더 규칙**: 모든 템플릿에서 기존 문서 관례대로 `{{PREFIX}}` 템플릿 변수를 사용한다.
- **파일별 삽입 위치**:
  1. `templates/AGENTS.md`: `### 1.1 ⚠️ PM 가드레일 (Strict Guardrails for PM)` 섹션(L41~60) 말미에 탭·prefix 완전 분리 규칙 항목을 추가한다.
  2. `templates/dev/AGENTS.md`: `### 1.1 ⚠️ 가드레일 (Strict Guardrails for PM & Orchestrator)` 섹션(L46~75) 말미에 탭·prefix 완전 분리 규칙 항목을 추가한다.
  3. `templates/pkm/AGENTS.md`: `### 1.1 ⚠️ 가드레일 (Strict Guardrails for PM & Orchestrator)` 섹션(L52~73) 말미에 탭·prefix 완전 분리 규칙 항목을 추가한다.
  4. `templates/mkt/AGENTS.md`: `### 1.1 ⚠️ 가드레일 (Strict Guardrails for PM & Orchestrator)` 섹션(L45~65) 말미에 탭·prefix 완전 분리 규칙 항목을 추가한다.
  5. `templates/research/AGENTS.md`: `### 1.1 ⚠️ 가드레일 (Strict Guardrails for PM & Orchestrator)` 섹션(L45~65) 말미에 탭·prefix 완전 분리 규칙 항목을 추가한다.
  6. `templates/creator/AGENTS.md`: `### 1.1 ⚠️ 가드레일 (Strict Guardrails for PM & Orchestrator)` 섹션(L45~65) 말미에 탭·prefix 완전 분리 규칙 항목을 추가한다.
  7. `templates/biz/AGENTS.md`: `### 1.1 ⚠️ 가드레일 (Strict Guardrails for PM & Orchestrator)` 섹션(L46~) 말미에 탭·prefix 완전 분리 규칙 항목을 추가한다.
  8. `templates/opencode-agents/ROLE-orchestrator.md`: `## 필수 규칙`(L64~69)과 `## 위임 프로토콜`(L70~85)에 기존 문체와 일관되게 탭·prefix 완전 분리 규칙을 추가한다.
  9. `templates/pkm/agents/ROLE-orchestrator.md`: `## 2. 핵심 원칙 (Core Rules)`(L10~17)에 탭·prefix 완전 분리 규칙을 추가한다.

#### 3. 작업 분할 (Task Breakdown)
1. **[Task 1] `AGENTS.md` 계열 7개 파일 업데이트**:
   - `templates/AGENTS.md`, `templates/dev/AGENTS.md`, `templates/pkm/AGENTS.md`, `templates/mkt/AGENTS.md`, `templates/research/AGENTS.md`, `templates/creator/AGENTS.md`, `templates/biz/AGENTS.md`의 가드레일 섹션 말미에 탭·prefix 완전 분리 규칙(4대 원칙 포함)을 추가한다.
2. **[Task 2] `ROLE-orchestrator.md` 계열 2개 파일 업데이트**:
   - `templates/opencode-agents/ROLE-orchestrator.md`의 `## 필수 규칙` 및 `## 위임 프로토콜`에 분리 규칙을 추가한다.
   - `templates/pkm/agents/ROLE-orchestrator.md`의 `## 2. 핵심 원칙 (Core Rules)`에 분리 규칙을 추가한다.
3. **[Task 3] 템플릿 치환 및 정합성 검증**:
   - 모든 대상 파일에서 `{{PREFIX}}` 플레이스홀더 사용 및 5대 요구사항 반영 여부를 검증한다.

#### 4. 주의사항 & 엣지 케이스
- 동일 디렉토리에 여러 탭이 열려 있고 에이전트 역할명(예: `worker`, `reviewer`)이 유사하거나 동일하더라도 `{{PREFIX}}`와 탭 ID가 모두 일치하는 대상만 호출해야 한다.
- `{{PREFIX}}` 외의 임의 변수명(`$PREFIX`, `<PREFIX>` 등)을 혼용하지 않는다.
- 기존 가드레일 및 필수 규칙의 번호 매김·마크다운 들여쓰기·문체를 훼손하지 않는다.

#### 5. 인수 체크리스트 (Acceptance Checklist — 필수)
- [ ] AC-1: 대상 9개 파일 모두에 탭·prefix 완전 분리 규칙이 포함되어 있다 (`rg -l "herdr agent list" templates/AGENTS.md templates/dev/AGENTS.md templates/pkm/AGENTS.md templates/mkt/AGENTS.md templates/research/AGENTS.md templates/creator/AGENTS.md templates/biz/AGENTS.md templates/opencode-agents/ROLE-orchestrator.md templates/pkm/agents/ROLE-orchestrator.md | wc -l` == 9).
- [ ] AC-2: 대상 9개 파일 모두에 다른 탭 호출 금지 및 다른 prefix 호출 금지 규칙이 명시되어 있다 (`rg -c "다른 탭|다른 prefix" <대상 9개 파일>` 모두 1 이상).
- [ ] AC-3: 대상 9개 파일 모두 `{{PREFIX}}` 플레이스홀더를 사용한다 (`rg -l "\{\{PREFIX\}\}" <대상 9개 파일> | wc -l` == 9).
- [ ] AC-4: `templates/opencode-agents/ROLE-orchestrator.md`의 `## 필수 규칙` 섹션과 `templates/pkm/agents/ROLE-orchestrator.md`의 `## 2. 핵심 원칙 (Core Rules)` 섹션에 분리 규칙이 반영되어 있다.
- [ ] AC-5: `AGENTS.md` 계열 7개 파일의 가드레일 섹션(`### 1.1`) 내에 분리 규칙이 배치되어 있다.
