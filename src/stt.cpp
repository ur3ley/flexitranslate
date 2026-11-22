// SPDX-License-Identifier: GPL-3.0-or-later
#include "stt.h"

#include "requestlog.h"

#ifdef FLT_HAVE_STT_LOCAL
#include "transcribe.h"
#include "transcribe/vad.h"
#endif

#include <QAudioBuffer>
#include <QAudioDecoder>
#include <QAudioFormat>
#include <QCoreApplication>
#include <QDateTime>
#include <QDebug>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QLoggingCategory>
#include <QProcess>
#include <QRunnable>
#include <QStandardPaths>
#include <QStringList>
#include <QThreadPool>
#include <QTimer>
#include <QUrl>
#include <QUuid>

#include <cmath>
#include <cstring>
#include <mutex>

Q_LOGGING_CATEGORY(lcStt, "flexitranslate.stt")

namespace {

constexpr double kPi = 3.14159265358979323846;
// 16 kHz is the only rate transcribe.cpp accepts; everything below converts to it.
constexpr int kRate = 16000;
// Above this duration the audio is cut at pauses with the Silero VAD.
constexpr double kVadThresholdSec = 30.0;

QString tr(const char *text)
{
    return QCoreApplication::translate("Stt", text);
}

// Profile command: an absolute path must be a real executable, a bare name is
// looked up in PATH. An empty command means "handy" from PATH.
QString resolveExecutable(const QString &command)
{
    const QString trimmed = command.trimmed();
    if (trimmed.isEmpty())
        return QStandardPaths::findExecutable(QStringLiteral("handy"));
    const QFileInfo info(trimmed);
    if (info.isAbsolute())
        return (info.isFile() && info.isExecutable()) ? info.absoluteFilePath() : QString();
    return QStandardPaths::findExecutable(trimmed);
}

// <temp>/flexitranslate, owner-only (0700) — the WAV contains the user's speech.
QString prepareTempDir()
{
    const QString dir = QDir::temp().filePath(QStringLiteral("flexitranslate"));
    if (!QDir().mkpath(dir))
        return QString();
    QFile::setPermissions(dir, QFileDevice::ReadOwner | QFileDevice::WriteOwner
                                   | QFileDevice::ExeOwner);
    return dir;
}

// Last non-empty line, optionally only one starting with prefix
// (stderr of handy ends with "error: ...").
QString lastLine(const QByteArray &data, const QString &prefix = QString())
{
    const QStringList lines = QString::fromUtf8(data).split(QLatin1Char('\n'));
    for (int i = lines.size() - 1; i >= 0; --i) {
        const QString line = lines.at(i).trimmed();
        if (line.isEmpty())
            continue;
        if (prefix.isEmpty() || line.startsWith(prefix, Qt::CaseInsensitive))
            return line;
    }
    return QString();
}

// Result of `handy --json`: a single JSON object line on stdout. Keys come in
// arbitrary order, so it is parsed as a document, never with a regex.
bool parseResult(const QByteArray &out, QString *text, QString *error)
{
    QByteArray json;
    const QStringList lines = QString::fromUtf8(out).split(QLatin1Char('\n'));
    for (int i = lines.size() - 1; i >= 0; --i) {
        const QString line = lines.at(i).trimmed();
        if (line.startsWith(QLatin1Char('{'))) {
            json = line.toUtf8();
            break;
        }
    }
    if (json.isEmpty()) {
        *error = tr("Handy не вернул JSON с расшифровкой");
        return false;
    }

    QJsonParseError parseError{};
    const QJsonDocument doc = QJsonDocument::fromJson(json, &parseError);
    if (parseError.error != QJsonParseError::NoError || !doc.isObject()) {
        *error = tr("некорректный ответ Handy: %1").arg(parseError.errorString());
        return false;
    }
    const QJsonValue value = doc.object().value(QStringLiteral("text"));
    if (!value.isString()) {
        *error = tr("в ответе Handy нет текста");
        return false;
    }
    *text = value.toString();
    return true;
}

// One interleaved sample of any Qt audio format as float in [-1, 1].
float sampleAt(const char *data, qsizetype index, QAudioFormat::SampleFormat format)
{
    switch (format) {
    case QAudioFormat::UInt8: {
        const auto value = static_cast<quint8>(data[index]);
        return (float(value) - 128.0f) / 128.0f;
    }
    case QAudioFormat::Int16: {
        qint16 value = 0;
        std::memcpy(&value, data + index * 2, sizeof(value));
        return float(value) / 32768.0f;
    }
    case QAudioFormat::Int32: {
        qint32 value = 0;
        std::memcpy(&value, data + index * 4, sizeof(value));
        return float(double(value) / 2147483648.0);
    }
    case QAudioFormat::Float: {
        float value = 0.0f;
        std::memcpy(&value, data + index * 4, sizeof(value));
        return value;
    }
    default:
        return 0.0f;
    }
}

// Channel downmix of one decoder buffer. The rate is kept as-is: resampling
// happens once over the whole recording (see resampleToRate).
QVector<float> bufferToMono(const QAudioBuffer &buffer)
{
    const QAudioFormat format = buffer.format();
    const int channels = format.channelCount();
    const qsizetype frames = buffer.frameCount();
    if (channels <= 0 || frames <= 0)
        return {};
    const char *data = buffer.constData<char>();
    if (data == nullptr)
        return {};

    QVector<float> mono(frames);
    for (qsizetype frame = 0; frame < frames; ++frame) {
        float sum = 0.0f;
        for (int channel = 0; channel < channels; ++channel)
            sum += sampleAt(data, frame * channels + channel, format.sampleFormat());
        mono[frame] = sum / float(channels);
    }
    return mono;
}

// Windowed-sinc (Blackman) resampler. Only used when the decoder could not
// deliver 16 kHz itself; quality is enough for ASR and it keeps the project
// free of an extra DSP dependency.
QVector<float> resampleToRate(const QVector<float> &in, int inRate, int outRate)
{
    if (in.isEmpty() || inRate <= 0 || outRate <= 0 || inRate == outRate)
        return in;
    const double ratio = double(outRate) / double(inRate);
    const qsizetype outCount = qsizetype(std::llround(double(in.size()) * ratio));
    if (outCount <= 0)
        return {};

    QVector<float> out(outCount);
    constexpr int half = 12; // 24 taps
    for (qsizetype i = 0; i < outCount; ++i) {
        const double t = double(i) / ratio;
        const int center = int(std::floor(t));
        double acc = 0.0;
        double weightSum = 0.0;
        for (int k = center - half + 1; k <= center + half; ++k) {
            if (k < 0 || k >= in.size())
                continue;
            const double x = t - double(k);
            const double sinc = std::abs(x) < 1e-9 ? 1.0 : std::sin(kPi * x) / (kPi * x);
            const double window = 0.42 + 0.5 * std::cos(kPi * x / half)
                                + 0.08 * std::cos(2.0 * kPi * x / half);
            acc += double(in[k]) * sinc * window;
            weightSum += sinc * window;
        }
        out[i] = weightSum != 0.0 ? float(acc / weightSum) : 0.0f;
    }
    return out;
}

// Minimal RIFF reader for the ffmpeg fallback (ffmpeg writes pcm_s16le mono
// 16 kHz, but 8/16/32-bit PCM and float32 are accepted for completeness).
bool readWavPcm(const QString &path, QVector<float> *pcm, int *rate, QString *error)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        *error = tr("не удалось открыть WAV: %1").arg(file.errorString());
        return false;
    }
    const QByteArray riff = file.read(12);
    if (riff.size() < 12 || !riff.startsWith("RIFF") || riff.mid(8, 4) != "WAVE") {
        *error = tr("некорректный WAV-файл");
        return false;
    }

    int channels = 0;
    int bits = 0;
    int format = 0;
    int sampleRate = 0;
    QByteArray data;
    while (!file.atEnd()) {
        const QByteArray id = file.read(4);
        const QByteArray sizeBytes = file.read(4);
        if (id.size() < 4 || sizeBytes.size() < 4)
            break;
        quint32 size = 0;
        std::memcpy(&size, sizeBytes.constData(), sizeof(size));
        if (id == "fmt ") {
            const QByteArray chunk = file.read(qMin<quint32>(size, 40));
            if (chunk.size() >= 16) {
                quint16 tag = 0;
                quint16 channelCount = 0;
                quint32 samplesPerSec = 0;
                quint16 blockAlign = 0;
                quint16 bitsPerSample = 0;
                std::memcpy(&tag, chunk.constData(), 2);
                std::memcpy(&channelCount, chunk.constData() + 2, 2);
                std::memcpy(&samplesPerSec, chunk.constData() + 4, 4);
                std::memcpy(&blockAlign, chunk.constData() + 12, 2);
                std::memcpy(&bitsPerSample, chunk.constData() + 14, 2);
                Q_UNUSED(blockAlign)
                format = tag;
                channels = channelCount;
                sampleRate = int(samplesPerSec);
                bits = bitsPerSample;
            }
            if (size % 2 == 1)
                file.seek(file.pos() + 1);
        } else if (id == "data") {
            data = file.read(size);
            break;
        } else {
            file.seek(file.pos() + size + (size % 2));
        }
    }

    if (channels <= 0 || sampleRate <= 0 || data.isEmpty()) {
        *error = tr("в WAV нет звуковых данных");
        return false;
    }
    // 0xFFFE (WAVE_FORMAT_EXTENSIBLE) is still plain PCM underneath.
    const bool isFloat = format == 3 || (format == 0xFFFE && bits == 32);
    const bool isPcm = format == 1 || format == 0xFFFE;
    if (!isPcm && !isFloat) {
        *error = tr("неподдерживаемый формат WAV");
        return false;
    }

    const int bytes = bits / 8;
    if (bytes <= 0) {
        *error = tr("неподдерживаемая разрядность WAV");
        return false;
    }
    const qsizetype frames = data.size() / (bytes * channels);
    pcm->resize(frames);
    const char *raw = data.constData();
    for (qsizetype frame = 0; frame < frames; ++frame) {
        float sum = 0.0f;
        for (int channel = 0; channel < channels; ++channel) {
            const qsizetype index = (frame * channels + channel) * bytes;
            if (isFloat && bytes == 4) {
                float value = 0.0f;
                std::memcpy(&value, raw + index, sizeof(value));
                sum += value;
            } else if (bytes == 2) {
                qint16 value = 0;
                std::memcpy(&value, raw + index, sizeof(value));
                sum += float(value) / 32768.0f;
            } else if (bytes == 4) {
                qint32 value = 0;
                std::memcpy(&value, raw + index, sizeof(value));
                sum += float(double(value) / 2147483648.0);
            } else {
                sum += (float(static_cast<quint8>(raw[index])) - 128.0f) / 128.0f;
            }
        }
        (*pcm)[frame] = sum / float(channels);
    }
    *rate = sampleRate;
    return true;
}

