#!/usr/bin/env bash
# macos-gnome.sh: macOS-style GNOME for Ubuntu 26.04 LTS (GNOME Shell 50) on the Lenovo Legion
# Y700 Gen 3 (TB321FU) dual-boot Linux. Linux side of legion-y700-gen3-macos-pcmode.
#
# Run it as your normal user inside the GNOME session, not with sudo. It asks for sudo only for
# apt and, with --gdm, for the login screen. Log out and back in when it finishes: GNOME on
# Wayland loads newly installed extensions only at login.
#
# Every download is pinned: the WhiteSur repositories by commit, the extensions by their
# extensions.gnome.org version tag and SHA-256. The GNOME settings found before the first run are
# saved, and --revert restores them.
#
# Usage: ./macos-gnome.sh [options]
#   --color dark|light    colour of the theme, also for libadwaita apps (default: dark)
#   --accent NAME         default|blue|purple|pink|red|orange|yellow|green|grey (default: default)
#   --wallpaper NAME      whitesur|monterey|ventura|sonoma (default: sonoma)
#   --dock-autohide       hide the dock until the pointer reaches the bottom edge. Default: always
#                         shown, as on macOS; with touch only, a hidden dock is hard to bring back
#   --logo-path FILE      own SVG/PNG icon for the top-left Logo Menu (default: Ubuntu symbolic logo)
#   --gdm                 also theme the login screen (sudo; WhiteSur keeps a backup of GDM's theme)
#   --no-apt              do not install packages
#   --revert              disable the extensions this script enabled and restore the saved settings.
#                         Theme files stay installed; the summary says how to remove them.
#   -h, --help            show this help
set -euo pipefail

STATE="$HOME/.local/share/macos-gnome"
SRC="$HOME/.cache/macos-gnome/src"
EXTDIR="$HOME/.local/share/gnome-shell/extensions"
WALLDIR="$HOME/.local/share/backgrounds/macos-gnome"
KEYS_SET="$STATE/keys-set.txt"
BEFORE="$STATE/dconf-before.ini"

COLOR=dark ACCENT=default WALLPAPER=sonoma DOCK_AUTOHIDE=false LOGO_PATH=
DO_GDM=false DO_APT=true DO_REVERT=false

# repository commit
WS_REPOS=(
  "WhiteSur-gtk-theme d5782652d412137e26fb8ff55b55a5572e4c6995"
  "WhiteSur-icon-theme 73d8040da51a9ed74e47c7366e7e9ff437601a5c"
  "WhiteSur-cursors e190baf618ed95ee217d2fd45589bd309b37672b"
  "WhiteSur-wallpapers 5c1d7ca20b8de0a7efe443792c19e49277262e02"
)
SHELL_PIN=50
# uuid version_tag sha256, for GNOME Shell 50 (checked 2026-12-24)
EXTENSIONS=(
  "logomenu@aryan_k 75631 78e6507d9aa033a17e7e2997ac5a1190b327b97ba019a313f1a9285854753ed2"
  "just-perfection-desktop@just-perfection 79677 ed221318cc0b652d7aabad9dbdebe9f2c4e6e13003b37b601b8c6556fb8294c3"
  "blur-my-shell@aunetx 80151 7e4a3474bc8a4771abab1c13c2e1c6db6e73ece532ee00714042f39ec94bde4e"
  "search-light@icedman.github.com 67057 54a6f853613ad277ddbff187dcddc08d14aa05740ce6521f796763aaae68ea29"
  "compiz-alike-magic-lamp-effect@hermes83.github.com 76122 a3a445a0f0329b581fec6edd2c33f143eec9b267cbb9b028bb6d7bff990cc420"
  "top-bar-organizer@julian.gse.jsts.xyz 69365 2eac0103e5e9a3b7c39a8198947ac7739699438d01c7cc064914648e494d6e59"
  "quick-settings-tweaks@qwreey 64216 ebee3b797943f5bfdb9fa9dc8760fed5a103fa7fa99d1c8f024346639d3e9b95"
  "gnome-ui-tune@itstime.tech 79863 539863c5708d8a46afb91ec23a1502f576b7b533eee89087ee1971a86ab9b9bc"
)
# Only installed when Ubuntu Dock is missing (DESKTOP=minimal rootfs). Both use the same schema.
DASH_TO_DOCK="dash-to-dock@micxgx.gmail.com 79422 570c4f6ffffee71c13c6f97bc3beddf0f0edc3d0cef01dbc79473ffa3b2c92fb"
USER_THEME=user-theme@gnome-shell-extensions.gcampax.github.com
UBUNTU_DOCK=ubuntu-dock@ubuntu.com
DOCK_SCHEMA=org.gnome.shell.extensions.dash-to-dock

