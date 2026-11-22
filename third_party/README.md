# third_party — вендоренные зависимости

Каталоги внешних данных (модели STT Handy, языки Tesseract) и порядок их
обновления — `docs/DATA-SOURCES.md`.

## transcribe.cpp

| | |
|---|---|
| Источник | <https://github.com/handy-computer/transcribe.cpp> |
| Зафиксировано на | тег **v0.4.2** (commit `275cd50`) |
| Лицензия | **MIT** (`LICENSE`, `THIRD-PARTY-LICENSES.md`) |
| Внутри | C API `include/transcribe.h` + `include/transcribe/vad.h`, ggml вендорен в `ggml/` |
| Роль в проекте | локальный STT-движок (`src/stt.cpp`, тип провайдера `transcribecpp`) |

Почему тег, а не `main`: API — C, но семантика структур (`struct_size`,
`transcribe_status`) меняется между релизами; тег даёт воспроизводимую сборку.
`main` на 2026-11-22 — `cfa237c` (bump ggml 1.0.0).

### Лицензии компонентов

| Компонент | Лицензия |
|---|---|
| transcribe.cpp | MIT |
| ggml (вендорен), miniz | MIT |
| Модели GigaAM v3 (`ai-sage/GigaAM-v3`) | MIT |
| Silero VAD v6.2 | MIT |

Совместимо с GPL-3.0-or-later: MIT не copyleft.

### Как обновлять

```bash
cd third_party/transcribe.cpp
git fetch origin --tags
git checkout v<новый-тег>
cd ../..
# проверить API: include/transcribe.h (struct_size/init-функции)
cmake --build build          # пересоберёт вендор
./build/flexitranslate --stt-test /tmp/t16.wav
```

Обновление — отдельный коммит вместе с правкой `src/stt.cpp`, если API
изменился. Фиксация версии — только в субмодуле (`.gitmodules` + gitlink),
никаких патчей внутри дерева вендора.

### Сборка

Включена опцией `FLT_STT_LOCAL` (по умолчанию `ON`, `CMakeLists.txt`):

- `TRANSCRIBE_BUILD_SHARED=OFF` — статические `libtranscribe.a` + ggml, один бинарь;
- `TRANSCRIBE_VULKAN` — только при найденном тулчейне сборки (`glslc` +
  `SPIRV-Headers`); иначе CPU-бэкенд с предупреждением в конфигурации;
- тесты/примеры/инструменты/install вендора выключены;
- в рантайме Vulkan нужен только `libvulkan.so.1` + драйвер; без него ggml
  молча откатывается на CPU.
