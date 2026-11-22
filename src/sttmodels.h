// SPDX-License-Identifier: GPL-3.0-or-later
// Модели распознавания речи (STT) в каталоге приложения (QML-синглтон SttModels).
//
// Каталог — урезанный catalog.json Handy (schema 2, MIT; см.
// scripts/gen-stt-models.py и docs/DATA-SOURCES.md), вшит в бинарь как
// :/data/stt-models.json. Файлы моделей (*.gguf, Quantized GGUF) скачиваются
// с Hugging Face по адресу
//   https://huggingface.co/<repository>/resolve/<revision>/<filename>
// (HF отвечает 302 на CDN — Qt следует редиректам сам) в
// <GenericDataLocation>/flexitranslate/models (0700, как у настроек) под именем
// <model-id>-<quant>.gguf.
//
// Загрузка одна за раз, остальные запросы ждут в очереди. Данные пишутся в
// <файл>.part, sha256 считается потоково по мере записи; совпадение с каталогом
// проверяется до rename в целевой файл — при несовпадении .part удаляется.
// Если .part остался от прерванной загрузки, запрос продолжается через
// Range: bytes=<size>-; сервер без поддержки Range (ответ 200) — загрузка
// начинается заново.
#pragma once

#include <QCryptographicHash>
#include <QHash>
#include <QJsonArray>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QVector>

class ConfigStore;
class QFile;
class QNetworkAccessManager;
class QNetworkReply;
class Translator;

class SttModels : public QObject
{
    Q_OBJECT
    // Каталог моделей приложения (CONSTANT: путь вычисляется при создании,
    // сам каталог создаётся при первом обращении — см. directory()).
    Q_PROPERTY(QString directory READ directory CONSTANT)
    // Тот же путь с «~» вместо домашнего каталога — для подсказок в UI.
    Q_PROPERTY(QString displayDirectory READ displayDirectory CONSTANT)

public:
    explicit SttModels(QObject *parent = nullptr);
    ~SttModels() override;

    // Каталог моделей; при первом обращении создаётся с правами 0700.
    QString directory() const;
    QString displayDirectory() const;

    // Каталог для UI: поля stt-models.json (id, name, description, repository,
    // revision, license, family, parameters, quant, curated, languages,
    // capabilities, files, wer, speed) плюс состояние:
    //   installed, path, sizeBytes (фактический на диске),
    //   expectedBytes (размер файла по каталогу),
    //   downloading, queued, progress (0..1), downloadedBytes, totalBytes,
    //   partialBytes (есть .part — можно продолжить), error, corrupted,
    //   speedLevel (0..5 полосок скорости), waitSeconds (30 с диктовки, с),
    //   werRu, speedGpu, speedCpu, hasRussian, wer (lang → %).
    Q_INVOKABLE QVariantList catalog() const;

    // Путь к файлу модели <id>-<quant>.gguf; пустой quant — квант из каталога.
    Q_INVOKABLE QString pathFor(const QString &id, const QString &quant = QString()) const;
    Q_INVOKABLE bool isInstalled(const QString &id, const QString &quant = QString()) const;

    // Ставит загрузку в очередь (одна активная за раз). При старте/ошибке/
    // завершении приходят downloadProgress/downloadFinished, при любом
    // изменении состояния — catalogChanged().
    Q_INVOKABLE void download(const QString &id, const QString &quant = QString());
    // Отмена: активной загрузки (частичный файл удаляется) или ожидающей.
    // Приходит downloadFinished(id, false, "") — пустая ошибка = отмена.
    Q_INVOKABLE void cancel(const QString &id);
    // Удаление установленной модели (и .part). Только файлы своего каталога,
    // симлинки не трогает. Возвращает false, если удалить не удалось.
    Q_INVOKABLE bool remove(const QString &id, const QString &quant = QString());

    // Оценка точности для языка — алгоритм Handy (@handy-computer/models):
    // потолки A 5 %, B 10 %, C 20 %, D 30 %, модификатор ± по шагу ∛2.
    // Модель не знает язык — «—»; знает, но замера нет — «?».
    Q_INVOKABLE QString accuracyGrade(const QString &id, const QString &lang) const;
    // Скорость без буквы: 5 полосок, сколько порогов [1,5; 3; 5; 10; 20] с
    // проходит эталонная 30-секундная диктовка (0 — нет данных).
    Q_INVOKABLE int speedLevel(const QString &id) const;
    // Время обработки 30 с аудио (секунды), 0 — данных нет.
    Q_INVOKABLE double waitSeconds(const QString &id) const;
    // Понимает ли модель язык: список languages каталога или ключ WER, с учётом
    // кодов с регионом (ru/ru-RU/ru_RU).
    Q_INVOKABLE bool supportsLanguage(const QString &id, const QString &lang) const;
    // WER (%) для языка; < 0 — данных нет (оценка «—», тултип «нет данных»).
    Q_INVOKABLE double werFor(const QString &id, const QString &lang) const;

    // Кэш переводов описаний (sttModels.translations, БД через ConfigStore) и
    // ручной прогон через текстовый профиль. Указатели приходят из main.cpp
    // рядом с Secrets: оба синглтона живут дольше SttModels.
    void setTranslationContext(Translator *translator, ConfigStore *config);

