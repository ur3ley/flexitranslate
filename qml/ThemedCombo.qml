// SPDX-License-Identifier: GPL-3.0-or-later
// ComboBox в стиле приложения: базовый стиль Qt берёт цвета из палитры и в тёмной
// теме подсветка списка сливается с текстом. Здесь цвета передаются объектом theme.
import QtQuick
import QtQuick.Controls

ComboBox {
    id: ctl

    property QtObject theme
    // Подписи для стабильных id-моделей: contentItem/delegate берут отсюда,
    // иначе — стандартные displayText/modelData (старые вызовы не ломаются).
    property var labels: []
    // Текст при currentIndex < 0 (пустая модель/не выбран провайдер)
    property string placeholder: ""
    // Прямое отображение значения профиля (модель), не зависящее от currentIndex:
    // setModel() может сбить индекс, а профиль — источник истины.
    property string displayValue: ""
    // Управление currentIndex снаружи: setModel() сбрасывает currentIndex в 0,
    // поэтому индекс (и -1 для placeholder) восстанавливаем при смене модели.
    property bool managedIndex: false
    property int valueIndex: -1

    // Что показывать в закрытом комбо: при managedIndex доверяем valueIndex,
    // потому что setModel() может сбросить внутренний currentIndex в 0.
    readonly property int displayIndex: managedIndex ? valueIndex : currentIndex

    onValueIndexChanged: if (managedIndex) currentIndex = valueIndex
    onCountChanged: if (managedIndex) currentIndex = valueIndex
    onModelChanged: if (managedIndex) currentIndex = valueIndex
    Component.onCompleted: if (managedIndex) currentIndex = valueIndex

    function labelAt(index) {
        return (ctl.labels && ctl.labels.length > index && index >= 0)
               ? String(ctl.labels[index]) : ""
    }

    implicitHeight: 34
    implicitWidth: 200
    font.pixelSize: 13
    leftPadding: 10
    rightPadding: 28

    contentItem: Text {
        text: ctl.displayValue.length > 0
              ? ctl.displayValue
              : (ctl.displayIndex < 0 && ctl.placeholder.length > 0
              ? ctl.placeholder
              : (ctl.labelAt(ctl.displayIndex).length > 0
                 ? ctl.labelAt(ctl.displayIndex)
                 : (ctl.managedIndex && ctl.displayIndex >= 0
                    ? ctl.textAt(ctl.displayIndex) : ctl.displayText)))
        font: ctl.font
        color: ctl.displayValue.length === 0 && ctl.displayIndex < 0
               && ctl.placeholder.length > 0
               ? ctl.theme.faint
               : (ctl.enabled ? ctl.theme.text : ctl.theme.faint)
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
            text: ctl.labelAt(index).length > 0 ? ctl.labelAt(index) : modelData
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
