// Shortcut settings (Linux counterpart of HotkeyRecorderView).

import Adw from 'gi://Adw';
import Gdk from 'gi://Gdk';
import Gtk from 'gi://Gtk';

import {ExtensionPreferences} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';

export default class NKeyboardPreferences extends ExtensionPreferences {
    fillPreferencesWindow(window) {
        const settings = this.getSettings();
        const page = new Adw.PreferencesPage();
        const group = new Adw.PreferencesGroup({
            title: 'Phím tắt',
            description: 'Bấm vào một dòng rồi nhấn tổ hợp phím mới.',
        });
        group.add(shortcutRow(window, settings, 'toggle-vietnamese', 'Bật/tắt tiếng Việt (Telex)'));
        group.add(shortcutRow(window, settings, 'move-window-next-monitor',
            'Chuyển cửa sổ sang màn hình kế tiếp'));
        page.add(group);
        window.add(page);
    }
}

function shortcutRow(window, settings, key, title) {
    const row = new Adw.ActionRow({title, activatable: true});
    const label = new Gtk.ShortcutLabel({
        disabled_text: 'Chưa đặt',
        valign: Gtk.Align.CENTER,
    });
    const update = () => {
        label.accelerator = settings.get_strv(key)[0] ?? '';
    };
    update();
    settings.connect(`changed::${key}`, update);

    const clear = new Gtk.Button({
        icon_name: 'edit-clear-symbolic',
        tooltip_text: 'Xoá phím tắt',
        valign: Gtk.Align.CENTER,
        has_frame: false,
    });
    clear.connect('clicked', () => settings.set_strv(key, []));

    row.add_suffix(label);
    row.add_suffix(clear);
    row.connect('activated', () => recordShortcut(window, title, accel =>
        settings.set_strv(key, accel ? [accel] : [])));
    return row;
}

function recordShortcut(parent, title, onDone) {
    const dialog = new Adw.Window({
        modal: true,
        transient_for: parent,
        default_width: 380,
        default_height: 220,
        title,
    });
    const view = new Adw.ToolbarView();
    view.add_top_bar(new Adw.HeaderBar());
    view.set_content(new Adw.StatusPage({
        icon_name: 'preferences-desktop-keyboard-shortcuts-symbolic',
        title: 'Nhấn tổ hợp phím mới',
        description: 'Esc để huỷ · Backspace để xoá',
    }));
    dialog.set_content(view);

    const controller = new Gtk.EventControllerKey();
    controller.connect('key-pressed', (_ctl, keyval, _keycode, state) => {
        const mods = state & Gtk.accelerator_get_default_mod_mask() & ~Gdk.ModifierType.LOCK_MASK;
        if (!mods && keyval === Gdk.KEY_Escape) {
            dialog.close();
            return Gdk.EVENT_STOP;
        }
        if (!mods && keyval === Gdk.KEY_BackSpace) {
            onDone(null);
            dialog.close();
            return Gdk.EVENT_STOP;
        }
        const isFunctionKey = keyval >= Gdk.KEY_F1 && keyval <= Gdk.KEY_F35;
        // Plain keys would block typing; modifiers alone are not a shortcut yet.
        if ((!mods && !isFunctionKey) || !Gtk.accelerator_valid(keyval, mods))
            return Gdk.EVENT_STOP;
        onDone(Gtk.accelerator_name(Gdk.keyval_to_lower(keyval), mods));
        dialog.close();
        return Gdk.EVENT_STOP;
    });
    dialog.add_controller(controller);
    dialog.present();
}
