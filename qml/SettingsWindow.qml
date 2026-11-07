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

    // ---------- профили провайдеров ----------
    // Config.value() не реактивен (обычный вызов из QML-объекта), поэтому список
    // читается функцией, а перечитывание привязывается к providerRevision:
    // её увеличивает обработчик Config.changed для ключей providers.*.
    property int providerRevision: 0
    // профиль, выбранный в баре (id); это только выбор для редактирования,
    // а не «провайдер для работы» — тот будет в задачных вкладках
    property string providerSelectedId: ""
    // профиль, чьи данные сейчас в полях формы (чтобы не затирать несохранённый ввод)
    property string formProfileId: ""
    // открытый мини-диалог: "" | "add" | "delete" | "add-text" | "delete-text"
    property string modalMode: ""

    // ---------- профили текста ----------
    // Config.value() не реактивен — перечитывание привязано к textRevision
    // (её увеличивает обработчик Config.changed для ключей text.*).
    property int textRevision: 0
    // профиль, выбранный в баре «Текст» (только для редактирования формы)
    property string textSelectedId: ""
    // профиль, чьи данные сейчас в полях формы текста
    property string textFormProfileId: ""
    // true на время программного заполнения формы (чтобы textChanged не считал
    // это правкой пользователя)
    property bool textFormSyncing: false

    // Статусы проверки — только в QML (в конфиг не пишутся):
    // id → { state: "idle"|"checking"|"online"|"offline", items: [], error: "" }
    property var providerStatus: ({})
    // Счётчик правок providerStatus: цвет точки в чипе и списки моделей
    // берутся через функции, поэтому привязкам нужен явный повод пересчитаться.
    property int providerStatusRevision: 0

    // Статус работы с ключом (KWallet) для выбранного профиля:
    // id — к какому профилю относится текст, ok — цвет (успех/ошибка).
    property string keyStatusId: ""
    property string keyStatusText: ""
    property bool keyStatusOk: true

    // Сироты в KWallet: id, для которых ключ когда-то сохраняли, но профиля
    // больше нет. Число пересчитывается по providerRevision (правки providers.*)
    // и orphanRevision (асинхронные удаления/записи в Secrets).
    property int orphanRevision: 0
    property bool orphanStatusOk: true
    property string orphanStatusText: ""
    // id, для которых удаление секрета уже запрошено: пока job в полёте,
    // профиль уже удалён, а запись в keyring ещё числится — не показываем
    // это как «сироту» (иначе строка мигает при обычном удалении профиля).
    property var secretRemovalPending: ({})

    readonly property int orphanSecretCount: {
        sw.providerRevision
        sw.orphanRevision
        let count = Secrets.orphanCount()
        if (count === 0)
            return 0
        const ids = Config.value("providers.secretIds", [])
        for (const key in sw.secretRemovalPending) {
            if (ids.indexOf(key) >= 0)
                count--
        }
        return Math.max(0, count)
    }

    // keyringAvailable() — императивный вызов: привязка должна зависеть от
    // providerRevision, иначе не пересчитается после сигналов Secrets.
    readonly property bool keyringReady: {
        sw.providerRevision
        return Secrets.keyringAvailable()
    }

    // Типы по категориям: от категории зависит набор полей формы.
    readonly property var providerTypeKeys: ["ollama", "fastflowlm", "lmstudio", "openai",
                                             "piper", "edge-tts", "whispercpp",
                                             "libretranslate", "lingva", "custom"]
    readonly property var providerTypeLabels: [qsTr("ИИ · Ollama"), qsTr("ИИ · FastFlowLM"),
                                               qsTr("ИИ · LM Studio"), qsTr("ИИ · OpenAI-совместимый"),
                                               qsTr("TTS · Piper"), qsTr("TTS · edge-tts"),
                                               qsTr("STT · whisper.cpp"),
                                               qsTr("Перевод · LibreTranslate"), qsTr("Перевод · Lingva"),
                                               qsTr("Другое · свой URL")]

    readonly property var providerProfiles: {
        sw.providerRevision
        return sw.readProviderProfiles()
    }

    readonly property string providerCurrentId: {
        const list = sw.providerProfiles
        const wanted = sw.providerSelectedId
        if (wanted.length > 0 && sw.profileIndexById(wanted) >= 0)
            return wanted
        return list.length > 0 ? String(list[0].id) : ""
    }

    readonly property var providerCurrent: sw.profileById(sw.providerCurrentId)

    readonly property string providerCurrentType: sw.providerCurrent !== null
                                                 ? String(sw.providerCurrent.type) : ""
    readonly property string providerCategory: sw.categoryOfType(sw.providerCurrentType)

    function textOf(value, fallback) {
        return (value === undefined || value === null) ? fallback : String(value)
    }

    function categoryOfType(type) {
        switch (type) {
        case "ollama":
        case "fastflowlm":
        case "lmstudio":
        case "openai":
            return "ai"
        case "piper":
        case "edge-tts":
            return "tts"
        case "whispercpp":
            return "stt"
        case "libretranslate":
        case "lingva":
            return "translation"
        default:
            return "other"
        }
    }

    // Читает providers.profiles и приводит записи к полному набору полей:
    // в старых базах ключа нет, а поля могли появиться позже.
    function readProviderProfiles() {
        const raw = Config.value("providers.profiles", [])
        const out = []
        if (!raw || raw.length === undefined)
            return out
        for (let i = 0; i < raw.length; ++i) {
            const p = raw[i]
            if (!p)
                continue
            // Ключ хранится в keyring (KWallet), в БД — только флаг hasApiKey.
            // Непустой apiKey остаётся в объекте лишь как аварийный запас, пока
            // миграция не удалась: иначе правка любого поля профиля потеряла бы
            // ключ. В интерфейсе это значение не показывается и не читается.
            const plaintextKey = sw.textOf(p.apiKey, "")
            out.push({
                id: sw.textOf(p.id, "p" + i),
                name: sw.textOf(p.name, qsTr("Провайдер %1").arg(i + 1)),
                type: sw.textOf(p.type, "custom"),
                url: sw.textOf(p.url, ""),
                timeout: parseInt(p.timeout) || 60,
                apiKey: plaintextKey,
                hasApiKey: p.hasApiKey === true || plaintextKey.length > 0,
                model: sw.textOf(p.model, ""),
                path: sw.textOf(p.path, ""),
                voice: sw.textOf(p.voice, ""),
                lang: sw.textOf(p.lang, "")
            })
        }
        return out
    }

    function profileIndexById(id) {
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === id)
                return i
        }
        return -1
    }

    function profileById(id) {
        const i = sw.profileIndexById(id)
        return i >= 0 ? sw.providerProfiles[i] : null
    }

    function saveProviderProfiles(list) {
        Config.setValue("providers.profiles", list)
    }

    // Копия массива → правка одного поля → запись целиком (структура данных простая).
    function updateProviderField(id, field, value) {
        const list = sw.readProviderProfiles()
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== id)
                continue
            if (list[i][field] === value)
                return
            list[i][field] = value
            sw.saveProviderProfiles(list)
            return
        }
    }

    // ---------- профили текста ----------
    // Хранение: text.profiles (массив
    // {id,name,providerId,model,to,prompt,timeout,disableReasoning,chunkChars}),
    // text.activeId — профиль для главного окна, text.defaultPrompt — шаблон
    // промпта по умолчанию, text.migrated — миграция из translate.* уже
    // выполнена (в C++ при старте). Исходного языка в профиле нет: его
    // определяет модель, а to задаётся в главном окне (LangSelector).
    function textIntOf(value, fallback, bottom, top) {
        const n = parseInt(value)
        if (isNaN(n))
            return fallback
        return Math.min(top, Math.max(bottom, n))
    }

    // Пустая строка = отсутствующее значение (textOf возвращает строку как есть).
    function textOr(value, fallback) {
        const text = value === undefined || value === null ? "" : String(value)
        return text.length > 0 ? text : fallback
    }

    function readTextProfiles() {
        const raw = Config.value("text.profiles", [])
        const out = []
        if (!raw || raw.length === undefined)
            return out
        for (let i = 0; i < raw.length; ++i) {
            const p = raw[i]
            if (!p)
                continue
            out.push({
                id: sw.textOr(p.id, "t" + i),
                name: sw.textOr(p.name, qsTr("Профиль %1").arg(i + 1)),
                providerId: sw.textOr(p.providerId, ""),
                model: sw.textOr(p.model, ""),
                to: sw.textOr(p.to, "ru").toLowerCase(),
                // пустой prompt не затираем: показываем дефолт при отображении
                prompt: sw.textOr(p.prompt, ""),
                timeout: sw.textIntOf(p.timeout, 120, 1, 3600),
                disableReasoning: p.disableReasoning === undefined
                                  || p.disableReasoning === null
                                  ? true : !!p.disableReasoning,
                chunkChars: sw.textIntOf(p.chunkChars, 6000, 0, 1000000)
            })
        }
        return out
    }

    readonly property var textProfiles: {
        sw.textRevision
        return sw.readTextProfiles()
    }

    function textProfileIndexById(id) {
        const list = sw.textProfiles
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) === id)
                return i
        }
        return -1
    }

    function textProfileById(id) {
        const i = sw.textProfileIndexById(id)
        return i >= 0 ? sw.textProfiles[i] : null
    }

    function saveTextProfiles(list) {
        Config.setValue("text.profiles", list)
    }

    function updateTextField(id, field, value) {
        const list = sw.readTextProfiles()
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== id)
                continue
            if (list[i][field] === value)
                return
            list[i][field] = value
            sw.saveTextProfiles(list)
            return
        }
    }

    // Профиль, который главное окно будет использовать для текста.
    readonly property string textActiveId: {
        sw.textRevision
        return sw.textOf(Config.value("text.activeId", ""), "")
    }

    readonly property string textCurrentId: {
        const list = sw.textProfiles
        if (sw.textSelectedId.length > 0 && sw.textProfileIndexById(sw.textSelectedId) >= 0)
            return sw.textSelectedId
        return list.length > 0 ? String(list[0].id) : ""
    }

    readonly property var textCurrent: sw.textProfileById(sw.textCurrentId)

    // Дефолтный промпт — ключ text.defaultPrompt (дефолт задан в C++).
    // Запасная строка совпадает с C++ на случай пустой/битой базы.
    readonly property string textPromptFallback: "You are a professional translator into {target_lang} ({target_code}). Accurately convey the meaning and nuances of the original text while following {target_lang} grammar, vocabulary, and cultural conventions.\nProduce only the {target_lang} translation, without any explanations or commentary.\n\n{text}"

    function textDefaultPrompt() {
        return sw.textOr(Config.value("text.defaultPrompt", ""), sw.textPromptFallback)
    }

    // Промпт для отображения: пустой в профиле — показываем дефолтный шаблон,
    // но в БД его не пишем (только по действию пользователя: правка/сброс).
    function textPromptOf(profile) {
        return profile !== null ? sw.textOr(profile.prompt, sw.textDefaultPrompt()) : ""
    }

    // У TextArea нет editingFinished; сохраняем по паузе ввода и перед сменой
    // профиля/раздела/закрытием окна, иначе правка терялась при клике по чипу.
    function flushTextPrompt() {
        sw.flushTextForm()
    }

    // Сохраняет все поля формы перед сменой профиля/раздела/закрытием: клик по
    // чипу не снимает фокус с TextField, поэтому onEditingFinished не срабатывает.
    function flushTextForm() {
        promptSaveTimer.stop()
        const p = sw.textCurrent
        if (p === null || sw.textFormSyncing)
            return
        if (String(p.id) !== String(sw.textFormProfileId))
            return

        const name = textFormName.text.trim()
        if (name.length > 0 && name !== String(p.name))
            sw.updateTextField(p.id, "name", name)

        const timeout = sw.textIntOf(textFormTimeout.text, 120, 1, 3600)
        if (timeout !== p.timeout)
            sw.updateTextField(p.id, "timeout", timeout)

        const chunk = sw.textIntOf(textFormChunk.text, 6000, 0, 1000000)
        if (chunk !== p.chunkChars)
            sw.updateTextField(p.id, "chunkChars", chunk)

        const prompt = textFormPrompt.text
        if (prompt !== sw.textPromptOf(p))
            sw.updateTextField(p.id, "prompt", prompt)
    }

    // «Сбросить промпт»: записывает дефолтный шаблон в профиль.
    function resetTextPrompt() {
        const p = sw.textCurrent
        if (p === null)
            return
        const prompt = sw.textDefaultPrompt()
        sw.updateTextField(p.id, "prompt", prompt)
        textFormPrompt.text = prompt
    }

    // slug из имени для id профиля текста: уникален среди text.profiles
    function textSlug(name) {
        let slug = String(name).toLowerCase()
        slug = slug.replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 32)
        // как и у провайдеров: кириллица/только цифры → понятный запасной id
        if (slug.length === 0 || /^[0-9]+$/.test(slug))
            slug = "profile"
        let id = slug
        let n = 2
        while (sw.textProfileIndexById(id) >= 0) {
            id = slug + "-" + n
            ++n
        }
        return id
    }

    function addTextProfile(name) {
        sw.flushTextPrompt()
        const list = sw.readTextProfiles()
        const id = sw.textSlug(name)
        list.push({
            id: id,
            name: name,
            // по умолчанию — первый провайдер, умеющий переводить
            providerId: sw.firstTextProviderId(),
            model: "",
            to: "ru",
            prompt: sw.textDefaultPrompt(),
            timeout: 120,
            disableReasoning: true,
            chunkChars: 6000
        })
        sw.textSelectedId = id
        sw.saveTextProfiles(list)
        sw.syncTextForm()
        textBar.reveal(id)
    }

    function removeTextProfile(id) {
        const list = sw.readTextProfiles()
        const rest = []
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== id)
                rest.push(list[i])
        }
        if (sw.textSelectedId === id)
            sw.textSelectedId = rest.length > 0 ? String(rest[0].id) : ""
        if (sw.textActiveId === id) {
            // активный удалён — активным становится первый оставшийся или пусто
            Config.setValue("text.activeId", rest.length > 0 ? String(rest[0].id) : "")
        }
        sw.saveTextProfiles(rest)
        sw.syncTextForm()
        textBar.reveal(sw.textCurrentId)
    }

    function setTextActive(id) {
        if (id.length > 0 && sw.textActiveId !== id)
            Config.setValue("text.activeId", id)
    }

    // Провайдеры, подходящие для текста: категории ИИ и перевод.
    function textProviderOptions() {
        const p = sw.textCurrent
        const savedId = p !== null ? String(p.providerId) : ""
        const out = []
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i) {
            const category = sw.categoryOfType(String(list[i].type))
            if (category !== "ai" && category !== "translation")
                continue
            out.push({ id: String(list[i].id), name: String(list[i].name),
                       type: String(list[i].type), missing: false })
        }
        // Провайдер удалён, а профиль на него ещё ссылается — не падаем:
        // показываем отдельным элементом, чтобы id не потерялся при правке.
        if (savedId.length > 0) {
            let found = false
            for (let i = 0; i < out.length; ++i) {
                if (out[i].id === savedId) {
                    found = true
                    break
                }
            }
            if (!found)
                out.unshift({ id: savedId, name: qsTr("Не найден: %1").arg(savedId),
                              type: "", missing: true })
        }
        return out
    }

    function textProviderLabels() {
        const opts = sw.textProviderOptions()
        const out = []
        for (let i = 0; i < opts.length; ++i)
            out.push(opts[i].name)
        return out
    }

    function textProviderOptionIdAt(index) {
        const opts = sw.textProviderOptions()
        if (index < 0 || index >= opts.length)
            return ""
        return opts[index].id
    }

    function textProviderIndex() {
        const p = sw.textCurrent
        const savedId = p !== null ? String(p.providerId) : ""
        const opts = sw.textProviderOptions()
        for (let i = 0; i < opts.length; ++i) {
            if (opts[i].id === savedId)
                return i
        }
        return -1
    }

    function firstTextProviderId() {
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i) {
            const category = sw.categoryOfType(String(list[i].type))
            if (category === "ai" || category === "translation")
                return String(list[i].id)
        }
        return ""
    }

    function textProviderType() {
        const p = sw.textCurrent
        if (p === null || String(p.providerId).length === 0)
            return ""
        const provider = sw.profileById(String(p.providerId))
        return provider !== null ? String(provider.type) : ""
    }

    // У переводчиков (LibreTranslate/Lingva) моделей нет — поле скрыто.
    function textIsTranslator() {
        const type = sw.textProviderType()
        return type === "libretranslate" || type === "lingva"
    }

    function textProviderStatusText() {
        sw.providerStatusRevision
        const p = sw.textCurrent
        if (p === null)
            return ""
        const id = String(p.providerId)
        if (id.length === 0) {
            return sw.textProviderOptions().length === 0
                    ? qsTr("Подключить провайдера — во вкладке «Провайдеры»")
                    : qsTr("Провайдер не выбран")
        }
        if (sw.profileIndexById(id) < 0)
            return qsTr("Провайдер не найден: %1").arg(id)
        return sw.providerStatusText(id)
    }

    function textProviderStatusColor() {
        sw.providerStatusRevision
        const p = sw.textCurrent
        if (p === null)
            return th.faint
        const id = String(p.providerId)
        if (id.length === 0)
            return th.faint
        if (sw.profileIndexById(id) < 0)
            return th.danger
        return sw.statusColor(sw.statusEntry(id).state)
    }

    // Точка в чипе профиля текста: цвет статуса его провайдера; пустая
    // строка — точка скрыта (провайдер не выбран). Аргумент — id профиля.
    function textChipDotColor(profileId) {
        const p = sw.textProfileById(profileId)
        if (p === null)
            return ""
        sw.providerStatusRevision
        const providerId = String(p.providerId)
        if (providerId.length === 0)
            return ""
        if (sw.profileIndexById(providerId) < 0)
            return th.danger
        return sw.statusColor(sw.statusEntry(providerId).state)
    }

    function textChipTooltip(id) {
        const p = sw.textProfileById(id)
        if (p === null)
            return ""
        let tip = String(p.name)
        if (String(p.providerId).length > 0)
            tip += "\n" + sw.providerStatusText(String(p.providerId))
        if (sw.textActiveId === id)
            tip += "\n" + qsTr("Активный для текста")
        return tip
    }

    // Модели: найденные проверкой + сохранённая (если список её не содержит).
    function textModelOptions() {
        sw.providerStatusRevision
        const p = sw.textCurrent
        const out = []
        if (p === null)
            return out
        const entry = sw.statusEntry(String(p.providerId))
        for (let i = 0; i < entry.items.length; ++i) {
            const value = String(entry.items[i])
            if (out.indexOf(value) < 0)
                out.push(value)
        }
        const saved = String(p.model)
        if (saved.length > 0 && out.indexOf(saved) < 0)
            out.unshift(saved)
        return out
    }

    function textModelIndex() {
        const p = sw.textCurrent
        if (p === null)
            return -1
        const opts = sw.textModelOptions()
        const i = opts.indexOf(String(p.model))
        if (i >= 0)
            return i
        // сохранённой модели нет в списке — первая модель; списка нет —
        // комбо показывает «— нет данных —» (единственный элемент)
        return 0
    }

    function syncTextForm() {
        const p = sw.textCurrent
        sw.textFormSyncing = true
        sw.textFormProfileId = p !== null ? String(p.id) : ""
        textFormName.text = p !== null ? String(p.name) : ""
        textFormTimeout.text = p !== null ? String(p.timeout) : "120"
        textFormChunk.text = p !== null ? String(p.chunkChars) : "6000"
        textFormReasoning.checked = p !== null ? !!p.disableReasoning : true
        textFormPrompt.text = sw.textPromptOf(p)
        sw.textFormSyncing = false
    }

    function openAddTextDialog() {
        const fallback = qsTr("Перевод %1").arg(sw.textProfiles.length + 1)
        addTextName.text = fallback
        sw.modalMode = "add-text"
        addTextName.forceActiveFocus()
    }

    function confirmAddTextProfile() {
        const fallback = qsTr("Перевод %1").arg(sw.textProfiles.length + 1)
        const name = addTextName.text.trim().length > 0 ? addTextName.text.trim() : fallback
        sw.modalMode = ""
        sw.addTextProfile(name)
    }

    function openDeleteTextDialog() {
        if (sw.textCurrent !== null)
            sw.modalMode = "delete-text"
    }

    function confirmDeleteTextProfile() {
        const id = sw.textCurrentId
        sw.modalMode = ""
        if (id.length > 0)
            sw.removeTextProfile(id)
    }

    // ---------- статус проверки ----------
    function statusEntry(id) {
        const entry = sw.providerStatus[id]
        return entry === undefined ? { state: "idle", items: [], error: "" } : entry
    }

    // ---------- ключи в keyring ----------
    function setKeyStatus(id, ok, text) {
        sw.keyStatusId = id
        sw.keyStatusOk = ok
        sw.keyStatusText = text
    }

    // Ручная очистка сирот в KWallet: результат — сигналы removed/orphansChanged.
    function pruneOrphanSecrets() {
        sw.orphanStatusOk = true
        sw.orphanStatusText = qsTr("Удаление из KWallet…")
        Secrets.pruneOrphans()
    }

    // Флаг в БД после успешной операции с keyring; открытый ключ (если остался
    // от неудачной миграции) из профиля убираем.
    function setProviderKeyState(id, hasKey) {
        const list = sw.readProviderProfiles()
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== id)
                continue
            let changed = false
            if (list[i].hasApiKey !== hasKey) {
                list[i].hasApiKey = hasKey
                changed = true
            }
            if (list[i].apiKey.length > 0) {
                list[i].apiKey = ""
                changed = true
            }
            if (changed)
                sw.saveProviderProfiles(list)
            return
        }
    }

    // Мапу заменяем целиком: привязки к providerStatus перерисуются.
    function setProviderStatus(id, state, items, error) {
        const next = {}
        for (const key in sw.providerStatus)
            next[key] = sw.providerStatus[key]
        next[id] = { state: state,
                     items: items === undefined ? [] : items,
                     error: error === undefined ? "" : error }
        sw.providerStatus = next
        sw.providerStatusRevision++
    }

    function providerStatusText(id) {
        const entry = sw.statusEntry(id)
        if (entry.state === "online")
            return qsTr("Онлайн")
        if (entry.state === "offline")
            return entry.error.length > 0 ? qsTr("Недоступен: %1").arg(entry.error)
                                          : qsTr("Недоступен")
        if (entry.state === "checking")
            return qsTr("Проверка…")
        return qsTr("Не проверялся")
    }

    function statusColor(state) {
        if (state === "online")
            return th.ok
        if (state === "offline")
            return th.danger
        if (state === "checking")
            return th.warn
        return th.faint
    }

    function probeProvider(id) {
        const p = sw.profileById(id)
        if (p === null)
            return
        sw.setProviderStatus(id, "checking", [], "")
        // C++ зажимает таймаут проверки в 2..10 с; API-ключ проверка берёт из keyring
        Providers.probe(String(p.id), p.type, p.url, p.path, p.timeout)
    }

    function probeAllProviders() {
        const list = sw.providerProfiles
        for (let i = 0; i < list.length; ++i)
            sw.probeProvider(String(list[i].id))
    }

    // Автопроверка: только когда окно видимо и не чаще раза в 400 мс.
    function scheduleProbeAll() {
        if (!sw.visible)
            return
        probeDebounce.restart()
    }

    // ---------- типы и имена по умолчанию ----------
    function providerTypeIndex(type) {
        const i = sw.providerTypeKeys.indexOf(type)
        return i >= 0 ? i : sw.providerTypeKeys.length - 1
    }

    function providerDefaultName(type, number) {
        switch (type) {
        case "ollama": return "Ollama"
        case "fastflowlm": return "FastFlowLM"
        case "lmstudio": return "LM Studio"
        case "openai": return qsTr("OpenAI-совместимый")
        case "piper": return "Piper"
        case "edge-tts": return "edge-tts"
        case "whispercpp": return "whisper.cpp"
        case "libretranslate": return "LibreTranslate"
        case "lingva": return "Lingva"
        default: return qsTr("Провайдер %1").arg(number)
        }
    }

    function providerDefaultUrl(type) {
        switch (type) {
        case "ollama": return "http://127.0.0.1:11434"
        case "fastflowlm": return "http://127.0.0.1:8082"
        case "lmstudio": return "http://127.0.0.1:1234"
        case "libretranslate": return "http://127.0.0.1:5000"
        case "lingva": return "http://127.0.0.1:3000"
        default: return ""
        }
    }

    // TTS/STT: пусто в поле — C++ ищет piper / edge-tts / whisper-cli в PATH,
    // но при добавлении подставляем имя явно, чтобы его было видно в форме.
    function providerDefaultPath(type) {
        switch (type) {
        case "piper": return "piper"
        case "edge-tts": return "edge-tts"
        case "whispercpp": return "whisper-cli"
        default: return ""
        }
    }

    function addProviderProfile(name, type) {
        const list = sw.readProviderProfiles()
        // id — читаемый слаг из имени (нижний регистр, дефисы), занятость
        // профилями и записями providers.secretIds учитывает C++.
        const id = Secrets.makeId(name, type)
        list.push({
            id: id,
            name: name,
            type: type,
            url: sw.providerDefaultUrl(type),
            timeout: 60,
            apiKey: "",
            hasApiKey: false,
            model: "",
            path: sw.providerDefaultPath(type),
            voice: "",
            lang: ""
        })
        sw.providerSelectedId = id
        sw.saveProviderProfiles(list)
        sw.syncProviderForm()
        sw.revealProviderChip(id)
    }

    function removeProviderProfile(id) {
        const list = sw.readProviderProfiles()
        const rest = []
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i].id) !== id)
                rest.push(list[i])
        }
        Providers.abort(id)
        // ключ профиля в keyring больше не нужен; ошибка удаления оставит
        // запись «сиротой» — её покажет строка над формой
        const pending = {}
        for (const key in sw.secretRemovalPending)
            pending[key] = sw.secretRemovalPending[key]
        pending[id] = true
        sw.secretRemovalPending = pending
        Secrets.remove(id)
        if (sw.keyStatusId === id) {
            sw.keyStatusId = ""
            sw.keyStatusText = ""
        }
        const nextStatus = {}
        for (const key in sw.providerStatus) {
            if (key !== id)
                nextStatus[key] = sw.providerStatus[key]
        }
        sw.providerStatus = nextStatus
        if (sw.providerSelectedId === id)
            sw.providerSelectedId = rest.length > 0 ? String(rest[0].id) : ""
        sw.saveProviderProfiles(rest)
        sw.syncProviderForm()
        sw.revealProviderChip(sw.providerCurrentId)
    }

    // Прокручивает бар так, чтобы чип был виден целиком (после «Добавить…»
    // профиль появляется за правым краем). Геометрия готова после раскладки,
    // поэтому запрос повторяется таймером внутри ProfileBar.
    function revealProviderChip(id) {
        if (id !== undefined && id !== null && String(id).length > 0)
            providerBar.reveal(String(id))
    }

    // Переносит данные выбранного профиля в поля формы (привязки нельзя:
    // ввод в TextField разрывает binding).
    function syncProviderForm() {
        const p = sw.providerCurrent
        const has = p !== null
        sw.formProfileId = has ? String(p.id) : ""
        formName.text = has ? p.name : ""
        formType.currentIndex = has ? sw.providerTypeIndex(p.type) : 0
        formUrl.text = has ? p.url : ""
        formPath.text = has ? p.path : ""
        formVoice.text = has ? p.voice : ""
        formLang.text = has ? p.lang : ""
        formModel.text = has ? p.model : ""
        formTimeout.text = has ? String(p.timeout) : "60"
        // сам ключ в форму не попадает: поле всегда пустое, состояние — по hasApiKey
        formApiKey.text = ""
        if (has && sw.keyStatusId !== String(p.id)) {
            sw.keyStatusId = ""
            sw.keyStatusText = ""
        }
    }

    function openAddDialog() {
        addType.currentIndex = 0
        addName.text = sw.providerDefaultName("ollama", sw.providerProfiles.length + 1)
        addName.lastDefault = addName.text
        sw.modalMode = "add"
        addName.forceActiveFocus()
    }

    // Имя подставляется по типу, пока пользователь не изменил его вручную.
    function syncAddNameDefault() {
        const type = sw.providerTypeKeys[addType.currentIndex]
        const fallback = sw.providerDefaultName(type, sw.providerProfiles.length + 1)
        const current = addName.text.trim()
        if (current.length === 0 || current === addName.lastDefault)
            addName.text = fallback
        addName.lastDefault = fallback
    }

    function confirmAddProfile() {
        const type = sw.providerTypeKeys[addType.currentIndex]
        const fallback = sw.providerDefaultName(type, sw.providerProfiles.length + 1)
        const name = addName.text.trim().length > 0 ? addName.text.trim() : fallback
        sw.modalMode = ""
        sw.addProviderProfile(name, type)
    }

    function openDeleteDialog() {
        if (sw.providerCurrent !== null)
            sw.modalMode = "delete"
    }

    function confirmDeleteProfile() {
        const id = sw.providerCurrentId
        sw.modalMode = ""
        if (id.length > 0)
            sw.removeProviderProfile(id)
    }

    // Одно действие подтверждения для всех мини-диалогов окна.
    function acceptModal() {
        if (sw.modalMode === "delete")
            sw.confirmDeleteProfile()
        else if (sw.modalMode === "delete-text")
            sw.confirmDeleteTextProfile()
        else if (sw.modalMode === "add-text")
            sw.confirmAddTextProfile()
        else
            sw.confirmAddProfile()
    }

    // Выбор раздела/показ окна — повод перепроверить всех. Разделу «Текст»
    // статусы провайдеров нужны для точек в чипах и списка моделей.
    onSectionChanged: {
        if (sw.section === 1 || sw.section === 2)
            sw.scheduleProbeAll()
        if (sw.section !== 2)
            sw.flushTextPrompt()
    }
    onVisibleChanged: {
        if (sw.visible)
            sw.scheduleProbeAll()
        else
            sw.flushTextPrompt()
    }

    Timer {
        id: promptSaveTimer
        interval: 500
        repeat: false
        running: false
        onTriggered: sw.flushTextPrompt()
    }

    Timer {
        id: probeDebounce
        interval: 400
        repeat: false
        running: false
        onTriggered: sw.probeAllProviders()
    }

    function themeMode() { return Config.value("ui.theme", "system") }
    function modeIndex(mode) { return mode === "system" ? 0 : (mode === "dark" ? 1 : 2) }
    function refreshTheme() {
        const mode = sw.themeMode()
        sw.light = mode === "light" ? true : (mode === "dark" ? false : !Config.systemDark)
    }

    Component.onCompleted: {
        sw.refreshTheme()
        sw.syncProviderForm()
        sw.revealProviderChip(sw.providerCurrentId)
        sw.syncTextForm()
        // окно настроек обычно открывается видимым — тогда проверка стартует сразу
        sw.scheduleProbeAll()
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
        readonly property color danger: sw.light ? "#c0392b" : "#ff6b6b"
        // статусы проверки: онлайн / проверка / недоступен / не проверялся (faint)
        readonly property color ok: sw.light ? "#1f9d63" : "#3ddc97"
        readonly property color warn: sw.light ? "#b7791f" : "#ffb454"
    }

    Shortcut { sequences: ["Ctrl+,"]; onActivated: sw.show() }
    Shortcut {
        sequences: ["Esc"]
        onActivated: {
            if (sw.modalMode !== "")
                sw.modalMode = ""
            else
                sw.visible = false
        }
    }

    Connections {
        target: Config
        function onChanged(key) {
            if (key === "ui.theme") {
                sw.refreshTheme()
            } else if (key.indexOf("providers.") === 0) {
                sw.providerRevision++
                // перечитываем форму только при смене профиля: иначе запись одного
                // поля затирала бы несохранённый ввод в соседних
                if (sw.providerCurrentId !== sw.formProfileId)
                    sw.syncProviderForm()
                // правка профиля — повод перепроверить (с дебаунсом, только видимое окно)
                sw.scheduleProbeAll()
            } else if (key.indexOf("text.") === 0) {
                sw.textRevision++
                // поля формы обновляем только при смене профиля (как у провайдеров)
                if (sw.textCurrentId !== sw.textFormProfileId)
                    sw.syncTextForm()
            }
        }
    }

    // Результаты проверки: статус живёт в QML-мапе, в конфиг не пишется.
    Connections {
        target: Providers
        function onStarted(id) {
            sw.setProviderStatus(id, "checking", [], "")
        }
        function onFinished(id, online, items, error) {
            sw.setProviderStatus(id, online ? "online" : "offline", items, error)
        }
    }

    // Keyring (KWallet): состояние ключа в БД — только флаг hasApiKey.
    Connections {
        target: Secrets
        function onStored(id, ok, error) {
            if (ok) {
                sw.setProviderKeyState(id, true)
                sw.setKeyStatus(id, true, qsTr("Ключ сохранён в KWallet"))
            } else {
                sw.setKeyStatus(id, false, qsTr("Не удалось сохранить: %1").arg(error))
            }
            sw.providerRevision++
        }
        function onRemoved(id, ok, error) {
            // Снимаем пометку «удаление в полёте» (обычное удаление профиля).
            if (sw.secretRemovalPending[id]) {
                const next = {}
                for (const key in sw.secretRemovalPending) {
                    if (key !== id)
                        next[key] = sw.secretRemovalPending[key]
                }
                sw.secretRemovalPending = next
            }
            // Удаление «сироты» (pruneOrphans): профиля уже нет, поэтому не
            // трогаем статус ключа выбранного профиля — только строку сирот.
            if (sw.profileIndexById(id) < 0) {
                if (!ok) {
                    sw.orphanStatusOk = false
                    sw.orphanStatusText = qsTr("Не удалось удалить ключ из KWallet: %1").arg(error)
                }
                sw.providerRevision++
                return
            }
            if (ok) {
                sw.setProviderKeyState(id, false)
                sw.setKeyStatus(id, true, qsTr("Ключ удалён из KWallet"))
            } else {
                sw.setKeyStatus(id, false, qsTr("Не удалось удалить: %1").arg(error))
            }
            sw.providerRevision++
        }
        function onOrphansChanged(count) {
            sw.orphanRevision++
            // Все сироты убраны — строка исчезнет вместе со статусом.
            if (count === 0)
                sw.orphanStatusText = ""
        }
        // доступность keyring выясняется первым же job'ом (чтение при проверке)
        function onLoaded(id, ok, error) {
            sw.providerRevision++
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
                    model: [qsTr("Общие"), qsTr("Провайдеры"), qsTr("Текст"), qsTr("Распознавание"), qsTr("Диктовка"), qsTr("Горячие клавиши")]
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
                    text: [qsTr("Общие"), qsTr("Провайдеры"), qsTr("Текст"), qsTr("Распознавание"), qsTr("Диктовка"), qsTr("Горячие клавиши")][sw.section]
                    color: th.text
                    font.pixelSize: 15
                    font.bold: true
                }
            }

            ScrollView {
                id: settingsScroll
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                // Горизонтальной прокрутки в настройках нет. Без явного contentWidth
                // ScrollView берёт implicitWidth содержимого: если он меньше окна,
                // колонка с anchors.horizontalCenter уезжает влево.
                contentWidth: settingsScroll.width

                ColumnLayout {
                    id: contentColumn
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

                    // ---- ПРОВАЙДЕРЫ ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        visible: sw.section === 1

                        // бар профилей (чипы-профили + «Добавить…»); сам бар —
                        // отдельный компонент qml/ProfileBar.qml
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 2
                            spacing: 8

                            ProfileBar {
                                id: providerBar
                                theme: th
                                Layout.fillWidth: true
                                items: sw.providerProfiles
                                currentId: sw.providerCurrentId
                                idRole: "id"
                                labelRole: "name"
                                statusColorFor: (id) => sw.statusColor(sw.statusEntry(id).state)
                                tooltipFor: (id) => sw.providerStatusText(id)
                                onActivated: (id) => {
                                    sw.providerSelectedId = id
                                    sw.syncProviderForm()
                                }
                            }

                            // главное действие раздела — в стиле «Обработать»
                            Rectangle {
                                id: addProviderBtn
                                implicitWidth: addProviderLabel.implicitWidth + 34
                                Layout.preferredHeight: 38
                                Layout.alignment: Qt.AlignVCenter
                                radius: 10
                                color: addProviderHover.hovered ? Qt.lighter(th.accent, 1.12) : th.accent

                                Text {
                                    id: addProviderLabel
                                    anchors.centerIn: parent
                                    text: qsTr("Добавить…")
                                    color: "#ffffff"
                                    font.pixelSize: 13
                                    font.bold: true
                                }

                                HoverHandler { id: addProviderHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: sw.openAddDialog()
                                }

                                ToolTip.visible: addProviderHover.hovered
                                ToolTip.delay: 500
                                ToolTip.text: qsTr("Новый профиль провайдера")
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: sw.providerProfiles.length === 0
                            text: qsTr("Профилей пока нет — нажмите «Добавить…».")
                            color: th.faint
                            font.pixelSize: 12
                        }

                        // Сироты в KWallet: ключи удалённых профилей, которые не
                        // удалось убрать (KWallet заперт/недоступен). Неброская
                        // строка с ручной очисткой; номер — только счётчик.
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            visible: sw.orphanSecretCount > 0

                            Text {
                                Layout.fillWidth: true
                                text: qsTr("В KWallet остались ключи удалённых профилей: %1")
                                          .arg(sw.orphanSecretCount)
                                color: th.dim
                                font.pixelSize: 11
                                wrapMode: Text.WordWrap
                            }

                            FormButton {
                                label: qsTr("Удалить лишние")
                                onClicked: sw.pruneOrphanSecrets()
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: sw.orphanSecretCount > 0 && sw.orphanStatusText.length > 0
                            text: sw.orphanStatusText
                            color: sw.orphanStatusOk ? th.ok : th.danger
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }

                        // форма выбранного профиля: набор полей зависит от категории типа
                        Rectangle {
                            Layout.fillWidth: true
                            visible: sw.providerCurrent !== null
                            implicitHeight: providerFormColumn.implicitHeight + 32
                            radius: 12
                            color: th.panel
                            border.color: th.line

                            ColumnLayout {
                                id: providerFormColumn
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 16
                                spacing: 10

                                FormRow {
                                    label: qsTr("Имя")
                                    TextField {
                                        id: formName
                                        Layout.fillWidth: true
                                        placeholderText: qsTr("Имя профиля")
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p !== null && text.trim().length > 0)
                                                sw.updateProviderField(p.id, "name", text.trim())
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("Тип")
                                    ThemedCombo {
                                        id: formType
                                        theme: th
                                        Layout.preferredWidth: 240
                                        model: sw.providerTypeLabels
                                        onActivated: {
                                            const p = sw.providerCurrent
                                            if (p === null)
                                                return
                                            const type = sw.providerTypeKeys[currentIndex]
                                            sw.updateProviderField(p.id, "type", type)
                                            // дефолты подставляем только в пустые поля
                                            if (formUrl.text.trim().length === 0) {
                                                const url = sw.providerDefaultUrl(type)
                                                if (url.length > 0) {
                                                    formUrl.text = url
                                                    sw.updateProviderField(p.id, "url", url)
                                                }
                                            }
                                            if (formPath.text.trim().length === 0) {
                                                const path = sw.providerDefaultPath(type)
                                                if (path.length > 0) {
                                                    formPath.text = path
                                                    sw.updateProviderField(p.id, "path", path)
                                                }
                                            }
                                            sw.scheduleProbeAll()
                                        }
                                    }
                                }

                                // ---- поля ИИ и переводчиков ----
                                FormRow {
                                    label: qsTr("URL")
                                    visible: sw.providerCategory === "ai"
                                             || sw.providerCategory === "translation"
                                             || sw.providerCategory === "other"
                                    TextField {
                                        id: formUrl
                                        Layout.fillWidth: true
                                        placeholderText: "http://127.0.0.1:11434"
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p !== null)
                                                sw.updateProviderField(p.id, "url", text.trim())
                                        }
                                    }
                                }

                                // ---- поля TTS/STT ----
                                FormRow {
                                    label: qsTr("Команда/путь")
                                    visible: sw.providerCategory === "tts" || sw.providerCategory === "stt"
                                    TextField {
                                        id: formPath
                                        Layout.fillWidth: true
                                        placeholderText: {
                                            const def = sw.providerDefaultPath(sw.providerCurrentType)
                                            return def.length > 0 ? def : qsTr("имя команды или путь")
                                        }
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p !== null)
                                                sw.updateProviderField(p.id, "path", text.trim())
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("Голос")
                                    visible: sw.providerCategory === "tts"
                                    TextField {
                                        id: formVoice
                                        Layout.fillWidth: true
                                        placeholderText: qsTr("голос синтезатора, например ru_RU-irina-medium")
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p !== null)
                                                sw.updateProviderField(p.id, "voice", text.trim())
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("Модель/путь к модели")
                                    visible: sw.providerCategory === "stt"
                                    TextField {
                                        id: formModel
                                        Layout.fillWidth: true
                                        placeholderText: "ggml-base.bin"
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p !== null)
                                                sw.updateProviderField(p.id, "model", text.trim())
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("Язык")
                                    visible: sw.providerCategory === "tts" || sw.providerCategory === "stt"
                                    TextField {
                                        id: formLang
                                        Layout.preferredWidth: 120
                                        placeholderText: "ru, en"
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p !== null)
                                                sw.updateProviderField(p.id, "lang", text.trim())
                                        }
                                    }
                                }

                                // ---- общие поля ----
                                FormRow {
                                    label: qsTr("Таймаут, сек")
                                    TextField {
                                        id: formTimeout
                                        Layout.preferredWidth: 90
                                        validator: IntValidator { bottom: 1; top: 600 }
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            if (p !== null)
                                                sw.updateProviderField(p.id, "timeout", parseInt(text) || 60)
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("API-ключ")
                                    visible: sw.providerCategory === "ai"
                                             || sw.providerCategory === "translation"
                                    TextField {
                                        id: formApiKey
                                        Layout.fillWidth: true
                                        echoMode: TextInput.Password
                                        // Ключ в поле не подставляется: только плейсхолдер
                                        // с состоянием, сам секрет живёт в KWallet.
                                        placeholderText: {
                                            const p = sw.providerCurrent
                                            if (p !== null && p.hasApiKey && sw.keyringReady)
                                                return qsTr("ключ сохранён в KWallet — введите новый, чтобы заменить")
                                            return qsTr("API-ключ (хранится в KWallet)")
                                        }
                                        onEditingFinished: {
                                            const p = sw.providerCurrent
                                            const value = text
                                            text = ""
                                            if (p === null || value.trim().length === 0)
                                                return
                                            sw.setKeyStatus(String(p.id), true, qsTr("Сохранение в KWallet…"))
                                            Secrets.store(String(p.id), value)
                                        }
                                    }
                                }

                                // подпись под полем ключа: тот же id, что в KWallet,
                                // — чтобы запись можно было найти в KWalletManager
                                FormRow {
                                    label: ""
                                    visible: (sw.providerCategory === "ai"
                                              || sw.providerCategory === "translation")
                                             && sw.providerCurrent !== null
                                    Text {
                                        Layout.fillWidth: true
                                        text: qsTr("Запись в KWallet: provider/%1").arg(sw.providerCurrentId)
                                        color: th.faint
                                        font.pixelSize: 11
                                        elide: Text.ElideMiddle
                                    }
                                }

                                // удаление ключа — отдельной строкой, чтобы плейсхолдер
                                // поля не обрезался кнопкой
                                FormRow {
                                    label: ""
                                    visible: (sw.providerCategory === "ai"
                                              || sw.providerCategory === "translation")
                                             && sw.providerCurrent !== null
                                             && sw.providerCurrent.hasApiKey
                                    FormButton {
                                        label: qsTr("Удалить ключ")
                                        danger: true
                                        onClicked: {
                                            const p = sw.providerCurrent
                                            if (p === null)
                                                return
                                            sw.setKeyStatus(String(p.id), true, qsTr("Удаление из KWallet…"))
                                            Secrets.remove(String(p.id))
                                        }
                                    }
                                    Item { Layout.fillWidth: true }
                                }

                                // строка статуса ключа (сохранён / ошибка / удалён)
                                FormRow {
                                    label: ""
                                    visible: (sw.providerCategory === "ai"
                                              || sw.providerCategory === "translation")
                                             && sw.keyStatusId === sw.providerCurrentId
                                             && sw.keyStatusText.length > 0
                                    Text {
                                        Layout.fillWidth: true
                                        text: sw.keyStatusText
                                        color: sw.keyStatusOk ? th.ok : th.danger
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }

                                // keyring недоступен, а в БД остался открытый ключ
                                FormRow {
                                    label: ""
                                    visible: (sw.providerCategory === "ai"
                                              || sw.providerCategory === "translation")
                                             && sw.providerCurrent !== null
                                             && !sw.keyringReady
                                             && sw.providerCurrent.apiKey.length > 0
                                    Text {
                                        Layout.fillWidth: true
                                        text: qsTr("KWallet недоступен, ключ не сохранён в защищённом хранилище")
                                        color: th.warn
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }

                                // ---- статус проверки ----
                                FormRow {
                                    label: qsTr("Статус")
                                    Layout.topMargin: 2

                                    Text {
                                        Layout.fillWidth: true
                                        text: sw.providerStatusText(sw.providerCurrentId)
                                        color: sw.statusColor(sw.statusEntry(sw.providerCurrentId).state)
                                        font.pixelSize: 12
                                        wrapMode: Text.WordWrap
                                    }

                                    FormButton {
                                        label: qsTr("Проверить")
                                        onClicked: sw.probeProvider(sw.providerCurrentId)
                                    }

                                    FormButton {
                                        label: qsTr("Удалить")
                                        danger: true
                                        onClicked: sw.openDeleteDialog()
                                    }
                                }

                                // найденный исполняемый файл у TTS/STT
                                Text {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 162
                                    visible: (sw.providerCategory === "tts" || sw.providerCategory === "stt")
                                             && sw.statusEntry(sw.providerCurrentId).items.length > 0
                                    text: qsTr("Найдено: %1").arg(sw.statusEntry(sw.providerCurrentId).items[0])
                                    color: th.faint
                                    font.pixelSize: 11
                                    elide: Text.ElideMiddle
                                }

                                // ---- модели ИИ (read-only, из ответа сервера) ----
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 162
                                    spacing: 6
                                    visible: sw.providerCategory === "ai"

                                    Text {
                                        Layout.fillWidth: true
                                        visible: {
                                            const entry = sw.statusEntry(sw.providerCurrentId)
                                            return entry.state === "online" || entry.items.length > 0
                                        }
                                        text: qsTr("Модели (%1)").arg(sw.statusEntry(sw.providerCurrentId).items.length)
                                        color: th.dim
                                        font.pixelSize: 12
                                        font.bold: true
                                    }

                                    ChipFlow {
                                        visible: sw.statusEntry(sw.providerCurrentId).items.length > 0
                                        items: sw.statusEntry(sw.providerCurrentId).items
                                        limit: 60
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        visible: sw.statusEntry(sw.providerCurrentId).state === "idle"
                                        text: qsTr("Нажмите «Проверить», чтобы получить список моделей.")
                                        color: th.faint
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        visible: {
                                            const entry = sw.statusEntry(sw.providerCurrentId)
                                            return entry.state === "online" && entry.items.length === 0
                                        }
                                        text: qsTr("Модели не найдены")
                                        color: th.faint
                                        font.pixelSize: 11
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        visible: sw.statusEntry(sw.providerCurrentId).state === "offline"
                                        text: sw.statusEntry(sw.providerCurrentId).error.length > 0
                                              ? qsTr("Ошибка: %1").arg(sw.statusEntry(sw.providerCurrentId).error)
                                              : qsTr("Сервер не отвечает")
                                        color: th.danger
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }

                                // ---- языки переводчика (read-only, компактно) ----
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 162
                                    spacing: 6
                                    visible: sw.providerCategory === "translation"

                                    Text {
                                        Layout.fillWidth: true
                                        visible: {
                                            const entry = sw.statusEntry(sw.providerCurrentId)
                                            return entry.state === "online" || entry.items.length > 0
                                        }
                                        text: qsTr("Языки (%1)").arg(sw.statusEntry(sw.providerCurrentId).items.length)
                                        color: th.dim
                                        font.pixelSize: 12
                                        font.bold: true
                                    }

                                    ChipFlow {
                                        visible: sw.statusEntry(sw.providerCurrentId).items.length > 0
                                        items: sw.statusEntry(sw.providerCurrentId).items
                                        limit: 40
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        visible: {
                                            const entry = sw.statusEntry(sw.providerCurrentId)
                                            return entry.state === "online" && entry.items.length > 40
                                        }
                                        text: qsTr("…и ещё %1").arg(sw.statusEntry(sw.providerCurrentId).items.length - 40)
                                        color: th.faint
                                        font.pixelSize: 11
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        visible: sw.statusEntry(sw.providerCurrentId).state === "offline"
                                        text: sw.statusEntry(sw.providerCurrentId).error.length > 0
                                              ? qsTr("Ошибка: %1").arg(sw.statusEntry(sw.providerCurrentId).error)
                                              : qsTr("Сервер не отвечает")
                                        color: th.danger
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }
                            }
                        }
                    }

                    // ---- ТЕКСТ ----
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        visible: sw.section === 2

                        // бар профилей текста + «Добавить…» (тот же ProfileBar,
                        // что в «Провайдерах»; у текста есть галочка активного)
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 2
                            spacing: 8

                            ProfileBar {
                                id: textBar
                                theme: th
                                Layout.fillWidth: true
                                items: sw.textProfiles
                                currentId: sw.textCurrentId
                                idRole: "id"
                                labelRole: "name"
                                activeMarkId: sw.textActiveId
                                statusColorFor: (id) => sw.textChipDotColor(id)
                                tooltipFor: (id) => sw.textChipTooltip(id)
                                statusRevision: sw.providerStatusRevision
                                onActivated: (id) => {
                                    sw.flushTextPrompt()
                                    sw.textSelectedId = id
                                    sw.syncTextForm()
                                }
                            }

                            // главное действие раздела — в стиле «Обработать»
                            Rectangle {
                                id: addTextBtn
                                implicitWidth: addTextLabel.implicitWidth + 34
                                Layout.preferredHeight: 38
                                Layout.alignment: Qt.AlignVCenter
                                radius: 10
                                color: addTextHover.hovered ? Qt.lighter(th.accent, 1.12) : th.accent

                                Text {
                                    id: addTextLabel
                                    anchors.centerIn: parent
                                    text: qsTr("Добавить…")
                                    color: "#ffffff"
                                    font.pixelSize: 13
                                    font.bold: true
                                }

                                HoverHandler { id: addTextHover }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: sw.openAddTextDialog()
                                }

                                ToolTip.visible: addTextHover.hovered
                                ToolTip.delay: 500
                                ToolTip.text: qsTr("Новый профиль текста")
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: sw.textProfiles.length === 0
                            text: qsTr("Профилей текста пока нет — нажмите «Добавить…».")
                            color: th.faint
                            font.pixelSize: 12
                        }

                        // форма выбранного профиля (выбор ≠ активность профиля)
                        Rectangle {
                            Layout.fillWidth: true
                            visible: sw.textCurrent !== null
                            implicitHeight: textFormColumn.implicitHeight + 32
                            radius: 12
                            color: th.panel
                            border.color: th.line

                            ColumnLayout {
                                id: textFormColumn
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 16
                                spacing: 10

                                FormRow {
                                    label: qsTr("Имя")
                                    TextField {
                                        id: textFormName
                                        Layout.fillWidth: true
                                        placeholderText: qsTr("Имя профиля")
                                        onEditingFinished: {
                                            const p = sw.textCurrent
                                            if (p !== null && text.trim().length > 0)
                                                sw.updateTextField(p.id, "name", text.trim())
                                        }
                                    }
                                }

                                FormRow {
                                    label: qsTr("Провайдер")
                                    ThemedCombo {
                                        id: textFormProvider
                                        theme: th
                                        Layout.preferredWidth: 260
                                        model: sw.textProviderLabels()
                                        currentIndex: sw.textProviderIndex()
                                        onActivated: {
                                            const p = sw.textCurrent
                                            if (p === null)
                                                return
                                            sw.updateTextField(p.id, "providerId",
                                                               sw.textProviderOptionIdAt(currentIndex))
                                            sw.scheduleProbeAll()
                                        }
                                    }
                                }

                                // статус провайдера профиля; если провайдера нет,
                                // подсказка ведёт во вкладку «Провайдеры»
                                FormRow {
                                    label: ""
                                    Text {
                                        Layout.fillWidth: true
                                        text: sw.textProviderStatusText()
                                        color: sw.textProviderStatusColor()
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }
                                }

                                // модели: только у ИИ, у переводчиков их нет
                                FormRow {
                                    label: qsTr("Модель")
                                    visible: !sw.textIsTranslator()
                                    ThemedCombo {
                                        id: textFormModel
                                        theme: th
                                        Layout.preferredWidth: 260
                                        model: {
                                            const opts = sw.textModelOptions()
                                            return opts.length > 0 ? opts : [qsTr("— нет данных —")]
                                        }
                                        currentIndex: sw.textModelIndex()
                                        onActivated: {
                                            const p = sw.textCurrent
                                            if (p === null || sw.textModelOptions().length === 0)
                                                return
                                            sw.updateTextField(p.id, "model", currentText)
                                        }
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 162
                                    visible: !sw.textIsTranslator()
                                             && sw.textCurrent !== null
                                             && sw.textModelOptions().length === 0
                                    text: qsTr("Проверьте провайдера, чтобы получить список моделей")
                                    color: th.faint
                                    font.pixelSize: 11
                                    wrapMode: Text.WordWrap
                                }

                                // таймаут запроса перевода: 1..3600 секунд
                                FormRow {
                                    label: qsTr("Таймаут, сек")
                                    TextField {
                                        id: textFormTimeout
                                        Layout.preferredWidth: 90
                                        placeholderText: "120"
                                        validator: IntValidator { bottom: 1; top: 3600 }
                                        onEditingFinished: {
                                            const p = sw.textCurrent
                                            if (p === null)
                                                return
                                            const value = sw.textIntOf(text, 120, 1, 3600)
                                            text = String(value)
                                            sw.updateTextField(p.id, "timeout", value)
                                        }
                                    }
                                }

                                // разбиение длинного текста: максимум символов в части
                                FormRow {
                                    label: qsTr("Размер части, символов")
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        TextField {
                                            id: textFormChunk
                                            Layout.preferredWidth: 90
                                            placeholderText: "6000"
                                            validator: IntValidator { bottom: 0; top: 1000000 }
                                            onEditingFinished: {
                                                const p = sw.textCurrent
                                                if (p === null)
                                                    return
                                                const value = sw.textIntOf(text, 6000, 0, 1000000)
                                                text = String(value)
                                                sw.updateTextField(p.id, "chunkChars", value)
                                            }
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: qsTr("0 — не разбивать. Длинный текст переводится частями: режется по абзацам/предложениям, разделители сохраняются; контекст между частями не сохраняется (~4 символа ≈ 1 токен)")
                                            color: th.faint
                                            font.pixelSize: 11
                                            wrapMode: Text.WordWrap
                                        }
                                    }
                                }

                                // reasoning-модели: по умолчанию не тратить токены на рассуждения
                                FormRow {
                                    label: qsTr("Отключить reasoning")
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        Switch {
                                            id: textFormReasoning
                                            onToggled: {
                                                const p = sw.textCurrent
                                                if (p !== null)
                                                    sw.updateTextField(p.id, "disableReasoning", checked)
                                            }
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: qsTr("Для reasoning-моделей: не тратить токены на рассуждения")
                                            color: th.faint
                                            font.pixelSize: 11
                                            wrapMode: Text.WordWrap
                                        }
                                    }
                                }

                                // промпт: шаблон с подстановками; пустой в БД показывается
                                // дефолтным, «Сбросить промпт» записывает его в профиль
                                FormRow {
                                    label: qsTr("Промпт")
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 6
                                        // Высота растёт по тексту: весь промпт виден, а листается
                                        // страница настроек (внутренняя прокрутка не нужна).
                                        TextArea {
                                            id: textFormPrompt
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: Math.max(120, implicitHeight)
                                            wrapMode: TextArea.Wrap
                                            leftPadding: 10
                                            topPadding: 8
                                            rightPadding: 10
                                            bottomPadding: 8
                                            placeholderText: qsTr("Пусто — используется промпт по умолчанию")
                                            // как у полей профиля: фон панели и граница
                                            // (базовый стиль TextArea рисует поле без рамки)
                                            background: Rectangle {
                                                radius: 8
                                                color: th.panel2
                                                border.color: textFormPrompt.activeFocus ? th.accent : th.line
                                            }
                                            onTextChanged: {
                                                if (!sw.textFormSyncing)
                                                    promptSaveTimer.restart()
                                            }
                                            // сохранение по паузе и при уходе фокуса
                                            onActiveFocusChanged: if (!activeFocus) sw.flushTextPrompt()
                                        }
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8
                                            Text {
                                                Layout.fillWidth: true
                                                Layout.preferredWidth: 0
                                                Layout.minimumWidth: 0
                                                text: qsTr("Подстановки: {target_lang}, {target_code}, {text}")
                                                color: th.faint
                                                font.pixelSize: 11
                                                wrapMode: Text.WordWrap
                                            }
                                            FormButton {
                                                label: qsTr("Сбросить промпт")
                                                onClicked: sw.resetTextPrompt()
                                            }
                                        }
                                    }
                                }

                                // активный профиль текста (тот, что возьмёт главное окно)
                                FormRow {
                                    label: qsTr("Для работы")
                                    Text {
                                        Layout.fillWidth: true
                                        visible: sw.textActiveId === sw.textCurrentId
                                        text: qsTr("Активный для текста")
                                        color: th.accent
                                        font.pixelSize: 12
                                        font.bold: true
                                    }
                                    FormButton {
                                        visible: sw.textActiveId !== sw.textCurrentId
                                        label: qsTr("Использовать для текста")
                                        onClicked: sw.setTextActive(sw.textCurrentId)
                                    }
                                    Item { Layout.fillWidth: true }
                                    FormButton {
                                        label: qsTr("Удалить")
                                        danger: true
                                        onClicked: sw.openDeleteTextDialog()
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

    // ---------- мини-диалоги (в стиле панелей) ----------
    // Отдельное окно не приложение (Window без Overlay), поэтому затемнение и
    // карточка нарисованы вручную: те же токены, что у остальных панелей.
    Rectangle {
        id: modalLayer
        anchors.fill: parent
        z: 100
        visible: sw.modalMode !== ""
        color: "#00000066"

        MouseArea {
            anchors.fill: parent
            onClicked: sw.modalMode = ""
        }

        Rectangle {
            anchors.centerIn: parent
            width: Math.max(360, modalColumn.implicitWidth + 36)
            height: modalColumn.implicitHeight + 32
            radius: 14
            color: th.panel
            border.color: th.line

            // клики по карточке не закрывают диалог
            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: modalColumn
                anchors.centerIn: parent
                spacing: 12

                Text {
                    text: sw.modalMode === "add" ? qsTr("Новый провайдер")
                          : sw.modalMode === "add-text" ? qsTr("Новый профиль текста")
                          : qsTr("Удалить профиль?")
                    color: th.text
                    font.pixelSize: 14
                    font.bold: true
                }

                ColumnLayout {
                    visible: sw.modalMode === "add"
                    spacing: 6

                    Text {
                        text: qsTr("Имя")
                        color: th.dim
                        font.pixelSize: 12
                    }

                    TextField {
                        id: addName
                        Layout.preferredWidth: 300
                        placeholderText: qsTr("Имя профиля")
                        property string lastDefault: ""
                        onAccepted: sw.confirmAddProfile()
                    }

                    Text {
                        Layout.topMargin: 4
                        text: qsTr("Тип")
                        color: th.dim
                        font.pixelSize: 12
                    }

                    ThemedCombo {
                        id: addType
                        theme: th
                        Layout.preferredWidth: 300
                        model: sw.providerTypeLabels
                        currentIndex: 0
                        onActivated: sw.syncAddNameDefault()
                    }
                }

                // профиль текста: только имя (провайдер/модель выбираются в форме)
                ColumnLayout {
                    visible: sw.modalMode === "add-text"
                    spacing: 6

                    Text {
                        text: qsTr("Имя")
                        color: th.dim
                        font.pixelSize: 12
                    }

                    TextField {
                        id: addTextName
                        Layout.preferredWidth: 300
                        placeholderText: qsTr("Имя профиля")
                        onAccepted: sw.confirmAddTextProfile()
                    }
                }

                Text {
                    visible: sw.modalMode === "delete"
                    Layout.preferredWidth: 340
                    text: qsTr("Профиль «%1» будет удалён. Действие нельзя отменить.")
                              .arg(sw.providerCurrent !== null ? sw.providerCurrent.name : "")
                    color: th.dim
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }

                Text {
                    visible: sw.modalMode === "delete"
                             && sw.providerCurrent !== null
                             && sw.providerCurrent.hasApiKey
                    Layout.preferredWidth: 340
                    text: qsTr("API-ключ также будет удалён из KWallet.")
                    color: th.faint
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }

                Text {
                    visible: sw.modalMode === "delete-text"
                    Layout.preferredWidth: 340
                    text: qsTr("Профиль «%1» будет удалён. Действие нельзя отменить.")
                              .arg(sw.textCurrent !== null ? sw.textCurrent.name : "")
                    color: th.dim
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }

                Text {
                    visible: sw.modalMode === "delete-text"
                             && sw.textCurrent !== null
                             && sw.textCurrentId === sw.textActiveId
                    Layout.preferredWidth: 340
                    text: qsTr("Это активный профиль текста — активным станет первый оставшийся.")
                    color: th.faint
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    spacing: 8

                    Item { Layout.fillWidth: true }

                    Button {
                        text: qsTr("Отмена")
                        onClicked: sw.modalMode = ""
                    }

                    // подтверждение — акцентная кнопка (для удаления — красная)
                    Rectangle {
                        id: modalAcceptBtn
                        implicitWidth: modalAcceptLabel.implicitWidth + 28
                        Layout.preferredHeight: 34
                        radius: 9
                        color: {
                            const removing = sw.modalMode === "delete" || sw.modalMode === "delete-text"
                            const base = removing ? th.danger : th.accent
                            return modalAcceptHover.hovered ? Qt.lighter(base, 1.12) : base
                        }

                        Text {
                            id: modalAcceptLabel
                            anchors.centerIn: parent
                            text: (sw.modalMode === "delete" || sw.modalMode === "delete-text")
                                  ? qsTr("Удалить") : qsTr("Добавить")
                            color: "#ffffff"
                            font.pixelSize: 13
                            font.bold: true
                        }

                        HoverHandler { id: modalAcceptHover }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sw.acceptModal()
                        }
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

    // Второстепенная кнопка формы профиля («Проверить», «Удалить»).
    component FormButton: Rectangle {
        id: formButton
        property string label: ""
        property bool danger: false
        signal clicked()

        implicitWidth: formButtonLabel.implicitWidth + 24
        implicitHeight: 30
        radius: 9
        color: formButtonHover.hovered ? (formButton.danger ? th.panel2 : th.accentSoft)
                                       : "transparent"
        border.color: formButton.danger ? th.danger : th.line

        Text {
            id: formButtonLabel
            anchors.centerIn: parent
            text: formButton.label
            color: formButton.danger ? th.danger : th.text
            font.pixelSize: 12
            font.bold: true
        }

        HoverHandler { id: formButtonHover }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: formButton.clicked()
        }
    }

    // Компактный список имён (модели, коды языков) — чипы в Flow.
    component ChipFlow: Flow {
        id: chipFlow
        property var items: []
        property int limit: 40

        Layout.fillWidth: true
        spacing: 6

        Repeater {
            model: chipFlow.items.slice(0, chipFlow.limit)

            delegate: Rectangle {
                id: chipItem
                required property string modelData

                height: 24
                radius: 7
                implicitWidth: chipText.implicitWidth + 18
                color: th.panel2
                border.color: th.line

                Text {
                    id: chipText
                    anchors.centerIn: parent
                    text: chipItem.modelData
                    color: th.dim
                    font.pixelSize: 11
                }
            }
        }
    }

    // Строка формы профиля: подпись слева фиксированной ширины, поле — на всю
    // оставшуюся ширину. Содержимое объявляется прямо в элементе.
    component FormRow: RowLayout {
        id: formRow
        property string label: ""
        default property alias field: fieldSlot.data

        Layout.fillWidth: true
        spacing: 12

        Text {
            Layout.preferredWidth: 150
            text: formRow.label
            color: th.dim
            font.pixelSize: 12
            elide: Text.ElideRight
        }

        RowLayout {
            id: fieldSlot
            Layout.fillWidth: true
            spacing: 8
        }
    }

}
