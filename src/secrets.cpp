// SPDX-License-Identifier: GPL-3.0-or-later
#include "secrets.h"

#include "configstore.h"

#include <QCoreApplication>
#include <QEventLoop>
#include <QRegularExpression>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>

#include <qt6keychain/keychain.h>

#include <cstdio>
#include <memory>

namespace {

constexpr auto kService = "flexitranslate";
constexpr auto kKeyPrefix = "provider/";
// Длина читаемого id: хватает, чтобы имя профиля оставалось узнаваемым,
// и не раздувает строку "provider/<id>" в KWalletManager.
constexpr int kMaxIdLength = 32;

// Слаг из имени: нижний регистр, всё кроме a-z0-9 → "-", повторы схлопываются,
// "-" по краям обрезаются, длина ≤ kMaxIdLength.
QString slugify(const QString &name)
{
    QString out;
    out.reserve(name.size());
    bool pendingDash = false;
    for (const QChar ch : name) {
        const QChar lower = ch.toLower();
        const bool word = (lower >= QLatin1Char('a') && lower <= QLatin1Char('z'))
                          || (lower >= QLatin1Char('0') && lower <= QLatin1Char('9'));
        if (word) {
            out.append(lower);
            pendingDash = false;
        } else if (!pendingDash && !out.isEmpty()) {
            out.append(QLatin1Char('-'));
            pendingDash = true;
        }
    }
    while (out.endsWith(QLatin1Char('-')))
        out.chop(1);
    if (out.size() > kMaxIdLength) {
        out.truncate(kMaxIdLength);
        while (out.endsWith(QLatin1Char('-')))
            out.chop(1);
    }
    return out;
}

// Ждёт завершения job: миграция id идёт до app.exec(), пока UI не загружен, —
// так профиль получает окончательный id, и QML не увидит устаревший.
// false — ответа нет за timeoutMs (keyring заперт/завис); job остаётся жить.
bool waitForJob(QKeychain::Job *job, int timeoutMs)
{
    QEventLoop loop;
    bool finished = false;
    const auto connection = QObject::connect(
        job, &QKeychain::Job::finished, &loop,
        [&finished, &loop](QKeychain::Job *) {
            finished = true;
            loop.quit();
        });
    QTimer timer;
    timer.setSingleShot(true);
    QObject::connect(&timer, &QTimer::timeout, &loop, &QEventLoop::quit);
    job->start();
    timer.start(timeoutMs);
    loop.exec();
    QObject::disconnect(connection);
    return finished;
}

constexpr int kSyncTimeoutMs = 30000;

} // namespace

Secrets::Secrets(ConfigStore *config, QObject *parent)
    : QObject(parent)
    , m_config(config)
{
}

Secrets::~Secrets() = default;

QString Secrets::keyFor(const QString &id)
{
    return QLatin1String(kKeyPrefix) + id;
}

QString Secrets::errorText(int code, const QString &detail)
{
    const auto tr = [](const char *text) {
        return QCoreApplication::translate("Secrets", text);
    };
    switch (static_cast<QKeychain::Error>(code)) {
    case QKeychain::NoError:
        return QString();
    case QKeychain::EntryNotFound:
        return tr("ключ не найден");
    case QKeychain::CouldNotDeleteEntry:
        return tr("не удалось удалить запись");
    case QKeychain::AccessDeniedByUser:
        return tr("доступ отклонён пользователем");
    case QKeychain::AccessDenied:
        return tr("доступ к хранилищу запрещён");
    case QKeychain::NoBackendAvailable:
        return tr("KWallet недоступен");
    case QKeychain::NotImplemented:
        return tr("хранилище не поддерживается");
    case QKeychain::OtherError:
        break;
    }
    return detail.isEmpty() ? tr("ошибка хранилища ключей") : detail;
}

void Secrets::markSuccess()
{
    m_backend = Backend::Available;
}

void Secrets::markError(int code)
{
    const auto error = static_cast<QKeychain::Error>(code);
    if (error == QKeychain::NoBackendAvailable || error == QKeychain::NotImplemented)
        m_backend = Backend::Unavailable;
}

