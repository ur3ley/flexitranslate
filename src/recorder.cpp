// SPDX-License-Identifier: GPL-3.0-or-later
#include "recorder.h"

#include "audioutil.h"
#include "configstore.h"

#include <QAudioDevice>
#include <QAudioSource>
#include <QCoreApplication>
#include <QDebug>
#include <QIODevice>
#include <QLoggingCategory>
#include <QMediaDevices>
#include <QSoundEffect>
#include <QTimer>
#include <QUrl>
#include <QtMultimedia/qaudio.h>

#include <cmath>
#include <cstring>

namespace {

constexpr int kTargetRate = 16000;

Q_LOGGING_CATEGORY(lcRecorder, "flexitranslate.recorder")

QString tr(const char *text)
{
    return QCoreApplication::translate("Recorder", text);
}

// Human message for QAudioSource failures ("busy" is the usual one when
// another application holds the microphone).
QString audioErrorText(QAudio::Error error)
{
    switch (error) {
    case QAudio::OpenError:
        return tr("нет доступа к микрофону (возможно, занят другим приложением)");
    case QAudio::IOError:
        return tr("ошибка ввода-вывода при записи с микрофона");
    case QAudio::FatalError:
        return tr("критическая ошибка микрофона");
    case QAudio::NoError:
        break;
    default:
        break;
    }
    return tr("не удалось открыть микрофон");
}

int channelModeFromConfig(const QString &mode)
{
    if (mode == QLatin1String("right"))
        return 1;
    if (mode == QLatin1String("average"))
        return 2;
    // "mono" (and anything unknown): first channel.
    return 0;
}

} // namespace

Recorder::Recorder(ConfigStore *config, QObject *parent)
    : QObject(parent)
    , m_config(config)
{
}

Recorder::~Recorder()
{
    if (m_recording)
        finish(false);
    else
        teardown();
}

bool Recorder::start()
{
    if (m_recording)
        return true;
    teardown();
    m_pcm.clear();
    setLastError(QString());
    if (m_level != 0.0) {
        m_level = 0.0;
        emit levelChanged();
    }

    const QString wanted = m_config != nullptr
        ? m_config->value(QStringLiteral("audio.micDevice"), QString()).toString().trimmed()
        : QString();
    QAudioDevice device;
    if (wanted.isEmpty()) {
        device = QMediaDevices::defaultAudioInput();
    } else {
        const QList<QAudioDevice> inputs = QMediaDevices::audioInputs();
        for (const QAudioDevice &candidate : inputs) {
            if (QString::fromUtf8(candidate.id()) == wanted) {
                device = candidate;
                break;
            }
        }
        if (device.isNull()) {
            const QString message = tr("микрофон не найден: %1").arg(wanted);
            setLastError(message);
            emit errorOccurred(message);
            return false;
        }
    }
    if (device.isNull() || device.mode() == QAudioDevice::Null) {
        const QString message = tr("микрофон не найден (нет устройств записи)");
        setLastError(message);
        emit errorOccurred(message);
        return false;
    }

    const QAudioFormat preferred = device.preferredFormat();
    const int channels = qMax(1, preferred.channelCount());
    QAudioFormat target;
    target.setSampleRate(kTargetRate);
    target.setChannelCount(channels);
    target.setSampleFormat(QAudioFormat::Float);

    QAudioFormat chosen;
    if (device.isFormatSupported(target)) {
        chosen = target;
    } else {
        // Keep the native rate and channel count; samples are converted from
        // whatever format the device delivers (see readAudio()).
        chosen = preferred;
    }
    if (!chosen.isValid()) {
        const QString message = tr("микрофон не поддерживает запись");
        setLastError(message);
        emit errorOccurred(message);
        return false;
    }

    m_channelMode = channelModeFromConfig(
        m_config != nullptr
            ? m_config->value(QStringLiteral("audio.inputChannel"), QStringLiteral("average"))
                  .toString()
            : QStringLiteral("average"));

    m_source = new QAudioSource(device, chosen, this);
    m_source->setBufferSize(qMax(4096, chosen.bytesForDuration(200000)));
    m_io = m_source->start();
    const QAudio::Error error = m_source->error();
    if (m_io == nullptr || error != QAudio::NoError) {
        const QString message = audioErrorText(error);
        teardown();
        setLastError(message);
        emit errorOccurred(message);
        return false;
    }
    m_format = m_source->format();

    // Stage 5b: auto-stop on trailing silence (buttonMode "until-silence"),
    // system output mute and short start/stop feedback sounds.
    m_autoStopEnabled = m_config != nullptr
        && m_config->value(QStringLiteral("dictation.buttonMode"), QStringLiteral("toggle"))
               .toString()
            == QLatin1String("until-silence");
    m_silenceThreshold = 0.0;
    if (m_autoStopEnabled) {
        m_silence.setSampleRate(m_format.sampleRate());
        m_silence.setSilenceMs(
            m_config->value(QStringLiteral("dictation.silenceMs"), 900).toInt());
        m_silence.reset();
    }
    if (m_config != nullptr
        && m_config->value(QStringLiteral("audio.muteWhileRecording"), false).toBool()) {
        m_systemAudio.muteOutput();
    }

    connect(m_io, &QIODevice::readyRead, this, &Recorder::readAudio);
    if (m_io->bytesAvailable() > 0)
        readAudio();

    m_recording = true;
    m_elapsedMs = 0;
    m_clock.start();
    if (m_tick == nullptr) {
        m_tick = new QTimer(this);
        m_tick->setInterval(100);
        connect(m_tick, &QTimer::timeout, this, [this]() {
            const int elapsed = int(m_clock.elapsed());
            if (elapsed == m_elapsedMs)
                return;
            m_elapsedMs = elapsed;
            emit elapsedMsChanged();
        });
    }
    m_tick->start();

    qCDebug(lcRecorder) << "recorder: started" << m_format
                                << "channelMode" << m_channelMode;
    emit recordingChanged();
    emit elapsedMsChanged();
    playFeedback(true);
    return true;
}

