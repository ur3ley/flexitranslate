// SPDX-License-Identifier: GPL-3.0-or-later
#include "systemaudio.h"

#include <QDebug>
#include <QLoggingCategory>
#include <QProcess>
#include <QStandardPaths>
#include <QTimer>

#include <memory>

namespace {

Q_LOGGING_CATEGORY(lcSystemAudio, "flexitranslate.systemaudio")

constexpr int kCommandTimeoutMs = 500;
constexpr const char *kSinkWpctl = "@DEFAULT_AUDIO_SINK@";
constexpr const char *kSinkPactl = "@DEFAULT_SINK@";

} // namespace

SystemAudio::SystemAudio(QObject *parent)
    : QObject(parent)
{
    m_wpctl = QStandardPaths::findExecutable(QStringLiteral("wpctl"));
    if (!m_wpctl.isEmpty()) {
        m_backend = Backend::Wpctl;
    } else {
        m_pactl = QStandardPaths::findExecutable(QStringLiteral("pactl"));
        if (!m_pactl.isEmpty())
            m_backend = Backend::Pactl;
    }
    // One line only, even when neither tool exists — a missing mixer is not an
    // error, mute-while-recording simply stays off.
    qCDebug(lcSystemAudio) << "output mute backend:" << backendName()
                           << (m_wpctl.isEmpty() ? QString() : m_wpctl)
                           << (m_pactl.isEmpty() ? QString() : m_pactl);
}

QString SystemAudio::backendName() const
{
    switch (m_backend) {
    case Backend::Wpctl:
        return QStringLiteral("wpctl");
    case Backend::Pactl:
        return QStringLiteral("pactl");
    case Backend::None:
        break;
    }
    return QStringLiteral("none");
}

void SystemAudio::run(const QStringList &args, std::function<void(bool, const QString &)> done)
{
    if (m_backend == Backend::None) {
        done(false, QString());
        return;
    }
    const QString program = m_backend == Backend::Wpctl ? m_wpctl : m_pactl;

    auto *proc = new QProcess(this);
    auto *timer = new QTimer(proc);
    timer->setSingleShot(true);
    auto once = std::make_shared<bool>(false);
    const auto finishOnce = [proc, done, once](bool ok, const QString &output) {
        if (*once)
            return;
        *once = true;
        done(ok, output);
        proc->deleteLater();
    };

    QObject::connect(timer, &QTimer::timeout, proc, [proc, finishOnce]() {
        proc->kill();
        finishOnce(false, QString());
    });
    QObject::connect(proc, &QProcess::finished, proc,
                     [proc, timer, finishOnce](int code, QProcess::ExitStatus status) {
                         timer->stop();
                         const QString out =
                             QString::fromUtf8(proc->readAllStandardOutput()).trimmed();
                         finishOnce(status == QProcess::NormalExit && code == 0, out);
                     });
    QObject::connect(proc, &QProcess::errorOccurred, proc,
                     [finishOnce](QProcess::ProcessError) { finishOnce(false, QString()); });

    qCDebug(lcSystemAudio) << program << args;
    timer->start(kCommandTimeoutMs);
    proc->start(program, args);
}

void SystemAudio::readState(std::function<void(bool, bool)> done)
{
    QStringList args;
    if (m_backend == Backend::Wpctl)
        args << QStringLiteral("get-volume") << QString::fromLatin1(kSinkWpctl);
    else
        args << QStringLiteral("get-sink-mute") << QString::fromLatin1(kSinkPactl);

    run(args, [this, done](bool ok, const QString &output) {
        m_lastOutput = output;
        if (!ok) {
            qCDebug(lcSystemAudio) << "mute state read failed";
            done(false, false);
            return;
        }
        // wpctl: "Volume: 1.00 [MUTED]"; pactl: "Mute: yes".
        const bool muted = output.contains(QLatin1String("[MUTED]"))
            || output.contains(QLatin1String("Mute: yes"), Qt::CaseInsensitive);
        remember(true, muted);
        done(true, muted);
    });
}

void SystemAudio::setMute(bool muted, std::function<void(bool)> done)
{
    QStringList args;
    const QString value = muted ? QStringLiteral("1") : QStringLiteral("0");
    if (m_backend == Backend::Wpctl)
        args << QStringLiteral("set-mute") << QString::fromLatin1(kSinkWpctl) << value;
    else
        args << QStringLiteral("set-sink-mute") << QString::fromLatin1(kSinkPactl) << value;

    run(args, [this, muted, done](bool ok, const QString &output) {
        if (ok)
            remember(true, muted);
        qCDebug(lcSystemAudio) << (muted ? "mute" : "unmute") << (ok ? "ok" : "failed")
                               << output;
        done(ok);
    });
}

void SystemAudio::remember(bool known, bool muted)
{
    m_lastKnown = known;
    m_lastMuted = muted;
}

void SystemAudio::queryMuted()
{
    readState([this](bool ok, bool muted) {
        emit finished(QStringLiteral("query"), ok, muted, muted, m_lastOutput);
    });
}

void SystemAudio::muteOutput()
{
    if (m_backend == Backend::None) {
        emit finished(QStringLiteral("mute"), false, false, false, QString());
        return;
    }
    readState([this](bool ok, bool muted) {
        if (!ok) {
            emit finished(QStringLiteral("mute"), false, m_lastKnown, m_lastMuted, QString());
            return;
        }
        if (muted) {
            // Already muted by the user or another application: leave it alone,
            // restoreOutput() will not unmute it later.
            m_mutedByUs = false;
            qCDebug(lcSystemAudio) << "output already muted — not touching it";
            emit finished(QStringLiteral("mute"), true, true, true, QString());
            return;
        }
        setMute(true, [this](bool ok) {
            m_mutedByUs = ok;
            emit finished(QStringLiteral("mute"), ok, false, ok, QString());
        });
    });
}

void SystemAudio::restoreOutput()
{
    if (m_backend == Backend::None || !m_mutedByUs) {
        // Nothing was muted by us: leave the sink as it is (the user may have
        // muted it themselves) but keep the signal flow uniform.
        emit finished(QStringLiteral("restore"), true, m_lastMuted, m_lastMuted,
                      QString());
        return;
    }
    setMute(false, [this](bool ok) {
        if (ok)
            m_mutedByUs = false;
        emit finished(QStringLiteral("restore"), ok, true, ok ? false : true, QString());
    });
}