    // Целевой язык переводов (нормализованный ui.language, иначе en).
    Q_INVOKABLE QString translationTarget() const;
    // Сколько моделей без перевода (descriptionRu из JSON + кэш по хэшу
    // «язык\nтекст»). Для en — 0: описания каталога уже английские.
    Q_INVOKABLE int untranslatedCount() const;
    // Перевести недостающие описания последовательно (один запрос за раз).
    // profileId — id профиля text.profiles; пусто — активный/первый.
    Q_INVOKABLE void translateMissing(const QString &profileId);
    Q_INVOKABLE void cancelTranslation();

    // Занято моделями (сумма *.gguf в каталоге) и свободно на разделе.
    Q_INVOKABLE qint64 installedBytes() const;
    Q_INVOKABLE qint64 freeBytes() const;
    // «740 МБ», «1,0 ГБ» — подписи размеров в диалоге.
    Q_INVOKABLE QString formatBytes(qint64 bytes) const;
    // Число в локали приложения («5,63», «23,4») — метрики в тултипах.
    Q_INVOKABLE QString formatNumber(double value, int digits = 1) const;

signals:
    // total может быть 0, если размер ещё неизвестен (очередь, старт).
    void downloadProgress(const QString &id, qint64 received, qint64 total);
    // ok=false и пустая error — загрузка отменена пользователем.
    void downloadFinished(const QString &id, bool ok, const QString &error);
    void modelRemoved(const QString &id);
    void catalogChanged();
    // done из total (при отмене — сколько успели).
    void translateProgress(int done, int total);
    // ok=false: отмена/нет профиля/ошибка запуска; translated/failed — счётчики,
    // error — текст для UI (пусто при успехе).
    void translateFinished(bool ok, int translated, int failed, const QString &error);

private:
    struct FileEntry {
        QString quant;
        QString filename;
        QString sha256;
        qint64 size = 0;
    };

    struct ModelInfo {
        QString id;
        QString name;
        QString description;
        QString descriptionRu; // ручное русское описание; пусто — английское
        QString repository;
        QString revision;
        QString license;
        QString family;
        QString parameters;
        QString quant; // квант по умолчанию (из каталога)
        bool curated = false;
        QStringList languages;
        QVariantMap capabilities;
        QHash<QString, FileEntry> files;
        QVariantMap wer;   // lang -> WER (%)
        double speedGpu = -1; // RTF «accelerated»; <0 — данных нет
        double speedCpu = -1;
    };

    struct Progress {
        bool downloading = false;
        bool queued = false;
        qint64 received = 0;
        qint64 total = 0;
        QString error;
    };

    struct Job {
        QString id;
        QString quant;
    };

    void loadCatalog() const;
    const ModelInfo *modelById(const QString &id) const;
    QString resolveQuant(const ModelInfo &model, const QString &quant) const;
    bool ensureDirectory() const;
    static QString gradeForWer(double wer);
    static double waitSecondsFor(const ModelInfo &model);

    struct TranslationJob {
        QString id;
        QString description;
        QString hash;
    };

    QString translatedDescription(const ModelInfo &model, const QString &target,
                                  bool *machine) const;
    QVariantMap translationsMap() const;
    void saveTranslation(const QString &hash, const QString &text);
    static QString textHash(const QString &lang, const QString &text);
    static QString sanitizeTranslation(const QString &raw, const QString &source);
    QString translationTargetCode() const;
    void pruneTranslations();
    void startNextTranslation();
    void onTranslationReply(const QString &id, bool ok, const QString &text,
                            const QString &error);
    void finishTranslation(bool ok, const QString &error);

    void startNext();
    void startRequest(bool allowResume);
    void emitProgress(bool force);
    void finishActive(bool ok, const QString &error, bool removePart);

    QString m_directory;
    QNetworkAccessManager *m_nam = nullptr;

    mutable QVector<ModelInfo> m_models;
    mutable bool m_catalogLoaded = false;

    QHash<QString, Progress> m_progress;
    QVector<Job> m_queue;
    Job m_current;
    bool m_active = false;

    QNetworkReply *m_reply = nullptr;
    QFile *m_partFile = nullptr;
    QCryptographicHash m_hash{QCryptographicHash::Sha256};
    QString m_partPath;
    QString m_targetPath;
    QString m_expectedSha;
    qint64 m_expectedSize = 0;
    qint64 m_received = 0;
    qint64 m_rangeStart = 0; // с какого байта начат текущий запрос (0 — с нуля)
    qint64 m_lastProgressMs = 0;
    bool m_cancelRequested = false;

    // Кэш переводов и последовательный прогон (см. translateMissing).
    Translator *m_translator = nullptr;
    ConfigStore *m_config = nullptr;
    bool m_translating = false;
    QVector<TranslationJob> m_translationQueue;
    TranslationJob m_translationCurrent;
    int m_translationTotal = 0;
    int m_translationDone = 0;
    int m_translationTranslated = 0;
    int m_translationFailed = 0;
    QString m_translationRequestId;
    QString m_translationError;
    mutable QVariantMap m_translationsCache; // кэш sttModels.translations
    mutable bool m_translationsLoaded = false;
    // Параметры выбранного текстового профиля на весь прогон.
    QString m_trProviderId;
    QString m_trType;
    QString m_trUrl;
    QString m_trModel;
    QString m_trTarget;
    int m_trTimeout = 120;
    bool m_trDisableReasoning = true;
};
