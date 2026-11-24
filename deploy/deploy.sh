#!/usr/bin/env bash
# deploy.sh — установка FlexiTranslate в версионированную install-зону.
#
# Схема:
#   ~/.local/opt/flexitranslate/releases/<YYYYMMDD-HHMM>/{bin,share}
#   ~/.local/opt/flexitranslate/current -> releases/<YYYYMMDD-HHMM>   (относительный)
#   ~/.local/bin/flexitranslate         -> ../opt/flexitranslate/current/bin/flexitranslate
#   ~/.local/share/applications/flexitranslate.desktop  (обычный файл, не симлинк)
#
# Инвариант: ни один установленный файл не ссылается в каталог исходников.
# Сборка идёт в <проект>/build, установка — только копированием через
# `cmake --install --prefix <release>`. Откат — переключением `current`.
#
# Использование:
#   deploy/deploy.sh                 собрать (инкрементально) и установить новый release
#   deploy/deploy.sh --no-build      установить существующую сборку (если она не устарела)
#   deploy/deploy.sh --check         только проверить текущую установку (ничего не меняет)
#   deploy/deploy.sh --rollback      вернуть current на предыдущий release
#   deploy/deploy.sh --rollback <ts> переключить current на указанный release
#   deploy/deploy.sh --no-build --force   разрешить установку устаревшей сборки
#
# Переменные окружения: FLT_PREFIX, FLT_BINDIR, FLT_APPDIR, FLT_BUILD_DIR, FLT_KEEP (число релизов).

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PREFIX="${FLT_PREFIX:-$HOME/.local/opt/flexitranslate}"
BINDIR="${FLT_BINDIR:-$HOME/.local/bin}"
APPDIR="${FLT_APPDIR:-$HOME/.local/share/applications}"
BUILD_DIR="${FLT_BUILD_DIR:-$ROOT/build}"
KEEP="${FLT_KEEP:-5}"
BIN_NAME="flexitranslate"
DESKTOP_NAME="flexitranslate.desktop"
TEMPLATE="$ROOT/deploy/flexitranslate.desktop"

DO_BUILD=1
CHECK_ONLY=0
FORCE=0
ROLLBACK=""

while [ $# -gt 0 ]; do
    case "$1" in
        --no-build) DO_BUILD=0 ;;
        --check)    CHECK_ONLY=1 ;;
        --force)    FORCE=1 ;;
        --rollback)
            if [ $# -gt 1 ] && [ "${2#--}" = "$2" ]; then ROLLBACK="$2"; shift
            else ROLLBACK="auto"; fi ;;
        -h|--help)  sed -n '2,/^$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "ОШИБКА: неизвестный флаг: $1 (см. --help)" >&2; exit 2 ;;
    esac
    shift
done

say() { printf '== %s\n' "$*"; }
die() { printf 'ОШИБКА: %s\n' "$*" >&2; exit 1; }
warn() { printf 'ВНИМАНИЕ: %s\n' "$*" >&2; }

# --- вспомогательные проверки ------------------------------------------------

bin_version() {  # $1 — путь к бинарю; версия из чистого окружения
    env -i HOME="$HOME" PATH=/usr/bin:/bin "$1" --version 2>/dev/null | head -n1
}

stale_sources() {  # $1 — бинарь; печатает исходники новее бинаря
    [ -x "$1" ] || { echo "бинаря нет"; return; }
    find "$ROOT/src" "$ROOT/qml" "$ROOT/assets" "$ROOT/i18n" \
         "$ROOT/CMakeLists.txt" "$ROOT/third_party/transcribe.cpp/src" \
         -newer "$1" -type f 2>/dev/null | head -n5
}

project_paths_in() {  # $1 — каталог; файлы, содержащие абсолютный путь проекта
    grep -rla --binary-files=text "$ROOT" "$1" 2>/dev/null || true
}

# --- режим --check -----------------------------------------------------------

