// Platform-neutral wrapper over the OpenKey Telex engine for Linux.
//
// The current word is kept as preedit text (shown inline, committed on a word
// break) instead of the macOS approach of posting backspaces: on Wayland an
// input method cannot synthesize key events, it can only set preedit/commit.
//
// The OpenKey engine keeps global state, so only one TelexSession may exist.

#pragma once

#include <cstdint>
#include <string>

struct KeyResult {
    bool consumed = false;  // true: swallow the key, the app must not see it
    std::string commit;     // UTF-8 text to commit before the preedit update
};

class TelexSession {
   public:
    TelexSession();

    /// Feed one key press. `keysym` is an X11/IBus keysym; `otherModifiers`
    /// is true while Ctrl, Alt or Super is held.
    KeyResult processKey(uint32_t keysym, bool otherModifiers);

    /// Current composing word (UTF-8), to be shown as preedit.
    std::string preeditUtf8() const;

    /// Return the composing word and start a new one.
    std::string flush();

    /// Drop the composing word without returning it.
    void reset();

    /// Shift, Ctrl, Caps Lock... pressed alone.
    static bool isModifierKey(uint32_t keysym);

   private:
    std::u16string word_;
};

std::string utf16ToUtf8(const std::u16string& s);
