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

**Entry point:** `nKeyboardApp` uses `@NSApplicationDelegateAdaptor` to hand off to `AppDelegate`, which owns the `NSStatusItem`, `NSPopover`, and a single `InputSourceManager` instance. The app runs as `.accessory` (no Dock icon).

**`InputSourceManager`** (the core model, `ObservableObject`) manages:
- Detecting the current input source via `TISCopyCurrentKeyboardInputSource` (Carbon/TIS)
- Listening for input source changes via `DistributedNotificationCenter` (`kTISNotifySelectedKeyboardInputSourceChanged`)
- A `CGEvent` tap (`.cgSessionEventTap`, listen-only) to intercept all key-down events for hotkey detection and revert-timer resets
- Auto-revert logic: when Vietnamese is active and a key is pressed, a `Timer` fires after `timeout` seconds to switch back to `com.apple.keylayout.ABC`
- A secondary hotkey to move the frontmost window to the next screen using `AXUIElement` APIs
- Persisting `hotkey` and `moveWindowHotkey` as JSON in `UserDefaults`

**`AppDelegate`** observes `manager.$isVietnamese`, `manager.$isReverting`, and `manager.$revertProgress` via Combine to update the status bar icon (filled = Vietnamese active, animated circle = revert countdown).

**`ContentView`** is the popover UI: accessibility status, enable toggle, timeout picker, two `HotkeyRecorderView` instances (swap hotkey and move-window hotkey).

**`HotkeyRecorderView`** captures a key+modifiers combination using `NSEvent.addLocalMonitorForEvents`. Records a `RecordedHotkey` (keyCode + CGEventFlags modifiers).

**`KeyCapView`** renders a single key label with a keycap-style visual.

## Key Identifiers

- Vietnamese input source: `com.apple.inputmethod.VietnameseIM.VietnameseSimpleTelex`
- English input source: `com.apple.keylayout.ABC`

## Required Permissions

The app requires **Accessibility** permission (`AXIsProcessTrusted`) for the CGEvent tap and window-move feature. It prompts on first launch via `AXIsProcessTrustedWithOptions`.

## Linux port (`linux/`)

GNOME/Wayland version, see `linux/README.md`. Build `.deb` packages via Docker with `linux/build.sh` (`ARCHES=amd64` for one arch); output in `linux/dist/`.

- `linux/engine/telex_session.{h,cpp}`: platform-neutral wrapper over the shared OpenKey engine (`nKeyboard/TelexEngine/*.cpp`, compiled as-is). Keeps the current word as IBus preedit instead of posting backspaces. Unit-tested by `linux/tests/telex_test.cpp` (runs via `ctest`, also compiles natively on macOS).
- `linux/engine/nkeyboard_engine.cpp`: IBus engine, always Telex (no VI/EN mode; English = a normal xkb input source). D-Bus service `io.github.nkeyboard.Engine`: signal `KeyTyped` (restarts the revert countdown), method `Flush` (commits the composing word before the source is switched).
- `linux/gnome-extension/nkeyboard@nkeyboard/`: GNOME Shell 45+ extension: `SourceSwitcher` switches GNOME input sources between `ibus:nkeyboard` and the last used xkb layout (hotkey, menu, auto-revert countdown); panel icon + menu; GSettings schema with `toggle-vietnamese`, `move-window-next-monitor`, `auto-revert`, `revert-timeout`; prefs shortcut recorder.
- `linux/settings/`: standalone settings window (GJS + libadwaita, app menu entry `io.github.nkeyboard.Settings`). Adds the input source, enables the extension; auto-revert and shortcuts are the extension's GSettings; imports `shortcuts.js` from the installed extension directory.
