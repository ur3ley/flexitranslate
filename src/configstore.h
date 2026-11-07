// SPDX-License-Identifier: GPL-3.0-or-later
// Настройки FlexiTranslate — SQLite, одна ячейка = одна строка таблицы settings:
//   key TEXT PRIMARY KEY, value TEXT(JSON), updated INTEGER
// Изменение параметра — это UPDATE одной строки, а не перезапись файла целиком.
// Файл: ~/.local/share/flexitranslate/flexitranslate.db
#pragma once

#include <QObject>
#include <QString>
#include <QVariant>
#include <QVariantMap>

class ConfigStore : public QObject
{
    Q_OBJECT
    // Тёмная ли системная тема (по палитре Qt на старте) — для режима «Системная».
    Q_PROPERTY(bool systemDark READ systemDark CONSTANT)

public:
    explicit ConfigStore(QObject *parent = nullptr);
    ~ConfigStore() override;

    // Ключи точечные: "ui.theme", "translate.model", "providers.ollama.url"
    Q_INVOKABLE QVariant value(const QString &key, const QVariant &fallback = {}) const;
    Q_INVOKABLE void setValue(const QString &key, const QVariant &value);
    Q_INVOKABLE void remove(const QString &key);
    Q_INVOKABLE void reset(const QString &prefix);

    // Все ключи с префиксом (для форм и списков провайдеров).
    Q_INVOKABLE QVariantMap prefix(const QString &prefix) const;

    Q_INVOKABLE QString databasePath() const { return m_dbPath; }

    bool systemDark() const { return m_systemDark; }

    // Разбор командной строки: --set ключ=значение (можно несколько).
    // Возвращает список изменённых ключей; ошибки печатает в stderr.
    QStringList applyCommandLine(const QStringList &args);

    // Одноразовая миграция старых ключей translate.* в профиль text.profiles
    // "default": providerId/model/to + prompt = text.defaultPrompt, timeout 120,
    // disableReasoning true, text.activeId = "default", text.migrated = true.
    // Старые ключи не удаляются. Если профилей нет, а миграция уже была —
    // создаётся такой же профиль без переноса значений. У существующих профилей
    // добираются недостающие поля новой схемы (to/timeout/disableReasoning),
    // устаревшее from убирается; значения пользователя не перезаписываются.
    // Вызывать после установки переводчика, до app.exec(): UI видит готовый
    // text.activeId. Идемпотентно.
    void migrateTextProfiles();

signals:
    void changed(const QString &key);

private:
    bool openDatabase();
    void seedDefaults();
    QVariant decode(const QByteArray &json) const;
    QByteArray encode(const QVariant &value) const;
    static QVariantMap defaults();

    bool m_systemDark = false;
    QString m_dbPath;
    QString m_connection;
    bool m_ok = false;
};
