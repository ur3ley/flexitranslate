// SPDX-License-Identifier: GPL-3.0-or-later
#include "requestlog.h"

#include "configstore.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QStandardPaths>
#include <QStringList>

namespace {

// Одна запись — не больше 4000 символов промпта/ответа: лог диагностический,
// а не архив переводов. Плюс держим строку файла короче 10 000 символов —
// иначе редакторы (например Kate) открывают файл только для чтения.
constexpr int kMaxPayloadChars = 4000;
// Ротация: файл больше 2 МБ переименовывается в *.1 (старый *.1 затирается).
constexpr qint64 kMaxFileBytes = 2 * 1024 * 1024;

const char *levelName(int level)
{
    switch (level) {
    case RequestLog::Error:
        return "ERROR";
    case RequestLog::Warn:
        return "WARN";
    case RequestLog::Info:
        return "INFO";
    default:
        return "DEBUG";
    }
}

QString clamped(const QString &text)
{
    if (text.size() <= kMaxPayloadChars)
        return text;
    return text.left(kMaxPayloadChars) + QStringLiteral("… [обрезано]");
}

// Порядок полей в просмотре: сначала то, что нужно для диагноза.
const char *displayKeys[] = {"status", "ms", "endpoint", "model", "type",
                             "temperature", "reasoning", "image_bytes", "max_side",
                             "engine", "executable", "languages", "mode", "exit", "chars",
                             "error", "note", "prompt", "response"};

// Достаёт JSON-объекты из файла: записи пишутся «красиво» (по строке на поле),
// поэтому читать построчно нельзя. Старый компактный формат (объект = строка)
// разбирается тем же кодом — это просто поток объектов подряд.
QList<QJsonObject> parseEntries(const QByteArray &data)
{
    QList<QJsonObject> entries;
    int depth = 0;
    bool inString = false;
    bool escaped = false;
    int start = -1;
    for (int i = 0; i < data.size(); ++i) {
        const char ch = data.at(i);
        if (inString) {
            if (escaped) {
                escaped = false;
            } else if (ch == '\\') {
                escaped = true;
            } else if (ch == '"') {
                inString = false;
            }
            continue;
        }
        if (ch == '"') {
            inString = true;
        } else if (ch == '{') {
            if (depth == 0)
                start = i;
            ++depth;
        } else if (ch == '}') {
            if (depth > 0)
                --depth;
            if (depth == 0 && start >= 0) {
                const QJsonDocument doc =
                    QJsonDocument::fromJson(data.mid(start, i - start + 1));
                if (doc.isObject())
                    entries.append(doc.object());
                start = -1;
            }
        }
    }
    return entries;
}

} // namespace

RequestLog::RequestLog(ConfigStore *config, QObject *parent)
    : QObject(parent)
    , m_config(config)
{
}

bool RequestLog::enabled() const
{
    return m_config != nullptr
        && m_config->value(QStringLiteral("logging.enabled"), false).toBool();
}

void RequestLog::setEnabled(bool on)
{
    if (m_config != nullptr)
        m_config->setValue(QStringLiteral("logging.enabled"), on);
}

int RequestLog::level() const
{
    const int value = m_config != nullptr
                          ? m_config->value(QStringLiteral("logging.level"), int(Info)).toInt()
                          : int(Info);
    return qBound(int(Error), value, int(Debug));
}

void RequestLog::setLevel(int value)
{
    if (m_config != nullptr)
        m_config->setValue(QStringLiteral("logging.level"),
                           qBound(int(Error), value, int(Debug)));
}

QString RequestLog::directory() const
{
    const QString base =
        QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
    return QDir(base).filePath(QStringLiteral("flexitranslate"));
}

QString RequestLog::path() const
{
    return QDir(directory()).filePath(QStringLiteral("ai-requests.log"));
}

qint64 RequestLog::sizeBytes() const
{
    return QFileInfo(path()).size();
}

