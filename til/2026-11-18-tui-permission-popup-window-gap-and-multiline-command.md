# TIL: 2026-11-18 TUI 에이전트 권한 팝업 감지 윈도우 한계와 멀티라인 명령 블록 대응

## 1. 배경 및 문제 상황
- **증상**: OpenCode 기반 멀티 에이전트 팀(`herdr-team`) 운영 중 `gfs-reviewer` pane에서 브라우저 자동화 검증 스크립트 실행 시 `Permission required` 권한 승인 팝업이 반복적으로 정체되어 전체 파이프라인이 블로킹됨.
- `herdr-watcher`(`htw`) 프로세스가 백그라운드에서 실행 중이었음에도 자동 승인(`AUTO-ALLOW`)이 전혀 발화하지 않음.

## 2. 원인 분석 (Root Cause)
- **탐색 윈도우 크기 부족 (Window Gap)**:
  - `htw`의 `detect_permission_popup()` 로직은 푸터(`enter confirm`) 줄 기준 위쪽 5줄(`footer - 5:footer`) 내에서만 승인 헤더(`Permission required`, `Allow once`, `Reject` 등)를 검사하도록 구현되어 있었음.
  - 실행되는 명령어가 `cd /tmp/... && BU_CDP_URL=... browser-use <<'PY' ...` 형태의 긴 인라인 파이썬 스크립트(heredoc)와 파이프라인 복합 명령어로 구성되면서, 헤더와 푸터 사이에 긴 명령어 블록이 끼어듦.
  - 빈 줄 제거 필터링 후에도 헤더와 푸터 간 거리가 **12줄**로 벌어져, 헤더가 5줄 윈도우 바깥에 위치하게 되어 무음 미탐(`False`) 발생.
- **Fail-Closed 동작과 관측성 부재**:
  - `fallback_keys`가 기본 비활성화인 상태에서 키 전송 실패 또는 팝업 잔류 시 `attempts >= max_attempts`에 도달하면 조용히 `return False`로 종료되어 stuck 상태를 감지하기 어려웠음.

## 3. 해결 방안 및 구현 내용
1. **탐색 윈도우 확장 (`bin/herdr-watcher`)**:
   - 실측 헤더↔푸터 거리(12줄) + 여유 4줄을 고려하여 `WINDOW_LINES = 16`으로 상수화.
   - 윈도우 내 멀티라인 명령 블록이 포함되어도 팝업 헤더를 정확히 인식하도록 수정.
2. **관측성 로그 추가 (`[WATCH-STUCK]`)**:
   - 팝업이 지속되나 attempts가 소진되어 키 전송이 정지되었을 때, 1회성 경고 로그(`[WATCH-STUCK] <agent> 팝업 유지, attempts 소진`)를 출력하도록 보강.
   - 팝업 소멸(episode 종료) 시 플래그 리셋 처리.
3. **TDD 회귀 픽스처 및 테스트 케이스 보강 (`tests/test_watcher.sh`)**:
   - 실캡처(gfs-reviewer visible 원문) 기반 픽스처(`m`), 거리 경계 파라메트릭 검증(`q`), stuck 경고 검증(`p`, `p2`) 등 신설.
   - 48개 전체 테스트 케이스 ALL PASS 확인.

## 4. 교훈 및 Best Practice
- 터미널 TUI 에이전트에서 화면 기반 정규식/슬라이싱 탐색을 수행할 때는 명령문 길이에 따라 레이아웃이 유동적으로 팽창할 수 있음을 항상 고려해야 한다.
- 탐색 윈도우를 고정할 때는 실측된 최대 거리와 안전 여유를 반영하고, 실패 시의 관측성(경고 로그)을 제공하여 장애 추적 시간을 단축해야 한다.
