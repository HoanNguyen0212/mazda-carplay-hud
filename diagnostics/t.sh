#!/bin/sh
# ============================================================================
#  MAZDA CONNECT ALL-IN-ONE DIAGNOSTIC & HUD INSTALLER (v3.7.6-H2.3.2)
#  Sole CMU entrypoint: sh /tmp/mnt/sda1/t.sh
#  - Captures pre-change CMU logs/state to USB BEFORE any cleanup or edit
#  - Preserves known-good libpatch-blmjcicarplay.so (nav & speed-limit)
#  - Preserves proven static ARMv7 softfp cmu_splim_listener (dual-stack AF_INET6)
#    serving UDP 8888 + HTTP /diag/all 8889 natively over OEM IPv6 (cmu.local)
#  - Pure Passive NCM policy: NEVER mutates usb0 (no usb0:1 alias, no ip addr add,
#    no polling loop) and disables cmu_log_pusher autostart (no AF_PACKET SOCK_RAW)
#    to avoid disturbing composite iap_ncm (f_iap iAP2 GPS + f_ncm usb0)
#  - H2.3.2 cold-boot & timing hardening: enforces umask 022 across installer/
#    wrapper/helpers, moves startup wrapper lock to RAM (/tmp) with pidof +
#    /proc/PID/cmdline verification, restores /jci/scripts/stage_gap2.sh to pure
#    OEM (0755, no HUD hook), and hooks late /jci/scripts/stage_wifi.sh ONLY
#    (matching H2.3's proven ~50-60s post-CarPlay/MFi/hostapd launch window)
#  - Single-Conf Strict (anti crash-loop), retains OEM touchscreen speed lock
#  - NEVER auto-reboots
# ============================================================================

umask 022
RELEASE_VER="v3.7.6-H2.3.2"
BUNDLE_NAME="Mazda_CX5_HUD_v3.7.6_H2.3.2_PURE_PASSIVE_NCM"

hwclock --hctosys 2>/dev/null || true

# --- 1. Locate USB directory first so pre-change capture has a destination ---
SELF_DIR=$(dirname "$(readlink -f "$0" 2>/dev/null || echo "$0")" 2>/dev/null)
USB_DIR=""
for d in /tmp/mnt/sda1 /mnt/sda1 /tmp/mnt/sdb1 /mnt/sdb1 /tmp/mnt/sdc1 /mnt/sdc1 /tmp/mnt/sdd1 /mnt/sdd1 "$SELF_DIR"; do
    if [ -f "$d/libpatch-blmjcicarplay.so" ] || [ -f "$d/t.sh" ]; then
        USB_DIR="$d"
        break
    fi
done
[ -n "$USB_DIR" ] || USB_DIR="/tmp/mnt/sda1"

# --- 2. Remount RW & Disable Hardware Watchdog ---
mount -o rw,remount / 2>/dev/null || true
mount -o rw,remount /tmp/mnt/data_persist 2>/dev/null || true
mount -o rw,remount /data_persist 2>/dev/null || true
mount -o rw,remount "$USB_DIR" 2>/dev/null || true
echo 1 > /sys/class/gpio/Watchdog\ Disable/value 2>/dev/null || true

# --- 3. CAPTURE PRE-CHANGE EVIDENCE TO USB (before any kill, rm, or edit) ---
UP_SEC=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 0)
TS="$(date +%Y%m%d_%H%M%S 2>/dev/null || echo epoch0)_up${UP_SEC}"
CAP_DIR="$USB_DIR/cmu_logs_captured/$TS"
mkdir -p "$CAP_DIR/tmp" "$CAP_DIR/data_persist" "$CAP_DIR/sys" 2>/dev/null || true

capture_existing() {
    SRC="$1"
    DEST_DIR="$2"
    NAME=$(basename "$SRC")
    if [ -f "$SRC" ]; then
        cp -p "$SRC" "$DEST_DIR/$NAME" 2>/dev/null || true
    else
        printf 'missing=%s\n' "$SRC" > "$DEST_DIR/$NAME.missing" 2>/dev/null || true
    fi
}

