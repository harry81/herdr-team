#!/usr/bin/env bash
# tests/test_watcher.sh — herdr-watcher AUTO-ALLOW 무중복/무stray 키 회귀 검증
# 실행: bash tests/test_watcher.sh  (repo root에서)
# fake herdr 셰임 + HERDR_FIX fixture로 팝업/전송을 결정적으로 재현한다.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
WATCH="$REPO/bin/herdr-watcher"
PASS=0; FAIL=0

ok()   { PASS=$((PASS+1)); printf 'PASS: %s\n' "$*"; }
bad()  { FAIL=$((FAIL+1)); printf 'FAIL: %s\n' "$*"; }

assert_contains() { # $1=output $2=needle $3=label
  if printf '%s' "$1" | grep -F -- "$2" >/dev/null; then ok "$3"; else bad "$3 (missing: $2)"; fi
}
assert_not_contains() { # $1=output $2=needle $3=label
  if printf '%s' "$1" | grep -qF -- "$2"; then bad "$3 (unexpected: $2)"; else ok "$3"; fi
}
assert_equal() { # $1=actual $2=expected $3=label
  if [[ "$1" == "$2" ]]; then ok "$3"; else bad "$3 (got=$1, want=$2)"; fi
}

if ! command -v python3 >/dev/null 2>&1; then
  echo "SKIP: python3 없음 → herdr-watcher 회귀 테스트 생략"
  printf 'RESULT: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
  exit 0
fi

FIX="$(mktemp -d)"
trap 'rm -rf "$FIX"' EXIT
mkdir -p "$FIX/bin"

cat > "$FIX/bin/herdr" <<'STUBEOF'
#!/usr/bin/env bash
FIX="${HERDR_FIX:?}"
case "${1:-}" in
  agent)
    case "${2:-}" in
      list) cat "$FIX/agents.json" ;;
      read)
        n=0; [ -f "$FIX/read_count" ] && n=$(cat "$FIX/read_count"); n=$((n+1)); echo "$n" > "$FIX/read_count"
        m=$(cat "$FIX/screen_mode" 2>/dev/null || echo none)
        case "$m" in
          popup_bottom)      echo "Permission required"; echo "Allow once  Allow always  Reject"; echo "enter confirm" ;;
          transcript)        echo "Permission required"; echo "Allow once  Allow always  Reject"; echo "enter confirm"; echo "이후 대화 기록 계속"; echo "normal" ;;
          popup_with_hint)   echo "Permission required"; echo "Allow once  Allow always  Reject"; echo "enter confirm"; echo "esc cancel · ? help" ;;
          transcript_bottom) echo "Permission required"; echo "Allow once  Allow always  Reject"; echo "enter confirm"; echo "이후 대화 기록 계속"; echo "Permission required"; echo "Allow once  Allow always  Reject"; echo "enter confirm" ;;
          once)  if [ -f "$FIX/send.log" ]; then echo "normal"; else echo "Permission required"; echo "Allow once  Allow always  Reject"; echo "enter confirm"; fi ;;
          real_capture) cat "$FIX/real_capture.txt" ;;
          # dist<N>/stale_<N>: 마커 1줄 + (N-1)줄 대화 블록 + 푸터 = 필터 후 거리 N
          dist*|stale_*)
            d="${m#dist}"; d="${d#stale_}"
            echo "Permission required"
            i=0; while [ "$i" -lt $((d-1)) ]; do echo "  대화 기록 $i"; i=$((i+1)); done
            echo "  Allow once   Always allow   Reject        ctrl+f fullscreen  ⇆ select  enter confirm" ;;
          # 팝업(read1~4) → 소멸(read5~6) → 재등장(read7~) 사이클
          popup_cycle)
            if [ "$n" -le 4 ] || [ "$n" -ge 7 ]; then
              echo "Permission required"; echo "Allow once  Allow always  Reject"; echo "enter confirm"
            else
              echo "normal"
            fi ;;
          *)     echo "normal" ;;
        esac ;;
    esac ;;
  pane)
    case "${2:-}" in send-keys) echo "$*" >> "$FIX/send.log" ;; esac ;;
