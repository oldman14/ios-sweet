# Resuming the davinci (Mi 9T) port on another machine

State when this was written (2026-11-27): kernel builds in CI and boots on the phone up to "cannot mount root" (no iOS root flashed yet).
Nothing has been flashed to the phone; it still runs Android. Big files are NOT in git, so rebuild them as below.

## 0. Get the code
```sh
git clone -b davinci-port https://github.com/oldman14/ios-sweet.git && cd ios-sweet
```
Read `docs/DAVINCI.md` first. You need the phone's stock DTB: take `boot.img` from the DerpFest 17 20261011 zip
(`python3 tools/unpack_bootv2.py boot.img dtb/boot_unpacked` -> `dtb/boot_unpacked/dtb`). `dtb/` is git-ignored.

## 1. Kernel (CI, nothing local)
```sh
gh workflow run xnu.yml -R YOU/ios-sweet --ref davinci-port      # runs on macos-15
gh run download RUN_ID -R YOU/ios-sweet -n xnu-kernel -D xnu/out
```
Last good run: oldman14/ios-sweet run 45970867468 (commit 2de7869).

## 2. Boot image
```sh
ipsw img4 im4p extract DeviceTree.d22ap.im4p -o research/ipsw-x/d22ap.adt     # tools/remotezip.py fetches the im4p from the IPSW URL
python3 tools/mkadt.py shim/out/davinci.adt --highmem --device davinci
python3 tools/mkpayload.py xnu/out/kernel.development.sweet shim/out/davinci.adt shim/out/payload.bin --cmdline '<README boot-args> sweettouchrail=6 sweettouchvdd=5 sweettouchic=2 sweetmdp=1'
(cd shim && ./build.sh ../shim/out/payload.bin)            # macOS needs the clang wrappers in docs/DAVINCI.md
```

## 3. iOS root image (needs a Linux kernel with `hfsplus`; Docker Desktop's VM does not have it)
IPSW: iPhone10,3 iOS 16.7.16 build 20H392, 6 171 035 648 bytes, SHA1 5606c298c1d908f8a48f617f0ceaf71f2a9f0193
(`https://updates.cdn-apple.com/2025FallFCS/fullrestores/122-77006/1158E502-D76D-4226-AA06-ED5E30CD1111/iPhone10,3,iPhone10,6_16.7.16_20H392_Restore.ipsw`; `aria2c -x16` is much faster).
```sh
mkdir -p ~/ios-build/ipsw2/{dmg,out}; cd ~/ios-build/ipsw2
unzip ios16.ipsw 087-86698-044.dmg 087-86593-047.dmg 087-86715-047.dmg -d dmg
brew install lima && limactl start --name ios --tty=false tools/macos-build/lima-ios.yaml   # from the repo
limactl shell ios -- sudo apt-get install -y linux-modules-extra-$(uname -r) git build-essential cmake pkg-config libfuse3-dev fuse3 zlib1g-dev libbz2-dev libattr1-dev clang hfsprogs rsync python3 android-sdk-libsparse-utils
# build apfs-fuse in the VM: cmake .. -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_CXX_FLAGS="-include cstdint"
limactl shell ios -- bash tools/macos-build/build-root-vm.sh      # ~1 h; writes ~/ios-build/ipsw2/out/ios16-root.simg
```

## 4. Flash and boot (ERASES Android user data)
```sh
fastboot -S 512M flash userdata ~/ios-build/ipsw2/out/ios16-root.simg
fastboot reboot bootloader     # Xiaomi fastboot often hangs after a big flash; Power + Vol-down also works
fastboot boot shim/out/shim-boot.img
```
If `fastboot boot` answers `Load Error`, run `fastboot reboot bootloader` and retry. Android is restored by flashing the DerpFest zip again.

## Open items
Partition backups (needs a recovery that works on Android 17), touch (0083) and panel (0084) verification, dual boot (separate partition + `ufsroot=`).