void Recorder::stop()
{
    finish(true);
}

void Recorder::cancel()
{
    finish(false);
}

void Recorder::readAudio()
{
    if (m_io == nullptr)
        return;
    const QByteArray data = m_io->readAll();
    if (data.isEmpty())
        return;

    const int channels = qMax(1, m_format.channelCount());
    const int bytesPerSample = m_format.bytesPerSample();
    if (bytesPerSample <= 0)
        return;
    const qsizetype frames = data.size() / (bytesPerSample * channels);
    if (frames <= 0)
        return;

    const qsizetype newStart = m_pcm.size();
    m_pcm.reserve(m_pcm.size() + frames);
    double sumSquares = 0.0;
    for (qsizetype frame = 0; frame < frames; ++frame) {
        float value = 0.0f;
        if (channels == 1) {
            value = AudioUtil::sampleAt(data.constData(), frame, m_format.sampleFormat());
        } else if (m_channelMode == 1) {
            value = AudioUtil::sampleAt(data.constData(),
                                        frame * channels + 1, m_format.sampleFormat());
        } else if (m_channelMode == 2) {
            float sum = 0.0f;
            for (int channel = 0; channel < channels; ++channel)
                sum += AudioUtil::sampleAt(data.constData(),
                                           frame * channels + channel,
                                           m_format.sampleFormat());
            value = sum / float(channels);
        } else {
            value = AudioUtil::sampleAt(data.constData(),
                                        frame * channels, m_format.sampleFormat());
        }
        m_pcm.append(value);
        sumSquares += double(value) * double(value);
    }

    // Map a typical speech RMS into 0..1 so the button pulse is visible
    // without clipping on loud input.
    const double rms = std::sqrt(sumSquares / double(frames));
    const qreal level = qreal(qBound(0.0, std::sqrt(rms) * 2.2, 1.0));
    const qreal smoothed = m_level * 0.5 + level * 0.5;
    if (std::abs(smoothed - m_level) > 0.005) {
        m_level = smoothed;
        emit levelChanged();
    }

    if (!m_autoStopEnabled)
        return;
    // Once a second: current RMS against the running threshold — enough to see
    // why the auto-stop did or did not fire.
    const int second = int(m_pcm.size() / qMax(1, m_format.sampleRate()));
    if (second != m_lastDiagSecond) {
        m_lastDiagSecond = second;
        qCDebug(lcRecorder) << "silence diag: rms" << rms << "threshold"
                            << m_silence.threshold() << "noise" << m_silence.noiseFloor()
                            << "speech" << m_silence.speechMs() << "ms"
                            << "silence" << m_silence.silenceElapsedMs() << "ms";
    }
    if (m_silence.process(m_pcm.constData() + newStart, frames)) {
        const double threshold = m_silence.threshold();
        if (threshold != m_silenceThreshold) {
            m_silenceThreshold = qreal(threshold);
            emit silenceThresholdChanged();
        }
        qCInfo(lcRecorder) << "auto-stop: threshold" << threshold
                           << "noise" << m_silence.noiseFloor()
                           << "silence" << m_silence.silenceElapsedMs() << "ms"
                           << "speech" << m_silence.speechMs() << "ms";
        emit autoStopped();
        finish(true);
    }
}

