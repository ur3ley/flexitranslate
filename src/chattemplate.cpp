// SPDX-License-Identifier: GPL-3.0-or-later
#include "chattemplate.h"

#include "aimodel.h"
#include "requestlog.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QUrl>

namespace {

QString cacheKey(const QString &providerId, const QString &model)
{
    return providerId + QLatin1Char('|') + model;
}

bool isLocalUrl(const QString &url)
{
    const QString host = QUrl(url).host().toLower();
    return host == QLatin1String("localhost") || host == QLatin1String("127.0.0.1")
        || host == QLatin1String("::1") || host.endsWith(QLatin1String(".local"));
}

// Семейство по имени модели/рендерера: «qwen3.8», «gemma4-small», «llama3.1».
QString familyFromName(const QString &name)
{
    const QString lower = name.toLower();
    if (lower.contains(QLatin1String("qwen")))
        return QStringLiteral("qwen");
    if (lower.contains(QLatin1String("gemma")))
        return QStringLiteral("gemma");
    if (lower.contains(QLatin1String("deepseek")))
        return QStringLiteral("deepseek");
    if (lower.contains(QLatin1String("llama")))
        return QStringLiteral("llama");
    if (lower.contains(QLatin1String("mistral")) || lower.contains(QLatin1String("mixtral")))
        return QStringLiteral("mistral");
    if (lower.contains(QLatin1String("phi")))
        return QStringLiteral("phi");
    if (lower.contains(QLatin1String("nullguard")))
        return QStringLiteral("gemma");
    return QStringLiteral("unknown");
}

// Классификация по тексту шаблона. Gemma system-роль либо запрещает
// (raise_exception), либо склеивает с первым user-тёрном — считаем, что не
// поддерживает. Остальные семейства с явной ролью system — поддерживают.
ChatTemplateInfo classify(const QString &familyHint, const QString &templateText,
                          const QString &source, const QString &detail)
{
    ChatTemplateInfo info;
    info.family = familyHint.isEmpty() ? QStringLiteral("unknown") : familyHint;
    info.source = source;
    info.detail = detail.left(400);
    info.known = true;

    const QString lowerTemplate = templateText.toLower();
    if (lowerTemplate.contains(QLatin1String("system role not supported"))) {
        info.family = QStringLiteral("gemma");
        info.supportsSystem = false;
        return info;
    }
    if (info.family == QLatin1String("gemma")) {
        info.supportsSystem = false;
        return info;
    }
    const bool explicitSystem = lowerTemplate.contains(QLatin1String(".system"))
        || lowerTemplate.contains(QLatin1String("role \"system\""))
        || lowerTemplate.contains(QLatin1String("'system'"))
        || lowerTemplate.contains(QLatin1String("\"system\""));
    if (explicitSystem) {
        info.supportsSystem = true;
        return info;
    }
    // Нет текста шаблона (Ollama отдал renderer/parser): решаем по семейству.
    static const char *systemFamilies[] = {"qwen", "llama", "deepseek", "mistral", "phi"};
    for (const char *family : systemFamilies) {
        if (info.family == QLatin1String(family)) {
            info.supportsSystem = true;
            return info;
        }
    }
    info.supportsSystem = false;
    return info;
}

} // namespace

QVariantMap ChatTemplateInfo::toMap() const
{
    return QVariantMap{
        {QStringLiteral("family"), family},
        {QStringLiteral("supportsSystem"), supportsSystem},
        {QStringLiteral("source"), source},
        {QStringLiteral("detail"), detail},
        {QStringLiteral("known"), known},
    };
}

ChatTemplate::ChatTemplate(RequestLog *log, QObject *parent)
    : QObject(parent)
    , m_log(log)
    , m_nam(new QNetworkAccessManager(this))
{
}

ChatTemplateInfo ChatTemplate::cached(const QString &providerId, const QString &model) const
{
    return m_cache.value(cacheKey(providerId, model));
}

QVariantMap ChatTemplate::info(const QString &providerId, const QString &model) const
{
    return cached(providerId, model).toMap();
}

void ChatTemplate::store(const QString &providerId, const QString &model,
                         const ChatTemplateInfo &info, const QString &endpoint)
{
    m_cache.insert(cacheKey(providerId, model), info);
    m_pending.remove(cacheKey(providerId, model));
    if (m_log != nullptr) {
        QJsonObject fields;
        fields.insert(QStringLiteral("type"), info.source);
        fields.insert(QStringLiteral("model"), model);
        fields.insert(QStringLiteral("family"), info.family);
        fields.insert(QStringLiteral("system"), info.supportsSystem);
        fields.insert(QStringLiteral("endpoint"), endpoint);
        if (!info.detail.isEmpty())
            fields.insert(QStringLiteral("note"), info.detail);
        m_log->add(int(RequestLog::Info), QStringLiteral("template"), fields);
    }
    emit detected(providerId, model);
}

