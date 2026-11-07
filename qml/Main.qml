// SPDX-License-Identifier: GPL-3.0-or-later
// FlexiTranslate — главное окно: панель быстрых кнопок, два поля с панелями действий,
// режим пакетной обработки файлов (в полях — имена файлов, а не содержимое).
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import FlexiTranslate 1.0

ApplicationWindow {
    id: win

    width: 1100
    height: 720
    minimumWidth: 720
    minimumHeight: 480
    // Старт «свёрнутым» — решается в Component.onCompleted по настройке.
    visible: false
    title: "FlexiTranslate"
    color: th.bg

    property bool light: false
    property bool sizeRestored: false

    // Config.value() не реактивен: счётчик правок text.* — повод перечитать
    // профили, активный профиль и язык результата.
    property int profileRevision: 0

    // Идёт перевод (текстовое поле или очередь текстовых файлов).
    property bool translating: false
    // id текущего запроса Translator: чужие/устаревшие finished игнорируются.
    property string pendingRequestId: ""
    // Очередь частей: [{fileIndex, chunkIndex, chunkCount, text, tail}];
    // fileIndex < 0 — текстовое поле, иначе индекс файла во sourceFiles.
    // Один запрос за раз; text уходит в перевод, tail копится для склейки.
    property var fileQueue: []
    // Индекс файла, который переводится сейчас (-1 — нет активного).
    property int activeFileIndex: -1
    // Текущая отправленная часть (нужна при finished) и накопленные переводы
    // частей: ключ "text" или String(fileIndex) → массив {text, tail}.
    property var activeChunk: null
    property var chunkParts: ({})
    // Прогресс текстового поля: «Перевод… 2/5» в placeholder.
    property int textChunkIndex: 0
    property int textChunkCount: 0
    // «Перевод отменён» в placeholder правого поля (пара секунд).
    property bool cancelHint: false

    // Короткое сообщение в шапке (например, итог сохранения в папку).
    property string notice: ""
    property bool noticeError: false

    // входные файлы: {url, name, ext, size, state, error}
    // state: "" (не обработан) | "queued" | "translating" | "done" | "error" | "ocr" | "stt"
    property var sourceFiles: []
    // только готовые результаты: {url, name, ext, text, chars, done:true, state:"done"}.
    // Ошибки остаются в статусе входного файла, в результаты не попадают.
    property var resultFiles: []
    readonly property bool fileMode: sourceFiles.length > 0
    // индекс файла, который сейчас открыт в просмотре (-1 — список)
    property int viewIndex: -1
    // просмотр исходного текстового файла в левой панели (независимо от viewIndex)
    property int sourceViewIndex: -1
    property string sourceViewText: ""

    readonly property bool canProcess: fileMode ? sourceFiles.length > 0
                                                : srcText.text.length > 0

    // Тип входа: "image" | "audio" | "text" (по открытым файлам; без файлов — текст).
    readonly property string inputKind: win.detectInputKind()
    // Профили для текущего типа входа. Пока реальны только текстовые:
    // image/audio появятся вместе с OCR/STT (ключи image.profiles, audio.profiles).
    readonly property var inputProfiles: win.profilesForKind(win.inputKind)
    readonly property bool hasProfilesForInput: win.inputProfiles.length > 0

    // ---------- токены темы ----------
    QtObject {
        id: th
        readonly property color bg: win.light ? "#eef1f7" : "#0e1117"
        readonly property color panel: win.light ? "#ffffff" : "#161b26"
        readonly property color panel2: win.light ? "#f4f6fb" : "#1b2130"
        readonly property color line: win.light ? "#dfe4ee" : "#232a38"
        readonly property color text: win.light ? "#111826" : "#e7ebf3"
        readonly property color dim: win.light ? "#5b667a" : "#98a2b3"
        readonly property color faint: win.light ? "#8b95a7" : "#6a7484"
        readonly property color accent: win.light ? "#2f6bef" : "#5b8cff"
        readonly property color accentSoft: win.light ? "#dbe6ff" : "#1e2a4d"
        readonly property color ok: win.light ? "#1f9e6a" : "#3ddc97"
        readonly property color warn: win.light ? "#b8730f" : "#e0a44a"
    }

    // ---------- сохранение геометрии ----------
    // --lang-demo: переключить язык через 1.2 с (проверка retranslate без мыши)
    Timer {
        interval: 1200
        running: Qt.application.arguments.indexOf("--lang-demo") >= 0
        onTriggered: Config.setValue("ui.language", "en")
    }

    Timer {
        id: sizeSaveTimer
        interval: 600
        onTriggered: {
            Config.setValue("ui.windowWidth", win.width)
            Config.setValue("ui.windowHeight", win.height)
        }
    }
    onWidthChanged: if (sizeRestored) sizeSaveTimer.restart()
    onHeightChanged: if (sizeRestored) sizeSaveTimer.restart()

    Component.onCompleted: {
        const args = Qt.application.arguments

        win.width = Config.value("ui.windowWidth", 1100)
        win.height = Config.value("ui.windowHeight", 720)
        win.sizeRestored = true
        win.applyTheme()

        const startMinimized = Config.value("ui.startMinimized", false)
        const forceShow = args.indexOf("--show") >= 0 || args.indexOf("--grab") >= 0
        win.visible = !startMinimized || forceShow

        if (args.indexOf("--hide-main") >= 0)
            win.hide()

        // --settings-section N (dev): окно настроек сразу на нужном разделе
        const si = args.indexOf("--settings-section")
        if (si >= 0 && si + 1 < args.length)
            win.openSettingsAt(parseInt(args[si + 1]))
        else if (args.indexOf("--settings") >= 0)
            win.openSettings()
        if (args.indexOf("--light") >= 0)
            win.light = true
        const opened = []
        for (let i = 0; i < args.length; ++i)
            if (args[i] === "--open" && i + 1 < args.length)
                opened.push("file://" + args[i + 1])
        if (opened.length > 0)
            win.addFiles(opened)

        if (args.indexOf("--test-dialog") >= 0)
            Qt.callLater(() => openDialog.open())

        const vi = args.indexOf("--view-result")
        if (vi >= 0 && vi + 1 < args.length)
            Qt.callLater(() => win.viewResult(parseInt(args[vi + 1])))

        if (args.indexOf("--print-geometry") >= 0)
            Qt.callLater(() => console.log("GEOM win", win.x, win.y, win.width, win.height))

        // активный профиль должен указывать на существующий (иначе — первый)
        win.ensureActiveProfile()
        Qt.callLater(() => {
            win.ensureActiveProfile()
            mainProfileBar.reveal(win.activeProfileId)
        })
    }

    // ---------- файлы ----------
    // Новые файлы только добавляются во входной список (state:""); готовые
    // результаты не трогаем. Текущий перевод отменяется, очередь сбрасывается.
    function addFiles(urls) {
        win.cancelTranslation()
        const list = win.sourceFiles.slice()
        for (let i = 0; i < urls.length; ++i) {
            const url = urls[i]
            if (!Files.isFile(url))
                continue
            if (list.some(f => f.url.toString() === url.toString()))
                continue
            const ext = Files.suffix(url)
            const isText = win.isTextFile(ext)
            list.push({
                url: url,
                name: Files.name(url),
                ext: ext,
                size: Files.sizeKb(url),
                // для текста показываем символы (по ним видно, влезет ли в
                // chunkChars), для аудио/картинок остаётся размер в КБ
                chars: isText ? String(Files.readText(url)).length : 0,
                state: "",
                error: ""
            })
        }
        win.sourceFiles = list
        srcText.text = ""
        // по умолчанию показываем список файлов; содержимое открывает пользователь
        win.viewIndex = -1
        win.sourceViewIndex = -1
        win.sourceViewText = ""
    }

    // Индекс готового результата по URL входа (-1 — ещё нет).
    function resultIndexByUrl(url) {
        for (let i = 0; i < win.resultFiles.length; ++i)
            if (String(win.resultFiles[i].url) === String(url))
                return i
        return -1
    }

    function removeFile(index) {
        if (index < 0 || index >= win.sourceFiles.length)
            return
        win.cancelTranslation()
        const list = win.sourceFiles.slice()
        const f = list.splice(index, 1)[0]
        win.sourceFiles = list
        // если просматривали этот файл — закрыть, иначе сдвинуть индекс
        if (win.sourceViewIndex === index) {
            win.sourceViewIndex = -1
            win.sourceViewText = ""
        }
        else if (win.sourceViewIndex > index)
            win.sourceViewIndex = win.sourceViewIndex - 1
        // результат этого файла (если был) уходит вместе с ним
        const ri = win.resultIndexByUrl(f.url)
        if (ri >= 0) {
            const res = win.resultFiles.slice()
            res.splice(ri, 1)
            win.resultFiles = res
            if (win.viewIndex === ri)
                win.viewIndex = -1
            else if (win.viewIndex > ri)
                win.viewIndex = win.viewIndex - 1
        }
    }

    function isTextFile(ext) {
        return ext === "txt" || ext === "md" || ext === "markdown"
    }

    function isImageFile(ext) {
        return ["png", "jpg", "jpeg", "webp", "bmp", "gif", "tif", "tiff",
                "heic", "avif", "svg"].indexOf(ext) >= 0
    }

    function isAudioFile(ext) {
        return ["mp3", "wav", "flac", "ogg", "oga", "m4a", "opus", "aac",
                "wma", "aiff"].indexOf(ext) >= 0
    }

    // Тип входа по открытым файлам: картинки (приоритет) → аудио → текст.
    // Без файлов вход всегда текстовый, даже если поле пока пустое.
    function detectInputKind() {
        if (win.sourceFiles.length === 0)
            return "text"
        if (win.sourceFiles.some(f => win.isImageFile(f.ext)))
            return "image"
        if (win.sourceFiles.some(f => win.isAudioFile(f.ext)))
            return "audio"
        return "text"
    }

    readonly property bool allImages: sourceFiles.length > 0
                                      && sourceFiles.every(f => isImageFile(f.ext))

    // Статус входного файла меняем иммутабельно — иначе ListView не обновится.
    // chunkIndex/chunkCount — прогресс перевода частями (0/0 — не разбивался).
    function setSourceState(index, state, error, chunkIndex, chunkCount) {
        if (index < 0 || index >= win.sourceFiles.length)
            return
        const list = win.sourceFiles.slice()
        const f = list[index]
        list[index] = {
            url: f.url, name: f.name, ext: f.ext, size: f.size, chars: f.chars || 0,
            state: state, error: error || "",
            chunkIndex: chunkIndex || 0, chunkCount: chunkCount || 0
        }
        win.sourceFiles = list
    }

    // Добавить/обновить готовый результат по URL (без дубликатов).
    function upsertResult(f, text) {
        const res = win.resultFiles.slice()
        const item = {
            url: f.url, name: f.name, ext: f.ext,
            text: text, chars: text.length, done: true, state: "done"
        }
        const i = win.resultIndexByUrl(f.url)
        if (i >= 0)
            res[i] = item
        else
            res.push(item)
        win.resultFiles = res
    }

    function clearFiles() {
        win.cancelTranslation()
        win.sourceFiles = []
        win.resultFiles = []
        win.viewIndex = -1
        win.sourceViewIndex = -1
        win.sourceViewText = ""
    }

    // «Обработать»: во время перевода кнопка становится «Отменить» — повторное
    // нажатие/Ctrl+Enter отменяет очередь. Иначе: текст — один или несколько
    // запросов по активному профилю; файлы — очередь частей текстовых файлов
    // (картинки/аудио ждут OCR/STT).
    function processAll() {
        if (win.translating) {
            win.cancelTranslation(true)
            return
        }
        if (!win.canProcess)
            return
        if (win.fileMode)
            win.processFiles()
        else
            win.processText()
    }

    function viewResult(index) {
        win.viewIndex = index
    }

    function closeView() {
        win.viewIndex = -1
    }

    // Просмотр исходного текстового файла слева (независимо от просмотра
    // результата справа — можно держать открытыми оба и сравнивать).
    function viewSource(index) {
        if (index < 0 || index >= win.sourceFiles.length)
            return
        if (!win.isTextFile(win.sourceFiles[index].ext))
            return
        win.sourceViewIndex = index
        win.sourceViewText = Files.readText(win.sourceFiles[index].url)
    }

    function closeSourceView() {
        win.sourceViewIndex = -1
        win.sourceViewText = ""
    }

    function pluralFiles(n) {
        return qsTr("%n файл", "", n)
    }

    function formatSize(kb) {
        return kb >= 1024 ? qsTr("%1 МБ").arg((kb / 1024).toFixed(1))
                         : qsTr("%1 КБ").arg(Math.max(1, Math.round(kb)))
    }

    // Подпись входного файла: для текста — число символов (чтобы прикинуть,
    // влезет ли в «Размер части»), для аудио/картинок — размер в КБ.
    function sourceFileMeta(f) {
        if (win.isTextFile(f.ext))
            return qsTr("%n символ", "", f.chars || 0)
        return win.formatSize(f.size)
    }

    // Статус файла в списке результатов: результаты всегда готовые, но функция
    // остаётся общей на случай будущих состояний (OCR/STT).
    function fileStateText(r) {
        switch (r.state) {
        case "done":
            return qsTr("готово · %1 символов").arg(r.chars)
        case "ocr":
            return qsTr("OCR ещё не подключён")
        case "stt":
            return qsTr("расшифровка ещё не подключена")
        case "queued":
            return qsTr("в очереди")
        case "translating":
            return qsTr("Перевод…")
        case "error":
            return qsTr("Ошибка: %1").arg(r.error || "")
        default:
            return ""
        }
    }

    // Статус входного файла в левой панели (state).
    function sourceStateText(f) {
        switch (f.state) {
        case "queued":
            return qsTr("в очереди")
        case "translating":
            if (f.chunkCount > 1)
                return qsTr("Перевод… (%1/%2)").arg(f.chunkIndex).arg(f.chunkCount)
            return qsTr("Перевод…")
        case "done": {
            const i = win.resultIndexByUrl(f.url)
            return i >= 0 ? qsTr("готово · %1 символов").arg(win.resultFiles[i].chars)
                          : qsTr("готово")
        }
        case "error":
            return qsTr("Ошибка: %1").arg(f.error || "")
        case "ocr":
            return qsTr("OCR ещё не подключён")
        case "stt":
            return qsTr("расшифровка ещё не подключена")
        default:
            return ""
        }
    }

    function sourceStateColor(f) {
        switch (f.state) {
        case "translating":
            return th.accent
        case "done":
            return th.ok
        case "error":
            return th.warn
        default:
            return th.faint
        }
    }

    readonly property string saveFilterText: qsTr("Текст (*.txt)")
    readonly property string saveFilterMarkdown: qsTr("Markdown (*.md)")

    function saveText(text, suggestedName) {
        saveDialog.pendingText = text
        const name = String(suggestedName)
        const lower = name.toLowerCase()
        const markdown = lower.endsWith(".md") || lower.endsWith(".markdown")
        saveDialog.pendingSuffix = markdown ? "md" : "txt"
        saveDialog.selectedNameFilter = markdown ? win.saveFilterMarkdown
                                                 : win.saveFilterText
        saveDialog.currentFile = Files.suggestedSaveUrl(name)
        saveDialog.open()
    }

    // Имя для сохранения результата файла: расширение исходника сохраняем для
    // текста/markdown, для остальных (картинки/аудио) результат — .txt.
    function resultSaveName(r) {
        const ext = String(r && r.ext ? r.ext : "").toLowerCase()
        if (ext === "md" || ext === "markdown" || ext === "txt")
            return String(r.name)
        return String(r && r.name ? r.name : qsTr("перевод")) + ".txt"
    }

    function showNotice(text, isError) {
        win.noticeError = isError === true
        win.notice = text
        noticeTimer.restart()
    }

    // Свободное имя в каталоге: при совпадении добавляем « (2)» перед расширением.
    function uniqueChildUrl(dir, fileName) {
        let candidate = Files.childUrl(dir, fileName)
        if (!Files.exists(candidate))
            return candidate
        const dot = fileName.lastIndexOf(".")
        const base = dot > 0 ? fileName.slice(0, dot) : fileName
        const ext = dot > 0 ? fileName.slice(dot) : ""
        for (let n = 2; n < 1000; ++n) {
            candidate = Files.childUrl(dir, base + " (" + n + ")" + ext)
            if (!Files.exists(candidate))
                return candidate
        }
        return candidate
    }

    // «Сохранить все результаты»: выбрать папку и разложить каждый файл отдельно,
    // сохраняя исходные имена/расширения. Общий текстовый файл не делаем.
    function exportResults(dir) {
        if (!dir)
            return
        const items = win.resultFiles.filter(r => r.done)
        if (items.length === 0) {
            win.showNotice(qsTr("Нет готовых результатов для сохранения"), true)
            return
        }
        let saved = 0
        let failed = 0
        for (let i = 0; i < items.length; ++i) {
            const r = items[i]
            const target = win.uniqueChildUrl(dir, win.resultSaveName(r))
            if (Files.writeText(target, r.text))
                ++saved
            else
                ++failed
        }
        if (failed === 0)
            win.showNotice(qsTr("Сохранено файлов: %1").arg(saved), false)
        else if (saved === 0)
            win.showNotice(qsTr("Не удалось сохранить файлы: %1").arg(failed), true)
        else
            win.showNotice(qsTr("Сохранено: %1, ошибок: %2").arg(saved).arg(failed), true)
    }

    // Имя по умолчанию для диалога сохранения: <профиль>_<дата>(<время>).txt,
    // например NPU_2026-11-07(23-22).txt. Недопустимые в имени файла символы
    // и пробелы заменяются на «_».
    function suggestedSaveName() {
        const p = win.activeProfile
        let base = p !== null && p !== undefined ? String(p.name).trim() : ""
        base = base.replace(/[\\/:*?"<>|\u0000-\u001f]+/g, "_")
                   .replace(/\s+/g, "_")
                   .replace(/^_+|_+$/g, "")
        if (base.length === 0)
            base = qsTr("перевод")
        return base + "_" + Qt.formatDateTime(new Date(), "yyyy-MM-dd(HH-mm)") + ".txt"
    }

    // ---------- профили (text.*) ----------
    function textOf(value, fallback) {
        if (value === undefined || value === null)
            return fallback
        const s = String(value)
        return s.length > 0 ? s : fallback
    }

    // Копия text.profiles в нормализованном виде (как в окне настроек):
    // {id,name,providerId,model,to,prompt,timeout,disableReasoning,chunkChars}.
    // Исходного языка в профиле нет — модель определяет его сама. Config.value()
    // не реактивен, поэтому перечитывание привязано к profileRevision.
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
                id: win.textOf(p.id, "t" + i),
                name: win.textOf(p.name, qsTr("Профиль %1").arg(i + 1)),
                providerId: win.textOf(p.providerId, ""),
                model: win.textOf(p.model, ""),
                to: win.textOf(p.to, "ru").toLowerCase(),
                prompt: win.textOf(p.prompt, ""),
                timeout: win.clampTimeout(p.timeout),
                disableReasoning: p.disableReasoning === undefined
                                  || p.disableReasoning === null
                                  ? true : !!p.disableReasoning,
                chunkChars: win.clampChunkChars(p.chunkChars)
            })
        }
        return out
    }

    // Таймаут профиля: 1..3600, дефолт 120 (как в ConfigStore).
    function clampTimeout(value) {
        const n = parseInt(value)
        if (isNaN(n))
            return 120
        return Math.min(3600, Math.max(1, n))
    }

    // Размер части перевода в символах: 0 — не разбивать, иначе 1..1000000,
    // дефолт 6000 (≈4 символа на токен — грубая оценка контекста модели).
    function clampChunkChars(value) {
        if (value === undefined || value === null || value === "")
            return 6000
        const n = parseInt(value)
        if (isNaN(n))
            return 6000
        if (n <= 0)
            return 0
        return Math.min(1000000, n)
    }

    // Лимит части по профилю (без профиля — дефолт 6000).
    function profileChunkChars(profile) {
        if (profile === null || profile === undefined)
            return 6000
        return win.clampChunkChars(profile.chunkChars)
    }

    readonly property var textProfiles: {
        win.profileRevision
        return win.readTextProfiles()
    }

    function textProfileIndexById(id) {
        const list = win.textProfiles
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === String(id))
                return i
        }
        return -1
    }

    // Профили по типу входа. У «Распознавания» и «Диктовки» профилей ещё нет:
    // архитектура готова — сюда придут image.profiles / audio.profiles.
    function profilesForKind(kind) {
        if (kind === "image" || kind === "audio")
            return []
        return win.textProfiles
    }

    // Профиль, который использует главное окно: text.activeId; если он пуст
    // или указывает на удалённый профиль — первый из списка (см. ensureActiveProfile).
    readonly property string activeProfileId: {
        win.profileRevision
        const id = win.textOf(Config.value("text.activeId", ""), "")
        if (win.textProfileIndexById(id) >= 0)
            return id
        return win.textProfiles.length > 0 ? String(win.textProfiles[0].id) : ""
    }

    readonly property var activeProfile: {
        const list = win.textProfiles
        const i = win.textProfileIndexById(win.activeProfileId)
        return i >= 0 ? list[i] : (list.length > 0 ? list[0] : null)
    }

    function activateProfile(id) {
        const target = String(id)
        if (target.length === 0)
            return
        if (String(Config.value("text.activeId", "")) !== target)
            Config.setValue("text.activeId", target)
    }

    // activeId пуст/невалиден — активным считаем первый профиль и записываем его.
    function ensureActiveProfile() {
        if (win.inputKind !== "text" || win.textProfiles.length === 0)
            return
        const id = win.textOf(Config.value("text.activeId", ""), "")
        if (win.textProfileIndexById(id) < 0)
            Config.setValue("text.activeId", String(win.textProfiles[0].id))
    }

    // ---------- провайдеры (для перевода) ----------
    // Копия providers.profiles в нормализованном виде (как в окне настроек).
    // Config.value() не реактивен: список читается только в момент запроса.
    function readProviderProfiles() {
        const raw = Config.value("providers.profiles", [])
        const out = []
        if (!raw || raw.length === undefined)
            return out
        for (let i = 0; i < raw.length; ++i) {
            const p = raw[i]
            if (!p)
                continue
            out.push({
                id: win.textOf(p.id, "p" + i),
                name: win.textOf(p.name, qsTr("Провайдер %1").arg(i + 1)),
                type: win.textOf(p.type, "custom"),
                url: win.textOf(p.url, ""),
                timeout: parseInt(p.timeout) || 60,
                model: win.textOf(p.model, "")
            })
        }
        return out
    }

    function providerById(id) {
        const list = win.readProviderProfiles()
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === String(id))
                return list[i]
        }
        return null
    }

    // Переводчики формируют запрос сами: модель и промпт им не нужны.
    function isTranslatorType(type) {
        return type === "libretranslate" || type === "lingva"
    }

    // Пустая строка — можно переводить; иначе текст понятной ошибки.
    function translateReadiness(profile) {
        if (profile === null || profile === undefined)
            return qsTr("Не выбран профиль")
        const provider = win.providerById(profile.providerId)
        if (provider === null)
            return qsTr("Провайдер не найден")
        if (provider.type === "piper" || provider.type === "edge-tts"
                || provider.type === "whispercpp")
            return qsTr("Этот провайдер не переводит текст")
        if (String(provider.url).trim().length === 0)
            return qsTr("Не задан URL провайдера")
        if (!win.isTranslatorType(provider.type)) {
            const model = String(win.textOf(profile.model, "")).trim().length > 0
                        ? String(profile.model).trim() : String(provider.model).trim()
            if (model.length === 0)
                return qsTr("Не выбрана модель — откройте вкладку „Текст“")
        }
        return ""
    }

    // ---------- перевод ----------
    // Один запрос через Translator; модель — из профиля, иначе из провайдера.
    function startTranslationRequest(profile, provider, prompt, text) {
        const model = String(win.textOf(profile.model, "")).trim().length > 0
                    ? String(profile.model).trim() : String(win.textOf(provider.model, "")).trim()
        win.pendingRequestId = Translator.translate(
                    provider.id, provider.type, provider.url, model,
                    prompt, text, String(win.textOf(profile.to, "ru")).toLowerCase(),
                    profile.disableReasoning !== false, profile.timeout)
        return win.pendingRequestId.length > 0
    }

    // Сброс перевода: при закрытии/смене файлов чужой finished не должен
    // попасть в новый результат. showHint === true (кнопка «Отменить») —
    // placeholder правого поля на пару секунд показывает «Перевод отменён».
    function cancelTranslation(showHint) {
        const wasTranslating = win.translating
        if (win.pendingRequestId.length > 0)
            Translator.abort(win.pendingRequestId)
        win.pendingRequestId = ""
        win.fileQueue = []
        win.activeFileIndex = -1
        win.activeChunk = null
        win.chunkParts = {}
        win.textChunkIndex = 0
        win.textChunkCount = 0
        win.translating = false
        win.resetTransientStates()
        if (showHint === true && wasTranslating) {
            win.cancelHint = true
            cancelHintTimer.restart()
        }
    }

    // Отмена оставляет файлы в «в очереди»/«Перевод…» навсегда — снимаем
    // промежуточные статусы (готово/ошибка/OCR/STT не трогаем).
    function resetTransientStates() {
        let changed = false
        const list = win.sourceFiles.slice()
        for (let i = 0; i < list.length; ++i) {
            const f = list[i]
            if (f.state === "queued" || f.state === "translating") {
                list[i] = {
                    url: f.url, name: f.name, ext: f.ext, size: f.size, chars: f.chars || 0,
                    state: "", error: ""
                }
                changed = true
            }
        }
        if (changed)
            win.sourceFiles = list
    }

    // «Очистить» в панели результата: текст — просто поле; файлы — удаляем
    // готовые результаты и сбрасываем статусы входа, оставляя сами файлы.
    function clearResults() {
        win.cancelTranslation()
        if (!win.fileMode) {
            dstText.text = ""
            return
        }
        const list = win.sourceFiles.slice()
        for (let i = 0; i < list.length; ++i) {
            const f = list[i]
            list[i] = {
                url: f.url, name: f.name, ext: f.ext, size: f.size, chars: f.chars || 0,
                state: "", error: ""
            }
        }
        win.sourceFiles = list
        win.resultFiles = []
        win.viewIndex = -1
    }

    // ---------- разбиение текста на части ----------
    // Часть — объект {text, tail}: text без завершающих пробелов/переводов
    // строк (его и отправляем в перевод), tail — исходные пробельные символы
    // после неё. Склейка text + tail восстанавливает исходник байт в байт,
    // поэтому абзацы, одиночные переводы строк и отступы не теряются.
    function isChunkSpace(ch) {
        return ch === " " || ch === "\t" || ch === "\n" || ch === "\r"
                || ch === "\f" || ch === "\v"
    }

    function isSentencePunct(ch) {
        return ch === "." || ch === "!" || ch === "?" || ch === "…"
                || ch === "。" || ch === "！" || ch === "？"
    }

    // Маркер ограждения Markdown-кода (``` / ~~~) в начале строки i: до трёх
    // пробелов, затем не меньше трёх одинаковых символов. null — не ограждение.
    function chunkFenceMarker(text, i) {
        let j = i
        while (j < text.length && j - i < 4 && text[j] === " ")
            ++j
        if (j - i > 3)
            return null
        const ch = text[j]
        if (ch !== "`" && ch !== "~")
            return null
        let k = j
        while (k < text.length && text[k] === ch)
            ++k
        if (k - j < 3)
            return null
        return { ch: ch, len: k - j, body: k }
    }

    // Индекс после строки закрытия блока (включая её \n); -1 — блок не закрыт.
    function chunkFenceClose(text, from, ch, len) {
        let i = from
        while (i < text.length) {
            let j = i
            while (j < text.length && j - i < 4 && text[j] === " ")
                ++j
            if (j - i <= 3 && text[j] === ch) {
                let k = j
                while (k < text.length && text[k] === ch)
                    ++k
                if (k - j >= len) {
                    let r = k
                    while (r < text.length && (text[r] === " " || text[r] === "\t"
                                               || text[r] === "\r"))
                        ++r
                    if (r >= text.length || text[r] === "\n")
                        return r < text.length ? r + 1 : r
                }
            }
            const nl = text.indexOf("\n", i)
            if (nl < 0)
                break
            i = nl + 1
        }
        return -1
    }

    // Диапазоны {start, end} блоков кода; end — после закрывающей строки
    // (у незакрытого блока — конец текста). Один проход по строкам.
    function chunkFenceSpans(text) {
        const spans = []
        let i = 0
        while (i < text.length) {
            const marker = win.chunkFenceMarker(text, i)
            if (marker === null) {
                const nl = text.indexOf("\n", i)
                if (nl < 0)
                    break
                i = nl + 1
                continue
            }
            let close = win.chunkFenceClose(text, marker.body, marker.ch, marker.len)
            if (close < 0)
                close = text.length
            spans.push({ start: i, end: close })
            i = close
        }
        return spans
    }

    // Разрез попадает внутрь блока кода? Края блока (start/end) — можно.
    // Бинарный поиск: spans отсортированы по start.
    function chunkCutInFence(spans, cut) {
        let lo = 0
        let hi = spans.length - 1
        while (lo <= hi) {
            const mid = (lo + hi) >> 1
            if (spans[mid].start < cut)
                lo = mid + 1
            else
                hi = mid - 1
        }
        return hi >= 0 && cut < spans[hi].end
    }

    // Часть {text, tail} для диапазона s[from, end): хвостовые пробелы уходят
    // в tail (и захватывают весь следующий пробельный прогон).
    function chunkPart(s, from, end) {
        let textEnd = end
        while (textEnd > from && win.isChunkSpace(s[textEnd - 1]))
            --textEnd
        let tailEnd = textEnd
        while (tailEnd < s.length && win.isChunkSpace(s[tailEnd]))
            ++tailEnd
        return { text: s.slice(from, textEnd), tail: s.slice(textEnd, tailEnd) }
    }

    // Последняя граница в (from, we]: абзац (\n\n), иначе строка (\n), иначе
    // конец предложения, иначе любой пробел. from — минимальный конец части,
    // поэтому крошечных кусков не бывает. -1 — границы нет.
    function chunkBoundary(text, from, we, spans) {
        let line = -1
        let sent = -1
        let space = -1
        const limit = Math.min(we, text.length)
        for (let cut = limit; cut > from && cut > 0; --cut) {
            if (win.chunkCutInFence(spans, cut))
                continue
            const prev = text[cut - 1]
            if (cut >= 2 && prev === "\n" && text[cut - 2] === "\n")
                return cut
            if (line < 0 && prev === "\n")
                line = cut
            if (sent < 0 && cut < text.length && win.isSentencePunct(prev)
                    && win.isChunkSpace(text[cut]))
                sent = cut
            if (space < 0 && win.isChunkSpace(prev))
                space = cut
        }
        if (line >= 0)
            return line
        if (sent >= 0)
            return sent
        return space
    }

    // Ближайшая граница после we (не дальше hardEnd): пробел/перевод строки
    // или конец текста. Нужна для гигантских токенов/URL — дотягиваем до
    // пробела в пределах +25 % лимита вместо жёсткого разреза.
    function chunkBoundaryAhead(text, we, hardEnd, spans) {
        const stop = Math.min(hardEnd, text.length)
        for (let cut = we; cut <= stop; ++cut) {
            if (cut === text.length)
                return cut
            if (win.chunkCutInFence(spans, cut))
                continue
            if (win.isChunkSpace(text[cut - 1]))
                return cut
        }
        return -1
    }

    // Разрез внутри блока кода длиннее лимита: сначала по переводам строк,
    // затем по пробелам (слово не рвём): после minFill, иначе ближайший.
    function chunkInsideFenceCut(text, pos, we, minFill) {
        const limit = Math.min(we, text.length)
        for (let pass = 0; pass < 2; ++pass) {
            const from = pass === 0 ? pos + minFill : pos
            for (let cut = limit; cut > from; --cut) {
                if (text[cut - 1] === "\n")
                    return cut
            }
        }
        for (let pass = 0; pass < 2; ++pass) {
            const from = pass === 0 ? pos + minFill : pos
            for (let cut = limit; cut > from; --cut) {
                if (win.isChunkSpace(text[cut - 1]))
                    return cut
            }
        }
        return limit
    }

    // Разбиение текста на части не длиннее limit символов. Возвращает массив
    // {text, tail}; пустые части не создаются; [] — пустой/пробельный текст;
    // null — частей больше 1000 (слишком большой текст). limit <= 0 — одна
    // часть. Блоки ``` / ~~~ не разрезаются, если влезают в лимит; блок
    // длиннее лимита режется по строкам/пробелам.
    function chunkText(text, limit) {
        const s = String(text)
        const max = parseInt(limit)
        if (isNaN(max) || max <= 0) {
            const whole = win.chunkPart(s, 0, s.length)
            return whole.text.length > 0 ? [whole] : []
        }
        const out = []
        if (s.length === 0)
            return out
        const spans = win.chunkFenceSpans(s)
        const minFill = Math.floor(max * 0.4)
        const hardMax = Math.max(max + 1, Math.floor(max * 1.25))
        let pos = 0
        while (pos < s.length) {
            if (out.length >= 1000)
                return null
            if (s.length - pos <= max) {
                const last = win.chunkPart(s, pos, s.length)
                if (last.text.length > 0)
                    out.push(last)
                break
            }
            // Ближайший блок кода: на позиции (inside) или впереди (ahead).
            let span = null
            for (let i = 0; i < spans.length; ++i) {
                if (spans[i].end <= pos)
                    continue
                span = spans[i]
                break
            }
            let inside = span !== null && span.start <= pos
            const blockLen = span !== null ? span.end - span.start : 0
            if (!inside && span !== null && span.start === pos && blockLen > max)
                inside = true
            let we = pos + max
            let capped = false
            if (!inside && span !== null && span.start > pos && span.start < we) {
                // Блок не влезает в текущую часть — переносим целиком дальше.
                if (span.end - pos > max) {
                    we = span.start
                    capped = true
                }
            }
            let cut = -1
            if (inside) {
                cut = win.chunkInsideFenceCut(s, pos, we, minFill)
            } else {
                cut = win.chunkBoundary(s, pos + minFill, we, spans)
                if (cut < 0 && capped && span !== null && span.start > pos)
                    cut = span.start
                if (cut < 0) {
                    const hardEnd = Math.min(s.length, pos + hardMax)
                    cut = win.chunkBoundaryAhead(s, we, hardEnd, spans)
                }
                if (cut < 0)
                    cut = we
            }
            const part = win.chunkPart(s, pos, cut)
            if (part.text.length > 0)
                out.push(part)
            const next = pos + part.text.length + part.tail.length
            pos = next > pos ? next : Math.min(s.length, pos + 1)
        }
        return out
    }

    // Накопление переведённых частей: {text, tail} на каждую часть, объект
    // заменяем целиком (иммутабельно). tail — исходный разделитель после
    // части, вставляется при склейке как есть.
    function appendChunkPart(key, text, tail) {
        const parts = {}
        const old = win.chunkParts || {}
        for (const k in old)
            parts[k] = old[k]
        parts[key] = (old[key] || []).concat([{
            text: String(text),
            tail: tail === undefined || tail === null ? "" : String(tail)
        }])
        win.chunkParts = parts
    }

    // Склейка переведённых частей: разделители исходника (tail) на месте.
    function joinChunkParts(parts) {
        let out = ""
        const list = parts || []
        for (let i = 0; i < list.length; ++i)
            out += list[i].text + list[i].tail
        return out
    }

    function dropChunkParts(key) {
        const parts = {}
        const old = win.chunkParts || {}
        for (const k in old)
            if (k !== key)
                parts[k] = old[k]
        win.chunkParts = parts
    }

    // Убрать из очереди оставшиеся части файла (ошибка/отмена).
    function dropChunks(fileIndex) {
        const rest = []
        for (let i = 0; i < win.fileQueue.length; ++i)
            if (win.fileQueue[i].fileIndex !== fileIndex)
                rest.push(win.fileQueue[i])
        win.fileQueue = rest
    }

    function processText() {
        const profile = win.activeProfile
        const problem = win.translateReadiness(profile)
        if (problem.length > 0) {
            dstText.text = qsTr("Ошибка: %1").arg(problem)
            return
        }
        const chunks = win.chunkText(srcText.text, win.profileChunkChars(profile))
        if (chunks === null) {
            dstText.text = qsTr("Ошибка: %1")
                    .arg(qsTr("текст слишком большой — увеличьте размер части"))
            return
        }
        dstText.text = ""
        win.cancelHint = false
        win.chunkParts = {}
        win.activeChunk = null
        if (chunks.length === 0) {
            // пустой/пробельный текст: переводить нечего
            win.translating = false
            win.textChunkIndex = 0
            win.textChunkCount = 0
            return
        }
        win.fileQueue = chunks.map(function (c, i) {
            return { fileIndex: -1, chunkIndex: i + 1, chunkCount: chunks.length,
                     text: c.text, tail: c.tail }
        })
        win.textChunkIndex = 0
        win.textChunkCount = chunks.length
        win.translating = true
        win.pendingRequestId = ""
        win.startNextChunk()
    }

    // Очередь частей файлов: один запрос за раз. Части одного файла идут
    // подряд, результат создаётся только после последней; статусы — во
    // входном списке («Перевод… (2/5)»). Картинки и аудио сразу получают ocr/stt.
    function processFiles() {
        win.cancelTranslation()
        const queue = []
        const limit = win.profileChunkChars(win.activeProfile)
        for (let i = 0; i < win.sourceFiles.length; ++i) {
            const f = win.sourceFiles[i]
            if (win.isTextFile(f.ext)) {
                const text = Files.readText(f.url)
                if (String(text).trim().length === 0) {
                    // пустой файл: результат готов сразу, запрос не нужен
                    win.upsertResult(f, "")
                    win.setSourceState(i, "done", "")
                    continue
                }
                const chunks = win.chunkText(text, limit)
                if (chunks === null) {
                    win.setSourceState(i, "error", qsTr("слишком большой текст"))
                    continue
                }
                for (let c = 0; c < chunks.length; ++c) {
                    queue.push({
                        fileIndex: i,
                        chunkIndex: c + 1,
                        chunkCount: chunks.length,
                        text: chunks[c].text,
                        tail: chunks[c].tail
                    })
                }
            } else if (win.isImageFile(f.ext)) {
                win.setSourceState(i, "ocr", "")
            } else if (win.isAudioFile(f.ext)) {
                win.setSourceState(i, "stt", "")
            }
        }
        if (queue.length === 0)
            return

        const profile = win.activeProfile
        const problem = win.translateReadiness(profile)
        if (problem.length > 0) {
            const marked = {}
            for (let i = 0; i < queue.length; ++i) {
                const index = queue[i].fileIndex
                if (marked[index] === true)
                    continue
                marked[index] = true
                win.setSourceState(index, "error", problem)
            }
            return
        }

        const queued = {}
        for (let i = 0; i < queue.length; ++i) {
            const index = queue[i].fileIndex
            if (queued[index] === true)
                continue
            queued[index] = true
            win.setSourceState(index, "queued", "")
        }
        win.fileQueue = queue
        win.chunkParts = {}
        win.activeChunk = null
        win.translating = true
        win.startNextChunk()
    }

    function startNextChunk() {
        if (win.pendingRequestId.length > 0)
            return
        if (!win.translating) {
            win.fileQueue = []
            win.activeChunk = null
            return
        }
        if (win.fileQueue.length === 0) {
            win.finishQueue()
            return
        }

        const item = win.fileQueue[0]
        win.fileQueue = win.fileQueue.slice(1)

        const profile = win.activeProfile
        const problem = win.translateReadiness(profile)
        if (problem.length > 0) {
            win.failChunk(item, problem)
            return
        }

        const provider = win.providerById(profile.providerId)
        win.activeChunk = item
        if (item.fileIndex >= 0) {
            win.activeFileIndex = item.fileIndex
            win.setSourceState(item.fileIndex, "translating", "",
                               item.chunkIndex, item.chunkCount)
        } else {
            win.textChunkIndex = item.chunkIndex
            win.textChunkCount = item.chunkCount
        }

        if (!win.startTranslationRequest(profile, provider,
                                         win.renderPrompt(item.text, profile), item.text)) {
            win.failChunk(item, qsTr("не удалось создать запрос"))
        }
    }

    // Все части обработаны (или очередь опустела после ошибок).
    function finishQueue() {
        win.translating = false
        win.activeFileIndex = -1
        win.activeChunk = null
        win.fileQueue = []
        win.chunkParts = {}
        win.textChunkIndex = 0
        win.textChunkCount = 0
    }

    // Ошибка части: файл → error, его оставшиеся части пропускаются, очередь
    // продолжается; текст → ошибка в поле результата и остановка.
    function failChunk(item, error) {
        win.activeChunk = null
        win.pendingRequestId = ""
        if (item !== null && item !== undefined && item.fileIndex >= 0) {
            win.dropChunks(item.fileIndex)
            win.dropChunkParts(String(item.fileIndex))
            win.activeFileIndex = -1
            win.setSourceState(item.fileIndex, "error", error)
            win.startNextChunk()
            return
        }
        win.translating = false
        win.fileQueue = []
        win.chunkParts = {}
        win.textChunkIndex = 0
        win.textChunkCount = 0
        dstText.text = qsTr("Ошибка: %1").arg(error)
    }

    // Успех части: копим {text, tail}; после последней — результат файла
    // (склейка с исходными разделителями) или текст в правом поле.
    function finishChunk(ok, text, error) {
        const item = win.activeChunk
        win.activeChunk = null
        if (item === null || item === undefined)
            return
        if (!ok) {
            win.failChunk(item, error)
            return
        }
        const key = item.fileIndex >= 0 ? String(item.fileIndex) : "text"
        win.appendChunkPart(key, text, item.tail)
        if (item.chunkIndex < item.chunkCount) {
            win.startNextChunk()
            return
        }
        const joined = win.joinChunkParts(win.chunkParts[key])
        win.dropChunkParts(key)
        if (item.fileIndex >= 0) {
            win.activeFileIndex = -1
            if (item.fileIndex < win.sourceFiles.length) {
                const f = win.sourceFiles[item.fileIndex]
                win.upsertResult(f, joined)
                win.setSourceState(item.fileIndex, "done", "")
            }
            win.startNextChunk()
            return
        }
        win.translating = false
        win.fileQueue = []
        win.chunkParts = {}
        win.textChunkIndex = 0
        win.textChunkCount = 0
        dstText.text = joined
    }

    function onTranslationFinished(requestId, ok, text, error) {
        if (requestId !== win.pendingRequestId)
            return
        win.pendingRequestId = ""
        win.finishChunk(ok, text, error)
    }

    // ---------- язык результата ----------
    // Нативные названия языков (как в списках переводчиков) + код.
    readonly property var languageTable: [
        { code: "ru", name: "Русский" },
        { code: "en", name: "English" },
        { code: "de", name: "Deutsch" },
        { code: "fr", name: "Français" },
        { code: "es", name: "Español" },
        { code: "it", name: "Italiano" },
        { code: "pl", name: "Polski" },
        { code: "uk", name: "Українська" },
        { code: "tr", name: "Türkçe" },
        { code: "zh", name: "中文" },
        { code: "ja", name: "日本語" },
        { code: "ko", name: "한국어" },
        { code: "ar", name: "العربية" },
        { code: "pt", name: "Português" },
        { code: "cs", name: "Čeština" },
        { code: "nl", name: "Nederlands" },
        { code: "sv", name: "Svenska" }
    ]

    // Дефолтный промпт — ключ text.defaultPrompt (дефолт задан в C++).
    // Запасная строка совпадает с C++ — на случай пустой/битой базы.
    readonly property string defaultPromptFallback: "You are a professional source text to {target_lang} ({target_code}) translator. Your goal is to accurately convey the meaning and nuances of the original text while adhering to {target_lang} grammar, vocabulary, and cultural sensitivities.\nProduce only the {target_lang} translation, without any additional explanations or commentary. Please translate the following source text into {target_lang}:\n\n\n{text}"

    readonly property string defaultPrompt: {
        win.profileRevision
        return win.textOf(Config.value("text.defaultPrompt", ""), win.defaultPromptFallback)
    }

    // Нативное название языка по коду из languageTable; код вне списка —
    // верхним регистром (как в LangSelector), пустой код — пустая строка.
    function languageName(code) {
        if (code === undefined || code === null)
            return ""
        const wanted = String(code).toLowerCase()
        for (let i = 0; i < win.languageTable.length; ++i) {
            if (win.languageTable[i].code === wanted)
                return win.languageTable[i].name
        }
        return wanted.length > 0 ? wanted.toUpperCase() : ""
    }

    // Готовый промпт перевода для активного (или переданного) профиля:
    // {target_lang} — нативное название, {target_code} — код, {text} — исходный
    // текст. Неизвестные плейсхолдеры остаются как есть. Пока не вызывается из
    // «Обработать» — здесь будет HTTP-перевод по активному профилю.
    function renderPrompt(text, profile) {
        const p = profile !== undefined ? profile : win.activeProfile
        const hasProfile = p !== null && p !== undefined
        const template = hasProfile ? win.textOf(p.prompt, win.defaultPrompt) : win.defaultPrompt
        const code = hasProfile ? win.textOf(p.to, "ru").toLowerCase() : "ru"
        const values = {
            target_lang: win.languageName(code),
            target_code: code,
            text: String(text)
        }
        const rendered = template.replace(/\{([a-zA-Z_][a-zA-Z0-9_]*)\}/g, function (match, name) {
            return Object.prototype.hasOwnProperty.call(values, name) ? values[name] : match
        })
        // Как в crow-translate: если в шаблоне нет {text}, текст дописывается в конец.
        return template.indexOf("{text}") >= 0 ? rendered : rendered + "\n\n\n" + String(text)
    }

    // код языка — всегда нижним регистром (как в text.profiles)
    readonly property string resultLanguageCode: win.activeProfile !== null
                                                ? String(win.activeProfile.to).toLowerCase() : ""

    // Профиль может хранить код вне списка — добавляем его первым, чтобы
    // значение не терялось ни в подписи, ни в списке.
    readonly property var resultLanguages: {
        const list = win.languageTable.slice()
        const code = String(win.resultLanguageCode).toLowerCase()
        if (code.length === 0 || list.some(item => item.code === code))
            return list
        return [{ code: code, name: code.toUpperCase() }].concat(list)
    }

    readonly property bool showResultLanguage: win.inputKind === "text"
                                               && win.activeProfile !== null

    // Выбор языка записывает to активного профиля (нижним регистром).
    function setResultLanguage(code) {
        const target = String(code).toLowerCase()
        if (target.length === 0)
            return
        const id = win.activeProfileId
        if (id.length === 0)
            return
        const list = win.readTextProfiles()
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== id)
                continue
            if (String(list[i].to) === target)
                return
            list[i].to = target
            Config.setValue("text.profiles", list)
            return
        }
    }

    Connections {
        target: Config
        function onChanged(key) {
            if (key.indexOf("text.") === 0) {
                win.profileRevision++
                win.ensureActiveProfile()
            } else if (key === "ui.theme") {
                win.applyTheme()
            }
        }
    }

    Connections {
        target: Translator
        function onFinished(requestId, ok, text, error) {
            win.onTranslationFinished(requestId, ok, text, error)
        }
    }

    // Окно настроек создаём отдельно (createObject(null)), чтобы оно не было
    // дочерним к главному: иначе из трея его не открыть, пока главное скрыто.
    property var settingsWindow: null

    // Из C++ (трей) вызывается именно openSettings() без аргументов: у
    // QMetaObject::invokeMethod сигнатура должна совпадать. Dev-флаг
    // --settings-section использует openSettingsAt(section).
    function openSettings() {
        openSettingsAt()
    }

    function openSettingsAt(sectionIndex) {
        if (settingsWindow === null) {
            const component = Qt.createComponent("SettingsWindow.qml")
            if (component.status !== Component.Ready) {
                console.log("SettingsWindow:", component.errorString())
                return
            }
            settingsWindow = component.createObject(null)
        }
        // --settings-section N (dev): сразу открыть нужный раздел
        if (sectionIndex !== undefined && settingsWindow.section !== undefined)
            settingsWindow.section = parseInt(sectionIndex)
        settingsWindow.show()
    }

    // Тема: "system" — по палитре системы, иначе явно тёмная/светлая.
    function applyTheme() {
        const mode = Config.value("ui.theme", "system")
        win.light = mode === "light" ? true
                                    : (mode === "dark" ? false : !Config.systemDark)
    }

    function toggleTheme() {
        win.light = !win.light
        Config.setValue("ui.theme", win.light ? "light" : "dark")
    }

    Shortcut { sequences: ["Ctrl+T"]; onActivated: win.toggleTheme() }
    Shortcut { sequences: ["Ctrl+,"]; onActivated: win.openSettings() }
    Shortcut { sequences: ["Ctrl+Return", "Ctrl+Enter"]; onActivated: win.processAll() }

    // ---------- диалоги ----------
    FileDialog {
        id: openDialog
        title: qsTr("Файлы для обработки")
        fileMode: FileDialog.OpenFiles
        nameFilters: [
            qsTr("Все поддерживаемые (*.wav *.mp3 *.flac *.ogg *.m4a *.opus *.aac *.txt *.md *.png *.jpg *.jpeg *.webp *.bmp *.gif *.tif *.tiff *.avif)"),
            qsTr("Аудио (*.wav *.mp3 *.flac *.ogg *.m4a *.opus *.aac)"),
            qsTr("Текст (*.txt *.md)"),
            qsTr("Картинки (*.png *.jpg *.jpeg *.webp *.bmp *.gif *.tif *.tiff *.avif)"),
            qsTr("Все файлы (*)")
        ]
        onAccepted: win.addFiles(selectedFiles)
    }

    FileDialog {
        id: saveDialog
        title: qsTr("Сохранить результат")
        fileMode: FileDialog.SaveFile
        defaultSuffix: saveDialog.pendingSuffix
        nameFilters: [win.saveFilterText, win.saveFilterMarkdown]
        property string pendingText: ""
        property string pendingSuffix: "txt"

        onAccepted: {
            if (saveDialog.pendingText.length > 0)
                Files.writeText(selectedFile, saveDialog.pendingText)
        }
    }

    // «Сохранить все результаты»: выбираем папку, каждый файл пишется отдельно
    // (имя и расширение исходника; конфликты — с суффиксом « (2)»).
    FolderDialog {
        id: exportDialog
        title: qsTr("Куда сохранить результаты")
        onAccepted: win.exportResults(selectedFolder)
    }

    Timer {
        id: noticeTimer
        interval: 6000
        repeat: false
        onTriggered: win.notice = ""
    }

    // «Перевод отменён» в placeholder правого поля — на пару секунд.
    Timer {
        id: cancelHintTimer
        interval: 2500
        repeat: false
        onTriggered: win.cancelHint = false
    }

    // Кнопка панели действий: иконка из системной темы + подсказка.
    // Цвета передаются снаружи: inline-компонент не видит id из окна.
    component PaneAction: ToolButton {
        property string iconName: ""
        property string tip: ""
        property color hoverColor: "transparent"
        property color iconColor: "transparent"
        property bool enabledAction: true

        icon.name: iconName
        icon.color: enabledAction ? iconColor : "#4c5566"
        icon.width: 17
        icon.height: 17
        display: AbstractButton.IconOnly
        implicitWidth: 32
        implicitHeight: 30
        padding: 0
        enabled: enabledAction
        background: Rectangle {
            radius: 8
            color: parent.hovered ? parent.hoverColor : "transparent"
        }
        ToolTip.visible: hovered
        ToolTip.delay: 450
        ToolTip.text: tip
    }

    // Строка файла в списке входа
    component FileRow: Rectangle {
        id: fileRow
        property string fileName: ""
        property string fileExt: ""
        property string fileMeta: ""
        property string fileStatus: ""
        property color statusColor: th.faint
        property bool removable: true
        property bool previewable: false
        signal removeRequested()
        signal viewRequested()

        height: 46
        radius: 10
        color: hover.hovered ? th.panel2 : "transparent"

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 8
            spacing: 10

            Rectangle {
                width: 34
                height: 24
                radius: 6
                color: th.panel2
                border.color: th.line
                Text {
                    anchors.centerIn: parent
                    text: fileRow.fileExt.toUpperCase().slice(0, 4)
                    color: th.faint
                    font.pixelSize: 9
                    font.bold: true
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Text {
                    Layout.fillWidth: true
                    text: fileRow.fileName
                    color: th.text
                    font.pixelSize: 13
                    elide: Text.ElideMiddle
                }
                RowLayout {
                    spacing: 6
                    Text {
                        text: fileRow.fileMeta
                        color: th.faint
                        font.pixelSize: 10
                    }
                    Text {
                        visible: fileRow.fileStatus.length > 0
                        Layout.fillWidth: true
                        text: fileRow.fileStatus
                        color: fileRow.statusColor
                        font.pixelSize: 10
                        elide: Text.ElideRight
                    }
                }
            }

            PaneAction {
                iconName: "document-preview"
                tip: qsTr("Просмотреть содержимое")
                visible: fileRow.previewable
                hoverColor: th.panel2
                iconColor: th.faint
                onClicked: fileRow.viewRequested()
            }

            PaneAction {
                iconName: "edit-delete"
                tip: qsTr("Убрать файл")
                visible: fileRow.removable
                hoverColor: th.panel2
                iconColor: th.faint
                onClicked: fileRow.removeRequested()
            }
        }

        HoverHandler { id: hover }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // ---------- шапка ----------
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 52
            color: "transparent"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 20
                anchors.rightMargin: 14
                spacing: 10

                Text {
                    text: "FlexiTranslate"
                    color: th.text
                    font.pixelSize: 14
                    font.bold: true
                }

                Text {
                    visible: win.fileMode
                    text: win.pluralFiles(win.sourceFiles.length)
                    color: th.faint
                    font.pixelSize: 11
                }

                Text {
                    visible: win.notice.length > 0
                    text: win.notice
                    color: win.noticeError ? th.warn : th.ok
                    font.pixelSize: 11
                    elide: Text.ElideRight
                    Layout.maximumWidth: 320
                }

                Item { Layout.fillWidth: true }

                ToolButton {
                    id: settingsBtn
                    icon.name: "configure"
                    icon.color: th.dim
                    icon.width: 17
                    icon.height: 17
                    display: AbstractButton.IconOnly
                    implicitWidth: 34
                    implicitHeight: 34
                    background: Rectangle {
                        radius: 9
                        color: settingsBtn.hovered ? th.panel2 : "transparent"
                    }
                    onClicked: win.openSettings()
                    ToolTip.visible: hovered
                    ToolTip.delay: 400
                    ToolTip.text: qsTr("Настройки (Ctrl+,)")
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                anchors.bottom: parent.bottom
                color: th.line
            }
        }

        // ---------- профили текущего типа входа + «Обработать» ----------
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 56
            Layout.leftMargin: 20
            Layout.rightMargin: 20

            RowLayout {
                anchors.fill: parent
                spacing: 8

                // Профили входа. Текстовые — из text.profiles (клик делает профиль
                // активным, «✓» — тот, что использует «Обработать»). Для картинок
                // и аудио профилей пока нет — неброская подсказка.
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 38

                    ProfileBar {
                        id: mainProfileBar
                        anchors.fill: parent
                        theme: th
                        visible: win.hasProfilesForInput
                        items: win.inputProfiles
                        currentId: win.activeProfileId
                        activeMarkId: win.activeProfileId
                        idRole: "id"
                        labelRole: "name"
                        onActivated: (id) => win.activateProfile(id)
                    }

                    Text {
                        anchors.fill: parent
                        visible: !win.hasProfilesForInput
                        verticalAlignment: Text.AlignVCenter
                        text: win.inputKind === "text"
                              ? qsTr("Добавьте профиль во вкладке „Текст“")
                              : qsTr("Профили для этого типа входа ещё не настроены")
                        color: th.faint
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }
                }

                // главное действие — всегда справа; во время перевода это «Отменить»
                Rectangle {
                    id: processBtn
                    readonly property bool cancelMode: win.translating
                    implicitWidth: processLabel.implicitWidth + 34
                    Layout.preferredHeight: 38
                    radius: 10
                    color: cancelMode
                           ? (processHover.hovered ? Qt.lighter(th.panel2, 1.18) : th.panel2)
                           : (!win.canProcess ? th.panel2
                                              : (processHover.hovered ? Qt.lighter(th.accent, 1.12)
                                                                      : th.accent))
                    border.color: cancelMode ? th.warn
                                             : (!win.canProcess ? th.line : "transparent")

                    Text {
                        id: processLabel
                        anchors.centerIn: parent
                        text: processBtn.cancelMode ? qsTr("Отменить") : qsTr("Обработать")
                        color: processBtn.cancelMode ? th.warn
                                                     : (win.canProcess ? "#ffffff" : th.faint)
                        font.pixelSize: 13
                        font.bold: true
                    }

                    HoverHandler { id: processHover }

                    MouseArea {
                        anchors.fill: parent
                        enabled: win.translating || win.canProcess
                        cursorShape: (win.translating || win.canProcess) ? Qt.PointingHandCursor
                                                                        : Qt.ArrowCursor
                        onClicked: win.processAll()
                    }

                    ToolTip.visible: processHover.hovered
                    ToolTip.delay: 500
                    ToolTip.text: win.translating ? qsTr("Отменить перевод (Ctrl+Enter)")
                                  : (win.canProcess ? qsTr("Обработать (Ctrl+Enter)")
                                                    : qsTr("Нечего обрабатывать"))
                }
            }
        }

        // ---------- два поля ----------
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.bottomMargin: 18
            spacing: 12

            // ---- источник ----
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 16
                color: th.panel
                border.color: th.line
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    // панель: микрофон и открытие файла слева, буфер справа
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 42
                        color: "transparent"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 4

                            PaneAction {
                                visible: win.sourceViewIndex >= 0
                                iconName: "go-previous"
                                tip: qsTr("Назад к списку файлов")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                onClicked: win.closeSourceView()
                            }

                            Text {
                                visible: win.sourceViewIndex >= 0
                                Layout.fillWidth: true
                                Layout.leftMargin: 6
                                text: win.sourceViewIndex >= 0 && win.sourceFiles[win.sourceViewIndex]
                                      ? win.sourceFiles[win.sourceViewIndex].name : ""
                                color: th.dim
                                font.pixelSize: 12
                                elide: Text.ElideMiddle
                            }

                            PaneAction {
                                visible: win.sourceViewIndex < 0
                                iconName: "audio-input-microphone"
                                tip: qsTr("Диктовать текст")
                                hoverColor: th.panel2
                                iconColor: th.dim
                            }

                            PaneAction {
                                visible: win.sourceViewIndex < 0
                                iconName: "document-open"
                                tip: qsTr("Открыть файлы: аудио или текст (.txt, .md)")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                onClicked: openDialog.open()
                            }

                            Item { Layout.fillWidth: true }

                            PaneAction {
                                visible: win.sourceViewIndex < 0
                                iconName: "edit-paste"
                                tip: qsTr("Вставить из буфера (Ctrl+V)")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                enabledAction: !win.fileMode
                            }

                            PaneAction {
                                visible: win.sourceViewIndex < 0
                                iconName: "edit-clear-all"
                                tip: win.fileMode ? qsTr("Убрать все файлы") : qsTr("Очистить поле")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                onClicked: win.fileMode ? win.clearFiles() : srcText.text = ""
                            }
                        }

                        Rectangle {
                            width: parent.width
                            height: 1
                            anchors.bottom: parent.bottom
                            color: th.line
                        }
                    }

                    // одна картинка — превью во всё поле
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: win.fileMode && win.allImages && win.sourceFiles.length === 1
                                 && win.sourceViewIndex < 0

                        Image {
                            anchors.fill: parent
                            anchors.margins: 12
                            source: win.fileMode && win.allImages && win.sourceFiles.length === 1
                                    ? win.sourceFiles[0].url : ""
                            sourceSize.width: 1600
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            cache: false
                        }
                    }

                    // несколько картинок — сетка миниатюр
                    GridView {
                        id: srcGrid
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: win.fileMode && win.allImages && win.sourceFiles.length > 1
                                 && win.sourceViewIndex < 0
                        clip: true
                        cellWidth: 180
                        cellHeight: 168
                        topMargin: 10
                        leftMargin: 10
                        rightMargin: 10
                        bottomMargin: 10
                        model: win.sourceFiles

                        delegate: Item {
                            required property int index
                            required property var modelData
                            width: srcGrid.cellWidth
                            height: srcGrid.cellHeight

                            Rectangle {
                                id: thumbCard
                                anchors.fill: parent
                                anchors.margins: 6
                                radius: 10
                                color: thumbHover.hovered ? th.panel2 : "transparent"
                                border.color: thumbHover.hovered ? th.line : "transparent"

                                Image {
                                    anchors.fill: parent
                                    anchors.margins: 6
                                    anchors.bottomMargin: 34
                                    source: win.isImageFile(modelData.ext) ? modelData.url : ""
                                    sourceSize.width: 320
                                    fillMode: Image.PreserveAspectFit
                                    asynchronous: true
                                    cache: false
                                }

                                Text {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.leftMargin: 6
                                    anchors.rightMargin: 6
                                    anchors.bottomMargin: 8
                                    text: modelData.name
                                    color: th.dim
                                    font.pixelSize: 11
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideMiddle
                                }

                                Rectangle {
                                    visible: thumbHover.hovered
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 4
                                    width: 24
                                    height: 24
                                    radius: 7
                                    color: th.panel

                                    Text {
                                        anchors.centerIn: parent
                                        text: "✕"
                                        color: th.dim
                                        font.pixelSize: 11
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: win.removeFile(index)
                                    }
                                }

                                HoverHandler { id: thumbHover }
                            }
                        }
                    }

                    // содержимое: список файлов или текстовое поле
                    ListView {
                        id: srcList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: win.fileMode && !win.allImages && win.sourceViewIndex < 0
                        clip: true
                        topMargin: 8
                        bottomMargin: 8
                        leftMargin: 8
                        rightMargin: 8
                        spacing: 2
                        model: win.sourceFiles

                        delegate: FileRow {
                            required property int index
                            required property var modelData
                            width: srcList.width - 16
                            fileName: modelData.name
                            fileExt: modelData.ext
                            fileMeta: win.sourceFileMeta(modelData)
                            fileStatus: sourceStateText(modelData)
                            statusColor: sourceStateColor(modelData)
                            previewable: win.isTextFile(modelData.ext)
                            onRemoveRequested: win.removeFile(index)
                            onViewRequested: win.viewSource(index)
                        }
                    }

                    // просмотр исходного текстового файла (кнопка «просмотр» в строке)
                    ScrollView {
                        id: srcViewScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: win.fileMode && win.sourceViewIndex >= 0
                        clip: true
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        TextArea {
                            id: srcViewText
                            width: srcViewScroll.availableWidth
                            height: Math.max(srcViewScroll.availableHeight, implicitHeight)
                            readOnly: true
                            text: win.sourceViewText
                            color: th.text
                            font.pixelSize: 16
                            wrapMode: TextArea.Wrap
                            topPadding: 14
                            leftPadding: 16
                            rightPadding: 16
                            background: Rectangle { color: "transparent" }
                        }
                    }

                    ScrollView {
                        id: srcScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: !win.fileMode
                        // переносим по ширине панели: горизонтальная прокрутка не нужна
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        TextArea {
                            id: srcText
                            width: srcScroll.availableWidth
                            height: Math.max(srcScroll.availableHeight, implicitHeight)
                            placeholderText: qsTr("Введите текст или вставьте из буфера…")
                            color: th.text
                            placeholderTextColor: th.faint
                            font.pixelSize: 17
                            wrapMode: TextArea.Wrap
                            topPadding: 14
                            leftPadding: 16
                            rightPadding: 16
                            background: Rectangle { color: "transparent" }
                        }
                    }
                }
            }

            // ---- результат (зеркально) ----
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 16
                color: th.panel
                border.color: th.line
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    // панель: назад/копировать слева, сохранить и прослушать справа
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 42
                        color: "transparent"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 4

                            PaneAction {
                                visible: win.viewIndex >= 0
                                iconName: "go-previous"
                                tip: qsTr("Назад к списку файлов")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                onClicked: win.closeView()
                            }

                            // зеркально панели ввода: сначала «очистить», затем «копировать»
                            PaneAction {
                                visible: win.viewIndex < 0
                                iconName: "edit-clear-all"
                                tip: win.fileMode ? qsTr("Очистить результаты")
                                                  : qsTr("Очистить перевод")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                enabledAction: win.fileMode
                                               ? (win.resultFiles.length > 0
                                                  || win.sourceFiles.some(f => f.state !== ""))
                                               : dstText.text.length > 0
                                onClicked: win.clearResults()
                            }

                            PaneAction {
                                visible: win.viewIndex < 0
                                iconName: "edit-copy"
                                tip: qsTr("Копировать перевод")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                enabledAction: !win.fileMode && dstText.text.length > 0
                                onClicked: {
                                    dstText.selectAll()
                                    dstText.copy()
                                    dstText.deselect()
                                }
                            }

                            Text {
                                visible: win.viewIndex >= 0
                                Layout.fillWidth: true
                                Layout.leftMargin: 6
                                text: win.resultFiles[win.viewIndex] ? win.resultFiles[win.viewIndex].name : ""
                                color: th.dim
                                font.pixelSize: 12
                                elide: Text.ElideMiddle
                            }

                            Item {
                                Layout.fillWidth: true
                                visible: win.viewIndex < 0
                            }

                            // язык результата: код + список; пишет to активного профиля
                            LangSelector {
                                theme: th
                                visible: win.showResultLanguage
                                languages: win.resultLanguages
                                currentCode: win.resultLanguageCode
                                Layout.alignment: Qt.AlignVCenter
                                onSelected: (code) => win.setResultLanguage(code)
                            }

                            PaneAction {
                                iconName: "document-save"
                                tip: win.viewIndex >= 0 ? qsTr("Сохранить результат этого файла")
                                                        : (win.fileMode ? qsTr("Сохранить все результаты")
                                                                        : qsTr("Сохранить перевод в файл"))
                                hoverColor: th.panel2
                                iconColor: th.dim
                                enabledAction: win.viewIndex >= 0
                                               || (win.fileMode ? win.resultFiles.some(r => r.done)
                                                                : dstText.text.length > 0)
                                onClicked: {
                                    if (win.viewIndex >= 0) {
                                        const r = win.resultFiles[win.viewIndex]
                                        win.saveText(r.text, win.resultSaveName(r))
                                    } else if (win.fileMode) {
                                        exportDialog.open()
                                    } else {
                                        win.saveText(dstText.text, win.suggestedSaveName())
                                    }
                                }
                            }

                            PaneAction {
                                iconName: "audio-volume-high"
                                tip: qsTr("Прослушать перевод")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                enabledAction: win.viewIndex < 0 && !win.fileMode && dstText.text.length > 0
                            }
                        }

                        Rectangle {
                            width: parent.width
                            height: 1
                            anchors.bottom: parent.bottom
                            color: th.line
                        }
                    }

                    // пакетный список результатов — только готовые
                    ListView {
                        id: dstList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: win.fileMode && win.viewIndex < 0 && win.resultFiles.length > 0
                        clip: true
                        topMargin: 8
                        bottomMargin: 8
                        leftMargin: 8
                        rightMargin: 8
                        spacing: 2
                        model: win.resultFiles

                        delegate: Rectangle {
                            required property int index
                            required property var modelData

                            width: dstList.width - 16
                            height: 46
                            radius: 10
                            color: rowHover.hovered ? th.panel2 : "transparent"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 6
                                spacing: 10

                                Rectangle {
                                    width: 34
                                    height: 24
                                    radius: 6
                                    color: th.panel2
                                    border.color: th.line
                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData.ext.toUpperCase().slice(0, 4)
                                        color: th.faint
                                        font.pixelSize: 9
                                        font.bold: true
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1
                                    Text {
                                        Layout.fillWidth: true
                                        text: modelData.name
                                        color: th.text
                                        font.pixelSize: 13
                                        elide: Text.ElideMiddle
                                    }
                                    Text {
                                        text: win.fileStateText(modelData)
                                        color: modelData.done ? th.ok
                                               : (modelData.state === "error" ? th.warn : th.faint)
                                        font.pixelSize: 10
                                    }
                                }

                                PaneAction {
                                    iconName: "document-preview"
                                    tip: qsTr("Просмотр результата")
                                    hoverColor: th.panel2
                                    iconColor: th.dim
                                    enabledAction: modelData.done
                                    onClicked: win.viewResult(index)
                                }

                                PaneAction {
                                    iconName: "document-save"
                                    tip: qsTr("Сохранить результат этого файла")
                                    hoverColor: th.panel2
                                    iconColor: th.dim
                                    enabledAction: modelData.done
                                    onClicked: win.saveText(modelData.text, win.resultSaveName(modelData))
                                }
                            }

                            HoverHandler { id: rowHover }

                            MouseArea {
                                anchors.fill: parent
                                z: -1
                                cursorShape: parent.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: if (modelData.done) win.viewResult(index)
                            }
                        }
                    }

                    // пустое состояние: результатов ещё нет
                    Text {
                        visible: win.fileMode && win.viewIndex < 0
                                 && win.resultFiles.length === 0
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: qsTr("Результаты появятся после обработки")
                        color: th.faint
                        font.pixelSize: 13
                        wrapMode: Text.WordWrap
                    }

                    ScrollView {
                        id: viewScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: win.viewIndex >= 0
                        clip: true
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        TextArea {
                            id: viewText
                            width: viewScroll.availableWidth
                            height: Math.max(viewScroll.availableHeight, implicitHeight)
                            readOnly: true
                            text: win.viewIndex >= 0 && win.resultFiles[win.viewIndex]
                                  ? win.resultFiles[win.viewIndex].text : ""
                            color: th.text
                            font.pixelSize: 16
                            wrapMode: TextArea.Wrap
                            topPadding: 14
                            leftPadding: 16
                            rightPadding: 16
                            background: Rectangle { color: "transparent" }
                        }
                    }

                    ScrollView {
                        id: dstScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: !win.fileMode && win.viewIndex < 0
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        TextArea {
                            id: dstText
                            width: dstScroll.availableWidth
                            height: Math.max(dstScroll.availableHeight, implicitHeight)
                            readOnly: true
                            placeholderText: win.translating
                                             ? (win.textChunkCount > 1
                                                ? qsTr("Перевод… %1/%2")
                                                  .arg(win.textChunkIndex).arg(win.textChunkCount)
                                                : qsTr("Перевод…"))
                                             : (win.cancelHint ? qsTr("Перевод отменён")
                                                               : qsTr("Перевод появится здесь"))
                            placeholderTextColor: th.faint
                            color: th.text
                            font.pixelSize: 17
                            wrapMode: TextArea.Wrap
                            topPadding: 14
                            leftPadding: 16
                            rightPadding: 16
                            background: Rectangle { color: "transparent" }
                        }
                    }
                }
            }
        }
    }

    // ---------- drag & drop файлов на окно ----------
    // Основной приём: перетащить файлы из файлового менеджера в любое место окна.
    Rectangle {
        id: dropOverlay
        anchors.fill: parent
        z: 998
        visible: dropZone.containsDrag
        color: "#00000022"

        Rectangle {
            anchors.centerIn: parent
            width: dropHint.implicitWidth + 36
            height: 46
            radius: 12
            color: th.panel
            border.color: th.accent

            Text {
                id: dropHint
                anchors.centerIn: parent
                text: qsTr("Отпустите файлы — открою их во входной панели")
                color: th.text
                font.pixelSize: 13
            }
        }
    }

    DropArea {
        id: dropZone
        anchors.fill: parent
        z: 1000

        onEntered: (drag) => {
            if (drag.hasUrls)
                drag.accept(Qt.CopyAction)
        }

        onDropped: (drop) => {
            if (!drop.hasUrls)
                return
            win.addFiles(drop.urls)
            drop.acceptProposedAction()
        }
    }

}
