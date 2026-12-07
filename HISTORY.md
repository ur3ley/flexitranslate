# History — FlexiTranslate

## Change Log

### 2026-12-07 — публикация: аудит истории, перезапись, THIRD-PARTY.md
- **Аудит перед Public** (74 коммита, 873 blob'а, включая удалённые): API-ключей,
  токенов, приватных ключей, JWT и паролей в URL не найдено; ключи провайдеров
  живут только в KWallet, `apiKey` в профилях пустые. Отчёт —
  `tasks/secrets-audit-2026-12-07.md` (локальный, не в репозитории).
- **Персональные данные вычищены из всей истории**: скриншот рабочего стола
  `design/screenshots/settings-theme-popup.png` (имя пользователя, домашние пути,
  личные приложения) и корневой dev-ярлык `flexitranslate.desktop` с `/home/...`;
  `/home/<user>` → `@HOME@` в `deploy/flexitranslate.desktop` и `sed` в
  `deploy/deploy.sh` (в `HISTORY.md`/`JOURNAL.md` — `~/`); email автора/коммиттера →
  `160170066+ur3ley@users.noreply.github.com`. Перезапись — `git filter-repo`
  (два прохода + mailmap), затем `reflog expire`/`gc`; SHA изменились.
- **Топология репозитория**: публичный `ur3ley/flexitranslate` (создан заново
  2026-12-07, история чистая); старый приватный `ur3ley/flexitranslate01` хранит
  историю до перезаписи и **подлежит удалению**. Бэкапы до перезаписи —
  `/data/backups/flexitranslate-2026-12-07.bundle` и `flexitranslate-git-2026-12-07/`.
- **Лицензии и сторонний код**: добавлен `THIRD-PARTY.md` — MIT-уведомления для
  `transcribe.cpp` v0.4.2 (`275cd50`, сабмодуль), порта `@handy-computer/models`
  0.2.3 (`SttModels::gradeForWer()`) и снимка каталога `cjpais/Handy`; в README —
  раздел «Благодарности» со ссылками. Чек-лист публикации/апгрейда зависимостей —
  `docs/RELEASE-CHECKLIST.md`.
- **`.gitignore`**: добавлены `.env.*` (кроме `.env.example`), `*.key`, `*.pem`,
  `*.p12`, `*.pfx`, `id_rsa*`, `credentials*`, `*.db`, `*.sqlite*`, `*.local`,
  `*.log`, `*.bak`.
- **Проверки**: сборка и `ctest` 2/2 зелёные; без авторизации старый коммит
  `c8121f4` отдаёт 422, старый скриншот и корневой `.desktop` — 404.

### 2026-11-26 — bugfix: QJSValue/Qt 6.12.1, защита профилей от потери
- **Причина инцидента** (пропали текстовые профили): после обновления Qt
  `qt6-base 6.12.0-5 → 6.12.1-1`, `qt6-declarative 6.12.0-4.1 → 6.12.1-1` QML отдаёт
  JS-массив в `Q_INVOKABLE`-параметр `const QVariant &` как `QJSValue`, а
  `QJsonDocument::fromVariant(QJSValue)` сериализует его как `null`. Любая запись
  массива из QML (`Config.setValue("text.profiles", list)`, `image.profiles`,
  `providers.profiles`, `ui.resultLanguages`) писала `{"v":null}`; профили
  «исчезали», а `migrateTextProfiles()` при старте создавал дефолтный «Перевод».
  Проверено минимальным Qt-приложением и симуляцией бага в регрессионном тесте.
- `src/configstore.cpp/.h`: `ConfigStore::setValue(key, value, source)` —
  `QJSValue → toVariant()` (`fromQml`); инвариант записи: значение, сериализуемое
  в `{"v":null}` при не-null входе (QJSValue/неподдерживаемый тип), **не пишется**
  (`qWarning` с ключом, метатипом, источником; `false`; `changed` не испускается).
  Честное чтение (`Missing`/`Ok`/`Error`) с логом SQL/JSON-ошибок;
  `Q_INVOKABLE hasKey()`, `Q_INVOKABLE setProfiles(key, QVariantList, source)` —
  валидация (непустой строковый уникальный `id`), отказ пустому списку поверх
  непустого, снимок `<key>.prev`, отказ при нечитаемом значении.
- `migrateTextProfiles()`/`migrateImageProfiles()`: ключ есть, но не читается —
  ничего не пишем; `null`/пустой список — восстановление из `<key>.prev`
  (`loadProfilesForMigration`), только потом дефолт. `normalizeImageProfiles()`
  не трогает нечитаемое значение.
- QML (`Main.qml`, `SettingsWindow.qml`): все записи профилей — через
  `Config.setProfiles(...)` с источником (`main.setResultLanguage`,
  `settings.updateTextField`/`flushTextForm`/`flushImageForm`, `add*Profile`,
  `remove*Profile`, `set*Provider`); `false` показывается подсказкой в форме
  (`textProfilesError`/`imageProfilesError`) и `console.warn`. Удаление последнего
  профиля запрещено, удаление проверяет единственное совпадение `id`; добавление
  при `hasKey` и пустом чтении не создаёт новый массив.
- `src/main.cpp`: один экземпляр на базу — `QLockFile` в
  `<GenericData>/flexitranslate/flexitranslate.lock`; занят → «FlexiTranslate уже
  запущен» (stderr + `QMessageBox`, для offscreen только stderr) и выход; CLI/
  диагностические флаги лок не берут.
- Тесты: `tests/configstore_test.cpp` (ctest `config-profiles`) — миграция не
  перезаписывает нечитаемое значение, отказ пустому списку, снимок `.prev`,
  восстановление из `.prev`, битый `.prev` не используется, QML-маршаллинг массива
  и объекта через `QQmlEngine` (валидный JSON, не `null`), отказ записи
  несериализуемого значения. Проверено: сборка, `ctest` 2/2, `qmllint`
  `SettingsWindow.qml` (0 замечаний), живой прогон с `XDG_DATA_HOME=$(mktemp -d)` —
  БД после миграции валидна, второй экземпляр блокируется. Документация —
  `docs/CONFIG.md`.
- Затронуто окружение: `build/` пересоздан с нуля (старый CMakeCache ссылался на
  прежний путь `~/projects/flexitranslate`); `build/shots`, `build/test-data`
  сохранены, ad-hoc node-харнесы `build/test/*.js` (игнорируемая папка) не
  перенесены.

### 2026-11-24 — Установка: версионированная install-зона (~/.local/opt)
- `deploy/deploy.sh` — идемпотентная установка: сборка → `cmake --install` в
  `~/.local/opt/flexitranslate/releases/<YYYYMMDD-HHMM>` → переключение `current`
  (относительный симлинк) → шим `~/.local/bin/flexitranslate` → генерация ярлыка →
  `update-desktop-database` → самопроверки. Флаги `--no-build`, `--check`,
  `--rollback [ts]`, `--force`, `--help`; `FLT_KEEP` (по умолчанию 5 релизов).
- `deploy/flexitranslate.desktop` — эталон ярлыка: `Exec`/`TryExec`/`Icon` в opt,
  `StartupWMClass=io.github.flexitranslate`; `deploy/README.md` — схема, обновление,
  откат, нюансы.
- `src/main.cpp`: `--version`/`-v` и `--help`/`-h` печатаются **до** создания
  `QApplication` — работают без дисплея и без открытия БД настроек.
- `CMakeLists.txt`: `-ffile-prefix-map=${CMAKE_SOURCE_DIR}/=` — в бинаре больше нет
  абсолютных путей исходников (их приносили `__FILE__` из ggml/transcribe.cpp);
  `FLT_VERSION`/`FLT_GIT_COMMIT`/`FLT_BUILD_DATE` — данные для `--version`.
- Проверено: `--version` из `env -i`, `desktop-file-validate` (эталон и установленный),
  `readlink -f` шима → opt, `grep -a ~/projects` по установке = 0 файлов,
  `/proc/<pid>/exe` при запуске → `releases/<ts>/bin/flexitranslate`, `ctest` 1/1.

### 2026-11-22 — Сборка: переносимые бинарники (обход CachyOS-ового x86-64-v4)
- Проблема: на ноутбуке (i7-9750H, максимум x86-64-v3) бинарь падал с
  `CPU ISA level is lower than required`. В ELF стояло требование `x86-64-v4`, хотя код
  собирался без `-march=native`.
- Причина: **crt-объекты CachyOS-овой glibc** (`/usr/lib/Scrt1.o`, `crt1.o`) собраны с
  `-march=x86-64-v4` и штампуют это требование в любой бинарь — GCC и clang одинаково.
  `GGML_NATIVE=OFF` тут ни при чём.
- `scripts/make-dist.sh`: сборка под `-march=x86-64-v2 -mtune=generic`, проверка
  `objdump -d | grep zmm` (AVX-512 быть не должно), снятие ложной ELF-метки
  (`objcopy --remove-section .note.gnu.property`), упаковка `tar.zst` + `update.sh`.
- `packaging/update.sh`, `packaging/ОБНОВЛЕНИЕ.md` — шаблоны для архива обновления;
  `docs/BUILD.md` — сборка, опции CMake, переносимость, диагностика.
- Проверено: чистая сборка под v2 — 0 инструкций AVX-512; ELF-нота без `x86-64-v4`;
  упакованный бинарь проходит `--stt-test` → `STT-OK`.


### 2026-11-22 — Модели STT: оценки и размеры как в Handy, «Доперевести»
- Оценки точности — **порт алгоритма Handy** (`@handy-computer/models` 0.2.3,
  `recommendations.js`): потолки `A 5 % / B 10 % / C 20 % / D 30 %`, подгрейд по `∛2`
  (`error < ceiling/∛2²` → `+`, `< ceiling/∛2` → без знака, иначе `−`), `F` от 30 %,
  минус U+2212. `—` — язык не поддерживается, `?` — язык есть, замера нет.
  Скорость — **без буквы**: `speedLevel` 0–5 и `waitSeconds = 30 / xRT` (полоски).
  Проверка совпадает с их UI: GigaAM `B+ / —`, Whisper Large v3 `A− / A−`,
  Parakeet Ultra `B+ / A−`, Qwen3-ASR (10,3 %) → `C+`.
- Размеры — `formatModelSize` как в их UI: `mb = bytes / 1 MiB` с усечением; `≥1024` →
  ГБ (1 знак, от 10 — 0), `≥100` → целые МБ, иначе один знак; 0 → `—`. GigaAM теперь
  **259 МБ**, Parakeet Ultra 706 МБ, Whisper Large v3 1,6 ГБ.
- Состояния в диалоге: секция «На этом компьютере» видна всегда (в т.ч. «0» с путём
  каталога), подзаголовок «Сейчас: …» (локальный профиль и модель / «Handy (внешний CLI)»),
  «Скачать» / «Продолжить» → «✓ Установлена» (неактивна) + корзина, «Использовать»,
  бейдж «Активна», битый файл — «повреждена» + «Скачать заново» (сверка по размеру).
- Кнопка **«Доперевести (N)»** с выбором профиля перевода (`text.profiles`, включая
  локальную LLM): кэш `sttModels.translations`, ключ `sha1("<язык>\n<текст>")`,
  приоритет `descriptionRu` → кэш → оригинал; прогон последовательный через `Translator`,
  запись по ходу, отмена сохраняет сделанное, чистка осиротевших ключей; при `en`
  переводить нечего.
- Генератор `scripts/gen-stt-models.py`: `--translate` с движками
  `libretranslate|lingva|ollama` и кэшем `scripts/.translate-cache.json` (переводятся
  только новые/изменённые строки, `RU_DESCRIPTIONS` — оверрайды). Каталог пересобран,
  `descriptionRu` у всех 32 моделей с описанием (перевод через локальную
  `translategemma:27b` — качественнее LibreTranslate).
- Проверено: сборка, `ctest` 1/1, qmllint, `--stt-test` → `STT-OK`; кэш переводов
  переживает перезапуск, правка текста делает перевод недействительным (хэш), отмена
  оставляет частичный прогресс.


### 2026-11-22 — STT: режимы движка «встроенный / внешний CLI» (`audio.sttEngine`)
- Новый ключ `audio.sttEngine` ∈ `builtin` | `external`, по умолчанию `builtin`:
  приложение самодостаточно, внешний CLI (Handy/whisper.cpp/…) — только по явному
  переключателю. Профили «чужого» типа видны, но не используются.
- `audio.sttProviderId` трактуется по режиму. Единое правило в трёх местах
  (`qml/Main.qml sttProvider()`, `qml/SettingsWindow.qml audioSttId()`,
  `src/main.cpp resolveSttProfile()`): сохранённый id → (builtin) первый `transcribecpp`
  с существующим файлом модели → первый профиль режима. Молчаливых переключений нет:
  нет модели — «Модель не выбрана — откройте «Аудио → Распознавание речи → Модели»» (rc 4);
  нет внешнего — «Внешний движок не выбран — добавьте его в „Провайдеры“ или
  переключитесь на встроенный».
- Миграция `ConfigStore::migrateSttEngine()` (флаг `audio.sttEngineMigrated`): если
  `sttProviderId` указывает на внешний профиль — `external`; если явного выбора нет
  (как в старых базах, живших на fallback «первый handy») и при этом **нет**
  `transcribecpp`-профиля с существующим файлом модели, а внешний STT-профиль есть —
  тоже `external`; иначе `builtin`. Так обновление не ломает тех, у кого единственный
  рабочий движок — внешний CLI. `sttProviderId` не затирается. Реестр типов:
  `providerTypeIsLocalStt/ExternalStt`.
- Раздел «Аудио»: сегментированный переключатель движка, в `builtin` — профиль/чипы
  `transcribecpp` + «Модели…»/«Настройки…» + предупреждение о модели с кнопкой,
  в `external` — только внешние CLI (без «Модели…»); неактивная часть приглушена
  (`opacity 0.5`) строкой «… — не используются». Бар главного окна на аудио ходит по тем же
  правилам (`profilesForKind("audio")`, `activeIdKeyFor("audio") = audio.sttProviderId`).
- Макет `design/mockup.html#audio` (оба режима, `?engine=`, `?theme=`), снимок
  `design/audio-engine-mockup.png` (2 темы × 2 режима); живые снимки
  `build/shots/audio-engine-{builtin,external,main-builtin,main-external,warn}.png`.
  Dev-флаг `FLT_GRAB_SETTINGS_ENGINE` переключает режим в живом окне перед снимком.
- Проверено на изолированных базах: свежая (builtin, без модели → rc 4; с GigaAM →
  `STT-OK`), только Handy (builtin → ошибка модели, external → `STT-OK` через
  `/usr/bin/handy`), внешних профилей нет → текст ошибки, миграция `handy` → `external`
  с прежним поведением. Сборка, `ctest` 1/1, qmllint чисто, `update_translations`.
  Детали — `tasks/2026-11-22-stt-engine-modes.md`.

### 2026-11-22 — Модели STT: колонки по языкам (как в Handy)
- Таблица моделей перестроена в колонки с заголовками: имя, бейджи (фиксированная под-колонка
  120 px — имена обрезаются по одной границе), по колонке на каждый **выбранный** язык,
  «Скорость» (грейд + полоски), «Размер».
- Языки берутся из поля `lang` профиля, выбранного в `audio.sttProviderId` (порядок профиля);
  пусто → `[язык интерфейса, en]`. Больше 4 языков — 4 колонки по 44 px + чип `+N` со списком
  остальных. Хардкода RU/EN нет.
- Оценка точности — **по каждому языку** из WER FLEURS (`SttModels::accuracyGrade(id, lang)`);
  нет данных для языка → `—` с тултипом «модель не поддерживает». Скорость —
  `SttModels::speedGrade(id)` + `werFor`.
- Фильтр «Для русского» → «Для моих языков» (модель знает хотя бы один выбранный язык);
  в «Доступных» сверху группа «Для ваших языков» (61 из 73), затем «Остальные».
- Диалог адаптируется под окно настроек (`min(880, parent.width - 24)`) — на минимальной
  ширине 880 ничего не обрезается; при 4+ языках ужимаются бейджи, скорость, размер, действия.
- Проверено на наборах `ru+en`, `uk+de+es`, шесть языков (`+N`), один язык, пустой `lang`;
  сборка, `ctest` 1/1, qmllint чисто.


### 2026-11-22 — STT: авто-стоп по тишине, mute и сигналы (этап 5b)
- `src/silencedetector.*`: блоки 20 мс, шум — медиана первых 300 мс, порог
  `max(noise*2.5, 0.005)`, речь — 300 мс выше порога, стоп после `dictation.silenceMs`.
  В `Recorder` — сигнал `autoStopped()` (реакция в QML та же, что у ручного стопа).
- `src/systemaudio.*`: mute выхода на время записи через `wpctl` (fallback `pactl`),
  асинхронный `QProcess` с таймаутом 500 мс, восстановление прежнего состояния; если выход
  уже был замьючен — не размьючивается, при отсутствии утилит — тихо пропускается.
- Обратная связь: `QSoundEffect` + `assets/sounds/rec-start.wav` (660 Гц) и
  `rec-stop.wav` (440 Гц), генератор `scripts/gen-sounds.py`; громкость
  `audio.feedbackVolume`, устройство `audio.outputDevice`; при `feedbackEnabled=false`
  сигналов нет, при отмене по Esc стоп-сигнал не играет.
- QML: поле «Тишина, мс» (300..5000) в блоке «Кнопка записи», видно только для режима
  «Один клик — до тишины»; из тултипа кнопки микрофона убрано «(в разработке)».
- Dev-флаг `--silence-test` (синтетический PCM) и `--check-feedback`.
- Проверено: стоп на 2180 мс при ожидаемых 2200; фраза 200 мс не обрывается; в шумной
  комнате порог поднимается до 0,0116; end-to-end через `module-pipe-source` →
  `DICTATION-OK: Привет! Как дела? Проверка микрофона.`; mute `[MUTED]` на всю запись,
  затем `Volume: 0.34`; `FEEDBACK-OK: start=Ready stop=Ready`; `ctest` 1/1.


### 2026-11-22 — STT: диктовка с микрофона (этап 5a)
- `src/recorder.*` (`Recorder`, QAudioSource): 16 кГц/mono/float32, если устройство не отдаёт —
  нативный формат и ресемплинг; сведение каналов по `audio.inputChannel`
  (`mono|left|right|average`); `audio.micDevice` (пусто — системный вход); `level` (RMS) для
  пульсации, `elapsedMs`, `lastError`, `captured`/`cancel`.
- `src/audioutil.*`: вынесены `sampleAt`/`resampleToRate`/`wav16` из `src/stt.cpp`.
- `Stt::processPcm(pcm, rate, params)` — распознавание без файла: локальный движок сразу в
  worker-поток, для CLI `handy` — временный WAV 16 кГц mono в `<tmp>/flexitranslate` (0700)
  с удалением на всех путях.
- Главное окно: кнопка микрофона подключена — `toggle` (`onClicked`) и `hold`
  (`onPressed`/`onReleased`) по `dictation.buttonMode`, отмена по Esc (`dictation.cancelOnEsc`),
  акцентная заливка + пульсация по RMS + таймер `0:12` во время записи, спиннер на время
  расшифровки; результат вставляется в левое поле (в позицию курсора или в конец), ошибки —
  в notice.
- Dev-флаги `--dictation-test МС`, `--grab-recording`.
- Проверено: `--dictation-test` на C920 → `DICTATION-OK`; детерминированный прогон через
  null-sink + pipe-source → «Проверка микрофона.» для `transcribecpp` и `handy`; несуществующий
  `micDevice` → `DICTATION-FAIL: микрофон не найден`, rc 4, без падения; `ctest` 1/1.
- Осталось (5b/6): авто-стоп по тишине, mute системы, звуковые сигналы, стриминг и тайминги.
- `PLANS.md`: P-20 (захват системного звука через PipeWire monitor), P-21 (стриминг и тайминги).


### 2026-11-22 — STT: менеджер моделей (этап 4)
- Каталог: `scripts/gen-stt-models.py` из `catalog.json` Handy (schema 2, MIT, снимок
  2026-11-22) → `assets/stt-models.json` (73 ASR-модели, WER FLEURS, RTF gpu/cpu),
  ресурс `:/data/stt-models.json`; `docs/DATA-SOURCES.md` + строка в `third_party/README.md`.
- `src/sttmodels.*` (`SttModels`): каталог `<GenericData>/flexitranslate/models` (0700),
  `catalog()` с состоянием (installed/path/sizeBytes/downloading/progress/…), грейдами
  A…C, `pathFor`/`isInstalled`/`download`/`cancel`/`remove`, `installedBytes`/`freeBytes`,
  `formatBytes`/`formatNumber`. Скачивание с Hugging Face (редиректы, `.part`, sha256
  потоково до rename, докачка по `Range`, очередь из одной загрузки), удаление только
  своих файлов, симлинки не трогаются.
- `qml/SttModelsDialog.qml` (900×640): поиск, фильтры, секции «На этом компьютере» /
  «Доступные», грейды с тултипами, размер/лицензия/языки, прогресс и «Отмена», корзина,
  «Использовать», футер «Занято: …», шкала грейдов, подтверждение создания профиля.
- Точки входа: «Модели…» в форме STT-провайдера и в блоке «Распознавание речи» («Аудио»).
  Выбор модели пишет путь в профиль `transcribecpp`/создаёт `Transcribe` + `audio.sttProviderId`.
- Русские описания: `RU_DESCRIPTIONS` в генераторе → `descriptionRu` (17 моделей), в JSON
  и `catalog()`; QML показывает русский текст, если он есть. Бейдж «без RU» у моделей без
  русского (`ru`/`ru-RU`/`ru_RU`). Поиск: перестраивает список на каждый ввод и ищет по
  русскому описанию; dev-хук `FLT_GRAB_MODELS_QUERY` для снимка фильтра.
- Dev-флаги `--stt-models-test`, `--stt-models-cancel-after`, `--stt-models-remove`,
  `--grab-models`. Проверки: MODEL-OK (gigaam-v3-e2e-ctc Q8_0, sha256 сверен независимо),
  докачка, отмена (`.part` удалён), ошибка sha256 (подмена хеша в памяти), удаление,
  `--stt-test` → STT-OK; `ctest` 1/1, qmllint чистый, `update_translations` (45 строк).
- Язык для движка передаётся только из `modelLang` (кроме `auto`) в `Main.qml`/`--stt-test`;
  чипы `lang` — фильтр моделей в UI. Страховка в `Stt::runOne`: при `unsupported language`
  повтор без языка (GigaAM — только русский и отвергает явный код). Проверено на обоих
  вариантах профиля → `STT-OK`.

### 2026-11-22 — STT: локальный движок transcribe.cpp (этап 3)
- `transcribe.cpp` v0.4.2 (`275cd50`, MIT) — git-субмодуль `third_party/transcribe.cpp`,
  пин на теге; инструкция по обновлению и лицензии — `third_party/README.md`.
- CMake: `FLT_STT_LOCAL` (ON/OFF), `FLT_STT_VULKAN=AUTO|ON|OFF` (Vulkan при наличии `glslc` и
  `spirv-headers`, иначе CPU + предупреждение), статическая сборка (`TRANSCRIBE_BUILD_SHARED=OFF`),
  `GGML_NATIVE=OFF` (иначе `-march=native` ломает переносимость бинаря).
- Новый тип провайдера `transcribecpp` («STT · Transcribe (локально)»): модель — путь к `.gguf`,
  проверка = файл существует и читаем; форма провайдера — поле модели с «Выбрать…» и статусом файла.
- `Stt`: ветка `engine` (`handy` — CLI, `transcribecpp` — библиотека). Декодирование
  `QAudioDecoder` сразу в 16 кГц/mono/float (+ windowed-sinc на случай иной частоты), `ffmpeg`
  остаётся аварийным путём. Кэш модели по пути (mmap), инференс в `QThreadPool(1)` с
  прерыванием, >30 с — Silero VAD и склейка сегментов, лог `stt-transcribe`.
- Выбор профиля: `audio.sttProviderId` → первый `transcribecpp` → первый `handy`
  (в `Main.qml` и `--stt-test`).
- Замеры (GigaAM v3 E2E-CTC Q8_0, 272 МБ): 2,75 с → 206 мс полного цикла на Vulkan
  (Radeon 8060S), 55 с → 724 мс (≈76×), 275 с → 4,4 с на CPU (≈62×); текст с пунктуацией.
- Проверено: wav 16 кГц, wav 44,1 кГц, mp3, flac, ogg, m4a; старый путь `handy` → `STT-OK`;
  `-DFLT_STT_LOCAL=OFF` собирается и даёт понятную ошибку; `ctest` 1/1; qmllint чист.

### 2026-11-22 — STT через Handy CLI и раздел «Аудио»
- `src/stt.*` — синглтон `Stt`: `ffmpeg -ac 1 -ar 16000` → WAV, `handy -f <wav> --json`
  (логи в stderr, результат — JSON в stdout), стадии `convert`/`transcribe`, общий таймаут,
  `abort`, tmp-файлы в `<tmp>/flexitranslate` 0700 с удалением на всех путях, `failLater`.
- Тип провайдера `handy` («STT · Handy (Parakeet)», категория `stt`): проверка — бинарь в
  PATH (`providerprobe.cpp`). Модель берётся из Handy, если поле пустое; иначе `--model <id>`.
- Главное окно: аудиофайлы больше не «мёртвая ветка» — `processFiles` кладёт
  `{fileIndex, audio:true}` в очередь, `startStt`/`onSttFinished`, результат в правую панель,
  статусы «Конвертация…»/«Расшифровка…», `audioReadiness`, отмена через `Stt.abort`.
- Раздел настроек 4 переименован в **«Аудио»**: «Распознавание речи» (бар профилей `stt` +
  «Настройки…»), «Озвучка (TTS)» (бар профилей `tts`, выбор пишется в `audio.ttsProviderId` —
  исправлено «берётся первый `qt-tts`»), «Звук» (микрофон/канал/вывод через `AudioDevices`,
  громкость, mute, обратная связь), «Кнопка записи» (режим, отмена по Esc).
- `qml/SttSettingsDialog.qml` — «Настройки распознавания»: языки-чипы (поле `lang` профиля) и
  `modelLang` (`auto`); открывается из раздела «Аудио» и из формы провайдера категории `stt`.
- Новые синглтоны: `AudioDevices` (`src/audiodevices.*`, Qt Multimedia, `Multimedia` в CMake) и
  `Languages` (`src/languages.*`) — таблица языков вынесена из QML в `Config.languages`.
- Новые ключи: `audio.sttProviderId`, `audio.ttsProviderId`, `audio.micDevice`,
  `audio.inputChannel`, `audio.outputDevice`, `audio.feedbackVolume`,
  `audio.muteWhileRecording`, `audio.feedbackEnabled`, `dictation.buttonMode`,
  `dictation.cancelOnEsc`; пустые значения сохраняют прежнее поведение.
- Dev-флаг `--stt-test ПУТЬ` (`STT-OK/FAIL`, код 0/4), учитывает `audio.sttProviderId`.
- Макеты: `design/mockup.html` — менеджер моделей STT (грейды точности/скорости, языки, размер,
  лицензия, три состояния строки), диалог «Настройки распознавания», раздел «Аудио»; скриншоты
  `design/*-mockup.png`. Данные — из каталога Handy (73 ASR-модели, WER FLEURS по языкам, ×RTF).
- Проверено: сборка чистая, `ctest` 1/1, `--stt-test` на 16 кГц/44,1 кГц WAV и mp3 → `STT-OK`,
  `--tts-test` → `TTS-OK`, qmllint без сообщений, переключение TTS на двух профилях проверено.


### 2026-11-13 — P-16: пресеты параметров по семейству модели
- Под полем «Температура» (профили текста и изображений): «Рекомендуется для <family>: <знач.>»
  и кнопка «Применить», если значение отличается. Семейство берётся из детекта шаблона (P-02).
- Рекомендации: gemma 1.0, qwen 0.6, llama 0.6, mistral/phi 0.7, deepseek 1.3 (V3; для R1 — 0.6).
  Пока только температура — `top_p`/`top_k` появятся вместе с P-05.
- Проверено снимком окна: gemma4:e4b с температурой 0 → подсказка «Рекомендуется для gemma: 1»
  и кнопка «Применить».

### 2026-11-13 — P-07: стоп-последовательности по семейству шаблона
- `aiStopSequences(family)` (`src/aimodel.h`): qwen `<|im_end|>`/`<|endoftext|>`, llama
  `<|eot_id|>`/`<|end_of_text|>`, gemma `<end_of_turn>`, deepseek `<｜end▁of▁sentence｜>`/`###`,
  mistral `</s>`, phi `<|end|>`/`<|user|>`; неизвестное семейство — ничего не отправляем.
- Семейство из детекта P-02: `Translator` получил указатель на `ChatTemplate`. Тело запроса:
  `stop` в корне (OpenAI-совместимые) или `options.stop` (нативный Ollama). В лог добавлено `stops`.
- CLI `--translate-test` теперь сам запускает детект шаблона (ждёт до 2.5 с) — стопы и режим
  промпта можно проверять без UI.
- Проверено через прокси на Ollama: qwen3.8 → `stop: ["<|im_end|>", "<|endoftext|>"]`,
  gemma4:e4b → `stop: ["<end_of_turn>"]`, переводы корректные.

### 2026-11-13 — P-03: бейдж возможностей модели у поля выбора
- Под полем «Модель» в профилях текста и изображений: семейство и поддержка system из детекта
  `Templates.info()` — «qwen · system: да» (зелёным), «gemma · только user» (жёлтым),
  «возможности модели определяются…» (серым) до ответа. Пересчёт по сигналу `Templates.detected`.
- Детект запускается при открытии формы, смене модели и при старте (Main.qml). В `ChatTemplate`
  добавлена защита от параллельных запросов (`m_pending`), повторный `detect()` для той же пары
  бесплатен.
- Селектор «Подача промпта» оставлен в форме текста: отдельного раздела «Дополнительно» в UI нет,
  поэтому пункт плана о переносе не делали.
- Проверено снимками окна «Текст»: qwen3.8 → зелёный бейдж `qwen · system: да`,
  gemma4:e4b → жёлтый `gemma · только user`. Сборка, `qmllint`, `ctest` — без ошибок.

### 2026-11-13 — промпт: тег {text} убран из дефолта (в поле его больше не видно)
- Дефолтный текстовый промпт больше не содержит `{text}` в конце: исходный текст дописывается
  автоматически (`\n\n\n` + текст), как и раньше при отсутствии маркера. Форма показывает шаблон
  без тега, вставлять его вручную не нужно.
- Миграция: `text.defaultPrompt` и поля `prompt` профилей, где сохранён прежний дефолт с `{text}`
  (`legacyTextPromptWithTag()`), обновляются — ключ на новый дефолт, профиль на пустую строку
  («используется дефолт»). Пользовательские шаблоны не трогаются.
- `{text}` остаётся поддерживаемым (необязательным): если его вписать, он задаёт место текста
  (обёртка вида `<text>{text}</text>`, инструкция после текста). P-01 работает и без маркера:
  system = весь шаблон, user = текст.
- Подсказка под полем обновлена: «исходный текст добавляется в конец автоматически; {text} не нужен».
- Проверено: свежая БД — в дефолте нет `{text}`; перевод на Ollama уходит с текстом в конце
  (`…into Russian:\n\n\nHello, world.`); миграция старого дефолта очищает поле профиля.

### 2026-11-13 — P-01: разрез промпта на system/user
- Шаблон делится по `{text}`: до — `system`, `{text}` и остаток — `user`. Режим профиля
  `promptMode`: `auto` (system, только если `Templates.info().supportsSystem`), `system` (всегда),
  `user` (прежнее поведение). Поле в схеме текстового профиля + миграция (по умолчанию `auto`).
- `Translator::translate()` получил параметр `systemPrompt`; при непустом значении в `messages`
  уходит `role:"system"` перед user. `Main.qml` режет шаблон (`renderPromptSplit`) и передаёт обе
  части; CLI `--translate-test` повторяет явный режим «system», температура берётся из профиля.
- UI: в форме текста селектор «Подача промпта» (Авто (по модели) / System + User / Только User).
  В лог добавлено поле `system`, в отладке промпт пишется с разделителем `--- user ---`.
- Проверено через локальный прокси на Ollama: `user` → `roles: ["user"]`, `system` →
  `roles: ["system","user"]`, оба варианта переводят (qwen3.8, gemma4:e4b).

### 2026-11-13 — P-02: детект chat template по HTTP
- Новый `src/chattemplate.h/.cpp` (синглтон `Templates`): Ollama `POST /api/show` (берём `template`,
  а в новых версиях — `renderer`/`parser`), llama.cpp `GET /props`, vLLM `GET /tokenizer_info`
  (второй запрос, если `/props` ответил 404). LM Studio/FastFlowLM/Gemini и облачные URL — только
  эвристика по имени модели, к чужим серверам не ходим. Кэш в памяти по `providerId+model`.
- Классификация: семейство (qwen/gemma/llama/deepseek/mistral/phi) и `supportsSystem` — Gemma
  system-роль не поддерживает (ошибка или склейка с user), остальные с явной ролью system — да.
  Результат пишется в диагностический лог записью `template` (семейство, system, источник, endpoint).
- Запуск: `Main.qml` вызывает `Templates.detect()` при старте и при изменении профилей — для всех
  профилей текста и изображений с выбранной моделью.
- Проверено: живой Ollama (`qwen3.8` → qwen/system=true через renderer, `gemma4:e4b` → gemma/
  system=false); llama.cpp и vLLM — на тестовом HTTP-сервере (`/props`, затем `/tokenizer_info`).
- Готово для P-01: `Templates.info(providerId, model)` и `ChatTemplate::cached()` отдают
  `family`/`supportsSystem`/`source`.

### 2026-11-13 — шаг 1: единый реестр типов провайдеров
- Новый `src/providertypes.h/.cpp`: список типов как данные — `id`, подпись (переводится),
  категория (`ai`/`translation`/`tts`/`stt`/`ocr`/`other`), `defaultName`, `defaultUrl`,
  `defaultPath`, признак поддержки выключения reasoning. `ConfigStore` отдаёт его QML как
  `Config.providerTypes` (Q_PROPERTY).
- QML больше не содержит литералов типов: `providerTypeKeys`/`providerTypeLabels` строятся из
  реестра, `categoryOfType`, `providerDefaultName/Url/Path` и `reasoningSupportedFor` берут данные
  оттуда же. C++-миграции используют `providerTypeServesAi()` (категория `ai` + `custom`).
- Добавление нового типа теперь — одна строка в `providerTypes()`; рассинхрон четырёх списков
  (как было с `gemini`) structuralно исключён.
- Строки подписей переехали из QML в C++ с тем же контекстом `SettingsWindow`: `lupdate` их видит,
  переводы сохранены (проверено: 15 строк, 0 незавершённых, английские подписи на месте).
  Проверено снимком окна «Провайдеры»: типы, подписи и значения по умолчанию на месте.

### 2026-11-13 — лог: подсветка записей по уровням и полям
- Просмотр переделан с одного текстового поля на список: цвет уровня (`ERROR` — красный,
  `WARN` — жёлтый, `INFO` — акцент, `DEBUG` — серый) и цвет полей (`error` — красный,
  `note` — жёлтый, `prompt`/`response` — приглушённые).
- `RequestLog` получил `recentEntries()` (список записей с полями и «тоном») и `copyRecent()`;
  кнопка «Копировать» больше не зависит от выделения в текстовом поле — кладёт в буфер тот же
  текст, что виден с учётом фильтра.
- Проверено снимками окна: ERROR/красный `error`, WARN/жёлтый, INFO/синий уровень и
  приглушённый промпт.

### 2026-11-13 — лог: длинные строки, читаемость в редакторах, фильтр деталей
- Записи пишутся «красивым» JSON (поле — отдельная строка), промпт/ответ ограничены 4000
  символами: самая длинная строка файла ~4 КБ вместо 12.5 КБ, Kate больше не открывает его
  «только для чтения». Чтение в приложении больше не построчное: объекты вычленяются из потока,
  поэтому старые компактные записи тоже читаются.
- Фильтр просмотра теперь управляет и деталями: `prompt`/`response` видны только при
  «Всё (с отладкой)», режимы «Без отладки»/«Ошибки и предупреждения»/«Только ошибки» показывают
  метрики.
- Записи о Tesseract (`ocr-tesseract`): executable, языки, режим, код выхода, символы, время,
  распознанный текст на «Отладке».

### 2026-11-13 — лог: записи о Tesseract и перенос длинных строк в просмотре
- Новая запись `ocr-tesseract` (P-13): executable, языки (`-l`), режим `primary`/`fallback`,
  код выхода, число символов, время; на уровне «Отладка» — распознанный текст. Ошибки
  («tesseract не найден», таймаут, пустой текст) пишутся как `ERROR` с исходным сообщением.
- Просмотр лога: длинные значения переносятся по словам (был `NoWrap` — текст уходил за край),
  поле в `ScrollView`; промпт и ответ показываются до 800 символов, метрики — до 160.
- Проверено: `--ocr-test` с `forceOcr` → `INFO ocr-tesseract` (`/usr/bin/tesseract`,
  `rus+eng`, `exit: 0`, `chars: 62`, `ms: 89`) и текст в `response` при отладке;
  с несуществующим путём → `ERROR ocr-tesseract` («tesseract не найден»).

### 2026-11-13 — P-13: диагностический лог запросов (файл + раздел в настройках)
- Новый синглтон `RequestLog` (`src/requestlog.h/.cpp`): файл
  `<GenericData>/flexitranslate/ai-requests.log`, одна запись — JSON на строку, ротация 2 МБ
  (`*.log` → `*.log.1`), `Очистить` удаляет оба. По умолчанию запись выключена.
- Уровни как в обычных логах: `ERROR` (сеть/HTTP/пустой ответ/«только рассуждения»),
  `WARN` (ответ чистил пост-фильтр, пост-обработка OCR без текста), `INFO` (обычный успех:
  endpoint, модель, статус, время, температура, reasoning, размер картинки). Промпт и сырой ответ
  пишутся только на уровне записи «Отладка» (до 8000 символов) — иначе это архив текстов.
- Пишут `Translator::handleReply` и `Ocr` (vision + пост-обработка), с замером времени от
  отправки до разбора.
- Раздел «Диагностика» в настройках: переключатель, уровень записи, путь + «Открыть папку»,
  фильтр просмотра по значимости («Только ошибки» … «Всё (с отладкой)»), «Обновить/Копировать/
  Очистить», просмотр последних 200 записей.
- Заодно исправлен B-11: у `ConfigStore` не было `directory()`, из-за чего кнопка «Открыть папку»
  в «Общих» не работала (ошибка QML) — метод добавлен, им же пользуется лог.
- Проверено: успешный запрос → `INFO` с `status: 200`, `ms`, endpoint; «Отладка» → плюс
  `prompt`/`response`; недоступный провайдер → `ERROR` с `Connection refused`; при выключенной
  записи файл не меняется; раздел отрисован (снимок окна настроек). Детали — `docs/LOGGING.md`.

### 2026-11-13 — триаж реестров и справочников
- `PLANS.md` пере-триажен: закрытые пункты (P-04, P-06, P-08, P-11, P-12, P-14, P-18) перенесены
  в новый раздел «Сделано» с датой и итогом; P-19 — в «Отложено» с условием входа. Обновлены
  конфликты: C-4 и C-5 закрыты, C-2 снят частично (thinking выключается полем, а не `/no_think`),
  C-1/C-3/C-6 остаются актуальными. Очередь на ≤3: P-13, P-01, P-02.
- `NEXT-STEPS.md`: шаги 2–3 помечены сделанными (схема профиля: `temperature`, `maxSide`,
  `chunkChars`; температура и промпт уходят в запрос), следующий — шаг 1 (единый реестр типов
  провайдеров); обновлены снимок архитектуры, узкие места и ориентиры в коде (`src/aimodel.h`,
  `qml/ContextTextMenu.qml`, никакого хардкода `temperature`).
- `STATE.md`: добавлена строка про состояние документов и ссылки на `docs/PROVIDERS-REASONING.md`
  и `docs/IMAGES.md`; заголовок раздела актуализирован на 2026-11-13.

### 2026-11-13 — B-06/P-12: уменьшение картинки перед отправкой, порог в профиле
- Поле профиля изображений «Уменьшать с, px» (`maxSide`): `0` — не трогать, иначе `64..8192`,
  по умолчанию 1568. Схема + миграция (`ConfigStore`), поле в форме настроек, передача в
  `Ocr.process()` (и в `--ocr-test`).
- `shrinkForVision()` в `src/ocr.cpp`: если длинная сторона больше порога — `QImage::scaled` с
  `SmoothTransformation` и сохранение в PNG (JPEG-артефакты портят мелкий текст). Tesseract
  по-прежнему получает исходный файл.
- Почему порог, а не жёсткий ресайз: провайдеры режут картинки сами по-разному (OpenAI — в
  2048×2048 и короткую сторону до 768, Gemini — тайлы 768×768, лимит запроса 20 МБ), поэтому
  пользователь сам решает, где начинать уменьшение. Лимиты и замеры — `docs/IMAGES.md`.
- Сквозной замер (`--ocr-test`, Ollama + qwen3.8, «скан» 4000×3000 с текстом 22 px):
  `maxSide=1568` → ушло 1568×1176 PNG, тело 183 КБ, 50.6 с; `maxSide=0` → 4000×3000 PNG,
  278 КБ, 60.4 с; текст в обоих случаях распознан без потерь.
- Сборка, `qmllint`, `ctest` — без ошибок; i18n: новые строки переведены.

### 2026-11-13 — Ollama: перевод и vision через нативный /api/chat
- Тип `ollama` больше не использует OpenAI-совместимый слой: запросы идут на `/api/chat`
  (`model`, `messages`, `options.temperature`, `think`), ответ разбирается из `message.content`
  (`aiResponseText` понимает и нативную схему, и `message.thinking` для диагностики «только
  рассуждения»). Картинки в vision передаются массивом `images` (base64 без `data:`-префикса).
- Причина: `think: false` — единственный универсальный ключ Ollama — работает только на нативном
  API, compat его молча игнорирует. JSON-поле `think` теперь уходит в каждом запросе при выключенном
  reasoning; при включённом — не отправляется (остаётся настройка модели).
- Проверка сквозь приложение (`--translate-test`, профиль Ollama + qwen3.8): 6.0 с с выключенным
  reasoning против 24.0 с с включённым; оба ответа — валидный перевод.
- `ollamaRoot()` в `src/aimodel.h` отбрасывает хвосты URL (`/v1`, `/api`, `/chat/completions`), так
  что старые профили с `…/v1` продолжают работать; общий хелпер `strippedUrlTails()` делит логику
  с `geminiRoot()`. Документация — `docs/PROVIDERS-REASONING.md`.

### 2026-11-13 — B-08/P-08: выключение reasoning по провайдерам + замер
- Замер на Ollama 0.40.16 (`qwen3.8:latest`, 27B Q4): `reasoning_effort: "none"` на
  OpenAI-совместимом слое работает — 276 → 21 токен, 15.2 → 6.0 с. Нативный `think: false`
  даёт то же (5.8 с), но в compat его игнорируют (276 токенов) — это и есть «известный ключ
  Ollama», он живёт только на `/api/chat`.
- Новый `aiReasoningFields(type, disable)` в `src/aimodel.h`: `ollama`/`gemini`/`openai` →
  `reasoning_effort: "none"`; `fastflowlm` → `think: false` **и** `reasoning_effort` (FLM
  запоминает настройку у модели, поэтому шлём в каждом запросе); `lmstudio`/`custom` — ничего.
- В форме настроек (текст и изображения) переключатель «Включить reasoning» неактивен для
  LM Studio и «своего URL» с пояснением в подсказке: не обещаем то, что провайдер не принимает.
- `docs/PROVIDERS-REASONING.md` — матрица по провайдерам со ссылками на документацию,
  результаты замера и рецепт проверки конкретной модели через curl.
- Сборка, `qmllint`, `ctest`, запуск приложения — без ошибок.

### 2026-11-13 — B-10/P-18: единое контекстное меню для всех текстовых полей
- Новый компонент `qml/ContextTextMenu.qml`: одинаковые пункты и иконки темы (`icon.name`:
  `edit-undo`, `edit-redo`, `edit-cut`, `edit-copy`, `edit-paste`, `edit-delete`, `edit-select-all`),
  строки через `qsTr()` — меню больше не зависит от `qtbase_*.qm`.
- Меню подключено к полю оригинала, полю перевода и просмотру результата (ПКМ перехватывается
  везде одинаково). У read-only полей пункты правки не исчезают, а становятся неактивными, поэтому
  структура меню совпадает; вставка картинкой осталась только у оригинала (`pasteFromClipboard()`).
- Макет: в `design/mockup.html` добавлен блок `.ctx-menu` с иконками, шорткатами и пометкой
  «одно меню для обоих полей» (правило проекта: UI сначала в макете).
- `ContextTextMenu.qml` добавлен в оба списка QML в `CMakeLists.txt` (ресурсы и lupdate);
  переводы en для нового контекста, заодно закрыта висевшая без перевода строка
  «Движок: переводчик · %1». Сборка, `qmllint`, `ctest` и запуск приложения — без ошибок.

### 2026-11-13 — B-01/P-14: единый источник дефолтных промптов
- `ConfigStore` получил `Q_INVOKABLE defaultTextPrompt()/defaultImagePrompt()/defaultImageFallbackPrompt()`;
  внутренние функции переименованы в `builtin*`, чтобы не путались с методами.
- Из QML убраны все копии шаблонов: `SettingsWindow.qml` (бывший `textPromptFallback` — он и был
  причиной B-01: показывал legacy-текст), `Main.qml` (`defaultPromptFallback`,
  `defaultImagePromptFallback`, `defaultImageFallbackPromptFallback`). Пустой ключ `*.defaultPrompt`
  теперь заполняется значением из C++.
- Из `main.cpp` убрана `fallbackTextPrompt()`: CLI (`--translate-test`) берёт дефолт у `ConfigStore`.
- Проверка: приложение стартует без QML-ошибок, `ctest` зелёный, `qmllint SettingsWindow.qml` чист.

### 2026-11-13 — B-03/P-06: пост-фильтр ответа модели
- `aiCleanReply()` в `src/aimodel.h`: снимает парную ```-обёртку (с языком и без, в том числе после
  вступления) и первое вступление отдельной строкой (≤80 символов, оканчивается `:`, из короткого
  списка «Here is the translation», «Translation:», «Вот перевод…», «Перевод:»).
- Консервативно: незакрытые обёртки, фенсы в середине текста и легитимные строки с `:` не трогаются;
  вывод Tesseract не фильтруется; сообщения об ошибках («пустой ответ», «только рассуждения») не маскируются.
- Применяется в `Translator::handleReply` и в обеих ветках `Ocr` (vision и пост-обработка). Прогон на
  11 примерах (преамбулы ru/en, фенс с языком и без, вложенный фенс, `:` в тексте, пустой ответ).

### 2026-11-13 — B-02/P-11: vision переводит, а не транскрибирует; P-04/B-07: temperature в профилях
- **B-02 (P1):** дефолтный vision-промпт переписан с «Read all text in the image and translate…»
  на перевод-первым («Translate all text… Write the translation only, not the original text… If the
  text is already in {target_lang}, return it unchanged»). Прежний текст сохранён как
  `legacyImageTranslatePrompt()` и вычищается из `image.defaultPrompt` и из поля `prompt` профилей,
  чтобы работали новые дефолты. Копии в `SettingsWindow.qml`/`Main.qml` синхронизированы.
- **P-04/B-07:** поле `temperature` (0..2) в схемах профилей текста и изображений + миграция
  (`qBound`), поле «Температура» в форме настроек (DoubleValidator, подсказка), передача в
  `Translator.translate()` (новый параметр с дефолтом 0) и `Ocr.process()` (дефолт 1.0). Три
  хардкода `temperature: 0` убраны. У vision дефолт 1.0 — часть моделей (Gemma) при 0 залипает в
  транскрипции/повторах; у текста дефолт 0 (прежнее поведение).
- Проверка миграции: чистая БД и БД со «старыми» профилями (legacy-промпт, без `temperature`) —
  после запуска промпт сброшен на новый дефолт, `temperature` = 1 (изображения) и 0 (текст).
  Сборка, `qmllint`, `ctest` проходят. B-02/B-07 в `BUGS.md` → «Исправлено» (B-02 требует
  подтверждения на наборе моделей).

### 2026-11-13 — мелкая пачка багов: B-04, B-05, B-09
- **B-04:** проба Lingva больше не зашита на en→ru — `Providers.probe()` принимает `targetCode`,
  QML передаёт целевой язык активного профиля на этом провайдере (иначе первого профиля, иначе
  «en»), URL пробы — `/api/v1/auto/<target>/hello`. Зелёная точка больше не врёт при нерабочем
  направлении.
- **B-05:** пустой целевой язык у MT-провайдеров (`libretranslate`, `lingva`) — явная ошибка
  «не выбран язык перевода» вместо тихой подмены на `en`. Для ИИ-типов `targetCode` не
  используется (язык в промпте), подмена убрана.
- **B-09:** общий `aiResponseText()` в `src/aimodel.h` разбирает `choices[].message.content`
  (строка и массив частей), `choices[].text`, `output_text`, `output[].content[]`,
  `candidates[].content.parts[]`; если текст был только в `reasoning_content` — ошибка
  «модель вернула только рассуждения». Локальная копия `textFromMessage()` в `ocr.cpp` удалена.
- Проверка разбора — прогон на 9 формах JSON (content/части/legacy/output_text/output/gemini/
  reasoning-only/пусто/ошибка). Сборка, `qmllint`, `ctest` проходят; `BUGS.md` обновлён
  (три пункта в «Исправлено»), i18n — две новые строки.

### 2026-11-13 — отдельный тип провайдера «ИИ · Gemini»
- Новый тип `gemini` (пресет, транспорт остался OpenAI-совместимым): дефолтный URL
  `https://generativelanguage.googleapis.com`, подпись в списке типов, категория `ai`
  (`SettingsWindow.qml`), `isAiType` в `configstore.cpp` — профили Gemini годятся и для текста,
  и для vision.
- Каталог моделей — нативный `GET /v1beta/models?pageSize=1000` с ключом в заголовке
  `x-goog-api-key`; `parseItems` оставляет только записи с `supportedGenerationMethods`
  ∋ `generateContent` (было 64 модели, из них половина tts/embedding/image/live) и снимает
  префикс `models/`.
- Пути строятся из одного корня `geminiRoot()` (`src/aimodel.h`): принимает и
  `…/v1beta/openai/`, и `…/v1beta`, и полный `…/chat/completions` — смена типа у готового
  профиля не требует правки URL. Транспорт — `/v1beta/openai/chat/completions`.
- Общий `aiChatEndpoint(type, base)` заменил три локальные копии `aiEndpoint` в
  `translator.cpp` и `ocr.cpp`.
- i18n: `ИИ · Gemini` (en: `AI · Gemini`), `lupdate` без obsolete-строк. Сборка, `qmllint`
  и `ctest` (tray-settings) проходят. Нативный `:generateContent` — отдельным пунктом `P-19`.

### 2026-11-13 — Gemini: короткие имена моделей (фикс HTTP 404)
- Причина 404: `GET /v1beta/openai/models` у `generativelanguage.googleapis.com` отдаёт id в виде
  ресурса (`models/gemini-2.5-flash`), а `chat/completions` ждёт короткое имя — префикс уходил и
  в чипы «Модели (N)», и в поле `model` запроса.
- Новый хедер `src/aimodel.h`: `aiModelName()` срезает ведущие `models/` (регистронезависимо).
- `providerprobe.cpp` (`parseItems`, openai-совместимые): имена нормализуются в списке моделей;
  `translator.cpp` (`translate`) и `ocr.cpp` (`process`) — перед подстановкой в тело запроса.
- `configstore.cpp`: `migrateTextProfiles` / `normalizeImageProfiles` чистят уже сохранённое
  поле `model` — старые профили с `models/…` работают без ручной правки.
- Сборка и `ctest` (tray-settings) проходят.

### 2026-11-11 — реестры планов и багов, разбор подачи промпта (только документы, код не менялся)
- Исследованы реальные `chat_template` моделей: Gemma 2 — `raise_exception('System role not
  supported')`, Gemma 3 — system молча склеивается с первым user-тёрном, Gemma 4 — есть
  `<|turn>system`; Qwen 2.5/3.5 и Llama 3.1+ — штатная system-роль; DeepSeek V3.1/V4 —
  отдельного токена нет, system конкатенируется в префикс перед `<｜User｜>`; Mistral —
  system в первом `[INST]`; TranslateGemma — user-контент обязан быть
  `{source_lang_code, target_lang_code, text}`, плоская строка даёт `raise_exception`.
- Создан `PROMPT-DELIVERY.md`: механика разреза промпта по `{text}` (до — system, `{text}` и
  после — user), крайние случаи (нет `{text}`, только `{text}`, несколько тегов, чанкинг),
  vision-путь (всегда user), UI «бейдж возможностей + селектор Авто/Система/User», детект
  шаблона по HTTP (Ollama `POST /api/show`, llama.cpp `GET /props`, vLLM `GET /tokenizer_info`),
  параметры генерации (`temperature` хардкод `0` в `translator.cpp:246`, `ocr.cpp:395,697`).
- Создан `PLANS.md` — реестр предложений `P-01…P-18` со статусами и разделом конфликтов
  `C-1…C-6` (в частности: температура обязана входить в ключ кэша; `/no_think` и разрез
  промпта конфликтуют; `caps` в реестре типов ≠ фактическая возможность модели).
- Создан `BUGS.md` — реестр дефектов `B-01…B-10`: устаревший дефолтный промпт в форме
  настроек (`SettingsWindow.qml:405`), vision-модели возвращают текст без перевода (фолбэк
  исключён владельцем), нет пост-фильтра ответа, проба Lingva жёстко en→ru, пустой target →
  `en`, сырое изображение без resize, `temperature:0`, thinking не выключается
  (`reasoning_effort` игнорируется), контекстное меню полей разное (своё `ru` без иконок
  слева против штатного Qt `en` с иконками справа — `qtbase_*.qm` не грузятся).
- `NEXT-STEPS.md`: шаги 2–3 уточнены (`temperature` в профили текста **и** изображений, поле в
  UI рядом с «Включить reasoning», пресет по модели), неверная гипотеза про OCR-фолбэк
  заменена на проверяемые; в шапке — ссылки на реестры и правило «≤3 пункта в очереди».
- Сборка не запускалась: изменения только в Markdown.

### 2026-11-10 — геометрия окна: разворот не затирает размер
- `ui.windowWidth`/`ui.windowHeight` сохраняются только когда окно в состоянии
  `Window.Windowed` (`readonly property windowedGeometry`), плюс эвристика для платформ,
  где maximized не виден в `visibility`: ширина в экран и высота ≥85 % экрана считаются
  развёрнутым окном.
- Старый «развёрнутый» размер из базы больше не применяется (окно открывается 1100×720
  или ≤60 % экрана), но и не перезаписывается: новое значение пишется только при
  реальном изменении окна.
- Добавлен ключ `ui.windowMaximized`: развёрнутое состояние запоминается отдельно от
  размера и восстанавливается при старте, поэтому «восстановить» возвращает прежний
  оконный размер. При развороте флаг пишется сразу, «оконное» состояние — с задержкой
  1 с (при закрытии развёрнутого окна WM успевает вернуть геометрию и visibility
  становится Windowed; мгновенная запись false ломала флаг). `onClosing` таймер
  останавливает и не сбрасывает флаг.
- Добавлен `onClosing` — размер дописывается сразу, если с момента ресайза прошло
  меньше 600 мс (дебаунс-таймер мог не успеть).
- Скрытие в трей больше не ломает maximized: `src/main.cpp` запоминает
  `windowStates()` до `hide()` и возвращает их через `setWindowStates()` до `show()`
  (канонический обход QTBUG-69711, как в KWindowConfig/KWindowStateSaver);
  QML-обработчик `onVisibilityChanged` страхует случаи, когда окно скрыли из QML.
- По логу (`window.log`) найдена причина «восстановить не возвращает размер»:
  KWin на Wayland/XWayland приходит с полноэкранной геометрией раньше смены состояния
  (`width/height 2560x1372` при `visibility=Windowed`), и этот размер остаётся
  «нормальным». Добавлен `restoreWindowedGeometry()`: при переходе в `Windowed`
  полноэкранный размер откатывается к `ui.windowWidth/Height`.
- В `src/main.cpp` включён журнал геометрии окна (`logWindowState` →
  `<GenericData>/flexitranslate/window.log`) — только по флагу `--window-log`:
  старт, visibility/states, размеры, экран, закрытие, трей, записи `ui.window*`.
- Проверено на временной базе: 2560×1372 превращается в дефолт и перезаписывается;
  сборка и запуск без QML-ошибок. Поведение на реальном композиторе не проверялось.

### 2026-11-10 — одна картинка в общем поле результата, пакет — списком
- Одиночная картинка выводится в то же поле `dstText`, что и перевод текста
  (`imageFieldMode` = `singleImage`): просто текст, без заголовка и без списка;
  «Сохранить»/«Копировать»/«Прослушать» работают по полю.
- Пакет из нескольких картинок идёт как текстовые файлы: список `<имя>.txt` с бейджем
  TXT, просмотр с «назад», сохранение каждого и экспорт в папку. Смешанные пакеты —
  тоже списком.
- `resultFiles` остаётся источником данных (статусы «готово · N символов», дедуп по url);
  поле одиночной картинки обновляется императивно (`refreshImageResultText()` из
  `onResultFilesChanged`/`onSingleImageChanged`), чтобы не ломать биндинги текстового режима.
- Проверено: сборка и `qmllint` чистые, скриншоты 1 и 2 картинок (`/tmp/opencode/shots/final-img1.png`, `final-img2.png`), список двух `.txt` — как раньше.

### 2026-11-10 — MT-профиль изображений: два режима Tesseract
- Профиль изображений с провайдером `libretranslate`/`lingva`: комбо «Распознавание»
  показывает только два варианта — «Tesseract: только OCR» (`forceOcr`) и
  «Tesseract: OCR + перевод» (`forceTranslate`); старые профили с `fallbackMode:"translate"`
  отображаются как «OCR + перевод», режим пишется в профиль при выборе.
- «Только OCR» больше не переводит распознанный текст: `Main.qml::startImageTranslation`
  выходит без запроса, результат — сырой текст Tesseract; `--ocr-test` ведёт себя так же.
- Проверено локальной заглушкой LibreTranslate: `translate`/`forceTranslate` →
  `TRANSLATED[ru]: HELLO WORLD`, `forceOcr` → `HELLO WORLD` без HTTP-запроса,
  `zh-tw` → `zh-Hant` в теле запроса.

### 2026-11-10 — промпт и reasoning скрыты для машинных переводчиков
- Текстовый профиль: при провайдере `libretranslate`/`lingva` поля «Промпт» и
  «Включить reasoning» больше не показываются (`visible: !sw.textIsTranslator()`,
  `qml/SettingsWindow.qml`), как уже было с «Моделью». Бэкенд эти поля для MT-типов
  игнорирует (`Translator` в ветке LibreTranslate/Lingva берёт только `url`/`to`/текст/api_key).
- Данные профиля не теряются: при смене провайдера на ИИ поля снова видны, значения
  `prompt`/`disableReasoning` остаются в БД.

### 2026-11-09 — принудительный Tesseract для картинок, подсказка в тултипе
- Профиль изображений: комбо «Если ИИ не справился» переименовано в «Распознавание»;
  добавлены режимы `forceOcr` и `forceTranslate` — всегда Tesseract, без запроса к
  vision-модели (сырой OCR или OCR + пост-обработка промптом). Полезно, когда модель
  умеет видеть, но нужно распознавать именно Tesseract.
- `Ocr` получил параметр `forceTesseract`: пропускает vision и сразу запускает tesseract
  с настройками OCR-профиля; ошибки Tesseract в этом режиме без префикса «ИИ: …».
  `--ocr-test` понимает новые режимы (проверено на forceOcr: `OCR-OK`).
- Пояснение «Настройки Tesseract — в разделе «Провайдеры»…» убрано из формы и
  показывается тултипом при наведении на строку; «Промпт для OCR-текста» виден и в
  `forceTranslate`.

### 2026-11-09 — выбор языков результата (фильтр вместо полного списка)
- «Общие» → «Языки перевода»: карточка с кнопкой «Выбрать…» открывает менеджер в две
  колонки (как у Tesseract): слева все языки, справа выбранные; перетаскивание или
  двойной клик, поиск по названию/коду. «Готово» пишет `ui.resultLanguages` — массив
  кодов в порядке таблицы; пустой набор не сохраняется.
- Главное окно фильтрует `languageTable` по `ui.resultLanguages`; без сохранённого
  набора — прежние 17 языков, полная таблица (51) доступна в диалоге; текущий `to`
  профиля добавляется первым, даже если его убрали из списка, чтобы значение не
  терялось. Список и набор по умолчанию передаются в настройки из `Main.qml`
  (`settingsWindow.languageTable`/`defaultResultLanguages`), второй копии таблицы нет.
- `Config.value()` отдаёт sequence, а не JS-массив: чтение набора сделано по `length`
  (`Array.isArray/map` не работают) — иначе фильтр молча сбрасывался на «все».
- Языковая таблица расширена с 17 до 51 базового языка TranslateGemma (55 с вариантами):
  ru/en первыми, дальше по коду; добавлены Estonian, Finnish, Latvian, Lithuanian,
  Hebrew, Hindi, Thai, Vietnamese и др. Коды сравниваются без учёта регистра
  (`fil-PH`), `languageName()` и фильтр это учитывают; хеш в `src/main.cpp` для
  `--translate-test`/`--ocr-test` синхронизирован.
- Промпты (`{target_lang}`) теперь подставляют английское название языка (`Estonian`,
  `Russian`) — так ждёт TranslateGemma и лучше понимают другие модели; в селекторе
  и списках остаётся нативное (`Eesti`, `Русский`). Поле `en` добавлено в таблицу,
  C++-хеш для CLI переведён на английские имена.
### 2026-11-09 — вставка картинки из ПКМ-меню, одиночный перевод перезаписывает вывод
- ПКМ в поле ввода больше не открывает нативное меню `TextArea` (оно умеет вставлять
  только текст и теряет `image/png`). Своё `Menu` в `Main.qml`: Undo/Redo/Вырезать/
  Копировать/Вставить/Удалить/Выделить всё, «Вставить» и Shift+F10/клавиша Menu идут
  в `openPasteMenu()` → `pasteFromClipboard()` (картинка → `addFiles`, иначе текст).
  `persistentSelection: true` держит выделение, пока меню открыто. Новые строки —
  в `i18n/*.ts` (en переведён).
- Правая панель больше не остаётся пустой после «Очистить» слева и новой одиночной
  подачи: `pruneOrphanResults()` (при `addFiles`/`processFiles`) удаляет результаты,
  чьих исходников уже нет. Раньше `resultFiles` копил старые результаты, `singleImage`
  скрывал список, а одиночный просмотр требует ровно один результат — ни одно условие
  не выполнялось (пустое поле при «готово · N символов»). Список результатов дополнительно
  показывается и при `singleImage`, если результатов больше одного.
- Форма профилей («Текст» и «Изображения»): вместо Switch «Отключить reasoning» —
  чекбокс «Включить reasoning» (`ThemedCheckBox` в `SettingsWindow.qml`, индикатор на
  токенах темы). Двойное отрицание «выключено = reasoning включён» путало; теперь галка
  стоит — reasoning включён. Подсказки вынесены в тултипы (`HintTip`): короткие поля
  «Таймаут, сек» и «Размер части» стоят в одной строке общей колонки полей
  (таймаут — первым, пара «размер части» прижата вправо по общей линии), строка reasoning —
  подпись + галка без переносов. Подписи высоких полей («Промпт», «Промпт для
  OCR-текста») прижаты к верху через `FormRow.labelAlign/labelTopMargin`, а не висят
  по центру TextArea. Форма профилей теперь фиксированной ширины: колонка содержимого
  560 px, `minimumWidth: 880` — поля не тянутся и не сжимаются, окно не уже формы.
  На случай узких экранов сохранены `Layout.minimumWidth: 0` у вложенных лейаутов
  и `fillWidth` + `maximumWidth: 260` у комбо.
  Хранение (`disableReasoning`)
  не изменилось, синхронизация формы инвертирована; макет в `design/mockup.html` обновлён.
- Одиночный перевод текста больше не наследует прошлый вывод: `processText()` сбрасывает
  `resultFiles`/`viewIndex`. Раньше после картинки/файлов правую панель выбирали
  `resultFiles`, и результат нового перевода писался в скрытый `dstText` (пустая панель
  с одним тулбаром). Файловый пакет не изменился — по-прежнему `resultFiles`.
- Настройки, тёмная тема: Basic-контролы (`TextField`, `TextArea`, `Button`, `Switch`)
  брали цвета из палитры и в тёмной теме были светлыми (белые поля, тёмный текст на
  тёмном фоне). На корень окна настроек добавлена `palette.*` из токенов `th`, плюс
  `midlight`/`dark` для дорожки `Switch`; проверены все разделы в обеих темах.
  Та же палитра добавлена на корень главного окна — наше ПКМ-меню и тултипы в тёмной
  теме не светлеют. Подключены официальные Qt-скилы (`qt-ui-design`, `qt-qml`, `qt-qml-review`) глобально:
  `~/.config/opencode/skills/` → симлинки на `~/.local/share/qt-agent-skills`.
  По аудиту остались: контраст `th.faint`/`ok`/`warn` ниже WCAG AA (3.0–3.6:1),
  hover-only подсказки, кастомные кнопки без клавиатурного фокуса и `Accessible.name`.

### 2026-11-08 — гибрид OCR удалён: каскад моделей не нужен
- Убраны комбо «Перевод» и «Промпт распознавания», ключ `image.defaultOcrPrompt`,
  поля профиля и пост-провайдер в `Ocr`/`--ocr-test`; `image.schemaVersion` снова 5,
  поля прежней схемы вычищаются при нормализации. Fallback `none|ocr|translate`,
  отдельный «Промпт для OCR-текста» и хранилище tessdata не тронуты.
- Заодно исправлено: `Ocr::finishOk()` копирует текст до `cleanup()` — раньше возврат
  сырого OCR из пост-шага отдавал мусор из освобождённой памяти.

### 2026-11-08 — бар профилей: постоянные желоба под стрелки и привязка к чипам
- Стрелки прокрутки больше не наезжают на чипы: под них всегда зарезервировано
  30 px слева и справа (`Flickable.leftMargin/rightMargin` постоянны), контент не
  сдвигается при появлении/скрытии стрелки.
- После прокрутки колесом, перетаскиванием/фликом и стрелками край подравнивается
  к целому чипу: влево — левый край по началу чипа, вправо — правый по концу;
  подравнивание анимированное (140 мс). Колесо ждёт паузу 140 мс, стрелки листают
  на 0.8 ширины и затем подравнивают.

### 2026-11-08 — менеджер языков Tesseract: две колонки, «Применить», прогресс
- Вместо поля «код языка» — менеджер «Управление моделями…»: слева справочник `tessdata_best`
  (124 языка, нативные названия из `QLocale`, `assets/tessdata-languages.json`),
  справа доступные OCR (скачанные в приложение и системные). Перетаскивание
  (и двойной клик) меняет только локальные списки; системные языки не удаляются.
- Перетаскивание сделано вручную (MouseArea + призрак в координатах диалога):
  штатные `Drag`/`DropArea` давали призрак со смещением выше курсора и не
  принимали бросок. Теперь позиция считается через `mapToItem`, зона сброса
  определяется по координатам колонок; двойной клик работает как раньше.
- «Применить» закрывает диалог и выполняет очередь: сначала удаления, затем
  скачивания по одному (best). В форме провайдера — прогресс-бар и статус
  («Скачивание deu: 45%», «Готово», ошибки не прерывают очередь); по завершении
  обновляются чипы и `tessdataRevision`.
- Вместо текстового поля «Каталог tessdata» с длинной подсказкой — компактная
  строка «Модели Tesseract» с кнопками «Управление моделями…» и «Хранилище…».
  «Хранилище…» — отдельное окно: текущий каталог, число скачанных моделей,
  «Открыть папку» (`QDesktopServices`), «Выбрать…» (FolderDialog), «Сбросить»
  к каталогу приложения. В форме больше нет поля пути и трёхстрочной подсказки.
- Удаление языка теперь поднимает и `providerRevision`: чипы «Языки документа»
  пересобираются, удалённый язык исчезает из списка сразу (раньше чип оставался).
  Если кода не было в поле `lang`, оно не меняется — чипы просто перерисовываются.
- Переключатель «Системные» синхронизируется через `onCheckedChanged`: после первого
  пользовательского переключения binding `checked` ломался, и при повторном открытии
  состояние тумблера расходилось с моделью (список выглядел «не применённым»).
- Состояние тумблера — настройка `tessdata.showSystem` (дефолт true): пишется в конфиг
  сразу при переключении и читается при открытии, поэтому после закрытия диалога и
  перезапуска остаётся выключенным. «Применить» к тумблеру не относится — он только
  фильтрует список, а применяет скачивания/удаления.
- Выключенный «Системные» теперь действительно выключает системные данные, а не только
  скрывает их: чипы «Языки документа» строятся без системных каталогов, `lang` чистится
  от скрытых кодов (при переключении и при выборе профиля), а `Ocr` получает
  `useSystemTessdata=false` и передаёт tesseract только каталог приложения/профиля.
  Системные файлы остаются на месте и доступны другим приложениям; если нужного языка
  локально нет — tesseract вернёт понятное «language not found».
- Переключатель «Системные» в менеджере: выключен — справа только скачанные в
  приложение, системные попадают влево с бейджем «системный». Перетаскивание такого
  языка вправо скачивает `tessdata_best` локально и заменяет системную версию
  (проверено: `rus` 15,3 МБ вместо симлинка, `dataDir` выбирает каталог приложения).
  Чип в «Языках документа» при этом не меняется — просто начинает использоваться
  улучшенная модель.
- `Tessdata`: `catalog()`, `installedCodes()` (без симлинков), `remove(code)`,
  `displayDirectory`; C++-справочник языков в ресурсе `:/data/tessdata-languages.json`.
- Проверено: очередь скачала `fra` (3,97 МБ) из диалога, файл появился в каталоге
  приложения, чипы обновились; диалог отрисован (120 доступных / 4 установленных).

### 2026-11-08 — языки Tesseract в каталоге приложения и их скачивание из настроек
- Новый синглтон `Tessdata` (`src/tessdata.*`): `directory` (CONSTANT),
  `installed(code)`, `download(code, variant)`; данные — `<GenericData>/flexitranslate/tessdata`
  (`~/.local/share/flexitranslate/tessdata`), создаётся при первой загрузке. Скачивание
  `tessdata_best` с GitHub асинхронно (варианты best/std/fast), во временный `.part`
  с переименованием по успеху; при ошибке `.part` удаляется, повторная загрузка
  перезаписывает файл. Сигналы `progress(code, received, total)` и `finished(code, ok, error)`.
  Если `github.com/.../raw` отвечает ошибкой, одна повторная попытка через
  `raw.githubusercontent.com`. Код языка проверяется `^[a-z0-9_]{2,32}$` (пути запрещены).
- Форма «OCR · Tesseract»: поле профиля `tessdata` («Каталог tessdata», пусто —
  каталог приложения, затем системные), кнопка «Скачать язык…» с модальным диалогом
  (код, прогресс в процентах, «Установлен: …», ошибки; по успеху `providerRevision++`
  обновляет чипы). Чипы «Языки документа» вызывают `Providers.tessdataLanguages(path, tessdata)`.
- Цепочка OCR: `Ocr` принимает `tessdataDir`, `TesseractData::dataDir()` ищет каталог,
  где есть ВСЕ языки из `lang`, и `startTesseract` передаёт `--tessdata-dir`;
  каталог приложения первым в `tessdataRoots()`. `Main.qml` и `--ocr-test` передают
  `tessdata` профиля. Dev-флаг `--tessdata-download КОД` (`TESSDATA-OK/FAIL`, код 0/4).
- Проверено: `--tessdata-download eng/deu` в отдельный `XDG_DATA_HOME` (файлы 15,4/8,6 МБ,
  `tesseract --list-langs` видит языки), `--ocr-test` с `lang=deu` и профильным каталогом —
  `OCR-OK` (системного `deu` нет); старый профиль пользователя (`rus+eng`, системный
  tessdata) — `OCR-OK`; `ctest` 1/1; форма и диалог отрисованы offscreen.

### 2026-11-08 — двойной ответ nullguard: промпт «выдай результат только на …»
- Причина дубля — формулировка «translate it into {target_lang}»: если текст уже на
  целевом языке, `h4rithd/nullguard` выдаёт исправленный исходник и «перевод» второй
  копией (проверено curl: RU→RU — 2 копии, RU→EN — 1; gemma4 не дублирует).
- Дефолт `image.defaultFallbackPrompt` переписан: «Fix … then produce the result only in
  {target_lang} ({target_code}) … Return only one result … do not repeat the text».
  Проверено на тексте пользователя: RU→RU — одна копия 2/2, RU→EN — перевод 2/2,
  в том числе с `reasoning_effort:"none"`.
- `normalizeImageProfiles()` обновляет оба прежних дефолта (без «ровно один раз» и с ним)
  и очищает профили, где старый текст сохранился как пользовательский; константы в
  `Main.qml`/`SettingsWindow.qml` синхронизированы с C++.

### 2026-11-08 — отдельный промпт для пост-обработки OCR-текста (fallback)
- У профиля изображений появилось поле `fallbackPrompt` и TextArea «Промпт для OCR-текста»
  под выбором fallback (виден в режиме `translate`): модель получает уже распознанный
  текст, поэтому шаблон просит устранить артефакты, битые слова, пунктуацию и опечатки OCR
  и перевести. Пусто = новый ключ `image.defaultFallbackPrompt` (английский дефолт).
- `Ocr.process(params)` принимает `postPrompt`; пост-обработка использует его, пустой —
  старый `prompt` (совместимость). Главное окно и `--ocr-test` передают `postPrompt`;
  `{text}` подставляет C++, если плейсхолдера нет — текст добавляется в конец.
- «Сбросить промпт» очищает поле до дефолта; значение сохраняется тем же дебаунсом,
  что и обычный промпт. Проверено на `h4rithd/nullguard`: дефолтный и кастомный промпт
  с `{text}` → `OCR-OK`, модель получает текст без картинки.

### 2026-11-08 — fallback изображений: нет / только OCR / OCR + перевод
- Вместо Switch «Если ИИ не справился — Tesseract» у профиля изображений теперь выбор
  `fallbackMode`: `"none"` (ошибка ИИ показывается как есть), `"ocr"` (tesseract отдаёт
  сырой текст) или `"translate"` (tesseract + пост-обработка промптом, обычно перевод).
- Схема image.profiles v5: `fallbackTesseract` заменён на `fallbackMode`; при старте
  `normalizeImageProfiles()` конвертирует старый bool (`true → "translate"`,
  `false → "none"`) и убирает старое поле. Дефолт нового профиля — `"translate"` (как было).
- `Main.qml`, `--ocr-test` и `Ocr` получают режим из профиля; пост-обработка включается
  только для `"translate"`, при `"none"` vision-ошибка не глушится.
- Подсказка в форме ведёт к провайдеру OCR · Tesseract; тултип чипа показывает режим.
- Проверено на модели без зрения (`h4rithd/nullguard`): `none` → `OCR-FAIL` с текстом
  ошибки vision, `ocr` → сырой русский текст, `translate` → английский перевод.

### 2026-11-08 — подготовка картинки перед tesseract (тёмный фон, цветной текст)
- У профиля `type:"tesseract"` появилось поле `preprocess` (Switch «Улучшать изображение»,
  по умолчанию включено). Перед tesseract `Ocr` строит временный PNG: канал R/G/B с
  максимальным разбросом яркости (для цветного текста на тёмном фоне лучше яркости),
  растяжка уровней по 1–99 %, инверсия при средней яркости < 118, увеличение мелкого
  текста до ~1200 px по ширине (×3 максимум). Временный файл удаляется после запроса,
  при любой ошибке подготовки tesseract читает оригинал.
- Флаг передаётся из профиля в `Main.qml`/`--ocr-test` и в `Ocr.process(params)`.
- Проверка на синтетике «тёмный фон + мелкий красный текст»: без подготовки tesseract
  выдавал «великодепные/шитили/пойсках», с подготовкой — «великолепные/шпили/поисках»;
  на чистом тёмном фоне выигрыш минимален, лишних временных файлов не остаётся.

### 2026-11-08 — tesseract-fallback снова переводит (пост-обработка дефолтным промптом)
- При сбое ИИ-зрения tesseract отдавал сырой OCR без перевода, если у профиля изображений
  пустой промпт (а пустой = дефолтный, т. е. перевод). Условие пост-обработки требовало
  «непустой и не дефолтный» промпт — теперь пост-обработка включается для любого
  непустого итогового промпта (`Main.qml` и `--ocr-test` в `src/main.cpp`), ошибка
  пост-обработки по-прежнему отдаёт сырой OCR.
- Проверено на модели без зрения (`h4rithd/nullguard`): vision → HTTP 400, tesseract →
  пост-обработка тем же промптом → перевод на `image.to`.

### 2026-11-08 — Tesseract стал провайдером OCR вместо отдельной вкладки
- Вкладка «Tesseract» удалена: настройки OCR-движка теперь профиль `providers.profiles`
  с `type:"tesseract"`, категория `ocr` («OCR · Tesseract»). Поля: `path` (команда/путь,
  дефолт `tesseract`), `lang` (коды tessdata через `+`), `timeout` (5..600), остальные
  пустые. Схема БД не менялась.
- Новая миграция `ConfigStore::migrateTesseractProvider()` (флаг `tesseract.migrated`)
  вызывается после `normalizeImageProfiles()`: переносит `tesseract.path/languages/timeout`
  в первый профиль `type:"tesseract"` (id `tesseract`, при занятости `-2`, `-3`…). Старые
  ключи остаются в БД. `normalizeImageProfiles()` больше не удаляет tesseract-профили и
  не считает их признаком схемы v3 — профиль переживает перезапуск.
- Форма провайдера: для категории OCR показываются «Команда/путь», «Языки документа»
  (чипы tessdata + всегда доступный ручной ввод `rus+eng`, минимум один язык) и таймаут
  5..600; «Язык» для OCR скрыт. «Найдено: …» показывает путь к бинарю.
- Потребители (`Main.qml`, `--ocr-test`) берут `lang/path/timeout` из первого профиля
  `type:"tesseract"`; старые ключи не читаются. Разделов настроек стало 6, «Горячие
  клавиши» — индекс 5.
- Макет `design/mockup.html`: тип «OCR · Tesseract» и карточка «Пример · OCR (Tesseract)».
  Обновлены en-переводы, STATE.md/README.md. Сборка и ctest — Passed, миграция проверена
  на чистом каталоге и на нестандартных `tesseract.*`, `--ocr-test` → OCR-OK.

### 2026-11-08 — TTS Qt Speech: провайдер qt-tts и прослушивание перевода
- Новый синглтон `Tts` (`src/tts.*`) на `QTextToSpeech`: `engines()`, `available()`,
  `languages(engine)`, `voices(langCode, engine)`, `speak(text, engine, voice, lang)`,
  `stop/pause/resume`,
  свойства `state/speaking/paused/lastError`, сигналы `stateChanged`/`errorOccurred`.
  Движок создаётся лениво и пересоздаётся при смене; локаль — точное совпадение, иначе
  по языку; голос ищется по имени среди голосов выбранной локали; пустой текст/нет
  движков обрабатываются без падения.
- `Providers.probe` для типа `qt-tts` больше не ищет бинарь: проверяет
  `QTextToSpeech::availableEngines()`, items — имена движков.
- В настройках тип `qt-tts` («TTS · Qt (системный)») после `edge-tts`: поле «Движок»
  (пишется в `model`), голос и язык — `ThemedCombo` из списков `Tts`; у piper/edge-tts/STT
  поля прежние. Если движков нет — предупреждение под формой.
- В главном окне кнопка «Прослушать перевод» работает: клик произносит текст результата
  на языке селектора, движок/голос — из первого профиля `qt-tts`; во время речи иконка
  `media-playback-stop` и акцентный цвет, повторный клик останавливает; ошибки — в шапку.
- CMake: компонент `TextToSpeech`, `src/tts.*`, `Qt6::TextToSpeech`. Dev-флаг
  `--tts-test "ТЕКСТ"` (`TTS-OK/FAIL`, код 0/4, таймаут 60 с). Обновлены en-переводы,
  STATE.md/HISTORY.md. Сборка без ошибок, `--tts-test "Привет, мир"` → `TTS-OK`.

### 2026-11-08 — модель и провайдер в профиле: отображение и сохранение
- В БД модели уже хранились по профилям; «одна модель на все» была проблемой отображения:
  ComboBox показывал текст через внутренний `currentIndex`, который после `setModel()`
  (probe/запись) залипал. В `ThemedCombo` добавлен `displayValue` — у ComboBox модели он
  берётся напрямую из `textCurrent.model`/`imageCurrent.model`, поэтому при смене чипа
  показывается модель именно этого профиля, независимо от индексов/placeholder.
- Запись теперь идёт по индексу из сигнала `activated(index)` (а не `currentIndex`), с
  проверкой границ; это же сделано для провайдеров, типа, темы и языка. `ThemedCombo`
  получил `onModelChanged` (managedIndex → currentIndex = valueIndex).
- Провайдерский ComboBox получил `providerDisplayName(id)`: показывает имя провайдера
  (FastFlowLM, DeepSeek, Ollama), а не имя профиля; при отсутствии — «Не найден: id».
- Проверено на копии реальной БД: Text Ollama/NPU/DeepSeek показывают 27b/4b/deepseek-flash,
  Images DeepSeek/Ollama — deepseek-flash/27b; выбор в одном профиле не меняет остальные;
  смена провайдера очищает модель. Сборка/ctest Passed.

### 2026-11-08 — главное окно скрывает профили с недоступными провайдерами
- Главное окно получило `providerStatus`/`providerStatusRevision`/`providersRevision`, подключение
  к `Providers` (started/finished) и debounce-опрос при старте/показе/изменении `providers.*`
  (раньше статусы жили только в настройках).
- `visibleProfilesFor(kind)` оставляет профили с непустым существующим провайдером и статусом
  не `offline`; `idle`/`checking` видны, чтобы до окончания проверки бар не пустел. Бар и
  `inputProfiles` используют этот список; точки статуса добавлены и в главное окно.
- Активный профиль: если он скрыт (провайдер offline/удалён), выбирается первый online;
  `text.activeId`/`image.activeId` перезаписываются только при реальном отличии и не
  затираются, если доступных профилей нет. Подсказка «Нет доступных профилей: провайдер не
  выбран, удалён или недоступен» (для изображений — со ссылкой на вкладку).
- Настройки по-прежнему показывают все профили, включая недоступные. Проверено на временной
  БД (online ollama + offline bogus): в окне только ollama, activeId переключился; все offline —
  пустой бар с подсказкой, activeId сохранён; смена URL провайдера перезапускает опрос.
  Сборка/ctest Passed.

### 2026-11-08 — Ctrl+V: перехват на уровне окна (как в crow-translate)
- QML-шорткат зависел от фокуса: если фокус оставался в `srcText` (в т.ч. скрытом) или
  в read-only `viewText`/`dstText`, событие уходило текстовому полю, а оно картинку
  игнорирует. В crow-translate это решено `eventFilter` на поле ввода: при `hasImage()`
  событие поглощается, иначе идёт нативному paste.
- Сделано то же по смыслу на уровне `QQuickWindow`: `PasteImageFilter` в `src/main.cpp`
  ловит `KeyPress` с `QKeySequence::Paste`, при `hasImage()` ИЛИ `hasUrls()` (Spectacle и
  файловые менеджеры кладут локальный URL) вызывает `pasteFromClipboard()` и возвращает
  `true`; текст не трогает. QML-шорткат/Keys оставлены как fallback, двойной вставки нет
  (перехваченное событие до QML не доходит). Бинарь установлен в `~/.local`.
- Проверено QTest-хуком (удалён): фокус в `srcText` + картинка → 1 файл; текст → одна
  вставка; фокус в read-only результате + картинка → 1 файл; вне полей → 1 файл; повторный
  Ctrl+V → +1. Сборка/ctest Passed.

### 2026-11-08 — вставка из буфера по Ctrl+V
- Добавлен оконный `Shortcut Ctrl+V`: вне текстового поля вставляет картинку из буфера
  (через `Files.saveClipboardImage()` → `addFiles`) или текст, в самом `srcText` остаётся
  нативный Ctrl+V (`enabled: !srcText.activeFocus`) — без двойной вставки. Tooltip кнопки
  дополнен «· Ctrl+V».
- Проверено QTest-хуком (удалён): картинка + Ctrl+V добавляет ровно один файл на нажатие,
  повторный — ещё один; текст в `srcText` вставляется по одному разу. Сборка/ctest Passed.

### 2026-11-08 — индикация пакетной обработки и просмотр картинок
- В GridView миниатюр появился бейдж статуса: «в очереди», «Распознавание…», «Tesseract…»,
  «Обработка текста…», «готово · N символов», «Ошибка»; активная карточка подсвечена
  рамкой, бейдж пульсирует во время обработки, tooltip показывает полный текст ошибки.
  Статус добавлен и на одиночное превью. `Image.cache: true` уменьшает мерцание при
  пересоздании делегатов.
- Двойной клик по миниатюре (и preview в смешанном списке) открывает полноразмерный
  просмотр в левой панели; возврат — одна кнопка «Назад» в тулбаре (иконка `go-previous`
  + подпись, как у текстового просмотра). Заголовок показывает имя, текст исходника и
  одиночная картинка не затронуты.
- Проверено: смоделированные статусы (очередь/распознавание/готово/ошибка), реальный batch
  vision (mid-flight и готовые N), возврат к сетке, текстовый просмотр. Сборка/ctest Passed.

### 2026-11-08 — сохранение: файл для одиночного результата, папка для пакета
- Кнопка «Сохранить» в правой панели теперь явно зависит от пакетности: один исходник/
  результат (в т.ч. после очистки исходника, `fileMode=false`) → SaveFile с `.txt`;
  несколько исходников или результатов → выбор папки и экспорт всех `.txt`.
- Ветвление вынесено в `saveResultAction()` + `batchMode`/`resultForSource()`/
  `singleSaveTarget()`/`saveCanSave`; tooltip «Сохранить результат в файл» / «Сохранить все
  результаты». Пакет активен при хотя бы одном готовом результате; одиночный — при наличии
  результата/текста, иначе notice без пустого диалога.
- Проверено: 1 картинка → SaveFile и корректный `.txt`; 2 картинки → папка и два `.txt`;
  один результат после очистки исходника → SaveFile; пакет с одним готовым результатом →
  папка; текстовый режим → SaveFile.

### 2026-11-08 — сохранение результата: Qt 6 selectedNameFilter
- Кнопка «Сохранить» не открывала диалог: `saveText()` присваивал строку в
  `FileDialog.selectedNameFilter`, а в Qt 6 это групповое свойство (`selectedNameFilter.index`)
  → TypeError до `open()`. Исправлено на индекс (0 — текст, 1 — Markdown), `currentFile`
  заменён на `selectedFile`.
- `saveDialog`/`openDialog`/`exportDialog` получили `parentWindow: win` (модальность/стэкинг
  на Wayland); `onAccepted` проверяет пустой текст/файл и результат `Files.writeText` и
  сообщает об ошибке/успехе, а не молчит.
- Проверено dev-хуком: диалог открывается, `accept()` пишет файл с ожидаемым содержимым;
  TypeError отсутствует. Работает для кнопки в шапке, строки результата и текстового режима.

### 2026-11-08 — результаты картинок, раздельная очистка, вставка из буфера
- Одна картинка → результат сразу текстом в правой панели (без строки-файла и PNG-бейджа);
  несколько картинок → результаты-файлы `<имя>.txt` с бейджем TXT, сохранение/экспорт `.txt`.
- «Очистить» слева чистит только исходник (текст или файлы) и не трогает результаты;
  «Очистить» справа чистит только результаты, исходники и их ошибки остаются. Результаты
  видны даже после очистки исходников (`resultMode`/`hasResults`); статус `done` без
  результата больше не висит.
- Копирование одиночного результата работает и после очистки исходника (берётся
  `resultFiles[0].text`, а не пустой `dstText`).
- Вставка картинки из буфера: `Files.saveClipboardImage()` (QImage → временный PNG
  `$TMP/flexitranslate/clipboard-…png`, иначе первый локальный URL из mimeData); кнопка
  «Вставить» сначала пробует картинку, затем текст. Временные PNG не удаляются автоматически.

### 2026-11-08 — язык и тема в настройках: стабильные модели ComboBox
- Причина бага «выбран English, а в поле System»: `qsTr()` в `model` + `engine->retranslate()`
  пересобирали модель, и Qt сбрасывал `currentIndex` в 0.
- `ThemedCombo` получил `labels`: модель — стабильные id (`system/ru/en`, `system/dark/light`),
  подписи локализуются отдельно. `currentIndex` зависит от `languageRevision`/`themeRevision`
  (инкремент в `Connections` на `ui.language`/`ui.theme`), поэтому выбор сохраняется и после
  retranslate, и после перезапуска; тема не сбрасывается при смене языка.

### 2026-11-08 — OCR/vision: движок и пайплайн обработки картинок
- Новый синглтон `Ocr` (`src/ocr.*`): `process(params)` → id, сигналы `finished` и
  `stageChanged(vision|tesseract|post)`, `abort`. Цепочка: ИИ-зрение через
  OpenAI-совместимый `/v1/chat/completions` (content-массив text + `image_url` data-URL,
  `temperature:0`, `stream:false`, reasoning off, ключ из `Secrets`) либо tesseract
  (`QProcess <file> stdout -l <lang> --psm 3`, таймаут, пустой stdout — ошибка).
- Fallback: при сбое ИИ и включённом `fallbackTesseract` — tesseract с настройками из
  вкладки Tesseract (`tesseract.path/languages/timeout`); если fallback дал текст и промпт
  не дефолтный OCR — пост-обработка текста тем же промптом текстовым запросом к той же
  модели; сбой пост-обработки отдаёт сырой OCR. Ошибки объединяются «ИИ: …; tesseract: …».
- Главное окно: картинка — один элемент общей очереди с текстовыми файлами, статусы
  «Распознавание…/tesseract…/Обработка текста…», результат в правой панели, отмена через
  `Ocr.abort` (кнопка/смена файлов). Dev-флаг `--ocr-test ПУТЬ` (`OCR-OK/FAIL`, код 0/4).
- Проверено: vision (Ollama `gemma4:e4b` → перевод на `image.to`), fallback при пустой модели/
  битом URL (сырой OCR), `fallbackTesseract:false` → только ошибка ИИ, оба движка недоступны →
  `OCR-FAIL` (код 4), отмена и смешанная очередь txt+png.

### 2026-11-08 — профили изображений: вкладка «Изображения» как «Текст»
- `image.profiles` — самостоятельная схема, без связи с `text.profiles`:
  `{id,name,providerId,model,prompt,fallbackTesseract,disableReasoning,timeout}` +
  `image.activeId`, `image.to`, `image.schemaVersion`. Задачу определяет промпт (OCR,
  перевод, переписывание), подстановки `{target_lang}/{target_code}`.
- Форма повторяет вкладку «Текст»: имя, ИИ-провайдер, статус, модель, таймаут 1..3600,
  reasoning, промпт 130 px + «Сбросить промпт», переключатель fallback на tesseract,
  активация/удаление. Провайдер — только ИИ (`ollama/fastflowlm/lmstudio/openai/custom`),
  tesseract из профилей убран.
- Новый раздел 5 «Tesseract» перед «Горячими клавишами» — не провайдер: `tesseract.path`,
  `tesseract.languages` (чипы из tessdata, ручной ввод), `tesseract.timeout`, «Проверить»/
  «Найдено:», заготовка под будущие уникальные настройки.
- Язык результата картинок — `image.to` из селектора главного окна (не из профиля).
  Исправлен замороженный биндинг: `imageTargetCode()` теперь зависит от `profileRevision`,
  поэтому «RU ▾» переключается на «EN ▾» и обратно без перезапуска (результат
  пересчитывается по «Обработать»).
- Исправлен запуск OCR из UI: `startOcr()` вызывал несуществующий `win.textIntOf` и падал
  до `Ocr.process` (кнопка/статус залипали). Теперь таймаут tesseract клампится локально,
  параметры считаются до смены состояния, вызов защищён try/catch с ошибкой в списке и
  продолжением очереди.
  Миграция v3→v4: `to`/`lang`/`fallbackProviderId` из профилей, путь tesseract-провайдера →
  `tesseract.path`, tesseract-провайдеры удаляются, профиль на tesseract переключается на
  первый ИИ; `schemaVersion=4`, идемпотентно. Главное окно пишет `image.activeId`/`image.to`.

### 2026-11-08 — Просмотр исходного файла и сравнение с переводом
- В строке входного текстового файла появилась кнопка «просмотр» (`document-preview`):
  открывает содержимое слева, с кнопкой «назад» в панели действий.
- Просмотр исходника (`sourceViewIndex`) независим от просмотра результата (`viewIndex`) —
  можно держать открытыми оба и сравнивать бок о бок. Текст читается один раз при открытии
  (`sourceViewText`), а не на каждое обновление статуса.
- Индекс просмотра корректируется при удалении файлов, сбрасывается при очистке/добавлении.

### 2026-11-08 — Входные файлы: размер в символах для текста
- Для `.txt`/`.md` в левом списке показывается число символов (`%n символ`, плюрализация),
  а не КБ — чтобы сразу оценить, влезет ли файл в «Размер части» профиля. Для аудио/картинок
  остаётся размер в КБ. `chars` считается при добавлении (`Files.readText().length`) и
  сохраняется при смене статусов/очистке.

### 2026-11-08 — Границы частей перевода и сохранение разделителей
- **`chunkText()` возвращает `{text, tail}`**: `text` — часть без завершающих пробелов и
  переводов строк (уходит в перевод), `tail` — исходные пробельные символы после неё.
  Склейка `parts.map(p => p.text + p.tail).join("")` восстанавливает исходник байт в байт,
  поэтому абзацы, одиночные `\n`, отступы списков и Markdown больше не теряются (раньше был
  `trim()` и склейка через `"\n\n"`).
- **Границы** (последняя в окне лимита, но не раньше `minFill = floor(limit * 0.4)`):
  абзац (`\n\n`) → строка (`\n`) → конец предложения (`. ! ? …`, в т.ч. CJK, + пробел) →
  любой пробел. Крошечных частей нет; если после `minFill` границы в окне нет — ближайший
  пробел в пределах +25 % лимита, и только если пробелов нет вовсе — жёсткий разрез по
  лимиту (гигантский токен/URL; слово не рвём, пока есть пробел рядом).
- **Markdown-ограждения** (` ``` `/` ~~~ `, до 3 пробелов отступа, ≥3 символов): диапазоны
  считаются одним проходом по строкам; блок, влезающий в лимит, не разрезается (переносится
  в следующую часть), блок длиннее лимита режется по переводам строк, затем по пробелам.
- **Очередь/накопление**: `fileQueue: [{fileIndex, chunkIndex, chunkCount, text, tail}]`;
  `appendChunkPart(key, text, tail)` хранит `{text, tail}`, `finishChunk` склеивает через
  `joinChunkParts()` — без `"\n\n"`. Прогресс «Перевод… (2/5)», отмена, ошибки и результаты
  после последней части — без изменений. Пустой/пробельный текст — без запросов.
- **Настройки**: подсказка к «Размер части, символов» дополнена: режется по
  абзацам/предложениям, разделители сохраняются, контекст между частями не сохраняется.
- **Проверки**: `cmake --build build`, `qmllint qml/*.qml`, `--selftest` на временном
  `XDG_DATA_HOME`, `ctest` — ок; node-харнес `build/test/chunk-bounds-test.js` (71) и
  `chunk-test.js` (84) — 0 провалов; `i18n/flexitranslate_en.ts` — 0 `unfinished`,
  `ru.ts` — lupdate.
- Ограничения прежние: контекст между частями не сохраняется, лимит — в символах, не токенах.

### 2026-11-08 — «Размер части»: лимит поднят до 1 000 000 символов
- Поле `chunkChars` ограничивалось 100 000; для моделей с большим контекстом этого мало.
  Верхняя граница поднята до 1 000 000 (QML-валидатор, `clampChunkChars`, миграция C++).
  Напоминание: это **символы**, не токены (~4 символа ≈ 1 токен); ранее сохранённые
  значения выше 100 000 были зажаты — их нужно ввести заново.

### 2026-11-08 — фикс: поля формы текстового профиля не сохранялись при клике по чипу
- `flushTextPrompt()` расширен до `flushTextForm()`: перед сменой профиля/раздела и при
  закрытии окна сохраняются имя, таймаут, «Размер части, символов» и промпт. Раньше
  `TextArea`/`TextField` ждали потери фокуса, а клик по чипу (MouseArea) фокус не снимал —
  правки «Размер части» не попадали в конфиг.

### 2026-11-08 — Отмена обработки из UI и перевод длинного текста частями
- **Отмена**: пока `win.translating`, кнопка в шапке — «Отменить» (фон `th.panel2`, рамка и
  текст `th.warn`, hover светлее), активна; клик и `Ctrl+Enter` вызывают `processAll()`,
  который при `translating` отменяет (`cancelTranslation(true)`), иначе запускает обработку.
  `Translator.abort()` текущего запроса, очередь чистится, `queued`/`translating`
  сбрасываются, готовые результаты не трогаются, `translating=false`; в правом поле на
  2,5 с placeholder «Перевод отменён». В покое кнопка снова «Обработать» (disabled без контента).
- **`chunkChars` в профиле текста**: максимальный размер части в символах, `0` — не разбивать,
  дефолт `6000` (~4 символа ≈ 1 токен). Схема профиля:
  `{id,name,providerId,model,to,prompt,timeout,disableReasoning,chunkChars}`;
  `ConfigStore::migrateTextProfiles()` добирает 6000 старым профилям и нормализует 0..100000,
  `Main.qml`/`SettingsWindow.qml` — `clampChunkChars()`. В настройках («Текст») — поле
  «Размер части, символов» с подсказкой, сохранение по `onEditingFinished`.
- **Алгоритм `chunkText(text, limit)`** (`Main.qml`): короткий текст/`limit <= 0` — один кусок;
  иначе граница ≤ limit — `\n\n` (абзац), затем `\n`, затем конец предложения (`. ! ?` +
  пробел), иначе жёсткий разрез по limit. Пустые куски не возвращаются, края срезаются
  (`trim`), предохранитель — 1000 частей (иначе `null` → «слишком большой текст»).
- **Очередь стала плоской по частям**: `fileQueue: [{fileIndex, chunkIndex, chunkCount, text}]`
  (`fileIndex < 0` — текстовое поле), один запрос за раз, накопление в `chunkParts`
  (`"text"`/`String(fileIndex)` → массив). Файл: статус «Перевод… (2/5)», `upsertResult` и
  `state:"done"` — только после последней части, склейка `"\n\n"`; ошибка любой части →
  `error` с текстом, оставшиеся части файла пропускаются (`dropChunks`), очередь идёт дальше.
  Текстовое поле: placeholder «Перевод… 2/5», после последней части — склейка в `dstText`.
  Отмена между частями срабатывает сразу (`pendingRequestId` сбрасывается).
- Переводчики (LibreTranslate/Lingva) режутся так же — каждый кусок отдельным запросом.
  Контекст между частями не сохраняется (части независимы), лимит — в символах, не токенах.

### 2026-11-08 — Файлы: результаты только после обработки, прогресс во входном списке
- Модель файлового режима разделена: `sourceFiles` (`url,name,ext,size,state,error`) — входные
  файлы и их статус; `resultFiles` — **только готовые** переводы (`text,chars,done:true`).
  `syncResults()` (создавал «готовые» результаты сразу при добавлении) удалён.
- Добавление файлов больше не создаёт результаты и не стирает уже полученные: новые строки
  входят со статусом «не обработан», текущий перевод отменяется, промежуточные статусы
  (`queued`/`translating`) сбрасываются.
- «Обработать» в файловом режиме: картинки/аудио получают `ocr`/`stt`, текстовые — `queued`,
  затем по одному `translating`; результат добавляется/обновляется по `url` только после
  успешного `finished` (`done` + «готово · N символов»), ошибка — `error` с текстом в статусе
  входного файла (в результаты не попадает). Дубликатов по `url` нет.
- Левая панель (`FileRow`): под именем размер и статус («в очереди», «Перевод…», «готово ·
  N символов», «Ошибка: …», «OCR/расшифровка ещё не подключена»). Правая панель показывает
  только `resultFiles`; пока их нет — подсказка «Результаты появятся после обработки».
- `removeFile` удаляет входной файл вместе с его результатом (и закрывает просмотр, если он
  был открыт); `clearResults` чистит результаты и сбрасывает статусы, файлы остаются;
  `clearFiles` — всё. Сохранение/«Сохранить все» работает по готовым `resultFiles`,
  `viewIndex` — индекс в `resultFiles`.

### 2026-11-08 — «Сохранить все результаты»: выбор папки вместо одного файла
- Общая кнопка сохранения в файловом режиме открывает `FolderDialog` и раскладывает каждый
  готовый результат отдельным файлом с исходным именем/расширением (`.md`/`.txt`, для
  остальных — `.txt`). Конфликты имён разрешаются суффиксом « (2)», « (3)».
- Склейка всех переводов в один `.txt` убрана; в шапке на 6 секунд показывается итог
  («Сохранено файлов: N» / ошибки).
- `FileService`: `childUrl()` и `exists()` для записи набора файлов в выбранный каталог.

### 2026-11-08 — Сохранение результата с исходным расширением (.md)
- Для текстовых результатов имя и расширение берутся из исходного файла (`README.md` →
  `README.md`, а не `README.md.txt`): диалог переключает фильтр на Markdown и `defaultSuffix`
  на `md`. Для картинок/аудио результат по-прежнему `.txt`.
- Добавлен `resultSaveName()`; сохранение из списка и из просмотра файла используют его.

### 2026-11-08 — Drag & drop файлов в главное окно
- На всё окно добавлен `DropArea`: файлы из файлового менеджера можно перетащить в любое
  место — они попадают во входную панель как через «Открыть файлы»; во время перетаскивания
  показывается подсказка-оверлей «Отпустите файлы…».
- Каталоги и не-файлы отбрасываются (`Files.isFile`), дубликаты по URL не добавляются.

### 2026-11-08 — фикс: промпт текстового профиля не сохранялся
- `TextArea` промпта сохранялся только при потере фокуса, а клик по чипу профиля фокус не
  снимал — затем `syncTextForm()` затирал правку, и в другой профиль она не попадала.
  Теперь промпт сохраняется с дебаунсом 500 мс по вводу и принудительно перед сменой
  профиля, уходом из раздела и закрытием окна; `textFormSyncing` не даёт принять
  программное заполнение формы за правку пользователя.

### 2026-11-08 — Главное окно: очистка результата, иконки по теме, копирование
- «Очистить» в панели ввода использует тематическую метлу `edit-clear-all`; в панели
  результата добавлена зеркальная кнопка «Очистить перевод»/«Очистить результаты» —
  чистит поле или сбрасывает переводы файлов (входные файлы остаются), отменяя текущий запрос.
- В панели результата зеркально панели ввода: сначала «Очистить», затем «Копировать»
  (порядок иконок как у «вставить → очистить»).
- «Прослушать перевод» — иконка динамика `audio-volume-high` (в Breeze `audio-speakers` —
  это колонка, которая в 17 px читается как чёрный квадрат) вместо стрелки play.
- Кнопка «Копировать перевод» раньше не имела обработчика: теперь копирует результат в буфер
  (`selectAll` → `copy` → `deselect`).
- Поля ввода/результата: `TextArea` в `ScrollView` получил ширину по `availableWidth` и
  `height: max(availableHeight, implicitHeight)`, горизонтальная прокрутка отключена
  (`ScrollBar.AlwaysOff`). Убрана горизонтальная полоса под полем ввода (её давало длинное
  placeholder-сообщение), поля ведут себя одинаково.
- Сохранение: диалог предлагает имя `<профиль>_<дата>(<время>).txt`
  (например `NPU_2026-11-07(23-22).txt`) в «Документах». Раньше `currentFile` задавался как
  `file://имя` (без пути) — Qt игнорировал его, и поле имени оставалось пустым. Добавлен
  `Files.suggestedSaveUrl()` (`QStandardPaths::DocumentsLocation`, fallback — домашний каталог).

### 2026-11-08 — Перевод текста подключён: Translator, «Обработать», очередь файлов, dev-флаг
- Новый синглтон `Translator` (`src/translator.{h,cpp}`, QML `Translator`): `translate()`
  возвращает id запроса, результат — `finished(id, ok, text, error)`. `QNetworkAccessManager`,
  атомарный счётчик id, `abort(id)`; повторных ответов по одному id нет.
- Endpoints: AI (`ollama|fastflowlm|lmstudio|openai`, `custom`/неизвестный) —
  `…/v1/chat/completions` с защитой от второго `/v1` и от уже вставленного
  `/chat/completions`; `libretranslate` — срез хвостового `/translate` + `POST /translate`;
  `lingva` — срез хвостового `/api` + `GET /api/v1/auto/{target}/{percent-encoded text}`.
- Тело AI: одно user-сообщение `{role:"user",content:prompt}`, `temperature:0`, `stream:false`,
  при `disableReasoning` — `reasoning_effort:"none"`; ключ из `Secrets` (кэш сразу, иначе
  `load()` и продолжение по `loaded`), `Authorization: Bearer` только для AI, у
  LibreTranslate — `api_key` в JSON. Таймаут профиля 1..3600 с через `setTransferTimeout`.
- Разбор: AI — `choices[0].message.content` (запасной `choices[0].text`), LibreTranslate —
  `translatedText`, Lingva — `translation`. Ошибки: `error.message`/`message` из тела, иначе
  `HTTP <code>`, сеть — `errorString()`; пустой/некорректный JSON — понятный текст.
- «Обработать» (`Ctrl+Enter`) в `qml/Main.qml`: проверка активного профиля, провайдера, URL и
  модели (для AI) с понятными ошибками в поле результата; на время запроса `translating`,
  кнопка и плейсхолдер показывают «Перевод…», повторные клики игнорируются; `finished`
  сверяется с `pendingRequestId`. Файловый режим переводит текстовые файлы последовательно
  (очередь, статусы `queued/translating/done/error`), картинки/аудио остаются `ocr`/`stt`;
  смена/удаление файлов отменяет текущий запрос. Просмотр, сохранение и счётчики сохранены.
- Dev-флаг `--translate-test "ТЕКСТ"` (`src/main.cpp`): активный/первый текстовый профиль,
  его провайдер, рендер промпта, один запрос; печать `TRANSLATE-OK: …`/`TRANSLATE-FAIL: …`,
  код 0/4.
- i18n: `update_translations` (11 новых строк в QML + 4 в `Translator`), `en.ts` переведён
  (0 `unfinished`), `ru.ts` — lupdate. Новые строки — через `qsTr()`.
- Проверка: сборка Ninja; `qmllint Main.qml`; `--selftest`; `ctest` (`tray-settings` зелёный);
  живой Ollama (`translategemma_4b_128k:latest`) `--translate-test "Hello, world!"` →
  «Привет, мир!»; mock-сервер: connection refused, неверная модель (`error.message`), пустой
  ответ, таймаут (1 с), LibreTranslate (`/lt/translate`, тело `q/source/target/format`),
  Lingva (`/api/v1/auto/de/Hello%20there`), варианты URL с `/v1`, `/chat/completions`,
  `/translate/`, `/api/`; UI offscreen: «Перевод…» и ошибка в поле, файловая очередь
  (2 текста + картинка → `done/done/ocr`). Временный UI-хук и mock-сервер удалены.

### 2026-11-08 — фикс: «Настройки…» из трея не открывались
- `openSettings` в `qml/Main.qml` получил параметр `sectionIndex` (для dev-флага
  `--settings-section`), из-за чего `QMetaObject::invokeMethod(qmlRoot, "openSettings")`
  из `src/main.cpp` перестал находить метод по сигнатуре и молча ничего не делал.
- Вернул `openSettings()` без аргументов (трей, Ctrl+, кнопка в шапке), а вариант с разделом
  вынесен в `openSettingsAt(sectionIndex)`; dev-флаг использует его.
- Чтобы это не повторялось: в `src/main.cpp` добавлен `--check-tray-settings` (нажимает
  пункт трея и проверяет, что окно настроек реально открылось, exit code 3 при провале) и
  CTest-тест `tray-settings` с отдельным `XDG_DATA_HOME`. Запуск: `ctest --test-dir build`.

### 2026-11-08 — Текст: профиль без исходного языка, таймаут, reasoning и шаблон промпта
- Схема профиля текста: `{id,name,providerId,model,to,prompt,timeout,disableReasoning}`.
  Из профиля убран `from` (исходный язык модель определяет сама); `to` — только целевой
  язык, задаётся в главном окне селектором `RU ▾`. Новые поля: `timeout` (1..3600 с, дефолт
  120) и `disableReasoning` (bool, дефолт `true`) — оба применяются при будущем HTTP-запросе.
- `ConfigStore::defaults()`: новый ключ `text.defaultPrompt` — английский шаблон
  (`You are a professional source text to {target_lang} ({target_code}) translator… {text}`;
  предыдущая версия дефолта в старых базах и профилях заменяется автоматически, только при
  точном совпадении — правки пользователя не трогаются).
  `migrateTextProfiles()` больше не выходит сразу у мигрированных баз: у существующих
  профилей убирает `from` и добирает недостающие `to/timeout/disableReasoning` (значения
  пользователя не перезаписываются, `timeout` вне диапазона зажимается), пустой `prompt`
  заполняет дефолтом только при одноразовой миграции; если ключа `text.defaultPrompt` нет —
  добавляет его. Новый профиль создаётся сразу с `to:"ru"`, `timeout:120`,
  `disableReasoning:true`, `prompt: text.defaultPrompt`.
- QML-форма «Текст»: убраны поля «С какого»/«На какой»; добавлены «Таймаут, сек»
  (`IntValidator` 1..3600, зажим при уходе фокуса) и Switch «Отключить reasoning» с
  подсказкой «Для reasoning-моделей: не тратить токены на рассуждения». Промпт — TextArea
  130 px с подсказкой «Подстановки: {target_lang}, {target_code}, {text}» и кнопкой
  «Сбросить промпт» (пишет `text.defaultPrompt` в профиль). Пустой `prompt` показывается
  дефолтным, но не затирается при уходе фокуса (сохраняется только изменённый текст).
  Высота поля промпта растёт по содержимому (минимум 120 px) — весь шаблон виден, а длинный
  текст листается вместе со страницей настроек (раньше поле было фиксированным 130 px и
  обрезало промпт).
  В `readTextProfiles()` добавлены дефолты `to/timeout/disableReasoning`; для пустых
  строк — новый `textOr()` (у `textOf` в настройках `""` не заменялось fallback'ом).
- Главное окно: `readTextProfiles()` нормализует новую схему (`clampTimeout` 1..3600),
  `setResultLanguage()` по-прежнему пишет `to` активного профиля, сохраняя
  `prompt/timeout/disableReasoning`. Добавлены `defaultPrompt` (ключ `text.defaultPrompt`),
  `languageName(code)` (нативное название из `languageTable`, неизвестный код — верхним
  регистром) и `renderPrompt(text, profile?)` — подставляет `{target_lang}`/`{target_code}`/
  `{text}` по активному профилю (пустой промпт → дефолт, неизвестные плейсхолдеры остаются
  как есть, `$&`/`$1` в тексте не интерпретируются, нет `{text}` — текст дописывается в конец,
  как в crow-translate). Пока из «Обработать» не вызывается.
- Dev-флаги: `--settings-section N` (открыть нужный раздел настроек) и `--grab-settings ПУТЬ`
  (снимок окна настроек без композитора) — для визуальной проверки формы.
- i18n: lupdate `-no-obsolete` (5 новых строк, 3 устаревшие удалены), `en.ts` переведён
  (0 unfinished: `Disable reasoning`, `For reasoning models…`, `Empty — the default prompt
  is used`, `Placeholders: …`, `Reset prompt`), `ru.ts` — lupdate.
- Документация: STATE (схема профиля, место языка, подстановки, `renderPrompt`),
  `design/mockup.html` (форма «Текст» без языков, таймаут/reasoning/подстановки/сброс).
- Проверка: сборка; `qmllint Main.qml SettingsWindow.qml` без вывода; `--selftest` (offscreen);
  миграция на временных `XDG_DATA_HOME` (старый профиль `from/to:""/prompt:""` → `to:"ru"`,
  `timeout:120`, `disableReasoning:true`, `from` убран, `text.defaultPrompt` создан;
  новая база → профиль с дефолтным промптом; повторный запуск не перезаписывает
  пользовательские значения, `timeout:9999` зажат до 3600); node-тест логики
  (`build/test/prompt-test.js`, функции извлечены из QML): **52 проверки, 0 провалов** —
  подстановки ru/zh/неизвестный код, пустой промпт, `{source_lang}` остаётся, спецсимволы,
  нормализация профилей, сброс промпта, `setResultLanguage`; снимки формы (пустой промпт →
  дефолт, свой промпт, английский UI) и главного окна (`DE ▾` из `to`, чип профиля).

### 2026-11-08 — Главное окно: профили по типу входа и язык результата
- `ProfileBar` вынесен из inline-компонента `SettingsWindow.qml` в отдельный файл
  `qml/ProfileBar.qml` (корневой `Item`, `property QtObject theme`; цвета — из токенов
  `theme.panel/panel2/line/text/dim/accent/accentSoft/bg`). В «Провайдерах» и «Тексте»
  используется `ProfileBar { theme: th; … }` — вид и поведение прежние, `reveal()` работает.
- Главное окно: вместо панели пресетов «1 2 3» — бар профилей текущего **типа входа**.
  `detectInputKind()`: есть файлы → картинки (`image`, приоритет) → аудио (`audio`) →
  текст (`text`); без файлов — всегда `text` (даже при пустых полях). `profilesForKind()`:
  `text` → `text.profiles`, `image`/`audio` → пусто (`image.profiles`/`audio.profiles`
  зарезервированы под OCR/STT). Если профилей нет — неброская подсказка: для текста
  «Добавьте профиль во вкладке „Текст“», для остальных «Профили для этого типа входа ещё
  не настроены»; «Обработать» остаётся на месте.
- Активный профиль главного окна — `text.activeId`; клик по чипу пишет его, `activeMarkId`
  даёт «✓», `currentId` подсвечивает. Если `text.activeId` пуст/невалиден — активным
  становится первый профиль и значение записывается (`ensureActiveProfile()` при старте и
  на каждое изменение `text.*`); панель подкручивается к активному чипу (`reveal`).
  Реактивность — по счётчику `profileRevision` (Config.value не реактивен).
- Язык результата в панели действий правого поля — `qml/LangSelector.qml`: компактная
  пилюля `RU ▾` (28 px, radius 8, `panel`/`line`, hover `panel2`), по клику Popup со списком
  17 языков (нативные названия + код, `Overlay.overlay`, скролл, открывается вверх, если
  снизу нет места), тултип «Язык результата». Выбор пишет `to` (нижний регистр) активного
  профиля копией массива `text.profiles`. Код вне списка добавляется первым, чтобы значение
  не терялось. Селектор виден только для текстового входа без файлов и при наличии профиля.
- Удалены чтение `toolbar.buttons`/`toolbar.limit` и `activePreset` из главного окна; из
  «Общих» убрана карточка «Кнопок на панели (максимум)». Ключи `toolbar.*` в БД оставлены
  (совместимость, `ConfigStore::defaults()` не менялся).
- i18n: 4 новые строки (`Язык результата` — контекст LangSelector; `Профиль %1`, подсказки
  панели — Main), `en.ts` переведён (0 unfinished), `ru.ts` — lupdate; 4 устаревшие строки
  пресетов удалены `-no-obsolete`.
- Документация: STATE (главное окно, профили/язык, следующий шаг), этот HISTORY,
  `design/mockup.html` (чипы профилей + «Обработать» над полями, пилюля RU в панели перевода).
- Проверка: сборка; `qmllint` (Main, SettingsWindow, ProfileBar, LangSelector) без вывода;
  `--selftest` (offscreen); `--grab` главного окна на временном `XDG_DATA_HOME` (тёмная/
  светлая темы, 8 профилей, переполнение и `reveal`, image/audio/text-файлы, код языка вне
  списка); логика из `Main.qml` прогнана node-тестом (46 проверок: клик по чипу, смена языка,
  невалидный `activeId`, fallback языка, `detectInputKind` для всех расширений).

### 2026-11-08 — Вкладка «Текст»: профили провайдер-модель-языки-промпт
- Раздел «Перевод» переименован в «Текст» (навигация, заголовок, `.ts`); позиция та же —
  индекс 2. Старые ключи `translate.*` остаются в БД, но UI их больше не читает.
- Новая схема: `text.profiles` — массив `{id,name,providerId,model,from,to,prompt}`,
  `text.activeId` — профиль для главного окна, `text.migrated` — миграция выполнена.
  Ключи добавлены в `ConfigStore::defaults()` (пустой список, пустой activeId, false).
- Одноразовая миграция `ConfigStore::migrateTextProfiles()` вызывается в `main.cpp` после
  установки переводчика и до `app.exec()`: создаёт профиль `default` с именем «Перевод»
  (`qsTr`-перевод через `QCoreApplication::translate("SettingsWindow", …)`), `providerId` —
  `translate.provider`, если такой профиль провайдера есть, иначе первый провайдер, иначе
  пусто; `model` — `translate.model`, языки `translate.from|to` (дефолты `auto`/`ru`),
  `prompt` пустой. `text.activeId = "default"`, `text.migrated = true`. Если профилей нет, а
  `text.migrated` уже true — создаётся такой же профиль без переноса значений (модель пустая).
  Идемпотентно (повторный запуск не дублирует), старые `translate.*` не удаляются.
- QML «Текст»: бар профилей (точка статуса провайдера — серая/зелёная/красная/жёлтая,
  скрыта без провайдера, красная у удалённого; галочка «✓» у `text.activeId`; выбор чипа —
  только для правки), «Добавить…» с мини-диалогом имени (id — уникальный слаг:
  `a-z0-9`/`-`, кириллица и только цифры → `profile`, `profile-2`, …), форма профиля
  (имя; провайдер — только ИИ и переводчики, удалённый показывается «Не найден: id»;
  модель — из `providerStatus[providerId].items`, сохранённая первой, пустой список —
  «— нет данных —» + подсказка, у LibreTranslate/Lingva поле скрыто; «С какого»/«На какой»;
  промпт TextArea, сохранение по уходу фокуса; «Использовать для текста»/бейдж активного;
  «Удалить» с подтверждением и предупреждением для активного).
- Бар чипов вынесен в inline-компонент `ProfileBar` (Flickable + стрелки + колесо +
  `reveal()` + `minChipWidth` по TextMetrics «WWW»): свойства `items`, `currentId`,
  `idRole`/`labelRole`, `activeMarkId`, `statusColorFor`, `tooltipFor`, `statusRevision`,
  сигнал `activated(string id)`. На него переведены и «Провайдеры» (вид/поведение прежние).
  `statusRevision` — счётчик изменений `providerStatus`: цвет точки и списки моделей
  читаются через функции, и без явной зависимости привязки не пересчитывались.
- Автоопрос провайдеров добавлен для `section === 2` (список моделей/точки), прежние
  триггеры (`section === 1`, открытие окна, правка `providers.*`) сохранены.
- i18n: 19 новых строк, `flexitranslate_en.ts` переведён (0 unfinished), `ru.ts` — lupdate.
- Документация: STATE (раздел «Текст», следующий шаг — подключить `text.activeId` к
  «Обработать»), `design/mockup.html` (раздел «Текст» с баром и формой, переключение
  разделов в макете настроек).
- Проверка: сборка; `qmllint` (Qt 6.12) — только допустимые `unqualified access`;
  `--selftest` ok; миграция на копии боевой БД (`XDG_DATA_HOME`): до — `translate.*`,
  после — `text.profiles/default`, значения совпали (`providerId=ollama`,
  `model=gemma3:12b`, `auto`/`ru`), повторный запуск не дублирует; `migrated=true` без
  профилей → пустая модель; `translate.provider` вне списка → первый провайдер.
  Сценарии на временном стенде (offscreen `grabToImage`): добавление/переименование/удаление
  профиля, удаление активного, пустой список провайдеров, провайдер без моделей, удалённый
  провайдер, переводчик без поля модели, переполнение бара и подкрутка к новому чипу;
  раздел «Провайдеры» после выноса бара выглядит и работает как раньше.
- Не сделано (следующий шаг): главное окно и `processAll()` не трогали — реальный
  HTTP-перевод по `text.activeId`.

### 2026-11-08 — Читаемые id профилей и запись в KWallet в UI
- Новый `Secrets::makeId(name, type)` (`Q_INVOKABLE`): id профиля — слаг из имени: нижний
  регистр, всё кроме `a-z0-9` → `-`, повторы схлопываются, `-` по краям обрезаются, максимум
  32 символа; если латиницы нет (кириллица, только цифры) — берётся тип (`openai`, `piper`, …),
  для `custom` — `provider`; занятый id (профиль или `providers.secretIds`) получает суффикс
  `-2`, `-3`, … Слаг после суффикса тоже ≤32. `addProviderProfile()` в QML больше не генерирует
  `"p" + Date.now().toString(36)`, а вызывает `Secrets.makeId(name, type)`. После создания id
  не меняется: переименование профиля ключ в KWallet не ломает.
- Одноразовая миграция `Secrets::migrateReadableIds(ConfigStore*)` — вызывается в `main.cpp`
  сразу после `migrateProfiles()`, до `app.exec()`. Профили с id по регэкспу `^p[a-z0-9]{5,}$`
  получают слаг из текущего имени; если ключ есть (`providers.secretIds` или `hasApiKey`),
  секрет переносится `ReadPasswordJob` → `WritePasswordJob` (тот же секрет,
  `setInsecureFallback(false)`) → `DeletePasswordJob`, и только после успеха обновляются профиль
  и `providers.secretIds` (old → new, кэш `Secrets` для старого id сбрасывается). Иначе —
  только переименование. Любая ошибка: сообщение в stderr без секрета, профиль не меняется,
  только что записанный новый ключ удаляется (откат), повтор при следующем старте.
  Идемпотентно; профиль с ещё не перенесённым открытым `apiKey` пропускается.
- QML («Провайдеры»): под полем API-ключа мелкая подпись `Запись в KWallet: provider/<id>`
  (`th.faint`, 11 px, `Text.ElideMiddle`) — id в форме и в KWalletManager совпадают.
- i18n: 2 новые строки (`Запись в KWallet: provider/%1`, ошибка таймаута keyring),
  `flexitranslate_en.ts` переведён (0 unfinished), `ru.ts` обновлён lupdate.
- Проверка: `cmake --build build`, `qmllint qml/SettingsWindow.qml` — без замечаний;
  `QT_QPA_PLATFORM=offscreen ./build/flexitranslate --selftest` ok (ready_ms=1, RSS ≈87 МБ);
  скриншот формы профиля (offscreen `grabToImage`) — подпись видна под ключом.
  Правила слага на отдельной БД (`XDG_DATA_HOME=/tmp/opencode/slugtest`): `My Fancy Server!!` →
  `my-fancy-server`, `DeepSeek` → `deepseek`, `Кириллица` → `openai`, `Кириллица2` → `provider`,
  `2024` → `openai-2`, два `Test` → `test`/`test-2`, `Ollama` при занятом `ollama` →
  `ollama-2`, длинное имя → 32 символа без хвостового `-`; повторный запуск ничего не меняет.
  Реальная БД (резервная копия в `/tmp/opencode/flexitranslate.db.bak-*`): профиль
  `pmw6sacps` (`DeepSeek`) → `deepseek`, в KWallet осталась одна запись `provider/deepseek`
  (старой нет), `providers.secretIds == ["deepseek"]`, `orphanCount() == 0`, ключ рабочий —
  `GET https://api.deepseek.com/v1/models` через `kwallet-query -r provider/deepseek` → 200,
  в UI статус «Онлайн». Временных записей в KWallet не создавалось.
- Ограничения: кириллическое имя без латиницы → id по типу (не по имени); один и тот же тип у
  нескольких профилей даёт `openai`, `openai-2`, …; переименование профиля id не меняет.

### 2026-11-08 — Учёт секретов в keyring и автоочистка «сирот»
- Новый ключ конфига `providers.secretIds` — массив id профилей, для которых в keyring могла
  остаться запись (`Secrets` теперь получает `ConfigStore*`; `main.cpp` передаёт его в
  конструкторе). Успешный `store()` добавляет id в список, успешный `remove()` (включая
  `EntryNotFound`) — убирает; миграция старых `apiKey` идёт через `store()`, поэтому её id тоже
  учитываются. Сами секреты в конфиг не попадают — только id.
- `Secrets::orphanCount()` — число id из `providers.secretIds`, которых нет среди
  `providers.profiles`; `Secrets::pruneOrphans()` — `remove()` для каждого такого id (успешное
  удаление само чистит список, ошибки остаются до следующего старта). При старте `main.cpp`
  вызывает дочистку через `QTimer::singleShot(0, …)` — уже в цикле событий, после миграции.
  Сигнал `orphansChanged(count)` + Q_PROPERTY `orphans` для реактивности QML.
- QML («Провайдеры»): над формой, только при `orphanSecretCount > 0`, неброская строка
  «В KWallet остались ключи удалённых профилей: N» и кнопка «Удалить лишние»
  (`Secrets.pruneOrphans()`); ошибка — текстом в стиле строки статуса ключа, после успеха строка
  исчезает. Число пересчитывается по `providerRevision` (правки `providers.*`) и сигналу
  `orphansChanged`; id с уже запущенным удалением не считаются сиротами, чтобы строка не мигала
  при обычном удалении профиля. В диалоге удаления профиля с `hasApiKey` — строка
  «API-ключ также будет удалён из KWallet.».
- `design/mockup.html`: та же строка для сирот над карточкой профиля. i18n: 4 новые строки,
  `flexitranslate_en.ts` переведён (0 unfinished), `ru.ts` обновлён lupdate.
- Проверка: `cmake --build build` (инкрементально) и `qmllint qml/SettingsWindow.qml` без
  замечаний, `--selftest` ok (ready_ms=1, RSS ≈87 МБ). Сценарий на отдельной БД
  (`XDG_DATA_HOME=/tmp/…`) с живым KWallet: `store()` → id в `providers.secretIds`; удаление
  профиля + `remove()` → id исчезает; эмуляция неудачного удаления (профиль убран, id остался) →
  `orphanCount() == 1`, `pruneOrphans()` удаляет запись и чистит список; заведомо неверный id без
  записи тоже чистится (`EntryNotFound` = успех). Реальные ключи (в т.ч. `provider/pmw6sacps`) не
  трогались: в боевой БД ключа `providers.secretIds` нет, тестовые id удалены. Сквозной прогон
  приложения с `providers.secretIds=["ghost-profile"]` — стартовая дочистка убрала id сама.

### 2026-11-08 — API-ключи в KWallet (qtkeychain)
- API-ключи провайдеров больше не лежат в SQLite открытым текстом: новый слой
  `src/secrets.{h,cpp}` (QML-синглтон `Secrets`) хранит их в системном keyring через
  `qtkeychain-qt6` — KWallet, service `flexitranslate`, ключ `provider/<id профиля>`.
  В `providers.profiles` остаётся только флаг `hasApiKey`; `setInsecureFallback(false)`
  обязателен, иначе qtkeychain мог бы сложить секрет открытым текстом в QSettings.
- API `Secrets`: `store(id, secret)` (пустой — удалить), `remove(id)`, `load(id)` (кэш → сигнал
  `loaded`), `isLoaded(id)`, `cached(id)`, `keyringAvailable()`. Сигналы `stored/loaded/removed`
  несут `(id, ok, error)`, сам секрет в сигнале не передаётся — только через `cached()`.
  `EntryNotFound` при чтении/удалении = штатный успех с пустым секретом. Ошибки keyring
  (нет backend, отказ пользователя) приходят текстом, приложение не падает.
- Одноразовая миграция `Secrets::migrateProfiles(ConfigStore*)` вызывается в `main.cpp` до
  `app.exec()`: непустые `apiKey` из профилей пишутся в keyring, после успеха профиль
  переписывается (`apiKey = ""`, `hasApiKey = true`). Ошибка — предупреждение в stderr без
  самого ключа, ключ остаётся в БД (идемпотентно, пустые не трогаются).
- `ProviderProbe`: конструктор принимает `Secrets*`; `probe(id, type, url, path, timeoutSec)`
  без `apiKey` — ключ берётся из `Secrets` (кэш сразу, иначе `load()` и продолжение запроса по
  сигналу `loaded`; поколение запроса отсекает устаревшие/отменённые). Ошибка keyring — запрос
  без ключа.
- QML («Провайдеры»): поле «API-ключ» всегда пустое; плейсхолдер «API-ключ (хранится в KWallet)»
  или «ключ сохранён в KWallet — введите новый, чтобы заменить»; по `onEditingFinished` текст
  уходит в `Secrets.store()` и поле очищается. Кнопка «Удалить ключ» (отдельной строкой, только
  при `hasApiKey`), строка статуса («Ключ сохранён в KWallet» / «Не удалось сохранить: …»),
  предупреждение «KWallet недоступен, ключ не сохранён в защищённом хранилище», если в БД
  остался открытый ключ. Удаление профиля удаляет и его ключ из keyring.
- Права файла настроек: после открытия БД — `0600` (плюс `-wal`/`-shm`), каталог
  `~/.local/share/flexitranslate` при создании — `0700`.
- CMake: `find_package(Qt6Keychain REQUIRED)`, `Qt6Keychain::Qt6Keychain`, новые файлы в
  `qt_add_executable`. i18n: 18 новых строк (контексты `Secrets`/`SettingsWindow`) переведены в
  `flexitranslate_en.ts` (0 unfinished), `ru.ts` обновлён lupdate. `design/mockup.html` —
  строка API-ключа в новом виде. `STATE.md` — «Провайдеры», Known Issues, Key Paths.
- Проверка: сборка и `qmllint` чистые, `--selftest` ok (ready_ms=3). Миграция на копии БД:
  `apiKey` исчез из профиля, `hasApiKey: true`, секрет читается `kwallet-query` из
  `flexitranslate/provider/ollama` (тестовая запись удалена). При недоступном keyring
  (битый DBus) — приложение работает, в stderr предупреждение без ключа, ключ остался в БД;
  в UI видны ошибка сохранения и предупреждение. Скриншоты offscreen: состояние «ключ сохранён»,
  кнопка «Удалить ключ», предупреждение при недоступном KWallet.

### 2026-11-08 — «Провайдеры»: статусы проверки, категории типов, модели
- Точка в чипе профиля теперь статус, а не «активный»: зелёная — онлайн, красная — недоступен,
  серая — не проверялся, жёлтая — идёт проверка; тултип с текстом статуса. Понятие «активный
  провайдер» удалено полностью (`providers.activeId` не используется и убран из дефолтов C++;
  в чужих базах ключ остаётся, но игнорируется). Чип выбирает профиль только для редактирования.
- Типы с категориями: ИИ (`ollama`, `fastflowlm`, `lmstudio`, `openai`), TTS (`piper`,
  `edge-tts`), STT (`whispercpp`), перевод (`libretranslate`, `lingva`), `custom`. Комбо
  показывает «ИИ · Ollama», «TTS · Piper» и т.д.; набор полей зависит от категории: ИИ/перевод —
  URL, таймаут, API-ключ (+ блок моделей/языков), TTS — команда/путь, голос, язык, STT —
  команда/путь, модель/путь к модели, язык. Схема профиля расширена `path`, `voice`, `lang`
  (дефолт `""`); поле `model` осталось в схеме. «Модель по умолчанию» из формы ИИ убрана.
- Новый слой проверки `src/providerprobe.{h,cpp}` — QML-синглтон `Providers`:
  `probe(id, type, url, path, apiKey, timeoutSec)`, `abort(id)`, `clear()`, сигналы `started(id)`
  и `finished(id, online, items, error)`. API-ключ передаётся как `Authorization: Bearer`
  (у LibreTranslate — параметром `?api_key=`). Endpoints: Ollama `/api/tags` (`models[].name`),
  OpenAI-совместимые `/v1/models` (`data[].id`), LibreTranslate `/languages` (`code`/`name`),
  Lingva `/api/v1/en/ru/hello`; TTS/STT — `QStandardPaths::findExecutable` (дефолты `piper`,
  `edge-tts`, `whisper-cli`). Таймаут проверки зажат в 2..10 с, повторный probe отменяет старый,
  ошибки сети/JSON приходят текстом в `error`.
- URL нормализуется: базовый адрес можно вставлять вместе с версией — `…/v1` (DeepSeek и др.),
  `…/api` (Ollama), `…/translate` (LibreTranslate) — сегмент не дублируется. Без этого
  `https://api.deepseek.com/v1` превращался в `/v1/v1/models` и проверка врала.
- QML: автоопрос всех профилей при открытии окна/раздела и после правки профиля (дебаунс
  400 мс, только когда окно видимо) + кнопка «Проверить» в форме; статусы и списки хранятся в
  мапе `providerStatus` (в конфиг не пишутся). У ИИ — read-only блок «Модели (N)», у переводчиков —
  «Языки (N)» с ограничением, у TTS/STT — найденный путь. Токены темы `ok`/`warn`.
- CMake: компонент `Network`, `Qt6::Network`, новые файлы в `qt_add_executable`. Макет
  `design/mockup.html` обновлён (статус-точки, «Проверить», модели, пример TTS). i18n: 37 новых
  строк переведены в `flexitranslate_en.ts`, `ru.ts` обновлён lupdate.
- Проверка: сборка и `qmllint` чистые, `--selftest` ok; парсинг probe проверен на локальном
  mock-сервере (Ollama/OpenAI/LibreTranslate/Lingva, 404, exec найден/не найден) и на живом
  Ollama (7 моделей); формы ИИ/TTS/STT/перевод сняты скриншотами (временный код удалён).

### 2026-11-08 — «Провайдеры»: произвольные профили провайдеров
- Раздел настроек переделан: бар чипов-профилей вверху (как панель пресетов в главном окне —
  прокрутка стрелками/колесом, `StopAtBounds`, ширина по тексту, но не уже трёх букв) и кнопка
  «Добавить…» в стиле «Обработать». Активный провайдер помечен точкой в чипе, выбранный чип —
  тот, что редактируется ниже.
- Профиль: имя, тип (Ollama / FastFlowLM / LM Studio / OpenAI-совместимый / Другой), URL,
  таймаут, API-ключ (скрытый ввод), модель по умолчанию, «Сделать активным», «Удалить»
  с подтверждением. Добавление — мини-диалог с именем и типом, имя подставляется по типу.
- Хранение: `providers.profiles` (массив объектов `{id,name,type,url,timeout,apiKey,model}`) и
  `providers.activeId`; id нового профиля — `"p" + Date.now().toString(36)`. Старые ключи
  `providers.<id>.url|timeout` оставлены для совместимости, `translate.provider` не менялся.
- QML: `Config.value()` не реактивен — чтение через функцию + `providerRevision`, которую
  увеличивает `Connections.onChanged` для ключей `providers.*`.
- Мини-диалоги — своя модальная карточка на токенах темы (окно настроек — `Window`, без
  `Overlay.overlay`), Esc сначала закрывает диалог, потом окно.
- Правка контейнера: у `ScrollView` в настройках задан `contentWidth: width`. Без этого при
  контенте уже окна ScrollView брал `implicitWidth` содержимого, и колонка с
  `anchors.horizontalCenter` уезжала влево (проявилось на новом разделе).
- Макет `design/mockup.html`: в `#view-settings` вместо заглушки — навигация разделов и
  раздел «Провайдеры» (бар чипов + «Добавить…» + карточка профиля).
- i18n: 28 новых строк, `update_translations` + переводы; `en.ts` — 116/116 без `unfinished`.

### 2026-11-08 — фикс: «свёрнутый старт» и тема при запуске
- В `Component.onCompleted` переменная `args` использовалась до объявления → `ReferenceError`,
  обработчик обрывался: не применялась тема (окно стартовало тёмным) и не срабатывал старт
  свёрнутым. `args` объявлена первой строкой.
- Проверено: при `ui.startMinimized=true` окна нет, из трея показывается; тема «Системная»
  применяется сразу (светлая на светлой системе).
- Dev-флаг `--tray-toggle` — программно нажать «Показать/Скрыть окно» в трее.


### 2026-11-08 — «Запускать свёрнутым»
- Новая настройка `ui.startMinimized` (Общие → «Запускать свёрнутым»): при старте приложение
  живёт только в трее, главное окно не показывается.
- Главное окно создаётся скрытым и показывается в `Component.onCompleted`, если настройка
  выключена (флага `--show`/`--grab` принудительно показывают).
- Строки переведены на английский.


### 2026-11-08 — окно настроек больше не дочернее
- `SettingsWindow` объявлялся внутри `ApplicationWindow` → Qt делал его transient-окном главного,
  и при скрытом главном окне из трея настройки не открывались.
- Теперь окно создаётся лениво через `Qt.createComponent(...).createObject(null)` — независимое
  top-level окно (`flags: Qt.Window`, `modality: NonModal`). Из трея открывается при скрытом
  главном окне; повторное открытие переиспользует тот же экземпляр.
- Dev-флаг `--hide-main` — спрятать главное окно при старте (проверка сценария трея).


### 2026-11-08 — панель пресетов: авто-подгонка по ширине
- `toolbar.limit` теперь **максимум** кнопок (1–12), а видно ровно столько, сколько помещается
  по ширине окна. При расширении окна кнопки выезжают из скрытой части, при сужении — прячутся.
- Переполнение: горизонтальная прокрутка (drag/колесо) + стрелки «‹»/«›», которые появляются
  только когда есть что листать; под них зарезервировано место, кнопки не перекрываются.
- Подсказка в настройках обновлена; добавлен перевод новой строки в `en.ts`.


### 2026-11-08 — локализация: русский исходник + английский перевод
- Все строки интерфейса обёрнуты в `qsTr()`, строки трея — в `QCoreApplication::translate("Tray", …)`.
- CMake: `qt_add_translations` (LinguistTools), `i18n/flexitranslate_en.ts` (86 строк переведено)
  и `i18n/flexitranslate_ru.ts` (исходный язык, пустой). `.qm` вшиваются в бинарь (`:/i18n`).
- Настройка «Язык интерфейса»: Системный / Русский / English (`ui.language`); `QTranslator`
  + `engine.retranslate()` — переключение без перезапуска.
- Статусы файлов хранят не готовую строку, а состояние (`done`/`ocr`/`stt`) — иначе после
  смены языка оставались старые подписи.
- Числительные — `qsTr("%n файл", "", n)`, размеры/счётчики — через `%1`.
- Мелочь: GridView больше не пытается декодировать текстовые файлы как картинки.
- Обновление переводов: `cmake --build build --target update_translations`.


### 2026-11-08 — тема «Системная», стилизованные ComboBox
- Добавлен третий вариант темы — **«Системная»** (по умолчанию): тёмная/светлая определяется
  по палитре Qt (`Config.systemDark`), окно и диалоги следуют системе. Явные «Тёмная»/«Светлая»
  остаются; `Ctrl+T` переключает между ними и запоминает выбор.
- Список ComboBox в тёмной теме сливался (подсветка и текст одного цвета) — сделан свой
  `ThemedCombo.qml`: цвета из токенов темы, подсветка — акцент с белым текстом.
- В палитре виджетов режим «system» использует сохранённую системную палитру.


### 2026-11-08 — темы: переключение на лету, трей только настройки
- Пункт трея «Настройки…» больше не поднимает главное окно — открывает только окно настроек.
- Выбор темы в настройках (Тёмная/Светлая) теперь применяется **сразу**: главное окно,
  окно настроек и палитра виджетных диалогов слушают `Config.changed("ui.theme")`.
  Палитра диалогов переключается между нашей тёмной и системной светлой.
- Ctrl+T по-прежнему переключает тему и пишет выбор в базу.


### 2026-11-08 — трей: «Настройки…» открывает окно настроек
- Пункт меню трея только показывал главное окно. Теперь вызывается QML-функция
  `openSettings()` корневого объекта (`QMetaObject::invokeMethod`) — открывается окно настроек.
- Dev-флаг `--tray-settings`: программно нажимает пункт меню трея (проверка без мыши).


### 2026-11-08 — кнопка «Обработать» и пресеты
- Кнопки 1/2/3 стали **пресетами**: клик выбирает пресет (подсветка акцентом), повторный — снимает.
  Пока промпты не назначены (поле появится вместе с движком).
- Пресеты вынесены в горизонтальный `Flickable` — бар может заполняться, не ломая вёрстку.
- **«Обработать»** закреплена справа на том же баре: не уезжает при росте числа пресетов,
  подсвечивается акцентом только когда есть что обрабатывать; горячая клавиша `Ctrl+Enter`.
- Пока движков нет: в текстовом режиме кнопка переносит текст «как есть», в файловом —
  обновляет статусы (текст → «готово», аудио/картинки → ждут движок).
- Эталон: `design/screenshots/main-window-process-button.png`.


### 2026-11-08 — переустановка в ~/.local
- В установленном `~/.local/bin/flexitranslate` был бинарь от 19:21 (без картинок в фильтрах,
  без превью/сетки). Переустановлено `cmake --install build --prefix ~/.local`: ярлык
  `io.github.flexitranslate` и бинарь теперь актуальные.
- В README добавлена таблица поддерживаемых форматов.


### 2026-11-08 — картинки: пакетный режим и превью
- В диалог открытия добавлены картинки (`.png .jpg .jpeg .webp .bmp .gif .tif .tiff .avif`),
  отдельный фильтр «Картинки» и они же в «Все поддерживаемые».
- **Одна картинка** — превью во всё поле ввода (PreserveAspectFit, декодирование с
  `sourceSize` 1600, чтобы не тянуть оригинал в память).
- **Две и больше** — сетка миниатюр (GridView, ячейка 180×168, подпись под картинкой,
  «✕» при наведении для удаления) — как в Plasma.
- Статус результатов для картинок: «OCR ещё не подключён», кнопки просмотра/сохранения
  неактивны до подключения OCR.
- Эталоны: `design/screenshots/main-window-image-single.png`,
  `main-window-image-grid.png`.


### 2026-11-08 — фильтр файлов: по умолчанию все поддерживаемые
- В диалоге открытия первым фильтром стоит «Все поддерживаемые» (аудио + `.txt`/`.md`),
  дальше идут «Аудио», «Текст», «Все файлы». Раньше по умолчанию был выбран «Аудио»,
  и текстовые файлы не были видны без переключения фильтра.


### 2026-11-08 — во второй панели по умолчанию список файлов
- Авто-открытие одиночного файла убрано: при добавлении файлов в обеих панелях —
  списки файлов (слева имена, справа статусы), содержимое открывает сам пользователь
  кнопкой «просмотр» или кликом по строке.


### 2026-11-08 — одиночный файл идёт во вторую панель «как есть»
- Пока перевод не подключён: если открыт **один** готовый файл — его содержимое сразу
  показывается в правой панели (переход «как есть»), без промежуточного списка.
- Для нескольких файлов остаётся список; клик по строке результата тоже открывает просмотр.


### 2026-11-08 — просмотр и сохранение результатов файлов
- **Результаты**: для текстовых файлов (`.txt`, `.md`) содержимое читается сразу, строка
  получает статус «готово · N символов» (зелёным) и активные кнопки; у аудио —
  «расшифровка ещё не подключена», кнопки неактивны (STT пока нет).
- **Просмотр**: кнопка `document-preview` открывает результат в правом поле; в шапке поля
  появляется «назад» (`go-previous`) и имя файла, список файлов скрывается. Назад возвращает
  к списку.
- **Сохранение**: кнопка у файла и в шапке поля пишут текст через диалог (`.txt`/`.md`),
  в режиме списка кнопка сохраняет все готовые результаты в один файл.
- Dev-флаг `--view-result N` — сразу открыть просмотр N-го результата (для скриншотов).
- Эталоны: `design/screenshots/main-window-file-list.png`, `main-window-view-mode.png`.


### 2026-11-08 — иконки в диалоге файлов
- Причина «странных иконок» (белые контуры папок): мы принудительно ставили тему иконок
  `breeze-dark` и стиль `Fusion` для виджетов. KFileDialog рисовал запасные контурные значки.
- Теперь: тему иконок не подменяем (системная Breeze), `Fusion` убран; для тёмной темы
  остаётся только наша палитра. Папки снова синие, подписи читаются, стиль совпадает
  с диалогами других приложений (как у Firefox).


### 2026-11-08 — диалоги файлов в тон приложению
- Системный диалог открывался светлым на тёмном окне (смесь тем, текст не читался):
  виджетная часть Qt не получала нашу палитру.
- Решение: при тёмной теме ставим `QApplication::setPalette()` с токенами приложения и
  стиль `Fusion` для виджетов (QML работает на `Basic` и не затронут). Диалог открытия и
  сохранения теперь тёмные и читаемые.
- Dev-флаг `--test-dialog` — сразу открыть диалог выбора файлов (для скриншотов).


### 2026-11-08 — режим файлов: открытие, список, сохранение
- **Источник**: рядом с микрофоном — «Открыть файлы» (`document-open`), фильтры: аудио
  (`.wav .mp3 .flac .ogg .m4a .opus .aac`) и текст (`.txt .md`), выбор нескольких файлов.
- **В файловом режиме в полях — имена файлов**, а не содержимое: список с бейджем формата,
  размером и кнопкой удаления; счётчик в шапке («3 файла», с падежами).
- **Результат**: зеркальный список — имя, статус («ожидает обработки» / «готово»),
  у каждого файла кнопки «просмотр» и «сохранить» (активируются, когда появится результат).
- **Сохранение текста**: кнопка `document-save` в панели результата → диалог с выбором
  `.txt` / `.md`.
- **FileService** (`src/fileservice.cpp`): QML-синглтон `Files` — имя, расширение, размер,
  чтение/запись UTF-8.
- Dev-флаг `--open ПУТЬ` (можно несколько) — открыть файлы при старте для скриншотов.
- Эталон: `design/screenshots/main-window-files.png`.


### 2026-11-07 (ночь) — панели действий внутри полей
- В каждом поле сверху появилась панель действий вместо заголовка, расположение зеркальное:
  слева в источнике — микрофон (диктовка), справа — вставить и очистить;
  слева в результате — копировать, справа — прослушать (озвучка).
- Иконки берутся из системной темы (`icon.name`: audio-input-microphone, edit-paste,
  edit-clear, edit-copy, media-playback-start), цвет — токен темы (`icon.color`), поэтому
  в тёмной теме иконки светлые. Попутно: если тема тёмная, берётся `breeze-dark`
  (иначе системные иконки почти не видны на тёмном фоне).
- Кнопки `1 2 3` над полями остались; клик пока только пишет в лог.


### 2026-11-07 (поздний вечер) — главное окно сведено к минимализму
- Убраны: левая рейка режимов, экраны OCR/диктовки, строка языков, нижняя статусная строка,
  авто-детект. Осталось: шапка («FlexiTranslate» + ⚙), **панель кнопок** и **два поля**.
- **Панель кнопок** (`toolbar.buttons`, по умолчанию `["1","2","3"]`): ширина по тексту, но не уже
  трёх букв (`TextMetrics` по «WWW»); число кнопок ограничено `toolbar.limit` (1–12) —
  настройка в «Настройки → Общие → Кнопок на панели». Клик пока только пишет в лог.
- Добавлен dev-флаг `--grab ПУТЬ` — сохраняет содержимое окна в PNG без композитора
  (Wayland не даёт позицию окна, скриншоты теперь детерминированные).
- UI-эталоны: `design/screenshots/main-window-2026-11-07.png`.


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
- Создан независимый проект в `~/projects/flexitranslate` (не внутри System).
- Каркас: `README.md`, `docs/DESIGN.md`, `docs/ROADMAP.md`, `STATE.md`, `AGENTS.md`, лицензия GPL-3.0-or-later.
- Макет `design/mockup.html`: левая рейка режимов (Перевод / OCR / Диктовка / История / Настройки),
  строка языков, две панели-редактора, нижняя строка фактов, отдельные экраны OCR и диктовки,
  тёмная/светлая тема. Рендеры: `design/screenshots/{translate,ocr,dictation}.png`.
- Разбор исходного окна crow-translate 4.1.0 и обоснование решений — `docs/DESIGN.md`.
- Приватный репозиторий: `https://github.com/ur3ley/flexitranslate` (`main`, commit `19f8a7e`).
  `gh` переавторизован (device flow, keyring), push по HTTPS — SSH-ключ к GitHub не привязан.
