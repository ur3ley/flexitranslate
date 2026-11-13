// SPDX-License-Identifier: GPL-3.0-or-later
#include "translator.h"

#include "aimodel.h"
#include "chattemplate.h"
#include "requestlog.h"
#include "secrets.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QJsonValue>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QTimer>
#include <QUrl>

namespace {

// Хвостовой «/» мешает склейке с путём endpoint'а.
QString normalizeUrl(const QString &url)
{
    QString u = url.trimmed();
    while (u.endsWith(QLatin1Char('/')))
        u.chop(1);
    return u;
}

// TTS/STT/OCR переводом текста не занимаются — ошибка без запроса.
bool isNonTranslatingType(const QString &type)
{
    return type == QLatin1String("piper") || type == QLatin1String("edge-tts")
        || type == QLatin1String("whispercpp") || type == QLatin1String("tesseract");
}

// Коды языков MT-провайдеров отличаются от таблицы языков в UI (она собрана
// под TranslateGemma): у LibreTranslate варианты китайского — zh-Hans/zh-Hant,
// у Lingva (Google) — zh-CN/zh-TW. Канонизация — до запроса: регистр варианта
// важен и в JSON-поле target, и в URL Lingva. На вход — код в нижнем регистре.
QString mtTargetCode(const QString &type, const QString &lowerCode)
{
    if (type == QLatin1String("libretranslate")) {
        if (lowerCode == QLatin1String("zh") || lowerCode == QLatin1String("zh-hans")
            || lowerCode == QLatin1String("zh-cn") || lowerCode == QLatin1String("zh-sg"))
            return QStringLiteral("zh-Hans");
        if (lowerCode == QLatin1String("zt") || lowerCode == QLatin1String("zh-hant")
            || lowerCode == QLatin1String("zh-tw") || lowerCode == QLatin1String("zh-hk"))
            return QStringLiteral("zh-Hant");
        if (lowerCode == QLatin1String("no") || lowerCode == QLatin1String("nb")
            || lowerCode == QLatin1String("nn"))
            return QStringLiteral("nb");
        if (lowerCode == QLatin1String("fil") || lowerCode == QLatin1String("fil-ph")
            || lowerCode == QLatin1String("tl"))
            return QStringLiteral("tl");
        if (lowerCode == QLatin1String("pt-br"))
            return QStringLiteral("pt-BR");
        return lowerCode;
    }
    if (type == QLatin1String("lingva")) {
        if (lowerCode == QLatin1String("zh") || lowerCode == QLatin1String("zh-hans")
            || lowerCode == QLatin1String("zh-cn") || lowerCode == QLatin1String("zh-sg"))
            return QStringLiteral("zh-CN");
        if (lowerCode == QLatin1String("zt") || lowerCode == QLatin1String("zh-hant")
            || lowerCode == QLatin1String("zh-tw") || lowerCode == QLatin1String("zh-hk"))
            return QStringLiteral("zh-TW");
        if (lowerCode == QLatin1String("fil") || lowerCode == QLatin1String("fil-ph")
            || lowerCode == QLatin1String("tl"))
            return QStringLiteral("tl");
        if (lowerCode == QLatin1String("no") || lowerCode == QLatin1String("nb"))
            return QStringLiteral("no");
        return lowerCode;
    }
    return lowerCode;
}

// Текст ошибки из тела ответа: {"error":{"message":…}}, {"error":"…"},
// {"message":…}. Пусто — если структура не та.
QString errorFromJson(const QJsonDocument &doc)
{
    if (!doc.isObject())
        return {};
    const QJsonObject object = doc.object();
    const QJsonValue error = object.value(QLatin1String("error"));
    if (error.isObject()) {
        const QString message =
            error.toObject().value(QLatin1String("message")).toString().trimmed();
        if (!message.isEmpty())
            return message;
    } else if (error.isString()) {
        const QString message = error.toString().trimmed();
        if (!message.isEmpty())
            return message;
    }
    const QString message = object.value(QLatin1String("message")).toString().trimmed();
    return message;
}

} // namespace

Translator::Translator(Secrets *secrets, RequestLog *log, ChatTemplate *templates,
                       QObject *parent)
    : QObject(parent)
    , m_secrets(secrets)
    , m_log(log)
    , m_templates(templates)
    , m_nam(new QNetworkAccessManager(this))
{
}