bool Secrets::keyringAvailable() const
{
    return m_backend == Backend::Available;
}

// ---------- учёт id с записями в keyring ----------

QStringList Secrets::secretIds() const
{
    QStringList out;
    if (!m_config)
        return out;
    const QVariantList raw = m_config->value(QStringLiteral("providers.secretIds")).toList();
    out.reserve(raw.size());
    for (const QVariant &value : raw) {
        const QString id = value.toString().trimmed();
        if (id.isEmpty() || out.contains(id))
            continue;
        out.append(id);
    }
    return out;
}

QSet<QString> Secrets::profileIds() const
{
    QSet<QString> out;
    if (!m_config)
        return out;
    const QVariantList raw = m_config->value(QStringLiteral("providers.profiles")).toList();
    for (const QVariant &value : raw) {
        const QString id = value.toMap().value(QStringLiteral("id")).toString().trimmed();
        if (!id.isEmpty())
            out.insert(id);
    }
    return out;
}

int Secrets::orphanCount() const
{
    if (!m_config)
        return 0;
    const QSet<QString> profiles = profileIds();
    int count = 0;
    for (const QString &id : secretIds()) {
        if (!profiles.contains(id))
            ++count;
    }
    return count;
}

void Secrets::refreshOrphans()
{
    const int count = orphanCount();
    if (count == m_orphanCount)
        return;
    m_orphanCount = count;
    emit orphansChanged(count);
}

void Secrets::rememberSecret(const QString &id)
{
    if (!m_config || id.isEmpty())
        return;
    QStringList ids = secretIds();
    if (ids.contains(id))
        return;
    ids.append(id);
    m_config->setValue(QStringLiteral("providers.secretIds"), QVariant(ids));
    refreshOrphans();
}

void Secrets::forgetSecret(const QString &id)
{
    if (!m_config || id.isEmpty())
        return;
    QStringList ids = secretIds();
    if (!ids.removeOne(id))
        return;
    m_config->setValue(QStringLiteral("providers.secretIds"), QVariant(ids));
    refreshOrphans();
}

void Secrets::pruneOrphans()
{
    if (!m_config)
        return;
    const QSet<QString> profiles = profileIds();
    const QStringList ids = secretIds();
    for (const QString &id : ids) {
        if (profiles.contains(id))
            continue;
        if (m_pruning.contains(id))
            continue; // удаление уже в полёте
        m_pruning.insert(id);
        remove(id);
    }
}

bool Secrets::isLoaded(const QString &id) const
{
    return m_loaded.contains(id.trimmed());
}

QString Secrets::cached(const QString &id) const
{
    return m_cache.value(id.trimmed());
}

void Secrets::store(const QString &id, const QString &secret)
{
    const QString cleanId = id.trimmed();
    if (cleanId.isEmpty()) {
        emit stored(id, false, QCoreApplication::translate("Secrets", "пустой идентификатор"));
        return;
    }
    if (secret.isEmpty()) {
        remove(cleanId);
        return;
    }
    if (m_backend == Backend::Unavailable) {
        emit stored(cleanId, false, errorText(QKeychain::NoBackendAvailable, QString()));
        return;
    }

    auto *job = new QKeychain::WritePasswordJob(QLatin1String(kService), this);
    job->setAutoDelete(true);
    // Без этого qtkeychain может положить секрет открытым текстом в QSettings.
    job->setInsecureFallback(false);
    job->setKey(keyFor(cleanId));
    job->setTextData(secret);

    connect(job, &QKeychain::Job::finished, this, [this, cleanId, secret](QKeychain::Job *job) {
        const int code = static_cast<int>(job->error());
        if (code == QKeychain::NoError) {
            markSuccess();
            m_cache.insert(cleanId, secret);
            m_loaded.insert(cleanId);
            // Запись в keyring появилась — запоминаем id для учёта сирот.
            rememberSecret(cleanId);
            emit stored(cleanId, true, QString());
            return;
        }
        markError(code);
        // Кэш не трогаем: старый ключ (если был) остаётся действительным.
        emit stored(cleanId, false, errorText(code, job->errorString()));
    });
    job->start();
}

