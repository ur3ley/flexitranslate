// SPDX-License-Identifier: GPL-3.0-or-later
#include "configstore.h"

#include "aimodel.h"
#include "languages.h"
#include "providertypes.h"
#include "providerprobe.h"

#include <QDateTime>
#include <QCoreApplication>
#include <QDebug>
#include <QGuiApplication>
#include <QJSValue>
#include <QPalette>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QJsonValue>
#include <QSet>
#include <QSqlDatabase>
#include <QSqlError>
#include <QSqlQuery>
#include <QStandardPaths>
#include <QVariant>
#include <QVariantList>

#include <cstdio>

namespace {

// Дефолтный промпт перевода (английский, как на референсе). Исходный язык модель
// определяет сама — в шаблоне только целевой язык; исходный текст приложение
// дописывает в конец само, поэтому маркер {text} в дефолте не нужен.
// Подстановки: {target_lang}, {target_code}, необязательный {text}.
QString builtinTextPrompt()
{
    return QStringLiteral(
        "You are a professional source text to {target_lang} ({target_code}) translator. "
        "Your goal is to accurately convey the meaning and nuances of the original text "
        "while adhering to {target_lang} grammar, vocabulary, and cultural sensitivities.\n"
        "Produce only the {target_lang} translation, without any additional explanations "
        "or commentary. Please translate the following source text into {target_lang}:");
}

// Прежний дефолт с маркером {text} в конце: нужен, чтобы заменить его у профилей,
// где он сохранился как значение поля (иначе пользователь видел бы тег в форме).
QString legacyTextPromptWithTag()
{
    return QStringLiteral(
        "You are a professional source text to {target_lang} ({target_code}) translator. "
        "Your goal is to accurately convey the meaning and nuances of the original text "
        "while adhering to {target_lang} grammar, vocabulary, and cultural sensitivities.\n"
        "Produce only the {target_lang} translation, without any additional explanations "
        "or commentary. Please translate the following source text into {target_lang}:\n\n\n"
        "{text}");
}

// Предыдущая версия дефолта: хранится в старых базах и профилях — заменяем
// только при точном совпадении, пользовательские правки не трогаем.
QString legacyTextPrompt()
{
    return QStringLiteral("You are a professional translator into {target_lang} ({target_code}). "
                          "Accurately convey the meaning and nuances of the original text while "
                          "following {target_lang} grammar, vocabulary, and cultural conventions.\n"
                          "Produce only the {target_lang} translation, without any explanations "
                          "or commentary.\n\n"
                          "{text}");
}

QString makeDbPath()
{
    // Явно: ~/.local/share/flexitranslate/ — без org/app-вложенности Qt.
    const QString dataDir = QDir(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation))
                                .filePath(QStringLiteral("flexitranslate"));
    QDir dir;
    if (!dir.exists(dataDir)) {
        // Каталог настроек создаём сами — только владельцу (0700).
        dir.mkpath(dataDir);
        QFile::setPermissions(dataDir, QFileDevice::ReadOwner | QFileDevice::WriteOwner
                                           | QFileDevice::ExeOwner);
    }
    return QDir(dataDir).filePath(QStringLiteral("flexitranslate.db"));
}

// Настройки — личные данные: файл БД (и спутники WAL) только для владельца (0600).
void restrictPermissions(const QString &path)
{
    if (QFile::exists(path))
        QFile::setPermissions(path, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
}

// Дефолтный список языков профиля локального STT: чипы «Настроек
// распознавания» и колонки каталога моделей. Миграция существующих баз берёт
// dictation.lang, если он там есть (см. migrateSttProvider).
QVariantList defaultSttLanguages()
{
    return {QStringLiteral("ru"), QStringLiteral("en")};
}

// Профиль локального STT (transcribe.cpp, модель .gguf). Есть в дефолтах и
// создаётся миграцией: вкладка «Аудио» без варианта распознавания выглядела
// так, будто провайдера нет вовсе. model пустой — модель выбирают в каталоге.
QVariantMap defaultSttProviderProfile(const QString &id, const QVariantList &langs)
{
    return QVariantMap{
        {QStringLiteral("id"), id},
        {QStringLiteral("name"), QStringLiteral("Transcribe")},
        {QStringLiteral("type"), QStringLiteral("transcribecpp")},
        {QStringLiteral("url"), QString()},
        {QStringLiteral("timeout"), 300},
        {QStringLiteral("apiKey"), QString()},
        {QStringLiteral("hasApiKey"), false},
        {QStringLiteral("model"), QString()},
        {QStringLiteral("path"), QString()},
        {QStringLiteral("voice"), QString()},
        {QStringLiteral("lang"), langs},
        {QStringLiteral("modelLang"), QStringLiteral("auto")},
    };
}

QVariantList defaultProviderProfiles()
{
    return {
        QVariantMap{{QStringLiteral("id"), QStringLiteral("ollama")},
                    {QStringLiteral("name"), QStringLiteral("Ollama")},
                    {QStringLiteral("type"), QStringLiteral("ollama")},
                    {QStringLiteral("url"), QStringLiteral("http://127.0.0.1:11434")},
                    {QStringLiteral("timeout"), 60},
                    {QStringLiteral("apiKey"), QStringLiteral("")},
                    {QStringLiteral("hasApiKey"), false},
                    {QStringLiteral("model"), QStringLiteral("")},
                    {QStringLiteral("path"), QStringLiteral("")},
                    {QStringLiteral("voice"), QStringLiteral("")},
                    {QStringLiteral("lang"), QStringLiteral("")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("fastflowlm")},
                    {QStringLiteral("name"), QStringLiteral("FastFlowLM")},
                    {QStringLiteral("type"), QStringLiteral("fastflowlm")},
                    {QStringLiteral("url"), QStringLiteral("http://127.0.0.1:8082")},
                    {QStringLiteral("timeout"), 60},
                    {QStringLiteral("apiKey"), QStringLiteral("")},
                    {QStringLiteral("hasApiKey"), false},
                    {QStringLiteral("model"), QStringLiteral("")},
                    {QStringLiteral("path"), QStringLiteral("")},
                    {QStringLiteral("voice"), QStringLiteral("")},
                    {QStringLiteral("lang"), QStringLiteral("")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("lmstudio")},
                    {QStringLiteral("name"), QStringLiteral("LM Studio")},
                    {QStringLiteral("type"), QStringLiteral("lmstudio")},
                    {QStringLiteral("url"), QStringLiteral("http://127.0.0.1:1234")},
                    {QStringLiteral("timeout"), 60},
                    {QStringLiteral("apiKey"), QStringLiteral("")},
                    {QStringLiteral("hasApiKey"), false},
                    {QStringLiteral("model"), QStringLiteral("")},
                    {QStringLiteral("path"), QStringLiteral("")},
                    {QStringLiteral("voice"), QStringLiteral("")},
                    {QStringLiteral("lang"), QStringLiteral("")}},
        // Локальный STT: профиль есть сразу, модель выбирается в каталоге
        // «Модели распознавания речи». audio.sttProviderId остаётся пустым —
        // выбор идёт через fallback (с живым файлом модели), чтобы у старых
        // баз с Handy диктовка не переключалась молча.
        defaultSttProviderProfile(QStringLiteral("transcribe"), defaultSttLanguages()),
    };
}

// Язык документа по умолчанию для Tesseract: из tessdata (rus+eng, если есть оба).
QString defaultTesseractLanguages()
{
    const QString preferred = TesseractData::preferredLanguage();
    return preferred.isEmpty() ? QStringLiteral("eng") : preferred;
}

// Старый дефолт OCR-промпта (v3): нужен только для замены значения при
// нормализации. Новый дефолт — перевод (defaultImageTranslatePrompt).
QString legacyImageOcrPrompt()
{
    return QStringLiteral(
        "Extract all text from the image exactly as it appears. Preserve paragraphs, "
        "line breaks, lists and reading order. Return only the recognized text, "
        "without comments or markdown fences.");
}

QString builtinImagePrompt()
{
    // Перевод, а не транскрипция: старый «Read all text in the image and
    // translate…» на части моделей залипал в режиме распознавания и отдавал
    // текст с картинки без перевода (B-02).
    return QStringLiteral(
        "Translate all text in the image into {target_lang} ({target_code}). "
        "Write the translation only, not the original text: no transcription, no "
        "comments, no markdown fences. If the text is already in {target_lang}, "
        "return it unchanged. Preserve paragraphs, line breaks, lists and reading order.");
}

// Прежний дефолт vision-промпта: нужен, чтобы заменить его у профилей, где он
// сохранился как значение поля.
QString legacyImageTranslatePrompt()
{
    return QStringLiteral(
        "Read all text in the image and translate it into {target_lang} ({target_code}). "
        "Preserve paragraphs, line breaks, lists and reading order. Return only the "
        "translation, without comments or markdown fences.");
}

// Промпт пост-обработки OCR-текста (fallback tesseract): модель получает уже
// текст, поэтому просим починить артефакты распознавания, а не «прочитать картинку».
QString builtinImageFallbackPrompt()
{
    // Не «переведи на …», а «выдай результат только на …»: если текст уже на
    // целевом языке, модель не делает вид, что переводит, и не выдаёт вторую
    // копию (h4rithd/nullguard при translate на тот же язык дублировал текст).
    return QStringLiteral(
        "Below is text recognized from the image by OCR. Fix recognition artifacts, "
        "broken words, punctuation and typos, then produce the result only in "
        "{target_lang} ({target_code}). Preserve paragraphs, line breaks, lists and "
        "reading order. Return only one result, without comments or markdown fences, "
        "do not repeat the text.");
}

// Старый дефолт без требования «ровно один раз»: нужен для обновления ключа
// и очистки профилей, где он сохранился как пользовательский.
QString legacyImageFallbackPrompt()
{
    return QStringLiteral(
        "Below is text recognized from the image by OCR. Fix recognition artifacts, "
        "broken words, punctuation and typos, then translate it into {target_lang} "
        "({target_code}). Preserve paragraphs, line breaks, lists and reading order. "
        "Return only the result, without comments or markdown fences.");
}

// Промежуточный дефолт с «exactly once» — тоже обновляем до нового.
QString legacyImageFallbackPromptWithOnce()
{
    return QStringLiteral(
        "Below is text recognized from the image by OCR. Fix recognition artifacts, "
        "broken words, punctuation and typos, then translate it into {target_lang} "
        "({target_code}). Preserve paragraphs, line breaks, lists and reading order. "
        "Return only the result, without comments or markdown fences. Return the result "
        "exactly once: do not repeat the text and do not add a second version.");
}

// Схема профиля изображений (v5):
// {id,name,providerId,model,prompt,fallbackMode,fallbackPrompt,disableReasoning,
//  temperature,maxSide,timeout}
// providerId — ИИ-провайдер (в т.ч. custom); задачу определяет промпт; язык
// результата — глобальный image.to; tesseract — профиль провайдера категории
// OCR. fallbackMode: "none" (ошибка ИИ как есть), "ocr" (сырой текст) или
// "translate" (OCR + промпт, обычно перевод); "forceOcr"/"forceTranslate" —
// принудительно Tesseract без запроса к vision.
QVariantMap defaultImageProfile(const QString &providerId)
{
    return QVariantMap{
        {QStringLiteral("id"), QStringLiteral("default")},
        {QStringLiteral("name"), QCoreApplication::translate("SettingsWindow", "Изображения")},
        {QStringLiteral("providerId"), providerId},
        {QStringLiteral("model"), QStringLiteral("")},
        {QStringLiteral("prompt"), QStringLiteral("")},
        {QStringLiteral("fallbackMode"), QStringLiteral("translate")},
        // Пусто — image.defaultFallbackPrompt (пост-обработка OCR-текста).
        {QStringLiteral("fallbackPrompt"), QString()},
        {QStringLiteral("disableReasoning"), true},
        // Порог уменьшения картинки по длинной стороне, px (0 — не уменьшать):
        // 1568 — безопасно для большинства vision-моделей, мелкий текст на
        // хорошем скане страдает только ниже этого значения (B-06).
        {QStringLiteral("maxSide"), 1568},
        // Vision: 1.0 по умолчанию — при 0 часть моделей (Gemma) уходит
        // в повторы/транскрипцию вместо перевода (B-02, B-07).
        {QStringLiteral("temperature"), 1.0},
        {QStringLiteral("timeout"), 120},
    };
}

// Валидация профильного списка перед записью (setProfiles и восстановление из
// <key>.prev): массив словарей, у каждого непустой строковый id, id уникальны.
// Пустой список валиден — запрет «пусто поверх непустого» проверяется отдельно.
bool validProfileList(const QVariantList &list, QString *reason)
{
    QSet<QString> ids;
    for (int i = 0; i < list.size(); ++i) {
        const QVariant &entry = list.at(i);
        if (entry.metaType().id() != QMetaType::QVariantMap
            && !entry.canConvert<QVariantMap>()) {
            *reason = QStringLiteral("элемент %1 — не словарь").arg(i);
            return false;
        }
        const QVariantMap map = entry.toMap();
        const QVariant idValue = map.value(QStringLiteral("id"));
        if (idValue.metaType().id() != QMetaType::QString) {
            *reason = QStringLiteral("элемент %1: id отсутствует или не строка").arg(i);
            return false;
        }
        const QString id = idValue.toString();
        if (id.trimmed().isEmpty()) {
            *reason = QStringLiteral("элемент %1: пустой id").arg(i);
            return false;
        }
        if (ids.contains(id)) {
            *reason = QStringLiteral("id «%1» повторяется").arg(id);
            return false;
        }
        ids.insert(id);
    }
    return true;
}

// Список id для журнала: «a,b» или «—» для пустого списка.
QString profileIds(const QVariantList &list)
{
    QStringList ids;
    for (const QVariant &entry : list)
        ids << entry.toMap().value(QStringLiteral("id")).toString();
    return ids.isEmpty() ? QStringLiteral("—") : ids.join(QLatin1Char(','));
}

} // namespace

