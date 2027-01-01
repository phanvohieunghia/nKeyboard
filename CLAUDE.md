# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build & Run

Open `nKeyboard.xcodeproj` in Xcode and build/run from there (`⌘R`). There is no CLI build command configured.

Format code with:
```
swift-format --recursive --in-place nKeyboard/
```

Line length is 100 characters (configured in `.swift-format`).

## Architecture

nKeyboard is a macOS menu bar app (no main window) that auto-reverts the keyboard input source from Vietnamese back to English after a configurable idle timeout.

**Entry point:** `Launcher` starts `nKeyboardApp`, which uses `@NSApplicationDelegateAdaptor` to hand off to `AppDelegate`, which owns the `NSStatusItem`, `NSPopover`, and a single `InputSourceManager` instance. The app runs as `.accessory` (no Dock icon).

**`InputSourceManager`** (the core model, `ObservableObject`) manages:
- Detecting the current input source via `TISCopyCurrentKeyboardInputSource` (Carbon/TIS)
- Listening for input source changes via `DistributedNotificationCenter` (`kTISNotifySelectedKeyboardInputSourceChanged`)
- A `CGEvent` tap (`.cgSessionEventTap`, listen-only) to intercept all key-down events for hotkey detection and revert-timer resets
- Auto-revert logic: when Vietnamese is active and a key is pressed, a `Timer` fires after `timeout` seconds to switch back to `com.apple.keylayout.ABC`
- A secondary hotkey to move the frontmost window to the next screen using `AXUIElement` APIs
- Persisting `hotkey` and `moveWindowHotkey` as JSON in `UserDefaults`

**`AppDelegate`** observes `manager.$isVietnamese`, `manager.$isReverting`, and `manager.$revertProgress` via Combine to update the status bar icon (`MenuBarIcon`: solid "VI" key = Vietnamese active, outlined "EN" key = English; animated circle = revert countdown).

**`ContentView`** is the popover UI: status, Telex and auto-revert switches, gear button for settings, a brightness slider per display, a switch per SSH tunnel, rows that open the main window on its displays, ports, tunnels and monitor pages.

**`MainWindowController` / `MainView`**: the app's only window. A sidebar lists the pages (`AppPage`): Overview (`OverviewView`, one card per group), the six monitor groups, Displays, Listening Ports, SSH Tunnels and Settings. Everything that opens a page goes through `MainWindowController.show(_:)`. The views are dropped when the window closes.

**`AppFeatures`**: which features are on (`UserDefaults` key `disabledFeatures`). Turning one off hides its pages, menu entries and settings, and stops its work: ask `isOn(_:)` before doing anything for a feature. Auto-revert has its own switch, `InputSourceManager.isEnabled`; it only controls the countdown, never the event tap, which Telex and the shortcuts need.

**`SettingsView`**: settings page with the feature switches, the timeout picker, two `HotkeyRecorderView` instances (Telex toggle and move-window hotkey), the pause between alerts and the permissions (Accessibility, notifications).

**`BrightnessView` / `BrightnessManager`**: page of the main window with a brightness slider per connected display, also in the popover. `DisplayHardware.swift` has the three ways to change it, tried in this order, all through private functions looked up with `dlsym` except the last:
- `SystemBrightness`: DisplayServices, for the built-in display and Apple's own.
- `DDCBus`: DDC/CI over `IOAVService` (Apple Silicon only), for monitors that answer a read. An actor, since it sleeps between messages; only the last slider position is sent. Never ask monitors from a screen-change notification: a monitor with a poor connection (Acer VG240Y) disconnected on it, which made an endless loop. One that doesn't answer is saved in `UserDefaults` (`displaysWithoutDDC`) and only asked again by the Check Again button. Not yet seen working with a monitor that answers.
- `SoftwareDimmer`: scales the color table for the rest (Intel Macs, many TVs and adapters). Never fully black; macOS restores the table when the app quits.

