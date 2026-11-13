// SPDX-License-Identifier: GPL-3.0-or-later
#include "ocr.h"

#include "aimodel.h"
#include "providerprobe.h"
#include "requestlog.h"
#include "secrets.h"

#include <QBuffer>
#include <QCoreApplication>
#include <QDateTime>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QMimeDatabase>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QProcess>
#include <QStandardPaths>
#include <QTimer>
#include <QUrl>
#include <QUuid>

namespace {

// Готовит картинку для tesseract: выбирает канал с максимальным контрастом,
// растягивает уровни, инвертирует тёмный фон и увеличивает мелкий текст.
// Возвращает путь к временному PNG; пустая строка — читать оригинал.
QString prepareTesseractImage(const QString &sourcePath)
{
    const QImage source(sourcePath);
    if (source.isNull() || source.width() < 2 || source.height() < 2)
        return QString();

    const QImage rgb = source.convertToFormat(QImage::Format_RGB32);
    const int width = rgb.width();
    const int height = rgb.height();

    // У цветного текста на тёмном фоне яркость (qGray) смешивает каналы и
    // теряет контраст, а один из R/G/B обычно даёт максимальный разброс.
    qint64 hist[3][256] = {};
    for (int y = 0; y < height; ++y) {
        const auto *line = reinterpret_cast<const QRgb *>(rgb.constScanLine(y));
        for (int x = 0; x < width; ++x) {
            const QRgb pixel = line[x];
            ++hist[0][qRed(pixel)];
            ++hist[1][qGreen(pixel)];
            ++hist[2][qBlue(pixel)];
        }
    }

    int bestChannel = 0;
    double bestVariance = -1.0;
    for (int channel = 0; channel < 3; ++channel) {
        double sum = 0.0;
        double squares = 0.0;
        for (int value = 0; value < 256; ++value) {
            const double count = static_cast<double>(hist[channel][value]);
            sum += value * count;
            squares += value * value * count;
        }
        const double total = static_cast<double>(width) * height;
        const double mean = sum / total;
        const double variance = squares / total - mean * mean;
        if (variance > bestVariance) {
            bestVariance = variance;
            bestChannel = channel;
        }
    }

    // Границы 1 %..99 % для растяжки уровней.
    const qint64 total = static_cast<qint64>(width) * height;
    int low = 0;
    int high = 255;
    qint64 accumulated = 0;
    for (int value = 0; value < 256; ++value) {
        accumulated += hist[bestChannel][value];
        if (accumulated >= total / 100) {
            low = value;
            break;
        }
    }
    accumulated = 0;
    for (int value = 255; value >= 0; --value) {
        accumulated += hist[bestChannel][value];
        if (accumulated >= total / 100) {
            high = value;
            break;
        }
    }
    const bool stretch = high - low >= 16;

    QImage gray(width, height, QImage::Format_Grayscale8);
    double sum = 0.0;
    for (int y = 0; y < height; ++y) {
        const auto *line = reinterpret_cast<const QRgb *>(rgb.constScanLine(y));
        uchar *out = gray.scanLine(y);
        for (int x = 0; x < width; ++x) {
            const QRgb pixel = line[x];
            int value = bestChannel == 0 ? qRed(pixel)
                      : bestChannel == 1 ? qGreen(pixel)
                                         : qBlue(pixel);
            if (stretch) {
                value = (value - low) * 255 / (high - low);
                value = qBound(0, value, 255);
            }
            out[x] = static_cast<uchar>(value);
            sum += value;
        }
    }

    // Тёмный фон инвертируем: tesseract ждёт тёмный текст на светлом.
    if (sum / (static_cast<double>(width) * height) < 118.0) {
        for (int y = 0; y < height; ++y) {
            uchar *line = gray.scanLine(y);
            for (int x = 0; x < width; ++x)
                line[x] = static_cast<uchar>(255 - line[x]);
        }
    }

    // Мелкий текст tesseract читает лучше после увеличения.
    if (width < 1200) {
        const double factor = qMin(3.0, 1200.0 / width);
        if (factor > 1.05) {
            gray = gray.scaled(qRound(width * factor), qRound(height * factor),
                               Qt::KeepAspectRatio, Qt::SmoothTransformation);
        }
    }

    const QString dir = QStandardPaths::writableLocation(QStandardPaths::TempLocation)
                        + QStringLiteral("/flexitranslate");
    if (!QDir().mkpath(dir))
        return QString();
    const QString path = dir + QStringLiteral("/ocr-%1.png")
                                  .arg(QUuid::createUuid().toString(QUuid::WithoutBraces));
    if (!gray.save(path, "PNG")) {
        QFile::remove(path);
        return QString();
    }
    return path;
}

// Хвостовой «/» мешает склейке с путём endpoint'а.
QString normalizeUrl(const QString &url)
{
    QString u = url.trimmed();
    while (u.endsWith(QLatin1Char('/')))
        u.chop(1);
    return u;
}

// Текст ошибки из тела: {"error":{"message":…}}, {"error":"…"}, {"message":…}.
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
    return object.value(QLatin1String("message")).toString().trimmed();
}

