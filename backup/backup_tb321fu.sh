#!/usr/bin/env bash
# backup_tb321fu.sh - full read-only backup of Lenovo Legion Y700 Gen 3 (TB321FU) before repartitioning.
# Usage: backup_tb321fu.sh SERIAL DEST_DIR
# Nothing on the tablet is modified except: a helper in /data/local/tmp and `am force-stop` of apps
# before their data is archived (consistent databases). The Ubuntu chroot (/data/local/ubuntu) and
# Mobile Legends (re-downloadable) are excluded on purpose.
set -uo pipefail

S=${1:?serial}
DEST=${2:?destination dir}
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKIP_APPS_RE='^(com\.mobile\.legends)$'
NO_STOP_RE='^(com\.legion\..*|com\.termux\.x11|com\.topjohnwu\.magisk|com\.huawei\.health)$'

mkdir -p "$DEST"/{00-info,01-partitions,01-partitions/gpt,02-root,03-apps/apk,03-apps/data,04-system,05-sdcard,scripts}
LOG="$DEST/backup.log"
FAIL=0
log()  { printf '[%s] %s\n' "$(date +%T)" "$*" | tee -a "$LOG"; }
bad()  { log "FAIL: $*"; FAIL=$((FAIL + 1)); }
sh_()  { adb -s "$S" shell "su -c \"$1\"" 2>>"$LOG"; }
xo()   { adb -s "$S" exec-out "su -c 'sh /data/local/tmp/bk_device.sh $*' 2>/dev/null"; }
ztest(){ zstd -t -q "$1" 2>>"$LOG" || bad "zstd test $1"; }

cp "$HERE"/bk_device.sh "$HERE"/backup_tb321fu.sh "$DEST/scripts/"
adb -s "$S" push "$HERE/bk_device.sh" /data/local/tmp/bk_device.sh >/dev/null || { echo "push failed"; exit 1; }
sh_ ": > /data/local/tmp/bk_err.log"
[ "$(sh_ id | grep -c 'uid=0')" = 1 ] || { echo "no root"; exit 1; }
log "start backup of $S -> $DEST"

# ---------- 00 info ----------
log "00 info"
I="$DEST/00-info"
sh_ "getprop" > "$I/getprop.txt"
sh_ "cat /proc/bootconfig" > "$I/bootconfig.txt"
sh_ "pm list packages -f -i -U --show-versioncode" > "$I/packages_all.txt"
sh_ "pm list packages -3" | sed 's/^package://' | tr -d '\r' | sort > "$I/packages_3rdparty.txt"
for ns in system secure global; do sh_ "settings list $ns" > "$I/settings_$ns.txt"; done
cat "$I"/settings_system.txt  | sed 's/^/system /'  >  "$I/_all_settings.tmp"
cat "$I"/settings_secure.txt  | sed 's/^/secure /'  >> "$I/_all_settings.tmp"
cat "$I"/settings_global.txt  | sed 's/^/global /'  >> "$I/_all_settings.tmp"
grep -i -E ' (legion|macos|pc_mode|pcmode|zui_pc|zui_taskbar|zui_navi|ov_|cur_desktop|launcher_navigation_mode|navigation_mode|display_density_forced|enabled_accessibility_services|enabled_notification_listeners|accessibility_enabled|pen_floating|font_scale|desktop_ime_default|freeform|zui_magic_window|zui_landscape)' \
  "$I/_all_settings.tmp" | grep -v -E ' zui_app_volume=' > "$I/pcmode_settings_selective.txt"
rm -f "$I/_all_settings.tmp"
sh_ "cmd overlay list" > "$I/overlays.txt"
sh_ "cat /data/adb/modules/*/module.prop" > "$I/magisk_modules.txt"
sh_ "ls -laZ /data/adb /data/adb/modules /data/local" > "$I/ls_Z_root_layer.txt"
sh_ "df -h; cat /proc/partitions; ls -l /dev/block/by-name" > "$I/storage.txt"
sh_ "dumpsys package com.legion.macos.menubar; dumpsys package com.legion.macos.hook" > "$I/dumpsys_macos_apps.txt"
log "00 info done ($(wc -l < "$I/pcmode_settings_selective.txt") PC Mode setting keys)"

# ---------- 01 partitions ----------
log "01 GPT of every LUN"
for lun in sda sdb sdc sdd sde sdf; do
  xo lunhead "$lun" > "$DEST/01-partitions/gpt/${lun}_head_lba0-5.bin"
  xo luntail "$lun" > "$DEST/01-partitions/gpt/${lun}_tail_last5.bin"
done
# Only real partitions (targets /dev/block/sdXN). by-name also holds whole-LUN links (sda..sdf),
# which would dump userdata too. userdata itself is excluded.
mapfile -t PARTS < <(sh_ "sh /data/local/tmp/bk_device.sh listparts" | tr -d '\r' | grep -v -E '^(userdata|)$' | sort -u)
TOTAL_MIB=$(sh_ "sh /data/local/tmp/bk_device.sh partsizes" | tr -d '\r')
log "01 partitions: ${#PARTS[@]} (userdata and whole-LUN links excluded), raw total ${TOTAL_MIB} MiB"
if ! [[ "$TOTAL_MIB" =~ ^[0-9]+$ ]] || [ "$TOTAL_MIB" -gt 25600 ]; then
  log "ABORT: partition total '${TOTAL_MIB}' MiB is not a number or exceeds 25 GiB; refusing to dump"; exit 3