void Secrets::remove(const QString &id)
{
    const QString cleanId = id.trimmed();
    if (cleanId.isEmpty()) {
        m_pruning.remove(id);
        emit removed(id, false, QCoreApplication::translate("Secrets", "пустой идентификатор"));
        return;
    }
    if (m_backend == Backend::Unavailable) {
        // job не запускался — снимаем пометку, чтобы prune мог повторить позже.
        m_pruning.remove(cleanId);
        emit removed(cleanId, false, errorText(QKeychain::NoBackendAvailable, QString()));
        return;
    }

    auto *job = new QKeychain::DeletePasswordJob(QLatin1String(kService), this);
    job->setAutoDelete(true);
    job->setInsecureFallback(false);
    job->setKey(keyFor(cleanId));

    connect(job, &QKeychain::Job::finished, this, [this, cleanId](QKeychain::Job *job) {
        const int code = static_cast<int>(job->error());
        m_pruning.remove(cleanId);
        if (code == QKeychain::NoError || code == QKeychain::EntryNotFound) {
            markSuccess();
            m_cache.insert(cleanId, QString());
            m_loaded.insert(cleanId);
            // Записи в keyring больше нет — id не нужно держать в учёте.
            forgetSecret(cleanId);
            emit removed(cleanId, true, QString());
            return;
        }
        markError(code);
        emit removed(cleanId, false, errorText(code, job->errorString()));
    });
    job->start();
}

void Secrets::load(const QString &id)
{
    const QString cleanId = id.trimmed();
    if (cleanId.isEmpty())
        return;

    if (m_loaded.contains(cleanId)) {
        // Уже известно (в т.ч. «ключа нет») — отвечаем асинхронно, как job.
        const bool ok = true;
        QTimer::singleShot(0, this, [this, cleanId, ok]() { emit loaded(cleanId, ok, QString()); });
        return;
    }
    if (m_loading.contains(cleanId))
        return; // запрос уже в полёте — дождёмся его сигнала
    if (m_backend == Backend::Unavailable) {
        QTimer::singleShot(0, this, [this, cleanId]() {
            emit loaded(cleanId, false, errorText(QKeychain::NoBackendAvailable, QString()));
        });
        return;
    }

    auto *job = new QKeychain::ReadPasswordJob(QLatin1String(kService), this);
    job->setAutoDelete(true);
    job->setInsecureFallback(false);
    job->setKey(keyFor(cleanId));
    m_loading.insert(cleanId);

    connect(job, &QKeychain::Job::finished, this, [this, cleanId](QKeychain::Job *job) {
        m_loading.remove(cleanId);
        const int code = static_cast<int>(job->error());
        if (code == QKeychain::NoError) {
            markSuccess();
            m_cache.insert(cleanId, static_cast<QKeychain::ReadPasswordJob *>(job)->textData());
            m_loaded.insert(cleanId);
            emit loaded(cleanId, true, QString());
            return;
        }
        if (code == QKeychain::EntryNotFound) {
            // Штатная ситуация: ключ просто не задан.
            markSuccess();
            m_cache.insert(cleanId, QString());
            m_loaded.insert(cleanId);
            emit loaded(cleanId, true, QString());
            return;
        }
        markError(code);
        // Не кэшируем ошибку: следующий load попробует снова.
        emit loaded(cleanId, false, errorText(code, job->errorString()));
    });
    job->start();
}

