# Port to Xiaomi Mi 9T / Redmi K20 (`davinci`, SM7150 "sdmmagpie")

Status: **preparation only, nothing has been booted on a davinci.** The kernel patches are drafts that were only syntax-checked
against stub headers and applied in order to xnu-8796.101.5; they were never built by CI.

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
| 5 | Touch rail | PM6150L L11 + tlmm90 | PM6150L **L6** 3.3 V + avdd tlmm5 | patch 0082 (`sweettouchrail=6 sweettouchvdd=5`) | medium |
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