#ifdef FLT_HAVE_STT_LOCAL

// Static build: backend init is a no-op, but calling it keeps the code valid
// for a shared/dynamic build of the vendored library too.
void ensureBackends()
{
    static std::once_flag once;
    std::call_once(once, []() { transcribe_init_backends_default(); });
}

QString statusText(transcribe_status status)
{
    const char *text = transcribe_status_string(status);
    return text != nullptr ? QString::fromUtf8(text) : QStringLiteral("unknown");
}

// Silero VAD model: next to the ASR model first, then the app data dir, then
// the copy shipped with the Handy package (if installed).
QString findVadModel(const QString &asrModel)
{
    QStringList names{QStringLiteral("silero-vad*.gguf")};
    const QDir asrDir = QFileInfo(asrModel).absoluteDir();
    const QStringList near =
        asrDir.entryList(names, QDir::Files | QDir::Readable, QDir::Name);
    if (!near.isEmpty())
        return asrDir.filePath(near.first());

    const QString appDir =
        QDir(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation))
            .filePath(QStringLiteral("flexitranslate/models"));
    const QStringList app =
        QDir(appDir).entryList(names, QDir::Files | QDir::Readable, QDir::Name);
    if (!app.isEmpty())
        return QDir(appDir).filePath(app.first());

    const QString handyDir = QStringLiteral("/usr/lib/Handy/resources/models");
    const QStringList handy =
        QDir(handyDir).entryList(names, QDir::Files | QDir::Readable, QDir::Name);
    if (!handy.isEmpty())
        return QDir(handyDir).filePath(handy.first());
    return QString();
}

