// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QJsonObject>
#include <QObject>
#include <QString>
#include <QVariantList>

class ConfigStore;

// Диагностический лог запросов к моделям (P-13). Пишется в файл в каталоге
// данных, уровни как в обычных логах: ERROR, WARN, INFO, DEBUG. Уровень записи
// настраивается (по умолчанию INFO), включается отдельным переключателем —
// в DEBUG попадают промпт и ответ, то есть тексты пользователя.
class RequestLog : public QObject
{
    Q_OBJECT

public:
    // Error — запрос не удался, Warn — удался с оговоркой, Info — обычный
    // успешный запрос, Debug — плюс промпт и сырой ответ. Порядок важен:
    // чем больше значение, тем подробнее запись.
    enum Level { Error = 0, Warn = 1, Info = 2, Debug = 3 };
    Q_ENUM(Level)

    explicit RequestLog(ConfigStore *config, QObject *parent = nullptr);

    Q_INVOKABLE bool enabled() const;
    Q_INVOKABLE void setEnabled(bool on);
    // Минимальный уровень, который попадает в файл (0..3).
    Q_INVOKABLE int level() const;
    Q_INVOKABLE void setLevel(int value);

    Q_INVOKABLE QString path() const;
    Q_INVOKABLE QString directory() const;
    Q_INVOKABLE qint64 sizeBytes() const;
    // Последние записи с уровнем не подробнее maxLevel (Error=0 … Debug=3),
    // в виде человекочитаемого текста для окна настроек.
    Q_INVOKABLE QString recent(int maxLevel = 3, int maxEntries = 200) const;
    // То же для UI: список записей с полями и «тоном» для подсветки
    // (error — красный, warn — жёлтый, detail — приглушённый, normal).
    Q_INVOKABLE QVariantList recentEntries(int maxLevel = 3, int maxEntries = 200) const;
    Q_INVOKABLE void copyRecent(int maxLevel = 3, int maxEntries = 200) const;
    Q_INVOKABLE void clear();

    // Одна запись. prompt/response сохраняются только при уровне Debug:
    // иначе в логе остаются лишь метрики запроса.
    void add(int level, const QString &kind, const QJsonObject &fields,
             const QString &prompt = QString(), const QString &response = QString());

private:
    ConfigStore *m_config = nullptr;
};