void Secrets::migrateProfiles(ConfigStore *config)
{
    if (!config)
        config = m_config;
    if (!config)
        return;
    // Учёт providers.secretIds живёт в том же хранилище.
    m_config = config;

    const QVariantList raw = config->value(QStringLiteral("providers.profiles")).toList();
    QHash<QString, QString> pending;
    for (const QVariant &value : raw) {
        const QVariantMap profile = value.toMap();
        const QString id = profile.value(QStringLiteral("id")).toString().trimmed();
        const QString key = profile.value(QStringLiteral("apiKey")).toString();
        if (id.isEmpty() || key.trimmed().isEmpty())
            continue; // уже мигрировано или ключа нет — повторно не трогаем
        pending.insert(id, key.trimmed());
    }
    if (pending.isEmpty())
        return;

    m_migrationConfig = config;
    m_migrating = QSet<QString>(pending.keyBegin(), pending.keyEnd());

    auto connection = std::make_shared<QMetaObject::Connection>();
    *connection = connect(this, &Secrets::stored, this,
                          [this, connection](const QString &id, bool ok, const QString &error) {
                              if (!m_migrating.contains(id))
                                  return;
                              m_migrating.remove(id);

                              ConfigStore *store = m_migrationConfig;
                              if (ok && store) {
                                  QVariantList list =
                                      store->value(QStringLiteral("providers.profiles")).toList();
                                  bool changed = false;
                                  for (QVariant &value : list) {
                                      QVariantMap profile = value.toMap();
                                      if (profile.value(QStringLiteral("id")).toString() != id)
                                          continue;
                                      profile.insert(QStringLiteral("apiKey"), QString());
                                      profile.insert(QStringLiteral("hasApiKey"), true);
                                      value = profile;
                                      changed = true;
                                  }
                                  if (changed)
                                      store->setValue(QStringLiteral("providers.profiles"), list);
                              } else if (!ok) {
                                  // Ключ остаётся в БД (не теряем данные), в UI — предупреждение.
                                  // Сам ключ нигде не печатаем.
                                  std::fprintf(stderr,
                                               "FlexiTranslate: API-ключ провайдера «%s» не перенесён "
                                               "в keyring: %s\n",
                                               qPrintable(id), qPrintable(error));
                              }

                              if (m_migrating.isEmpty()) {
                                  disconnect(*connection);
                                  m_migrationConfig = nullptr;
                              }
                          });

    for (auto it = pending.constBegin(); it != pending.constEnd(); ++it)
        store(it.key(), it.value());
}

// ---------- читаемые id профилей ----------

QString Secrets::makeIdImpl(const QString &name, const QString &type,
                            const QString &excludeId) const
{
    QString base = slugify(name);
    // Одни цифры (имя из символов + цифр, например «Кириллица2» → «2») — не id.
    bool hasLetter = false;
    for (const QChar ch : base) {
        if (ch >= QLatin1Char('a') && ch <= QLatin1Char('z')) {
            hasLetter = true;
            break;
        }
    }
    if (!hasLetter) {
        // Кириллица/символы без латиницы: имя не годится — берём тип.
        const QString fallback = slugify(type);
        base = (fallback.isEmpty() || fallback == QLatin1String("custom"))
                   ? QStringLiteral("provider")
                   : fallback;
    }

    QSet<QString> taken;
    if (m_config) {
        const QVariantList raw = m_config->value(QStringLiteral("providers.profiles")).toList();
        for (const QVariant &value : raw) {
            const QString id = value.toMap().value(QStringLiteral("id")).toString().trimmed();
            if (!id.isEmpty() && id != excludeId)
                taken.insert(id);
        }
    }
    for (const QString &id : secretIds()) {
        if (id != excludeId)
            taken.insert(id);
    }

    if (!taken.contains(base))
        return base;

    // Занято (другим профилем или записью в keyring) — суффикс -2, -3, …
    for (int n = 2; n < 1000; ++n) {
        const QString suffix = QLatin1Char('-') + QString::number(n);
        QString stem = base;
        if (stem.size() + suffix.size() > kMaxIdLength) {
            stem.truncate(kMaxIdLength - suffix.size());
            while (stem.endsWith(QLatin1Char('-')))
                stem.chop(1);
        }
        const QString candidate = stem + suffix;
        if (!taken.contains(candidate))
            return candidate;
    }
    return base;
}

