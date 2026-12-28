#!/usr/bin/env bash
# Installs the prayer window for your user. No root, and nothing outside your home folder.
# Usage: ./install.sh [--uninstall]
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
shell="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/prayer"
bin="$HOME/.local/bin"
files=(shell.qml azaan.py prayer_times.py sky.frag sky.frag.qsb)

if [[ ${1:-} == --uninstall ]]; then
  for f in "${files[@]}"; do rm -f "$shell/$f"; done
  rmdir "$shell" 2>/dev/null || true
  rm -f "$bin/prayer"
  echo "Removed. Your settings and azaan are still in ~/.local/share/prayer"
  exit
fi

missing=()
for c in qs python3 mpv ffmpeg pw-dump wpctl; do command -v "$c" >/dev/null || missing+=("$c"); done
if ((${#missing[@]})); then
  echo "Missing: ${missing[*]}"
  echo "On Arch: sudo pacman -S --needed quickshell python mpv ffmpeg pipewire wireplumber playerctl inter-font ttf-jetbrains-mono-nerd"
  exit 1
fi

mkdir -p "$shell" "$bin" "$HOME/.local/share/prayer"
if [[ -f $shell/shell.qml ]] && ! cmp -s shell/shell.qml "$shell/shell.qml"; then
  cp "$shell/shell.qml" "$shell/shell.qml.bak"
  echo "Kept your previous shell.qml as shell.qml.bak"
fi
for f in "${files[@]}"; do install -m "$([[ $f == *.py ]] && echo 755 || echo 644)" "shell/$f" "$shell/$f"; done
install -m 755 bin/prayer "$bin/prayer"

echo "Installed. Open it with: prayer"
[[ :$PATH: == *":$bin:"* ]] || echo "Note: $bin is not in your PATH, so use the full path $bin/prayer"
echo "For the azaan, put a recording at ~/.local/share/prayer/azaan.mp3"