Translator::~Translator()
{
    const auto ids = m_requests.keys();
    for (const QString &id : ids)
        drop(id);
}

QString Translator::translate(const QString &providerId, const QString &type,
                              const QString &url, const QString &model,
                              const QString &prompt, const QString &text,
                              const QString &targetCode, bool disableReasoning,
                              int timeoutSec, double temperature,
                              const QString &systemPrompt)
{
    const QString id = QStringLiteral("t%1").arg(++m_counter);

    if (isNonTranslatingType(type)) {
        failLater(id, QCoreApplication::translate("Translator", "этот провайдер не переводит текст"));
        return id;
    }

    const QString base = normalizeUrl(url);
    if (base.isEmpty()) {
        failLater(id, QCoreApplication::translate("Translator", "URL не задан"));
        return id;
    }

    Request request;
    request.providerId = providerId;
    request.type = type;
    // Профиль мог быть сохранён с именем ресурса «models/…» (Gemini).
    request.model = aiModelName(model);
    request.prompt = prompt;
    request.text = text;
    request.systemPrompt = systemPrompt.trimmed();
    // P-07: стоп-последовательности по семейству шаблона (детект — ChatTemplate).
    if (m_templates != nullptr) {
        const ChatTemplateInfo info = m_templates->cached(providerId, request.model);
        request.stop = aiStopSequences(info.family);
    }
    request.targetCode = targetCode.trimmed().toLower();
    // MT-провайдер без целевого языка работать не может: раньше молча
    // подставлялся «en» и пользователь получал не тот язык (B-05).
    // Для ИИ целевой язык приходит в тексте промпта, поэтому пусто — норма.
    if (request.targetCode.isEmpty()
        && (type == QLatin1String("libretranslate") || type == QLatin1String("lingva"))) {
        failLater(id, QCoreApplication::translate("Translator", "не выбран язык перевода"));
        return id;
    }
    // MT-провайдеры: свои коды языков (см. mtTargetCode) — канонизируются
    // до формирования endpoint'а, чтобы регистр варианта попал и в URL.
    if (type == QLatin1String("libretranslate") || type == QLatin1String("lingva"))
        request.targetCode = mtTargetCode(type, request.targetCode);
    request.disableReasoning = disableReasoning;
    request.temperature = qBound(0.0, temperature, 2.0);
    // Как у crow-translate и в форме профиля: 1..3600 секунд.
    request.timeoutSec = qBound(1, timeoutSec, 3600);

    if (type == QLatin1String("libretranslate")) {
        // Пользователи копируют URL вместе с /translate — второй дал бы 404.
        QString root = base;
        if (root.endsWith(QLatin1String("/translate"), Qt::CaseInsensitive))
            root.chop(10);
        request.endpoint = root + QStringLiteral("/translate");
    } else if (type == QLatin1String("lingva")) {
        QString root = base;
        if (root.endsWith(QLatin1String("/api"), Qt::CaseInsensitive))
            root.chop(4);
        request.endpoint = root + QStringLiteral("/api/v1/auto/")
                           + QString::fromLatin1(QUrl::toPercentEncoding(request.targetCode))
                           + QLatin1Char('/')
                           + QString::fromLatin1(QUrl::toPercentEncoding(text));
    } else {
        request.endpoint = aiChatEndpoint(type, base);
    }

    m_requests.insert(id, request);

    // Ключ живёт в keyring: из кэша сразу, иначе — load() и продолжение по
    // сигналу loaded. Устаревший/отменённый запрос отсекается по наличию id.
    if (providerId.isEmpty() || !m_secrets || m_secrets->isLoaded(providerId)) {
        sendRequest(id);
        return id;
    }

    const QMetaObject::Connection connection =
        connect(m_secrets, &Secrets::loaded, this,
                [this, id, providerId](const QString &secretId, bool ok, const QString &error) {
                    if (secretId != providerId || !m_requests.contains(id))
                        return;
                    if (!ok) {
                        // Keyring недоступен — пробуем без ключа, не падаем.
                        qWarning("FlexiTranslate: ключ провайдера недоступен: %s",
                                 qPrintable(error));
                    }
                    disconnect(m_requests.value(id).keyConnection);
                    m_requests[id].keyConnection = {};
                    sendRequest(id);
                });
    m_requests[id].keyConnection = connection;
    m_secrets->load(providerId);
    return id;
}

