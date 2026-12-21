#!/bin/sh
set -eu

REPO_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
SCRATCH="${TMPDIR:-/home/hermes/.hermes/cache/scratch}/h232-wrapper-test-$$"
mkdir -p "$SCRATCH"

DUMMY_BG_PID=""
WRAP1_PID=""
WRAP3_PID=""
WRAP4_PID=""

cleanup_all() {
    [ -n "$DUMMY_BG_PID" ] && kill -9 "$DUMMY_BG_PID" 2>/dev/null || true
    [ -n "$WRAP1_PID" ] && kill -9 "$WRAP1_PID" 2>/dev/null || true
    [ -n "$WRAP3_PID" ] && kill -9 "$WRAP3_PID" 2>/dev/null || true
    [ -n "$WRAP4_PID" ] && kill -9 "$WRAP4_PID" 2>/dev/null || true
    PIDS=$(pidof cmu_mock_lis_h232 2>/dev/null || true)
    [ -n "$PIDS" ] && kill -9 $PIDS 2>/dev/null || true
    rm -rf "$SCRATCH"
}
trap cleanup_all EXIT INT TERM

WRAPPER="$SCRATCH/splim_udpd_start.sh"
awk '
    index($0, "cat << ") == 1 && index($0, "STARTEOF") > 0 && index($0, "/data_persist/splim_udpd_start.sh") > 0 { cap=1; next }
    $0 == "STARTEOF" { cap=0; next }
    cap { print }
' "${REPO_DIR}/t.sh" > "$WRAPPER"
chmod 0755 "$WRAPPER"
sh -n "$WRAPPER"

# Extract strip_hud_stage_hooks() directly from t.sh so tests validate the real implementation.
STRIP_LIB="$SCRATCH/strip_lib.sh"
awk '
    /^strip_hud_stage_hooks\(\) \{/ { cap=1 }
    cap { print }
    cap && /^\}$/ { cap=0 }
' "${REPO_DIR}/t.sh" > "$STRIP_LIB"
[ -s "$STRIP_LIB" ] || { echo "FAIL: strip_hud_stage_hooks() missing in t.sh"; exit 1; }
sh -n "$STRIP_LIB"

# Compile a tiny mock listener binary with a unique process name so pidof works cleanly.
cat << 'CEOF' > "$SCRATCH/cmu_mock_lis_h232.c"
#include <signal.h>
#include <unistd.h>
static volatile sig_atomic_t run = 1;
static void h(int s) { (void)s; run = 0; }
int main(void) {
    signal(SIGTERM, h);
    signal(SIGINT, h);
    while (run) usleep(50000);
    return 0;
}
CEOF
"${CC:-cc}" -O2 "$SCRATCH/cmu_mock_lis_h232.c" -o "$SCRATCH/cmu_mock_lis_h232"
chmod 0755 "$SCRATCH/cmu_mock_lis_h232"

SOCK="$SCRATCH/dbus_service_socket"
LOCK_DIR="$SCRATCH/.splim_udpd_start.lock"
START_LOG="$SCRATCH/splim_udpd_start.log"
LISTENER_LOCK="$SCRATCH/.cmu_splim_listener.lock"

create_sock() {
    python3 -c 'import socket,sys,os
p=sys.argv[1]
try: os.unlink(p)
except FileNotFoundError: pass
s=socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(p)
' "$SOCK"
}

# --- Case 1: Stale lock pointing to an ALIVE unrelated PID (cold-boot PID reuse) ---
create_sock
sleep 30 &
DUMMY_BG_PID=$!
mkdir -p "$LOCK_DIR"
printf '%s\n' "$DUMMY_BG_PID" > "$LOCK_DIR/pid"

CMU_SPLIM_LOCK_DIR="$LOCK_DIR" \
CMU_SPLIM_BIN="$SCRATCH/cmu_mock_lis_h232" \
CMU_SPLIM_LISTENER_LOCK="$LISTENER_LOCK" \
CMU_SPLIM_DBUS_SOCK="$SOCK" \
CMU_SPLIM_START_LOG="$START_LOG" \
CMU_SPLIM_PROC_NAMES="cmu_mock_lis_h232" \
    sh "$WRAPPER" stage_wifi &
