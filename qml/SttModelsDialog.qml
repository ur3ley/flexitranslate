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
    // Языковые колонки: коды языков профиля STT в порядке профиля (поле lang).
    // Пусто — окно настроек уже подставило [язык интерфейса, "en"].
    property var languageCodes: []
    // Config.languages: короткий код и нативное название для шапки и тултипов.
    property var languageTable: []

    // Скрываем не больше четырёх колонок; остальные — чип «+N» в шапке.
    readonly property var shownLanguages: languageCodes.slice(0, 4)
    readonly property var moreLanguages: languageCodes.slice(4)
    readonly property bool hasMoreLanguages: moreLanguages.length > 0
    readonly property int languageColumnWidth: hasMoreLanguages ? 44 : 52
    readonly property int moreColumnWidth: hasMoreLanguages ? 40 : 0
    // Бейджи («Рекомендуемая», «Для русского») — отдельная под-колонка сразу
    // после имени: у всех строк одна и та же ширина под имя, поэтому имена
    // обрезаются одинаково. При 4+ языках всё сжимается, чтобы влезть в 880 px.
    readonly property bool compactColumns: hasMoreLanguages
    readonly property int badgeColumnWidth: compactColumns ? 88 : 120
    readonly property int speedColumnWidth: compactColumns ? 80 : 90
    readonly property int sizeColumnWidth: compactColumns ? 80 : 90
    readonly property int actionColumnWidth: compactColumns ? 124 : 130
    // Ширина колонки имени: остаток после фиксированных колонок и отступов.
    // Вычисляем, а не отдаём Layout.fillWidth: иначе шапка и строки получают
    // разную «резину» и грейды уезжают на десяток пикселей.
    readonly property real nameColumnWidth: {
        const extra = hasMoreLanguages ? moreColumnWidth : 0
        const fixed = 20 + badgeColumnWidth + speedColumnWidth + sizeColumnWidth
                      + actionColumnWidth + extra
                      + shownLanguages.length * languageColumnWidth
        const gaps = (shownLanguages.length + (hasMoreLanguages ? 1 : 0) + 5) * 10
        return Math.max(80, card.width - 58 - fixed - gaps)
    }

    signal applyRequested(string path)
    signal closed()

    z: 150
    visible: dlg.open
    objectName: "sttModelsDialog"

    // ---------- состояние ----------
    property string query: ""
    property string filter: "all" // all | mine | fast | installed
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

    // Короткий код колонки: «ru» → «RU», «fil-PH» → «FIL» (как в макете).
    function langShort(code) {
        const primary = String(code).split("-")[0].split("_")[0]
        return primary.slice(0, 3).toUpperCase()
    }

    // Нативное название языка для тултипов шапки («Русский», «Deutsch»).
    function langName(code) {
        const wanted = String(code).toLowerCase()
        for (let i = 0; i < dlg.languageTable.length; ++i) {
            if (String(dlg.languageTable[i].code).toLowerCase() === wanted)
                return String(dlg.languageTable[i].name)
        }
        const primary = wanted.split("-")[0].split("_")[0]
        for (let i = 0; i < dlg.languageTable.length; ++i) {
            if (String(dlg.languageTable[i].code).toLowerCase() === primary)
                return String(dlg.languageTable[i].name)
        }
        return dlg.langShort(code)
    }

    // Список названий скрытых языков для тултипа чипа «+N».
    function moreLanguageNames() {
        const names = []
        for (let i = 0; i < dlg.moreLanguages.length; ++i)
            names.push(dlg.langName(dlg.moreLanguages[i]))
        return names.join(", ")
    }

    function selectedLanguageNames() {
        const names = []
        for (let i = 0; i < dlg.languageCodes.length; ++i)
            names.push(dlg.langName(dlg.languageCodes[i]))
        return names.join(", ")
    }

    // Тултип грейда точности: для своего языка либо «модель не поддерживает».
    function accuracyTip(id, code) {
        const name = dlg.langName(code)
        if (!SttModels.supportsLanguage(String(id), code))
            return qsTr("Модель не поддерживает язык «%1»").arg(name)
        const wer = Number(SttModels.werFor(String(id), code))
        if (!(wer >= 0))
            return qsTr("Точность для языка «%1»: нет данных FLEURS").arg(name)
        return qsTr("Точность для языка «%1»: %2 % ошибок (FLEURS)")
            .arg(name).arg(SttModels.formatNumber(wer, 2))
    }

    // Тултип скорости: RTF вместо грейда.
    function speedTip(model) {
        return qsTr("Скорость: ×%1 на GPU, ×%2 на CPU")
            .arg(dlg.factor(model.speedGpu)).arg(dlg.factor(model.speedCpu))
    }

    // Грейды точности по языковым колонкам — в порядке профиля.
    function gradesFor(model) {
        const out = []
        for (let i = 0; i < dlg.shownLanguages.length; ++i)
            out.push(SttModels.accuracyGrade(String(model.id), dlg.shownLanguages[i]))
        return out
    }

    // Понимает ли модель хотя бы один из выбранных языков.
    function knowsAny(model) {
        const codes = dlg.languageCodes
        if (codes.length === 0)
            return model.hasRussian === true
        for (let i = 0; i < codes.length; ++i) {
            if (SttModels.supportsLanguage(String(model.id), codes[i]))
                return true
        }
        return false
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
        if (dlg.filter === "mine")
            return dlg.knowsAny(model)
        if (dlg.filter === "fast")
            return model.gradeSpeed === "A" || model.gradeSpeed === "A\u2212"
        if (dlg.filter === "installed")
            return model.installed === true
        return true
    }

    function buildRows() {
        const all = SttModels.catalog()
        const installed = []
        const mine = []
        const rest = []
        for (let i = 0; i < all.length; ++i) {
            const model = all[i]
            if (!dlg.matchesQuery(model) || !dlg.matchesFilter(model))
                continue
            const row = Object.assign({}, model, {
                kind: "model",
                active: model.installed === true && dlg.activeModelPath.length > 0
                        && String(model.path) === dlg.activeModelPath,
                bars: dlg.barsFor(model.gradeSpeed),
                knowsMine: dlg.knowsAny(model),
                grades: dlg.gradesFor(model),
                // Прочие языки модели — вторая строка колонки «Размер».
                otherLangs: Math.max(0, (model.languages || []).length
                                        - dlg.shownLanguages.length)
            })
            if (model.installed === true)
                installed.push(row)
            else if (row.knowsMine)
                mine.push(row)
            else
                rest.push(row)
        }

        const compare = function (left, right) {
            const leftRecommended = dlg.isRecommended(left.id) ? 0 : 1
            const rightRecommended = dlg.isRecommended(right.id) ? 0 : 1
            if (leftRecommended !== rightRecommended)
                return leftRecommended - rightRecommended
            // Точность — по первому языку профиля (порядок колонок).
            const rank = dlg.accuracyRank(String(left.grades[0]))
                       - dlg.accuracyRank(String(right.grades[0]))
            if (rank !== 0)
                return rank
            return String(left.name).localeCompare(String(right.name))
        }

        installed.sort(function (left, right) {
            if (left.active !== right.active)
                return left.active ? -1 : 1
            return compare(left, right)
        })
        mine.sort(compare)
        rest.sort(compare)

        const out = []
        if (installed.length > 0) {
            out.push({ kind: "section", title: qsTr("НА ЭТОМ КОМПЬЮТЕРЕ"), count: installed.length })
            Array.prototype.push.apply(out, installed)
        }
        if (mine.length > 0 || rest.length > 0) {
            out.push({ kind: "section", title: qsTr("ДОСТУПНЫЕ"),
                       count: mine.length + rest.length })
            if (mine.length > 0) {
                // Первая группа — модели, которые понимают ваши языки (Handy-стиль).
                out.push({ kind: "label", title: qsTr("ДЛЯ ВАШИХ ЯЗЫКОВ"), count: mine.length })
                Array.prototype.push.apply(out, mine)
            }
            if (rest.length > 0) {
                if (mine.length > 0)
                    out.push({ kind: "label", title: qsTr("ОСТАЛЬНЫЕ"), count: rest.length })
                Array.prototype.push.apply(out, rest)
            }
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

    // Языки профиля изменились — грейды и группы в колонках надо пересчитать.
    onLanguageCodesChanged: {
        if (dlg.open)
            dlg.refreshRows()
    }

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
            // Окно настроек — от 880 px: 880 максимум и 12 px с каждой стороны,
            // чтобы диалог не упирался в края на минимальной ширине.
            width: Math.min(880, dlg.width - 24)
            height: Math.min(640, dlg.height - 24)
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
                            { key: "mine", label: qsTr("Для моих языков") },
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

                            HoverHandler { id: filterHover }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    dlg.filter = filterChip.modelData.key
                                    dlg.refreshRows()
                                }
                            }

                            // «Для моих языков» — хотя бы один язык профиля STT.
                            ToolTip.visible: filterChip.modelData.key === "mine"
                                             && filterHover.hovered
                            ToolTip.delay: 400
                            ToolTip.text: qsTr("Модели, которые понимают хотя бы один из ваших языков: %1")
                                .arg(dlg.selectedLanguageNames())
                        }
                    }

                    Item { Layout.fillWidth: true }
                }

                // ---- шапка таблицы ----
                // Колонки фиксированной ширины: грейды стоят строго друг под
                // другом. Шапка прижата к правому краю (как и фиксированные
                // колонки строки), поэтому ширина резиновой колонки имени на
                // выравнивание не влияет. Шапка не скроллится со списком.
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 22

                    RowLayout {
                        anchors.right: parent.right
                        // rowBg.rightMargin 2 + внутренний отступ строки 10.
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 10

                        // Пустая ячейка под бейджи: держит шапку на одной сетке
                        // со строками, даже если бейджей нет.
                        Item {
                            Layout.preferredWidth: dlg.badgeColumnWidth
                            Layout.preferredHeight: 1
                        }

                        Repeater {
                            model: dlg.shownLanguages

                            delegate: Item {
                                id: langHead
                                required property string modelData

                                Layout.preferredWidth: dlg.languageColumnWidth
                                Layout.preferredHeight: 18

                                Text {
                                    anchors.centerIn: parent
                                    text: dlg.langShort(langHead.modelData)
                                    color: dlg.theme.faint
                                    font.pixelSize: 9
                                    font.letterSpacing: 1
                                }

                                HoverHandler { id: langHeadHover }

                                // Полное название языка — в тултипе шапки.
                                ToolTip.visible: langHeadHover.hovered
                                ToolTip.delay: 400
                                ToolTip.text: qsTr("Язык колонки: %1").arg(dlg.langName(langHead.modelData))
                            }
                        }

                        // Языки профиля сверх четырёх — чип «+N» с полным списком.
                        Item {
                            visible: dlg.hasMoreLanguages
                            Layout.preferredWidth: dlg.moreColumnWidth
                            Layout.preferredHeight: 18

                            Rectangle {
                                anchors.centerIn: parent
                                height: 17
                                implicitWidth: moreLabel.implicitWidth + 10
                                radius: 5
                                color: dlg.theme.panel2
                                border.color: dlg.theme.line

                                Text {
                                    id: moreLabel
                                    anchors.centerIn: parent
                                    text: "+" + dlg.moreLanguages.length
                                    color: dlg.theme.faint
                                    font.pixelSize: 9
                                    font.bold: true
                                }
                            }

                            HoverHandler { id: moreHover }
                            ToolTip.visible: moreHover.hovered
                            ToolTip.delay: 400
                            ToolTip.text: dlg.moreLanguageNames()
                        }

                        Text {
                            Layout.preferredWidth: dlg.speedColumnWidth
                            text: qsTr("СКОРОСТЬ")
                            color: dlg.theme.faint
                            font.pixelSize: 9
                            font.letterSpacing: 1
                        }

                        Text {
                            Layout.preferredWidth: dlg.sizeColumnWidth
                            text: qsTr("РАЗМЕР")
                            color: dlg.theme.faint
                            font.pixelSize: 9
                            font.letterSpacing: 1
                        }

                        Item {
                            Layout.preferredWidth: dlg.actionColumnWidth
                            Layout.preferredHeight: 20

                            Rectangle {
                                id: scaleHelp
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                width: 20
                                height: 20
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
                                ToolTip.text: qsTr("Грейды моделей\nТочность — WER на FLEURS для языка колонки: A < 5 %; A− 5,0–5,9; B+ 6,0–7,4; B 7,5–9,9; B− 10–14,9; C+ 15–24,9; C ≥ 25.\nСкорость — ×RTF на GPU: A ≥ 25; A− 15–24,9; B+ 8–14,9; B 3–7,9; C+ 1,5–2,9; C < 1,5.")
                            }
                        }
                    }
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
                        readonly property bool isLabel: modelData.kind === "label"
                        readonly property bool isDownloading: !isSection && !isLabel
                                                             && modelData.downloading === true

                        width: modelList.width
                        height: isSection ? 26 : (isLabel ? 22 : (isDownloading ? 82 : 64))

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

                        // ---- подпись группы внутри «Доступных» ----
                        RowLayout {
                            visible: rowItem.isLabel
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 6
                            spacing: 7

                            Text {
                                text: String(rowItem.modelData.title)
                                color: dlg.theme.dim
                                font.pixelSize: 9
                                font.letterSpacing: 1
                                font.bold: true
                            }

                            Text {
                                text: String(rowItem.modelData.count)
                                color: dlg.theme.faint
                                font.pixelSize: 9
                            }

                            Item { Layout.fillWidth: true }
                        }

                        // ---- строка модели ----
                        Rectangle {
                            id: rowBg
                            visible: !rowItem.isSection && !rowItem.isLabel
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
                                    Layout.preferredWidth: dlg.nameColumnWidth
                                    Layout.minimumWidth: 80
                                    spacing: 2

                                    // Только имя: бейджи вынесены в отдельную
                                    // фиксированную под-колонку, поэтому у всех
                                    // строк под имя одна и та же ширина.
                                    Text {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: String(rowItem.modelData.name)
                                        color: dlg.theme.text
                                        font.pixelSize: 13
                                        font.bold: true
                                        elide: Text.ElideRight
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

                                // ---- бейджи: фиксированная под-колонка ----
                                // Ширина не зависит от содержимого (пустая у строк
                                // без бейджей), поэтому таблица не «прыгает».
                                // Не влезли в одну строку — переносятся на вторую.
                                Item {
                                    Layout.preferredWidth: dlg.badgeColumnWidth
                                    Layout.preferredHeight: 40
                                    Layout.alignment: Qt.AlignVCenter

                                    Flow {
                                        width: parent.width
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 4

                                        Rectangle {
                                            visible: dlg.isRecommended(rowItem.modelData.id)
                                            height: 18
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
                                            height: 18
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
                                    }
                                }

                                // ---- колонки языков профиля (порядок профиля) ----
                                Repeater {
                                    model: dlg.shownLanguages

                                    delegate: Item {
                                        id: gradeCell
                                        required property string modelData
                                        required property int index

                                        Layout.preferredWidth: dlg.languageColumnWidth
                                        Layout.preferredHeight: 20

                                        Rectangle {
                                            anchors.centerIn: parent
                                            height: 18
                                            implicitWidth: gradeLabel.implicitWidth + 12
                                            radius: 5
                                            color: dlg.theme.panel2
                                            border.color: dlg.theme.line

                                            Text {
                                                id: gradeLabel
                                                anchors.centerIn: parent
                                                text: rowItem.modelData.grades
                                                      && rowItem.modelData.grades[gradeCell.index]
                                                      ? String(rowItem.modelData.grades[gradeCell.index])
                                                      : "\u2014"
                                                color: String(rowItem.modelData.grades
                                                              && rowItem.modelData.grades[gradeCell.index])
                                                       === "\u2014"
                                                       ? dlg.theme.faint : dlg.theme.dim
                                                font.pixelSize: 10
                                                font.bold: true
                                            }
                                        }
                                        HoverHandler { id: gradeCellHover }

                                        ToolTip.visible: gradeCellHover.hovered
                                        ToolTip.delay: 400
                                        ToolTip.text: dlg.accuracyTip(rowItem.modelData.id,
                                                                      gradeCell.modelData)
                                    }
                                }

                                // место под чип «+N» в шапке
                                Item {
                                    visible: dlg.hasMoreLanguages
                                    Layout.preferredWidth: dlg.moreColumnWidth
                                    Layout.preferredHeight: 1
                                }

                                // ---- скорость: грейд + полоски ----
                                RowLayout {
                                    Layout.preferredWidth: dlg.speedColumnWidth
                                    Layout.preferredHeight: 20
                                    spacing: 4

                                    Rectangle {
                                        Layout.preferredWidth: 26
                                        Layout.preferredHeight: 18
                                        radius: 5
                                        color: dlg.theme.text
                                        border.color: dlg.theme.text

                                        Text {
                                            anchors.centerIn: parent
                                            text: String(rowItem.modelData.gradeSpeed)
                                            color: dlg.theme.panel
                                            font.pixelSize: 10
                                            font.bold: true
                                        }
                                    }

                                    Row {
                                        Layout.alignment: Qt.AlignVCenter
                                        spacing: 2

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

                                    Item { Layout.fillWidth: true }

                                    HoverHandler { id: speedHover }

                                    ToolTip.visible: speedHover.hovered
                                    ToolTip.delay: 400
                                    ToolTip.text: dlg.speedTip(rowItem.modelData)
                                }

                                // ---- размер и лицензия ----
                                ColumnLayout {
                                    Layout.preferredWidth: dlg.sizeColumnWidth
                                    Layout.preferredHeight: 20
                                    spacing: 0

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 4

                                        Text {
                                            text: SttModels.formatBytes(rowItem.modelData.installed === true
                                                                        ? rowItem.modelData.sizeBytes
                                                                        : rowItem.modelData.expectedBytes)
                                            color: dlg.theme.dim
                                            font.pixelSize: 11
                                        }

                                        // Языки модели сверх показанных колонок.
                                        Text {
                                            visible: rowItem.modelData.otherLangs > 0
                                            text: "+" + rowItem.modelData.otherLangs
                                            color: dlg.theme.faint
                                            font.pixelSize: 9
                                        }

                                        Item { Layout.fillWidth: true }
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: String(rowItem.modelData.license)
                                        color: dlg.theme.faint
                                        font.pixelSize: 9
                                        elide: Text.ElideRight
                                    }
                                }

                                // ---- действия ----
                                RowLayout {
                                    Layout.preferredWidth: dlg.actionColumnWidth
                                    Layout.preferredHeight: 28
                                    Layout.alignment: Qt.AlignVCenter
                                    spacing: 6

                                    Item { Layout.fillWidth: true }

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