esac
STUBEOF
chmod +x "$FIX/bin/herdr"

# 실캡처: herdr agent read gfs-reviewer --source visible (2026-11-18) 원문 그대로.
# 필터(빈 줄 제거) 후 24줄, 헤더↔푸터 거리 12줄 (헤더 10, 푸터 22).
cat > "$FIX/real_capture.txt" <<'CAPTUREEOF'
  ┃  -rw-rw-r-- 1 hm hm 91357 Nov 18 10:34 /tmp/opencode/e2e-shots/24-cards-desktop.png
  ┃

     → Explored: 1 read

     + Thought · 4.0s

  ┃
  ┃  ⠋ cd /tmp/opencode && BU_CDP_URL=http://127.0.0.1:9333 browser-use <<'PY' 2>&1 | tail -12
  ┃    import time…
  ┃

     Press ctrl+b to move running work to the background

  ┃
  ┃  △ Permission required
  ┃
  ┃  $ cd /tmp/opencode && BU_CDP_URL=http://127.0.0.1:9333 browser-use <<'PY' 2>&1 | tail -12
  ┃  import time
  ┃  cdp("Emulation.setDeviceMetricsOverride", width=390, height=844, deviceScaleFactor=2, mobile=True)
  ┃  time.sleep(0.8)
  ┃  js("location.reload()")
  ┃  time.sleep(3.5)
  ┃  print("VIEWPORT=", js("window.innerWidth+'x'+window.innerHeight"))
  ┃  print("OVERFLOW=", js("document.documentElement.scrollWidth+'/'+window.innerWidth"))
  ┃
  ┃
  ┃   Allow once   Always allow   Reject                                            ctrl+f fullscreen  ⇆ select  enter confirm
  ┃
CAPTUREEOF

set_status()  { printf '{"result":{"agents":[{"name":"t-worker","agent_status":"%s","pane_id":"wT:p1","terminal_title":"","cwd":".","interactive_ready":true}]}}\n' "$1" > "$FIX/agents.json"; }
set_status blocked

reset_fix()   { rm -f "$FIX/read_count" "$FIX/send.log"; }
set_screen()  { printf '%s\n' "$1" > "$FIX/screen_mode"; }
run_watch_case() { # $1=max_iterations, rest=extra opts
  local iters="$1"; shift
  PATH="$FIX/bin:$PATH" HERDR_FIX="$FIX" "$WATCH" --prefix t- --interval 0 --max-iterations "$iters" "$@" >/dev/null 2>&1
}
run_watch_case_out() { # stdout+stderr 캡처용 (로그 단정)
  local iters="$1"; shift
  PATH="$FIX/bin:$PATH" HERDR_FIX="$FIX" "$WATCH" --prefix t- --interval 0 --max-iterations "$iters" "$@" 2>&1
}
send_lines() { if [ -f "$FIX/send.log" ]; then grep -c . "$FIX/send.log"; else echo 0; fi; }

echo "== a) 팝업 없음 + blocked → 승인 키 미전송 (stray 0) =="
reset_fix; set_screen none
run_watch_case 1
assert_equal "$(send_lines)" "0" "watcher_a_팝업없음_stray0"

echo "== b) 팝업 확인 → enter 1회 승인, tab 미포함 =="
reset_fix; set_screen popup_bottom
run_watch_case 1
SEND_B="$(cat "$FIX/send.log" 2>/dev/null || true)"
assert_equal "$(send_lines)" "1" "watcher_b_승인1회"
assert_contains "$SEND_B" "enter" "watcher_b_enter포함"
assert_not_contains "$SEND_B" "tab" "watcher_b_tab미포함"