#endif // FLT_HAVE_STT_LOCAL

} // namespace

Stt::Stt(RequestLog *log, QObject *parent)
    : QObject(parent)
    , m_log(log)
{
    // One worker thread: the model cache is shared between requests and the
    // vendored sessions are single-threaded.
    m_pool = new QThreadPool(this);
    m_pool->setMaxThreadCount(1);
    m_pool->setExpiryTimeout(60000);
}

Stt::~Stt()
{
    const auto ids = m_requests.keys();
    for (const QString &id : ids)
        cleanup(id);
    // cleanup() only raises abort flags; wait for the worker to let go of the
    // models before freeing them.
    if (m_pool != nullptr)
        m_pool->waitForDone();
#ifdef FLT_HAVE_STT_LOCAL
    if (m_asr.model != nullptr)
        transcribe_model_free(m_asr.model);
    if (m_vad.model != nullptr)
        transcribe_model_free(m_vad.model);
    m_asr = ModelSlot{};
    m_vad = ModelSlot{};
#endif
}

QString Stt::process(const QVariantMap &params)
{
    const QString id = QStringLiteral("s%1").arg(++m_counter);

    Request request;
    request.engine = params.value(QStringLiteral("engine")).toString().trimmed();
    if (request.engine != QLatin1String("transcribecpp"))
        request.engine = QStringLiteral("handy");
    request.path = params.value(QStringLiteral("path")).toString().trimmed();
    request.command = params.value(QStringLiteral("command")).toString().trimmed();
    request.model = params.value(QStringLiteral("model")).toString().trimmed();
    request.language = params.value(QStringLiteral("language")).toString().trimmed();
    request.timeoutSec = qBound(1, params.value(QStringLiteral("timeoutSec"), 300).toInt(), 3600);

    if (request.path.isEmpty() || !QFileInfo::exists(request.path)
        || !QFileInfo(request.path).isFile()) {
        failLater(id, tr("аудиофайл не найден"));
        return id;
    }

    if (request.engine == QLatin1String("handy")) {
        request.executable = resolveExecutable(request.command);
        if (request.executable.isEmpty()) {
            const QString name =
                request.command.isEmpty() ? QStringLiteral("handy") : request.command;
            failLater(id, tr("команда не найдена: %1").arg(name));
            return id;
        }
        // Handy accepts only WAV 16 kHz mono: any input goes through ffmpeg.
        request.ffmpeg = QStandardPaths::findExecutable(QStringLiteral("ffmpeg"));
        if (request.ffmpeg.isEmpty()) {
            failLater(id, tr("не найдена команда ffmpeg (нужна для конвертации в WAV 16 кГц)"));
            return id;
        }
        const QString dir = prepareTempDir();
        if (dir.isEmpty()) {
            failLater(id, tr("не удалось создать временный каталог"));
            return id;
        }
        request.wavPath = QDir(dir).filePath(
            QStringLiteral("stt-%1.wav").arg(QUuid::createUuid().toString(QUuid::WithoutBraces)));
    } else {
#ifndef FLT_HAVE_STT_LOCAL
        failLater(id, tr("приложение собрано без локального STT-движка (FLT_STT_LOCAL=OFF)"));
        return id;
#else
        if (request.model.isEmpty()) {
            failLater(id, tr("не задан путь к модели (.gguf) в профиле провайдера"));
            return id;
        }
        const QFileInfo model(request.model);
        if (!model.isFile() || !model.isReadable()) {
            failLater(id, tr("файл модели не найден: %1").arg(request.model));
            return id;
        }
        request.model = model.absoluteFilePath();
#endif
    }
    request.startedMs = QDateTime::currentMSecsSinceEpoch();

    m_requests.insert(id, request);
    // Start after returning to QML: the pending id is stored before the signals.
    QTimer::singleShot(0, this, [this, id]() {
        if (!m_requests.contains(id))
            return;
        // One timer bounds the whole request (decode + transcribe).
        auto *timer = new QTimer(this);
        timer->setSingleShot(true);
        m_requests[id].timer = timer;
        connect(timer, &QTimer::timeout, this, [this, id, timer]() {
            if (!m_requests.contains(id) || m_requests.value(id).timer != timer)
                return;
            m_requests[id].timer = nullptr;
            timer->deleteLater();
            if (QProcess *process = m_requests.value(id).process) {
                m_requests[id].process = nullptr;
                process->disconnect(this);
                process->kill();
                process->deleteLater();
            }
            finishWithError(id, tr("таймаут расшифровки"));
        });
        timer->start(m_requests.value(id).timeoutSec * 1000);
        if (m_requests.value(id).engine == QLatin1String("transcribecpp"))
            startLocal(id);
        else
            startConvert(id);
    });
    return id;
}

