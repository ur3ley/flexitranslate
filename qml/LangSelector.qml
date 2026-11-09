// SPDX-License-Identifier: GPL-3.0-or-later
// Компактный селектор языка результата для панели действий главного окна:
// показывает код языка верхним регистром («RU ▾»), по клику — список языков
// с русскими/нативными названиями. Цвета — из токенов темы окна.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: sel

    property QtObject theme: null
    // [{ code: "ru", name: "Русский" }, …]
    property var languages: []
    property string currentCode: ""
    readonly property int rowHeight: 30

    signal selected(string code)

    implicitWidth: pillRow.implicitWidth + 20
    implicitHeight: 28
    width: implicitWidth
    height: implicitHeight

    readonly property string displayCode: {
        const code = String(sel.currentCode).toUpperCase()
        return code.length > 0 ? code : "—"
    }

    Rectangle {
        id: pill
        anchors.fill: parent
        radius: 8
        color: hover.hovered ? sel.theme.panel2 : sel.theme.panel
        border.color: sel.theme.line

        Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: 5

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: sel.displayCode
                color: hover.hovered ? sel.theme.text : sel.theme.dim
                font.pixelSize: 11
                font.bold: true
                font.letterSpacing: 0.4
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "▾"
                color: sel.theme.faint
                font.pixelSize: 9
            }
        }

        HoverHandler { id: hover }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: menu.visible ? menu.close() : menu.open()
        }

        ToolTip.visible: hover.hovered
        ToolTip.delay: 500
        ToolTip.text: qsTr("Язык результата")
    }

    Popup {
        id: menu
        parent: Overlay.overlay
        width: 230
        padding: 4

        readonly property int listHeight: Math.min(360, sel.languages.length * sel.rowHeight)
        implicitHeight: listHeight + 8

        // вплотную к кнопке; если снизу не влезает — открываем вверх
        x: {
            if (menu.parent === null)
                return 0
            const p = sel.mapToItem(null, 0, 0)
            return Math.max(8, Math.min(p.x, menu.parent.width - menu.width - 8))
        }
        y: {
            if (menu.parent === null)
                return 0
            const p = sel.mapToItem(null, 0, 0)
            const below = p.y + sel.height + 4
            if (below + menu.implicitHeight > menu.parent.height - 8
                    && p.y - menu.implicitHeight - 4 > 8)
                return p.y - menu.implicitHeight - 4
            return Math.max(8, below)
        }

        background: Rectangle {
            radius: 10
            color: sel.theme.panel
            border.color: sel.theme.line
        }

        contentItem: ListView {
            id: langList
            clip: true
            implicitHeight: menu.listHeight
            model: sel.languages
            currentIndex: -1
            boundsBehavior: Flickable.StopAtBounds

            delegate: ItemDelegate {
                id: langItem
                required property int index
                required property var modelData

                width: langList.width
                height: sel.rowHeight
                leftPadding: 10
                rightPadding: 10
                padding: 0

                readonly property bool current: String(langItem.modelData.code) === sel.currentCode

                onClicked: {
                    sel.selected(String(langItem.modelData.code))
                    menu.close()
                }

                contentItem: RowLayout {
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: langItem.modelData.name
                        color: langItem.current ? sel.theme.accent : sel.theme.text
                        font.pixelSize: 13
                        elide: Text.ElideRight
                        horizontalAlignment: Text.AlignLeft
                        verticalAlignment: Text.AlignVCenter
                    }

                    Text {
                        text: String(langItem.modelData.code).toUpperCase()
                        color: langItem.current ? sel.theme.accent : sel.theme.faint
                        font.pixelSize: 10
                        font.bold: true
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                background: Rectangle {
                    radius: 7
                    color: langItem.current ? sel.theme.accentSoft
                                            : (langItem.hovered ? sel.theme.panel2 : "transparent")
                }
            }
        }
    }
}