echo "== c) 팝업이 승인 후 소멸 → 정확히 1회 (무디바운스/재발사 회귀) =="
reset_fix; set_screen once
run_watch_case 5
assert_equal "$(send_lines)" "1" "watcher_c_1회만"

echo "== d) 팝업 유지 + --fallback-keys 옵트인 → max-attempts 2, 2번째는 fallback(tab enter) =="
reset_fix; set_screen popup_bottom
run_watch_case 5 --retry-after 0 --max-attempts 2 --fallback-keys "tab enter"
assert_equal "$(send_lines)" "2" "watcher_d_최대2회"
SECOND="$(awk 'NR==2' "$FIX/send.log" 2>/dev/null || true)"
assert_contains "$SECOND" "tab enter" "watcher_d_2번째_fallback"

echo "== e) --no-auto-allow → 미전송 =="
reset_fix; set_screen popup_bottom
run_watch_case 2 --no-auto-allow
assert_equal "$(send_lines)" "0" "watcher_e_no_auto_allow_미전송"

echo "== f) --approve-keys 커스텀(right enter) → 키 시퀀스 반영 =="
reset_fix; set_screen popup_bottom
run_watch_case 1 --approve-keys "right enter"
SEND_F="$(cat "$FIX/send.log" 2>/dev/null || true)"
assert_equal "$(send_lines)" "1" "watcher_f_1회"
assert_contains "$SEND_F" "right enter" "watcher_f_right_enter"

echo "== g) --allow-on-blocked 옵트인 → 레거시 복원(1회) =="
reset_fix; set_screen none
run_watch_case 1 --allow-on-blocked
assert_equal "$(send_lines)" "1" "watcher_g_allow_on_blocked"

echo "== h) status=working + 화면 마커가 중간에만(transcript, 오탐) → 전송 0건 (오탐 차단) =="
reset_fix; set_status working; set_screen transcript
run_watch_case 5
assert_equal "$(send_lines)" "0" "watcher_h_working_오탐_전송0"

echo "== h2) 진짜 팝업 + 푸터 뒤 힌트 1줄 → 승인 1회 (완화 의도: 마지막 줄 고정 아님) =="
reset_fix; set_status working; set_screen popup_with_hint
run_watch_case 3
assert_equal "$(send_lines)" "1" "watcher_h2_힌트1줄_팝업승인"
assert_not_contains "$(cat "$FIX/send.log" 2>/dev/null || true)" "tab" "watcher_h2_tab0"

echo "== i) blocked + popup(유지) + 기본 fallback → enter 만, tab 0건 (fail-closed) =="
reset_fix; set_status blocked; set_screen popup_bottom
run_watch_case 5 --retry-after 0
SEND_I="$(cat "$FIX/send.log" 2>/dev/null || true)"
assert_equal "$(send_lines)" "1" "watcher_i_enter만1회"
assert_not_contains "$SEND_I" "tab" "watcher_i_기본fallback_tab0"

echo "== j) status=idle + 화면 맨 아래 진짜 팝업(popup_bottom) → 승인 1회 (상태신호 사망 시에도 동작) =="
reset_fix; set_status idle; set_screen popup_bottom
run_watch_case 5
SEND_J="$(cat "$FIX/send.log" 2>/dev/null || true)"
assert_equal "$(send_lines)" "1" "watcher_j_idle_팝업승인1회"
assert_contains "$SEND_J" "enter" "watcher_j_enter포함"
assert_not_contains "$SEND_J" "tab" "watcher_j_tab미포함"

echo "== k) transcript 중간 마커 + 맨 아래 진짜 팝업 동시 → 정확히 1회, enter 만 =="
reset_fix; set_status idle; set_screen transcript_bottom
run_watch_case 5
SEND_K="$(cat "$FIX/send.log" 2>/dev/null || true)"
assert_equal "$(send_lines)" "1" "watcher_k_정확히1회"
assert_contains "$SEND_K" "enter" "watcher_k_enter포함"
assert_not_contains "$SEND_K" "tab" "watcher_k_tab미포함"

