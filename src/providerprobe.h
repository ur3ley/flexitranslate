// SPDX-License-Identifier: GPL-3.0-or-later
// Проверка доступности провайдеров для окна настроек (QML-синглтон Providers).
// Сетевые типы опрашиваются короткими GET-запросами, локальные (TTS/STT) —
// поиском исполняемого файла в PATH. Результат приходит сигналом finished();
// повторный probe для того же id отменяет предыдущий запрос.
// API-ключ проверка берёт из keyring самостоятельно (Secrets), из QML он не приходит.
#pragma once

#include <QHash>
#include <QMetaObject>
#include <QObject>
#include <QString>
#include <QStringList>

class QNetworkAccessManager;
class QNetworkReply;
class Secrets;

class ProviderProbe : public QObject
{
    Q_OBJECT

public:
    explicit ProviderProbe(Secrets *secrets, QObject *parent = nullptr);
    ~ProviderProbe() override;

    // id — ключ профиля в QML-мапе статусов; timeoutSec зажимается в 2..10 с.
    // Ключ для Authorization: Bearer (?api_key= у LibreTranslate) берётся из
    // Secrets по id профиля.
    Q_INVOKABLE void probe(const QString &id, const QString &type, const QString &url,
                           const QString &path, int timeoutSec = 5);
    Q_INVOKABLE void abort(const QString &id);
    Q_INVOKABLE void clear();

signals:
    void started(const QString &id);
    // items — модели (ИИ), коды языков (перевод) или найденный путь (TTS/STT).
    void finished(const QString &id, bool online, const QStringList &items, const QString &error);

private:
    void dropReply(const QString &id);
    void cancelKeyWait(const QString &id);
    void sendRequest(const QString &id, const QString &type, const QString &endpoint,
                     const QString &apiKey, int timeoutSec, int generation);
    QString resolveExecutable(const QString &name) const;

    Secrets *m_secrets = nullptr;
    QNetworkAccessManager *m_nam = nullptr;
    QHash<QString, QNetworkReply *> m_replies;
    // Ожидание ключа из keyring: id → соединение с Secrets::loaded.
    QHash<QString, QMetaObject::Connection> m_keyWaiters;
    // Поколение запроса: ответы отменённых/устаревших проверок игнорируются.
    QHash<QString, int> m_generation;
};
