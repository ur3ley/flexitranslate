// SPDX-License-Identifier: GPL-3.0-or-later
// FlexiTranslate — главное окно: панель быстрых кнопок + два поля с панелями действий.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import FlexiTranslate 1.0

ApplicationWindow {
    id: win

    width: 1100
    height: 720
    minimumWidth: 720
    minimumHeight: 480
    visible: true
    title: "FlexiTranslate"
    color: th.bg

    property bool light: false
    property bool sizeRestored: false
    property int toolbarRevision: 0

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
    }

    TextMetrics {
        id: threeChars
        font.pixelSize: 13
        text: "WWW"
    }
    readonly property int minChipWidth: Math.max(44, threeChars.advanceWidth + 24)

    // ---------- сохранение геометрии ----------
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
        win.width = Config.value("ui.windowWidth", 1100)
        win.height = Config.value("ui.windowHeight", 720)
        win.sizeRestored = true
        win.light = Config.value("ui.theme", "dark") === "light"

        const args = Qt.application.arguments
        if (args.indexOf("--settings") >= 0)
            win.openSettings()
        if (args.indexOf("--light") >= 0)
            win.light = true
        if (args.indexOf("--print-geometry") >= 0)
            Qt.callLater(() => console.log("GEOM win", win.x, win.y, win.width, win.height))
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
        }
    }

    function openSettings() { settingsWin.show() }
    function toggleTheme() {
        win.light = !win.light
        Config.setValue("ui.theme", win.light ? "light" : "dark")
    }

    Shortcut { sequences: ["Ctrl+T"]; onActivated: win.toggleTheme() }
    Shortcut { sequences: ["Ctrl+,"]; onActivated: win.openSettings() }

    // Кнопка панели действий: иконка из системной темы + подсказка.
    // Цвета передаются снаружи: inline-компонент не видит id из окна.
    component PaneAction: ToolButton {
        property string iconName: ""
        property string tip: ""
        property color hoverColor: "transparent"
        property color iconColor: "transparent"

        icon.name: iconName
        icon.color: iconColor
        icon.width: 17
        icon.height: 17
        display: AbstractButton.IconOnly
        implicitWidth: 32
        implicitHeight: 30
        padding: 0
        background: Rectangle {
            radius: 8
            color: parent.hovered ? parent.hoverColor : "transparent"
        }
        ToolTip.visible: hovered
        ToolTip.delay: 450
        ToolTip.text: tip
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
                    ToolTip.text: "Настройки (Ctrl+,)"
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                anchors.bottom: parent.bottom
                color: th.line
            }
        }

        // ---------- панель быстрых кнопок ----------
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 56
            Layout.leftMargin: 20
            Layout.rightMargin: 20

            RowLayout {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Repeater {
                    model: {
                        win.toolbarRevision // пересобирать при изменении настроек
                        return win.toolbarButtons()
                    }

                    delegate: Rectangle {
                        id: chip
                        required property var modelData

                        height: 34
                        radius: 9
                        color: chipHover.hovered ? th.accentSoft : th.panel2
                        border.color: th.line
                        width: Math.max(win.minChipWidth, chipLabel.implicitWidth + 26)

                        Text {
                            id: chipLabel
                            anchors.centerIn: parent
                            text: chip.modelData
                            color: chipHover.hovered ? th.accent : th.dim
                            font.pixelSize: 13
                        }

                        HoverHandler { id: chipHover }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: console.log("кнопка панели:", chip.modelData)
                        }

                        ToolTip.visible: chipHover.hovered
                        ToolTip.delay: 500
                        ToolTip.text: "Функция не назначена"
                    }
                }

                Item { Layout.fillWidth: true }
            }
        }

        // ---------- два поля с панелями действий ----------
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

                    // панель: микрофон слева, буфер справа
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
                                tip: "Диктовать текст"
                                hoverColor: th.panel2
                                iconColor: th.dim
                            }

                            Item { Layout.fillWidth: true }

                            PaneAction {
                                iconName: "edit-paste"
                                tip: "Вставить из буфера (Ctrl+V)"
                                hoverColor: th.panel2
                                iconColor: th.dim
                            }

                            PaneAction {
                                iconName: "edit-clear"
                                tip: "Очистить поле"
                                hoverColor: th.panel2
                                iconColor: th.dim
                                onClicked: srcText.text = ""
                            }
                        }

                        Rectangle {
                            width: parent.width
                            height: 1
                            anchors.bottom: parent.bottom
                            color: th.line
                        }
                    }

                    ScrollView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        TextArea {
                            id: srcText
                            placeholderText: "Введите текст или вставьте из буфера…"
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

                    // панель: буфер слева, прослушать справа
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
                                iconName: "edit-copy"
                                tip: "Копировать перевод"
                                hoverColor: th.panel2
                                iconColor: th.dim
                            }

                            Item { Layout.fillWidth: true }

                            PaneAction {
                                iconName: "media-playback-start"
                                tip: "Прослушать перевод"
                                hoverColor: th.panel2
                                iconColor: th.dim
                            }
                        }

                        Rectangle {
                            width: parent.width
                            height: 1
                            anchors.bottom: parent.bottom
                            color: th.line
                        }
                    }

                    ScrollView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        TextArea {
                            id: dstText
                            readOnly: true
                            placeholderText: "Перевод появится здесь"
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

    SettingsWindow {
        id: settingsWin
    }
}
