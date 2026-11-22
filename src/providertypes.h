// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QString>
#include <QVector>

// Реестр типов провайдеров — единственное место, где перечислены типы, их
// подписи, категория и значения по умолчанию (NEXT-STEPS, шаг 1).
// Добавление нового типа = одна строка в providerTypes(); QML и C++ берут
// данные отсюда, поэтому «забыл вписать в четвёртый список» больше не бывает.
struct ProviderTypeInfo
{
    QString id;          // значение поля type в профиле провайдера
    QString label;       // подпись в списке типов (переводится)
    QString category;    // ai | translation | tts | stt | ocr | other
    QString defaultName; // имя нового профиля этого типа
    QString defaultUrl;  // подставляется при создании/смене типа
    QString defaultPath; // путь к исполняемому файлу (TTS/STT/OCR)
    // Умеет ли тип выключать reasoning (см. docs/PROVIDERS-REASONING.md):
    // у LM Studio и «своего URL» документированного ключа нет.
    bool reasoning = false;
};

// Все типы в порядке отображения.
QVector<ProviderTypeInfo> providerTypes();

// Запись по id; для неизвестного типа — category "other" и пустые поля.
ProviderTypeInfo providerTypeInfo(const QString &id);

// Тип может работать как ИИ-провайдер (перевод/vision): категория "ai" плюс
// custom — пользовательский OpenAI-совместимый endpoint, который ведёт себя как ИИ.
bool providerTypeServesAi(const QString &id);

// Движки распознавания речи. Встроенный (in-process, модель .gguf) — только
// transcribecpp; внешние CLI — handy и whispercpp. audio.sttEngine выбирает,
// какие из них участвуют в выборе активного профиля.
bool providerTypeIsLocalStt(const QString &id);
bool providerTypeIsExternalStt(const QString &id);
