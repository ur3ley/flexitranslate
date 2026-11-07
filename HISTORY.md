# History — FlexiTranslate

## Change Log

### 2026-11-07 — старт проекта, макет главного окна
- Имя `flexitranslate` проверено: GitHub (0 репозиториев), AUR (0), PyPI (404), KDE Invent (0).
- Создан независимый проект в `@HOME@/projects/flexitranslate` (не внутри System).
- Каркас: `README.md`, `docs/DESIGN.md`, `docs/ROADMAP.md`, `STATE.md`, `AGENTS.md`, лицензия GPL-3.0-or-later.
- Макет `design/mockup.html`: левая рейка режимов (Перевод / OCR / Диктовка / История / Настройки),
  строка языков, две панели-редактора, нижняя строка фактов, отдельные экраны OCR и диктовки,
  тёмная/светлая тема. Рендеры: `design/screenshots/{translate,ocr,dictation}.png`.
- Разбор исходного окна crow-translate 4.1.0 и обоснование решений — `docs/DESIGN.md`.
- Приватный репозиторий: `https://github.com/ur3ley/flexitranslate` (`main`, commit `19f8a7e`).
  `gh` переавторизован (device flow, keyring), push по HTTPS — SSH-ключ к GitHub не привязан.
