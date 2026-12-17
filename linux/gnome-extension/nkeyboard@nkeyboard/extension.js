// nKeyboard for GNOME Shell (45+).
//
// Talks to the IBus engine (ibus-engine-nkeyboard) over D-Bus and provides
// what the macOS menu bar app does: status icon with revert countdown,
// settings menu, Telex hotkey and "move window to next screen" hotkey.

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
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

const BUS_NAME = 'io.github.nkeyboard.Engine';
const OBJECT_PATH = '/io/github/nkeyboard/Engine';
const INTERFACE = 'io.github.nkeyboard.Engine';
const TIMEOUTS = [5, 10, 15, 30, 60];

const NKeyboardIndicator = GObject.registerClass(
class NKeyboardIndicator extends PanelMenu.Button {
    _init(extension) {
        super._init(0.5, 'nKeyboard');
        this._extension = extension;
        this._state = {connected: false, vietnamese: false, autoRevert: true, timeout: 10, deadline: 0};
        this._tickId = 0;
        this._destroyed = false;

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
        this._viSwitch.connect('toggled', (_item, on) =>
            this._call('SetVietnamese', new GLib.Variant('(b)', [on])));
        this.menu.addMenuItem(this._viSwitch);

        this._revertSwitch = new PopupMenu.PopupSwitchMenuItem('Tự chuyển về English', true);
        this._revertSwitch.connect('toggled', (_item, on) =>
            this._call('SetAutoRevert', new GLib.Variant('(b)', [on])));
        this.menu.addMenuItem(this._revertSwitch);

        this._timeoutMenu = new PopupMenu.PopupSubMenuMenuItem('');
        this._timeoutItems = TIMEOUTS.map(sec => {
            const item = new PopupMenu.PopupMenuItem(`${sec} giây`);
            item.connect('activate', () =>
                this._call('SetTimeout', new GLib.Variant('(u)', [sec])));
            this._timeoutMenu.menu.addMenuItem(item);
            return [sec, item];
        });
        this.menu.addMenuItem(this._timeoutMenu);

        this.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        this.menu.addAction('Phím tắt…', () => this._extension.openPreferences());

        this._signalId = Gio.DBus.session.signal_subscribe(
            BUS_NAME, INTERFACE, 'StateChanged', OBJECT_PATH, null,
            Gio.DBusSignalFlags.NONE,
            (_conn, _sender, _path, _iface, _signal, params) => this._setState(params));
        this._watchId = Gio.bus_watch_name(
            Gio.BusType.SESSION, BUS_NAME, Gio.BusNameWatcherFlags.NONE,
            () => this._fetchState(),
            () => this._setDisconnected());

        this._sync();
    }

    toggle() {
        if (this._state.connected) {
            this._call('Toggle');
        } else {
            Main.notify('nKeyboard',
                'Bộ gõ chưa chạy. Thêm nguồn nhập "Vietnamese (nKeyboard Telex)" ' +
                'trong Settings → Keyboard → Input Sources.');
        }
    }

    _call(method, params = null) {
        Gio.DBus.session.call(
            BUS_NAME, OBJECT_PATH, INTERFACE, method, params, null,
            Gio.DBusCallFlags.NO_AUTO_START, -1, null,
            (conn, res) => {
                try {
                    conn.call_finish(res);
                } catch (e) {
                    console.warn(`nKeyboard: ${method} failed: ${e.message}`);
                }
            });
    }

    _fetchState() {
        Gio.DBus.session.call(
            BUS_NAME, OBJECT_PATH, INTERFACE, 'GetState', null,
            new GLib.VariantType('(bbux)'), Gio.DBusCallFlags.NO_AUTO_START, -1, null,
            (conn, res) => {
                try {
                    this._setState(conn.call_finish(res));
                } catch {
                    this._setDisconnected();
                }
            });
    }

    _setState(variant) {
        if (this._destroyed)
            return;
        const [vietnamese, autoRevert, timeout, deadline] = variant.deepUnpack();
        Object.assign(this._state, {
            connected: true, vietnamese, autoRevert, timeout, deadline: Number(deadline),
        });
        this._sync();
    }

    _setDisconnected() {
        if (this._destroyed)
            return;
        Object.assign(this._state, {connected: false, vietnamese: false, deadline: 0});
        this._sync();
    }

    /** Seconds left before the engine switches back to English (0 = none). */
    _remaining() {
        const s = this._state;
        if (!s.connected || !s.vietnamese || !s.deadline)
            return 0;
        return Math.max(0, (s.deadline - GLib.get_real_time()) / 1e6);
    }

    _sync() {
        const s = this._state;
        const remaining = this._remaining();

        if (!s.connected)
            this._statusItem.label.text = 'Bộ gõ nKeyboard chưa chạy';
        else if (remaining > 0)
            this._statusItem.label.text = `Tiếng Việt · về English sau ${Math.ceil(remaining)} giây`;
        else
            this._statusItem.label.text = s.vietnamese ? 'Tiếng Việt' : 'English';

        this._viSwitch.setToggleState(s.vietnamese);
        this._revertSwitch.setToggleState(s.autoRevert);
        this._timeoutMenu.label.text = `Thời gian chờ: ${s.timeout} giây`;
        for (const item of [this._viSwitch, this._revertSwitch, this._timeoutMenu])
            item.setSensitive(s.connected);
        const check = PopupMenu.Ornament.CHECK ?? PopupMenu.Ornament.DOT;
        for (const [sec, item] of this._timeoutItems)
            item.setOrnament(sec === s.timeout ? check : PopupMenu.Ornament.NONE);

        this._icon.queue_repaint();

        if (remaining > 0 && !this._tickId) {
            this._tickId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 100, () => {
                const running = this._remaining() > 0;
                if (!running)
                    this._tickId = 0;
                this._sync();
                return running ? GLib.SOURCE_CONTINUE : GLib.SOURCE_REMOVE;
            });
        }
    }

    /** Badge "VI" (filled) / "EN" (outlined) with a countdown bar under it. */
    _drawIcon(area) {
        const cr = area.get_context();
        const [w, h] = area.get_surface_size();
        const c = area.get_theme_node().get_foreground_color();
        const s = this._state;
        const alpha = (c.alpha / 255) * (s.connected ? 1 : 0.4);

        const barH = 2, gap = 2;
        const bx = 1, by = 1, bw = w - 2, bh = h - 2 - barH - gap, r = 3;

        cr.setSourceRGBA(c.red / 255, c.green / 255, c.blue / 255, alpha);
        cr.newSubPath();
        cr.arc(bx + bw - r, by + r, r, -Math.PI / 2, 0);
        cr.arc(bx + bw - r, by + bh - r, r, 0, Math.PI / 2);
        cr.arc(bx + r, by + bh - r, r, Math.PI / 2, Math.PI);
        cr.arc(bx + r, by + r, r, Math.PI, 1.5 * Math.PI);
        cr.closePath();
        if (s.vietnamese) {
            cr.fill();
        } else {
            cr.setLineWidth(1.2);
            cr.stroke();
        }

        const label = s.vietnamese ? 'VI' : 'EN';
        cr.selectFontFace('Sans', Cairo.FontSlant.NORMAL, Cairo.FontWeight.BOLD);
        cr.setFontSize(bh * 0.62);
        const ext = cr.textExtents(label);
        cr.moveTo(bx + (bw - ext.width) / 2 - ext.xBearing,
            by + (bh - ext.height) / 2 - ext.yBearing);
        if (s.vietnamese)
            cr.setOperator(Cairo.Operator.CLEAR); // knock the text out of the badge
        cr.showText(label);
        cr.setOperator(Cairo.Operator.OVER);

        const remaining = this._remaining();
        if (remaining > 0) {
            cr.rectangle(bx, h - barH, bw * Math.min(1, remaining / (s.timeout || 1)), barH);
            cr.fill();
        }
        cr.$dispose();
    }

    destroy() {
        this._destroyed = true;
        if (this._tickId)
            GLib.source_remove(this._tickId);
        this._tickId = 0;
        Gio.DBus.session.signal_unsubscribe(this._signalId);
        Gio.bus_unwatch_name(this._watchId);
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
        this._indicator = new NKeyboardIndicator(this);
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
