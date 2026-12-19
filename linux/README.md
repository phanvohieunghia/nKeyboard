# nKeyboard cho Linux (GNOME / Wayland)

Bản Linux gồm 2 phần:

| Thành phần | Vai trò | Tương ứng trên macOS |
|---|---|---|
| `ibus-engine-nkeyboard` | Bộ gõ IBus chạy engine Telex OpenKey (dùng chung code `nKeyboard/TelexEngine`). Có chế độ VI/EN, tự về English sau khi ngừng gõ một khoảng thời gian | `InputSourceManager` + `TelexEngine.mm` |
| GNOME Shell extension `nkeyboard@nkeyboard` | Icon VI/EN trên thanh trên cùng (có thanh đếm ngược), menu cài đặt, phím tắt bật/tắt tiếng Việt, phím tắt chuyển cửa sổ sang màn hình kế tiếp | `AppDelegate`, `ContentView`, `WindowMover` |

Vì sao lại dùng IBus: trên Wayland, ứng dụng ngoài không được bắt phím toàn hệ thống hay
tự chèn ký tự như CGEvent tap trên macOS. GNOME chỉ nhận chữ từ bộ gõ qua IBus. IBus ở
đây chỉ là đường dẫn chữ vào ứng dụng, còn phần xử lý Telex vẫn là code của nKeyboard.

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
2. Vào Settings → Keyboard → Input Sources → **+** → Vietnamese → **Vietnamese (nKeyboard Telex)**.
   Nên chỉ để lại nguồn nhập này (engine đã tự có chế độ English).
3. (Tuỳ chọn) Bật extension:
   ```bash
   gnome-extensions enable nkeyboard@nkeyboard
   ```

### Phím tắt mặc định

| Phím | Chức năng |
|---|---|
| `Ctrl+Alt+V` | Bật/tắt tiếng Việt (Telex) |
| `Ctrl+Alt+M` | Chuyển cửa sổ đang chọn sang màn hình kế tiếp (rồi phóng to) |

Đổi phím tắt: bấm icon VI/EN → **Phím tắt…**, hoặc chạy `gnome-extensions prefs nkeyboard@nkeyboard`.

Thời gian chờ và bật/tắt tự về English chỉnh trong menu của icon, được lưu ở
`~/.config/nkeyboard/engine.ini`.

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
# Trạng thái engine
gdbus call --session -d io.github.nkeyboard.Engine -o /io/github/nkeyboard/Engine \
  -m io.github.nkeyboard.Engine.GetState
# Log extension
journalctl --user -f /usr/bin/gnome-shell | grep -i nkeyboard
# Khởi động lại IBus
ibus restart
```

## Giới hạn

- Chỉ hỗ trợ GNOME (45 đến 49). Engine IBus vẫn chạy trên KDE/X11, nhưng icon và phím tắt cần extension GNOME.
- Ubuntu 22.04 (GNOME 42) không cài được.
- Không có extension vẫn gõ và bật/tắt tiếng Việt được (`Ctrl+Alt+V` có sẵn trong engine, hoặc menu
  bàn phím của GNOME). Đổi phím tắt, đếm ngược và chuyển cửa sổ thì cần extension.
