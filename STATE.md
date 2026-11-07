# STATE — FlexiTranslate

## Project Info

- **Название**: FlexiTranslate (репозиторий/бинарь — `flexitranslate`)
- **Что это**: офлайн-переводчик для Linux/KDE — перевод + OCR + диктовка + озвучка
- **Стек (план)**: C++20, Qt 6 / QML (Qt Quick Controls), CMake; tesseract, whisper.cpp, piper/edge-tts
- **Лицензия**: GPL-3.0-or-later. Код пишется с нуля (clean-room), не форк crow-translate
- **Репозиторий**: приватный, `https://github.com/ur3ley/flexitranslate` (`origin`, ветка `main`).
  Push по HTTPS через keyring (`gh auth setup-git`); SSH-ключ к GitHub не привязан.
- **Расположение**: `@HOME@/projects/flexitranslate`

## Current Status

### 2026-11-07 — старт проекта
- Имя проверено на коллизии: GitHub — 0, AUR — 0, PyPI — 404, KDE Invent — 0.
- Создан каркас: `README.md`, `docs/DESIGN.md` (разбор исходного окна + токены), `docs/ROADMAP.md`.
- Макет главного окна `design/mockup.html`: режимы Перевод / OCR / Диктовка, тёмная и светлая темы,
  скриншоты в `design/screenshots/`.

### 2026-11-07 (позже) — рабочий каркас на Qt 6 / QML
- **Стек**: C++20 + Qt 6.12 / QML (Qt Quick Controls 2, стиль Basic), CMake + Ninja.
  Альтернативы (PySide6, Rust+GTK4, Tauri, Slint) рассмотрены и отклонены — обоснование в истории.
- **Собирается и запускается**: `cmake -B build -G Ninja && cmake --build build && ./build/flexitranslate`.
  Бинарь 111 КБ, до первого кадра ~93 мс, RSS ~150 МБ (QML-движок).
- **Экраны**: Перевод (панели + строка языков + статус), OCR (документ с рамками + блоки),
  Диктовка (микрофон/таймер/расшифровка/недавние). Тема — токены, `Ctrl+T`; режимы — `Ctrl+1..3`.
- **Иконка**: `assets/icons/flexitranslate.svg` → PNG 22–512 + моно-версия для трея;
  ярлык `io.github.flexitranslate.desktop`; установлено в `~/.local` (`bin/flexitranslate`).
- **Что пока статика**: данные в окнах — заглушки, бэкенда нет (этап 2). Трей и глобальные
  горячие клавиши — этап 1 (остаток).

### 2026-11-07 (вечер) — настройки и второе окно
- **Настройки** — SQLite `~/.local/share/flexitranslate/flexitranslate.db`, таблица
  `settings(key, value JSON, updated)`: одна строка = один параметр, апдейт точечный.
  Правка из окна, через `--set ключ=значение` или `sqlite3`.
- **Окно настроек** `qml/SettingsWindow.qml`: 6 разделов, карточки, `Ctrl+,`, открывается из
  рейки и трея.
- **Трей** работает: `QSystemTrayIcon`, меню, клик — свернуть/показать. Иконка видна только
  при `QIcon::fromTheme("io.github.flexitranslate")` (IconName в SNI).
- **Главное окно сведено к минимализму** (по просьбе пользователя): шапка с ⚙, панель кнопок
  (`1`, `2`, `3`; лимит `toolbar.limit` 1–12 в настройках; ширина ≥ трёх букв) и два поля.
  Режимы OCR/диктовки и языковая строка убраны из окна до отдельного решения.

## Known Issues

- **Удалённый репозиторий**: `https://github.com/ur3ley/flexitranslate` (private), push по HTTPS
  через keyring `gh`; SSH-ключ к GitHub не привязан.
- **Микрофон/диктовка**: нужен выбор бэкенда STT (whisper.cpp vs облако) — не решено.
- **Wayland**: снимок области экрана только через xdg-desktop-portal (KDE), нужен тест на Plasma 6.
- **Трей и глобальные горячие клавиши** пока не реализованы (остаток этапа 1).
- **Qt Quick Layouts**: не задавать `Layout.preferredWidth` одному элементу RowLayout, если у
  соседа implicitWidth = 0 — сосед схлопывается в 1 px.

## Key Paths

| Путь | Что внутри |
|------|-----------|
| `src/main.cpp` | точка входа: стиль, иконка, dev-флаги, загрузка QML |
| `qml/Main.qml` | всё окно: рейка, три экрана, темы |
| `assets/icons/` | SVG-источник + PNG 22–512 + символическая версия |
| `assets/io.github.flexitranslate.desktop` | ярлык запуска |
| `design/mockup.html` | HTML-макет (источник визуальных решений) |
| `design/screenshots/` | рендеры макета |
| `design/Иконки образец/` | исходный лист вариантов иконок (Gemini) |
| `docs/DESIGN.md` | UI-решения, токены темы, горячие клавиши |
| `docs/ROADMAP.md` | этапы 0–6 |