log()  { printf '[%s] %s\n' "$(date +%T)" "$*"; }
warn() { printf '[%s] WARNING: %s\n' "$(date +%T)" "$*" >&2; }
die()  { printf '[%s] ERROR: %s\n' "$(date +%T)" "$*" >&2; exit 1; }
usage() { sed -n '2,/^set -euo/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --color)         COLOR=${2:?--color needs a value}; shift 2 ;;
    --accent)        ACCENT=${2:?--accent needs a value}; shift 2 ;;
    --wallpaper)     WALLPAPER=${2:?--wallpaper needs a value}; shift 2 ;;
    --dock-autohide) DOCK_AUTOHIDE=true; shift ;;
    --logo-path)     LOGO_PATH=${2:?--logo-path needs a file}; shift 2 ;;
    --gdm)           DO_GDM=true; shift ;;
    --no-apt)        DO_APT=false; shift ;;
    --revert)        DO_REVERT=true; shift ;;
    -h|--help)       usage; exit 0 ;;
    *)               usage >&2; die "unknown option '$1'" ;;
  esac
done

case "$COLOR" in dark|light) ;; *) die "--color must be dark or light" ;; esac
case "$ACCENT" in default|blue|purple|pink|red|orange|yellow|green|grey) ;; *) die "invalid --accent '$ACCENT'" ;; esac
case "$WALLPAPER" in whitesur|monterey|ventura|sonoma) ;; *) die "invalid --wallpaper '$WALLPAPER'" ;; esac
if [ -n "$LOGO_PATH" ]; then
  [ -f "$LOGO_PATH" ] || die "--logo-path: '$LOGO_PATH' is not a file"
  LOGO_PATH=$(realpath "$LOGO_PATH")
fi

# ---------- preflight ----------
[ "$(id -u)" -ne 0 ] || die "run as your normal user, not with sudo"
for c in gsettings dconf gnome-shell gnome-extensions python3; do
  command -v "$c" >/dev/null || die "'$c' not found; is this Ubuntu GNOME?"
done
[[ "${XDG_CURRENT_DESKTOP:-}" == *GNOME* ]] || die "run this inside the GNOME session (XDG_CURRENT_DESKTOP='${XDG_CURRENT_DESKTOP:-}')"
SHELL_MAJOR=$(gnome-shell --version | grep -oE '[0-9]+' | head -n1)

mkdir -p "$STATE" "$SRC" "$EXTDIR"
LOG="$STATE/run-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG") 2>&1
log "macos-gnome.sh on GNOME Shell $(gnome-shell --version | grep -oE '[0-9.]+$'), log: $LOG"

