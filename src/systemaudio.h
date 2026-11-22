// SPDX-License-Identifier: GPL-3.0-or-later
// Mute the system output while dictation records (audio.muteWhileRecording).
//
// WirePlumber first (wpctl, the default on KDE/PipeWire), then PulseAudio's
// pactl. Every call is an asynchronous QProcess with a 500 ms timeout, so the
// UI never blocks; the previous sink state is remembered and only a sink that
// this instance actually muted is unmuted again. Without wpctl and pactl the
// class stays silent: available() is false, nothing is executed, one debug
// line is written at startup.
#pragma once

#include <QObject>
#include <QString>
#include <QStringList>

#include <functional>

class QProcess;
class QTimer;

class SystemAudio : public QObject
{
    Q_OBJECT
public:
    explicit SystemAudio(QObject *parent = nullptr);

    bool available() const { return m_backend != Backend::None; }
    QString backendName() const;
    // True while this instance muted the sink (state restore is still pending).
    bool mutedByUs() const { return m_mutedByUs; }

    // Queries the mute state of the default output sink.
    void queryMuted();
    // Mutes the default sink unless it is already muted; remembers the state.
    void muteOutput();
    // Unmutes only when muteOutput() actually muted the sink.
    void restoreOutput();

signals:
    // action: "query" | "mute" | "restore". before/after are mute states;
    // output is the raw text of the last command that was run (for --mute-test).
    void finished(const QString &action, bool ok, bool beforeMuted, bool afterMuted,
                  const QString &output);

private:
    enum class Backend { None, Wpctl, Pactl };

    void run(const QStringList &args, std::function<void(bool, const QString &)> done);
    void readState(std::function<void(bool, bool)> done);
    void setMute(bool muted, std::function<void(bool)> done);
    void remember(bool known, bool muted);

    Backend m_backend = Backend::None;
    QString m_wpctl;
    QString m_pactl;
    bool m_mutedByUs = false;
    bool m_lastKnown = false;
    bool m_lastMuted = false;
    QString m_lastOutput;
};
