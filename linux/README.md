# nKeyboard cho Linux (GNOME / Wayland)

Bản Linux gồm 3 phần:

| Thành phần | Vai trò | Tương ứng trên macOS |
|---|---|---|
| `ibus-engine-nkeyboard` | Bộ gõ IBus chạy engine Telex OpenKey (dùng chung code `nKeyboard/TelexEngine`). Luôn gõ Telex, không có chế độ English bên trong | `InputSourceManager` + `TelexEngine.mm` |
| GNOME Shell extension `nkeyboard@nkeyboard` | Chuyển nguồn nhập giữa nKeyboard (Telex) và bàn phím thường bằng phím tắt, tự về bàn phím thường sau khi ngừng gõ, icon trên thanh trên cùng (có thanh đếm ngược), menu cài đặt, phím tắt chuyển cửa sổ sang màn hình kế tiếp | `AppDelegate`, `ContentView`, `WindowMover` |
| App cài đặt `nkeyboard-settings` (GJS + libadwaita) | Cửa sổ **nKeyboard** trong menu ứng dụng: thêm bộ gõ, bật extension, tự về, thời gian chờ, phím tắt | `ContentView` |

Vì sao lại dùng IBus: trên Wayland, ứng dụng ngoài không được bắt phím toàn hệ thống hay
tự chèn ký tự như CGEvent tap trên macOS. GNOME chỉ nhận chữ từ bộ gõ qua IBus. IBus ở
đây chỉ là đường dẫn chữ vào ứng dụng, còn phần xử lý Telex vẫn là code của nKeyboard.

Muốn gõ tiếng Anh thì chuyển sang nguồn nhập bàn phím thường (ví dụ English US). Khi đó phím
không đi qua nKeyboard nữa. Trước khi chuyển, extension gọi `Flush` qua D-Bus để engine commit
từ đang gõ dở.

Chữ đang gõ được giữ dạng *preedit* (không gạch chân) và được commit khi gặp dấu cách,
dấu câu hoặc Enter. Cách này chạy ổn trên mọi ứng dụng GTK, Qt, Electron và terminal.

## Cài đặt (Ubuntu 24.04+, Debian 13+, hoặc distro có GNOME 45 trở lên)

Cài bằng một lệnh (tự chọn amd64 hoặc arm64, tải bản mới nhất từ GitHub Releases):

```bash
curl -fsSL https://raw.githubusercontent.com/phanvohieunghia/nKeyboard/main/linux/install.sh | bash
```

Hoặc tự tải file `.deb` ở trang [Releases](https://github.com/phanvohieunghia/nKeyboard/releases/latest) rồi chạy:

```bash
sudo apt install ./nkeyboard_amd64.deb
```

Sau khi cài:

1. **Đăng xuất rồi đăng nhập lại** (để IBus và GNOME Shell nhận engine và extension mới).
2. Mở **nKeyboard** trong menu ứng dụng, bấm **Thêm**.
   (Hoặc Settings → Keyboard → Input Sources → **+** → Vietnamese → **Vietnamese (nKeyboard Telex)**,
   và giữ ít nhất một layout thường như English (US).)
3. Bật **Tiện ích GNOME** trong cửa sổ đó, hoặc chạy
   `gnome-extensions enable nkeyboard@nkeyboard`.
4. Nhấn `Ctrl+Alt+V` hoặc `Super+Space` để chuyển giữa Telex và bàn phím thường.

### Phím tắt mặc định

| Phím | Chức năng |
|---|---|
| `Ctrl+Alt+V` | Chuyển giữa Telex và bàn phím thường |
| `Ctrl+Alt+M` | Chuyển cửa sổ đang chọn sang màn hình kế tiếp (rồi phóng to) |

Đổi phím tắt: mở app nKeyboard, bấm icon trên thanh trên cùng → **Phím tắt…**, hoặc chạy `gnome-extensions prefs nkeyboard@nkeyboard`.

Thời gian chờ và bật/tắt tự về bàn phím thường chỉnh trong app nKeyboard hoặc menu của icon (lưu
trong GSettings của extension). Đếm ngược bắt đầu từ phím gõ cuối cùng.

## Phát hành bản mới

GitHub Actions (`.github/workflows/linux-release.yml`) tự build amd64 + arm64 và gắn file `.deb`
vào Release khi push một tag `v*`:

```bash
git tag v1.0.1 && git push origin v1.0.1
```

Nhớ tăng `project(nkeyboard VERSION ...)` trong `linux/CMakeLists.txt` cho khớp.

## Build

Từ macOS (hoặc bất kỳ máy có Docker):

```bash
linux/build.sh                 # amd64 + arm64 -> linux/dist/*.deb
ARCHES=amd64 linux/build.sh    # chỉ amd64
```

Trực tiếp trên Linux:

```bash
sudo apt install cmake g++ pkg-config libibus-1.0-dev libglib2.0-bin
cmake -S linux -B build-linux && cmake --build build-linux -j
(cd build-linux && ctest)          # test bộ xử lý Telex
sudo cmake --install build-linux   # hoặc: (cd build-linux && cpack -G DEB)
```

## Gỡ lỗi

```bash
# Xem tín hiệu KeyTyped mỗi khi gõ Telex
gdbus monitor --session -d io.github.nkeyboard.Engine
# Log extension
journalctl --user -f /usr/bin/gnome-shell | grep -i nkeyboard
# Khởi động lại IBus
ibus restart
```

## Giới hạn

- Chỉ hỗ trợ GNOME (45 đến 49). Engine IBus vẫn chạy trên KDE/X11, nhưng phím tắt, tự về và icon cần extension GNOME.
- Ubuntu 22.04 (GNOME 42) không cài được.
- Không bật extension vẫn gõ được và chuyển bằng `Super+Space`, nhưng không có `Ctrl+Alt+V`,
  tự về bàn phím thường, đếm ngược và chuyển cửa sổ.