ConfigStore::ConfigStore(QObject *parent)
    : QObject(parent)
    , m_dbPath(makeDbPath())
    , m_connection(QStringLiteral("flexitranslate_config"))
{
    m_systemDark = QGuiApplication::palette().color(QPalette::Window).lightness() < 128;
    m_ok = openDatabase();
}

ConfigStore::~ConfigStore()
{
    if (QSqlDatabase::contains(m_connection)) {
        {
            QSqlDatabase db = QSqlDatabase::database(m_connection, false);
            if (db.isOpen())
                db.close();
        }
        QSqlDatabase::removeDatabase(m_connection);
    }
}

bool ConfigStore::openDatabase()
{
    QSqlDatabase db = QSqlDatabase::addDatabase(QStringLiteral("QSQLITE"), m_connection);
    db.setDatabaseName(m_dbPath);
    if (!db.open()) {
        std::fprintf(stderr, "FlexiTranslate: не удалось открыть базу настроек %s: %s\n",
                     qPrintable(m_dbPath), qPrintable(db.lastError().text()));
        return false;
    }

    QSqlQuery q(db);
    q.exec(QStringLiteral("PRAGMA journal_mode=WAL"));
    q.exec(QStringLiteral("PRAGMA synchronous=NORMAL"));
    q.exec(QStringLiteral("PRAGMA foreign_keys=ON"));
    restrictPermissions(m_dbPath);
    restrictPermissions(m_dbPath + QStringLiteral("-wal"));
    restrictPermissions(m_dbPath + QStringLiteral("-shm"));
    if (!q.exec(QStringLiteral("CREATE TABLE IF NOT EXISTS settings ("
                               "key TEXT PRIMARY KEY, "
                               "value TEXT NOT NULL, "
                               "updated INTEGER NOT NULL DEFAULT 0)"))) {
        std::fprintf(stderr, "FlexiTranslate: CREATE TABLE settings: %s\n",
                     qPrintable(q.lastError().text()));
        return false;
    }
    seedDefaults();
    return true;
}

