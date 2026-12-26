#!/bin/bash
# osk_apply.sh - run as the desktop user (not root) on the tablet: append the iPad-style on-screen keyboard block to the WhiteSur
# shell theme (replacing an earlier copy of the block), keep the original once, reload the shell theme.
set -u
export XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
NAME=$(gsettings get org.gnome.shell.extensions.user-theme name | tr -d "'")
F=~/.themes/$NAME/gnome-shell/gnome-shell.css
SRC=$(cd "$(dirname "$0")" && pwd)/osk-ipad-dark.css
[ -f "$F" ] || { echo "no $F"; exit 1; }
mkdir -p ~/.local/share/macos-gnome
cp "$SRC" ~/.local/share/macos-gnome/osk-ipad-dark.css
[ -f "$F.orig" ] || cp "$F" "$F.orig"
sed -i '/TB321FU iPad-style on-screen keyboard (dark) - begin/,/TB321FU iPad-style on-screen keyboard (dark) - end/d' "$F"
printf '\n' >> "$F"
cat "$SRC" >> "$F"
echo "theme $NAME: $(grep -c 'TB321FU iPad-style' "$F") markers, $(wc -c < "$F") bytes (orig $(wc -c < "$F.orig"))"
gsettings set org.gnome.shell.extensions.user-theme name ''
sleep 1
gsettings set org.gnome.shell.extensions.user-theme name "$NAME"
sleep 1
gsettings get org.gnome.shell.extensions.user-theme name
