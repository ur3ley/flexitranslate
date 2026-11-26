# Настройки FlexiTranslate: хранение и правила записи

Обновлено: 2026-11-26. Относится к `src/configstore.cpp` / `src/configstore.h`,
`qml/Main.qml`, `qml/SettingsWindow.qml`.

## Где и как хранится

- SQLite: `~/.local/share/flexitranslate/flexitranslate.db` (каталог —
  `QStandardPaths::GenericDataLocation`, поэтому `XDG_DATA_HOME` переносит базу
  вместе с `flexitranslate.lock` — так тесты и прогоны с `--grab` не трогают
  пользовательские данные).
- Таблица `settings(key TEXT PRIMARY KEY, value TEXT NOT NULL, updated INTEGER)`:
  одна строка = один параметр, изменение — `UPDATE` одной строки, а не перезапись
  файла. Формат значения — `{"v": <данные>}` (компактный JSON).
- Списочные параметры (`text.profiles`, `image.profiles`, `providers.profiles`,
  `toolbar.buttons`, `ui.resultLanguages`, …) лежат в `v` массивом.

## Чтение: три состояния, а не «пусто»

`ConfigStore::readRaw()` различает:

| Состояние | Что значит | Что делает `value()` |
|---|---|---|
| `Missing` | строки нет | возвращает `fallback` (без лога) |
| `Ok` | JSON разобран, `v` есть | возвращает значение (даже пустой массив) |
| `Error` | ошибка SQL или битый JSON | `qWarning` (ключ, текст ошибки, первые 80 байт сырого значения) + `fallback` |

`value()` сохранена совместимой (её вызывают десятки мест), поэтому отличить
«ключа нет» от «значение не читается» из QML можно `Config.hasKey(key)`.

## Запись: `setValue` и `setProfiles`

`Q_INVOKABLE void setValue(key, value, source = "")` — обычная запись; `source`
нужен только для журнала (QML-функция, миграция, CLI).

`Q_INVOKABLE bool setProfiles(key, list, source)` — запись списков профилей.
Единственный правильный путь для `text.profiles` / `image.profiles`:

1. валидация: массив словарей, у каждого непустой строковый `id`, `id` уникальны;
   иначе `qWarning` и `false`, в БД ничего не пишется;
2. пустой список поверх непустого сохранённого — отказ (`false`, лог);
3. значение в БД не читается — отказ: непрочитанное не затираем (может быть
   восстановимо вручную);
4. перед записью последний **непустой** снимок уходит в `<key>.prev` (тот же
   формат `{"v":…}`);
5. журнал: ключ, было/стало (количество и id), `source`.

## Инвариант сериализации (инцидент 2026-11-25)

После обновления Qt (qt6-base/qt6-declarative 6.12.1) QML стал передавать
JS-массив в `Q_INVOKABLE`-параметр **`const QVariant &`** как `QJSValue`, а
`QJsonDocument::fromVariant(QJSValue)` пишет `null`. Любая запись массива из QML
(`Config.setValue("text.profiles", list)`, `providers.profiles`,
`ui.resultLanguages`, …) записывала `{"v":null}` — профили исчезали, а при старте
`migrateTextProfiles()` создавал дефолтный «Перевод».

Правила, которые не зависят от версии Qt:

- **Из QML в C++ массивы и объекты принимать только как `QVariantList` /
  `QVariantMap`** (или `QJSValue` с явным `.toVariant()`). Параметр `QVariant`
  с массивом — ловушка: результат зависит от того, как текущая версия Qt
  маршаллит JS-значения.
- В `ConfigStore::fromQml()` QJSValue разворачивается через `toVariant()` в
  `setValue()` и по элементам списка в `setProfiles()` — для остальных
  QML-вызовов, которые передают структуры через `QVariant`.
- В `writeValue()` есть жёсткий инвариант: если при не-null входе значение
  сериализуется в `{"v":null}` (неподдерживаемый тип, оставшийся QJSValue), запись
  **отклоняется** — `qWarning` (ключ, метатип, источник), `false`, сигнал
  `changed` не испускается. Тихих null-записей нет.
- Проверено на Qt 6.12.1 (минимальное Qt-приложение, `Q_INVOKABLE`-параметры):
  `const QVariant &` ← JS-массив → `type=QJSValue`, JSON `{"v":null}`;
  `const QVariantList &` ← JS-массив → `size=2`, JSON `{"v":[{"id":"a"},{"id":"b"}]}`.
  Отсюда правило: списочные и объектные параметры из QML — только `QVariantList` /
  `QVariantMap`.

## Как смотреть диагностику

`qWarning`/`qInfo` из `ConfigStore` попадают в stderr, если он терминал; при запуске
из ярлыка (stderr — не консоль) Qt 6 пишет их в **systemd-journal**:

```bash
journalctl -t flexitranslate --since today | grep ConfigStore
# или разово, с выводом в консоль:
QT_FORCE_STDERR_LOGGING=1 flexitranslate
```

Сообщения по профилям: ключ, `source`, было/стало (количество и id), отказы записи,
восстановление из `<key>.prev`, SQL/JSON-ошибки с префиксом сырого значения.

## Восстановление потерянных профилей

- При старте `migrateTextProfiles()` / `migrateImageProfiles()`:
  ключа нет → дефолт; значение не читается (SQL/битый JSON) → **ничего не пишем**;
  значение `null` или пустой список → восстановление из `<key>.prev` (лог
  «восстановлен из …prev»), иначе дефолт.
- Вручную:
  ```bash
  sqlite3 ~/.local/share/flexitranslate/flexitranslate.db \
    "select substr(value,1,200) from settings where key='text.profiles';"
  # вернуть снимок:
  sqlite3 ~/.local/share/flexitranslate/flexitranslate.db \
    "update settings set value=(select value from settings where key='text.profiles.prev')
      where key='text.profiles';"
  ```
  (приложение должно быть закрыто — иначе мешает блокировка одного экземпляра).

## Один экземпляр на базу

`src/main.cpp` держит `QLockFile` в `<GenericData>/flexitranslate/flexitranslate.lock`.
Обычный запуск GUI при занятом локе печатает «FlexiTranslate уже запущен» и
выходит (в GUI — ещё и `QMessageBox`), второй процесс на ту же SQLite не
создаётся. Диагностические/CLI-режимы (`--set`, `--*-test`, `--selftest`) лок не
берут: они работают без UI. UI-флаги (`--open`, `--settings`, `--grab…`,
`--tray-*`) считаются запуском приложения и лок берут — параллельные прогоны
делайте с отдельным `XDG_DATA_HOME=$(mktemp -d)`.
