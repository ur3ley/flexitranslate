// SPDX-License-Identifier: GPL-3.0-or-later
// FlexiTranslate — окно настроек. Читает и пишет отдельные JSON-файлы через Config.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import FlexiTranslate 1.0

Window {
    id: sw

    width: 880
    height: 620
    minimumWidth: 720
    minimumHeight: 480
    visible: false
    title: "Настройки"
    color: th.bg
    // независимое окно: работает даже когда главное скрыто в трее
    flags: Qt.Window
    modality: Qt.NonModal

    property bool light: false
    property int section: 0

    function themeMode() { return Config.value("ui.theme", "system") }
    function modeIndex(mode) { return mode === "system" ? 0 : (mode === "dark" ? 1 : 2) }
    function refreshTheme() {
        const mode = sw.themeMode()
        sw.light = mode === "light" ? true : (mode === "dark" ? false : !Config.systemDark)
    }

    Component.onCompleted: {
        sw.refreshTheme()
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
    }

    Shortcut { sequences: ["Ctrl+,"]; onActivated: sw.show() }
    Shortcut { sequences: ["Esc"]; onActivated: sw.visible = false }

    Connections {
        target: Config
        function onChanged(key) {
            if (key === "ui.theme")
                sw.refreshTheme()
        }
    }

    RowLayout {
        anchors.fill: parent
        spacing: 0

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
                    model: [qsTr("Общие"), qsTr("Перевод"), qsTr("Провайдеры"), qsTr("Распознавание"), qsTr("Диктовка"), qsTr("Горячие клавиши")]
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
                    text: [qsTr("Общие"), qsTr("Перевод"), qsTr("Провайдеры"), qsTr("Распознавание"), qsTr("Диктовка"), qsTr("Горячие клавиши")][sw.section]
                    color: th.text
                    font.pixelSize: 15
                    font.bold: true
                }
            }

            ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                ColumnLayout {
                    width: Math.min(560, sw.width - 300)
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
                                model: [qsTr("Системная"), qsTr("Тёмная"), qsTr("Светлая")]
                                currentIndex: sw.modeIndex(sw.themeMode())
                                onActivated: Config.setValue("ui.theme",
                                                             currentIndex === 0 ? "system"
                                                                                : (currentIndex === 1 ? "dark" : "light"))
                            }
                        }

                        SettingCard {
                            label: qsTr("Кнопок на панели (максимум)")
                            hint: qsTr("Максимум кнопок на панели (1–12). Видно столько, сколько помещается по ширине окна; остальные прокручиваются стрелками или колесом. Ширина кнопки — по тексту, но не уже трёх букв.")
                            SpinBox {
                                from: 1
                                to: 12
                                value: Config.value("toolbar.limit", 6)
                                editable: true
                                onValueModified: Config.setValue("toolbar.limit", value)
                            }
                        }

                                                SettingCard {
                            label: qsTr("Язык интерфейса")
                            hint: qsTr("Системный берёт язык из локали; переключение без перезапуска.")
                            ThemedCombo {
                                theme: th
                                Layout.preferredWidth: 200
                                model: [qsTr("Системный"), qsTr("Русский"), "English"]
                                currentIndex: {
                                    const l = Config.value("ui.language", "system")
                                    return l === "ru" ? 1 : (l === "en" ? 2 : 0)
                                }
                                onActivated: Config.setValue("ui.language",
                                                             currentIndex === 0 ? "system"
                                                                                : (currentIndex === 1 ? "ru" : "en"))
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

                    // ---- ПЕРЕВОД ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        visible: sw.section === 1

                        SettingCard {
                            label: qsTr("Провайдер")
                            hint: qsTr("OpenAI-совместимый сервер. Список адресов — на вкладке «Провайдеры».")
                            ThemedCombo {
                                id: providerCombo
                                theme: th
                                Layout.preferredWidth: 200
                                model: ["ollama", "fastflowlm", "lmstudio"]
                                currentIndex: Math.max(0, model.indexOf(Config.value("translate.provider", "ollama")))
                                onActivated: Config.setValue("translate.provider", currentText)
                            }
                        }

                        SettingCard {
                            label: qsTr("Модель")
                            hint: qsTr("Имя модели на сервере, например gemma3:4b")
                            TextField {
                                Layout.preferredWidth: 240
                                text: Config.value("translate.model", "")
                                onEditingFinished: Config.setValue("translate.model", text)
                            }
                        }

                        SettingCard {
                            label: qsTr("Языки")
                            hint: qsTr("auto — определять по тексту")
                            RowLayout {
                                spacing: 8
                                TextField {
                                    Layout.preferredWidth: 90
                                    text: Config.value("translate.from", "auto")
                                    onEditingFinished: Config.setValue("translate.from", text)
                                }
                                Text { text: "→"; color: th.faint }
                                TextField {
                                    Layout.preferredWidth: 90
                                    text: Config.value("translate.to", "ru")
                                    onEditingFinished: Config.setValue("translate.to", text)
                                }
                            }
                        }

                        SettingCard {
                            label: qsTr("Автоперевод")
                            hint: qsTr("Переводить по паузе ввода, без Ctrl+Enter.")
                            Switch {
                                checked: Config.value("translate.autoTranslate", true)
                                onToggled: Config.setValue("translate.autoTranslate", checked)
                            }
                        }
                    }

                    // ---- ПРОВАЙДЕРЫ ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        visible: sw.section === 2

                        Repeater {
                            model: ["ollama", "fastflowlm", "lmstudio"]
                            delegate: SettingCard {
                                required property string modelData
                                label: modelData
                                hint: qsTr("Адрес и таймаут (сек)")
                                RowLayout {
                                    spacing: 8
                                    TextField {
                                        Layout.preferredWidth: 260
                                        text: Config.value("providers." + modelData + ".url", "")
                                        onEditingFinished: Config.setValue("providers." + modelData + ".url", text)
                                    }
                                    TextField {
                                        Layout.preferredWidth: 70
                                        text: Config.value("providers." + modelData + ".timeout", 60)
                                        onEditingFinished: Config.setValue("providers." + modelData + ".timeout",
                                                                           parseInt(text) || 60)
                                    }
                                }
                            }
                        }
                    }

                    // ---- OCR ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        visible: sw.section === 3

                        SettingCard {
                            label: qsTr("Движок")
                            hint: qsTr("tesseract — быстро и локально; LLM — раскладка блоков и перевод.")
                            ThemedCombo {
                                theme: th
                                Layout.preferredWidth: 200
                                model: ["tesseract", "tesseract + LLM"]
                                currentIndex: Config.value("ocr.engine", "tesseract") === "tesseract" ? 0 : 1
                                onActivated: Config.setValue("ocr.engine",
                                                             currentIndex === 0 ? "tesseract" : "tesseract+llm")
                            }
                        }

                        SettingCard {
                            label: qsTr("Язык документа")
                            hint: qsTr("auto или код языка, например eng, rus")
                            TextField {
                                Layout.preferredWidth: 160
                                text: Config.value("ocr.lang", "auto")
                                onEditingFinished: Config.setValue("ocr.lang", text)
                            }
                        }

                        SettingCard {
                            label: qsTr("Сразу переводить")
                            hint: qsTr("Показывать перевод рядом с распознанным текстом.")
                            Switch {
                                checked: Config.value("ocr.translate", true)
                                onToggled: Config.setValue("ocr.translate", checked)
                            }
                        }
                    }

                    // ---- ДИКТОВКА ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        visible: sw.section === 4

                        SettingCard {
                            label: qsTr("Движок")
                            hint: qsTr("whisper.cpp — локально, без облака.")
                            ThemedCombo {
                                theme: th
                                Layout.preferredWidth: 200
                                model: ["whisper.cpp"]
                                currentIndex: 0
                            }
                        }

                        SettingCard {
                            label: qsTr("Модель")
                            hint: qsTr("Файл модели whisper, например whisper-large-v3")
                            TextField {
                                Layout.preferredWidth: 260
                                text: Config.value("dictation.model", "whisper-large-v3")
                                onEditingFinished: Config.setValue("dictation.model", text)
                            }
                        }

                        SettingCard {
                            label: "Язык"
                            hint: qsTr("ru, en или auto")
                            TextField {
                                Layout.preferredWidth: 120
                                text: Config.value("dictation.lang", "ru")
                                onEditingFinished: Config.setValue("dictation.lang", text)
                            }
                        }

                        SettingCard {
                            label: qsTr("Авто-пунктуация")
                            hint: qsTr("Расставлять знаки по паузам и интонации.")
                            Switch {
                                checked: Config.value("dictation.punctuation", true)
                                onToggled: Config.setValue("dictation.punctuation", checked)
                            }
                        }

                        SettingCard {
                            label: qsTr("Вставлять по остановке")
                            hint: qsTr("Сразу печатать текст в активное окно — на этапе 5.")
                            Switch {
                                enabled: false
                                checked: Config.value("dictation.insertOnStop", false)
                                onToggled: Config.setValue("dictation.insertOnStop", checked)
                            }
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
}
