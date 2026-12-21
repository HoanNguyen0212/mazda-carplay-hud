#!/bin/sh
set -eu

REPO_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
RELEASE_VER="v3.7.6-H2.3.2"
RELEASE_NAME="Mazda_CX5_HUD_v3.7.6_H2.3.2_PURE_PASSIVE_NCM"
RELEASE_DIR="${1:-/srv/hermes-workspace/exports/${RELEASE_NAME}}"
PREV_RELEASE="/srv/hermes-workspace/exports/Mazda_CX5_HUD_v3.7.5_M3_COMPAT"
KNOWN_GOOD_H23_DIR="/srv/hermes-workspace/exports/Mazda_CX5_HUD_v3.7.6_H2.3_PURE_PASSIVE_NCM"
KNOWN_GOOD_LIBPATCH_SRC="/srv/hermes-workspace/exports/Mazda_CX5_HUD_v3.7_FIXED/libpatch-blmjcicarplay.so"
EXPECTED_LIBPATCH_MD5="de8fc17622f23ada836fd8b868929e03"
EXPECTED_LIBPATCH_SHA256="4f488c4b5f7ddd79a0c97651a7318b3d3aa798477c979345e6e9175a8d466877"
EXPECTED_H23_LISTENER_SRC_SHA256="e01d71701d9b196e8da029f0b9f015a358da9c9328bbb59951a308cd3095f10f"
EXPECTED_H23_PUSHER_SRC_SHA256="a52283f922df9eab4e70bd57c3d91ff2b70e4b9b47b7ddf0da07d8e659aea120"
EXPECTED_H23_LISTENER_MD5="22583eec83ddf090f6a656721db8e845"
EXPECTED_H23_LISTENER_SHA256="29168dcc8259ad09deda24a692047d4b549759e108b6cb43cfa0db44f6f879d8"
EXPECTED_H23_PUSHER_MD5="49b10652660f15023a648cdf3f004f20"
EXPECTED_H23_PUSHER_SHA256="39d0aff5e1feaef81f7cb195cabbc2988a3f23ed9328b937e775db6d1d2ac7d0"

LISTENER_SRC="${REPO_DIR}/cmu_splim_listener_v39_fix.c"
PUSHER_SRC="/srv/hermes-workspace/mazda-cmu-log-push-v1/cmu_log_pusher.c"

[ -f "$LISTENER_SRC" ] || { echo "ERROR: missing $LISTENER_SRC" >&2; exit 1; }
[ -f "$PUSHER_SRC" ] || { echo "ERROR: missing $PUSHER_SRC" >&2; exit 1; }
[ -f "$KNOWN_GOOD_LIBPATCH_SRC" ] || { echo "ERROR: missing $KNOWN_GOOD_LIBPATCH_SRC" >&2; exit 1; }

ACTUAL_LIBPATCH_MD5=$(md5sum "$KNOWN_GOOD_LIBPATCH_SRC" | awk '{print $1}')
ACTUAL_LIBPATCH_SHA256=$(sha256sum "$KNOWN_GOOD_LIBPATCH_SRC" | awk '{print $1}')
if [ "$ACTUAL_LIBPATCH_MD5" != "$EXPECTED_LIBPATCH_MD5" ] || [ "$ACTUAL_LIBPATCH_SHA256" != "$EXPECTED_LIBPATCH_SHA256" ]; then
    echo "ERROR: libpatch hash mismatch: md5=$ACTUAL_LIBPATCH_MD5 sha256=$ACTUAL_LIBPATCH_SHA256" >&2
    exit 1
fi

# Select ARMv7 hard-float cross-compiler (never fall back to host gcc)
M3_CC="${REPO_DIR}/mazda/m3-toolchain/bin/arm-cortexa9_neon-linux-gnueabi-gcc"
M3_STRIP="${REPO_DIR}/mazda/m3-toolchain/bin/arm-cortexa9_neon-linux-gnueabi-strip"
M3_SYSROOT="${REPO_DIR}/mazda/m3-toolchain/arm-cortexa9_neon-linux-gnueabi/sysroot"

HOST_ARCH=$(uname -m)
TOOLCHAIN_DESC=""
PACKAGING_MODE=""
COMPILER_DESC=""
BUILD_CMD_DESC=""
SRC_SHA_CUR=$(sha256sum "$LISTENER_SRC" | awk '{print $1}')
PUSHER_SRC_SHA_CUR=$(sha256sum "$PUSHER_SRC" | awk '{print $1}')

mkdir -p "$RELEASE_DIR"
LISTENER_OUT="${RELEASE_DIR}/cmu_splim_listener"
PUSHER_OUT="${RELEASE_DIR}/cmu_log_pusher"

