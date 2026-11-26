// SPDX-License-Identifier: GPL-3.0-or-later
// FlexiTranslate — окно настроек. Читает и пишет отдельные JSON-файлы через Config.
import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import FlexiTranslate 1.0

Window {
    id: sw

    width: 880
    height: 620
    // форма профилей имеет фиксированную ширину (560 + поля): окно не
    // уменьшается меньше неё, чтобы поля не сжимались и не вылезали
    minimumWidth: 880
    minimumHeight: 480
    visible: false
    title: "Настройки"
    color: th.bg
    // независимое окно: работает даже когда главное скрыто в трее
    flags: Qt.Window
    modality: Qt.NonModal

    property bool light: false
    property int section: 0

    // P-03: пересчёт бейджа возможностей после детекта chat template.
    property int templateRevision: 0
    Connections {
        target: Templates
        function onDetected(providerId, model) { sw.templateRevision++ }
    }

    // Подпись возможностей модели: семейство и поддержка system (по детекту).
    function modelCapabilityText(profile) {
        const _rev = sw.templateRevision
        if (profile === null || profile === undefined)
            return ""
        const model = String(profile.model || "").trim()
        if (model.length === 0)
            return ""
        const info = Templates.info(String(profile.providerId), model)
        if (info.known !== true)
            return qsTr("возможности модели определяются…")
        const parts = []
        if (String(info.family).length > 0 && String(info.family) !== "unknown")
            parts.push(String(info.family))
        parts.push(info.supportsSystem === true ? qsTr("system: да")
                                                : qsTr("только user"))
        return parts.join(" · ")
    }

    function modelCapabilityColor(profile) {
        const _rev = sw.templateRevision
        if (profile === null || profile === undefined)
            return th.faint
        const info = Templates.info(String(profile.providerId), String(profile.model || ""))
        if (info.known !== true)
            return th.faint
        return info.supportsSystem === true ? th.ok : th.warn
    }

    // Детект шаблона для выбранной модели (кэш в C++, повторный вызов бесплатен).
    function detectTemplate(providerId, model) {
        const modelName = String(model || "").trim()
        if (modelName.length === 0)
            return
        const provider = sw.profileById(String(providerId))
        if (provider === null)
            return
        Templates.detect(String(provider.id), String(provider.type),
                         String(provider.url), modelName)
    }

    // P-16: рекомендации по семейству модели. Сейчас только температура
    // (top_p/top_k появятся с P-05). DeepSeek: 1.3 для V3, у R1 — 0.6.
    function familyOf(profile) {
        const _rev = sw.templateRevision
        if (profile === null || profile === undefined)
            return ""
        const info = Templates.info(String(profile.providerId), String(profile.model || ""))
        return info.known === true ? String(info.family) : ""
    }

    function recommendedTemperature(profile) {
        const family = sw.familyOf(profile)
        if (family === "gemma")
            return 1.0
        if (family === "qwen")
            return 0.6
        if (family === "llama")
            return 0.6
        if (family === "mistral" || family === "phi")
            return 0.7
        if (family === "deepseek")
            return 1.3
        return -1
    }

    // Диагностика (P-13): просмотр лога запросов. logViewLevel — максимальная
    // подробность записей в просмотре (0 — только ошибки, 3 — с отладкой).
    property int logViewLevel: 3
    property int logRevision: 0
    readonly property var logEntries: {
        sw.logRevision
        return RequestLog.recentEntries(sw.logViewLevel, 200)
    }
    function refreshLog() {
        sw.logRevision++
    }
    function copyLog() {
        RequestLog.copyRecent(sw.logViewLevel, 200)
    }

    // Подсветка: уровень записи и «тон» поля — из C++ (error/warn/detail/normal).
    function logLevelColor(levelNum) {
        if (levelNum <= 0)
            return th.danger
        if (levelNum === 1)
            return th.warn
        if (levelNum === 2)
            return th.accent
        return th.faint
    }

    function logToneColor(tone) {
        if (tone === "error")
            return th.danger
        if (tone === "warn")
            return th.warn
        if (tone === "detail")
            return th.dim
        return th.text
    }

    // Подсказка раздела «Диагностика» под текущий выбор, а не список всех
    // вариантов через запятую: видно, что именно попадёт в файл.
    function logLevelHint() {
        sw.logRevision
        const level = RequestLog.level()
        if (level <= 0)
            return qsTr("Только неудачи: сеть, таймаут, HTTP-ошибка, пустой ответ")
        if (level === 1)
            return qsTr("Ошибки и предупреждения: плюс чистка ответа и пустая пост-обработка OCR")
        if (level === 2)
            return qsTr("Каждый запрос: endpoint, модель, статус, время, температура, reasoning")
        return qsTr("Плюс промпт и сырой ответ модели — в файл попадают тексты")
    }

    function logViewHint() {
        if (sw.logViewLevel <= 0)
            return qsTr("Только записи уровня ERROR")
        if (sw.logViewLevel === 1)
            return qsTr("ERROR и WARN — неудачи и оговорки")
        if (sw.logViewLevel === 2)
            return qsTr("Все записи, кроме промпта и ответа")
        return qsTr("Все записи; промпт и ответ — если писались на уровне «Отладка»")
    }

    // Полный список языков передаёт главное окно (Main.qml); источник —
    // src/languages.cpp (Config.languages), копий таблицы в QML нет.
    property var languageTable: Config.languages
    // Языки, показываемые без сохранённого набора (прежний список).
    property var defaultResultLanguages: []
    // Менеджер языков результата (ключ ui.resultLanguages).
    property bool languageDialogOpen: false
    property var languageDialogSelected: []
    property string languageSearch: ""
    property string languageDragCode: ""
    property string languageDragFrom: ""
    property bool languageDragging: false
    property point languageDragStart: Qt.point(0, 0)
    property point languageDragPos: Qt.point(0, 0)
    property string languageDragTarget: ""

    // ---------- профили провайдеров ----------
    // Config.value() не реактивен (обычный вызов из QML-объекта), поэтому список
    // читается функцией, а перечитывание привязывается к providerRevision:
    // её увеличивает обработчик Config.changed для ключей providers.*.
    property int providerRevision: 0
    // Поводы пересчитать комбо «Тема»/«Язык интерфейса» (Config.value не реактивен,
    // а label-модель пересобирается после retranslate).
    property int themeRevision: 0
    property int languageRevision: 0
    // профиль, выбранный в баре (id); это только выбор для редактирования,
    // а не «провайдер для работы» — тот будет в задачных вкладках
    property string providerSelectedId: ""
    // профиль, чьи данные сейчас в полях формы (чтобы не затирать несохранённый ввод)
    property string formProfileId: ""
    // открытый мини-диалог: "" | "add" | "delete" | "add-text" | "delete-text"
    property string modalMode: ""

    // ---------- языки Tesseract ----------
    // Менеджер языков: две колонки, перетаскивание и кнопка «Применить».
    // Изменения копятся в tessdataDialogLeft/Right, затем выполняются
    // последовательной очередью (скачивание tessdata_best / удаление).
    property bool tessdataDialogOpen: false
    property var tessdataDialogLeft: []
    property var tessdataDialogRight: []
    property var tessdataDialogInitialRight: []
    property var tessdataDialogInitialApp: []
    property string tessdataStatus: ""
    property bool tessdataStatusOk: true
    property string tessdataSearch: ""
    // Показывать системные языки в правой колонке. Выключено — справа только
    // скачанные в приложение, а системные попадают влево (можно поставить
    // улучшенную tessdata_best поверх системной).
    property bool tessdataShowSystem: true
    // true на время программной синхронизации тумблера (не пишем в конфиг)
    property bool tessdataSystemSyncing: false
    // окно «Хранилище…» (каталог моделей, открыть папку, выбрать/сбросить)
    property bool tessdataStorageOpen: false
    property int tessdataRevision: 0
    // очередь операций: [{ op: "delete"|"download", code }]
    property var tessdataQueue: []
    property int tessdataQueueIndex: 0
    property int tessdataQueueErrors: 0
    property bool tessdataQueueBusy: false
    property real tessdataQueueProgress: 0
    property string tessdataQueueStatus: ""
    // профиль, для которого применяли изменения (язык правим после удаления)
    property string tessdataQueueProfileId: ""
    // перетаскивание языков (ручное: Drag/DropArea вели себя нестабильно)
    property string tessdataDragCode: ""
    property string tessdataDragFrom: ""
    property bool tessdataDragging: false
    property string tessdataDragTarget: ""
    property point tessdataDragStart: Qt.point(0, 0)
    property point tessdataDragPos: Qt.point(0, 0)

    // Сообщение об отказе записи профиля (пустой список поверх непустого,
    // нечитаемое/битое значение в БД, невалидный список). Пустая строка —
    // последняя запись прошла. Ошибку не прячем: иначе правка «сохранилась»
    // только на экране.
    property string textProfilesError: ""
    property string imageProfilesError: ""

    // ---------- профили текста ----------
    // Config.value() не реактивен — перечитывание привязано к textRevision
    // (её увеличивает обработчик Config.changed для ключей text.*).
    property int textRevision: 0
    // профиль, выбранный в баре «Текст» (только для редактирования формы)
    property string textSelectedId: ""
    // профиль, чьи данные сейчас в полях формы текста
    property string textFormProfileId: ""

    // ---------- аудио (раздел 4) ----------
    // audio.*/dictation.* читаются через Config.value (не реактивно), поэтому
    // поводом перечитать служат audioRevision и audioDevicesRevision.
    property int audioRevision: 0
    // перечитывание списка звуковых устройств (AudioDevices.devicesChanged)
    property int audioDevicesRevision: 0
    // открыт диалог «Настройки распознавания» (qml/SttSettingsDialog.qml)
    property bool sttDialogOpen: false
    // открыт диалог «Модели распознавания речи» (qml/SttModelsDialog.qml)
    property bool sttModelsOpen: false
    // профиль, который редактирует диалог: id запоминается в момент открытия,
    // чтобы смена профиля в баре не подменяла содержимое открытого диалога
    property string sttDialogProfileId: ""
    // true на время программного заполнения формы (чтобы textChanged не считал
    // это правкой пользователя)
    property bool textFormSyncing: false

    // Статусы проверки — только в QML (в конфиг не пишутся):
    // id → { state: "idle"|"checking"|"online"|"offline", items: [], error: "" }
    property var providerStatus: ({})
    // Счётчик правок providerStatus: цвет точки в чипе и списки моделей
    // берутся через функции, поэтому привязкам нужен явный повод пересчитаться.
    property int providerStatusRevision: 0

    // Статус работы с ключом (KWallet) для выбранного профиля:
    // id — к какому профилю относится текст, ok — цвет (успех/ошибка).
    property string keyStatusId: ""
    property string keyStatusText: ""
    property bool keyStatusOk: true

    // Сироты в KWallet: id, для которых ключ когда-то сохраняли, но профиля
    // больше нет. Число пересчитывается по providerRevision (правки providers.*)
    // и orphanRevision (асинхронные удаления/записи в Secrets).
    property int orphanRevision: 0
    property bool orphanStatusOk: true
    property string orphanStatusText: ""
    // id, для которых удаление секрета уже запрошено: пока job в полёте,
    // профиль уже удалён, а запись в keyring ещё числится — не показываем
    // это как «сироту» (иначе строка мигает при обычном удалении профиля).
    property var secretRemovalPending: ({})

    readonly property int orphanSecretCount: {
        sw.providerRevision
        sw.orphanRevision
        let count = Secrets.orphanCount()
        if (count === 0)
            return 0
        const ids = Config.value("providers.secretIds", [])
        for (const key in sw.secretRemovalPending) {
            if (ids.indexOf(key) >= 0)
                count--
        }
        return Math.max(0, count)
    }

    // keyringAvailable() — императивный вызов: привязка должна зависеть от
    // providerRevision, иначе не пересчитается после сигналов Secrets.
    readonly property bool keyringReady: {
        sw.providerRevision
        return Secrets.keyringAvailable()
    }

    // Типы по категориям: от категории зависит набор полей формы.
    // Типы провайдеров — из реестра C++ (src/providertypes.cpp): здесь больше
    // нет литералов, новый тип добавляется в одном месте.
    readonly property var providerTypes: Config.providerTypes
    readonly property var providerTypeKeys: providerTypes.map(function (t) { return t.id })
    readonly property var providerTypeLabels: providerTypes.map(function (t) { return t.label })

    readonly property var providerProfiles: {
        sw.providerRevision
        return sw.readProviderProfiles()
    }

    readonly property string providerCurrentId: {
        const list = sw.providerProfiles
        const wanted = sw.providerSelectedId
        if (wanted.length > 0 && sw.profileIndexById(wanted) >= 0)
            return wanted
        return list.length > 0 ? String(list[0].id) : ""
    }

    readonly property var providerCurrent: sw.profileById(sw.providerCurrentId)

    readonly property string providerCurrentType: sw.providerCurrent !== null
                                                 ? String(sw.providerCurrent.type) : ""
    readonly property string providerCategory: sw.categoryOfType(sw.providerCurrentType)

    function textOf(value, fallback) {
        return (value === undefined || value === null) ? fallback : String(value)
    }

    function categoryOfType(type) {
        const info = sw.providerTypeInfo(type)
        return info !== null ? String(info.category) : "other"
    }

    // Запись реестра по id типа (null — неизвестный тип).
    function providerTypeInfo(type) {
        const list = sw.providerTypes
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === String(type))
                return list[i]
        }
        return null
    }

    // Читает providers.profiles и приводит записи к полному набору полей:
    // в старых базах ключа нет, а поля могли появиться позже.
    function readProviderProfiles() {
        const raw = Config.value("providers.profiles", [])
        const out = []
        if (!raw || raw.length === undefined)
            return out
        for (let i = 0; i < raw.length; ++i) {
            const p = raw[i]
            if (!p)
                continue
            // Ключ хранится в keyring (KWallet), в БД — только флаг hasApiKey.
            // Непустой apiKey остаётся в объекте лишь как аварийный запас, пока
            // миграция не удалась: иначе правка любого поля профиля потеряла бы
            // ключ. В интерфейсе это значение не показывается и не читается.
            const plaintextKey = sw.textOf(p.apiKey, "")
            const profile = {
                id: sw.textOf(p.id, "p" + i),
                name: sw.textOf(p.name, qsTr("Провайдер %1").arg(i + 1)),
                type: sw.textOf(p.type, "custom"),
                url: sw.textOf(p.url, ""),
                timeout: parseInt(p.timeout) || 60,
                apiKey: plaintextKey,
                hasApiKey: p.hasApiKey === true || plaintextKey.length > 0,
                model: sw.textOf(p.model, ""),
                path: sw.textOf(p.path, ""),
                voice: sw.textOf(p.voice, ""),
                lang: sw.textOf(p.lang, "")
            }
            // Подготовка картинки есть только у OCR-профиля (по умолчанию вкл.),
            // там же — необязательный каталог tessdata.
            if (profile.type === "tesseract") {
                profile.preprocess = p.preprocess !== false
                profile.tessdata = sw.textOf(p.tessdata, "")
            }
            // STT: язык модели распознавания (поле modelLang, «auto» по
            // умолчанию) — его правит диалог «Настройки распознавания».
            // Кладём только профилям STT, чтобы не засорять остальные профили.
            if (sw.categoryOfType(profile.type) === "stt")
                profile.modelLang = sw.textOf(p.modelLang, "auto")
            out.push(profile)
        }
        return out
    }

    function profileIndexById(id) {
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === id)
                return i
        }
        return -1
    }

    function profileById(id) {
        const i = sw.profileIndexById(id)
        return i >= 0 ? sw.providerProfiles[i] : null
    }

    function saveProviderProfiles(list) {
        Config.setValue("providers.profiles", list)
    }

    // Копия массива → правка одного поля → запись целиком (структура данных простая).
    function updateProviderField(id, field, value) {
        const list = sw.readProviderProfiles()
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== id)
                continue
            if (list[i][field] === value)
                return
            list[i][field] = value
            sw.saveProviderProfiles(list)
            return
        }
    }

    // Файл модели локального STT: путь из поля model профиля transcribecpp.
    // Files.exists/sizeKb — существующий сервис работы с файлами.
    function sttModelPath() {
        const p = sw.providerCurrent
        return p === null ? "" : String(p.model).trim()
    }

    function sttModelFileMissing() {
        const path = sw.sttModelPath()
        return path.length > 0 && !Files.exists("file://" + path)
    }

    function sttModelFileText() {
        const path = sw.sttModelPath()
        if (path.length === 0)
            return qsTr("Файл не выбран — укажите путь к модели .gguf")
        if (!Files.exists("file://" + path))
            return qsTr("Файл не найден: %1").arg(path)
        return qsTr("Файл найден · %1 МБ").arg((Files.sizeKb("file://" + path) / 1024).toFixed(1))
    }

    // ---------- профили текста ----------
    // Хранение: text.profiles (массив
    // {id,name,providerId,model,to,prompt,timeout,disableReasoning,chunkChars}),
    // text.activeId — профиль для главного окна, text.defaultPrompt — шаблон
    // промпта по умолчанию, text.migrated — миграция из translate.* уже
    // выполнена (в C++ при старте). Исходного языка в профиле нет: его
    // определяет модель, а to задаётся в главном окне (LangSelector).
    function textIntOf(value, fallback, bottom, top) {
        const n = parseInt(value)
        if (isNaN(n))
            return fallback
        return Math.min(top, Math.max(bottom, n))
    }

    // Температура: 0..2, дробная.
    function textRealOf(value, fallback, bottom, top) {
        const n = parseFloat(value)
        if (isNaN(n))
            return fallback
        return Math.min(top, Math.max(bottom, n))
    }

    // Пустая строка = отсутствующее значение (textOf возвращает строку как есть).
    function textOr(value, fallback) {
        const text = value === undefined || value === null ? "" : String(value)
        return text.length > 0 ? text : fallback
    }

    function readTextProfiles() {
        const raw = Config.value("text.profiles", [])
        const out = []
        if (!raw || raw.length === undefined)
            return out
        for (let i = 0; i < raw.length; ++i) {
            const p = raw[i]
            if (!p)
                continue
            out.push({
                id: sw.textOr(p.id, "t" + i),
                name: sw.textOr(p.name, qsTr("Профиль %1").arg(i + 1)),
                providerId: sw.textOr(p.providerId, ""),
                model: sw.textOr(p.model, ""),
                to: sw.textOr(p.to, "ru").toLowerCase(),
                // пустой prompt не затираем: показываем дефолт при отображении
                prompt: sw.textOr(p.prompt, ""),
                timeout: sw.textIntOf(p.timeout, 120, 1, 3600),
                disableReasoning: p.disableReasoning === undefined
                                  || p.disableReasoning === null
                                  ? true : !!p.disableReasoning,
                chunkChars: sw.textIntOf(p.chunkChars, 6000, 0, 1000000),
                // 0..2, дефолт 0 (как в ConfigStore: переводу нужна стабильность).
                temperature: sw.textRealOf(p.temperature, 0, 0, 2),
                // P-01: auto | system | user — как отправлять промпт модели.
                promptMode: sw.textOr(p.promptMode, "auto")
            })
        }
        return out
    }

    readonly property var textProfiles: {
        sw.textRevision
        return sw.readTextProfiles()
    }

    function textProfileIndexById(id) {
        const list = sw.textProfiles
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === id)
                return i
        }
        return -1
    }

    function textProfileById(id) {
        const i = sw.textProfileIndexById(id)
        return i >= 0 ? sw.textProfiles[i] : null
    }

    // Запись профилей — только через Config.setProfiles (src/configstore.cpp):
    // он отказывает пустому списку поверх непустого, нечитаемому значению и
    // невалидному массиву, а последний непустой снимок кладёт в
    // text.profiles.prev. Возвращает false, если запись не выполнена.
    function saveTextProfiles(list, source) {
        const where = source === undefined || source.length === 0 ? "settings" : source
        if (Config.setProfiles("text.profiles", list, where)) {
            sw.textProfilesError = ""
            return true
        }
        sw.textProfilesError = qsTr("Профили текста не сохранены — изменение отменено. Подробности в журнале приложения.")
        console.warn("text.profiles: запись отклонена (" + where + ")")
        return false
    }

    // Смена провайдера текстового профиля: model старого провайдера не подходит —
    // пишем providerId и model="" одним сохранением (без мигания).
    function setTextProvider(id, providerId) {
        const p = sw.textCurrent
        if (p === null || id.length === 0)
            return
        if (String(p.providerId) === String(providerId))
            return
        const list = sw.readTextProfiles()
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== String(id))
                continue
            list[i].providerId = providerId
            list[i].model = ""
            sw.saveTextProfiles(list, "settings.setTextProvider")
            return
        }
    }

    function updateTextField(id, field, value, source) {
        const list = sw.readTextProfiles()
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== id)
                continue
            if (list[i][field] === value)
                return
            list[i][field] = value
            sw.saveTextProfiles(list, source === undefined || source.length === 0
                                ? "settings.updateTextField" : source)
            return
        }
    }

    // Профиль, который главное окно будет использовать для текста.
    readonly property string textActiveId: {
        sw.textRevision
        return sw.textOf(Config.value("text.activeId", ""), "")
    }

    readonly property string textCurrentId: {
        const list = sw.textProfiles
        if (sw.textSelectedId.length > 0 && sw.textProfileIndexById(sw.textSelectedId) >= 0)
            return sw.textSelectedId
        return list.length > 0 ? String(list[0].id) : ""
    }

    readonly property var textCurrent: sw.textProfileById(sw.textCurrentId)

    // Дефолтный промпт — ключ text.defaultPrompt; запасной вариант берём из C++
    // (ConfigStore::defaultTextPrompt): копий шаблона в QML больше нет (P-14).
    function textDefaultPrompt() {
        return sw.textOr(Config.value("text.defaultPrompt", ""), Config.defaultTextPrompt())
    }

    // Промпт для отображения: пустой в профиле — показываем дефолтный шаблон,
    // но в БД его не пишем (только по действию пользователя: правка/сброс).
    function textPromptOf(profile) {
        return profile !== null ? sw.textOr(profile.prompt, sw.textDefaultPrompt()) : ""
    }

    // P-01: как подавать промпт модели — авто (по детекту шаблона), всегда
    // system+user, только user (поведение до P-01).
    readonly property var promptModes: ["auto", "system", "user"]
    readonly property var promptModeLabels: [qsTr("Авто (по модели)"),
                                             qsTr("System + User"),
                                             qsTr("Только User")]
    function promptModeIndex(mode) {
        const i = sw.promptModes.indexOf(String(mode))
        return i >= 0 ? i : 0
    }

    // У TextArea нет editingFinished; сохраняем по паузе ввода и перед сменой
    // профиля/раздела/закрытием окна, иначе правка терялась при клике по чипу.
    function flushTextPrompt() {
        sw.flushTextForm()
    }

    // Сохраняет все поля формы перед сменой профиля/раздела/закрытием: клик по
    // чипу не снимает фокус с TextField, поэтому onEditingFinished не срабатывает.
    function flushTextForm() {
        promptSaveTimer.stop()
        const p = sw.textCurrent
        if (p === null || sw.textFormSyncing)
            return
        if (String(p.id) !== String(sw.textFormProfileId))
            return

        const name = textFormName.text.trim()
        if (name.length > 0 && name !== String(p.name))
            sw.updateTextField(p.id, "name", name, "settings.flushTextForm")

        const timeout = sw.textIntOf(textFormTimeout.text, 120, 1, 3600)
        if (timeout !== p.timeout)
            sw.updateTextField(p.id, "timeout", timeout, "settings.flushTextForm")

        const chunk = sw.textIntOf(textFormChunk.text, 6000, 0, 1000000)
        if (chunk !== p.chunkChars)
            sw.updateTextField(p.id, "chunkChars", chunk, "settings.flushTextForm")

        const temperature = sw.textRealOf(textFormTemperature.text, 0, 0, 2)
        if (temperature !== p.temperature)
            sw.updateTextField(p.id, "temperature", temperature, "settings.flushTextForm")

        const prompt = textFormPrompt.text
        if (prompt !== sw.textPromptOf(p))
            sw.updateTextField(p.id, "prompt", prompt, "settings.flushTextForm")

        // P-01: режим подачи промпта (auto/system/user).
        const promptMode = sw.promptModes[textFormPromptMode.currentIndex]
        if (promptMode !== undefined && promptMode !== String(p.promptMode))
            sw.updateTextField(p.id, "promptMode", promptMode, "settings.flushTextForm")
    }

    // «Сбросить промпт»: записывает дефолтный шаблон в профиль.
    function resetTextPrompt() {
        const p = sw.textCurrent
        if (p === null)
            return
        const prompt = sw.textDefaultPrompt()
        sw.updateTextField(p.id, "prompt", prompt, "settings.resetTextPrompt")
        textFormPrompt.text = prompt
    }

    // slug из имени для id профиля текста: уникален среди text.profiles
    function textSlug(name) {
        let slug = String(name).toLowerCase()
        slug = slug.replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 32)
        // как и у провайдеров: кириллица/только цифры → понятный запасной id
        if (slug.length === 0 || /^[0-9]+$/.test(slug))
            slug = "profile"
        let id = slug
        let n = 2
        while (sw.textProfileIndexById(id) >= 0) {
            id = slug + "-" + n
            ++n
        }
        return id
    }

    function addTextProfile(name) {
        // Ключ есть, а список прочитать не удалось (битое/нечитаемое значение):
        // новый массив не создаём — иначе он затрёт повреждённые данные.
        if (Config.hasKey("text.profiles") && sw.readTextProfiles().length === 0) {
            sw.textProfilesError = qsTr("Не удалось прочитать профили текста — новый профиль не создан.")
            console.warn("text.profiles: hasKey, но список пуст — запись отменена")
            return
        }
        sw.flushTextPrompt()
        const list = sw.readTextProfiles()
        const id = sw.textSlug(name)
        list.push({
            id: id,
            name: name,
            // по умолчанию — первый провайдер, умеющий переводить
            providerId: sw.firstTextProviderId(),
            model: "",
            to: "ru",
            prompt: sw.textDefaultPrompt(),
            timeout: 120,
            disableReasoning: true,
            chunkChars: 6000
        })
        if (!sw.saveTextProfiles(list, "settings.addTextProfile"))
            return
        sw.textSelectedId = id
        sw.syncTextForm()
        textBar.reveal(id)
    }

    function removeTextProfile(id) {
        const list = sw.readTextProfiles()
        if (list.length <= 1) {
            sw.textProfilesError = qsTr("Нельзя удалить единственный профиль текста.")
            return
        }
        // Удаление проверяем по факту: id должен найтись ровно один раз, иначе
        // записывать отфильтрованный список нельзя (потеряли бы чужой профиль).
        let found = 0
        const rest = []
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === id)
                ++found
            else
                rest.push(list[i])
        }
        if (found !== 1 || rest.length !== list.length - 1) {
            sw.textProfilesError = qsTr("Профиль не найден — удаление отменено.")
            console.warn("text.profiles: remove, найдено " + found + " совпадений для " + id)
            return
        }
        if (sw.textSelectedId === id)
            sw.textSelectedId = rest.length > 0 ? String(rest[0].id) : ""
        if (!sw.saveTextProfiles(rest, "settings.removeTextProfile"))
            return
        if (sw.textActiveId === id) {
            // активный удалён — активным становится первый оставшийся
            Config.setValue("text.activeId", rest.length > 0 ? String(rest[0].id) : "",
                            "settings.removeTextProfile")
        }
        sw.syncTextForm()
        textBar.reveal(sw.textCurrentId)
    }

    function setTextActive(id) {
        if (id.length > 0 && sw.textActiveId !== id)
            Config.setValue("text.activeId", id)
    }

    // Провайдеры, подходящие для текста: категории ИИ и перевод.
    function textProviderOptions() {
        const p = sw.textCurrent
        const savedId = p !== null ? String(p.providerId) : ""
        const out = []
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i) {
            const category = sw.categoryOfType(String(list[i].type))
            if (category !== "ai" && category !== "translation")
                continue
            out.push({ id: String(list[i].id), name: String(list[i].name),
                       type: String(list[i].type), missing: false })
        }
        // Провайдер удалён, а профиль на него ещё ссылается — не падаем:
        // показываем отдельным элементом, чтобы id не потерялся при правке.
        if (savedId.length > 0) {
            let found = false
            for (let i = 0; i < out.length; ++i) {
                if (out[i].id === savedId) {
                    found = true
                    break
                }
            }
            if (!found)
                out.unshift({ id: savedId, name: qsTr("Не найден: %1").arg(savedId),
                              type: "", missing: true })
        }
        return out
    }

    function textProviderLabels() {
        const opts = sw.textProviderOptions()
        const out = []
        for (let i = 0; i < opts.length; ++i)
            out.push(opts[i].name)
        return out
    }

    function textProviderOptionIdAt(index) {
        const opts = sw.textProviderOptions()
        if (index < 0 || index >= opts.length)
            return ""
        return opts[index].id
    }

    function textProviderIndex() {
        const p = sw.textCurrent
        const savedId = p !== null ? String(p.providerId) : ""
        const opts = sw.textProviderOptions()
        for (let i = 0; i < opts.length; ++i) {
            if (opts[i].id === savedId)
                return i
        }
        return -1
    }

    function firstTextProviderId() {
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i) {
            const category = sw.categoryOfType(String(list[i].type))
            if (category === "ai" || category === "translation")
                return String(list[i].id)
        }
        return ""
    }

    function textProviderType() {
        const p = sw.textCurrent
        if (p === null || String(p.providerId).length === 0)
            return ""
        const provider = sw.profileById(String(p.providerId))
        return provider !== null ? String(provider.type) : ""
    }

    // У переводчиков (LibreTranslate/Lingva) моделей нет — поле скрыто.
    function textIsTranslator() {
        const type = sw.textProviderType()
        return type === "libretranslate" || type === "lingva"
    }

    function textProviderStatusText() {
        sw.providerStatusRevision
        const p = sw.textCurrent
        if (p === null)
            return ""
        const id = String(p.providerId)
        if (id.length === 0) {
            return sw.textProviderOptions().length === 0
                    ? qsTr("Подключить провайдера — во вкладке «Провайдеры»")
                    : qsTr("Провайдер не выбран")
        }
        if (sw.profileIndexById(id) < 0)
            return qsTr("Провайдер не найден: %1").arg(id)
        return sw.providerStatusText(id)
    }

    function textProviderStatusColor() {
        sw.providerStatusRevision
        const p = sw.textCurrent
        if (p === null)
            return th.faint
        const id = String(p.providerId)
        if (id.length === 0)
            return th.faint
        if (sw.profileIndexById(id) < 0)
            return th.danger
        return sw.statusColor(sw.statusEntry(id).state)
    }

    // Точка в чипе профиля текста: цвет статуса его провайдера; пустая
    // строка — точка скрыта (провайдер не выбран). Аргумент — id профиля.
    function textChipDotColor(profileId) {
        const p = sw.textProfileById(profileId)
        if (p === null)
            return ""
        sw.providerStatusRevision
        const providerId = String(p.providerId)
        if (providerId.length === 0)
            return ""
        if (sw.profileIndexById(providerId) < 0)
            return th.danger
        return sw.statusColor(sw.statusEntry(providerId).state)
    }

    function textChipTooltip(id) {
        const p = sw.textProfileById(id)
        if (p === null)
            return ""
        let tip = String(p.name)
        if (String(p.providerId).length > 0)
            tip += "\n" + sw.providerStatusText(String(p.providerId))
        if (sw.textActiveId === id)
            tip += "\n" + qsTr("Активный для текста")
        return tip
    }

    // Модели: найденные проверкой + сохранённая (если список её не содержит).
    function textModelOptions() {
        sw.providerStatusRevision
        const p = sw.textCurrent
        const out = []
        if (p === null)
            return out
        const entry = sw.statusEntry(String(p.providerId))
        for (let i = 0; i < entry.items.length; ++i) {
            const value = String(entry.items[i])
            if (out.indexOf(value) < 0)
                out.push(value)
        }
        const saved = String(p.model)
        if (saved.length > 0 && out.indexOf(saved) < 0)
            out.unshift(saved)
        return out
    }

    function textModelIndex() {
        const p = sw.textCurrent
        if (p === null)
            return -1
        const saved = String(p.model)
        if (saved.length === 0)
            return -1 // пустая модель — placeholder «— выберите модель —»
        const opts = sw.textModelOptions()
        const i = opts.indexOf(saved)
        return i >= 0 ? i : 0
    }

    function syncTextForm() {
        const p = sw.textCurrent
        sw.textFormSyncing = true
        sw.textFormProfileId = p !== null ? String(p.id) : ""
        textFormName.text = p !== null ? String(p.name) : ""
        textFormTimeout.text = p !== null ? String(p.timeout) : "120"
        textFormChunk.text = p !== null ? String(p.chunkChars) : "6000"
        textFormTemperature.text = p !== null ? String(p.temperature) : "0"
        textFormReasoning.checked = p !== null ? !p.disableReasoning : false
        textFormPrompt.text = sw.textPromptOf(p)
        textFormPromptMode.currentIndex = sw.promptModeIndex(p !== null ? p.promptMode : "auto")
        if (p !== null)
            sw.detectTemplate(p.providerId, p.model)
        sw.textFormSyncing = false
    }

    // Имя провайдера по id для ComboBox «Провайдер» (не имя профиля).
    function providerDisplayName(id) {
        sw.providerRevision
        const provider = sw.profileById(String(id))
        return provider !== null ? String(provider.name)
                                 : qsTr("Не найден: %1").arg(id)
    }

    // Отключение reasoning поддерживают не все провайдеры
    // (docs/PROVIDERS-REASONING.md): LM Studio и «свой URL» не принимают
    // документированных ключей, поэтому переключатель там неактивен.
    function reasoningSupportedFor(providerId) {
        const provider = sw.profileById(String(providerId))
        if (provider === null)
            return false
        const info = sw.providerTypeInfo(String(provider.type))
        return info !== null && info.reasoning === true
    }

    function textReasoningSupported() {
        const p = sw.textCurrent
        return p !== null && sw.reasoningSupportedFor(p.providerId)
    }

    function imageReasoningSupported() {
        const p = sw.imageCurrent
        return p !== null && sw.reasoningSupportedFor(p.providerId)
    }

    function openAddTextDialog() {
        const fallback = qsTr("Перевод %1").arg(sw.textProfiles.length + 1)
        addTextName.text = fallback
        sw.modalMode = "add-text"
        addTextName.forceActiveFocus()
    }

    function confirmAddTextProfile() {
        const fallback = qsTr("Перевод %1").arg(sw.textProfiles.length + 1)
        const name = addTextName.text.trim().length > 0 ? addTextName.text.trim() : fallback
        sw.modalMode = ""
        sw.addTextProfile(name)
    }

    function openDeleteTextDialog() {
        if (sw.textCurrent === null)
            return
        // Единственный профиль удалять нельзя: без профилей перевод не работает,
        // а миграция создала бы дефолт вместо пользовательского.
        if (sw.textProfiles.length <= 1) {
            sw.textProfilesError = qsTr("Нельзя удалить единственный профиль текста.")
            return
        }
        sw.modalMode = "delete-text"
    }

    function confirmDeleteTextProfile() {
        const id = sw.textCurrentId
        sw.modalMode = ""
        if (id.length > 0)
            sw.removeTextProfile(id)
    }

    // ---------- профили изображений (vision) ----------
    // Схема v5: {id,name,providerId,model,prompt,fallbackMode,
    // disableReasoning,timeout}. providerId — ИИ-провайдер (в т.ч. custom) или
    // MT-переводчик (libretranslate/lingva: vision нет, Tesseract + перевод);
    // tesseract — отдельный профиль провайдера категории OCR, его
    // настройки (path/lang/timeout) живут в providers.profiles. Задачу профиля
    // определяет промпт; язык результата — общий image.to (селектор в главном окне).
    property int imageRevision: 0
    // профиль, выбранный в баре «Изображения» (только для редактирования формы)
    property string imageSelectedId: ""
    // профиль, чьи данные сейчас в полях формы изображений
    property string imageFormProfileId: ""
    // true на время программного заполнения формы
    property bool imageFormSyncing: false
    // Режим распознавания профиля изображений:
    // none | ocr | translate — движок ИИ, Tesseract как fallback;
    // forceOcr | forceTranslate — всегда Tesseract, без обращения к vision.
    readonly property var imageFallbackModes: ["none", "ocr", "translate",
                                               "forceOcr", "forceTranslate"]
    readonly property var imageFallbackLabels: [
        qsTr("Без fallback — показать ошибку"),
        qsTr("Tesseract: только OCR"),
        qsTr("Tesseract: OCR + перевод"),
        qsTr("Принудительно Tesseract: только OCR"),
        qsTr("Принудительно Tesseract: OCR + перевод")
    ]

    // У MT-провайдера (LibreTranslate/Lingva) vision нет, поэтому осмысленны
    // только два режима Tesseract: сырой OCR и OCR + перевод.
    readonly property var imageMtFallbackModes: ["forceOcr", "forceTranslate"]
    readonly property var imageMtFallbackLabels: [
        imageFallbackLabels[1],
        imageFallbackLabels[2]
    ]

    // Таймаут профиля: 1..3600 секунд, дефолт 120 (как у текста).
    function imageTimeout(value) {
        return sw.textIntOf(value, 120, 1, 3600)
    }

    // Порог уменьшения картинки: 0 — не уменьшать, иначе 64..8192 px (B-06).
    function imageSide(value) {
        if (value === undefined || value === null || value === "")
            return 1568
        const n = parseInt(value)
        if (isNaN(n))
            return 1568
        if (n <= 0)
            return 0
        return Math.min(8192, Math.max(64, n))
    }

    // Старые базы хранят bool fallbackTesseract: true → translate, false → none.
    function imageFallbackModeOf(p) {
        if (p === null || p === undefined)
            return "translate"
        const mode = String(p.fallbackMode)
        if (mode === "none" || mode === "ocr" || mode === "translate"
                || mode === "forceOcr" || mode === "forceTranslate")
            return mode
        return p.fallbackTesseract === false ? "none" : "translate"
    }

    function readImageProfiles() {
        const raw = Config.value("image.profiles", [])
        const out = []
        if (!raw || raw.length === undefined)
            return out
        for (let i = 0; i < raw.length; ++i) {
            const p = raw[i]
            if (!p)
                continue
            out.push({
                id: sw.textOr(p.id, "i" + i),
                name: sw.textOr(p.name, qsTr("Профиль %1").arg(i + 1)),
                providerId: sw.textOr(p.providerId, ""),
                model: sw.textOr(p.model, ""),
                prompt: sw.textOr(p.prompt, ""),
                fallbackPrompt: sw.textOr(p.fallbackPrompt, ""),
                fallbackMode: sw.imageFallbackModeOf(p),
                disableReasoning: p.disableReasoning === undefined
                                  || p.disableReasoning === null
                                  ? true : !!p.disableReasoning,
                timeout: sw.imageTimeout(p.timeout),
                // 0..2, дефолт 1.0 (vision: при 0 часть моделей транскрибирует).
                temperature: sw.textRealOf(p.temperature, 1, 0, 2),
                // Порог уменьшения картинки: 0 — не уменьшать, иначе 64..8192.
                maxSide: sw.imageSide(p.maxSide)
            })
        }
        return out
    }

    readonly property var imageProfiles: {
        sw.imageRevision
        return sw.readImageProfiles()
    }

    function imageProfileIndexById(id) {
        const list = sw.imageProfiles
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === String(id))
                return i
        }
        return -1
    }

    function imageProfileById(id) {
        const i = sw.imageProfileIndexById(id)
        return i >= 0 ? sw.imageProfiles[i] : null
    }

    // См. saveTextProfiles: запись только через Config.setProfiles, отказ
    // (false) виден в imageProfilesError, снимок — в image.profiles.prev.
    function saveImageProfiles(list, source) {
        const where = source === undefined || source.length === 0 ? "settings" : source
        if (Config.setProfiles("image.profiles", list, where)) {
            sw.imageProfilesError = ""
            return true
        }
        sw.imageProfilesError = qsTr("Профили изображений не сохранены — изменение отменено. Подробности в журнале приложения.")
        console.warn("image.profiles: запись отклонена (" + where + ")")
        return false
    }

    // Смена ИИ-провайдера изображения: model очищается тем же сохранением.
    function setImageProvider(id, providerId) {
        const p = sw.imageCurrent
        if (p === null || id.length === 0)
            return
        if (String(p.providerId) === String(providerId))
            return
        const list = sw.readImageProfiles()
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== String(id))
                continue
            list[i].providerId = providerId
            list[i].model = ""
            sw.saveImageProfiles(list, "settings.setImageProvider")
            return
        }
    }

    function updateImageField(id, field, value, source) {
        const list = sw.readImageProfiles()
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== String(id))
                continue
            if (list[i][field] === value)
                return
            list[i][field] = value
            sw.saveImageProfiles(list, source === undefined || source.length === 0
                                 ? "settings.updateImageField" : source)
            return
        }
    }

    // Профиль, который главное окно будет использовать для изображений.
    readonly property string imageActiveId: {
        sw.imageRevision
        return sw.textOf(Config.value("image.activeId", ""), "")
    }

    readonly property string imageCurrentId: {
        const list = sw.imageProfiles
        if (sw.imageSelectedId.length > 0 && sw.imageProfileIndexById(sw.imageSelectedId) >= 0)
            return sw.imageSelectedId
        return list.length > 0 ? String(list[0].id) : ""
    }

    readonly property var imageCurrent: sw.imageProfileById(sw.imageCurrentId)

    function setImageActive(id) {
        if (id.length > 0 && sw.imageActiveId !== id)
            Config.setValue("image.activeId", id)
    }

    // Провайдер выбранного профиля (null — ссылка битая).
    function imageProvider() {
        const p = sw.imageCurrent
        if (p === null)
            return null
        return sw.profileById(String(p.providerId))
    }

    // Провайдеры для картинок: категория ИИ (ollama/fastflowlm/lmstudio/openai),
    // custom и переводчики (libretranslate/lingva) — у них роль vision
    // выполняет Tesseract, а перевод — Translator. Tesseract — провайдер
    // категории OCR, в image-профиль не входит.
    function imageProviderEligible(type) {
        return sw.categoryOfType(type) === "ai" || sw.categoryOfType(type) === "translation"
                || type === "custom"
    }

    // MT-провайдер профиля изображений: нет модели/промптов/reasoning.
    // Аргумент — конкретный профиль (чип), без него — профиль формы.
    function imageIsTranslator(profile) {
        const provider = (profile === undefined || profile === null)
                         ? sw.imageProvider()
                         : sw.profileById(String(profile.providerId))
        if (provider === null)
            return false
        const type = String(provider.type)
        return type === "libretranslate" || type === "lingva"
    }

    function imageProviderOptions() {
        const p = sw.imageCurrent
        const savedId = p !== null ? String(p.providerId) : ""
        const out = []
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i) {
            const type = String(list[i].type)
            if (!sw.imageProviderEligible(type))
                continue
            out.push({ id: String(list[i].id), name: String(list[i].name),
                       type: type, missing: false })
        }
        // Провайдер удалён, а профиль на него ещё ссылается — показываем
        // отдельным элементом, чтобы id не потерялся при правке.
        if (savedId.length > 0) {
            let found = false
            for (let i = 0; i < out.length; ++i) {
                if (out[i].id === savedId) {
                    found = true
                    break
                }
            }
            if (!found)
                out.unshift({ id: savedId, name: qsTr("Не найден: %1").arg(savedId),
                              type: "", missing: true })
        }
        return out
    }

    function imageProviderLabels() {
        // Только имя профиля, как в форме «Текст» (без суффикса типа).
        const opts = sw.imageProviderOptions()
        const out = []
        for (let i = 0; i < opts.length; ++i)
            out.push(opts[i].name)
        return out
    }

    function imageProviderOptionIdAt(index) {
        const opts = sw.imageProviderOptions()
        if (index < 0 || index >= opts.length)
            return ""
        return opts[index].id
    }

    function imageProviderIndex() {
        const p = sw.imageCurrent
        const savedId = p !== null ? String(p.providerId) : ""
        const opts = sw.imageProviderOptions()
        for (let i = 0; i < opts.length; ++i) {
            if (opts[i].id === savedId)
                return i
        }
        return -1
    }

    function imageProviderStatusText() {
        sw.providerStatusRevision
        const p = sw.imageCurrent
        if (p === null)
            return ""
        const id = String(p.providerId)
        if (id.length === 0)
            return qsTr("Подключить провайдера — во вкладке «Провайдеры»")
        if (sw.profileIndexById(id) < 0)
            return qsTr("Провайдер не найден: %1").arg(id)
        return sw.providerStatusText(id)
    }

    function imageProviderStatusColor() {
        sw.providerStatusRevision
        const p = sw.imageCurrent
        if (p === null)
            return th.faint
        const id = String(p.providerId)
        if (id.length === 0)
            return th.faint
        if (sw.profileIndexById(id) < 0)
            return th.danger
        return sw.statusColor(sw.statusEntry(id).state)
    }

    // Точка в чипе профиля изображений: статус его провайдера.
    function imageChipDotColor(profileId) {
        const p = sw.imageProfileById(profileId)
        if (p === null)
            return ""
        sw.providerStatusRevision
        const providerId = String(p.providerId)
        if (providerId.length === 0)
            return ""
        if (sw.profileIndexById(providerId) < 0)
            return th.danger
        return sw.statusColor(sw.statusEntry(providerId).state)
    }

    function imageChipTooltip(id) {
        const p = sw.imageProfileById(id)
        if (p === null)
            return ""
        let tip = String(p.name)
        const provider = sw.profileById(String(p.providerId))
        if (provider !== null) {
            const type = String(provider.type)
            // MT-провайдер: vision нет — движок «переводчик», не ИИ.
            tip += "\n" + ((type === "libretranslate" || type === "lingva")
                           ? qsTr("Движок: переводчик · %1").arg(provider.name)
                           : qsTr("Движок: ИИ · %1").arg(provider.name))
        }
        // Режим fallback — только у vision-профилей: у MT он неприменим
        // (там всегда Tesseract + перевод).
        if (!sw.imageIsTranslator(p)) {
            if (sw.imageFallbackModeOf(p) === "ocr")
                tip += "\n" + qsTr("Fallback: Tesseract (OCR)")
            else if (sw.imageFallbackModeOf(p) === "translate")
                tip += "\n" + qsTr("Fallback: Tesseract (OCR + перевод)")
            else if (sw.imageFallbackModeOf(p) === "forceOcr")
                tip += "\n" + qsTr("Принудительно: Tesseract (OCR)")
            else if (sw.imageFallbackModeOf(p) === "forceTranslate")
                tip += "\n" + qsTr("Принудительно: Tesseract (OCR + перевод)")
        }
        if (String(p.providerId).length > 0)
            tip += "\n" + sw.providerStatusText(String(p.providerId))
        if (sw.imageActiveId === id)
            tip += "\n" + qsTr("Активный для изображений")
        return tip
    }

    // Модели: найденные проверкой провайдера + сохранённая (первой).
    function imageModelOptions() {
        sw.providerStatusRevision
        const p = sw.imageCurrent
        const out = []
        if (p === null)
            return out
        const entry = sw.statusEntry(String(p.providerId))
        for (let i = 0; i < entry.items.length; ++i) {
            const value = String(entry.items[i])
            if (out.indexOf(value) < 0)
                out.push(value)
        }
        const saved = String(p.model).trim()
        if (saved.length > 0 && out.indexOf(saved) < 0)
            out.unshift(saved)
        return out
    }

    function imageModelIndex() {
        const p = sw.imageCurrent
        if (p === null)
            return -1
        const saved = String(p.model).trim()
        if (saved.length === 0)
            return -1 // пустая модель — placeholder «— выберите модель —»
        const opts = sw.imageModelOptions()
        const i = opts.indexOf(saved)
        return i >= 0 ? i : 0
    }

    // Дефолтный промпт картинки — ключ ConfigStore, запасной вариант из C++
    // (ConfigStore::defaultImagePrompt). Задачу определяет промпт,
    // подстановки — {target_lang}/{target_code}.
    function imageDefaultPrompt() {
        return sw.textOr(Config.value("image.defaultPrompt", ""), Config.defaultImagePrompt())
    }

    // Пустой prompt в профиле показываем дефолтом, в БД не пишем.
    function imagePromptOf(profile) {
        return profile !== null ? sw.textOr(profile.prompt, sw.imageDefaultPrompt()) : ""
    }

    // «Сбросить промпт»: пусто = дефолт (image.defaultPrompt).
    function resetImagePrompt() {
        const p = sw.imageCurrent
        if (p === null)
            return
        sw.updateImageField(p.id, "prompt", "")
        imageFormPrompt.text = ""
    }

    // Промпт пост-обработки после tesseract: модель получает текст, поэтому
    // свой шаблон — починить артефакты OCR и перевести. Пусто = дефолт из C++
    // (ConfigStore::defaultImageFallbackPrompt).
    function imageDefaultFallbackPrompt() {
        return sw.textOr(Config.value("image.defaultFallbackPrompt", ""),
                         Config.defaultImageFallbackPrompt())
    }

    function imageFallbackPromptOf(profile) {
        return profile !== null
               ? sw.textOr(profile.fallbackPrompt, sw.imageDefaultFallbackPrompt()) : ""
    }

    function resetFallbackPrompt() {
        const p = sw.imageCurrent
        if (p === null)
            return
        sw.updateImageField(p.id, "fallbackPrompt", "")
        imageFormFallbackPrompt.text = ""
    }

    // Первый провайдер категории ИИ/custom (для новых профилей).
    function firstImageAiProviderId() {
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i) {
            if (sw.imageProviderEligible(String(list[i].type)))
                return String(list[i].id)
        }
        return ""
    }

    function syncImageForm() {
        const p = sw.imageCurrent
        sw.imageFormSyncing = true
        sw.imageFormProfileId = p !== null ? String(p.id) : ""
        imageFormName.text = p !== null ? String(p.name) : ""
        imageFormTimeout.text = p !== null ? String(p.timeout) : "120"
        imageFormTemperature.text = p !== null ? String(p.temperature) : "1"
        imageFormMaxSide.text = p !== null ? String(p.maxSide) : "1568"
        imageFormReasoning.checked = p !== null ? !p.disableReasoning : false
        imageFormPrompt.text = sw.imagePromptOf(p)
        imageFormFallbackPrompt.text = sw.imageFallbackPromptOf(p)
        sw.imageFormSyncing = false
        if (p !== null)
            sw.detectTemplate(p.providerId, p.model)
    }

    // Клик по чипу не снимает фокус с TextField — сохраняем форму вручную.
    function flushImageForm() {
        imagePromptSaveTimer.stop()
        const p = sw.imageCurrent
        if (p === null || sw.imageFormSyncing)
            return
        if (String(p.id) !== String(sw.imageFormProfileId))
            return

        const name = imageFormName.text.trim()
        if (name.length > 0 && name !== String(p.name))
            sw.updateImageField(p.id, "name", name, "settings.flushImageForm")

        const timeout = sw.imageTimeout(imageFormTimeout.text)
        if (timeout !== p.timeout)
            sw.updateImageField(p.id, "timeout", timeout, "settings.flushImageForm")

        const temperature = sw.textRealOf(imageFormTemperature.text, 1, 0, 2)
        if (temperature !== p.temperature)
            sw.updateImageField(p.id, "temperature", temperature, "settings.flushImageForm")

        const maxSide = sw.imageSide(imageFormMaxSide.text)
        if (maxSide !== p.maxSide)
            sw.updateImageField(p.id, "maxSide", maxSide, "settings.flushImageForm")

        const prompt = imageFormPrompt.text
        if (prompt !== sw.imagePromptOf(p))
            sw.updateImageField(p.id, "prompt", prompt, "settings.flushImageForm")

        const fallbackPrompt = imageFormFallbackPrompt.text
        if (fallbackPrompt !== sw.imageFallbackPromptOf(p))
            sw.updateImageField(p.id, "fallbackPrompt", fallbackPrompt, "settings.flushImageForm")
    }

    // slug из имени для id профиля изображений: уникален среди image.profiles
    function imageSlug(name) {
        let slug = String(name).toLowerCase()
        slug = slug.replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 32)
        if (slug.length === 0 || /^[0-9]+$/.test(slug))
            slug = "image"
        let id = slug
        let n = 2
        while (sw.imageProfileIndexById(id) >= 0) {
            id = slug + "-" + n
            ++n
        }
        return id
    }

    function addImageProfile(name) {
        // Ключ есть, а список не прочитался — новый массив не создаём.
        if (Config.hasKey("image.profiles") && sw.readImageProfiles().length === 0) {
            sw.imageProfilesError = qsTr("Не удалось прочитать профили изображений — новый профиль не создан.")
            console.warn("image.profiles: hasKey, но список пуст — запись отменена")
            return
        }
        sw.flushImageForm()
        const list = sw.readImageProfiles()
        const id = sw.imageSlug(name)
        list.push({
            id: id,
            name: name,
            providerId: sw.firstImageAiProviderId(),
            model: "",
            prompt: "",
            fallbackPrompt: "",
            fallbackMode: "translate",
            disableReasoning: true,
            timeout: 120
        })
        if (!sw.saveImageProfiles(list, "settings.addImageProfile"))
            return
        sw.imageSelectedId = id
        sw.syncImageForm()
        imageBar.reveal(id)
    }

    function removeImageProfile(id) {
        const list = sw.readImageProfiles()
        if (list.length <= 1) {
            sw.imageProfilesError = qsTr("Нельзя удалить единственный профиль изображений.")
            return
        }
        let found = 0
        const rest = []
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === id)
                ++found
            else
                rest.push(list[i])
        }
        if (found !== 1 || rest.length !== list.length - 1) {
            sw.imageProfilesError = qsTr("Профиль не найден — удаление отменено.")
            console.warn("image.profiles: remove, найдено " + found + " совпадений для " + id)
            return
        }
        if (sw.imageSelectedId === id)
            sw.imageSelectedId = rest.length > 0 ? String(rest[0].id) : ""
        if (!sw.saveImageProfiles(rest, "settings.removeImageProfile"))
            return
        if (sw.imageActiveId === id) {
            // активный удалён — активным становится первый оставшийся
            Config.setValue("image.activeId", rest.length > 0 ? String(rest[0].id) : "",
                            "settings.removeImageProfile")
        }
        sw.syncImageForm()
        imageBar.reveal(sw.imageCurrentId)
    }

    function openAddImageDialog() {
        const fallback = qsTr("Изображения %1").arg(sw.imageProfiles.length + 1)
        addImageName.text = fallback
        sw.modalMode = "add-image"
        addImageName.forceActiveFocus()
    }

    function confirmAddImageProfile() {
        const fallback = qsTr("Изображения %1").arg(sw.imageProfiles.length + 1)
        const name = addImageName.text.trim().length > 0 ? addImageName.text.trim() : fallback
        sw.modalMode = ""
        sw.addImageProfile(name)
    }

    function openDeleteImageDialog() {
        if (sw.imageCurrent === null)
            return
        if (sw.imageProfiles.length <= 1) {
            sw.imageProfilesError = qsTr("Нельзя удалить единственный профиль изображений.")
            return
        }
        sw.modalMode = "delete-image"
    }

    function confirmDeleteImageProfile() {
        const id = sw.imageCurrentId
        sw.modalMode = ""
        if (id.length > 0)
            sw.removeImageProfile(id)
    }

    // ---------- языки документа OCR (профиль type=="tesseract") ----------
    // lang — коды tessdata через «+» (rus+eng). Чипы — из tessdata по пути
    // выбранного профиля, плюс ручной ввод для недоступных кодов.
    function ocrLanguageList() {
        const p = sw.providerCurrent
        const raw = p !== null ? sw.textOf(p.lang, "") : ""
        return String(raw).split("+").map(s => s.trim()).filter(s => s.length > 0)
    }

    function ocrLanguageSelected(code) {
        return sw.ocrLanguageList().indexOf(code) >= 0
    }

    function ocrTessdataLanguages() {
        sw.providerRevision
        sw.tessdataRevision
        const p = sw.providerCurrent
        const path = p !== null ? String(p.path) : ""
        const dir = p !== null ? sw.textOf(p.tessdata, "") : ""
        // Выключенные «Системные» убирают системные языки и из чипов.
        return Providers.tessdataLanguages(path, dir, sw.tessdataShowSystem)
    }

    // После переключения «Системные» в lang могут остаться скрытые коды.
    // includeSystem передаём явно: от значения тумблера зависит список.
    function sanitizeOcrLanguages(includeSystem) {
        const p = sw.providerCurrent
        if (p === null || String(p.type) !== "tesseract")
            return
        const available = Providers.tessdataLanguages(String(p.path),
                                                      sw.textOf(p.tessdata, ""),
                                                      includeSystem === true)
        const codes = sw.ocrLanguageList().filter(code => available.indexOf(code) >= 0)
        let value = codes.join("+")
        if (value.length === 0)
            value = available.length > 0 ? String(available[0]) : "eng"
        if (value !== String(sw.textOf(p.lang, ""))) {
            sw.updateProviderField(p.id, "lang", value)
            formOcrLang.text = value
        }
    }

    // Минимум один язык: снять последний нельзя. Пишем поле lang профиля.
    function toggleOcrLanguage(code) {
        const p = sw.providerCurrent
        if (p === null)
            return
        // Устаревший чип (язык уже удалён): не добавляем несуществующий код,
        // а перерисовываем список.
        if (sw.ocrTessdataLanguages().indexOf(code) < 0) {
            sw.tessdataRevision++
            sw.providerRevision++
            return
        }
        let list = sw.ocrLanguageList()
        const i = list.indexOf(code)
        if (i >= 0) {
            if (list.length <= 1)
                return
            list.splice(i, 1)
        } else {
            list.push(code)
        }
        const value = list.join("+")
        sw.updateProviderField(p.id, "lang", value)
        formOcrLang.text = value
    }

    // ---------- менеджер языков Tesseract ----------
    // Код → имя: справочник tessdata_best (нативные названия из QLocale).
    function tessdataNameMap() {
        const out = ({})
        const list = Tessdata.catalog()
        for (let i = 0; i < list.length; ++i)
            out[String(list[i].code)] = String(list[i].name)
        return out
    }

    function tessdataName(code) {
        const map = sw.tessdataNameMap()
        return map[String(code)] !== undefined ? map[String(code)] : String(code)
    }

    // Языки, доступные OCR: приложение + системные каталоги профиля.
    function tessdataAvailableCodes() {
        sw.providerRevision
        sw.tessdataRevision
        const p = sw.providerCurrent
        const path = p !== null ? String(p.path) : "tesseract"
        const dir = p !== null ? sw.textOf(p.tessdata, "") : ""
        return Providers.tessdataLanguages(path, dir)
    }

    function tessdataAppCodes() {
        sw.tessdataRevision
        return Tessdata.installedCodes()
    }

    // Правая колонка при открытии: всё, чем OCR уже может пользоваться.
    // Пересобирает обе колонки по текущему режиму (системные вкл/выкл).
    // Вызывается при открытии и при переключении «Системные»; невыполненные
    // перетаскивания при этом сбрасываются.
    function tessdataRebuildDialog() {
        const app = sw.tessdataAppCodes()
        const available = sw.tessdataAvailableCodes()
        const systemOnly = available.filter(code => app.indexOf(String(code)) < 0)
        const rightCodes = sw.tessdataShowSystem ? available : app
        const right = []
        for (let i = 0; i < rightCodes.length; ++i) {
            const code = String(rightCodes[i])
            right.push({
                code: code,
                name: sw.tessdataName(code),
                origin: app.indexOf(code) >= 0 ? "app" : "system"
            })
        }
        right.sort((a, b) => a.name.localeCompare(b.name))

        const catalog = Tessdata.catalog()
        const left = []
        for (let i = 0; i < catalog.length; ++i) {
            const code = String(catalog[i].code)
            if (rightCodes.indexOf(code) >= 0)
                continue
            left.push({
                code: code,
                name: String(catalog[i].name),
                origin: "new",
                // системный, но не локальный: установка поставит лучшую версию
                system: systemOnly.indexOf(code) >= 0
            })
        }
        left.sort((a, b) => a.name.localeCompare(b.name))

        sw.tessdataDialogInitialRight = right.map(item => ({ code: item.code }))
        sw.tessdataDialogInitialApp = app
        sw.tessdataDialogRight = right
        sw.tessdataDialogLeft = left
        sw.tessdataSearch = ""
        tessdataSearchField.text = ""
    }

    function openTessdataDialog() {
        if (sw.tessdataQueueBusy)
            return
        // Состояние тумблера — пользовательская настройка (tessdata.showSystem).
        const showSystem = Config.value("tessdata.showSystem", true) === true
        sw.tessdataSystemSyncing = true
        sw.tessdataShowSystem = showSystem
        // checked без binding — синхронизируем явно при открытии
        tessdataSystemSwitch.checked = showSystem
        sw.tessdataSystemSyncing = false
        sw.tessdataRebuildDialog()
        sw.tessdataStatus = qsTr("Перетащите язык вправо, чтобы установить, влево — чтобы удалить. Системные можно заменить улучшенной версией: выключите «Системные».")
        sw.tessdataStatusOk = true
        sw.tessdataDialogOpen = true
    }

    // ---------- хранилище моделей Tesseract ----------
    function tessdataStorageCustom() {
        const p = sw.providerCurrent
        return p !== null ? sw.textOf(p.tessdata, "").trim() : ""
    }

    function tessdataStoragePath() {
        sw.providerRevision
        const custom = sw.tessdataStorageCustom()
        return custom.length > 0 ? custom : Tessdata.displayDirectory
    }

    function openTessdataStorageDialog() {
        Tessdata.ensureDirectory()
        sw.tessdataStorageOpen = true
    }

    function tessdataOpenStorageFolder() {
        Tessdata.openDirectory(sw.tessdataStorageCustom())
    }

    function tessdataResetStorage() {
        const p = sw.providerCurrent
        if (p !== null)
            sw.updateProviderField(p.id, "tessdata", "")
    }

    function tessdataInstalledCount() {
        sw.tessdataRevision
        return Tessdata.installedCodes().length
    }

    function tessdataRightCodes() {
        return sw.tessdataDialogRight.map(item => String(item.code))
    }

    // ---------- ручное перетаскивание между колонками ----------
    // ---------- языки результата ----------
    // Коды в порядке полной таблицы: выбранный набор хранится как массив,
    // отображение всегда в исходном порядке (без рукой сортировки).
    function languageCodesInTableOrder(codes) {
        const wanted = codes.map(function (c) { return String(c).toLowerCase() })
        const list = []
        for (let i = 0; i < sw.languageTable.length; ++i) {
            const item = sw.languageTable[i]
            if (wanted.indexOf(String(item.code).toLowerCase()) >= 0)
                list.push(String(item.code))
        }
        return list
    }

    // Config.value() возвращает sequence (Array.isArray === false), поэтому
    // набор читается по length, а не через Array.isArray/map.
    function languageCodesFromConfig() {
        const raw = Config.value("ui.resultLanguages", [])
        const list = []
        if (raw !== undefined && raw !== null && raw.length !== undefined) {
            for (let i = 0; i < raw.length; ++i)
                list.push(String(raw[i]).toLowerCase())
        }
        return list
    }

    function openLanguageDialog() {
        const saved = sw.languageCodesFromConfig()
        const initial = saved.length > 0
                ? saved
                : (sw.defaultResultLanguages.length > 0
                   ? sw.defaultResultLanguages
                   : sw.languageTable.map(function (item) { return String(item.code) }))
        sw.languageDialogSelected = sw.languageCodesInTableOrder(initial)
        sw.languageSearch = ""
        sw.languageCancelDrag()
        sw.languageDialogOpen = true
    }

    // Слева — все языки, которых нет в выбранном; поиск по названию и коду.
    function languageAvailable() {
        const query = sw.languageSearch.trim().toLowerCase()
        return sw.languageTable.filter(function (item) {
            if (sw.languageDialogSelected.indexOf(String(item.code)) >= 0)
                return false
            return query.length === 0
                || String(item.name).toLowerCase().indexOf(query) >= 0
                || String(item.code).indexOf(query) >= 0
        })
    }

    function languageSelected() {
        return sw.languageTable.filter(function (item) {
            return sw.languageDialogSelected.indexOf(String(item.code)) >= 0
        })
    }

    function languageAdd(code) {
        const wanted = String(code)
        if (sw.languageDialogSelected.indexOf(wanted) >= 0)
            return
        sw.languageDialogSelected = sw.languageDialogSelected.concat([wanted])
    }

    function languageRemove(code) {
        const wanted = String(code)
        sw.languageDialogSelected = sw.languageDialogSelected.filter(function (c) {
            return c !== wanted
        })
    }

    function languageApply() {
        const codes = sw.languageCodesInTableOrder(sw.languageDialogSelected)
        if (codes.length === 0)
            return
        Config.setValue("ui.resultLanguages", codes)
        sw.languageDialogOpen = false
    }

    function languageZoneAt(point) {
        function inside(item) {
            const topLeft = item.mapToItem(languageModal, 0, 0)
            return point.x >= topLeft.x && point.x <= topLeft.x + item.width
                && point.y >= topLeft.y && point.y <= topLeft.y + item.height
        }
        if (inside(langLeftZone))
            return "left"
        if (inside(langRightZone))
            return "right"
        return ""
    }

    function languageBeginDrag(code, from, point) {
        sw.languageDragCode = String(code)
        sw.languageDragFrom = from
        sw.languageDragStart = point
        sw.languageDragPos = point
        sw.languageDragging = false
        sw.languageDragTarget = ""
    }

    function languageUpdateDrag(point) {
        if (sw.languageDragCode.length === 0)
            return
        const dx = point.x - sw.languageDragStart.x
        const dy = point.y - sw.languageDragStart.y
        if (!sw.languageDragging && Math.sqrt(dx * dx + dy * dy) < 6)
            return
        sw.languageDragging = true
        sw.languageDragPos = point
        sw.languageDragTarget = sw.languageZoneAt(point)
    }

    function languageEndDrag(point) {
        const code = sw.languageDragCode
        const from = sw.languageDragFrom
        const dragged = sw.languageDragging
        const target = sw.languageZoneAt(point)
        sw.languageCancelDrag()
        if (!dragged || code.length === 0 || target.length === 0 || target === from)
            return
        if (from === "left" && target === "right")
            sw.languageAdd(code)
        else if (from === "right" && target === "left")
            sw.languageRemove(code)
    }

    function languageCancelDrag() {
        sw.languageDragCode = ""
        sw.languageDragFrom = ""
        sw.languageDragging = false
        sw.languageDragTarget = ""
    }

    function tessdataZoneAt(point) {
        function inside(item) {
            const topLeft = item.mapToItem(tessdataModal, 0, 0)
            return point.x >= topLeft.x && point.x <= topLeft.x + item.width
                && point.y >= topLeft.y && point.y <= topLeft.y + item.height
        }
        if (inside(leftZone))
            return "left"
        if (inside(rightZone))
            return "right"
        return ""
    }

    function tessdataBeginDrag(code, from, point) {
        sw.tessdataDragCode = String(code)
        sw.tessdataDragFrom = from
        sw.tessdataDragStart = point
        sw.tessdataDragPos = point
        sw.tessdataDragging = false
        sw.tessdataDragTarget = ""
    }

    function tessdataUpdateDrag(point) {
        if (sw.tessdataDragCode.length === 0)
            return
        const dx = point.x - sw.tessdataDragStart.x
        const dy = point.y - sw.tessdataDragStart.y
        if (!sw.tessdataDragging && Math.sqrt(dx * dx + dy * dy) < 6)
            return
        sw.tessdataDragging = true
        sw.tessdataDragPos = point
        sw.tessdataDragTarget = sw.tessdataZoneAt(point)
    }

    function tessdataEndDrag(point) {
        const code = sw.tessdataDragCode
        const from = sw.tessdataDragFrom
        const dragged = sw.tessdataDragging
        const target = sw.tessdataZoneAt(point)
        sw.tessdataDragCode = ""
        sw.tessdataDragFrom = ""
        sw.tessdataDragging = false
        sw.tessdataDragTarget = ""
        if (!dragged || code.length === 0 || target.length === 0 || target === from)
            return
        if (from === "left" && target === "right")
            sw.tessdataMoveToRight(code)
        else if (from === "right" && target === "left")
            sw.tessdataMoveToLeft(code)
    }

    function tessdataCancelDrag() {
        sw.tessdataDragCode = ""
        sw.tessdataDragFrom = ""
        sw.tessdataDragging = false
        sw.tessdataDragTarget = ""
    }

    // Фильтр «Доступных»: по названию (нативному) и коду.
    function tessdataFilteredLeft() {
        const query = sw.tessdataSearch.trim().toLowerCase()
        if (query.length === 0)
            return sw.tessdataDialogLeft
        return sw.tessdataDialogLeft.filter(item => {
            return String(item.code).indexOf(query) >= 0
                || String(item.name).toLowerCase().indexOf(query) >= 0
        })
    }

    // Слева → справа: пометить на скачивание (или вернуть удаляемый язык).
    function tessdataMoveToRight(code) {
        const wanted = String(code)
        const left = sw.tessdataDialogLeft.filter(item => String(item.code) !== wanted)
        let item = null
        for (let i = 0; i < sw.tessdataDialogRight.length; ++i) {
            if (String(sw.tessdataDialogRight[i].code) === wanted)
                item = sw.tessdataDialogRight[i]
        }
        if (left.length === sw.tessdataDialogLeft.length && item === null)
            return
        const right = sw.tessdataDialogRight.slice()
        if (item === null) {
            const app = sw.tessdataDialogInitialApp
            right.push({
                code: wanted,
                name: sw.tessdataName(wanted),
                origin: app.indexOf(wanted) >= 0 ? "app" : "staged"
            })
        }
        right.sort((a, b) => a.name.localeCompare(b.name))
        sw.tessdataDialogLeft = left
        sw.tessdataDialogRight = right
    }

    // Справа → слева: удалить можно только скачанное в приложение.
    function tessdataMoveToLeft(code) {
        const wanted = String(code)
        let removed = null
        const right = []
        for (let i = 0; i < sw.tessdataDialogRight.length; ++i) {
            const item = sw.tessdataDialogRight[i]
            if (String(item.code) === wanted) {
                removed = item
                continue
            }
            right.push(item)
        }
        if (removed === null || removed.origin === "system")
            return
        const left = sw.tessdataDialogLeft.slice()
        left.push({ code: wanted, name: removed.name, origin: "new" })
        left.sort((a, b) => a.name.localeCompare(b.name))
        sw.tessdataDialogRight = right
        sw.tessdataDialogLeft = left
    }

    function tessdataChanges() {
        const rightCodes = sw.tessdataRightCodes()
        const app = sw.tessdataDialogInitialApp
        const deletes = app.filter(code => rightCodes.indexOf(String(code)) < 0)
        const downloads = []
        for (let i = 0; i < sw.tessdataDialogRight.length; ++i) {
            const item = sw.tessdataDialogRight[i]
            if (item.origin === "staged")
                downloads.push(String(item.code))
        }
        return { deletes: deletes.map(String), downloads: downloads }
    }

    function tessdataHasChanges() {
        const changes = sw.tessdataChanges()
        return changes.deletes.length + changes.downloads.length > 0
    }

    // «Применить»: закрыть диалог и выполнить операции по очереди.
    function tessdataApplyDialog() {
        const changes = sw.tessdataChanges()
        const queue = []
        for (let i = 0; i < changes.deletes.length; ++i)
            queue.push({ op: "delete", code: String(changes.deletes[i]) })
        for (let i = 0; i < changes.downloads.length; ++i)
            queue.push({ op: "download", code: String(changes.downloads[i]) })
        sw.tessdataDialogOpen = false
        if (queue.length === 0)
            return
        const profile = sw.providerCurrent
        sw.tessdataQueueProfileId = profile !== null ? String(profile.id) : ""
        sw.tessdataQueue = queue
        sw.tessdataQueueIndex = 0
        sw.tessdataQueueErrors = 0
        sw.tessdataQueueBusy = true
        sw.tessdataQueueProgress = 0
        sw.tessdataQueueStatus = qsTr("Подготовка…")
        tessdataQueueHide.stop()
        sw.tessdataRunQueue()
    }

    function tessdataFinishQueue() {
        sw.tessdataQueueBusy = false
        sw.tessdataQueueProgress = 1
        sw.tessdataRevision++
        sw.providerRevision++

        // Удалённый язык мог остаться в поле «Языки документа» — иначе OCR
        // упадёт с «language not found». Оставляем только доступные коды.
        if (sw.tessdataQueueProfileId.length > 0) {
            const profile = sw.profileById(sw.tessdataQueueProfileId)
            if (profile !== null) {
                const available = Providers.tessdataLanguages(
                    String(sw.textOf(profile.path, "")),
                    String(sw.textOf(profile.tessdata, "")),
                    sw.tessdataShowSystem)
                const codes = String(sw.textOf(profile.lang, ""))
                    .split("+")
                    .map(s => s.trim())
                    .filter(s => s.length > 0 && available.indexOf(s) >= 0)
                let value = codes.join("+")
                if (value.length === 0)
                    value = available.length > 0 ? String(available[0]) : "eng"
                if (value !== String(sw.textOf(profile.lang, ""))) {
                    sw.updateProviderField(profile.id, "lang", value)
                    formOcrLang.text = value
                }
            }
        }

        if (sw.tessdataQueueErrors > 0)
            sw.tessdataQueueStatus = qsTr("Готово с ошибками: %1").arg(sw.tessdataQueueErrors)
        else
            sw.tessdataQueueStatus = qsTr("Готово")
        tessdataQueueHide.restart()
    }

    function tessdataRunQueue() {
        if (!sw.tessdataQueueBusy)
            return
        if (sw.tessdataQueueIndex >= sw.tessdataQueue.length) {
            sw.tessdataFinishQueue()
            return
        }
        const op = sw.tessdataQueue[sw.tessdataQueueIndex]
        if (op.op === "delete") {
            if (!Tessdata.remove(op.code))
                sw.tessdataQueueErrors++
            sw.tessdataQueueIndex++
            sw.tessdataQueueProgress = sw.tessdataQueueIndex / sw.tessdataQueue.length
            sw.tessdataRevision++
            // Чипы «Языки документа» зависят от providerRevision: без этого
            // удалённый язык оставался в списке до следующего изменения.
            sw.providerRevision++
            Qt.callLater(sw.tessdataRunQueue)
            return
        }
        sw.tessdataQueueStatus = sw.tessdataQueue.length > 1
            ? qsTr("Скачивание %1… (%2 из %3)")
                  .arg(op.code).arg(sw.tessdataQueueIndex + 1).arg(sw.tessdataQueue.length)
            : qsTr("Скачивание %1…").arg(op.code)
        const problem = Tessdata.download(op.code, "best")
        if (problem.length > 0) {
            sw.tessdataQueueErrors++
            sw.tessdataQueueIndex++
            sw.tessdataQueueProgress = sw.tessdataQueueIndex / sw.tessdataQueue.length
            Qt.callLater(sw.tessdataRunQueue)
        }
    }

    // ---------- аудио: профили провайдеров и звуковые устройства ----------
    // Раздел «Аудио»: выбранные профили STT/TTS (audio.sttProviderId и
    // audio.ttsProviderId), устройства (audio.micDevice/outputDevice) и
    // поведение кнопки записи (dictation.*). Пустой id профиля — прежнее
    // поведение: первый профиль категории.

    // Значение audio.*/dictation.* с зависимостью от audioRevision: привязки
    // к контролам пересчитываются после записи в конфиг.
    function audioValue(key, fallback) {
        sw.audioRevision
        return Config.value(key, fallback)
    }

    function profilesOfCategory(category) {
        const all = sw.providerProfiles
        const out = []
        for (let i = 0; i < all.length; ++i) {
            if (sw.categoryOfType(String(all[i].type)) === category)
                out.push(all[i])
        }
        return out
    }

    // Все профили распознавания (любого типа) — для диалога моделей и статусов.
    readonly property var audioSttAllProfiles: {
        sw.audioRevision
        return sw.profilesOfCategory("stt")
    }

    // Профили STT активного режима (audio.sttEngine): только они участвуют в
    // выборе движка и показываются чипами. Чужие по типу — не используются.
    readonly property var audioSttProfiles: {
        sw.audioRevision
        const all = sw.audioSttAllProfiles
        const external = sw.sttEngine() === "external"
        const out = []
        for (let i = 0; i < all.length; ++i) {
            const type = String(all[i].type)
            const fits = external
                ? (type === "handy" || type === "whispercpp")
                : type === "transcribecpp"
            if (fits)
                out.push(all[i])
        }
        return out
    }

    readonly property var audioTtsProfiles: {
        sw.audioRevision
        return sw.profilesOfCategory("tts")
    }

    // Режим движка распознавания: builtin (встроенный, по умолчанию) | external.
    function sttEngine() {
        sw.audioRevision
        const mode = String(Config.value("audio.sttEngine", "builtin")).toLowerCase()
        return mode === "external" ? "external" : "builtin"
    }

    function setSttEngine(mode) {
        const value = String(mode) === "external" ? "external" : "builtin"
        if (sw.sttEngine() === value)
            return
        // audioRevision обновится по сигналу Config.changed("audio.sttEngine").
        Config.setValue("audio.sttEngine", value)
    }

    // Профиль для работы: сохранённый в ключе, иначе первый профиль категории,
    // иначе пусто (профилей нет).
    function audioProfileId(profiles, key) {
        const saved = String(Config.value(key, ""))
        for (let i = 0; i < profiles.length; ++i) {
            if (String(profiles[i].id) === saved)
                return saved
        }
        return profiles.length > 0 ? String(profiles[0].id) : ""
    }

    function audioSttId() {
        sw.audioRevision
        const list = sw.audioSttProfiles  // уже только профили активного режима
        const saved = String(Config.value("audio.sttProviderId", ""))
        const external = sw.sttEngine() === "external"
        // То же правило, что в главном окне (qml/Main.qml, sttProvider()):
        // сохранённый id подходящего типа, иначе (встроенный) первый с файлом
        // модели, иначе первый профиль режима (он покажет «модель не выбрана»).
        let first = ""
        let firstWithModel = ""
        for (let i = 0; i < list.length; ++i) {
            const id = String(list[i].id)
            if (first.length === 0)
                first = id
            if (!external && firstWithModel.length === 0) {
                const path = String(list[i].model).trim()
                if (path.length > 0 && Files.isFile("file://" + path))
                    firstWithModel = id
            }
        }
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === saved)
                return saved
        }
        if (firstWithModel.length > 0)
            return firstWithModel
        return first
    }

    function audioTtsId() {
        sw.audioRevision
        return sw.audioProfileId(sw.audioTtsProfiles, "audio.ttsProviderId")
    }

    function audioProfile(profiles, id) {
        for (let i = 0; i < profiles.length; ++i) {
            if (String(profiles[i].id) === String(id))
                return profiles[i]
        }
        return null
    }

    // Короткое имя модели по пути файла: …/gigaam-v3-e2e-ctc-Q8_0.gguf →
    // gigaam-v3-e2e-ctc-Q8_0. Пустой путь — пустая строка.
    function sttModelLabel(profile) {
        if (profile === null || profile === undefined)
            return ""
        const path = String(profile.model).trim()
        if (path.length === 0)
            return ""
        let name = path.split("/").pop()
        if (name.toLowerCase().endsWith(".gguf"))
            name = name.slice(0, -5)
        return name
    }

    // Имена внешних профилей STT для приглушённой строки «не используются».
    // Профилей нет — типовые имена, чтобы строка не была пустой.
    function sttExternalEngineNames() {
        const all = sw.audioSttAllProfiles
        const names = []
        for (let i = 0; i < all.length; ++i) {
            const type = String(all[i].type)
            if (type !== "handy" && type !== "whispercpp")
                continue
            const name = String(all[i].name).trim()
            if (name.length > 0 && names.indexOf(name) < 0)
                names.push(name)
        }
        return names.length > 0 ? names.join(", ") : qsTr("Handy, Whisper.cpp")
    }

    // Встроенный профиль, который работал бы в режиме builtin: по правилам
    // выбора (сохранённый id → первый с файлом модели → первый transcribecpp).
    function sttBuiltinProfile() {
        const all = sw.audioSttAllProfiles
        const saved = String(Config.value("audio.sttProviderId", ""))
        let first = null
        let withModel = null
        for (let i = 0; i < all.length; ++i) {
            if (String(all[i].type) !== "transcribecpp")
                continue
            if (first === null)
                first = all[i]
            if (withModel === null) {
                const path = String(all[i].model).trim()
                if (path.length > 0 && Files.isFile("file://" + path))
                    withModel = all[i]
            }
        }
        for (let i = 0; i < all.length; ++i) {
            if (String(all[i].type) === "transcribecpp"
                    && String(all[i].id) === saved)
                return all[i]
        }
        return withModel !== null ? withModel : first
    }

    // Строка «Встроенный движок: Transcribe · GigaAM … — не используется».
    function sttBuiltinSummary() {
        const p = sw.sttBuiltinProfile()
        if (p === null)
            return qsTr("Встроенный движок не добавлен")
        const model = sw.sttModelLabel(p)
        const title = model.length > 0
            ? qsTr("%1 · %2").arg(String(p.name)).arg(model)
            : String(p.name)
        return qsTr("Встроенный движок: %1 — не используется").arg(title)
    }

    // Встроенный профиль выбран, но файла модели нет: в разделе «Аудио» это
    // предупреждение с кнопкой «Открыть модели…», а не красная точка статуса.
    function sttBuiltinModelMissing() {
        const id = sw.audioSttId()
        const p = sw.audioProfile(sw.audioSttAllProfiles, id)
        if (p === null || String(p.type) !== "transcribecpp")
            return false
        const path = String(p.model).trim()
        return path.length === 0 || !Files.isFile("file://" + path)
    }

    // Правка поля профиля STT из диалога «Настройки распознавания» (lang,
    // modelLang). Профиль мог быть удалён — тогда запись просто пропускается.
    function updateSttDialogField(field, value) {
        const id = String(sw.sttDialogProfileId)
        if (id.length === 0 || sw.profileIndexById(id) < 0)
            return
        sw.updateProviderField(id, String(field), value)
    }

    // Открыть диалог для конкретного профиля категории stt: из блока «Аудио»
    // приходит активный профиль, из формы провайдера — редактируемый.
    function openSttDialog(profileId) {
        const id = String(profileId)
        if (id.length === 0 || sw.profileIndexById(id) < 0)
            return
        sw.sttDialogProfileId = id
        sw.sttDialogOpen = true
    }

    // ---------- менеджер моделей STT (qml/SttModelsDialog.qml) ----------
    // Языковые колонки таблицы моделей: языки профиля STT, выбранного в
    // audio.sttProviderId, в порядке профиля (поле lang, строка «ru,en»).
    // У профиля языков нет — язык интерфейса и английский: колонки не
    // «русский по умолчанию», а то, на чём реально работает приложение.
    function sttModelLanguages() {
        const id = sw.audioSttId()
        const list = sw.providerProfiles
        const out = []
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== id)
                continue
            const parts = String(list[i].lang).split(",")
            for (let k = 0; k < parts.length; ++k) {
                const code = parts[k].trim().toLowerCase()
                if (code.length === 0 || out.indexOf(code) >= 0)
                    continue
                out.push(code)
            }
            break
        }
        if (out.length > 0)
            return out

        let ui = String(Config.value("ui.language", "system")).toLowerCase()
        if (ui === "system" || ui.length === 0)
            ui = String(Qt.uiLanguage).split("-")[0].toLowerCase()
        if (ui.length === 0 || ui === "c")
            ui = "en"
        return ui === "en" ? ["en"] : [ui, "en"]
    }

    // Активный профиль STT (по audio.sttProviderId): диалог моделей показывает
    // в подзаголовке, что используется сейчас. null — профиля STT нет.
    function sttActiveProfile() {
        const id = sw.audioSttId()
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === id)
                return list[i]
        }
        return null
    }

    // Кнопка «Создать локальный профиль» в диалоге моделей: профиль
    // transcribecpp без модели — дальше в нём выбирают скачанную модель.
    function createSttLocalProfile() {
        const list = sw.readProviderProfiles()
        let id = "transcribe"
        let suffix = 1
        while (sw.profileIndexById(id) >= 0) {
            suffix += 1
            id = "transcribe-" + suffix
        }
        list.push({
            id: id,
            name: qsTr("Transcribe"),
            type: "transcribecpp",
            url: sw.providerDefaultUrl("transcribecpp"),
            timeout: 300,
            apiKey: "",
            hasApiKey: false,
            model: "",
            path: sw.providerDefaultPath("transcribecpp"),
            voice: "",
            lang: "",
            modelLang: "auto"
        })
        sw.saveProviderProfiles(list)
        Config.setValue("audio.sttProviderId", id)
        sw.providerSelectedId = id
        sw.syncProviderForm()
        sw.providerRevision++
        sw.audioRevision++
    }

    // Путь модели активного профиля transcribecpp — для пометки «активная».
    function sttActiveModelPath() {
        const id = sw.audioSttId()
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === id && String(list[i].type) === "transcribecpp")
                return String(list[i].model)
        }
        return ""
    }

    // Есть ли профиль transcribecpp, к которому можно применить модель без
    // создания нового (активный или любой другой).
    function sttHasTargetProfile() {
        const id = sw.audioSttId()
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].type) !== "transcribecpp")
                continue
            if (String(list[i].id) === id)
                return true
        }
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].type) === "transcribecpp")
                return true
        }
        return false
    }

    // Модель выбрана в диалоге моделей: путь пишется в профиль transcribecpp,
    // который активен для аудио (или первый transcribecpp). Handy не трогаем:
    // у него model — id каталога Handy, а не путь к .gguf. Нет профиля —
    // создаём «Transcribe» и делаем активным.
    function applySttModelPath(path) {
        const modelPath = String(path).trim()
        if (modelPath.length === 0)
            return
        const list = sw.readProviderProfiles()
        const activeId = sw.audioSttId()

        let target = -1
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === activeId && String(list[i].type) === "transcribecpp") {
                target = i
                break
            }
        }
        if (target < 0) {
            for (let i = 0; i < list.length; ++i) {
                if (String(list[i].type) === "transcribecpp") {
                    target = i
                    break
                }
            }
        }

        if (target >= 0) {
            if (String(list[target].model) !== modelPath) {
                list[target].model = modelPath
                sw.saveProviderProfiles(list)
            }
            Config.setValue("audio.sttProviderId", String(list[target].id))
            return
        }

        let id = "transcribe"
        let suffix = 1
        while (sw.profileIndexById(id) >= 0) {
            suffix += 1
            id = "transcribe-" + suffix
        }
        list.push({
            id: id,
            name: qsTr("Transcribe"),
            type: "transcribecpp",
            url: sw.providerDefaultUrl("transcribecpp"),
            timeout: 300,
            apiKey: "",
            hasApiKey: false,
            model: modelPath,
            path: sw.providerDefaultPath("transcribecpp"),
            voice: "",
            lang: "",
            modelLang: "auto"
        })
        sw.saveProviderProfiles(list)
        Config.setValue("audio.sttProviderId", id)
        sw.providerSelectedId = id
        sw.syncProviderForm()
    }

    // Подсказка чипа: имя профиля, статус проверки и пометка активного.
    // У профиля STT своего providerId нет (профиль и есть провайдер), поэтому
    // статус берётся по id самого профиля — так видно «модель не выбрана»
    // вместо пустой строки.
    function audioProfileTooltip(id, stt) {
        const list = stt ? sw.audioSttAllProfiles : sw.audioTtsProfiles
        const p = sw.audioProfile(list, id)
        if (p === null)
            return ""
        let tip = String(p.name)
        if (stt) {
            tip += "\n" + (sw.sttModelMissing(p)
                           ? qsTr("модель не выбрана")
                           : sw.providerStatusText(String(p.id)))
        } else if (sw.profileIndexById(String(p.providerId)) >= 0) {
            tip += "\n" + sw.providerStatusText(String(p.providerId))
        }
        tip += "\n" + qsTr("Активный профиль раздела")
        return tip
    }

    // Локальный STT без файла модели: профиль есть, но не настроен —
    // это не «недоступен» (красная точка), а «модель не выбрана» (серая).
    function sttModelMissing(profile) {
        if (profile === null || profile === undefined)
            return false
        if (String(profile.type) !== "transcribecpp")
            return false
        const path = String(profile.model).trim()
        return path.length === 0 || !Files.isFile("file://" + path)
    }

    // Точка профиля STT: серая без модели, иначе цвет статуса проверки.
    function sttDotColor(profileId) {
        sw.providerStatusRevision
        const p = sw.audioProfile(sw.audioSttAllProfiles, profileId)
        if (p === null)
            return ""
        if (sw.sttModelMissing(p))
            return th.faint
        return sw.statusColor(sw.statusEntry(String(profileId)).state)
    }

    // Подпись «Голос · Язык» выбранного профиля озвучки: у qt-tts голос и
    // язык хранятся в профиле, пустые значения — настройки системы. Язык может
    // быть списком кодов («ru,en») — показываем названиями.
    function audioTtsSummary() {
        const p = sw.audioProfile(sw.audioTtsProfiles, sw.audioTtsId())
        if (p === null)
            return ""
        const voice = String(p.voice).length > 0 ? String(p.voice) : qsTr("системный")
        const names = []
        const parts = String(p.lang).split(",")
        for (let i = 0; i < parts.length; ++i) {
            const code = parts[i].trim()
            if (code.length > 0)
                names.push(sw.languageNameFor(code))
        }
        const lang = names.length > 0 ? names.join(", ") : qsTr("системный")
        return qsTr("Голос: %1 · Язык: %2").arg(voice).arg(lang)
    }

    // Нативное название языка по коду (как в главном окне).
    function languageNameFor(code) {
        const wanted = String(code).toLowerCase()
        for (let i = 0; i < sw.languageTable.length; ++i) {
            if (String(sw.languageTable[i].code).toLowerCase() === wanted)
                return String(sw.languageTable[i].name)
        }
        return wanted.length > 0 ? wanted.toUpperCase() : ""
    }

    // ---------- устройства и варианты (метки + индексы для ThemedCombo) ----------
    // Первый пункт — пустой id: «системное по умолчанию». Сохранённое
    // устройство, которого сейчас нет, остаётся пунктом списка — иначе выбор
    // молча сбросился бы при отключении гарнитуры.
    function audioDeviceOptions(items, savedId, fallbackLabel) {
        const out = [{ id: "", name: fallbackLabel }]
        for (let i = 0; i < items.length; ++i)
            out.push({ id: String(items[i].id), name: String(items[i].name) })
        const saved = String(savedId)
        if (saved.length > 0) {
            let found = false
            for (let i = 0; i < out.length; ++i) {
                if (out[i].id === saved) {
                    found = true
                    break
                }
            }
            if (!found)
                out.push({ id: saved, name: qsTr("%1 (недоступен)").arg(saved) })
        }
        return out
    }

    readonly property var audioInputOptions: {
        sw.audioDevicesRevision
        return sw.audioDeviceOptions(AudioDevices.inputs(),
                                     sw.audioValue("audio.micDevice", ""),
                                     qsTr("Системный по умолчанию"))
    }

    readonly property var audioOutputOptions: {
        sw.audioDevicesRevision
        return sw.audioDeviceOptions(AudioDevices.outputs(),
                                     sw.audioValue("audio.outputDevice", ""),
                                     qsTr("Системный по умолчанию"))
    }

    function optionLabels(options) {
        const out = []
        for (let i = 0; i < options.length; ++i)
            out.push(String(options[i].name))
        return out
    }

    function optionIndex(options, id) {
        const wanted = String(id)
        for (let i = 0; i < options.length; ++i) {
            if (String(options[i].id) === wanted)
                return i
        }
        return 0
    }

    // Входной канал: как сводить многоканальный вход в один поток.
    readonly property var audioChannelOptions: [
        { id: "average", name: qsTr("Усреднять все каналы") },
        { id: "mono", name: qsTr("Моно") },
        { id: "left", name: qsTr("Левый") },
        { id: "right", name: qsTr("Правый") }
    ]

    // Поведение кнопки микрофона в главном окне.
    readonly property var dictationButtonModes: [
        { id: "toggle", name: qsTr("Переключение") },
        { id: "hold", name: qsTr("Удержание") },
        { id: "until-silence", name: qsTr("Один клик — до тишины") }
    ]

    // ---------- статус проверки ----------
    function statusEntry(id) {
        const entry = sw.providerStatus[id]
        return entry === undefined ? { state: "idle", items: [], error: "" } : entry
    }

    // ---------- ключи в keyring ----------
    function setKeyStatus(id, ok, text) {
        sw.keyStatusId = id
        sw.keyStatusOk = ok
        sw.keyStatusText = text
    }

    // Ручная очистка сирот в KWallet: результат — сигналы removed/orphansChanged.
    function pruneOrphanSecrets() {
        sw.orphanStatusOk = true
        sw.orphanStatusText = qsTr("Удаление из KWallet…")
        Secrets.pruneOrphans()
    }

    // Флаг в БД после успешной операции с keyring; открытый ключ (если остался
    // от неудачной миграции) из профиля убираем.
    function setProviderKeyState(id, hasKey) {
        const list = sw.readProviderProfiles()
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== id)
                continue
            let changed = false
            if (list[i].hasApiKey !== hasKey) {
                list[i].hasApiKey = hasKey
                changed = true
            }
            if (list[i].apiKey.length > 0) {
                list[i].apiKey = ""
                changed = true
            }
            if (changed)
                sw.saveProviderProfiles(list)
            return
        }
    }

    // Мапу заменяем целиком: привязки к providerStatus перерисуются.
    function setProviderStatus(id, state, items, error) {
        const next = {}
        for (const key in sw.providerStatus)
            next[key] = sw.providerStatus[key]
        next[id] = { state: state,
                     items: items === undefined ? [] : items,
                     error: error === undefined ? "" : error }
        sw.providerStatus = next
        sw.providerStatusRevision++
    }

    function providerStatusText(id) {
        const entry = sw.statusEntry(id)
        if (entry.state === "online")
            return qsTr("Онлайн")
        if (entry.state === "offline")
            return entry.error.length > 0 ? qsTr("Недоступен: %1").arg(entry.error)
                                          : qsTr("Недоступен")
        if (entry.state === "checking")
            return qsTr("Проверка…")
        // idle с пояснением (локальный STT без модели): показываем причину,
        // иначе «Не проверялся» выглядит как незапущенная проверка.
        if (entry.error.length > 0)
            return entry.error
        return qsTr("Не проверялся")
    }

    function statusColor(state) {
        if (state === "online")
            return th.ok
        if (state === "offline")
            return th.danger
        if (state === "checking")
            return th.warn
        return th.faint
    }

    function probeProvider(id) {
        const p = sw.profileById(id)
        if (p === null)
            return
        sw.setProviderStatus(id, "checking", [], "")
        // C++ зажимает таймаут проверки в 2..10 с; API-ключ проверка берёт из keyring
        Providers.probe(String(p.id), p.type, p.url, p.path, p.timeout,
                        sw.probeTargetFor(String(p.id)), String(p.model))
    }

    // Целевой язык для проверки провайдера (B-04): у Lingva проверяется
    // реальное направление — из активного профиля, иначе из первого профиля
    // на этом провайдере.
    function probeTargetFor(providerId) {
        const list = sw.textProfiles
        const activeId = sw.textActiveId
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].providerId) === String(providerId)
                    && String(list[i].id) === String(activeId))
                return String(list[i].to || "")
        }
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].providerId) === String(providerId))
                return String(list[i].to || "")
        }
        return ""
    }

    function probeAllProviders() {
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i)
            sw.probeProvider(String(list[i].id))
    }

    // Автопроверка: только когда окно видимо и не чаще раза в 400 мс.
    function scheduleProbeAll() {
        if (!sw.visible)
            return
        probeDebounce.restart()
    }

    // ---------- типы и имена по умолчанию ----------
    function providerTypeIndex(type) {
        const i = sw.providerTypeKeys.indexOf(type)
        return i >= 0 ? i : sw.providerTypeKeys.length - 1
    }

    function providerDefaultName(type, number) {
        const info = sw.providerTypeInfo(type)
        if (info !== null && String(info.defaultName).length > 0)
            return String(info.defaultName)
        return qsTr("Провайдер %1").arg(number)
    }

    function providerDefaultUrl(type) {
        const info = sw.providerTypeInfo(type)
        return info !== null ? String(info.defaultUrl) : ""
    }

    // TTS/STT/OCR: пусто в поле — C++ ищет piper / edge-tts / whisper-cli /
    // tesseract в PATH, но при добавлении подставляем имя явно, чтобы его
    // было видно в форме.
    function providerDefaultPath(type) {
        const info = sw.providerTypeInfo(type)
        return info !== null ? String(info.defaultPath) : ""
    }

    // Языки OCR по умолчанию: rus+eng, если оба есть в tessdata; иначе первый
    // доступный код; ничего не нашлось — eng.
    function defaultTesseractLang() {
        const langs = Providers.tessdataLanguages("tesseract", "", sw.tessdataShowSystem)
        if (langs.indexOf("rus") >= 0 && langs.indexOf("eng") >= 0)
            return "rus+eng"
        return langs.length > 0 ? String(langs[0]) : "eng"
    }

    // ---------- Qt Speech (провайдер qt-tts) ----------
    // Списки берутся из синглтона Tts при каждом обращении: QTextToSpeech
    // создаётся один раз, вызовы дешёвые. Языки/голоса — выбранного движка.
    function ttsEngine() {
        const p = sw.providerCurrent
        return p !== null ? String(p.model) : ""
    }

    function ttsLanguageItems() {
        return Tts.languages(sw.ttsEngine())
    }

    function ttsLanguageNames() {
        const list = sw.ttsLanguageItems()
        const out = []
        for (let i = 0; i < list.length; ++i)
            out.push(String(list[i].name))
        return out
    }

    function ttsVoiceItems() {
        const p = sw.providerCurrent
        const lang = p !== null ? String(p.lang) : ""
        return Tts.voices(lang, sw.ttsEngine())
    }

    function ttsVoiceNames() {
        const list = sw.ttsVoiceItems()
        const out = []
        for (let i = 0; i < list.length; ++i)
            out.push(String(list[i].name))
        return out
    }

    function ttsVoiceLabels() {
        const list = sw.ttsVoiceItems()
        const out = []
        for (let i = 0; i < list.length; ++i)
            out.push(String(list[i].display))
        return out
    }

    // Индекс значения профиля в списке строк (пусто/нет — -1).
    function indexOfValue(values, value, ignoreCase) {
        const wanted = String(value)
        if (wanted.length === 0)
            return -1
        for (let i = 0; i < values.length; ++i) {
            const current = String(values[i])
            if (ignoreCase === true ? current.toLowerCase() === wanted.toLowerCase()
                                    : current === wanted)
                return i
        }
        return -1
    }

    function addProviderProfile(name, type) {
        const list = sw.readProviderProfiles()
        // id — читаемый слаг из имени (нижний регистр, дефисы), занятость
        // профилями и записями providers.secretIds учитывает C++.
        const id = Secrets.makeId(name, type)
        list.push({
            id: id,
            name: name,
            type: type,
            url: sw.providerDefaultUrl(type),
            timeout: 60,
            apiKey: "",
            hasApiKey: false,
            model: "",
            path: sw.providerDefaultPath(type),
            voice: "",
            lang: type === "tesseract" ? sw.defaultTesseractLang() : "",
            // у OCR-профиля: готовить картинку перед tesseract
            preprocess: true,
            // у OCR-профиля: свой каталог tessdata (пусто — автоопределение)
            tessdata: ""
        })
        sw.providerSelectedId = id
        sw.saveProviderProfiles(list)
        sw.syncProviderForm()
        sw.revealProviderChip(id)
    }

    function removeProviderProfile(id) {
        const list = sw.readProviderProfiles()
        const rest = []
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== id)
                rest.push(list[i])
        }
        Providers.abort(id)
        // ключ профиля в keyring больше не нужен; ошибка удаления оставит
        // запись «сиротой» — её покажет строка над формой
        const pending = {}
        for (const key in sw.secretRemovalPending)
            pending[key] = sw.secretRemovalPending[key]
        pending[id] = true
        sw.secretRemovalPending = pending
        Secrets.remove(id)
        if (sw.keyStatusId === id) {
            sw.keyStatusId = ""
            sw.keyStatusText = ""
        }
        const nextStatus = {}
        for (const key in sw.providerStatus) {
            if (key !== id)
                nextStatus[key] = sw.providerStatus[key]
        }
        sw.providerStatus = nextStatus
        if (sw.providerSelectedId === id)
            sw.providerSelectedId = rest.length > 0 ? String(rest[0].id) : ""
        sw.saveProviderProfiles(rest)
        sw.syncProviderForm()
        sw.revealProviderChip(sw.providerCurrentId)
    }

    // Прокручивает бар так, чтобы чип был виден целиком (после «Добавить…»
    // профиль появляется за правым краем). Геометрия готова после раскладки,
    // поэтому запрос повторяется таймером внутри ProfileBar.
    function revealProviderChip(id) {
        if (id !== undefined && id !== null && String(id).length > 0)
            providerBar.reveal(String(id))
    }

    // Переносит данные выбранного профиля в поля формы (привязки нельзя:
    // ввод в TextField разрывает binding).
    function syncProviderForm() {
        // Настройка видимости системных языков действует и на чипы, и на менеджер.
        sw.tessdataShowSystem = Config.value("tessdata.showSystem", true) === true
        const p = sw.providerCurrent
        const has = p !== null
        sw.formProfileId = has ? String(p.id) : ""
        formName.text = has ? p.name : ""
        formType.currentIndex = has ? sw.providerTypeIndex(p.type) : 0
        formUrl.text = has ? p.url : ""
        formPath.text = has ? p.path : ""
        formVoice.text = has ? p.voice : ""
        formLang.text = has ? p.lang : ""
        formOcrLang.text = has ? p.lang : ""
        formModel.text = has ? p.model : ""
        formTimeout.text = has ? String(p.timeout) : "60"
        // сам ключ в форму не попадает: поле всегда пустое, состояние — по hasApiKey
        formApiKey.text = ""
        if (has && sw.keyStatusId !== String(p.id)) {
            sw.keyStatusId = ""
            sw.keyStatusText = ""
        }
        // Системные языки выключены: чистим lang от недоступных кодов и здесь,
        // чтобы после перезапуска не осталось «невидимых» языков.
        if (has && String(p.type) === "tesseract" && !sw.tessdataShowSystem)
            Qt.callLater(function() { sw.sanitizeOcrLanguages(false) })
    }

    function openAddDialog() {
        addType.currentIndex = 0
        addName.text = sw.providerDefaultName("ollama", sw.providerProfiles.length + 1)
        addName.lastDefault = addName.text
        sw.modalMode = "add"
        addName.forceActiveFocus()
    }

    // Имя подставляется по типу, пока пользователь не изменил его вручную.
    function syncAddNameDefault() {
        const type = sw.providerTypeKeys[addType.currentIndex]
        const fallback = sw.providerDefaultName(type, sw.providerProfiles.length + 1)
        const current = addName.text.trim()
        if (current.length === 0 || current === addName.lastDefault)
            addName.text = fallback
        addName.lastDefault = fallback
    }

    function confirmAddProfile() {
        const type = sw.providerTypeKeys[addType.currentIndex]
        const fallback = sw.providerDefaultName(type, sw.providerProfiles.length + 1)
        const name = addName.text.trim().length > 0 ? addName.text.trim() : fallback
        sw.modalMode = ""
        sw.addProviderProfile(name, type)
    }

    function openDeleteDialog() {
        if (sw.providerCurrent !== null)
            sw.modalMode = "delete"
    }

    function confirmDeleteProfile() {
        const id = sw.providerCurrentId
        sw.modalMode = ""
        if (id.length > 0)
            sw.removeProviderProfile(id)
    }

    // Одно действие подтверждения для всех мини-диалогов окна.
    function acceptModal() {
        if (sw.modalMode === "delete")
            sw.confirmDeleteProfile()
        else if (sw.modalMode === "delete-text")
            sw.confirmDeleteTextProfile()
        else if (sw.modalMode === "delete-image")
            sw.confirmDeleteImageProfile()
        else if (sw.modalMode === "add-text")
            sw.confirmAddTextProfile()
        else if (sw.modalMode === "add-image")
            sw.confirmAddImageProfile()
        else
            sw.confirmAddProfile()
    }

    // Выбор раздела/показ окна — повод перепроверить всех. Разделам «Текст» и
    // «Изображения» статусы провайдеров нужны для точек в чипах и списков.
    onSectionChanged: {
        if (sw.section === 1 || sw.section === 2 || sw.section === 3 || sw.section === 4)
            sw.scheduleProbeAll()
        if (sw.section !== 2)
            sw.flushTextPrompt()
        if (sw.section !== 3)
            sw.flushImageForm()
        if (sw.section === 6)
            sw.refreshLog()
    }
    onVisibleChanged: {
        if (sw.visible)
            sw.scheduleProbeAll()
        else {
            sw.flushTextPrompt()
            sw.flushImageForm()
        }
    }

    Timer {
        id: promptSaveTimer
        interval: 500
        repeat: false
        running: false
        onTriggered: sw.flushTextPrompt()
    }

    // TextArea промпта картинок: у TextArea нет editingFinished, сохраняем по
    // паузе ввода и перед сменой профиля/раздела/закрытием окна.
    Timer {
        id: imagePromptSaveTimer
        interval: 500
        repeat: false
        running: false
        onTriggered: sw.flushImageForm()
    }

    Timer {
        id: probeDebounce
        interval: 400
        repeat: false
        running: false
        onTriggered: sw.probeAllProviders()
    }

    function themeMode() { return Config.value("ui.theme", "system") }
    function modeIndex(mode) { return mode === "system" ? 0 : (mode === "dark" ? 1 : 2) }
    function refreshTheme() {
        const mode = sw.themeMode()
        sw.light = mode === "light" ? true : (mode === "dark" ? false : !Config.systemDark)
    }

    Component.onCompleted: {
        sw.refreshTheme()
        sw.syncProviderForm()
        sw.revealProviderChip(sw.providerCurrentId)
        sw.syncTextForm()
        sw.syncImageForm()
        // окно настроек обычно открывается видимым — тогда проверка стартует сразу
        sw.scheduleProbeAll()
        if (Qt.application.arguments.indexOf("--test-popup") >= 0)
            Qt.callLater(() => Qt.callLater(() => themeCombo.popup.open()))
        if (Qt.application.arguments.indexOf("--print-geometry") >= 0)
            Qt.callLater(() => console.log("GEOM settings", x, y, width, height))
    }

    function show() {
        visible = true
        raise()
        requestActivate()
    }

    QtObject {
        id: th
        readonly property color bg: sw.light ? "#eef1f7" : "#11151d"
        readonly property color panel: sw.light ? "#ffffff" : "#171c26"
        readonly property color panel2: sw.light ? "#f4f6fb" : "#1d2431"
        readonly property color line: sw.light ? "#d7dce7" : "#28303f"
        readonly property color text: sw.light ? "#111826" : "#e7ebf3"
        readonly property color dim: sw.light ? "#5b667a" : "#98a2b3"
        readonly property color faint: sw.light ? "#8b95a7" : "#657084"
        readonly property color accent: sw.light ? "#2f6bef" : "#5b8cff"
        readonly property color accentSoft: sw.light ? "#dbe6ff" : "#1e2a4d"
        readonly property color danger: sw.light ? "#c0392b" : "#ff6b6b"
        // статусы проверки: онлайн / проверка / недоступен / не проверялся (faint)
        readonly property color ok: sw.light ? "#1f9d63" : "#3ddc97"
        readonly property color warn: sw.light ? "#b7791f" : "#ffb454"
    }

    Shortcut { sequences: ["Ctrl+,"]; onActivated: sw.show() }
    Shortcut {
        sequences: ["Esc"]
        onActivated: {
            if (sw.sttModelsOpen)
                sw.sttModelsOpen = false
            else if (sw.sttDialogOpen)
                sw.sttDialogOpen = false
            else if (sw.tessdataStorageOpen)
                sw.tessdataStorageOpen = false
            else if (sw.languageDialogOpen)
                sw.languageDialogOpen = false
            else if (sw.tessdataDialogOpen)
                sw.tessdataDialogOpen = false
            else if (sw.modalMode !== "")
                sw.modalMode = ""
            else
                sw.visible = false
        }
    }

    // Очередь языков Tesseract: прогресс и результат одной загрузки.
    Connections {
        target: Tessdata
        function onProgress(code, received, total) {
            if (!sw.tessdataQueueBusy || sw.tessdataQueueIndex >= sw.tessdataQueue.length)
                return
            const op = sw.tessdataQueue[sw.tessdataQueueIndex]
            if (op.op !== "download" || op.code !== code)
                return
            const fraction = total > 0 ? received / total : 0
            sw.tessdataQueueProgress =
                (sw.tessdataQueueIndex + fraction) / sw.tessdataQueue.length
            sw.tessdataQueueStatus = total > 0
                ? qsTr("Скачивание %1: %2%").arg(code).arg(Math.floor(fraction * 100))
                : qsTr("Скачивание %1…").arg(code)
        }
        function onFinished(code, ok, error) {
            if (!sw.tessdataQueueBusy || sw.tessdataQueueIndex >= sw.tessdataQueue.length)
                return
            const op = sw.tessdataQueue[sw.tessdataQueueIndex]
            if (op.op !== "download" || op.code !== code)
                return
            if (!ok) {
                sw.tessdataQueueErrors++
                sw.tessdataQueueStatus = qsTr("Ошибка (%1): %2").arg(code, error)
            }
            sw.tessdataQueueIndex++
            sw.tessdataQueueProgress = sw.tessdataQueueIndex / sw.tessdataQueue.length
            sw.tessdataRevision++
            // Чипы «Языки документа» зависят от providerRevision.
            sw.providerRevision++
            Qt.callLater(sw.tessdataRunQueue)
        }
    }

    Timer {
        id: tessdataQueueHide
        interval: 6000
        repeat: false
        onTriggered: {
            if (!sw.tessdataQueueBusy) {
                sw.tessdataQueueStatus = ""
                sw.tessdataQueueProgress = 0
            }
        }
    }

    Connections {
        target: Config
        function onChanged(key) {
            if (key === "ui.theme") {
                sw.refreshTheme()
                sw.themeRevision++
            } else if (key === "ui.language") {
                sw.languageRevision++
            } else if (key.indexOf("providers.") === 0) {
                sw.providerRevision++
                // перечитываем форму только при смене профиля: иначе запись одного
                // поля затирала бы несохранённый ввод в соседних
                if (sw.providerCurrentId !== sw.formProfileId)
                    sw.syncProviderForm()
                // правка профиля — повод перепроверить (с дебаунсом, только видимое окно)
                sw.scheduleProbeAll()
            } else if (key.indexOf("text.") === 0) {
                sw.textRevision++
                // поля формы обновляем только при смене профиля (как у провайдеров)
                if (sw.textCurrentId !== sw.textFormProfileId)
                    sw.syncTextForm()
            } else if (key.indexOf("image.") === 0) {
                sw.imageRevision++
                if (sw.imageCurrentId !== sw.imageFormProfileId)
                    sw.syncImageForm()
            } else if (key.indexOf("audio.") === 0 || key.indexOf("dictation.") === 0) {
                // раздел «Аудио»: выбранные профили STT/TTS, устройства, кнопка
                sw.audioRevision++
            }
        }
    }

    // Устройства добавились/пропали или сменилось устройство по умолчанию:
    // комбо «Микрофон»/«Устройство вывода» перечитывают AudioDevices.
    Connections {
        target: AudioDevices
        function onDevicesChanged() { sw.audioDevicesRevision++ }
    }

    // Результаты проверки: статус живёт в QML-мапе, в конфиг не пишется.
    Connections {
        target: Providers
        function onStarted(id) {
            sw.setProviderStatus(id, "checking", [], "")
        }
        function onFinished(id, online, items, error) {
            sw.setProviderStatus(id, online ? "online" : "offline", items, error)
        }
        // Локальный STT без модели: не ошибка проверки — серая точка и
        // пояснение в тултипе (статус остаётся idle, а не offline).
        function onIdle(id, note) {
            sw.setProviderStatus(id, "idle", [], note)
        }
    }

    // Keyring (KWallet): состояние ключа в БД — только флаг hasApiKey.
    Connections {
        target: Secrets
        function onStored(id, ok, error) {
            if (ok) {
                sw.setProviderKeyState(id, true)
                sw.setKeyStatus(id, true, qsTr("Ключ сохранён в KWallet"))
            } else {
                sw.setKeyStatus(id, false, qsTr("Не удалось сохранить: %1").arg(error))
            }
            sw.providerRevision++
        }
        function onRemoved(id, ok, error) {
            // Снимаем пометку «удаление в полёте» (обычное удаление профиля).
            if (sw.secretRemovalPending[id]) {
                const next = {}
                for (const key in sw.secretRemovalPending) {
                    if (key !== id)
                        next[key] = sw.secretRemovalPending[key]
                }
                sw.secretRemovalPending = next
            }
            // Удаление «сироты» (pruneOrphans): профиля уже нет, поэтому не
            // трогаем статус ключа выбранного профиля — только строку сирот.
            if (sw.profileIndexById(id) < 0) {
                if (!ok) {
                    sw.orphanStatusOk = false
                    sw.orphanStatusText = qsTr("Не удалось удалить ключ из KWallet: %1").arg(error)
                }
                sw.providerRevision++
                return
            }
            if (ok) {
                sw.setProviderKeyState(id, false)
                sw.setKeyStatus(id, true, qsTr("Ключ удалён из KWallet"))
            } else {
                sw.setKeyStatus(id, false, qsTr("Не удалось удалить: %1").arg(error))
            }
            sw.providerRevision++
        }
        function onOrphansChanged(count) {
            sw.orphanRevision++
            // Все сироты убраны — строка исчезнет вместе со статусом.
            if (count === 0)
                sw.orphanStatusText = ""
        }
        // доступность keyring выясняется первым же job'ом (чтение при проверке)
        function onLoaded(id, ok, error) {
            sw.providerRevision++
        }
    }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // Палитра для Basic-контролов (TextField/Button/TextArea): они берут
        // цвета из QPalette, а не из th.*, и в тёмной теме иначе белеют.
        palette.window: th.bg
        palette.windowText: th.text
        palette.base: th.panel2
        palette.alternateBase: th.panel
        palette.text: th.text
        palette.placeholderText: th.faint
        palette.button: th.panel2
        palette.buttonText: th.text
        palette.brightText: "#ffffff"
        palette.highlight: th.accent
        palette.highlightedText: "#ffffff"
        palette.toolTipBase: th.panel2
        palette.toolTipText: th.text
        palette.mid: th.line
        palette.midlight: sw.light ? "#c9d0de" : "#3a4354"
        palette.dark: sw.light ? "#6b768a" : "#4c5970"
        palette.light: th.panel

        // ---------- навигация ----------
        Rectangle {
            Layout.fillHeight: true
            Layout.preferredWidth: 220
            color: th.panel

            Rectangle {
                width: 1
                height: parent.height
                anchors.right: parent.right
                color: th.line
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 4

                Text {
                    text: qsTr("НАСТРОЙКИ")
                    color: th.faint
                    font.pixelSize: 10
                    font.letterSpacing: 1
                    Layout.bottomMargin: 6
                }

                Repeater {
                    model: [qsTr("Общие"), qsTr("Провайдеры"), qsTr("Текст"), qsTr("Изображения"), qsTr("Аудио"), qsTr("Горячие клавиши"), qsTr("Диагностика")]
                    delegate: Rectangle {
                        required property int index
                        required property string modelData
                        Layout.fillWidth: true
                        height: 38
                        radius: 9
                        color: sw.section === index ? th.accentSoft : (navHover.hovered ? th.panel2 : "transparent")

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData
                            color: sw.section === index ? th.accent : th.dim
                            font.pixelSize: 13
                            font.bold: sw.section === index
                        }

                        HoverHandler { id: navHover }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sw.section = index
                        }
                    }
                }

                Item { Layout.fillHeight: true }

                Text {
                    Layout.fillWidth: true
                    text: Config.databasePath()
                    color: th.faint
                    font.pixelSize: 10
                    elide: Text.ElideMiddle
                    wrapMode: Text.WrapAnywhere
                }
            }
        }

        // ---------- содержимое ----------
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 52
                color: "transparent"

                Rectangle {
                    width: parent.width
                    height: 1
                    anchors.bottom: parent.bottom
                    color: th.line
                }

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 20
                    anchors.verticalCenter: parent.verticalCenter
                    text: [qsTr("Общие"), qsTr("Провайдеры"), qsTr("Текст"), qsTr("Изображения"), qsTr("Аудио"), qsTr("Горячие клавиши"), qsTr("Диагностика")][sw.section]
                    color: th.text
                    font.pixelSize: 15
                    font.bold: true
                }
            }

            ScrollView {
                id: settingsScroll
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                // Горизонтальной прокрутки в настройках нет. Без явного contentWidth
                // ScrollView берёт implicitWidth содержимого: если он меньше окна,
                // колонка с anchors.horizontalCenter уезжает влево.
                contentWidth: settingsScroll.width

                ColumnLayout {
                    id: contentColumn
                    // фиксированная ширина: поля формы не тянутся за окном
                    width: 560
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 14

                    // ---- ОБЩИЕ ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        visible: sw.section === 0

                        SettingCard {
                            label: qsTr("Тема")
                            hint: qsTr("Тёмная по умолчанию; Ctrl+T переключает в главном окне.")
                            ThemedCombo {
                                id: themeCombo
                                theme: th
                                Layout.preferredWidth: 180
                                // стабильные id + локализуемые подписи (retranslate
                                // не сбрасывает currentIndex через setModel)
                                model: ["system", "dark", "light"]
                                labels: [qsTr("Системная"), qsTr("Тёмная"), qsTr("Светлая")]
                                currentIndex: {
                                    sw.themeRevision
                                    return sw.modeIndex(sw.themeMode())
                                }
                                onActivated: (index) => Config.setValue("ui.theme", model[index])
                            }
                        }

                        SettingCard {
                            label: qsTr("Язык интерфейса")
                            hint: qsTr("Системный берёт язык из локали; переключение без перезапуска.")
                            ThemedCombo {
                                theme: th
                                Layout.preferredWidth: 200
                                model: ["system", "ru", "en"]
                                labels: [qsTr("Системный"), qsTr("Русский"), qsTr("English")]
                                currentIndex: {
                                    sw.languageRevision
                                    const l = sw.textOf(Config.value("ui.language", "system"), "system")
                                    return l === "ru" ? 1 : (l === "en" ? 2 : 0)
                                }
                                onActivated: (index) => Config.setValue("ui.language", model[index])
                            }
                        }

                        SettingCard {
                            label: qsTr("Языки перевода")
                            hint: qsTr("Какие языки показывать в селекторе результата. По умолчанию — все.")
                            Button {
                                text: qsTr("Выбрать…")
                                onClicked: sw.openLanguageDialog()
                            }
                        }

                        SettingCard {
                            label: qsTr("Запускать свёрнутым")
                            hint: qsTr("Приложение стартует в трее, главное окно не показывается.")
                            Switch {
                                checked: Config.value("ui.startMinimized", false)
                                onToggled: Config.setValue("ui.startMinimized", checked)
                            }
                        }

                        SettingCard {
                            label: qsTr("Файлы настроек")
                            hint: Config.databasePath()
                            Button {
                                text: qsTr("Открыть папку")
                                onClicked: Qt.openUrlExternally("file://" + Config.directory())
                            }
                        }
                    }

                    // ---- ПРОВАЙДЕРЫ ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        visible: sw.section === 1

                        // бар профилей (чипы-профили + «Добавить…»); сам бар —
                        // отдельный компонент qml/ProfileBar.qml
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 2
                            spacing: 8

                            ProfileBar {
                                id: providerBar
                                theme: th
                                Layout.fillWidth: true
                                items: sw.providerProfiles
                                currentId: sw.providerCurrentId
                                idRole: "id"
                                labelRole: "name"
                                statusColorFor: (id) => sw.statusColor(sw.statusEntry(id).state)
                                tooltipFor: (id) => sw.providerStatusText(id)
                                onActivated: (id) => {
                                    sw.providerSelectedId = id
                                    sw.syncProviderForm()
                                }
                            }

                            // главное действие раздела — в стиле «Обработать»
                            Rectangle {
                                id: addProviderBtn
                                implicitWidth: addProviderLabel.implicitWidth + 34
                                Layout.preferredHeight: 38
                                Layout.alignment: Qt.AlignVCenter
                                radius: 10
                                color: addProviderHover.hovered ? Qt.lighter(th.accent, 1.12) : th.accent

                                Text {
                                    id: addProviderLabel
                                    anchors.centerIn: parent
                                    text: qsTr("Добавить…")
                                    color: "#ffffff"
                                    font.pixelSize: 13
                                    font.bold: true
                                }

                                HoverHandler { id: addProviderHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: sw.openAddDialog()
                                }

                                ToolTip.visible: addProviderHover.hovered
                                ToolTip.delay: 500
                                ToolTip.text: qsTr("Новый профиль провайдера")
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: sw.providerProfiles.length === 0
                            text: qsTr("Профилей пока нет — нажмите «Добавить…».")
                            color: th.faint
                            font.pixelSize: 12
                        }

                        // Сироты в KWallet: ключи удалённых профилей, которые не
                        // удалось убрать (KWallet заперт/недоступен). Неброская
                        // строка с ручной очисткой; номер — только счётчик.
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            visible: sw.orphanSecretCount > 0

                            Text {
                                Layout.fillWidth: true
                                text: qsTr("В KWallet остались ключи удалённых профилей: %1")
                                          .arg(sw.orphanSecretCount)
                                color: th.dim
                                font.pixelSize: 11
                                wrapMode: Text.WordWrap
                            }

                            FormButton {
                                label: qsTr("Удалить лишние")
                                onClicked: sw.pruneOrphanSecrets()
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: sw.orphanSecretCount > 0 && sw.orphanStatusText.length > 0
                            text: sw.orphanStatusText
                            color: sw.orphanStatusOk ? th.ok : th.danger
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }

                        // форма выбранного профиля: набор полей зависит от категории типа
                        Rectangle {
                            Layout.fillWidth: true
                            visible: sw.providerCurrent !== null
                            implicitHeight: providerFormColumn.implicitHeight + 32
                            radius: 12
                            color: th.panel
                            border.color: th.line

                            ColumnLayout {
                                id: providerFormColumn
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 16
                                spacing: 10

                                FormRow {
                                    label: qsTr("Имя")
                                    TextField {
                                        id: formName
                                        Layout.fillWidth: true
                                        placeholderText: qsTr("Имя профиля")
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p !== null && text.trim().length > 0)
                                                sw.updateProviderField(p.id, "name", text.trim())
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("Тип")
                                    ThemedCombo {
                                        id: formType
                                        theme: th
                                        Layout.preferredWidth: 240
                                        model: sw.providerTypeLabels
                                        onActivated: (index) => {
                                            const p = sw.providerCurrent
                                            if (p === null || index < 0
                                                    || index >= sw.providerTypeKeys.length)
                                                return
                                            const type = sw.providerTypeKeys[index]
                                            sw.updateProviderField(p.id, "type", type)
                                            // дефолты подставляем только в пустые поля
                                            if (formUrl.text.trim().length === 0) {
                                                const url = sw.providerDefaultUrl(type)
                                                if (url.length > 0) {
                                                    formUrl.text = url
                                                    sw.updateProviderField(p.id, "url", url)
                                                }
                                            }
                                            if (formPath.text.trim().length === 0) {
                                                const path = sw.providerDefaultPath(type)
                                                if (path.length > 0) {
                                                    formPath.text = path
                                                    sw.updateProviderField(p.id, "path", path)
                                                }
                                            }
                                            sw.scheduleProbeAll()
                                        }
                                    }
                                }

                                // ---- поля ИИ и переводчиков ----
                                FormRow {
                                    label: qsTr("URL")
                                    visible: sw.providerCategory === "ai"
                                             || sw.providerCategory === "translation"
                                             || sw.providerCategory === "other"
                                    TextField {
                                        id: formUrl
                                        Layout.fillWidth: true
                                        placeholderText: "http://127.0.0.1:11434"
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p !== null)
                                                sw.updateProviderField(p.id, "url", text.trim())
                                        }
                                    }
                                }

                                // ---- поля Qt Speech ----
                                FormRow {
                                    label: qsTr("Движок")
                                    visible: sw.providerCurrentType === "qt-tts"
                                    ThemedCombo {
                                        id: formTtsEngine
                                        theme: th
                                        Layout.fillWidth: true
                                        managedIndex: true
                                        placeholder: qsTr("движок по умолчанию")
                                        model: Tts.engines()
                                        displayValue: {
                                            sw.providerRevision
                                            const p = sw.providerCurrent
                                            return p !== null ? String(p.model) : ""
                                        }
                                        valueIndex: {
                                            sw.providerRevision
                                            const p = sw.providerCurrent
                                            return p !== null
                                                   ? sw.indexOfValue(Tts.engines(), p.model, false)
                                                   : -1
                                        }
                                        onActivated: (index) => {
                                            const p = sw.providerCurrent
                                            const list = Tts.engines()
                                            if (p === null || index < 0 || index >= list.length)
                                                return
                                            sw.updateProviderField(p.id, "model", String(list[index]))
                                        }
                                    }
                                    Text {
                                        visible: Tts.engines().length === 0
                                        Layout.fillWidth: true
                                        text: qsTr("Движки Qt Speech не найдены (установите speech-dispatcher или flite)")
                                        color: th.warn
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }

                                // ---- поля TTS/STT/OCR ----
                                FormRow {
                                    label: qsTr("Команда/путь")
                                    visible: (sw.providerCategory === "tts"
                                              && sw.providerCurrentType !== "qt-tts")
                                             || (sw.providerCategory === "stt"
                                                 && sw.providerCurrentType !== "transcribecpp")
                                             || sw.providerCategory === "ocr"
                                    TextField {
                                        id: formPath
                                        Layout.fillWidth: true
                                        placeholderText: {
                                            const def = sw.providerDefaultPath(sw.providerCurrentType)
                                            return def.length > 0 ? def : qsTr("имя команды или путь")
                                        }
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p !== null)
                                                sw.updateProviderField(p.id, "path", text.trim())
                                        }
                                    }
                                }

                                // ---- языки документа OCR (Tesseract) ----
                                FormRow {
                                    label: qsTr("Языки документа")
                                    visible: sw.providerCategory === "ocr"
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Flow {
                                            Layout.fillWidth: true
                                            spacing: 6
                                            visible: sw.ocrTessdataLanguages().length > 0

                                            Repeater {
                                                model: {
                                                    sw.providerRevision
                                                    return sw.ocrTessdataLanguages()
                                                }
                                                delegate: Rectangle {
                                                    id: ocrLangChip
                                                    required property string modelData

                                                    readonly property bool on: sw.ocrLanguageSelected(modelData)

                                                    height: 26
                                                    radius: 7
                                                    implicitWidth: ocrLangChipText.implicitWidth + 20
                                                    color: ocrLangChip.on ? th.accentSoft : th.panel2
                                                    border.color: ocrLangChip.on ? th.accent : th.line

                                                    Text {
                                                        id: ocrLangChipText
                                                        anchors.centerIn: parent
                                                        text: ocrLangChip.modelData
                                                        color: ocrLangChip.on ? th.accent : th.dim
                                                        font.pixelSize: 11
                                                    }

                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: sw.toggleOcrLanguage(ocrLangChip.modelData)
                                                    }
                                                }
                                            }
                                        }

                                        // всегда доступен ручной ввод кодов,
                                        // в том числе для языков вне tessdata
                                        TextField {
                                            id: formOcrLang
                                            Layout.fillWidth: true
                                            placeholderText: "rus+eng"
                                            onEditingFinished: {
                                                const p = sw.providerCurrent
                                                if (p === null)
                                                    return
                                                const value = text.trim().length > 0
                                                              ? text.trim() : "eng"
                                                text = value
                                                sw.updateProviderField(p.id, "lang", value)
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: qsTr("Коды через «+», например rus+eng")
                                            color: th.faint
                                            font.pixelSize: 11
                                            wrapMode: Text.WordWrap
                                        }
                                    }
                                }

                                // ---- модели Tesseract: управление и хранилище ----
                                FormRow {
                                    label: qsTr("Модели Tesseract")
                                    visible: sw.providerCategory === "ocr"
                                    FormButton {
                                        label: qsTr("Управление моделями…")
                                        onClicked: sw.openTessdataDialog()
                                    }
                                    FormButton {
                                        label: qsTr("Хранилище…")
                                        onClicked: sw.openTessdataStorageDialog()
                                    }
                                }

                                // прогресс очереди установки/удаления языков
                                FormRow {
                                    label: ""
                                    visible: sw.tessdataQueueBusy || sw.tessdataQueueStatus.length > 0
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 4

                                        ProgressBar {
                                            id: tessdataProgressBar
                                            Layout.fillWidth: true
                                            from: 0
                                            to: 1
                                            value: sw.tessdataQueueProgress
                                            background: Rectangle {
                                                implicitHeight: 6
                                                radius: 3
                                                color: th.panel2
                                                border.color: th.line
                                            }
                                            contentItem: Item {
                                                Rectangle {
                                                    width: tessdataProgressBar.visualPosition
                                                           * parent.width
                                                    height: parent.height
                                                    radius: 3
                                                    color: th.accent
                                                }
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: sw.tessdataQueueStatus
                                            color: (!sw.tessdataQueueBusy && sw.tessdataQueueErrors > 0)
                                                   ? th.warn : th.faint
                                            font.pixelSize: 11
                                            wrapMode: Text.WordWrap
                                        }
                                    }
                                }

                                // подготовка картинки перед tesseract
                                FormRow {
                                    label: qsTr("Улучшать изображение")
                                    visible: sw.providerCategory === "ocr"
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        Switch {
                                            id: formOcrPreprocess
                                            checked: {
                                                sw.providerRevision
                                                const p = sw.providerCurrent
                                                return p === null ? true : p.preprocess !== false
                                            }
                                            onToggled: {
                                                const p = sw.providerCurrent
                                                if (p !== null)
                                                    sw.updateProviderField(p.id, "preprocess", checked)
                                            }
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: qsTr("Канал с лучшим контрастом, инверсия тёмного фона и увеличение мелкого текста перед распознаванием")
                                            color: th.faint
                                            font.pixelSize: 11
                                            wrapMode: Text.WordWrap
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("Голос")
                                    visible: sw.providerCategory === "tts"
                                    ThemedCombo {
                                        id: formVoiceCombo
                                        theme: th
                                        visible: sw.providerCurrentType === "qt-tts"
                                        Layout.fillWidth: true
                                        managedIndex: true
                                        placeholder: qsTr("голос по умолчанию")
                                        model: sw.ttsVoiceNames()
                                        labels: sw.ttsVoiceLabels()
                                        displayValue: {
                                            sw.providerRevision
                                            const p = sw.providerCurrent
                                            return p !== null ? String(p.voice) : ""
                                        }
                                        valueIndex: {
                                            sw.providerRevision
                                            const p = sw.providerCurrent
                                            return p !== null
                                                   ? sw.indexOfValue(sw.ttsVoiceNames(), p.voice, true)
                                                   : -1
                                        }
                                        onActivated: (index) => {
                                            const p = sw.providerCurrent
                                            const names = sw.ttsVoiceNames()
                                            if (p === null || index < 0 || index >= names.length)
                                                return
                                            sw.updateProviderField(p.id, "voice", String(names[index]))
                                        }
                                    }
                                    TextField {
                                        id: formVoice
                                        visible: sw.providerCurrentType !== "qt-tts"
                                        Layout.fillWidth: true
                                        placeholderText: qsTr("голос синтезатора, например ru_RU-irina-medium")
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p !== null)
                                                sw.updateProviderField(p.id, "voice", text.trim())
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("Модель/путь к модели")
                                    visible: sw.providerCategory === "stt"
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3

                                        TextField {
                                            id: formModel
                                            Layout.fillWidth: true
                                            // У Handy в --model передаётся id модели каталога
                                            // приложения, у transcribecpp — путь к файлу .gguf.
                                            placeholderText: {
                                                if (sw.providerCurrentType === "transcribecpp")
                                                    return qsTr("путь к файлу модели .gguf")
                                                if (sw.providerCurrentType === "handy")
                                                    return qsTr("id модели Handy (пусто — выбранная в приложении)")
                                                return "ggml-base.bin"
                                            }
                                            onEditingFinished: {
                                                const p = sw.providerCurrent
                                                if (p !== null)
                                                    sw.updateProviderField(p.id, "model", text.trim())
                                            }
                                        }

                                        // Состояние файла модели (transcribecpp): найден/размер.
                                        Text {
                                            Layout.fillWidth: true
                                            visible: sw.providerCurrentType === "transcribecpp"
                                            text: {
                                                sw.providerRevision
                                                sw.providerCurrentId
                                                return sw.sttModelFileText()
                                            }
                                            color: {
                                                sw.providerRevision
                                                sw.providerCurrentId
                                                return sw.sttModelFileMissing() ? th.warn : th.faint
                                            }
                                            font.pixelSize: 11
                                            wrapMode: Text.WordWrap
                                        }

                                        // подсказка типа и кнопки
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8

                                            Text {
                                                Layout.fillWidth: true
                                                visible: sw.providerCurrentType === "handy"
                                                text: qsTr("Например: handy-computer/parakeet-ultra-gguf/parakeet-ultra-Q8_0.gguf")
                                                color: th.faint
                                                font.pixelSize: 11
                                                wrapMode: Text.WordWrap
                                            }

                                            FormButton {
                                                label: qsTr("Выбрать…")
                                                visible: sw.providerCurrentType === "transcribecpp"
                                                onClicked: sttModelDialog.open()
                                            }

                                            // Каталог моделей Handy: скачивание/удаление и
                                            // выбор модели (работает и для handy, и для
                                            // transcribecpp — применяется к профилю STT).
                                            FormButton {
                                                label: qsTr("Модели…")
                                                onClicked: sw.sttModelsOpen = true
                                            }

                                            FormButton {
                                                label: qsTr("Настройки…")
                                                onClicked: sw.openSttDialog(sw.providerCurrentId)
                                            }
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("Язык")
                                    visible: sw.providerCategory === "tts" || sw.providerCategory === "stt"
                                    ThemedCombo {
                                        id: formLangCombo
                                        theme: th
                                        visible: sw.providerCurrentType === "qt-tts"
                                        Layout.fillWidth: true
                                        managedIndex: true
                                        placeholder: qsTr("язык движка")
                                        model: sw.ttsLanguageNames()
                                        labels: sw.ttsLanguageNames()
                                        displayValue: {
                                            sw.providerRevision
                                            const p = sw.providerCurrent
                                            if (p === null)
                                                return ""
                                            const code = String(p.lang)
                                            if (code.length === 0)
                                                return ""
                                            const items = sw.ttsLanguageItems()
                                            for (let i = 0; i < items.length; ++i) {
                                                if (String(items[i].code).toLowerCase()
                                                        === code.toLowerCase())
                                                    return String(items[i].name)
                                            }
                                            return code
                                        }
                                        valueIndex: {
                                            sw.providerRevision
                                            const p = sw.providerCurrent
                                            if (p === null)
                                                return -1
                                            const codes = []
                                            const items = sw.ttsLanguageItems()
                                            for (let i = 0; i < items.length; ++i)
                                                codes.push(String(items[i].code))
                                            return sw.indexOfValue(codes, p.lang, true)
                                        }
                                        onActivated: (index) => {
                                            const p = sw.providerCurrent
                                            const items = sw.ttsLanguageItems()
                                            if (p === null || index < 0 || index >= items.length)
                                                return
                                            const code = String(items[index].code)
                                            sw.updateProviderField(p.id, "lang", code)
                                            // Голос, которого нет для нового языка, сбрасываем.
                                            const voice = String(p.voice)
                                            if (voice.length === 0)
                                                return
                                            const voices = Tts.voices(code, sw.ttsEngine())
                                            let keeps = false
                                            for (let i = 0; i < voices.length; ++i) {
                                                if (String(voices[i].name).toLowerCase()
                                                        === voice.toLowerCase()) {
                                                    keeps = true
                                                    break
                                                }
                                            }
                                            if (!keeps)
                                                sw.updateProviderField(p.id, "voice", "")
                                        }
                                    }
                                    TextField {
                                        id: formLang
                                        visible: sw.providerCurrentType !== "qt-tts"
                                        Layout.preferredWidth: 120
                                        placeholderText: "ru, en"
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p !== null)
                                                sw.updateProviderField(p.id, "lang", text.trim())
                                        }
                                    }
                                }

                                // ---- общие поля ----
                                FormRow {
                                    label: qsTr("Таймаут, сек")
                                    TextField {
                                        id: formTimeout
                                        Layout.preferredWidth: 90
                                        validator: IntValidator {
                                            bottom: sw.providerCategory === "ocr" ? 5 : 1
                                            top: 600
                                        }
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p === null)
                                                return
                                            let value = parseInt(text)
                                            if (isNaN(value))
                                                value = 60
                                            if (sw.providerCategory === "ocr")
                                                value = Math.min(600, Math.max(5, value))
                                            text = String(value)
                                            sw.updateProviderField(p.id, "timeout", value)
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("API-ключ")
                                    visible: sw.providerCategory === "ai"
                                             || sw.providerCategory === "translation"
                                    TextField {
                                        id: formApiKey
                                        Layout.fillWidth: true
                                        echoMode: TextInput.Password
                                        // Ключ в поле не подставляется: только плейсхолдер
                                        // с состоянием, сам секрет живёт в KWallet.
                                        placeholderText: {
                                            const p = sw.providerCurrent
                                            if (p !== null && p.hasApiKey && sw.keyringReady)
                                                return qsTr("ключ сохранён в KWallet — введите новый, чтобы заменить")
                                            return qsTr("API-ключ (хранится в KWallet)")
                                        }
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            const value = text
                                            text = ""
                                            if (p === null || value.trim().length === 0)
                                                return
                                            sw.setKeyStatus(String(p.id), true, qsTr("Сохранение в KWallet…"))
                                            Secrets.store(String(p.id), value)
                                        }
                                    }
                                }

                                // подпись под полем ключа: тот же id, что в KWallet,
                                // — чтобы запись можно было найти в KWalletManager
                                FormRow {
                                    label: ""
                                    visible: (sw.providerCategory === "ai"
                                              || sw.providerCategory === "translation")
                                             && sw.providerCurrent !== null
                                    Text {
                                        Layout.fillWidth: true
                                        text: qsTr("Запись в KWallet: provider/%1").arg(sw.providerCurrentId)
                                        color: th.faint
                                        font.pixelSize: 11
                                        elide: Text.ElideMiddle
                                    }
                                }

                                // удаление ключа — отдельной строкой, чтобы плейсхолдер
                                // поля не обрезался кнопкой
                                FormRow {
                                    label: ""
                                    visible: (sw.providerCategory === "ai"
                                              || sw.providerCategory === "translation")
                                             && sw.providerCurrent !== null
                                             && sw.providerCurrent.hasApiKey
                                    FormButton {
                                        label: qsTr("Удалить ключ")
                                        danger: true
                                        onClicked: {
                                            const p = sw.providerCurrent
                                            if (p === null)
                                                return
                                            sw.setKeyStatus(String(p.id), true, qsTr("Удаление из KWallet…"))
                                            Secrets.remove(String(p.id))
                                        }
                                    }
                                    Item { Layout.fillWidth: true }
                                }

                                // строка статуса ключа (сохранён / ошибка / удалён)
                                FormRow {
                                    label: ""
                                    visible: (sw.providerCategory === "ai"
                                              || sw.providerCategory === "translation")
                                             && sw.keyStatusId === sw.providerCurrentId
                                             && sw.keyStatusText.length > 0
                                    Text {
                                        Layout.fillWidth: true
                                        text: sw.keyStatusText
                                        color: sw.keyStatusOk ? th.ok : th.danger
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }

                                // keyring недоступен, а в БД остался открытый ключ
                                FormRow {
                                    label: ""
                                    visible: (sw.providerCategory === "ai"
                                              || sw.providerCategory === "translation")
                                             && sw.providerCurrent !== null
                                             && !sw.keyringReady
                                             && sw.providerCurrent.apiKey.length > 0
                                    Text {
                                        Layout.fillWidth: true
                                        text: qsTr("KWallet недоступен, ключ не сохранён в защищённом хранилище")
                                        color: th.warn
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }

                                // ---- статус проверки ----
                                FormRow {
                                    label: qsTr("Статус")
                                    Layout.topMargin: 2

                                    Text {
                                        Layout.fillWidth: true
                                        text: sw.providerStatusText(sw.providerCurrentId)
                                        color: sw.statusColor(sw.statusEntry(sw.providerCurrentId).state)
                                        font.pixelSize: 12
                                        wrapMode: Text.WordWrap
                                    }

                                    FormButton {
                                        label: qsTr("Проверить")
                                        onClicked: sw.probeProvider(sw.providerCurrentId)
                                    }

                                    FormButton {
                                        label: qsTr("Удалить")
                                        danger: true
                                        onClicked: sw.openDeleteDialog()
                                    }
                                }

                                // найденный исполняемый файл у TTS/STT/OCR
                                Text {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 162
                                    visible: (sw.providerCategory === "tts"
                                              || sw.providerCategory === "stt"
                                              || sw.providerCategory === "ocr")
                                             && sw.statusEntry(sw.providerCurrentId).items.length > 0
                                    // Qt Speech: показываем все движки, у TTS/STT — путь к бинарю.
                                    text: sw.providerCurrentType === "qt-tts"
                                          ? qsTr("Движки: %1").arg(sw.statusEntry(sw.providerCurrentId).items.join(", "))
                                          : qsTr("Найдено: %1").arg(sw.statusEntry(sw.providerCurrentId).items[0])
                                    color: th.faint
                                    font.pixelSize: 11
                                    elide: Text.ElideMiddle
                                }

                                // ---- модели ИИ (read-only, из ответа сервера) ----
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 162
                                    spacing: 6
                                    visible: sw.providerCategory === "ai"

                                    Text {
                                        Layout.fillWidth: true
                                        visible: {
                                            const entry = sw.statusEntry(sw.providerCurrentId)
                                            return entry.state === "online" || entry.items.length > 0
                                        }
                                        text: qsTr("Модели (%1)").arg(sw.statusEntry(sw.providerCurrentId).items.length)
                                        color: th.dim
                                        font.pixelSize: 12
                                        font.bold: true
                                    }

                                    ChipFlow {
                                        visible: sw.statusEntry(sw.providerCurrentId).items.length > 0
                                        items: sw.statusEntry(sw.providerCurrentId).items
                                        limit: 60
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        visible: sw.statusEntry(sw.providerCurrentId).state === "idle"
                                        text: qsTr("Нажмите «Проверить», чтобы получить список моделей.")
                                        color: th.faint
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        visible: {
                                            const entry = sw.statusEntry(sw.providerCurrentId)
                                            return entry.state === "online" && entry.items.length === 0
                                        }
                                        text: qsTr("Модели не найдены")
                                        color: th.faint
                                        font.pixelSize: 11
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        visible: sw.statusEntry(sw.providerCurrentId).state === "offline"
                                        text: sw.statusEntry(sw.providerCurrentId).error.length > 0
                                              ? qsTr("Ошибка: %1").arg(sw.statusEntry(sw.providerCurrentId).error)
                                              : qsTr("Сервер не отвечает")
                                        color: th.danger
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }

                                // ---- языки переводчика (read-only, компактно) ----
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 162
                                    spacing: 6
                                    visible: sw.providerCategory === "translation"

                                    Text {
                                        Layout.fillWidth: true
                                        visible: {
                                            const entry = sw.statusEntry(sw.providerCurrentId)
                                            return entry.state === "online" || entry.items.length > 0
                                        }
                                        text: qsTr("Языки (%1)").arg(sw.statusEntry(sw.providerCurrentId).items.length)
                                        color: th.dim
                                        font.pixelSize: 12
                                        font.bold: true
                                    }

                                    ChipFlow {
                                        visible: sw.statusEntry(sw.providerCurrentId).items.length > 0
                                        items: sw.statusEntry(sw.providerCurrentId).items
                                        limit: 40
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        visible: {
                                            const entry = sw.statusEntry(sw.providerCurrentId)
                                            return entry.state === "online" && entry.items.length > 40
                                        }
                                        text: qsTr("…и ещё %1").arg(sw.statusEntry(sw.providerCurrentId).items.length - 40)
                                        color: th.faint
                                        font.pixelSize: 11
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        visible: sw.statusEntry(sw.providerCurrentId).state === "offline"
                                        text: sw.statusEntry(sw.providerCurrentId).error.length > 0
                                              ? qsTr("Ошибка: %1").arg(sw.statusEntry(sw.providerCurrentId).error)
                                              : qsTr("Сервер не отвечает")
                                        color: th.danger
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }
                            }
                        }
                    }

                    // ---- ТЕКСТ ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        visible: sw.section === 2

                        // бар профилей текста + «Добавить…» (тот же ProfileBar,
                        // что в «Провайдерах»; у текста есть галочка активного)
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 2
                            spacing: 8

                            ProfileBar {
                                id: textBar
                                theme: th
                                Layout.fillWidth: true
                                items: sw.textProfiles
                                currentId: sw.textCurrentId
                                idRole: "id"
                                labelRole: "name"
                                activeMarkId: sw.textActiveId
                                statusColorFor: (id) => sw.textChipDotColor(id)
                                tooltipFor: (id) => sw.textChipTooltip(id)
                                statusRevision: sw.providerStatusRevision
                                onActivated: (id) => {
                                    sw.flushTextPrompt()
                                    sw.textSelectedId = id
                                    sw.syncTextForm()
                                }
                            }

                            // главное действие раздела — в стиле «Обработать»
                            Rectangle {
                                id: addTextBtn
                                implicitWidth: addTextLabel.implicitWidth + 34
                                Layout.preferredHeight: 38
                                Layout.alignment: Qt.AlignVCenter
                                radius: 10
                                color: addTextHover.hovered ? Qt.lighter(th.accent, 1.12) : th.accent

                                Text {
                                    id: addTextLabel
                                    anchors.centerIn: parent
                                    text: qsTr("Добавить…")
                                    color: "#ffffff"
                                    font.pixelSize: 13
                                    font.bold: true
                                }

                                HoverHandler { id: addTextHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: sw.openAddTextDialog()
                                }

                                ToolTip.visible: addTextHover.hovered
                                ToolTip.delay: 500
                                ToolTip.text: qsTr("Новый профиль текста")
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: sw.textProfilesError.length > 0
                            text: sw.textProfilesError
                            color: th.danger
                            font.pixelSize: 12
                            wrapMode: Text.WordWrap
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: sw.textProfiles.length === 0
                            text: qsTr("Профилей текста пока нет — нажмите «Добавить…».")
                            color: th.faint
                            font.pixelSize: 12
                        }

                        // форма выбранного профиля (выбор ≠ активность профиля)
                        Rectangle {
                            Layout.fillWidth: true
                            visible: sw.textCurrent !== null
                            implicitHeight: textFormColumn.implicitHeight + 32
                            radius: 12
                            color: th.panel
                            border.color: th.line

                            ColumnLayout {
                                id: textFormColumn
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 16
                                spacing: 10

                                FormRow {
                                    label: qsTr("Имя")
                                    TextField {
                                        id: textFormName
                                        Layout.fillWidth: true
                                        placeholderText: qsTr("Имя профиля")
                                        onEditingFinished: {
                                            const p = sw.textCurrent
                                            if (p !== null && text.trim().length > 0)
                                                sw.updateTextField(p.id, "name", text.trim())
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("Провайдер")
                                    ThemedCombo {
                                        id: textFormProvider
                                        theme: th
                                        Layout.fillWidth: true
                                        Layout.maximumWidth: 260
                                        model: sw.textProviderLabels()
                                        displayValue: {
                                            const p = sw.textCurrent
                                            return p === null || String(p.providerId).length === 0
                                                ? "" : sw.providerDisplayName(p.providerId)
                                        }
                                        managedIndex: true
                                        valueIndex: sw.textProviderIndex()
                                        placeholder: qsTr("— выберите провайдера —")
                                        onActivated: (index) => {
                                            const p = sw.textCurrent
                                            const opts = sw.textProviderOptions()
                                            if (p === null || index < 0 || index >= opts.length)
                                                return
                                            sw.setTextProvider(p.id, opts[index].id)
                                            sw.scheduleProbeAll()
                                        }
                                    }
                                }

                                // статус провайдера профиля; если провайдера нет,
                                // подсказка ведёт во вкладку «Провайдеры»
                                FormRow {
                                    label: ""
                                    Text {
                                        Layout.fillWidth: true
                                        text: sw.textProviderStatusText()
                                        color: sw.textProviderStatusColor()
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }

                                // модели: только у ИИ, у переводчиков их нет
                                FormRow {
                                    label: qsTr("Модель")
                                    visible: !sw.textIsTranslator()
                                    ThemedCombo {
                                        id: textFormModel
                                        theme: th
                                        Layout.fillWidth: true
                                        Layout.maximumWidth: 260
                                        // Показываем модель профиля напрямую: индексы
                                        // после setModel() могут «залипать».
                                        displayValue: sw.textCurrent !== null
                                                      ? String(sw.textCurrent.model) : ""
                                        model: sw.textModelOptions()
                                        managedIndex: true
                                        valueIndex: sw.textModelIndex()
                                        placeholder: sw.textModelOptions().length > 0
                                                     ? qsTr("— выберите модель —")
                                                     : qsTr("— нет данных —")
                                        onActivated: (index) => {
                                            const p = sw.textCurrent
                                            const opts = sw.textModelOptions()
                                            if (p === null || index < 0 || index >= opts.length)
                                                return
                                            sw.updateTextField(p.id, "model", opts[index])
                                            sw.detectTemplate(p.providerId, opts[index])
                                        }
                                    }
                                }

                                // P-03: бейдж возможностей модели (семейство, system).
                                Text {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 162
                                    visible: !sw.textIsTranslator()
                                             && sw.textCurrent !== null
                                             && sw.modelCapabilityText(sw.textCurrent).length > 0
                                    text: sw.modelCapabilityText(sw.textCurrent)
                                    color: sw.modelCapabilityColor(sw.textCurrent)
                                    font.pixelSize: 11
                                    wrapMode: Text.WordWrap
                                }

                                Text {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 162
                                    visible: !sw.textIsTranslator()
                                             && sw.textCurrent !== null
                                             && String(sw.textCurrent.model).length === 0
                                             && sw.textModelOptions().length > 0
                                    text: qsTr("Модель не выбрана — выберите её в списке")
                                    color: th.warn
                                    font.pixelSize: 11
                                    wrapMode: Text.WordWrap
                                }

                                Text {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 162
                                    visible: !sw.textIsTranslator()
                                             && sw.textCurrent !== null
                                             && sw.textModelOptions().length === 0
                                    text: qsTr("Проверьте провайдера, чтобы получить список моделей")
                                    color: th.faint
                                    font.pixelSize: 11
                                    wrapMode: Text.WordWrap
                                }

                                // короткие числа — в одну строку: таймаут в общей
                                // колонке полей, пара «размер части» прижата вправо,
                                // чтобы поле заканчивалось по общей линии
                                FormRow {
                                    label: qsTr("Таймаут, сек")
                                    RowLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: 16

                                        TextField {
                                            id: textFormTimeout
                                            Layout.preferredWidth: 90
                                            Layout.maximumWidth: 90
                                            placeholderText: "120"
                                            validator: IntValidator { bottom: 1; top: 3600 }
                                            onEditingFinished: {
                                                const p = sw.textCurrent
                                                if (p === null)
                                                    return
                                                const value = sw.textIntOf(text, 120, 1, 3600)
                                                text = String(value)
                                                sw.updateTextField(p.id, "timeout", value)
                                            }
                                        }

                                        Item { Layout.fillWidth: true }

                                        RowLayout {
                                            spacing: 8

                                            Text {
                                                text: qsTr("Размер части")
                                                color: th.dim
                                                font.pixelSize: 12
                                            }
                                            TextField {
                                                id: textFormChunk
                                                Layout.preferredWidth: 100
                                                Layout.maximumWidth: 100
                                                placeholderText: "6000"
                                                validator: IntValidator { bottom: 0; top: 1000000 }
                                                onEditingFinished: {
                                                    const p = sw.textCurrent
                                                    if (p === null)
                                                        return
                                                    const value = sw.textIntOf(text, 6000, 0, 1000000)
                                                    text = String(value)
                                                    sw.updateTextField(p.id, "chunkChars", value)
                                                }
                                            }

                                            // длинное пояснение — в тултип, чтобы не ломать строку
                                            HoverHandler { id: textChunkHover }
                                            HintTip {
                                                hoverSource: textChunkHover
                                                text: qsTr("Размер части — в символах. 0 — не разбивать. Длинный текст переводится частями: режется по абзацам/предложениям, разделители сохраняются; контекст между частями не сохраняется (~4 символа ≈ 1 токен)")
                                            }
                                        }
                                    }
                                }

                                // температура: раньше была зашита 0 (B-07)
                                FormRow {
                                    label: qsTr("Температура")
                                    TextField {
                                        id: textFormTemperature
                                        Layout.preferredWidth: 90
                                        Layout.maximumWidth: 90
                                        placeholderText: "0"
                                        validator: DoubleValidator {
                                            bottom: 0
                                            top: 2
                                            decimals: 2
                                            notation: DoubleValidator.StandardNotation
                                        }
                                        onEditingFinished: {
                                            const p = sw.textCurrent
                                            if (p === null)
                                                return
                                            const value = sw.textRealOf(text, 0, 0, 2)
                                            text = String(value)
                                            sw.updateTextField(p.id, "temperature", value)
                                        }
                                    }
                                    HoverHandler { id: textTemperatureHover }
                                    HintTip {
                                        hoverSource: textTemperatureHover
                                        text: qsTr("0 — стабильный перевод; 0.7–1.0 — для Gemma и моделей, которые при 0 зацикливаются или повторяют текст")
                                    }
                                }

                                // P-16: рекомендация по семейству модели (из детекта
                                // шаблона) + кнопка «Применить».
                                FormRow {
                                    label: ""
                                    visible: !sw.textIsTranslator()
                                             && sw.textCurrent !== null
                                             && sw.recommendedTemperature(sw.textCurrent) > 0
                                    Text {
                                        Layout.fillWidth: true
                                        text: qsTr("Рекомендуется для %1: %2")
                                              .arg(sw.familyOf(sw.textCurrent))
                                              .arg(sw.recommendedTemperature(sw.textCurrent))
                                        color: th.faint
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                    FormButton {
                                        label: qsTr("Применить")
                                        visible: sw.textCurrent !== null
                                                 && Math.abs(Number(sw.textCurrent.temperature)
                                                             - sw.recommendedTemperature(sw.textCurrent)) > 0.001
                                        onClicked: {
                                            const p = sw.textCurrent
                                            if (p === null)
                                                return
                                            const value = sw.recommendedTemperature(p)
                                            sw.updateTextField(p.id, "temperature", value)
                                            textFormTemperature.text = String(value)
                                        }
                                    }
                                }

                                // reasoning-модели: галочка «Включить reasoning»;
                                // пояснение — в тултип, строка остаётся в один ряд
                                FormRow {
                                    label: qsTr("Включить reasoning")
                                    visible: !sw.textIsTranslator()
                                    ThemedCheckBox {
                                        id: textFormReasoning
                                        enabled: sw.textReasoningSupported()
                                        onToggled: {
                                            const p = sw.textCurrent
                                            if (p !== null)
                                                sw.updateTextField(p.id, "disableReasoning",
                                                                   !checked)
                                        }
                                    }
                                    HoverHandler { id: textReasoningHover }
                                    HintTip {
                                        hoverSource: textReasoningHover
                                        text: sw.textReasoningSupported()
                                              ? qsTr("Для reasoning-моделей: модель сначала обдумывает ответ — точнее на сложных языках, но медленнее и дороже")
                                              : qsTr("Этот провайдер не принимает параметр отключения reasoning (LM Studio, «свой URL») — переключатель недоступен")
                                    }
                                }

                                // P-01: как подавать промпт — system-часть отдельно
                                // (если модель умеет), одним сообщением или всегда system.
                                FormRow {
                                    label: qsTr("Подача промпта")
                                    visible: !sw.textIsTranslator()
                                    ThemedCombo {
                                        id: textFormPromptMode
                                        theme: th
                                        Layout.preferredWidth: 260
                                        model: sw.promptModes
                                        labels: sw.promptModeLabels
                                        onActivated: (index) => {
                                            const p = sw.textCurrent
                                            if (p === null || index < 0 || index >= sw.promptModes.length)
                                                return
                                            sw.updateTextField(p.id, "promptMode", sw.promptModes[index])
                                        }
                                    }
                                    HoverHandler { id: textPromptModeHover }
                                    HintTip {
                                        hoverSource: textPromptModeHover
                                        text: qsTr("Авто: system-часть уходит отдельно, если chat template модели её поддерживает (определяется по /api/show, /props). Gemma — только User. Текст после {text} остаётся в user-сообщении")
                                    }
                                }

                                // промпт: шаблон с подстановками; пустой в БД показывается
                                // дефолтным, «Сбросить промпт» записывает его в профиль
                                FormRow {
                                    label: qsTr("Промпт")
                                    visible: !sw.textIsTranslator()
                                    labelAlign: Qt.AlignTop
                                    labelTopMargin: 9
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: 6
                                        // Высота растёт по тексту: весь промпт виден, а листается
                                        // страница настроек (внутренняя прокрутка не нужна).
                                        TextArea {
                                            id: textFormPrompt
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            Layout.preferredHeight: Math.max(120, implicitHeight)
                                            wrapMode: TextArea.Wrap
                                            leftPadding: 10
                                            topPadding: 8
                                            rightPadding: 10
                                            bottomPadding: 8
                                            placeholderText: qsTr("Пусто — используется промпт по умолчанию")
                                            // как у полей профиля: фон панели и граница
                                            // (базовый стиль TextArea рисует поле без рамки)
                                            background: Rectangle {
                                                radius: 8
                                                color: th.panel2
                                                border.color: textFormPrompt.activeFocus ? th.accent : th.line
                                            }
                                            onTextChanged: {
                                                if (!sw.textFormSyncing)
                                                    promptSaveTimer.restart()
                                            }
                                            // сохранение по паузе и при уходе фокуса
                                            onActiveFocusChanged: if (!activeFocus) sw.flushTextPrompt()
                                        }
                                        RowLayout {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            spacing: 8
                                            Text {
                                                Layout.fillWidth: true
                                                Layout.preferredWidth: 0
                                                Layout.minimumWidth: 0
                                                text: qsTr("Подстановки: {target_lang} — название языка, {target_code} — его код. Исходный текст добавляется в конец автоматически")
                                                color: th.faint
                                                font.pixelSize: 11
                                                wrapMode: Text.WordWrap
                                            }
                                            FormButton {
                                                label: qsTr("Сбросить промпт")
                                                onClicked: sw.resetTextPrompt()
                                            }
                                        }
                                    }
                                }

                                // активный профиль текста (тот, что возьмёт главное окно)
                                FormRow {
                                    label: qsTr("Для работы")
                                    Text {
                                        Layout.fillWidth: true
                                        visible: sw.textActiveId === sw.textCurrentId
                                        text: qsTr("Активный для текста")
                                        color: th.accent
                                        font.pixelSize: 12
                                        font.bold: true
                                    }
                                    FormButton {
                                        visible: sw.textActiveId !== sw.textCurrentId
                                        label: qsTr("Использовать для текста")
                                        onClicked: sw.setTextActive(sw.textCurrentId)
                                    }
                                    Item { Layout.fillWidth: true }
                                    FormButton {
                                        label: qsTr("Удалить")
                                        danger: true
                                        onClicked: sw.openDeleteTextDialog()
                                    }
                                }
                            }
                        }
                    }

                    // ---- ИЗОБРАЖЕНИЯ (vision) ----
                    // Профиль как у текста: имя, ИИ-провайдер, модель, таймаут,
                    // reasoning и промпт (он определяет задачу). Язык результата
                    // выбирается в главном окне; tesseract — провайдер категории OCR.
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        visible: sw.section === 3

                        Text {
                            Layout.fillWidth: true
                            text: qsTr("Распознавание текста на картинках: движок, модель и промпт. Язык результата выбирается в главном окне.")
                            color: th.faint
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }

                        // бар профилей изображений + «Добавить…» (тот же ProfileBar,
                        // что в «Провайдерах»; галочка — активный для изображений)
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 2
                            spacing: 8

                            ProfileBar {
                                id: imageBar
                                theme: th
                                Layout.fillWidth: true
                                items: sw.imageProfiles
                                currentId: sw.imageCurrentId
                                idRole: "id"
                                labelRole: "name"
                                activeMarkId: sw.imageActiveId
                                statusColorFor: (id) => sw.imageChipDotColor(id)
                                tooltipFor: (id) => sw.imageChipTooltip(id)
                                statusRevision: sw.providerStatusRevision
                                onActivated: (id) => {
                                    sw.flushImageForm()
                                    sw.imageSelectedId = id
                                    sw.syncImageForm()
                                }
                            }

                            // главное действие раздела — в стиле «Обработать»
                            Rectangle {
                                id: addImageBtn
                                implicitWidth: addImageLabel.implicitWidth + 34
                                Layout.preferredHeight: 38
                                Layout.alignment: Qt.AlignVCenter
                                radius: 10
                                color: addImageHover.hovered ? Qt.lighter(th.accent, 1.12) : th.accent

                                Text {
                                    id: addImageLabel
                                    anchors.centerIn: parent
                                    text: qsTr("Добавить…")
                                    color: "#ffffff"
                                    font.pixelSize: 13
                                    font.bold: true
                                }

                                HoverHandler { id: addImageHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: sw.openAddImageDialog()
                                }

                                ToolTip.visible: addImageHover.hovered
                                ToolTip.delay: 500
                                ToolTip.text: qsTr("Новый профиль изображений")
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: sw.imageProfilesError.length > 0
                            text: sw.imageProfilesError
                            color: th.danger
                            font.pixelSize: 12
                            wrapMode: Text.WordWrap
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: sw.imageProfiles.length === 0
                            text: qsTr("Профилей изображений пока нет — нажмите «Добавить…».")
                            color: th.faint
                            font.pixelSize: 12
                            wrapMode: Text.WordWrap
                        }

                        // форма выбранного профиля (выбор ≠ активность профиля)
                        Rectangle {
                            Layout.fillWidth: true
                            visible: sw.imageCurrent !== null
                            implicitHeight: imageFormColumn.implicitHeight + 32
                            radius: 12
                            color: th.panel
                            border.color: th.line

                            ColumnLayout {
                                id: imageFormColumn
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 16
                                spacing: 10

                                FormRow {
                                    label: qsTr("Имя")
                                    TextField {
                                        id: imageFormName
                                        Layout.fillWidth: true
                                        placeholderText: qsTr("Имя профиля")
                                        onEditingFinished: {
                                            const p = sw.imageCurrent
                                            if (p !== null && text.trim().length > 0)
                                                sw.updateImageField(p.id, "name", text.trim())
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("Провайдер")
                                    ThemedCombo {
                                        id: imageFormProvider
                                        theme: th
                                        Layout.preferredWidth: 300
                                        model: sw.imageProviderLabels()
                                        displayValue: {
                                            const p = sw.imageCurrent
                                            return p === null || String(p.providerId).length === 0
                                                ? "" : sw.providerDisplayName(p.providerId)
                                        }
                                        managedIndex: true
                                        valueIndex: sw.imageProviderIndex()
                                        placeholder: qsTr("— выберите провайдера —")
                                        onActivated: (index) => {
                                            const p = sw.imageCurrent
                                            const opts = sw.imageProviderOptions()
                                            if (p === null || index < 0 || index >= opts.length)
                                                return
                                            sw.setImageProvider(p.id, opts[index].id)
                                            sw.scheduleProbeAll()
                                        }
                                    }
                                }

                                FormRow {
                                    label: ""
                                    Text {
                                        Layout.fillWidth: true
                                        text: sw.imageProviderStatusText()
                                        color: sw.imageProviderStatusColor()
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }

                                // модель vision: список из проверки провайдера;
                                // у MT-провайдера модели нет — строка скрыта
                                FormRow {
                                    label: qsTr("Модель")
                                    visible: !sw.imageIsTranslator()
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 4
                                        ThemedCombo {
                                            id: imageFormModel
                                            theme: th
                                            Layout.preferredWidth: 300
                                            displayValue: sw.imageCurrent !== null
                                                          ? String(sw.imageCurrent.model).trim() : ""
                                            model: sw.imageModelOptions()
                                            managedIndex: true
                                            valueIndex: sw.imageModelIndex()
                                            placeholder: sw.imageModelOptions().length > 0
                                                         ? qsTr("— выберите модель —")
                                                         : qsTr("— нет данных —")
                                            onActivated: (index) => {
                                                const p = sw.imageCurrent
                                                const opts = sw.imageModelOptions()
                                                if (p === null || index < 0 || index >= opts.length)
                                                    return
                                                sw.updateImageField(p.id, "model", opts[index])
                                                sw.detectTemplate(p.providerId, opts[index])
                                            }
                                        }
                                        // P-03: возможности модели (для картинок
                                        // system не используется, но семейство видно).
                                        Text {
                                            Layout.fillWidth: true
                                            visible: sw.imageCurrent !== null
                                                     && sw.modelCapabilityText(sw.imageCurrent).length > 0
                                            text: sw.modelCapabilityText(sw.imageCurrent)
                                            color: sw.modelCapabilityColor(sw.imageCurrent)
                                            font.pixelSize: 11
                                            wrapMode: Text.WordWrap
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            visible: sw.imageCurrent !== null
                                                     && String(sw.imageCurrent.model).trim().length === 0
                                            text: qsTr("Модель не выбрана — выберите её в списке (нужна поддержка изображений)")
                                            color: th.warn
                                            font.pixelSize: 11
                                            wrapMode: Text.WordWrap
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            visible: sw.imageModelOptions().length === 0
                                            text: qsTr("Выберите модель с поддержкой изображений (vision) — проверьте провайдера")
                                            color: th.faint
                                            font.pixelSize: 11
                                            wrapMode: Text.WordWrap
                                        }
                                    }
                                }

                                // таймаут запроса: 1..3600 секунд (как у текста)
                                FormRow {
                                    label: qsTr("Таймаут, сек")
                                    TextField {
                                        id: imageFormTimeout
                                        Layout.preferredWidth: 90
                                        placeholderText: "120"
                                        validator: IntValidator { bottom: 1; top: 3600 }
                                        onEditingFinished: {
                                            const p = sw.imageCurrent
                                            if (p === null)
                                                return
                                            const value = sw.imageTimeout(text)
                                            text = String(value)
                                            sw.updateImageField(p.id, "timeout", value)
                                        }
                                    }
                                }

                                // температура: у vision раньше была зашита 0 (B-02, B-07)
                                FormRow {
                                    label: qsTr("Температура")
                                    TextField {
                                        id: imageFormTemperature
                                        Layout.preferredWidth: 90
                                        placeholderText: "1"
                                        validator: DoubleValidator {
                                            bottom: 0
                                            top: 2
                                            decimals: 2
                                            notation: DoubleValidator.StandardNotation
                                        }
                                        onEditingFinished: {
                                            const p = sw.imageCurrent
                                            if (p === null)
                                                return
                                            const value = sw.textRealOf(text, 1, 0, 2)
                                            text = String(value)
                                            sw.updateImageField(p.id, "temperature", value)
                                        }
                                    }
                                    HoverHandler { id: imageTemperatureHover }
                                    HintTip {
                                        hoverSource: imageTemperatureHover
                                        text: qsTr("1.0 — перевод вместо транскрипции на Gemma и подобных; 0 — если модель стабильна (детерминированный результат)")
                                    }
                                }

                                // P-16: рекомендация по семейству модели.
                                FormRow {
                                    label: ""
                                    visible: sw.imageCurrent !== null
                                             && sw.recommendedTemperature(sw.imageCurrent) > 0
                                    Text {
                                        Layout.fillWidth: true
                                        text: qsTr("Рекомендуется для %1: %2")
                                              .arg(sw.familyOf(sw.imageCurrent))
                                              .arg(sw.recommendedTemperature(sw.imageCurrent))
                                        color: th.faint
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                    FormButton {
                                        label: qsTr("Применить")
                                        visible: sw.imageCurrent !== null
                                                 && Math.abs(Number(sw.imageCurrent.temperature)
                                                             - sw.recommendedTemperature(sw.imageCurrent)) > 0.001
                                        onClicked: {
                                            const p = sw.imageCurrent
                                            if (p === null)
                                                return
                                            const value = sw.recommendedTemperature(p)
                                            sw.updateImageField(p.id, "temperature", value)
                                            imageFormTemperature.text = String(value)
                                        }
                                    }
                                }

                                // порог уменьшения картинки (B-06): выше — не трогаем
                                FormRow {
                                    label: qsTr("Уменьшать с, px")
                                    TextField {
                                        id: imageFormMaxSide
                                        Layout.preferredWidth: 90
                                        placeholderText: "1568"
                                        validator: IntValidator { bottom: 0; top: 8192 }
                                        onEditingFinished: {
                                            const p = sw.imageCurrent
                                            if (p === null)
                                                return
                                            const value = sw.imageSide(text)
                                            text = String(value)
                                            sw.updateImageField(p.id, "maxSide", value)
                                        }
                                    }
                                    HoverHandler { id: imageMaxSideHover }
                                    HintTip {
                                        hoverSource: imageMaxSideHover
                                        text: qsTr("Длинная сторона больше этого значения — картинка уменьшается перед отправкой (PNG, без потери пропорций). 0 — отправлять как есть. Для хороших сканов с мелким текстом — 2500–4000, чтобы модель не резала детали сама")
                                    }
                                }

                                // reasoning-модели: галочка «Включить reasoning»;
                                // пояснение — в тултип, строка остаётся в один ряд
                                FormRow {
                                    label: qsTr("Включить reasoning")
                                    visible: !sw.imageIsTranslator()
                                    ThemedCheckBox {
                                        id: imageFormReasoning
                                        enabled: sw.imageReasoningSupported()
                                        onToggled: {
                                            const p = sw.imageCurrent
                                            if (p === null || sw.imageFormSyncing)
                                                return
                                            sw.updateImageField(p.id, "disableReasoning",
                                                                !checked)
                                        }
                                    }
                                    HoverHandler { id: imageReasoningHover }
                                    HintTip {
                                        hoverSource: imageReasoningHover
                                        text: sw.imageReasoningSupported()
                                              ? qsTr("Для reasoning-моделей: модель сначала обдумывает ответ — точнее на сложных языках, но медленнее и дороже")
                                              : qsTr("Этот провайдер не принимает параметр отключения reasoning (LM Studio, «свой URL») — переключатель недоступен")
                                    }
                                }

                                // промпт определяет задачу; пусто — image.defaultPrompt
                                // (у MT-провайдера промптов нет — строка скрыта)
                                FormRow {
                                    label: qsTr("Промпт")
                                    visible: !sw.imageIsTranslator()
                                    labelAlign: Qt.AlignTop
                                    labelTopMargin: 9
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: 6

                                        TextArea {
                                            id: imageFormPrompt
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            Layout.preferredHeight: Math.max(130, implicitHeight)
                                            wrapMode: TextArea.Wrap
                                            leftPadding: 10
                                            topPadding: 8
                                            rightPadding: 10
                                            bottomPadding: 8
                                            placeholderText: sw.imageDefaultPrompt()
                                            background: Rectangle {
                                                radius: 8
                                                color: th.panel2
                                                border.color: imageFormPrompt.activeFocus ? th.accent : th.line
                                            }
                                            onTextChanged: {
                                                if (!sw.imageFormSyncing)
                                                    imagePromptSaveTimer.restart()
                                            }
                                            onActiveFocusChanged: if (!activeFocus) sw.flushImageForm()
                                        }

                                        RowLayout {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            spacing: 8
                                            Text {
                                                Layout.fillWidth: true
                                                Layout.preferredWidth: 0
                                                Layout.minimumWidth: 0
                                                text: qsTr("Подстановки: {target_lang}, {target_code}. Промпт определяет задачу: OCR, перевод, переписывание…")
                                                color: th.faint
                                                font.pixelSize: 11
                                                wrapMode: Text.WordWrap
                                            }
                                            FormButton {
                                                label: qsTr("Сбросить промпт")
                                                onClicked: sw.resetImagePrompt()
                                            }
                                        }
                                    }
                                }

                                // что делать, если ИИ-зрение не справилось;
                                // у MT-провайдера vision нет — только режимы Tesseract
                                FormRow {
                                    label: qsTr("Распознавание")
                                    ThemedCombo {
                                        id: imageFormFallbackMode
                                        theme: th
                                        Layout.preferredWidth: 320
                                        model: sw.imageIsTranslator()
                                               ? sw.imageMtFallbackLabels
                                               : sw.imageFallbackLabels
                                        currentIndex: {
                                            sw.imageRevision
                                            const p = sw.imageCurrent
                                            const mt = sw.imageIsTranslator(p)
                                            const modes = mt ? sw.imageMtFallbackModes
                                                             : sw.imageFallbackModes
                                            let mode = sw.imageFallbackModeOf(p)
                                            // у MT «translate» из старых профилей = OCR + перевод
                                            if (mt && modes.indexOf(mode) < 0)
                                                mode = "forceTranslate"
                                            const index = modes.indexOf(mode)
                                            return index >= 0 ? index : (mt ? 1 : 2)
                                        }
                                        onActivated: (index) => {
                                            const p = sw.imageCurrent
                                            if (p === null || sw.imageFormSyncing)
                                                return
                                            const mt = sw.imageIsTranslator(p)
                                            const modes = mt ? sw.imageMtFallbackModes
                                                             : sw.imageFallbackModes
                                            if (index < 0 || index >= modes.length)
                                                return
                                            sw.updateImageField(p.id, "fallbackMode",
                                                                modes[index])
                                        }
                                    }
                                    HoverHandler { id: imageFallbackHover }
                                    HintTip {
                                        hoverSource: imageFallbackHover
                                        text: qsTr("Настройки Tesseract — в разделе «Провайдеры» (тип OCR · Tesseract)")
                                    }
                                }

                                // промпт пост-обработки: модель получает текст, а не картинку
                                // (MT-перевод идёт через Translator — промпт не нужен)
                                FormRow {
                                    label: qsTr("Промпт для OCR-текста")
                                    labelAlign: Qt.AlignTop
                                    labelTopMargin: 9
                                    visible: !sw.imageIsTranslator()
                                             && (sw.imageFallbackModeOf(sw.imageCurrent) === "translate"
                                                 || sw.imageFallbackModeOf(sw.imageCurrent) === "forceTranslate")
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: 6

                                        TextArea {
                                            id: imageFormFallbackPrompt
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            Layout.preferredHeight: Math.max(110, implicitHeight)
                                            wrapMode: TextArea.Wrap
                                            leftPadding: 10
                                            topPadding: 8
                                            rightPadding: 10
                                            bottomPadding: 8
                                            placeholderText: sw.imageDefaultFallbackPrompt()
                                            background: Rectangle {
                                                radius: 8
                                                color: th.panel2
                                                border.color: imageFormFallbackPrompt.activeFocus ? th.accent : th.line
                                            }
                                            onTextChanged: {
                                                if (!sw.imageFormSyncing)
                                                    imagePromptSaveTimer.restart()
                                            }
                                            onActiveFocusChanged: if (!activeFocus) sw.flushImageForm()
                                        }

                                        RowLayout {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            spacing: 8
                                            Text {
                                                Layout.fillWidth: true
                                                Layout.preferredWidth: 0
                                                Layout.minimumWidth: 0
                                                text: qsTr("Подстановки: {target_lang}, {target_code}, {text}. {text} — распознанный текст; если его нет, текст добавляется в конец")
                                                color: th.faint
                                                font.pixelSize: 11
                                                wrapMode: Text.WordWrap
                                            }
                                            FormButton {
                                                label: qsTr("Сбросить промпт")
                                                onClicked: sw.resetFallbackPrompt()
                                            }
                                        }
                                    }
                                }

                                // активный профиль изображений (тот, что возьмёт главное окно)
                                FormRow {
                                    label: qsTr("Для работы")
                                    Text {
                                        Layout.fillWidth: true
                                        visible: sw.imageActiveId === sw.imageCurrentId
                                        text: qsTr("Активный для изображений")
                                        color: th.accent
                                        font.pixelSize: 12
                                        font.bold: true
                                    }
                                    FormButton {
                                        visible: sw.imageActiveId !== sw.imageCurrentId
                                        label: qsTr("Использовать для изображений")
                                        onClicked: sw.setImageActive(sw.imageCurrentId)
                                    }
                                    Item { Layout.fillWidth: true }
                                    FormButton {
                                        label: qsTr("Удалить")
                                        danger: true
                                        onClicked: sw.openDeleteImageDialog()
                                    }
                                }
                            }
                        }
                    }

                    // ---- АУДИО (профили STT/TTS, устройства, кнопка записи) ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        visible: sw.section === 4

                        // ---- А) распознавание речи: профиль STT ----
                        AudioBlock {
                            title: qsTr("РАСПОЗНАВАНИЕ РЕЧИ")

                            // Режим движка: два сегмента (пишут audio.sttEngine).
                            // Встроенный — по умолчанию и работает без внешних
                            // программ; внешний — любой установленный CLI.
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10

                                Text {
                                    text: qsTr("Движок распознавания")
                                    color: th.dim
                                    font.pixelSize: 12
                                }

                                Rectangle {
                                    implicitHeight: 32
                                    implicitWidth: engineSegmentsRow.implicitWidth + 4
                                    radius: 10
                                    color: th.panel2
                                    border.color: th.line

                                    RowLayout {
                                        id: engineSegmentsRow
                                        anchors.centerIn: parent
                                        spacing: 2

                                        Repeater {
                                            model: [
                                                { engine: "builtin",
                                                  label: qsTr("Встроенный движок") },
                                                { engine: "external",
                                                  label: qsTr("Внешний CLI") }
                                            ]

                                            delegate: Rectangle {
                                                id: engineSegment
                                                required property var modelData
                                                readonly property bool current:
                                                    sw.sttEngine() === modelData.engine

                                                implicitHeight: 28
                                                implicitWidth: segmentLabel.implicitWidth + 24
                                                radius: 8
                                                color: engineSegment.current ? th.accentSoft
                                                                             : "transparent"
                                                border.color: engineSegment.current
                                                              ? th.accent : "transparent"

                                                Text {
                                                    id: segmentLabel
                                                    anchors.centerIn: parent
                                                    text: engineSegment.modelData.label
                                                    color: engineSegment.current ? th.accent
                                                                                 : th.dim
                                                    font.pixelSize: 12
                                                    font.bold: engineSegment.current
                                                }

                                                HoverHandler { id: segmentHover }

                                                MouseArea {
                                                    anchors.fill: parent
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: sw.setSttEngine(
                                                                   engineSegment.modelData.engine)
                                                }
                                            }
                                        }
                                    }
                                }

                                Item {
                                    Layout.fillWidth: true
                                }

                                HoverHandler { id: engineModeHover }
                                HintTip {
                                    hoverSource: engineModeHover
                                    text: qsTr("Встроенный — распознавание внутри приложения "
                                               + "(модели скачиваются в «Моделях»). Внешний — любой "
                                               + "установленный CLI (например, Handy).")
                                }
                            }

                            // ---- режим «встроенный»: профили transcribecpp ----
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                visible: sw.sttEngine() === "builtin"

                                ProfileBar {
                                    Layout.fillWidth: true
                                    visible: sw.audioSttProfiles.length > 1
                                    theme: th
                                    items: sw.audioSttProfiles
                                    currentId: sw.audioSttId()
                                    idRole: "id"
                                    labelRole: "name"
                                    activeMarkId: sw.audioSttId()
                                    statusColorFor: (id) => sw.sttDotColor(id)
                                    tooltipFor: (id) => sw.audioProfileTooltip(id, true)
                                    statusRevision: sw.providerStatusRevision
                                    onActivated: (id) => Config.setValue("audio.sttProviderId", id)
                                }

                                // один профиль — строка «точка + имя + модель»
                                RowLayout {
                                    Layout.fillWidth: true
                                    visible: sw.audioSttProfiles.length === 1
                                    spacing: 8

                                    Rectangle {
                                        Layout.preferredWidth: 8
                                        Layout.preferredHeight: 8
                                        radius: 4
                                        color: sw.sttDotColor(sw.audioSttId())
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: {
                                            const p = sw.audioProfile(sw.audioSttProfiles,
                                                                      sw.audioSttId())
                                            if (p === null)
                                                return ""
                                            const model = sw.sttModelLabel(p)
                                            return model.length > 0
                                                ? qsTr("%1 · %2").arg(String(p.name)).arg(model)
                                                : String(p.name)
                                        }
                                        color: th.text
                                        font.pixelSize: 13
                                        elide: Text.ElideRight
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: sw.audioSttProfiles.length === 0
                                    text: qsTr("Встроенного движка нет — создайте его в «Моделях».")
                                    color: th.faint
                                    font.pixelSize: 12
                                    wrapMode: Text.WordWrap
                                }

                                FormButton {
                                    label: qsTr("Модели…")
                                    onClicked: sw.sttModelsOpen = true
                                }

                                FormButton {
                                    visible: sw.audioSttProfiles.length > 0
                                    label: qsTr("Настройки…")
                                    onClicked: sw.openSttDialog(sw.audioSttId())
                                }
                            }

                            // модель не выбрана: та же подсказка, что в главном окне
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                visible: sw.sttEngine() === "builtin" && sw.sttBuiltinModelMissing()

                                Text {
                                    Layout.fillWidth: true
                                    text: qsTr("Модель не выбрана — откройте «Аудио → Распознавание "
                                               + "речи → Модели»")
                                    color: th.warn
                                    font.pixelSize: 12
                                    wrapMode: Text.WordWrap
                                }

                                FormButton {
                                    label: qsTr("Открыть модели…")
                                    onClicked: sw.sttModelsOpen = true
                                }
                            }

                            // ---- режим «внешний CLI»: профили handy/whispercpp ----
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                visible: sw.sttEngine() === "external"

                                ProfileBar {
                                    Layout.fillWidth: true
                                    visible: sw.audioSttProfiles.length > 1
                                    theme: th
                                    items: sw.audioSttProfiles
                                    currentId: sw.audioSttId()
                                    idRole: "id"
                                    labelRole: "name"
                                    activeMarkId: sw.audioSttId()
                                    statusColorFor: (id) => sw.sttDotColor(id)
                                    tooltipFor: (id) => sw.audioProfileTooltip(id, true)
                                    statusRevision: sw.providerStatusRevision
                                    onActivated: (id) => Config.setValue("audio.sttProviderId", id)
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    visible: sw.audioSttProfiles.length === 1
                                    spacing: 8

                                    Rectangle {
                                        Layout.preferredWidth: 8
                                        Layout.preferredHeight: 8
                                        radius: 4
                                        color: sw.sttDotColor(sw.audioSttId())
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: {
                                            const p = sw.audioProfile(sw.audioSttProfiles,
                                                                      sw.audioSttId())
                                            return p !== null ? String(p.name) : ""
                                        }
                                        color: th.text
                                        font.pixelSize: 13
                                        elide: Text.ElideRight
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: sw.audioSttProfiles.length === 0
                                    text: qsTr("Внешних движков нет. Добавьте в «Провайдеры»")
                                    color: th.faint
                                    font.pixelSize: 12
                                    wrapMode: Text.WordWrap
                                }

                                FormButton {
                                    visible: sw.audioSttProfiles.length > 0
                                    label: qsTr("Настройки…")
                                    onClicked: sw.openSttDialog(sw.audioSttId())
                                }

                                FormButton {
                                    visible: sw.audioSttProfiles.length === 0
                                    label: qsTr("Провайдеры")
                                    onClicked: sw.section = 1
                                }
                            }

                            // неактивная часть видна, но приглушена: так понятно,
                            // что именно не используется в текущем режиме
                            Text {
                                Layout.fillWidth: true
                                visible: sw.sttEngine() === "builtin"
                                text: qsTr("Внешние движки: %1 — не используются")
                                          .arg(sw.sttExternalEngineNames())
                                color: th.faint
                                font.pixelSize: 11
                                opacity: 0.5
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: sw.sttEngine() === "external"
                                text: sw.sttBuiltinSummary()
                                color: th.faint
                                font.pixelSize: 11
                                opacity: 0.5
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                Layout.fillWidth: true
                                text: sw.sttEngine() === "builtin"
                                    ? qsTr("Модель и языки — в настройках провайдера; "
                                           + "«Модели…» — каталог с загрузкой и удалением.")
                                    : qsTr("Модели внешнего CLI управляются им самим — "
                                           + "каталог моделей в этом режиме не используется.")
                                color: th.faint
                                font.pixelSize: 11
                                wrapMode: Text.WordWrap
                            }
                        }

                        // ---- Б) озвучка (TTS): профиль qt-tts ----
                        AudioBlock {
                            title: qsTr("ОЗВУЧКА (TTS)")

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                ProfileBar {
                                    Layout.fillWidth: true
                                    visible: sw.audioTtsProfiles.length > 1
                                    theme: th
                                    items: sw.audioTtsProfiles
                                    currentId: sw.audioTtsId()
                                    idRole: "id"
                                    labelRole: "name"
                                    activeMarkId: sw.audioTtsId()
                                    statusColorFor: (id) => sw.statusColor(sw.statusEntry(id).state)
                                    tooltipFor: (id) => sw.audioProfileTooltip(id, false)
                                    statusRevision: sw.providerStatusRevision
                                    onActivated: (id) => Config.setValue("audio.ttsProviderId", id)
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    visible: sw.audioTtsProfiles.length === 1
                                    spacing: 8

                                    Rectangle {
                                        Layout.preferredWidth: 8
                                        Layout.preferredHeight: 8
                                        radius: 4
                                        color: sw.statusColor(
                                                   sw.statusEntry(sw.audioTtsId()).state)
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: {
                                            const p = sw.audioProfile(sw.audioTtsProfiles,
                                                                      sw.audioTtsId())
                                            return p !== null ? String(p.name) : ""
                                        }
                                        color: th.text
                                        font.pixelSize: 13
                                        elide: Text.ElideRight
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: sw.audioTtsProfiles.length === 0
                                    text: qsTr("Профиля озвучки нет — будет использован системный движок Qt Speech.")
                                    color: th.faint
                                    font.pixelSize: 12
                                    wrapMode: Text.WordWrap
                                }

                                FormButton {
                                    visible: sw.audioTtsProfiles.length === 0
                                    label: qsTr("Провайдеры")
                                    onClicked: sw.section = 1
                                }

                                FormButton {
                                    visible: sw.audioTtsProfiles.length > 0
                                    label: qsTr("Проверить")
                                    onClicked: sw.probeProvider(sw.audioTtsId())
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: sw.audioTtsProfiles.length > 0
                                text: sw.audioTtsSummary()
                                color: th.dim
                                font.pixelSize: 12
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: sw.audioTtsProfiles.length > 0
                                text: sw.providerStatusText(sw.audioTtsId())
                                color: sw.statusColor(sw.statusEntry(sw.audioTtsId()).state)
                                font.pixelSize: 11
                                wrapMode: Text.WordWrap
                            }
                        }

                        // ---- В) звук: устройства и обратная связь ----
                        Text {
                            Layout.topMargin: 4
                            text: qsTr("ЗВУК")
                            color: th.faint
                            font.pixelSize: 10
                            font.letterSpacing: 1
                        }

                        SettingCard {
                            label: qsTr("Микрофон")
                            hint: qsTr("Устройство записи. «Системный по умолчанию» — то, что выбрано в системе.")

                            ThemedCombo {
                                theme: th
                                Layout.preferredWidth: 240
                                model: sw.optionLabels(sw.audioInputOptions)
                                labels: sw.optionLabels(sw.audioInputOptions)
                                managedIndex: true
                                valueIndex: sw.optionIndex(sw.audioInputOptions,
                                                           sw.audioValue("audio.micDevice", ""))
                                onActivated: (index) => {
                                    const options = sw.audioInputOptions
                                    if (index >= 0 && index < options.length)
                                        Config.setValue("audio.micDevice", options[index].id)
                                }
                            }

                            // перечитать список устройств (гарнитуру подключили после запуска)
                            Rectangle {
                                Layout.preferredWidth: 34
                                Layout.preferredHeight: 34
                                radius: 8
                                color: micRefreshHover.hovered ? th.panel2 : "transparent"
                                border.color: th.line

                                Text {
                                    anchors.centerIn: parent
                                    text: "⟳"
                                    color: th.dim
                                    font.pixelSize: 15
                                }

                                HoverHandler { id: micRefreshHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: AudioDevices.refresh()
                                }

                                ToolTip.visible: micRefreshHover.hovered
                                ToolTip.delay: 500
                                ToolTip.text: qsTr("Перечитать список устройств")
                            }
                        }

                        SettingCard {
                            label: qsTr("Входной канал")
                            hint: qsTr("Как сводить многоканальный вход: усреднение, моно или один канал.")

                            ThemedCombo {
                                theme: th
                                Layout.preferredWidth: 240
                                model: sw.optionLabels(sw.audioChannelOptions)
                                labels: sw.optionLabels(sw.audioChannelOptions)
                                managedIndex: true
                                valueIndex: sw.optionIndex(sw.audioChannelOptions,
                                                           sw.audioValue("audio.inputChannel",
                                                                         "average"))
                                onActivated: (index) => {
                                    const options = sw.audioChannelOptions
                                    if (index >= 0 && index < options.length)
                                        Config.setValue("audio.inputChannel", options[index].id)
                                }
                            }
                        }

                        SettingCard {
                            label: qsTr("Устройство вывода")
                            hint: qsTr("Куда выводить звук обратной связи и озвучку.")

                            ThemedCombo {
                                theme: th
                                Layout.preferredWidth: 240
                                model: sw.optionLabels(sw.audioOutputOptions)
                                labels: sw.optionLabels(sw.audioOutputOptions)
                                managedIndex: true
                                valueIndex: sw.optionIndex(sw.audioOutputOptions,
                                                           sw.audioValue("audio.outputDevice", ""))
                                onActivated: (index) => {
                                    const options = sw.audioOutputOptions
                                    if (index >= 0 && index < options.length)
                                        Config.setValue("audio.outputDevice", options[index].id)
                                }
                            }

                            Rectangle {
                                Layout.preferredWidth: 34
                                Layout.preferredHeight: 34
                                radius: 8
                                color: outRefreshHover.hovered ? th.panel2 : "transparent"
                                border.color: th.line

                                Text {
                                    anchors.centerIn: parent
                                    text: "⟳"
                                    color: th.dim
                                    font.pixelSize: 15
                                }

                                HoverHandler { id: outRefreshHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: AudioDevices.refresh()
                                }

                                ToolTip.visible: outRefreshHover.hovered
                                ToolTip.delay: 500
                                ToolTip.text: qsTr("Перечитать список устройств")
                            }
                        }

                        SettingCard {
                            label: qsTr("Громкость")
                            hint: qsTr("Громкость звуковой обратной связи: клики и сигналы при записи.")

                            Slider {
                                id: feedbackVolume
                                Layout.preferredWidth: 200
                                from: 0
                                to: 100
                                stepSize: 1
                                value: Math.round(Number(sw.audioValue("audio.feedbackVolume", 1.0)) * 100)
                                onMoved: Config.setValue("audio.feedbackVolume",
                                                         Math.round(value) / 100)
                            }

                            Text {
                                Layout.preferredWidth: 42
                                text: Math.round(feedbackVolume.value) + " %"
                                color: th.dim
                                font.pixelSize: 12
                                horizontalAlignment: Text.AlignRight
                            }
                        }

                        SettingCard {
                            label: qsTr("Отключить звук во время записи")
                            hint: qsTr("Динамики молчат, пока идёт запись — без эха и петли.")
                            Switch {
                                checked: sw.audioValue("audio.muteWhileRecording", false) === true
                                onToggled: Config.setValue("audio.muteWhileRecording", checked)
                            }
                        }

                        SettingCard {
                            label: qsTr("Обратная звуковая связь")
                            hint: qsTr("Сигналы начала и конца записи.")
                            Switch {
                                checked: sw.audioValue("audio.feedbackEnabled", true) === true
                                onToggled: Config.setValue("audio.feedbackEnabled", checked)
                            }
                        }

                        // ---- Г) кнопка записи ----
                        Text {
                            Layout.topMargin: 4
                            text: qsTr("КНОПКА ЗАПИСИ")
                            color: th.faint
                            font.pixelSize: 10
                            font.letterSpacing: 1
                        }

                        SettingCard {
                            label: qsTr("Поведение кнопки микрофона")
                            hint: qsTr("«Удержание» — запись, пока кнопка нажата; «до тишины» — до паузы в речи.")

                            ThemedCombo {
                                theme: th
                                Layout.preferredWidth: 240
                                model: sw.optionLabels(sw.dictationButtonModes)
                                labels: sw.optionLabels(sw.dictationButtonModes)
                                managedIndex: true
                                valueIndex: sw.optionIndex(sw.dictationButtonModes,
                                                           sw.audioValue("dictation.buttonMode",
                                                                         "toggle"))
                                onActivated: (index) => {
                                    const options = sw.dictationButtonModes
                                    if (index >= 0 && index < options.length)
                                        Config.setValue("dictation.buttonMode", options[index].id)
                                }
                            }
                        }

                        // Пауза для авто-стопа: поле видно только в режиме
                        // «Один клик — до тишины» (dictation.buttonMode).
                        SettingCard {
                            visible: sw.audioValue("dictation.buttonMode", "toggle")
                                     === "until-silence"
                            label: qsTr("Тишина, мс")
                            hint: qsTr("Пауза в речи, после которой запись останавливается и расшифровывается (300–5000 мс).")

                            TextField {
                                id: silenceMsField
                                Layout.preferredWidth: 90
                                Layout.maximumWidth: 90
                                placeholderText: "900"
                                // перечитывается при смене аудио/диктовки
                                text: String(sw.audioValue("dictation.silenceMs", 900))
                                validator: IntValidator { bottom: 300; top: 5000 }
                                onEditingFinished: {
                                    const raw = parseInt(text)
                                    const value = isNaN(raw) ? 900
                                                : Math.min(5000, Math.max(300, raw))
                                    text = String(value)
                                    Config.setValue("dictation.silenceMs", value)
                                }
                            }

                            Text {
                                text: qsTr("мс")
                                color: th.dim
                                font.pixelSize: 12
                            }
                        }

                        SettingCard {
                            label: qsTr("Отмена по Esc")
                            hint: qsTr("Esc во время записи отбрасывает её без расшифровки.")
                            Switch {
                                checked: sw.audioValue("dictation.cancelOnEsc", true) === true
                                onToggled: Config.setValue("dictation.cancelOnEsc", checked)
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.bottomMargin: 6
                            text: qsTr("Глобальные сочетания клавиш не нужны: запись запускается кнопкой микрофона в главном окне.")
                            color: th.faint
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                    }

                    // ---- ГОРЯЧИЕ КЛАВИШИ ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        visible: sw.section === 5

                        Repeater {
                            model: [
                                { key: "show", label: qsTr("Показать окно") },
                                { key: "ocr", label: qsTr("Снимок области") },
                                { key: "dictation", label: qsTr("Старт диктовки") },
                                { key: "compact", label: qsTr("Компактный режим") }
                            ]
                            delegate: SettingCard {
                                required property var modelData
                                label: modelData.label
                                hint: qsTr("Глобальная комбинация (пока хранится, но не перехватывается)")
                                TextField {
                                    Layout.preferredWidth: 200
                                    text: Config.value("hotkeys." + modelData.key, "")
                                    onEditingFinished: Config.setValue("hotkeys." + modelData.key, text)
                                }
                            }
                        }
                    }

                    // ---- ДИАГНОСТИКА (P-13) ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        visible: sw.section === 6

                        SettingCard {
                            label: qsTr("Вести лог запросов")
                            hint: qsTr("Файл в каталоге данных: метрики запросов и ошибки, на уровне «Отладка» — промпт и ответ. По умолчанию выключено: в лог попадают тексты")
                            Switch {
                                checked: Config.value("logging.enabled", false)
                                onToggled: {
                                    Config.setValue("logging.enabled", checked)
                                    sw.refreshLog()
                                }
                            }
                        }

                        SettingCard {
                            label: qsTr("Уровень записи")
                            hint: sw.logLevelHint()
                            ThemedCombo {
                                theme: th
                                Layout.preferredWidth: 220
                                model: [0, 1, 2, 3]
                                labels: [qsTr("Ошибки"), qsTr("Предупреждения"),
                                         qsTr("Информация"), qsTr("Отладка")]
                                currentIndex: {
                                    sw.logRevision
                                    return Math.max(0, Math.min(3, RequestLog.level()))
                                }
                                onActivated: (index) => {
                                    RequestLog.setLevel(index)
                                    sw.refreshLog()
                                }
                            }
                        }

                        SettingCard {
                            label: qsTr("Файл лога")
                            hint: RequestLog.path()
                            Button {
                                text: qsTr("Открыть папку")
                                onClicked: Qt.openUrlExternally("file://" + RequestLog.directory())
                            }
                        }

                        SettingCard {
                            label: qsTr("Просмотр")
                            hint: sw.logViewHint()
                            ThemedCombo {
                                theme: th
                                Layout.preferredWidth: 260
                                model: [0, 1, 2, 3]
                                labels: [qsTr("Только ошибки"), qsTr("Ошибки и предупреждения"),
                                         qsTr("Без отладки"), qsTr("Всё (с отладкой)")]
                                currentIndex: sw.logViewLevel
                                onActivated: (index) => {
                                    sw.logViewLevel = index
                                    sw.refreshLog()
                                }
                            }
                        }

                        FormRow {
                            label: ""
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                FormButton { label: qsTr("Обновить"); onClicked: sw.refreshLog() }
                                FormButton { label: qsTr("Копировать"); onClicked: sw.copyLog() }
                                FormButton {
                                    label: qsTr("Очистить")
                                    danger: true
                                    onClicked: {
                                        RequestLog.clear()
                                        sw.refreshLog()
                                    }
                                }
                                Item { Layout.fillWidth: true }
                            }
                        }

                        // Просмотр с подсветкой: цвет зависит от уровня записи
                        // (ERROR — красный, WARN — жёлтый, INFO — акцент, DEBUG —
                        // приглушённый) и от поля (ошибка/оговорка/промпт).
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 300
                            radius: 8
                            color: th.panel2
                            border.width: 1
                            border.color: th.line
                            clip: true

                            ListView {
                                id: logList
                                anchors.fill: parent
                                anchors.margins: 12
                                clip: true
                                spacing: 12
                                model: sw.logEntries
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                delegate: Column {
                                    id: logEntry
                                    required property var modelData
                                    width: logList.width - 12
                                    spacing: 4

                                    Row {
                                        spacing: 10
                                        Text {
                                            text: logEntry.modelData.time
                                            color: th.faint
                                            font.pixelSize: 12
                                            font.family: "monospace"
                                        }
                                        Text {
                                            text: logEntry.modelData.level
                                            color: sw.logLevelColor(logEntry.modelData.levelNum)
                                            font.pixelSize: 12
                                            font.bold: true
                                            font.family: "monospace"
                                        }
                                        Text {
                                            text: logEntry.modelData.kind
                                            color: th.dim
                                            font.pixelSize: 12
                                            font.family: "monospace"
                                        }
                                        Text {
                                            text: logEntry.modelData.model
                                            color: th.text
                                            font.pixelSize: 12
                                            font.family: "monospace"
                                        }
                                    }

                                    Repeater {
                                        model: logEntry.modelData.fields
                                        delegate: Row {
                                            required property var modelData
                                            width: logEntry.width
                                            spacing: 4

                                            Text {
                                                text: modelData.key + ":"
                                                color: th.faint
                                                font.pixelSize: 12
                                                font.family: "monospace"
                                            }
                                            Text {
                                                width: logEntry.width - 150
                                                text: modelData.value
                                                color: sw.logToneColor(modelData.tone)
                                                font.pixelSize: 12
                                                font.family: "monospace"
                                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                            }
                                        }
                                    }
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: sw.logEntries.length === 0
                                text: qsTr("Лог пуст: включите запись и сделайте запрос")
                                color: th.faint
                                font.pixelSize: 12
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 54
                color: th.panel

                Rectangle {
                    width: parent.width
                    height: 1
                    anchors.top: parent.top
                    color: th.line
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 20
                    anchors.rightMargin: 20

                    Item { Layout.fillWidth: true }

                    Button {
                        text: qsTr("Закрыть")
                        onClicked: sw.visible = false
                    }
                }
            }
        }
    }

    // ---------- мини-диалоги (в стиле панелей) ----------
    // Отдельное окно не приложение (Window без Overlay), поэтому затемнение и
    // карточка нарисованы вручную: те же токены, что у остальных панелей.
    Rectangle {
        id: modalLayer
        anchors.fill: parent
        z: 100
        visible: sw.modalMode !== ""
        color: "#00000066"

        MouseArea {
            anchors.fill: parent
            onClicked: sw.modalMode = ""
        }

        Rectangle {
            anchors.centerIn: parent
            width: Math.max(360, modalColumn.implicitWidth + 36)
            height: modalColumn.implicitHeight + 32
            radius: 14
            color: th.panel
            border.color: th.line

            // клики по карточке не закрывают диалог
            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: modalColumn
                anchors.centerIn: parent
                spacing: 12

                Text {
                    text: sw.modalMode === "add" ? qsTr("Новый провайдер")
                          : sw.modalMode === "add-text" ? qsTr("Новый профиль текста")
                          : sw.modalMode === "add-image" ? qsTr("Новый профиль изображений")
                          : qsTr("Удалить профиль?")
                    color: th.text
                    font.pixelSize: 14
                    font.bold: true
                }

                ColumnLayout {
                    visible: sw.modalMode === "add"
                    spacing: 6

                    Text {
                        text: qsTr("Имя")
                        color: th.dim
                        font.pixelSize: 12
                    }

                    TextField {
                        id: addName
                        Layout.preferredWidth: 300
                        placeholderText: qsTr("Имя профиля")
                        property string lastDefault: ""
                        onAccepted: sw.confirmAddProfile()
                    }

                    Text {
                        Layout.topMargin: 4
                        text: qsTr("Тип")
                        color: th.dim
                        font.pixelSize: 12
                    }

                    ThemedCombo {
                        id: addType
                        theme: th
                        Layout.preferredWidth: 300
                        model: sw.providerTypeLabels
                        currentIndex: 0
                        onActivated: sw.syncAddNameDefault()
                    }
                }

                // профиль текста: только имя (провайдер/модель выбираются в форме)
                ColumnLayout {
                    visible: sw.modalMode === "add-text"
                    spacing: 6

                    Text {
                        text: qsTr("Имя")
                        color: th.dim
                        font.pixelSize: 12
                    }

                    TextField {
                        id: addTextName
                        Layout.preferredWidth: 300
                        placeholderText: qsTr("Имя профиля")
                        onAccepted: sw.confirmAddTextProfile()
                    }
                }

                // профиль изображений: только имя (язык/перевод — в форме)
                ColumnLayout {
                    visible: sw.modalMode === "add-image"
                    spacing: 6

                    Text {
                        text: qsTr("Имя")
                        color: th.dim
                        font.pixelSize: 12
                    }

                    TextField {
                        id: addImageName
                        Layout.preferredWidth: 300
                        placeholderText: qsTr("Имя профиля")
                        onAccepted: sw.confirmAddImageProfile()
                    }
                }

                Text {
                    visible: sw.modalMode === "delete"
                    Layout.preferredWidth: 340
                    text: qsTr("Профиль «%1» будет удалён. Действие нельзя отменить.")
                              .arg(sw.providerCurrent !== null ? sw.providerCurrent.name : "")
                    color: th.dim
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }

                Text {
                    visible: sw.modalMode === "delete"
                             && sw.providerCurrent !== null
                             && sw.providerCurrent.hasApiKey
                    Layout.preferredWidth: 340
                    text: qsTr("API-ключ также будет удалён из KWallet.")
                    color: th.faint
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }

                Text {
                    visible: sw.modalMode === "delete-text"
                    Layout.preferredWidth: 340
                    text: qsTr("Профиль «%1» будет удалён. Действие нельзя отменить.")
                              .arg(sw.textCurrent !== null ? sw.textCurrent.name : "")
                    color: th.dim
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }

                Text {
                    visible: sw.modalMode === "delete-text"
                             && sw.textCurrent !== null
                             && sw.textCurrentId === sw.textActiveId
                    Layout.preferredWidth: 340
                    text: qsTr("Это активный профиль текста — активным станет первый оставшийся.")
                    color: th.faint
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }

                Text {
                    visible: sw.modalMode === "delete-image"
                    Layout.preferredWidth: 340
                    text: qsTr("Профиль «%1» будет удалён. Действие нельзя отменить.")
                              .arg(sw.imageCurrent !== null ? sw.imageCurrent.name : "")
                    color: th.dim
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }

                Text {
                    visible: sw.modalMode === "delete-image"
                             && sw.imageCurrent !== null
                             && sw.imageCurrentId === sw.imageActiveId
                    Layout.preferredWidth: 340
                    text: qsTr("Это активный профиль изображений — активным станет первый оставшийся.")
                    color: th.faint
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    spacing: 8

                    Item { Layout.fillWidth: true }

                    Button {
                        text: qsTr("Отмена")
                        onClicked: sw.modalMode = ""
                    }

                    // подтверждение — акцентная кнопка (для удаления — красная)
                    Rectangle {
                        id: modalAcceptBtn
                        implicitWidth: modalAcceptLabel.implicitWidth + 28
                        Layout.preferredHeight: 34
                        radius: 9
                        color: {
                            const removing = sw.modalMode === "delete"
                                             || sw.modalMode === "delete-text"
                                             || sw.modalMode === "delete-image"
                            const base = removing ? th.danger : th.accent
                            return modalAcceptHover.hovered ? Qt.lighter(base, 1.12) : base
                        }

                        Text {
                            id: modalAcceptLabel
                            anchors.centerIn: parent
                            text: (sw.modalMode === "delete" || sw.modalMode === "delete-text"
                                   || sw.modalMode === "delete-image")
                                  ? qsTr("Удалить") : qsTr("Добавить")
                            color: "#ffffff"
                            font.pixelSize: 13
                            font.bold: true
                        }

                        HoverHandler { id: modalAcceptHover }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sw.acceptModal()
                        }
                    }
                }
            }
        }
    }

    // ---------- менеджер языков результата: две колонки ----------
    // Слева — все языки из таблицы, справа — выбранные для селектора результата.
    // Перетаскивание или двойной клик меняет локальный набор; «Готово» пишет
    // ui.resultLanguages (пустой набор не сохраняется).
    Rectangle {
        id: languageModal
        anchors.fill: parent
        z: 120
        visible: sw.languageDialogOpen
        color: "#00000066"

        MouseArea {
            anchors.fill: parent
            onClicked: sw.languageDialogOpen = false
        }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(sw.width - 40, 760)
            height: Math.min(sw.height - 40, 600)
            radius: 14
            color: th.panel
            border.color: th.line

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 18
                spacing: 10

                Text {
                    text: qsTr("Языки перевода")
                    color: th.text
                    font.pixelSize: 15
                    font.bold: true
                }

                Text {
                    Layout.fillWidth: true
                    text: qsTr("Слева — все языки, справа — те, что будут в селекторе результата. Перетащите вправо, чтобы добавить, влево — чтобы убрать; двойной клик тоже работает.")
                    color: th.dim
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }

                TextField {
                    id: langSearchField
                    Layout.fillWidth: true
                    placeholderText: qsTr("Поиск языка…")
                    text: sw.languageSearch
                    onTextChanged: sw.languageSearch = text
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 12

                    // ---------- доступные ----------
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 6

                        Text {
                            text: qsTr("Доступные (%1)").arg(sw.languageAvailable().length)
                            color: th.text
                            font.pixelSize: 12
                            font.bold: true
                        }

                        Item {
                            id: langLeftZone
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ListView {
                                id: langLeftList
                                anchors.fill: parent
                                clip: true
                                spacing: 4
                                boundsBehavior: Flickable.StopAtBounds
                                model: sw.languageAvailable()
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                delegate: Item {
                                    id: langLeftCell
                                    required property var modelData
                                    width: ListView.view ? ListView.view.width : 0
                                    height: 42

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 8
                                        color: leftLangHover.hovered ? th.panel2 : "transparent"
                                        border.color: th.line
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 8

                                        Text {
                                            Layout.fillWidth: true
                                            text: langLeftCell.modelData.name
                                            color: th.text
                                            font.pixelSize: 13
                                            elide: Text.ElideRight
                                            horizontalAlignment: Text.AlignLeft
                                        }
                                        Text {
                                            text: String(langLeftCell.modelData.code).toUpperCase()
                                            color: th.faint
                                            font.pixelSize: 10
                                            font.bold: true
                                        }
                                    }

                                    HoverHandler { id: leftLangHover }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        preventStealing: true
                                        onPressed: (mouse) => sw.languageBeginDrag(
                                            langLeftCell.modelData.code, "left",
                                            langLeftCell.mapToItem(languageModal, mouse.x, mouse.y))
                                        onPositionChanged: (mouse) => {
                                            if (pressed)
                                                sw.languageUpdateDrag(
                                                    langLeftCell.mapToItem(languageModal, mouse.x, mouse.y))
                                        }
                                        onReleased: (mouse) => sw.languageEndDrag(
                                            langLeftCell.mapToItem(languageModal, mouse.x, mouse.y))
                                        onCanceled: sw.languageCancelDrag()
                                        onDoubleClicked: sw.languageAdd(langLeftCell.modelData.code)
                                    }
                                }
                            }

                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 1
                                radius: 10
                                color: "transparent"
                                border.width: 2
                                border.color: th.accent
                                visible: sw.languageDragging && sw.languageDragTarget === "left"
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: sw.languageAvailable().length === 0
                                text: sw.languageSearch.length > 0 ? qsTr("Ничего не найдено")
                                                                  : qsTr("Все языки уже выбраны")
                                color: th.faint
                                font.pixelSize: 12
                            }
                        }
                    }

                    // ---------- выбранные ----------
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 6

                        Text {
                            text: qsTr("Выбранные (%1)").arg(sw.languageSelected().length)
                            color: th.text
                            font.pixelSize: 12
                            font.bold: true
                        }

                        Item {
                            id: langRightZone
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ListView {
                                id: langRightList
                                anchors.fill: parent
                                clip: true
                                spacing: 4
                                boundsBehavior: Flickable.StopAtBounds
                                model: sw.languageSelected()
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                delegate: Item {
                                    id: langRightCell
                                    required property var modelData
                                    width: ListView.view ? ListView.view.width : 0
                                    height: 42

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 8
                                        color: rightLangHover.hovered ? th.panel2 : "transparent"
                                        border.color: th.line
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 8

                                        Text {
                                            Layout.fillWidth: true
                                            text: langRightCell.modelData.name
                                            color: th.text
                                            font.pixelSize: 13
                                            elide: Text.ElideRight
                                            horizontalAlignment: Text.AlignLeft
                                        }
                                        Text {
                                            text: String(langRightCell.modelData.code).toUpperCase()
                                            color: th.faint
                                            font.pixelSize: 10
                                            font.bold: true
                                        }
                                    }

                                    HoverHandler { id: rightLangHover }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        preventStealing: true
                                        onPressed: (mouse) => sw.languageBeginDrag(
                                            langRightCell.modelData.code, "right",
                                            langRightCell.mapToItem(languageModal, mouse.x, mouse.y))
                                        onPositionChanged: (mouse) => {
                                            if (pressed)
                                                sw.languageUpdateDrag(
                                                    langRightCell.mapToItem(languageModal, mouse.x, mouse.y))
                                        }
                                        onReleased: (mouse) => sw.languageEndDrag(
                                            langRightCell.mapToItem(languageModal, mouse.x, mouse.y))
                                        onCanceled: sw.languageCancelDrag()
                                        onDoubleClicked: sw.languageRemove(langRightCell.modelData.code)
                                    }
                                }
                            }

                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 1
                                radius: 10
                                color: "transparent"
                                border.width: 2
                                border.color: th.accent
                                visible: sw.languageDragging && sw.languageDragTarget === "right"
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: sw.languageSelected().length === 0
                                text: qsTr("Ничего не выбрано")
                                color: th.faint
                                font.pixelSize: 12
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: qsTr("Текущий язык профиля показывается всегда, даже если его убрать из списка.")
                        color: th.faint
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
                    }

                    FormButton {
                        label: qsTr("Отмена")
                        onClicked: sw.languageDialogOpen = false
                    }

                    FormButton {
                        label: qsTr("Готово")
                        enabled: sw.languageDialogSelected.length > 0
                        opacity: enabled ? 1.0 : 0.45
                        onClicked: sw.languageApply()
                    }
                }
            }
        }

        // «призрак» перетаскиваемого языка (координаты — от модального слоя)
        Rectangle {
            visible: sw.languageDragging
            x: sw.languageDragPos.x + 14
            y: sw.languageDragPos.y - 16
            width: langGhostText.implicitWidth + 22
            height: 30
            radius: 8
            color: th.accentSoft
            border.color: th.accent
            opacity: 0.95

            Text {
                id: langGhostText
                anchors.centerIn: parent
                text: sw.languageDragCode.length > 0
                      ? sw.languageDragCode.toUpperCase() : ""
                color: th.accent
                font.pixelSize: 12
                font.bold: true
            }
        }
    }

    // ---------- менеджер языков Tesseract: две колонки и «Применить» ----------
    // Слева — языки из tessdata_best, которых ещё нет; справа — доступные OCR
    // (скачанные в приложение и системные). Перетаскивание меняет только
    // локальные списки; по «Применить» диалог закрывается и очередь
    // последовательно скачивает/удаляет файлы с прогрессом в форме.
    Rectangle {
        id: tessdataModal
        anchors.fill: parent
        z: 110
        visible: sw.tessdataDialogOpen
        color: "#00000066"

        MouseArea {
            anchors.fill: parent
            onClicked: sw.tessdataDialogOpen = false
        }

        Rectangle {
            id: tessdataCard
            anchors.centerIn: parent
            width: Math.min(sw.width - 40, 840)
            height: Math.min(sw.height - 40, 600)
            radius: 14
            color: th.panel
            border.color: th.line

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 18
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        text: qsTr("Языки Tesseract")
                        color: th.text
                        font.pixelSize: 15
                        font.bold: true
                    }

                    Item { Layout.fillWidth: true }

                    Text {
                        text: qsTr("Системные")
                        color: th.dim
                        font.pixelSize: 12
                    }

                    Switch {
                        id: tessdataSystemSwitch
                        // без binding: пользовательское переключение ломает его, и
                        // состояние расходилось с моделью. checkedChanged ловит и
                        // программные изменения, toggled — не всегда.
                        checked: true
                        onCheckedChanged: {
                            if (sw.tessdataSystemSyncing)
                                return
                            sw.tessdataShowSystem = checked
                            Config.setValue("tessdata.showSystem", checked)
                            sw.tessdataRebuildDialog()
                            // после смены списка: провайдер/форма уже пересчитаны
                            Qt.callLater(function() { sw.sanitizeOcrLanguages(checked) })
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: qsTr("Слева — доступные языки, справа — уже доступные OCR. Перетащите вправо, чтобы скачать, влево — чтобы удалить. Выключите «Системные», чтобы поставить улучшенную версию вместо системной.")
                    color: th.dim
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 12

                    // ---------- доступные ----------
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 6

                        Text {
                            text: qsTr("Доступные (%1)").arg(sw.tessdataDialogLeft.length)
                            color: th.text
                            font.pixelSize: 12
                            font.bold: true
                        }

                        TextField {
                            id: tessdataSearchField
                            Layout.fillWidth: true
                            placeholderText: qsTr("Поиск языка…")
                            text: sw.tessdataSearch
                            onTextChanged: sw.tessdataSearch = text
                        }

                        Item {
                            id: leftZone
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ListView {
                                id: tessdataLeftList
                                anchors.fill: parent
                                clip: true
                                spacing: 4
                                boundsBehavior: Flickable.StopAtBounds
                                model: sw.tessdataFilteredLeft()
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                delegate: Item {
                                    id: leftCell
                                    required property var modelData
                                    width: ListView.view ? ListView.view.width : 0
                                    height: 46

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 8
                                        color: leftHover.hovered ? th.panel2 : "transparent"
                                        border.color: th.line
                                    }

                                    Column {
                                        anchors.left: parent.left
                                        anchors.leftMargin: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 2
                                        Text {
                                            text: leftCell.modelData.name
                                            color: th.text
                                            font.pixelSize: 13
                                        }
                                        Text {
                                            text: leftCell.modelData.code
                                            color: th.faint
                                            font.pixelSize: 10
                                        }
                                    }

                                    Text {
                                        anchors.right: parent.right
                                        anchors.rightMargin: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: leftCell.modelData.system === true
                                        text: qsTr("системный")
                                        color: th.faint
                                        font.pixelSize: 10
                                    }

                                    HoverHandler { id: leftHover }

                                    MouseArea {
                                        id: leftDrag
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        preventStealing: true
                                        onPressed: (mouse) => sw.tessdataBeginDrag(
                                            leftCell.modelData.code, "left",
                                            leftCell.mapToItem(tessdataModal, mouse.x, mouse.y))
                                        onPositionChanged: (mouse) => {
                                            if (pressed)
                                                sw.tessdataUpdateDrag(
                                                    leftCell.mapToItem(tessdataModal, mouse.x, mouse.y))
                                        }
                                        onReleased: (mouse) => sw.tessdataEndDrag(
                                            leftCell.mapToItem(tessdataModal, mouse.x, mouse.y))
                                        onCanceled: sw.tessdataCancelDrag()
                                        onDoubleClicked: sw.tessdataMoveToRight(leftCell.modelData.code)
                                    }
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: sw.tessdataDialogLeft.length === 0
                                        || sw.tessdataFilteredLeft().length === 0
                                text: sw.tessdataDialogLeft.length === 0
                                      ? qsTr("Все языки уже доступны")
                                      : qsTr("Ничего не найдено")
                                color: th.faint
                                font.pixelSize: 12
                            }

                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 1
                                radius: 10
                                color: "transparent"
                                border.width: 2
                                border.color: th.accent
                                visible: sw.tessdataDragging
                                         && sw.tessdataDragTarget === "left"
                            }
                        }
                    }

                    // ---------- доступные OCR / установленные ----------
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 6

                        Text {
                            text: qsTr("Установленные (%1)").arg(sw.tessdataDialogRight.length)
                            color: th.text
                            font.pixelSize: 12
                            font.bold: true
                        }

                        Item {
                            id: rightZone
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ListView {
                                id: tessdataRightList
                                anchors.fill: parent
                                clip: true
                                spacing: 4
                                boundsBehavior: Flickable.StopAtBounds
                                model: sw.tessdataDialogRight
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                delegate: Item {
                                    id: rightCell
                                    required property var modelData
                                    width: ListView.view ? ListView.view.width : 0
                                    height: 46

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 8
                                        color: rightHover.hovered ? th.panel2 : "transparent"
                                        border.color: th.line
                                    }

                                    Column {
                                        anchors.left: parent.left
                                        anchors.leftMargin: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 2
                                        Text {
                                            text: rightCell.modelData.name
                                            color: th.text
                                            font.pixelSize: 13
                                        }
                                        Text {
                                            text: rightCell.modelData.code
                                            color: th.faint
                                            font.pixelSize: 10
                                        }
                                    }

                                    Text {
                                        anchors.right: parent.right
                                        anchors.rightMargin: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: rightCell.modelData.origin === "system"
                                              ? qsTr("системный")
                                              : rightCell.modelData.origin === "staged"
                                                ? qsTr("скачать")
                                                : qsTr("в приложении")
                                        color: rightCell.modelData.origin === "system"
                                               ? th.faint
                                               : rightCell.modelData.origin === "staged"
                                                 ? th.accent : th.ok
                                        font.pixelSize: 10
                                    }

                                    HoverHandler { id: rightHover }

                                    MouseArea {
                                        id: rightDrag
                                        anchors.fill: parent
                                        cursorShape: rightCell.modelData.origin === "system"
                                                     ? Qt.ArrowCursor : Qt.PointingHandCursor
                                        enabled: rightCell.modelData.origin !== "system"
                                        preventStealing: true
                                        onPressed: (mouse) => {
                                            if (rightCell.modelData.origin !== "system")
                                                sw.tessdataBeginDrag(
                                                    rightCell.modelData.code, "right",
                                                    rightCell.mapToItem(tessdataModal, mouse.x, mouse.y))
                                        }
                                        onPositionChanged: (mouse) => {
                                            if (pressed && sw.tessdataDragFrom === "right")
                                                sw.tessdataUpdateDrag(
                                                    rightCell.mapToItem(tessdataModal, mouse.x, mouse.y))
                                        }
                                        onReleased: (mouse) => sw.tessdataEndDrag(
                                            rightCell.mapToItem(tessdataModal, mouse.x, mouse.y))
                                        onCanceled: sw.tessdataCancelDrag()
                                        onDoubleClicked: sw.tessdataMoveToLeft(rightCell.modelData.code)
                                    }
                                }
                            }

                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 1
                                radius: 10
                                color: "transparent"
                                border.width: 2
                                border.color: th.accent
                                visible: sw.tessdataDragging
                                         && sw.tessdataDragTarget === "right"
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: sw.tessdataStatus
                        color: sw.tessdataStatusOk ? th.faint : th.danger
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
                    }

                    Button {
                        text: qsTr("Отмена")
                        onClicked: sw.tessdataDialogOpen = false
                    }

                    // акцентная кнопка «Применить»
                    Rectangle {
                        id: tessdataApplyBtn
                        readonly property bool canApply: sw.tessdataHasChanges()
                                                            && !sw.tessdataQueueBusy
                        implicitWidth: tessdataApplyLabel.implicitWidth + 30
                        implicitHeight: 34
                        radius: 9
                        color: !tessdataApplyBtn.canApply
                               ? th.panel2
                               : (tessdataApplyHover.hovered ? Qt.lighter(th.accent, 1.12) : th.accent)
                        border.color: tessdataApplyBtn.canApply ? "transparent" : th.line

                        Text {
                            id: tessdataApplyLabel
                            anchors.centerIn: parent
                            text: qsTr("Применить")
                            color: tessdataApplyBtn.canApply ? "#ffffff" : th.faint
                            font.pixelSize: 13
                            font.bold: true
                        }

                        HoverHandler { id: tessdataApplyHover }

                        MouseArea {
                            anchors.fill: parent
                            enabled: tessdataApplyBtn.canApply
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sw.tessdataApplyDialog()
                        }
                    }
                }
            }
        }

        // «призрак» перетаскиваемого языка (ручное перетаскивание)
        Rectangle {
            id: tessdataDragGhost
            width: 240
            height: 40
            radius: 8
            color: th.panel2
            border.color: th.accent
            visible: sw.tessdataDragging
            z: 200
            x: Math.min(sw.tessdataDragPos.x + 14,
                        tessdataModal.width - width - 8)
            y: Math.min(sw.tessdataDragPos.y + 14,
                        tessdataModal.height - height - 8)

            Text {
                anchors.centerIn: parent
                text: sw.tessdataName(sw.tessdataDragCode)
                color: th.text
                font.pixelSize: 13
            }
        }
    }

    // ---------- хранилище моделей Tesseract ----------
    Rectangle {
        id: tessdataStorageModal
        anchors.fill: parent
        z: 111
        visible: sw.tessdataStorageOpen
        color: "#00000066"

        MouseArea {
            anchors.fill: parent
            onClicked: sw.tessdataStorageOpen = false
        }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(sw.width - 80, 560)
            height: storageColumn.implicitHeight + 40
            radius: 14
            color: th.panel
            border.color: th.line

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: storageColumn
                anchors.centerIn: parent
                width: parent.width - 36
                spacing: 10

                Text {
                    text: qsTr("Хранилище моделей Tesseract")
                    color: th.text
                    font.pixelSize: 15
                    font.bold: true
                }

                Text {
                    Layout.fillWidth: true
                    text: qsTr("Каталог:")
                    color: th.faint
                    font.pixelSize: 11
                }

                Text {
                    Layout.fillWidth: true
                    text: sw.tessdataStoragePath()
                    color: th.text
                    font.pixelSize: 12
                    wrapMode: Text.WrapAnywhere
                }

                Text {
                    Layout.fillWidth: true
                    text: qsTr("Скачано моделей: %1").arg(sw.tessdataInstalledCount())
                    color: th.faint
                    font.pixelSize: 11
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    FormButton {
                        label: qsTr("Открыть папку")
                        onClicked: sw.tessdataOpenStorageFolder()
                    }

                    FormButton {
                        label: qsTr("Выбрать…")
                        onClicked: tessdataFolderDialog.open()
                    }

                    FormButton {
                        label: qsTr("Сбросить")
                        visible: sw.tessdataStorageCustom().length > 0
                        onClicked: sw.tessdataResetStorage()
                    }

                    Item { Layout.fillWidth: true }

                    FormButton {
                        label: qsTr("Закрыть")
                        onClicked: sw.tessdataStorageOpen = false
                    }
                }
            }
        }
    }

    // ---------- диалог «Настройки распознавания» (раздел «Аудио») ----------
    // Языки профиля STT (поле lang) и язык модели (поле modelLang). Запись —
    // через updateProviderField этого окна: диалог только сообщает, что менять.
    SttSettingsDialog {
        id: sttDialog
        anchors.fill: parent
        theme: th
        languages: sw.languageTable
        open: sw.sttDialogOpen
        profile: sw.profileById(sw.sttDialogProfileId)

        onLangChanged: (codes) => sw.updateSttDialogField("lang", codes)
        onModelLangChanged: (value) => sw.updateSttDialogField("modelLang", value)
        onClosed: sw.sttDialogOpen = false
    }

    // ---------- менеджер моделей STT (раздел «Аудио» и форма провайдера) ----------
    // Каталог ASR-моделей Handy: скачивание с Hugging Face с проверкой SHA-256,
    // удаление, выбор модели для профиля transcribecpp. Запись профиля —
    // applySttModelPath() этого окна, диалог только сообщает выбор.
    SttModelsDialog {
        id: sttModelsDialog
        anchors.fill: parent
        theme: th
        open: sw.sttModelsOpen
        activeModelPath: {
            sw.providerRevision
            sw.audioRevision
            return sw.sttActiveModelPath()
        }
        languageCodes: {
            sw.providerRevision
            sw.audioRevision
            return sw.sttModelLanguages()
        }
        languageTable: sw.languageTable
        activeProfile: {
            sw.providerRevision
            sw.audioRevision
            return sw.sttActiveProfile()
        }
        hasTargetProfile: {
            sw.providerRevision
            sw.audioRevision
            return sw.sttHasTargetProfile()
        }

        onApplyRequested: (path) => sw.applySttModelPath(path)
        onCreateProfileRequested: sw.createSttLocalProfile()
        // «Текст» из мини-диалога перевода: закрыть модели и открыть раздел.
        onOpenTextSettingsRequested: {
            sw.sttModelsOpen = false
            sw.section = 2
        }
        onClosed: sw.sttModelsOpen = false
    }

    // Выбор своего каталога tessdata (по умолчанию — каталог приложения).
    FolderDialog {
        id: tessdataFolderDialog
        parentWindow: sw
        title: qsTr("Каталог tessdata")
        onAccepted: {
            const p = sw.providerCurrent
            if (p === null)
                return
            sw.updateProviderField(p.id, "tessdata", Files.path(selectedFolder))
        }
    }

    // Выбор файла модели локального STT (transcribecpp, *.gguf).
    FileDialog {
        id: sttModelDialog
        parentWindow: sw
        title: qsTr("Модель распознавания речи")
        fileMode: FileDialog.OpenFile
        nameFilters: [qsTr("Модели GGUF (*.gguf)"), qsTr("Все файлы (*)")]
        onAccepted: {
            const p = sw.providerCurrent
            if (p === null)
                return
            sw.updateProviderField(p.id, "model", Files.path(selectedFile))
        }
    }

    // Панель блока раздела «Аудио»: заголовок (uppercase, приглушённый) и
    // строки содержимого — как у панелей форм профилей.
    component AudioBlock: Rectangle {
        id: audioBlock
        property string title: ""
        default property alias blockContent: audioBlockColumn.data

        Layout.fillWidth: true
        implicitHeight: audioBlockColumn.implicitHeight + 32
        radius: 12
        color: th.panel
        border.color: th.line

        ColumnLayout {
            id: audioBlockColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 16
            spacing: 10

            Text {
                text: audioBlock.title
                color: th.faint
                font.pixelSize: 10
                font.letterSpacing: 1
            }
        }
    }

    // Карточка настройки: слева подпись и подсказка, справа контрол.
    component SettingCard: Rectangle {
        property string label: ""
        property string hint: ""
        default property alias content: slot.data

        Layout.fillWidth: true
        implicitHeight: Math.max(64, slot.implicitHeight + 28)
        radius: 12
        color: th.panel
        border.color: th.line

        ColumnLayout {
            anchors.left: parent.left
            anchors.leftMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - slot.width - 48
            spacing: 2

            Text {
                text: parent.parent.label
                color: th.text
                font.pixelSize: 13
                font.bold: true
            }

            Text {
                Layout.fillWidth: true
                text: parent.parent.hint
                color: th.faint
                font.pixelSize: 11
                wrapMode: Text.WordWrap
            }
        }

        RowLayout {
            id: slot
            anchors.right: parent.right
            anchors.rightMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8
        }
    }

    // Второстепенная кнопка формы профиля («Проверить», «Удалить»).
    component FormButton: Rectangle {
        id: formButton
        property string label: ""
        property bool danger: false
        signal clicked()

        implicitWidth: formButtonLabel.implicitWidth + 24
        implicitHeight: 30
        radius: 9
        color: formButtonHover.hovered ? (formButton.danger ? th.panel2 : th.accentSoft)
                                       : "transparent"
        border.color: formButton.danger ? th.danger : th.line

        Text {
            id: formButtonLabel
            anchors.centerIn: parent
            text: formButton.label
            color: formButton.danger ? th.danger : th.text
            font.pixelSize: 12
            font.bold: true
        }

        HoverHandler { id: formButtonHover }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: formButton.clicked()
        }
    }

    // Компактный список имён (модели, коды языков) — чипы в Flow.
    component ChipFlow: Flow {
        id: chipFlow
        property var items: []
        property int limit: 40

        Layout.fillWidth: true
        spacing: 6

        Repeater {
            model: chipFlow.items.slice(0, chipFlow.limit)

            delegate: Rectangle {
                id: chipItem
                required property string modelData

                height: 24
                radius: 7
                implicitWidth: chipText.implicitWidth + 18
                color: th.panel2
                border.color: th.line

                Text {
                    id: chipText
                    anchors.centerIn: parent
                    text: chipItem.modelData
                    color: th.dim
                    font.pixelSize: 11
                }
            }
        }
    }

    // Длинные пояснения к полям — в тултип: штатный ToolTip растягивается
    // в одну строку на весь экран, здесь фиксированная ширина и перенос.
    component HintTip: ToolTip {
        id: hintTip
        property var hoverSource: null

        width: 340
        delay: 400
        timeout: 20000
        visible: hintTip.hoverSource !== null && hintTip.hoverSource.hovered

        contentItem: Text {
            text: hintTip.text
            color: th.text
            font.pixelSize: 12
            wrapMode: Text.WordWrap
        }

        background: Rectangle {
            radius: 8
            color: th.panel
            border.color: th.line
        }
    }

    // Чекбокс в токенах темы: Basic-стиль QQC2 рисует индикатор по палитре,
    // а она в тёмной теме расходится с th.*. Подпись — в FormRow, здесь только
    // сама галка: положительное «Включить reasoning» вместо двойного отрицания.
    component ThemedCheckBox: CheckBox {
        id: themedCheck
        implicitWidth: 22
        implicitHeight: 22
        padding: 0
        spacing: 0

        contentItem: Item {}

        indicator: Rectangle {
            anchors.fill: parent
            radius: 5
            color: themedCheck.checked ? th.accent : th.panel
            border.width: 1
            border.color: themedCheck.checked ? th.accent
                                              : (themedCheck.hovered ? th.dim : th.line)

            Text {
                anchors.centerIn: parent
                visible: themedCheck.checked
                text: "✓"
                color: "#ffffff"
                font.pixelSize: 13
                font.bold: true
            }
        }
    }

    // Строка формы профиля: подпись слева фиксированной ширины, поле — на всю
    // оставшуюся ширину. Содержимое объявляется прямо в элементе.
    component FormRow: RowLayout {
        id: formRow
        property string label: ""
        // подпись по центру поля; у высоких полей (TextArea) — сверху
        property int labelAlign: Qt.AlignVCenter
        property int labelTopMargin: 0
        default property alias field: fieldSlot.data

        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 12

        Text {
            Layout.preferredWidth: 150
            Layout.alignment: formRow.labelAlign
            Layout.topMargin: formRow.labelTopMargin
            text: formRow.label
            color: th.dim
            font.pixelSize: 12
            elide: Text.ElideRight
        }

        RowLayout {
            id: fieldSlot
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 8
        }
    }

}
