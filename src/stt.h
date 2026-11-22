// SPDX-License-Identifier: GPL-3.0-or-later
// Speech-to-text for audio files.
//
// Two engines behind one interface; the engine is chosen by the provider type
// of the profile and passed in params["engine"]:
//
//   "handy"          external Handy CLI through QProcess (stage 1):
//                    ffmpeg → WAV 16 kHz mono 16-bit, then
//                    `handy -f <tmp.wav> --json [--model <id>]`; the single
//                    JSON line on stdout ({"text": "..."}) is the result.
//
//   "transcribecpp"  in-process engine from third_party/transcribe.cpp (ggml,
//                    MIT; C API). Audio is decoded with QAudioDecoder straight
//                    to 16 kHz mono float32 (ffmpeg only as a fallback), the
//                    model (.gguf) is loaded once and cached per path, and
//                    inference runs on a worker thread so the UI never blocks.
//
// Long audio (> 30 s) is cut at pauses by the Silero VAD from the same library
// when its model file is available; segments are transcribed in order and
// joined with spaces. Every path is bounded by timeoutSec, temporary files are
// removed on success, error, timeout and abort, and errors are delivered
// through a deferred signal so QML has time to store the pending request id.
#pragma once

#include <QByteArray>
#include <QHash>
#include <QObject>
#include <QString>
#include <QVariantMap>
#include <QVector>

#include <atomic>
#include <memory>

class QAudioDecoder;
class QProcess;
class QThreadPool;
class QTimer;
class RequestLog;
struct transcribe_model;

class Stt : public QObject
{
    Q_OBJECT

public:
    explicit Stt(RequestLog *log = nullptr, QObject *parent = nullptr);
    ~Stt() override;

    // params:
    //   path        input audio file;
    //   engine      "handy" (default) | "transcribecpp";
    //   command     Handy only: path to the binary (empty — "handy" in PATH);
    //   model       Handy: model id for --model; transcribecpp: path to *.gguf;
    //   language    transcribecpp: optional language hint ("ru");
    //   timeoutSec  whole request (default 300, 1..3600).
    // Returns the request id ("sN").
    Q_INVOKABLE QString process(const QVariantMap &params);
    // Same as process() for audio captured by the recorder: pcm is mono
    // float32 (raw, little-endian) at sampleRate; no file decoding happens.
    // params: engine, command, model, language, timeoutSec.
    Q_INVOKABLE QString processPcm(const QByteArray &pcm, int sampleRate,
                                   const QVariantMap &params);
    Q_INVOKABLE void abort(const QString &requestId);

signals:
    void finished(const QString &requestId, bool ok, const QString &text, const QString &error);
    // stage: "convert" | "transcribe" — for statuses in the main window.
    void stageChanged(const QString &requestId, const QString &stage);

private:
    // Shared with the worker thread: one flag, set by abort()/cleanup().
    struct LocalState {
        std::atomic<bool> aborted{false};
    };

    struct Request {
        QString engine;
        QString path;
        QString command;
        QString model;
        QString language;
        QString executable;
        QString ffmpeg;
        int timeoutSec = 300;
        // Temporary WAV 16 kHz mono; removed in cleanup().
        QString wavPath;
        QString stage;
        // Audio came from Recorder::captured(): no file, no decoder.
        bool fromPcm = false;
        // Request start — for the diagnostics log.
        qint64 startedMs = 0;

        QProcess *process = nullptr;
        QTimer *timer = nullptr;

        // transcribecpp: decoder for the current request and the accumulated
        // 16 kHz mono PCM. decodeFailed switches to the ffmpeg conversion when
        // QAudioDecoder cannot handle the input.
        QAudioDecoder *decoder = nullptr;
        QVector<float> pcm;
        int pcmRate = 16000;
        bool decodeFailed = false;
        std::shared_ptr<LocalState> local;
    };

    // Result of one local (in-process) request; filled on the worker thread.
    struct LocalOutcome {
        bool ok = false;
        bool aborted = false;
        QString text;
        QString error;
        QString backend;
        double loadMs = 0.0;
        double runMs = 0.0;
        double audioSec = 0.0;
        int segments = 0;
        bool truncated = false;
    };

    QString buildRequest(const QVariantMap &params, Request *request, bool fromPcm);
    void beginRequest(const QString &id);

    void startConvert(const QString &id);
    void afterConvert(const QString &id);
    void startTranscribe(const QString &id);
    void finishTranscribe(const QString &id, int exitCode, const QByteArray &out,
                          const QByteArray &err);

    // Local engine (transcribecpp).
    void startLocal(const QString &id);
    void startDecode(const QString &id);
    void afterDecode(const QString &id);
    void startLocalRun(const QString &id);
    LocalOutcome runLocalBlocking(const QString &modelPath, const QString &language,
                                  const QVector<float> &pcm, int sampleRate,
                                  const LocalState &state);
    void finishLocal(const QString &id, const LocalOutcome &outcome);

    void finishOk(const QString &id, const QString &text);
    void finishWithError(const QString &id, const QString &error);
    void setStage(const QString &id, const QString &stage);
    void cleanup(const QString &id);
    void failLater(const QString &id, const QString &error);

    RequestLog *m_log = nullptr;
    QHash<QString, Request> m_requests;
    quint64 m_counter = 0;
    QThreadPool *m_pool = nullptr;

#ifdef FLT_HAVE_STT_LOCAL
    // Loaded models, keyed by path. Touched only from the worker thread (the
    // pool is single-threaded); freed in ~Stt after the pool is drained.
    struct ModelSlot {
        transcribe_model *model = nullptr;
        QString path;
    };
    ModelSlot m_asr;
    ModelSlot m_vad;
#endif
};