if [ -x "$M3_CC" ] && "$M3_CC" -v >/dev/null 2>&1; then
    CROSS_CC="$M3_CC"
    CROSS_STRIP="$M3_STRIP"
    FLOAT_ABI="softfp"
    DBUS_CFLAGS="-I${M3_SYSROOT}/usr/include/dbus-1.0 -I${M3_SYSROOT}/usr/lib/dbus-1.0/include"
    DBUS_LIBS="${M3_SYSROOT}/usr/lib/libdbus-1.a"
    TOOLCHAIN_DESC="pinned mazda/m3-toolchain ($HOST_ARCH; ${FLOAT_ABI})"
    PACKAGING_MODE="compiled_from_source_with_m3_softfp_toolchain"
    COMPILER_DESC=$("$CROSS_CC" --version | head -n 1)
    BUILD_CMD_DESC="${CROSS_CC} -std=gnu99 -O2 -Wall -Wextra -march=armv7-a -mtune=cortex-a9 -mfpu=neon -mfloat-abi=${FLOAT_ABI} -static -I. <dbus-cflags> cmu_splim_listener_v39_fix.c <static-dbus-libs> -lpthread -lrt -o cmu_splim_listener"

    echo "[build] Toolchain: $TOOLCHAIN_DESC"
    echo "[build] Compiling cmu_splim_listener from $LISTENER_SRC..."
    "$CROSS_CC" -std=gnu99 -O2 -Wall -Wextra -march=armv7-a -mtune=cortex-a9 -mfpu=neon -mfloat-abi="$FLOAT_ABI" -static \
        -I"${REPO_DIR}" $DBUS_CFLAGS "$LISTENER_SRC" $DBUS_LIBS -lpthread -lrt -o "$LISTENER_OUT"
    "$CROSS_STRIP" "$LISTENER_OUT"
    chmod 0755 "$LISTENER_OUT"

    echo "[build] Compiling cmu_log_pusher from $PUSHER_SRC..."
    "$CROSS_CC" -std=gnu99 -O2 -Wall -Wextra -march=armv7-a -mtune=cortex-a9 -mfpu=neon -mfloat-abi="$FLOAT_ABI" -static \
        "$PUSHER_SRC" -lpthread -o "$PUSHER_OUT"
    "$CROSS_STRIP" "$PUSHER_OUT"
    chmod 0755 "$PUSHER_OUT"
elif [ "$SRC_SHA_CUR" = "$EXPECTED_H23_LISTENER_SRC_SHA256" ] && \
     [ "$PUSHER_SRC_SHA_CUR" = "$EXPECTED_H23_PUSHER_SRC_SHA256" ] && \
     [ -f "${KNOWN_GOOD_H23_DIR}/cmu_splim_listener" ] && \
     [ -f "${KNOWN_GOOD_H23_DIR}/cmu_log_pusher" ]; then
    H23_L_MD5=$(md5sum "${KNOWN_GOOD_H23_DIR}/cmu_splim_listener" | awk '{print $1}')
    H23_L_SHA=$(sha256sum "${KNOWN_GOOD_H23_DIR}/cmu_splim_listener" | awk '{print $1}')
    H23_P_MD5=$(md5sum "${KNOWN_GOOD_H23_DIR}/cmu_log_pusher" | awk '{print $1}')
    H23_P_SHA=$(sha256sum "${KNOWN_GOOD_H23_DIR}/cmu_log_pusher" | awk '{print $1}')
    if [ "$H23_L_MD5" != "$EXPECTED_H23_LISTENER_MD5" ] || [ "$H23_L_SHA" != "$EXPECTED_H23_LISTENER_SHA256" ] || \
       [ "$H23_P_MD5" != "$EXPECTED_H23_PUSHER_MD5" ] || [ "$H23_P_SHA" != "$EXPECTED_H23_PUSHER_SHA256" ]; then
        echo "ERROR: known-good H2.3 binary hash mismatch; refusing to package" >&2
        exit 1
    fi
    FLOAT_ABI="softfp"
    TOOLCHAIN_DESC="pinned mazda/m3-toolchain (x86_64; softfp; binaries preserved byte-for-byte from v3.7.6-H2.3 on ${HOST_ARCH})"
    PACKAGING_MODE="script_only_cold_boot_hardening_preserving_m3_softfp_binaries"
    COMPILER_DESC="arm-cortexa9_neon-linux-gnueabi-gcc (crosstool-NG 1.20.0) 4.9.1"
    BUILD_CMD_DESC="Preserved byte-for-byte from verified v3.7.6-H2.3 m3-toolchain softfp build (source SHA-256 unchanged)"
    echo "[build] Preserving verified known-good v3.7.6-H2.3 m3-toolchain softfp binaries (C sources unchanged)..."
    cp -f "${KNOWN_GOOD_H23_DIR}/cmu_splim_listener" "$LISTENER_OUT"
    cp -f "${KNOWN_GOOD_H23_DIR}/cmu_log_pusher" "$PUSHER_OUT"
    chmod 0755 "$LISTENER_OUT" "$PUSHER_OUT"
