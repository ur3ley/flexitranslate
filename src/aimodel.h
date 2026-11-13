// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QString>

#include <iterator>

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

    // Нативный Ollama /api/chat: {"message":{"role":"assistant","content":"…"}}.
    if (result.text.trimmed().isEmpty()) {
        const QJsonObject nativeMessage = root.value(QLatin1String("message")).toObject();
        result.text = nativeMessage.value(QLatin1String("content")).toString();
        result.reasoningOnly =
            result.text.trimmed().isEmpty()
            && !nativeMessage.value(QLatin1String("thinking")).toString().trimmed().isEmpty();
    }

    if (result.text.trimmed().isEmpty())
        result.reasoningOnly =
            result.reasoningOnly
            || !message.value(QLatin1String("reasoning_content")).toString().trimmed().isEmpty();
    return result;
}

// Вступление, которое модели добавляют вопреки промпту. Список намеренно
// короткий и проверяется по началу строки: реальный перевод, начинающийся с
// «Перевод:», — куда более редкий случай, чем болтливая модель.
inline bool isReplyPreamble(const QString &line)
{
    const QString lower = line.toLower();
    // QStringLiteral: кириллица в QLatin1String сравнивалась бы побайтово.
    static const QString patterns[] = {
        QStringLiteral("here is the translation"),
        QStringLiteral("here is the translated"),
        QStringLiteral("here's the translation"),
        QStringLiteral("translated text:"),
        QStringLiteral("translation:"),
        QStringLiteral("вот перевод"),
        QStringLiteral("перевод:"),
        QStringLiteral("перевод текста:"),
        QStringLiteral("перевод на"),
    };
    for (const QString &pattern : patterns) {
        if (lower.startsWith(pattern))
            return true;
    }
    return false;
}

// Пост-фильтр ответа (B-03/P-06): снимает парную ```-обёртку и типовое
// вступление отдельной строкой. Всё остальное не трогаем — срезать
// «I hope this helps» агрессивнее, чем нужно, и легко потерять часть текста.
inline QString aiCleanReply(const QString &raw)
{
    QString text = raw.trimmed();
    // Обёртка и вступление могут идти в любом порядке («Here is…» + ```).
    for (int pass = 0; pass < 2; ++pass) {
        if (text.startsWith(QLatin1String("```"))) {
            const int firstBreak = text.indexOf(QLatin1Char('\n'));
            if (firstBreak > 0) {
                QString body = text.mid(firstBreak + 1).trimmed();
                // Незакрытую обёртку не трогаем: модель могла начать с кода.
                if (body.endsWith(QLatin1String("```"))) {
                    body.chop(3);
                    body = body.trimmed();
                    if (!body.isEmpty())
                        text = body;
                }
            }
        }

        const int lineEnd = text.indexOf(QLatin1Char('\n'));
        if (lineEnd <= 0)
            break;
        const QString firstLine = text.left(lineEnd).trimmed();
        const QString rest = text.mid(lineEnd + 1).trimmed();
        if (!rest.isEmpty() && firstLine.endsWith(QLatin1Char(':'))
            && firstLine.length() <= 80 && isReplyPreamble(firstLine)) {
            text = rest;
            continue;
        }
        break;
    }
    return text;
}

// Ключи отключения «размышлений» по типу провайдера (B-08). Матрица и ссылки
// на документацию — docs/PROVIDERS-REASONING.md:
//  * ollama     — работаем с нативным /api/chat: там работает think (проверено
//                 на 0.40.16: 276 → 21 токен), а compat-слой его игнорирует.
//  * fastflowlm — FLM-расширение think + reasoning_effort; настройка «липнет»
//                 к модели, поэтому шлём её в каждом запросе, в обе стороны.
//  * gemini     — reasoning_effort: "none" отключает thinking только у 2.5;
//                 у 2.5 Pro и 3.x выключить нельзя.
//  * openai     — reasoning_effort: "none" (где модель поддерживает значение).
//  * lmstudio, custom — документированного способа нет: поля не отправляем,
//                 в форме настроек переключатель недоступен.
inline QJsonObject aiReasoningFields(const QString &type, bool disable)
{
    // Нативный Ollama: think по умолчанию null (= настройка модели), поэтому
    // при включённом reasoning ничего не шлём.
    if (type == QLatin1String("ollama"))
        return disable ? QJsonObject{{QStringLiteral("think"), false}} : QJsonObject{};
    if (type == QLatin1String("fastflowlm")) {
        // FLM запоминает значение у загруженной модели — шлём явно в обе стороны.
        return disable
                   ? QJsonObject{{QStringLiteral("think"), false},
                                 {QStringLiteral("reasoning_effort"), QStringLiteral("none")}}
                   : QJsonObject{{QStringLiteral("think"), true}};
    }
    if (!disable)
        return {};
    if (type == QLatin1String("openai") || type == QLatin1String("gemini"))
        return QJsonObject{{QStringLiteral("reasoning_effort"), QStringLiteral("none")}};
    return {};
}

