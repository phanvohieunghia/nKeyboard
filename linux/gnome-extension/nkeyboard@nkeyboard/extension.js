// nKeyboard for GNOME Shell (45+).
//
// Switches between two input sources: the nKeyboard IBus engine (always Telex)
// and the normal keyboard layout. Provides what the macOS menu bar app does:
// status icon with revert countdown, settings menu, switch hotkey, auto-revert
// and "move window to next screen" hotkey.

import Cairo from 'cairo';
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import Meta from 'gi://Meta';
import Shell from 'gi://Shell';
import St from 'gi://St';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';
import {getInputSourceManager} from 'resource:///org/gnome/shell/ui/status/keyboard.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

const BUS_NAME = 'io.github.nkeyboard.Engine';
const OBJECT_PATH = '/io/github/nkeyboard/Engine';
const INTERFACE = 'io.github.nkeyboard.Engine';
const FLUSH_TIMEOUT_MS = 300;
const TELEX_ID = 'nkeyboard';
const TIMEOUTS = [5, 10, 15, 30, 60];

const isTelex = source => source?.type === 'ibus' && source.id === TELEX_ID;

/** Switches between Telex and the normal layout, and back after a pause. */
class SourceSwitcher {
    constructor(settings, onChanged) {
        this._settings = settings;
        this._onChanged = onChanged;
        this._manager = getInputSourceManager();
        this._layoutId = null; // normal layout used last
        this._deadline = 0; // monotonic µs, 0 = no countdown
        this._tickId = 0;

        this._sourceId = this._manager.connect('current-source-changed',
            () => this._sourceChanged());
        this._keyId = Gio.DBus.session.signal_subscribe(
            BUS_NAME, INTERFACE, 'KeyTyped', OBJECT_PATH, null,
            Gio.DBusSignalFlags.NONE, () => this._restartCountdown());
        this._settingsId = settings.connect('changed', () => {
            if (this._deadline)
                this._restartCountdown();
            this._onChanged();
        });
        this._sourceChanged();
    }

    get current() {
        return this._manager.currentSource;
    }

    get telex() {
        return isTelex(this.current);
    }

    /** Seconds left before going back to the normal layout (0 = none). */
    get remaining() {
        return this._deadline
            ? Math.max(0, (this._deadline - GLib.get_monotonic_time()) / 1e6) : 0;
    }

    toggle() {
        this.setTelex(!this.telex);
    }

    setTelex(on) {
        if (on === this.telex)
            return;
        const target = this._find(on);
        if (!target) {
            Main.notify('nKeyboard', on
                ? 'Chưa có bộ gõ. Mở ứng dụng nKeyboard rồi bấm Thêm.'
                : 'Chưa có bàn phím thường. Thêm một layout (ví dụ English) ' +
                  'trong Settings → Keyboard → Input Sources.');
            this._onChanged();
        } else if (on) {
            target.activate(true);
        } else {
            this._leaveTelex();
        }
    }

    _find(telex) {
        const sources = Object.values(this._manager.inputSources);
        if (telex)
            return sources.find(isTelex);
        const layouts = sources.filter(s => s.type === 'xkb');
        return layouts.find(s => s.id === this._layoutId) ?? layouts[0];
    }

    /** GNOME drops the composing word on switch: let the engine commit it first. */
    _leaveTelex() {
        this._stopCountdown();
        Gio.DBus.session.call(
            BUS_NAME, OBJECT_PATH, INTERFACE, 'Flush', null, null,
            Gio.DBusCallFlags.NO_AUTO_START, FLUSH_TIMEOUT_MS, null,
            (conn, res) => {
                try {
                    conn.call_finish(res);
                } catch (e) {
                    console.warn(`nKeyboard: Flush failed: ${e.message}`);
                }
                // Look the source up again: the list may have been rebuilt.
                if (this._manager && this.telex)
                    this._find(false)?.activate(true);
            });
    }

