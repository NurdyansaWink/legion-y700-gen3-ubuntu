#!/bin/bash
# install_grub_menu.sh - run as root on the tablet: back up the 5 GRUB cfg copies, install the menu without the
# serial console (Reboot / Power off / Ubuntu, 5 s, default Ubuntu), verify every copy.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
CFG=$HERE/../rootfs/boot/efi/grub.cfg
B=${BACKUP_DIR:-/root/tb321fu-backup}/grub-$(date +%Y%m%d-%H%M%S)
mkdir -p "$B"

ls /boot/efi > /dev/null || { echo "ESP not mounted"; exit 1; }
CFGS=$(find /boot/efi -maxdepth 4 -type f \( -iname linux.cfg -o -iname grub.cfg \))
echo "cfg copies: $(echo "$CFGS" | wc -l)  backup: $B"
n=0
for f in $CFGS; do
  n=$((n + 1))
  cp "$f" "$B/cfg$n$(echo "$f" | tr / _)"
done
for f in $CFGS; do
  cp "$CFG" "$f"
done
sync

echo "== verify"
want=$(sha256sum "$CFG" | cut -d' ' -f1)
for f in $CFGS; do
  got=$(sha256sum "$f" | cut -d' ' -f1)
  if [ "$got" = "$want" ]; then echo "ok   $f"; else echo "DIFF $f"; fi
done
grep -E "^set (timeout|default)" /boot/efi/EFI/BOOT/grub.cfg
grep -E "^menuentry" /boot/efi/EFI/BOOT/grub.cfg
grep -c ttyMSM0 /boot/efi/EFI/BOOT/grub.cfg
ls "$B"