// Готовит картинку к отправке модели (B-06/P-12): если длинная сторона больше
// порога, уменьшает её с сохранением пропорций. Формат — PNG: JPEG-артефакты
// портят мелкий текст на сканах. Возвращает true, если данные подменены.
bool shrinkForVision(int maxSide, QByteArray *data, QString *mime)
{
    if (maxSide <= 0 || data->isEmpty())
        return false;
    QImage image;
    if (!image.loadFromData(*data))
        return false;
    const QSize size = image.size();
    if (size.width() <= maxSide && size.height() <= maxSide)
        return false;

    const int side = qMax(size.width(), size.height());
    const QSize target(size.width() * maxSide / side, size.height() * maxSide / side);
    QImage scaled = image.scaled(target, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    QBuffer buffer;
    if (!buffer.open(QIODevice::WriteOnly))
        return false;
    if (!scaled.save(&buffer, "PNG"))
        return false;
    *data = buffer.data();
    *mime = QStringLiteral("image/png");
    return true;
}

// MIME по суффиксу: QMimeDatabase не всегда знает heic/avif.
QString mimeForImage(const QString &path)
{
    static const QHash<QString, QString> bySuffix{
        {QStringLiteral("png"), QStringLiteral("image/png")},
        {QStringLiteral("jpg"), QStringLiteral("image/jpeg")},
        {QStringLiteral("jpeg"), QStringLiteral("image/jpeg")},
        {QStringLiteral("webp"), QStringLiteral("image/webp")},
        {QStringLiteral("bmp"), QStringLiteral("image/bmp")},
        {QStringLiteral("gif"), QStringLiteral("image/gif")},
        {QStringLiteral("tif"), QStringLiteral("image/tiff")},
        {QStringLiteral("tiff"), QStringLiteral("image/tiff")},
        {QStringLiteral("heic"), QStringLiteral("image/heic")},
        {QStringLiteral("avif"), QStringLiteral("image/avif")},
        {QStringLiteral("svg"), QStringLiteral("image/svg+xml")},
    };
    const QString suffix = QFileInfo(path).suffix().toLower();
    const QString known = bySuffix.value(suffix);
    if (!known.isEmpty())
        return known;
    const QString mime = QMimeDatabase().mimeTypeForFile(path, QMimeDatabase::MatchExtension).name();
    return mime.startsWith(QLatin1String("image/")) ? mime : QStringLiteral("image/png");
}

// {text} в промпте; без него текст дописывается в конец (как у перевода).
QString renderWithText(const QString &prompt, const QString &text)
{
    if (prompt.contains(QLatin1String("{text}")))
        return QString(prompt).replace(QLatin1String("{text}"), text);
    return prompt + QStringLiteral("\n\nText recognized from the image (OCR):\n") + text;
}

} // namespace

Ocr::Ocr(Secrets *secrets, RequestLog *log, QObject *parent)
    : QObject(parent)
    , m_secrets(secrets)
    , m_log(log)
    , m_nam(new QNetworkAccessManager(this))
{
}

Ocr::~Ocr()
{
    const auto ids = m_requests.keys();
    for (const QString &id : ids)
        cleanup(id);
}