    _sourceChanged() {
        if (this.current?.type === 'xkb')
            this._layoutId = this.current.id;
        this._stopCountdown();
        this._onChanged();
    }

    _restartCountdown() {
        if (!this.telex || !this._settings.get_boolean('auto-revert')) {
            this._stopCountdown();
            return;
        }
        this._deadline = GLib.get_monotonic_time() +
            this._settings.get_uint('revert-timeout') * 1e6;
        this._tickId ||= GLib.timeout_add(GLib.PRIORITY_DEFAULT, 100, () => {
            if (this.remaining === 0) {
                this._tickId = 0;
                this._deadline = 0;
                if (this._find(false)) // else nowhere to go: stay in Telex quietly
                    this.setTelex(false);
                this._onChanged();
                return GLib.SOURCE_REMOVE;
            }
            this._onChanged();
            return GLib.SOURCE_CONTINUE;
        });
    }

    _stopCountdown() {
        if (this._tickId)
            GLib.source_remove(this._tickId);
        this._tickId = 0;
        this._deadline = 0;
    }

    destroy() {
        this._stopCountdown();
        this._manager.disconnect(this._sourceId);
        this._manager = null;
        this._settings.disconnect(this._settingsId);
        Gio.DBus.session.signal_unsubscribe(this._keyId);
    }
}

const NKeyboardIndicator = GObject.registerClass(
class NKeyboardIndicator extends PanelMenu.Button {
    _init(extension, settings) {
        super._init(0.5, 'nKeyboard');
        this._icon = new St.DrawingArea({
            style_class: 'nkeyboard-icon',
            y_align: Clutter.ActorAlign.CENTER,
        });
        this._icon.connect('repaint', area => this._drawIcon(area));
        this.add_child(this._icon);

        this._statusItem = new PopupMenu.PopupMenuItem('', {reactive: false});
        this.menu.addMenuItem(this._statusItem);
        this.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());

        this._viSwitch = new PopupMenu.PopupSwitchMenuItem('Tiếng Việt (Telex)', false);
        this._viSwitch.connect('toggled', (_item, on) => this._switcher.setTelex(on));
        this.menu.addMenuItem(this._viSwitch);

        this._revertSwitch = new PopupMenu.PopupSwitchMenuItem('Tự về bàn phím thường', true);
        this._revertSwitch.connect('toggled', (_item, on) =>
            settings.set_boolean('auto-revert', on));
        this.menu.addMenuItem(this._revertSwitch);

        this._timeoutMenu = new PopupMenu.PopupSubMenuMenuItem('');
        this._timeoutItems = TIMEOUTS.map(sec => {
            const item = new PopupMenu.PopupMenuItem(`${sec} giây`);
            item.connect('activate', () => settings.set_uint('revert-timeout', sec));
            this._timeoutMenu.menu.addMenuItem(item);
            return [sec, item];
        });
        this.menu.addMenuItem(this._timeoutMenu);

        this.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        this.menu.addAction('Phím tắt…', () => extension.openPreferences());

        this._settings = settings;
        this._switcher = new SourceSwitcher(settings, () => this._sync());
        this._sync();
    }

    toggle() {
        this._switcher.toggle();
    }

    _sync() {
        // The switcher reports its first state from inside its constructor.
        if (!this._switcher)
            return;
        const {telex, remaining, current} = this._switcher;
        const timeout = this._settings.get_uint('revert-timeout');

        if (remaining > 0)
            this._statusItem.label.text =
                `Telex · về bàn phím thường sau ${Math.ceil(remaining)} giây`;
        else
            this._statusItem.label.text = telex ? 'Telex' : current?.displayName ?? '';

        this._viSwitch.setToggleState(telex);
        this._revertSwitch.setToggleState(this._settings.get_boolean('auto-revert'));
        this._timeoutMenu.label.text = `Thời gian chờ: ${timeout} giây`;
        const check = PopupMenu.Ornament.CHECK ?? PopupMenu.Ornament.DOT;
        for (const [sec, item] of this._timeoutItems)
            item.setOrnament(sec === timeout ? check : PopupMenu.Ornament.NONE);

        this._icon.queue_repaint();
    }

    /** Badge "VI" (filled) / layout name, e.g. "EN" (outlined) with a countdown bar under it. */
    _drawIcon(area) {
        const cr = area.get_context();
        const [w, h] = area.get_surface_size();
        const c = area.get_theme_node().get_foreground_color();
        const {telex, remaining, current} = this._switcher;

        const barH = 2, gap = 2;
        const bx = 1, by = 1, bw = w - 2, bh = h - 2 - barH - gap, r = 3;

        cr.setSourceRGBA(c.red / 255, c.green / 255, c.blue / 255, c.alpha / 255);
        cr.newSubPath();
        cr.arc(bx + bw - r, by + r, r, -Math.PI / 2, 0);
        cr.arc(bx + bw - r, by + bh - r, r, 0, Math.PI / 2);
        cr.arc(bx + r, by + bh - r, r, Math.PI / 2, Math.PI);
        cr.arc(bx + r, by + r, r, Math.PI, 1.5 * Math.PI);
        cr.closePath();
        if (telex) {
            cr.fill();
        } else {
            cr.setLineWidth(1.2);
            cr.stroke();
        }

        const label = telex ? 'VI' : (current?.shortName ?? '').slice(0, 2).toUpperCase();
        cr.selectFontFace('Sans', Cairo.FontSlant.NORMAL, Cairo.FontWeight.BOLD);
        cr.setFontSize(bh * 0.62);
        const ext = cr.textExtents(label);
        cr.moveTo(bx + (bw - ext.width) / 2 - ext.xBearing,
            by + (bh - ext.height) / 2 - ext.yBearing);
        if (telex)
            cr.setOperator(Cairo.Operator.CLEAR); // knock the text out of the badge
        cr.showText(label);
        cr.setOperator(Cairo.Operator.OVER);

        if (remaining > 0) {
            const timeout = this._settings.get_uint('revert-timeout');
            cr.rectangle(bx, h - barH, bw * Math.min(1, remaining / timeout), barH);
            cr.fill();
        }
        cr.$dispose();
    }

    destroy() {
        this._switcher.destroy();
        super.destroy();
    }
});

