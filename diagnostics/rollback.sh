#!/bin/sh
# Safe rollback helper for Mazda_CX5_HUD_v3.7.6_H2.3.2_PURE_PASSIVE_NCM (no auto-reboot).
umask 022
mount -o rw,remount / 2>/dev/null || true
mount -o rw,remount /data_persist 2>/dev/null || true

# Stop external telemetry/pusher/ncm wrappers and processes before restoring files.
pkill -f '/data_persist/cmu_ncm_linklocal_start.sh' 2>/dev/null || true
pkill -f '/data_persist/cmu_ncm_linklocal.sh' 2>/dev/null || true
pkill -f '/data_persist/cmu_log_pusher_start.sh' 2>/dev/null || true
pkill -f '/data_persist/splim_udpd_start.sh' 2>/dev/null || true
killall -9 cmu_splim_listener splim_udpd cmu_log_pusher 2>/dev/null || true

# Restore original CarPlay service configuration when backup exists.
for c in /jci/sm/sm.conf /jci/sm/sm_WCP.conf; do
    [ -f "$c" ] || continue
    b="/data_persist/$(basename "$c").bak_precphud"
    if [ -s "$b" ]; then
        cp -af "$b" "$c"
    else
        sed -i '/libpatch-blmjcicarplay/d' "$c"
        sed -i '/LD_LIBRARY_PATH.*jci\/lib:\/usr\/lib/d' "$c"
    fi
done

# Restore other files only when this bundle created a backup.
for pair in \
    "/etc/devmgr_config_master.xml:/data_persist/devmgr_config_master.xml.bak_precphud" \
    "/jci/gui/common/js/Common.js:/jci/gui/common/js/Common.js.bak_touch"; do
    dst=${pair%%:*}
    src=${pair#*:}
    [ -s "$src" ] && cp -af "$src" "$dst"
done
for c in /jci/scripts/stage_gap2.sh /jci/scripts/stage_wifi.sh; do
    [ -f "$c.bak_listener" ] && [ ! -r "$c.bak_listener" ] && chmod 0755 "$c.bak_listener" 2>/dev/null || true
    [ -f "$c" ] && [ ! -r "$c" ] && chmod 0755 "$c" 2>/dev/null || true
    if [ -s "$c.bak_listener" ]; then
        cp -af "$c.bak_listener" "$c"
    elif [ -f "$c" ]; then
        awk '
            /^# --- VietMap Live HUD Telemetry Listener Hook/ || \
            /^# --- Mazda CMU Log Pusher Hook/ || \
            /^# --- cmu_hud_safe_singleton_hook/ { in_hook=1; in_if=0; next }
            in_hook {
                if (in_if) { if (/^fi[[:space:]]*$/) { in_if=0 }; next }
                if (/^#/ || /^[[:space:]]*$/) { next }
                if (/^if / && (/\/data_persist\/splim_udpd_start/ || /\/data_persist\/cmu_log_pusher_start/ || /\/data_persist\/cmu_ncm_linklocal/)) { in_if=1; next }
                in_hook=0
            }
            { print }
        ' "$c" > "$c.rb.$$" 2>/dev/null && chmod 0755 "$c.rb.$$" && mv "$c.rb.$$" "$c" || rm -f "$c.rb.$$"
    fi
    [ -f "$c" ] && chmod 0755 "$c" 2>/dev/null || true
done
for pair in \
    "/jci/gui/apps/system/js/systemApp.js:/jci/gui/apps/system/js/systemApp.js.org" \
    "/jci/gui/apps/vehsettings/js/vehsettingsApp.js:/jci/gui/apps/vehsettings/js/vehsettingsApp.js.org"; do
    dst=${pair%%:*}
    src=${pair#*:}
    [ -s "$src" ] && cp -af "$src" "$dst"
done

# Disable installed binaries without deleting backups.
for f in /data_persist/cp-hud-mod/libpatch-blmjcicarplay.so \
         /data_persist/cp-hud-mod/cmu_splim_listener \
         /data_persist/cp-hud-mod/splim_udpd \
         /data_persist/cp-hud-mod/cmu_log_pusher \
         /data_persist/cmu_log_pusher; do
    [ -f "$f" ] && mv -f "$f" "$f.disabled"
done
rm -f /data_persist/splim_udpd_start.sh /data_persist/cmu_log_pusher_start.sh /data_persist/cmu_ncm_linklocal.sh /data_persist/cmu_ncm_linklocal_start.sh
rm -rf /tmp/.splim_udpd_start.lock /tmp/splim_udpd_start.log /data_persist/.splim_udpd_start.lock /data_persist/.cmu_log_pusher_start.lock /data_persist/.cmu_ncm_linklocal_start.lock
rm -f /data_persist/cp-hud-mod/.cmu_splim_listener.lock /data_persist/cp-hud-mod/.cmu_log_pusher.lock
rm -f /data_persist/splim /data_persist/nav /data_persist/splim_over /tmp/splim_over /tmp/splim /tmp/nav
sync
mount -o ro,remount / 2>/dev/null || true
pkill -9 jciCARPLAY 2>/dev/null || true
echo '[OK] Rollback complete; reboot CMU manually while parked after checking diag.log.'
