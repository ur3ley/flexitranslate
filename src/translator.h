// SPDX-License-Identifier: GPL-3.0-or-later
// Перевод текста по активному профилю (QML-синглтон Translator).
//
// Один запрос — одно user-сообщение в OpenAI-совместимый /v1/chat/completions
// (Ollama, FastFlowLM, LM Studio, OpenAI и «свой URL»), либо POST /translate
// (LibreTranslate), либо GET /api/v1/auto/{target}/{text} (Lingva).
// API-ключ берётся из Secrets (KWallet) по id провайдера; из QML он не приходит.
//
// translate() возвращает id запроса; результат приходит сигналом finished только
// для этого id. Повторных ответов по одному id не бывает.
#pragma once

#include <QHash>
#include <QMetaObject>
#include <QObject>
#include <QString>

class QNetworkAccessManager;
class QNetworkReply;
class Secrets;
class RequestLog;
class ChatTemplate;

class Translator : public QObject
{
    Q_OBJECT

public:
    explicit Translator(Secrets *secrets, RequestLog *log = nullptr,
                        ChatTemplate *templates = nullptr, QObject *parent = nullptr);
    ~Translator() override;

    // providerId — id профиля провайдера (ключ в Secrets), type — тип провайдера
    // (ollama|fastflowlm|lmstudio|openai|libretranslate|lingva|custom).
    // prompt — уже отрендеренный шаблон (для ИИ); text — исходный текст.
    // Возвращает id запроса (пустым не бывает).
    Q_INVOKABLE QString translate(const QString &providerId, const QString &type,
                                  const QString &url, const QString &model,
                                  const QString &prompt, const QString &text,
                                  const QString &targetCode, bool disableReasoning,
                                  int timeoutSec, double temperature = 0.0,
                                  const QString &systemPrompt = QString());
    Q_INVOKABLE void abort(const QString &requestId);

signals:
    void finished(const QString &requestId, bool ok, const QString &text, const QString &error);

private:
    struct Request {
        QString providerId;
        QString type;
        QString endpoint;    // полный URL запроса
        QString model;
        QString prompt;
        QString text;
        // P-01: часть шаблона до {text} уходит system-сообщением, если модель
        // это поддерживает (иначе пусто — всё в user, как раньше).
        QString systemPrompt;
        QString targetCode;
        bool disableReasoning = false;
        // 0..2; дефолт 0 — как было зашито до появления поля в профиле.
        double temperature = 0.0;
        int timeoutSec = 120;
        // P-07: стоп-последовательности по семейству шаблона (может быть пусто).
        QStringList stop;
        // Время отправки запроса — для записи в диагностический лог (P-13).
        qint64 startedMs = 0;
        QNetworkReply *reply = nullptr;
        QMetaObject::Connection keyConnection;
    };

    void sendRequest(const QString &id);
    void handleReply(const QString &id, QNetworkReply *reply);
    void drop(const QString &id);
    // Асинхронная ошибка без сетевого запроса (URL не задан, тип не тот):
    // сигнал приходит после возврата из translate(), чтобы QML успел запомнить id.
    void failLater(const QString &id, const QString &error);

    Secrets *m_secrets = nullptr;
    RequestLog *m_log = nullptr;
    ChatTemplate *m_templates = nullptr;
    QNetworkAccessManager *m_nam = nullptr;
    QHash<QString, Request> m_requests;
    quint64 m_counter = 0;
};