/** Same behaviour as WindowMover.moveToNextScreen() on macOS. */
function moveFocusedWindowToNextMonitor() {
    const win = global.display.get_focus_window();
    if (!win)
        return;
    const monitors = global.display.get_n_monitors();
    if (monitors < 2) {
        try {
            global.display.get_sound_player().play_from_theme('bell', 'nKeyboard', null);
        } catch {}
        return;
    }
    win.move_to_monitor((win.get_monitor() + 1) % monitors);
    if (win.can_maximize()) {
        try {
            win.maximize(Meta.MaximizeFlags.BOTH);
        } catch {
            win.maximize(); // GNOME 49+: no flags argument
        }
    }
}

export default class NKeyboardExtension extends Extension {
    enable() {
        this._settings = this.getSettings();
        this._indicator = new NKeyboardIndicator(this, this._settings);
        Main.panel.addToStatusArea(this.uuid, this._indicator);

        const modes = Shell.ActionMode.NORMAL | Shell.ActionMode.OVERVIEW;
        Main.wm.addKeybinding('toggle-vietnamese', this._settings,
            Meta.KeyBindingFlags.NONE, modes, () => this._indicator.toggle());
        Main.wm.addKeybinding('move-window-next-monitor', this._settings,
            Meta.KeyBindingFlags.NONE, Shell.ActionMode.NORMAL, moveFocusedWindowToNextMonitor);
    }

    disable() {
        Main.wm.removeKeybinding('toggle-vietnamese');
        Main.wm.removeKeybinding('move-window-next-monitor');
        this._indicator?.destroy();
        this._indicator = null;
        this._settings = null;
    }
}