QString Secrets::makeId(const QString &name, const QString &type) const
{
    return makeIdImpl(name, type, QString());
}

bool Secrets::readSecretSync(const QString &id, QString *secret, int *code, QString *error)
{
    auto *job = new QKeychain::ReadPasswordJob(QLatin1String(kService), this);
    job->setAutoDelete(true);
    job->setInsecureFallback(false);
    job->setKey(keyFor(id));
    if (!waitForJob(job, kSyncTimeoutMs)) {
        *code = QKeychain::OtherError;
        *error = QCoreApplication::translate("Secrets", "хранилище ключей не ответило вовремя");
        return false;
    }
    *code = static_cast<int>(job->error());
    if (*code == QKeychain::NoError) {
        markSuccess();
        if (secret)
            *secret = job->textData();
        return true;
    }
    if (*code == QKeychain::EntryNotFound) {
        // Штатно: записи нет (ключ не сохраняли или её уже удалили).
        markSuccess();
        if (secret)
            secret->clear();
        return true;
    }
    markError(*code);
    *error = errorText(*code, job->errorString());
    return true;
}

bool Secrets::writeSecretSync(const QString &id, const QString &secret, int *code, QString *error)
{
    auto *job = new QKeychain::WritePasswordJob(QLatin1String(kService), this);
    job->setAutoDelete(true);
    job->setInsecureFallback(false);
    job->setKey(keyFor(id));
    job->setTextData(secret);
    if (!waitForJob(job, kSyncTimeoutMs)) {
        *code = QKeychain::OtherError;
        *error = QCoreApplication::translate("Secrets", "хранилище ключей не ответило вовремя");
        return false;
    }
    *code = static_cast<int>(job->error());
    if (*code == QKeychain::NoError) {
        markSuccess();
        return true;
    }
    markError(*code);
    *error = errorText(*code, job->errorString());
    return true;
}

bool Secrets::deleteSecretSync(const QString &id, int *code, QString *error)
{
    auto *job = new QKeychain::DeletePasswordJob(QLatin1String(kService), this);
    job->setAutoDelete(true);
    job->setInsecureFallback(false);
    job->setKey(keyFor(id));
    // pruneOrphans() не должен дублировать удаление, если стартует раньше.
    m_pruning.insert(id);
    if (!waitForJob(job, kSyncTimeoutMs)) {
        m_pruning.remove(id);
        *code = QKeychain::OtherError;
        *error = QCoreApplication::translate("Secrets", "хранилище ключей не ответило вовремя");
        return false;
    }
    m_pruning.remove(id);
    *code = static_cast<int>(job->error());
    if (*code == QKeychain::NoError || *code == QKeychain::EntryNotFound) {
        markSuccess();
        return true;
    }
    markError(*code);
    *error = errorText(*code, job->errorString());
    return true;
}

