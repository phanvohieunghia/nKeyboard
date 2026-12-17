// Simulates typing through TelexSession the way an app would see it:
// committed text + whatever is still in preedit at the end.

#include <cstdio>
#include <string>

#include "telex_session.h"

namespace {

constexpr uint32_t kBackSpace = 0xff08;
constexpr uint32_t kReturn = 0xff0d;

int failures = 0;

/// `input` is typed key by key; '\b' = BackSpace, '\n' = Return.
std::string type(TelexSession& s, const std::string& input) {
    std::string screen;
    for (char c : input) {
        uint32_t key = c == '\b' ? kBackSpace : c == '\n' ? kReturn : static_cast<uint8_t>(c);
        KeyResult r = s.processKey(key, false);
        screen += r.commit;
        if (!r.consumed) {
            // The app handles the key itself.
            if (key == kBackSpace) {
                // Remove one UTF-8 character.
                while (!screen.empty() && (screen.back() & 0xc0) == 0x80) screen.pop_back();
                if (!screen.empty()) screen.pop_back();
            } else if (key == kReturn) {
                screen += '\n';
            } else {
                screen += c;
            }
        }
    }
    return screen + s.flush();
}

void expect(const std::string& input, const std::string& want) {
    TelexSession s;
    s.reset();
    std::string got = type(s, input);
    if (got != want) {
        std::printf("FAIL  %-28s got \"%s\" want \"%s\"\n", input.c_str(), got.c_str(),
                    want.c_str());
        failures++;
    } else {
        std::printf("ok    %-28s -> %s\n", input.c_str(), got.c_str());
    }
}

}  // namespace

int main() {
    expect("tieengs vieetj ", "tiếng việt ");
    expect("Vieetj Nam", "Việt Nam");
    expect("dduowcj khoong?", "được không?");
    expect("xin chaof cacs banj.", "xin chào các bạn.");
    expect("nguowif", "người");
    expect("hello world ", "hello world ");
    expect("windows ", "windows ");
    expect("chaof\b\b", "ch");
    expect("abc \b\bd", "abd");
    expect("vieetj\n", "việt\n");
    expect("ddaay laf 123", "đây là 123");
    expect("tooi yeeu", "tôi yêu");
    std::printf("%s\n", failures ? "FAILED" : "all passed");
    return failures ? 1 : 0;
}
