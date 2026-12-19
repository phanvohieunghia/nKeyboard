# nKeyboard

[![Release](https://img.shields.io/github/v/release/phanvohieunghia/nKeyboard)](https://github.com/phanvohieunghia/nKeyboard/releases/latest)
[![Linux release](https://github.com/phanvohieunghia/nKeyboard/actions/workflows/linux-release.yml/badge.svg)](https://github.com/phanvohieunghia/nKeyboard/actions/workflows/linux-release.yml)

Bộ gõ tiếng Việt (Telex) **tự chuyển về English** khi bạn ngừng gõ một lúc, khỏi phải
nhớ tắt tiếng Việt trước khi gõ lệnh, code hay mật khẩu.

- ⌨️ Gõ Telex bằng engine riêng (dựa trên OpenKey)
- ⏱️ Tự về English sau 5–60 giây không gõ, có đếm ngược trên thanh trạng thái
- 🔁 Phím tắt bật/tắt tiếng Việt
- 🖥️ Phím tắt chuyển cửa sổ đang mở sang màn hình kế tiếp

## ⬇️ Tải về

| Hệ điều hành | Tải về |
|---|---|
| **Linux** (Ubuntu 24.04+, Debian 13+, GNOME 45–49), Intel/AMD | [nkeyboard_amd64.deb](https://github.com/phanvohieunghia/nKeyboard/releases/latest/download/nkeyboard_amd64.deb) |
| **Linux** (như trên), ARM | [nkeyboard_arm64.deb](https://github.com/phanvohieunghia/nKeyboard/releases/latest/download/nkeyboard_arm64.deb) |
| **macOS** | Chưa có bản dựng sẵn, xem [Build cho macOS](#build-cho-macos) |

Tất cả phiên bản: [trang Releases](https://github.com/phanvohieunghia/nKeyboard/releases).

## 🐧 Cài trên Linux

### Cách 1: một lệnh (khuyên dùng)

```bash
curl -fsSL https://raw.githubusercontent.com/phanvohieunghia/nKeyboard/main/linux/install.sh | bash
```

Script tự nhận máy amd64 hay arm64, tải bản mới nhất rồi cài (sẽ hỏi mật khẩu `sudo`).

### Cách 2: tải file `.deb` thủ công

Tải file ở bảng trên, rồi trong thư mục chứa file:

```bash
sudo apt install ./nkeyboard_amd64.deb
```

### Sau khi cài (bắt buộc)

1. **Đăng xuất rồi đăng nhập lại.**
2. Mở **Settings → Keyboard → Input Sources → +** → chọn **Vietnamese** →
   **Vietnamese (nKeyboard Telex)**. Nên xoá các nguồn nhập khác, vì nKeyboard đã có sẵn chế độ English.
3. (Tuỳ chọn) Bật extension để có đếm ngược, menu cài đặt, đổi phím tắt và phím chuyển cửa sổ:
   ```bash
   gnome-extensions enable nkeyboard@nkeyboard
   ```

Chọn xong nguồn nhập là gõ được tiếng Việt ngay, **VI / EN** hiện ở thanh trên cùng. Ngừng gõ 10
giây thì bộ gõ về EN; nhấn `Ctrl+Alt+V` để bật lại VI.

> Ubuntu 22.04 (GNOME 42) chưa được hỗ trợ. Xem phiên bản bằng `gnome-shell --version`.

| Phím tắt mặc định | Chức năng |
|---|---|
| `Ctrl+Alt+V` | Bật/tắt tiếng Việt |
| `Ctrl+Alt+M` | Chuyển cửa sổ sang màn hình kế tiếp |

### Cập nhật / gỡ cài đặt

```bash
# Cập nhật lên bản mới nhất: chạy lại lệnh cài ở Cách 1
# Gỡ cài đặt:
sudo apt remove nkeyboard
```

Chi tiết kỹ thuật, build từ source và gỡ lỗi: [linux/README.md](linux/README.md).

## 🍎 Build cho macOS

Yêu cầu: macOS và Xcode.

```bash
git clone https://github.com/phanvohieunghia/nKeyboard.git
open nKeyboard/nKeyboard.xcodeproj
```

Bấm **⌘R** trong Xcode. Lần chạy đầu, macOS sẽ hỏi quyền **Accessibility**
(System Settings → Privacy & Security → Accessibility → bật nKeyboard), vì app cần quyền
này để đọc phím và di chuyển cửa sổ. Sau đó app chạy trên menu bar, không có icon ở Dock.

## Giấy phép

Engine Telex dựa trên [OpenKey](https://github.com/tuyenvm/OpenKey) (GPL-3.0).
