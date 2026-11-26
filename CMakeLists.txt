cmake_minimum_required(VERSION 3.21)
project(FlexiTranslate VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 6.6 REQUIRED COMPONENTS Core Gui Widgets Sql Network Quick QuickControls2 Svg Multimedia TextToSpeech LinguistTools Test)
find_package(Qt6Keychain REQUIRED)

qt_standard_project_setup(REQUIRES 6.6)

# В бинаре не должно оставаться путей каталога исходников: ggml/transcribe.cpp
# кладут их в __FILE__ для сообщений об ошибках, и установленная копия начинает
# «ссылаться в ~/projects». Префикс снимаем на этапе компиляции.
add_compile_options(-ffile-prefix-map=${CMAKE_SOURCE_DIR}/=)

qt_add_executable(flexitranslate
    src/main.cpp
    src/aimodel.h
    src/audiodevices.cpp
    src/audiodevices.h
    src/audioutil.cpp
    src/audioutil.h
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
    src/recorder.cpp
    src/recorder.h
    src/silencedetector.cpp
    src/silencedetector.h
    src/systemaudio.cpp
    src/systemaudio.h
    src/providertypes.cpp
    src/providertypes.h
    src/requestlog.cpp
    src/requestlog.h
    src/secrets.cpp
    src/secrets.h
    src/stt.cpp
    src/stt.h
    src/sttmodels.cpp
    src/sttmodels.h
    src/tessdata.cpp
    src/tessdata.h
    src/translator.cpp
    src/translator.h
    src/tts.cpp
    src/tts.h
)

# ---------------------------------------------------------------------------
# Локальный STT-движок transcribe.cpp (ggml, MIT) — этап 3.
# Субмодуль third_party/transcribe.cpp фиксирован на теге v0.4.2:
#   git submodule update --init third_party/transcribe.cpp
# FLT_STT_LOCAL=OFF — сборка без вендора (внешний CLI Handy остаётся рабочим).
# ---------------------------------------------------------------------------
option(FLT_STT_LOCAL "Локальный STT-движок transcribe.cpp (ggml)" ON)
# Vulkan для transcribe.cpp: AUTO — включается только если найден тулчейн
# сборки (glslc + SPIRV-Headers); при нехватке собираем CPU-бэкенд и
# предупреждаем, а не падаем. ON/OFF — принудительно.
set(FLT_STT_VULKAN AUTO CACHE STRING "Vulkan-бэкенд transcribe.cpp (AUTO|ON|OFF)")
set_property(CACHE FLT_STT_VULKAN PROPERTY STRINGS AUTO ON OFF)

