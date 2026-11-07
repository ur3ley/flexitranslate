// SPDX-License-Identifier: GPL-3.0-or-later
#include "configstore.h"

#include <QDateTime>
#include <QCoreApplication>
#include <QGuiApplication>
#include <QPalette>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QSqlDatabase>
#include <QSqlError>
#include <QSqlQuery>
#include <QStandardPaths>
#include <QVariant>
#include <QVariantList>

#include <cstdio>

namespace {

// Дефолтный промпт перевода (английский, как на референсе). Исходный язык модель
// определяет сама — в шаблоне только целевой язык и текст.
// Подстановки: {target_lang}, {target_code}, {text}.
QString defaultTextPrompt()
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
        {QStringLiteral("text.defaultPrompt"), defaultTextPrompt()},
        {QStringLiteral("text.migrated"), false},

        // провайдеры
        // Интерфейс читает профили из providers.profiles. Старые ключи
        // providers.<id>.url|timeout оставлены для совместимости чтения.
        // Понятия «активный провайдер» больше нет: выбор модели/провайдера для
        // задач будет в отдельных вкладках (providers.activeId не используется).
        {QStringLiteral("providers.profiles"), QVariantList{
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
         }},
        {QStringLiteral("providers.ollama.url"), QStringLiteral("http://127.0.0.1:11434")},
        {QStringLiteral("providers.ollama.timeout"), 60},
        {QStringLiteral("providers.fastflowlm.url"), QStringLiteral("http://127.0.0.1:8082")},
        {QStringLiteral("providers.fastflowlm.timeout"), 60},
        {QStringLiteral("providers.lmstudio.url"), QStringLiteral("http://127.0.0.1:1234")},
        {QStringLiteral("providers.lmstudio.timeout"), 60},

        // OCR
        {QStringLiteral("ocr.engine"), QStringLiteral("tesseract")},
        {QStringLiteral("ocr.lang"), QStringLiteral("auto")},
        {QStringLiteral("ocr.translate"), true},
        {QStringLiteral("ocr.llmLayout"), true},

        // диктовка
        {QStringLiteral("dictation.engine"), QStringLiteral("whisper.cpp")},
        {QStringLiteral("dictation.model"), QStringLiteral("whisper-large-v3")},
        {QStringLiteral("dictation.lang"), QStringLiteral("ru")},
        {QStringLiteral("dictation.punctuation"), true},
        {QStringLiteral("dictation.insertOnStop"), false},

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

QVariant ConfigStore::decode(const QByteArray &json) const
{
    const auto doc = QJsonDocument::fromJson(json);
    if (!doc.isObject())
        return {};
    return doc.object().value(QStringLiteral("v")).toVariant();
}

QVariant ConfigStore::value(const QString &key, const QVariant &fallback) const
{
    if (!m_ok)
        return fallback;

    QSqlQuery q(QSqlDatabase::database(m_connection, false));
    q.prepare(QStringLiteral("SELECT value FROM settings WHERE key = ?"));
    q.addBindValue(key);
    if (!q.exec() || !q.next())
        return fallback;
    return decode(q.value(0).toByteArray());
}

void ConfigStore::setValue(const QString &key, const QVariant &value)
{
    if (!m_ok || key.isEmpty())
        return;

    QSqlQuery q(QSqlDatabase::database(m_connection, false));
    q.prepare(QStringLiteral(
        "INSERT INTO settings(key, value, updated) VALUES(?, ?, ?) "
        "ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated = excluded.updated"));
    q.addBindValue(key);
    q.addBindValue(QString::fromUtf8(encode(value)));
    q.addBindValue(QDateTime::currentSecsSinceEpoch());
    if (!q.exec()) {
        std::fprintf(stderr, "FlexiTranslate: set %s: %s\n", qPrintable(key),
                     qPrintable(q.lastError().text()));
        return;
    }
    emit changed(key);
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

void ConfigStore::migrateTextProfiles()
{
    // Дефолтный промпт живёт отдельным ключом: кнопка «Сбросить промпт» и новые
    // профили берут его отсюда (seedDefaults добавляет ключ только новым базам).
    QString defaultPrompt = value(QStringLiteral("text.defaultPrompt"), QString()).toString();
    if (defaultPrompt.isEmpty() || defaultPrompt == legacyTextPrompt()) {
        defaultPrompt = defaultTextPrompt();
        setValue(QStringLiteral("text.defaultPrompt"), defaultPrompt);
    }

    const bool migrated = value(QStringLiteral("text.migrated"), false).toBool();
    QVariantList profiles = value(QStringLiteral("text.profiles"), QVariantList{}).toList();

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
            {QStringLiteral("disableReasoning"), true},
            {QStringLiteral("chunkChars"), 6000},
        };
        profiles.append(profile);
        setValue(QStringLiteral("text.profiles"), profiles);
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
        if (!migrated && map.value(QStringLiteral("prompt")).toString().isEmpty())
            map.insert(QStringLiteral("prompt"), defaultPrompt);
        if (map.value(QStringLiteral("prompt")).toString() == legacyTextPrompt())
            map.insert(QStringLiteral("prompt"), defaultPrompt);

        if (map != original) {
            entry = map;
            profilesChanged = true;
        }
    }
    if (profilesChanged)
        setValue(QStringLiteral("text.profiles"), profiles);

    // activeId пустой (первый запуск или профили потерялись) — берём первый.
    if (value(QStringLiteral("text.activeId"), QString()).toString().isEmpty())
        setValue(QStringLiteral("text.activeId"),
                 profiles.constFirst().toMap().value(QStringLiteral("id")).toString());
    if (!migrated)
        setValue(QStringLiteral("text.migrated"), true);
}
