// SPDX-License-Identifier: GPL-3.0-or-later
// ComboBox в стиле приложения: базовый стиль Qt берёт цвета из палитры и в тёмной
// теме подсветка списка сливается с текстом. Здесь цвета передаются объектом theme.
import QtQuick
import QtQuick.Controls

ComboBox {
    id: ctl

    property QtObject theme

    implicitHeight: 34
    implicitWidth: 200
    font.pixelSize: 13
    leftPadding: 10
    rightPadding: 28

    contentItem: Text {
        text: ctl.displayText
        font: ctl.font
        color: ctl.enabled ? ctl.theme.text : ctl.theme.faint
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }

    background: Rectangle {
        radius: 8
        color: ctl.theme.panel2
        border.color: ctl.activeFocus || ctl.popup.visible ? ctl.theme.accent : ctl.theme.line
    }

    indicator: Text {
        x: ctl.width - width - 10
        y: (ctl.height - height) / 2
        text: "▾"
        color: ctl.theme.faint
        font.pixelSize: 11
    }

    delegate: ItemDelegate {
        id: item
        width: ctl.width
        height: 32
        highlighted: ctl.highlightedIndex === index

        contentItem: Text {
            leftPadding: 8
            text: modelData
            font.pixelSize: 13
            color: item.highlighted ? "#ffffff" : ctl.theme.text
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }

        background: Rectangle {
            radius: 7
            color: item.highlighted ? ctl.theme.accent : "transparent"
        }
    }

    popup: Popup {
        y: ctl.height + 4
        width: ctl.width
        implicitHeight: contentItem.implicitHeight + 8
        padding: 4
        margins: 0

        background: Rectangle {
            radius: 10
            color: ctl.theme.panel
            border.color: ctl.theme.line
        }

        contentItem: ListView {
            clip: true
            implicitHeight: contentHeight
            model: ctl.delegateModel
            currentIndex: ctl.highlightedIndex
            boundsBehavior: Flickable.StopAtBounds
        }
    }
}
