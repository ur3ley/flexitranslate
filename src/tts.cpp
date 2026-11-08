// SPDX-License-Identifier: GPL-3.0-or-later
#include "tts.h"

#include <QLocale>
#include <QSet>
#include <QTextToSpeech>
#include <QVariantMap>
#include <QVoice>

#include <algorithm>

namespace {

// QLocale отдаёт нативные названия со строчной буквы («русский», «россия»);
// в списках они выглядят как обычные подписи.
QString capitalized(QString text)
{
    if (!text.isEmpty())
        text[0] = text.at(0).toUpper();
    return text;
}

QString localeDisplayName(const QLocale &locale)
{
    QString language = capitalized(locale.nativeLanguageName());
    if (language.isEmpty())
        language = QLocale::languageToString(locale.language());
    if (locale.territory() != QLocale::AnyTerritory) {
        const QString territory = capitalized(locale.nativeTerritoryName());
        if (!territory.isEmpty())
            return QStringLiteral("%1 (%2)").arg(language, territory);
    }
    return language;
}

bool sameLocale(const QLocale &left, const QLocale &right)
{
    return left.name().compare(right.name(), Qt::CaseInsensitive) == 0;
}

} // namespace

Tts::Tts(QObject *parent)
    : QObject(parent)
{
}

Tts::~Tts() = default;

int Tts::state() const
{
    return m_tts != nullptr ? static_cast<int>(m_tts->state())
                            : static_cast<int>(QTextToSpeech::Ready);
}

bool Tts::speaking() const
{
    return m_tts != nullptr && m_tts->state() == QTextToSpeech::Speaking;
}

bool Tts::paused() const
{
    return m_tts != nullptr && m_tts->state() == QTextToSpeech::Paused;
}

QStringList Tts::engines() const
{
    return QTextToSpeech::availableEngines();
}

bool Tts::available() const
{
    return !engines().isEmpty();
}

bool Tts::ensureEngine(const QString &engine) const
{
    QString wanted = engine.trimmed();
    // Неизвестный движок (плагин не установлен) — работаем с движком по умолчанию.
    if (!wanted.isEmpty() && !engines().contains(wanted))
        wanted.clear();
    if (m_tts != nullptr && wanted == m_engine)
        return true;
    if (engines().isEmpty())
        return false;

    if (m_tts != nullptr) {
        m_tts->stop();
        QObject::disconnect(m_tts, nullptr, this, nullptr);
        m_tts->deleteLater();
        m_tts = nullptr;
    }

    m_engine = wanted;
    Tts *self = const_cast<Tts *>(this);
    m_tts = wanted.isEmpty() ? new QTextToSpeech(self) : new QTextToSpeech(wanted, self);
    QObject::connect(m_tts, &QTextToSpeech::stateChanged, self,
                     [self](QTextToSpeech::State) { emit self->stateChanged(); });
    QObject::connect(m_tts, &QTextToSpeech::errorOccurred, self,
                     [self](QTextToSpeech::ErrorReason, const QString &message) {
                         self->m_lastError = message;
                         emit self->errorOccurred(message);
                         emit self->stateChanged();
                     });
    return true;
}

QVariantList Tts::languages(const QString &engine) const
{
    QVariantList out;
    if (!ensureEngine(engine))
        return out;

    QSet<QString> seen;
    const QList<QLocale> locales = m_tts->availableLocales();
    for (const QLocale &locale : locales) {
        const QString code = locale.name();
        if (code.isEmpty() || seen.contains(code))
            continue;
        seen.insert(code);
        QVariantMap item;
        item.insert(QStringLiteral("code"), code);
        item.insert(QStringLiteral("name"), localeDisplayName(locale));
        out.append(item);
    }
    std::sort(out.begin(), out.end(), [](const QVariant &left, const QVariant &right) {
        return left.toMap().value(QStringLiteral("name")).toString().localeAwareCompare(
                   right.toMap().value(QStringLiteral("name")).toString())
            < 0;
    });
    return out;
}

