#!/usr/bin/env bash
# phase1-build-rootfs.sh - build the Ubuntu 26.04 GNOME root file system for the Lenovo Legion
# Y700 Gen 3 (TB321FU, Android + Linux dual-boot) and pack it as an ext4 image.
#
# Run it in your own terminal (it asks for the Linux user's password, then runs unattended):
#   sudo ~/legion-y700-linux/phase1-build-rootfs.sh
#
# Uses upstream vitalo233-eng/tb321fu-linux (rootfs/build-rootfs.sh, tools/make-rootfs-image.sh)
# and Ubuntu resolute's own debootstrap, extracted in work/debootstrap (nothing installed on the host).
# Nothing is written to the tablet. Takes about 1-2 hours (arm64 programs run through qemu).
# Output: work/rootfs/ (the tree), work/rootfs.img (ext4, label tb321fu-root), work/build.log.
# Optional environment: USER_NAME (default: your laptop user), TIMEZONE (default Asia/Makassar),
# HOSTNAME_NEW (default legion-y700), USER_PASS (pass with sudo --preserve-env=USER_PASS).
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo $0"; exit 1; }
OWNER=${SUDO_USER:?run this through sudo from your normal account}
OWNER_HOME=$(getent passwd "$OWNER" | cut -d: -f6)
BASE=$OWNER_HOME/legion-y700-linux
REPO=$BASE/tb321fu-linux
WORK=$BASE/work
ROOTFS=$WORK/rootfs
IMG=$WORK/rootfs.img
LOG=$WORK/build.log
REPO_COMMIT=7aaf3f58c773e41607b69e5283725cb2c2e9f60b

export DEBOOTSTRAP_DIR=$WORK/debootstrap/usr/share/debootstrap
export PATH=$WORK/debootstrap/usr/sbin:$PATH
export USER_NAME=${USER_NAME:-$OWNER}
export TIMEZONE=${TIMEZONE:-Asia/Makassar}
export HOSTNAME_NEW=${HOSTNAME_NEW:-legion-y700}
export BOOT_MODE=dual DESKTOP=ubuntu

die() { echo "ERROR: $*" >&2; exit 1; }

# ---- preflight ----
[ "$(git -C "$REPO" rev-parse HEAD 2>/dev/null)" = "$REPO_COMMIT" ] \
  || die "$REPO is not at the reviewed commit $REPO_COMMIT"
[ "$(debootstrap --version 2>/dev/null)" = "debootstrap 1.0.142ubuntu1" ] \
  || die "local debootstrap 1.0.142ubuntu1 not found in $WORK/debootstrap"
[ -e "$DEBOOTSTRAP_DIR/scripts/resolute" ] || die "debootstrap has no resolute script"
if [ "$(uname -m)" != aarch64 ]; then
  [ "$(head -n1 /proc/sys/fs/binfmt_misc/qemu-aarch64 2>/dev/null)" = enabled ] \
    || die "qemu arm64 emulation is not active. Install it first: sudo apt install qemu-user-static"
  grep -q '^flags:.*F' /proc/sys/fs/binfmt_misc/qemu-aarch64 \
    || die "qemu-aarch64 binfmt lacks the F (fix-binary) flag, chroot would fail"
fi
avail=$(df --output=avail -B1G "$WORK" | tail -1 | tr -d ' ')
[ "$avail" -ge 25 ] || die "only ${avail} GiB free on $(df --output=target "$WORK" | tail -1); need 25 GiB"
[ ! -e "$IMG" ] || die "$IMG already exists; move it away first"

echo "Linux user on the tablet: $USER_NAME   timezone: $TIMEZONE   hostname: $HOSTNAME_NEW"
# USER_PASS may come from the environment (sudo --preserve-env=USER_PASS); otherwise ask.
if [ -z "${USER_PASS:-}" ]; then
  while :; do
    read -r -s -p "Password for Linux user $USER_NAME: " USER_PASS; echo
    read -r -s -p "Repeat password: " p2; echo
    [ -n "$USER_PASS" ] && [ "$USER_PASS" = "$p2" ] && break
    echo "Empty or different, try again."
  done
  unset p2
fi
export USER_PASS

mkdir -p "$ROOTFS"
exec > >(tee -a "$LOG") 2>&1
echo "=== $(date '+%F %T') phase1 start (repo $REPO_COMMIT, user $USER_NAME)"

# ---- 1. root file system (upstream builder) ----
"$REPO/rootfs/build-rootfs.sh" "$ROOTFS" resolute
unset USER_PASS
echo "=== $(date '+%F %T') rootfs built: $(du -sh "$ROOTFS" | cut -f1)"

# ---- 2. ship the macOS theme script in the user's home (run it after the first GNOME login) ----
uid=$(awk -F: -v u="$USER_NAME" '$1==u{print $3}' "$ROOTFS/etc/passwd")
gid=$(awk -F: -v u="$USER_NAME" '$1==u{print $4}' "$ROOTFS/etc/passwd")
if [ -n "$uid" ] && [ -f "$BASE/macos-gnome.sh" ]; then
  install -o "$uid" -g "$gid" -m 0755 "$BASE/macos-gnome.sh" "$ROOTFS/home/$USER_NAME/macos-gnome.sh"
  echo "=== macos-gnome.sh copied to /home/$USER_NAME/"
fi

# ---- 3. ext4 image (upstream tool: mkfs.ext4 -d keeps owners, modes and xattrs) ----
"$REPO/tools/make-rootfs-image.sh" "$ROOTFS" "$IMG"
e2fsck -fn "$IMG" >/dev/null || die "e2fsck reports errors in $IMG"
echo "=== e2fsck: clean"
sha256sum "$IMG" | tee "$IMG.sha256"
chown "$OWNER:" "$IMG" "$IMG.sha256" "$LOG"
echo "=== $(date '+%F %T') phase1 DONE"