// Отбрасывает хвосты URL, которые пользователи копируют вместе с endpoint'ом
// (…/v1, …/api, …/chat/completions), пока не останется корень сервиса.
inline QString strippedUrlTails(const QString &url, const QLatin1String *tails, int count)
{
    QString root = url.trimmed();
    while (root.endsWith(QLatin1Char('/')))
        root.chop(1);

    bool changed = true;
    while (changed) {
        changed = false;
        for (int i = 0; i < count; ++i) {
            if (!root.endsWith(tails[i], Qt::CaseInsensitive))
                continue;
            root.chop(tails[i].size());
            while (root.endsWith(QLatin1Char('/')))
                root.chop(1);
            changed = true;
            break;
        }
    }
    return root;
}

// Стоп-последовательности по семейству шаблона (P-07): модель не должна
// продолжать после конца реплики — экономим токены и держим формат.
// Неизвестное семейство — пусто (не рискуем обрезать нормальный текст).
inline QStringList aiStopSequences(const QString &family)
{
    if (family == QLatin1String("qwen"))
        return {QStringLiteral("<|im_end|>"), QStringLiteral("<|endoftext|>")};
    if (family == QLatin1String("llama"))
        return {QStringLiteral("<|eot_id|>"), QStringLiteral("<|end_of_text|>")};
    if (family == QLatin1String("gemma"))
        return {QStringLiteral("<end_of_turn>")};
    if (family == QLatin1String("deepseek"))
        return {QStringLiteral("<｜end▁of▁sentence｜>"), QStringLiteral("###")};
    if (family == QLatin1String("mistral"))
        return {QStringLiteral("</s>")};
    if (family == QLatin1String("phi"))
        return {QStringLiteral("<|end|>"), QStringLiteral("<|user|>")};
    return {};
}

// Корень Gemini API. Пользователи копируют из консоли Google разные варианты
// (…/v1beta/openai/, …/v1beta, полный …/chat/completions), а пути у нативного
// каталога и у совместимого слоя строятся от одного корня.
inline QString geminiRoot(const QString &url)
{
    static const QLatin1String tails[] = {
        QLatin1String("/chat/completions"), QLatin1String("/v1beta/openai"),
        QLatin1String("/v1beta"),           QLatin1String("/openai"),
        QLatin1String("/v1"),
    };
    return strippedUrlTails(url, tails, int(std::size(tails)));
}

// Корень Ollama: нативный чат живёт по /api/chat, поэтому …/v1 и …/api из URL
// пользователя не нужны.
inline QString ollamaRoot(const QString &url)
{
    static const QLatin1String tails[] = {
        QLatin1String("/v1/chat/completions"), QLatin1String("/api/chat"),
        QLatin1String("/chat/completions"),    QLatin1String("/api"),
        QLatin1String("/v1"),
    };
    return strippedUrlTails(url, tails, int(std::size(tails)));
}

// Путь к chat: у Gemini — свой OpenAI-совместимый слой, у Ollama — нативный
// /api/chat (только там работает think), остальные — по правилам версии в URL.
inline QString aiChatEndpoint(const QString &type, const QString &base)
{
    if (type == QLatin1String("gemini"))
        return geminiRoot(base) + QStringLiteral("/v1beta/openai/chat/completions");
    if (type == QLatin1String("ollama"))
        return ollamaRoot(base) + QStringLiteral("/api/chat");
    if (base.endsWith(QLatin1String("/chat/completions"), Qt::CaseInsensitive))
        return base;
    if (base.endsWith(QLatin1String("/v1"), Qt::CaseInsensitive))
        return base + QStringLiteral("/chat/completions");
    return base + QStringLiteral("/v1/chat/completions");
}
