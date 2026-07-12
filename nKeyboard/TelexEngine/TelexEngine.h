//
//  TelexEngine.h
//  nKeyboard
//
//  C interface over the OpenKey Vietnamese engine (Telex, Unicode only).
//

#ifndef TelexEngine_h
#define TelexEngine_h

#include <stdbool.h>
#include <CoreGraphics/CoreGraphics.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Initialize the engine. Call once before any other call.
void TelexEngineSetup(void);

/// Reset the current typing word (call on mouse click / focus change / toggle).
void TelexEngineNewSession(void);

/// Process a key-down CGEvent. Returns true when the event was consumed
/// (the engine posted replacement events through the tap proxy itself).
bool TelexEngineHandleKeyDown(CGEventTapProxy proxy, CGEventRef event);

#ifdef __cplusplus
}
#endif

#endif /* TelexEngine_h */