void Stt::startConvert(const QString &id)
{
    if (!m_requests.contains(id))
        return;

    // ffmpeg is the primary path for "handy" and the fallback for the local
    // engine (an exotic codec the Qt decoder cannot open).
    if (m_requests.value(id).ffmpeg.isEmpty())
        m_requests[id].ffmpeg = QStandardPaths::findExecutable(QStringLiteral("ffmpeg"));
    if (m_requests.value(id).ffmpeg.isEmpty()) {
        finishWithError(id, tr("не найдена команда ffmpeg (нужна для конвертации аудио)"));
        return;
    }
    if (m_requests.value(id).wavPath.isEmpty()) {
        const QString dir = prepareTempDir();
        if (dir.isEmpty()) {
            finishWithError(id, tr("не удалось создать временный каталог"));
            return;
        }
        m_requests[id].wavPath = QDir(dir).filePath(
            QStringLiteral("stt-%1.wav").arg(QUuid::createUuid().toString(QUuid::WithoutBraces)));
    }
    setStage(id, QStringLiteral("convert"));

    const QString ffmpeg = m_requests.value(id).ffmpeg;
    const QString source = m_requests.value(id).path;
    const QString wav = m_requests.value(id).wavPath;

    auto *process = new QProcess(this);
    m_requests[id].process = process;
    // FailedToStart does not emit QProcess::finished — otherwise the timeout
    // would be the only way out.
    connect(process, &QProcess::errorOccurred, this,
            [this, id, process](QProcess::ProcessError error) {
                if (error != QProcess::FailedToStart)
                    return;
                if (!m_requests.contains(id) || m_requests.value(id).process != process)
                    return;
                process->disconnect(this);
                m_requests[id].process = nullptr;
                process->deleteLater();
                finishWithError(id, tr("не удалось запустить %1").arg(process->program()));
            });
    connect(process, &QProcess::finished, this,
            [this, id, process](int exitCode, QProcess::ExitStatus) {
                if (!m_requests.contains(id) || m_requests.value(id).process != process) {
                    process->deleteLater();
                    return;
                }
                const QByteArray err = process->readAllStandardError();
                m_requests[id].process = nullptr;
                process->deleteLater();
                if (exitCode != 0 || !QFileInfo::exists(m_requests.value(id).wavPath)) {
                    const QString tail = lastLine(err);
                    finishWithError(id, tail.isEmpty()
                                            ? tr("не удалось конвертировать аудио")
                                            : tr("не удалось конвертировать аудио: %1").arg(tail));
                    return;
                }
                afterConvert(id);
            });

    // -nostdin: ffmpeg must not consume the app's stdin.
    process->start(ffmpeg,
                   {QStringLiteral("-nostdin"), QStringLiteral("-y"), QStringLiteral("-loglevel"),
                    QStringLiteral("error"), QStringLiteral("-i"), source,
                    QStringLiteral("-ac"), QStringLiteral("1"), QStringLiteral("-ar"),
                    QStringLiteral("16000"), QStringLiteral("-c:a"), QStringLiteral("pcm_s16le"),
                    wav});
}

void Stt::afterConvert(const QString &id)
{
    if (!m_requests.contains(id))
        return;
    if (m_requests.value(id).engine != QLatin1String("transcribecpp")) {
        startTranscribe(id);
        return;
    }

    QVector<float> pcm;
    int rate = kRate;
    QString error;
    if (!readWavPcm(m_requests.value(id).wavPath, &pcm, &rate, &error) || pcm.isEmpty()) {
        finishWithError(id, error.isEmpty() ? tr("в аудиофайле нет звука") : error);
        return;
    }
    m_requests[id].pcm = pcm;
    m_requests[id].pcmRate = rate;
    startLocalRun(id);
}