QString Ocr::process(const QVariantMap &params)
{
    const QString id = QStringLiteral("o%1").arg(++m_counter);

    Request request;
    request.providerId = params.value(QStringLiteral("providerId")).toString();
    request.type = params.value(QStringLiteral("type")).toString();
    request.url = params.value(QStringLiteral("url")).toString().trimmed();
    request.path = params.value(QStringLiteral("path")).toString().trimmed();
    request.model = aiModelName(params.value(QStringLiteral("model")).toString());
    request.prompt = params.value(QStringLiteral("prompt")).toString();
    request.imagePath = params.value(QStringLiteral("imagePath")).toString();
    request.lang = params.value(QStringLiteral("lang")).toString().trimmed();
    request.tessdataDir = params.value(QStringLiteral("tessdataDir")).toString().trimmed();
    request.fallbackType = params.value(QStringLiteral("fallbackType")).toString();
    request.fallbackUrl = params.value(QStringLiteral("fallbackUrl")).toString().trimmed();
    request.fallbackPath = params.value(QStringLiteral("fallbackPath")).toString().trimmed();
    request.disableReasoning = params.value(QStringLiteral("disableReasoning"), true).toBool();
    // Температура из профиля изображений: 0..2, дефолт 1.0.
    request.temperature =
        qBound(0.0, params.value(QStringLiteral("temperature"), 1.0).toDouble(), 2.0);
    // Порог уменьшения картинки: 0 — не трогать, иначе 64..8192 px.
    const int maxSide = params.value(QStringLiteral("maxSide"), 1568).toInt();
    request.maxSide = maxSide <= 0 ? 0 : qBound(64, maxSide, 8192);
    request.postProcessOcr = params.value(QStringLiteral("postProcessOcr"), false).toBool();
    request.forceTesseract = params.value(QStringLiteral("forceTesseract"), false).toBool();
    request.postPrompt = params.value(QStringLiteral("postPrompt")).toString().trimmed();
    request.preprocess = params.value(QStringLiteral("preprocess"), true).toBool();
    request.useSystemTessdata =
        params.value(QStringLiteral("useSystemTessdata"), true).toBool();
    // Как у профиля: 1..3600 секунд (основной движок).
    request.timeoutSec = qBound(1, params.value(QStringLiteral("timeoutSec"), 120).toInt(), 3600);
    // Tesseract — свои настройки (вкладка «Tesseract»): 5..600 секунд.
    request.fallbackTimeoutSec =
        qBound(5, params.value(QStringLiteral("fallbackTimeoutSec"), 60).toInt(), 600);

    if (request.imagePath.isEmpty() || !QFileInfo::exists(request.imagePath)) {
        failLater(id, QCoreApplication::translate("Ocr", "файл изображения не найден"));
        return id;
    }
    QFile file(request.imagePath);
    if (!file.open(QIODevice::ReadOnly)) {
        failLater(id, QCoreApplication::translate("Ocr", "не удалось прочитать изображение"));
        return id;
    }
    request.imageData = file.readAll();
    file.close();
    if (request.imageData.isEmpty()) {
        failLater(id, QCoreApplication::translate("Ocr", "не удалось прочитать изображение"));
        return id;
    }
    request.mime = mimeForImage(request.imagePath);
    // Крупные снимки уменьшаем до порога профиля: base64 раздувает файл в 1.37
    // раза, а большие фото часть провайдеров режет сама — вместе с мелким текстом.
    shrinkForVision(request.maxSide, &request.imageData, &request.mime);

    m_requests.insert(id, request);
    // Старт после возврата в QML: pending id успевает сохраниться до сигналов.
    QTimer::singleShot(0, this, [this, id]() {
        if (!m_requests.contains(id))
            return;
        if (m_requests.value(id).type == QLatin1String("tesseract"))
            startTesseract(id, false);
        else if (m_requests.value(id).forceTesseract)
            startTesseract(id, true);
        else
            startVision(id);
    });
    return id;
}

void Ocr::startVision(const QString &id)
{
    if (!m_requests.contains(id))
        return;
    Request &request = m_requests[id];

    QString error;
    if (request.model.isEmpty())
        error = QCoreApplication::translate("Ocr", "не выбрана модель");
    else if (normalizeUrl(request.url).isEmpty())
        error = QCoreApplication::translate("Ocr", "URL не задан");
    if (!error.isEmpty()) {
        request.visionError = error;
        if (request.fallbackType == QLatin1String("tesseract"))
            startTesseract(id, true);
        else
            finishWithError(id, error);
        return;
    }

    setStage(id, QStringLiteral("vision"));

    // Ключ из keyring: из кэша сразу, иначе load() и продолжение по loaded.
    if (!m_secrets || request.providerId.isEmpty() || m_secrets->isLoaded(request.providerId)) {
        sendVision(id);
        return;
    }

    const QString providerId = request.providerId;
    const QMetaObject::Connection connection =
        connect(m_secrets, &Secrets::loaded, this,
                [this, id, providerId](const QString &secretId, bool ok, const QString &error) {
                    if (!m_requests.contains(id))
                        return;
                    if (secretId != providerId)
                        return;
                    if (!ok) {
                        // Keyring недоступен — пробуем без ключа, не падаем.
                        qWarning("FlexiTranslate: ключ провайдера недоступен: %s",
                                 qPrintable(error));
                    }
                    disconnect(m_requests.value(id).keyConnection);
                    m_requests[id].keyConnection = {};
                    sendVision(id);
                });
    m_requests[id].keyConnection = connection;
    m_secrets->load(providerId);
}