QVariantMap ConfigStore::defaults()
{
    return {
        // интерфейс
        {QStringLiteral("ui.theme"), QStringLiteral("system")},
        {QStringLiteral("ui.language"), QStringLiteral("system")},
        {QStringLiteral("ui.startMinimized"), false},
        {QStringLiteral("ui.lastView"), 0},
        {QStringLiteral("ui.windowWidth"), 1280},
        {QStringLiteral("ui.windowHeight"), 820},

        // панель быстрых кнопок (главное окно)
        {QStringLiteral("toolbar.limit"), 6},
        {QStringLiteral("toolbar.buttons"), QStringList{QStringLiteral("1"),
                                                        QStringLiteral("2"),
                                                        QStringLiteral("3")}},

        // перевод (старые ключи: UI вкладки «Текст» их больше не читает,
        // значения одноразово переносятся в text.profiles при старте)
        {QStringLiteral("translate.provider"), QStringLiteral("ollama")},
        {QStringLiteral("translate.model"), QStringLiteral("gemma3:4b")},
        {QStringLiteral("translate.from"), QStringLiteral("auto")},
        {QStringLiteral("translate.to"), QStringLiteral("ru")},
        {QStringLiteral("translate.autoTranslate"), true},
        {QStringLiteral("translate.maxChars"), 5000},

        // текст: профили
        // {id,name,providerId,model,to,prompt,timeout,disableReasoning,chunkChars}
        // to — целевой язык (задаётся в главном окне, LangSelector); исходный язык
        // не хранится — модель определяет его сама. prompt — шаблон с подстановками
        // {target_lang}/{target_code}/{text}, дефолт — текстовый ключ ниже.
        // chunkChars — максимальный размер части перевода в символах
        // (0 — не разбивать; 6000 ≈ контекст при ~4 символах на токен).
        {QStringLiteral("text.profiles"), QVariantList{}},
        {QStringLiteral("text.activeId"), QStringLiteral("")},
        {QStringLiteral("text.defaultPrompt"), builtinTextPrompt()},
        {QStringLiteral("text.migrated"), false},

        // провайдеры
        // Интерфейс читает профили из providers.profiles. Старые ключи
        // providers.<id>.url|timeout оставлены для совместимости чтения.
        // Понятия «активный провайдер» больше нет: выбор модели/провайдера для
        // задач будет в отдельных вкладках (providers.activeId не используется).
        {QStringLiteral("providers.profiles"), defaultProviderProfiles()},
        {QStringLiteral("providers.ollama.url"), QStringLiteral("http://127.0.0.1:11434")},
        {QStringLiteral("providers.ollama.timeout"), 60},
        {QStringLiteral("providers.fastflowlm.url"), QStringLiteral("http://127.0.0.1:8082")},
        {QStringLiteral("providers.fastflowlm.timeout"), 60},
        {QStringLiteral("providers.lmstudio.url"), QStringLiteral("http://127.0.0.1:1234")},
        {QStringLiteral("providers.lmstudio.timeout"), 60},

        // OCR (старые ключи: UI вкладки «Изображения» их больше не читает,
        // значения одноразово переносятся в image.profiles при старте)
        {QStringLiteral("ocr.engine"), QStringLiteral("tesseract")},
        {QStringLiteral("ocr.lang"), QStringLiteral("auto")},
        {QStringLiteral("ocr.translate"), true},
        {QStringLiteral("ocr.llmLayout"), true},

        // изображения: профили vision (v5)
        // Схема: {id,name,providerId,model,prompt,fallbackMode,fallbackPrompt,
        // disableReasoning,timeout}. providerId — только ИИ-провайдер (в т.ч.
        // custom); tesseract — отдельный профиль провайдера категории OCR, его
        // path/lang/timeout живут в providers.profiles (не в tesseract.*).
        // to — язык результата картинок (пишет селектор в главном окне).
        // Как и у text.profiles, список пуст: профиль создаёт миграция.
        {QStringLiteral("image.profiles"), QVariantList{}},
        {QStringLiteral("image.activeId"), QStringLiteral("")},
        {QStringLiteral("image.migrated"), false},
        {QStringLiteral("image.schemaVersion"), 5},
        // Дефолтный промпт картинки — перевод; пустой prompt профиля = он.
        // Подстановки {target_lang}/{target_code} (текст OCR C++ добавляет сам).
        {QStringLiteral("image.defaultPrompt"), builtinImagePrompt()},
        // Промпт пост-обработки после tesseract (модель получает текст, не картинку).
        {QStringLiteral("image.defaultFallbackPrompt"), builtinImageFallbackPrompt()},
        {QStringLiteral("image.to"), QStringLiteral("ru")},

        // tesseract: legacy-ключи старой вкладки. UI их больше не читает —
        // только одноразовая миграция в профиль провайдера (tesseract.*).
        {QStringLiteral("tesseract.path"), QStringLiteral("tesseract")},
        {QStringLiteral("tesseract.languages"), defaultTesseractLanguages()},
        {QStringLiteral("tesseract.timeout"), 60},
        // Менеджер языков: показывать системные языки в правой колонке.
        {QStringLiteral("tessdata.showSystem"), true},

        // диктовка (старые ключи: раздел «Аудио» их больше не читает, значения
        // остаются в БД; модель и языки живут в профиле провайдера STT)
        {QStringLiteral("dictation.engine"), QStringLiteral("whisper.cpp")},
        {QStringLiteral("dictation.model"), QStringLiteral("whisper-large-v3")},
        {QStringLiteral("dictation.lang"), QStringLiteral("ru")},
        {QStringLiteral("dictation.punctuation"), true},
        {QStringLiteral("dictation.insertOnStop"), false},
        // кнопка микрофона в главном окне: toggle | hold | until-silence
        {QStringLiteral("dictation.buttonMode"), QStringLiteral("toggle")},
        // пауза в речи для авто-стопа режима «один клик — до тишины», 300..5000 мс
        {QStringLiteral("dictation.silenceMs"), 900},
        {QStringLiteral("dictation.cancelOnEsc"), true},

        // аудио: выбранные профили провайдеров STT/TTS и звуковые устройства.
        // Пустой id — как раньше: первый профиль категории (stt / qt-tts).
        {QStringLiteral("audio.sttProviderId"), QStringLiteral("")},
        // режим движка распознавания: builtin (transcribecpp, по умолчанию) |
        // external (внешний CLI: handy, whispercpp). audio.sttProviderId
        // трактуется по режиму — профиль «чужого» типа не используется.
        {QStringLiteral("audio.sttEngine"), QStringLiteral("builtin")},
        {QStringLiteral("audio.ttsProviderId"), QStringLiteral("")},
        // пусто — системное устройство по умолчанию
        {QStringLiteral("audio.micDevice"), QStringLiteral("")},
        // average | mono | left | right — как сводить каналы входа
        {QStringLiteral("audio.inputChannel"), QStringLiteral("average")},
        {QStringLiteral("audio.outputDevice"), QStringLiteral("")},
        // 0..1, громкость обратной связи (клики и сигналы интерфейса)
        {QStringLiteral("audio.feedbackVolume"), 1.0},
        {QStringLiteral("audio.muteWhileRecording"), false},
        {QStringLiteral("audio.feedbackEnabled"), true},

        // горячие клавиши
        {QStringLiteral("hotkeys.show"), QStringLiteral("Meta+Alt+T")},
        {QStringLiteral("hotkeys.ocr"), QStringLiteral("Meta+Alt+O")},
        {QStringLiteral("hotkeys.dictation"), QStringLiteral("Meta+Alt+D")},
        {QStringLiteral("hotkeys.compact"), QStringLiteral("Meta+Alt+C")},
    };
}

void ConfigStore::seedDefaults()
{
    QSqlDatabase db = QSqlDatabase::database(m_connection, false);
    QSqlQuery q(db);
    q.prepare(QStringLiteral("INSERT OR IGNORE INTO settings(key, value, updated) VALUES(?, ?, ?)"));

    const auto all = defaults();
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    db.transaction();
    for (auto it = all.constBegin(); it != all.constEnd(); ++it) {
        q.addBindValue(it.key());
        q.addBindValue(QString::fromUtf8(encode(it.value())));
        q.addBindValue(now);
        q.exec();
    }
    db.commit();
}

QByteArray ConfigStore::encode(const QVariant &value) const
{
    return QJsonDocument::fromVariant(QVariantMap{{QStringLiteral("v"), value}})
        .toJson(QJsonDocument::Compact);
}

// Qt 6.12.1 (qt6-declarative 6.12.1-1): QML передаёт JS-массив в
// Q_INVOKABLE-метод с параметром QVariant как QJSValue, а
// QJsonDocument::fromVariant сериализует QJSValue как null — в БД попадало
// {"v":null} и профили «пропадали» (инцидент 2026-11-25). Разворачиваем
// QJSValue в обычный QVariant: toVariant() рекурсивно обходит массивы/объекты.
QVariant ConfigStore::fromQml(const QVariant &value)
{
    if (value.metaType() == QMetaType::fromType<QJSValue>()) {
        const QJSValue js = value.value<QJSValue>();
        if (js.isNull() || js.isUndefined())
            return {};
        return fromQml(js.toVariant());
    }
    // Вложенные контейнеры обходим сами: QJSValue может оказаться внутри
    // C++-собранного словаря/списка, а не только на верхнем уровне.
    if (value.metaType().id() == QMetaType::QVariantMap) {
        QVariantMap map = value.toMap();
        for (auto it = map.begin(); it != map.end(); ++it)
            it.value() = fromQml(it.value());
        return map;
    }
    if (value.metaType().id() == QMetaType::QVariantList) {
        QVariantList list = value.toList();
        for (QVariant &entry : list)
            entry = fromQml(entry);
        return list;
    }
    return value;
}

// Остался ли где-то QJSValue после нормализации. Страховка: в Qt 6.12.1 такой
// QVariant сериализуется в null, а в следующей версии поведение может быть иным —
// молча писать такое значение нельзя ни в каком случае.
static bool containsQmlValue(const QVariant &value)
{
    if (value.metaType() == QMetaType::fromType<QJSValue>())
        return true;
    if (value.metaType().id() == QMetaType::QVariantMap) {
        const QVariantMap map = value.toMap();
        for (auto it = map.constBegin(); it != map.constEnd(); ++it) {
            if (containsQmlValue(it.value()))
                return true;
        }
        return false;
    }
    if (value.metaType().id() == QMetaType::QVariantList) {
        const QVariantList list = value.toList();
        for (const QVariant &entry : list) {
            if (containsQmlValue(entry))
                return true;
        }
    }
    return false;
}

