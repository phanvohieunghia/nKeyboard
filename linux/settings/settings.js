// nKeyboard settings window (application menu entry).
//
// Adds the input source; everything else (auto-revert, shortcuts) is the
// GSettings of the GNOME Shell extension, which does the switching.

import Adw from 'gi://Adw?version=1';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk?version=4.0';

import {shortcutRow} from '../gnome-shell/extensions/nkeyboard@nkeyboard/shortcuts.js';

const APP_ID = 'io.github.nkeyboard.Settings';
const ENGINE_NAME = 'io.github.nkeyboard.Engine';
const SHELL = {
    name: 'org.gnome.Shell',
    path: '/org/gnome/Shell',
    iface: 'org.gnome.Shell.Extensions',
};
const EXTENSION_UUID = 'nkeyboard@nkeyboard';
const EXTENSION_ACTIVE = 1;
const INPUT_SOURCE = ['ibus', 'nkeyboard'];
const DEFAULT_LAYOUT = ['xkb', 'us'];

const bus = Gio.DBus.session;

function call({name, path, iface}, method, params = null) {
    return new Promise((resolve, reject) => {
        bus.call(name, path, iface, method, params, null,
            Gio.DBusCallFlags.NO_AUTO_START, 3000, null, (conn, res) => {
                try {
                    resolve(conn.call_finish(res).recursiveUnpack());
                } catch (e) {
                    reject(e);
                }
            });
    });
}

class SettingsWindow {
    constructor(app) {
        this._updating = false;
        this._engineRunning = false;
        this._sources = new Gio.Settings({schema_id: 'org.gnome.desktop.input-sources'});

        this.window = new Adw.ApplicationWindow({
            application: app, title: 'nKeyboard', default_width: 520, default_height: 700,
        });
        this._toasts = new Adw.ToastOverlay();
        const page = new Adw.PreferencesPage();
        page.add(this._buildSetupGroup());
        page.add(this._buildExtensionGroup());
        this._toasts.set_child(page);
        const view = new Adw.ToolbarView();
        view.add_top_bar(new Adw.HeaderBar());
        view.set_content(this._toasts);
        this.window.set_content(view);

        this._sources.connect('changed::sources', () => this._syncSetup());
        Gio.bus_watch_name(Gio.BusType.SESSION, ENGINE_NAME, Gio.BusNameWatcherFlags.NONE,
            () => this._setEngineRunning(true), () => this._setEngineRunning(false));
        bus.signal_subscribe(SHELL.name, SHELL.iface, 'ExtensionStateChanged', SHELL.path, null,
            Gio.DBusSignalFlags.NONE, () => this._syncExtension());
        this._syncSetup();
        this._syncExtension();
    }

    _buildSetupGroup() {
        const group = new Adw.PreferencesGroup({title: 'Bộ gõ'});
        this._setupRow = new Adw.ActionRow();
        this._addButton = new Gtk.Button({
            label: 'Thêm', valign: Gtk.Align.CENTER, css_classes: ['suggested-action'],
        });
        this._addButton.connect('clicked', () => this._addMissingSources());
        this._setupRow.add_suffix(this._addButton);
        group.add(this._setupRow);
        return group;
    }

    _buildExtensionGroup() {
        const group = new Adw.PreferencesGroup({title: 'Chuyển bàn phím'});
        this._extensionRow = new Adw.SwitchRow({title: 'Tiện ích GNOME'});
        this._extensionRow.connect('notify::active', () => this._toggleExtension());
        group.add(this._extensionRow);

        const dir = Gio.File.new_for_uri(import.meta.url).get_parent().get_parent()
            .resolve_relative_path(`gnome-shell/extensions/${EXTENSION_UUID}/schemas`);
        const schema = Gio.SettingsSchemaSource.new_from_directory(
            dir.get_path(), Gio.SettingsSchemaSource.get_default(), false)
            .lookup('org.gnome.shell.extensions.nkeyboard', true);
        const settings = new Gio.Settings({settings_schema: schema});

        const revertRow = new Adw.SwitchRow({
            title: 'Tự về bàn phím thường', subtitle: 'Khi ngừng gõ một lúc',
        });
        settings.bind('auto-revert', revertRow, 'active', Gio.SettingsBindFlags.DEFAULT);
        const timeoutRow = new Adw.SpinRow({
            title: 'Thời gian chờ (giây)',
            adjustment: new Gtk.Adjustment({
                lower: 1, upper: 3600, step_increment: 1, page_increment: 10,
            }),
        });
        timeoutRow.value = settings.get_uint('revert-timeout');
        timeoutRow.connect('notify::value', () =>
            settings.set_uint('revert-timeout', timeoutRow.value));
        settings.connect('changed::revert-timeout', () =>
            (timeoutRow.value = settings.get_uint('revert-timeout')));

        this._extensionRows = [
            revertRow,
            timeoutRow,
            shortcutRow(this.window, settings, 'toggle-vietnamese',
                'Chuyển giữa Telex và bàn phím thường'),
            shortcutRow(this.window, settings, 'move-window-next-monitor',
                'Chuyển cửa sổ sang màn hình kế tiếp'),
        ];
        this._extensionRows.forEach(row => group.add(row));
        return group;
    }

