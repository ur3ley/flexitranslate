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
    onProfileRevisionChanged: win.detectChatTemplates()
    // Счётчик правок ui.resultLanguages: фильтр языков результата перечитывается.
    property int resultLanguagesRevision: 0
    // Статусы провайдеров (как в настройках): probe в главном окне, чтобы
    // скрывать профили с недоступным/удалённым провайдером.
    property var providerStatus: ({})
    property int providerStatusRevision: 0
    property int providersRevision: 0
    // Счётчик правок audio.*/dictation.*: выбранные профили STT/TTS читаются
    // через Config.value (не реактивный вызов), поэтому нужен повод перечитать.
    property int audioRevision: 0
    // Диктовка (этап 5a): идёт запись с микрофона / расшифровка записанного
    // фрагмента. dictationRequestId — отдельная цепочка Stt от файловой.
    property bool dictationBusy: false
    property string dictationRequestId: ""
    // Dev-хук --grab-recording: нарисовать кнопку как во время записи.
    property bool previewRecording: false
    readonly property bool dictationRecording: Recorder.recording || win.previewRecording
    readonly property int dictationElapsed: Recorder.recording
                                            ? Recorder.elapsedMs
                                            : (win.previewRecording ? 12000 : 0)

    // Идёт перевод (текстовое поле или очередь текстовых файлов).
    property bool translating: false
    // id текущего запроса Translator: чужие/устаревшие finished игнорируются.
    property string pendingRequestId: ""
    // id текущего запроса Ocr и индекс файла-картинки (для статусов этапов).
    property string pendingOcrRequestId: ""
    property int ocrFileIndex: -1
    // id текущего запроса Stt и индекс аудиофайла (расшифровка, этап 1).
    property string pendingSttRequestId: ""
    property int sttFileIndex: -1
    // id перевода распознанного текста картинки (MT-провайдер без vision)
    // и индекс файла: отдельная цепочка от текстового перевода.
    property string pendingImageTranslationId: ""
    property int pendingImageTranslationIndex: -1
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
    // «Перевод отменён» / «Обработка отменена» в placeholder правого поля
    // (пара секунд). cancelHintText — что именно отменяли.
    property bool cancelHint: false
    property string cancelHintText: ""

    // Короткое сообщение в шапке (например, итог сохранения в папку).
    property string notice: ""
    property bool noticeError: false

    // входные файлы: {url, name, ext, size, state, error}
    // state: "" (не обработан) | "queued" | "translating" | "vision" | "tesseract"
    //        | "post" | "done" | "error" | "stt"
    property var sourceFiles: []
    // только готовые результаты: {url, name, ext, text, chars, done:true, state:"done"}.
    // Ошибки остаются в статусе входного файла, в результаты не попадают.
    property var resultFiles: []
    readonly property bool fileMode: sourceFiles.length > 0
    // одна картинка: результат — сразу текст справа, без строки-файла
    readonly property bool singleImage: win.allImages && win.sourceFiles.length === 1
    // есть готовые результаты (для правой панели после очистки исходников)
    readonly property bool hasResults: win.resultFiles.length > 0
    readonly property bool resultMode: win.hasResults && !win.fileMode
    // Пакетная обработка: несколько исходников или несколько результатов —
    // сохранение идёт в папку (exportDialog), иначе — файлом (saveDialog).
    readonly property bool batchMode: win.sourceFiles.length > 1
                                      || win.resultFiles.length > 1

    // Результат конкретного исходника (null — ещё нет).
    function resultForSource(f) {
        if (f === null || f === undefined)
            return null
        const i = win.resultIndexByUrl(f.url)
        return i >= 0 ? win.resultFiles[i] : null
    }

    // Единственный результат для сохранения файлом (в пакете — null).
    function singleSaveTarget() {
        if (win.batchMode)
            return null
        if (win.sourceFiles.length === 1) {
            const r = win.resultForSource(win.sourceFiles[0])
            if (r !== null)
                return r
        }
        if (win.resultFiles.length === 1 && (!win.fileMode || win.sourceFiles.length <= 1))
            return win.resultFiles[0]
        return null
    }

    readonly property bool saveCanSave: win.viewIndex >= 0
                                        || win.singleSaveTarget() !== null
                                        || (win.batchMode && win.resultFiles.some(r => r.done))
                                        || (!win.fileMode && dstText.text.length > 0)
                                        || (win.imageFieldMode && dstText.text.length > 0)

    // «Сохранить» справа: просмотр — файлом; один результат — файлом;
    // пакет — папка с экспортом всех; текст — файл.
    function saveResultAction() {
        // картинки: результат — видимый текст поля, сохраняем одним файлом
        if (win.imageFieldMode) {
            if (dstText.text.length > 0)
                win.saveText(dstText.text, win.suggestedSaveName())
            else
                win.showNotice(qsTr("Нет готовых результатов для сохранения"), true)
            return
        }
        if (win.viewIndex >= 0) {
            const r = win.resultFiles[win.viewIndex]
            if (r !== undefined && r !== null)
                win.saveText(r.text, win.resultSaveName(r))
            return
        }
        if (win.batchMode) {
            if (win.resultFiles.some(r => r.done))
                exportDialog.open()
            else
                win.showNotice(qsTr("Нет готовых результатов для сохранения"), true)
            return
        }
        const single = win.singleSaveTarget()
        if (single !== null) {
            win.saveText(single.text, win.resultSaveName(single))
            return
        }
        if (!win.fileMode && dstText.text.length > 0) {
            win.saveText(dstText.text, win.suggestedSaveName())
            return
        }
        win.showNotice(qsTr("Нет готовых результатов для сохранения"), true)
    }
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
    readonly property var inputProfiles: win.visibleProfilesFor(win.inputKind)
    readonly property bool hasProfilesForInput: win.inputProfiles.length > 0
    // Активный профиль текущего типа входа: для текста — text.activeId,
    // для картинок — image.activeId (аудио пока без профилей).
    readonly property string activeInputId: win.activeIdFor(win.inputKind)
    readonly property var activeInputProfile: win.activeProfileFor(win.inputKind)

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
        readonly property color danger: win.light ? "#c0392b" : "#ff6b6b"
    }

    // ---------- сохранение геометрии ----------
    // --lang-demo: переключить язык через 1.2 с (проверка retranslate без мыши)
    Timer {
        interval: 1200
        running: Qt.application.arguments.indexOf("--lang-demo") >= 0
        onTriggered: Config.setValue("ui.language", "en")
    }

    // Сохраняем только оконный размер: разворот кнопкой (maximized/fullscreen)
    // не должен затирать размер, выставленный пользователем вручную.
    // На части платформ maximized не отражается в visibility, поэтому дополнительно
    // считаем «развёрнутым» окно почти на весь экран.
    readonly property bool windowedGeometry: win.visibility === Window.Windowed
        && !(Screen.width > 0 && Screen.height > 0
             && win.width >= Screen.width - 8
             && win.height >= Math.round(Screen.height * 0.85))

    Timer {
        id: sizeSaveTimer
        interval: 600
        onTriggered: {
            if (!win.windowedGeometry)
                return
            Config.setValue("ui.windowWidth", win.width)
            Config.setValue("ui.windowHeight", win.height)
        }
    }
    onWidthChanged: if (sizeRestored && win.windowedGeometry) sizeSaveTimer.restart()
    onHeightChanged: if (sizeRestored && win.windowedGeometry) sizeSaveTimer.restart()

    // Закрытие чаще 600 мс после ресайза: дописываем оконный размер сразу.
    // Флаг «был развёрнут» здесь НЕ сбрасываем: при закрытии развёрнутого окна
    // WM успевает вернуть оконную геометрию (visibility становится Windowed),
    // но сессия была развёрнутой — флаг уже записан при смене visibility.
    onClosing: {
        windowedFlagTimer.stop()
        if (win.windowedGeometry) {
            Config.setValue("ui.windowWidth", win.width)
            Config.setValue("ui.windowHeight", win.height)
        }
        if (win.visibility === Window.Maximized || win.visibility === Window.FullScreen)
            Config.setValue("ui.windowMaximized", true)
    }

    // Скрытие в трей (QWindow::hide) на части платформ сбрасывает maximized:
    // окно показывается с полноэкранной геометрией, и кнопка «восстановить»
    // больше не работает. Запоминаем состояние до скрытия и возвращаем после.
    property int lastShownVisibility: Window.Windowed
    property bool restoreVisibilityOnShow: false

    // Флаг «развёрнуто»: фиксируем сразу при развороте, а «оконное» состояние
    // пишем с задержкой — при закрытии развёрнутого окна WM может успеть
    // вернуть оконную геометрию, и мгновенная запись false испортила бы флаг.
    Timer {
        id: windowedFlagTimer
        interval: 1000
        onTriggered: {
            if (win.visibility === Window.Windowed)
                Config.setValue("ui.windowMaximized", false)
        }
    }

    onVisibilityChanged: {
        const v = win.visibility
        if (v === Window.Hidden || v === Window.Minimized) {
            if (win.lastShownVisibility === Window.Maximized
                    || win.lastShownVisibility === Window.FullScreen)
                win.restoreVisibilityOnShow = true
            return
        }
        if (win.restoreVisibilityOnShow) {
            win.restoreVisibilityOnShow = false
            if (v === Window.Windowed) {
                if (win.lastShownVisibility === Window.FullScreen) {
                    win.lastShownVisibility = Window.FullScreen
                    win.showFullScreen()
                    return
                }
                win.lastShownVisibility = Window.Maximized
                win.showMaximized()
                return
            }
        }
        win.lastShownVisibility = win.visibility
        // Вернулись из разворота, но WM оставил полноэкранную геометрию —
        // откатываем к сохранённому оконному размеру (после того как WM
        // закончит свою часть).
        if (v === Window.Windowed)
            Qt.callLater(() => win.restoreWindowedGeometry())
        // «Был развёрнут» — отдельным флагом: при следующем старте окно
        // откроется так же, а оконный размер останется прежним.
        if (win.sizeRestored) {
            if (v === Window.Maximized || v === Window.FullScreen) {
                windowedFlagTimer.stop()
                Config.setValue("ui.windowMaximized", true)
            } else if (v === Window.Windowed) {
                windowedFlagTimer.restart()
            } else {
                windowedFlagTimer.stop()
            }
        }
    }

    // «Восстановить» после разворота: KWin на Wayland/XWayland отдаёт
    // полноэкранную геометрию как «нормальный» размер (видно в window.log:
    // visibility→Windowed, а geom остаётся 2560x1372). Тогда возвращаем
    // сохранённый оконный размер из конфига.
    function restoreWindowedGeometry() {
        if (win.visibility !== Window.Windowed)
            return
        const sw = Screen.width
        const sh = Screen.height
        if (sw <= 0 || sh <= 0)
            return
        const looksFull = win.width >= sw - 8 && win.height >= Math.round(sh * 0.85)
        if (!looksFull)
            return
        const savedW = Config.value("ui.windowWidth", 1100)
        const savedH = Config.value("ui.windowHeight", 720)
        if (savedW <= 0 || savedH <= 0)
            return
        // не «восстанавливаем» в такой же полноэкранный размер
        if (savedW >= sw - 8 && savedH >= Math.round(sh * 0.85))
            return
        win.width = savedW
        win.height = savedH
    }

    Component.onCompleted: {
        const args = Qt.application.arguments

        // Восстановление размера: старые базы могли сохранить размер развёрнутого
        // окна — тогда открываемся в дефолтном размере, ничего не перезаписывая
        // (сам размер запишется, когда пользователь реально изменит окно).
        let winW = Config.value("ui.windowWidth", 1100)
        let winH = Config.value("ui.windowHeight", 720)
        const screenW = Screen.width
        const screenH = Screen.height
        const wasMaximizedSize = screenW > 0 && screenH > 0
                && winW >= screenW - 8
                && winH >= Math.round(screenH * 0.85)
        if (wasMaximizedSize) {
            winW = Math.min(1100, Math.round(screenW * 0.6))
            winH = Math.min(720, Math.round(screenH * 0.6))
        }
        if (screenW > 0)
            winW = Math.min(winW, screenW)
        if (screenH > 0)
            winH = Math.min(winH, screenH)
        win.width = winW
        win.height = winH
        win.sizeRestored = true
        win.applyTheme()
        win.detectChatTemplates()

        const startMinimized = Config.value("ui.startMinimized", false)
        const forceShow = args.indexOf("--show") >= 0 || args.indexOf("--grab") >= 0
        win.visible = !startMinimized || forceShow

        // Прошлая сессия была закрыта развёрнутой — возвращаем это состояние
        // (оконный размер остаётся прежним, «восстановить» вернёт его).
        const grabMode = args.indexOf("--grab") >= 0
        const savedMaximized = Config.value("ui.windowMaximized", false)
        win.lastShownVisibility = savedMaximized ? Window.Maximized : Window.Windowed
        if (savedMaximized && !grabMode) {
            if (win.visible)
                win.showMaximized()
            else
                win.restoreVisibilityOnShow = true
        }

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
        win.scheduleProbeProviders()
        Qt.callLater(() => {
            win.ensureActiveProfile()
            mainProfileBar.reveal(win.activeInputId)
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
        // новый вход не должен тянуть за собой результаты от очищенных файлов
        win.pruneOrphanResults()
        // скрытое поле не должно удерживать фокус (иначе Ctrl+V уходит в него)
        srcText.focus = false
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

    // Убрать результаты, чьих исходников уже нет во входной панели (остались
    // после «Очистить» слева). Иначе одиночная картинка + старый результат
    // дают resultFiles.length > 1: список скрыт (singleImage), а одиночный
    // просмотр требует ровно один результат — правая панель остаётся пустой.
    function pruneOrphanResults() {
        if (win.resultFiles.length === 0)
            return
        const keep = {}
        for (let i = 0; i < win.sourceFiles.length; ++i)
            keep[String(win.sourceFiles[i].url)] = true
        let changed = false
        const kept = []
        for (let i = 0; i < win.resultFiles.length; ++i) {
            if (keep[String(win.resultFiles[i].url)] === true)
                kept.push(win.resultFiles[i])
            else
                changed = true
        }
        if (!changed)
            return
        const viewedUrl = win.viewIndex >= 0 && win.resultFiles[win.viewIndex]
                          ? String(win.resultFiles[win.viewIndex].url) : ""
        win.resultFiles = kept
        win.viewIndex = viewedUrl.length > 0 ? win.resultIndexByUrl(viewedUrl) : -1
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

    // Смена типа входа (текст ↔ картинки ↔ аудио): активный профиль своего
    // ключа (text./image.), бар прокручивается к нему. Чужой activeId не пишем.
    onInputKindChanged: {
        win.ensureActiveProfile()
        mainProfileBar.reveal(win.activeInputId)
    }

    readonly property bool allImages: sourceFiles.length > 0
                                      && sourceFiles.every(f => isImageFile(f.ext))

    // Одиночная картинка: результат показываем в общем поле результата, как
    // текст; пакет из нескольких картинок идёт списком, как текстовые файлы.
    readonly property bool imageFieldMode: win.singleImage

    // Текст результатов картинок: одна — без заголовка; несколько — блоки
    // «— имя —» через пустую строку, порядок как в resultFiles (порядок входа).
    // Берём только результаты, чей url есть среди исходных картинок.
    function imagesResultText() {
        const parts = []
        for (let i = 0; i < win.resultFiles.length; ++i) {
            const r = win.resultFiles[i]
            let name = ""
            for (let j = 0; j < win.sourceFiles.length; ++j) {
                const f = win.sourceFiles[j]
                if (win.isImageFile(f.ext) && String(f.url) === String(r.url)) {
                    name = String(f.name)
                    break
                }
            }
            if (name.length === 0)
                continue
            parts.push({
                name: name,
                text: String(r.text === null || r.text === undefined ? "" : r.text)
            })
        }
        if (parts.length === 1)
            return parts[0].text
        let out = ""
        for (let i = 0; i < parts.length; ++i) {
            if (i > 0)
                out += "\n\n"
            out += "— " + parts[i].name + " —\n" + parts[i].text
        }
        return out
    }

    // Поле результата одно: для картинок текст кладём в него сами, в текстовом
    // режиме им управляют processText/finishChunk/failChunk как раньше.
    function refreshImageResultText() {
        if (!win.imageFieldMode)
            return
        dstText.text = win.imagesResultText()
    }

    onSingleImageChanged: {
        if (win.imageFieldMode) {
            win.viewIndex = -1
            win.refreshImageResultText()
        }
    }
    onResultFilesChanged: win.refreshImageResultText()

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
    // Имя без последнего расширения (учитываем точки в имени; пути не трогаем).
    function baseName(name) {
        const text = String(name)
        const dot = text.lastIndexOf(".")
        return dot > 0 ? text.slice(0, dot) : text
    }

    // Текст результата справа: выбранный файл, одиночная картинка или поле перевода.
    function currentResultText() {
        // картинки: всё видимое содержимое живёт в поле результата
        if (win.imageFieldMode)
            return dstText.text
        if (win.viewIndex >= 0 && win.resultFiles[win.viewIndex])
            return String(win.resultFiles[win.viewIndex].text)
        // Один результат — в т.ч. после очистки исходника (viewText).
        if (win.resultFiles.length === 1)
            return String(win.resultFiles[0].text)
        return dstText.text
    }

    function copyResultText() {
        // Текст лежит в viewText для просмотра и одиночного результата
        // (singleImage или после clearSource), иначе — в dstText.
        const inView = !win.imageFieldMode
                       && (win.viewIndex >= 0
                           || (win.resultFiles.length === 1 && (win.singleImage || !win.fileMode)))
        const src = inView ? viewText : dstText
        src.selectAll()
        src.copy()
        src.deselect()
    }

    // Профиль Qt Speech: движок хранится в model, голос — в voice, язык — в lang.
    // Выбранный профиль — audio.ttsProviderId; пусто или профиль удалён — первый
    // qt-tts (прежнее поведение), его нет — системный движок (null).
    function ttsProfile() {
        win.providersRevision
        win.audioRevision
        const raw = Config.value("providers.profiles", [])
        if (!raw || raw.length === undefined)
            return null
        const wanted = String(Config.value("audio.ttsProviderId", ""))
        let chosen = null
        let first = null
        for (let i = 0; i < raw.length; ++i) {
            const p = raw[i]
            if (!p || String(p.type) !== "qt-tts")
                continue
            if (first === null)
                first = p
            if (wanted.length > 0 && win.textOf(p.id, "") === wanted) {
                chosen = p
                break
            }
        }
        const profile = chosen !== null ? chosen : first
        if (profile === null)
            return null
        return { engine: win.textOf(profile.model, ""), voice: win.textOf(profile.voice, ""),
                 lang: win.textOf(profile.lang, "") }
    }

    // Профиль Tesseract: провайдер типа tesseract (категория OCR). Путь может
    // быть пустым — тогда берётся команда tesseract из PATH.
    function tesseractProfile() {
        win.providersRevision
        const raw = Config.value("providers.profiles", [])
        if (!raw || raw.length === undefined)
            return null
        for (let i = 0; i < raw.length; ++i) {
            const p = raw[i]
            if (p && String(p.type) === "tesseract") {
                const path = win.textOf(p.path, "").trim()
                return { path: path.length > 0 ? path : "tesseract",
                         lang: win.textOf(p.lang, ""),
                         tessdata: win.textOf(p.tessdata, "").trim(),
                         timeout: win.clampTesseractTimeout(p.timeout),
                         preprocess: p.preprocess !== false }
            }
        }
        return null
    }

    // Режим распознавания изображений: "none" | "ocr" | "translate" — ИИ,
    // Tesseract как fallback; "forceOcr" | "forceTranslate" — всегда Tesseract,
    // без обращения к vision. Старые базы хранят bool fallbackTesseract.
    function fallbackModeOf(profile) {
        if (profile === null || profile === undefined)
            return "translate"
        const mode = String(profile.fallbackMode)
        if (mode === "none" || mode === "ocr" || mode === "translate"
                || mode === "forceOcr" || mode === "forceTranslate")
            return mode
        return profile.fallbackTesseract === false ? "none" : "translate"
    }

    // Озвучить результат; повторный клик во время речи останавливает её.
    function speakResult() {
        if (Tts.speaking) {
            Tts.stop()
            return
        }
        const text = win.currentResultText()
        if (text.trim().length === 0)
            return
        const profile = win.ttsProfile()
        const profileLang = profile !== null ? String(profile.lang) : ""
        // Язык — как у селектора результата; профиль — только запасной вариант.
        const lang = win.resultLanguageCode.length > 0 ? win.resultLanguageCode : profileLang
        Tts.speak(text,
                  profile !== null ? String(profile.engine) : "",
                  profile !== null ? String(profile.voice) : "",
                  lang)
    }

    function upsertResult(f, text) {
        const res = win.resultFiles.slice()
        // Картинка: результат — текст, поэтому имя с .txt и бейдж TXT (url — исходный).
        const isImage = win.isImageFile(f.ext)
        const item = {
            url: f.url,
            name: isImage ? win.baseName(f.name) + ".txt" : f.name,
            ext: isImage ? "txt" : f.ext,
            text: text, chars: text.length, done: true, state: "done"
        }
        const i = win.resultIndexByUrl(f.url)
        if (i >= 0)
            res[i] = item
        else
            res.push(item)
        win.resultFiles = res
    }

    // Вставка: сначала картинка из буфера (QImage → временный PNG или
    // локальный URL файла), затем — обычный текст в текстовом режиме.
    function pasteFromClipboard() {
        const url = Files.saveClipboardImage()
        if (url.length > 0) {
            win.addFiles([url])
            return
        }
        if (!win.fileMode)
            srcText.paste()
    }

    // Контекстное меню поля ввода (ПКМ / Shift+F10 / клавиша Menu).
    // Нативное меню TextArea умеет вставлять только текст и теряет картинку,
    // поэтому «Вставить» всегда идёт через pasteFromClipboard().
    function openPasteMenu(x, y) {
        pasteMenu.popup(srcText, x, y)
    }

    function openResultMenu(x, y) {
        resultMenu.popup(dstText, x, y)
    }

    function openViewMenu(x, y) {
        viewMenu.popup(viewText, x, y)
    }

    // Левая очистка: только исходник. Результаты справа не трогаем.
    function clearSource() {
        win.cancelTranslation()
        if (!win.fileMode) {
            srcText.text = ""
            return
        }
        win.sourceFiles = []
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
        const f = win.sourceFiles[index]
        if (win.isImageFile(f.ext)) {
            win.viewImageSource(index)
            return
        }
        if (!win.isTextFile(f.ext))
            return
        win.sourceViewIndex = index
        win.sourceViewText = Files.readText(f.url)
    }

    // Полноразмерный просмотр картинки в левой панели (из сетки/строки).
    function viewImageSource(index) {
        if (index < 0 || index >= win.sourceFiles.length)
            return
        if (!win.isImageFile(win.sourceFiles[index].ext))
            return
        win.sourceViewIndex = index
        win.sourceViewText = ""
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
        case "stt":
            return qsTr("Расшифровка…")
        case "convert":
            return qsTr("Конвертация…")
        case "transcribe":
            return qsTr("Расшифровка…")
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
        if (f === null || f === undefined)
            return ""
        switch (f.state) {
        case "queued":
            return qsTr("в очереди")
        case "translating":
            if (f.chunkCount > 1)
                return qsTr("Перевод… (%1/%2)").arg(f.chunkIndex).arg(f.chunkCount)
            return qsTr("Перевод…")
        case "done": {
            const i = win.resultIndexByUrl(f.url)
            // результат мог быть очищен справа — не висим «готово»
            return i >= 0 ? qsTr("готово · %1 символов").arg(win.resultFiles[i].chars) : ""
        }
        case "error":
            return qsTr("Ошибка: %1").arg(f.error || "")
        case "vision":
            return qsTr("Распознавание…")
        case "tesseract":
            return qsTr("Распознавание (tesseract)…")
        case "post":
            return qsTr("Обработка текста…")
        case "stt":
            return qsTr("Расшифровка…")
        case "convert":
            return qsTr("Конвертация…")
        case "transcribe":
            return qsTr("Расшифровка…")
        default:
            return ""
        }
    }

    // Короткий бейдж статуса картинки для превью/миниатюр (в списке — полный текст).
    function imageStateBadge(f) {
        if (f === null || f === undefined)
            return ""
        switch (f.state) {
        case "queued":
            return qsTr("в очереди")
        case "vision":
            return qsTr("Распознавание…")
        case "tesseract":
            return qsTr("Tesseract…")
        case "post":
            return qsTr("Обработка текста…")
        case "done": {
            const i = win.resultIndexByUrl(f.url)
            return i >= 0 ? qsTr("готово · %1 символов").arg(win.resultFiles[i].chars) : ""
        }
        case "error":
            return qsTr("Ошибка")
        default:
            return ""
        }
    }

    function imageProcessing(f) {
        if (f === null || f === undefined)
            return false
        return f.state === "vision" || f.state === "tesseract" || f.state === "post"
    }

    function sourceStateColor(f) {
        if (f === null || f === undefined)
            return th.faint
        switch (f.state) {
        case "translating":
        case "vision":
        case "tesseract":
        case "post":
            return th.accent
        case "done":
            return win.resultIndexByUrl(f.url) >= 0 ? th.ok : th.faint
        case "error":
            return th.warn
        default:
            return th.faint
        }
    }

    // Цвет бейджа картинки — тот же, что у статуса в списке файлов.
    function imageStateColor(f) {
        return win.sourceStateColor(f)
    }

    readonly property string saveFilterText: qsTr("Текст (*.txt)")
    readonly property string saveFilterMarkdown: qsTr("Markdown (*.md)")

    function saveText(text, suggestedName) {
        saveDialog.pendingText = text
        const name = String(suggestedName)
        const lower = name.toLowerCase()
        const markdown = lower.endsWith(".md") || lower.endsWith(".markdown")
        saveDialog.pendingSuffix = markdown ? "md" : "txt"
        // Qt 6: selectedNameFilter — групповое свойство (index), строка → TypeError.
        // Порядок nameFilters: [Текст, Markdown].
        saveDialog.selectedNameFilter.index = markdown ? 1 : 0
        saveDialog.selectedFile = Files.suggestedSaveUrl(name)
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
                temperature: win.clampTemperature(p.temperature, 0),
                // P-01: auto | system | user — режим подачи промпта.
                promptMode: win.textOf(p.promptMode, "auto"),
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

    // Температура профиля: 0..2, по умолчанию 0 у текста и 1.0 у изображений
    // (см. ConfigStore: vision при 0 у части моделей транскрибирует — B-02).
    function clampTemperature(value, fallback) {
        const n = parseFloat(value)
        if (isNaN(n))
            return fallback
        return Math.min(2, Math.max(0, n))
    }

    // Порог уменьшения картинки по длинной стороне: 0 — не уменьшать,
    // иначе 64..8192 px (как в ConfigStore).
    function clampImageSide(value) {
        if (value === undefined || value === null || value === "")
            return 1568
        const n = parseInt(value)
        if (isNaN(n))
            return 1568
        if (n <= 0)
            return 0
        return Math.min(8192, Math.max(64, n))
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

    // ---------- профили изображений (image.*, схема v5) ----------
    // {id,name,providerId,model,prompt,fallbackMode,disableReasoning,timeout}.
    // providerId — только ИИ (vision); tesseract — провайдер категории OCR,
    // его путь/языки/таймаут берутся из tesseractProfile(). Язык результата —
    // глобальный image.to. fallbackMode: "none" | "ocr" | "translate".
    function clampImageTimeout(value) {
        const n = parseInt(value)
        if (isNaN(n))
            return 60
        return Math.min(600, Math.max(5, n))
    }

    // Таймаут tesseract-профиля: 5..600 (как в src/ocr.cpp), дефолт 60.
    function clampTesseractTimeout(value) {
        const n = parseInt(value)
        if (isNaN(n))
            return 60
        return Math.min(600, Math.max(5, n))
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
                id: win.textOf(p.id, "i" + i),
                name: win.textOf(p.name, qsTr("Профиль %1").arg(i + 1)),
                providerId: win.textOf(p.providerId, ""),
                model: win.textOf(p.model, ""),
                prompt: win.textOf(p.prompt, ""),
                fallbackPrompt: win.textOf(p.fallbackPrompt, ""),
                fallbackMode: win.fallbackModeOf(p),
                disableReasoning: p.disableReasoning === undefined || p.disableReasoning === null
                                  ? true : !!p.disableReasoning,
                timeout: win.clampImageTimeout(p.timeout),
                temperature: win.clampTemperature(p.temperature, 1),
                // Порог уменьшения картинки: 0 — не трогать (B-06).
                maxSide: win.clampImageSide(p.maxSide)
            })
        }
        return out
    }

    readonly property var imageProfiles: {
        win.profileRevision
        return win.readImageProfiles()
    }

    function imageProfileIndexById(id) {
        const list = win.imageProfiles
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === String(id))
                return i
        }
        return -1
    }

    // Профили по типу входа: текст — text.profiles, картинки — image.profiles,
    // аудио — профили STT активного режима (audio.sttEngine). У STT профиль сам
    // себе провайдер: providerId = собственный id (по нему берётся статус).
    function profilesForKind(kind) {
        if (kind === "image")
            return win.imageProfiles
        if (kind === "audio")
            return win.sttBarProfiles()
        return win.textProfiles
    }

    function sttBarProfiles() {
        const list = win.sttProfilesForEngine()
        const out = []
        for (let i = 0; i < list.length; ++i) {
            const p = list[i]
            out.push({
                id: win.textOf(p.id, "stt" + i),
                name: win.textOf(p.name, qsTr("Провайдер %1").arg(i + 1)),
                providerId: win.textOf(p.id, ""),
                type: win.textOf(p.type, ""),
                model: win.textOf(p.model, ""),
                path: win.textOf(p.path, ""),
                modelLang: win.textOf(p.modelLang, ""),
                timeout: parseInt(p.timeout) || 300
            })
        }
        return out
    }

    // Профили, у которых провайдер задан, существует и не offline.
    // idle/checking оставляем: до первого probe список не должен пустеть.
    function visibleProfilesFor(kind) {
        win.profileRevision
        win.providerStatusRevision
        win.providersRevision
        const list = win.profilesForKind(kind)
        // STT: профиль без модели — не «недоступен», а «модель не выбрана»:
        // бар должен показывать его и давать кликнуть, иначе из главного окна
        // некуда деться. Фильтр offline остаётся для текста/картинок.
        if (kind === "audio")
            return list
        const out = []
        for (let i = 0; i < list.length; ++i) {
            const pid = String(list[i].providerId)
            if (pid.length === 0)
                continue
            const provider = win.providerById(pid)
            if (provider === null)
                continue
            if (win.statusEntry(pid).state === "offline")
                continue
            out.push(list[i])
        }
        return out
    }

    function providerStatusColor(id) {
        win.providerStatusRevision
        win.providersRevision
        return win.statusColorOf(win.statusEntry(id).state)
    }

    // Цвет точки провайдера профиля (id профиля, не провайдера).
    function profileStatusColor(id) {
        win.providerStatusRevision
        win.providersRevision
        const list = win.inputProfiles
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== String(id))
                continue
            // Встроенный STT без модели — серая точка, а не красная:
            // это «не настроено», а не «сломалось».
            if (win.inputKind === "audio" && win.isLocalSttType(list[i].type)
                    && String(list[i].model).trim().length === 0)
                return th.faint
            const provider = win.providerById(list[i].providerId)
            if (provider === null)
                return th.danger
            return win.statusColorOf(win.statusEntry(String(provider.id)).state)
        }
        return th.faint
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

    // ---------- активный профиль по типу входа ----------
    // Ключ activeId зависит от типа: text.activeId / image.activeId.
    function activeIdKeyFor(kind) {
        if (kind === "image")
            return "image.activeId"
        if (kind === "text")
            return "text.activeId"
        if (kind === "audio")
            return "audio.sttProviderId"
        return ""
    }

    // activeId пуст или указывает на удалённый профиль — первый из списка.
    function activeIdFor(kind) {
        win.profileRevision
        win.providerStatusRevision
        win.providersRevision
        if (kind === "audio") {
            // У STT активный профиль считает sttProvider() по режиму движка:
            // «первый из списка» тут не годится (нужна проверка файла модели).
            const provider = win.sttProvider()
            return provider === null ? "" : String(provider.id)
        }
        const key = win.activeIdKeyFor(kind)
        if (key.length === 0)
            return ""
        const list = win.visibleProfilesFor(kind)
        const id = win.textOf(Config.value(key, ""), "")
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === id)
                return id
        }
        return list.length > 0 ? String(list[0].id) : ""
    }

    function activeProfileFor(kind) {
        if (kind === "audio")
            return win.sttProvider()
        const list = win.visibleProfilesFor(kind)
        const id = win.activeIdFor(kind)
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === id)
                return list[i]
        }
        return list.length > 0 ? list[0] : null
    }

    // Клик по чипу: для текста — text.activeId, для картинок — image.activeId.
    function activateProfileFor(kind, id) {
        const target = String(id)
        const key = win.activeIdKeyFor(kind)
        if (target.length === 0 || key.length === 0)
            return
        if (String(Config.value(key, "")) !== target)
            Config.setValue(key, target)
    }

    // activeId пуст/невалиден — активным считаем первый профиль и записываем его.
    // Для текущего типа входа: картинки не должны трогать text.activeId.
    function ensureActiveProfileFor(kind) {
        const key = win.activeIdKeyFor(kind)
        if (key.length === 0)
            return
        const list = win.visibleProfilesFor(kind)
        // Нет видимых — activeId не затираем: вернётся, когда провайдер онлайн.
        if (list.length === 0)
            return
        const id = win.textOf(Config.value(key, ""), "")
        let currentVisible = false
        let firstOnline = ""
        for (let i = 0; i < list.length; ++i) {
            const pid = String(list[i].id)
            if (pid === id)
                currentVisible = true
            if (firstOnline.length === 0
                    && win.statusEntry(String(list[i].providerId)).state === "online")
                firstOnline = pid
        }
        if (currentVisible)
            return
        // Пока провайдеры проверяются, не переключаемся на «ещё не offline»:
        // ждём первый online, иначе оставляем activeId как есть.
        if (firstOnline.length > 0 && firstOnline !== id)
            Config.setValue(key, firstOnline)
    }

    function ensureActiveProfile() {
        if (win.inputKind === "image")
            win.ensureActiveProfileFor("image")
        else if (win.inputKind === "text")
            win.ensureActiveProfileFor("text")
    }

    // Подсказка чипа профиля: текст — имя; изображения — движок, языки, to.
    function profileTooltip(id) {
        const list = win.inputProfiles
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== String(id))
                continue
            let tip = String(list[i].name)
            if (win.inputKind === "audio") {
                // У STT профиль сам себе движок: подсказываем режим и недостающую
                // модель вместо «пустого» статуса.
                tip += "\n" + (String(list[i].type) === "transcribecpp"
                               ? qsTr("Встроенный движок")
                               : qsTr("Внешний CLI"))
                if (win.isLocalSttType(list[i].type)
                        && String(list[i].model).trim().length === 0)
                    tip += " · " + qsTr("модель не выбрана")
            }
            if (win.inputKind === "image") {
                const provider = win.providerById(list[i].providerId)
                if (provider !== null) {
                    tip += "\n" + (String(provider.type) === "tesseract"
                                   ? qsTr("Движок: tesseract")
                                   : qsTr("Движок: ИИ · %1").arg(provider.name))
                }
                if (list[i].fallbackMode === "ocr")
                    tip += "\n" + qsTr("Fallback: Tesseract (OCR)")
                else if (list[i].fallbackMode === "translate")
                    tip += "\n" + qsTr("Fallback: Tesseract (OCR + перевод)")
            }
            return tip
        }
        return ""
    }

    // Модель image-профиля: своя, иначе модель провайдера (как у текстового
    // профиля) — модель может быть задана на уровне провайдера.
    function imageModel(profile) {
        if (profile === null || profile === undefined)
            return ""
        const own = String(win.textOf(profile.model, "")).trim()
        if (own.length > 0)
            return own
        const provider = win.providerById(profile.providerId)
        return provider !== null ? String(win.textOf(provider.model, "")).trim() : ""
    }

    // Готовность профиля изображений: пустая строка — можно обрабатывать.
    function imageReadiness(profile) {
        if (profile === null || profile === undefined)
            return qsTr("Нет профиля для изображений — добавьте во вкладке „Изображения“")
        const provider = win.providerById(profile.providerId)
        if (provider === null)
            return qsTr("Провайдер не найден: %1").arg(profile.providerId)
        const isTesseract = String(provider.type) === "tesseract"
        // MT-провайдеру (LibreTranslate/Lingva) модель не нужна: Tesseract
        // читает текст, перевод делает Translator.
        if (!isTesseract && !win.isTranslatorType(String(provider.type))) {
            if (win.imageModel(profile).length === 0)
                return qsTr("Не выбрана модель изображений — откройте вкладку „Изображения“")
        }
        // У tesseract вместо URL — команда/путь, URL не нужен.
        if (!isTesseract && String(provider.url).trim().length === 0)
            return qsTr("Не задан URL провайдера")
        return ""
    }

    // ---------- расшифровка аудио (STT) ----------
    // Два режима (ключ audio.sttEngine):
    // - "builtin" (по умолчанию) — только движок transcribecpp (в процессе,
    //   модель .gguf). Внешние CLI не используются ни при каких обстоятельствах:
    //   приложение самодостаточно.
    // - "external" — только внешние CLI (handy, whispercpp).
    // Внутри режима: audio.sttProviderId, иначе (встроенный) первый профиль с
    // рабочим файлом модели, иначе первый профиль режима. Между режимами не
    // переключаемся молча: нет модели — понятная ошибка, а не «нашёлся Handy».
    function sttEngineMode() {
        win.audioRevision
        const mode = String(Config.value("audio.sttEngine", "builtin")).toLowerCase()
        return mode === "external" ? "external" : "builtin"
    }

    function isLocalSttType(type) {
        return String(type) === "transcribecpp"
    }

    function isExternalSttType(type) {
        const value = String(type)
        return value === "handy" || value === "whispercpp"
    }

    // Файл модели профиля существует (transcribecpp): пустой путь — false.
    function sttModelReady(provider) {
        if (provider === null || provider === undefined)
            return false
        const path = String(provider.model).trim()
        return path.length > 0 && Files.isFile("file://" + path)
    }

    // Профили активного режима — по ним строится бар главного окна и чипы
    // раздела «Аудио». Чужие по типу профили в режим не попадают.
    function sttProfilesForEngine() {
        win.providersRevision
        win.audioRevision
        const list = win.readProviderProfiles()
        const external = win.sttEngineMode() === "external"
        const out = []
        for (let i = 0; i < list.length; ++i) {
            const type = String(list[i].type)
            if (external ? win.isExternalSttType(type) : win.isLocalSttType(type))
                out.push(list[i])
        }
        return out
    }

    function sttProvider() {
        win.providersRevision
        win.audioRevision
        const list = win.readProviderProfiles()
        const wanted = String(Config.value("audio.sttProviderId", ""))
        const external = win.sttEngineMode() === "external"
        let saved = null           // профиль по audio.sttProviderId (свой тип)
        let firstWithModel = null  // встроенный: первый transcribecpp с файлом
        let first = null           // первый профиль режима
        for (let i = 0; i < list.length; ++i) {
            const type = String(list[i].type)
            const fits = external ? win.isExternalSttType(type)
                                  : win.isLocalSttType(type)
            if (!fits)
                continue
            if (first === null)
                first = list[i]
            if (!external && firstWithModel === null && win.sttModelReady(list[i]))
                firstWithModel = list[i]
            if (wanted.length > 0 && String(list[i].id) === wanted)
                saved = list[i]
        }
        if (saved !== null)
            return saved
        if (firstWithModel !== null)
            return firstWithModel
        return first
    }

    // Первый код языка профиля: у STT lang — массив кодов (чипы диалога).
    function firstLangCode(value) {
        if (value === null || value === undefined)
            return ""
        if (typeof value === "string")
            return value.trim()
        if (value.length !== undefined && value.length > 0)
            return String(value[0]).trim()
        return ""
    }

    // Готовность расшифровки: пустая строка — можно обрабатывать.
    // Проверка — из probe провайдеров (offline = нет модели/бинаря).
    function audioReadiness() {
        const provider = win.sttProvider()
        const external = win.sttEngineMode() === "external"
        if (provider === null) {
            // Режимы не смешиваются: в «внешнем» нет встроенного, и наоборот.
            return external
                ? qsTr("Внешний движок не выбран — добавьте его в „Провайдеры“ "
                       + "или переключитесь на встроенный")
                : qsTr("Модель не выбрана — откройте «Аудио → Распознавание "
                       + "речи → Модели»")
        }
        // Встроенный движок без файла модели: подсказка ведёт прямо в каталог
        // моделей. У внешнего CLI модель — его собственное дело.
        if (!external) {
            const path = String(provider.model).trim()
            if (path.length === 0 || !Files.isFile("file://" + path)) {
                return qsTr("Модель не выбрана — откройте «Аудио → Распознавание "
                            + "речи → Модели»")
            }
        }
        const name = String(provider.name)
        const status = win.statusEntry(provider.id)
        if (status.state === "offline") {
            return status.error.length > 0
                ? qsTr("%1 недоступен: %2").arg(name).arg(status.error)
                : qsTr("%1 недоступен — проверьте настройки провайдера").arg(name)
        }
        return ""
    }

    // ---------- провайдеры (для перевода) ----------
    // Копия providers.profiles в нормализованном виде (как в окне настроек).
    // Config.value() не реактивен: список читается только в момент запроса.
    function readProviderProfiles() {
        win.providersRevision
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
                model: win.textOf(p.model, ""),
                path: win.textOf(p.path, ""),
                // у tesseract — строка ("rus+eng"), у STT — массив кодов
                lang: p.lang !== undefined && p.lang !== null ? p.lang : ""
            })
        }
        return out
    }

    function providerById(id) {
        win.providersRevision
        const list = win.readProviderProfiles()
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === String(id))
                return list[i]
        }
        return null
    }

    // P-02: определить chat template моделей из профилей (текст и картинки).
    // Запросы идут только к локальным серверам; результат кэшируется в C++ и
    // пишется в лог «Диагностики». Используется будущим разрезом промпта (P-01).
    function detectChatTemplates() {
        const profiles = win.textProfiles.concat(win.imageProfiles)
        for (let i = 0; i < profiles.length; ++i) {
            const profile = profiles[i]
            const model = String(profile.model || "").trim()
            if (model.length === 0)
                continue
            const provider = win.providerById(profile.providerId)
            if (provider === null)
                continue
            Templates.detect(String(provider.id), String(provider.type),
                             String(provider.url), model)
        }
    }

    // ---------- статусы провайдеров (probe как в настройках) ----------
    function statusEntry(id) {
        const entry = win.providerStatus[id]
        return entry === undefined ? { state: "idle", items: [], error: "" } : entry
    }

    function statusColorOf(state) {
        if (state === "online")
            return th.ok
        if (state === "offline")
            return th.danger
        if (state === "checking")
            return th.warn
        return th.faint
    }

    function setProviderStatus(id, state, items, error) {
        const next = {}
        for (const key in win.providerStatus)
            next[key] = win.providerStatus[key]
        next[id] = { state: state, items: items === undefined ? [] : items,
                     error: error === undefined ? "" : error }
        win.providerStatus = next
        win.providerStatusRevision++
    }

    function probeProviders() {
        const list = win.readProviderProfiles()
        for (let i = 0; i < list.length; ++i) {
            const p = list[i]
            win.setProviderStatus(String(p.id), "checking", [], "")
            Providers.probe(String(p.id), String(p.type), String(p.url),
                            String(p.path), parseInt(p.timeout) || 5,
                            win.probeTargetFor(String(p.id)), String(p.model))
        }
    }

    // Целевой язык для проверки провайдера (B-04): у Lingva проверяется
    // реальное направление — из активного профиля, иначе из первого профиля
    // на этом провайдере.
    function probeTargetFor(providerId) {
        const list = win.textProfiles
        const activeId = win.textOf(Config.value("text.activeId", ""), "")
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

    function scheduleProbeProviders() {
        if (!win.visible)
            return
        probeDebounce.start()
    }

    onProviderStatusRevisionChanged: win.ensureActiveProfile()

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
    function startTranslationRequest(profile, provider, prompt, text, systemPrompt) {
        const model = String(win.textOf(profile.model, "")).trim().length > 0
                    ? String(profile.model).trim() : String(win.textOf(provider.model, "")).trim()
        win.pendingRequestId = Translator.translate(
                    provider.id, provider.type, provider.url, model,
                    prompt, text, String(win.textOf(profile.to, "ru")).toLowerCase(),
                    profile.disableReasoning !== false, profile.timeout,
                    win.clampTemperature(profile.temperature, 0),
                    systemPrompt === undefined ? "" : String(systemPrompt))
        return win.pendingRequestId.length > 0
    }

    // Сброс перевода: при закрытии/смене файлов чужой finished не должен
    // попасть в новый результат. showHint === true (кнопка «Отменить») —
    // placeholder правого поля на пару секунд показывает «Перевод отменён».
    function cancelTranslation(showHint) {
        const wasTranslating = win.translating
        const wasOcr = win.pendingOcrRequestId.length > 0 || win.ocrFileIndex >= 0
                       || win.pendingImageTranslationId.length > 0
                       || win.pendingSttRequestId.length > 0 || win.sttFileIndex >= 0
        if (win.pendingRequestId.length > 0)
            Translator.abort(win.pendingRequestId)
        win.pendingRequestId = ""
        // MT-перевод распознанного текста картинки — своя цепочка.
        if (win.pendingImageTranslationId.length > 0)
            Translator.abort(win.pendingImageTranslationId)
        win.pendingImageTranslationId = ""
        win.pendingImageTranslationIndex = -1
        if (win.pendingOcrRequestId.length > 0)
            Ocr.abort(win.pendingOcrRequestId)
        win.pendingOcrRequestId = ""
        win.ocrFileIndex = -1
        if (win.pendingSttRequestId.length > 0)
            Stt.abort(win.pendingSttRequestId)
        win.pendingSttRequestId = ""
        win.sttFileIndex = -1
        win.fileQueue = []
        win.activeFileIndex = -1
        win.activeChunk = null
        win.chunkParts = {}
        win.textChunkIndex = 0
        win.textChunkCount = 0
        win.translating = false
        win.resetTransientStates()
        if (showHint === true && wasTranslating) {
            win.cancelHintText = wasOcr ? qsTr("Обработка отменена") : qsTr("Перевод отменён")
            win.cancelHint = true
            cancelHintTimer.restart()
        }
    }

    // Отмена оставляет файлы в «в очереди»/«Перевод…» навсегда — снимаем
    // промежуточные статусы (готово/ошибка не трогаем).
    function resetTransientStates() {
        let changed = false
        const transient = ["queued", "translating", "vision", "tesseract", "post",
                           "stt", "convert", "transcribe"]
        const list = win.sourceFiles.slice()
        for (let i = 0; i < list.length; ++i) {
            const f = list[i]
            if (transient.indexOf(f.state) >= 0) {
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
    // Правая очистка: только результаты. Исходники и их статусы не трогаем
    // (статус «готово» без результата показывается нейтрально).
    function clearResults() {
        win.cancelTranslation()
        win.resultFiles = []
        win.viewIndex = -1
        if (!win.fileMode || win.imageFieldMode)
            dstText.text = ""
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
        // Одиночный перевод всегда заменяет прошлый результат: вид правой
        // панели выбирается по resultFiles/viewIndex, поэтому без сброса
        // старые файловые результаты (например, от картинки) прячут dstText.
        win.resultFiles = []
        win.viewIndex = -1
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
        // результаты от прошлых, уже очищенных исходников не должны
        // раздувать resultFiles и прятать вывод одиночного файла
        win.pruneOrphanResults()
        // картинки: список недоступен, просмотр файла не нужен
        if (win.allImages)
            win.viewIndex = -1
        let queue = []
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
                // Один элемент очереди на картинку; порядок файлов сохраняется.
                const imageProblem = win.imageReadiness(win.activeProfileFor("image"))
                if (imageProblem.length > 0)
                    win.setSourceState(i, "error", imageProblem)
                else
                    queue.push({ fileIndex: i, ocr: true, chunkIndex: 0, chunkCount: 0,
                                 text: "", tail: "" })
            } else if (win.isAudioFile(f.ext)) {
                // Один элемент очереди на аудиофайл: расшифровка внешним CLI
                // Handy (этап 1 — без профилей диктовки).
                const audioProblem = win.audioReadiness()
                if (audioProblem.length > 0)
                    win.setSourceState(i, "error", audioProblem)
                else
                    queue.push({ fileIndex: i, audio: true, chunkIndex: 0, chunkCount: 0,
                                 text: "", tail: "" })
            }
        }
        if (queue.length === 0)
            return

        // Текстовые элементы: если профиль перевода не готов, они получают
        // ошибку, а картинки/аудио (свой движок) продолжают очередь.
        let hasTextItems = false
        for (let i = 0; i < queue.length; ++i) {
            if (queue[i].ocr !== true && queue[i].audio !== true)
                hasTextItems = true
        }
        if (hasTextItems) {
            const problem = win.translateReadiness(win.activeProfile)
            if (problem.length > 0) {
                const kept = []
                const marked = {}
                for (let i = 0; i < queue.length; ++i) {
                    const item = queue[i]
                    if (item.ocr === true || item.audio === true) {
                        kept.push(item)
                        continue
                    }
                    if (marked[item.fileIndex] === true)
                        continue
                    marked[item.fileIndex] = true
                    win.setSourceState(item.fileIndex, "error", problem)
                }
                queue = kept
                if (queue.length === 0)
                    return
            }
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
        if (win.pendingRequestId.length > 0 || win.pendingOcrRequestId.length > 0
                || win.pendingImageTranslationId.length > 0
                || win.pendingSttRequestId.length > 0)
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

        // Картинка: отдельный движок (tesseract/vision), перевод не участвует.
        if (item.ocr === true) {
            win.startOcr(item)
            return
        }

        // Аудио: расшифровка внешним CLI Handy, перевод не участвует.
        if (item.audio === true) {
            win.startStt(item)
            return
        }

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

        const split = win.renderPromptSplit(item.text, profile)
        if (!win.startTranslationRequest(profile, provider, split.user, item.text, split.system)) {
            win.failChunk(item, qsTr("не удалось создать запрос"))
        }
    }

    // ---------- распознавание картинки (Ocr) ----------
    // Дефолтные промпты — ключи image.defaultPrompt / image.defaultFallbackPrompt;
    // запасной вариант отдаёт C++ (ConfigStore), копий шаблона в QML нет (P-14).
    function imageDefaultPrompt() {
        return win.textOf(Config.value("image.defaultPrompt", ""), Config.defaultImagePrompt())
    }

    function imageDefaultFallbackPrompt() {
        return win.textOf(Config.value("image.defaultFallbackPrompt", ""),
                          Config.defaultImageFallbackPrompt())
    }

    // Язык результата картинок — глобальный image.to (селектор в главном окне).
    function imageTargetCode() {
        // Config.value() не реактивен: profileRevision — повод пересчитать
        // язык результата (селектор в главном окне) после setValue("image.to").
        const _rev = win.profileRevision
        return win.textOf(Config.value("image.to", ""), "ru").toLowerCase()
    }

    // Использовать ли системные языковые данные tesseract (тумблер «Системные»
    // в менеджере моделей; по умолчанию да).
    function tessdataUseSystem() {
        const _rev = win.profileRevision
        return Config.value("tessdata.showSystem", true) === true
    }

    // Подстановки: {lang} — язык документа, {target_lang} — английское название
    // целевого языка (для промпта), {target_code} — его код; неизвестные не трогаем.
    // {text} подставляет C++ на шаге пост-обработки OCR-текста.
    function renderImagePrompt(profile) {
        if (profile === null || profile === undefined)
            return ""
        let template = String(profile.prompt)
        if (template.length === 0)
            template = win.imageDefaultPrompt()
        // Язык результата — общий image.to (селектор в главном окне).
        const code = win.imageTargetCode()
        const values = {
            target_lang: win.languageNameEn(code),
            target_code: code
        }
        return template.replace(/\{([a-zA-Z_][a-zA-Z0-9_]*)\}/g, function (match, name) {
            return Object.prototype.hasOwnProperty.call(values, name) ? values[name] : match
        })
    }

    // Промпт шага пост-обработки (tesseract → текст): свой шаблон с просьбой
    // починить артефакты OCR; пусто в профиле = image.defaultFallbackPrompt.
    function renderFallbackPrompt(profile) {
        if (profile === null || profile === undefined)
            return ""
        let template = String(profile.fallbackPrompt)
        if (template.length === 0)
            template = win.imageDefaultFallbackPrompt()
        const code = win.imageTargetCode()
        const values = {
            target_lang: win.languageNameEn(code),
            target_code: code
        }
        return template.replace(/\{([a-zA-Z_][a-zA-Z0-9_]*)\}/g, function (match, name) {
            return Object.prototype.hasOwnProperty.call(values, name) ? values[name] : match
        })
    }

    // Запуск OCR/vision для файла-картинки: активный image-профиль, его провайдер
    // и tesseract-fallback. Результат придёт сигналом Ocr.finished.
    function startOcr(item) {
        const index = item.fileIndex
        try {
            const profile = win.activeProfileFor("image")
            const provider = profile !== null ? win.providerById(profile.providerId) : null
            const problem = win.imageReadiness(profile)
            if (problem.length > 0 || provider === null) {
                win.failOcr(item, problem.length > 0 ? problem : qsTr("Провайдер не найден"))
                return
            }
            if (index < 0 || index >= win.sourceFiles.length) {
                win.failOcr(item, qsTr("файл не найден"))
                return
            }

            // Сначала все значения запроса: если что-то бросит исключение,
            // состояние ещё не выставлено и очередь не залипнет.
            const mt = win.isTranslatorType(String(provider.type))
            const fallbackMode = win.fallbackModeOf(profile)
            const useFallback = fallbackMode !== "none"
            const forceOcr = fallbackMode === "forceOcr" || fallbackMode === "forceTranslate"
            const tess = win.tesseractProfile()
            const prompt = win.renderImagePrompt(profile)
            // "translate" — OCR + отдельный промпт пост-обработки (обычно
            // перевод), "ocr" — сырой текст, "none" — ошибка ИИ как есть;
            // force* — тот же результат, но без запроса к vision.
            const postPrompt = win.renderFallbackPrompt(profile)
            const postProcess = (fallbackMode === "translate"
                                 || fallbackMode === "forceTranslate")
                                && postPrompt.trim().length > 0
            // MT-провайдер картинок: vision нет — только Tesseract, без
            // промптов/модели; перевод распознанного текста — после OCR.
            const params = {
                providerId: String(provider.id),
                type: String(provider.type),
                url: String(provider.url),
                path: String(provider.path),
                model: mt ? "" : win.imageModel(profile),
                prompt: mt ? "" : prompt,
                postPrompt: mt ? "" : postPrompt,
                imagePath: Files.path(win.sourceFiles[index].url),
                lang: tess !== null ? tess.lang : "",
                tessdataDir: tess !== null ? tess.tessdata : "",
                fallbackType: useFallback ? "tesseract" : "",
                fallbackUrl: "",
                fallbackPath: tess !== null ? tess.path : "tesseract",
                fallbackTimeoutSec: tess !== null ? tess.timeout : 60,
                preprocess: tess !== null ? tess.preprocess : true,
                useSystemTessdata: win.tessdataUseSystem(),
                disableReasoning: profile.disableReasoning !== false,
                postProcessOcr: mt ? false : postProcess,
                forceTesseract: mt ? true : forceOcr,
                timeoutSec: profile.timeout,
                temperature: win.clampTemperature(profile.temperature, 1),
                maxSide: win.clampImageSide(profile.maxSide)
            }

            win.ocrFileIndex = index
            win.translating = true
            win.setSourceState(index, (mt || forceOcr) ? "tesseract" : "vision", "")
            win.pendingOcrRequestId = Ocr.process(params)
        } catch (e) {
            // Сбой подготовки/запуска: не оставляем залипший статус "vision",
            // файл — ошибка, очередь идёт к следующему элементу.
            if (win.pendingOcrRequestId.length > 0) {
                Ocr.abort(win.pendingOcrRequestId)
                win.pendingOcrRequestId = ""
            }
            win.ocrFileIndex = -1
            win.translating = true
            if (index >= 0 && index < win.sourceFiles.length)
                win.setSourceState(index, "error",
                                   qsTr("Не удалось запустить распознавание: %1").arg(String(e)))
            win.startNextChunk()
        }
    }

    function failOcr(item, error) {
        win.pendingOcrRequestId = ""
        win.ocrFileIndex = -1
        if (item !== null && item !== undefined && item.fileIndex >= 0)
            win.setSourceState(item.fileIndex, "error", error)
        win.startNextChunk()
    }

    // Профиль изображений на MT-провайдере (LibreTranslate/Lingva) или null:
    // vision не используется — Tesseract читает, Translator переводит.
    function imageMtProfile() {
        const profile = win.activeProfileFor("image")
        if (profile === null || profile === undefined)
            return null
        const provider = win.providerById(profile.providerId)
        if (provider === null || !win.isTranslatorType(String(provider.type)))
            return null
        return profile
    }

    // OCR-текст картинки → перевод MT-провайдером профиля изображений.
    // true — запрос создан (результат придёт в onImageTranslationFinished).
    function startImageTranslation(index, text) {
        const profile = win.imageMtProfile()
        if (profile === null)
            return false
        // «Только OCR» в MT-профиле: распознанный текст остаётся без перевода.
        if (win.fallbackModeOf(profile) === "forceOcr")
            return false
        const provider = win.providerById(profile.providerId)
        const id = Translator.translate(
                    provider.id, provider.type, provider.url, "", "",
                    String(text), String(win.imageTargetCode()).toLowerCase(), true,
                    profile.timeout, 0, "")
        if (id.length === 0)
            return false
        win.pendingImageTranslationId = id
        win.pendingImageTranslationIndex = index
        win.setSourceState(index, "translating", "")
        return true
    }

    // Ocr.finished: результат картинки — текст в правой панели (upsertResult).
    function onOcrFinished(requestId, ok, text, error) {
        if (requestId !== win.pendingOcrRequestId)
            return
        const index = win.ocrFileIndex
        win.pendingOcrRequestId = ""
        win.ocrFileIndex = -1
        // MT-провайдер: распознанный текст ещё переводится (очередь ждёт).
        if (ok && index >= 0 && index < win.sourceFiles.length
                && win.startImageTranslation(index, text))
            return
        if (index >= 0 && index < win.sourceFiles.length) {
            const f = win.sourceFiles[index]
            if (ok) {
                win.upsertResult(f, text)
                win.setSourceState(index, "done", "")
            } else {
                win.setSourceState(index, "error", error)
            }
        }
        win.startNextChunk()
    }

    // ---------- расшифровка аудио (STT) ----------
    // Движок выбирается типом провайдера: transcribecpp (локальный, модель
    // .gguf) или handy (внешний CLI). Декодирование/ресемплинг делает C++.
    function startStt(item) {
        const index = item.fileIndex
        try {
            if (index < 0 || index >= win.sourceFiles.length) {
                win.failStt(item, qsTr("файл не найден"))
                return
            }
            const provider = win.sttProvider()
            const problem = win.audioReadiness()
            if (provider === null || problem.length > 0) {
                win.failStt(item, problem.length > 0 ? problem : qsTr("Провайдер STT не найден"))
                return
            }
            const rawTimeout = parseInt(provider.timeout)
            // Язык для движка: только явный выбор в «Настройках распознавания»
            // (modelLang). Чипы lang — подсказка для фильтра моделей, не для
            // инференса: GigaAM (только ru) на "ru" отвечает "unsupported language".
            const modelLang = String(provider.modelLang)
            const params = {
                path: Files.path(win.sourceFiles[index].url),
                engine: String(provider.type) === "transcribecpp" ? "transcribecpp" : "handy",
                command: String(provider.path),
                model: String(provider.model),
                language: (modelLang === "" || modelLang === "auto") ? "" : modelLang,
                timeoutSec: isNaN(rawTimeout) || rawTimeout <= 0
                            ? 300 : Math.min(3600, Math.max(1, rawTimeout))
            }
            win.sttFileIndex = index
            win.translating = true
            win.setSourceState(index, "stt", "")
            win.pendingSttRequestId = Stt.process(params)
        } catch (e) {
            // Сбой подготовки/запуска: не оставляем залипший статус,
            // файл — ошибка, очередь идёт к следующему элементу.
            if (win.pendingSttRequestId.length > 0) {
                Stt.abort(win.pendingSttRequestId)
                win.pendingSttRequestId = ""
            }
            win.sttFileIndex = -1
            win.translating = true
            if (index >= 0 && index < win.sourceFiles.length)
                win.setSourceState(index, "error",
                                   qsTr("Не удалось запустить расшифровку: %1").arg(String(e)))
            win.startNextChunk()
        }
    }

    function failStt(item, error) {
        win.pendingSttRequestId = ""
        win.sttFileIndex = -1
        if (item !== null && item !== undefined && item.fileIndex >= 0)
            win.setSourceState(item.fileIndex, "error", error)
        win.startNextChunk()
    }

    // ---------- диктовка с микрофона (этап 5a) ----------
    // Поведение кнопки: toggle | hold | until-silence (авто-стоп по тишине —
    // детектор в Recorder, пауза dictation.silenceMs).
    function dictationMode() {
        win.audioRevision
        const mode = String(Config.value("dictation.buttonMode", "toggle"))
        return mode.length > 0 ? mode : "toggle"
    }

    function dictationCancelOnEsc() {
        win.audioRevision
        return Config.value("dictation.cancelOnEsc", true) !== false
    }

    function dictationTip() {
        if (win.dictationBusy)
            return qsTr("Распознаю запись…")
        const mode = win.dictationMode()
        if (Recorder.recording) {
            if (mode === "hold")
                return qsTr("Отпустите кнопку, чтобы расшифровать")
            return qsTr("Остановить запись и расшифровать")
        }
        if (mode === "hold")
            return qsTr("Удерживайте кнопку, чтобы диктовать")
        if (mode === "until-silence")
            return qsTr("Диктовать текст (остановится после паузы)")
        return qsTr("Диктовать текст")
    }

    // 0:12 — таймер записи рядом с кнопкой.
    function dictationElapsedText(ms) {
        const total = Math.max(0, Math.round(Number(ms) / 1000))
        const minutes = Math.floor(total / 60)
        const seconds = total % 60
        return minutes + ":" + (seconds < 10 ? "0" : "") + seconds
    }

    function startDictation() {
        if (win.dictationBusy || Recorder.recording)
            return
        const problem = win.audioReadiness()
        if (problem.length > 0) {
            win.showNotice(problem, true)
            return
        }
        if (!Recorder.start())
            win.showNotice(Recorder.lastError.length > 0
                           ? Recorder.lastError : qsTr("Не удалось включить микрофон"), true)
    }

    function stopDictation() {
        if (Recorder.recording)
            Recorder.stop()
    }

    function cancelDictation() {
        if (!Recorder.recording)
            return
        Recorder.cancel()
        win.showNotice(qsTr("Запись отменена"), false)
    }

    // Recorder.captured → Stt.processPcm по активному профилю STT.
    function onDictationCaptured(pcm, sampleRate) {
        const provider = win.sttProvider()
        const problem = win.audioReadiness()
        if (provider === null || problem.length > 0) {
            win.showNotice(problem.length > 0 ? problem : qsTr("Провайдер STT не найден"), true)
            return
        }
        const rawTimeout = parseInt(provider.timeout)
        const modelLang = String(provider.modelLang)
        const params = {
            engine: String(provider.type) === "transcribecpp" ? "transcribecpp" : "handy",
            command: String(provider.path),
            model: String(provider.model),
            language: (modelLang === "" || modelLang === "auto") ? "" : modelLang,
            timeoutSec: isNaN(rawTimeout) || rawTimeout <= 0
                        ? 300 : Math.min(3600, Math.max(1, rawTimeout))
        }
        try {
            win.dictationBusy = true
            win.dictationRequestId = Stt.processPcm(pcm, sampleRate, params)
        } catch (e) {
            win.dictationBusy = false
            win.dictationRequestId = ""
            win.showNotice(qsTr("Не удалось запустить распознавание: %1").arg(String(e)), true)
        }
    }

    // Текст диктовки — в левое поле: в позицию курсора, если поле в фокусе,
    // иначе в конец; пустое поле — просто текст.
    function insertDictationText(text) {
        const value = String(text).trim()
        if (value.length === 0) {
            win.showNotice(qsTr("Ничего не распознано"), false)
            return
        }
        if (win.fileMode) {
            win.showNotice(qsTr("Диктовка недоступна в режиме файлов"), true)
            return
        }
        if (srcText.activeFocus && srcText.selectedText.length === 0
                && srcText.cursorPosition >= 0) {
            const at = srcText.cursorPosition
            const before = srcText.text.slice(0, at)
            const after = srcText.text.slice(at)
            const prefix = before.length > 0 && !/\s$/.test(before) ? " " : ""
            const suffix = after.length > 0 && !/^\s/.test(after) ? " " : ""
            srcText.insert(at, prefix + value + suffix)
            return
        }
        const body = srcText.text.replace(/\s+$/, "")
        srcText.text = body.length > 0 ? body + " " + value : value
    }

    function onDictationFinished(requestId, ok, text, error) {
        if (requestId !== win.dictationRequestId)
            return
        win.dictationRequestId = ""
        win.dictationBusy = false
        if (ok)
            win.insertDictationText(text)
        else if (error.length > 0)
            win.showNotice(error, true)
    }

    // Stt.finished: расшифровка — текст в правой панели (upsertResult).
    function onSttFinished(requestId, ok, text, error) {
        if (requestId !== win.pendingSttRequestId)
            return
        const index = win.sttFileIndex
        win.pendingSttRequestId = ""
        win.sttFileIndex = -1
        if (index >= 0 && index < win.sourceFiles.length) {
            const f = win.sourceFiles[index]
            if (ok) {
                win.upsertResult(f, text)
                win.setSourceState(index, "done", "")
            } else {
                win.setSourceState(index, "error", error)
            }
        }
        win.startNextChunk()
    }

    // Перевод распознанного текста картинки завершён: результат в правую панель,
    // затем очередь идёт к следующему элементу.
    function onImageTranslationFinished(ok, text, error) {
        const index = win.pendingImageTranslationIndex
        win.pendingImageTranslationId = ""
        win.pendingImageTranslationIndex = -1
        if (index >= 0 && index < win.sourceFiles.length) {
            const f = win.sourceFiles[index]
            if (ok) {
                win.upsertResult(f, text)
                win.setSourceState(index, "done", "")
            } else {
                win.setSourceState(index, "error", error)
            }
        }
        win.startNextChunk()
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
    // Нативные названия языков + код: единый список в C++ (src/languages.cpp,
    // Config.languages) — его же использует диалог настроек распознавания.
    readonly property var languageTable: Config.languages

    // Дефолтный промпт — ключ text.defaultPrompt; запасной вариант берём из C++
    // (ConfigStore::defaultTextPrompt) — копий шаблона в QML нет (P-14).
    readonly property string defaultPrompt: {
        win.profileRevision
        return win.textOf(Config.value("text.defaultPrompt", ""), Config.defaultTextPrompt())
    }

    // Нативное название языка по коду из languageTable; код вне списка —
    // верхним регистром (как в LangSelector), пустой код — пустая строка.
    function languageName(code) {
        if (code === undefined || code === null)
            return ""
        const wanted = String(code).toLowerCase()
        for (let i = 0; i < win.languageTable.length; ++i) {
            if (String(win.languageTable[i].code).toLowerCase() === wanted)
                return win.languageTable[i].name
        }
        return wanted.length > 0 ? wanted.toUpperCase() : ""
    }

    // Английское название для промпта: TranslateGemma и другие модели ждут
    // «Estonian», а не «Eesti»; в UI остаётся нативное название.
    function languageNameEn(code) {
        if (code === undefined || code === null)
            return ""
        const wanted = String(code).toLowerCase()
        for (let i = 0; i < win.languageTable.length; ++i) {
            const item = win.languageTable[i]
            if (String(item.code).toLowerCase() === wanted && item.en !== undefined)
                return String(item.en)
        }
        return win.languageName(code)
    }

    // Готовый промпт перевода для активного (или переданного) профиля:
    // {target_lang} — английское название (для промпта), {target_code} — код, {text} — исходный
    // текст. Неизвестные плейсхолдеры остаются как есть. Пока не вызывается из
    // «Обработать» — здесь будет HTTP-перевод по активному профилю.
    function renderPrompt(text, profile) {
        const p = profile !== undefined ? profile : win.activeProfile
        const hasProfile = p !== null && p !== undefined
        const template = hasProfile ? win.textOf(p.prompt, win.defaultPrompt) : win.defaultPrompt
        const code = hasProfile ? win.textOf(p.to, "ru").toLowerCase() : "ru"
        const values = {
            target_lang: win.languageNameEn(code),
            target_code: code,
            text: String(text)
        }
        const rendered = template.replace(/\{([a-zA-Z_][a-zA-Z0-9_]*)\}/g, function (match, name) {
            return Object.prototype.hasOwnProperty.call(values, name) ? values[name] : match
        })
        // Как в crow-translate: если в шаблоне нет {text}, текст дописывается в конец.
        return template.indexOf("{text}") >= 0 ? rendered : rendered + "\n\n\n" + String(text)
    }

    // P-01: разрез промпта по {text} на system и user. Режим профиля:
    // "auto" — system только если детект шаблона (Templates) подтвердил
    // поддержку, "system" — всегда, "user" — как раньше, одним сообщением.
    function renderPromptSplit(text, profile) {
        const p = profile !== undefined ? profile : win.activeProfile
        const hasProfile = p !== null && p !== undefined
        const template = hasProfile ? win.textOf(p.prompt, win.defaultPrompt) : win.defaultPrompt
        const mode = hasProfile ? win.textOf(p.promptMode, "auto") : "user"
        const full = win.renderPrompt(text, profile)

        let useSystem = mode === "system"
        if (mode === "auto" && hasProfile) {
            const info = Templates.info(String(p.providerId), win.textOf(p.model, ""))
            useSystem = info.supportsSystem === true
        }
        if (!useSystem)
            return { system: "", user: full }

        const code = hasProfile ? win.textOf(p.to, "ru").toLowerCase() : "ru"
        const values = {
            target_lang: win.languageNameEn(code),
            target_code: code
        }
        const renderVars = function (value) {
            return value.replace(/\{([a-zA-Z_][a-zA-Z0-9_]*)\}/g, function (match, name) {
                return Object.prototype.hasOwnProperty.call(values, name) ? values[name] : match
            })
        }

        const marker = template.indexOf("{text}")
        if (marker < 0) {
            // Нет {text}: инструкция целиком в system, исходный текст — в user.
            return { system: renderVars(template), user: String(text) }
        }
        const system = renderVars(template.substring(0, marker)).trim()
        const user = renderVars(template.substring(marker).replace("{text}", String(text)))
        if (system.length === 0)
            return { system: "", user: full }
        return { system: system, user: user }
    }

    // код языка — всегда нижним регистром (как в text.profiles)
    readonly property string resultLanguageCode: win.inputKind === "image"
                                                ? win.imageTargetCode()
                                                : (win.activeProfile !== null
                                                   ? String(win.activeProfile.to).toLowerCase() : "")

    // Показываемые по умолчанию языки (прежний список); остальные добавляются
    // в настройках из полной таблицы.
    readonly property var defaultResultLanguages: ["ru", "en", "de", "fr", "es", "it",
                                                   "pl", "uk", "tr", "zh", "ja", "ko",
                                                   "ar", "pt", "cs", "nl", "sv"]

    // Выбранные в настройках языки результата (ui.resultLanguages);
    // пустой список/нет ключа — набор по умолчанию.
    readonly property var resultLanguageFilter: {
        win.resultLanguagesRevision
        const raw = Config.value("ui.resultLanguages", [])
        const list = []
        // Config.value() отдаёт sequence: Array.isArray/map недоступны.
        if (raw !== undefined && raw !== null && raw.length !== undefined) {
            for (let i = 0; i < raw.length; ++i)
                list.push(String(raw[i]).toLowerCase())
        }
        return list.length > 0 ? list : win.defaultResultLanguages
    }

    // Коды языков MT-провайдеров (LibreTranslate/Lingva) отличаются от таблицы
    // языков (она собрана под TranslateGemma) — синхронно с mtTargetCode
    // в src/translator.cpp. На вход — код в нижнем регистре.
    function mtTargetCode(type, code) {
        const c = String(code).toLowerCase()
        if (type === "libretranslate") {
            if (c === "zh" || c === "zh-hans" || c === "zh-cn" || c === "zh-sg")
                return "zh-Hans"
            if (c === "zt" || c === "zh-hant" || c === "zh-tw" || c === "zh-hk")
                return "zh-Hant"
            if (c === "no" || c === "nb" || c === "nn")
                return "nb"
            if (c === "fil" || c === "fil-ph" || c === "tl")
                return "tl"
            if (c === "pt-br")
                return "pt-BR"
            return c
        }
        if (type === "lingva") {
            if (c === "zh" || c === "zh-hans" || c === "zh-cn" || c === "zh-sg")
                return "zh-CN"
            if (c === "zt" || c === "zh-hant" || c === "zh-tw" || c === "zh-hk")
                return "zh-TW"
            if (c === "fil" || c === "fil-ph" || c === "tl")
                return "tl"
            if (c === "no" || c === "nb")
                return "no"
            return c
        }
        return c
    }

    // Языки, которые реально поддерживает MT-провайдер активного профиля:
    // { type, codes } (codes — нижним регистром) или null — не фильтровать
    // (профиль не MT либо проверка не дала списка: ещё не проверялся/офлайн).
    function mtLanguageFilter() {
        win.providerStatusRevision
        const profile = win.inputKind === "image" ? win.activeProfileFor("image")
                                                  : win.activeProfile
        if (profile === null || profile === undefined)
            return null
        const provider = win.providerById(profile.providerId)
        if (provider === null || !win.isTranslatorType(String(provider.type)))
            return null
        const items = win.statusEntry(String(provider.id)).items
        const codes = []
        for (let i = 0; i < items.length; ++i)
            codes.push(String(items[i]).toLowerCase())
        return codes.length > 0 ? { type: String(provider.type), codes: codes } : null
    }

    // Профиль может хранить код вне списка — добавляем его первым, чтобы
    // значение не терялось ни в подписи, ни в списке.
    readonly property var resultLanguages: {
        const code = String(win.resultLanguageCode).toLowerCase()
        const filter = win.resultLanguageFilter
        let list = win.languageTable.slice()
        if (filter.length > 0)
            list = list.filter(item => filter.indexOf(String(item.code).toLowerCase()) >= 0)
        // MT-провайдер: убираем языки, которых он не знает (коды сверяем после
        // канонизации и без учёта регистра). Пустой items — показываем всё.
        const mt = win.mtLanguageFilter()
        if (mt !== null) {
            const supported = list.filter(item =>
                    mt.codes.indexOf(win.mtTargetCode(mt.type, String(item.code)).toLowerCase()) >= 0)
            if (supported.length > 0)
                list = supported
        }
        if (code.length === 0 || list.some(item => String(item.code).toLowerCase() === code))
            return list
        return [{ code: code, name: win.languageName(code) }].concat(list)
    }

    readonly property bool showResultLanguage: (win.inputKind === "text"
                                                && win.activeProfile !== null)
                                               || win.inputKind === "image"

    // Выбор языка: для картинок — image.to, для текста — to активного профиля.
    function setResultLanguage(code) {
        const target = String(code).toLowerCase()
        if (target.length === 0)
            return
        if (win.inputKind === "image") {
            if (win.imageTargetCode() !== target)
                Config.setValue("image.to", target)
            return
        }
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
            // Запись только через setProfiles: пустой список поверх непустого и
            // нечитаемое значение он не затрёт (см. src/configstore.cpp).
            if (!Config.setProfiles("text.profiles", list, "main.setResultLanguage"))
                console.warn("text.profiles: язык результата не сохранён — запись отклонена")
            return
        }
    }

    Connections {
        target: Config
        function onChanged(key) {
            if (key.indexOf("text.") === 0 || key.indexOf("image.") === 0) {
                win.profileRevision++
                win.ensureActiveProfile()
            } else if (key.indexOf("providers.") === 0) {
                win.providersRevision++
                win.scheduleProbeProviders()
            } else if (key === "ui.theme") {
                win.applyTheme()
            } else if (key === "ui.resultLanguages") {
                win.resultLanguagesRevision++
            } else if (key.indexOf("audio.") === 0 || key.indexOf("dictation.") === 0) {
                win.audioRevision++
            }
        }
    }

    Connections {
        target: Translator
        function onFinished(requestId, ok, text, error) {
            // MT-перевод распознанного текста картинки — отдельная цепочка.
            if (win.pendingImageTranslationId.length > 0
                    && requestId === win.pendingImageTranslationId) {
                win.onImageTranslationFinished(ok, text, error)
                return
            }
            win.onTranslationFinished(requestId, ok, text, error)
        }
    }

    // Ошибки синтеза речи — в шапку окна (как итог сохранения).
    Connections {
        target: Tts
        function onErrorOccurred(message) {
            win.showNotice(message, true)
        }
    }

    // Проверка провайдеров главного окна: точки в баре и фильтр профилей.
    Connections {
        target: Providers
        function onStarted(id) {
            win.setProviderStatus(id, "checking", [], "")
        }
        function onFinished(id, online, items, error) {
            win.setProviderStatus(id, online ? "online" : "offline", items, error)
        }
        // Локальный STT без модели — не ошибка: статус остаётся idle, пояснение
        // попадает в подсказку («модель не выбрана»).
        function onIdle(id, note) {
            win.setProviderStatus(id, "idle", [], note)
        }
    }

    Timer {
        id: probeDebounce
        interval: 400
        repeat: false
        onTriggered: win.probeProviders()
    }

    onVisibleChanged: {
        if (win.visible)
            win.scheduleProbeProviders()
    }

    // OCR-цепочка: этапы для статусов в левом списке и финальный результат.
    Connections {
        target: Ocr
        function onStageChanged(requestId, stage) {
            if (requestId !== win.pendingOcrRequestId || win.ocrFileIndex < 0)
                return
            win.setSourceState(win.ocrFileIndex, stage, "")
        }
        function onFinished(requestId, ok, text, error) {
            win.onOcrFinished(requestId, ok, text, error)
        }
    }

    // Диктовка: захват с микрофона и ошибки устройства.
    Connections {
        target: Recorder
        function onCaptured(pcm, sampleRate) {
            win.onDictationCaptured(pcm, sampleRate)
        }
        function onErrorOccurred(message) {
            win.showNotice(message, true)
        }
    }

    // STT-цепочка: этапы (конвертация/расшифровка) и финальный результат.
    // Запросы диктовки идут по отдельному id — не путаются с файловой очередью.
    Connections {
        target: Stt
        function onStageChanged(requestId, stage) {
            if (requestId !== win.pendingSttRequestId || win.sttFileIndex < 0)
                return
            win.setSourceState(win.sttFileIndex, stage, "")
        }
        function onFinished(requestId, ok, text, error) {
            if (requestId === win.dictationRequestId) {
                win.onDictationFinished(requestId, ok, text, error)
                return
            }
            win.onSttFinished(requestId, ok, text, error)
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
            if (settingsWindow !== null) {
                settingsWindow.languageTable = win.languageTable
                settingsWindow.defaultResultLanguages = win.defaultResultLanguages
            }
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

    // Esc отменяет запись без расшифровки (dictation.cancelOnEsc); включён
    // только во время записи, чтобы не мешать диалогам.
    Shortcut {
        sequence: "Esc"
        enabled: Recorder.recording && win.dictationCancelOnEsc()
        onActivated: win.cancelDictation()
    }
    Shortcut { sequences: ["Ctrl+T"]; onActivated: win.toggleTheme() }
    Shortcut { sequences: ["Ctrl+,"]; onActivated: win.openSettings() }
    Shortcut { sequences: ["Ctrl+Return", "Ctrl+Enter"]; onActivated: win.processAll() }
    // Вне текстового поля Ctrl+V вставляет картинку из буфера (или текст в
    // srcText); в самом поле работает нативный Ctrl+V — не задваиваем.
    Shortcut {
        sequences: ["Ctrl+V"]
        // В файловом режиме srcText скрыт, но фокус мог остаться в нём — шорткат
        // активен всегда; в текстовом поле — только вне фокуса (там Keys-перехват).
        enabled: win.fileMode || !srcText.activeFocus
        onActivated: win.pasteFromClipboard()
    }

    // ---------- диалоги ----------
    FileDialog {
        id: openDialog
        parentWindow: win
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
        parentWindow: win
        title: qsTr("Сохранить результат")
        fileMode: FileDialog.SaveFile
        defaultSuffix: saveDialog.pendingSuffix
        nameFilters: [win.saveFilterText, win.saveFilterMarkdown]
        property string pendingText: ""
        property string pendingSuffix: "txt"

        onAccepted: {
            const text = saveDialog.pendingText
            if (text.length === 0) {
                win.showNotice(qsTr("Нечего сохранять: текст пуст"), true)
                return
            }
            if (selectedFile.toString().length === 0) {
                win.showNotice(qsTr("Файл не выбран"), true)
                return
            }
            if (Files.writeText(selectedFile, text))
                win.showNotice(qsTr("Сохранено: %1").arg(Files.name(selectedFile)), false)
            else
                win.showNotice(qsTr("Не удалось сохранить файл"), true)
        }
    }

    // «Сохранить все результаты»: выбираем папку, каждый файл пишется отдельно
    // (имя и расширение исходника; конфликты — с суффиксом « (2)»).
    FolderDialog {
        id: exportDialog
        parentWindow: win
        title: qsTr("Куда сохранить результаты")
        onAccepted: win.exportResults(selectedFolder)
    }

    Timer {
        id: noticeTimer
        interval: 6000
        repeat: false
        onTriggered: win.notice = ""
    }

    // Ошибки синтеза речи (нет движка, недоступен speech-dispatcher) — в шапку.
    Connections {
        target: Tts
        function onErrorOccurred(message) { win.showNotice(message, true) }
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

        // Палитра для Basic-контролов (Menu/контекстное меню, ToolTip, ScrollBar):
        // они берут QPalette, а не th.*, и в тёмной теме иначе светлеют.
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
        palette.midlight: win.light ? "#c9d0de" : "#3a4354"
        palette.dark: win.light ? "#6b768a" : "#4c5970"
        palette.light: th.panel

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
                        currentId: win.activeInputId
                        activeMarkId: win.activeInputId
                        idRole: "id"
                        labelRole: "name"
                        statusColorFor: (id) => win.profileStatusColor(id)
                        statusRevision: win.providerStatusRevision
                        tooltipFor: (id) => win.profileTooltip(id)
                        onActivated: (id) => win.activateProfileFor(win.inputKind, id)
                    }

                    Text {
                        anchors.fill: parent
                        visible: !win.hasProfilesForInput
                        verticalAlignment: Text.AlignVCenter
                        text: {
                            if (win.inputProfiles.length === 0
                                    && win.profilesForKind(win.inputKind).length > 0) {
                                return win.inputKind === "image"
                                    ? qsTr("Нет доступных профилей: провайдер не выбран, удалён или недоступен (вкладка «Изображения»)")
                                    : qsTr("Нет доступных профилей: провайдер не выбран, удалён или недоступен")
                            }
                            return win.inputKind === "text"
                                ? qsTr("Добавьте профиль во вкладке „Текст“")
                                : win.inputKind === "image"
                                  ? qsTr("Профили для изображений — во вкладке «Изображения»")
                                  : qsTr("Расшифровка — профиль STT (вкладка „Провайдеры“)")
                        }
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

                            // Микрофон: запись → расшифровка → текст в левое поле.
                            // Поведение по dictation.buttonMode (toggle|hold|
                            // until-silence); пульсация — по Recorder.level.
                            PaneAction {
                                visible: win.sourceViewIndex < 0 && !win.fileMode
                                iconName: win.dictationBusy
                                          ? "view-refresh"
                                          : "audio-input-microphone"
                                tip: win.dictationTip()
                                hoverColor: win.dictationRecording ? th.accentSoft : th.panel2
                                iconColor: win.dictationRecording ? "#ffffff" : th.dim
                                enabledAction: !win.dictationBusy
                                scale: win.dictationRecording ? 1 + 0.08 * Recorder.level : 1
                                Behavior on scale {
                                    SmoothedAnimation { velocity: 6 }
                                }
                                RotationAnimator on rotation {
                                    from: 0
                                    to: 360
                                    duration: 900
                                    loops: Animation.Infinite
                                    // Доходит до 360° (визуально 0°) после конца
                                    // расшифровки, а не замирает на угле.
                                    alwaysRunToEnd: true
                                    running: win.dictationBusy
                                }
                                background: Rectangle {
                                    radius: 8
                                    color: win.dictationRecording
                                           ? (parent.hovered ? Qt.lighter(th.accent, 1.10)
                                                             : th.accent)
                                           : (parent.hovered ? th.panel2 : "transparent")
                                }
                                onClicked: {
                                    if (win.dictationMode() === "hold")
                                        return
                                    if (Recorder.recording)
                                        win.stopDictation()
                                    else
                                        win.startDictation()
                                }
                                onPressed: {
                                    if (win.dictationMode() === "hold" && !win.dictationBusy)
                                        win.startDictation()
                                }
                                onReleased: {
                                    if (win.dictationMode() === "hold")
                                        win.stopDictation()
                                }
                            }

                            Text {
                                visible: win.dictationRecording
                                Layout.leftMargin: 2
                                text: win.dictationElapsedText(win.dictationElapsed)
                                color: th.accent
                                font.pixelSize: 12
                                font.bold: true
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
                                tip: qsTr("Вставить из буфера (текст или картинку) · Ctrl+V")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                enabledAction: true
                                onClicked: win.pasteFromClipboard()
                            }

                            PaneAction {
                                visible: win.sourceViewIndex < 0
                                iconName: "edit-clear-all"
                                tip: win.fileMode ? qsTr("Убрать все файлы")
                                                  : (win.hasResults ? qsTr("Очистить исходник")
                                                                    : qsTr("Очистить поле"))
                                hoverColor: th.panel2
                                iconColor: th.dim
                                onClicked: win.clearSource()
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
                            // превью целиком, без искажений и обрезки; по центру
                            fillMode: Image.PreserveAspectFit
                            horizontalAlignment: Image.AlignHCenter
                            verticalAlignment: Image.AlignVCenter
                            asynchronous: true
                            cache: true
                        }

                        // статус одиночной картинки (как бейдж в сетке)
                        Rectangle {
                            id: singleBadge
                            readonly property var file: win.sourceFiles.length > 0
                                                        ? win.sourceFiles[0] : null
                            readonly property string label: win.imageStateBadge(file)
                            visible: label.length > 0
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.margins: 20
                            height: 22
                            radius: 6
                            width: singleBadgeText.implicitWidth + 16
                            color: th.panel
                            border.color: th.line
                            opacity: 0.9

                            Text {
                                id: singleBadgeText
                                anchors.centerIn: parent
                                text: singleBadge.label
                                color: win.imageStateColor(singleBadge.file)
                                font.pixelSize: 10
                                elide: Text.ElideRight
                                width: Math.min(implicitWidth, 220)
                            }

                            HoverHandler { id: singleBadgeHover }
                            ToolTip.visible: singleBadgeHover.hovered
                            ToolTip.delay: 400
                            ToolTip.text: singleBadge.file === null ? ""
                                          : (singleBadge.file.state === "error"
                                             ? singleBadge.file.error
                                             : win.sourceStateText(singleBadge.file))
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
                                readonly property bool processing: win.imageProcessing(modelData)
                                readonly property bool active: win.ocrFileIndex === index
                                                               || processing
                                color: thumbHover.hovered ? th.panel2 : "transparent"
                                border.color: active ? th.accent
                                                     : (thumbHover.hovered ? th.line : "transparent")
                                border.width: active ? 2 : 1

                                Image {
                                    anchors.fill: parent
                                    anchors.margins: 6
                                    anchors.bottomMargin: 34
                                    source: win.isImageFile(modelData.ext) ? modelData.url : ""
                                    sourceSize.width: 320
                                    // миниатюра целиком, без искажений (подпись снизу)
                                    fillMode: Image.PreserveAspectFit
                                    horizontalAlignment: Image.AlignHCenter
                                    verticalAlignment: Image.AlignVCenter
                                    asynchronous: true
                                    cache: true
                                }

                                // бейдж статуса: верхний левый угол (✕ — справа)
                                Rectangle {
                                    id: thumbBadge
                                    readonly property string label: win.imageStateBadge(modelData)
                                    visible: label.length > 0
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.margins: 8
                                    height: 20
                                    radius: 6
                                    width: Math.min(thumbBadgeText.implicitWidth + 14,
                                                    Math.max(40, thumbCard.width - 44))
                                    color: th.panel
                                    border.color: th.line
                                    property real pulse: 1.0
                                    opacity: thumbCard.processing ? 0.9 * pulse : 0.9
                                    z: 2

                                    Text {
                                        id: thumbBadgeText
                                        anchors.centerIn: parent
                                        text: thumbBadge.label
                                        color: win.imageStateColor(modelData)
                                        font.pixelSize: 10
                                        elide: Text.ElideRight
                                        width: Math.min(implicitWidth, thumbBadge.width - 10)
                                    }

                                    // лёгкая пульсация, пока картинка обрабатывается
                                    SequentialAnimation on pulse {
                                        running: thumbCard.processing
                                        loops: Animation.Infinite
                                        NumberAnimation { from: 0.6; to: 1.0; duration: 550 }
                                        NumberAnimation { from: 1.0; to: 0.6; duration: 550 }
                                    }

                                    HoverHandler { id: thumbBadgeHover }
                                    ToolTip.visible: thumbBadgeHover.hovered
                                    ToolTip.delay: 400
                                    ToolTip.text: modelData.state === "error" ? modelData.error
                                                                              : win.sourceStateText(modelData)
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

                                HoverHandler {
                                    id: thumbHover
                                    cursorShape: Qt.PointingHandCursor
                                }

                                // двойной клик — полноразмерный просмотр (TapHandler,
                                // чтобы не мешать прокрутке GridView)
                                TapHandler {
                                    acceptedButtons: Qt.LeftButton
                                    onDoubleTapped: win.viewImageSource(index)
                                }

                                ToolTip.visible: thumbHover.hovered
                                ToolTip.delay: 700
                                ToolTip.text: qsTr("Двойной клик — открыть")
                            }
                        }
                    }

                    // полноразмерный просмотр картинки (двойной клик в сетке)
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        readonly property var viewedFile: win.sourceViewIndex >= 0
                                                          && win.sourceViewIndex < win.sourceFiles.length
                                                          ? win.sourceFiles[win.sourceViewIndex] : null
                        visible: win.fileMode && viewedFile !== null
                                 && win.isImageFile(viewedFile.ext)

                        Image {
                            anchors.fill: parent
                            anchors.margins: 12
                            source: parent.viewedFile !== null ? parent.viewedFile.url : ""
                            sourceSize.width: 1600
                            fillMode: Image.PreserveAspectFit
                            horizontalAlignment: Image.AlignHCenter
                            verticalAlignment: Image.AlignVCenter
                            asynchronous: true
                            cache: true
                        }

                        // статус просматриваемой картинки (правый верхний угол,
                        // чтобы не перекрывать «Назад»)
                        Rectangle {
                            id: fullBadge
                            readonly property string label: parent.viewedFile !== null
                                                           ? win.imageStateBadge(parent.viewedFile) : ""
                            visible: label.length > 0
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 16
                            height: 22
                            radius: 6
                            width: fullBadgeText.implicitWidth + 16
                            color: th.panel
                            border.color: th.line
                            opacity: 0.9

                            Text {
                                id: fullBadgeText
                                anchors.centerIn: parent
                                text: fullBadge.label
                                color: win.imageStateColor(parent.viewedFile)
                                font.pixelSize: 10
                            }

                            HoverHandler { id: fullBadgeHover }
                            ToolTip.visible: fullBadgeHover.hovered
                            ToolTip.delay: 400
                            ToolTip.text: parent.viewedFile !== null
                                          && parent.viewedFile.state === "error"
                                          ? parent.viewedFile.error
                                          : win.sourceStateText(parent.viewedFile)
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
                                         || win.isImageFile(modelData.ext)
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
                                 && win.sourceViewIndex < win.sourceFiles.length
                                 && !win.isImageFile(win.sourceFiles[win.sourceViewIndex].ext)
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
                            // Ctrl+V в поле: картинку из буфера забираем себе,
                            // иначе не мешаем нативному paste текста.
                            Keys.onPressed: (event) => {
                                if (event.key === Qt.Key_V
                                        && (event.modifiers & Qt.ControlModifier)
                                        && Files.clipboardHasImage()) {
                                    win.pasteFromClipboard()
                                    event.accepted = true
                                    return
                                }
                                if (event.key === Qt.Key_Menu
                                        || (event.key === Qt.Key_F10
                                            && (event.modifiers & Qt.ShiftModifier))) {
                                    win.openPasteMenu(srcText.cursorRectangle.x,
                                                      srcText.cursorRectangle.y
                                                      + srcText.cursorRectangle.height)
                                    event.accepted = true
                                }
                            }
                            // выделение живёт, пока открыто контекстное меню
                            persistentSelection: true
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

                            // Своё ПКМ-меню вместо нативного: нативное умеет
                            // вставлять только текст, картинку из буфера теряет.
                            MouseArea {
                                anchors.fill: parent
                                z: 1000
                                acceptedButtons: Qt.RightButton
                                preventStealing: true
                                onPressed: (mouse) => {
                                    srcText.forceActiveFocus()
                                    win.openPasteMenu(mouse.x, mouse.y)
                                    mouse.accepted = true
                                }
                            }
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
                                enabledAction: win.resultFiles.length > 0 || win.translating
                                               || (!win.fileMode && dstText.text.length > 0)
                                onClicked: win.clearResults()
                            }

                            PaneAction {
                                // текст результата доступен и в просмотре, и у одиночной картинки
                                visible: win.viewIndex >= 0 || !win.fileMode || win.singleImage
                                         || win.imageFieldMode
                                iconName: "edit-copy"
                                tip: qsTr("Копировать перевод")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                enabledAction: win.currentResultText().length > 0
                                onClicked: win.copyResultText()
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
                                                        : (win.batchMode ? qsTr("Сохранить все результаты")
                                                                         : qsTr("Сохранить результат в файл"))
                                hoverColor: th.panel2
                                iconColor: th.dim
                                enabledAction: win.saveCanSave
                                onClicked: win.saveResultAction()
                            }

                            PaneAction {
                                iconName: Tts.speaking ? "media-playback-stop" : "audio-volume-high"
                                tip: Tts.speaking ? qsTr("Остановить озвучку")
                                                  : qsTr("Прослушать перевод")
                                hoverColor: th.panel2
                                iconColor: Tts.speaking ? th.accent : th.dim
                                enabledAction: Tts.speaking
                                               || win.currentResultText().trim().length > 0
                                onClicked: win.speakResult()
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
                        visible: win.viewIndex < 0 && win.hasResults
                                 && !win.imageFieldMode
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
                        visible: win.fileMode && !win.imageFieldMode
                                 && win.viewIndex < 0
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
                        visible: (win.viewIndex >= 0 && !win.imageFieldMode)
                                 || (win.resultFiles.length === 1 && !win.fileMode
                                     && win.viewIndex < 0)
                        clip: true
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        TextArea {
                            id: viewText
                            width: viewScroll.availableWidth
                            height: Math.max(viewScroll.availableHeight, implicitHeight)
                            readOnly: true
                            text: win.viewIndex >= 0 && win.resultFiles[win.viewIndex]
                                  ? win.resultFiles[win.viewIndex].text
                                  : ((win.resultFiles.length === 1
                                      && (win.singleImage || !win.fileMode))
                                     ? win.resultFiles[0].text : "")
                            color: th.text
                            font.pixelSize: 16
                            wrapMode: TextArea.Wrap
                            topPadding: 14
                            leftPadding: 16
                            rightPadding: 16
                            background: Rectangle { color: "transparent" }

                            // ПКМ в просмотре результата — то же меню (B-10).
                            MouseArea {
                                anchors.fill: parent
                                z: 1000
                                acceptedButtons: Qt.RightButton
                                preventStealing: true
                                onPressed: (mouse) => {
                                    viewText.forceActiveFocus()
                                    win.openViewMenu(mouse.x, mouse.y)
                                    mouse.accepted = true
                                }
                            }
                        }
                    }

                    ScrollView {
                        id: dstScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: (win.imageFieldMode && win.viewIndex < 0)
                                 || (!win.fileMode && win.viewIndex < 0
                                     && win.resultFiles.length === 0)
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
                                             : (win.cancelHint ? win.cancelHintText
                                                               : qsTr("Перевод появится здесь"))
                            placeholderTextColor: th.faint
                            color: th.text
                            font.pixelSize: 17
                            wrapMode: TextArea.Wrap
                            topPadding: 14
                            leftPadding: 16
                            rightPadding: 16
                            background: Rectangle { color: "transparent" }

                            // ПКМ: то же меню, что у «Оригинала» (B-10). Поле
                            // readOnly, поэтому правка/вставка неактивны.
                            MouseArea {
                                anchors.fill: parent
                                z: 1000
                                acceptedButtons: Qt.RightButton
                                preventStealing: true
                                onPressed: (mouse) => {
                                    dstText.forceActiveFocus()
                                    win.openResultMenu(mouse.x, mouse.y)
                                    mouse.accepted = true
                                }
                            }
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

    // Контекстные меню полей: одно на «Оригинал», «Перевод» и просмотр
    // результата (общий компонент ContextTextMenu — иконки темы и язык
    // интерфейса одинаковы, B-10). Вставка картинкой — только в «Оригинале»:
    // pasteFromClipboard() умеет image/png, нативное меню — нет.
    ContextTextMenu {
        id: pasteMenu
        editor: srcText
        canPaste: srcText.canPaste || Files.clipboardHasImage()
        onPasteRequested: win.pasteFromClipboard()
    }

    ContextTextMenu {
        id: resultMenu
        editor: dstText
        readOnly: true
    }

    ContextTextMenu {
        id: viewMenu
        editor: viewText
        readOnly: true
    }

}
