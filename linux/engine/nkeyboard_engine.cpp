// ibus-engine-nkeyboard: IBus input method running the OpenKey Telex engine.
//
// Always types Telex: "English" is simply another input source (a normal
// keyboard layout), and switching between the two is the desktop's job. The
// GNOME Shell extension does it for the hotkey and the auto-revert, helped by
// a small D-Bus service on the session bus (io.github.nkeyboard.Engine):
//   - signal KeyTyped: a key was typed in Telex, restart the revert countdown
//   - method Flush: commit the composing word, called right before switching

#include <ibus.h>

#include <cstring>
#include <string>

#include "telex_session.h"

#ifndef NKEYBOARD_VERSION
#define NKEYBOARD_VERSION "dev"
#endif

#define NK_TYPE_ENGINE (nk_engine_get_type())

struct NkEngine {
    IBusEngine parent;
};
struct NkEngineClass {
    IBusEngineClass parent;
};

G_DEFINE_TYPE(NkEngine, nk_engine, IBUS_TYPE_ENGINE)

namespace {

constexpr const char* kBusName = "io.github.nkeyboard.Engine";
constexpr const char* kObjectPath = "/io/github/nkeyboard/Engine";
constexpr const char* kInterface = "io.github.nkeyboard.Engine";
constexpr const char* kIntrospection = R"XML(
<node>
  <interface name="io.github.nkeyboard.Engine">
    <method name="Flush"/>
    <signal name="KeyTyped"/>
  </interface>
</node>)XML";

TelexSession* session = nullptr;
IBusEngine* focused = nullptr;
bool passwordField = false;           // focused field is a password/PIN: never compose
GDBusConnection* dbus = nullptr;      // session bus
GDBusConnection* ibusConn = nullptr;  // private IBus bus

void showPreedit(IBusEngine* e) {
    std::string text = session->preeditUtf8();
    if (text.empty()) {
        ibus_engine_update_preedit_text(e, ibus_text_new_from_static_string(""), 0, FALSE);
        return;
    }
    IBusText* t = ibus_text_new_from_string(text.c_str());
    guint len = g_utf8_strlen(text.c_str(), -1);
    // No underline: looks like the macOS build where text is typed in place.
    ibus_text_append_attribute(t, IBUS_ATTR_TYPE_UNDERLINE, IBUS_ATTR_UNDERLINE_NONE, 0, len);
    // COMMIT mode: on focus-out / reset IBus commits the word for us.
    ibus_engine_update_preedit_text_with_mode(e, t, len, TRUE, IBUS_ENGINE_PREEDIT_COMMIT);
}

void commit(IBusEngine* e, const std::string& text) {
    if (text.empty()) return;
    ibus_engine_update_preedit_text(e, ibus_text_new_from_static_string(""), 0, FALSE);
    ibus_engine_commit_text(e, ibus_text_new_from_string(text.c_str()));
}

/// Commit the composing word into the focused app. GNOME drops the preedit when
/// the input source changes, so the word must be committed before switching.
void flushFocused() {
    std::string word = session->flush();
    if (!focused) return;
    commit(focused, word);
    showPreedit(focused);
    // The caller switches as soon as we reply: get the commit out first.
    g_dbus_connection_flush_sync(ibusConn, nullptr, nullptr);
}

void emitKeyTyped() {
    if (!dbus) return;
    g_dbus_connection_emit_signal(dbus, nullptr, kObjectPath, kInterface, "KeyTyped", nullptr,
                                  nullptr);
}

// ---------- D-Bus service ----------

void onMethodCall(GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar* method,
                  GVariant*, GDBusMethodInvocation* invocation, gpointer) {
    if (!strcmp(method, "Flush")) flushFocused();
    g_dbus_method_invocation_return_value(invocation, nullptr);
}

void onBusAcquired(GDBusConnection* connection, const gchar*, gpointer) {
    static const GDBusInterfaceVTable vtable = {onMethodCall, nullptr, nullptr, {}};
    GDBusNodeInfo* info = g_dbus_node_info_new_for_xml(kIntrospection, nullptr);
    GError* err = nullptr;
    g_dbus_connection_register_object(connection, kObjectPath, info->interfaces[0], &vtable,
                                      nullptr, nullptr, &err);
    if (err) {
        g_warning("nkeyboard: cannot export D-Bus object: %s", err->message);
        g_error_free(err);
    } else {
        dbus = connection;
    }
    g_dbus_node_info_unref(info);
}

// ---------- IBusEngine ----------

