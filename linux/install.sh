#!/usr/bin/env bash
# Install the latest nKeyboard Linux release from GitHub.
#   curl -fsSL https://raw.githubusercontent.com/phanvohieunghia/nKeyboard/main/linux/install.sh | bash
set -euo pipefail

REPO="phanvohieunghia/nKeyboard"
case "$(uname -m)" in
    x86_64) ARCH=amd64 ;;
    aarch64 | arm64) ARCH=arm64 ;;
    *) echo "Kiến trúc $(uname -m) chưa được hỗ trợ" >&2; exit 1 ;;
esac

if ! command -v apt-get >/dev/null; then
    echo "Script này chỉ hỗ trợ distro dùng apt (Ubuntu, Debian)." >&2
    exit 1
fi
GNOME="$(dpkg-query -W -f='${Version}' gnome-shell 2>/dev/null || true)"
if [ -z "$GNOME" ] || dpkg --compare-versions "$GNOME" lt 45; then
    echo "nKeyboard cần GNOME 45 trở lên (Ubuntu 24.04+, Debian 13+)." >&2
    echo "Máy này: GNOME ${GNOME:-chưa cài}." >&2
    exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
DEB="$TMP/nkeyboard_${ARCH}.deb"

echo "==> Tải nkeyboard_${ARCH}.deb"
curl -fL --progress-bar -o "$DEB" \
    "https://github.com/${REPO}/releases/latest/download/nkeyboard_${ARCH}.deb"

echo "==> Cài đặt (cần sudo)"
sudo apt-get install -y "$DEB"

cat <<'EOF'

Đã cài xong. Các bước tiếp theo:
  1. Đăng xuất rồi đăng nhập lại.
  2. Settings → Keyboard → Input Sources → + → Vietnamese → "Vietnamese (nKeyboard Telex)".
  3. gnome-extensions enable nkeyboard@nkeyboard
EOF
