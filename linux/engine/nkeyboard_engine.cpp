// ibus-engine-nkeyboard: IBus input method running the OpenKey Telex engine.
//
// Linux counterpart of InputSourceManager + TelexEngine.mm:
//   - Vietnamese / English mode inside the engine (English = keys pass through)
//   - auto-revert to English after `timeout` seconds without typing
//   - D-Bus service io.github.nkeyboard.Engine on the session bus, used by the
//     GNOME Shell extension (panel icon, hotkeys, settings)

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
    <method name="Toggle"/>
    <method name="SetVietnamese"><arg name="on" type="b" direction="in"/></method>
    <method name="SetAutoRevert"><arg name="on" type="b" direction="in"/></method>
    <method name="SetTimeout"><arg name="seconds" type="u" direction="in"/></method>
    <method name="GetState">
      <arg name="vietnamese" type="b" direction="out"/>
      <arg name="autoRevert" type="b" direction="out"/>
      <arg name="timeout" type="u" direction="out"/>
      <arg name="revertDeadline" type="x" direction="out"/>
    </method>
    <signal name="StateChanged">
      <arg name="vietnamese" type="b"/>
      <arg name="autoRevert" type="b"/>
      <arg name="timeout" type="u"/>
      <arg name="revertDeadline" type="x"/>
    </signal>
  </interface>
</node>)XML";

struct State {
    bool vietnamese = true;  // picking this input source means "type Vietnamese"
    bool autoRevert = true;
    guint timeoutSec = 10;
    guint revertSource = 0;
    gint64 deadline = 0;  // g_get_real_time() µs when English comes back, 0 = none
} S;

TelexSession* session = nullptr;
IBusEngine* focused = nullptr;
bool passwordField = false;       // focused field is a password/PIN: never compose
IBusProperty* modeProp = nullptr;  // VI/EN switch in the desktop's own input menu
GDBusConnection* dbus = nullptr;

// ---------- config (~/.config/nkeyboard/engine.ini) ----------

std::string configPath() {
    return std::string(g_get_user_config_dir()) + "/nkeyboard/engine.ini";
}

void loadConfig() {
    GKeyFile* kf = g_key_file_new();
    if (g_key_file_load_from_file(kf, configPath().c_str(), G_KEY_FILE_NONE, nullptr)) {
        GError* err = nullptr;
        gboolean autoRevert = g_key_file_get_boolean(kf, "engine", "auto_revert", &err);
        if (!err) S.autoRevert = autoRevert;
        g_clear_error(&err);
        gint timeout = g_key_file_get_integer(kf, "engine", "timeout", &err);
        if (!err && timeout >= 1 && timeout <= 3600) S.timeoutSec = timeout;
        g_clear_error(&err);
    }
    g_key_file_free(kf);
}

void saveConfig() {
    std::string path = configPath();
    gchar* dir = g_path_get_dirname(path.c_str());
    g_mkdir_with_parents(dir, 0700);
    g_free(dir);
    GKeyFile* kf = g_key_file_new();
    g_key_file_set_boolean(kf, "engine", "auto_revert", S.autoRevert);
    g_key_file_set_integer(kf, "engine", "timeout", S.timeoutSec);
    g_key_file_save_to_file(kf, path.c_str(), nullptr);
    g_key_file_free(kf);
}

// ---------- state ----------

GVariant* stateVariant() {
    return g_variant_new("(bbux)", (gboolean)S.vietnamese, (gboolean)S.autoRevert, S.timeoutSec,
                         (gint64)S.deadline);
}

void emitState() {
    if (!dbus) return;
    g_dbus_connection_emit_signal(dbus, nullptr, kObjectPath, kInterface, "StateChanged",
                                  stateVariant(), nullptr);
}

/// GNOME shows the symbol of the "InputMode" property in the top bar, so the
/// mode is visible and switchable even without our Shell extension.
void syncModeProperty() {
    ibus_property_set_symbol(modeProp, ibus_text_new_from_static_string(S.vietnamese ? "VI" : "EN"));
    ibus_property_set_state(modeProp, S.vietnamese ? PROP_STATE_CHECKED : PROP_STATE_UNCHECKED);
    if (focused) ibus_engine_update_property(focused, modeProp);
}

void createModeProperty() {
    modeProp = ibus_property_new(
        "InputMode", PROP_TYPE_TOGGLE, ibus_text_new_from_static_string("Tiếng Việt (Telex)"), "",
        ibus_text_new_from_static_string("Ctrl+Alt+V"), TRUE, TRUE, PROP_STATE_CHECKED, nullptr);
    g_object_ref_sink(modeProp);
    syncModeProperty();
}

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