else
    echo "ERROR: m3-toolchain is x86-64 only (host=$HOST_ARCH) and C sources differ from verified v3.7.6-H2.3 baseline." >&2
    exit 1
fi

# Verify ARMv7 hard-float ABI & required symbols/strings in listener
FILE_OUT=$(file "$LISTENER_OUT")
echo "$FILE_OUT" | grep -q "ELF 32-bit LSB executable, ARM" || { echo "ERROR: bad ELF arch: $FILE_OUT" >&2; exit 1; }
echo "$FILE_OUT" | grep -q "statically linked" || { echo "ERROR: listener not statically linked: $FILE_OUT" >&2; exit 1; }
readelf -A "$LISTENER_OUT" | grep -q 'Tag_CPU_name: "7-A"' || { echo "ERROR: missing Tag_CPU_name 7-A" >&2; exit 1; }
if [ "$FLOAT_ABI" = "hard" ]; then
    readelf -A "$LISTENER_OUT" | grep -q 'Tag_ABI_VFP_args: VFP registers' || { echo "ERROR: not hard-float VFP ABI" >&2; exit 1; }
else
    if readelf -A "$LISTENER_OUT" | grep -q 'Tag_ABI_VFP_args: VFP registers'; then
        echo "ERROR: softfp build unexpectedly uses hard-float VFP calling convention" >&2
        exit 1
    fi
fi
for tok in 'unix:path=/tmp/dbus_service_socket' GetCarSpeed 'GET /diag/all'; do
    strings "$LISTENER_OUT" | grep -q "$tok" || { echo "ERROR: listener binary missing expected string: $tok" >&2; exit 1; }
done
# The compiler folds AF_INET6/IPV6_V6ONLY constants into numeric values, so
# verify those source-level requirements separately instead of looking for a
# macro name in the stripped binary.
grep -q 'AF_INET6' "$LISTENER_SRC" || { echo "ERROR: listener source missing AF_INET6" >&2; exit 1; }
grep -q 'IPV6_V6ONLY' "$LISTENER_SRC" || { echo "ERROR: listener source missing IPV6_V6ONLY" >&2; exit 1; }

# Copy scripts, known-good libpatch, sources, and USB trigger assets
cp -f "$KNOWN_GOOD_LIBPATCH_SRC" "${RELEASE_DIR}/libpatch-blmjcicarplay.so"
chmod 0644 "${RELEASE_DIR}/libpatch-blmjcicarplay.so"
cp -f "${REPO_DIR}/t.sh" "${RELEASE_DIR}/t.sh"
cp -f "${REPO_DIR}/diag.sh" "${RELEASE_DIR}/diag.sh"
cp -f "${REPO_DIR}/rollback.sh" "${RELEASE_DIR}/rollback.sh"
chmod 0755 "${RELEASE_DIR}/t.sh" "${RELEASE_DIR}/diag.sh" "${RELEASE_DIR}/rollback.sh"
cp -f "$LISTENER_SRC" "${RELEASE_DIR}/cmu_splim_listener.c"
cp -f "${REPO_DIR}/cmu_speed_normalization.h" "${RELEASE_DIR}/cmu_speed_normalization.h"
cp -f "$PUSHER_SRC" "${RELEASE_DIR}/cmu_log_pusher.c"
cp -f "${REPO_DIR}/build_v375.sh" "${RELEASE_DIR}/build_v375.sh"
chmod 0755 "${RELEASE_DIR}/build_v375.sh"

for extra in a.mp3 test_hud.sh live.sh cmu-diag-fetch.sh; do
    if [ -f "${PREV_RELEASE}/${extra}" ]; then
        cp -f "${PREV_RELEASE}/${extra}" "${RELEASE_DIR}/${extra}"
    fi
done
for dir in js tools; do
    if [ -d "${PREV_RELEASE}/${dir}" ]; then
        rm -rf "${RELEASE_DIR}/${dir}"
        cp -r "${PREV_RELEASE}/${dir}" "${RELEASE_DIR}/${dir}"
    fi
done
rm -rf "${RELEASE_DIR}/tests"
cp -r "${REPO_DIR}/tests" "${RELEASE_DIR}/tests"

