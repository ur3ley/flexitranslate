// SPDX-License-Identifier: GPL-3.0-or-later
// Секреты провайдеров (API-ключи) в системном keyring через qtkeychain
// (в KDE — KWallet). В SQLite хранится только флаг hasApiKey: сам ключ
// в настройки больше не пишется. QML-синглтон Secrets.
//
// service — "flexitranslate", key — "provider/<id профиля>".
// insecureFallback ВСЕГДА выключен: иначе qtkeychain сложил бы секрет
// открытым текстом в QSettings.
//
// Учёт записей: providers.secretIds — список id, для которых в keyring
// могла остаться запись. id добавляется после успешного store() и убирается
// после успешного remove(); при старте pruneOrphans() дочищает записей,
// профилей для которых уже нет (сироты после неудачного удаления профиля).
#pragma once

#include <QHash>
#include <QObject>
#include <QSet>
#include <QString>
#include <QStringList>

class ConfigStore;

class Secrets : public QObject
{
    Q_OBJECT
    Q_PROPERTY(int orphans READ orphanCount NOTIFY orphansChanged)

public:
    explicit Secrets(ConfigStore *config, QObject *parent = nullptr);
    ~Secrets() override;

    // Пустой secret = удалить ключ. Результат — сигнал stored().
    Q_INVOKABLE void store(const QString &id, const QString &secret);
    Q_INVOKABLE void remove(const QString &id);
    // Кэш → сигнал loaded (асинхронно); иначе читает keyring.
    Q_INVOKABLE void load(const QString &id);
    Q_INVOKABLE bool isLoaded(const QString &id) const;
    Q_INVOKABLE QString cached(const QString &id) const;
    // false, пока ни один job не завершился успешно, и после NoBackendAvailable.
    Q_INVOKABLE bool keyringAvailable() const;

    // Сколько id из providers.secretIds не соответствует ни одному профилю.
    Q_INVOKABLE int orphanCount() const;
    // Дочистка сирот в keyring: remove() для каждого «лишнего» id. Ошибки
    // оставляют id в списке до следующего вызова/старта.
    Q_INVOKABLE void pruneOrphans();

    // Одноразовая миграция: apiKey из providers.profiles → keyring,
    // в профиле остаётся hasApiKey = true. Вызывать до app.exec().
    void migrateProfiles(ConfigStore *config);

    // Читаемый id нового профиля из имени: нижний регистр, всё кроме a-z0-9 →
    // "-", повторы схлопываются, "-" по краям обрезаются, максимум 32 символа.
    // Пустой слаг (кириллица/символы) → тип, для custom → "provider". Занятые
    // id (providers.profiles + providers.secretIds) получают суффикс -2, -3, …
    // В QML вызывается при создании профиля; после создания id не меняется.
    Q_INVOKABLE QString makeId(const QString &name, const QString &type) const;

    // Одноразовая миграция технических id ("p" + Date.now().toString(36)) на
    // читаемые слаги с переносом секрета old → new в keyring (read → write →
    // delete). Вызывать после migrateProfiles(), до app.exec(): профиль
    // получает окончательный id до загрузки UI. Ошибка — id не меняется,
    // повтор при следующем старте.
    void migrateReadableIds(ConfigStore *config);

signals:
    void stored(const QString &id, bool ok, const QString &error);
    // Сам секрет через сигнал не передаётся: его отдаёт cached(id).
    void loaded(const QString &id, bool ok, const QString &error);
    void removed(const QString &id, bool ok, const QString &error);
    // Изменилось число сирот (список providers.secretIds или набор профилей).
    void orphansChanged(int count);

private:
    enum class Backend { Unknown, Available, Unavailable };

    static QString keyFor(const QString &id);
    static QString errorText(int code, const QString &detail);
    void markSuccess();
    void markError(int code);

    // Общая часть makeId(): excludeId — id мигрируемого профиля, который не
    // должен считаться занятым (иначе он сам себе мешает).
    QString makeIdImpl(const QString &name, const QString &type, const QString &excludeId) const;

    // Синхронные операции keyring — только для миграции id до app.exec().
    // Возвращают false, если ключница не ответила за отведённое время.
    bool readSecretSync(const QString &id, QString *secret, int *code, QString *error);
    bool writeSecretSync(const QString &id, const QString &secret, int *code, QString *error);
    bool deleteSecretSync(const QString &id, int *code, QString *error);

    // Переименование id в keyring и в БД для одного профиля. false — ничего не
    // изменено (ошибка уже в stderr).
    bool migrateProfileId(ConfigStore *config, int index, const QString &oldId,
                          const QString &newId);

    // Учёт providers.secretIds (только id, без самих секретов).
    QStringList secretIds() const;
    QSet<QString> profileIds() const;
    void rememberSecret(const QString &id);
    void forgetSecret(const QString &id);
    void refreshOrphans();

    ConfigStore *m_config = nullptr;
    int m_orphanCount = 0;

    QHash<QString, QString> m_cache;
    QSet<QString> m_loaded;
    QSet<QString> m_loading;
    // id, для которых уже запущено удаление (чтобы prune не дублировал job).
    QSet<QString> m_pruning;
    Backend m_backend = Backend::Unknown;

    // Состояние миграции (одноразовой, при старте).
    QSet<QString> m_migrating;
    ConfigStore *m_migrationConfig = nullptr;
};