for f in /tmp/carplay_bridge.log /tmp/cmu_listener.log /tmp/cmu_speed_debug.log \
         /tmp/splim_udpd_start.log /tmp/splim /tmp/nav /tmp/splim_over; do
    capture_existing "$f" "$CAP_DIR/tmp"
done

for f in /data_persist/nav_diag.log /data_persist/nav /data_persist/splim /data_persist/splim_over \
         /data_persist/gmaphud-session.txt /data_persist/cp-hud-mod/build-info.txt \
         /data_persist/cp-hud-mod/manifest.txt /data_persist/cp-hud-mod/clock-sync-status.txt \
         /data_persist/cp-hud-mod/ncm-link-state.txt; do
    capture_existing "$f" "$CAP_DIR/data_persist"
done

dmesg > "$CAP_DIR/sys/dmesg.txt" 2>&1 || true
ifconfig -a > "$CAP_DIR/sys/ifconfig.txt" 2>&1 || true
(ip route show 2>/dev/null || route -n 2>/dev/null) > "$CAP_DIR/sys/ip_route.txt" 2>&1 || true
ip addr show > "$CAP_DIR/sys/ip_addr.txt" 2>&1 || true
netstat -an > "$CAP_DIR/sys/netstat.txt" 2>&1 || true
ps > "$CAP_DIR/sys/ps.txt" 2>&1 || true
ls -la /data_persist/ /data_persist/cp-hud-mod/ /tmp/ /jci/scripts/stage_gap2.sh /jci/scripts/stage_wifi.sh > "$CAP_DIR/sys/ls_paths.txt" 2>&1 || true
capture_existing /jci/scripts/stage_gap2.sh "$CAP_DIR/sys"
capture_existing /jci/scripts/stage_wifi.sh "$CAP_DIR/sys"
[ -f /tmp/.splim_udpd_start.lock/pid ] && cp -p /tmp/.splim_udpd_start.lock/pid "$CAP_DIR/sys/tmp_lock.pid" 2>/dev/null || true
[ -f /data_persist/.splim_udpd_start.lock/pid ] && cp -p /data_persist/.splim_udpd_start.lock/pid "$CAP_DIR/sys/data_persist_lock.pid" 2>/dev/null || true
if command -v sha256sum >/dev/null 2>&1; then
    (cd "$CAP_DIR" && find . -type f ! -name SHA256SUMS -exec sha256sum {} + 2>/dev/null) > "$CAP_DIR/SHA256SUMS" || true
fi
sync

# --- 4. Audio beep start ---
dbus-send --address=unix:path=/tmp/dbus_service_socket --type=method_call \
    --dest=com.jci.vbs.navi /com/jci/vbs/navi com.jci.vbs.navi.PlayAudioBeep uint32:1 2>/dev/null || true

# --- 5. Clean stale runtime state (retaining OEM touchscreen speed lock) ---
rm -f /data_persist/splim /data_persist/nav /data_persist/.splim.tmp /data_persist/.nav.tmp 2>/dev/null || true
rm -f /tmp/splim /tmp/nav /tmp/splim_over 2>/dev/null || true

# --- 6. Deterministic install of libpatch, cmu_splim_listener, cmu_log_pusher ---
MOD_DIR="/data_persist/cp-hud-mod"
mkdir -p "$MOD_DIR" 2>/dev/null || true
chmod 0755 "$MOD_DIR" 2>/dev/null || true

SO_SRC="$USB_DIR/libpatch-blmjcicarplay.so"
LISTENER_SRC="$USB_DIR/cmu_splim_listener"
PUSHER_SRC="$USB_DIR/cmu_log_pusher"

if [ -f "$SO_SRC" ]; then
    cp -f "$SO_SRC" "$MOD_DIR/libpatch-blmjcicarplay.so" 2>/dev/null || true
    chmod 0644 "$MOD_DIR/libpatch-blmjcicarplay.so" 2>/dev/null || true
fi

if [ -f "$LISTENER_SRC" ]; then
    cp -f "$LISTENER_SRC" "$MOD_DIR/cmu_splim_listener" 2>/dev/null || true
    chmod 0755 "$MOD_DIR/cmu_splim_listener" 2>/dev/null || true
    cp -f "$LISTENER_SRC" "$MOD_DIR/splim_udpd" 2>/dev/null || true
    chmod 0755 "$MOD_DIR/splim_udpd" 2>/dev/null || true
