// SPDX-License-Identifier: GPL-3.0-or-later
// Microphone capture for dictation (stages 5a/5b).
//
// QAudioSource records into memory in the device's own format; samples are
// downmixed to mono float32 using audio.inputChannel ("mono" = first channel,
// "left", "right", "average"). 16 kHz is requested when the device supports it,
// otherwise the native rate is kept — Stt::processPcm() resamples with the same
// windowed-sinc helper the file path uses. stop() delivers the PCM through
// captured(); cancel() throws it away.
// Stage 5b adds the trailing-silence auto-stop (SilenceDetector, buttonMode
// "until-silence"), mute-while-recording (SystemAudio) and the short start/stop
// cues (QSoundEffect).
#pragma once

#include "silencedetector.h"
#include "systemaudio.h"

#include <QAudioFormat>
#include <QByteArray>
#include <QElapsedTimer>
#include <QObject>
#include <QString>
#include <QVector>

class ConfigStore;
class QAudioSource;
class QIODevice;
class QSoundEffect;
class QTimer;

class Recorder : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool recording READ recording NOTIFY recordingChanged)
    Q_PROPERTY(int elapsedMs READ elapsedMs NOTIFY elapsedMsChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    // 0..1 RMS of the latest buffer — for the pulsing microphone button.
    Q_PROPERTY(qreal level READ level NOTIFY levelChanged)

public:
    explicit Recorder(ConfigStore *config, QObject *parent = nullptr);
    ~Recorder() override;

    bool recording() const { return m_recording; }
    int elapsedMs() const { return m_elapsedMs; }
    QString lastError() const { return m_lastError; }
    qreal level() const { return m_level; }

    // Opens the configured microphone (audio.micDevice, empty = system
    // default). false + lastError when the device cannot be opened.
    Q_INVOKABLE bool start();
    // Stops and delivers the recording through captured().
    Q_INVOKABLE void stop();
    // Stops and drops the recording; no captured() signal.
    Q_INVOKABLE void cancel();

    // Silence threshold of the running detector (0 when unused) — diagnostics.
    Q_PROPERTY(qreal silenceThreshold READ silenceThreshold NOTIFY silenceThresholdChanged)
    qreal silenceThreshold() const { return m_silenceThreshold; }

signals:
    void recordingChanged();
    void elapsedMsChanged();
    void lastErrorChanged();
    void levelChanged();
    void silenceThresholdChanged();
    // Recording stopped by the silence detector (dictation.buttonMode ==
    // "until-silence"); captured() follows with the same payload as a manual
    // stop, so the UI only uses this for logging.
    void autoStopped();
    // Mono float32 little-endian at sampleRate (raw, no WAV header).
    void captured(const QByteArray &pcm, int sampleRate);
    void errorOccurred(const QString &message);

private:
    void readAudio();
    void finish(bool deliver);
    void teardown();
    void setLastError(const QString &message);
    void playFeedback(bool start);
    void applyFeedbackDevice(QSoundEffect *effect);
    void ensureFeedbackSounds();

    ConfigStore *m_config = nullptr;
    QAudioSource *m_source = nullptr;
    QIODevice *m_io = nullptr;
    QTimer *m_tick = nullptr;
    QAudioFormat m_format;
    QVector<float> m_pcm;
    QElapsedTimer m_clock;
    SilenceDetector m_silence;
    SystemAudio m_systemAudio;
    QSoundEffect *m_startSound = nullptr;
    QSoundEffect *m_stopSound = nullptr;
    qreal m_silenceThreshold = 0.0;
    int m_lastDiagSecond = -1;
    bool m_autoStopEnabled = false;
    int m_elapsedMs = 0;
    int m_channelMode = 2; // 0 = first (mono/left), 1 = right, 2 = average
    qreal m_level = 0.0;
    bool m_recording = false;
    QString m_lastError;
};
