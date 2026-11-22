# Сборка FlexiTranslate

## Обычная сборка (для своей машины)
```bash
git submodule update --init --recursive     # third_party/transcribe.cpp
cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build
ctest --test-dir build
```

Опции CMake:
- `-DFLT_STT_LOCAL=OFF` — без вендоренного `transcribe.cpp` (останется только внешний CLI);
- `-DFLT_STT_VULKAN=AUTO|ON|OFF` — Vulkan-бэкенд ggml (AUTO включается, если есть `glslc` и
  `spirv-headers`); без него используется CPU.

Зависимости: Qt 6.12 (Core, Gui, Widgets, Sql, Network, Quick, QuickControls2, Svg,
**Multimedia**, TextToSpeech), qtkeychain-qt6. Для Vulkan при сборке — `glslc` +
`spirv-headers`; в рантайме — `vulkan-icd`/драйвер.

## Переносимые бинарники (для другой машины)

**Ловушка CachyOS/Arch:** glibc в этих дистрибутивах собрана с `-march=x86-64-v4`, и её
crt-объекты (`/usr/lib/Scrt1.o`, `crt1.o`) штампуют в **любой** скомпилированный бинарь
требование `x86-64-v4` — даже если код собран с `-march=x86-64-v2`. На процессорах без
AVX-512 (например, i7-9750H, Coffee Lake) такой бинарь падает сразу:
```
CPU ISA level is lower than required
```
Проверить: `readelf -n build/flexitranslate | grep -A2 "ISA needed"`.

**Правильная упаковка** — `scripts/make-dist.sh`:
```bash
scripts/make-dist.sh                 # сборка в build-dist под x86-64-v2 + архив в dist/
TEST=1 scripts/make-dist.sh          # ещё и прогнать --stt-test
```
Скрипт: собирает с `-march=x86-64-v2 -mtune=generic`, проверяет, что в коде нет AVX-512
(`objdump -d | grep zmm`), снимает ложную ELF-метку (`objcopy --remove-section
.note.gnu.property`) и пакует `flexitranslate-update-<дата>.tar.zst` вместе с `update.sh`
и инструкцией.

Архив ставится на целевой машине через `update.sh` (проверяет зависимости, закрытое
приложение, делает резервную копию старого бинаря). Конфиг и модели в
`~/.local/share/flexitranslate` не затрагиваются.

## Если бинарь не запускается на другой машине
1. `ldd ./flexitranslate | grep "not found"` — не хватает библиотек (обычно `qt6-multimedia`).
2. `readelf -n ./flexitranslate | grep "ISA needed"` — не должно быть `x86-64-v4`.
3. Как запасной путь — собрать на самой машине из исходников (52 с на ноутбуке).
