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
  скриншоты в `design/screenshots/`. Реальный код ещё не начат.

## Known Issues

- **Удалённый репозиторий не создан**: `gh` не авторизован (token invalid), `glab` не установлен.
  SSH к `invent.kde.org` работает (`@oleksandrmikriukov`) — можно создать приватный проект там,
  либо перелогиниться в GitHub.
- **Микрофон/диктовка**: нужен выбор бэкенда STT (whisper.cpp vs облако) — не решено.
- **Wayland**: снимок области экрана только через xdg-desktop-portal (KDE), нужен тест на Plasma 6.

## Key Paths

| Путь | Что внутри |
|------|-----------|
| `design/mockup.html` | макет главного окна (HTML/CSS/JS, без зависимостей) |
| `design/screenshots/` | рендеры макета: translate / ocr / dictation |
| `docs/DESIGN.md` | UI-решения, токены темы, горячие клавиши |
| `docs/ROADMAP.md` | этапы 0–6 |
| `src/` | исходники (пока пусто) |