void Stt::startTranscribe(const QString &id)
{
    if (!m_requests.contains(id))
        return;
    const Request &request = m_requests.value(id);
    setStage(id, QStringLiteral("transcribe"));

    const QString executable = request.executable;
    const QString wav = request.wavPath;
    QStringList arguments{QStringLiteral("-f"), wav, QStringLiteral("--json")};
    // No --model: Handy uses the model selected in its own UI.
    if (!request.model.isEmpty())
        arguments << QStringLiteral("--model") << request.model;

    auto *process = new QProcess(this);
    m_requests[id].process = process;
    connect(process, &QProcess::errorOccurred, this,
            [this, id, process](QProcess::ProcessError error) {
                if (error != QProcess::FailedToStart)
                    return;
                if (!m_requests.contains(id) || m_requests.value(id).process != process)
                    return;
                process->disconnect(this);
                m_requests[id].process = nullptr;
                process->deleteLater();
                finishWithError(id, tr("не удалось запустить %1").arg(process->program()));
            });
    connect(process, &QProcess::finished, this,
            [this, id, process](int exitCode, QProcess::ExitStatus) {
                if (!m_requests.contains(id) || m_requests.value(id).process != process) {
                    process->deleteLater();
                    return;
                }
                const QByteArray out = process->readAllStandardOutput();
                const QByteArray err = process->readAllStandardError();
                m_requests[id].process = nullptr;
                process->deleteLater();
                finishTranscribe(id, exitCode, out, err);
            });

    process->start(executable, arguments);
}

void Stt::finishTranscribe(const QString &id, int exitCode, const QByteArray &out,
                           const QByteArray &err)
{
    if (!m_requests.contains(id))
        return;

    QString text;
    QString parseError;
    const bool parsed = exitCode == 0 && parseResult(out, &text, &parseError);
    // Handy logs to stderr, so its last "error: ..." line is the best hint.
    QString message = lastLine(err, QStringLiteral("error:"));
    if (message.isEmpty())
        message = lastLine(err);
    if (parsed && text.trimmed().isEmpty()) {
        finishWithError(id, tr("пустая расшифровка"));
        return;
    }
    if (!parsed) {
        if (message.isEmpty())
            message = parseError;
        if (message.isEmpty())
            message = tr("Handy не вернул расшифровку");
        finishWithError(id, message);
        return;
    }

    if (m_log != nullptr) {
        const Request &request = m_requests.value(id);
        QJsonObject fields;
        fields.insert(QStringLiteral("engine"), QStringLiteral("handy"));
        fields.insert(QStringLiteral("executable"), request.executable);
        if (!request.model.isEmpty())
            fields.insert(QStringLiteral("model"), request.model);
        fields.insert(QStringLiteral("exit"), exitCode);
        fields.insert(QStringLiteral("chars"), text.trimmed().size());
        if (request.startedMs > 0)
            fields.insert(QStringLiteral("ms"),
                          QDateTime::currentMSecsSinceEpoch() - request.startedMs);
        m_log->add(int(RequestLog::Info), QStringLiteral("stt-handy"), fields, QString(),
                   text.trimmed());
    }
    finishOk(id, text.trimmed());
}

// ---------------------------------------------------------------------------
// Local engine (transcribecpp): decode → worker thread → result
// ---------------------------------------------------------------------------

void Stt::startLocal(const QString &id)
{
    if (!m_requests.contains(id))
        return;
    setStage(id, QStringLiteral("convert"));
    startDecode(id);
}

void Stt::startDecode(const QString &id)
{
    if (!m_requests.contains(id))
        return;

    auto *decoder = new QAudioDecoder(this);
    m_requests[id].decoder = decoder;
    m_requests[id].pcm.clear();
    m_requests[id].pcmRate = kRate;
    m_requests[id].decodeFailed = false;

    // Ask the multimedia backend for exactly what the engine wants: the
    // ffmpeg backend resamples and downmixes on the fly.
    QAudioFormat format;
    format.setSampleRate(kRate);
    format.setChannelCount(1);
    format.setSampleFormat(QAudioFormat::Float);
    decoder->setAudioFormat(format);
    decoder->setSource(QUrl::fromLocalFile(m_requests.value(id).path));

    connect(decoder, &QAudioDecoder::bufferReady, this, [this, id, decoder]() {
        if (!m_requests.contains(id) || m_requests.value(id).decoder != decoder)
            return;
        const QAudioBuffer buffer = decoder->read();
        if (!buffer.isValid())
            return;
        const int rate = buffer.format().sampleRate();
        const QVector<float> mono = bufferToMono(buffer);
        if (mono.isEmpty())
            return;
        if (m_requests[id].pcm.isEmpty())
            m_requests[id].pcmRate = rate > 0 ? rate : kRate;
        m_requests[id].pcm += mono;
    });
    connect(decoder, &QAudioDecoder::finished, this, [this, id, decoder]() {
        if (!m_requests.contains(id) || m_requests.value(id).decoder != decoder)
            return;
        m_requests[id].decoder = nullptr;
        decoder->disconnect(this);
        decoder->deleteLater();
        afterDecode(id);
    });
    connect(decoder, QOverload<QAudioDecoder::Error>::of(&QAudioDecoder::error), this,
            [this, id, decoder](QAudioDecoder::Error) {
                if (!m_requests.contains(id) || m_requests.value(id).decoder != decoder)
                    return;
                const QString message = decoder->errorString();
                m_requests[id].decoder = nullptr;
                m_requests[id].decodeFailed = true;
                m_requests[id].pcm.clear();
                decoder->disconnect(this);
                decoder->deleteLater();
                if (!m_requests.contains(id))
                    return;
                qCWarning(lcStt) << "audio decode failed, falling back to ffmpeg:" << message;
                startConvert(id);
            });

    decoder->start();
}