void Ocr::sendVision(const QString &id)
{
    const auto it = m_requests.find(id);
    if (it == m_requests.end())
        return;
    Request &request = *it;

    const QString key = m_secrets ? m_secrets->cached(request.providerId).trimmed() : QString();

    QJsonObject message;
    message.insert(QStringLiteral("role"), QStringLiteral("user"));

    QJsonObject body;
    body.insert(QStringLiteral("model"), request.model);
    if (request.type == QLatin1String("ollama")) {
        // Нативный Ollama: картинка — массивом base64 (без data:-префикса),
        // температура — в options (B-08: только там работает think).
        message.insert(QStringLiteral("content"), request.prompt);
        QJsonArray images;
        images.append(QString::fromLatin1(request.imageData.toBase64()));
        message.insert(QStringLiteral("images"), images);
        QJsonObject options;
        options.insert(QStringLiteral("temperature"), request.temperature);
        body.insert(QStringLiteral("options"), options);
    } else {
        QJsonObject imageUrl;
        imageUrl.insert(QStringLiteral("url"),
                        QStringLiteral("data:%1;base64,%2")
                            .arg(request.mime, QString::fromLatin1(request.imageData.toBase64())));
        QJsonObject imagePart;
        imagePart.insert(QStringLiteral("type"), QStringLiteral("image_url"));
        imagePart.insert(QStringLiteral("image_url"), imageUrl);
        QJsonObject textPart;
        textPart.insert(QStringLiteral("type"), QStringLiteral("text"));
        textPart.insert(QStringLiteral("text"), request.prompt);
        QJsonArray content;
        content.append(textPart);
        content.append(imagePart);
        message.insert(QStringLiteral("content"), content);
        body.insert(QStringLiteral("temperature"), request.temperature);
    }

    QJsonArray messages;
    messages.append(message);
    body.insert(QStringLiteral("messages"), messages);
    body.insert(QStringLiteral("stream"), false);
    // Ключи отключения thinking: у каждого провайдера свои (B-08).
    const QJsonObject reasoning = aiReasoningFields(request.type, request.disableReasoning);
    for (auto it = reasoning.begin(); it != reasoning.end(); ++it)
        body.insert(it.key(), it.value());

    QNetworkRequest networkRequest{QUrl(aiChatEndpoint(request.type, normalizeUrl(request.url)))};
    networkRequest.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("FlexiTranslate/0.1"));
    networkRequest.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    networkRequest.setTransferTimeout(request.timeoutSec * 1000);
    if (!key.isEmpty())
        networkRequest.setRawHeader("Authorization", "Bearer " + key.toUtf8());
    request.startedMs = QDateTime::currentMSecsSinceEpoch();

    QNetworkReply *reply =
        m_nam->post(networkRequest, QJsonDocument(body).toJson(QJsonDocument::Compact));
    request.reply = reply;
    connect(reply, &QNetworkReply::finished, this, [this, id, reply]() {
        if (!m_requests.contains(id) || m_requests.value(id).reply != reply) {
            reply->deleteLater();
            return;
        }
        m_requests[id].reply = nullptr;
        handleVisionReply(id, reply);
    });
}