# gs_list SCHEMA KEY add|del ITEM: edit a string-array setting without touching other items
gs_list() {
  local cur new
  cur=$(gsettings get "$1" "$2")
  new=$(python3 -I -c '
import ast, sys
cur, op, item = sys.argv[1].strip(), sys.argv[2], sys.argv[3]
if cur.startswith("@as"):
    cur = cur[3:].strip()
lst = ast.literal_eval(cur) if cur else []
if op == "add" and item not in lst:
    lst.append(item)
if op == "del":
    lst = [x for x in lst if x != item]
print("[" + ", ".join(repr(x) for x in lst) + "]")' "$cur" "$3" "$4")
  [ "$new" = "$cur" ] || gsettings set "$1" "$2" "$new"
}

# gset [--dir SCHEMADIR] SCHEMA KEY VALUE: set only keys this version has, record them for --revert
gset() {
  local dir=()
  if [ "$1" = --dir ]; then dir=(--schemadir "$2"); shift 2; fi
  if ! gsettings "${dir[@]}" range "$1" "$2" >/dev/null 2>&1; then
    warn "skip $1 $2: key not in this version"; return 0
  fi
  if gsettings "${dir[@]}" set "$1" "$2" "$3"; then
    grep -qxF "${dir[1]:-} $1 $2" "$KEYS_SET" 2>/dev/null || echo "${dir[1]:-} $1 $2" >> "$KEYS_SET"
  else
    warn "could not set $1 $2 to $3"
  fi
}

enable_ext() {
  gnome-extensions enable "$1" 2>/dev/null || true   # works only for extensions the shell has loaded
  gs_list org.gnome.shell enabled-extensions add "$1"
  gs_list org.gnome.shell disabled-extensions del "$1"
}
disable_ext() {
  gnome-extensions disable "$1" 2>/dev/null || true
  gs_list org.gnome.shell enabled-extensions del "$1"
}

# ---------- revert ----------
if [ "$DO_REVERT" = true ]; then
  [ -f "$BEFORE" ] || die "nothing to revert: $BEFORE not found"
  for e in "${EXTENSIONS[@]}" "$DASH_TO_DOCK"; do disable_ext "${e%% *}"; done
  disable_ext "$USER_THEME"
  if [ -f "$KEYS_SET" ]; then
    while read -r d s k; do
      if [ -z "$k" ]; then k=$s; s=$d; d=; fi   # line without a schema dir
      if [ -n "$d" ]; then gsettings --schemadir "$d" reset "$s" "$k" 2>/dev/null || true
      else gsettings reset "$s" "$k" 2>/dev/null || true; fi
    done < "$KEYS_SET"
  fi
  dconf load /org/gnome/ < "$BEFORE"
  log "settings restored from $BEFORE. Log out and back in."
  log "To remove the files too: cd $SRC/WhiteSur-gtk-theme && ./install.sh -r; cd ../WhiteSur-icon-theme && ./install.sh -r;"
  log "  rm -r ~/.local/share/icons/WhiteSur-cursors $WALLDIR; and, if --gdm was used: sudo ./tweaks.sh -g -r"
  exit 0
fi

# ---------- save the current settings (first run only) ----------
if [ ! -f "$BEFORE" ]; then
  dconf dump /org/gnome/ > "$BEFORE"
  log "saved current GNOME settings to $BEFORE"
fi
dconf dump /org/gnome/ > "$STATE/dconf-$(date +%Y%m%d-%H%M%S).ini"

# ---------- packages ----------
if [ "$DO_APT" = true ]; then
  PKGS=(git curl unzip sassc libglib2.0-bin libglib2.0-dev-bin libxml2-utils dconf-cli python3
        gnome-shell-extensions gnome-shell-extension-manager gnome-tweaks fonts-inter gnome-sushi)
  [ "$DO_GDM" = false ] || PKGS+=(imagemagick)
  log "installing packages: ${PKGS[*]}"
  sudo apt-get update -q
  sudo apt-get install -y -q --no-install-recommends "${PKGS[@]}"
fi
for c in git curl sassc glib-compile-schemas sha256sum; do
  command -v "$c" >/dev/null || die "'$c' missing (run without --no-apt)"
done

# ---------- WhiteSur sources at pinned commits ----------
for r in "${WS_REPOS[@]}"; do
  name=${r% *} sha=${r#* }
  dir="$SRC/$name"
  [ -d "$dir/.git" ] || git clone -q --filter=blob:none "https://github.com/vinceliuice/$name.git" "$dir"
  git -C "$dir" fetch -q origin "$sha" 2>/dev/null || git -C "$dir" fetch -q origin
  git -C "$dir" -c advice.detachedHead=false checkout -q --force "$sha"
  [ "$(git -C "$dir" rev-parse HEAD)" = "$sha" ] || die "$name is not at the pinned commit $sha"
  log "$name at ${sha:0:12}"
done

# ---------- themes, icons, cursors, wallpaper ----------
CAP=${COLOR^}                                        # Dark | Light
GTK_NAME="WhiteSur-$CAP"; [ "$ACCENT" = default ] || GTK_NAME+="-$ACCENT"
ICON_NAME="WhiteSur-$COLOR"

log "GTK + GNOME Shell + libadwaita theme $GTK_NAME"
( cd "$SRC/WhiteSur-gtk-theme" && ./install.sh -c "$COLOR" -o normal -t "$ACCENT" -l --round )
[ -d "$HOME/.themes/$GTK_NAME" ] || die "theme $GTK_NAME was not installed in ~/.themes"

log "icons $ICON_NAME"
( cd "$SRC/WhiteSur-icon-theme" && ./install.sh -a )
[ -d "$HOME/.local/share/icons/$ICON_NAME" ] || [ -d "$HOME/.icons/$ICON_NAME" ] || die "icon theme $ICON_NAME not found"

log "cursors WhiteSur-cursors"
( cd "$SRC/WhiteSur-cursors" && ./install.sh )

case "$WALLPAPER" in
  whitesur) W_LIGHT=WhiteSur.jpg         W_DARK=WhiteSur-dark.jpg ;;
  monterey) W_LIGHT=Monterey-light.jpg   W_DARK=Monterey-dark.jpg ;;
  ventura)  W_LIGHT=Ventura-light.jpg    W_DARK=Ventura-dark.jpg ;;
  sonoma)   W_LIGHT=Sonoma-light.jpg     W_DARK=Sonoma-dark.jpg ;;
