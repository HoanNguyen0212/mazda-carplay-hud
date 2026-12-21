#!/bin/sh
set -eu

REPO_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
RELEASE_DIR="${1:-/srv/hermes-workspace/exports/Mazda_CX5_HUD_v3.7.6_H2.3.2_PURE_PASSIVE_NCM}"
SCRATCH="${TMPDIR:-/home/hermes/.hermes/cache/scratch}"
mkdir -p "$SCRATCH"

LISTENER_C="${REPO_DIR}/cmu_splim_listener_v39_fix.c"
[ -f "$LISTENER_C" ] || LISTENER_C="${REPO_DIR}/cmu_splim_listener.c"

echo "[1/5] Speed normalization C unit tests..."
CC_BIN="${CC:-cc}"
"$CC_BIN" -O2 -Wall -Wextra -I"$REPO_DIR" "${REPO_DIR}/tests/cmu_speed_normalization_test.c" -o "${SCRATCH}/cmu_speed_normalization_test"
"${SCRATCH}/cmu_speed_normalization_test"

echo "[2/5] Local HTTP /diag & /diag/all read-only C unit test..."
gcc -O2 -Wall -Wextra -I"$REPO_DIR" -I"${REPO_DIR}/tests/mock_dbus" \
    "${REPO_DIR}/tests/test_diag_http_readonly.c" -o "${SCRATCH}/test_diag_http_readonly"
"${SCRATCH}/test_diag_http_readonly"

echo "[3/5] Shell syntax & pure-passive/no-reboot safety static checks..."
for s in t.sh diag.sh rollback.sh build_v375.sh; do
    sh -n "${REPO_DIR}/${s}"
    ! grep -q "$(printf '\r')" "${REPO_DIR}/${s}" || { echo "FAIL: CRLF found in ${s}"; exit 1; }
