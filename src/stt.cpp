// SPDX-License-Identifier: GPL-3.0-or-later
#include "stt.h"

#include "requestlog.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QProcess>
#include <QStandardPaths>
#include <QStringList>
#include <QTimer>
#include <QUuid>

namespace {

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
        *error = QCoreApplication::translate("Stt", "Handy не вернул JSON с расшифровкой");
        return false;
    }

    QJsonParseError parseError{};
    const QJsonDocument doc = QJsonDocument::fromJson(json, &parseError);
    if (parseError.error != QJsonParseError::NoError || !doc.isObject()) {
        *error = QCoreApplication::translate("Stt", "некорректный ответ Handy: %1")
                     .arg(parseError.errorString());
        return false;
    }
    const QJsonValue value = doc.object().value(QStringLiteral("text"));
    if (!value.isString()) {
        *error = QCoreApplication::translate("Stt", "в ответе Handy нет текста");
        return false;
    }
    *text = value.toString();
    return true;
}

} // namespace

Stt::Stt(RequestLog *log, QObject *parent)
    : QObject(parent)
    , m_log(log)
{
}

Stt::~Stt()
{
    const auto ids = m_requests.keys();
    for (const QString &id : ids)
        cleanup(id);
}

QString Stt::process(const QVariantMap &params)
{
    const QString id = QStringLiteral("s%1").arg(++m_counter);

    Request request;
    request.path = params.value(QStringLiteral("path")).toString().trimmed();
    request.command = params.value(QStringLiteral("command")).toString().trimmed();
    request.model = params.value(QStringLiteral("model")).toString().trimmed();
    request.timeoutSec = qBound(1, params.value(QStringLiteral("timeoutSec"), 300).toInt(), 3600);

    if (request.path.isEmpty() || !QFileInfo::exists(request.path)) {
        failLater(id, QCoreApplication::translate("Stt", "аудиофайл не найден"));
        return id;
    }
    if (!QFileInfo(request.path).isFile()) {
        failLater(id, QCoreApplication::translate("Stt", "аудиофайл не найден"));
        return id;
    }

    request.executable = resolveExecutable(request.command);
    if (request.executable.isEmpty()) {
        const QString name = request.command.isEmpty() ? QStringLiteral("handy")
                                                       : request.command;
        failLater(id, QCoreApplication::translate("Stt", "команда не найдена: %1").arg(name));
        return id;
    }

    // Any input format goes through ffmpeg: Handy accepts only WAV 16 kHz mono.
    request.ffmpeg = QStandardPaths::findExecutable(QStringLiteral("ffmpeg"));
    if (request.ffmpeg.isEmpty()) {
        failLater(id, QCoreApplication::translate(
                          "Stt", "не найдена команда ffmpeg (нужна для конвертации в WAV 16 кГц)"));
        return id;
    }

    const QString dir = prepareTempDir();
    if (dir.isEmpty()) {
        failLater(id, QCoreApplication::translate("Stt", "не удалось создать временный каталог"));
        return id;
    }
    request.wavPath = QDir(dir).filePath(
        QStringLiteral("stt-%1.wav").arg(QUuid::createUuid().toString(QUuid::WithoutBraces)));
    request.startedMs = QDateTime::currentMSecsSinceEpoch();

    m_requests.insert(id, request);
    // Start after returning to QML: the pending id is stored before the signals.
    QTimer::singleShot(0, this, [this, id]() {
        if (!m_requests.contains(id))
            return;
        // One timer bounds the whole request (convert + transcribe).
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
            finishWithError(id, QCoreApplication::translate("Stt", "таймаут расшифровки"));
        });
        timer->start(m_requests.value(id).timeoutSec * 1000);
        startConvert(id);
    });
    return id;
}

void Stt::startConvert(const QString &id)
{
    if (!m_requests.contains(id))
        return;
    const Request &request = m_requests.value(id);
    setStage(id, QStringLiteral("convert"));

    const QString ffmpeg = request.ffmpeg;
    const QString source = request.path;
    const QString wav = request.wavPath;

    auto *process = new QProcess(this);
    m_requests[id].process = process;
    // FailedToStart не даёт QProcess::finished — иначе ждали бы таймаут.
    connect(process, &QProcess::errorOccurred, this,
            [this, id, process](QProcess::ProcessError error) {
                if (error != QProcess::FailedToStart)
                    return;
                if (!m_requests.contains(id) || m_requests.value(id).process != process)
                    return;
                process->disconnect(this);
                m_requests[id].process = nullptr;
                process->deleteLater();
                finishWithError(id, QCoreApplication::translate("Stt", "не удалось запустить %1")
                                        .arg(process->program()));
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
                    finishWithError(
                        id, tail.isEmpty()
                                ? QCoreApplication::translate("Stt",
                                                              "не удалось конвертировать аудио")
                                : QCoreApplication::translate("Stt",
                                                              "не удалось конвертировать аудио: %1")
                                      .arg(tail));
                    return;
                }
                startTranscribe(id);
            });

    // -nostdin: ffmpeg must not consume the app's stdin.
    process->start(ffmpeg,
                   {QStringLiteral("-nostdin"), QStringLiteral("-y"),
                    QStringLiteral("-loglevel"), QStringLiteral("error"),
                    QStringLiteral("-i"), source, QStringLiteral("-ac"), QStringLiteral("1"),
                    QStringLiteral("-ar"), QStringLiteral("16000"), QStringLiteral("-c:a"),
                    QStringLiteral("pcm_s16le"), wav});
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
                finishWithError(id, QCoreApplication::translate("Stt", "не удалось запустить %1")
                                        .arg(process->program()));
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
        finishWithError(id, QCoreApplication::translate("Stt", "пустая расшифровка"));
        return;
    }
    if (!parsed) {
        if (message.isEmpty())
            message = parseError;
        if (message.isEmpty())
            message = QCoreApplication::translate("Stt", "Handy не вернул расшифровку");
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
        fields.insert(QStringLiteral("engine"), QStringLiteral("handy"));
        fields.insert(QStringLiteral("executable"), request.executable);
        if (!request.model.isEmpty())
            fields.insert(QStringLiteral("model"), request.model);
        fields.insert(QStringLiteral("stage"), request.stage);
        fields.insert(QStringLiteral("error"), error);
        if (request.startedMs > 0)
            fields.insert(QStringLiteral("ms"),
                          QDateTime::currentMSecsSinceEpoch() - request.startedMs);
        m_log->add(int(RequestLog::Error), QStringLiteral("stt-handy"), fields);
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
    if (request.timer) {
        request.timer->stop();
        request.timer->deleteLater();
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