WRAP1_PID=$!

WAIT_OK=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
    if [ -n "$(pidof cmu_mock_lis_h232 2>/dev/null || true)" ]; then
        WAIT_OK=1
        break
    fi
    sleep 0.2
done
[ "$WAIT_OK" -eq 1 ] || { echo "FAIL: Case 1 listener did not start despite stale non-wrapper PID"; exit 1; }
grep -q 'stale_cleared=1' "$START_LOG" || { echo "FAIL: Case 1 expected stale_cleared=1 in $START_LOG"; cat "$START_LOG"; exit 1; }
grep -q 'trigger=stage_wifi' "$START_LOG" || { echo "FAIL: Case 1 expected trigger=stage_wifi in $START_LOG"; cat "$START_LOG"; exit 1; }
[ "$(cat "$LOCK_DIR/pid")" = "$WRAP1_PID" ] || { echo "FAIL: Case 1 lock pid not updated to wrapper pid"; exit 1; }

# --- Case 2: Fast path when listener is already running ---
CMU_SPLIM_LOCK_DIR="$LOCK_DIR" \
CMU_SPLIM_BIN="$SCRATCH/cmu_mock_lis_h232" \
CMU_SPLIM_LISTENER_LOCK="$LISTENER_LOCK" \
CMU_SPLIM_DBUS_SOCK="$SOCK" \
CMU_SPLIM_START_LOG="$START_LOG" \
CMU_SPLIM_PROC_NAMES="cmu_mock_lis_h232" \
    sh "$WRAPPER" stage_wifi
LINES=$(wc -l < "$START_LOG")
[ "$LINES" -eq 1 ] || { echo "FAIL: Case 2 duplicate launch detected (lines=$LINES)"; exit 1; }
COUNT_PIDS=$(pidof cmu_mock_lis_h232 | wc -w)
[ "$COUNT_PIDS" -eq 1 ] || { echo "FAIL: Case 2 expected 1 listener pid, got $COUNT_PIDS"; exit 1; }

# Tear down Case 1/2 cleanly
PIDS=$(pidof cmu_mock_lis_h232 2>/dev/null || true)
[ -n "$PIDS" ] && kill -TERM $PIDS 2>/dev/null || true
wait "$WRAP1_PID" 2>/dev/null || true
WRAP1_PID=""
[ ! -d "$LOCK_DIR" ] || { echo "FAIL: Case 2 cleanup did not remove LOCK_DIR"; exit 1; }

# --- Case 3: Genuine live wrapper holding lock while waiting for D-Bus socket ---
rm -f "$SOCK" "$START_LOG"
CMU_SPLIM_LOCK_DIR="$LOCK_DIR" \
CMU_SPLIM_BIN="$SCRATCH/cmu_mock_lis_h232" \
CMU_SPLIM_LISTENER_LOCK="$LISTENER_LOCK" \
CMU_SPLIM_DBUS_SOCK="$SOCK" \
CMU_SPLIM_START_LOG="$START_LOG" \
CMU_SPLIM_PROC_NAMES="cmu_mock_lis_h232" \
    sh "$WRAPPER" stage_wifi &
WRAP3_PID=$!

LOCK_READY=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
    if [ -s "$LOCK_DIR/pid" ]; then
        LOCK_READY=1
        break
    fi
    sleep 0.1
done
[ "$LOCK_READY" -eq 1 ] || { echo "FAIL: Case 3 wrapper did not create lock"; exit 1; }

# Second concurrent wrapper must observe live wrapper cmdline and exit immediately.
CMU_SPLIM_LOCK_DIR="$LOCK_DIR" \
CMU_SPLIM_BIN="$SCRATCH/cmu_mock_lis_h232" \
CMU_SPLIM_LISTENER_LOCK="$LISTENER_LOCK" \
CMU_SPLIM_DBUS_SOCK="$SOCK" \
CMU_SPLIM_START_LOG="$START_LOG" \
CMU_SPLIM_PROC_NAMES="cmu_mock_lis_h232" \
    sh "$WRAPPER" stage_wifi