void Ocr::handleVisionReply(const QString &id, QNetworkReply *reply)
{
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    const QNetworkReply::NetworkError networkError = reply->error();
    const QString networkText = reply->errorString();
    const QByteArray payload = reply->readAll();
    reply->deleteLater();

    if (!m_requests.contains(id))
        return;

    QString error;
    QString text;
    if (networkError != QNetworkReply::NoError && status == 0) {
        error = networkText;
    } else if (status < 200 || status >= 300) {
        QJsonParseError parseError{};
        const QJsonDocument doc = QJsonDocument::fromJson(payload, &parseError);
        if (parseError.error == QJsonParseError::NoError)
            error = errorFromJson(doc);
        if (error.isEmpty())
            error = QStringLiteral("HTTP %1").arg(status);
    } else {
        QJsonParseError parseError{};
        const QJsonDocument doc = QJsonDocument::fromJson(payload, &parseError);
        if (parseError.error != QJsonParseError::NoError) {
            error = QCoreApplication::translate("Ocr", "некорректный ответ: %1")
                        .arg(parseError.errorString());
        } else {
            text = aiCleanReply(aiResponseText(doc).text);
            if (text.isEmpty()) {
                text.clear();
                error = QCoreApplication::translate("Ocr", "модель не вернула текст");
            }
        }
    }

    if (m_log != nullptr && m_requests.contains(id)) {
        const Request logged = m_requests.value(id);
        QJsonObject fields;
        fields.insert(QStringLiteral("type"), logged.type);
        fields.insert(QStringLiteral("endpoint"),
                      aiChatEndpoint(logged.type, normalizeUrl(logged.url)));
        fields.insert(QStringLiteral("model"), logged.model);
        if (status > 0)
            fields.insert(QStringLiteral("status"), status);
        if (logged.startedMs > 0)
            fields.insert(QStringLiteral("ms"),
                          QDateTime::currentMSecsSinceEpoch() - logged.startedMs);
        fields.insert(QStringLiteral("temperature"), logged.temperature);
        fields.insert(QStringLiteral("max_side"), logged.maxSide);
        fields.insert(QStringLiteral("image_bytes"), logged.imageData.size());
        if (!error.isEmpty())
            fields.insert(QStringLiteral("error"), error);
        m_log->add(error.isEmpty() ? int(RequestLog::Info) : int(RequestLog::Error),
                   QStringLiteral("ocr-vision"), fields, logged.prompt, text);
    }

    if (!error.isEmpty()) {
        m_requests[id].visionError = error;
        const Request &request = m_requests.value(id);
        if (request.fallbackType == QLatin1String("tesseract"))
            startTesseract(id, true);
        else
            finishWithError(id, error);
        return;
    }
    finishOk(id, text);
}

