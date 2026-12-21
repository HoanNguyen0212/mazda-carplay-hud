# Changelog

## v3.7.6-H2.3.2 — 2026-12-08 (Stable)

Bundle: `Mazda_CX5_HUD_v3.7.6_H2.3.2_PURE_PASSIVE_NCM` (verified stable on Mazda CX-5 CMU150 FW `74.00.324` paired with GMapHUD `0.2.36~hud2.1.6`).

Download: https://github.com/HoanNguyen0212/mazda-carplay-hud/releases/tag/v3.7.6-H2.3.2

### Changes
- **Pure-passive OEM NCM policy:** removed all `usb0` mutation (no `usb0:1` alias, no `ip addr add`, no link-local polling loop) and disabled `cmu_log_pusher` autostart (no `AF_PACKET`/`SOCK_RAW`) to keep composite `iap_ncm` (`f_iap` + `f_ncm`) undisturbed.
- **Cold-boot stale-PID lock fix:** moved startup wrapper lock from persistent flash to RAM (`/tmp/.splim_udpd_start.lock`) and added `pidof` + `/proc/$p/cmdline` verification before skipping launch.
- **Hostile umask hardening:** enforced `umask 022` in `t.sh`, `diag.sh`, `rollback.sh`, and the startup wrapper to avoid unreadable lock/log/stage files under CMU `umask 0400`.
- **Stage hook cleanup:** restored `/jci/scripts/stage_gap2.sh` to pure OEM (`0755`, no HUD hook) and installed the idempotent singleton hook (`cmu_hud_safe_singleton_hook_v376_h232`) solely in `/jci/scripts/stage_wifi.sh`.
- **Installer safety:** retained single-conf strict mode, preserved OEM touchscreen speed lock, captured pre-change CMU logs before edits, and never auto-reboots.
- **Diagnostics & tests:** added `diagnostics/cmu_log_pusher.c`, `diagnostics/rollback.sh`, `diagnostics/build_v375.sh`, `diagnostics/build-info.txt`, `diagnostics/SOURCE.txt`, and `diagnostics/tests/` (speed normalization, read-only `/diag` & `/diag/all` HTTP test with mock D-Bus header, startup wrapper & stage-hook behavioural tests, and release invariant checks). Moved `diagnostics/cmu_speed_normalization_test.c` to `diagnostics/tests/cmu_speed_normalization_test.c`.

### Preserved ARMv7 softfp binaries (Release ZIP only, not committed to git)
- `libpatch-blmjcicarplay.so` (42999 B) — MD5 `de8fc17622f23ada836fd8b868929e03` / SHA-256 `4f488c4b5f7ddd79a0c97651a7318b3d3aa798477c979345e6e9175a8d466877`
- `cmu_splim_listener` (794224 B) — MD5 `22583eec83ddf090f6a656721db8e845` / SHA-256 `29168dcc8259ad09deda24a692047d4b549759e108b6cb43cfa0db44f6f879d8`
- `cmu_log_pusher` (530576 B) — MD5 `49b10652660f15023a648cdf3f004f20` / SHA-256 `39d0aff5e1feaef81f7cb195cabbc2988a3f23ed9328b937e775db6d1d2ac7d0`

## v3.7.3-cmu-clock-sync — 2026-10-26
- Added CMU clock-synced evidence payload over UDP 8888 (`SYNC <epoch_ms> <monotonic_ms>`) and seven-day retention documentation.