[ "$(cat "$LOCK_DIR/pid")" = "$WRAP3_PID" ] || { echo "FAIL: Case 3 second wrapper stole live lock"; exit 1; }

create_sock
WAIT_OK=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    if [ -n "$(pidof cmu_mock_lis_h232 2>/dev/null || true)" ]; then
        WAIT_OK=1
        break
    fi
    sleep 0.2
done
[ "$WAIT_OK" -eq 1 ] || { echo "FAIL: Case 3 listener did not start after D-Bus socket appeared"; exit 1; }
COUNT_PIDS=$(pidof cmu_mock_lis_h232 | wc -w)
[ "$COUNT_PIDS" -eq 1 ] || { echo "FAIL: Case 3 expected 1 listener pid, got $COUNT_PIDS"; exit 1; }
grep -q 'stale_cleared=0' "$START_LOG" || { echo "FAIL: Case 3 expected stale_cleared=0"; cat "$START_LOG"; exit 1; }

PIDS=$(pidof cmu_mock_lis_h232 2>/dev/null || true)
[ -n "$PIDS" ] && kill -TERM $PIDS 2>/dev/null || true
wait "$WRAP3_PID" 2>/dev/null || true
WRAP3_PID=""

# --- Case 4: Hostile CMU umask 0400 must never produce unreadable lock/log files ---
rm -f "$START_LOG" "$LISTENER_LOCK"
: > "$LISTENER_LOCK"
chmod 0244 "$LISTENER_LOCK"
(umask 0400
CMU_SPLIM_LOCK_DIR="$LOCK_DIR" \
CMU_SPLIM_BIN="$SCRATCH/cmu_mock_lis_h232" \
CMU_SPLIM_LISTENER_LOCK="$LISTENER_LOCK" \
CMU_SPLIM_DBUS_SOCK="$SOCK" \
CMU_SPLIM_START_LOG="$START_LOG" \
CMU_SPLIM_PROC_NAMES="cmu_mock_lis_h232" \
    exec sh "$WRAPPER" install) &
WRAP4_PID=$!

WAIT_OK=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
    if [ -n "$(pidof cmu_mock_lis_h232 2>/dev/null || true)" ]; then
        WAIT_OK=1
        break
    fi
    sleep 0.2
done
[ "$WAIT_OK" -eq 1 ] || { echo "FAIL: Case 4 listener did not start under umask 0400"; exit 1; }
[ -r "$LOCK_DIR/pid" ] || { echo "FAIL: Case 4 lock pid unreadable under umask 0400"; exit 1; }
[ -r "$START_LOG" ] || { echo "FAIL: Case 4 start log unreadable under umask 0400"; exit 1; }
[ -r "$LISTENER_LOCK" ] && [ -w "$LISTENER_LOCK" ] || { echo "FAIL: Case 4 listener lock not rw after wrapper hardening"; exit 1; }
grep -q 'trigger=install' "$START_LOG" || { echo "FAIL: Case 4 expected trigger=install"; exit 1; }

PIDS=$(pidof cmu_mock_lis_h232 2>/dev/null || true)
[ -n "$PIDS" ] && kill -TERM $PIDS 2>/dev/null || true
wait "$WRAP4_PID" 2>/dev/null || true
WRAP4_PID=""

# --- Case 5: stage_gap2.sh double-if legacy hook stripped back to pure OEM + 0755 ---
. "$STRIP_LIB"
GAP2_MOCK="$SCRATCH/stage_gap2.sh"
cat << 'EOF' > "$GAP2_MOCK"
#!/bin/sh
echo oem-gap2-before

# --- cmu_hud_safe_singleton_hook_v376 ---
# The wrappers and binaries own singleton enforcement. No killall, usb0
# ifconfig, IP address assignment, route change, or polling loop is allowed.
if [ -x /data_persist/splim_udpd_start.sh ]; then
    sh /data_persist/splim_udpd_start.sh >/dev/null 2>&1 &
