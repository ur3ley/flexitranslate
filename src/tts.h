// SPDX-License-Identifier: GPL-3.0-or-later
// Синтез речи через системный Qt Speech (QML-синглтон Tts).
//
// Одна лениво создаваемая QTextToSpeech на приложение. Движок (engine) —
// акустический бэкенд Qt (speechd, flite, …), переключается пересозданием
// объекта; пустая строка — движок по умолчанию. Язык и голос выбираются перед
// каждой фразой по доступным локалям/голосам плагина; если точного совпадения
// нет, берётся первая локаль того же языка. Ошибки движка ретранслируются
// сигналом errorOccurred и запоминаются в lastError.
#pragma once

#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>

class QTextToSpeech;

class Tts : public QObject
{
    Q_OBJECT
    Q_PROPERTY(int state READ state NOTIFY stateChanged)
    Q_PROPERTY(bool speaking READ speaking NOTIFY stateChanged)
    Q_PROPERTY(bool paused READ paused NOTIFY stateChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY errorOccurred)

public:
    explicit Tts(QObject *parent = nullptr);
    ~Tts() override;

    int state() const;
    bool speaking() const;
    bool paused() const;
    QString lastError() const { return m_lastError; }

    // Имена установленных движков Qt Speech (пусто — плагинов нет).
    Q_INVOKABLE QStringList engines() const;
    Q_INVOKABLE bool available() const;

    // [{ code: "ru_RU", name: "Русский (Россия)" }, …] — без дублей, по имени.
    // Непустой engine — списки конкретного движка (неизвестный — движок по умолчанию).
    Q_INVOKABLE QVariantList languages(const QString &engine = QString()) const;
    // [{ name, code, display }, …]; непустой langCode фильтрует по локали
    // (точная локаль или тот же язык).
    Q_INVOKABLE QVariantList voices(const QString &langCode = QString(),
                                    const QString &engine = QString()) const;

    // engine — имя движка (пусто — по умолчанию), voice — QVoice::name(),
    // lang — код локали QLocale ("ru_RU" или "ru").
    Q_INVOKABLE void speak(const QString &text, const QString &engine = QString(),
                           const QString &voice = QString(), const QString &lang = QString());
    Q_INVOKABLE void stop();
    Q_INVOKABLE void pause();
    Q_INVOKABLE void resume();

signals:
    void stateChanged();
    void errorOccurred(const QString &message);

private:
    // Создаёт QTextToSpeech под нужный движок (или пересоздаёт при смене).
    // Возвращает false, если движков нет вовсе.
    bool ensureEngine(const QString &engine = QString()) const;

    mutable QTextToSpeech *m_tts = nullptr;
    mutable QString m_engine;
    QString m_lastError;
};
