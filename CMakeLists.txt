cmake_minimum_required(VERSION 3.21)
project(FlexiTranslate VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 6.6 REQUIRED COMPONENTS Core Gui Widgets Sql Network Quick QuickControls2 Svg Multimedia TextToSpeech LinguistTools)
find_package(Qt6Keychain REQUIRED)

qt_standard_project_setup(REQUIRES 6.6)

qt_add_executable(flexitranslate
    src/main.cpp
    src/aimodel.h
    src/audiodevices.cpp
    src/audiodevices.h
    src/chattemplate.cpp
    src/chattemplate.h
    src/configstore.cpp
    src/configstore.h
    src/fileservice.cpp
    src/fileservice.h
    src/languages.cpp
    src/languages.h
    src/ocr.cpp
    src/ocr.h
    src/providerprobe.cpp
    src/providerprobe.h
    src/providertypes.cpp
    src/providertypes.h
    src/requestlog.cpp
    src/requestlog.h
    src/secrets.cpp
    src/secrets.h
    src/stt.cpp
    src/stt.h
    src/tessdata.cpp
    src/tessdata.h
    src/translator.cpp
    src/translator.h
    src/tts.cpp
    src/tts.h
)

# QML вшивается в бинарь: единый исполняемый файл без внешних .qml
qt_add_resources(flexitranslate "qml"
    PREFIX "/qml"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/qml"
    FILES
        qml/Main.qml
        qml/ContextTextMenu.qml
        qml/SettingsWindow.qml
        qml/ThemedCombo.qml
        qml/ProfileBar.qml
        qml/LangSelector.qml
        qml/SttSettingsDialog.qml
)

# Справочник языков tessdata_best для менеджера языков Tesseract.
qt_add_resources(flexitranslate "data"
    PREFIX "/data"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/assets"
    FILES
        assets/tessdata-languages.json
)

# Иконки приложения (источник — assets/icons/flexitranslate.svg)
qt_add_resources(flexitranslate "icons"
    PREFIX "/icons"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/assets/icons"
    FILES
        assets/icons/flexitranslate.svg
        assets/icons/flexitranslate-symbolic.svg
        assets/icons/png/flexitranslate-512.png
        assets/icons/png/flexitranslate-256.png
        assets/icons/png/flexitranslate-128.png
        assets/icons/png/flexitranslate-64.png
        assets/icons/png/flexitranslate-48.png
        assets/icons/png/flexitranslate-32.png
        assets/icons/png/flexitranslate-24.png
        assets/icons/png/flexitranslate-22.png
)

target_link_libraries(flexitranslate PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Sql
    Qt6::Network
    Qt6::Widgets
    Qt6::Quick
    Qt6::QuickControls2
    Qt6::Svg
    Qt6::Multimedia
    Qt6::TextToSpeech
    Qt6Keychain::Qt6Keychain
)

# QML-файлы нужны lupdate для сканирования строк
target_sources(flexitranslate PRIVATE
    qml/Main.qml
    qml/ContextTextMenu.qml
    qml/SettingsWindow.qml
    qml/ThemedCombo.qml
    qml/ProfileBar.qml
    qml/LangSelector.qml
    qml/SttSettingsDialog.qml
)

# Локализация: .ts обновляются lupdate при сборке, .qm вшиваются в бинарь.
qt_add_translations(TARGETS flexitranslate
    TS_FILES
        i18n/flexitranslate_en.ts
        i18n/flexitranslate_ru.ts
    RESOURCE_PREFIX "/i18n"
    LUPDATE_OPTIONS -no-obsolete
)

install(TARGETS flexitranslate RUNTIME DESTINATION bin)

# Регрессионный тест: пункт «Настройки…» в трее должен реально открывать окно.
# Отдельный XDG_DATA_HOME — чтобы тест не трогал пользовательскую БД.
enable_testing()
add_test(NAME tray-settings COMMAND flexitranslate --check-tray-settings)
set_tests_properties(tray-settings PROPERTIES
    ENVIRONMENT "QT_QPA_PLATFORM=offscreen;XDG_DATA_HOME=${CMAKE_CURRENT_BINARY_DIR}/test-data"
    TIMEOUT 20)
install(FILES assets/io.github.flexitranslate.desktop
        DESTINATION share/applications)

foreach(size 22 24 32 48 64 128 256 512)
    install(FILES "assets/icons/png/flexitranslate-${size}.png"
            DESTINATION "share/icons/hicolor/${size}x${size}/apps"
            RENAME io.github.flexitranslate.png)
endforeach()
install(FILES assets/icons/flexitranslate.svg
        DESTINATION share/icons/hicolor/scalable/apps
        RENAME io.github.flexitranslate.svg)