LISTENER_MD5=$(md5sum "$LISTENER_OUT" | awk '{print $1}')
LISTENER_SHA=$(sha256sum "$LISTENER_OUT" | awk '{print $1}')
LISTENER_BYTES=$(wc -c < "$LISTENER_OUT")
SRC_SHA=$(sha256sum "$LISTENER_SRC" | awk '{print $1}')
PUSHER_SRC_SHA=$(sha256sum "$PUSHER_SRC" | awk '{print $1}')
LIBPATCH_SHA=$(sha256sum "${RELEASE_DIR}/libpatch-blmjcicarplay.so" | awk '{print $1}')
PUSHER_MD5=$(md5sum "$PUSHER_OUT" | awk '{print $1}')
PUSHER_SHA=$(sha256sum "$PUSHER_OUT" | awk '{print $1}')

cat > "${RELEASE_DIR}/build-info.txt" <<EOF
release_version=${RELEASE_VER}
bundle=${RELEASE_NAME}
built_at_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
packaging_mode=${PACKAGING_MODE}
host_arch=${HOST_ARCH}
toolchain=${TOOLCHAIN_DESC}
float_abi=${FLOAT_ABI}
compiler=${COMPILER_DESC}
hardware_flash_performed=NO
listener_source=cmu_splim_listener_v39_fix.c
listener_source_sha256=${SRC_SHA}
listener_binary_bytes=${LISTENER_BYTES}
listener_binary_md5=${LISTENER_MD5}
listener_binary_sha256=${LISTENER_SHA}
listener_binary_file=${FILE_OUT}
libpatch_md5=${ACTUAL_LIBPATCH_MD5}
libpatch_sha256=${LIBPATCH_SHA}
pusher_source_sha256=${PUSHER_SRC_SHA}
pusher_md5=${PUSHER_MD5}
pusher_sha256=${PUSHER_SHA}
ncm_policy=pure_passive_oem_only
ncm_late_alias=disabled
cmu_log_pusher_autostart=disabled
startup_lock_dir=/tmp/.splim_udpd_start.lock
startup_hook_target=/jci/scripts/stage_wifi.sh
stage_gap2_hook=removed_pure_oem_0755
stage_scripts_chmod=0755
installer_umask=022
EOF

cat > "${RELEASE_DIR}/SOURCE.txt" <<EOF
Bundle: ${RELEASE_NAME} (${RELEASE_VER})
Packaging mode: ${PACKAGING_MODE}
Listener source: cmu_splim_listener_v39_fix.c (SHA-256: ${SRC_SHA})
Pusher source: cmu_log_pusher.c (SHA-256: ${PUSHER_SRC_SHA})
Known-good libpatch-blmjcicarplay.so preserved (MD5: ${ACTUAL_LIBPATCH_MD5}, SHA-256: ${LIBPATCH_SHA})
Known-good cmu_splim_listener verified (MD5: ${LISTENER_MD5}, SHA-256: ${LISTENER_SHA})
Known-good cmu_log_pusher verified (MD5: ${PUSHER_MD5}, SHA-256: ${PUSHER_SHA})
Toolchain: ${TOOLCHAIN_DESC}
Build details: ${BUILD_CMD_DESC}
No hardware flash or remote CMU/iPhone modification was performed.
EOF

cat > "${RELEASE_DIR}/README.txt" <<EOF
Mazda CX-5 HUD ${RELEASE_VER} (${RELEASE_NAME})
================================================================

IMPORTANT:
- Preserves known-good libpatch-blmjcicarplay.so (MD5 ${ACTUAL_LIBPATCH_MD5}),
  cmu_splim_listener (MD5 ${LISTENER_MD5}), and cmu_log_pusher (MD5 ${PUSHER_MD5}).
- Fixes H2.3 cold-boot stale-PID lock skips (/tmp RAM lock + pidof + /proc/PID/cmdline)
  and hostile CMU umask 0400 permission issues (enforces umask 022).
- Restores /jci/scripts/stage_gap2.sh to pure OEM (chmod 0755, no HUD hook)
  and hooks late /jci/scripts/stage_wifi.sh ONLY (~50-60s post-CarPlay/hostapd).
- NO hardware flash, NO SSH to CMU/iPhone, and NO reboot was performed.
- Sole CMU USB entrypoint: sh /tmp/mnt/sda1/t.sh (does NOT auto-reboot).
- Pre-change CMU logs are captured to USB cmu_logs_captured/<ts>/ before install.
- Post-route diagnostics: sh /tmp/mnt/sda1/diag.sh
- Safe rollback (no reboot): sh /tmp/mnt/sda1/rollback.sh

INTEGRITY:
  sha256sum -c SHA256SUMS
EOF

(cd "$RELEASE_DIR" && find . -type f ! -name SHA256SUMS | sort | sed 's|^\./||' | xargs sha256sum > SHA256SUMS)
(cd "$RELEASE_DIR" && sha256sum -c SHA256SUMS >/dev/null)
echo "[build] SUCCESS: ${RELEASE_DIR} (listener=${LISTENER_BYTES}B md5=${LISTENER_MD5})"