gboolean nkProcessKeyEvent(IBusEngine* e, guint keyval, guint, guint state) {
    if (state & IBUS_RELEASE_MASK) return FALSE;
    if (TelexSession::isModifierKey(keyval)) return FALSE;
    if (passwordField) return FALSE;

    const guint shortcutMods = IBUS_CONTROL_MASK | IBUS_MOD1_MASK | IBUS_MOD4_MASK |
                               IBUS_SUPER_MASK | IBUS_HYPER_MASK | IBUS_META_MASK;
    KeyResult r = session->processKey(keyval, (state & shortcutMods) != 0);
    commit(e, r.commit);
    showPreedit(e);

    emitKeyTyped();
    return r.consumed;
}

void nkFocusIn(IBusEngine* e) {
    focused = e;
    session->reset();
    IBUS_ENGINE_CLASS(nk_engine_parent_class)->focus_in(e);
}

void nkSetContentType(IBusEngine*, guint purpose, guint) {
    passwordField =
        purpose == IBUS_INPUT_PURPOSE_PASSWORD || purpose == IBUS_INPUT_PURPOSE_PIN;
}

void nkFocusOut(IBusEngine* e) {
    // IBus already committed the preedit (PREEDIT_COMMIT mode).
    session->reset();
    if (focused == e) focused = nullptr;
    IBUS_ENGINE_CLASS(nk_engine_parent_class)->focus_out(e);
}

void nkReset(IBusEngine* e) {
    // Caret moved (click, arrow in another view...): start a new word.
    session->reset();
    IBUS_ENGINE_CLASS(nk_engine_parent_class)->reset(e);
}

void nkDisable(IBusEngine* e) {
    session->reset();
    IBUS_ENGINE_CLASS(nk_engine_parent_class)->disable(e);
}

void nkDestroy(IBusObject* obj) {
    if (focused == IBUS_ENGINE(obj)) focused = nullptr;
    IBUS_OBJECT_CLASS(nk_engine_parent_class)->destroy(obj);
}

void onIbusDisconnected(IBusBus*, gpointer) { ibus_quit(); }

}  // namespace

static void nk_engine_class_init(NkEngineClass* klass) {
    IBusObjectClass* objectClass = IBUS_OBJECT_CLASS(klass);
    IBusEngineClass* engineClass = IBUS_ENGINE_CLASS(klass);
    objectClass->destroy = nkDestroy;
    engineClass->process_key_event = nkProcessKeyEvent;
    engineClass->focus_in = nkFocusIn;
    engineClass->focus_out = nkFocusOut;
    engineClass->reset = nkReset;
    engineClass->disable = nkDisable;
    engineClass->set_content_type = nkSetContentType;
}

static void nk_engine_init(NkEngine*) {}

int main(int argc, char** argv) {
    ibus_init();
    session = new TelexSession();

    IBusBus* bus = ibus_bus_new();
    if (!ibus_bus_is_connected(bus)) {
        g_printerr("nkeyboard: cannot connect to IBus\n");
        return 1;
    }
    g_signal_connect(bus, "disconnected", G_CALLBACK(onIbusDisconnected), nullptr);

    ibusConn = ibus_bus_get_connection(bus);
    IBusFactory* factory = ibus_factory_new(ibusConn);
    ibus_factory_add_engine(factory, "nkeyboard", NK_TYPE_ENGINE);

    if (argc > 1 && !strcmp(argv[1], "--ibus")) {
        // Started by ibus-daemon from the installed component file.
        ibus_bus_request_name(bus, "org.freedesktop.IBus.nKeyboard", 0);
    } else {
        // Started by hand (development): register the component ourselves.
        IBusComponent* component =
            ibus_component_new("org.freedesktop.IBus.nKeyboard", "nKeyboard", NKEYBOARD_VERSION,
                               "GPL-3.0", "nKeyboard", "", "", "nkeyboard");
        ibus_component_add_engine(
            component, ibus_engine_desc_new("nkeyboard", "Vietnamese (nKeyboard Telex)",
                                            "Telex (OpenKey engine)", "vi", "GPL-3.0",
                                            "nKeyboard", "input-keyboard", "us"));
        ibus_bus_register_component(bus, component);
    }

    g_bus_own_name(G_BUS_TYPE_SESSION, kBusName,
                   GBusNameOwnerFlags(G_BUS_NAME_OWNER_FLAGS_ALLOW_REPLACEMENT |
                                      G_BUS_NAME_OWNER_FLAGS_REPLACE),
                   onBusAcquired, nullptr, nullptr, nullptr, nullptr);

    ibus_main();
    return 0;
}
