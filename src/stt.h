// SPDX-License-Identifier: GPL-3.0-or-later
// Speech-to-text for audio files (draft, stage 1).
//
// The transcription engine is the external Handy CLI, driven through QProcess
// (same approach as tesseract in Ocr; linking comes later). Pipeline per
// request:
//   1) ffmpeg converts the source file to WAV 16 kHz mono 16-bit — Handy
//      rejects anything else with rc=2;
//   2) `handy -f <tmp.wav> --json [--model <id>]` prints a single JSON line on
//      stdout ({"text": "..."}), logs go to stderr;
//   3) the last non-empty stdout line starting with "{" is parsed as JSON and
//      the "text" field becomes the result.
//
// The temporary WAV is removed on every path (success, error, timeout, abort).
// The whole request is bounded by timeoutSec. Errors are delivered through a
// deferred signal so QML has time to store the pending request id.
#pragma once

#include <QHash>
#include <QObject>
#include <QString>
#include <QVariantMap>

class QProcess;
class QTimer;
class RequestLog;

class Stt : public QObject
{
    Q_OBJECT

public:
    explicit Stt(RequestLog *log = nullptr, QObject *parent = nullptr);
    ~Stt() override;

    // params: path (input audio file), command (path to the Handy binary;
    // empty — "handy" from PATH), model (--model id; empty — the model
    // selected inside Handy), timeoutSec (default 300, 1..3600).
    // Returns the request id ("sN").
    Q_INVOKABLE QString process(const QVariantMap &params);
    Q_INVOKABLE void abort(const QString &requestId);

signals:
    void finished(const QString &requestId, bool ok, const QString &text, const QString &error);
    // stage: "convert" | "transcribe" — for statuses in the main window.
    void stageChanged(const QString &requestId, const QString &stage);

private:
    struct Request {
        QString path;
        QString command;
        QString model;
        QString executable;
        QString ffmpeg;
        int timeoutSec = 300;
        // Temporary WAV 16 kHz mono; removed in cleanup().
        QString wavPath;
        QString stage;
        // Request start — for the diagnostics log.
        qint64 startedMs = 0;

        QProcess *process = nullptr;
        QTimer *timer = nullptr;
    };

    void startConvert(const QString &id);
    void startTranscribe(const QString &id);
    void finishTranscribe(const QString &id, int exitCode, const QByteArray &out,
                          const QByteArray &err);
    void finishOk(const QString &id, const QString &text);
    void finishWithError(const QString &id, const QString &error);
    void setStage(const QString &id, const QString &stage);
    void cleanup(const QString &id);
    void failLater(const QString &id, const QString &error);

    RequestLog *m_log = nullptr;
    QHash<QString, Request> m_requests;
    quint64 m_counter = 0;
};