run_checks() {
    local fails=0

    say "проверка установки"

    # 1. current → releases/<ts>
    if [ -L "$PREFIX/current" ]; then
        printf '   current -> %s\n' "$(readlink "$PREFIX/current")"
    else
        warn "нет симлинка $PREFIX/current"; fails=$((fails+1))
    fi

    # 2. шим ~/.local/bin/flexitranslate → opt (не в проекте)
    if [ -L "$BINDIR/$BIN_NAME" ]; then
        printf '   shim %s -> %s\n' "$BINDIR/$BIN_NAME" "$(readlink "$BINDIR/$BIN_NAME")"
        local resolved; resolved="$(readlink -f "$BINDIR/$BIN_NAME")"
        case "$resolved" in
            "$PREFIX"/releases/*/bin/"$BIN_NAME") printf '   resolved: %s\n' "$resolved" ;;
            *) warn "шим резолвится не в opt: $resolved"; fails=$((fails+1)) ;;
        esac
    else
        warn "$BINDIR/$BIN_NAME не симлинк (или отсутствует)"; fails=$((fails+1))
    fi

    # 3. запуск из чистого окружения
    if [ -x "$BINDIR/$BIN_NAME" ]; then
        local v; v="$(bin_version "$BINDIR/$BIN_NAME")" || true
        if [ -n "$v" ]; then printf '   версия: %s\n' "$v"
        else warn "--version не отвечает"; fails=$((fails+1)); fi
    else
        warn "нет исполняемого $BINDIR/$BIN_NAME"; fails=$((fails+1))
    fi

    # 4. ярлык: обычный файл, Exec/Icon в opt, проходит desktop-file-validate
    if [ -f "$APPDIR/$DESKTOP_NAME" ] && [ ! -L "$APPDIR/$DESKTOP_NAME" ]; then
        if command -v desktop-file-validate >/dev/null 2>&1; then
            if desktop-file-validate "$APPDIR/$DESKTOP_NAME"; then
                printf '   desktop-file-validate: ok\n'
            else
                warn "desktop-file-validate нашёл ошибки"; fails=$((fails+1))
            fi
        fi
        if grep -q "$ROOT" "$APPDIR/$DESKTOP_NAME"; then
            warn "в ярлыке есть путь проекта"; fails=$((fails+1))
        fi
        local exec_path; exec_path="$(sed -n 's/^Exec=\([^ ]*\).*/\1/p' "$APPDIR/$DESKTOP_NAME")"
        if [ -x "$exec_path" ]; then printf '   Exec: %s\n' "$exec_path"
        else warn "Exec не исполняется: $exec_path"; fails=$((fails+1)); fi
        local icon; icon="$(sed -n 's/^Icon=\(.*\)/\1/p' "$APPDIR/$DESKTOP_NAME")"
        case "$icon" in
            /*) [ -r "$icon" ] && printf '   Icon: %s\n' "$icon" \
                    || { warn "иконки нет: $icon"; fails=$((fails+1)); } ;;
            *)  printf '   Icon (тема): %s\n' "$icon" ;;
        esac
    else
        warn "нет $APPDIR/$DESKTOP_NAME (обычный файл)"; fails=$((fails+1))
    fi

    # 5. в установленных файлах нет путей проекта
    local leaked; leaked="$(project_paths_in "$PREFIX/current/")"
    if [ -z "$leaked" ]; then
        printf '   путей %s в установке: 0\n' "$ROOT"
    else
        warn "в установке найдены пути проекта:"; printf '%s\n' "$leaked"
        fails=$((fails+1))
    fi

    # 6. свежесть сборки относительно исходников
    local stale; stale="$(stale_sources "$BINDIR/$BIN_NAME")"
    if [ -z "$stale" ]; then
        printf '   сборка свежее исходников\n'
    else
        warn "исходники новее установленного бинаря:"; printf '%s\n' "$stale"
        printf '   → нужен deploy/deploy.sh\n'
    fi

    [ "$fails" -eq 0 ] && { say "всё в порядке"; return 0; }
    say "проблем: $fails"; return 1
}

if [ "$CHECK_ONLY" -eq 1 ]; then
    run_checks
    exit $?
fi

# --- откат -------------------------------------------------------------------

if [ -n "$ROLLBACK" ]; then
    [ -d "$PREFIX/releases" ] || die "нет каталога релизов: $PREFIX/releases"
    mapfile -t ALL < <(ls -1d "$PREFIX"/releases/*/ 2>/dev/null | sed 's:/$::' | sort -r)
    [ "${#ALL[@]}" -gt 0 ] || die "релизов нет"
    CURRENT_REAL_NOW="$(readlink -f "$PREFIX/current" 2>/dev/null || true)"
    if [ "$ROLLBACK" = "auto" ]; then
        for d in "${ALL[@]}"; do
            [ "$(readlink -f "$d")" = "$CURRENT_REAL_NOW" ] && continue
            ROLLBACK="$(basename "$d")"
            break
        done
        if [ "$ROLLBACK" = "auto" ]; then
            die "предыдущего релиза нет — откатывайтесь на .bak-шим (см. deploy/README.md)"
        fi
    fi
    TARGET="$PREFIX/releases/$ROLLBACK"
    [ -d "$TARGET" ] || die "нет такого релиза: $TARGET (есть: $(ls -1 "$PREFIX/releases" | tr '\n' ' '))"
    ln -sfn "releases/$ROLLBACK" "$PREFIX/current"
    say "откат: current -> $(readlink "$PREFIX/current")"
    say "версия: $(bin_version "$TARGET/bin/$BIN_NAME")"
    run_checks || die "после отката проверки не пройдены"
    exit 0