**`PortListView` / `PortScanner`**: page of the main window (also opened from the popover or the status item's right-click menu) listing the user's listening TCP ports (via `lsof`, macOS services hidden, rescanned each time the window becomes key). Shown as a flat list or, via `PortTree`, grouped by the folder each process runs in. Click a row to open it in Chrome; the kill button sends SIGTERM after an inline confirmation, then offers SIGKILL if the process ignores it.

**`TunnelListView` / `TunnelManager`**: page of the main window listing saved `ssh -L` tunnels (`SSHTunnel`, JSON in `UserDefaults`, key `sshTunnels`), also switched from the popover. Each open tunnel is one `/usr/bin/ssh -N` process, known to be connected when its `LocalCommand` prints a marker. Passwords, key passphrases and new servers are asked by `AskPass`: `ssh` starts the app's own executable as its `SSH_ASKPASS` program, which `Launcher` (the entry point) detects before the app starts. Answers are never saved. A tunnel can name its private key (`keyPath`, passed as `-i`); only the path is stored. All tunnels close when the app quits or the feature is turned off.

**System monitor** (six groups: CPU, GPU, RAM, disk, sensors, network):
- `MonitorModel`: `MetricGroup`, `MetricKey` (every measured number, with its name and unit), `MetricReading` (a missing key means "couldn't be read", never a made-up value) and `MonitorSettings` (JSON in `UserDefaults`, key `monitorSettings`). To add a value, add a `MetricKey`, fill it in the sampler and list it in the group's `detailKeys` / `popoverKeys` / `overviewKeys` / `menuBarKeys` / `charts`.
- `SystemSampler`: actor that reads the counters off the main thread. GPU comes from `IOAccelerator` in the I/O registry. macOS cuts the network counters to 32 bits for third-party apps, so wrap-around is handled and system totals can't be shown.
- `SensorReader`: undocumented interfaces, varies by chip. SMC keys (`Tp`/`Te` CPU cores, `Tg` GPU, `F0Ac` fan, `PSTR` power) and private IOHID functions looked up with `dlsym` (chip, SSD, battery). Checked on an M4 Pro only.
- `SystemMonitor`: loop that samples only the enabled groups, each at its own interval; publishes readings and the last 150 samples.
- `AlertEngine`: pure logic (time is passed in) for "at or above the limit" and "jumped above the recent average" alerts; the rules are in its doc comment. `AlertNotifier` sends them with `UserNotifications`.
- `MonitorStatusItems`: one `NSStatusItem` per group shown, drawn by `MonitorMenuBarImage` in the group's `MenuBarStyle` (value, icon and value, chart, pie; `MetricGroup.menuBarStyle` picks the default and drops a style that doesn't fit the value). Widths are fixed per style and unit. Redrawn only when the drawing, rounded to half points, changes, because each redraw costs about 13 ms of CPU. The tooltip and accessibility label name the group, since most styles have no icon. A click opens `MonitorPopoverView` (history, a few values, and for CPU and RAM the top processes), created on open and dropped on close.
- `TopProcesses`: runs `ps` (CPU) or `top` (memory) while a popover is open; an app can't measure other users' processes itself.
- `AppMemory` / `AppMemoryView`: memory by app on the RAM page. Adds up `top`'s processes per app, using the private `responsibility_get_pid_responsible_for_pid` (looked up with `dlsym`) to find which app a helper or command belongs to. Runs only while the page is open.
- `FolderScanner` / `FolderListView`: what fills the disk, on the disk page: by app or as folders that open up to three levels. `AppDataMatcher` matches data folders to apps by name and bundle identifier (a guess, with a short list of exceptions). Runs `du` on each folder, four at a time, only when the user clicks Scan. Skips cloud folders, whose contents could get downloaded.
- `AppUninstaller` / `UninstallView`: uninstall button of each app on the disk page. Lists the scanned folders plus the small files `AppDataMatcher.smallFiles` finds, quits the app, stops its launch agents and moves what is ticked to the Trash (never deletes). Files under `/System` can't be removed.
- `MonitorDetailView`: a group's page in the main window: value, `MetricChart` histories (Swift Charts), `PartsChart` ring for values that add up to a whole (`partKeys`, RAM and disk), details and `GroupOptionsView` (menu bar value and style, interval, alert limits).

**`HotkeyRecorderView`** captures a key+modifiers combination using `NSEvent.addLocalMonitorForEvents`. Records a `RecordedHotkey` (keyCode + CGEventFlags modifiers).

**`KeyCapView`** renders a single key label with a keycap-style visual.

## Key Identifiers

- Vietnamese input source: `com.apple.inputmethod.VietnameseIM.VietnameseSimpleTelex`
- English input source: `com.apple.keylayout.ABC`

## Required Permissions

The app requires **Accessibility** permission (`AXIsProcessTrusted`) for the CGEvent tap and window-move feature. It prompts on first launch via `AXIsProcessTrustedWithOptions`.

**Input Monitoring** isn't asked for, but a stale entry from a copy with another signature (local build vs. GitHub zip) makes macOS strip key events from the tap, which still looks enabled. `KeyAccess` detects this from the tap's own event mask; the popover and Settings then offer "Reset and Reopen".

## Linux port (`linux/`)

GNOME/Wayland version, see `linux/README.md`. Build `.deb` packages via Docker with `linux/build.sh` (`ARCHES=amd64` for one arch); output in `linux/dist/`.

- `linux/engine/telex_session.{h,cpp}`: platform-neutral wrapper over the shared OpenKey engine (`nKeyboard/TelexEngine/*.cpp`, compiled as-is). Keeps the current word as IBus preedit instead of posting backspaces. Unit-tested by `linux/tests/telex_test.cpp` (runs via `ctest`, also compiles natively on macOS).
- `linux/engine/nkeyboard_engine.cpp`: IBus engine, always Telex (no VI/EN mode; English = a normal xkb input source). D-Bus service `io.github.nkeyboard.Engine`: signal `KeyTyped` (restarts the revert countdown), method `Flush` (commits the composing word before the source is switched).
- `linux/gnome-extension/nkeyboard@nkeyboard/`: GNOME Shell 45+ extension: `SourceSwitcher` switches GNOME input sources between `ibus:nkeyboard` and the last used xkb layout (hotkey, menu, auto-revert countdown); panel icon + menu; GSettings schema with `toggle-vietnamese`, `move-window-next-monitor`, `auto-revert`, `revert-timeout`; prefs shortcut recorder.
- `linux/settings/`: standalone settings window (GJS + libadwaita, app menu entry `io.github.nkeyboard.Settings`). Adds the input source, enables the extension; auto-revert and shortcuts are the extension's GSettings; imports `shortcuts.js` from the installed extension directory.
