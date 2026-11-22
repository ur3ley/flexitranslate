#!/usr/bin/env bash
# Сборка переносимого бинаря FlexiTranslate и упаковка для другой машины.
#
# Зачем: CachyOS/Arch собирает glibc с -march=x86-64-v4, и crt-объекты
# (Scrt1.o/crt1.o) штампуют в ЛЮБОЙ бинарь требование x86-64-v4 — даже если
# код собран под -march=x86-64-v2. На процессорах без AVX-512 такой бинарь
# падает с "CPU ISA level is lower than required".
#
# Скрипт: собирает под x86-64-v2, проверяет, что AVX-512 в коде нет, снимает
# ложную метку и пакует архив с update.sh.
#
# Использование:
#   scripts/make-dist.sh [каталог-сборки]
#   TEST=1 scripts/make-dist.sh      # быстрая сборка с тестами после упаковки
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="${1:-$ROOT/build-dist}"
FLAGS="-march=x86-64-v2 -mtune=generic"
STAMP="$(date +%Y-%m-%d)"
NAME="flexitranslate-update-${STAMP}"
OUT="$ROOT/dist"

echo "== сборка в $BUILD (-march=x86-64-v2)"
cmake -B "$BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_C_FLAGS="$FLAGS" -DCMAKE_CXX_FLAGS="$FLAGS" \
      -DFLT_STT_VULKAN=AUTO >/dev/null
cmake --build "$BUILD" -j"$(nproc)"

BIN="$BUILD/flexitranslate"
[ -x "$BIN" ] || { echo "ОШИБКА: нет $BIN"; exit 1; }

echo "== проверка: AVX-512 в коде"
if objdump -d "$BIN" 2>/dev/null | grep -qi "zmm"; then
    echo "ОШИБКА: в коде есть AVX-512 (zmm) — на не-AVX512 CPU будет SIGILL."
    echo "Проверьте, что ggml собран без GGML_NATIVE и без per-file -mavx512*."
    exit 2
fi

echo "== упаковка"
mkdir -p "$OUT/$NAME"
install -m 755 "$BIN" "$OUT/$NAME/flexitranslate"
install -m 755 "$ROOT/packaging/update.sh" "$OUT/$NAME/update.sh"
install -m 644 "$ROOT/packaging/ОБНОВЛЕНИЕ.md" "$OUT/$NAME/ОБНОВЛЕНИЕ.md"

# Снимаем ложное требование x86-64-v4, которое приносят crt-объекты дистрибутива.
objcopy --remove-section .note.gnu.property "$OUT/$NAME/flexitranslate" || true

if readelf -n "$OUT/$NAME/flexitranslate" 2>/dev/null | grep -q "x86-64-v4"; then
    echo "ПРЕДУПРЕЖДЕНИЕ: метка v4 всё ещё в ELF-ноте"
else
    echo "== ELF-нота: требования v4 нет"
fi

tar -C "$OUT/$NAME" -c --zstd flexitranslate update.sh ОБНОВЛЕНИЕ.md \
    > "$OUT/$NAME.tar.zst"
(cd "$OUT" && sha256sum "$NAME.tar.zst" > "$NAME.tar.zst.sha256")

echo "== готово: $OUT/$NAME.tar.zst ($(du -h "$OUT/$NAME.tar.zst" | cut -f1))"
echo "   sha256: $(cut -d' ' -f1 "$OUT/$NAME.tar.zst.sha256")"
echo "   проверка на месте: $BIN --stt-test <файл.wav>"

if [ "${TEST:-0}" = "1" ]; then
    echo "== быстрый прогон упакованного бинаря"
    "$OUT/$NAME/flexitranslate" --stt-test /tmp/opencode/t16.wav 2>/dev/null || true
fi