void Translator::sendRequest(const QString &id)
{
    const auto it = m_requests.find(id);
    if (it == m_requests.end())
        return;

    Request &request = *it;
    const QString key = m_secrets ? m_secrets->cached(request.providerId).trimmed() : QString();
    request.startedMs = QDateTime::currentMSecsSinceEpoch();

    QNetworkRequest networkRequest{QUrl(request.endpoint)};
    networkRequest.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("FlexiTranslate/0.1"));
    networkRequest.setTransferTimeout(request.timeoutSec * 1000);

    QNetworkReply *reply = nullptr;
    if (request.type == QLatin1String("libretranslate")) {
        QJsonObject body;
        body.insert(QStringLiteral("q"), request.text);
        body.insert(QStringLiteral("source"), QStringLiteral("auto"));
        body.insert(QStringLiteral("target"), request.targetCode);
        body.insert(QStringLiteral("format"), QStringLiteral("text"));
        if (!key.isEmpty())
            body.insert(QStringLiteral("api_key"), key);
        networkRequest.setHeader(QNetworkRequest::ContentTypeHeader,
                                 QStringLiteral("application/json"));
        reply = m_nam->post(networkRequest,
                            QJsonDocument(body).toJson(QJsonDocument::Compact));
    } else if (request.type == QLatin1String("lingva")) {
        // Lingva ключа не принимает: авторизация для него не ставится.
        reply = m_nam->get(networkRequest);
    } else {
        QJsonObject message;
        message.insert(QStringLiteral("role"), QStringLiteral("user"));
        message.insert(QStringLiteral("content"), request.prompt);

        QJsonArray messages;
        // P-01: system-часть шаблона отдельным сообщением — только если её
        // подготовил QML (модель это поддерживает или режим «system»).
        if (!request.systemPrompt.isEmpty()) {
            QJsonObject systemMessage;
            systemMessage.insert(QStringLiteral("role"), QStringLiteral("system"));
            systemMessage.insert(QStringLiteral("content"), request.systemPrompt);
            messages.append(systemMessage);
        }
        messages.append(message);

        QJsonObject body;
        body.insert(QStringLiteral("model"), request.model);
        body.insert(QStringLiteral("messages"), messages);
        body.insert(QStringLiteral("stream"), false);
        // Нативный Ollama: температура живёт в options, а не в корне тела.
        if (request.type == QLatin1String("ollama")) {
            QJsonObject options;
            options.insert(QStringLiteral("temperature"), request.temperature);
            if (!request.stop.isEmpty())
                options.insert(QStringLiteral("stop"),
                               QJsonArray::fromStringList(request.stop));
            body.insert(QStringLiteral("options"), options);
        } else {
            body.insert(QStringLiteral("temperature"), request.temperature);
            if (!request.stop.isEmpty())
                body.insert(QStringLiteral("stop"),
                            QJsonArray::fromStringList(request.stop));
        }
        // Ключи отключения thinking: у каждого провайдера свои (B-08).
        const QJsonObject reasoning = aiReasoningFields(request.type, request.disableReasoning);
        for (auto it = reasoning.begin(); it != reasoning.end(); ++it)
            body.insert(it.key(), it.value());

        if (!key.isEmpty())
            networkRequest.setRawHeader("Authorization", "Bearer " + key.toUtf8());
        networkRequest.setHeader(QNetworkRequest::ContentTypeHeader,
                                 QStringLiteral("application/json"));
        reply = m_nam->post(networkRequest,
                            QJsonDocument(body).toJson(QJsonDocument::Compact));
    }

    request.reply = reply;
    connect(reply, &QNetworkReply::finished, this, [this, id, reply]() {
        // Ответ отменённого/подменённого запроса просто освобождается.
        if (!m_requests.contains(id) || m_requests.value(id).reply != reply) {
            reply->deleteLater();
            return;
        }
        handleReply(id, reply);
    });
}