void RequestLog::clear()
{
    QFile::remove(path());
    QFile::remove(path() + QStringLiteral(".1"));
}

void RequestLog::add(int level, const QString &kind, const QJsonObject &fields,
                     const QString &prompt, const QString &response)
{
    if (!enabled() || level > this->level())
        return;

    QJsonObject entry = fields;
    entry.insert(QStringLiteral("ts"),
                 QDateTime::currentDateTime().toString(Qt::ISODate));
    entry.insert(QStringLiteral("level"), QString::fromLatin1(levelName(level)));
    entry.insert(QStringLiteral("levelNum"), level);
    entry.insert(QStringLiteral("kind"), kind);
    // Промпт и ответ попадают в файл только на уровне «Отладка» (иначе это
    // архив пользовательских текстов, а не диагностика).
    if (this->level() >= Debug) {
        if (!prompt.isEmpty())
            entry.insert(QStringLiteral("prompt"), clamped(prompt));
        if (!response.isEmpty())
            entry.insert(QStringLiteral("response"), clamped(response));
    }

    QDir().mkpath(directory());
    if (sizeBytes() > kMaxFileBytes) {
        QFile::remove(path() + QStringLiteral(".1"));
        QFile::rename(path(), path() + QStringLiteral(".1"));
    }

    QFile file(path());
    if (!file.open(QIODevice::WriteOnly | QIODevice::Append))
        return;
    file.write(QJsonDocument(entry).toJson(QJsonDocument::Indented));
    file.write("\n");
}

QString RequestLog::recent(int maxLevel, int maxEntries) const
{
    QFile file(path());
    if (!file.open(QIODevice::ReadOnly))
        return QString();

    QStringList entries;
    for (const QJsonObject &entry : parseEntries(file.readAll())) {
        const int levelNum = entry.value(QStringLiteral("levelNum")).toInt();
        if (levelNum > maxLevel)
            continue;

        const QDateTime stamp =
            QDateTime::fromString(entry.value(QStringLiteral("ts")).toString(), Qt::ISODate);
        QString head = stamp.isValid() ? stamp.toString(QStringLiteral("dd.MM HH:mm:ss"))
                                       : QStringLiteral("--:--:--");
        head += QStringLiteral("  ") + entry.value(QStringLiteral("level")).toString();
        head += QStringLiteral("  ") + entry.value(QStringLiteral("kind")).toString();
        if (entry.contains(QStringLiteral("model")))
            head += QStringLiteral("  ") + entry.value(QStringLiteral("model")).toString();

        QStringList block{head};
        for (const char *key : displayKeys) {
            const QString name = QString::fromLatin1(key);
            if (name == QLatin1String("model") || !entry.contains(name))
                continue;
            // Промпт и ответ — только в режиме просмотра «Всё (с отладкой)»:
            // фильтр «Без отладки» и строже показывает метрики, без текстов.
            if ((name == QLatin1String("prompt") || name == QLatin1String("response"))
                && maxLevel < Debug) {
                continue;
            }
            const QJsonValue value = entry.value(name);
            QString display;
            if (value.isString()) {
                display = value.toString();
                display.replace(QLatin1Char('\n'), QLatin1Char(' '));
                // Промпт и ответ в просмотре нужны целиком для диагноза,
                // метрики — коротко.
                const int limit = (name == QLatin1String("prompt")
                                   || name == QLatin1String("response"))
                                      ? 800
                                      : 160;
                if (display.size() > limit)
                    display = display.left(limit) + QStringLiteral("…");
            } else if (value.isBool()) {
                display = value.toBool() ? QStringLiteral("да") : QStringLiteral("нет");
            } else if (value.isDouble()) {
                display = QString::number(value.toDouble());
            } else {
                continue;
            }
            block << QStringLiteral("    %1: %2").arg(name, display);
        }
        entries << block.join(QLatin1Char('\n'));
    }

    const int first = qMax(0, entries.size() - qMax(1, maxEntries));
    return entries.mid(first).join(QStringLiteral("\n\n"));
}