done
! grep -v '^[[:space:]]*#' "${REPO_DIR}/t.sh" | grep -v '^[[:space:]]*echo ' | grep -E -q 'SafeReboot|\breboot\b' || { echo "FAIL: reboot found in t.sh"; exit 1; }
! grep -v '^[[:space:]]*#' "${REPO_DIR}/rollback.sh" | grep -v '^[[:space:]]*echo ' | grep -E -q 'SafeReboot|\breboot\b' || { echo "FAIL: reboot found in rollback.sh"; exit 1; }
! grep -q 'Common.js' "${REPO_DIR}/t.sh" || { echo "FAIL: t.sh must not rewrite OEM touch lock"; exit 1; }
! grep -q 'set_speed_restriction_config' "${REPO_DIR}/t.sh" || { echo "FAIL: t.sh must not rewrite OEM touch lock"; exit 1; }
grep -q 'policy=pure_passive_oem_only' "${REPO_DIR}/t.sh" || { echo "FAIL: t.sh must use pure_passive_oem_only policy"; exit 1; }
grep -q 'ncm_linklocal_alias=disabled' "${REPO_DIR}/t.sh" || { echo "FAIL: t.sh must mark ncm_linklocal_alias=disabled"; exit 1; }
grep -q 'cmu_log_pusher_autostart=disabled' "${REPO_DIR}/t.sh" || { echo "FAIL: t.sh must mark cmu_log_pusher_autostart=disabled"; exit 1; }
# Pure Passive H2.3 invariants: NO usb0 mutation, NO IPv4 alias, NO pusher launch
! grep -v '^[[:space:]]*#' "${REPO_DIR}/t.sh" | grep -E -q 'ifconfig .* up|ifconfig usb0:1|ifconfig "\$NCM_IF":1|ip addr add|ip route add 169\.254|killall.*(cmu|splim)' || { echo "FAIL: forbidden usb0/route/killall command in t.sh"; exit 1; }
! grep -v '^[[:space:]]*#' "${REPO_DIR}/t.sh" | grep -E -q '(^|[[:space:]])(nohup[[:space:]]+)?sh[[:space:]]+/data_persist/cmu_ncm_linklocal_start\.sh|(^|[[:space:]])(nohup[[:space:]]+)?sh[[:space:]]+/data_persist/cmu_log_pusher_start\.sh|(^|[[:space:]])sh[[:space:]]+/data_persist/cmu_ncm_linklocal\.sh[[:space:]]+--late' || { echo "FAIL: legacy late-alias or pusher autostart still active in t.sh"; exit 1; }
grep -q 'cmu_hud_safe_singleton_hook_v376_h232' "${REPO_DIR}/t.sh" || { echo "FAIL: H2.3.2 singleton stage_wifi hook missing"; exit 1; }
# H2.3.2 cold-boot & timing invariants: umask 022, RAM lock in /tmp, pidof + cmdline check,
# stage_gap2.sh restored to pure OEM 0755 (NO listener hook), late stage_wifi.sh hook ONLY
grep -q '^umask 022$' "${REPO_DIR}/t.sh" || { echo "FAIL: umask 022 missing in t.sh"; exit 1; }
grep -q '^umask 022$' "${REPO_DIR}/diag.sh" || { echo "FAIL: umask 022 missing in diag.sh"; exit 1; }
grep -q '^umask 022$' "${REPO_DIR}/rollback.sh" || { echo "FAIL: umask 022 missing in rollback.sh"; exit 1; }
grep -q 'LOCK_DIR=.*/tmp/\.splim_udpd_start\.lock' "${REPO_DIR}/t.sh" || { echo "FAIL: startup wrapper must lock in /tmp"; exit 1; }
! grep -q '^LOCK_DIR=/data_persist/\.splim_udpd_start\.lock' "${REPO_DIR}/t.sh" || { echo "FAIL: persistent flash LOCK_DIR still present in t.sh"; exit 1; }
grep -q 'is_listener_running()' "${REPO_DIR}/t.sh" || { echo "FAIL: pidof listener check missing in startup wrapper"; exit 1; }
grep -q '/proc/\$p/cmdline' "${REPO_DIR}/t.sh" || { echo "FAIL: /proc/PID/cmdline verification missing in startup wrapper"; exit 1; }
grep -q 'strip_hud_stage_hooks()' "${REPO_DIR}/t.sh" || { echo "FAIL: strip_hud_stage_hooks helper missing in t.sh"; exit 1; }
grep -q 'stage_gap2_hook=removed_pure_oem_0755' "${REPO_DIR}/t.sh" || { echo "FAIL: stage_gap2 pure-OEM manifest invariant missing in t.sh"; exit 1; }
grep -q 'startup_hook_target=/jci/scripts/stage_wifi.sh' "${REPO_DIR}/t.sh" || { echo "FAIL: stage_wifi-only hook target missing in t.sh"; exit 1; }
! grep -q 'for STARTUP_SCRIPT in /jci/scripts/stage_gap2.sh /jci/scripts/stage_wifi.sh' "${REPO_DIR}/t.sh" || { echo "FAIL: t.sh must not hook stage_gap2.sh"; exit 1; }
sh "${REPO_DIR}/tests/test_splim_startup_wrapper.sh"

cap_line=$(grep -n 'CAP_DIR=' "${REPO_DIR}/t.sh" | head -n 1 | cut -d: -f1)
rm_line=$(grep -n 'rm -f /data_persist/splim' "${REPO_DIR}/t.sh" | head -n 1 | cut -d: -f1)
[ "$cap_line" -lt "$rm_line" ] || { echo "FAIL: pre-change capture must precede cleanup"; exit 1; }

echo "[4/5] Listener source static checks (AF_INET6, ports, read-only diag)..."
grep -q 'AF_INET6' "$LISTENER_C"
grep -q 'IPV6_V6ONLY' "$LISTENER_C"
grep -q 'LISTEN_PORT.*8888' "$LISTENER_C"
grep -q 'DIAG_PORT.*8889' "$LISTENER_C"
grep -q 'GET /diag/all' "$LISTENER_C"
! grep -E -q 'unlink\(|remove\(|O_TRUNC' "$LISTENER_C" || { echo "FAIL: destructive file op in listener"; exit 1; }

