# Mazda CX-5 HUD CMU Diagnostics — `v3.7.6-H2.3.2` (Stable)

> **Current release:** `v3.7.6-H2.3.2` (`Mazda_CX5_HUD_v3.7.6_H2.3.2_PURE_PASSIVE_NCM`) — verified stable on Mazda CX-5 CMU150 FW `74.00.324` paired with GMapHUD `0.2.36~hud2.1.6`.
>
> **Download USB-ready release bundle (includes prebuilt ARMv7 softfp binaries):**
> `https://github.com/HoanNguyen0212/mazda-carplay-hud/releases/download/v3.7.6-H2.3.2/Mazda_CX5_HUD_v3.7.6_H2.3.2_PURE_PASSIVE_NCM.zip`
>
> Release page: `https://github.com/HoanNguyen0212/mazda-carplay-hud/releases/tag/v3.7.6-H2.3.2`

Compiled ELF binaries (`libpatch-blmjcicarplay.so`, `cmu_splim_listener`, `cmu_log_pusher`) are **not** committed to git; they are distributed exclusively inside the verified GitHub Release ZIP asset alongside `SHA256SUMS`.

## Key policies & fixes in `v3.7.6-H2.3.2`

- **Pure-passive OEM NCM policy:** `t.sh` never mutates `usb0` (no `usb0:1` alias, no `ip addr add`, no polling loop) and keeps `cmu_log_pusher` autostart disabled (no `AF_PACKET`/`SOCK_RAW`), preserving composite `iap_ncm` (`f_iap` iAP2 GPS + `f_ncm` `usb0`).
- **Cold-boot stale-PID lock fix:** startup wrapper locks in RAM (`/tmp/.splim_udpd_start.lock`) instead of persistent flash and validates lock holders with `pidof` + `/proc/$p/cmdline`.
- **Hostile umask hardening:** enforces `umask 022` across `t.sh`, `diag.sh`, `rollback.sh`, and the startup wrapper so lock/log/stage files are never created unreadable under CMU `umask 0400`.
- **Late `stage_wifi.sh` hook only:** restores `/jci/scripts/stage_gap2.sh` to pure OEM (`0755`, no HUD hook) and attaches the singleton hook (`cmu_hud_safe_singleton_hook_v376_h232`) solely to `/jci/scripts/stage_wifi.sh` (~50–60s post-CarPlay/hostapd).
- **Safety invariants:** single-conf strict mode, retains OEM touchscreen speed lock, captures pre-change CMU logs to USB before editing, and **never auto-reboots**.
- **Dual-stack telemetry listener:** `cmu_splim_listener` binds `AF_INET6` dual-stack on UDP `8888` and read-only HTTP `/diag` + `/diag/all` on port `8889` natively over OEM IPv6 (`cmu.local`).

## Safe USB install, diagnostics, and rollback

Extract `Mazda_CX5_HUD_v3.7.6_H2.3.2_PURE_PASSIVE_NCM.zip` to a FAT32 USB drive root and verify checksums before running:

```sh
# Verify bundle integrity (expect 18/18 OK)
sha256sum -c SHA256SUMS

# Install on CMU (sole entrypoint; does NOT auto-reboot)
sh /tmp/mnt/sda1/t.sh

# Read-only post-route diagnostics
sh /tmp/mnt/sda1/diag.sh

# Safe rollback to pure OEM hooks/config (does NOT auto-reboot)
sh /tmp/mnt/sda1/rollback.sh
```

## Preserved ARMv7 softfp binaries (in Release ZIP only)

| File | Size (bytes) | MD5 | SHA-256 |
|---|---:|---|---|
| `libpatch-blmjcicarplay.so` | 42999 | `de8fc17622f23ada836fd8b868929e03` | `4f488c4b5f7ddd79a0c97651a7318b3d3aa798477c979345e6e9175a8d466877` |
| `cmu_splim_listener` | 794224 | `22583eec83ddf090f6a656721db8e845` | `29168dcc8259ad09deda24a692047d4b549759e108b6cb43cfa0db44f6f879d8` |
| `cmu_log_pusher` | 530576 | `49b10652660f15023a648cdf3f004f20` | `39d0aff5e1feaef81f7cb195cabbc2988a3f23ed9328b937e775db6d1d2ac7d0` |

## Release ZIP integrity

- Archive: `Mazda_CX5_HUD_v3.7.6_H2.3.2_PURE_PASSIVE_NCM.zip`
- Size: `688133` bytes
- SHA-256: `713e0686a16ff98457e6ff30b40adc012a7e1cd241793a85739575552611ad3c`

## Running offline checks from git

```sh
sh -n diagnostics/t.sh diagnostics/diag.sh diagnostics/rollback.sh diagnostics/build_v375.sh
cc -O2 -Wall -Wextra -I diagnostics diagnostics/tests/cmu_speed_normalization_test.c -o /tmp/cmu_speed_normalization_test && /tmp/cmu_speed_normalization_test
gcc -O2 -Wall -Wextra -I diagnostics -I diagnostics/tests/mock_dbus diagnostics/tests/test_diag_http_readonly.c -o /tmp/test_diag_http_readonly && /tmp/test_diag_http_readonly
sh diagnostics/tests/test_splim_startup_wrapper.sh
```

## Clock model (inherited from `v3.7.3-cmu-clock-sync`)

The iOS relay sends `SYNC <epoch_ms> <monotonic_ms>` over the existing UDP 8888 channel. The CMU listener anchors that trusted epoch to its monotonic clock and writes new evidence records with sequence, monotonic time, epoch milliseconds, source, UTC, and payload. When CMU realtime is invalid or differs by more than six hours, the root listener corrects `CLOCK_REALTIME` once and records the result in `clock-sync-status.txt`.

## Retention

The iOS LaunchDaemon keeps the newest seven dated folders under `/var/mobile/Documents/GMapHUD/auto-sessions`. It records CMU snapshot provenance in `meta/cmu-snapshots.ndjson`. It does not delete CMU source logs.
