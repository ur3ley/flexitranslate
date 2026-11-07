#!/bin/sh
# Запуск FlexiTranslate из папки проекта (собранный бинарь в build/).
# Сборка при необходимости: cmake -B build -G Ninja && cmake --build build
set -e
cd "$(dirname "$0")"
BIN="build/flexitranslate"
if [ ! -x "$BIN" ]; then
    echo "Нет собранного бинаря: $PWD/$BIN" >&2
    echo "Соберите: cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release && cmake --build build" >&2
    exit 1
fi
exec "$BIN" "$@"