fi

# --- сборка ------------------------------------------------------------------

BIN="$BUILD_DIR/$BIN_NAME"

if [ "$DO_BUILD" -eq 1 ]; then
    say "сборка: cmake -B $BUILD_DIR -G Ninja -DCMAKE_BUILD_TYPE=Release"
    cmake -B "$BUILD_DIR" -G Ninja -DCMAKE_BUILD_TYPE=Release >/dev/null
    cmake --build "$BUILD_DIR" -j"$(nproc)"
else
    say "--no-build: использую существующую сборку $BIN"
fi

[ -x "$BIN" ] || die "нет собранного бинаря $BIN (запустите без --no-build)"

STALE="$(stale_sources "$BIN")"
if [ -n "$STALE" ]; then
    if [ "$FORCE" -eq 1 ]; then
        warn "сборка устарела (--force): исходники новее бинаря:"
    else
        printf 'Исходники новее бинаря:\n%s\n' "$STALE" >&2
        die "сборка устарела — пересоберите (без --no-build) или добавьте --force"
    fi
    printf '%s\n' "$STALE" >&2
fi

# Не хватает Qt-библиотек? Ставим только то, что реально запускается.
MISSING="$(ldd "$BIN" 2>/dev/null | grep 'not found' || true)"
[ -z "$MISSING" ] || die "не хватает библиотек:
$MISSING
(Arch/CachyOS: sudo pacman -S qt6-multimedia qt6-multimedia-ffmpeg qt6-speech)"

# --- новый release -----------------------------------------------------------

TS="$(date +%Y%m%d-%H%M)"
RELEASE="$PREFIX/releases/$TS"
[ ! -e "$RELEASE" ] || RELEASE="$RELEASE-$(date +%S)"
mkdir -p "$RELEASE" "$PREFIX/releases"

say "установка в $RELEASE"
cmake --install "$BUILD_DIR" --prefix "$RELEASE" --strip