void Recorder::finish(bool deliver)
{
    const bool wasRecording = m_recording;
    // Unmute the sink only when this recorder muted it (no-op otherwise).
    m_systemAudio.restoreOutput();
    const int rate = m_format.isValid() ? m_format.sampleRate() : 0;
    teardown();

    QByteArray pcm;
    pcm.resize(int(m_pcm.size() * qsizetype(sizeof(float))));
    if (!pcm.isEmpty())
        std::memcpy(pcm.data(), m_pcm.constData(), size_t(pcm.size()));
    m_pcm.clear();

    m_recording = false;
    if (wasRecording) {
        m_elapsedMs = int(m_clock.isValid() ? m_clock.elapsed() : 0);
        emit elapsedMsChanged();
    }
    if (m_level != 0.0) {
        m_level = 0.0;
        emit levelChanged();
    }
    if (wasRecording)
        emit recordingChanged();

    if (deliver && wasRecording) {
        playFeedback(false);
        qCDebug(lcRecorder) << "recorder: captured" << pcm.size() << "bytes at" << rate;
        emit captured(pcm, rate);
    }
}

void Recorder::teardown()
{
    if (m_io != nullptr) {
        m_io->disconnect(this);
        m_io = nullptr;
    }
    if (m_source != nullptr) {
        m_source->stop();
        m_source->deleteLater();
        m_source = nullptr;
    }
    if (m_tick != nullptr)
        m_tick->stop();
}

void Recorder::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
}

void Recorder::ensureFeedbackSounds()
{
    if (m_startSound == nullptr) {
        m_startSound = new QSoundEffect(this);
        m_startSound->setSource(QUrl(QStringLiteral("qrc:/sounds/rec-start.wav")));
    }
    if (m_stopSound == nullptr) {
        m_stopSound = new QSoundEffect(this);
        m_stopSound->setSource(QUrl(QStringLiteral("qrc:/sounds/rec-stop.wav")));
    }
}

// Short cue at start and at stop (auto-stop included); silence when
// audio.feedbackEnabled is off, the volume is 0 or the WAV failed to load.
void Recorder::playFeedback(bool start)
{
    if (m_config == nullptr)
        return;
    if (!m_config->value(QStringLiteral("audio.feedbackEnabled"), true).toBool())
        return;
    const qreal volume = qBound(0.0, m_config->value(QStringLiteral("audio.feedbackVolume"), 1.0)
                                        .toReal(), 1.0);
    if (volume <= 0.0)
        return;

    ensureFeedbackSounds();
    QSoundEffect *effect = start ? m_startSound : m_stopSound;
    if (effect == nullptr)
        return;
    applyFeedbackDevice(effect);
    effect->setVolume(volume);
    effect->play();
    qCDebug(lcRecorder) << "feedback" << (start ? "start" : "stop")
                        << "volume" << volume << "status" << effect->status()
                        << "device" << effect->audioDevice().description();
}

// audio.outputDevice (empty = system default); an unknown id falls back to the
// default output instead of going silent.
void Recorder::applyFeedbackDevice(QSoundEffect *effect)
{
    QAudioDevice device;
    const QString wanted = m_config != nullptr
        ? m_config->value(QStringLiteral("audio.outputDevice"), QString()).toString().trimmed()
        : QString();
    if (!wanted.isEmpty()) {
        const QList<QAudioDevice> outputs = QMediaDevices::audioOutputs();
        for (const QAudioDevice &candidate : outputs) {
            if (QString::fromUtf8(candidate.id()) == wanted) {
                device = candidate;
                break;
            }
        }
    }
    if (device.isNull())
        device = QMediaDevices::defaultAudioOutput();
    effect->setAudioDevice(device);
}
