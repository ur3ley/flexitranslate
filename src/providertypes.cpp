// SPDX-License-Identifier: GPL-3.0-or-later
#include "providertypes.h"

#include <QCoreApplication>

QVector<ProviderTypeInfo> providerTypes()
{
    return {
        {QStringLiteral("ollama"), QCoreApplication::translate("SettingsWindow", "ИИ · Ollama"), QStringLiteral("ai"),
         QStringLiteral("Ollama"), QStringLiteral("http://127.0.0.1:11434"), QString(), true},
        {QStringLiteral("fastflowlm"), QCoreApplication::translate("SettingsWindow", "ИИ · FastFlowLM"), QStringLiteral("ai"),
         QStringLiteral("FastFlowLM"), QStringLiteral("http://127.0.0.1:8082"), QString(), true},
        {QStringLiteral("lmstudio"), QCoreApplication::translate("SettingsWindow", "ИИ · LM Studio"), QStringLiteral("ai"),
         QStringLiteral("LM Studio"), QStringLiteral("http://127.0.0.1:1234"), QString(), false},
        {QStringLiteral("openai"), QCoreApplication::translate("SettingsWindow", "ИИ · OpenAI-совместимый"), QStringLiteral("ai"),
         QCoreApplication::translate("SettingsWindow", "OpenAI-совместимый"), QString(), QString(), true},
        {QStringLiteral("gemini"), QCoreApplication::translate("SettingsWindow", "ИИ · Gemini"), QStringLiteral("ai"),
         QStringLiteral("Gemini"), QStringLiteral("https://generativelanguage.googleapis.com"),
         QString(), true},
        {QStringLiteral("piper"), QCoreApplication::translate("SettingsWindow", "TTS · Piper"), QStringLiteral("tts"),
         QStringLiteral("Piper"), QString(), QStringLiteral("piper"), false},
        {QStringLiteral("edge-tts"), QCoreApplication::translate("SettingsWindow", "TTS · edge-tts"), QStringLiteral("tts"),
         QStringLiteral("edge-tts"), QString(), QStringLiteral("edge-tts"), false},
        {QStringLiteral("qt-tts"), QCoreApplication::translate("SettingsWindow", "TTS · Qt (системный)"), QStringLiteral("tts"),
         QCoreApplication::translate("SettingsWindow", "Qt (системный)"), QString(), QString(), false},
        {QStringLiteral("whispercpp"), QCoreApplication::translate("SettingsWindow", "STT · whisper.cpp"), QStringLiteral("stt"),
         QStringLiteral("whisper.cpp"), QString(), QStringLiteral("whisper-cli"), false},
        {QStringLiteral("handy"), QCoreApplication::translate("SettingsWindow", "STT · Handy (Parakeet)"), QStringLiteral("stt"),
         QStringLiteral("Handy"), QString(), QStringLiteral("handy"), false},
        {QStringLiteral("transcribecpp"), QCoreApplication::translate("SettingsWindow", "STT · Transcribe (локально)"), QStringLiteral("stt"),
         QCoreApplication::translate("SettingsWindow", "Transcribe (локально)"), QString(), QString(), false},
        {QStringLiteral("libretranslate"), QCoreApplication::translate("SettingsWindow", "Перевод · LibreTranslate"),
         QStringLiteral("translation"), QStringLiteral("LibreTranslate"),
         QStringLiteral("http://127.0.0.1:5000"), QString(), false},
        {QStringLiteral("lingva"), QCoreApplication::translate("SettingsWindow", "Перевод · Lingva"), QStringLiteral("translation"),
         QStringLiteral("Lingva"), QStringLiteral("http://127.0.0.1:3000"), QString(), false},
        {QStringLiteral("tesseract"), QCoreApplication::translate("SettingsWindow", "OCR · Tesseract"), QStringLiteral("ocr"),
         QStringLiteral("Tesseract"), QString(), QStringLiteral("tesseract"), false},
        {QStringLiteral("custom"), QCoreApplication::translate("SettingsWindow", "Другое · свой URL"), QStringLiteral("other"),
         QString(), QString(), QString(), false},
    };
}

ProviderTypeInfo providerTypeInfo(const QString &id)
{
    for (const ProviderTypeInfo &info : providerTypes()) {
        if (info.id == id)
            return info;
    }
    ProviderTypeInfo unknown;
    unknown.id = id;
    unknown.category = QStringLiteral("other");
    return unknown;
}

bool providerTypeServesAi(const QString &id)
{
    const ProviderTypeInfo info = providerTypeInfo(id);
    return info.category == QLatin1String("ai") || id == QLatin1String("custom");
}

bool providerTypeIsLocalStt(const QString &id)
{
    return id == QLatin1String("transcribecpp");
}

bool providerTypeIsExternalStt(const QString &id)
{
    return id == QLatin1String("handy") || id == QLatin1String("whispercpp");
}
