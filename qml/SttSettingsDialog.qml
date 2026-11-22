// SPDX-License-Identifier: GPL-3.0-or-later
// Диалог «Настройки распознавания» раздела настроек «Аудио»: языки профиля STT
// (поле lang, строка «ru,en» — как у Tesseract) и язык модели (поле modelLang,
// по умолчанию «auto»).
//
// Рисуется поверх окна настроек, как остальные мини-диалоги: у отдельного
// Window нет Overlay, затемнение пришлось бы рисовать руками, а снимок окна
// настроек (--grab-settings) не включал бы такой диалог.
//
// Диалог ничего не пишет в конфиг сам: изменения уходят сигналами
// langChanged/modelLangChanged, запись делает окно настроек
// (updateProviderField) — так профиль читается и сохраняется в одном месте.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import FlexiTranslate 1.0

Item {
    id: dlg

    // Токены темы окна настроек (bg/panel/panel2/line/text/dim/faint/accent).
    property QtObject theme: null
    // [{ code, name, en }, …] — Config.languages (передаёт окно настроек).
    property var languages: []
    // Нормализованный профиль провайдера STT; null — профиль удалён/не выбран.
    property var profile: null
    property bool open: false

    signal langChanged(string codes)
    signal modelLangChanged(string value)
    signal closed()

    z: 120
    visible: dlg.open

    // ---------- данные профиля ----------
    readonly property string profileId: dlg.profile !== null ? String(dlg.profile.id) : ""
    readonly property string profileName: dlg.profile !== null ? String(dlg.profile.name) : ""
    readonly property string profileModel: dlg.profile !== null ? String(dlg.profile.model) : ""

    // Коды языков профиля: строка «ru,en» → ["ru","en"] (дубликаты и пустые
    // куски отбрасываются, регистр не важен).
    function selectedCodes() {
        const out = []
        if (dlg.profile === null)
            return out
        const parts = String(dlg.profile.lang).split(",")
        for (let i = 0; i < parts.length; ++i) {
            const code = parts[i].trim()
            if (code.length === 0)
                continue
            let known = false
            for (let k = 0; k < out.length; ++k) {
                if (out[k].toLowerCase() === code.toLowerCase()) {
                    known = true
                    break
                }
            }
            if (!known)
                out.push(code)
        }
        return out
    }

    function languageName(code) {
        const wanted = String(code).toLowerCase()
        for (let i = 0; i < dlg.languages.length; ++i) {
            if (String(dlg.languages[i].code).toLowerCase() === wanted)
                return String(dlg.languages[i].name)
        }
        return wanted.length > 0 ? wanted.toUpperCase() : ""
    }

    function hasCode(code) {
        const wanted = String(code).toLowerCase()
        const list = dlg.selectedCodes()
        for (let i = 0; i < list.length; ++i) {
            if (list[i].toLowerCase() === wanted)
                return true
        }
        return false
    }

    // Добавить/убрать язык: профиль получает новый список кодов, порядок —
    // как в таблице языков (стабильный вид диалога и файла профиля).
    function toggleCode(code) {
        if (dlg.profile === null)
            return
        const wanted = String(code)
        const next = []
        let removed = false
        const current = dlg.selectedCodes()
        for (let i = 0; i < current.length; ++i) {
            if (current[i].toLowerCase() === wanted.toLowerCase())
                removed = true
            else
                next.push(current[i])
        }
        if (!removed)
            next.push(wanted)
        const ordered = []
        for (let i = 0; i < dlg.languages.length; ++i) {
            const item = String(dlg.languages[i].code)
            for (let k = 0; k < next.length; ++k) {
                if (next[k].toLowerCase() === item.toLowerCase())
                    ordered.push(item)
            }
        }
        for (let k = 0; k < next.length; ++k) {
            let known = false
            for (let i = 0; i < ordered.length; ++i) {
                if (ordered[i].toLowerCase() === next[k].toLowerCase()) {
                    known = true
                    break
                }
            }
            if (!known)
                ordered.push(next[k])
        }
        dlg.langChanged(ordered.join(","))
    }

    // Поиск в списке языков: по названию и по коду, выбранные скрыты —
    // их видно чипами выше.
    function pickerLanguages() {
        const query = String(dlg.searchText).trim().toLowerCase()
        const out = []
        for (let i = 0; i < dlg.languages.length; ++i) {
            const item = dlg.languages[i]
            if (dlg.hasCode(String(item.code)))
                continue
            if (query.length > 0
                    && String(item.name).toLowerCase().indexOf(query) < 0
                    && String(item.code).toLowerCase().indexOf(query) < 0)
                continue
            out.push(item)
        }
        return out
    }

    // ---------- язык модели ----------
    // modelLang — новое поле профиля STT: "auto" (модель определяет язык сама)
    // или код языка из таблицы.
    readonly property string modelLangValue: {
        const value = dlg.profile !== null ? String(dlg.profile.modelLang) : ""
        return value.length > 0 ? value : "auto"
    }

    function modelLangLabels() {
        const out = [qsTr("Авто")]
        for (let i = 0; i < dlg.languages.length; ++i)
            out.push(String(dlg.languages[i].name))
        return out
    }

    function modelLangIndex() {
        const wanted = dlg.modelLangValue.toLowerCase()
        if (wanted === "auto" || wanted.length === 0)
            return 0
        for (let i = 0; i < dlg.languages.length; ++i) {
            if (String(dlg.languages[i].code).toLowerCase() === wanted)
                return i + 1
        }
        return 0
    }

    function modelLangCodeAt(index) {
        if (index <= 0 || index > dlg.languages.length)
            return "auto"
        return String(dlg.languages[index - 1].code)
    }

    // ---------- внутреннее состояние ----------
    property bool pickerOpen: false
    property string searchText: ""

    onOpenChanged: {
        if (dlg.open) {
            dlg.pickerOpen = false
            dlg.searchText = ""
        }
    }

    // ---------- вид ----------
    Rectangle {
        anchors.fill: parent
        color: "#00000066"

        MouseArea {
            anchors.fill: parent
            onClicked: dlg.closed()
        }

        Rectangle {
            id: card
            anchors.centerIn: parent
            width: 600
            height: Math.min(dlg.height - 48, body.implicitHeight + 40)
            radius: 14
            color: dlg.theme.panel
            border.color: dlg.theme.line

            // клики по карточке не закрывают диалог
            MouseArea { anchors.fill: parent }

            Flickable {
                anchors.fill: parent
                anchors.margins: 20
                contentWidth: width
                contentHeight: body.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                ColumnLayout {
                    id: body
                    width: parent.width
                    spacing: 14

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        Text {
                            text: qsTr("Настройки распознавания")
                            color: dlg.theme.text
                            font.pixelSize: 15
                            font.bold: true
                        }

                        Text {
                            Layout.fillWidth: true
                            text: dlg.profile === null
                                  ? qsTr("Профиль не выбран или удалён")
                                  : (dlg.profileModel.length > 0
                                     ? qsTr("Провайдер: %1 · модель %2")
                                           .arg(dlg.profileName).arg(dlg.profileModel)
                                     : qsTr("Провайдер: %1").arg(dlg.profileName))
                            color: dlg.profile === null ? dlg.theme.danger : dlg.theme.dim
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                    }

                    // ---- ЯЗЫКИ ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            text: qsTr("ЯЗЫКИ")
                            color: dlg.theme.faint
                            font.pixelSize: 10
                            font.letterSpacing: 1
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: 6

                            Repeater {
                                model: dlg.selectedCodes()

                                delegate: Rectangle {
                                    id: langChip
                                    required property string modelData

                                    height: 26
                                    width: chipRow.implicitWidth + 18
                                    radius: 8
                                    color: dlg.theme.panel2
                                    border.color: chipHover.hovered ? dlg.theme.dim
                                                                    : dlg.theme.line

                                    Row {
                                        id: chipRow
                                        anchors.centerIn: parent
                                        spacing: 6

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: dlg.languageName(langChip.modelData)
                                            color: dlg.theme.text
                                            font.pixelSize: 12
                                        }

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "×"
                                            color: chipHover.hovered ? dlg.theme.danger
                                                                     : dlg.theme.faint
                                            font.pixelSize: 13
                                            font.bold: true
                                        }
                                    }

                                    HoverHandler { id: chipHover }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: dlg.toggleCode(langChip.modelData)
                                    }
                                }
                            }

                            Rectangle {
                                id: addChip
                                width: 30
                                height: 26
                                radius: 8
                                color: addHover.hovered ? dlg.theme.accentSoft : dlg.theme.panel2
                                border.color: dlg.pickerOpen ? dlg.theme.accent : dlg.theme.line

                                Text {
                                    anchors.centerIn: parent
                                    text: dlg.pickerOpen ? "−" : "+"
                                    color: dlg.pickerOpen ? dlg.theme.accent : dlg.theme.dim
                                    font.pixelSize: 14
                                    font.bold: true
                                }

                                HoverHandler { id: addHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        dlg.pickerOpen = !dlg.pickerOpen
                                        dlg.searchText = ""
                                    }
                                }

                                ToolTip.visible: addHover.hovered
                                ToolTip.delay: 500
                                ToolTip.text: qsTr("Добавить язык")
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: dlg.selectedCodes().length === 0
                            text: qsTr("Языки не выбраны — модель определит язык сама.")
                            color: dlg.theme.faint
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }

                        // ---- список языков (поиск + отметки) ----
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            visible: dlg.pickerOpen

                            TextField {
                                id: searchField
                                Layout.fillWidth: true
                                placeholderText: qsTr("Поиск языка…")
                                text: dlg.searchText
                                onTextChanged: dlg.searchText = text
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: Math.min(240,
                                                                  Math.max(72,
                                                                           dlg.pickerLanguages().length * 30 + 8))
                                radius: 10
                                color: dlg.theme.panel2
                                border.color: dlg.theme.line

                                ListView {
                                    id: pickerList
                                    anchors.fill: parent
                                    anchors.margins: 4
                                    clip: true
                                    boundsBehavior: Flickable.StopAtBounds
                                    model: dlg.pickerLanguages()

                                    delegate: ItemDelegate {
                                        id: pickerItem
                                        required property var modelData

                                        width: pickerList.width
                                        height: 30
                                        padding: 0

                                        onClicked: dlg.toggleCode(String(pickerItem.modelData.code))

                                        contentItem: RowLayout {
                                            spacing: 8

                                            Rectangle {
                                                Layout.preferredWidth: 16
                                                Layout.preferredHeight: 16
                                                radius: 4
                                                color: "transparent"
                                                border.color: pickerItem.hovered ? dlg.theme.dim
                                                                                 : dlg.theme.line
                                            }

                                            Text {
                                                Layout.fillWidth: true
                                                text: String(pickerItem.modelData.name)
                                                color: pickerItem.hovered ? dlg.theme.text
                                                                          : dlg.theme.dim
                                                font.pixelSize: 12
                                                elide: Text.ElideRight
                                            }

                                            Text {
                                                text: String(pickerItem.modelData.code).toUpperCase()
                                                color: dlg.theme.faint
                                                font.pixelSize: 10
                                                font.bold: true
                                            }
                                        }

                                        background: Rectangle {
                                            radius: 7
                                            color: pickerItem.hovered ? dlg.theme.panel
                                                                      : "transparent"
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ---- НАСТРОЙКИ МОДЕЛИ ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            text: dlg.profileModel.length > 0
                                  ? qsTr("НАСТРОЙКИ МОДЕЛИ · %1").arg(dlg.profileModel)
                                  : qsTr("НАСТРОЙКИ МОДЕЛИ")
                            color: dlg.theme.faint
                            font.pixelSize: 10
                            font.letterSpacing: 1
                            elide: Text.ElideRight
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12

                            Text {
                                Layout.preferredWidth: 150
                                text: qsTr("Язык")
                                color: dlg.theme.dim
                                font.pixelSize: 12
                            }

                            ThemedCombo {
                                id: modelLangCombo
                                theme: dlg.theme
                                Layout.preferredWidth: 240
                                model: dlg.modelLangLabels()
                                labels: dlg.modelLangLabels()
                                managedIndex: true
                                valueIndex: dlg.modelLangIndex()
                                enabled: dlg.profile !== null
                                onActivated: (index) => dlg.modelLangChanged(dlg.modelLangCodeAt(index))
                            }

                            // сброс к «Авто»
                            Rectangle {
                                Layout.preferredWidth: 34
                                Layout.preferredHeight: 34
                                radius: 8
                                color: resetHover.hovered ? dlg.theme.panel2 : "transparent"
                                border.color: dlg.theme.line
                                enabled: dlg.profile !== null && dlg.modelLangValue !== "auto"

                                Text {
                                    anchors.centerIn: parent
                                    text: "⟳"
                                    color: parent.enabled ? dlg.theme.dim : dlg.theme.faint
                                    font.pixelSize: 15
                                }

                                HoverHandler { id: resetHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: dlg.modelLangChanged("auto")
                                }

                                ToolTip.visible: resetHover.hovered
                                ToolTip.delay: 500
                                ToolTip.text: qsTr("Сбросить к «Авто»")
                            }

                            Item { Layout.fillWidth: true }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: qsTr("«Авто» — модель определяет язык записи сама; код языка ускоряет распознавание.")
                            color: dlg.theme.faint
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: doneLabel.implicitWidth + 34
                            implicitHeight: 36
                            radius: 10
                            color: doneHover.hovered ? Qt.lighter(dlg.theme.accent, 1.12)
                                                     : dlg.theme.accent

                            Text {
                                id: doneLabel
                                anchors.centerIn: parent
                                text: qsTr("Готово")
                                color: "#ffffff"
                                font.pixelSize: 13
                                font.bold: true
                            }

                            HoverHandler { id: doneHover }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: dlg.closed()
                            }
                        }
                    }
                }
            }
        }
    }
}
