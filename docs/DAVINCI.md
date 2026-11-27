Status (2026-11-27): the patched kernel **builds in CI** (macos-15 runner, run on the fork's `davinci-port` branch) and **boots on a real Mi 9T**
via `fastboot boot` of `shim-boot.img` (davinci ADT, stock davinci DTB). Verified on hardware: shim + MMU, framebuffer console on the Samsung
cmd-mode panel (text is visible without any MDP kick), kernel runs, UFS driver reads `userdata`, and the kernel then loops on
`hfs_ValidateHFSPlusVolumeHeader: unknown Volume Signature` because the HFS+ root was not flashed yet (expected). Not yet verified: iOS userland,
touch (Goodix Normandy patch 0083), buttons, the 0084 MDP code (probably unnecessary), partition backups, dual boot.

Sources: (1) read-only `adb` on a real Mi 9T running DerpFest 17 (no root); (2) `boot.img`/`dtbo.img` from the DerpFest 17
20261011 zip; (3) MiCode `davinci-p-oss` and `sweet-r-oss` kernel sources.

## Measured on the phone (adb, no root)
| Item | Value |
|---|---|
| Slots | **A-only** (`ro.boot.slot_suffix` empty) |
| RAM | `MemTotal` 5 618 756 kB -> the 6 GB model |
| UFS host | `1d84000.ufshc` (same base as sweet) |
| Panel | cmdline `msm_drm.dsi_display0=dsi_ss_fhd_ea_f10_cmd_display` -> **Samsung F10 command-mode AMOLED**, 1080x2340 |
| Early UART | `earlycon=msm_geni_serial,0x880000` |
| Splash framebuffer | `cont_splash_region@9c000000`, followed by `dfps_data_region@9d700000` -> region ~0x1700000, same as sweet |
| Partitions | `userdata` -> sda32 (LUN0), `boot` -> sde48 (LUN4), `recovery` -> sda29 |
| /data | f2fs on dm-45 with `inlinecrypt`, ~52 GB (~34 GB free) |
| Boot header | boot.img v2, page 4096, one FDT (346 902 bytes): `qcom,sdmmagpie`, msm-id 0x16d, PM6150. The davinci board-id (39) comes from `dtbo.img` (`dtb_idx=0`, `dtbo_idx=1`) |

Not readable without root: `/sys/firmware/fdt`, `/proc/iomem`, `/proc/partitions`, device-tree property values.
`shim/build.sh` needs a DTB inside the boot image (`--dtb ../dtb/boot_unpacked/dtb`); use the one split out of the stock `boot.img`.

## Shared with sweet (expected to work unchanged)
GICD `0x17a00000`, GICR `0x17a60000`, UFS `0x1d84000`, SPMI core `0xc440000`, RPMh apps_rsc `0x18220000`, GENI SE7 I2C `0xa84000`,
USB DWC3 `0xa600000`, 19.2 MHz timer, PSCI, 6xA55 + 2xA76, PM6150/PM6150L SIDs, power key (PON KPDPWR), volume-down (PON RESIN),
volume-up (PM6150L GPIO2). RAM: keep `--highmem` (upper bank from 0x100000000).

## Differences (work list)
| # | Item | sweet | davinci | Change | Risk |
|---|---|---|---|---|---|
| 1 | ADT profile | `xiaomi,sweet` | `xiaomi,davinci`, 1080x2340 | `tools/mkadt.py --device davinci` (done) | low |
| 2 | Touch mapping | 1080x2400 in 1125x2436 | 1080x2340 | patch 0082 | low |
| 3 | **Panel mode** | DSC video, no kick | Samsung **command mode**, TE tlmm10 | patch 0084 (`sweetmdp=`) | **high** |
| 4 | Touch IC | Goodix GT9896 "Yellowstone" | Goodix GTX8 "Normandy" (`gt9889`) | patch 0083 (`sweettouchic=2`) | medium |
| 5 | Touch rail | PM6150L L11 + tlmm90 | PM6150L **L6** (DTB range 1.648..3.1 V, default 1.8 V; 3.3 V is out of range and RPMh never completes it) + avdd tlmm5 | patches 0082, 0086 (`sweettouchrail=6 sweettouchvdd=5 sweettouchmv=1800`) | medium |
| 6 | Root partition | `userdata` | `userdata` (sda32), or a new one | boot-arg `ufsroot=` | low |

### Touch: sweet's driver does NOT work unchanged
| | sweet (GT9896) | davinci (Normandy) |
|---|---|---|
| Head | 8 bytes at 0x4180 | 2 bytes (status, count in `[1]&0xf`), first read 12 bytes |
| Record | 8 bytes, id = high nibble, X/Y big-endian at +2/+4 | buf[2+8i], id = byte 0, X/Y **little-endian** at +1/+3 |
| Checksum | BE16 | u8 sum must be 0 |
| Event register | 0x4180 | inferred 0x4100 (medium-low confidence; real map is in a cfg-bin blob not in the source) |
| PID | ASCII "9896" | not known; the PID gate must not apply |
| Extra | - | "doze" handshake: write 0xAA to 0x30F0, poll 0x3100 == 0xBB, then 0xCC afterwards (non-event accesses) |

### Panel: framebuffer writes will not appear without an MDP kick
A command-mode panel scans its own GRAM, so the ABL splash stays but our framebuffer is not scanned. SDE v5.2.0, MDP base 0x0AE00000
(from source, partly inferred): CTL_0 0x0AE02000 (TOP +0x14 bit17 = cmd, FLUSH +0x18, START +0x1C, INTF_ACTIVE +0xF4); INTF_1 (DSI0)
0x0AE6B800, TEAR_CHECK_EN 0x0AE6BA84, AUTOREFRESH_CONFIG 0x0AE6BAB4 (`BIT(31)|frames`); DSI0 0x0AE94000.

## Draft kernel patches (xnu/patches)
- `0082` touch rail / board GPIO via boot-args; touch mapping from the framebuffer size.
- `0083` Goodix Normandy parser (`sweettouchic=2`, optional `sweettouchevt=0x4100`), raw event dump in the log.
- `0084` `sweet_mdp.c`: `sweetmdp=1` logs ABL's MDP state, `=2` enables INTF auto-refresh, `=3` writes CTL_START per presented frame.
All three are inert for sweet (defaults unchanged). Suggested first davinci boot-args, appended to the sweet ones:
`sweettouchrail=6 sweettouchvdd=5 sweettouchic=2 sweetmdp=1`; read the `SWEET MDP:` and `SWEET TOUCH:` log lines, then try `sweetmdp=2` or `3`.

## Dual boot (keeps Android)
The kernel picks the root partition by name (`ufsroot=`, default `userdata`) and the persistent 4 MiB log ring sits in the last 4 MiB of that same
partition, so a separate partition keeps the log away from Android. `userdata` is f2fs on a `dm-45` mapping with inline encryption, so UniXNU's
`scripts/dual_sys/partition.py` (which refuses stacked mappings and needs `userdata` to be the last occupied partition) may not apply; check first.
Android keeps booting normally; iOS is started with `fastboot boot shim-boot.img`.

## Order of work
1. Backup `persist`, `modemst1/2`, `fsg`, `fsc`, `boot`, `dtbo`, `vbmeta` (needs a recovery; adb alone cannot read them).
2. Build the kernel in CI, make the boot image with the stock davinci DTB, `fastboot boot` it with the extra boot-args, read the log.
3. Fix touch, then the panel kick. Only then consider repartitioning for dual boot.

## Not verified
Real framebuffer base inside the splash region, SSPP source address, the Normandy register map, whether the first boot overwrites `userdata`
(it does, as in sweet: Android data is lost), and whether the DTBO overlay (board-id 39) is needed by ABL for the shim image.

## Building the diagnostic shim image on macOS (verified)
`shim/build.sh` expects GNU cross tools. On macOS: `brew install lld gawk` (Homebrew llvm is pulled in), AOSP `mkbootimg`
(`git clone https://android.googlesource.com/platform/system/tools/mkbootimg`), and wrappers on `PATH` named `aarch64-linux-gnu-gcc`
(clang `--target=aarch64-linux-gnu -fno-jump-tables --ld-path=ld.lld`, dropping `-Wl,--no-warn-rwx-segments`), `aarch64-linux-gnu-objcopy/readelf/nm`
(llvm equivalents), `truncate`, `mkbootimg`, and `awk` = gawk. `-fno-jump-tables` matters: without it clang turns a `switch` into a pointer table
and the "no absolute relocations" check in `build.sh` fails. Put the stock davinci DTB at `dtb/boot_unpacked/dtb` (git-ignored).
With no payload argument the image has an empty ramdisk and only runs the shim diagnostics (UFS GPT listing, framebuffer console); the boot header
addresses match the stock davinci `boot.img` (kernel 0x8000, ramdisk 0x1000000, tags 0x100, dtb 0x1f00000).

## Findings from 2026-11-27 (hardware + CI)
- **CI**: `xnu.yml` needed `runs-on: macos-15` (macos-14 arm64 config is not supported on new accounts). `sweet_mdp.c` needs
  `extern vm_offset_t ml_io_map(vm_offset_t, vm_size_t);` (fixed in 0084). The workflow's pre-patch steps print "patch does not apply" warnings for some
  blacktop patches; they are skipped and harmless.
- **Bootloader**: after one `fastboot boot` the next one may fail with `Failed to load/authenticate boot image: Load Error` (even for the stock
  `boot.img`); `fastboot reboot bootloader` clears it.
- **Recovery**: the DerpFest 17 `recovery.img` has no `sgdisk` and is a user build (`ro.secure=1`). OrangeFox R11.0_1 (2021, Android 11) has `sgdisk`
  and `ro.secure=0`; `fastboot boot` accepted it but adb never appeared on this Android 17 device, so it is **not usable as is**. A newer davinci
  recovery is needed for partition backups and for resizing `userdata`.
- **Root image on macOS**: `tools/mkiosroot.sh` needs a Linux kernel with the `hfsplus` module. Docker Desktop's VM kernel lacks it. A Lima Ubuntu 24.04 VM
  (`vmType: vz`) with `linux-modules-extra-$(uname -r)`, `hfsprogs`, `rsync`, `android-sdk-libsparse-utils` and a user-built `apfs-fuse`
  (`cmake -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_CXX_FLAGS="-include cstdint"`) works. IPSW: iPhone10,3 iOS 16.7.16 20H392; images
  `087-86698-044.dmg` (OS), `087-86593-047.dmg` (SystemOS), `087-86715-047.dmg` (AppOS) for both d22ap variants. Download with several connections
  (`aria2c -x16`); the Apple CDN is slow on a single connection.
- **Dual boot decision (for now)**: install straight into `userdata` (Android user data is lost), repartition later once iOS boots.

## Touch bring-up, 2026-11-27 evening (observations vs guesses)
State: iOS reaches the lock screen on the Mi 9T; buttons work; touch works for taps and the unlock swipe, not for dragging sliders.

**Observed**
- Live kernel log over USB works on macOS: boot a `sweetusb=2` image, `sudo ifconfig <enX> inet 192.168.7.1 netmask 255.255.255.0 up`
  (the interface with MAC 02:00:5e:77:ee:01; macOS drops the IP when the interface re-enumerates), then listen on UDP 5140. The stream is only
  the last ~64 KiB, so early boot lines (the one-shot `SWEET TOUCH:` probes) are usually gone; patch 0085 adds a `SWEET TOUCH: hb` line every ~5 s.
- 0082 voted ldoc6 at 3300 mV: `SWEET RPMH: ... cmd-status=0x101/0/0`, timeout, `L6C RPMh enable failed 60; probes skipped`. The stock DTB limits
  ldoc6 to 1.648..3.1 V (ldoc11, sweet's rail, is 2.95..3.4 V). Touch IC is `goodix@5d` (`goodix,gt9889`) under `qupv3_se7_i2c`, `vtouch-supply = pm6150l_l6`,
  reset tlmm8, irq tlmm9, avdd-gpio tlmm5 (all in the overlay `dtbo.img` of the DerpFest zip, not in boot.img's DTB).
- L6 at 1800 mV: RPMh completes, but every I2C read is NACKed (`err=6`, irq 0x...409). L6 at 3000 mV: the IC answers, `errs=0`, taps reach iOS.
- Kernel 0086 (CI run 46021270272) still defaults to **1800 mV, which is wrong**. The tested images patch the 0085 kernel binary (`mov w12,#3300`
  -> `#3000` in `touch_thread`, plus the ldoc6 range check `sub/cmn` to 1648..3100) and live only in `shim/out/` (git-ignored).
- Every swipe produces only `down` + `up` (far apart); idle reads return garbage (`93 93 93 93 93`), ~2800 `report err=5` lines per few minutes.
- `sweettouchirq=1` makes it worse: reads drop to ~10/s when no finger is down (the IRQ level is never low when sampled), the UI lags.

- `cpus=8` (6xA55 + 2xA76, kernel 0078): boots to the lock screen, touch works, no panic. Not confirmed that the A76s actually run (early boot
  lines are outside the 64 KiB live-log tail), and whether the UI is smoother was not measured. The UI lags either way: no GPU, CoreAnimation renders on the CPU.

**Guesses (unverified)**
- Bytes 5..11 of the raw event buffer change per boot and look like stale data, so the 0083 frame layout (2-byte head, u8 checksum) and the
  event register 0x4100 may be wrong or only partly right.
- Dragging fails because move frames are rejected and the driver releases the touch after 10 consecutive errors.

**Next**
1. Patch 0087: default ldoc6 = 3000 mV; log the reason and 20 raw bytes of each rejected frame (first ~300) to see the real layout during a drag.
2. Do not use `sweettouchirq=1` on this panel.