void Ocr::startTesseract(const QString &id, bool fallback)
{
    if (!m_requests.contains(id))
        return;
    Request &request = m_requests[id];
    request.tesseractFallback = fallback;

    QString executable = (fallback ? request.fallbackPath : request.path).trimmed();
    if (executable.isEmpty())
        executable = QStringLiteral("tesseract");
    const QFileInfo info(executable);
    QString resolved;
    if (info.isAbsolute()) {
        if (info.isFile() && info.isExecutable())
            resolved = info.absoluteFilePath();
    } else {
        resolved = QStandardPaths::findExecutable(executable);
    }
    if (resolved.isEmpty()) {
        failTesseract(id, QCoreApplication::translate("Ocr", "tesseract не найден: %1")
                              .arg(executable));
        return;
    }

    QString lang = request.lang;
    if (lang.isEmpty())
        lang = QStringLiteral("eng");

    // tesseract читает все -l языки из одного каталога. Если профиль указал
    // каталог tessdata (или языки скачаны в каталог приложения), передаём его
    // явно — системная установка языков не нужна.
    QStringList languages;
    for (const QString &part : lang.split(QLatin1Char('+'), Qt::SkipEmptyParts)) {
        const QString code = part.trimmed();
        if (!code.isEmpty())
            languages << code;
    }
    QString tessdataDir = TesseractData::dataDir(resolved, languages, request.tessdataDir,
                                                 request.useSystemTessdata);
    if (tessdataDir.isEmpty() && !request.useSystemTessdata) {
        // Системные данные отключены: явно отдаём tesseract локальный каталог,
        // чтобы он не подхватил системный по умолчанию. Если языка нет —
        // получим понятное «language not found».
        tessdataDir = request.tessdataDir.trimmed().isEmpty()
                          ? TesseractData::appDir()
                          : request.tessdataDir.trimmed();
        QDir().mkpath(tessdataDir);
    }

    setStage(id, QStringLiteral("tesseract"));

    // Подготовка картинки (контраст/инверсия/увеличение). Если не удалась,
    // tesseract читает оригинал.
    if (!request.preparedImagePath.isEmpty()) {
        QFile::remove(request.preparedImagePath);
        request.preparedImagePath.clear();
    }
    QString imagePath = request.imagePath;
    if (request.preprocess) {
        const QString prepared = prepareTesseractImage(request.imagePath);
        if (!prepared.isEmpty()) {
            request.preparedImagePath = prepared;
            imagePath = prepared;
        }
    }

    auto *process = new QProcess(this);
    request.process = process;
    auto *timer = new QTimer(this);
    request.timer = timer;
    timer->setSingleShot(true);

    connect(timer, &QTimer::timeout, this, [this, id, process, timer]() {
        if (!m_requests.contains(id) || m_requests.value(id).process != process)
            return;
        m_requests[id].process = nullptr;
        m_requests[id].timer = nullptr;
        timer->deleteLater();
        process->disconnect(this);
        process->kill();
        process->deleteLater();
        failTesseract(id, QCoreApplication::translate("Ocr", "tesseract не ответил за %1 с")
                              .arg(m_requests.value(id).fallbackTimeoutSec));
    });

    connect(process, &QProcess::finished, this,
            [this, id, process, timer](int exitCode, QProcess::ExitStatus) {
                if (!m_requests.contains(id) || m_requests.value(id).process != process) {
                    process->deleteLater();
                    return;
                }
                const bool wasFallback = m_requests.value(id).tesseractFallback;
                const QByteArray out = process->readAllStandardOutput();
                const QByteArray err = process->readAllStandardError();
                m_requests[id].process = nullptr;
                m_requests[id].timer = nullptr;
                timer->stop();
                timer->deleteLater();
                process->deleteLater();
                finishTesseract(id, wasFallback, exitCode, out, err);
            });

    timer->start((fallback ? request.fallbackTimeoutSec : request.timeoutSec) * 1000);
    QStringList arguments{imagePath, QStringLiteral("stdout")};
    if (!tessdataDir.isEmpty()) {
        arguments << QStringLiteral("--tessdata-dir") << tessdataDir;
    }
    arguments << QStringLiteral("-l") << lang << QStringLiteral("--psm") << QStringLiteral("3");
    request.tesseractExecutable = resolved;
    request.tesseractLang = lang;
    request.startedMs = QDateTime::currentMSecsSinceEpoch();
    process->start(resolved, arguments);
}

void Ocr::finishTesseract(const QString &id, bool fallback, int exitCode, const QByteArray &out,
                          const QByteArray &err)
{
    if (!m_requests.contains(id))
        return;

    QString text = QString::fromUtf8(out).trimmed();
    if (exitCode != 0 || text.isEmpty()) {
        QString message = QString::fromUtf8(err).trimmed();
        if (message.isEmpty())
            message = QCoreApplication::translate("Ocr", "текст не найден");
        failTesseract(id, message);
        return;
    }

    Request &request = m_requests[id];
    if (m_log != nullptr) {
        QJsonObject fields;
        fields.insert(QStringLiteral("engine"), QStringLiteral("tesseract"));
        fields.insert(QStringLiteral("executable"), request.tesseractExecutable);
        fields.insert(QStringLiteral("languages"), request.tesseractLang);
        fields.insert(QStringLiteral("mode"),
                      fallback ? QStringLiteral("fallback") : QStringLiteral("primary"));
        fields.insert(QStringLiteral("exit"), exitCode);
        fields.insert(QStringLiteral("chars"), text.size());
        if (request.startedMs > 0)
            fields.insert(QStringLiteral("ms"),
                          QDateTime::currentMSecsSinceEpoch() - request.startedMs);
        m_log->add(int(RequestLog::Info), QStringLiteral("ocr-tesseract"), fields,
                   QString(), text);
    }
    // Пост-обработка — только когда картинку читала ИИ-модель, а tesseract
    // был страховкой: у primary-tesseract профиля нет промпта для модели.
    if (fallback && request.postProcessOcr && request.type != QLatin1String("tesseract")) {
        request.ocrText = text;
        startPostProcess(id);
        return;
    }
    finishOk(id, text);
}