fi
if [ -x /data_persist/cmu_log_pusher_start.sh ]; then
    sh /data_persist/cmu_log_pusher_start.sh >/dev/null 2>&1 &
fi
echo oem-gap2-after
EOF
chmod 0266 "$GAP2_MOCK"
(umask 0400; umask 022; [ -r "$GAP2_MOCK" ] || chmod 0755 "$GAP2_MOCK"; strip_hud_stage_hooks "$GAP2_MOCK" > "$GAP2_MOCK.new" && chmod 0755 "$GAP2_MOCK.new" && mv "$GAP2_MOCK.new" "$GAP2_MOCK")
[ -x "$GAP2_MOCK" ] && [ -r "$GAP2_MOCK" ] || { echo "FAIL: Case 5 stage_gap2.sh not 0755"; exit 1; }
grep -q 'echo oem-gap2-before' "$GAP2_MOCK" || { echo "FAIL: Case 5 lost OEM line before hook"; exit 1; }
grep -q 'echo oem-gap2-after' "$GAP2_MOCK" || { echo "FAIL: Case 5 lost OEM line after hook"; exit 1; }
! grep -Eq 'splim_udpd|cmu_log_pusher|cmu_hud_safe_singleton_hook|VietMap Live HUD' "$GAP2_MOCK" || { echo "FAIL: Case 5 legacy hook remained in stage_gap2.sh"; cat "$GAP2_MOCK"; exit 1; }

# --- Case 6: stage_wifi.sh strips legacy double-if hook and stays idempotent across re-installs ---
WIFI_MOCK="$SCRATCH/stage_wifi.sh"
cat << 'EOF' > "$WIFI_MOCK"
#!/bin/sh
echo oem-wifi-line

# --- cmu_hud_safe_singleton_hook_v376 ---
# Legacy double block
if [ -x /data_persist/splim_udpd_start.sh ]; then
    sh /data_persist/splim_udpd_start.sh >/dev/null 2>&1 &
fi
if [ -x /data_persist/cmu_log_pusher_start.sh ]; then
    sh /data_persist/cmu_log_pusher_start.sh >/dev/null 2>&1 &
fi
EOF
install_wifi_hook() {
    strip_hud_stage_hooks "$WIFI_MOCK" > "$WIFI_MOCK.new" && chmod 0755 "$WIFI_MOCK.new" && mv "$WIFI_MOCK.new" "$WIFI_MOCK"
    if [ -n "$(tail -n 1 "$WIFI_MOCK" 2>/dev/null)" ]; then
        printf '\n' >> "$WIFI_MOCK"
    fi
    cat << 'HOOKEOF' >> "$WIFI_MOCK"
# --- cmu_hud_safe_singleton_hook_v376_h232 ---
# Late pure-passive singleton listener hook (stage_wifi.sh only).
# No usb0 mutation, no IPv4 alias, no polling loop, no pusher autostart.
if [ -x /data_persist/splim_udpd_start.sh ]; then
    sh /data_persist/splim_udpd_start.sh stage_wifi >/dev/null 2>&1 &
fi
HOOKEOF
    chmod 0755 "$WIFI_MOCK"
}
install_wifi_hook
cp "$WIFI_MOCK" "$SCRATCH/wifi_run1"
install_wifi_hook
cmp -s "$SCRATCH/wifi_run1" "$WIFI_MOCK" || { echo "FAIL: Case 6 stage_wifi.sh hook not idempotent"; diff -u "$SCRATCH/wifi_run1" "$WIFI_MOCK"; exit 1; }
grep -q 'echo oem-wifi-line' "$WIFI_MOCK" || { echo "FAIL: Case 6 OEM line lost"; exit 1; }
grep -q 'cmu_hud_safe_singleton_hook_v376_h232' "$WIFI_MOCK" || { echo "FAIL: Case 6 H2.3.2 hook missing"; exit 1; }
! grep -q 'cmu_log_pusher_start.sh' "$WIFI_MOCK" || { echo "FAIL: Case 6 legacy pusher hook remained"; exit 1; }

echo "Startup wrapper & stage hook H2.3.2 behavioural tests (6/6): PASS"
