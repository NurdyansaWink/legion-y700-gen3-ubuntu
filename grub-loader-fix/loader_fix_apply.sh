#!/bin/bash
# loader_fix_apply.sh - run as root on the tablet, only after the user's go-ahead.
# Replaces BOOTAA64.EFI and QCOMRAMP.EFI on the ESP with a copy that differs in one instruction:
# grub_arch_clean_dcache_range "dc cvau" (clean to PoU) -> "dc civac" (clean+invalidate to PoC).
# Backs up both files and a full image of the ESP partition (Y700BOOT) first, and writes revert.sh.
set -euo pipefail
NEW=${1:?usage: loader_fix_apply.sh /path/to/QCOMRAMP-pocfix.EFI (from make-pocfix.sh)}
NEW_MD5=14990e8bbe07de4adc516d85cb8d8dab
OLD_MD5=74debc1f18ff6c4529412e822a307cd6
ESP=/boot/efi/EFI/BOOT
B=/root/tb321fu-backup-loader-$(date +%Y%m%d-%H%M%S)
md5() { md5sum < "$1" | cut -d' ' -f1; }

[ "$(md5 "$NEW")" = "$NEW_MD5" ] || { echo "patched file has the wrong md5"; exit 1; }
for f in BOOTAA64.EFI QCOMRAMP.EFI; do
  [ "$(md5 "$ESP/$f")" = "$OLD_MD5" ] || { echo "$f is not the expected original, nothing changed"; exit 1; }
done

mkdir -p "$B"
cp -a "$ESP/BOOTAA64.EFI" "$ESP/QCOMRAMP.EFI" "$B/"
sync
dd if=/dev/sda17 bs=4M status=none | zstd -q -T0 -3 -o "$B/sda17-Y700BOOT.img.zst"
cp -a "$0" "$B/"
echo "backup: $B"; ls -la "$B"

for f in QCOMRAMP.EFI BOOTAA64.EFI; do
  cp "$NEW" "$ESP/$f.new"; sync
  [ "$(md5 "$ESP/$f.new")" = "$NEW_MD5" ] || { echo "copy of $f.new is corrupt, stopping"; exit 1; }
  mv "$ESP/$f.new" "$ESP/$f"; sync
done

cat > "$B/revert.sh" <<R
#!/bin/bash
# Put the original loader files back on the ESP.
set -euo pipefail
for f in QCOMRAMP.EFI BOOTAA64.EFI; do
  cp "$B/\$f" "$ESP/\$f.new"; sync
  [ "\$(md5sum < "$ESP/\$f.new" | cut -d' ' -f1)" = "$OLD_MD5" ]
  mv "$ESP/\$f.new" "$ESP/\$f"; sync
done
md5sum "$ESP/BOOTAA64.EFI" "$ESP/QCOMRAMP.EFI"
R
chmod 700 "$B/revert.sh"
echo "### result"; md5sum "$ESP/BOOTAA64.EFI" "$ESP/QCOMRAMP.EFI"; ls -la "$ESP"