void Ocr::failTesseract(const QString &id, const QString &message)
{
    if (!m_requests.contains(id))
        return;
    const Request &request = m_requests.value(id);
    if (m_log != nullptr) {
        QJsonObject fields;
        fields.insert(QStringLiteral("engine"), QStringLiteral("tesseract"));
        fields.insert(QStringLiteral("executable"), request.tesseractExecutable);
        fields.insert(QStringLiteral("languages"), request.tesseractLang);
        fields.insert(QStringLiteral("mode"),
                      request.tesseractFallback ? QStringLiteral("fallback")
                                                : QStringLiteral("primary"));
        fields.insert(QStringLiteral("error"), message);
        if (request.startedMs > 0)
            fields.insert(QStringLiteral("ms"),
                          QDateTime::currentMSecsSinceEpoch() - request.startedMs);
        m_log->add(int(RequestLog::Error), QStringLiteral("ocr-tesseract"), fields);
    }
    if (request.tesseractFallback && !request.forceTesseract) {
        const QString vision = request.visionError.isEmpty()
                                   ? QCoreApplication::translate("Ocr", "ошибка")
                                   : request.visionError;
        finishWithError(id, QCoreApplication::translate("Ocr", "ИИ: %1; tesseract: %2")
                                .arg(vision, message));
        return;
    }
    finishWithError(id, message);
}

void Ocr::startPostProcess(const QString &id)
{
    const auto it = m_requests.find(id);
    if (it == m_requests.end())
        return;
    Request &request = *it;
    // У primary-tesseract профиля нет промпта для модели.
    if (request.type == QLatin1String("tesseract") || request.ocrText.isEmpty()) {
        finishOk(id, request.ocrText);
        return;
    }

    // Ключ провайдера: из кэша сразу, иначе load() и продолжение по loaded.
    const QString &providerId = request.providerId;
    if (!m_secrets || providerId.isEmpty() || m_secrets->isLoaded(providerId)) {
        sendPostProcess(id);
        return;
    }

    const QMetaObject::Connection connection =
        connect(m_secrets, &Secrets::loaded, this,
                [this, id, providerId](const QString &secretId, bool ok, const QString &error) {
                    if (!m_requests.contains(id))
                        return;
                    if (secretId != providerId)
                        return;
                    if (!ok) {
                        // Keyring недоступен — пробуем без ключа, не падаем.
                        qWarning("FlexiTranslate: ключ провайдера недоступен: %s",
                                 qPrintable(error));
                    }
                    disconnect(m_requests.value(id).keyConnection);
                    m_requests[id].keyConnection = {};
                    sendPostProcess(id);
                });
    m_requests[id].keyConnection = connection;
    m_secrets->load(providerId);
}

void Ocr::sendPostProcess(const QString &id)
{
    const auto it = m_requests.find(id);
    if (it == m_requests.end())
        return;
    Request &request = *it;
    if (request.ocrText.isEmpty()) {
        finishOk(id, request.ocrText);
        return;
    }

    if (normalizeUrl(request.url).isEmpty() || request.model.isEmpty()) {
        finishOk(id, request.ocrText);
        return;
    }

    // Промпт пост-обработки: модель получает текст, а не картинку, поэтому у
    // него отдельный шаблон (пусто — старый prompt для совместимости).
    const QString prompt =
        renderWithText(request.postPrompt.isEmpty() ? request.prompt : request.postPrompt,
                       request.ocrText);
    const QString key = m_secrets ? m_secrets->cached(request.providerId).trimmed() : QString();

    QJsonObject message;
    message.insert(QStringLiteral("role"), QStringLiteral("user"));
    message.insert(QStringLiteral("content"), prompt);
    QJsonArray messages;
    messages.append(message);

    QJsonObject body;
    body.insert(QStringLiteral("model"), request.model);
    body.insert(QStringLiteral("messages"), messages);
    body.insert(QStringLiteral("stream"), false);
    // Нативный Ollama: температура живёт в options, а не в корне тела.
    if (request.type == QLatin1String("ollama")) {
        QJsonObject options;
        options.insert(QStringLiteral("temperature"), request.temperature);
        body.insert(QStringLiteral("options"), options);
    } else {
        body.insert(QStringLiteral("temperature"), request.temperature);
    }
    // Ключи отключения thinking: у каждого провайдера свои (B-08).
    const QJsonObject reasoning = aiReasoningFields(request.type, request.disableReasoning);
    for (auto it = reasoning.begin(); it != reasoning.end(); ++it)
        body.insert(it.key(), it.value());

    QNetworkRequest networkRequest{QUrl(aiChatEndpoint(request.type, normalizeUrl(request.url)))};
    networkRequest.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("FlexiTranslate/0.1"));
    networkRequest.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    networkRequest.setTransferTimeout(request.timeoutSec * 1000);
    if (!key.isEmpty())
        networkRequest.setRawHeader("Authorization", "Bearer " + key.toUtf8());
    request.startedMs = QDateTime::currentMSecsSinceEpoch();

    setStage(id, QStringLiteral("post"));

    QNetworkReply *reply =
        m_nam->post(networkRequest, QJsonDocument(body).toJson(QJsonDocument::Compact));
    request.reply = reply;
    connect(reply, &QNetworkReply::finished, this, [this, id, reply]() {
        if (!m_requests.contains(id) || m_requests.value(id).reply != reply) {
            reply->deleteLater();
            return;
        }
        m_requests[id].reply = nullptr;
        handlePostReply(id, reply);
    });
}

