#!/bin/sh
# make-pocfix.sh - build QCOMRAMP-pocfix.EFI from upstream's boot/EFI/BOOT/QCOMRAMP.EFI.
# One byte changes, at file offset 0x2411 (0x7B -> 0x7E): "dc cvau, x0" becomes "dc civac, x0" in
# grub_arch_clean_dcache_range. See upstream-issue-linuxdirect-poc.md for why.
# Usage: make-pocfix.sh [path/to/QCOMRAMP.EFI] [output]
set -eu
IN=${1:-$(dirname "$0")/../tb321fu-linux/boot/EFI/BOOT/QCOMRAMP.EFI}
OUT=${2:-QCOMRAMP-pocfix.EFI}
OLD_MD5=74debc1f18ff6c4529412e822a307cd6
NEW_MD5=14990e8bbe07de4adc516d85cb8d8dab
md5() { md5sum < "$1" | cut -d' ' -f1; }

[ "$(md5 "$IN")" = "$OLD_MD5" ] || { echo "$IN is not upstream QCOMRAMP.EFI at commit 7aaf3f5 (md5 $OLD_MD5)"; exit 1; }
cp "$IN" "$OUT.tmp"
[ "$(od -An -tx1 -j $((0x2411)) -N1 "$OUT.tmp" | tr -d ' ')" = 7b ] || { rm -f "$OUT.tmp"; echo "byte at 0x2411 is not 0x7b"; exit 1; }
printf '\176' | dd of="$OUT.tmp" bs=1 seek=$((0x2411)) count=1 conv=notrunc status=none
[ "$(md5 "$OUT.tmp")" = "$NEW_MD5" ] || { rm -f "$OUT.tmp"; echo "result has the wrong md5"; exit 1; }
mv "$OUT.tmp" "$OUT"
echo "$OUT  md5 $NEW_MD5"
