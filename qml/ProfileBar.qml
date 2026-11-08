// SPDX-License-Identifier: GPL-3.0-or-later
// Бар чипов-профилей (провайдеры, текст, в будущем — OCR/диктовка/озвучка):
// прокрутка стрелками/колесом, подкрутка к выбранному чипу, необязательная
// точка статуса и галочка активного профиля. Точку рисует statusColorFor
// (пустая — точки нет): цвет зависит от раздела, в котором бар используется.
import QtQuick
import QtQuick.Controls

Item {
    id: profileBar

    // токены темы окна-владельца (bg/panel/panel2/line/text/dim/accent/accentSoft)
    property QtObject theme: null

    property var items: []
    property string currentId: ""
    property string idRole: "id"
    property string labelRole: "name"
    // id активного профиля (галочка «✓»); пусто — галочки нет
    property string activeMarkId: ""
    // функция (id) → цвет точки; "" / undefined — точка скрыта
    property var statusColorFor: null
    // функция (id) → текст подсказки; null — подсказка = имя
    property var tooltipFor: null
    // чип, который нужно подкрутить в видимую часть (ставится reveal())
    property string revealId: ""
    // повод пересчитать цвет точки: statusColorFor — функция, её зависимости
    // привязка не видит (родитель передаёт счётчик изменений статусов)
    property int statusRevision: 0

    signal activated(string id)

    implicitHeight: 38
    implicitWidth: 200

    function itemId(item) {
        if (item === undefined || item === null)
            return ""
        const value = item[profileBar.idRole]
        return value === undefined || value === null ? "" : String(value)
    }

    function itemLabel(item) {
        if (item === undefined || item === null)
            return ""
        const value = item[profileBar.labelRole]
        return value === undefined || value === null ? "" : String(value)
    }

    function dotColor(item) {
        if (profileBar.statusColorFor === null || profileBar.statusColorFor === undefined)
            return ""
        const color = profileBar.statusColorFor(profileBar.itemId(item))
        if (color === undefined || color === null)
            return ""
        return String(color)
    }

    function tooltipText(item) {
        if (profileBar.tooltipFor !== null && profileBar.tooltipFor !== undefined)
            return profileBar.tooltipFor(profileBar.itemId(item))
        return profileBar.itemLabel(item)
    }

    // Прокрутить бар так, чтобы чип был виден целиком: после «Добавить…»
    // профиль появляется за правым краем. Геометрия чипов готова только
    // после раскладки Row, поэтому запрос повторяется таймером.
    function reveal(id) {
        const target = String(id)
        if (target.length === 0)
            return
        profileBar.revealId = target
        revealTimer.restart()
    }

    function performReveal() {
        const target = profileBar.revealId
        if (target.length === 0)
            return
        let index = -1
        for (let i = 0; i < profileBar.items.length; ++i) {
            if (profileBar.itemId(profileBar.items[i]) === target) {
                index = i
                break
            }
        }
        if (index < 0) {
            profileBar.revealId = ""
            return
        }
        const chip = chipRepeater.itemAt(index)
        if (!chip || chip.width <= 0 || barFlick.width <= 60)
            return
        if (index > 0 && chip.x <= 0)
            return
        const margin = 8
        // Желоба под стрелки зарезервированы всегда, ширина Flickable уже
        // без них — ничего пересчитывать не нужно.
        const viewW = barFlick.width
        let x = barFlick.contentX
        if (chip.x < x + margin)
            x = chip.x - margin
        else if (chip.x + chip.width > x + viewW - margin)
            x = chip.x + chip.width - viewW + margin
        const max = Math.max(0, barFlick.contentWidth - viewW)
        barFlick.contentX = Math.max(0, Math.min(max, x))
        profileBar.revealId = ""
    }

    TextMetrics {
        id: minChipMetrics
        font.pixelSize: 13
        text: "WWW"
    }
    readonly property int minChipWidth: Math.max(44, minChipMetrics.advanceWidth + 24)

    Timer {
        id: revealTimer
        interval: 30
        repeat: true
        running: false
        property int attempts: 0
        onTriggered: {
            profileBar.performReveal()
            revealTimer.attempts++
            if (profileBar.revealId.length === 0 || revealTimer.attempts > 6) {
                revealTimer.running = false
                revealTimer.attempts = 0
            }
        }
    }

    // Подравнивание после прокрутки: direction < 0 — к началу (левый край
    // встаёт на начало чипа), direction > 0 — вправо (правый край — на конец
    // чипа). Чипы целиком, без «половинок» у границ.
    function snapTo(direction) {
        const viewW = barFlick.width
        if (viewW <= 0 || barRow.width <= viewW) {
            barFlick.contentX = 0
            return
        }
        const count = chipRepeater.count
        let target = barFlick.contentX
        if (direction < 0) {
            target = 0
            for (let i = 0; i < count; ++i) {
                const chip = chipRepeater.itemAt(i)
                if (!chip)
                    continue
                if (chip.x <= barFlick.contentX + 1)
                    target = chip.x
                else
                    break
            }
        } else {
            const viewRight = barFlick.contentX + viewW
            let best = -1
            for (let i = 0; i < count; ++i) {
                const chip = chipRepeater.itemAt(i)
                if (!chip)
                    continue
                const right = chip.x + chip.width
                if (right <= viewRight + 1)
                    best = right
                else
                    break
            }
            target = best < 0 ? 0 : best - viewW
        }
        const max = Math.max(0, barFlick.contentWidth - viewW)
        target = Math.max(0, Math.min(max, target))
        snapAnimation.stop()
        snapAnimation.to = target
        snapAnimation.start()
    }

    function scrollPage(direction) {
        const viewW = barFlick.width
        const max = Math.max(0, barFlick.contentWidth - viewW)
        let target = barFlick.contentX + direction * viewW * 0.8
        target = Math.max(0, Math.min(max, target))
        barFlick.contentX = target
        snapTo(direction)
    }

    Timer {
        id: snapTimer
        interval: 140
        repeat: false
        property int direction: 1
        onTriggered: profileBar.snapTo(snapTimer.direction)
    }

    NumberAnimation {
        id: snapAnimation
        target: barFlick
        property: "contentX"
        duration: 140
        easing.type: Easing.OutCubic
    }

    Flickable {
        id: barFlick
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.leftMargin: 30
        anchors.right: parent.right
        anchors.rightMargin: 30
        contentWidth: barRow.width
        contentHeight: barRow.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: barRow.width > width

        readonly property bool canLeft: contentX > 1
        readonly property bool canRight: contentX + width < barRow.width - 1

        WheelHandler {
            onWheel: (event) => {
                const max = Math.max(0, barFlick.contentWidth - barFlick.width)
                const delta = event.angleDelta.y !== 0 ? event.angleDelta.y
                                                      : event.angleDelta.x
                if (delta === 0)
                    return
                // delta > 0 — листаем влево (к началу), иначе вправо.
                snapTimer.direction = delta > 0 ? -1 : 1
                barFlick.contentX = Math.max(0, Math.min(max, barFlick.contentX - delta))
                snapTimer.restart()
            }
        }

        // Перетаскивание/флик: после остановки подравниваем край к чипу.
        property real dragStartX: 0
        onMovementStarted: dragStartX = contentX
        onMovementEnded: {
            if (Math.abs(contentX - dragStartX) > 1)
                profileBar.snapTo(contentX > dragStartX ? 1 : -1)
        }

        Row {
            id: barRow
            spacing: 8

            Repeater {
                id: chipRepeater
                model: profileBar.items

                delegate: Rectangle {
                    id: profileChip
                    required property int index
                    required property var modelData

                    readonly property string chipId: profileBar.itemId(modelData)
                    // выбранный чип — тот, что редактируется ниже; активный
                    // профиль помечается отдельной галочкой (это разные вещи)
                    readonly property bool selected: profileBar.currentId === chipId
                    readonly property var dot: {
                        profileBar.statusRevision
                        return profileBar.dotColor(modelData)
                    }
                    readonly property bool showDot: String(dot).length > 0
                    readonly property bool isActive: profileBar.activeMarkId.length > 0
                                                    && profileBar.activeMarkId === chipId

                    height: 34
                    radius: 9
                    width: Math.max(profileBar.minChipWidth, chipContent.implicitWidth + 26)
                    color: profileChip.selected ? profileBar.theme.accentSoft
                                                : (chipHover.hovered ? profileBar.theme.panel2
                                                                     : profileBar.theme.panel)
                    border.color: profileChip.selected ? profileBar.theme.accent
                                                       : profileBar.theme.line

                    Row {
                        id: chipContent
                        anchors.centerIn: parent
                        spacing: 6

                        Rectangle {
                            width: 8
                            height: 8
                            radius: 4
                            anchors.verticalCenter: parent.verticalCenter
                            visible: profileChip.showDot
                            color: profileChip.dot
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: profileBar.itemLabel(profileChip.modelData)
                            color: profileChip.selected ? profileBar.theme.accent
                                                       : (chipHover.hovered ? profileBar.theme.text
                                                                            : profileBar.theme.dim)
                            font.pixelSize: 13
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: profileChip.isActive
                            text: "✓"
                            color: profileBar.theme.accent
                            font.pixelSize: 12
                            font.bold: true
                        }
                    }

                    HoverHandler { id: chipHover }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        // повторный клик выбор не снимает
                        onClicked: profileBar.activated(profileChip.chipId)
                    }

                    ToolTip.visible: chipHover.hovered
                    ToolTip.delay: 500
                    ToolTip.text: profileBar.tooltipText(profileChip.modelData)
                }
            }
        }
    }

    // стрелки — только когда чипы не помещаются
    Rectangle {
        visible: barFlick.canLeft
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: 26; height: 34; radius: 9
        color: profileBar.theme.bg
        border.color: profileBar.theme.line
        Text {
            anchors.centerIn: parent
            text: "‹"; color: profileBar.theme.dim; font.pixelSize: 16
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: profileBar.scrollPage(-1)
        }
    }

    Rectangle {
        visible: barFlick.canRight
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 26; height: 34; radius: 9
        color: profileBar.theme.bg
        border.color: profileBar.theme.line
        Text {
            anchors.centerIn: parent
            text: "›"; color: profileBar.theme.dim; font.pixelSize: 16
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: profileBar.scrollPage(1)
        }
    }
}