fi

if [ -f "$PUSHER_SRC" ]; then
    cp -f "$PUSHER_SRC" /data_persist/cmu_log_pusher 2>/dev/null || true
    chmod 0755 /data_persist/cmu_log_pusher 2>/dev/null || true
    cp -f "$PUSHER_SRC" "$MOD_DIR/cmu_log_pusher" 2>/dev/null || true
    chmod 0755 "$MOD_DIR/cmu_log_pusher" 2>/dev/null || true
fi

# --- 7. Pure Passive USB-NCM compatibility helper (strictly read-only) ---
# Kept at the historical path so older stage scripts or manual checks can call
# it safely. Regardless of arguments, it NEVER mutates usb0, NEVER adds a
# usb0:1 IPv4 alias, NEVER installs routes, and NEVER runs a polling loop.
# Dual-stack cmu_splim_listener (AF_INET6) handles UDP 8888 and HTTP /diag/all
# 8889 natively over OEM CarPlay IPv6 link-local (cmu.local).
cat << 'NCMEOF' > /data_persist/cmu_ncm_linklocal.sh
#!/bin/sh
umask 022
STATE=/data_persist/cp-hud-mod/ncm-link-state.txt
NCM_IF=""

find_ncm_if() {
    for cand in usb0 ncm0; do
        if [ -d "/sys/class/net/$cand" ]; then NCM_IF="$cand"; break; fi
    done
}

capture_state() {
    {
        echo "captured_at=$(date 2>/dev/null || true)"
        echo "policy=pure_passive_oem_only"
        echo "late_action=disabled_pure_passive_v376_h23"
        echo "interface=${NCM_IF:-none}"
        [ -n "$NCM_IF" ] && ifconfig "$NCM_IF" 2>&1 || true
        ip route show 2>&1 || route -n 2>&1 || true
    } > "$STATE" 2>/dev/null || true
    chmod 0644 "$STATE" 2>/dev/null || true
}

find_ncm_if
capture_state
exit 0
NCMEOF
chmod 0755 /data_persist/cmu_ncm_linklocal.sh 2>/dev/null || true

# Remove legacy late-alias polling monitor and pusher autostart wrapper
# (v3.7.6-H2.3 pure passive A/B isolation: no usb0 mutation, no AF_PACKET raw socket).
rm -f /data_persist/cmu_ncm_linklocal_start.sh /data_persist/cmu_log_pusher_start.sh 2>/dev/null || true
rm -rf /data_persist/.cmu_ncm_linklocal_start.lock /data_persist/.cmu_log_pusher_start.lock 2>/dev/null || true

# --- 8. Cold-boot-safe singleton startup wrapper for listener ONLY (H2.3.2) ---
cat << 'STARTEOF' > /data_persist/splim_udpd_start.sh
#!/bin/sh
umask 022
TRIGGER="${1:-unknown}"
LOCK_DIR="${CMU_SPLIM_LOCK_DIR:-/tmp/.splim_udpd_start.lock}"
BIN="${CMU_SPLIM_BIN:-/data_persist/cp-hud-mod/cmu_splim_listener}"
LISTENER_LOCK="${CMU_SPLIM_LISTENER_LOCK:-/data_persist/cp-hud-mod/.cmu_splim_listener.lock}"
DBUS_SOCK="${CMU_SPLIM_DBUS_SOCK:-/tmp/dbus_service_socket}"
START_LOG="${CMU_SPLIM_START_LOG:-/tmp/splim_udpd_start.log}"
PROC_NAMES="${CMU_SPLIM_PROC_NAMES:-cmu_splim_listener splim_udpd}"

trap '' HUP

is_listener_running() {
    for PROC_NAME in $PROC_NAMES; do
        PIDS=$(pidof "$PROC_NAME" 2>/dev/null || true)
        [ -n "$PIDS" ] && return 0
    done
    return 1
}

