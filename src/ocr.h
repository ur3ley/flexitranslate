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
////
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
class RequestLog;

class Ocr : public QObject
{
    Q_OBJECT

public:
    explicit Ocr(Secrets *secrets, RequestLog *log = nullptr, QObject *parent = nullptr);
    ~Ocr() override;

    // params: providerId,type,url,path,model,prompt,imagePath,lang,
    // tessdataDir (каталог данных Tesseract из профиля; пусто — автоопределение),
    // fallbackType,fallbackUrl,fallbackPath,disableReasoning,postProcessOcr,
    // postPrompt (промпт пост-обработки OCR-текста), timeoutSec,preprocess
    // (улучшать картинку перед tesseract, по умолчанию да),
    // useSystemTessdata (false — только каталог приложения/профиля).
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
        // 0..2; дефолт 1.0: vision был зашит на 0, что у части моделей даёт
        // повторы/транскрипцию вместо перевода (B-02, B-07).
        double temperature = 1.0;
        // Уменьшение картинки по длинной стороне перед отправкой модели (B-06):
        // 0 — не трогать файл, иначе px. Мелкий текст на хорошем скане не
        // страдает, пока сторона ≤ порога (порог задаётся в профиле).
        int maxSide = 1568;
        // Время отправки запроса — для записи в диагностический лог (P-13).
        qint64 startedMs = 0;
        // Чем и на каком языке читал tesseract (для лога).
        QString tesseractExecutable;
        QString tesseractLang;
        bool postProcessOcr = false;
        // Принудительно Tesseract: не отправлять картинку в vision-модель.
        bool forceTesseract = false;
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
    RequestLog *m_log = nullptr;
    QNetworkAccessManager *m_nam = nullptr;
    QHash<QString, Request> m_requests;
    quint64 m_counter = 0;
};
