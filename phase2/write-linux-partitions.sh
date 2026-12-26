#!/usr/bin/env bash
# write-linux-partitions.sh - write y700boot.img to Y700BOOT and rootfs.img to tb321fu-root on the
# TB321FU, verifying every step by SHA-256 (pushed copy, then a read-back of the partition).
set -euo pipefail
S=${ADB_SERIAL:?set ADB_SERIAL to the tablet serial from adb devices}
L=${L:-$HOME/legion-y700-linux}
BOOT_IMG=$L/tb321fu-linux/boot/y700boot.img
ROOT_IMG=$L/work/rootfs.img
T=/data/local/tmp
su_() { adb -s "$S" shell "su -c '$1'" | tr -d '\r'; }
log() { printf '[%s] %s\n' "$(date +%T)" "$*"; }

[ "$(su_ 'id -u')" = 0 ] || { log "no root"; exit 1; }
[ "$(su_ 'readlink -f /dev/block/by-name/Y700BOOT')" = /dev/block/sda17 ] || { log "Y700BOOT is not sda17"; exit 1; }
[ "$(su_ 'readlink -f /dev/block/by-name/tb321fu-root')" = /dev/block/sda18 ] || { log "tb321fu-root is not sda18"; exit 1; }
su_ 'grep -E "sda1[78] " /proc/mounts' | grep -q . && { log "a target partition is mounted"; exit 1; }

boot_sz=$(stat -c %s "$BOOT_IMG"); root_sz=$(stat -c %s "$ROOT_IMG")
p17=$(su_ 'cat /sys/class/block/sda17/size'); p18=$(su_ 'cat /sys/class/block/sda18/size')   # 512-byte units
[ "$boot_sz" -eq $((p17 * 512)) ] || { log "y700boot.img ($boot_sz) != Y700BOOT ($((p17 * 512)))"; exit 1; }
[ "$root_sz" -le $((p18 * 512)) ] || { log "rootfs.img does not fit"; exit 1; }
[ $((root_sz % 4096)) -eq 0 ] || { log "rootfs.img size not a multiple of 4096"; exit 1; }
boot_sha=$(sha256sum "$BOOT_IMG" | cut -c1-64); root_sha=$(cut -c1-64 "$ROOT_IMG.sha256")
[ "$(sha256sum "$ROOT_IMG" | cut -c1-64)" = "$root_sha" ] || { log "local rootfs.img hash mismatch"; exit 1; }
log "preflight OK: boot $boot_sz B, root $root_sz B of $((p18 * 512)) B"

for f in "$BOOT_IMG" "$ROOT_IMG"; do
  log "push $(basename "$f")"; adb -s "$S" push "$f" "$T/" | tail -1
done
[ "$(su_ "sha256sum $T/y700boot.img" | cut -c1-64)" = "$boot_sha" ] || { log "pushed y700boot.img hash mismatch"; exit 1; }
[ "$(su_ "sha256sum $T/rootfs.img" | cut -c1-64)" = "$root_sha" ] || { log "pushed rootfs.img hash mismatch"; exit 1; }
log "pushed copies verified"

log "dd y700boot.img -> Y700BOOT"
su_ "dd if=$T/y700boot.img of=/dev/block/by-name/Y700BOOT bs=4M conv=fsync 2>&1 | tail -1"
[ "$(su_ 'sha256sum /dev/block/by-name/Y700BOOT' | cut -c1-64)" = "$boot_sha" ] || { log "Y700BOOT read-back mismatch"; exit 1; }
log "Y700BOOT read-back OK"

log "dd rootfs.img -> tb321fu-root"
su_ "dd if=$T/rootfs.img of=/dev/block/by-name/tb321fu-root bs=4M conv=fsync 2>&1 | tail -1"
blocks=$((root_sz / 4096))
[ "$(su_ "dd if=/dev/block/by-name/tb321fu-root bs=4096 count=$blocks 2>/dev/null | sha256sum" | cut -c1-64)" = "$root_sha" ] \
  || { log "tb321fu-root read-back mismatch"; exit 1; }
log "tb321fu-root read-back OK ($blocks blocks)"

su_ "rm $T/y700boot.img $T/rootfs.img"
log "DONE"
