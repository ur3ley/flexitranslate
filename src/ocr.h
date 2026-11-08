// SPDX-License-Identifier: GPL-3.0-or-later
// Распознавание текста на картинках (QML-синглтон Ocr).
//
// Цепочка:
//   1) primary tesseract → QProcess `tesseract <file> stdout -l <lang> --psm 3`;
//   2) primary ИИ (OpenAI-совместимый /v1/chat/completions) — картинка в
//      data:-URL, текст промпта;
//   3) если ИИ-зрение упало и разрешён fallback — OCR профилем tesseract
//      (путь, языки, таймаут; картинку можно подготовить, preprocess);
//   4) если fallback дал текст и включён postProcessOcr — тот же ИИ-провайдер
//      обрабатывает распознанный текст текстовым запросом (postPrompt + {text});
//      ошибка пост-обработки не считается ошибкой — возвращается сырой OCR;
//   5) иначе — ошибка с сообщениями обоих движков.
//
// Гибрид (image-профиль v6, textProfileId): vision-модель только извлекает
// текст по ocrPrompt, а перевод делает отдельный провайдер профиля «Текст»
// (postProviderId/postUrl/postModel/postPrompt). Тот же пост-шаг используется
// после tesseract-fallback (fallbackMode "translate"). Пустой postProviderId —
// старое поведение: одна модель делает всё.
//
// API-ключ берётся из Secrets по id провайдера. Асинхронно, без блокировки UI.
// base64/содержимое картинки не логируется.
#pragma once

#include <QByteArray>
#include <QHash>
#include <QMetaObject>
#include <QObject>
#include <QString>
#include <QVariantMap>

class QNetworkAccessManager;
class QNetworkReply;
class QProcess;
class QTimer;
class Secrets;

class Ocr : public QObject
{
    Q_OBJECT

public:
    explicit Ocr(Secrets *secrets, QObject *parent = nullptr);
    ~Ocr() override;

    // params: providerId,type,url,path,model,prompt,imagePath,lang,
    // tessdataDir (каталог данных Tesseract из профиля; пусто — автоопределение),
    // fallbackType,fallbackUrl,fallbackPath,disableReasoning,postProcessOcr,
    // postPrompt (промпт пост-обработки OCR-текста), timeoutSec,preprocess
    // (улучшать картинку перед tesseract, по умолчанию да),
    // useSystemTessdata (false — только каталог приложения/профиля).
    // Гибрид: postProviderId,postType,postUrl,postModel,postDisableReasoning,
    // postTimeoutSec — отдельный провайдер перевода распознанного текста;
    // непустой postProviderId включает пост-обработку после vision и tesseract.
    // Возвращает id запроса ("oN").
    Q_INVOKABLE QString process(const QVariantMap &params);
    Q_INVOKABLE void abort(const QString &requestId);

signals:
    void finished(const QString &requestId, bool ok, const QString &text, const QString &error);
    // stage: "vision" | "tesseract" | "post" — для статусов в главном окне.
    void stageChanged(const QString &requestId, const QString &stage);

private:
    struct Request {
        QString providerId;   // primary: ключ в Secrets
        QString type;         // ИИ или tesseract
        QString url;
        QString path;
        QString model;
        QString prompt;
        // Промпт для пост-обработки распознанного текста (fallback tesseract).
        // Пусто — используется prompt (старые клиенты).
        QString postPrompt;
        // Гибрид: отдельный провайдер для перевода распознанного текста
        // (профиль «Текст»). Пусто — пост-обработка старым провайдером.
        QString postProviderId;
        QString postType;
        QString postUrl;
        QString postModel;
        QString imagePath;
        QString lang;
        // Каталог tessdata профиля Tesseract (пусто — искать автоматически).
        QString tessdataDir;
        QByteArray imageData;
        QString mime;
        QString fallbackType;
        QString fallbackUrl;
        QString fallbackPath;
        bool disableReasoning = true;
        bool postProcessOcr = false;
        // Гибрид: настройки отдельного пост-провайдера (перевод распознанного
        // текста профилем «Текст»): reasoning и таймаут берутся оттуда.
        bool postDisableReasoning = true;
        int postTimeoutSec = 120;
        // Подготовка картинки для tesseract (контраст, инверсия, увеличение).
        bool preprocess = true;
        // false — не искать языковые данные в системных каталогах.
        bool useSystemTessdata = true;
        int timeoutSec = 60;
        // У tesseract свой таймаут (профиль OCR · Tesseract).
        int fallbackTimeoutSec = 60;
        // Временный PNG после подготовки; удаляется в cleanup().
        QString preparedImagePath;

        QString stage;
        bool tesseractFallback = false;
        QString visionError;
        QString ocrText;

        QNetworkReply *reply = nullptr;
        QProcess *process = nullptr;
        QTimer *timer = nullptr;
        QMetaObject::Connection keyConnection;
    };

    void startVision(const QString &id);
    void sendVision(const QString &id);
    void handleVisionReply(const QString &id, QNetworkReply *reply);
    void startTesseract(const QString &id, bool fallback);
    void finishTesseract(const QString &id, bool fallback, int exitCode, const QByteArray &out,
                         const QByteArray &err);
    void failTesseract(const QString &id, const QString &message);
    void startPostProcess(const QString &id);
    void sendPostProcess(const QString &id);
    void handlePostReply(const QString &id, QNetworkReply *reply);
    void finishOk(const QString &id, const QString &text);
    void finishWithError(const QString &id, const QString &error);
    void setStage(const QString &id, const QString &stage);
    void cleanup(const QString &id);
    void failLater(const QString &id, const QString &error);

    Secrets *m_secrets = nullptr;
    QNetworkAccessManager *m_nam = nullptr;
    QHash<QString, Request> m_requests;
    quint64 m_counter = 0;
};
