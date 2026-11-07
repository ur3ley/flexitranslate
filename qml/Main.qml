// SPDX-License-Identifier: GPL-3.0-or-later
// FlexiTranslate — главное окно. Визуальный источник истины: design/mockup.html
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import FlexiTranslate 1.0

ApplicationWindow {
    id: win

    property bool light: false
    property bool autoTranslate: true
    property int currentView: 0 // 0 перевод, 1 OCR, 2 диктовка

    // Настройки: ui.json, translate.json, providers.json, ocr.json, dictation.json, hotkeys.json
    readonly property string providerId: Config.value("translate.provider", "ollama")
    readonly property string modelId: Config.value("translate.model", "gemma3:4b")
    readonly property string langFrom: Config.value("translate.from", "auto")
    readonly property string langTo: Config.value("translate.to", "ru")

    function openSettings() { settingsWin.show() }
    function toggleTheme() {
        win.light = !win.light
        Config.setValue("ui.theme", win.light ? "light" : "dark")
    }

    Connections {
        target: Config
        function onChanged(group) {
            if (group === "translate") {
                win.autoTranslate = Config.value("translate.autoTranslate", true)
            }
        }
    }
    readonly property var viewTitles: ["Перевод", "Распознавание текста", "Диктовка"]
    readonly property var viewSubtitles: ["Локальные модели · история сохраняется на диске", "Снимок экрана, буфер обмена или файл · tesseract + LLM", "Речь → текст на лету · вставка в активное окно"]

    width: 1280
    height: 820
    minimumWidth: 940
    minimumHeight: 600
    visible: true
    title: "FlexiTranslate"
    color: th.bg
    // dev-флаги для скриншотов: --view N, --light
    // Размер окна запоминается в настройках (ui.windowWidth/Height).
    property bool sizeRestored: false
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
        win.width = Config.value("ui.windowWidth", 1280)
        win.height = Config.value("ui.windowHeight", 820)
        win.sizeRestored = true
        win.light = Config.value("ui.theme", "dark") === "light"
        win.autoTranslate = Config.value("translate.autoTranslate", true)
        win.currentView = Config.value("ui.lastView", 0)
        const args = Qt.application.arguments;
        const v = args.indexOf("--view");
        if (v >= 0 && v + 1 < args.length)
            win.currentView = Math.max(0, Math.min(2, parseInt(args[v + 1])));

        if (args.indexOf("--settings") >= 0)
            win.openSettings()

        if (args.indexOf("--print-geometry") >= 0) {
            Qt.callLater(() => console.log("GEOM win", win.x, win.y, win.width, win.height))
        }

        if (args.indexOf("--light") >= 0)
            win.light = true;

    }
    font.pixelSize: 13

    // ---------- токены темы (docs/DESIGN.md) ----------
    QtObject {
        id: th

        readonly property color bg: win.light ? "#eef1f7" : "#0e1117"
        readonly property color panel: win.light ? "#ffffff" : "#161b26"
        readonly property color panel2: win.light ? "#f4f6fb" : "#1b2130"
        readonly property color line: win.light ? "#d7dce7" : "#252c3b"
        readonly property color text: win.light ? "#111826" : "#e7ebf3"
        readonly property color dim: win.light ? "#5b667a" : "#98a2b3"
        readonly property color faint: win.light ? "#8b95a7" : "#657084"
        readonly property color accent: win.light ? "#2f6bef" : "#5b8cff"
        readonly property color accentSoft: win.light ? "#dbe6ff" : "#1e2a4d"
        readonly property color ok: win.light ? "#1f9e6a" : "#3ddc97"
    }

    Shortcut {
        sequences: ["Ctrl+1"]
        onActivated: win.currentView = 0
    }

    Shortcut {
        sequences: ["Ctrl+2"]
        onActivated: win.currentView = 1
    }

    Shortcut {
        sequences: ["Ctrl+3"]
        onActivated: win.currentView = 2
    }

    Shortcut {
        sequences: ["Ctrl+T"]
        onActivated: win.light = !win.light
    }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // ================= левая рейка =================
        Rectangle {
            Layout.fillHeight: true
            Layout.preferredWidth: 76
            color: th.panel

            Rectangle {
                width: 1
                height: parent.height
                anchors.right: parent.right
                color: th.line
            }

            ColumnLayout {
                anchors.top: parent.top
                anchors.topMargin: 14
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 6

                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    width: 40
                    height: 40
                    radius: 12
                    color: th.accent

                    Text {
                        anchors.centerIn: parent
                        text: "F"
                        color: "#ffffff"
                        font.pixelSize: 18
                        font.bold: true
                    }

                }

                Item {
                    width: 1
                    height: 8
                }

                Repeater {
                    model: [{
                        "glyph": "⇄",
                        "tip": "Перевод (Ctrl+1)"
                    }, {
                        "glyph": "▣",
                        "tip": "Распознавание текста (Ctrl+2)"
                    }, {
                        "glyph": "◉",
                        "tip": "Диктовка (Ctrl+3)"
                    }]

                    delegate: Rectangle {
                        required property int index
                        required property var modelData

                        Layout.alignment: Qt.AlignHCenter
                        width: 48
                        height: 48
                        radius: 13
                        color: win.currentView === index ? th.accentSoft : (railHover.hovered ? th.panel2 : "transparent")
                        ToolTip.visible: railHover.hovered
                        ToolTip.delay: 500
                        ToolTip.text: modelData.tip

                        Text {
                            anchors.centerIn: parent
                            text: modelData.glyph
                            color: win.currentView === index ? th.accent : th.dim
                            font.pixelSize: 20
                        }

                        Rectangle {
                            visible: win.currentView === index
                            width: 3
                            height: 24
                            radius: 2
                            color: th.accent
                            anchors.left: parent.left
                            anchors.leftMargin: -8
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        HoverHandler {
                            id: railHover
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.currentView = index
                        }

                    }

                }

                // заглушка истории
                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    width: 48
                    height: 48
                    radius: 13
                    color: "transparent"
                    opacity: 0.45
                    ToolTip.visible: histHover.hovered
                    ToolTip.delay: 400
                    ToolTip.text: "История — на этапе 6"

                    Text {
                        anchors.centerIn: parent
                        text: "◷"
                        color: th.dim
                        font.pixelSize: 20
                    }

                    HoverHandler {
                        id: histHover
                    }

                }

            }

            ColumnLayout {
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 14
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 6

                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    width: 48
                    height: 48
                    radius: 13
                    color: themeHover.hovered ? th.panel2 : "transparent"
                    ToolTip.visible: themeHover.hovered
                    ToolTip.delay: 500
                    ToolTip.text: win.light ? "Тёмная тема (Ctrl+T)" : "Светлая тема (Ctrl+T)"

                    Text {
                        anchors.centerIn: parent
                        text: win.light ? "☾" : "☀"
                        color: th.dim
                        font.pixelSize: 18
                    }

                    HoverHandler {
                        id: themeHover
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.toggleTheme()
                    }

                }

                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    width: 48
                    height: 48
                    radius: 13
                    color: setHover.hovered ? th.panel2 : "transparent"
                    ToolTip.visible: setHover.hovered
                    ToolTip.delay: 400
                    ToolTip.text: "Настройки (Ctrl+,)"

                    Text {
                        anchors.centerIn: parent
                        text: "⚙"
                        color: th.dim
                        font.pixelSize: 18
                    }

                    HoverHandler {
                        id: setHover
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.openSettings()
                    }

                }

            }

        }

        // ================= основная колонка =================
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            // -------- шапка --------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 60
                color: "transparent"

                Rectangle {
                    width: parent.width
                    height: 1
                    anchors.bottom: parent.bottom
                    color: th.line
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 18
                    anchors.rightMargin: 18
                    spacing: 12

                    ColumnLayout {
                        spacing: 0

                        Text {
                            text: win.viewTitles[win.currentView]
                            color: th.text
                            font.pixelSize: 15
                            font.bold: true
                        }

                        Text {
                            text: win.viewSubtitles[win.currentView]
                            color: th.faint
                            font.pixelSize: 11
                        }

                    }

                    Item {
                        Layout.fillWidth: true
                    }

                    // движок: провайдер + модель
                    Rectangle {
                        Layout.preferredHeight: 32
                        implicitWidth: engineRow.implicitWidth + 24
                        radius: 16
                        color: th.panel
                        border.color: th.line

                        RowLayout {
                            id: engineRow

                            anchors.centerIn: parent
                            spacing: 7

                            Rectangle {
                                width: 7
                                height: 7
                                radius: 4
                                color: th.ok
                            }

                            Text {
                                text: win.providerId
                                color: th.text
                                font.pixelSize: 12
                                font.bold: true
                            }

                            Text {
                                text: win.modelId
                                color: th.faint
                                font.pixelSize: 11
                            }

                            Text {
                                text: "▾"
                                color: th.faint
                                font.pixelSize: 10
                            }

                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            ToolTip.visible: false
                        }

                    }

                    // снимок экрана
                    Rectangle {
                        width: 36
                        height: 36
                        radius: 10
                        color: shotHover.hovered ? th.panel2 : "transparent"
                        ToolTip.visible: shotHover.hovered
                        ToolTip.delay: 400
                        ToolTip.text: "Снимок области → OCR"

                        Text {
                            anchors.centerIn: parent
                            text: "⛶"
                            color: th.dim
                            font.pixelSize: 16
                        }

                        HoverHandler {
                            id: shotHover
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.currentView = 1
                        }

                    }

                    // палитра команд
                    Rectangle {
                        width: 36
                        height: 36
                        radius: 10
                        color: cmdHover.hovered ? th.panel2 : "transparent"
                        ToolTip.visible: cmdHover.hovered
                        ToolTip.delay: 400
                        ToolTip.text: "Палитра команд (Ctrl+K) — этап 1"

                        Text {
                            anchors.centerIn: parent
                            text: "⌘"
                            color: th.dim
                            font.pixelSize: 15
                        }

                        HoverHandler {
                            id: cmdHover
                        }

                    }

                }

            }

            // -------- экраны --------
            StackLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                currentIndex: win.currentView

                // ============ ПЕРЕВОД ============
                ColumnLayout {
                    spacing: 12

                    // строка языков
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 54
                        Layout.leftMargin: 18
                        Layout.rightMargin: 18
                        Layout.topMargin: 12
                        radius: 14
                        color: th.panel
                        border.color: th.line

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 8

                            Rectangle {
                                implicitWidth: 190
                                Layout.preferredHeight: 38
                                radius: 9
                                color: th.panel2

                                Text {
                                    anchors.centerIn: parent
                                    text: "Авто-определение · AUTO ▾"
                                    color: th.text
                                    font.pixelSize: 12
                                }

                            }

                            Rectangle {
                                implicitWidth: 38
                                Layout.preferredHeight: 38
                                radius: 9
                                color: th.accentSoft

                                Text {
                                    anchors.centerIn: parent
                                    text: "⇄"
                                    color: th.accent
                                    font.pixelSize: 16
                                }

                            }

                            Rectangle {
                                implicitWidth: 150
                                Layout.preferredHeight: 38
                                radius: 9
                                color: th.panel2

                                Text {
                                    anchors.centerIn: parent
                                    text: "Русский · RU ▾"
                                    color: th.text
                                    font.pixelSize: 12
                                }

                            }

                            Text {
                                text: "Ctrl+Enter — перевести · Ctrl+Shift+C — скопировать"
                                color: th.faint
                                font.pixelSize: 11
                                Layout.leftMargin: 4
                            }

                            Item {
                                Layout.fillWidth: true
                            }

                        }

                    }

                    // две панели
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.leftMargin: 18
                        Layout.rightMargin: 18
                        spacing: 10

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 14
                            color: th.panel
                            border.color: th.line
                            clip: true

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 0

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 42
                                    color: "transparent"

                                    Rectangle {
                                        width: parent.width
                                        height: 1
                                        anchors.bottom: parent.bottom
                                        color: th.line
                                    }

                                    Text {
                                        anchors.left: parent.left
                                        anchors.leftMargin: 14
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "ОРИГИНАЛ"
                                        color: th.faint
                                        font.pixelSize: 10
                                        font.letterSpacing: 1
                                    }

                                    RowLayout {
                                        anchors.right: parent.right
                                        anchors.rightMargin: 8
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 2

                                        Repeater {
                                            model: [{
                                                "glyph": "⎘",
                                                "tip": "Вставить из буфера"
                                            }, {
                                                "glyph": "🎙",
                                                "tip": "Голосовой ввод"
                                            }, {
                                                "glyph": "🖼",
                                                "tip": "Картинка → OCR"
                                            }, {
                                                "glyph": "✕",
                                                "tip": "Очистить"
                                            }]

                                            delegate: Rectangle {
                                                required property var modelData

                                                width: 30
                                                height: 28
                                                radius: 7
                                                color: srcHover.hovered ? th.panel2 : "transparent"
                                                ToolTip.visible: srcHover.hovered
                                                ToolTip.delay: 400
                                                ToolTip.text: modelData.tip

                                                Text {
                                                    anchors.centerIn: parent
                                                    text: modelData.glyph
                                                    color: th.dim
                                                    font.pixelSize: 13
                                                }

                                                HoverHandler {
                                                    id: srcHover
                                                }

                                            }

                                        }

                                    }

                                }

                                ScrollView {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true

                                    TextArea {
                                        id: srcText

                                        placeholderText: "Введите текст, вставьте из буфера или нажмите Ctrl+K…"
                                        color: th.text
                                        placeholderTextColor: th.faint
                                        font.pixelSize: 16
                                        wrapMode: TextArea.Wrap
                                        topPadding: 14
                                        leftPadding: 16
                                        rightPadding: 16
                                        text: "The quick brown fox jumps over the lazy dog."

                                        background: Rectangle {
                                            color: "transparent"
                                        }

                                    }

                                }

                            }

                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 14
                            color: th.panel
                            border.color: th.line
                            clip: true

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 0

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 42
                                    color: "transparent"

                                    Rectangle {
                                        width: parent.width
                                        height: 1
                                        anchors.bottom: parent.bottom
                                        color: th.line
                                    }

                                    Text {
                                        anchors.left: parent.left
                                        anchors.leftMargin: 14
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "ПЕРЕВОД"
                                        color: th.faint
                                        font.pixelSize: 10
                                        font.letterSpacing: 1
                                    }

                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.leftMargin: 92
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: dstLang.implicitWidth + 20
                                        height: 22
                                        radius: 11
                                        color: th.panel2

                                        RowLayout {
                                            id: dstLang

                                            anchors.centerIn: parent
                                            spacing: 5

                                            Rectangle {
                                                width: 6
                                                height: 6
                                                radius: 3
                                                color: th.ok
                                            }

                                            Text {
                                                text: "EN · 98%"
                                                color: th.faint
                                                font.pixelSize: 10
                                            }

                                        }

                                    }

                                    RowLayout {
                                        anchors.right: parent.right
                                        anchors.rightMargin: 8
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 2

                                        Repeater {
                                            model: [{
                                                "glyph": "♪",
                                                "tip": "Озвучить"
                                            }, {
                                                "glyph": "⎘",
                                                "tip": "Скопировать"
                                            }, {
                                                "glyph": "☆",
                                                "tip": "В избранное"
                                            }]

                                            delegate: Rectangle {
                                                required property var modelData

                                                width: 30
                                                height: 28
                                                radius: 7
                                                color: dstHover.hovered ? th.panel2 : "transparent"
                                                ToolTip.visible: dstHover.hovered
                                                ToolTip.delay: 400
                                                ToolTip.text: modelData.tip

                                                Text {
                                                    anchors.centerIn: parent
                                                    text: modelData.glyph
                                                    color: th.dim
                                                    font.pixelSize: 13
                                                }

                                                HoverHandler {
                                                    id: dstHover
                                                }

                                            }

                                        }

                                    }

                                }

                                ScrollView {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true

                                    TextArea {
                                        readOnly: true
                                        text: "Быстрая коричневая лиса прыгает через ленивую собаку."
                                        color: th.text
                                        font.pixelSize: 16
                                        wrapMode: TextArea.Wrap
                                        topPadding: 14
                                        leftPadding: 16
                                        rightPadding: 16

                                        background: Rectangle {
                                            color: "transparent"
                                        }

                                    }

                                }

                            }

                        }

                    }

                    // нижняя строка фактов
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 44
                        color: th.panel

                        Rectangle {
                            width: parent.width
                            height: 1
                            anchors.top: parent.top
                            color: th.line
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 18
                            anchors.rightMargin: 18
                            spacing: 16

                            RowLayout {
                                spacing: 8
                                Layout.alignment: Qt.AlignVCenter

                                Rectangle {
                                    id: autoSwitch
                                    width: 34
                                    height: 20
                                    radius: 10
                                    color: win.autoTranslate ? th.accentSoft : th.panel2
                                    border.color: win.autoTranslate ? th.accent : th.line

                                    Rectangle {
                                        width: 14
                                        height: 14
                                        radius: 7
                                        color: win.autoTranslate ? th.accent : th.dim
                                        x: win.autoTranslate ? parent.width - width - 3 : 3
                                        anchors.verticalCenter: parent.verticalCenter
                                        Behavior on x { NumberAnimation { duration: 120 } }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            win.autoTranslate = !win.autoTranslate
                                            Config.setValue("translate.autoTranslate", win.autoTranslate)
                                        }
                                    }

                                }

                                Text {
                                    text: "Автоперевод"
                                    color: th.dim
                                    font.pixelSize: 12
                                }

                            }

                            Text {
                                text: srcText.text.length + " / 5000 символов"
                                color: th.faint
                                font.pixelSize: 12
                            }

                            Text {
                                text: "отклик — мс"
                                color: th.faint
                                font.pixelSize: 12
                            }

                            Item {
                                Layout.fillWidth: true
                            }

                            Text {
                                text: "модель " + win.modelId
                                color: th.dim
                                font.pixelSize: 12
                            }

                            Text {
                                text: "голос ru-RU-Svetlana"
                                color: th.dim
                                font.pixelSize: 12
                            }

                        }

                    }

                }

                // ============ OCR ============
                ColumnLayout {
                    spacing: 12

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 54
                        Layout.leftMargin: 18
                        Layout.rightMargin: 18
                        Layout.topMargin: 12
                        radius: 14
                        color: th.panel
                        border.color: th.line

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 8

                            Rectangle {
                                implicitWidth: 190
                                Layout.preferredHeight: 38
                                radius: 9
                                color: th.panel2

                                Text {
                                    anchors.centerIn: parent
                                    text: "Язык документа · AUTO ▾"
                                    color: th.text
                                    font.pixelSize: 12
                                }

                            }

                            Rectangle {
                                implicitWidth: 38
                                Layout.preferredHeight: 38
                                radius: 9
                                color: th.accentSoft

                                Text {
                                    anchors.centerIn: parent
                                    text: "⇄"
                                    color: th.accent
                                    font.pixelSize: 16
                                }

                            }

                            Rectangle {
                                implicitWidth: 150
                                Layout.preferredHeight: 38
                                radius: 9
                                color: th.panel2

                                Text {
                                    anchors.centerIn: parent
                                    text: "Русский  RU ▾"
                                    color: th.text
                                    font.pixelSize: 12
                                }

                            }

                            Text {
                                text: "3 блока · уверенность 96.4%"
                                color: th.faint
                                font.pixelSize: 11
                            }

                            Item {
                                Layout.fillWidth: true
                            }

                        }

                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.leftMargin: 18
                        Layout.rightMargin: 18
                        spacing: 10

                        // документ
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 14
                            color: th.panel
                            border.color: th.line
                            clip: true

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 0

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 40
                                    color: "transparent"

                                    Rectangle {
                                        width: parent.width
                                        height: 1
                                        anchors.bottom: parent.bottom
                                        color: th.line
                                    }

                                    Text {
                                        anchors.left: parent.left
                                        anchors.leftMargin: 14
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "ИЗОБРАЖЕНИЕ"
                                        color: th.faint
                                        font.pixelSize: 10
                                        font.letterSpacing: 1
                                    }

                                    RowLayout {
                                        anchors.right: parent.right
                                        anchors.rightMargin: 8
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 4

                                        Repeater {
                                            model: ["Снимок экрана", "Из буфера", "Файл…"]

                                            delegate: Rectangle {
                                                required property string modelData

                                                implicitWidth: lbl.implicitWidth + 18
                                                height: 26
                                                radius: 7
                                                color: docBtnHover.hovered ? th.panel2 : "transparent"

                                                Text {
                                                    id: lbl

                                                    anchors.centerIn: parent
                                                    text: modelData
                                                    color: th.dim
                                                    font.pixelSize: 11
                                                }

                                                HoverHandler {
                                                    id: docBtnHover
                                                }

                                            }

                                        }

                                    }

                                }

                                Item {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true

                                    Rectangle {
                                        id: docSheet

                                        anchors.centerIn: parent
                                        width: Math.min(parent.width - 32, 520)
                                        height: Math.min(parent.height - 32, 400)
                                        radius: 10
                                        color: "#f7f8fb"

                                        Column {
                                            anchors.fill: parent
                                            anchors.margins: 20
                                            spacing: 9

                                            Text {
                                                text: "Getting started with LocalAI"
                                                color: "#1a2233"
                                                font.pixelSize: 15
                                                font.bold: true
                                            }

                                            Repeater {
                                                model: [0.84, 1, 0.62]

                                                delegate: Rectangle {
                                                    required property real modelData

                                                    width: (docSheet.width - 40) * modelData
                                                    height: 8
                                                    radius: 4
                                                    color: "#d9dfec"
                                                }

                                            }

                                            Rectangle {
                                                width: docSheet.width - 40
                                                height: 46
                                                radius: 6

                                                gradient: Gradient {
                                                    GradientStop {
                                                        position: 0
                                                        color: "#cfd8ef"
                                                    }

                                                    GradientStop {
                                                        position: 1
                                                        color: "#e7ecf7"
                                                    }

                                                }

                                            }

                                            Repeater {
                                                model: [1, 0.84, 0.62]

                                                delegate: Rectangle {
                                                    required property real modelData

                                                    width: (docSheet.width - 40) * modelData
                                                    height: 8
                                                    radius: 4
                                                    color: "#d9dfec"
                                                }

                                            }

                                        }

                                        // рамки распознанных блоков
                                        Rectangle {
                                            x: 14
                                            y: 14
                                            width: 230
                                            height: 26
                                            radius: 4
                                            color: "#1a5b8cff"
                                            border.color: "#5b8cff"
                                            border.width: 1.5

                                            Rectangle {
                                                x: -8
                                                y: -8
                                                width: 18
                                                height: 18
                                                radius: 5
                                                color: "#5b8cff"

                                                Text {
                                                    anchors.centerIn: parent
                                                    text: "1"
                                                    color: "#ffffff"
                                                    font.pixelSize: 10
                                                    font.bold: true
                                                }

                                            }

                                        }

                                        Rectangle {
                                            x: 14
                                            y: 52
                                            width: 300
                                            height: 60
                                            radius: 4
                                            color: "#1a5b8cff"
                                            border.color: "#5b8cff"
                                            border.width: 1.5

                                            Rectangle {
                                                x: -8
                                                y: -8
                                                width: 18
                                                height: 18
                                                radius: 5
                                                color: "#5b8cff"

                                                Text {
                                                    anchors.centerIn: parent
                                                    text: "2"
                                                    color: "#ffffff"
                                                    font.pixelSize: 10
                                                    font.bold: true
                                                }

                                            }

                                        }

                                        Rectangle {
                                            x: 14
                                            y: 150
                                            width: 250
                                            height: 26
                                            radius: 4
                                            color: "#1a5b8cff"
                                            border.color: "#5b8cff"
                                            border.width: 1.5

                                            Rectangle {
                                                x: -8
                                                y: -8
                                                width: 18
                                                height: 18
                                                radius: 5
                                                color: "#5b8cff"

                                                Text {
                                                    anchors.centerIn: parent
                                                    text: "3"
                                                    color: "#ffffff"
                                                    font.pixelSize: 10
                                                    font.bold: true
                                                }

                                            }

                                        }

                                    }

                                }

                            }

                        }

                        // распознанный текст
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 14
                            color: th.panel
                            border.color: th.line
                            clip: true

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 0

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 40
                                    color: "transparent"

                                    Rectangle {
                                        width: parent.width
                                        height: 1
                                        anchors.bottom: parent.bottom
                                        color: th.line
                                    }

                                    Text {
                                        anchors.left: parent.left
                                        anchors.leftMargin: 14
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "РАСПОЗНАННЫЙ ТЕКСТ"
                                        color: th.faint
                                        font.pixelSize: 10
                                        font.letterSpacing: 1
                                    }

                                    RowLayout {
                                        anchors.right: parent.right
                                        anchors.rightMargin: 8
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 4

                                        Repeater {
                                            model: ["Объединить всё", "Копировать"]

                                            delegate: Rectangle {
                                                required property string modelData

                                                implicitWidth: lbl2.implicitWidth + 18
                                                height: 26
                                                radius: 7
                                                color: txtBtnHover.hovered ? th.panel2 : "transparent"

                                                Text {
                                                    id: lbl2

                                                    anchors.centerIn: parent
                                                    text: modelData
                                                    color: th.dim
                                                    font.pixelSize: 11
                                                }

                                                HoverHandler {
                                                    id: txtBtnHover
                                                }

                                            }

                                        }

                                    }

                                }

                                ListView {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    model: [{
                                        "idx": 1,
                                        "meta": "EN · 99% · заголовок",
                                        "src": "Getting started with LocalAI",
                                        "dst": "Начало работы с LocalAI"
                                    }, {
                                        "idx": 2,
                                        "meta": "EN · 97% · абзац",
                                        "src": "Run any OpenAI-compatible model on your own machine. No cloud, no data leaves the device.",
                                        "dst": "Запускайте любую OpenAI-совместимую модель на своём компьютере. Без облака, данные не покидают устройство."
                                    }, {
                                        "idx": 3,
                                        "meta": "EN · 93% · подпись",
                                        "src": "Powered by Ollama",
                                        "dst": "Работает на Ollama"
                                    }]
                                    clip: true
                                    topMargin: 12
                                    bottomMargin: 12
                                    leftMargin: 12
                                    rightMargin: 12
                                    spacing: 9

                                    delegate: Rectangle {
                                        required property var modelData

                                        width: ListView.view.width - 24
                                        height: blockColumn.implicitHeight + 22
                                        radius: 10
                                        color: th.panel2
                                        border.color: th.line

                                        ColumnLayout {
                                            id: blockColumn

                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.top: parent.top
                                            anchors.margins: 11
                                            spacing: 6

                                            RowLayout {
                                                spacing: 7

                                                Rectangle {
                                                    width: 20
                                                    height: 16
                                                    radius: 8
                                                    color: th.accentSoft

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: modelData.idx
                                                        color: th.accent
                                                        font.pixelSize: 9
                                                        font.bold: true
                                                    }

                                                }

                                                Text {
                                                    text: modelData.meta
                                                    color: th.faint
                                                    font.pixelSize: 10
                                                }

                                            }

                                            Text {
                                                text: modelData.src
                                                color: th.dim
                                                font.pixelSize: 13
                                                wrapMode: Text.WordWrap
                                                Layout.fillWidth: true
                                            }

                                            Rectangle {
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 1
                                                color: th.line
                                            }

                                            Text {
                                                text: modelData.dst
                                                color: th.text
                                                font.pixelSize: 13
                                                wrapMode: Text.WordWrap
                                                Layout.fillWidth: true
                                            }

                                        }

                                    }

                                }

                            }

                        }

                    }


                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 44
                        color: th.panel

                        Rectangle {
                            width: parent.width
                            height: 1
                            anchors.top: parent.top
                            color: th.line
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 18
                            anchors.rightMargin: 18
                            spacing: 14

                            Rectangle {
                                implicitWidth: ocrBtnText.implicitWidth + 24
                                height: 30
                                radius: 9
                                color: th.accent

                                Text {
                                    id: ocrBtnText

                                    anchors.centerIn: parent
                                    text: "⛶  Снять область (Ctrl+Shift+S)"
                                    color: "#ffffff"
                                    font.pixelSize: 12
                                    font.bold: true
                                }

                            }

                            Text {
                                text: "OCR tesseract 5"
                                color: th.faint
                                font.pixelSize: 12
                            }

                            Item {
                                Layout.fillWidth: true
                            }

                            RowLayout {
                                spacing: 8
                                Layout.alignment: Qt.AlignVCenter

                                Rectangle {
                                    width: 34
                                    height: 20
                                    radius: 10
                                    color: th.accentSoft
                                    border.color: th.accent

                                    Rectangle {
                                        width: 14
                                        height: 14
                                        radius: 7
                                        color: th.accent
                                        anchors.right: parent.right
                                        anchors.rightMargin: 3
                                        anchors.verticalCenter: parent.verticalCenter
                                    }

                                }

                                Text {
                                    text: "Переводить сразу"
                                    color: th.dim
                                    font.pixelSize: 12
                                }

                            }

                        }

                    }
                }


                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.margins: 18
                    spacing: 10

                    Rectangle {
                        Layout.fillHeight: true
                        Layout.preferredWidth: 300
                        radius: 14
                        color: th.panel
                        border.color: th.line

                        ColumnLayout {
                            anchors.centerIn: parent
                            width: parent.width - 40
                            spacing: 16

                            Item {
                                Layout.alignment: Qt.AlignHCenter
                                width: 104
                                height: 104

                                Rectangle {
                                    id: pulse

                                    anchors.centerIn: parent
                                    width: 104
                                    height: 104
                                    radius: 52
                                    color: "transparent"
                                    border.color: th.accent
                                    border.width: 1
                                    opacity: 0.35

                                    SequentialAnimation on opacity {
                                        loops: Animation.Infinite

                                        NumberAnimation {
                                            from: 0.35
                                            to: 0.05
                                            duration: 1400
                                        }

                                        NumberAnimation {
                                            from: 0.05
                                            to: 0.35
                                            duration: 1400
                                        }

                                    }

                                }

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 104
                                    height: 104
                                    radius: 52
                                    color: th.accentSoft
                                    border.color: th.accent
                                    border.width: 1

                                    Text {
                                        anchors.centerIn: parent
                                        text: "🎙"
                                        font.pixelSize: 34
                                        color: th.accent
                                    }

                                }

                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: "00:12.4"
                                color: th.text
                                font.pixelSize: 26
                                font.bold: true
                            }

                            Row {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: 3

                                Repeater {
                                    model: [12, 26, 38, 20, 44, 30, 16, 34, 22, 40, 14, 28, 18, 36, 24, 10]

                                    delegate: Rectangle {
                                        required property int modelData

                                        width: 4
                                        height: modelData
                                        radius: 2
                                        color: th.accent
                                        opacity: 0.35 + (modelData / 44) * 0.65
                                        anchors.bottom: parent.bottom
                                    }

                                }

                            }

                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter
                                implicitWidth: mchip1.implicitWidth + 20
                                height: 26
                                radius: 13
                                color: th.panel2
                                border.color: th.line

                                Text {
                                    id: mchip1

                                    anchors.centerIn: parent
                                    text: "RU · авто-пунктуация"
                                    color: th.dim
                                    font.pixelSize: 11
                                }

                            }

                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter
                                implicitWidth: mchip2.implicitWidth + 20
                                height: 26
                                radius: 13
                                color: th.panel2
                                border.color: th.line

                                Text {
                                    id: mchip2

                                    anchors.centerIn: parent
                                    text: "whisper-large-v3"
                                    color: th.text
                                    font.pixelSize: 11
                                    font.family: "monospace"
                                }

                            }

                        }

                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 14
                        color: th.panel
                        border.color: th.line
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 40
                                color: "transparent"

                                Rectangle {
                                    width: parent.width
                                    height: 1
                                    anchors.bottom: parent.bottom
                                    color: th.line
                                }

                                Text {
                                    anchors.left: parent.left
                                    anchors.leftMargin: 14
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "РАСШИФРОВКА"
                                    color: th.faint
                                    font.pixelSize: 10
                                    font.letterSpacing: 1
                                }

                                RowLayout {
                                    anchors.right: parent.right
                                    anchors.rightMargin: 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 4

                                    Repeater {
                                        model: ["Модель…", "Язык…"]

                                        delegate: Rectangle {
                                            required property string modelData

                                            implicitWidth: dlbl.implicitWidth + 18
                                            height: 26
                                            radius: 7
                                            color: dBtnHover.hovered ? th.panel2 : "transparent"

                                            Text {
                                                id: dlbl

                                                anchors.centerIn: parent
                                                text: modelData
                                                color: th.dim
                                                font.pixelSize: 11
                                            }

                                            HoverHandler {
                                                id: dBtnHover
                                            }

                                        }

                                    }

                                }

                            }

                            ScrollView {
                                Layout.fillWidth: true
                                Layout.fillHeight: true

                                TextArea {
                                    readOnly: true
                                    color: th.text
                                    font.pixelSize: 16
                                    wrapMode: TextArea.Wrap
                                    textFormat: TextEdit.RichText
                                    topPadding: 16
                                    leftPadding: 18
                                    rightPadding: 18
                                    text: "Сегодня разбираем главное окно переводчика. Нужно, чтобы человек " + "без инструкции понял, где вставить текст, где выбрать язык и как " + "озвучить результат.<br><font color=\"" + th.faint + "\" size=\"2\">00:08 · 96%</font><br><br>" + "Дальше — распознавание текста с экрана и диктовка " + "<font color=\"" + th.dim + "\"><u>голосом, с вставкой сразу в активное приложение…</u></font>"

                                    background: Rectangle {
                                        color: "transparent"
                                    }

                                }

                            }

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.margins: 12
                                spacing: 8

                                Rectangle {
                                    implicitWidth: insBtnText.implicitWidth + 26
                                    height: 34
                                    radius: 9
                                    color: th.accent

                                    Text {
                                        id: insBtnText

                                        anchors.centerIn: parent
                                        text: "⤓  Вставить в активное окно"
                                        color: "#ffffff"
                                        font.pixelSize: 12
                                        font.bold: true
                                    }

                                }

                                Repeater {
                                    model: ["Копировать", "Очистить"]

                                    delegate: Rectangle {
                                        required property string modelData

                                        implicitWidth: blbl.implicitWidth + 24
                                        height: 34
                                        radius: 9
                                        color: th.panel2
                                        border.color: th.line

                                        Text {
                                            id: blbl

                                            anchors.centerIn: parent
                                            text: modelData
                                            color: th.dim
                                            font.pixelSize: 12
                                        }

                                    }

                                }

                                Item {
                                    Layout.fillWidth: true
                                }

                                Rectangle {
                                    implicitWidth: trlbl.implicitWidth + 24
                                    height: 34
                                    radius: 9
                                    color: th.panel2
                                    border.color: th.line

                                    Text {
                                        id: trlbl

                                        anchors.centerIn: parent
                                        text: "Перевести текст"
                                        color: th.dim
                                        font.pixelSize: 12
                                    }

                                }

                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: recentColumn.implicitHeight + 30
                                color: "transparent"

                                Rectangle {
                                    width: parent.width
                                    height: 1
                                    anchors.top: parent.top
                                    color: th.line
                                }

                                ColumnLayout {
                                    id: recentColumn

                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 14
                                    spacing: 6

                                    Text {
                                        text: "НЕДАВНИЕ ДИКТОВКИ"
                                        color: th.faint
                                        font.pixelSize: 10
                                        font.letterSpacing: 1
                                    }

                                    Repeater {
                                        model: [{
                                            "time": "18:12",
                                            "text": "«Проверить сборку numpy и обновить пакеты»",
                                            "dur": "4.2 с"
                                        }, {
                                            "time": "17:58",
                                            "text": "«Записать в журнал, что ярлык переведён на системный бинарь»",
                                            "dur": "7.9 с"
                                        }]

                                        delegate: RowLayout {
                                            required property var modelData

                                            Layout.fillWidth: true
                                            spacing: 10

                                            Text {
                                                text: modelData.time
                                                color: th.faint
                                                font.pixelSize: 10
                                                font.family: "monospace"
                                            }

                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.text
                                                color: th.dim
                                                font.pixelSize: 12
                                                elide: Text.ElideRight
                                            }

                                            Text {
                                                text: modelData.dur
                                                color: th.faint
                                                font.pixelSize: 10
                                            }

                                        }

                                    }

                                }

                            }

                        }

                    }

                }

            }

        }

    }


    SettingsWindow {
        id: settingsWin
    }
}