esac
mkdir -p "$WALLDIR"
install -m 644 "$SRC/WhiteSur-wallpapers/4k/$W_LIGHT" "$SRC/WhiteSur-wallpapers/4k/$W_DARK" "$WALLDIR/"
log "wallpaper $WALLPAPER (light $W_LIGHT, dark $W_DARK)"

if [ "$DO_GDM" = true ]; then
  log "login screen (GDM) theme"
  ( cd "$SRC/WhiteSur-gtk-theme" && sudo ./tweaks.sh -g )
fi

# ---------- extensions ----------
resolve_tag() {   # for a GNOME Shell other than the pinned one: newest release for it
  python3 -I -c '
import json, sys, urllib.request
u, v = sys.argv[1], sys.argv[2]
req = urllib.request.Request(f"https://extensions.gnome.org/extension-info/?uuid={u}&shell_version={v}",
                             headers={"User-Agent": "macos-gnome.sh"})
print(json.load(urllib.request.urlopen(req, timeout=30))["version_tag"])' "$1" "$SHELL_MAJOR"
}

install_ext() {
  local uuid=$1 tag=$2 sha=$3 zip
  if [ "$SHELL_MAJOR" != "$SHELL_PIN" ]; then
    tag=$(resolve_tag "$uuid") || { warn "$uuid: no release for GNOME $SHELL_MAJOR, skipped"; return 0; }
    sha=
    warn "$uuid: GNOME $SHELL_MAJOR is not the pinned $SHELL_PIN, using version tag $tag without SHA-256 check"
  fi
  mkdir -p "$STATE/zips"
  zip="$STATE/zips/$uuid-$tag.zip"
  curl -fsSL --retry 3 -A "macos-gnome.sh" -o "$zip" \
    "https://extensions.gnome.org/download-extension/$uuid.shell-extension.zip?version_tag=$tag"
  if [ -n "$sha" ]; then
    echo "$sha  $zip" | sha256sum -c --quiet - || die "$uuid: SHA-256 mismatch, not installed"
  fi
  gnome-extensions install --force "$zip"
  if [ -d "$EXTDIR/$uuid/schemas" ] && [ ! -f "$EXTDIR/$uuid/schemas/gschemas.compiled" ]; then
    glib-compile-schemas "$EXTDIR/$uuid/schemas"
  fi
  enable_ext "$uuid"
  log "extension $uuid (tag $tag)"
}

gsettings set org.gnome.shell disable-user-extensions false
for e in "${EXTENSIONS[@]}"; do
  # shellcheck disable=SC2086
  install_ext $e
done

DOCK_DIR=()
if [ -d "/usr/share/gnome-shell/extensions/$UBUNTU_DOCK" ]; then
  log "dock: Ubuntu Dock (same settings as Dash to Dock)"
  enable_ext "$UBUNTU_DOCK"
else
  # shellcheck disable=SC2086
  install_ext $DASH_TO_DOCK
  DOCK_DIR=(--dir "$EXTDIR/dash-to-dock@micxgx.gmail.com/schemas")
fi
[ -d "/usr/share/gnome-shell/extensions/$USER_THEME" ] || die "$USER_THEME missing (package gnome-shell-extensions)"
enable_ext "$USER_THEME"

