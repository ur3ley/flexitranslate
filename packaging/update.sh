#!/usr/bin/env bash
# Обновление FlexiTranslate: заменить бинарь, сохранив резервную копию.
# Использование: ./update.sh [каталог]   (по умолчанию ~/.local/bin)
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$DIR/flexitranslate"
DEST="${1:-$HOME/.local/bin}"

[ -x "$BIN" ] || { echo "ОШИБКА: рядом нет бинаря flexitranslate"; exit 1; }

MISSING="$(ldd "$BIN" 2>/dev/null | grep 'not found' || true)"
if [ -n "$MISSING" ]; then
  echo "ОШИБКА: не хватает библиотек:"
  echo "$MISSING"
  echo
  echo "Установите (Arch/CachyOS): sudo pacman -S qt6-multimedia qt6-multimedia-ffmpeg qt6-speech"
  exit 2
fi

if pgrep -x flexitranslate >/dev/null 2>&1; then
  echo "ВНИМАНИЕ: приложение запущено — закройте его и повторите."; exit 3
fi

mkdir -p "$DEST"
if [ -f "$DEST/flexitranslate" ]; then
  cp -a "$DEST/flexitranslate" "$DEST/flexitranslate.bak-$(date +%Y%m%d-%H%M)"
  echo "Резервная копия: $DEST/flexitranslate.bak-$(date +%Y%m%d-%H%M)"
fi
install -m 755 "$BIN" "$DEST/flexitranslate"
echo "Готово: $DEST/flexitranslate"
echo "Проверка: $DEST/flexitranslate --selftest  и запуск приложения"