if(FLT_STT_LOCAL)
    set(FLT_TRANSCRIBE_DIR ${CMAKE_CURRENT_SOURCE_DIR}/third_party/transcribe.cpp)
    if(NOT EXISTS ${FLT_TRANSCRIBE_DIR}/CMakeLists.txt)
        message(FATAL_ERROR
            "Нет third_party/transcribe.cpp. Выполните:\n"
            "  git submodule update --init third_party/transcribe.cpp\n"
            "или соберите без локального движка: -DFLT_STT_LOCAL=OFF")
    endif()

    set(_flt_transcribe_vulkan OFF)
    if(NOT FLT_STT_VULKAN STREQUAL "OFF")
        find_package(SPIRV-Headers CONFIG QUIET)
        find_program(FLT_GLSL_COMPILER NAMES glslc)
        if(SPIRV-Headers_FOUND AND FLT_GLSL_COMPILER)
            set(_flt_transcribe_vulkan ON)
        elseif(FLT_STT_VULKAN STREQUAL "ON")
            message(WARNING
                "FLT_STT_VULKAN=ON, но тулчейн Vulkan не найден "
                "(нужны glslc и SPIRV-Headers) — transcribe.cpp собирается с CPU-бэкендом")
        else()
            message(STATUS
                "transcribe.cpp: тулчейн Vulkan не найден (glslc/SPIRV-Headers) — "
                "CPU-бэкенд (медленнее в 2-5 раз, но работает везде)")
        endif()
    endif()

    # Статическая библиотека: один бинарь, без модулей ggml и rpath-возни.
    # Тесты/примеры/инструменты и install-правила вендора не нужны.
    set(TRANSCRIBE_BUILD_SHARED OFF CACHE BOOL "" FORCE)
    set(TRANSCRIBE_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    set(TRANSCRIBE_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(TRANSCRIBE_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
    set(TRANSCRIBE_INSTALL OFF CACHE BOOL "" FORCE)
    set(TRANSCRIBE_VULKAN ${_flt_transcribe_vulkan} CACHE BOOL "" FORCE)
    # -march=native по умолчанию у ggml: бинарь перестаёт работать на других CPU.
    set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
    add_subdirectory(third_party/transcribe.cpp EXCLUDE_FROM_ALL)
    # Вендор объявляет include как $<BUILD_INTERFACE:${CMAKE_SOURCE_DIR}/include>,
    # а субпроектом CMAKE_SOURCE_DIR — наш корень (каталога include там нет),
    # поэтому настоящий путь добавляем сами — и для сборки самой библиотеки.
    target_include_directories(transcribe PUBLIC ${FLT_TRANSCRIBE_DIR}/include)
endif()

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
        qml/SttModelsDialog.qml
)

# Справочник языков tessdata_best для менеджера языков Tesseract.
qt_add_resources(flexitranslate "data"
    PREFIX "/data"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/assets"
    FILES
        assets/tessdata-languages.json
        assets/stt-models.json
)

# Звуки обратной связи диктовки (scripts/gen-sounds.py — воспроизводимые WAV).
qt_add_resources(flexitranslate "sounds"
    PREFIX "/sounds"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/assets/sounds"
    FILES
        assets/sounds/rec-start.wav
        assets/sounds/rec-stop.wav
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
    Qt6::Qml
    Qt6::Quick
    Qt6::QuickControls2
    Qt6::Svg
    Qt6::Multimedia
    Qt6::TextToSpeech
    Qt6Keychain::Qt6Keychain
)

if(FLT_STT_LOCAL)
    # include каталог вендора приходит из самого transcribe (PUBLIC, см. выше).
    target_link_libraries(flexitranslate PRIVATE transcribe)
    target_compile_definitions(flexitranslate PRIVATE FLT_HAVE_STT_LOCAL=1)
endif()

# QML-файлы нужны lupdate для сканирования строк
target_sources(flexitranslate PRIVATE
    qml/Main.qml
    qml/ContextTextMenu.qml
    qml/SettingsWindow.qml
    qml/ThemedCombo.qml
    qml/ProfileBar.qml
    qml/LangSelector.qml
    qml/SttSettingsDialog.qml
    qml/SttModelsDialog.qml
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

# Версия сборки для --version: коммит и дата на момент конфигурации.
find_package(Git QUIET)
set(FLT_GIT_COMMIT "unknown")
if(Git_FOUND AND EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/.git")
    execute_process(COMMAND ${GIT_EXECUTABLE} rev-parse --short HEAD
        WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
        OUTPUT_VARIABLE _flt_sha OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
    if(_flt_sha)
        execute_process(COMMAND ${GIT_EXECUTABLE} status --porcelain
            WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
            OUTPUT_VARIABLE _flt_dirty OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
        if(_flt_dirty)
            string(APPEND _flt_sha "-dirty")
        endif()
        set(FLT_GIT_COMMIT "${_flt_sha}")
    endif()
endif()
string(TIMESTAMP FLT_BUILD_DATE "%Y-%m-%d")
target_compile_definitions(flexitranslate PRIVATE
    FLT_VERSION="${PROJECT_VERSION}"
    FLT_GIT_COMMIT="${FLT_GIT_COMMIT}"
    FLT_BUILD_DATE="${FLT_BUILD_DATE}")

# Регрессионный тест: пункт «Настройки…» в трее должен реально открывать окно.
# Отдельный XDG_DATA_HOME — чтобы тест не трогал пользовательскую БД.
enable_testing()
add_test(NAME tray-settings COMMAND flexitranslate --check-tray-settings)
set_tests_properties(tray-settings PROPERTIES
    ENVIRONMENT "QT_QPA_PLATFORM=offscreen;XDG_DATA_HOME=${CMAKE_CURRENT_BINARY_DIR}/test-data"
    TIMEOUT 20)

# Тесты ConfigStore (tests/configstore_test.cpp): защита профилей перевода от
# потери — отказ пустому списку поверх непустого, снимок <key>.prev,
# восстановление пустого списка, нечитаемое значение не перезаписывается.
# База — QTemporaryDir внутри теста, пользовательская не затрагивается.
# providerprobe.cpp в тест не линкуется (сеть/TTS/secrets): из него нужен один
# символ TesseractData::preferredLanguage — он подставлен в тестовом файле.
qt_add_executable(flt-config-test
    tests/configstore_test.cpp
    src/configstore.cpp
    src/configstore.h
    src/languages.cpp
    src/languages.h
    src/providertypes.cpp
    src/providertypes.h
)
target_include_directories(flt-config-test PRIVATE src)
target_link_libraries(flt-config-test PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Qml
    Qt6::Sql
    Qt6::Test
)
add_test(NAME config-profiles COMMAND flt-config-test)
set_tests_properties(config-profiles PROPERTIES
    ENVIRONMENT "QT_QPA_PLATFORM=offscreen"
    TIMEOUT 60)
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
