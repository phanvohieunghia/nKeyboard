// Extension preferences: shortcuts only, typing options live in the panel menu.

import Adw from 'gi://Adw';

import {ExtensionPreferences} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';

import {shortcutRow} from './shortcuts.js';

export default class NKeyboardPreferences extends ExtensionPreferences {
    fillPreferencesWindow(window) {
        const settings = this.getSettings();
        const page = new Adw.PreferencesPage();
        const group = new Adw.PreferencesGroup({
            title: 'Phím tắt',
            description: 'Bấm vào một dòng rồi nhấn tổ hợp phím mới.',
        });
        group.add(shortcutRow(window, settings, 'toggle-vietnamese', 'Chuyển giữa Telex và bàn phím thường'));
        group.add(shortcutRow(window, settings, 'move-window-next-monitor',
            'Chuyển cửa sổ sang màn hình kế tiếp'));
        page.add(group);
        window.add(page);
    }
}
