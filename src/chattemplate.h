// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QHash>
#include <QObject>
#include <QSet>
#include <QString>
#include <QVariantMap>

class QNetworkAccessManager;
class RequestLog;

// Что удалось узнать о chat template выбранной модели (P-02). Нужно, чтобы
// решить, можно ли отправлять system-сообщение (P-01), а не угадывать по имени.
struct ChatTemplateInfo
{
    QString family;              // qwen | gemma | llama | deepseek | mistral | phi | unknown
    bool supportsSystem = false; // принимает ли модель роль system
    QString source;              // renderer | template | heuristic | unavailable
    QString detail;              // renderer/движок или фрагмент шаблона — для лога
    bool known = false;          // false — ещё не определяли

    QVariantMap toMap() const;
};

// Определение chat template по HTTP: Ollama POST /api/show (`template`,
// `renderer`, `parser`), llama.cpp GET /props (`chat_template`), vLLM
// GET /tokenizer_info. Для облачных провайдеров и LM Studio запросов не делаем —
// только эвристика по имени модели. Результат кэшируется в памяти по
// providerId+model.
class ChatTemplate : public QObject
{
    Q_OBJECT

public:
    explicit ChatTemplate(RequestLog *log = nullptr, QObject *parent = nullptr);

    // Асинхронно; повторный вызов для той же пары берёт кэш.
    Q_INVOKABLE void detect(const QString &providerId, const QString &type,
                            const QString &url, const QString &model);
    Q_INVOKABLE QVariantMap info(const QString &providerId, const QString &model) const;

    ChatTemplateInfo cached(const QString &providerId, const QString &model) const;

signals:
    void detected(const QString &providerId, const QString &model);

private:
    void store(const QString &providerId, const QString &model, const ChatTemplateInfo &info,
               const QString &endpoint);
    void parseOllama(const QByteArray &body, const QString &providerId, const QString &model,
                     const QString &endpoint);
    void parseLlamaCpp(const QByteArray &body, const QString &providerId, const QString &model,
                       const QString &endpoint);

    RequestLog *m_log = nullptr;
    QNetworkAccessManager *m_nam = nullptr;
    QHash<QString, ChatTemplateInfo> m_cache;
    // Запросы в полёте: повторный detect не должен плодить одинаковые запросы.
    QSet<QString> m_pending;
};
