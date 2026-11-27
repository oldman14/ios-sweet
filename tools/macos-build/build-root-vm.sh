#!/bin/bash
# Run inside the Lima VM (see docs/DAVINCI-RESUME.md). Paths are the macOS paths (Lima mounts keep them).
set -ex
M=${M:-$HOME/ios-build/ipsw2}
REPO=${REPO:-$HOME/Developer/personal/ios-sweet}
cd "$REPO"
rm -f /var/tmp/ios16-root.img
bash tools/mkiosroot.sh "$M/dmg/087-86698-044.dmg" "$M/dmg/087-86593-047.dmg" "$M/dmg/087-86715-047.dmg" /var/tmp/ios16-root.img 16G
sudo mkdir -p /mnt/iosroot && sudo mount -t hfsplus -o loop,force /var/tmp/ios16-root.img /mnt/iosroot
sudo python3 tools/sweet-root-tweaks.py /mnt/iosroot
sudo umount /mnt/iosroot
img2simg /var/tmp/ios16-root.img "$M/out/ios16-root.simg"
echo ROOT_DONE
