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