QVariant ConfigStore::decode(const QByteArray &json) const
{
    const auto doc = QJsonDocument::fromJson(json);
    if (!doc.isObject())
        return {};
    return doc.object().value(QStringLiteral("v")).toVariant();
}

// Честное чтение: «ключа нет», «прочитано» и «ошибка» — разные состояния.
// Раньше всё это склеивалось в пустой QVariant, из-за чего миграция профилей
// не отличала «пользователь удалил профили» от «JSON/БД не читается» и молча
// затирала данные дефолтом.
ConfigStore::ReadResult ConfigStore::readRaw(const QString &key) const
{
    ReadResult result;
    if (!m_ok) {
        qWarning().noquote() << QStringLiteral("ConfigStore: чтение %1 невозможно: база настроек не открыта")
                                    .arg(key);
        return result;
    }

    QSqlQuery q(QSqlDatabase::database(m_connection, false));
    q.prepare(QStringLiteral("SELECT value FROM settings WHERE key = ?"));
    q.addBindValue(key);
    if (!q.exec()) {
        qWarning().noquote() << QStringLiteral("ConfigStore: SQL-ошибка чтения %1: %2")
                                    .arg(key, q.lastError().text());
        return result;
    }
    if (!q.next()) {
        result.status = ReadStatus::Missing;
        return result;
    }

    const QByteArray raw = q.value(0).toByteArray();
    QJsonParseError parseError{};
    const QJsonDocument doc = QJsonDocument::fromJson(raw, &parseError);
    if (parseError.error != QJsonParseError::NoError || !doc.isObject()
        || !doc.object().contains(QStringLiteral("v"))) {
        const QString detail = parseError.error != QJsonParseError::NoError
                                   ? parseError.errorString()
                                   : QStringLiteral("ожидался объект {\"v\": …}");
        qWarning().noquote()
            << QStringLiteral("ConfigStore: битое значение %1 (%2), начало: «%3»")
                   .arg(key, detail, QString::fromUtf8(raw.left(80)));
        return result;
    }

    result.status = ReadStatus::Ok;
    result.value = doc.object().value(QStringLiteral("v")).toVariant();
    return result;
}

QVariant ConfigStore::value(const QString &key, const QVariant &fallback) const
{
    const ReadResult result = readRaw(key);
    return result.status == ReadStatus::Ok ? result.value : fallback;
}

bool ConfigStore::hasKey(const QString &key) const
{
    if (!m_ok || key.isEmpty())
        return false;

    QSqlQuery q(QSqlDatabase::database(m_connection, false));
    q.prepare(QStringLiteral("SELECT 1 FROM settings WHERE key = ? LIMIT 1"));
    q.addBindValue(key);
    if (!q.exec()) {
        qWarning().noquote() << QStringLiteral("ConfigStore: SQL-ошибка hasKey %1: %2")
                                    .arg(key, q.lastError().text());
        return false;
    }
    return q.next();
}

bool ConfigStore::writeValue(const QString &key, const QVariant &value, const QString &source)
{
    const QString where = source.isEmpty() ? QStringLiteral("unknown") : source;
    if (!m_ok || key.isEmpty()) {
        qWarning().noquote() << QStringLiteral("ConfigStore: запись %1 не выполнена: %2 [%3]")
                                    .arg(key,
                                         m_ok ? QStringLiteral("пустой ключ")
                                              : QStringLiteral("база не открыта"),
                                         where);
        return false;
    }

    // QML-значение разворачиваем до сериализации: QJSValue (JS-массив/объект из
    // QML в Qt 6.12.1) иначе превращается в null.
    const QVariant normalized = fromQml(value);
    if (containsQmlValue(normalized)) {
        qWarning().noquote()
            << QStringLiteral("ConfigStore: запись %1 отклонена [%2]: значение содержит "
                              "QJSValue после нормализации (%3) — в базу не пишем")
                   .arg(key, where, QString::fromLatin1(value.metaType().name()));
        return false;
    }
    const QByteArray encoded = encode(normalized);

    // Жёсткий запрет записи null вместо реального значения: именно так терялись
    // профили ({"v":null} в базе). Молча затирать значение «нуллом» нельзя.
    const bool inputNull = !normalized.isValid() || normalized.isNull();
    if (!inputNull && encoded == QByteArrayLiteral("{\"v\":null}")) {
        qWarning().noquote()
            << QStringLiteral("ConfigStore: запись %1 отклонена [%2]: значение типа %3 "
                              "сериализуется как null (%4) — в базу не пишем, прежнее "
                              "значение сохранено")
                   .arg(key, where, QString::fromLatin1(value.metaType().name()),
                        QString::fromUtf8(encoded.left(40)));
        return false;
    }

    QSqlQuery q(QSqlDatabase::database(m_connection, false));
    q.prepare(QStringLiteral(
        "INSERT INTO settings(key, value, updated) VALUES(?, ?, ?) "
        "ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated = excluded.updated"));
    q.addBindValue(key);
    q.addBindValue(QString::fromUtf8(encoded));
    q.addBindValue(QDateTime::currentSecsSinceEpoch());
    if (!q.exec()) {
        qWarning().noquote() << QStringLiteral("ConfigStore: SQL-ошибка записи %1 [%2]: %3")
                                    .arg(key, where, q.lastError().text());
        return false;
    }
    emit changed(key);
    return true;
}

void ConfigStore::setValue(const QString &key, const QVariant &value, const QString &source)
{
    writeValue(key, value, source);
}

bool ConfigStore::setProfiles(const QString &key, const QVariantList &rawList, const QString &source)
{
    const QString where = source.isEmpty() ? QStringLiteral("unknown") : source;
    if (!m_ok || key.isEmpty()) {
        qWarning().noquote() << QStringLiteral("ConfigStore: отказ записи %1 [%2]: база не открыта")
                                    .arg(key, where);
        return false;
    }

    // Элементы нормализуем на случай вложенного QJSValue (объект из QML внутри
    // массива); сам массив приходит QVariantList — это штатная конвертация QML.
    QVariantList list = rawList;
    for (QVariant &entry : list)
        entry = fromQml(entry);

    QString reason;
    if (!validProfileList(list, &reason)) {
        qWarning().noquote() << QStringLiteral("ConfigStore: отказ записи %1 [%2]: %3")
                                    .arg(key, where, reason);
        return false;
    }

    // Текущее значение: непрочитанное затирать нельзя (может быть восстановимо).
    const ReadResult current = readRaw(key);
    if (current.status == ReadStatus::Error) {
        qWarning().noquote()
            << QStringLiteral("ConfigStore: отказ записи %1 [%2]: сохранённое значение "
                              "не читается — запись отменена, данные не изменены")
                   .arg(key, where);
        return false;
    }
    const QVariantList saved =
        current.status == ReadStatus::Ok ? current.value.toList() : QVariantList{};

    if (list.isEmpty() && !saved.isEmpty()) {
        qWarning().noquote()
            << QStringLiteral("ConfigStore: отказ записи %1 [%2]: пустой список поверх "
                              "непустого (%3: %4) — данные не изменены")
                   .arg(key, where, QString::number(saved.size()), profileIds(saved));
        return false;
    }

    // Последний непустой снимок — в <key>.prev для восстановления.
    if (!saved.isEmpty())
        writeValue(key + QStringLiteral(".prev"), saved, where + QStringLiteral(".prev"));

    if (!writeValue(key, list, where))
        return false;

    qInfo().noquote() << QStringLiteral("ConfigStore: %1 [%2]: %3 → %4 (%5 → %6)")
                             .arg(key, where, QString::number(saved.size()),
                                  QString::number(list.size()), profileIds(saved),
                                  profileIds(list));
    return true;
}

