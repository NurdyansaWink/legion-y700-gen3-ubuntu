#!/system/bin/sh
# bk_device.sh - device-side helper for backup_tb321fu.sh (Lenovo Legion Y700 Gen 3, TB321FU).
# Read-only: every mode only reads from the tablet and writes a stream to stdout.
# Errors go to $LOG, because adb exec-out does not separate stderr or return exit codes.
TB=/data/data/com.termux/files/usr/bin
LOG=/data/local/tmp/bk_err.log
Z="$TB/zstd -T0 -3 -q -c"
TAR="$TB/tar --numeric-owner -C / -cf -"
NOCACHE="--exclude=*/cache --exclude=*/code_cache --exclude=*/app_webview/Default/Cache --exclude=*/app_webview/Default/Code?Cache"

existing() { for p in "$@"; do [ -e "/$p" ] && echo "$p"; done; }

mode=$1; shift
case "$mode" in
  listparts)
    for n in /dev/block/by-name/*; do
      case $(readlink -f "$n") in /dev/block/sd[a-z][0-9]*) echo "${n##*/}" ;; esac
    done ;;
  partsizes)
    t=0
    for n in /dev/block/by-name/*; do
      [ "${n##*/}" = userdata ] && continue
      # mksh arithmetic is 32-bit: use 512-byte sectors from sysfs, convert per partition to MiB
      d=$(readlink -f "$n")
      case $d in /dev/block/sd[a-z][0-9]*) t=$((t + $(cat "/sys/class/block/${d##*/}/size") / 2048)) ;; esac
    done; echo "$t" ;;
  part)
    case "$1" in userdata|"") echo "refuse part '$1'" >>$LOG; exit 3 ;; esac
    case $(readlink -f "/dev/block/by-name/$1") in
      /dev/block/sd[a-z][0-9]*) ;;
      *) echo "refuse part '$1': not a partition" >>$LOG; exit 3 ;;
    esac
    dd if="/dev/block/by-name/$1" bs=4M 2>>$LOG | $Z ;;
  partsha) sha256sum "/dev/block/by-name/$1" 2>>$LOG | cut -d' ' -f1 ;;
  lunhead) dd if="/dev/block/$1" bs=4096 count=6 2>>$LOG ;;
  luntail) n=$(( $(cat /sys/block/$1/size) / 8 ))
           dd if="/dev/block/$1" bs=4096 skip=$((n - 5)) count=5 2>>$LOG ;;
  rootlayer) $TAR data/adb 2>>$LOG | $Z ;;
  datalocal) $TAR --exclude=data/local/ubuntu --exclude='data/local/tmp/bk_*' data/local 2>>$LOG | $Z ;;
  appdata)
    pkg=$1
    paths=$(existing "data/data/$pkg" "data/user_de/0/$pkg" "data/media/0/Android/data/$pkg" "data/media/0/Android/obb/$pkg")
    [ -n "$paths" ] || { echo "appdata $pkg: no data dirs" >>$LOG; exit 0; }
    # shellcheck disable=SC2086
    $TAR $NOCACHE $paths 2>>$LOG | $Z ;;
  system)
    paths=$(existing data/system data/system_ce/0 data/system_de/0 data/misc_ce/0 data/misc_de/0 \
            data/misc/apexdata/com.android.wifi data/misc/bluedroid data/misc/apexdata/com.android.permission)
    # shellcheck disable=SC2086
    $TAR --exclude=data/system/dropbox --exclude=data/system/package_cache $paths 2>>$LOG | $Z ;;
  sdcard)  $TAR --exclude=data/media/0/Android/data --exclude=data/media/0/Android/obb data/media/0 2>>$LOG | $Z ;;
  cat)     cat "$1" 2>>$LOG ;;
  *) echo "unknown mode $mode" >>$LOG; exit 2 ;;
esac