# Метаданные релиза: по ним видно, что и когда поставили.
VERSION_LINE="$(bin_version "$RELEASE/bin/$BIN_NAME")"
printf '%s\n' "$VERSION_LINE" > "$RELEASE/VERSION"
{
    _bd="$BUILD_DIR"
    case "$_bd" in "$ROOT"/*) _bd="${_bd#"$ROOT"/}" ;; esac
    printf 'version=%s\n' "$VERSION_LINE"
    printf 'release=%s\n' "$(basename "$RELEASE")"
    printf 'installed=%s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
    printf 'build_dir=%s\n' "$_bd"
    printf 'sha256=%s\n' "$(sha256sum "$RELEASE/bin/$BIN_NAME" | cut -d' ' -f1)"
    printf 'size=%s\n' "$(du -h "$RELEASE/bin/$BIN_NAME" | cut -f1)"
} > "$RELEASE/METADATA"
say "версия: $VERSION_LINE"

# --- переключение current ----------------------------------------------------

ln -sfn "releases/$(basename "$RELEASE")" "$PREFIX/current"
say "current -> $(readlink "$PREFIX/current")"

# --- шим в ~/.local/bin ------------------------------------------------------

mkdir -p "$BINDIR"
if [ -e "$BINDIR/$BIN_NAME" ] && [ ! -L "$BINDIR/$BIN_NAME" ]; then
    BAK="$BINDIR/$BIN_NAME.bak-$(date +%Y-%m-%d)"
    [ -e "$BAK" ] || cp -a "$BINDIR/$BIN_NAME" "$BAK"
    say "старый бинарь сохранён: $BAK"
fi
ln -sfn "../opt/flexitranslate/current/bin/$BIN_NAME" "$BINDIR/$BIN_NAME"
say "шим: $BINDIR/$BIN_NAME -> $(readlink "$BINDIR/$BIN_NAME")"

# --- ярлык -------------------------------------------------------------------

[ -f "$TEMPLATE" ] || die "нет эталона ярлыка: $TEMPLATE"
mkdir -p "$APPDIR"
sed "s|@HOME@|$HOME|g" "$TEMPLATE" > "$APPDIR/$DESKTOP_NAME"
chmod 644 "$APPDIR/$DESKTOP_NAME"
say "ярлык: $APPDIR/$DESKTOP_NAME"

# Старый ярлык io.github.* (ставился через `cmake --install --prefix ~/.local`)
# с Exec=flexitranslate даёт второй пункт в меню — убираем в подкаталог, не удаляя.
LEGACY="$APPDIR/io.github.flexitranslate.desktop"
if [ -f "$LEGACY" ]; then
    mkdir -p "$APPDIR/backup"
    mv -f "$LEGACY" "$APPDIR/backup/io.github.flexitranslate.desktop.bak-$(date +%Y-%m-%d)"
    say "старый ярлык перемещён в $APPDIR/backup/"
fi

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APPDIR" 2>/dev/null || warn "update-desktop-database вернул ошибку"
    say "update-desktop-database: ok"
else
    warn "update-desktop-database не найден (desktop-file-utils)"
fi

# --- чистка старых релизов (оставляем N последних, current не трогаем) -------

CURRENT_REAL="$(readlink -f "$PREFIX/current")"
mapfile -t OLD < <(ls -1d "$PREFIX"/releases/*/ 2>/dev/null | sort -r | tail -n +$((KEEP + 1)))
for d in "${OLD[@]:-}"; do
    [ -n "$d" ] || continue
    [ "$(readlink -f "$d")" = "$CURRENT_REAL" ] && continue
    rm -rf "$d" && say "удалён старый release: $(basename "$d")"
done

# --- финальные проверки ------------------------------------------------------

run_checks || die "проверки не пройдены"

cat <<EOF

Готово.
  версия:  $VERSION_LINE
  release: $RELEASE
  запуск:  $BINDIR/$BIN_NAME  (== $RELEASE/bin/$BIN_NAME)
  откат:   deploy/deploy.sh --rollback $(ls -1 "$PREFIX/releases" | sort -r | sed -n 2p)
EOF
