#!/system/bin/sh
# tb_native_build.sh - build the TB321FU Ubuntu 26.04 GNOME rootfs natively on the tablet (arm64,
# no qemu) inside the existing Ubuntu chroot /data/local/ubuntu, using upstream build-rootfs.sh.
# /data is mounted nodev, so the target is a loop-mounted ext4 image (ws.img, label tb321fu-root);
# that image becomes rootfs.img. Everything lives in /data/local/ubuntu/tbwork and is wiped by the
# factory reset anyway. Run as root:  USER_PASS=... setsid nohup sh tb_native_build.sh &
# Log: /data/local/ubuntu/tbwork/build.log; last line "=== DONE" or "=== FAILED".
U=/data/local/ubuntu
W=$U/tbwork
LOG=$W/build.log
USER_NAME=${USER_NAME:-nurdyansa}   # Linux user names must be lowercase
exec >>"$LOG" 2>&1

finish() {
  rc=$?
  umount "$W/mnt" 2>/dev/null
  echo tbbuild > /sys/power/wake_unlock 2>/dev/null
  if [ "$rc" = 0 ]; then echo "=== DONE $(date '+%F %T')"; else echo "=== FAILED rc=$rc $(date '+%F %T')"; fi
}
trap finish EXIT
die() { echo "ERROR: $*"; exit 1; }

echo "=== start $(date '+%F %T') user=$USER_NAME"
[ -n "$USER_PASS" ] || die "USER_PASS not set"
echo tbbuild > /sys/power/wake_lock

# chroot plumbing, same as /data/local/start-workstation.sh
grep -q "$U/proc " /proc/mounts || mount -t proc proc "$U/proc"
grep -q "$U/sys " /proc/mounts || mount -t sysfs sysfs "$U/sys"
grep -q "$U/dev " /proc/mounts || mount --bind /dev "$U/dev"
grep -q "$U/dev/pts " /proc/mounts || mount --bind /dev/pts "$U/dev/pts"

chroot "$U" /usr/bin/getent hosts ports.ubuntu.com >/dev/null || die "no DNS inside the chroot"
[ "$(chroot "$U" /usr/bin/uname -m)" = aarch64 ] || die "chroot is not aarch64"

# workspace: ext4 image on /data, loop-mounted (allows device nodes, unlike /data)
if [ ! -e "$W/ws.img" ]; then
  truncate -s 24G "$W/ws.img" || die "truncate"
  chroot "$U" /usr/sbin/mkfs.ext4 -q -F -b 4096 -L tb321fu-root /tbwork/ws.img || die "mkfs.ext4"
fi
mkdir -p "$W/mnt"
grep -q "$W/mnt " /proc/mounts || mount -t ext4 -o loop,noatime "$W/ws.img" "$W/mnt" || die "loop mount"

chroot "$U" /usr/bin/env -i \
  PATH=/tbwork/debootstrap/usr/sbin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  HOME=/root LANG=C.UTF-8 TERM=dumb \
  DEBOOTSTRAP_DIR=/tbwork/debootstrap/usr/share/debootstrap \
  USER_NAME="$USER_NAME" USER_PASS="$USER_PASS" TIMEZONE=Asia/Makassar HOSTNAME_NEW=legion-y700 \
  BOOT_MODE=dual DESKTOP=ubuntu \
  /bin/bash /tbwork/repo/rootfs/build-rootfs.sh /tbwork/mnt resolute || die "build-rootfs.sh"
unset USER_PASS
echo "=== rootfs built $(date '+%F %T')"

# macOS theme script into the user's home (run after the first GNOME login)
# toybox may lack awk and mksh arithmetic is 32-bit: do text and big numbers with the chroot's tools
ids=$(chroot "$U" /usr/bin/awk -F: -v u="$USER_NAME" '$1==u{print $3":"$4}' /tbwork/mnt/etc/passwd)
[ -n "$ids" ] || die "user $USER_NAME missing in the new rootfs"
cp "$W/macos-gnome.sh" "$W/mnt/home/$USER_NAME/macos-gnome.sh"
chown "$ids" "$W/mnt/home/$USER_NAME/macos-gnome.sh"
chmod 0755 "$W/mnt/home/$USER_NAME/macos-gnome.sh"

df -h "$W/mnt" | tail -1
sync
grep -q "$W/mnt/" /proc/mounts && die "something is still mounted under $W/mnt"
umount "$W/mnt" || die "umount"

# check, shrink to the minimum (it grows to the partition on first boot: x-systemd.growfs), trim the file
chroot "$U" /usr/sbin/e2fsck -fy /tbwork/ws.img; [ $? -le 1 ] || die "e2fsck"
chroot "$U" /usr/sbin/resize2fs -M /tbwork/ws.img || die "resize2fs"
chroot "$U" /usr/sbin/e2fsck -fn /tbwork/ws.img || die "e2fsck after shrink"
chroot "$U" /bin/bash -c 'set -e; bc=$(dumpe2fs -h /tbwork/ws.img 2>/dev/null | awk -F: "/^Block count/{gsub(/ /,\"\",\$2); print \$2}"); [ -n "$bc" ]; truncate -s $((bc * 4096)) /tbwork/ws.img' || die "trim image"
mv "$W/ws.img" "$W/rootfs.img"
sha256sum "$W/rootfs.img" > "$W/rootfs.img.sha256"
ls -l "$W/rootfs.img"; cat "$W/rootfs.img.sha256"
