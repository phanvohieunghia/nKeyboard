#include "telex_session.h"

#include <algorithm>

#include "Engine.h"

// Globals required by the OpenKey engine (declared extern in Engine.h).
// Same values as the macOS build (nKeyboard/TelexEngine/TelexEngine.mm).
int vLanguage = 1;  // engine always "Vietnamese"; on/off is decided by the caller
int vInputType = vTelex;
int vFreeMark = 0;
int vCodeTable = 0;  // Unicode
int vSwitchKeyStatus = 0;
int vCheckSpelling = 1;
int vUseModernOrthography = 0;
int vQuickTelex = 0;
int vRestoreIfWrongSpelling = 1;
int vFixRecommendBrowser = 0;
int vUseMacro = 0;
int vUseMacroInEnglishMode = 0;
int vAutoCapsMacro = 0;
int vUseSmartSwitchKey = 0;
int vUpperCaseFirstChar = 0;
int vTempOffSpelling = 0;
int vAllowConsonantZFWJ = 0;
int vQuickStartConsonant = 0;
int vQuickEndConsonant = 0;
int vRememberCode = 0;
int vOtherLanguage = 0;
int vTempOffOpenKey = 0;

namespace {

// X11 keysyms (same values as IBUS_KEY_*), kept here so this file has no
// IBus dependency and can be unit-tested anywhere.
constexpr uint32_t XK_space = 0x0020;
constexpr uint32_t XK_BackSpace = 0xff08;
constexpr uint32_t XK_Tab = 0xff09;
constexpr uint32_t XK_Return = 0xff0d;
constexpr uint32_t XK_Escape = 0xff1b;
constexpr uint32_t XK_Left = 0xff51;
constexpr uint32_t XK_Up = 0xff52;
constexpr uint32_t XK_Right = 0xff53;
constexpr uint32_t XK_Down = 0xff54;
constexpr uint32_t XK_KP_Enter = 0xff8d;
constexpr uint32_t XK_ISO_Left_Tab = 0xfe20;

struct MappedKey {
    Uint16 code = 0;  // OpenKey (macOS) key code
    Uint8 caps = 0;   // 1: shifted character
    char16_t ch = 0;  // character the key types, 0 for control keys
};

bool mapKey(uint32_t keysym, MappedKey& m) {
    switch (keysym) {
        case XK_BackSpace: m.code = KEY_DELETE; return true;
        case XK_Return:
        case XK_KP_Enter: m.code = KEY_RETURN; return true;
        case XK_Tab:
        case XK_ISO_Left_Tab: m.code = KEY_TAB; return true;
        case XK_Escape: m.code = KEY_ESC; return true;
        case XK_Left: m.code = KEY_LEFT; return true;
        case XK_Right: m.code = KEY_RIGHT; return true;
        case XK_Up: m.code = KEY_UP; return true;
        case XK_Down: m.code = KEY_DOWN; return true;
        case XK_space:
            m.code = KEY_SPACE;
            m.ch = u' ';
            return true;
    }
    if (keysym >= 0x21 && keysym <= 0x7e) {  // printable ASCII
        auto it = _characterMap.find(keysym);
        if (it == _characterMap.end()) return false;
        m.code = it->second & CHAR_MASK;
        m.caps = (it->second & CAPS_MASK) ? 1 : 0;
        m.ch = static_cast<char16_t>(keysym);
        return true;
    }
    return false;
}

/// Engine output cell -> character (mirrors SendNewCharString on macOS).
char16_t engineChar(Uint32 c) {
    if (c & PURE_CHARACTER_MASK) return static_cast<char16_t>(c);
    if (!(c & CHAR_CODE_MASK)) return keyCodeToCharacter(c);
    return static_cast<char16_t>(c);  // Unicode code table
}

vKeyHookState* hook() {
    static vKeyHookState* state = static_cast<vKeyHookState*>(vKeyInit());
    return state;
}

/// Start a new word and forget earlier words (so Backspace can never make the
/// engine "restore" a word that is already committed).
void newEngineSession() { vKeyHandleEvent(vKeyEvent::Mouse, vKeyEventState::MouseDown, 0); }

}  // namespace