is_wrapper_pid_alive() {
    p="$1"
    [ -n "$p" ] || return 1
    case "$p" in ''|*[!0-9]*) return 1;; esac
    [ "$p" -ne "$$" ] 2>/dev/null || return 1
    kill -0 "$p" 2>/dev/null || return 1
    if [ -r "/proc/$p/cmdline" ]; then
        tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'splim_udpd_start' && return 0
    fi
    return 1
}

# Fast path: exit immediately if the listener process is already running.
if is_listener_running; then
    exit 0
fi

# Acquire RAM-only lock in /tmp (wiped cleanly on every cold boot).
STALE_CLEARED=0
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    OLD_PID=$(cat "$LOCK_DIR/pid" 2>/dev/null || true)
    if [ -z "$OLD_PID" ]; then
        sleep 1
        OLD_PID=$(cat "$LOCK_DIR/pid" 2>/dev/null || true)
    fi
    if is_wrapper_pid_alive "$OLD_PID"; then
        exit 0
    fi
    rm -rf "$LOCK_DIR" 2>/dev/null || exit 0
    mkdir "$LOCK_DIR" 2>/dev/null || exit 0
    STALE_CLEARED=1
fi

chmod 0777 "$LOCK_DIR" 2>/dev/null || true
printf '%s\n' "$$" > "$LOCK_DIR/pid" 2>/dev/null || true
chmod 0666 "$LOCK_DIR/pid" 2>/dev/null || true
cleanup() { rm -rf "$LOCK_DIR" 2>/dev/null || true; }
trap cleanup EXIT INT TERM

if is_listener_running; then
    exit 0
fi

COUNT=0
while [ ! -S "$DBUS_SOCK" ] && [ "$COUNT" -lt 20 ]; do
    sleep 1
    COUNT=$((COUNT + 1))
done
[ -x "$BIN" ] || exit 0
if is_listener_running; then
    exit 0
fi

[ -e "$LISTENER_LOCK" ] && chmod 0666 "$LISTENER_LOCK" 2>/dev/null || true
"$BIN" </dev/null >/dev/null 2>&1 &
DAEMON_PID=$!
UP_SEC=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 0)
printf 'up=%s trigger=%s wrapper_pid=%s daemon_pid=%s stale_cleared=%s\n' \
    "$UP_SEC" "$TRIGGER" "$$" "$DAEMON_PID" "$STALE_CLEARED" >> "$START_LOG" 2>/dev/null || true
chmod 0666 "$START_LOG" 2>/dev/null || true
wait "$DAEMON_PID"
exit $?
STARTEOF
chmod 0755 /data_persist/splim_udpd_start.sh 2>/dev/null || true

# --- 9. Replace old instances once, then start listener singleton wrapper ONLY ---
pkill -f '/data_persist/cmu_ncm_linklocal_start.sh' 2>/dev/null || true
pkill -f '/data_persist/cmu_ncm_linklocal.sh' 2>/dev/null || true
pkill -f '/data_persist/cmu_log_pusher_start.sh' 2>/dev/null || true
pkill -f '/data_persist/splim_udpd_start.sh' 2>/dev/null || true
for PROC_NAME in cmu_splim_listener splim_udpd cmu_log_pusher; do
    PIDS=$(pidof "$PROC_NAME" 2>/dev/null || true)
    [ -n "$PIDS" ] && kill -TERM $PIDS 2>/dev/null || true
done
sleep 1
for PROC_NAME in cmu_splim_listener splim_udpd cmu_log_pusher; do
    PIDS=$(pidof "$PROC_NAME" 2>/dev/null || true)
    [ -n "$PIDS" ] && kill -9 $PIDS 2>/dev/null || true
done
rm -rf /tmp/.splim_udpd_start.lock /data_persist/.splim_udpd_start.lock /data_persist/.cmu_log_pusher_start.lock /data_persist/.cmu_ncm_linklocal_start.lock 2>/dev/null || true
[ -e /data_persist/cp-hud-mod/.cmu_splim_listener.lock ] && chmod 0666 /data_persist/cp-hud-mod/.cmu_splim_listener.lock 2>/dev/null || true
sh /data_persist/cmu_ncm_linklocal.sh >/dev/null 2>&1 || true
if [ -x /data_persist/splim_udpd_start.sh ]; then
    nohup sh /data_persist/splim_udpd_start.sh install >/dev/null 2>&1 &