    // ---------- input source ----------

    /** Sources still to add: Telex, and a normal layout to switch back to. */
    _missingSources() {
        const sources = this._sources.get_value('sources').deepUnpack();
        const missing = [];
        // An empty list means GNOME's default layout; it must be listed by name
        // once Telex is there.
        if (!sources.some(([type]) => type === 'xkb'))
            missing.push(DEFAULT_LAYOUT);
        if (!sources.some(([type, id]) => type === INPUT_SOURCE[0] && id === INPUT_SOURCE[1]))
            missing.push(INPUT_SOURCE);
        return missing;
    }

    _addMissingSources() {
        const sources = this._sources.get_value('sources').deepUnpack();
        this._sources.set_value('sources',
            new GLib.Variant('a(ss)', [...sources, ...this._missingSources()]));
    }

    _syncSetup() {
        const missing = this._missingSources();
        this._addButton.visible = missing.length > 0;
        if (missing.includes(INPUT_SOURCE)) {
            this._setupRow.title = 'Chưa thêm vào nguồn nhập';
            this._setupRow.subtitle = 'Bấm Thêm để dùng nKeyboard';
        } else if (missing.length > 0) {
            this._setupRow.title = 'Chưa có bàn phím thường';
            this._setupRow.subtitle = 'Bấm Thêm để có English (US) mà chuyển qua lại';
        } else if (this._engineRunning) {
            this._setupRow.title = 'Đã thêm';
            this._setupRow.subtitle = 'Chuyển qua lại bằng Super+Space hoặc phím tắt bên dưới';
        } else {
            this._setupRow.title = 'Đã thêm, bộ gõ chưa chạy';
            this._setupRow.subtitle =
                'Nhấn Super+Space để chọn nKeyboard. Nếu không gõ được, đăng xuất rồi đăng nhập lại.';
        }
    }

    _setEngineRunning(running) {
        this._engineRunning = running;
        this._syncSetup();
    }

    // ---------- GNOME Shell extension ----------

    async _syncExtension() {
        let info = {};
        try {
            [info] = await call(SHELL, 'GetExtensionInfo',
                new GLib.Variant('(s)', [EXTENSION_UUID]));
        } catch {}
        const known = 'state' in info;
        const active = info.state === EXTENSION_ACTIVE;
        this._updating = true;
        this._extensionRow.active = active;
        this._updating = false;
        this._extensionRow.sensitive = known;
        this._extensionRow.subtitle = known
            ? 'Cần bật để dùng phím tắt, tự về bàn phím thường và icon'
            : 'GNOME chưa nhận tiện ích. Đăng xuất rồi đăng nhập lại.';
        this._extensionRows.forEach(row => (row.sensitive = active));
    }

    async _toggleExtension() {
        if (this._updating)
            return;
        const method = this._extensionRow.active ? 'EnableExtension' : 'DisableExtension';
        try {
            const [ok] = await call(SHELL, method, new GLib.Variant('(s)', [EXTENSION_UUID]));
            if (!ok)
                throw new Error('GNOME Shell từ chối');
        } catch (e) {
            this._toast(`Không đổi được tiện ích: ${e.message}`);
            this._syncExtension();
        }
    }

    _toast(title) {
        this._toasts.add_toast(new Adw.Toast({title, use_markup: false}));
    }
}

const app = new Adw.Application({application_id: APP_ID});
app.connect('activate', () => {
    (app.active_window ?? new SettingsWindow(app).window).present();
});
app.run([]);
