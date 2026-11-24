# deploy/ — установка FlexiTranslate в ~/.local/opt

Эталонная схема «версионированная install-зона» для приложений проекта: установленное
лежит отдельно от исходников и **никогда** на них не ссылается. Сборка остаётся в
`<проект>/build`, установка — только копирование.

## Раскладка

```
~/.local/opt/flexitranslate/
├── releases/
│   ├── 20261124-1357/{bin/flexitranslate, share/{applications,icons}, VERSION, METADATA}
│   └── 20261124-1358/...
└── current -> releases/20261124-1358          # относительный симлинк

~/.local/bin/flexitranslate
    -> ../opt/flexitranslate/current/bin/flexitranslate     # относительный шим

~/.local/share/applications/flexitranslate.desktop          # обычный файл
```

`VERSION` — строка `flexitranslate 0.1.0 (commit …, built …, Qt …)`.
`METADATA` — release, installed, build_dir (относительно проекта), sha256, size.

Почему `share` внутри release: свои иконки и эталонный `.desktop` не смешиваются с
системными каталогами `~/.local/share`; версия удаляется целиком одним `rm -rf`.

## Как обновить

```bash
deploy/deploy.sh                 # собрать (инкрементально) и поставить новый release
deploy/deploy.sh --no-build      # поставить текущую сборку build/ (если не устарела)
deploy/deploy.sh --check         # только проверить установку, ничего не менять
```

`deploy.sh` делает: сборка → `cmake --install build --prefix releases/<ts> --strip` →
`current` → шим в `~/.local/bin` → генерация ярлыка из `deploy/flexitranslate.desktop`
(подстановка `$HOME`) → `update-desktop-database` → чистка релизов сверх `FLT_KEEP`
(по умолчанию 5) → самопроверки.

Проверки (их же выполняет `--check`): `current` существует и относителен; шим резолвится
в `releases/*/bin/flexitranslate`; `--version` отвечает из чистого окружения
(`env -i`); `desktop-file-validate` без ошибок; `Exec`/`Icon` исполняются/читаются;
`grep -a ~/projects` по установке даёт 0 файлов; сборка свежее исходников.

Флаги и переменные: `--force` (ставить устаревшую сборку), `FLT_PREFIX`,
`FLT_BINDIR`, `FLT_APPDIR`, `FLT_BUILD_DIR`, `FLT_KEEP`.

## Как откатиться

```bash
deploy/deploy.sh --rollback              # current на предыдущий release
deploy/deploy.sh --rollback 20261124-1357  # на конкретный
```

Шим и ярлык ходят через `current`, поэтому откат = один симлинк, бинарь не копируется.
Крайний случай — старый однофайловый шим: `~/.local/bin/flexitranslate.bak-2026-11-24`
(копия бинаря от 2026-11-08, до перехода на opt). Вернуть:
`install -m755 ~/.local/bin/flexitranslate.bak-2026-11-24 ~/.local/bin/flexitranslate`.

## Нюансы

- **Запуск без дисплея.** `--version`/`--help` обрабатываются до создания
  `QApplication` — не требуют ни `DISPLAY`, ни БД настроек; `--selftest` требует
  `QT_QPA_PLATFORM=offscreen`.
- **Старый ярлык.** `io.github.flexitranslate.desktop` (ставился старым
  `cmake --install --prefix ~/.local`) деплой убирает в
  `~/.local/share/applications/backup/`, иначе в меню два «FlexiTranslate».
- **Имя ярлыка и app_id.** Файл называется `flexitranslate.desktop` (как в схеме), при
  этом приложение объявляет `io.github.flexitranslate` (`setDesktopFileName`), поэтому в
  ярлыке `StartupWMClass=io.github.flexitranslate`. Если KDE не подхватит иконку в
  панели задач — переименовать установленный файл в `io.github.flexitranslate.desktop`
  (содержимое не меняется).
- **Иконки старой установки** в `~/.local/share/icons/hicolor/**/io.github.flexitranslate.*`
  остались от `cmake --install --prefix ~/.local`; на работу не влияют (ярлык ссылается
  на абсолютный путь в opt), удалять не обязательно.
- **Размер.** Один release ≈ 50 МБ (бинарь с ggml/transcribe), держим 5 → ~250 МБ.
- **Данные приложения** (БД настроек, модели STT, tessdata) живут в XDG-каталогах и от
  release не зависят — откат их не трогает.
- `deploy.sh` не коммитит и не трогает `~/.config`/`<XDG_DATA>` приложения.