bool Secrets::migrateProfileId(ConfigStore *config, int index, const QString &oldId,
                               const QString &newId)
{
    if (!config)
        return false;

    QVariantList list = config->value(QStringLiteral("providers.profiles")).toList();
    if (index < 0 || index >= list.size())
        return false;
    QVariantMap profile = list.at(index).toMap();
    if (profile.value(QStringLiteral("id")).toString().trimmed() != oldId)
        return false; // список уже изменился — не трогаем

    QStringList ids = secretIds();
    const bool tracked = ids.contains(oldId);
    const bool hasKey = tracked || profile.value(QStringLiteral("hasApiKey")).toBool();
    QString secret;

    if (hasKey) {
        if (m_backend == Backend::Unavailable) {
            std::fprintf(stderr,
                         "FlexiTranslate: id «%s» не изменён — keyring недоступен, "
                         "повтор при следующем запуске\n",
                         qPrintable(oldId));
            return false;
        }
        int code = QKeychain::NoError;
        QString error;
        if (!readSecretSync(oldId, &secret, &code, &error)) {
            std::fprintf(stderr,
                         "FlexiTranslate: ключ «%s» не прочитан из keyring, id не изменён: %s\n",
                         qPrintable(oldId), qPrintable(error));
            return false;
        }
        if (code == QKeychain::EntryNotFound) {
            // В учёте был, фактической записи нет — просто переименовываем.
            secret.clear();
            if (profile.value(QStringLiteral("hasApiKey")).toBool()) {
                profile.insert(QStringLiteral("hasApiKey"), false);
                list[index] = profile;
                config->setValue(QStringLiteral("providers.profiles"), list);
            }
        } else if (!secret.isEmpty()) {
            // 1) новая запись, 2) только после успеха — удаление старой.
            if (!writeSecretSync(newId, secret, &code, &error)) {
                std::fprintf(stderr,
                             "FlexiTranslate: ключ «%s» не перенесён в keyring (%s), "
                             "id не изменён\n",
                             qPrintable(oldId), qPrintable(error));
                return false;
            }
            if (code != QKeychain::NoError) {
                std::fprintf(stderr,
                             "FlexiTranslate: ключ «%s» не записан как «%s»: %s\n",
                             qPrintable(oldId), qPrintable(newId), qPrintable(error));
                return false;
            }
            if (!deleteSecretSync(oldId, &code, &error) || code != QKeychain::NoError) {
                std::fprintf(stderr,
                             "FlexiTranslate: старая запись «%s» не удалена (%s), id не изменён\n",
                             qPrintable(oldId), qPrintable(error));
                // Откат: новая запись больше не нужна, профиль остался на oldId.
                int ignored = QKeychain::NoError;
                QString ignoredError;
                deleteSecretSync(newId, &ignored, &ignoredError);
                return false;
            }
            // Кэш: старый id больше не существует, новый известен заранее.
            m_cache.remove(oldId);
            m_loaded.remove(oldId);
            m_loading.remove(oldId);
            m_cache.insert(newId, secret);
            m_loaded.insert(newId);
        }
    }

    // Профиль и учёт записей — одним заходом, уже после успешного переноса.
    list = config->value(QStringLiteral("providers.profiles")).toList();
    if (index >= list.size())
        return false;
    profile = list.at(index).toMap();
    if (profile.value(QStringLiteral("id")).toString().trimmed() != oldId)
        return false;
    profile.insert(QStringLiteral("id"), newId);
    list[index] = profile;
    config->setValue(QStringLiteral("providers.profiles"), list);

    if (tracked || !secret.isEmpty()) {
        ids.removeAll(oldId);
        if (!ids.contains(newId))
            ids.append(newId);
        config->setValue(QStringLiteral("providers.secretIds"), QVariant(ids));
    }
    return true;
}

void Secrets::migrateReadableIds(ConfigStore *config)
{
    if (!config)
        config = m_config;
    if (!config)
        return;
    m_config = config;

    // Технические id старых версий: "p" + Date.now().toString(36).
    static const QRegularExpression technical(QStringLiteral("^p[a-z0-9]{5,}$"));

    const int count = config->value(QStringLiteral("providers.profiles")).toList().size();
    bool changed = false;
    for (int i = 0; i < count; ++i) {
        const QVariantList list = config->value(QStringLiteral("providers.profiles")).toList();
        if (i >= list.size())
            break;
        const QVariantMap profile = list.at(i).toMap();
        const QString oldId = profile.value(QStringLiteral("id")).toString().trimmed();
        if (oldId.isEmpty() || !technical.match(oldId).hasMatch())
            continue;
        // Открытый ключ, который ещё не перенесён migrateProfiles(): id не
        // трогаем, иначе ключ уедет в keyring под старым id. Повтор при
        // следующем старте.
        if (!profile.value(QStringLiteral("apiKey")).toString().trimmed().isEmpty())
            continue;

        const QString newId = makeIdImpl(profile.value(QStringLiteral("name")).toString(),
                                         profile.value(QStringLiteral("type")).toString(), oldId);
        if (newId.isEmpty() || newId == oldId)
            continue;
        if (migrateProfileId(config, i, oldId, newId))
            changed = true;
    }
    if (changed)
        refreshOrphans();
}