echo "== l) help 문구 V2 키 기준 정정 (shift+tab=agent.cycle, <leader>a=agent.list) =="
WATCH_HELP="$("$WATCH" --help 2>&1 || true)"
assert_contains "$WATCH_HELP" "shift+tab" "watcher_l_help_shift+tab"
assert_contains "$WATCH_HELP" "agent.cycle" "watcher_l_help_agent.cycle"
assert_contains "$WATCH_HELP" "agent.list" "watcher_l_help_agent.list"

echo "== m) 실캡처(gfs-reviewer visible 원문) → 필터 24줄·거리 12, 승인 1회 =="
REAL_FILTERED="$(grep -v '^[[:space:]]*$' "$FIX/real_capture.txt")"
assert_equal "$(printf '%s\n' "$REAL_FILTERED" | grep -c .)" "24" "watcher_m_실캡처_필터24줄"
REAL_H="$(printf '%s\n' "$REAL_FILTERED" | grep -n 'Permission required' | head -1 | cut -d: -f1)"
REAL_F="$(printf '%s\n' "$REAL_FILTERED" | grep -n 'enter confirm' | head -1 | cut -d: -f1)"
assert_equal "$((REAL_F - REAL_H))" "12" "watcher_m_실캡처_거리12"
reset_fix; set_status blocked; set_screen real_capture
run_watch_case 5
assert_equal "$(send_lines)" "1" "watcher_m_실캡처_팝업승인1회"

echo "== q) 거리 경계 파라메트릭: 15→1, 16→1, 17→0 =="
for d in 15 16 17; do
  reset_fix; set_status blocked; set_screen "dist$d"
  run_watch_case 2 --retry-after 0
  want=1; [ "$d" -eq 17 ] && want=0
  assert_equal "$(send_lines)" "$want" "watcher_q_거리${d}_전송${want}건"
done

echo "== r) 확장 오탐 밴드: 푸터 위 6~16줄 stale 마커(현 동작 그대로 단정) =="
for d in 6 7 8 9 10 11 12 13 14 15 16; do
  reset_fix; set_status blocked; set_screen "stale_$d"
  run_watch_case 2 --retry-after 0
  assert_equal "$(send_lines)" "1" "watcher_r_밴드_거리${d}_오탐1건수용"
done
reset_fix; set_status blocked; set_screen "stale_17"
run_watch_case 2 --retry-after 0
assert_equal "$(send_lines)" "0" "watcher_r_밴드밖_거리17_전송0"

echo "== o) popup 유지 + 기본 fallback 비활성 → 8회 반복에도 전송 1회 (attempts 정지) =="
reset_fix; set_status blocked; set_screen popup_bottom
run_watch_case 8 --retry-after 0
assert_equal "$(send_lines)" "1" "watcher_o_기본fallback_8회_전송1회"

echo "== p) attempts 소진 + 팝업 유지 → WATCH-STUCK 경고 1회 =="
reset_fix; set_status blocked; set_screen popup_bottom
OUT_P="$(run_watch_case_out 8 --retry-after 0)"
assert_contains "$OUT_P" "[WATCH-STUCK]" "watcher_p_stuck_경고출력"
assert_equal "$(printf '%s' "$OUT_P" | grep -c 'WATCH-STUCK')" "1" "watcher_p_stuck_1회성"

echo "== p2) 팝업 소멸 후 재등장 → 재전송 + WATCH-STUCK 재경고 =="
reset_fix; set_status blocked; set_screen popup_cycle
OUT_P2="$(run_watch_case_out 7 --retry-after 0)"
assert_equal "$(send_lines)" "2" "watcher_p2_재등장_전송2회"
assert_equal "$(printf '%s' "$OUT_P2" | grep -c 'WATCH-STUCK')" "2" "watcher_p2_재등장_재경고"

echo "-----------------------------"
printf 'RESULT: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