void Stt::afterDecode(const QString &id)
{
    if (!m_requests.contains(id))
        return;
    if (m_requests.value(id).decodeFailed)
        return;
    if (m_requests.value(id).pcm.isEmpty()) {
        // Nothing decoded (unsupported container, empty stream): go through
        // ffmpeg, it understands more than Qt Multimedia.
        startConvert(id);
        return;
    }
    startLocalRun(id);
}

void Stt::startLocalRun(const QString &id)
{
    if (!m_requests.contains(id))
        return;
    setStage(id, QStringLiteral("transcribe"));

    if (!m_requests[id].local)
        m_requests[id].local = std::make_shared<LocalState>();
    const std::shared_ptr<LocalState> state = m_requests[id].local;
    const QString modelPath = m_requests.value(id).model;
    const QString language = m_requests.value(id).language;
    const int rate = m_requests.value(id).pcmRate;
    const QVector<float> pcm = m_requests.value(id).pcm;
    // The worker owns its copy of the audio; drop the main-thread one early.
    m_requests[id].pcm.clear();

#ifdef FLT_HAVE_STT_LOCAL
    m_pool->start(QRunnable::create([this, id, modelPath, language, pcm, rate, state]() {
        LocalOutcome outcome = runLocalBlocking(modelPath, language, pcm, rate, *state);
        if (state->aborted.load(std::memory_order_relaxed))
            outcome.aborted = true;
        // Back to the main thread: Stt and QML live there.
        QMetaObject::invokeMethod(
            this, [this, id, outcome]() { finishLocal(id, outcome); }, Qt::QueuedConnection);
    }));
#else
    Q_UNUSED(pcm)
    Q_UNUSED(rate)
    Q_UNUSED(state)
    LocalOutcome outcome;
    outcome.error = tr("приложение собрано без локального STT-движка (FLT_STT_LOCAL=OFF)");
    finishLocal(id, outcome);
#endif
}

#ifdef FLT_HAVE_STT_LOCAL