void Ocr::handlePostReply(const QString &id, QNetworkReply *reply)
{
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    const QNetworkReply::NetworkError networkError = reply->error();
    const QByteArray payload = reply->readAll();
    reply->deleteLater();

    if (!m_requests.contains(id))
        return;

    QString text;
    if (networkError == QNetworkReply::NoError && status >= 200 && status < 300) {
        QJsonParseError parseError{};
        const QJsonDocument doc = QJsonDocument::fromJson(payload, &parseError);
        if (parseError.error == QJsonParseError::NoError)
            text = aiCleanReply(aiResponseText(doc).text);
    }

    // Пост-обработка — необязательный шаг: при ошибке отдаём сырой OCR-текст.
    if (m_log != nullptr && m_requests.contains(id)) {
        const Request logged = m_requests.value(id);
        QJsonObject fields;
        fields.insert(QStringLiteral("type"), logged.type);
        fields.insert(QStringLiteral("endpoint"),
                      aiChatEndpoint(logged.type, normalizeUrl(logged.url)));
        fields.insert(QStringLiteral("model"), logged.model);
        if (status > 0)
            fields.insert(QStringLiteral("status"), status);
        if (logged.startedMs > 0)
            fields.insert(QStringLiteral("ms"),
                          QDateTime::currentMSecsSinceEpoch() - logged.startedMs);
        fields.insert(QStringLiteral("temperature"), logged.temperature);
        if (text.isEmpty())
            fields.insert(QStringLiteral("note"),
                          QStringLiteral("пост-обработка без результата, отдан OCR-текст"));
        m_log->add(text.isEmpty() ? int(RequestLog::Warn) : int(RequestLog::Info),
                   QStringLiteral("ocr-post"), fields, logged.postPrompt, text);
    }

    if (text.isEmpty()) {
        finishOk(id, m_requests.value(id).ocrText);
        return;
    }
    finishOk(id, text);
}

void Ocr::setStage(const QString &id, const QString &stage)
{
    if (!m_requests.contains(id))
        return;
    m_requests[id].stage = stage;
    emit stageChanged(id, stage);
}

void Ocr::finishOk(const QString &id, const QString &text)
{
    if (!m_requests.contains(id))
        return;
    // Копия: text может ссылаться на поле Request, а cleanup() удаляет запись
    // из m_requests — иначе получим висячую ссылку и мусор в результате.
    const QString result = text;
    cleanup(id);
    emit finished(id, true, result, QString());
}

void Ocr::finishWithError(const QString &id, const QString &error)
{
    if (!m_requests.contains(id))
        return;
    cleanup(id);
    emit finished(id, false, QString(), error);
}

void Ocr::abort(const QString &requestId)
{
    cleanup(requestId);
}

void Ocr::cleanup(const QString &id)
{
    const auto it = m_requests.find(id);
    if (it == m_requests.end())
        return;
    Request &request = *it;
    if (request.keyConnection)
        disconnect(request.keyConnection);
    if (request.reply) {
        request.reply->disconnect(this);
        request.reply->abort();
        request.reply->deleteLater();
    }
    if (request.timer) {
        request.timer->stop();
        request.timer->deleteLater();
    }
    if (request.process) {
        request.process->disconnect(this);
        request.process->kill();
        request.process->deleteLater();
    }
    if (!request.preparedImagePath.isEmpty())
        QFile::remove(request.preparedImagePath);
    m_requests.erase(it);
}

void Ocr::failLater(const QString &id, const QString &error)
{
    // После возврата из process(): QML успевает сохранить pending id.
    QTimer::singleShot(0, this, [this, id, error]() {
        emit finished(id, false, QString(), error);
    });
}