bool ConfigStore::loadProfilesForMigration(const QString &key, QVariantList *list, bool *restored)
{
    if (restored)
        *restored = false;
    *list = QVariantList{};

    const ReadResult current = readRaw(key);
    if (current.status == ReadStatus::Error) {
        // Ключ есть, но не читается: не создаём дефолт и вообще ничего не пишем —
        // иначе потерянные профили затрёт «Перевод».
        qWarning().noquote()
            << QStringLiteral("ConfigStore: миграция %1 пропущена: значение не читается, "
                              "запись не выполняется")
                   .arg(key);
        return false;
    }
    // Ключа нет — вызывающий создаёт дефолт.
    if (current.status == ReadStatus::Missing)
        return true;

    // {"v":null} — след записи QJSValue из QML (Qt 6.12.1) или иной потери
    // значения. Данных в нём нет, поэтому дальше ведём себя как с пустым
    // списком: сначала снимок .prev, потом дефолт. Громкий лог — чтобы причина
    // не терялась.
    if (!current.value.isValid()) {
        qWarning().noquote()
            << QStringLiteral("ConfigStore: %1 содержит null (сигнатура потери значения — "
                              "запись JS-массива из QML как QJSValue, Qt 6.12.1) — "
                              "пробуем восстановить из .prev")
                   .arg(key);
    } else if (current.value.metaType().id() != QMetaType::QVariantList) {
        qWarning().noquote()
            << QStringLiteral("ConfigStore: миграция %1 пропущена: значение не массив (%2), "
                              "запись не выполняется")
                   .arg(key, QString::fromLatin1(current.value.metaType().name()));
        return false;
    }

    QVariantList profiles = current.value.toList();
    if (!profiles.isEmpty()) {
        *list = profiles;
        return true;
    }

    // Ключ есть, список пуст: пробуем последний непустой снимок. Частая причина
    // пустого списка — потеря данных (инцидент с пропажей профилей), а не
    // осознанное удаление: пустой список через UI не записать (setProfiles
    // отказывает), поэтому восстановление безопасно.
    const ReadResult prev = readRaw(key + QStringLiteral(".prev"));
    const QVariantList snapshot = prev.value.toList();
    QString reason;
    if (prev.status == ReadStatus::Ok
        && prev.value.metaType().id() == QMetaType::QVariantList && !snapshot.isEmpty()
        && validProfileList(snapshot, &reason)
        && writeValue(key, snapshot, QStringLiteral("migrate.restore"))) {
        *list = snapshot;
        if (restored)
            *restored = true;
        qWarning().noquote()
            << QStringLiteral("ConfigStore: %1 был пуст — восстановлен из %1.prev (%2: %3)")
                   .arg(key, QString::number(snapshot.size()), profileIds(snapshot));
        return true;
    }
    if (prev.status == ReadStatus::Error || (prev.status == ReadStatus::Ok && !reason.isEmpty())) {
        qWarning().noquote()
            << QStringLiteral("ConfigStore: %1 пуст, восстановить из .prev не удалось: %2")
                   .arg(key, reason.isEmpty() ? QStringLiteral("битый снимок") : reason);
    }
    return true;
}

void ConfigStore::remove(const QString &key)
{
    if (!m_ok)
        return;
    QSqlQuery q(QSqlDatabase::database(m_connection, false));
    q.prepare(QStringLiteral("DELETE FROM settings WHERE key = ?"));
    q.addBindValue(key);
    q.exec();
    emit changed(key);
}

void ConfigStore::reset(const QString &prefix)
{
    if (!m_ok)
        return;
    QSqlQuery q(QSqlDatabase::database(m_connection, false));
    q.prepare(QStringLiteral("DELETE FROM settings WHERE key LIKE ?"));
    q.addBindValue(prefix + QStringLiteral("%"));
    q.exec();

    // вернуть дефолты этой группы
    const auto all = defaults();
    for (auto it = all.constBegin(); it != all.constEnd(); ++it) {
        if (it.key().startsWith(prefix))
            setValue(it.key(), it.value());
    }
    emit changed(prefix);
}

QVariantMap ConfigStore::prefix(const QString &prefix) const
{
    QVariantMap out;
    if (!m_ok)
        return out;

    QSqlQuery q(QSqlDatabase::database(m_connection, false));
    q.prepare(QStringLiteral("SELECT key, value FROM settings WHERE key LIKE ?"));
    q.addBindValue(prefix + QStringLiteral("%"));
    if (!q.exec())
        return out;
    while (q.next())
        out.insert(q.value(0).toString(), decode(q.value(1).toByteArray()));
    return out;
}

QString ConfigStore::defaultTextPrompt() const
{
    return builtinTextPrompt();
}

QString ConfigStore::defaultImagePrompt() const
{
    return builtinImagePrompt();
}

QString ConfigStore::defaultImageFallbackPrompt() const
{
    return builtinImageFallbackPrompt();
}

QStringList ConfigStore::applyCommandLine(const QStringList &args)
{
    QStringList changedKeys;
    for (int i = 0; i < args.size(); ++i) {
        if (args[i] != QLatin1String("--set"))
            continue;
        // после --set может идти несколько пар ключ=значение подряд
        for (++i; i < args.size() && !args[i].startsWith(QLatin1String("--")); ++i) {
        const QString pair = args[i];
        const int eq = pair.indexOf(QLatin1Char('='));
        if (eq <= 0) {
            std::fprintf(stderr, "FlexiTranslate: ожидается --set ключ=значение, получено «%s»\n",
                         qPrintable(pair));
            continue;
        }
        const QString key = pair.left(eq).trimmed();
        const QString raw = pair.mid(eq + 1);

        // Тип сохраняется: true/false, числа, JSON-объекты; иначе строка.
        QVariant value;
        if (raw == QLatin1String("true")) {
            value = true;
        } else if (raw == QLatin1String("false")) {
            value = false;
        } else if (raw == QLatin1String("null")) {
            value = QVariant();
        } else {
            bool numOk = false;
            const double number = raw.toDouble(&numOk);
            const auto jsonDoc = QJsonDocument::fromJson(raw.toUtf8());
            if (!jsonDoc.isNull()) {
                value = jsonDoc.toVariant();
            } else if (numOk && !raw.isEmpty()) {
                value = raw.contains(QLatin1Char('.')) ? QVariant(number)
                                                       : QVariant(qRound64(number));
            } else {
                value = raw;
            }
        }

        setValue(key, value);
        changedKeys << key;
        }
    }
    return changedKeys;
}

QString ConfigStore::directory() const
{
    return QFileInfo(m_dbPath).absolutePath();
}

QVariantList ConfigStore::providerTypes() const
{
    QVariantList list;
    for (const ProviderTypeInfo &info : ::providerTypes()) {
        list.append(QVariantMap{
            {QStringLiteral("id"), info.id},
            {QStringLiteral("label"), info.label},
            {QStringLiteral("category"), info.category},
            {QStringLiteral("defaultName"), info.defaultName},
            {QStringLiteral("defaultUrl"), info.defaultUrl},
            {QStringLiteral("defaultPath"), info.defaultPath},
            {QStringLiteral("reasoning"), info.reasoning},
        });
    }
    return list;
}

// Список языков (src/languages.cpp) — один для главного окна и диалогов.
QVariantList ConfigStore::languages() const
{
    return ::languageTable();
}

