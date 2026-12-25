cmake_minimum_required(VERSION 3.16)
project(nkeyboard VERSION 1.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

# The IBus component file stores the engine's absolute path, so the prefix used
# at configure time must match where the package installs (/usr).
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX /usr CACHE PATH "Install prefix" FORCE)
endif()
include(GNUInstallDirs)
find_package(PkgConfig REQUIRED)
pkg_check_modules(IBUS REQUIRED IMPORTED_TARGET ibus-1.0)
find_program(GLIB_COMPILE_SCHEMAS glib-compile-schemas REQUIRED)

# OpenKey engine, shared with the macOS app.
set(OPENKEY_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../nKeyboard/TelexEngine)
add_library(telex STATIC
  engine/telex_session.cpp
  ${OPENKEY_DIR}/Engine.cpp
  ${OPENKEY_DIR}/Vietnamese.cpp
  ${OPENKEY_DIR}/Macro.cpp)
target_include_directories(telex PUBLIC engine ${OPENKEY_DIR})
target_compile_options(telex PRIVATE -Wno-deprecated-declarations)

# IBus engine
add_executable(ibus-engine-nkeyboard engine/nkeyboard_engine.cpp)
target_compile_definitions(ibus-engine-nkeyboard PRIVATE NKEYBOARD_VERSION="${PROJECT_VERSION}")
target_link_libraries(ibus-engine-nkeyboard PRIVATE telex PkgConfig::IBUS)

set(ENGINE_EXEC ${CMAKE_INSTALL_FULL_LIBEXECDIR}/ibus-engine-nkeyboard)
configure_file(engine/nkeyboard.xml.in nkeyboard.xml @ONLY)

# Unit test for the Telex key handling
enable_testing()
add_executable(telex_test tests/telex_test.cpp)
target_link_libraries(telex_test PRIVATE telex)
add_test(NAME telex COMMAND telex_test)

# GNOME Shell extension
set(EXT_UUID nkeyboard@nkeyboard)
set(EXT_DIR ${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${EXT_UUID})
set(EXT_SCHEMAS ${CMAKE_CURRENT_BINARY_DIR}/schemas/gschemas.compiled)
add_custom_command(
  OUTPUT ${EXT_SCHEMAS}
  COMMAND ${CMAKE_COMMAND} -E make_directory ${CMAKE_CURRENT_BINARY_DIR}/schemas
  COMMAND ${GLIB_COMPILE_SCHEMAS} --strict --targetdir=${CMAKE_CURRENT_BINARY_DIR}/schemas
          ${EXT_DIR}/schemas
  DEPENDS ${EXT_DIR}/schemas/org.gnome.shell.extensions.nkeyboard.gschema.xml)
add_custom_target(extension-schemas ALL DEPENDS ${EXT_SCHEMAS})

install(TARGETS ibus-engine-nkeyboard DESTINATION ${CMAKE_INSTALL_LIBEXECDIR})
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/nkeyboard.xml
        DESTINATION ${CMAKE_INSTALL_DATADIR}/ibus/component)
install(DIRECTORY ${EXT_DIR}/
        DESTINATION ${CMAKE_INSTALL_DATADIR}/gnome-shell/extensions/${EXT_UUID})
install(FILES ${EXT_SCHEMAS}
        DESTINATION ${CMAKE_INSTALL_DATADIR}/gnome-shell/extensions/${EXT_UUID}/schemas)

# Settings app (GJS + libadwaita), listed in the application menu
set(SETTINGS_ID io.github.nkeyboard.Settings)
install(FILES settings/settings.js DESTINATION ${CMAKE_INSTALL_DATADIR}/nkeyboard)
install(PROGRAMS settings/nkeyboard-settings DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES settings/${SETTINGS_ID}.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
install(FILES settings/${SETTINGS_ID}.svg
        DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps)

# Debian package: `cpack -G DEB`
set(CPACK_PACKAGE_NAME nkeyboard)
set(CPACK_PACKAGE_VERSION ${PROJECT_VERSION})
set(CPACK_PACKAGE_DESCRIPTION_SUMMARY
    "Vietnamese Telex input method (IBus) that auto-reverts to English, with GNOME Shell extension")
set(CPACK_PACKAGING_INSTALL_PREFIX /usr)
set(CPACK_DEBIAN_PACKAGE_MAINTAINER "nKeyboard")
set(CPACK_DEBIAN_PACKAGE_SECTION utils)
set(CPACK_DEBIAN_PACKAGE_SHLIBDEPS ON)
set(CPACK_DEBIAN_PACKAGE_DEPENDS "ibus, gnome-shell (>= 45), gjs, gir1.2-gtk-4.0, gir1.2-adw-1 (>= 1.4)")
set(CPACK_DEBIAN_FILE_NAME DEB-DEFAULT)
set(CPACK_DEBIAN_PACKAGE_CONTROL_EXTRA ${CMAKE_CURRENT_SOURCE_DIR}/packaging/postinst)
include(CPack)