void ChatTemplate::detect(const QString &providerId, const QString &type, const QString &url,
                          const QString &model)
{
    if (model.trimmed().isEmpty())
        return;

    const QString key = cacheKey(providerId, model);
    if (m_cache.contains(key) || m_pending.contains(key))
        return; // уже определили или запрос в полёте
    m_pending.insert(key);

    const QString nameFamily = familyFromName(model);

    // Ollama: /api/show отдаёт template (старые модели) или renderer/parser.
    if (type == QLatin1String("ollama")) {
        QNetworkRequest request{QUrl(ollamaRoot(url) + QStringLiteral("/api/show"))};
        request.setHeader(QNetworkRequest::ContentTypeHeader,
                          QStringLiteral("application/json"));
        request.setTransferTimeout(8000);
        QJsonObject body{{QStringLiteral("model"), model}};
        QNetworkReply *reply =
            m_nam->post(request, QJsonDocument(body).toJson(QJsonDocument::Compact));
        connect(reply, &QNetworkReply::finished, this, [this, reply, providerId, model, url]() {
            const QByteArray payload = reply->readAll();
            const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            reply->deleteLater();
            if (status >= 200 && status < 300)
                parseOllama(payload, providerId, model, ollamaRoot(url) + QStringLiteral("/api/show"));
            else
                store(providerId, model,
                      classify(familyFromName(model), QString(), QStringLiteral("unavailable"),
                               QStringLiteral("HTTP %1").arg(status)),
                      ollamaRoot(url) + QStringLiteral("/api/show"));
        });
        return;
    }

    // llama.cpp / vLLM: спрашиваем только локальные серверы, облака не трогаем.
    if ((type == QLatin1String("openai") || type == QLatin1String("custom"))
        && isLocalUrl(url)) {
        static const QLatin1String tails[] = {QLatin1String("/chat/completions"),
                                              QLatin1String("/v1")};
        const QString root = strippedUrlTails(url, tails, int(std::size(tails)));
        QNetworkRequest request{QUrl(root + QStringLiteral("/props"))};
        request.setTransferTimeout(6000);
        QNetworkReply *reply = m_nam->get(request);
        connect(reply, &QNetworkReply::finished, this, [this, reply, providerId, model, root]() {
            const QByteArray payload = reply->readAll();
            const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            reply->deleteLater();
            if (status >= 200 && status < 300) {
                parseLlamaCpp(payload, providerId, model, root + QStringLiteral("/props"));
                return;
            }
            // Не llama.cpp — пробуем vLLM.
            QNetworkRequest vllm{QUrl(root + QStringLiteral("/tokenizer_info"))};
            vllm.setTransferTimeout(6000);
            QNetworkReply *second = m_nam->get(vllm);
            connect(second, &QNetworkReply::finished, this,
                    [this, second, providerId, model, root]() {
                        const QByteArray body = second->readAll();
                        const int code =
                            second->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
                        second->deleteLater();
                        if (code >= 200 && code < 300) {
                            parseLlamaCpp(body, providerId, model,
                                          root + QStringLiteral("/tokenizer_info"));
                            return;
                        }
                        store(providerId, model,
                              classify(familyFromName(model), QString(),
                                       QStringLiteral("heuristic"),
                                       QStringLiteral("шаблон недоступен")),
                              root + QStringLiteral("/tokenizer_info"));
                    });
        });
        return;
    }

    // LM Studio, FastFlowLM, Gemini, облачные OpenAI-совместимые: только имя.
    store(providerId, model,
          classify(nameFamily, QString(), QStringLiteral("heuristic"),
                   QStringLiteral("по имени модели")),
          QString());
}

void ChatTemplate::parseOllama(const QByteArray &body, const QString &providerId,
                               const QString &model, const QString &endpoint)
{
    const QJsonObject object = QJsonDocument::fromJson(body).object();
    const QString renderer = object.value(QStringLiteral("renderer")).toString();
    const QString templateText = object.value(QStringLiteral("template")).toString();
    const QString family = familyFromName(renderer.isEmpty() ? model : renderer);
    store(providerId, model,
          classify(family, templateText,
                   renderer.isEmpty() ? QStringLiteral("template") : QStringLiteral("renderer"),
                   renderer.isEmpty() ? templateText : renderer),
          endpoint);
}

void ChatTemplate::parseLlamaCpp(const QByteArray &body, const QString &providerId,
                                 const QString &model, const QString &endpoint)
{
    const QJsonObject object = QJsonDocument::fromJson(body).object();
    const QString chatTemplate = object.value(QStringLiteral("chat_template")).toString();
    store(providerId, model,
          classify(familyFromName(model), chatTemplate,
                   chatTemplate.isEmpty() ? QStringLiteral("heuristic")
                                          : QStringLiteral("template"),
                   chatTemplate),
          endpoint);
}
