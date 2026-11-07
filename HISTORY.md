# History — FlexiTranslate

## Change Log

### 2026-11-07 (вечер) — настройки в SQLite, окно настроек, трей
- **Хранение**: от JSON-файлов на группу отказались по просьбе пользователя («каждый параметр
  отдельно»). Теперь `~/.local/share/flexitranslate/flexitranslate.db`, таблица
  `settings(key PRIMARY KEY, value JSON, updated)` — изменение параметра = UPDATE одной строки,
  файл целиком не перезаписывается. WAL, `synchronous=NORMAL`, дефолты засеваются при старте.
- **Правка**: `flexitranslate --set ключ=значение ...` (тип по литералу: true/false/число/строка)
  либо напрямую `sqlite3`. Значение в базе — JSON `{"v": ...}`.
- **ConfigStore** (`src/configstore.cpp`): `value/setValue/remove/reset/prefix`, сигнал `changed`,
  зарегистрирован в QML как синглтон `Config` (`import FlexiTranslate 1.0`).
- **Окно настроек** (`qml/SettingsWindow.qml`): навигация по 6 разделам (Общие, Перевод,
  Провайдеры, Распознавание, Диктовка, Горячие клавиши), карточки параметров, путь к базе,
  кнопка «Открыть папку». Открывается из рейки (⚙), из трея и по `Ctrl+,`.
- **Трей**: `QSystemTrayIcon` + меню (Показать/Скрыть, Настройки, Выход), клик по иконке
  сворачивает/показывает окно. Иконка в трее заработала только после перехода на
  `QIcon::fromTheme("io.github.flexitranslate")` — без IconName Plasma показывала пустое место.
- **Связано с настройками**: тема, последний экран, автоперевод, провайдер/модель.

### 2026-11-07 — каркас на Qt 6 / QML: окно с тремя режимами + иконка
- **Стек зафиксирован**: C++20 + Qt 6.12 / QML (Qt Quick Controls, стиль Basic). Python-ветка
  прототипа (PySide6) отклонена и удалена; GTK4/Rust рассмотрены и отклонены.
- **Сборка**: корневой `CMakeLists.txt`, `src/main.cpp` (стиль, имена приложения, иконка,
  dev-флаги), QML вшит в бинарь через `qt_add_resources`. Бинарь 111 КБ, старт ~93 мс, RSS ~150 МБ.
- **Окно** (`qml/Main.qml`): рейка режимов (Перевод / OCR / Диктовка), шапка с чипом движка,
  строка языков, две панели-редактора, нижняя строка фактов; экран OCR (картинка с рамками +
  список блоков) и экран диктовки (микрофон, таймер, расшифровка, недавние). Тёмная/светлая тема
  на токенах из `docs/DESIGN.md`, `Ctrl+T` — тема, `Ctrl+1..3` — режимы.
- **Подводный камень Qt Quick Layouts**: если у одного элемента RowLayout задан
  `Layout.preferredWidth`, а у соседа нет (implicitWidth = 0), сосед получает 1 px.
  Не смешивать preferredWidth с «пустым» соседом.
- **Иконка**: векторный источник `assets/icons/flexitranslate.svg` (по мотивам варианта 2 из
  `design/Иконки образец/`), PNG 22–512, символическая моно-версия для трея, ярлык
  `io.github.flexitranslate.desktop`, install-правила (hicolor, `share/applications`).
- Установлено в `~/.local` (`bin/flexitranslate`, ярлык, иконки): иконка видна в заголовке окна,
  предупреждение портала про неизвестный app id исчезло.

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