if [ -d "$RELEASE_DIR" ]; then
    echo "[5/5] Release artifact & SHA256SUMS verification in ${RELEASE_DIR}..."
    (cd "$RELEASE_DIR" && sha256sum -c SHA256SUMS)
    file "${RELEASE_DIR}/cmu_splim_listener" | grep -q 'ELF 32-bit LSB executable, ARM'
    file "${RELEASE_DIR}/cmu_splim_listener" | grep -q 'statically linked'
    readelf -A "${RELEASE_DIR}/cmu_splim_listener" | grep -q 'Tag_CPU_name: "7-A"'
    readelf -A "${RELEASE_DIR}/cmu_splim_listener" | grep -Eq 'Tag_ABI_VFP_args: VFP registers|Tag_ABI_HardFP_use:'
    ! readelf -A "${RELEASE_DIR}/cmu_splim_listener" | grep -q 'Tag_ABI_VFP_args: VFP registers' || { echo "FAIL: listener unexpectedly hard-float instead of m3 softfp"; exit 1; }
    for tok in 'unix:path=/tmp/dbus_service_socket' GetCarSpeed 'GET /diag/all'; do
        strings "${RELEASE_DIR}/cmu_splim_listener" | grep -q "$tok"
    done
    listener_md5=$(md5sum "${RELEASE_DIR}/cmu_splim_listener" | awk '{print $1}')
    listener_sha=$(sha256sum "${RELEASE_DIR}/cmu_splim_listener" | awk '{print $1}')
    [ "$listener_md5" = "22583eec83ddf090f6a656721db8e845" ] || { echo "FAIL: listener md5=$listener_md5"; exit 1; }
    [ "$listener_sha" = "29168dcc8259ad09deda24a692047d4b549759e108b6cb43cfa0db44f6f879d8" ] || { echo "FAIL: listener sha256=$listener_sha"; exit 1; }
    file "${RELEASE_DIR}/cmu_log_pusher" | grep -q 'ELF 32-bit LSB executable, ARM'
    file "${RELEASE_DIR}/cmu_log_pusher" | grep -q 'statically linked'
    readelf -A "${RELEASE_DIR}/cmu_log_pusher" | grep -q 'Tag_CPU_name: "7-A"'
    pusher_md5=$(md5sum "${RELEASE_DIR}/cmu_log_pusher" | awk '{print $1}')
    pusher_sha=$(sha256sum "${RELEASE_DIR}/cmu_log_pusher" | awk '{print $1}')
    [ "$pusher_md5" = "49b10652660f15023a648cdf3f004f20" ] || { echo "FAIL: pusher md5=$pusher_md5"; exit 1; }
    [ "$pusher_sha" = "39d0aff5e1feaef81f7cb195cabbc2988a3f23ed9328b937e775db6d1d2ac7d0" ] || { echo "FAIL: pusher sha256=$pusher_sha"; exit 1; }
    libpatch_md5=$(md5sum "${RELEASE_DIR}/libpatch-blmjcicarplay.so" | awk '{print $1}')
    libpatch_sha=$(sha256sum "${RELEASE_DIR}/libpatch-blmjcicarplay.so" | awk '{print $1}')
    [ "$libpatch_md5" = "de8fc17622f23ada836fd8b868929e03" ] || { echo "FAIL: libpatch md5=$libpatch_md5"; exit 1; }
    [ "$libpatch_sha" = "4f488c4b5f7ddd79a0c97651a7318b3d3aa798477c979345e6e9175a8d466877" ] || { echo "FAIL: libpatch sha256=$libpatch_sha"; exit 1; }
    echo "Release verification: PASS"
else
    echo "[5/5] Skipped release dir check (not built yet): $RELEASE_DIR"
fi
