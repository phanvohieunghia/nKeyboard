//
//  TelexEngine.mm
//  nKeyboard
//
//  Minimal port of OpenKey's macOS hook (OpenKey.mm), reduced to
//  Telex + Unicode output. No macro, no VNI, no smart-switch.
//

#import <Cocoa/Cocoa.h>
#import "TelexEngine.h"
#include "Engine.h"

// Globals required by the engine (declared extern in Engine.h).
int vLanguage = 1;  // engine always "Vietnamese"; on/off is decided in Swift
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

#define OTHER_CONTROL_KEY                                                                  \
    ((_flag & kCGEventFlagMaskCommand) || (_flag & kCGEventFlagMaskControl) ||             \
     (_flag & kCGEventFlagMaskAlternate) || (_flag & kCGEventFlagMaskSecondaryFn) ||       \
     (_flag & kCGEventFlagMaskNumericPad) || (_flag & kCGEventFlagMaskHelp))

#define MAX_UNICODE_STRING 20

static CGEventSourceRef myEventSource = NULL;
static vKeyHookState* pData = NULL;
static CGEventRef eventBackSpaceDown;
static CGEventRef eventBackSpaceUp;

static CGEventTapProxy _proxy;
static CGKeyCode _keycode;
static CGEventFlags _flag;
static UniChar _newChar;
static Uint16 _newCharString[MAX_UNICODE_STRING];
static Uint16 _newCharSize;
static bool _willContinuteSending = false;
static bool _willSendControlKey = false;
static int _i, _j, _k;
static Uint32 _tempChar;

void TelexEngineSetup(void) {
    if (myEventSource != NULL) return;
    myEventSource = CGEventSourceCreate(kCGEventSourceStatePrivate);
    pData = (vKeyHookState*)vKeyInit();
    eventBackSpaceDown = CGEventCreateKeyboardEvent(myEventSource, KEY_DELETE, true);
    eventBackSpaceUp = CGEventCreateKeyboardEvent(myEventSource, KEY_DELETE, false);
}

void TelexEngineNewSession(void) {
    if (pData == NULL) return;
    vKeyHandleEvent(vKeyEvent::Mouse, vKeyEventState::MouseDown, 0);
}

static void SendBackspace(void) {
    CGEventTapPostEvent(_proxy, eventBackSpaceDown);
    CGEventTapPostEvent(_proxy, eventBackSpaceUp);
}

static void SendKeyCode(Uint32 data) {
    _newChar = (Uint16)data;
    CGEventRef down, up;
    if (!(data & CHAR_CODE_MASK)) {
        down = CGEventCreateKeyboardEvent(myEventSource, _newChar, true);
        up = CGEventCreateKeyboardEvent(myEventSource, _newChar, false);
        CGEventFlags flag = CGEventGetFlags(down);
        if (data & CAPS_MASK) {
            flag |= kCGEventFlagMaskShift;
        } else {
            flag &= ~kCGEventFlagMaskShift;
        }
        flag |= kCGEventFlagMaskNonCoalesced;
        CGEventSetFlags(down, flag);
        CGEventSetFlags(up, flag);
    } else {  // Unicode character
        down = CGEventCreateKeyboardEvent(myEventSource, 0, true);
        up = CGEventCreateKeyboardEvent(myEventSource, 0, false);
        CGEventKeyboardSetUnicodeString(down, 1, &_newChar);
        CGEventKeyboardSetUnicodeString(up, 1, &_newChar);
    }
    CGEventTapPostEvent(_proxy, down);
    CGEventTapPostEvent(_proxy, up);
    CFRelease(down);
    CFRelease(up);
}

static void SendNewCharString(const Uint16 offset = 0) {
    _j = 0;
    _newCharSize = pData->newCharCount;
    _willContinuteSending = false;
    _willSendControlKey = false;

    if (_newCharSize > 0) {
        for (_k = pData->newCharCount - 1 - offset; _k >= 0; _k--) {
            if (_j >= 16) {
                _willContinuteSending = true;
                break;
            }
            _tempChar = pData->charData[_k];
            if (_tempChar & PURE_CHARACTER_MASK) {
                _newCharString[_j++] = (Uint16)_tempChar;
            } else if (!(_tempChar & CHAR_CODE_MASK)) {
                _newCharString[_j++] = keyCodeToCharacter(_tempChar);
            } else {  // Unicode (vCodeTable == 0)
                _newCharString[_j++] = (Uint16)_tempChar;
            }
        }
    }

    if (!_willContinuteSending &&
        (pData->code == vRestore || pData->code == vRestoreAndStartNewSession)) {
        if (keyCodeToCharacter(_keycode) != 0) {
            _newCharSize++;
            _newCharString[_j++] = keyCodeToCharacter(
                _keycode | ((_flag & kCGEventFlagMaskAlphaShift) || (_flag & kCGEventFlagMaskShift)
                                ? CAPS_MASK
                                : 0));
        } else {
            _willSendControlKey = true;
        }
    }
    if (!_willContinuteSending && pData->code == vRestoreAndStartNewSession) {
        startNewSession();
    }

    CGEventRef down = CGEventCreateKeyboardEvent(myEventSource, 0, true);
    CGEventRef up = CGEventCreateKeyboardEvent(myEventSource, 0, false);
    CGEventKeyboardSetUnicodeString(down, _willContinuteSending ? 16 : _newCharSize - offset,
                                    _newCharString);
    CGEventKeyboardSetUnicodeString(up, _willContinuteSending ? 16 : _newCharSize - offset,
                                    _newCharString);
    CGEventTapPostEvent(_proxy, down);
    CGEventTapPostEvent(_proxy, up);
    CFRelease(down);
    CFRelease(up);

    if (_willContinuteSending) {
        SendNewCharString(16);
    }
    // Invalid word ended by a control key (TAB, arrow,...): re-send that key.
    if (_willSendControlKey) {
        SendKeyCode(_keycode);
    }
}

bool TelexEngineHandleKeyDown(CGEventTapProxy proxy, CGEventRef event) {
    if (pData == NULL) return false;
    // Ignore events we posted ourselves.
    if (CGEventGetIntegerValueField(event, kCGEventSourceStateID) ==
        CGEventSourceGetSourceStateID(myEventSource)) {
        return false;
    }

    _proxy = proxy;
    _flag = CGEventGetFlags(event);
    _keycode = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);

    vKeyHandleEvent(
        vKeyEvent::Keyboard, vKeyEventState::KeyDown, _keycode,
        _flag & kCGEventFlagMaskShift ? 1 : (_flag & kCGEventFlagMaskAlphaShift ? 2 : 0),
        OTHER_CONTROL_KEY);

    if (pData->code == vDoNothing) {
        return false;
    }
    if (pData->code == vWillProcess || pData->code == vRestore ||
        pData->code == vRestoreAndStartNewSession) {
        if (pData->backspaceCount > 0 && pData->backspaceCount < MAX_BUFF) {
            for (_i = 0; _i < pData->backspaceCount; _i++) {
                SendBackspace();
            }
        }
        SendNewCharString();
        return true;
    }
    return false;
}