# ---------- settings ----------
log "applying settings"
X() { echo "$EXTDIR/$1/schemas"; }
gset org.gnome.desktop.interface gtk-theme "'$GTK_NAME'"
gset org.gnome.desktop.interface icon-theme "'$ICON_NAME'"
gset org.gnome.desktop.interface cursor-theme "'WhiteSur-cursors'"
gset org.gnome.desktop.interface font-name "'Inter 11'"
gset org.gnome.desktop.interface document-font-name "'Inter 11'"
gset org.gnome.desktop.interface color-scheme "'prefer-$COLOR'"
gset org.gnome.desktop.interface enable-hot-corners false
gset org.gnome.desktop.interface clock-show-weekday true
gset org.gnome.desktop.interface show-battery-percentage true
gset org.gnome.desktop.wm.preferences button-layout "'close,minimize,maximize:'"
gset org.gnome.mutter center-new-windows true
gset org.gnome.shell.extensions.user-theme name "'$GTK_NAME'"
gset org.gnome.desktop.background picture-uri "'file://$WALLDIR/$W_LIGHT'"
gset org.gnome.desktop.background picture-uri-dark "'file://$WALLDIR/$W_DARK'"
gset org.gnome.desktop.background picture-options "'zoom'"
gset org.gnome.desktop.screensaver picture-uri "'file://$WALLDIR/$W_DARK'"
gset org.gnome.nautilus.preferences default-folder-viewer "'icon-view'"
# Super+Space opens Search Light (Spotlight); keyboard layout switching moves to Super+Alt+Space
gset org.gnome.desktop.wm.keybindings switch-input-source "['<Super><Alt>space', 'XF86Keyboard']"
gset org.gnome.desktop.wm.keybindings switch-input-source-backward "['<Shift><Super><Alt>space', '<Shift>XF86Keyboard']"

# Dock: centred at the bottom, a dot under running apps
FIXED=true; [ "$DOCK_AUTOHIDE" = false ] || FIXED=false
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA dock-position "'BOTTOM'"
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA extend-height false
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA dock-fixed "$FIXED"
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA autohide "$DOCK_AUTOHIDE"
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA intellihide "$DOCK_AUTOHIDE"
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA dash-max-icon-size 48
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA show-apps-at-top true
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA show-mounts false
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA show-trash true
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA running-indicator-style "'DOT'"
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA click-action "'focus-or-previews'"
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA transparency-mode "'FIXED'"
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA background-opacity 0.35
gset "${DOCK_DIR[@]}" $DOCK_SCHEMA custom-theme-shrink true

# Frosted glass: static blur is lighter on the battery than dynamic blur
B=org.gnome.shell.extensions.blur-my-shell; BD=$(X blur-my-shell@aunetx)
gset --dir "$BD" $B.panel blur true
gset --dir "$BD" $B.panel static-blur true
gset --dir "$BD" $B.dash-to-dock blur true
gset --dir "$BD" $B.dash-to-dock static-blur true
gset --dir "$BD" $B.overview blur true

# Top-left menu: Ubuntu symbolic logo (Logo Menu ships no Apple logo), or your own icon
L=org.gnome.shell.extensions.logo-menu; LD=$(X logomenu@aryan_k)
gset --dir "$LD" $L symbolic-icon true
gset --dir "$LD" $L menu-button-icon-image 5      # 5 = ubuntu-logo-symbolic.svg in Logo Menu 45
if [ -n "$LOGO_PATH" ]; then
  gset --dir "$LD" $L use-custom-icon true
  gset --dir "$LD" $L custom-icon-path "'$LOGO_PATH'"
fi

# Menu bar: no Activities button (Logo Menu replaces it), clock on the right, start on the desktop
J=org.gnome.shell.extensions.just-perfection; JD=$(X just-perfection-desktop@just-perfection)
gset --dir "$JD" $J activities-button false
gset --dir "$JD" $J clock-menu-position 1         # 0 centre, 1 right, 2 left
gset --dir "$JD" $J startup-status 0              # 0 desktop, 1 overview

# Spotlight
S=org.gnome.shell.extensions.search-light; SD=$(X search-light@icedman.github.com)
gset --dir "$SD" $S shortcut-search "['<Super>space']"
gset --dir "$SD" $S blur-background true

# ---------- summary ----------
log "DONE. Log out and back in to load the extensions."
log "  theme $GTK_NAME, icons $ICON_NAME, cursors WhiteSur-cursors, font Inter, wallpaper $WALLPAPER"
log "  extensions: $(for e in "${EXTENSIONS[@]}"; do printf '%s ' "${e%%@*}"; done)+ dock + user-theme"
log "  Super+Space: Search Light. Keyboard layout: Super+Alt+Space."
log "  Settings before the first run: $BEFORE (undo with: $0 --revert)"
