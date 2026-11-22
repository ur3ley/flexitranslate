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
    // Каталог данных (там же БД и диагностический лог) — для кнопки «Открыть папку».
    Q_INVOKABLE QString directory() const;

    // Реестр типов провайдеров (src/providertypes.cpp): QML берёт отсюда
    // подписи, категорию и значения по умолчанию вместо собственных литералов.
    Q_PROPERTY(QVariantList providerTypes READ providerTypes CONSTANT)
    QVariantList providerTypes() const;

    // Список языков {code,name,en} (src/languages.cpp): один источник для
    // главного окна и диалога настроек распознавания.
    Q_PROPERTY(QVariantList languages READ languages CONSTANT)
    QVariantList languages() const;

    // Дефолтные промпты — единственный источник для QML и CLI (P-14):
    // форма настроек и главное окно не держат своих копий шаблонов.
    Q_INVOKABLE QString defaultTextPrompt() const;
    Q_INVOKABLE QString defaultImagePrompt() const;
    Q_INVOKABLE QString defaultImageFallbackPrompt() const;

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

    // Одноразовая миграция настроек OCR (ocr.*) в профили image.profiles
    // "default": профиль создаётся на первом ИИ-провайдере (или пустом), язык
    // результата — глобальный image.to. ocr.translate/ocr.engine в промпт не
    // превращаются: tesseract промпт не использует, задачу профиля задаёт
    // пользователь. Ключи ocr.* остаются в БД. image.activeId — первый профиль;
    // image.migrated = true. Вызывать после migrateTextProfiles(), до app.exec().
    // Идемпотентно.
    void migrateImageProfiles();

    // Приведение image.profiles к схеме v5 {id,name,providerId,model,prompt,
    // fallbackMode,fallbackPrompt,disableReasoning,timeout}: язык/to из старых
    // профилей переносятся в image.to и tesseract.languages, старый bool
    // fallbackTesseract превращается в fallbackMode ("translate"/"none"),
    // «мёртвые» профили переключаются на первый ИИ-провайдер.
    // Tesseract-профили провайдеров не трогаются: это легальные провайдеры
    // категории OCR. Вызывать после migrateImageProfiles() при каждом старте.
    // Идемпотентно.
    void normalizeImageProfiles();

    // Одноразовая миграция старых настроек вкладки Tesseract (tesseract.path/
    // languages/timeout) в профиль провайдера type=="tesseract" (категория OCR,
    // поля path/lang/timeout). Флаг tesseract.migrated; если профиль уже есть —
    // только флаг. Старые ключи остаются в БД. Вызывать после
    // normalizeImageProfiles(), до app.exec(). Идемпотентно.
    void migrateTesseractProvider();

    // Миграция локального STT: если среди profiles нет профиля
    // type=="transcribecpp" — добавляется «Transcribe» (id "transcribe",
    // занят — "transcribe-2", …), модель пустая, языки — dictation.lang, если
    // он задан, иначе ru+en. Флага нет: признак — наличие профиля, поэтому
    // повторный запуск ничего не добавляет. Существующие профили и
    // audio.sttProviderId не меняются (выбор — через fallback в UI/CLI).
    // Вызывать после migrateTesseractProvider(), до app.exec(). Идемпотентно.
    void migrateSttProvider();

    // Одноразовая миграция ключа audio.sttEngine (режим движка распознавания:
    // "builtin" | "external"). У новых баз значение уже "builtin" из defaults.
    // Если audio.sttProviderId указывает на внешний профиль (handy/whispercpp),
    // выставляется "external" — пользователь выбрал его раньше явно; иначе
    // "builtin". Признак выполненной миграции — audio.sttEngineMigrated:
    // дальнейший выбор пользователя (в т.ч. обратно на "builtin") не трогается.
    // Вызывать после migrateSttProvider(), до app.exec(). Идемпотентно.
    void migrateSttEngine();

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
