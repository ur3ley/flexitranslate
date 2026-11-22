// SPDX-License-Identifier: GPL-3.0-or-later
// Диалог «Модели распознавания речи»: каталог ASR-моделей (catalog.json Handy,
// урезанный — assets/stt-models.json), скачивание с Hugging Face с проверкой
// SHA-256, удаление, выбор модели для профиля STT.
//
// Рисуется поверх окна настроек, как «Настройки распознавания»
// (qml/SttSettingsDialog.qml): у отдельного Window не было бы затемнения и
// снимок окна настроек не включал бы диалог.
//
// В конфиг диалог сам не пишет: выбор модели уходит сигналом
// applyRequested(path), профиль правит окно настроек
// (sw.applySttModelPath) — профили читаются и сохраняются в одном месте.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import FlexiTranslate 1.0

Item {
    id: dlg

    // Токены темы окна настроек (bg/panel/panel2/line/text/dim/faint/accent…).
    property QtObject theme: null
    property bool open: false
    // Путь модели активного профиля STT (transcribecpp); пусто — модели нет.
    property string activeModelPath: ""
    // Есть ли профиль transcribecpp, к которому можно применить модель.
    property bool hasTargetProfile: false

    signal applyRequested(string path)
    signal closed()

    z: 150
    visible: dlg.open
    objectName: "sttModelsDialog"

    // ---------- состояние ----------
    property string query: ""
    property string filter: "all" // all | ru | fast | installed
    property var rows: []
    property real diskUsed: 0
    property real diskFree: 0
    property string notice: ""
    // Модель, для которой ждём подтверждения создания профиля.
    property string pendingPath: ""

    // Идентификаторы, которые показываем бейджем «Рекомендуемая».
    readonly property var recommendedIds: ["parakeet-ultra", "gigaam-v3-e2e-ctc"]

    function isRecommended(id) {
        return dlg.recommendedIds.indexOf(String(id)) >= 0
    }

    // Уровень скорости в «столбиках» (A = 4, A− = 3,5, B+ = 3, B = 2, C+ = 1,5, C = 1).
    function barsFor(grade) {
        switch (String(grade)) {
        case "A": return 4
        case "A\u2212": return 3.5
        case "B+": return 3
        case "B": return 2
        case "C+": return 1.5
        case "C": return 1
        default: return 0
        }
    }

    // Ранг точности для сортировки: A — лучший, «—» (нет данных) — в конце.
    function accuracyRank(grade) {
        const order = ["A", "A\u2212", "B+", "B", "B\u2212", "C+", "C"]
        const index = order.indexOf(String(grade))
        return index < 0 ? order.length : index
    }

    // «1,5» — множитель RTF в локали приложения; отрицательное — нет данных.
    function factor(value, digits) {
        const number = Number(value)
        if (!(number >= 0))
            return "\u2014"
        return SttModels.formatNumber(number, digits === undefined ? 1 : digits)
    }

    // Тултип метрик: точные значения вместо грейдов.
    function metricTip(model) {
        if (String(model.gradeAccuracy) === "\u2014") {
            return qsTr("Точность: нет данных WER для русского\nСкорость: ×%1 на GPU, ×%2 на CPU")
                .arg(dlg.factor(model.speedGpu)).arg(dlg.factor(model.speedCpu))
        }
        return qsTr("Точность: %1 % ошибок (FLEURS, RU)\nСкорость: ×%2 на GPU, ×%3 на CPU")
            .arg(dlg.factor(model.werRu, 2))
            .arg(dlg.factor(model.speedGpu))
            .arg(dlg.factor(model.speedCpu))
    }

    // Языковые чипы строки: RU и EN первыми (по ним чаще всего выбирают),
    // затем остальные коды и «+N».
    function languageChips(model) {
        const langs = (model.languages || []).map(function (code) {
            return String(code).toLowerCase()
        })
        const ordered = []
        const preferred = ["ru", "en"]
        for (let p = 0; p < preferred.length; ++p) {
            if (langs.indexOf(preferred[p]) >= 0)
                ordered.push(preferred[p])
        }
        for (let i = 0; i < langs.length; ++i) {
            if (ordered.indexOf(langs[i]) < 0)
                ordered.push(langs[i])
        }
        const out = []
        for (let i = 0; i < ordered.length && i < 2; ++i)
            out.push(ordered[i].toUpperCase())
        if (ordered.length > 2)
            out.push("+" + (ordered.length - 2))
        return out
    }

    function matchesQuery(model) {
        const query = dlg.query.trim().toLowerCase()
        if (query.length === 0)
            return true
        const haystack = (String(model.name) + " " + String(model.description) + " "
                          + String(model.descriptionRu) + " "
                          + String(model.id) + " " + (model.languages || []).join(" "))
                             .toLowerCase()
        return haystack.indexOf(query) >= 0
    }

    function matchesFilter(model) {
        if (dlg.filter === "ru")
            return model.hasRussian === true
        if (dlg.filter === "fast")
            return model.gradeSpeed === "A" || model.gradeSpeed === "A\u2212"
        if (dlg.filter === "installed")
            return model.installed === true
        return true
    }

    function buildRows() {
        const all = SttModels.catalog()
        const installed = []
        const available = []
        for (let i = 0; i < all.length; ++i) {
            const model = all[i]
            if (!dlg.matchesQuery(model) || !dlg.matchesFilter(model))
                continue
            const row = Object.assign({}, model, {
                kind: "model",
                active: model.installed === true && dlg.activeModelPath.length > 0
                        && String(model.path) === dlg.activeModelPath,
                bars: dlg.barsFor(model.gradeSpeed)
            })
            if (model.installed === true)
                installed.push(row)
            else
                available.push(row)
        }

        installed.sort(function (left, right) {
            if (left.active !== right.active)
                return left.active ? -1 : 1
            return String(left.name).localeCompare(String(right.name))
        })
        available.sort(function (left, right) {
            const leftRecommended = dlg.isRecommended(left.id) ? 0 : 1
            const rightRecommended = dlg.isRecommended(right.id) ? 0 : 1
            if (leftRecommended !== rightRecommended)
                return leftRecommended - rightRecommended
            const rank = dlg.accuracyRank(left.gradeAccuracy) - dlg.accuracyRank(right.gradeAccuracy)
            if (rank !== 0)
                return rank
            return String(left.name).localeCompare(String(right.name))
        })

        const out = []
        if (installed.length > 0) {
            out.push({ kind: "section", title: qsTr("НА ЭТОМ КОМПЬЮТЕРЕ"), count: installed.length })
            Array.prototype.push.apply(out, installed)
        }
        if (available.length > 0) {
            out.push({ kind: "section", title: qsTr("ДОСТУПНЫЕ"), count: available.length })
            Array.prototype.push.apply(out, available)
        }
        return out
    }

    function refresh() {
        dlg.refreshRows()
        dlg.diskUsed = SttModels.installedBytes()
        dlg.diskFree = SttModels.freeBytes()
    }

    // Только список строк (поиск/фильтр): статистика каталога не меняется.
    function refreshRows() {
        dlg.rows = dlg.buildRows()
    }

    // Прогресс приходит часто: обновляем только нужную строку (копия
    // массива с новым объектом строки), полный catalog() не перечитываем.
    function updateProgress(id, received, total) {
        const list = dlg.rows
        let changed = false
        const next = []
        for (let i = 0; i < list.length; ++i) {
            const row = list[i]
            if (row.kind !== "model" || String(row.id) !== String(id)) {
                next.push(row)
                continue
            }
            changed = true
            next.push(Object.assign({}, row, {
                downloading: true,
                downloadedBytes: received,
                totalBytes: total > 0 ? total : row.expectedBytes,
                progress: total > 0 ? received / total : 0
            }))
        }
        if (changed)
            dlg.rows = next
    }

    function requestApply(path) {
        if (String(path).length === 0)
            return
        if (dlg.hasTargetProfile) {
            dlg.notice = ""
            dlg.applyRequested(path)
        } else {
            dlg.pendingPath = path
        }
    }

    function confirmCreateProfile() {
        const path = dlg.pendingPath
        dlg.pendingPath = ""
        if (path.length > 0) {
            dlg.notice = ""
            dlg.applyRequested(path)
        }
    }

    // Поиск фильтрует список по мере ввода (73 модели — перестройка дешёвая).
    onQueryChanged: dlg.refreshRows()

    onOpenChanged: {
        if (dlg.open) {
            dlg.query = ""
            dlg.filter = "all"
            dlg.notice = ""
            dlg.pendingPath = ""
            dlg.refresh()
        }
    }

    Connections {
        target: SttModels

        function onCatalogChanged() {
            if (dlg.open)
                dlg.refresh()
        }

        function onDownloadProgress(id, received, total) {
            if (dlg.open)
                dlg.updateProgress(id, received, total)
        }

        function onDownloadFinished(id, ok, error) {
            if (String(error).length > 0)
                dlg.notice = String(error)
            if (dlg.open)
                dlg.refresh()
        }

        function onModelRemoved(id) {
            if (dlg.open)
                dlg.refresh()
        }
    }

    Shortcut {
        sequences: ["Ctrl+F"]
        enabled: dlg.open
        onActivated: searchField.forceActiveFocus()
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
            width: Math.min(900, dlg.width - 32)
            height: Math.min(640, dlg.height - 32)
            radius: 14
            color: dlg.theme.panel
            border.color: dlg.theme.line

            // клики по карточке не закрывают диалог
            MouseArea { anchors.fill: parent }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 10

                // ---- заголовок ----
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            Layout.fillWidth: true
                            text: qsTr("Модели распознавания речи")
                            color: dlg.theme.text
                            font.pixelSize: 15
                            font.bold: true
                            elide: Text.ElideRight
                        }

                        Text {
                            Layout.fillWidth: true
                            text: qsTr("Скачиваются с Hugging Face, проверяются по SHA-256. Работают локально.")
                            color: dlg.theme.dim
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28
                        radius: 8
                        color: closeHover.hovered ? dlg.theme.panel2 : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: "\u00d7"
                            color: dlg.theme.dim
                            font.pixelSize: 17
                        }

                        HoverHandler { id: closeHover }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: dlg.closed()
                        }

                        ToolTip.visible: closeHover.hovered
                        ToolTip.delay: 500
                        ToolTip.text: qsTr("Закрыть (Esc)")
                    }
                }

                // ---- поиск ----
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 34
                    radius: 9
                    color: dlg.theme.panel2
                    border.color: searchField.activeFocus ? dlg.theme.accent : dlg.theme.line

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        Item {
                            Layout.preferredWidth: 14
                            Layout.preferredHeight: 14

                            Rectangle {
                                width: 10
                                height: 10
                                x: 1
                                y: 1
                                radius: 5
                                color: "transparent"
                                border.width: 1
                                border.color: dlg.theme.faint
                            }

                            Rectangle {
                                width: 5
                                height: 1
                                x: 10
                                y: 11
                                rotation: 45
                                color: dlg.theme.faint
                            }
                        }

                        TextField {
                            id: searchField
                            objectName: "sttModelsSearch"
                            Layout.fillWidth: true
                            padding: 0
                            background: null
                            placeholderText: qsTr("Поиск моделей…")
                            placeholderTextColor: dlg.theme.faint
                            color: dlg.theme.text
                            font.pixelSize: 12
                            selectByMouse: true
                            onTextChanged: dlg.query = text
                        }

                        Rectangle {
                            visible: dlg.query.length > 0
                            Layout.preferredWidth: 20
                            Layout.preferredHeight: 20
                            radius: 6
                            color: clearHover.hovered ? dlg.theme.panel : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "\u00d7"
                                color: dlg.theme.faint
                                font.pixelSize: 13
                            }

                            HoverHandler { id: clearHover }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    searchField.text = ""
                                    dlg.query = ""
                                }
                            }
                        }
                    }
                }

                // ---- фильтры ----
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: [
                            { key: "all", label: qsTr("Все") },
                            { key: "ru", label: qsTr("Для русского") },
                            { key: "fast", label: qsTr("Только быстрые") },
                            { key: "installed", label: qsTr("Уже установлены") }
                        ]

                        delegate: Rectangle {
                            id: filterChip
                            required property var modelData

                            Layout.preferredHeight: 28
                            implicitWidth: filterLabel.implicitWidth + 22
                            radius: 8
                            color: dlg.filter === filterChip.modelData.key
                                   ? dlg.theme.accentSoft : dlg.theme.panel2
                            border.color: dlg.filter === filterChip.modelData.key
                                          ? dlg.theme.accent : dlg.theme.line

                            Text {
                                id: filterLabel
                                anchors.centerIn: parent
                                text: filterChip.modelData.label
                                color: dlg.filter === filterChip.modelData.key
                                       ? dlg.theme.text : dlg.theme.dim
                                font.pixelSize: 11
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    dlg.filter = filterChip.modelData.key
                                    dlg.refreshRows()
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }
                }

                // ---- список ----
                ListView {
                    id: modelList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    reuseItems: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: dlg.rows
                    spacing: 2
                    ScrollBar.vertical: ScrollBar {}

                    delegate: Item {
                        id: rowItem
                        required property var modelData
                        required property int index

                        readonly property bool isSection: modelData.kind === "section"
                        readonly property bool isDownloading: !isSection
                                                             && modelData.downloading === true

                        width: modelList.width
                        height: isSection ? 26 : (isDownloading ? 82 : 64)

                        // ---- секция ----
                        RowLayout {
                            visible: rowItem.isSection
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            spacing: 8

                            Text {
                                text: String(rowItem.modelData.title)
                                color: dlg.theme.faint
                                font.pixelSize: 10
                                font.letterSpacing: 1
                            }

                            Text {
                                text: String(rowItem.modelData.count)
                                color: dlg.theme.faint
                                font.pixelSize: 10
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 1
                                Layout.alignment: Qt.AlignVCenter
                                color: dlg.theme.line
                            }
                        }

                        // ---- строка модели ----
                        Rectangle {
                            id: rowBg
                            visible: !rowItem.isSection
                            anchors.fill: parent
                            anchors.leftMargin: 2
                            anchors.rightMargin: 2
                            radius: 9
                            color: rowItem.modelData.active ? dlg.theme.accentSoft
                                                            : (rowHover.hovered ? dlg.theme.panel2
                                                                                : "transparent")
                            border.width: 1
                            border.color: rowItem.modelData.active ? dlg.theme.accent : "transparent"

                            HoverHandler { id: rowHover }

                            // Клик по установленной модели = выбрать её для профиля.
                            MouseArea {
                                anchors.fill: parent
                                enabled: rowItem.modelData.installed === true
                                cursorShape: rowItem.modelData.installed === true
                                             ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: dlg.requestApply(String(rowItem.modelData.path))
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 10
                                spacing: 10

                                // индикатор: радио (установлена) / стрелка (можно скачать)
                                Item {
                                    Layout.preferredWidth: 20
                                    Layout.preferredHeight: 20
                                    Layout.alignment: Qt.AlignVCenter

                                    Rectangle {
                                        visible: rowItem.modelData.installed === true
                                        anchors.centerIn: parent
                                        width: 16
                                        height: 16
                                        radius: 8
                                        color: "transparent"
                                        border.width: 1
                                        border.color: rowItem.modelData.active ? dlg.theme.accent
                                                                               : dlg.theme.line

                                        Rectangle {
                                            visible: rowItem.modelData.active === true
                                            anchors.centerIn: parent
                                            width: 8
                                            height: 8
                                            radius: 4
                                            color: dlg.theme.accent
                                        }
                                    }

                                    Text {
                                        visible: rowItem.modelData.installed !== true
                                        anchors.centerIn: parent
                                        text: "\u2193"
                                        color: dlg.theme.faint
                                        font.pixelSize: 14
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 2

                                    // имя + бейджи + языки
                                    RowLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: 6

                                        Text {
                                            text: String(rowItem.modelData.name)
                                            color: dlg.theme.text
                                            font.pixelSize: 13
                                            font.bold: true
                                            elide: Text.ElideRight
                                            Layout.maximumWidth: 260
                                        }

                                        Rectangle {
                                            visible: dlg.isRecommended(rowItem.modelData.id)
                                            Layout.preferredHeight: 18
                                            implicitWidth: recommendedLabel.implicitWidth + 12
                                            radius: 6
                                            color: dlg.theme.accentSoft
                                            border.color: dlg.theme.accent

                                            Text {
                                                id: recommendedLabel
                                                anchors.centerIn: parent
                                                text: qsTr("Рекомендуемая")
                                                color: dlg.theme.accent
                                                font.pixelSize: 10
                                                font.bold: true
                                            }
                                        }

                                        Rectangle {
                                            visible: String(rowItem.modelData.family) === "gigaam"
                                            Layout.preferredHeight: 18
                                            implicitWidth: ruBadgeLabel.implicitWidth + 12
                                            radius: 6
                                            color: dlg.theme.panel2
                                            border.color: dlg.theme.line

                                            Text {
                                                id: ruBadgeLabel
                                                anchors.centerIn: parent
                                                text: qsTr("Для русского")
                                                color: dlg.theme.text
                                                font.pixelSize: 10
                                            }
                                        }

                                        Row {
                                            spacing: 4

                                            Repeater {
                                                model: dlg.languageChips(rowItem.modelData)

                                                delegate: Rectangle {
                                                    id: langChip
                                                    required property string modelData

                                                    height: 17
                                                    implicitWidth: langChipText.implicitWidth + 10
                                                    radius: 5
                                                    color: "transparent"
                                                    border.color: dlg.theme.line

                                                    Text {
                                                        id: langChipText
                                                        anchors.centerIn: parent
                                                        text: langChip.modelData
                                                        color: dlg.theme.faint
                                                        font.pixelSize: 9
                                                        font.bold: true
                                                    }
                                                }
                                            }
                                        }

                                        // модель вообще не понимает русский — видно
                                        // в фильтре «Все», чтобы не выбрать не ту
                                        Rectangle {
                                            visible: rowItem.modelData.hasRussian !== true
                                            Layout.preferredHeight: 17
                                            implicitWidth: noRuLabel.implicitWidth + 10
                                            radius: 5
                                            color: dlg.theme.panel2
                                            border.color: dlg.theme.line

                                            Text {
                                                id: noRuLabel
                                                anchors.centerIn: parent
                                                text: qsTr("без RU")
                                                color: dlg.theme.faint
                                                font.pixelSize: 9
                                                font.bold: true
                                            }

                                            ToolTip.visible: noRuHover.hovered
                                            ToolTip.delay: 500
                                            ToolTip.text: qsTr("В каталоге нет русского языка — модель не распознаёт русскую речь")

                                            HoverHandler { id: noRuHover }
                                        }

                                        Item { Layout.fillWidth: true }
                                    }

                                    // описание — одна строка; русское, если есть
                                    Text {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: String(rowItem.modelData.descriptionRu).length > 0
                                              ? String(rowItem.modelData.descriptionRu)
                                              : String(rowItem.modelData.description)
                                        color: dlg.theme.faint
                                        font.pixelSize: 11
                                        elide: Text.ElideRight
                                    }

                                    // метрики / прогресс
                                    RowLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: 6
                                        visible: !rowItem.isDownloading

                                        // грейд точности (серый чип) + грейд скорости (контрастный)
                                        Row {
                                            id: gradesRow
                                            spacing: 4

                                            Rectangle {
                                                id: accuracyChip
                                                height: 18
                                                implicitWidth: accuracyLabel.implicitWidth + 12
                                                radius: 5
                                                color: dlg.theme.panel2
                                                border.color: dlg.theme.line

                                                Text {
                                                    id: accuracyLabel
                                                    anchors.centerIn: parent
                                                    text: String(rowItem.modelData.gradeAccuracy)
                                                    color: dlg.theme.dim
                                                    font.pixelSize: 10
                                                    font.bold: true
                                                }
                                            }

                                            Rectangle {
                                                id: speedChipRect
                                                height: 18
                                                implicitWidth: speedLabel.implicitWidth + 12
                                                radius: 5
                                                color: dlg.theme.text
                                                border.color: dlg.theme.text

                                                Text {
                                                    id: speedLabel
                                                    anchors.centerIn: parent
                                                    text: String(rowItem.modelData.gradeSpeed)
                                                    color: dlg.theme.panel
                                                    font.pixelSize: 10
                                                    font.bold: true
                                                }
                                            }

                                            // столбики скорости: заполнение по уровню
                                            Row {
                                                spacing: 2
                                                anchors.verticalCenter: parent.verticalCenter

                                                Repeater {
                                                    model: 4

                                                    delegate: Item {
                                                        id: barItem
                                                        required property int index

                                                        width: 3
                                                        height: 12

                                                        Rectangle {
                                                            anchors.bottom: parent.bottom
                                                            width: parent.width
                                                            height: parent.height
                                                            color: dlg.theme.line
                                                        }

                                                        Rectangle {
                                                            anchors.bottom: parent.bottom
                                                            width: parent.width
                                                            height: Math.round(parent.height
                                                                               * Math.max(0, Math.min(1,
                                                                                   rowItem.modelData.bars - barItem.index)))
                                                            color: dlg.theme.dim
                                                        }
                                                    }
                                                }
                                            }

                                            HoverHandler { id: gradeHover }
                                        }

                                        Text {
                                            text: "\u00b7"
                                            color: dlg.theme.faint
                                            font.pixelSize: 11
                                        }

                                        Text {
                                            text: SttModels.formatBytes(rowItem.modelData.installed === true
                                                                        ? rowItem.modelData.sizeBytes
                                                                        : rowItem.modelData.expectedBytes)
                                            color: dlg.theme.dim
                                            font.pixelSize: 11
                                        }

                                        Text {
                                            text: "\u00b7"
                                            color: dlg.theme.faint
                                            font.pixelSize: 11
                                        }

                                        Text {
                                            text: String(rowItem.modelData.license)
                                            color: dlg.theme.faint
                                            font.pixelSize: 11
                                        }

                                        Text {
                                            visible: String(rowItem.modelData.error).length > 0
                                            Layout.fillWidth: true
                                            text: String(rowItem.modelData.error)
                                            color: dlg.theme.danger
                                            font.pixelSize: 11
                                            elide: Text.ElideRight
                                        }

                                        Item { Layout.fillWidth: true }
                                    }

                                    // прогресс загрузки
                                    RowLayout {
                                        Layout.fillWidth: true
                                        visible: rowItem.isDownloading
                                        spacing: 8

                                        Rectangle {
                                            Layout.preferredWidth: 240
                                            Layout.preferredHeight: 4
                                            radius: 2
                                            color: dlg.theme.line

                                            Rectangle {
                                                width: parent.width * Math.max(0, Math.min(1,
                                                                      rowItem.modelData.progress || 0))
                                                height: parent.height
                                                radius: 2
                                                color: dlg.theme.accent
                                            }
                                        }

                                        Text {
                                            text: rowItem.modelData.queued === true
                                                  ? qsTr("в очереди")
                                                  : (SttModels.formatBytes(rowItem.modelData.downloadedBytes)
                                                     + " / " + SttModels.formatBytes(rowItem.modelData.totalBytes)
                                                     + " \u00b7 "
                                                     + Math.round((rowItem.modelData.progress || 0) * 100) + " %")
                                            color: dlg.theme.dim
                                            font.pixelSize: 11
                                        }

                                        Item { Layout.fillWidth: true }
                                    }
                                }

                                // ---- действия ----
                                RowLayout {
                                    Layout.alignment: Qt.AlignVCenter
                                    spacing: 6

                                    Rectangle {
                                        id: cancelButton
                                        visible: rowItem.isDownloading
                                        Layout.preferredHeight: 28
                                        implicitWidth: cancelLabel.implicitWidth + 20
                                        radius: 8
                                        color: cancelHover.hovered ? dlg.theme.panel : "transparent"
                                        border.color: dlg.theme.line

                                        Text {
                                            id: cancelLabel
                                            anchors.centerIn: parent
                                            text: qsTr("Отмена")
                                            color: dlg.theme.dim
                                            font.pixelSize: 11
                                            font.bold: true
                                        }

                                        HoverHandler { id: cancelHover }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: SttModels.cancel(String(rowItem.modelData.id))
                                        }
                                    }

                                    Rectangle {
                                        id: useButton
                                        visible: !rowItem.isDownloading
                                                 && rowItem.modelData.installed === true
                                                 && rowItem.modelData.active !== true
                                        Layout.preferredHeight: 28
                                        implicitWidth: useLabel.implicitWidth + 20
                                        radius: 8
                                        color: useHover.hovered ? dlg.theme.accentSoft : dlg.theme.panel2
                                        border.color: dlg.theme.line

                                        Text {
                                            id: useLabel
                                            anchors.centerIn: parent
                                            text: qsTr("Использовать")
                                            color: dlg.theme.text
                                            font.pixelSize: 11
                                            font.bold: true
                                        }

                                        HoverHandler { id: useHover }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: dlg.requestApply(String(rowItem.modelData.path))
                                        }
                                    }

                                    Rectangle {
                                        id: trashButton
                                        visible: !rowItem.isDownloading
                                                 && rowItem.modelData.installed === true
                                        Layout.preferredWidth: 28
                                        Layout.preferredHeight: 28
                                        radius: 8
                                        color: trashHover.hovered ? dlg.theme.panel2 : "transparent"

                                        // корзина: крышка, ручка и корпус
                                        Item {
                                            anchors.centerIn: parent
                                            width: 15
                                            height: 15

                                            readonly property color glyphColor: trashHover.hovered
                                                                               ? dlg.theme.danger
                                                                               : dlg.theme.faint

                                            Rectangle {
                                                x: 0
                                                y: 3
                                                width: 15
                                                height: 1.4
                                                radius: 0.7
                                                color: parent.glyphColor
                                            }

                                            Rectangle {
                                                x: 5
                                                y: 1
                                                width: 5
                                                height: 1.4
                                                radius: 0.7
                                                color: parent.glyphColor
                                            }

                                            Rectangle {
                                                x: 1.5
                                                y: 5.5
                                                width: 12
                                                height: 9
                                                radius: 1.5
                                                color: "transparent"
                                                border.width: 1.2
                                                border.color: parent.glyphColor
                                            }
                                        }

                                        HoverHandler { id: trashHover }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: SttModels.remove(String(rowItem.modelData.id),
                                                                        String(rowItem.modelData.quant))
                                        }

                                        ToolTip.visible: trashHover.hovered
                                        ToolTip.delay: 500
                                        ToolTip.text: qsTr("Удалить модель")
                                    }

                                    Rectangle {
                                        id: downloadButton
                                        visible: !rowItem.isDownloading
                                                 && rowItem.modelData.installed !== true
                                        Layout.preferredHeight: 28
                                        implicitWidth: downloadLabel.implicitWidth + 22
                                        radius: 8
                                        color: downloadHover.hovered ? dlg.theme.accentSoft
                                                                     : dlg.theme.panel2
                                        border.color: dlg.theme.line

                                        Text {
                                            id: downloadLabel
                                            anchors.centerIn: parent
                                            text: rowItem.modelData.hasPartial === true
                                                  ? qsTr("Продолжить") : qsTr("Скачать")
                                            color: dlg.theme.text
                                            font.pixelSize: 11
                                            font.bold: true
                                        }

                                        HoverHandler { id: downloadHover }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: SttModels.download(String(rowItem.modelData.id),
                                                                          String(rowItem.modelData.quant))
                                        }
                                    }
                                }
                            }

                            // Тултип метрик: точные значения вместо грейдов.
                            ToolTip {
                                visible: gradeHover.hovered
                                      && rowItem.modelData.gradeAccuracy !== "\u2014"
                                delay: 400
                                text: dlg.metricTip(rowItem.modelData)
                            }
                        }
                    }
                }

                // пустой результат поиска/фильтра
                Text {
                    Layout.fillWidth: true
                    visible: dlg.rows.length === 0
                    text: qsTr("Ничего не найдено — измените запрос или фильтр.")
                    color: dlg.theme.faint
                    font.pixelSize: 12
                }

                // ---- футер ----
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: qsTr("Занято: %1").arg(SttModels.formatBytes(dlg.diskUsed))
                        color: dlg.theme.dim
                        font.pixelSize: 11
                    }

                    Text {
                        visible: dlg.diskFree > 0
                        text: qsTr("из %1 доступно").arg(SttModels.formatBytes(dlg.diskFree))
                        color: dlg.theme.faint
                        font.pixelSize: 11
                    }

                    Rectangle {
                        id: scaleHelp
                        Layout.preferredWidth: 20
                        Layout.preferredHeight: 20
                        radius: 10
                        color: scaleHover.hovered ? dlg.theme.panel2 : "transparent"
                        border.color: dlg.theme.line

                        Text {
                            anchors.centerIn: parent
                            text: "?"
                            color: dlg.theme.dim
                            font.pixelSize: 11
                            font.bold: true
                        }

                        HoverHandler { id: scaleHover }

                        ToolTip.visible: scaleHover.hovered
                        ToolTip.delay: 300
                        ToolTip.text: qsTr("Грейды моделей\nТочность — WER на FLEURS (RU): A < 5 %; A− 5,0–5,9; B+ 6,0–7,4; B 7,5–9,9; B− 10–14,9; C+ 15–24,9; C ≥ 25.\nСкорость — ×RTF на GPU: A ≥ 25; A− 15–24,9; B+ 8–14,9; B 3–7,9; C+ 1,5–2,9; C < 1,5.")
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: String(dlg.notice).length > 0
                        text: String(dlg.notice)
                        color: dlg.theme.warn
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        implicitWidth: closeLabel.implicitWidth + 34
                        implicitHeight: 32
                        radius: 9
                        color: closeButtonHover.hovered ? Qt.lighter(dlg.theme.accent, 1.12)
                                                        : dlg.theme.accent

                        Text {
                            id: closeLabel
                            anchors.centerIn: parent
                            text: qsTr("Закрыть")
                            color: "#ffffff"
                            font.pixelSize: 12
                            font.bold: true
                        }

                        HoverHandler { id: closeButtonHover }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: dlg.closed()
                        }
                    }
                }
            }

            // ---- подтверждение создания профиля ----
            Rectangle {
                id: confirmBar
                visible: dlg.pendingPath.length > 0
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 16
                anchors.bottomMargin: 58
                height: 60
                radius: 10
                color: dlg.theme.panel2
                border.color: dlg.theme.line

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 10

                    Text {
                        Layout.fillWidth: true
                        text: qsTr("Профиля Transcribe нет. Создать его с этой моделью и выбрать для распознавания?")
                        color: dlg.theme.text
                        font.pixelSize: 12
                        wrapMode: Text.WordWrap
                    }

                    Rectangle {
                        implicitWidth: createLabel.implicitWidth + 24
                        implicitHeight: 30
                        radius: 8
                        color: createHover.hovered ? Qt.lighter(dlg.theme.accent, 1.12)
                                                   : dlg.theme.accent

                        Text {
                            id: createLabel
                            anchors.centerIn: parent
                            text: qsTr("Создать")
                            color: "#ffffff"
                            font.pixelSize: 12
                            font.bold: true
                        }

                        HoverHandler { id: createHover }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: dlg.confirmCreateProfile()
                        }
                    }

                    Rectangle {
                        implicitWidth: declineLabel.implicitWidth + 24
                        implicitHeight: 30
                        radius: 8
                        color: declineHover.hovered ? dlg.theme.panel : "transparent"
                        border.color: dlg.theme.line

                        Text {
                            id: declineLabel
                            anchors.centerIn: parent
                            text: qsTr("Отмена")
                            color: dlg.theme.dim
                            font.pixelSize: 12
                        }

                        HoverHandler { id: declineHover }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: dlg.pendingPath = ""
                        }
                    }
                }
            }
        }
    }
}
