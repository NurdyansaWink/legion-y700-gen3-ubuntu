#!/bin/bash
# dtb_wl2868c.sh - run as root on the tablet.
# Makes /boot/efi/dtb/platform-wl2868c.dtb: a copy of platform.dtb in which the camera PMIC node
# regulator@35 uses reg 0x2f and compatible "willsemi,wl2868c" (this unit has a WL2868C at 0x2f, not an ET5907 at 0x35).
# Adds a GRUB entry "Ubuntu - uji kamera WL2868C" as the LAST entry of the 5 identical GRUB configs, so
# "set default=2" (Ubuntu) keeps pointing at the unchanged Ubuntu entry. platform.dtb itself is not touched.
set -euo pipefail
E=/boot/efi
CFGS="EFI/BOOT/linux.cfg EFI/BOOT/grub.cfg boot/grub/grub.cfg linux.cfg grub.cfg"
NODE=/soc@0/cci@ac16000/i2c-bus@0/regulator@35
cd $E
echo "### 0 preconditions"
findmnt -no OPTIONS $E | grep -q '^rw' || { echo "ESP not rw"; exit 1; }
[ "$(md5sum $CFGS | awk '{print $1}' | sort -u | wc -l)" = 1 ] || { echo "GRUB configs differ - stop"; exit 1; }
grep -q 'Ubuntu - uji kamera WL2868C' linux.cfg && { echo "entry already present - stop"; exit 1; }
[ -e dtb/platform-wl2868c.dtb ] && { echo "platform-wl2868c.dtb already exists - stop"; exit 1; }
echo ok
echo "### 1 device-tree-compiler"
command -v fdtput >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends device-tree-compiler </dev/null 2>&1 | grep -E "^(E:|W:)" | head -3 || true
dtc --version | head -1
echo "### 2 backup"
B=${BACKUP_DIR:-/root/tb321fu-backup}/grub-$(date +%Y%m%d-%H%M%S)-wl2868c
mkdir -p $B
for c in $CFGS; do mkdir -p "$B/$(dirname $c)"; cp -p $c "$B/$c"; done
cp -p dtb/platform.dtb $B/platform.dtb
md5sum $CFGS dtb/platform.dtb > $B/md5-before.txt
echo "$B: $(find $B -type f | wc -l) files"
echo "### 3 DTB copy + edit"
T=$(mktemp -d)
cp dtb/platform.dtb $T/new.dtb
echo "before: reg=$(fdtget -t x $T/new.dtb $NODE reg) compatible=$(fdtget $T/new.dtb $NODE compatible)"
fdtput -t x $T/new.dtb $NODE reg 0x2f
fdtput -t s $T/new.dtb $NODE compatible willsemi,wl2868c
echo "after:  reg=$(fdtget -t x $T/new.dtb $NODE reg) compatible=$(fdtget $T/new.dtb $NODE compatible)"
dtc -q -I dtb -O dts -o $T/old.dts dtb/platform.dtb
dtc -q -I dtb -O dts -o $T/new.dts $T/new.dtb
echo "dts diff (only reg + compatible expected):"
diff $T/old.dts $T/new.dts | grep -E '^[<>]' || true
N=$(diff $T/old.dts $T/new.dts | grep -cE '^[<>]' || true)
[ "$N" = 4 ] || { echo "unexpected diff ($N lines) - stop, nothing written to ESP"; exit 1; }
cp $T/new.dtb dtb/platform-wl2868c.dtb
cmp -s $T/new.dtb dtb/platform-wl2868c.dtb && echo "written dtb/platform-wl2868c.dtb ($(stat -c %s dtb/platform-wl2868c.dtb) bytes)"
echo "### 4 GRUB entry (appended last; default=2 stays Ubuntu)"
python3 -I - linux.cfg $T/new.cfg <<'PY'
import sys
s = open(sys.argv[1]).read()
start = s.index('menuentry "Ubuntu" {')
end = s.index("\n}\n", start) + 3
ub = s[start:end]
assert ub.count("devicetree /dtb/platform.dtb") == 1
test = ub.replace('menuentry "Ubuntu" {', 'menuentry "Ubuntu - uji kamera WL2868C" {', 1).replace("devicetree /dtb/platform.dtb", "devicetree /dtb/platform-wl2868c.dtb", 1)
note = ("# - Test entry \"Ubuntu - uji kamera WL2868C\" (last, 2026-12-24): same as Ubuntu but boots\n"
        "#   /dtb/platform-wl2868c.dtb (camera PMIC regulator@35: reg 0x2f, compatible willsemi,wl2868c).\n"
        "#   Not the default. Remove the entry and that file to undo.\n")
hdr = s.index("\nset timeout=")
s = s[:hdr].rstrip("\n") + "\n" + note + s[hdr:]
s = s.rstrip("\n") + "\n\n" + test
open(sys.argv[2], "w").write(s)
PY
command -v grub-script-check >/dev/null && grub-script-check $T/new.cfg && echo "grub-script-check: OK"
grep -nE '^set default|^menuentry' $T/new.cfg
for c in $CFGS; do cp $T/new.cfg $c; done
sync
echo "### 5 verify"
md5sum $CFGS dtb/platform.dtb dtb/platform-wl2868c.dtb
cmp -s dtb/platform.dtb $B/platform.dtb && echo "platform.dtb unchanged"
rm -- $T/new.dtb $T/old.dts $T/new.dts $T/new.cfg; rmdir $T
echo "### 6 package ownership of ESP files"
dpkg -S /boot/efi/linux.cfg /boot/efi/dtb/platform.dtb /boot/efi/Image 2>&1 | cut -c1-150
echo "backup: $B"