QVariantList Tts::voices(const QString &langCode, const QString &engine) const
{
    QVariantList out;
    if (!ensureEngine(engine))
        return out;

    const QString code = langCode.trimmed();
    const bool filtered = !code.isEmpty();
    const QLocale wanted(code);

    QSet<QString> seen;
    const QList<QVoice> voices = m_tts->availableVoices();
    for (const QVoice &voice : voices) {
        if (filtered) {
            const QLocale locale = voice.locale();
            if (!sameLocale(locale, wanted) && locale.language() != wanted.language())
                continue;
        }
        const QString name = voice.name();
        const QString voiceCode = voice.locale().name();
        if (name.isEmpty() || seen.contains(name + QLatin1Char('\n') + voiceCode))
            continue;
        seen.insert(name + QLatin1Char('\n') + voiceCode);
        QVariantMap item;
        item.insert(QStringLiteral("name"), name);
        item.insert(QStringLiteral("code"), voiceCode);
        item.insert(QStringLiteral("display"), name + QStringLiteral(" · ") + voiceCode);
        out.append(item);
    }
    return out;
}

void Tts::speak(const QString &text, const QString &engine, const QString &voice,
                const QString &lang)
{
    if (text.trimmed().isEmpty())
        return;

    if (engines().isEmpty()) {
        const QString message =
            tr("Qt Speech: не найдены движки синтеза речи (установите speech-dispatcher или flite)");
        m_lastError = message;
        emit errorOccurred(message);
        return;
    }

    // Неизвестный движок — работаем с движком по умолчанию.
    const QString wantedEngine =
        engines().contains(engine.trimmed()) ? engine.trimmed() : QString();
    if (!ensureEngine(wantedEngine))
        return;

    m_lastError.clear();

    const QString langCode = lang.trimmed();
    if (!langCode.isEmpty()) {
        const QLocale wanted(langCode);
        QLocale chosen;
        bool found = false;
        const QList<QLocale> locales = m_tts->availableLocales();
        for (const QLocale &locale : locales) {
            if (sameLocale(locale, wanted)) {
                chosen = locale;
                found = true;
                break;
            }
        }
        if (!found) {
            for (const QLocale &locale : locales) {
                if (locale.language() == wanted.language()) {
                    chosen = locale;
                    found = true;
                    break;
                }
            }
        }
        m_tts->setLocale(found ? chosen : wanted);
    }

    const QString voiceName = voice.trimmed();
    if (!voiceName.isEmpty()) {
        const QList<QVoice> voices = m_tts->availableVoices();
        const QLocale current = m_tts->locale();
        QVoice chosen;
        bool found = false;
        // Сначала голос выбранной локали, затем тот же язык, затем любой.
        for (const QVoice &candidate : voices) {
            if (candidate.name().compare(voiceName, Qt::CaseInsensitive) == 0
                && sameLocale(candidate.locale(), current)) {
                chosen = candidate;
                found = true;
                break;
            }
        }
        if (!found) {
            for (const QVoice &candidate : voices) {
                if (candidate.name().compare(voiceName, Qt::CaseInsensitive) == 0
                    && candidate.locale().language() == current.language()) {
                    chosen = candidate;
                    found = true;
                    break;
                }
            }
        }
        if (!found) {
            for (const QVoice &candidate : voices) {
                if (candidate.name().compare(voiceName, Qt::CaseInsensitive) == 0) {
                    chosen = candidate;
                    found = true;
                    break;
                }
            }
        }
        // Не нашли — оставляем голос движка по умолчанию, без ошибки.
        if (found)
            m_tts->setVoice(chosen);
    }

    m_tts->say(text);
}

void Tts::stop()
{
    if (m_tts != nullptr)
        m_tts->stop();
}

void Tts::pause()
{
    if (m_tts != nullptr)
        m_tts->pause();
}

void Tts::resume()
{
    if (m_tts != nullptr)
        m_tts->resume();
}