void ConfigStore::migrateTextProfiles()
{
    // Профили читаются честно: ключа нет → дефолт; значение есть, но не читается
    // → ничего не пишем (иначе потерянные профили затрёт «Перевод»); пустой
    // список → восстановление из text.profiles.prev.
    QVariantList profiles;
    bool restored = false;
    if (!loadProfilesForMigration(QStringLiteral("text.profiles"), &profiles, &restored))
        return;

    // Дефолтный промпт живёт отдельным ключом: кнопка «Сбросить промпт» и новые
    // профили берут его отсюда (seedDefaults добавляет ключ только новым базам).
    QString defaultPrompt = value(QStringLiteral("text.defaultPrompt"), QString()).toString();
    if (defaultPrompt.isEmpty() || defaultPrompt == legacyTextPrompt()
        || defaultPrompt == legacyTextPromptWithTag()) {
        defaultPrompt = builtinTextPrompt();
        setValue(QStringLiteral("text.defaultPrompt"), defaultPrompt,
                 QStringLiteral("migrateTextProfiles"));
    }

    const bool migrated = value(QStringLiteral("text.migrated"), false).toBool();

    // Провайдер для профиля: translate.provider, если такой профиль есть;
    // иначе первый профиль; иначе пусто (провайдер подключат позже).
    QString providerId;
    const QVariantList providers =
        value(QStringLiteral("providers.profiles"), QVariantList{}).toList();
    const QString wanted = value(QStringLiteral("translate.provider"), QString()).toString();
    for (const QVariant &entry : providers) {
        if (!wanted.isEmpty()
            && entry.toMap().value(QStringLiteral("id")).toString() == wanted) {
            providerId = wanted;
            break;
        }
    }
    if (providerId.isEmpty() && !providers.isEmpty())
        providerId = providers.constFirst().toMap().value(QStringLiteral("id")).toString();

    // Профилей нет: создаём «Перевод». Если миграция уже была (база без
    // профилей), значения translate.* не переносим — только дефолты.
    if (profiles.isEmpty()) {
        const auto legacyText = [this](const char *key, const QString &fallback) {
            const QString text =
                value(QString::fromLatin1(key), fallback).toString();
            return text.isEmpty() ? fallback : text;
        };
        QVariantMap profile{
            {QStringLiteral("id"), QStringLiteral("default")},
            {QStringLiteral("name"), QCoreApplication::translate("SettingsWindow", "Перевод")},
            {QStringLiteral("providerId"), providerId},
            {QStringLiteral("model"),
             migrated ? QString()
                      : value(QStringLiteral("translate.model"), QString()).toString()},
            {QStringLiteral("to"), migrated ? QStringLiteral("ru")
                                            : legacyText("translate.to", QStringLiteral("ru"))},
            {QStringLiteral("prompt"), defaultPrompt},
            {QStringLiteral("timeout"), 120},
            // Текст: 0 по умолчанию — переводу нужна детерминированность;
            // в форме можно поднять до 2 (B-07).
            {QStringLiteral("temperature"), 0.0},
            // P-01: system-часть шаблона уходит отдельно, если модель умеет.
            {QStringLiteral("promptMode"), QStringLiteral("auto")},
            {QStringLiteral("disableReasoning"), true},
            {QStringLiteral("chunkChars"), 6000},
        };
        profiles.append(profile);
        setProfiles(QStringLiteral("text.profiles"), profiles,
                    QStringLiteral("migrateTextProfiles"));
    }

    // Схема профиля:
    // {id,name,providerId,model,to,prompt,timeout,disableReasoning,chunkChars}.
    // У старых профилей был from (больше не нужен — игнорируем и убираем) и нет
    // timeout/disableReasoning/chunkChars — добираем дефолты, значения
    // пользователя не трогаем. Пустой prompt при одноразовой миграции заполняем
    // дефолтным шаблоном; после миграции пустой промпт не затирается (QML
    // показывает дефолт для отображения).
    bool profilesChanged = false;
    for (QVariant &entry : profiles) {
        QVariantMap map = entry.toMap();
        const QVariantMap original = map;

        map.remove(QStringLiteral("from"));
        if (map.value(QStringLiteral("to")).toString().trimmed().isEmpty())
            map.insert(QStringLiteral("to"), QStringLiteral("ru"));
        const int timeout = map.value(QStringLiteral("timeout")).toInt();
        if (!map.contains(QStringLiteral("timeout")))
            map.insert(QStringLiteral("timeout"), 120);
        else if (timeout < 1 || timeout > 3600)
            map.insert(QStringLiteral("timeout"), qBound(1, timeout, 3600));
        if (!map.contains(QStringLiteral("disableReasoning")))
            map.insert(QStringLiteral("disableReasoning"), true);
        // размер части: 0 — не разбивать, иначе 1..1000000; старые профили — 6000
        if (!map.contains(QStringLiteral("chunkChars")))
            map.insert(QStringLiteral("chunkChars"), 6000);
        else {
            const int chunk = map.value(QStringLiteral("chunkChars")).toInt();
            if (chunk < 0 || chunk > 1000000)
                map.insert(QStringLiteral("chunkChars"), qBound(0, chunk, 1000000));
        }
        // Температура: 0..2, у текста дефолт 0 (как было зашито раньше).
        const double temperature = map.value(QStringLiteral("temperature"), 0.0).toDouble();
        map.insert(QStringLiteral("temperature"), qBound(0.0, temperature, 2.0));

        // Режим промпта (P-01): auto — system только если модель поддерживает,
        // system — всегда отдельным system-сообщением, user — одним сообщением.
        const QString promptMode =
            map.value(QStringLiteral("promptMode"), QStringLiteral("auto")).toString();
        if (promptMode != QLatin1String("auto") && promptMode != QLatin1String("system")
            && promptMode != QLatin1String("user")) {
            map.insert(QStringLiteral("promptMode"), QStringLiteral("auto"));
        } else if (!map.contains(QStringLiteral("promptMode"))) {
            map.insert(QStringLiteral("promptMode"), QStringLiteral("auto"));
        }

        if (!migrated && map.value(QStringLiteral("prompt")).toString().isEmpty())
            map.insert(QStringLiteral("prompt"), defaultPrompt);
        if (map.value(QStringLiteral("prompt")).toString() == legacyTextPrompt())
            map.insert(QStringLiteral("prompt"), defaultPrompt);
        // Дефолт с маркером {text}: возвращаем к «пусто» — форма покажет новый
        // дефолт, и тег не будет висеть в поле (P-01 работает и без маркера).
        if (map.value(QStringLiteral("prompt")).toString() == legacyTextPromptWithTag())
            map.insert(QStringLiteral("prompt"), QString());
        // Gemini отдаёт имена вида «models/gemini-2.5-flash»: профиль мог
        // сохранить такой id, а chat/completions ждёт короткое имя.
        const QString savedModel = map.value(QStringLiteral("model")).toString();
        const QString cleanModel = aiModelName(savedModel);
        if (cleanModel != savedModel)
            map.insert(QStringLiteral("model"), cleanModel);

        if (map != original) {
            entry = map;
            profilesChanged = true;
        }
    }
    if (profilesChanged)
        setProfiles(QStringLiteral("text.profiles"), profiles,
                    QStringLiteral("migrateTextProfiles.normalize"));

    // activeId пустой (первый запуск или профили потерялись) — берём первый.
    if (value(QStringLiteral("text.activeId"), QString()).toString().isEmpty())
        setValue(QStringLiteral("text.activeId"),
                 profiles.constFirst().toMap().value(QStringLiteral("id")).toString(),
                 QStringLiteral("migrateTextProfiles"));
    if (!migrated)
        setValue(QStringLiteral("text.migrated"), true, QStringLiteral("migrateTextProfiles"));
}

void ConfigStore::migrateImageProfiles()
{
    // Та же честная логика, что у текста: значение есть, но не читается — не
    // пишем ничего; пустой список — пробуем image.profiles.prev. Восстановление
    // выполняется и после флага image.migrated: инцидент с пропажей профилей
    // случился на базе, где миграция уже была выполнена.
    QVariantList profiles;
    if (!loadProfilesForMigration(QStringLiteral("image.profiles"), &profiles))
        return;

    // Профиль изображений — только ИИ-провайдер: tesseract теперь отдельный
    // профиль провайдера категории OCR и в image-профиль не попадает.
    const auto isAiType = [](const QString &type) { return providerTypeServesAi(type); };

    // Профилей нет (ни в ключе, ни в .prev): создаём «Изображения» на первом
    // ИИ-провайдере (или пустом — подключат позже). Остальные поля добирает
    // normalizeImageProfiles(). Раньше это делалось только до флага
    // image.migrated, поэтому потерянный/пустой список оставался пустым.
    if (profiles.isEmpty()) {
        const QVariantList providers =
            value(QStringLiteral("providers.profiles"), QVariantList{}).toList();
        QString providerId;
        for (const QVariant &entry : providers) {
            const QVariantMap map = entry.toMap();
            if (isAiType(map.value(QStringLiteral("type")).toString())) {
                providerId = map.value(QStringLiteral("id")).toString();
                break;
            }
        }
        profiles.append(defaultImageProfile(providerId));
        setProfiles(QStringLiteral("image.profiles"), profiles,
                    QStringLiteral("migrateImageProfiles"));
    }

    if (value(QStringLiteral("image.migrated"), false).toBool())
        return;

    // activeId пустой или указывает на удалённый профиль — берём первый.
    QString activeId = value(QStringLiteral("image.activeId"), QString()).toString();
    bool activeFound = false;
    for (const QVariant &entry : profiles) {
        if (entry.toMap().value(QStringLiteral("id")).toString() == activeId) {
            activeFound = true;
            break;
        }
    }
    if (activeId.isEmpty() || !activeFound)
        setValue(QStringLiteral("image.activeId"),
                 profiles.constFirst().toMap().value(QStringLiteral("id")).toString(),
                 QStringLiteral("migrateImageProfiles"));

    setValue(QStringLiteral("image.migrated"), true,
             QStringLiteral("migrateImageProfiles"));
}