fi
: > "$DEST/01-partitions/SHA256SUMS.device.txt"
for p in "${PARTS[@]}"; do
  out="$DEST/01-partitions/$p.img.zst"
  xo part "$p" > "$out"
  dev_sha=$(sh_ "sh /data/local/tmp/bk_device.sh partsha $p" | tr -d '\r\n')
  loc_sha=$(zstd -dc -q "$out" 2>>"$LOG" | sha256sum | cut -c1-64)
  echo "$dev_sha  $p.img" >> "$DEST/01-partitions/SHA256SUMS.device.txt"
  if [ "${#dev_sha}" = 64 ] && [ "$dev_sha" = "$loc_sha" ]; then
    log "  ok $p ($(du -h "$out" | cut -f1))"
  else
    bad "partition $p sha mismatch dev=$dev_sha local=$loc_sha"
  fi
done

# ---------- 02 root layer (Magisk, modules, Vector/LSPosed, service.d, /data/local) ----------
log "02 root layer"
xo rootlayer > "$DEST/02-root/data_adb.tar.zst";            ztest "$DEST/02-root/data_adb.tar.zst"
xo datalocal > "$DEST/02-root/data_local_no_ubuntu.tar.zst"; ztest "$DEST/02-root/data_local_no_ubuntu.tar.zst"
log "  data_adb $(du -h "$DEST/02-root/data_adb.tar.zst" | cut -f1), data_local $(du -h "$DEST/02-root/data_local_no_ubuntu.tar.zst" | cut -f1)"

# ---------- 03 apps (APK + data) ----------
mapfile -t APPS < <(grep -v -E "$SKIP_APPS_RE" "$DEST/00-info/packages_3rdparty.txt")
EXTRA=(com.zui.launcher com.lenovo.penservice com.lenovo.tbengine)
log "03 apps: ${#APPS[@]} third-party + ${#EXTRA[@]} ZUI/Lenovo system apps (data only)"
for pkg in "${APPS[@]}"; do
  d="$DEST/03-apps/apk/$pkg"; mkdir -p "$d"
  while read -r path; do
    path=${path#package:}; path=${path%$'\r'}
    [ -n "$path" ] || continue
    xo cat "$path" > "$d/$(basename "$path")"
  done < <(sh_ "pm path $pkg")
  [[ $pkg =~ $NO_STOP_RE ]] || sh_ "am force-stop $pkg" >/dev/null
  xo appdata "$pkg" > "$DEST/03-apps/data/$pkg.tar.zst"
  if [ -s "$DEST/03-apps/data/$pkg.tar.zst" ]; then ztest "$DEST/03-apps/data/$pkg.tar.zst"; else rm -f "$DEST/03-apps/data/$pkg.tar.zst"; fi
  log "  $pkg apk=$(du -sh "$d" | cut -f1) data=$( [ -f "$DEST/03-apps/data/$pkg.tar.zst" ] && du -h "$DEST/03-apps/data/$pkg.tar.zst" | cut -f1 || echo none)"
done
for pkg in "${EXTRA[@]}"; do
  xo appdata "$pkg" > "$DEST/03-apps/data/$pkg.tar.zst"
  if [ -s "$DEST/03-apps/data/$pkg.tar.zst" ]; then ztest "$DEST/03-apps/data/$pkg.tar.zst"; log "  (sys) $pkg data=$(du -h "$DEST/03-apps/data/$pkg.tar.zst" | cut -f1)"; else rm -f "$DEST/03-apps/data/$pkg.tar.zst"; fi
done

# ---------- 04 system (settings XML, Wi-Fi, Bluetooth, permissions, overlays state) ----------
log "04 system"
xo system > "$DEST/04-system/system_state.tar.zst"; ztest "$DEST/04-system/system_state.tar.zst"

# ---------- 05 internal storage (without Android/data and Android/obb, which are per app in 03) ----------
log "05 sdcard"
xo sdcard > "$DEST/05-sdcard/sdcard_media0.tar.zst"; ztest "$DEST/05-sdcard/sdcard_media0.tar.zst"
log "  sdcard $(du -h "$DEST/05-sdcard/sdcard_media0.tar.zst" | cut -f1)"

# ---------- finish ----------
sh_ "cat /data/local/tmp/bk_err.log" > "$DEST/device_errors.log"
sh_ "rm -f /data/local/tmp/bk_device.sh /data/local/tmp/bk_err.log"
( cd "$DEST" && find . -type f ! -name SHA256SUMS.backup.txt ! -name backup.log -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS.backup.txt )
log "device-side warnings: $(grep -c . "$DEST/device_errors.log") lines (see device_errors.log)"
log "total size: $(du -sh "$DEST" | cut -f1); failures: $FAIL"
log "DONE"
exit "$FAIL"