Stt::LocalOutcome Stt::runLocalBlocking(const QString &modelPath, const QString &language,
                                        const QVector<float> &pcm, int sampleRate,
                                        const LocalState &state)
{
    LocalOutcome outcome;
    outcome.audioSec = sampleRate > 0 ? double(pcm.size()) / double(sampleRate) : 0.0;
    if (pcm.isEmpty()) {
        outcome.error = tr("в аудиофайле нет звука");
        return outcome;
    }
    if (state.aborted.load(std::memory_order_relaxed)) {
        outcome.aborted = true;
        return outcome;
    }

    const QVector<float> audio = resampleToRate(pcm, sampleRate, kRate);
    if (audio.isEmpty()) {
        outcome.error = tr("в аудиофайле нет звука");
        return outcome;
    }
    ensureBackends();

    const auto abortCallback = [](void *userData) -> bool {
        return static_cast<const LocalState *>(userData)->aborted.load(
            std::memory_order_relaxed);
    };

    // --- model: one instance per path, reused between requests ---
    QElapsedTimer loadTimer;
    loadTimer.start();
    if (m_asr.model == nullptr || m_asr.path != modelPath) {
        if (m_asr.model != nullptr) {
            transcribe_model_free(m_asr.model);
            m_asr.model = nullptr;
            m_asr.path.clear();
        }
        struct transcribe_model_load_params loadParams;
        transcribe_model_load_params_init(&loadParams);
        transcribe_model *model = nullptr;
        const transcribe_status status = transcribe_model_load_file(
            QFile::encodeName(modelPath).constData(), &loadParams, &model);
        if (status != TRANSCRIBE_OK || model == nullptr) {
            outcome.error = tr("не удалось загрузить модель: %1").arg(statusText(status));
            return outcome;
        }
        m_asr.model = model;
        m_asr.path = modelPath;
    }
    outcome.loadMs = double(loadTimer.nsecsElapsed()) / 1.0e6;
    const char *backend = transcribe_model_backend(m_asr.model);
    outcome.backend = backend != nullptr ? QString::fromUtf8(backend) : QString();

    struct transcribe_session *session = nullptr;
    transcribe_status status = transcribe_session_init(m_asr.model, nullptr, &session);
    if (status != TRANSCRIBE_OK || session == nullptr) {
        outcome.error = tr("не удалось создать сессию распознавания: %1").arg(statusText(status));
        return outcome;
    }
    transcribe_set_abort_callback(session, abortCallback, const_cast<LocalState *>(&state));

    struct transcribe_run_params runParams;
    transcribe_run_params_init(&runParams);
    const QByteArray languageCode = language.toUtf8();
    if (!languageCode.isEmpty())
        runParams.language = languageCode.constData();

    QElapsedTimer runTimer;
    runTimer.start();
    QStringList parts;

    const auto runOne = [&](const float *data, int samples) -> bool {
        transcribe_status runStatus = transcribe_run(session, data, samples, &runParams);
        // Some models (GigaAM is Russian-only) reject an explicit language code
        // with "unsupported language". Retry once letting the model decide.
        if (runStatus != TRANSCRIBE_OK && runParams.language != nullptr
            && statusText(runStatus).contains(QStringLiteral("unsupported language"),
                                              Qt::CaseInsensitive)) {
            qCWarning(lcStt) << "model rejected language" << language
                             << "- retrying without it";
            runParams.language = nullptr;
            runStatus = transcribe_run(session, data, samples, &runParams);
        }
        if (runStatus != TRANSCRIBE_OK) {
            if (state.aborted.load(std::memory_order_relaxed)) {
                outcome.aborted = true;
                return false;
            }
            outcome.error = tr("не удалось распознать: %1").arg(statusText(runStatus));
            return false;
        }
        const char *text = transcribe_full_text(session);
        const QString part = text != nullptr ? QString::fromUtf8(text).trimmed() : QString();
        if (!part.isEmpty())
            parts << part;
        if (transcribe_was_truncated(session))
            outcome.truncated = true;
        return true;
    };

    // Long audio: cut at pauses with the Silero VAD (max 30 s per segment).
    QVector<QPair<int, int>> ranges;
    if (outcome.audioSec > kVadThresholdSec) {
        const QString vadPath = findVadModel(modelPath);
        if (vadPath.isEmpty()) {
            qCDebug(lcStt) << "VAD model not found; running long audio in one pass";
        } else {
            if (m_vad.model == nullptr || m_vad.path != vadPath) {
                if (m_vad.model != nullptr) {
                    transcribe_model_free(m_vad.model);
                    m_vad.model = nullptr;
                    m_vad.path.clear();
                }
                struct transcribe_model_load_params loadParams;
                transcribe_model_load_params_init(&loadParams);
                transcribe_model *vadModel = nullptr;
                if (transcribe_model_load_file(QFile::encodeName(vadPath).constData(),
                                               &loadParams, &vadModel)
                        == TRANSCRIBE_OK
                    && vadModel != nullptr) {
                    m_vad.model = vadModel;
                    m_vad.path = vadPath;
                }
                if (m_vad.model == nullptr) {
                    qCWarning(lcStt) << "VAD model failed to load:" << vadPath;
                } else {
                    qCDebug(lcStt) << "VAD model loaded:" << vadPath;
                }
            }
            if (m_vad.model != nullptr) {
                struct transcribe_vad_session *vad = nullptr;
                if (transcribe_vad_session_init(m_vad.model, nullptr, &vad) == TRANSCRIBE_OK
                    && vad != nullptr) {
                    transcribe_vad_set_abort_callback(vad, abortCallback,
                                                      const_cast<LocalState *>(&state));
                    struct transcribe_vad_params vadParams;
                    transcribe_vad_params_init(&vadParams);
                    vadParams.max_speech_ms = 30000;
                    QVector<QPair<int, int>> found;
                    if (transcribe_vad_run(vad, audio.constData(), int(audio.size()), &vadParams)
                        == TRANSCRIBE_OK) {
                        struct transcribe_vad_result vadResult;
                        transcribe_vad_result_init(&vadResult);
                        if (transcribe_vad_get_result(vad, &vadResult) == TRANSCRIBE_OK) {
                            constexpr int pad = kRate / 5; // 200 ms of context
                            for (int i = 0; i < vadResult.n_segments; ++i) {
                                struct transcribe_vad_segment segment;
                                transcribe_vad_segment_init(&segment);
                                if (transcribe_vad_get_segment(vad, i, &segment)
                                    != TRANSCRIBE_OK)
                                    continue;
                                const int start = qMax(0, int(segment.start_sample) - pad);
                                const int end =
                                    qMin(int(audio.size()), int(segment.end_sample) + pad);
                                if (end > start)
                                    found.append({start, end - start});
                            }
                        }
                    }
                    transcribe_vad_session_free(vad);
                    ranges = found;
                }
            }
            if (ranges.isEmpty())
                qCDebug(lcStt) << "VAD returned no segments; running long audio in one pass";
        }
    }

    if (ranges.isEmpty()) {
        outcome.segments = 1;
        if (!runOne(audio.constData(), int(audio.size()))) {
            transcribe_session_free(session);
            return outcome;
        }
    } else {
        outcome.segments = int(ranges.size());
        for (const auto &range : ranges) {
            if (state.aborted.load(std::memory_order_relaxed)) {
                outcome.aborted = true;
                break;
            }
            if (!runOne(audio.constData() + range.first, range.second))
                break;
        }
    }
    outcome.runMs = double(runTimer.nsecsElapsed()) / 1.0e6;
    transcribe_session_free(session);

    if (outcome.aborted) {
        parts.clear();
        return outcome;
    }
    if (!outcome.error.isEmpty()) {
        parts.clear();
        return outcome;
    }

    outcome.text = parts.join(QStringLiteral(" "));
    outcome.ok = !outcome.text.isEmpty();
    qCDebug(lcStt).nospace()
        << "transcribe: model=" << QFileInfo(modelPath).fileName()
        << " backend=" << outcome.backend << " audio=" << outcome.audioSec << "s"
        << " load=" << outcome.loadMs << "ms"
        << " run=" << outcome.runMs << "ms"
        << " rtf=" << (outcome.audioSec > 0.0 ? outcome.runMs / 1000.0 / outcome.audioSec : 0.0)
        << " segments=" << outcome.segments
        << " chars=" << outcome.text.size();
    return outcome;
}