void ConfigStore::normalizeImageProfiles()
{
    // Непрочитанное значение не нормализуем и не перезаписываем: пустой список
    // из ошибки чтения выглядел бы как «профилей нет».
    const ReadResult stored = readRaw(QStringLiteral("image.profiles"));
    if (stored.status == ReadStatus::Error) {
        qWarning().noquote()
            << QStringLiteral("ConfigStore: нормализация image.profiles пропущена: "
                              "значение не читается");
        return;
    }

    const QVariantList loadedProviders =
        value(QStringLiteral("providers.profiles"), QVariantList{}).toList();
    QVariantList profiles = stored.value.toList();

    const auto isAiType = [](const QString &type) { return providerTypeServesAi(type); };
    // Профиль изображений допустим и на MT-провайдере (LibreTranslate/Lingva):
    // тогда vision не используется — Tesseract читает текст, Translator переводит.
    const auto isVisionOrMtType = [&isAiType](const QString &type) {
        return isAiType(type) || type == QLatin1String("libretranslate")
            || type == QLatin1String("lingva");
    };

    // Признаки схемы v3 и раньше: поля старых профилей изображений.
    // Наличие tesseract-провайдера признаком больше не считается — это
    // легальный профиль категории OCR.
    bool needsV4 = false;
    for (const QVariant &entry : profiles) {
        const QVariantMap map = entry.toMap();
        if (map.contains(QStringLiteral("lang")) || map.contains(QStringLiteral("to"))
            || map.contains(QStringLiteral("fallbackProviderId")))
            needsV4 = true;
    }

    // tesseract-профили не удаляем: они живут в providers.profiles как обычные
    // провайдеры (type == "tesseract", категория OCR).
    const QVariantList providers = loadedProviders;

    const auto providerType = [&providers](const QString &id) {
        for (const QVariant &entry : providers) {
            const QVariantMap map = entry.toMap();
            if (map.value(QStringLiteral("id")).toString() == id)
                return map.value(QStringLiteral("type")).toString();
        }
        return QString();
    };
    QString firstAiId;
    for (const QVariant &entry : providers) {
        const QVariantMap map = entry.toMap();
        if (isAiType(map.value(QStringLiteral("type")).toString())) {
            firstAiId = map.value(QStringLiteral("id")).toString();
            break;
        }
    }

    // Миграционные значения из старых профилей: to → image.to,
    // lang → tesseract.languages (только при переходе на v4). Старые ключи
    // tesseract.* — источник одноразового переноса в профиль OCR.
    QString legacyTo;
    QString legacyLang;
    for (const QVariant &entry : profiles) {
        const QVariantMap map = entry.toMap();
        if (legacyTo.isEmpty())
            legacyTo = map.value(QStringLiteral("to")).toString().trimmed().toLower();
        if (legacyLang.isEmpty())
            legacyLang = map.value(QStringLiteral("lang")).toString().trimmed();
    }
    if (needsV4) {
        if (!legacyTo.isEmpty())
            setValue(QStringLiteral("image.to"), legacyTo);
        if (!legacyLang.isEmpty())
            setValue(QStringLiteral("tesseract.languages"), legacyLang);
    }

    // image.defaultPrompt: старые дефолты (OCR и «Read all text…») заменяются
    // дефолтом-переводом: формулировка «прочитай текст» провоцировала
    // транскрипцию вместо перевода (B-02).
    const QString defaultPrompt =
        value(QStringLiteral("image.defaultPrompt"), QString()).toString();
    if (needsV4 || defaultPrompt.isEmpty() || defaultPrompt == legacyImageOcrPrompt()
        || defaultPrompt == legacyImageTranslatePrompt())
        setValue(QStringLiteral("image.defaultPrompt"), builtinImagePrompt());

    // image.defaultFallbackPrompt: обновляем прежние дефолты (без «ровно один
    // раз» и с ним) — новая формулировка «выдай результат только на …» не
    // провоцирует вторую копию, когда язык текста совпадает с целевым.
    const QString fallbackDefaultPrompt =
        value(QStringLiteral("image.defaultFallbackPrompt"), QString()).toString();
    if (fallbackDefaultPrompt.isEmpty() || fallbackDefaultPrompt == legacyImageFallbackPrompt()
        || fallbackDefaultPrompt == legacyImageFallbackPromptWithOnce())
        setValue(QStringLiteral("image.defaultFallbackPrompt"), builtinImageFallbackPrompt());

    // Промпт vision-шага удалённой схемы v6: ключ в БД больше не нужен.
    remove(QStringLiteral("image.defaultOcrPrompt"));
    // Пресеты v3 больше не нужны (ключи появились сегодня, данных пользователя нет).
    remove(QStringLiteral("image.defaultTranslatePrompt"));
    remove(QStringLiteral("image.defaultRewritePrompt"));

    // Legacy-ключи tesseract.*: источник одноразового переноса в профиль
    // провайдера (migrateTesseractProvider). UI их больше не читает.
    if (value(QStringLiteral("tesseract.path"), QString()).toString().trimmed().isEmpty())
        setValue(QStringLiteral("tesseract.path"), QStringLiteral("tesseract"));
    if (value(QStringLiteral("tesseract.languages"), QString()).toString().trimmed().isEmpty())
        setValue(QStringLiteral("tesseract.languages"), defaultTesseractLanguages());
    const int tesseractTimeout = value(QStringLiteral("tesseract.timeout"), 60).toInt();
    if (tesseractTimeout < 5 || tesseractTimeout > 600)
        setValue(QStringLiteral("tesseract.timeout"), qBound(5, tesseractTimeout, 600));

    // Язык результата картинок — глобальный (селектор в главном окне).
    if (value(QStringLiteral("image.to"), QString()).toString().trimmed().isEmpty())
        setValue(QStringLiteral("image.to"), QStringLiteral("ru"));

    QStringList usedIds;
    for (const QVariant &entry : profiles) {
        const QString id = entry.toMap().value(QStringLiteral("id")).toString();
        if (!id.isEmpty())
            usedIds << id;
    }

    bool changed = false;
    for (QVariant &entry : profiles) {
        QVariantMap map = entry.toMap();
        const QVariantMap original = map;

        if (map.value(QStringLiteral("id")).toString().trimmed().isEmpty()) {
            QString id = QStringLiteral("image");
            for (int n = 2; usedIds.contains(id); ++n)
                id = QStringLiteral("image-%1").arg(n);
            map.insert(QStringLiteral("id"), id);
            usedIds << id;
        }
        if (map.value(QStringLiteral("name")).toString().trimmed().isEmpty())
            map.insert(QStringLiteral("name"),
                       QCoreApplication::translate("SettingsWindow", "Изображения"));

        // tesseract/удалённый/не-ИИ провайдер: профиль переключаем на первый ИИ,
        // чтобы он не был мёртвым; prompt/model сохраняем.
        const QString providerId = map.value(QStringLiteral("providerId")).toString();
        const QString type = providerType(providerId);
        if (providerId.isEmpty() || type.isEmpty() || !isVisionOrMtType(type))
            map.insert(QStringLiteral("providerId"), firstAiId);

        if (!map.contains(QStringLiteral("model")))
            map.insert(QStringLiteral("model"), QString());
        // Тот же срез «models/…» у vision-профиля (Gemini).
        const QString savedModel = map.value(QStringLiteral("model")).toString();
        const QString cleanModel = aiModelName(savedModel);
        if (cleanModel != savedModel)
            map.insert(QStringLiteral("model"), cleanModel);
        if (!map.contains(QStringLiteral("prompt")))
            map.insert(QStringLiteral("prompt"), QString());
        if (!map.contains(QStringLiteral("fallbackPrompt")))
            map.insert(QStringLiteral("fallbackPrompt"), QString());
        // Старый дефолт в поле профиля = «не менял»: возвращаем к новому дефолту.
        const QString fallbackProfilePrompt =
            map.value(QStringLiteral("fallbackPrompt")).toString();
        if (fallbackProfilePrompt == legacyImageFallbackPrompt()
            || fallbackProfilePrompt == legacyImageFallbackPromptWithOnce())
            map.insert(QStringLiteral("fallbackPrompt"), QString());
        // То же для vision-промпта: старый «Read all text…» → новый дефолт.
        if (map.value(QStringLiteral("prompt")).toString() == legacyImageTranslatePrompt())
            map.insert(QStringLiteral("prompt"), QString());

        // fallbackMode (v5): старый bool fallbackTesseract → "translate"/"none".
        const QString fallbackMode = map.value(QStringLiteral("fallbackMode")).toString();
        if (fallbackMode != QLatin1String("none") && fallbackMode != QLatin1String("ocr")
            && fallbackMode != QLatin1String("translate")
            && fallbackMode != QLatin1String("forceOcr")
            && fallbackMode != QLatin1String("forceTranslate")) {
            map.insert(QStringLiteral("fallbackMode"),
                       map.value(QStringLiteral("fallbackTesseract"), true).toBool()
                           ? QStringLiteral("translate")
                           : QStringLiteral("none"));
        }
        map.remove(QStringLiteral("fallbackTesseract"));

        if (!map.contains(QStringLiteral("disableReasoning")))
            map.insert(QStringLiteral("disableReasoning"), true);

        // timeout — как у текста: 1..3600, дефолт 120.
        if (!map.contains(QStringLiteral("timeout"))) {
            map.insert(QStringLiteral("timeout"), 120);
        } else {
            const int timeout = map.value(QStringLiteral("timeout")).toInt();
            if (timeout < 1 || timeout > 3600)
                map.insert(QStringLiteral("timeout"), qBound(1, timeout, 3600));
        }

        // temperature — 0..2, дефолт 1.0 (vision; раньше был зашит 0).
        const double temperature = map.value(QStringLiteral("temperature"), 1.0).toDouble();
        map.insert(QStringLiteral("temperature"), qBound(0.0, temperature, 2.0));

        // maxSide — порог уменьшения картинки: 0 (не уменьшать) или 64..8192.
        const int maxSide = map.value(QStringLiteral("maxSide"), 1568).toInt();
        map.insert(QStringLiteral("maxSide"),
                   maxSide <= 0 ? 0 : qBound(64, maxSide, 8192));

        // Поля v3 и раньше больше не нужны — и вообще всё, чего нет в схеме v5
        // (в т.ч. поля удалённой v6).
        const QVariantMap schema =
            defaultImageProfile(map.value(QStringLiteral("providerId")).toString());
        for (const QString &key : map.keys()) {
            if (!schema.contains(key))
                map.remove(key);
        }

        if (map != original) {
            entry = map;
            changed = true;
        }
    }
    if (changed)
        setProfiles(QStringLiteral("image.profiles"), profiles,
                    QStringLiteral("normalizeImageProfiles"));

    // activeId пустой/битый — первый профиль (после ручных правок БД).
    if (!profiles.isEmpty()) {
        QString activeId = value(QStringLiteral("image.activeId"), QString()).toString();
        bool activeFound = false;
        for (const QVariant &entry : profiles) {
            if (entry.toMap().value(QStringLiteral("id")).toString() == activeId) {
                activeFound = true;
                break;
            }
        }
        if (activeId.isEmpty() || !activeFound)
            setValue(QStringLiteral("image.activeId"),
                     profiles.constFirst().toMap().value(QStringLiteral("id")).toString());
    }

    if (value(QStringLiteral("image.schemaVersion"), 0).toInt() != 5)
        setValue(QStringLiteral("image.schemaVersion"), 5);
}