fi
sleep 1
[ -e /data_persist/cp-hud-mod/.cmu_splim_listener.lock ] && chmod 0666 /data_persist/cp-hud-mod/.cmu_splim_listener.lock 2>/dev/null || true

# --- 10. Single-Conf Strict (anti crash-loop CarPlay) ---
SO_TOKEN="libpatch-blmjcicarplay"
PRELOAD_LINE='            <environ_var env_name="LD_PRELOAD" env_value="/data_persist/cp-hud-mod/libpatch-blmjcicarplay.so"/>'
LDPATH_LINE='            <environ_var env_name="LD_LIBRARY_PATH" env_value="/jci/lib:/usr/lib"/>'

if [ -f /jci/sm/sm_WCP.conf ]; then
    TARGET_CONF="/jci/sm/sm_WCP.conf"
    CLEAN_CONF="/jci/sm/sm.conf"
else
    TARGET_CONF="/jci/sm/sm.conf"
    CLEAN_CONF=""
fi

if [ -n "$CLEAN_CONF" ] && [ -f "$CLEAN_CONF" ]; then
    if grep -q "$SO_TOKEN" "$CLEAN_CONF"; then
        BAK="/data_persist/$(basename "$CLEAN_CONF").bak_precphud"
        if [ -s "$BAK" ] && ! grep -q "$SO_TOKEN" "$BAK"; then
            cp -a "$BAK" "$CLEAN_CONF"
        else
            grep -v "$SO_TOKEN" "$CLEAN_CONF" | grep -v 'LD_LIBRARY_PATH.*jci/lib:/usr/lib' > /tmp/cphud.clean && cp /tmp/cphud.clean "$CLEAN_CONF"
            rm -f /tmp/cphud.clean
        fi
    fi
fi

if [ -f "$TARGET_CONF" ]; then
    BAK="/data_persist/$(basename "$TARGET_CONF").bak_precphud"
    [ -f "$BAK" ] || cp -a "$TARGET_CONF" "$BAK" 2>/dev/null || true

    if ! grep -q "$SO_TOKEN" "$TARGET_CONF"; then
        awk -v pl="$PRELOAD_LINE" -v lp="$LDPATH_LINE" '
            /name="jciCARPLAY"/ { print; print pl; print lp; next } 1
        ' "$TARGET_CONF" > /tmp/cphud.new
        old=$(wc -l < "$TARGET_CONF"); new=$(wc -l < /tmp/cphud.new)
        if [ $((new)) -eq $((old+2)) ] && grep -q "$SO_TOKEN" /tmp/cphud.new; then
            cp /tmp/cphud.new "$TARGET_CONF"
        fi
        rm -f /tmp/cphud.new
    fi
    sed -i '/name="jciCARPLAY"/ s/reset_board="yes"/reset_board="no"/' "$TARGET_CONF" 2>/dev/null || true
fi

# --- 11. Enable NaviSupported=TRUE in devmgr_config_master.xml ---
MASTER="/etc/devmgr_config_master.xml"
if [ -f "$MASTER" ]; then
    MBAK="/data_persist/$(basename "$MASTER").bak_precphud"
    [ -f "$MBAK" ] || cp -a "$MASTER" "$MBAK" 2>/dev/null || true
    sed -i 's#<name>NaviSupported</name><value>FALSE</value>#<name>NaviSupported</name><value>TRUE</value>#' "$MASTER" 2>/dev/null || true
fi

# --- 12. Restore stage_gap2.sh to pure OEM (0755) & hook late stage_wifi.sh ONLY ---
# H2.3.2 timing invariant: keep listener launch strictly in late stage_wifi.sh
# (~50-60s post-boot, after jciCARPLAY/MFi/USB-OTG/hostapd), matching H2.3's
# proven CarPlay bring-up window while restoring OEM stage_gap2.sh to 0755.
strip_hud_stage_hooks() {
    awk '
        /^# --- VietMap Live HUD Telemetry Listener Hook/ || \
        /^# --- Mazda CMU Log Pusher Hook/ || \
        /^# --- cmu_hud_safe_singleton_hook/ {
            in_hook=1; in_if=0; next
        }
        in_hook {
            if (in_if) {
                if (/^fi[[:space:]]*$/) { in_if=0 }
                next
            }
            if (/^#/ || /^[[:space:]]*$/) { next }
            if (/^if / && (/\/data_persist\/splim_udpd_start/ || /\/data_persist\/cmu_log_pusher_start/ || /\/data_persist\/cmu_ncm_linklocal/)) {
                in_if=1; next
            }
            in_hook=0
        }
        { print }
    ' "$1"
}