TelexSession::TelexSession() {
    hook();
    newEngineSession();
}

bool TelexSession::isModifierKey(uint32_t k) {
    return (k >= 0xffe1 && k <= 0xffee)     // Shift_L .. Hyper_R, Caps_Lock
           || (k >= 0xfe01 && k <= 0xfe13)  // ISO_Lock .. ISO_Level5_Lock
           || k == 0xff7e || k == 0xff7f    // Mode_switch, Num_Lock
           || k == 0xff14;                  // Scroll_Lock
}

std::string TelexSession::preeditUtf8() const { return utf16ToUtf8(word_); }

void TelexSession::reset() {
    word_.clear();
    newEngineSession();
}

std::string TelexSession::flush() {
    std::string s = utf16ToUtf8(word_);
    reset();
    return s;
}

KeyResult TelexSession::processKey(uint32_t keysym, bool otherModifiers) {
    KeyResult r;
    if (isModifierKey(keysym)) return r;

    MappedKey m;
    if (otherModifiers || !mapKey(keysym, m)) {
        // Shortcut or a key the engine does not know (Home, F1, ...): end the word.
        r.commit = flush();
        return r;
    }
    if (m.code == KEY_DELETE && word_.empty()) {
        reset();
        return r;  // let the app delete its own text
    }

    vKeyHookState* h = hook();
    vKeyHandleEvent(vKeyEvent::Keyboard, vKeyEventState::KeyDown, m.code, m.caps, false);
    const bool wordBreak = m.code == KEY_SPACE || h->extCode == 1;

    if (h->code == vWillProcess || h->code == vRestore || h->code == vRestoreAndStartNewSession) {
        size_t bs = h->backspaceCount < MAX_BUFF ? h->backspaceCount : 0;
        word_.erase(word_.size() - std::min(bs, word_.size()));
        for (int k = h->newCharCount - 1; k >= 0; k--) {
            if (char16_t c = engineChar(h->charData[k])) word_.push_back(c);
        }
        bool keyTyped = true;
        if (h->code != vWillProcess) {
            // Restore: the typed key itself follows the restored letters.
            if (m.ch)
                word_.push_back(m.ch);
            else
                keyTyped = false;  // Tab/Enter/arrow: let the app handle it
        }
        if (wordBreak || h->code == vRestoreAndStartNewSession) {
            r.commit = flush();
            r.consumed = keyTyped;
            return r;
        }
        r.consumed = true;
        return r;
    }

    // Engine did nothing: the key behaves as on a plain English layout.
    if (m.code == KEY_DELETE) {
        word_.pop_back();
        r.consumed = true;
        return r;
    }
    if (wordBreak) {
        if (m.ch) {
            word_.push_back(m.ch);
            r.consumed = true;
        }
        r.commit = flush();
        return r;
    }
    if (m.ch) {
        word_.push_back(m.ch);
        r.consumed = true;
        return r;
    }
    r.commit = flush();
    return r;
}

std::string utf16ToUtf8(const std::u16string& s) {
    std::string out;
    out.reserve(s.size() * 3);
    for (size_t i = 0; i < s.size(); i++) {
        uint32_t c = s[i];
        if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.size() && s[i + 1] >= 0xdc00 &&
            s[i + 1] <= 0xdfff) {
            c = 0x10000 + ((c - 0xd800) << 10) + (s[++i] - 0xdc00);
        }
        if (c < 0x80) {
            out += static_cast<char>(c);
        } else if (c < 0x800) {
            out += static_cast<char>(0xc0 | (c >> 6));
            out += static_cast<char>(0x80 | (c & 0x3f));
        } else if (c < 0x10000) {
            out += static_cast<char>(0xe0 | (c >> 12));
            out += static_cast<char>(0x80 | ((c >> 6) & 0x3f));
            out += static_cast<char>(0x80 | (c & 0x3f));
        } else {
            out += static_cast<char>(0xf0 | (c >> 18));
            out += static_cast<char>(0x80 | ((c >> 12) & 0x3f));
            out += static_cast<char>(0x80 | ((c >> 6) & 0x3f));
            out += static_cast<char>(0x80 | (c & 0x3f));
        }
    }
    return out;
}