void Translator::handleReply(const QString &id, QNetworkReply *reply)
{
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    const QNetworkReply::NetworkError networkError = reply->error();
    const QString networkText = reply->errorString();
    const QByteArray payload = reply->readAll();
    reply->deleteLater();

    m_requests[id].reply = nullptr;
    const Request request = m_requests.value(id);

    QString error;
    QString text;
    // Ответ пришлось чистить пост-фильтром — повод записать WARN (B-03/P-13).
    bool cleaned = false;

    if (networkError != QNetworkReply::NoError && status == 0) {
        // Нет HTTP-ответа вообще — сеть/соединение/таймаут.
        error = networkText;
    } else if (status < 200 || status >= 300) {
        QJsonParseError parseError{};
        const QJsonDocument doc = QJsonDocument::fromJson(payload, &parseError);
        if (parseError.error == QJsonParseError::NoError) {
            error = errorFromJson(doc);
        }
        if (error.isEmpty())
            error = QStringLiteral("HTTP %1").arg(status);
    } else {
        QJsonParseError parseError{};
        const QJsonDocument doc = QJsonDocument::fromJson(payload, &parseError);
        if (parseError.error != QJsonParseError::NoError) {
            error = QCoreApplication::translate("Translator", "некорректный ответ: %1").arg(parseError.errorString());
        } else if (request.type == QLatin1String("libretranslate")) {
            text = doc.object().value(QLatin1String("translatedText")).toString();
        } else if (request.type == QLatin1String("lingva")) {
            text = doc.object().value(QLatin1String("translation")).toString();
        } else {
            const AiResponseText answer = aiResponseText(doc);
            text = aiCleanReply(answer.text);
            cleaned = !answer.text.isEmpty() && answer.text != text;
            if (text.isEmpty() && answer.reasoningOnly)
                error = QCoreApplication::translate("Translator",
                                                    "модель вернула только рассуждения");
        }
        if (text.isEmpty() && error.isEmpty())
            error = QCoreApplication::translate("Translator", "пустой ответ");
    }

    m_requests.remove(id);

    if (m_log != nullptr) {
        QJsonObject fields;
        fields.insert(QStringLiteral("type"), request.type);
        fields.insert(QStringLiteral("endpoint"), request.endpoint);
        fields.insert(QStringLiteral("model"), request.model);
        if (status > 0)
            fields.insert(QStringLiteral("status"), status);
        if (request.startedMs > 0)
            fields.insert(QStringLiteral("ms"),
                          QDateTime::currentMSecsSinceEpoch() - request.startedMs);
        fields.insert(QStringLiteral("temperature"), request.temperature);
        fields.insert(QStringLiteral("reasoning"), !request.disableReasoning);
        fields.insert(QStringLiteral("system"), !request.systemPrompt.isEmpty());
        fields.insert(QStringLiteral("stops"), request.stop.size());
        if (!error.isEmpty())
            fields.insert(QStringLiteral("error"), error);
        else if (cleaned)
            fields.insert(QStringLiteral("note"),
                          QStringLiteral("ответ очищен пост-фильтром"));
        const int level = !error.isEmpty() ? int(RequestLog::Error)
                        : cleaned       ? int(RequestLog::Warn)
                                        : int(RequestLog::Info);
        const QString loggedPrompt =
            request.systemPrompt.isEmpty()
                ? request.prompt
                : request.systemPrompt + QStringLiteral("\n\n--- user ---\n\n") + request.prompt;
        m_log->add(level, QStringLiteral("translate"), fields, loggedPrompt, text);
    }

    if (error.isEmpty()) {
        emit finished(id, true, text, QString());
    } else {
        emit finished(id, false, QString(), error);
    }
}

void Translator::abort(const QString &requestId)
{
    drop(requestId);
}

void Translator::drop(const QString &id)
{
    const auto it = m_requests.find(id);
    if (it == m_requests.end())
        return;
    if (it->keyConnection)
        disconnect(it->keyConnection);
    if (it->reply) {
        it->reply->disconnect(this);
        it->reply->abort();
        it->reply->deleteLater();
    }
    m_requests.erase(it);
}

void Translator::failLater(const QString &id, const QString &error)
{
    // После возврата из translate(): QML успевает запомнить pendingRequestId.
    QTimer::singleShot(0, this, [this, id, error]() {
        emit finished(id, false, QString(), error);
    });
}