GAP2_STAGE="/jci/scripts/stage_gap2.sh"
if [ -f "$GAP2_STAGE" ]; then
    [ -r "$GAP2_STAGE" ] || chmod 0755 "$GAP2_STAGE" 2>/dev/null || true
    [ -f "$GAP2_STAGE.bak_listener" ] || cp -a "$GAP2_STAGE" "$GAP2_STAGE.bak_listener" 2>/dev/null || true
    [ -f "$GAP2_STAGE.bak_listener" ] && [ ! -r "$GAP2_STAGE.bak_listener" ] && chmod 0755 "$GAP2_STAGE.bak_listener" 2>/dev/null || true
    if [ -s "$GAP2_STAGE.bak_listener" ] && ! grep -E -q 'splim_udpd|cmu_log_pusher|cmu_hud_safe_singleton_hook|VietMap Live HUD' "$GAP2_STAGE.bak_listener" 2>/dev/null; then
        cp -af "$GAP2_STAGE.bak_listener" "$GAP2_STAGE" 2>/dev/null || true
    fi
    [ -r "$GAP2_STAGE" ] || chmod 0755 "$GAP2_STAGE" 2>/dev/null || true
    strip_hud_stage_hooks "$GAP2_STAGE" > "$GAP2_STAGE.cphud.$$" 2>/dev/null &&
        chmod 0755 "$GAP2_STAGE.cphud.$$" 2>/dev/null &&
        mv "$GAP2_STAGE.cphud.$$" "$GAP2_STAGE" 2>/dev/null ||
        rm -f "$GAP2_STAGE.cphud.$$" 2>/dev/null || true
    chmod 0755 "$GAP2_STAGE" 2>/dev/null || true
fi

WIFI_STAGE="/jci/scripts/stage_wifi.sh"
if [ -f "$WIFI_STAGE" ]; then
    [ -r "$WIFI_STAGE" ] || chmod 0755 "$WIFI_STAGE" 2>/dev/null || true
    [ -f "$WIFI_STAGE.bak_listener" ] || cp -a "$WIFI_STAGE" "$WIFI_STAGE.bak_listener" 2>/dev/null || true
    [ -f "$WIFI_STAGE.bak_listener" ] && [ ! -r "$WIFI_STAGE.bak_listener" ] && chmod 0755 "$WIFI_STAGE.bak_listener" 2>/dev/null || true
    strip_hud_stage_hooks "$WIFI_STAGE" > "$WIFI_STAGE.cphud.$$" 2>/dev/null &&
        chmod 0755 "$WIFI_STAGE.cphud.$$" 2>/dev/null &&
        mv "$WIFI_STAGE.cphud.$$" "$WIFI_STAGE" 2>/dev/null ||
        rm -f "$WIFI_STAGE.cphud.$$" 2>/dev/null || true
    if [ -n "$(tail -n 1 "$WIFI_STAGE" 2>/dev/null)" ]; then
        printf '\n' >> "$WIFI_STAGE" 2>/dev/null || true
    fi
    cat << 'HOOKEOF' >> "$WIFI_STAGE"
# --- cmu_hud_safe_singleton_hook_v376_h232 ---
# Late pure-passive singleton listener hook (stage_wifi.sh only).
# No usb0 mutation, no IPv4 alias, no polling loop, no pusher autostart.
if [ -x /data_persist/splim_udpd_start.sh ]; then
    sh /data_persist/splim_udpd_start.sh stage_wifi >/dev/null 2>&1 &
fi
HOOKEOF
    chmod 0755 "$WIFI_STAGE" 2>/dev/null || true
fi

