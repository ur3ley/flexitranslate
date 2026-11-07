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
    property int toolbarRevision: 0

    // входные файлы: {url, name, ext, size}
    property var sourceFiles: []
    // результаты по файлам: {url, name, ext, status, done}
    property var resultFiles: []
    readonly property bool fileMode: sourceFiles.length > 0
    // индекс файла, который сейчас открыт в просмотре (-1 — список)
    property int viewIndex: -1
    // выбранный пресет обработки (-1 — не выбран)
    property int activePreset: -1

    readonly property bool canProcess: fileMode ? sourceFiles.length > 0
                                                : srcText.text.length > 0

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

    TextMetrics {
        id: threeChars
        font.pixelSize: 13
        text: "WWW"
    }
    readonly property int minChipWidth: Math.max(44, threeChars.advanceWidth + 24)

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

        if (args.indexOf("--settings") >= 0)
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
    }

    // ---------- файлы ----------
    function addFiles(urls) {
        const list = win.sourceFiles.slice()
        for (let i = 0; i < urls.length; ++i) {
            const url = urls[i]
            if (list.some(f => f.url.toString() === url.toString()))
                continue
            list.push({
                url: url,
                name: Files.name(url),
                ext: Files.suffix(url),
                size: Files.sizeKb(url)
            })
        }
        win.sourceFiles = list
        win.syncResults()
        srcText.text = ""
        // по умолчанию показываем список файлов; содержимое открывает пользователь
        win.viewIndex = -1
    }

    function removeFile(index) {
        const list = win.sourceFiles.slice()
        list.splice(index, 1)
        win.sourceFiles = list
        win.syncResults()
    }

    function isTextFile(ext) {
        return ext === "txt" || ext === "md" || ext === "markdown"
    }

    function isImageFile(ext) {
        return ["png", "jpg", "jpeg", "webp", "bmp", "gif", "tif", "tiff", "avif"].indexOf(ext) >= 0
    }

    readonly property bool allImages: sourceFiles.length > 0
                                      && sourceFiles.every(f => isImageFile(f.ext))

    // Результаты в том же порядке, что и входные файлы.
    // Перевод пока не подключён: для текстовых файлов показываем их содержимое,
    // для аудио результат появится после подключения STT.
    function syncResults() {
        const res = []
        for (let i = 0; i < win.sourceFiles.length; ++i) {
            const f = win.sourceFiles[i]
            const isText = isTextFile(f.ext)
            const isImage = isImageFile(f.ext)
            const text = isText ? Files.readText(f.url) : ""
            res.push({
                url: f.url,
                name: f.name,
                ext: f.ext,
                text: text,
                chars: text.length,
                done: isText,
                state: isText ? "done" : (isImage ? "ocr" : "stt")
            })
        }
        win.resultFiles = res
        if (win.viewIndex >= res.length)
            win.viewIndex = -1
    }

    function clearFiles() {
        win.sourceFiles = []
        win.resultFiles = []
        win.viewIndex = -1
    }

    // Пока движков нет: текст «как есть» в результат, файлы — обновление статусов.
    function processAll() {
        if (!win.canProcess)
            return
        if (win.fileMode) {
            win.syncResults()
        } else {
            dstText.text = srcText.text
        }
    }

    function viewResult(index) {
        win.viewIndex = index
    }

    function closeView() {
        win.viewIndex = -1
    }

    function pluralFiles(n) {
        return qsTr("%n файл", "", n)
    }

    function formatSize(kb) {
        return kb >= 1024 ? qsTr("%1 МБ").arg((kb / 1024).toFixed(1))
                         : qsTr("%1 КБ").arg(Math.max(1, Math.round(kb)))
    }

    function saveText(text, suggestedName) {
        saveDialog.pendingText = text
        saveDialog.currentFile = "file://" + suggestedName
        saveDialog.open()
    }

    function toolbarButtons() {
        const all = Config.value("toolbar.buttons", ["1", "2", "3"])
        const limit = Config.value("toolbar.limit", 6)
        const out = []
        if (!all || all.length === undefined)
            return out
        const count = Math.min(all.length, limit)
        for (let i = 0; i < count; ++i)
            out.push(all[i])
        return out
    }

    Connections {
        target: Config
        function onChanged(key) {
            if (key.indexOf("toolbar.") === 0)
                win.toolbarRevision++
            else if (key === "ui.theme")
                win.applyTheme()
        }
    }

    // Окно настроек создаём отдельно (createObject(null)), чтобы оно не было
    // дочерним к главному: иначе из трея его не открыть, пока главное скрыто.
    property var settingsWindow: null

    function openSettings() {
        if (settingsWindow === null) {
            const component = Qt.createComponent("SettingsWindow.qml")
            if (component.status !== Component.Ready) {
                console.log("SettingsWindow:", component.errorString())
                return
            }
            settingsWindow = component.createObject(null)
        }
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
        defaultSuffix: "txt"
        nameFilters: [qsTr("Текст (*.txt)"), qsTr("Markdown (*.md)")]
        property string pendingText: ""

        onAccepted: {
            if (saveDialog.pendingText.length > 0)
                Files.writeText(selectedFile, saveDialog.pendingText)
        }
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
        property bool removable: true
        signal removeRequested()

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
                Text {
                    text: fileRow.fileMeta
                    color: th.faint
                    font.pixelSize: 10
                }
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

        // ---------- панель пресетов + «Обработать» ----------
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 56
            Layout.leftMargin: 20
            Layout.rightMargin: 20

            RowLayout {
                anchors.fill: parent
                spacing: 8

                // пресеты: сколько помещается — столько видно, остальные в прокрутке.
                // При изменении ширины окна кнопки выезжают из скрытой части и обратно.
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 38

                    Flickable {
                        id: presetFlick
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        anchors.leftMargin: presetFlick.canLeft ? 30 : 0
                        anchors.right: parent.right
                        anchors.rightMargin: 30
                        contentWidth: presetRow.width
                        contentHeight: presetRow.height
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        interactive: presetRow.width > width

                        readonly property bool canLeft: contentX > 1
                        readonly property bool canRight: contentX + width < presetRow.width - 1

                        WheelHandler {
                            onWheel: (event) => {
                                const max = Math.max(0, presetFlick.contentWidth - presetFlick.width)
                                const delta = event.angleDelta.y !== 0 ? event.angleDelta.y
                                                                       : event.angleDelta.x
                                presetFlick.contentX = Math.max(0, Math.min(max, presetFlick.contentX - delta))
                            }
                        }

                        Row {
                            id: presetRow
                            spacing: 8

                            Repeater {
                                model: {
                                    win.toolbarRevision
                                    return win.toolbarButtons()
                                }

                                delegate: Rectangle {
                                    id: chip
                                    required property int index
                                    required property var modelData

                                    height: 34
                                    radius: 9
                                    color: win.activePreset === index ? th.accentSoft
                                                                      : (chipHover.hovered ? th.panel2 : th.panel)
                                    border.color: win.activePreset === index ? th.accent : th.line
                                    width: Math.max(win.minChipWidth, chipLabel.implicitWidth + 26)

                                    Text {
                                        id: chipLabel
                                        anchors.centerIn: parent
                                        text: chip.modelData
                                        color: win.activePreset === index ? th.accent
                                                                           : (chipHover.hovered ? th.text : th.dim)
                                        font.pixelSize: 13
                                    }

                                    HoverHandler { id: chipHover }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: win.activePreset = (win.activePreset === index ? -1 : index)
                                    }

                                    ToolTip.visible: chipHover.hovered
                                    ToolTip.delay: 500
                                    ToolTip.text: win.activePreset === index
                                                  ? qsTr("Пресет выбран (промпт пока не назначен)")
                                                  : qsTr("Выбрать пресет обработки")
                                }
                            }

                        }
                    }

                    // стрелки появляются только когда кнопки не помещаются
                    Rectangle {
                        visible: presetFlick.canLeft
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: 26; height: 34; radius: 9
                        color: th.bg
                        border.color: th.line
                        Text {
                            anchors.centerIn: parent
                            text: "‹"; color: th.dim; font.pixelSize: 16
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: presetFlick.contentX = Math.max(0, presetFlick.contentX - presetFlick.width * 0.8)
                        }
                    }

                    Rectangle {
                        visible: presetFlick.canRight
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 26; height: 34; radius: 9
                        color: th.bg
                        border.color: th.line
                        Text {
                            anchors.centerIn: parent
                            text: "›"; color: th.dim; font.pixelSize: 16
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: presetFlick.contentX = Math.min(presetFlick.contentWidth - presetFlick.width,
                                                                      presetFlick.contentX + presetFlick.width * 0.8)
                        }
                    }
                }

                // главное действие — всегда справа
                Rectangle {
                    id: processBtn
                    implicitWidth: processLabel.implicitWidth + 34
                    Layout.preferredHeight: 38
                    radius: 10
                    color: !win.canProcess ? th.panel2
                                           : (processHover.hovered ? Qt.lighter(th.accent, 1.12) : th.accent)
                    border.color: !win.canProcess ? th.line : "transparent"

                    Text {
                        id: processLabel
                        anchors.centerIn: parent
                        text: qsTr("Обработать")
                        color: win.canProcess ? "#ffffff" : th.faint
                        font.pixelSize: 13
                        font.bold: true
                    }

                    HoverHandler { id: processHover }

                    MouseArea {
                        anchors.fill: parent
                        enabled: win.canProcess
                        cursorShape: win.canProcess ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: win.processAll()
                    }

                    ToolTip.visible: processHover.hovered
                    ToolTip.delay: 500
                    ToolTip.text: win.canProcess ? qsTr("Обработать (Ctrl+Enter)")
                                                 : qsTr("Нечего обрабатывать")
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
                                iconName: "audio-input-microphone"
                                tip: qsTr("Диктовать текст")
                                hoverColor: th.panel2
                                iconColor: th.dim
                            }

                            PaneAction {
                                iconName: "document-open"
                                tip: qsTr("Открыть файлы: аудио или текст (.txt, .md)")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                onClicked: openDialog.open()
                            }

                            Item { Layout.fillWidth: true }

                            PaneAction {
                                iconName: "edit-paste"
                                tip: qsTr("Вставить из буфера (Ctrl+V)")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                enabledAction: !win.fileMode
                            }

                            PaneAction {
                                iconName: "edit-clear"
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
                        visible: win.fileMode && !win.allImages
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
                            fileMeta: formatSize(modelData.size)
                            onRemoveRequested: win.removeFile(index)
                        }
                    }

                    ScrollView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: !win.fileMode
                        TextArea {
                            id: srcText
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

                            PaneAction {
                                visible: win.viewIndex < 0
                                iconName: "edit-copy"
                                tip: qsTr("Копировать перевод")
                                hoverColor: th.panel2
                                iconColor: th.dim
                                enabledAction: !win.fileMode && dstText.text.length > 0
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
                                        win.saveText(r.text, r.name + ".txt")
                                    } else if (win.fileMode) {
                                        let all = ""
                                        for (let i = 0; i < win.resultFiles.length; ++i) {
                                            const r = win.resultFiles[i]
                                            if (r.done)
                                                all += "=== " + r.name + " ===\n" + r.text + "\n\n"
                                        }
                                        win.saveText(all, "переводы.txt")
                                    } else {
                                        win.saveText(dstText.text, "перевод.txt")
                                    }
                                }
                            }

                            PaneAction {
                                iconName: "media-playback-start"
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

                    // пакетный список результатов
                    ListView {
                        id: dstList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: win.fileMode && win.viewIndex < 0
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
                                        text: modelData.state === "done"
                                              ? qsTr("готово · %1 символов").arg(modelData.chars)
                                              : (modelData.state === "ocr"
                                                 ? qsTr("OCR ещё не подключён")
                                                 : qsTr("расшифровка ещё не подключена"))
                                        color: modelData.done ? th.ok : th.faint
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
                                    onClicked: win.saveText(modelData.text, modelData.name + ".txt")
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

                    ScrollView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: win.viewIndex >= 0
                        clip: true
                        TextArea {
                            id: viewText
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
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: !win.fileMode && win.viewIndex < 0
                        TextArea {
                            id: dstText
                            readOnly: true
                            placeholderText: qsTr("Перевод появится здесь")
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

}
