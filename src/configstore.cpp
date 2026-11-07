// SPDX-License-Identifier: GPL-3.0-or-later
#include "configstore.h"

#include <QDateTime>
#include <QGuiApplication>
#include <QPalette>
#include <QDir>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QSqlDatabase>
#include <QSqlError>
#include <QSqlQuery>
#include <QStandardPaths>
#include <QVariant>

#include <cstdio>

namespace {

QString makeDbPath()
{
    // Явно: ~/.local/share/flexitranslate/ — без org/app-вложенности Qt.
    const QString dataDir = QDir(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation))
                                .filePath(QStringLiteral("flexitranslate"));
    QDir().mkpath(dataDir);
    return QDir(dataDir).filePath(QStringLiteral("flexitranslate.db"));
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

        // перевод
        {QStringLiteral("translate.provider"), QStringLiteral("ollama")},
        {QStringLiteral("translate.model"), QStringLiteral("gemma3:4b")},
        {QStringLiteral("translate.from"), QStringLiteral("auto")},
        {QStringLiteral("translate.to"), QStringLiteral("ru")},
        {QStringLiteral("translate.autoTranslate"), true},
        {QStringLiteral("translate.maxChars"), 5000},

        // провайдеры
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