# --- 13. Write post-install manifest (distinguishing staged / installed / loaded) ---
CP_PID=$(pgrep -f jciCARPLAY 2>/dev/null | head -n 1 || true)
LISTENER_PID=$(pidof cmu_splim_listener 2>/dev/null || true)
PUSHER_PID=$(pidof cmu_log_pusher 2>/dev/null || true)
LOADED_LIBPATCH="none"
if [ -n "$CP_PID" ] && [ -r "/proc/$CP_PID/maps" ]; then
    LOADED_LIBPATCH=$(grep -m 1 'libpatch-blmjcicarplay' "/proc/$CP_PID/maps" 2>/dev/null || echo "not_loaded_yet_needs_manual_carplay_restart")
fi

BUILD_INFO="$MOD_DIR/build-info.txt"
MANIFEST_FILE="$MOD_DIR/manifest.txt"
{
    echo "release_version=$RELEASE_VER"
    echo "bundle=$BUNDLE_NAME"
    echo "installed_at=$(date)"
    echo "staged_usb_dir=$USB_DIR"
    echo "pre_change_capture_dir=$CAP_DIR"
    echo "firmware=$(grep -E -m 1 'VERSION|version|FW' /jci/version.ini 2>/dev/null || true)"
    echo "target_sm_conf=$TARGET_CONF"
    echo "staged_listener_md5=$(md5sum "$LISTENER_SRC" 2>/dev/null || echo missing)"
    echo "installed_listener_md5=$(md5sum "$MOD_DIR/cmu_splim_listener" 2>/dev/null || echo missing)"
    echo "staged_libpatch_md5=$(md5sum "$SO_SRC" 2>/dev/null || echo missing)"
    echo "installed_libpatch_md5=$(md5sum "$MOD_DIR/libpatch-blmjcicarplay.so" 2>/dev/null || echo missing)"
    echo "staged_pusher_md5=$(md5sum "$PUSHER_SRC" 2>/dev/null || echo missing)"
    echo "installed_pusher_md5=$(md5sum /data_persist/cmu_log_pusher 2>/dev/null || echo missing)"
    echo "loaded_jcicarplay_pid=${CP_PID:-none}"
    echo "loaded_libpatch_map=$LOADED_LIBPATCH"
    echo "running_listener_pid=${LISTENER_PID:-none}"
    echo "running_pusher_pid=${PUSHER_PID:-none}"
    echo "udp_port=8888"
    echo "diag_port=8889"
    echo "push_port=8890"
    echo "ncm_policy=pure_passive_oem_only"
    echo "ncm_linklocal_alias=disabled"
    echo "cmu_log_pusher_autostart=disabled"
    echo "startup_lock_dir=/tmp/.splim_udpd_start.lock"
    echo "startup_hook_target=/jci/scripts/stage_wifi.sh"
    echo "stage_gap2_hook=removed_pure_oem_0755"
    echo "stage_scripts_chmod=0755"
    echo "installer_umask=022"
    echo "speed_baseline_raw=10000"
    echo "speed_normalization=raw<=10000:unavailable; raw>10000:(raw-10000)/100"
    echo "nav_idle_guard=active_to_inactive_only"
    echo "cmu_log_clock_sync=5se_SYNC_optional_disabled_by_default_plus_cmu_monotonic_ms"
    echo "auto_reboot=disabled"
} > "$BUILD_INFO" 2>/dev/null || true
cp -f "$BUILD_INFO" "$MANIFEST_FILE" 2>/dev/null || true
chmod 0644 "$BUILD_INFO" "$MANIFEST_FILE" 2>/dev/null || true

# --- 14. Sync eMMC/Flash & finish without rebooting ---
sync
dbus-send --address=unix:path=/tmp/dbus_service_socket --type=method_call \
    --dest=com.jci.vbs.navi /com/jci/vbs/navi com.jci.vbs.navi.PlayAudioBeep uint32:1 2>/dev/null || true
sync
mount -o ro,remount / 2>/dev/null || true

echo "[OK] Pre-change logs saved to: $CAP_DIR"
echo "[OK] Installed $BUNDLE_NAME ($RELEASE_VER) + manifest: $MANIFEST_FILE"
echo "No automatic reboot performed. Run diag.sh to verify or restart CMU manually while parked."