/// Commit the composing word into the focused app (used when we, not IBus,
/// end the word: mode switch, auto-revert).
void flushFocused() {
    std::string word = session->flush();
    if (focused) {
        commit(focused, word);
        showPreedit(focused);
    }
}

void setVietnamese(bool on);

gboolean onRevertTimeout(gpointer) {
    S.revertSource = 0;
    setVietnamese(false);
    return G_SOURCE_REMOVE;
}

void cancelRevert() {
    if (S.revertSource) g_source_remove(S.revertSource);
    S.revertSource = 0;
    S.deadline = 0;
}

/// (Re)start the countdown back to English, like the macOS revert timer.
void armRevert() {
    cancelRevert();
    if (!S.vietnamese || !S.autoRevert) return;
    S.revertSource = g_timeout_add(S.timeoutSec * 1000, onRevertTimeout, nullptr);
    S.deadline = g_get_real_time() + gint64(S.timeoutSec) * G_USEC_PER_SEC;
}

void setVietnamese(bool on) {
    if (on)
        session->reset();
    else
        flushFocused();
    S.vietnamese = on;
    armRevert();
    syncModeProperty();
    emitState();
}

// ---------- D-Bus service ----------

void onMethodCall(GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar* method,
                  GVariant* params, GDBusMethodInvocation* invocation, gpointer) {
    if (!strcmp(method, "GetState")) {
        g_dbus_method_invocation_return_value(invocation, stateVariant());
        return;
    }
    if (!strcmp(method, "Toggle")) {
        setVietnamese(!S.vietnamese);
    } else if (!strcmp(method, "SetVietnamese")) {
        gboolean on;
        g_variant_get(params, "(b)", &on);
        setVietnamese(on);
    } else if (!strcmp(method, "SetAutoRevert")) {
        gboolean on;
        g_variant_get(params, "(b)", &on);
        S.autoRevert = on;
        saveConfig();
        armRevert();
        emitState();
    } else if (!strcmp(method, "SetTimeout")) {
        guint seconds;
        g_variant_get(params, "(u)", &seconds);
        S.timeoutSec = CLAMP(seconds, 1u, 3600u);
        saveConfig();
        if (S.deadline) armRevert();
        emitState();
    }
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

    // Built-in toggle. With the Shell extension enabled the compositor grabs
    // its own shortcut first, so the same keys never toggle twice.
    const guint mods = state & (IBUS_CONTROL_MASK | IBUS_MOD1_MASK | IBUS_SHIFT_MASK |
                                IBUS_MOD4_MASK | IBUS_SUPER_MASK);
    if (mods == (IBUS_CONTROL_MASK | IBUS_MOD1_MASK) &&
        (keyval == IBUS_KEY_v || keyval == IBUS_KEY_V)) {
        setVietnamese(!S.vietnamese);
        return TRUE;
    }
    if (!S.vietnamese || passwordField) return FALSE;

    const guint shortcutMods = IBUS_CONTROL_MASK | IBUS_MOD1_MASK | IBUS_MOD4_MASK |
                               IBUS_SUPER_MASK | IBUS_HYPER_MASK | IBUS_META_MASK;
    KeyResult r = session->processKey(keyval, (state & shortcutMods) != 0);
    commit(e, r.commit);
    showPreedit(e);

    if (S.autoRevert) {
        armRevert();
        emitState();
    }
    return r.consumed;
}

void nkFocusIn(IBusEngine* e) {
    focused = e;
    session->reset();
    IBUS_ENGINE_CLASS(nk_engine_parent_class)->focus_in(e);
    IBusPropList* props = ibus_prop_list_new();
    ibus_prop_list_append(props, modeProp);
    ibus_engine_register_properties(e, props);
}

void nkPropertyActivate(IBusEngine*, const gchar* name, guint) {
    if (!strcmp(name, "InputMode")) setVietnamese(!S.vietnamese);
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
    engineClass->property_activate = nkPropertyActivate;
    engineClass->set_content_type = nkSetContentType;
}

static void nk_engine_init(NkEngine*) {}

int main(int argc, char** argv) {
    ibus_init();
    loadConfig();
    session = new TelexSession();
    createModeProperty();

    IBusBus* bus = ibus_bus_new();
    if (!ibus_bus_is_connected(bus)) {
        g_printerr("nkeyboard: cannot connect to IBus\n");
        return 1;
    }
    g_signal_connect(bus, "disconnected", G_CALLBACK(onIbusDisconnected), nullptr);

    IBusFactory* factory = ibus_factory_new(ibus_bus_get_connection(bus));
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
                                            "Telex, auto-reverts to English", "vi", "GPL-3.0",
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
