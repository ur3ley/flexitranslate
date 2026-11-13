// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QString>

// Каталог моделей Google (generativelanguage.googleapis.com) отдаёт имена
// в виде ресурса — «models/gemini-2.5-flash», а OpenAI-совместимый
// chat/completions ждёт короткий id «gemini-2.5-flash»; иначе ответ 404.
// Остальные провайдеры такой префикс не используют, поэтому срезаем его
// безопасно и в списке моделей, и перед отправкой запроса.
inline QString aiModelName(const QString &name)
{
    QString id = name.trimmed();
    while (id.startsWith(QLatin1String("models/"), Qt::CaseInsensitive))
        id.remove(0, 7);
    return id;
}

// Текст ответа из известных схем (B-09): OpenAI chat/completions
// (choices[].message.content — строка или массив частей), legacy completions
// (choices[].text), Responses API (output_text / output[].content[].text),
// нативный Gemini (candidates[].content.parts[].text).
// reasoningOnly — текст был только в reasoning_content: модель «думала», но
// ответа не дала (раньше это выглядело как «пустой ответ» без пояснения).
struct AiResponseText
{
    QString text;
    bool reasoningOnly = false;
};

inline AiResponseText aiResponseText(const QJsonDocument &doc)
{
    AiResponseText result;
    const QJsonObject root = doc.object();

    const QJsonArray choices = root.value(QLatin1String("choices")).toArray();
    const QJsonObject choice = choices.isEmpty() ? QJsonObject() : choices.at(0).toObject();
    const QJsonObject message = choice.value(QLatin1String("message")).toObject();

    const QJsonValue content = message.value(QLatin1String("content"));
    if (content.isString()) {
        result.text = content.toString();
    } else if (content.isArray()) {
        for (const auto &value : content.toArray()) {
            const QJsonObject part = value.toObject();
            if (part.value(QLatin1String("type")).toString() == QLatin1String("text"))
                result.text += part.value(QLatin1String("text")).toString();
        }
    }
    if (result.text.trimmed().isEmpty())
        result.text = choice.value(QLatin1String("text")).toString();

    // Responses API: {"output_text": "…"} или output[].content[].
    if (result.text.trimmed().isEmpty())
        result.text = root.value(QLatin1String("output_text")).toString();
    if (result.text.trimmed().isEmpty()) {
        for (const auto &item : root.value(QLatin1String("output")).toArray()) {
            for (const auto &part : item.toObject().value(QLatin1String("content")).toArray()) {
                const QJsonObject object = part.toObject();
                if (object.value(QLatin1String("type")).toString() == QLatin1String("output_text"))
                    result.text += object.value(QLatin1String("text")).toString();
            }
        }
    }

    // Нативный Gemini: candidates[].content.parts[].text.
    if (result.text.trimmed().isEmpty()) {
        for (const auto &candidate : root.value(QLatin1String("candidates")).toArray()) {
            const QJsonObject contentObject = candidate.toObject()
                                                  .value(QLatin1String("content"))
                                                  .toObject();
            for (const auto &part : contentObject.value(QLatin1String("parts")).toArray())
                result.text += part.toObject().value(QLatin1String("text")).toString();
        }
    }

    if (result.text.trimmed().isEmpty())
        result.reasoningOnly =
            !message.value(QLatin1String("reasoning_content")).toString().trimmed().isEmpty();
    return result;
}

// Корень Gemini API. Пользователи копируют из консоли Google разные варианты
// (…/v1beta/openai/, …/v1beta, полный …/chat/completions), а пути у нативного
// каталога и у совместимого слоя строятся от одного корня.
inline QString geminiRoot(const QString &url)
{
    QString root = url.trimmed();
    while (root.endsWith(QLatin1Char('/')))
        root.chop(1);

    static const QLatin1String tails[] = {
        QLatin1String("/chat/completions"), QLatin1String("/v1beta/openai"),
        QLatin1String("/v1beta"),           QLatin1String("/openai"),
        QLatin1String("/v1"),
    };
    bool changed = true;
    while (changed) {
        changed = false;
        for (const QLatin1String &tail : tails) {
            if (!root.endsWith(tail, Qt::CaseInsensitive))
                continue;
            root.chop(tail.size());
            while (root.endsWith(QLatin1Char('/')))
                root.chop(1);
            changed = true;
            break;
        }
    }
    return root;
}

// Путь к chat/completions. Gemini подключается через свой OpenAI-совместимый
// слой (/v1beta/openai/…), остальные — по обычным правилам версии в URL.
inline QString aiChatEndpoint(const QString &type, const QString &base)
{
    if (type == QLatin1String("gemini"))
        return geminiRoot(base) + QStringLiteral("/v1beta/openai/chat/completions");
    if (base.endsWith(QLatin1String("/chat/completions"), Qt::CaseInsensitive))
        return base;
    if (base.endsWith(QLatin1String("/v1"), Qt::CaseInsensitive))
        return base + QStringLiteral("/chat/completions");
    return base + QStringLiteral("/v1/chat/completions");
}
