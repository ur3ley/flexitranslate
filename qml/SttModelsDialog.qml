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
    // Активный профиль STT (providers.profiles по audio.sttProviderId);
    // null — профиля STT нет. Из него подзаголовок «Сейчас: …».
    property var activeProfile: null

    readonly property bool hasActiveProfile: activeProfile !== null
    readonly property string activeProfileName: hasActiveProfile
                                                 ? String(activeProfile.name) : ""
    readonly property string activeProfileType: hasActiveProfile
                                                 ? String(activeProfile.type) : ""
    readonly property bool activeIsLocal: activeProfileType === "transcribecpp"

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
    // «Создать локальный профиль»: профиль transcribecpp без модели.
    signal createProfileRequested()
    // «Текст» из мини-диалога перевода: перейти в раздел «Текст» настроек.
    signal openTextSettingsRequested()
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

    // «Доперевести»: сколько описаний без перевода и состояние прогона.
    property int untranslated: 0
    property string translationLang: ""
    property bool translateOpen: false
    property bool translating: false
    property int translateDone: 0
    property int translateTotal: 0
    property string translateError: ""
    property string toast: ""
    // [{ id, label }] — профили из text.profiles для комбо в мини-диалоге.
    property var textProfileModel: []
    property int textProfileIndex: 0

    // Идентификаторы, которые показываем бейджем «Рекомендуемая».
    readonly property var recommendedIds: ["parakeet-ultra", "gigaam-v3-e2e-ctc"]

    function isRecommended(id) {
        return dlg.recommendedIds.indexOf(String(id)) >= 0
    }

    // Ранг точности для сортировки: A+ — лучший, «?»/«—» — в конце.
    // Порядок — шкала Handy (потолки A/B/C/D/F, подгрейды ×∛2).
    function accuracyRank(grade) {
        const order = ["A+", "A", "A\u2212", "B+", "B", "B\u2212",
                       "C+", "C", "C\u2212", "D", "F"]
        const index = order.indexOf(String(grade))
        return index < 0 ? order.length : index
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
            return qsTr("Нет замера для языка «%1»").arg(name)
        return qsTr("Точность для языка «%1»: %2 % ошибок (FLEURS)")
            .arg(name).arg(SttModels.formatNumber(wer, 2))
    }

    // Имя модели по пути: из каталога (совпал path) либо имя файла.
    function modelNameForPath(path) {
        const wanted = String(path).trim()
        if (wanted.length === 0)
            return ""
        const all = SttModels.catalog()
        for (let i = 0; i < all.length; ++i) {
            if (String(all[i].targetPath) === wanted)
                return String(all[i].name)
        }
        const parts = wanted.split("/")
        return parts[parts.length - 1]
    }

    // Что используется сейчас: профиль и его модель (или внешний CLI).
    readonly property string currentLine: {
        if (!dlg.hasActiveProfile)
            return qsTr("Сейчас: профиль STT не выбран")
        if (dlg.activeIsLocal) {
            return dlg.activeModelName.length > 0
                ? qsTr("Сейчас: %1 · %2").arg(dlg.activeProfileName).arg(dlg.activeModelName)
                : qsTr("Сейчас: %1 · модель не выбрана").arg(dlg.activeProfileName)
        }
        return qsTr("Сейчас: %1 (внешний CLI) · модель из приложения %1")
            .arg(dlg.activeProfileName)
    }

    // Пояснение для внешнего движка: его модели в наш каталог не попадают.
    readonly property string currentNote: {
        if (!dlg.hasActiveProfile || dlg.activeIsLocal)
            return ""
        return qsTr("Модели %1 лежат в его кэше и здесь не управляются.")
            .arg(dlg.activeProfileName)
    }

    readonly property string activeModelName: dlg.modelNameForPath(dlg.activeModelPath)

    // Профили перевода для комбо: имя текстового профиля + тип провайдера.
    function buildTextProfiles() {
        const profiles = Config.value("text.profiles", [])
        const providers = Config.value("providers.profiles", [])
        const out = []
        for (let i = 0; i < profiles.length; ++i) {
            const profile = profiles[i]
            let type = ""
            for (let k = 0; k < providers.length; ++k) {
                if (String(providers[k].id) === String(profile.providerId)) {
                    type = String(providers[k].type)
                    break
                }
            }
            out.push({
                id: String(profile.id),
                label: String(profile.name) + (type.length > 0 ? " · " + type : "")
            })
        }
        return out
    }

    function openTranslateDialog() {
        dlg.textProfileModel = dlg.buildTextProfiles()
        dlg.textProfileIndex = 0
        dlg.translateError = ""
        dlg.translateOpen = true
    }

    function startTranslation() {
        if (dlg.textProfileModel.length === 0)
            return
        dlg.translating = true
        dlg.translateDone = 0
        dlg.translateTotal = dlg.untranslated
        dlg.translateError = ""
        SttModels.translateMissing(String(dlg.textProfileModel[dlg.textProfileIndex].id))
    }

    // Тултип скорости: время обработки эталонной 30-секундной диктовки.
    function speedTip(model) {
        const wait = Number(model.waitSeconds)
        if (!(wait > 0))
            return qsTr("Скорость: нет данных")
        const tier = Number(model.speedGpu) > 0 ? qsTr("GPU") : qsTr("CPU")
        return qsTr("30 с аудио ≈ %1 с на %2 (уровень %3 из 5)")
            .arg(SttModels.formatNumber(wait, 1))
            .arg(tier)
            .arg(Number(model.speedLevel))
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
            // Уровень 4–5: 30-секундная диктовка обрабатывается быстрее 3 с.
            return Number(model.speedLevel) >= 4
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
        // Секция «На этом компьютере» видна всегда: ноль установленных — тоже
        // ответ на вопрос «а что у меня стоит?».
        out.push({ kind: "section", title: qsTr("НА ЭТОМ КОМПЬЮТЕРЕ"), count: installed.length })
        if (installed.length > 0) {
            Array.prototype.push.apply(out, installed)
        } else {
            out.push({ kind: "hint", path: String(SttModels.directory) })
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
        dlg.untranslated = SttModels.untranslatedCount()
        dlg.translationLang = SttModels.translationTarget()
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

        function onTranslateProgress(done, total) {
            dlg.translating = true
            dlg.translateDone = done
            dlg.translateTotal = total
        }

        function onTranslateFinished(ok, translated, failed, error) {
            dlg.translating = false
            dlg.translateOpen = false
            dlg.untranslated = SttModels.untranslatedCount()
            dlg.translateError = ok ? "" : String(error)
            dlg.toast = ok
                ? qsTr("Переведено %1, ошибок %2").arg(translated).arg(failed)
                : (String(error) === qsTr("перевод отменён")
                   ? qsTr("Остановлено: переведено %1, ошибок %2").arg(translated).arg(failed)
                   : qsTr("Перевод не выполнен: %1").arg(error))
            toastTimer.restart()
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

                        // Что используется сейчас — видно всегда, до списка.
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                Layout.fillWidth: true
                                text: dlg.currentLine
                                color: dlg.theme.text
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                visible: !dlg.hasActiveProfile
                                Layout.preferredHeight: 22
                                implicitWidth: createProfileLabel.implicitWidth + 18
                                radius: 7
                                color: createProfileHover.hovered ? dlg.theme.accentSoft
                                                                  : dlg.theme.panel2
                                border.color: dlg.theme.line

                                Text {
                                    id: createProfileLabel
                                    anchors.centerIn: parent
                                    text: qsTr("Создать локальный профиль")
                                    color: dlg.theme.text
                                    font.pixelSize: 10
                                    font.bold: true
                                }

                                HoverHandler { id: createProfileHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: dlg.createProfileRequested()
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: dlg.currentNote.length > 0
                            text: dlg.currentNote
                            color: dlg.theme.faint
                            font.pixelSize: 10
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
                                ToolTip.text: qsTr("Оценка точности: A ≤ 5 %, B ≤ 10 %, C ≤ 20 %, D ≤ 30 % ошибок (FLEURS); +/− — шаг ∛2.\nСкорость — время на 30 с диктовки, 5 полосок = быстрее 1,5 с.")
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
                        readonly property bool isHint: modelData.kind === "hint"
                        readonly property bool isDownloading: !isSection && !isLabel && !isHint
                                                             && modelData.downloading === true

                        width: modelList.width
                        height: isSection ? 26
                                : (isLabel ? 22
                                           : (isHint ? 38 : (isDownloading ? 82 : 64)))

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

                        // ---- пусто: моделей нет, показываем, куда они качаются ----
                        RowLayout {
                            visible: rowItem.isHint
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 6
                            spacing: 6

                            Text {
                                Layout.fillWidth: true
                                Layout.leftMargin: 18
                                text: qsTr("Модели не скачаны. Выберите модель ниже и нажмите «Скачать» — файл сохранится в %1")
                                      .arg(String(rowItem.modelData.path))
                                color: dlg.theme.faint
                                font.pixelSize: 12
                                elide: Text.ElideMiddle
                            }

                            ToolTip.visible: hintHover.hovered
                            ToolTip.delay: 400
                            ToolTip.text: String(rowItem.modelData.path)

                            HoverHandler { id: hintHover }
                        }

                        // ---- строка модели ----
                        Rectangle {
                            id: rowBg
                            visible: !rowItem.isSection && !rowItem.isLabel && !rowItem.isHint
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

                                    // описание — одна строка; перевод выбирает SttModels
                                    // (JSON → кэш → оригинал), машину не помечаем
                                    // визуально, только в тултипе.
                                    Text {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: String(rowItem.modelData.displayDescription)
                                        color: dlg.theme.faint
                                        font.pixelSize: 11
                                        elide: Text.ElideRight

                                        HoverHandler { id: descriptionHover }
                                        ToolTip.visible: descriptionHover.hovered
                                                         && rowItem.modelData.descriptionMachine === true
                                        ToolTip.delay: 600
                                        ToolTip.text: qsTr("машинный перевод")
                                    }

                                    // прогресс загрузки
                                    RowLayout {
                                        Layout.fillWidth: true
                                        visible: rowItem.isDownloading
                                        spacing: 8

                                        Rectangle {
                                            // Колонка имени узкая (после под-колонки
                                            // бейджей) — полоса тянется, а не режет текст.
                                            Layout.fillWidth: true
                                            Layout.preferredWidth: 240
                                            Layout.minimumWidth: 40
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
                                            Layout.maximumWidth: 130
                                            text: rowItem.modelData.queued === true
                                                  ? qsTr("в очереди")
                                                  : (SttModels.formatBytes(rowItem.modelData.downloadedBytes)
                                                     + " / " + SttModels.formatBytes(rowItem.modelData.totalBytes)
                                                     + " \u00b7 "
                                                     + Math.round((rowItem.modelData.progress || 0) * 100) + " %")
                                            color: dlg.theme.dim
                                            font.pixelSize: 11
                                            elide: Text.ElideRight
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

                                        // «Активна» — модель именно того профиля, что
                                        // выбран сейчас (радио тоже заполнено).
                                        Rectangle {
                                            visible: rowItem.modelData.active === true
                                            height: 18
                                            implicitWidth: activeBadgeLabel.implicitWidth + 12
                                            radius: 6
                                            color: dlg.theme.accent
                                            border.color: dlg.theme.accent

                                            Text {
                                                id: activeBadgeLabel
                                                anchors.centerIn: parent
                                                text: qsTr("Активна")
                                                color: "#ffffff"
                                                font.pixelSize: 10
                                                font.bold: true
                                            }
                                        }

                                        Rectangle {
                                            visible: rowItem.modelData.active !== true
                                                     && dlg.isRecommended(rowItem.modelData.id)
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
                                                       || String(rowItem.modelData.grades
                                                                 && rowItem.modelData.grades[gradeCell.index])
                                                       === "?"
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

                                // ---- скорость: только полоски, 5 сегментов ----
                                // Буквы у скорости в Handy нет: уровень — сколько
                                // порогов [1,5; 3; 5; 10; 20] с проходит 30-секундная
                                // диктовка (speedLevel из каталога).
                                Item {
                                    Layout.preferredWidth: dlg.speedColumnWidth
                                    Layout.preferredHeight: 20

                                    Row {
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 3

                                        Repeater {
                                            model: 5

                                            delegate: Item {
                                                id: speedBar
                                                required property int index

                                                width: 4
                                                height: 6 + speedBar.index * 2

                                                Rectangle {
                                                    anchors.fill: parent
                                                    radius: 1
                                                    color: dlg.theme.line
                                                }

                                                Rectangle {
                                                    anchors.fill: parent
                                                    radius: 1
                                                    visible: speedBar.index
                                                             < Number(rowItem.modelData.speedLevel)
                                                    color: dlg.theme.text
                                                }
                                            }
                                        }
                                    }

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
                                        visible: rowItem.modelData.corrupted !== true
                                        text: String(rowItem.modelData.license)
                                        color: dlg.theme.faint
                                        font.pixelSize: 9
                                        elide: Text.ElideRight
                                    }

                                    // Файл на месте, но размер не как в каталоге.
                                    Text {
                                        Layout.fillWidth: true
                                        visible: rowItem.modelData.corrupted === true
                                        text: qsTr("повреждена")
                                        color: dlg.theme.warn
                                        font.pixelSize: 9
                                        elide: Text.ElideRight

                                        HoverHandler { id: corruptedHover }
                                        ToolTip.visible: corruptedHover.hovered
                                        ToolTip.delay: 400
                                        ToolTip.text: qsTr("Размер файла не совпадает с каталогом: файл повреждён, скачайте его заново")
                                    }
                                }

                                // ---- действия ----
                                // Установленная модель: «✓ Установлена» отдельной
                                // строкой, под ней «Использовать»/корзина — в одну
                                // колонку 130 px три элемента не влезают.
                                Item {
                                    Layout.preferredWidth: dlg.actionColumnWidth
                                    Layout.preferredHeight: 56
                                    Layout.alignment: Qt.AlignVCenter

                                    ColumnLayout {
                                        visible: rowItem.modelData.installed === true
                                                 && !rowItem.isDownloading
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 2

                                        Rectangle {
                                            Layout.alignment: Qt.AlignRight
                                            Layout.preferredHeight: 22
                                            implicitWidth: installedRow.implicitWidth + 16
                                            radius: 7
                                            color: "transparent"
                                            border.color: dlg.theme.line

                                            RowLayout {
                                                id: installedRow
                                                anchors.centerIn: parent
                                                spacing: 4

                                                Text {
                                                    text: "\u2713"
                                                    color: dlg.theme.dim
                                                    font.pixelSize: 10
                                                    font.bold: true
                                                }

                                                Text {
                                                    text: qsTr("Установлена")
                                                    color: dlg.theme.dim
                                                    font.pixelSize: 10
                                                }
                                            }
                                        }

                                        RowLayout {
                                            Layout.alignment: Qt.AlignRight
                                            spacing: 6

                                            Rectangle {
                                                id: useButton
                                                visible: rowItem.modelData.active !== true
                                                Layout.preferredHeight: 28
                                                implicitWidth: useLabel.implicitWidth + 20
                                                radius: 8
                                                color: useHover.hovered ? dlg.theme.accentSoft
                                                                        : dlg.theme.panel2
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
                                                Layout.preferredWidth: 28
                                                Layout.preferredHeight: 28
                                                radius: 8
                                                color: trashHover.hovered ? dlg.theme.panel2
                                                                          : "transparent"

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
                                        }
                                    }

                                    // Не установлена или идёт загрузка.
                                    RowLayout {
                                        visible: rowItem.modelData.installed !== true
                                                 || rowItem.isDownloading
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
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
                                            id: downloadButton
                                            visible: !rowItem.isDownloading
                                            Layout.preferredHeight: 28
                                            implicitWidth: downloadLabel.implicitWidth + 22
                                            radius: 8
                                            color: downloadHover.hovered ? dlg.theme.accentSoft
                                                                         : dlg.theme.panel2
                                            border.color: dlg.theme.line

                                            Text {
                                                id: downloadLabel
                                                anchors.centerIn: parent
                                                text: rowItem.modelData.corrupted === true
                                                      ? qsTr("Скачать заново")
                                                      : (rowItem.modelData.hasPartial === true
                                                         ? qsTr("Продолжить") : qsTr("Скачать"))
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

                    // Тост о результате прогона.
                    Text {
                        visible: dlg.toast.length > 0
                        text: dlg.toast
                        color: dlg.theme.dim
                        font.pixelSize: 11
                        elide: Text.ElideRight

                        Timer {
                            id: toastTimer
                            interval: 6000
                            onTriggered: dlg.toast = ""
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // «Доперевести»: видна всегда, подпись со счётчиком.
                    Rectangle {
                        id: translateButton
                        readonly property bool canTranslate: dlg.untranslated > 0
                                                           && !dlg.translating
                        implicitWidth: translateLabel.implicitWidth + 24
                        implicitHeight: 28
                        radius: 8
                        color: canTranslate && translateHover.hovered ? dlg.theme.accentSoft
                                                                      : "transparent"
                        border.color: dlg.theme.line
                        opacity: canTranslate ? 1.0 : 0.55

                        Text {
                            id: translateLabel
                            anchors.centerIn: parent
                            text: qsTr("Доперевести") + (dlg.untranslated > 0
                                                         ? " (" + dlg.untranslated + ")" : "")
                            color: translateButton.canTranslate ? dlg.theme.text
                                                                : dlg.theme.faint
                            font.pixelSize: 11
                            font.bold: true
                        }

                        HoverHandler { id: translateHover }

                        MouseArea {
                            anchors.fill: parent
                            enabled: translateButton.canTranslate
                            cursorShape: translateButton.canTranslate
                                         ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: dlg.openTranslateDialog()
                        }

                        ToolTip.visible: translateHover.hovered
                        ToolTip.delay: 500
                        ToolTip.text: dlg.untranslated > 0
                                      ? qsTr("Перевести недостающие описания через выбранный профиль")
                                      : (dlg.translationLang === "en"
                                         ? qsTr("Описания уже на английском")
                                         : qsTr("Все описания переведены"))
                    }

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
            // ---- мини-диалог «Доперевести» ----
            Rectangle {
                anchors.fill: parent
                color: "#00000066"
                visible: dlg.translateOpen
                z: 10

                MouseArea { anchors.fill: parent }

                Rectangle {
                    anchors.centerIn: parent
                    width: Math.min(460, parent.width - 48)
                    height: translateContent.implicitHeight + 32
                    radius: 12
                    color: dlg.theme.panel
                    border.color: dlg.theme.line
                    z: 1

                    ColumnLayout {
                        id: translateContent
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 10

                        Text {
                            Layout.fillWidth: true
                            text: qsTr("Доперевести описания")
                            color: dlg.theme.text
                            font.pixelSize: 14
                            font.bold: true
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: dlg.textProfileModel.length > 0
                            text: dlg.untranslated > 0
                                  ? qsTr("Перевести %1 описаний").arg(dlg.untranslated)
                                  : qsTr("Все описания переведены")
                            color: dlg.theme.dim
                            font.pixelSize: 11
                        }

                        ThemedCombo {
                            id: translateProfileCombo
                            Layout.fillWidth: true
                            visible: dlg.textProfileModel.length > 0 && !dlg.translating
                            theme: dlg.theme
                            model: dlg.textProfileModel.map(function (profile) {
                                return profile.label
                            })
                            labels: model
                            onActivated: (index) => dlg.textProfileIndex = index
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: dlg.textProfileModel.length === 0
                            text: qsTr("Нет профилей перевода. Добавьте в «Тексте» (например, Lingva или LibreTranslate)")
                            color: dlg.theme.dim
                            font.pixelSize: 12
                            wrapMode: Text.WordWrap
                        }

                        // Прогресс: 12 / 73 и полоса.
                        RowLayout {
                            Layout.fillWidth: true
                            visible: dlg.translating
                            spacing: 10

                            Text {
                                text: dlg.translateDone + " / " + dlg.translateTotal
                                color: dlg.theme.text
                                font.pixelSize: 11
                                font.bold: true
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 4
                                radius: 2
                                color: dlg.theme.line

                                Rectangle {
                                    width: parent.width * (dlg.translateTotal > 0
                                                           ? Math.min(1, dlg.translateDone / dlg.translateTotal)
                                                           : 0)
                                    height: parent.height
                                    radius: 2
                                    color: dlg.theme.accent
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: dlg.translateError.length > 0
                            text: dlg.translateError
                            color: dlg.theme.warn
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Item { Layout.fillWidth: true }

                            // Нет профилей — переход в раздел «Текст».
                            Rectangle {
                                visible: dlg.textProfileModel.length === 0
                                implicitWidth: openTextLabel.implicitWidth + 24
                                implicitHeight: 30
                                radius: 8
                                color: openTextHover.hovered ? dlg.theme.accent : dlg.theme.panel2
                                border.color: dlg.theme.line

                                Text {
                                    id: openTextLabel
                                    anchors.centerIn: parent
                                    text: qsTr("Текст")
                                    color: dlg.theme.text
                                    font.pixelSize: 11
                                    font.bold: true
                                }

                                HoverHandler { id: openTextHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        dlg.translateOpen = false
                                        dlg.openTextSettingsRequested()
                                    }
                                }
                            }

                            Rectangle {
                                visible: dlg.textProfileModel.length > 0 && !dlg.translating
                                         && dlg.untranslated > 0
                                implicitWidth: startTranslateLabel.implicitWidth + 24
                                implicitHeight: 30
                                radius: 8
                                color: startTranslateHover.hovered ? Qt.lighter(dlg.theme.accent, 1.1)
                                                                   : dlg.theme.accent

                                Text {
                                    id: startTranslateLabel
                                    anchors.centerIn: parent
                                    text: qsTr("Перевести")
                                    color: "#ffffff"
                                    font.pixelSize: 11
                                    font.bold: true
                                }

                                HoverHandler { id: startTranslateHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: dlg.startTranslation()
                                }
                            }

                            Rectangle {
                                visible: dlg.translating
                                implicitWidth: cancelTranslateLabel.implicitWidth + 24
                                implicitHeight: 30
                                radius: 8
                                color: cancelTranslateHover.hovered ? dlg.theme.panel2 : "transparent"
                                border.color: dlg.theme.line

                                Text {
                                    id: cancelTranslateLabel
                                    anchors.centerIn: parent
                                    text: qsTr("Отменить")
                                    color: dlg.theme.dim
                                    font.pixelSize: 11
                                    font.bold: true
                                }

                                HoverHandler { id: cancelTranslateHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: SttModels.cancelTranslation()
                                }
                            }

                            Rectangle {
                                implicitWidth: closeTranslateLabel.implicitWidth + 24
                                implicitHeight: 30
                                radius: 8
                                color: closeTranslateHover.hovered ? dlg.theme.panel2 : "transparent"
                                border.color: dlg.theme.line

                                Text {
                                    id: closeTranslateLabel
                                    anchors.centerIn: parent
                                    text: qsTr("Закрыть")
                                    color: dlg.theme.dim
                                    font.pixelSize: 11
                                }

                                HoverHandler { id: closeTranslateHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (dlg.translating)
                                            SttModels.cancelTranslation()
                                        dlg.translateOpen = false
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