#endif // FLT_HAVE_STT_LOCAL

void Stt::finishLocal(const QString &id, const LocalOutcome &outcome)
{
    // Gone already: aborted by the user or killed by the timeout — the worker
    // result must not reach QML.
    if (!m_requests.contains(id))
        return;
    if (outcome.aborted) {
        cleanup(id);
        return;
    }
    if (!outcome.ok) {
        // An empty transcription is a normal outcome of silence, not a crash.
        const QString error =
            outcome.error.isEmpty() ? tr("пустая расшифровка") : outcome.error;
        finishWithError(id, error);
        return;
    }

    const QString text = outcome.text.trimmed();
    if (text.isEmpty()) {
        finishWithError(id, tr("пустая расшифровка"));
        return;
    }

    if (m_log != nullptr) {
        const Request &request = m_requests.value(id);
        QJsonObject fields;
        fields.insert(QStringLiteral("engine"), QStringLiteral("transcribecpp"));
        fields.insert(QStringLiteral("model"), request.model);
        if (!outcome.backend.isEmpty())
            fields.insert(QStringLiteral("backend"), outcome.backend);
        fields.insert(QStringLiteral("audioSec"), outcome.audioSec);
        fields.insert(QStringLiteral("loadMs"), outcome.loadMs);
        fields.insert(QStringLiteral("runMs"), outcome.runMs);
        if (outcome.audioSec > 0.0)
            fields.insert(QStringLiteral("rtf"), outcome.runMs / 1000.0 / outcome.audioSec);
        fields.insert(QStringLiteral("segments"), outcome.segments);
        if (outcome.truncated)
            fields.insert(QStringLiteral("truncated"), true);
        fields.insert(QStringLiteral("chars"), text.size());
        if (request.startedMs > 0)
            fields.insert(QStringLiteral("ms"),
                          QDateTime::currentMSecsSinceEpoch() - request.startedMs);
        m_log->add(int(RequestLog::Info), QStringLiteral("stt-transcribe"), fields, QString(),
                   text);
    }
    finishOk(id, text);
}

void Stt::setStage(const QString &id, const QString &stage)
{
    if (!m_requests.contains(id))
        return;
    m_requests[id].stage = stage;
    emit stageChanged(id, stage);
}

void Stt::finishOk(const QString &id, const QString &text)
{
    if (!m_requests.contains(id))
        return;
    // Copy first: cleanup() erases the request the reference could point into.
    const QString result = text;
    cleanup(id);
    emit finished(id, true, result, QString());
}

void Stt::finishWithError(const QString &id, const QString &error)
{
    if (!m_requests.contains(id))
        return;
    if (m_log != nullptr) {
        const Request &request = m_requests.value(id);
        QJsonObject fields;
        fields.insert(QStringLiteral("engine"), request.engine);
        if (request.engine == QLatin1String("handy"))
            fields.insert(QStringLiteral("executable"), request.executable);
        if (!request.model.isEmpty())
            fields.insert(QStringLiteral("model"), request.model);
        fields.insert(QStringLiteral("stage"), request.stage);
        fields.insert(QStringLiteral("error"), error);
        if (request.startedMs > 0)
            fields.insert(QStringLiteral("ms"),
                          QDateTime::currentMSecsSinceEpoch() - request.startedMs);
        m_log->add(int(RequestLog::Error), QStringLiteral("stt-%1").arg(request.engine), fields);
    }
    const QString message = error;
    cleanup(id);
    emit finished(id, false, QString(), message);
}

void Stt::abort(const QString &requestId)
{
    cleanup(requestId);
}

void Stt::cleanup(const QString &id)
{
    const auto it = m_requests.find(id);
    if (it == m_requests.end())
        return;
    Request &request = *it;
    // Signals the worker (transcribe abort callback) to stop between steps.
    if (request.local)
        request.local->aborted.store(true, std::memory_order_relaxed);
    if (request.timer) {
        request.timer->stop();
        request.timer->deleteLater();
    }
    if (request.decoder) {
        request.decoder->disconnect(this);
        request.decoder->stop();
        request.decoder->deleteLater();
    }
    if (request.process) {
        request.process->disconnect(this);
        request.process->kill();
        request.process->deleteLater();
    }
    if (!request.wavPath.isEmpty())
        QFile::remove(request.wavPath);
    m_requests.erase(it);
}

void Stt::failLater(const QString &id, const QString &error)
{
    // After process() returns: QML has stored the pending id by then.
    QTimer::singleShot(0, this, [this, id, error]() {
        emit finished(id, false, QString(), error);
    });
}
