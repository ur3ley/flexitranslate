// SPDX-License-Identifier: GPL-3.0-or-later
// Настройки FlexiTranslate — SQLite, одна ячейка = одна строка таблицы settings:
//   key TEXT PRIMARY KEY, value TEXT(JSON), updated INTEGER
// Изменение параметра — это UPDATE одной строки, а не перезапись файла целиком.
// Файл: ~/.local/share/flexitranslate/flexitranslate.db
#pragma once

#include <QObject>
#include <QString>
#include <QVariant>
#include <QVariantList>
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
    // value() намеренно совместим по сигнатуре и возвращает fallback, если ключа
    // нет ИЛИ значение не читается (SQL/JSON-ошибка). Отличить эти случаи можно
    // через hasKey() и профильные записи: при ошибке чтения в journald/stderr
    // уходит qWarning с ключом и префиксом сырого значения.
    Q_INVOKABLE QVariant value(const QString &key, const QVariant &fallback = {}) const;
    // source — для журнала: откуда пришла запись (QML-функция, миграция, CLI).
    Q_INVOKABLE void setValue(const QString &key, const QVariant &value,
                              const QString &source = QString());
    Q_INVOKABLE void remove(const QString &key);
    Q_INVOKABLE void reset(const QString &prefix);

    // Есть ли строка в settings (в отличие от value() не путает «нет ключа» с
    // «значение пустое/битое»). Нужен формам профилей перед созданием нового
    // массива: пустой список при существующем ключе — это ошибка чтения.
    Q_INVOKABLE bool hasKey(const QString &key) const;

    // Запись профильного списка (text.profiles / image.profiles и любых похожих).
    // Параметр именно QVariantList: QML-массив конвертируется в него штатно, без
    // зависимости от того, как очередная версия Qt маршаллит JS-значения в
    // QVariant (в Qt 6.12.1 QVariant-параметр получал QJSValue и сериализовался
    // в null). В отличие от setValue() не даёт потерять данные:
    //  * валидация: массив словарей, у каждого непустой строковый id, id уникальны —
    //    иначе отказ (false, qWarning), в БД ничего не пишется;
    //  * пустой список поверх непустого сохранённого — отказ (false, qWarning);
    //  * последний непустой снимок сохраняется в <key>.prev (тот же формат
    //    {"v":...}) — источник для восстановления, если значение потеряется;
    //  * ошибка чтения текущего значения — тоже отказ: непрочитанное значение
    //    нельзя затирать (оно может быть восстановимо вручную).
    // Возвращает true только если запись реально выполнена.
    Q_INVOKABLE bool setProfiles(const QString &key, const QVariantList &list,
                                 const QString &source = QString());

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
    // Результат честного чтения строки: ключа нет | прочитано | ошибка (SQL/JSON).
    enum class ReadStatus { Missing, Ok, Error };
    struct ReadResult
    {
        ReadStatus status = ReadStatus::Error;
        QVariant value;
    };

    bool openDatabase();
    void seedDefaults();
    ReadResult readRaw(const QString &key) const;
    bool writeValue(const QString &key, const QVariant &value, const QString &source);
    QVariant decode(const QByteArray &json) const;
    QByteArray encode(const QVariant &value) const;
    // QML отдаёт JS-массив в Q_INVOKABLE-параметр QVariant как QJSValue (Qt
    // 6.12.1): без разворачивания QJsonDocument пишет {"v":null} — так терялись
    // профили. Разворачивает QJSValue (рекурсивно, средствами QJSValue).
    static QVariant fromQml(const QVariant &value);
    // Профильный список для миграции: false — значение есть, но не читается
    // (ничего не писать). Пустой список при существующем ключе — попытка
    // восстановления из <key>.prev; restored=true, если значение вернули в key.
    bool loadProfilesForMigration(const QString &key, QVariantList *list, bool *restored = nullptr);
    static QVariantMap defaults();

    bool m_systemDark = false;
    QString m_dbPath;
    QString m_connection;
    bool m_ok = false;
};