void ConfigStore::migrateTesseractProvider()
{
    if (value(QStringLiteral("tesseract.migrated"), false).toBool())
        return;

    QVariantList profiles =
        value(QStringLiteral("providers.profiles"), QVariantList{}).toList();

    // Профиль уже есть (миграция выполнялась, флаг потерян) — только флаг.
    for (const QVariant &entry : profiles) {
        if (entry.toMap().value(QStringLiteral("type")).toString()
            == QLatin1String("tesseract")) {
            setValue(QStringLiteral("tesseract.migrated"), true);
            return;
        }
    }

    // Старые ключи вкладки Tesseract читаются только здесь: путь — в path,
    // языки tessdata через «+» — в lang, таймаут — в timeout (5..600).
    QString path = value(QStringLiteral("tesseract.path"), QString()).toString().trimmed();
    if (path.isEmpty())
        path = QStringLiteral("tesseract");
    QString lang = value(QStringLiteral("tesseract.languages"), QString()).toString().trimmed();
    if (lang.isEmpty())
        lang = defaultTesseractLanguages();
    const int timeout =
        qBound(5, value(QStringLiteral("tesseract.timeout"), 60).toInt(), 600);

    // id — слаг "tesseract"; занятость профилями и записями keyring учитываем,
    // чтобы не затереть чужой id (суффикс -2, -3, …).
    QStringList taken;
    for (const QVariant &entry : profiles) {
        const QString id = entry.toMap().value(QStringLiteral("id")).toString();
        if (!id.isEmpty())
            taken << id;
    }
    const QVariantList secretIds =
        value(QStringLiteral("providers.secretIds"), QVariantList{}).toList();
    for (const QVariant &entry : secretIds) {
        const QString id = entry.toString();
        if (!id.isEmpty())
            taken << id;
    }
    QString id = QStringLiteral("tesseract");
    for (int n = 2; taken.contains(id); ++n)
        id = QStringLiteral("tesseract-%1").arg(n);

    profiles.append(QVariantMap{
        {QStringLiteral("id"), id},
        {QStringLiteral("name"), QStringLiteral("Tesseract")},
        {QStringLiteral("type"), QStringLiteral("tesseract")},
        {QStringLiteral("url"), QString()},
        {QStringLiteral("timeout"), timeout},
        {QStringLiteral("hasApiKey"), false},
        {QStringLiteral("model"), QString()},
        {QStringLiteral("path"), path},
        {QStringLiteral("voice"), QString()},
        {QStringLiteral("lang"), lang},
    });
    setValue(QStringLiteral("providers.profiles"), profiles);
    setValue(QStringLiteral("tesseract.migrated"), true);
}

void ConfigStore::migrateSttProvider()
{
    // Флаг не нужен: признак выполненной миграции — профиль type=="transcribecpp".
    // Повторный запуск (и базы, где профиль добавили руками) ничего не меняет.
    QVariantList profiles =
        value(QStringLiteral("providers.profiles"), QVariantList{}).toList();
    for (const QVariant &entry : profiles) {
        if (entry.toMap().value(QStringLiteral("type")).toString()
            == QLatin1String("transcribecpp"))
            return;
    }

    // Языки профиля: dictation.lang, если он реально задан (одним кодом),
    // иначе дефолт ru+en. audio.sttProviderId не трогаем: пустой остаётся
    // пустым — активный профиль выбирает fallback (сначала handy).
    QVariantList langs;
    const QString legacyLang =
        value(QStringLiteral("dictation.lang"), QString()).toString().trimmed();
    if (!legacyLang.isEmpty() && legacyLang.compare(QLatin1String("auto"),
                                                    Qt::CaseInsensitive) != 0) {
        const QStringList parts = legacyLang.split(QLatin1Char('+'), Qt::SkipEmptyParts);
        for (const QString &part : parts) {
            const QString code = part.trimmed().toLower();
            if (!code.isEmpty() && !langs.contains(code))
                langs.append(code);
        }
    }
    if (langs.isEmpty())
        langs = defaultSttLanguages();

    // id — "transcribe"; занятость профилями и записями keyring учитываем,
    // чтобы не затереть чужой id (суффикс -2, -3, …).
    QStringList taken;
    for (const QVariant &entry : profiles) {
        const QString id = entry.toMap().value(QStringLiteral("id")).toString();
        if (!id.isEmpty())
            taken << id;
    }
    const QVariantList secretIds =
        value(QStringLiteral("providers.secretIds"), QVariantList{}).toList();
    for (const QVariant &entry : secretIds) {
        const QString id = entry.toString();
        if (!id.isEmpty())
            taken << id;
    }
    QString id = QStringLiteral("transcribe");
    for (int n = 2; taken.contains(id); ++n)
        id = QStringLiteral("transcribe-%1").arg(n);

    profiles.append(defaultSttProviderProfile(id, langs));
    setValue(QStringLiteral("providers.profiles"), profiles);
}

void ConfigStore::migrateSttEngine()
{
    // Флаг отделяет миграцию от осознанного выбора: defaults() записывает
    // audio.sttEngine="builtin" и новым, и старым базам (seedDefaults), так что
    // «ключ отсутствует» признаком не является. Один раз выставляем режим по
    // audio.sttProviderId; дальше пользователь волен переключать его в UI.
    if (value(QStringLiteral("audio.sttEngineMigrated"), false).toBool())
        return;

    QString engine = QStringLiteral("builtin");
    const QVariantList profiles =
        value(QStringLiteral("providers.profiles"), QVariantList{}).toList();
    const QString sttId =
        value(QStringLiteral("audio.sttProviderId"), QString()).toString().trimmed();
    bool explicitExternal = false;
    bool explicitBuiltin = false;
    for (const QVariant &entry : profiles) {
        const QVariantMap map = entry.toMap();
        if (map.value(QStringLiteral("id")).toString() != sttId || sttId.isEmpty())
            break;
        if (providerTypeIsExternalStt(map.value(QStringLiteral("type")).toString()))
            explicitExternal = true;
        else if (map.value(QStringLiteral("type")).toString()
                 == QLatin1String("transcribecpp"))
            explicitBuiltin = true;
        break;
    }

    if (explicitExternal) {
        // Явно выбранный внешний CLI — режим "external".
        engine = QStringLiteral("external");
    } else if (!explicitBuiltin) {
        // Явного выбора нет: старые базы до появления переключателя жили на
        // внешнем CLI (fallback "первый handy"). Если встроенной модели нет, а
        // внешний профиль есть — сохраняем привычное поведение, выставляя
        // режим явно, а не молчаливым fallback внутри builtin.
        bool builtinReady = false;
        bool externalExists = false;
        for (const QVariant &entry : profiles) {
            const QVariantMap map = entry.toMap();
            const QString type = map.value(QStringLiteral("type")).toString();
            if (type == QLatin1String("transcribecpp")) {
                const QString model = map.value(QStringLiteral("model")).toString().trimmed();
                if (!model.isEmpty() && QFileInfo::exists(model))
                    builtinReady = true;
            } else if (providerTypeIsExternalStt(type)) {
                externalExists = true;
            }
        }
        if (!builtinReady && externalExists)
            engine = QStringLiteral("external");
    }
    setValue(QStringLiteral("audio.sttEngine"), engine);
    setValue(QStringLiteral("audio.sttEngineMigrated"), true);
}
