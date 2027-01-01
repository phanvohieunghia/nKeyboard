# nKeyboard

[![Release](https://img.shields.io/github/v/release/phanvohieunghia/nKeyboard)](https://github.com/phanvohieunghia/nKeyboard/releases/latest)
[![Release build](https://github.com/phanvohieunghia/nKeyboard/actions/workflows/linux-release.yml/badge.svg)](https://github.com/phanvohieunghia/nKeyboard/actions/workflows/linux-release.yml)

Bộ gõ tiếng Việt (Telex) **tự chuyển về English** khi bạn ngừng gõ một lúc, khỏi phải
nhớ tắt tiếng Việt trước khi gõ lệnh, code hay mật khẩu.

- ⌨️ Gõ Telex bằng engine riêng (dựa trên OpenKey)
- ⏱️ Tự về English sau 5–60 giây không gõ, có đếm ngược trên thanh trạng thái
- 🔁 Phím tắt bật/tắt tiếng Việt
- 🖥️ Phím tắt chuyển cửa sổ đang mở sang màn hình kế tiếp
- 🔆 Chỉnh độ sáng màn hình máy và màn hình rời bằng thanh trượt (chỉ macOS)
- 🔌 Xem các port đang mở, bấm để mở trong Chrome hoặc tắt tiến trình giữ port (chỉ macOS)
- 🔐 Lưu các lệnh `ssh -L` và bật/tắt tunnel bằng công tắc (chỉ macOS)
- 📊 Theo dõi CPU, GPU, RAM, ổ đĩa, nhiệt độ, quạt và mạng ngay trên thanh menu, có biểu đồ và
  thông báo khi một chỉ số tăng vọt hoặc gần đầy (chỉ macOS)

## ⬇️ Tải về

| Hệ điều hành | Tải về |
|---|---|
| **Linux** (Ubuntu 24.04+, Debian 13+, GNOME 45–49), Intel/AMD | [nkeyboard_amd64.deb](https://github.com/phanvohieunghia/nKeyboard/releases/latest/download/nkeyboard_amd64.deb) |
| **Linux** (như trên), ARM | [nkeyboard_arm64.deb](https://github.com/phanvohieunghia/nKeyboard/releases/latest/download/nkeyboard_arm64.deb) |
| **macOS** 26.5+, Apple Silicon và Intel | [nKeyboard-macos.zip](https://github.com/phanvohieunghia/nKeyboard/releases/latest/download/nKeyboard-macos.zip) |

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
2. Mở **nKeyboard** trong menu ứng dụng, bấm **Thêm**.
3. Cũng trong cửa sổ đó, bật **Tiện ích GNOME** để có phím tắt, tự về bàn phím thường và icon.

Nhấn `Ctrl+Alt+V` (hoặc `Super+Space`) để chuyển giữa Telex và bàn phím thường. Icon ở thanh trên
cùng cho biết đang dùng cái nào. Ngừng gõ 10 giây thì tự về bàn phím thường.

> Ubuntu 22.04 (GNOME 42) chưa được hỗ trợ. Xem phiên bản bằng `gnome-shell --version`.

| Phím tắt mặc định | Chức năng |
|---|---|
| `Ctrl+Alt+V` | Chuyển giữa Telex và bàn phím thường |
| `Ctrl+Alt+M` | Chuyển cửa sổ sang màn hình kế tiếp |

### Cập nhật / gỡ cài đặt

```bash
# Cập nhật lên bản mới nhất: chạy lại lệnh cài ở Cách 1
# Gỡ cài đặt:
sudo apt remove nkeyboard
```

Chi tiết kỹ thuật, build từ source và gỡ lỗi: [linux/README.md](linux/README.md).

## 🍎 Cài trên macOS

1. Tải [nKeyboard-macos.zip](https://github.com/phanvohieunghia/nKeyboard/releases/latest/download/nKeyboard-macos.zip),
   giải nén rồi kéo **nKeyboard** vào thư mục **Applications**.
2. Mở app. macOS sẽ chặn vì app chưa được Apple xác thực (notarize), bấm **Done**.
3. Vào **System Settings → Privacy & Security**, kéo xuống phần Security, bấm **Open Anyway**
   cạnh nKeyboard rồi xác nhận. Chỉ cần làm một lần cho mỗi bản tải về.
4. Khi được hỏi quyền **Accessibility**, bật nKeyboard trong
   **System Settings → Privacy & Security → Accessibility**. App cần quyền này để đọc phím và
   di chuyển cửa sổ.

App chạy trên menu bar, không có icon ở Dock.

**Theo dõi hệ thống:** mặc định thanh menu hiện CPU (biểu đồ), RAM (số) và mạng (biểu đồ: gửi vẽ
lên, nhận vẽ xuống). Rê chuột vào để xem tên và giá trị. Bấm vào một chỉ số để xem nhanh
biểu đồ và các tiến trình dùng nhiều nhất. Bấm **Details** để mở trang của nhóm đó: chọn có
hiện trên thanh menu hay không, kiểu hiển thị (số, icon và số, biểu đồ, hình quạt), chu kỳ cập nhật và ngưỡng cảnh báo. macOS hỏi
quyền thông báo khi có cảnh báo đầu tiên. Nhiệt độ và quạt tùy đời máy: chỉ số nào không đọc được sẽ
ghi "Not available".

**Độ sáng màn hình:** bấm biểu tượng nKeyboard để thấy thanh trượt của từng màn hình. Với màn hình rời, app
chỉnh đèn nền qua DDC/CI (cần Mac Apple Silicon và bật DDC/CI trong menu của màn hình). Màn hình nào
không hỗ trợ thì app chỉ làm tối hình ảnh, và trở lại bình thường khi thoát app.

**Khi cập nhật:** thoát app, chép đè bản mới rồi làm lại bước 2–3. Nếu app không nhận phím, xóa
nKeyboard khỏi danh sách Accessibility rồi thêm lại. Nếu vẫn không được, bấm biểu tượng nKeyboard trên
thanh menu: khi thấy "macOS is blocking the keys", bấm **Reset and Reopen**. Hoặc chạy lệnh dưới rồi
thoát và mở lại app:

```bash
tccutil reset ListenEvent noah.nKeyboard
```

## Build cho macOS

Yêu cầu: macOS và Xcode.

```bash
git clone https://github.com/phanvohieunghia/nKeyboard.git
open nKeyboard/nKeyboard.xcodeproj
```

Bấm **⌘R** trong Xcode rồi cấp quyền **Accessibility** như trên. Để đóng gói file `.zip` như
trên trang Releases, chạy `macos/build.sh` (kết quả ở `macos/dist/`).

## Giấy phép

Engine Telex dựa trên [OpenKey](https://github.com/tuyenvm/OpenKey) (GPL-3.0).
