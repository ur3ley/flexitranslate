// SPDX-License-Identifier: GPL-3.0-or-later
// FlexiTranslate — офлайн-переводчик: перевод, OCR, диктовка, озвучка.

#include <QAction>
#include <QApplication>
#include <QClipboard>
#include <QCryptographicHash>
#include <QKeyEvent>
#include <QLockFile>
#include <QMimeData>
#include <QMessageBox>
#include <QPointer>
#include <QLocale>
#include <QTranslator>
#include <QDir>
#include <QEventLoop>
#include <QQmlContext>
#include <QQmlEngine>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QDateTime>
#include <QStandardPaths>
#include <QHash>
#include <QIcon>
#include <QMenu>
#include <QQmlApplicationEngine>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QScreen>
#include <QAudioDevice>
#include <QSoundEffect>
#include <QSystemTrayIcon>
#include <QTextToSpeech>
#include <QTimer>
#include <QUrl>

#include <cstdio>
#include <memory>
#include <QVariantList>
#include <QVariantMap>

#include "audiodevices.h"
#include "configstore.h"
#include "chattemplate.h"
#include "fileservice.h"
#include "ocr.h"
#include "providerprobe.h"
#include "providertypes.h"
#include "recorder.h"
#include "requestlog.h"
#include "silencedetector.h"
#include "secrets.h"
#include "stt.h"
#include "sttmodels.h"
#include "systemaudio.h"
#include "tessdata.h"
#include "translator.h"
#include "tts.h"

#include <cstdio>

namespace {

// Журнал геометрии главного окна (диагностика проблем с maximized/размером).
// Пишется в <GenericData>/flexitranslate/window.log, очищается при старте.
void logWindowState(QWindow *window, const QString &tag)
{
    if (!window)
        return;
    static QFile file(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
                      + QStringLiteral("/flexitranslate/window.log"));
    if (!file.isOpen() && !file.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text))
        return;
    const QScreen *screen = window->screen();
    const QString line =
        QStringLiteral("%1 %2 | vis=%3 states=0x%4 visible=%5 geom=%6x%7+%8+%9 "
                       "screen=%10x%11 avail=%12x%13 dpr=%14 plat=%15")
            .arg(QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss.zzz")), tag)
            .arg(int(window->visibility()))
            .arg(int(window->windowStates()))
            .arg(window->isVisible())
            .arg(window->width()).arg(window->height())
            .arg(window->x()).arg(window->y())
            .arg(screen ? screen->geometry().width() : -1)
            .arg(screen ? screen->geometry().height() : -1)
            .arg(screen ? screen->availableGeometry().width() : -1)
            .arg(screen ? screen->availableGeometry().height() : -1)
            .arg(screen ? screen->devicePixelRatio() : 0.0)
            .arg(QGuiApplication::platformName());
    file.write(line.toUtf8());
    file.write("\n");
    file.flush();
}

// --translate-test: рендер промпта как в Main.qml. Английские названия языков
// продублированы здесь только для CLI-проверки (в UI — languageTable).
QString languageNameForCode(const QString &code)
{
    static const QHash<QString, QString> names{
        {QStringLiteral("ru"), QStringLiteral("Russian")},
        {QStringLiteral("en"), QStringLiteral("English")},
        {QStringLiteral("ar"), QStringLiteral("Arabic")},
        {QStringLiteral("bg"), QStringLiteral("Bulgarian")},
        {QStringLiteral("bn"), QStringLiteral("Bengali")},
        {QStringLiteral("ca"), QStringLiteral("Catalan")},
        {QStringLiteral("cs"), QStringLiteral("Czech")},
        {QStringLiteral("da"), QStringLiteral("Danish")},
        {QStringLiteral("de"), QStringLiteral("German")},
        {QStringLiteral("el"), QStringLiteral("Greek")},
        {QStringLiteral("es"), QStringLiteral("Spanish")},
        {QStringLiteral("et"), QStringLiteral("Estonian")},
        {QStringLiteral("fa"), QStringLiteral("Persian")},
        {QStringLiteral("fi"), QStringLiteral("Finnish")},
        {QStringLiteral("fil-ph"), QStringLiteral("Filipino")},
        {QStringLiteral("fr"), QStringLiteral("French")},
        {QStringLiteral("gu"), QStringLiteral("Gujarati")},
        {QStringLiteral("he"), QStringLiteral("Hebrew")},
        {QStringLiteral("hi"), QStringLiteral("Hindi")},
        {QStringLiteral("hr"), QStringLiteral("Croatian")},
        {QStringLiteral("hu"), QStringLiteral("Hungarian")},
        {QStringLiteral("id"), QStringLiteral("Indonesian")},
        {QStringLiteral("is"), QStringLiteral("Icelandic")},
        {QStringLiteral("it"), QStringLiteral("Italian")},
        {QStringLiteral("ja"), QStringLiteral("Japanese")},
        {QStringLiteral("kn"), QStringLiteral("Kannada")},
        {QStringLiteral("ko"), QStringLiteral("Korean")},
        {QStringLiteral("lt"), QStringLiteral("Lithuanian")},
        {QStringLiteral("lv"), QStringLiteral("Latvian")},
        {QStringLiteral("ml"), QStringLiteral("Malayalam")},
        {QStringLiteral("mr"), QStringLiteral("Marathi")},
        {QStringLiteral("nl"), QStringLiteral("Dutch")},
        {QStringLiteral("no"), QStringLiteral("Norwegian")},
        {QStringLiteral("pa"), QStringLiteral("Punjabi")},
        {QStringLiteral("pl"), QStringLiteral("Polish")},
        {QStringLiteral("pt"), QStringLiteral("Portuguese")},
        {QStringLiteral("ro"), QStringLiteral("Romanian")},
        {QStringLiteral("sk"), QStringLiteral("Slovak")},
        {QStringLiteral("sl"), QStringLiteral("Slovenian")},
        {QStringLiteral("sr"), QStringLiteral("Serbian")},
        {QStringLiteral("sv"), QStringLiteral("Swedish")},
        {QStringLiteral("sw"), QStringLiteral("Swahili")},
        {QStringLiteral("ta"), QStringLiteral("Tamil")},
        {QStringLiteral("te"), QStringLiteral("Telugu")},
        {QStringLiteral("th"), QStringLiteral("Thai")},
        {QStringLiteral("tr"), QStringLiteral("Turkish")},
        {QStringLiteral("uk"), QStringLiteral("Ukrainian")},
        {QStringLiteral("ur"), QStringLiteral("Urdu")},
        {QStringLiteral("vi"), QStringLiteral("Vietnamese")},
        {QStringLiteral("zh"), QStringLiteral("Chinese")},
        {QStringLiteral("zu"), QStringLiteral("Zulu")},
    };
    return names.value(code.toLower(), code);
}

QString renderTestPrompt(const QString &sourceText, const QVariantMap &profile,
                         ConfigStore &config, QString *systemPrompt = nullptr)
{
    QString prompt = profile.value(QStringLiteral("prompt")).toString();
    if (prompt.isEmpty())
        prompt = config.value(QStringLiteral("text.defaultPrompt"), QString()).toString();
    if (prompt.isEmpty())
        prompt = config.defaultTextPrompt();

    const QString code = profile.value(QStringLiteral("to"), QStringLiteral("ru"))
                             .toString()
                             .toLower();
    const QString mode = profile.value(QStringLiteral("promptMode")).toString();
    const auto render = [&](const QString &part) {
        QString out = part;
        out.replace(QStringLiteral("{target_lang}"), languageNameForCode(code));
        out.replace(QStringLiteral("{target_code}"), code);
        out.replace(QStringLiteral("{text}"), sourceText);
        return out;
    };

    // P-01: в CLI повторяем только явный режим «system» (авто требует детекта
    // шаблона, который делает QML): часть шаблона до {text} → system.
    if (systemPrompt != nullptr && mode == QLatin1String("system")) {
        const int marker = prompt.indexOf(QStringLiteral("{text}"));
        if (marker >= 0) {
            *systemPrompt = render(prompt.left(marker)).trimmed();
            return render(prompt.mid(marker));
        }
        *systemPrompt = render(prompt).trimmed();
        return sourceText;
    }

    QString rendered = render(prompt);
    if (!prompt.contains(QStringLiteral("{text}")))
        rendered += QStringLiteral("\n\n\n") + sourceText;
    return rendered;
}

// --translate-test "ТЕКСТ": активный (или первый) текстовый профиль, его
// провайдер, один запрос через Translator. Печать TRANSLATE-OK/FAIL, код 0/4.
int runTranslateTest(ConfigStore &config, Translator &translator, ChatTemplate &templates,
                     const QString &sourceText)
{
    const auto fail = [](const QString &error) {
        std::printf("TRANSLATE-FAIL: %s\n", qPrintable(error));
        std::fflush(stdout);
        return 4;
    };

    const QVariantList profiles = config.value(QStringLiteral("text.profiles"), QVariantList{})
                                      .toList();
    QVariantMap profile;
    const QString activeId = config.value(QStringLiteral("text.activeId"), QString()).toString();
    for (const auto &value : profiles) {
        const QVariantMap map = value.toMap();
        if (map.value(QStringLiteral("id")).toString() == activeId) {
            profile = map;
            break;
        }
    }
    if (profile.isEmpty() && !profiles.isEmpty())
        profile = profiles.constFirst().toMap();
    if (profile.isEmpty())
        return fail(QStringLiteral("нет текстового профиля"));

    const QString providerId = profile.value(QStringLiteral("providerId")).toString();
    QVariantMap provider;
    const QVariantList providers = config.value(QStringLiteral("providers.profiles"), QVariantList{})
                                       .toList();
    for (const auto &value : providers) {
        const QVariantMap map = value.toMap();
        if (map.value(QStringLiteral("id")).toString() == providerId) {
            provider = map;
            break;
        }
    }
    if (provider.isEmpty())
        return fail(QStringLiteral("провайдер не найден: %1").arg(providerId));

    QString model = profile.value(QStringLiteral("model")).toString().trimmed();
    if (model.isEmpty())
        model = provider.value(QStringLiteral("model")).toString().trimmed();

    const QString type = provider.value(QStringLiteral("type")).toString();
    const QString url = provider.value(QStringLiteral("url")).toString();
    const QString target = profile.value(QStringLiteral("to"), QStringLiteral("ru")).toString();
    const bool disableReasoning =
        profile.value(QStringLiteral("disableReasoning"), true).toBool();
    const int timeout = qBound(1, profile.value(QStringLiteral("timeout"), 120).toInt(), 3600);

    if (url.trimmed().isEmpty())
        return fail(QStringLiteral("URL провайдера не задан"));

    // P-02/P-07: в CLI детект шаблона не запускается из QML — определяем сами,
    // иначе стоп-последовательности и авто-режим промпта останутся неизвестными.
    if (!model.isEmpty()) {
        QEventLoop templateLoop;
        const QMetaObject::Connection connection = QObject::connect(
            &templates, &ChatTemplate::detected, &templateLoop,
            [&](const QString &detectedProvider, const QString &detectedModel) {
                if (detectedProvider == providerId && detectedModel == model)
                    templateLoop.quit();
            });
        QTimer::singleShot(2500, &templateLoop, &QEventLoop::quit);
        templates.detect(providerId, type, url, model);
        templateLoop.exec();
        QObject::disconnect(connection);
    }

    QString systemPrompt;
    const QString prompt = renderTestPrompt(sourceText, profile, config, &systemPrompt);

    int code = 4;
    QString requestId;
    QEventLoop loop;

    const double temperature =
        qBound(0.0, profile.value(QStringLiteral("temperature"), 0.0).toDouble(), 2.0);
    requestId = translator.translate(providerId, type, url, model, prompt, sourceText,
                                     target, disableReasoning, timeout, temperature,
                                     systemPrompt);

    QObject::connect(
        &translator, &Translator::finished, &loop,
        [&](const QString &id, bool ok, const QString &text, const QString &error) {
            if (id != requestId)
                return;
            if (ok) {
                std::printf("TRANSLATE-OK: %s\n", text.toUtf8().constData());
                code = 0;
            } else {
                std::printf("TRANSLATE-FAIL: %s\n", qPrintable(error));
                code = 4;
            }
            std::fflush(stdout);
            loop.quit();
        });

    QTimer::singleShot((timeout + 5) * 1000, &loop, [&]() {
        std::printf("TRANSLATE-FAIL: таймаут\n");
        std::fflush(stdout);
        code = 4;
        loop.quit();
    });

    loop.exec();
    return code;
}

// --ocr-test PATH: активный (или первый) профиль изображений, провайдер/fallback
// из конфига, промпт с подстановками как в Main.qml. Для MT-провайдера
// (LibreTranslate/Lingva) — Tesseract, затем перевод распознанного текста.
// Печать OCR-OK/FAIL, код 0/4.
int runOcrTest(ConfigStore &config, Ocr &ocr, Translator &translator, const QString &imagePath)
{
    const auto fail = [](const QString &error) {
        std::printf("OCR-FAIL: %s\n", qPrintable(error));
        std::fflush(stdout);
        return 4;
    };

    if (imagePath.isEmpty() || !QFileInfo::exists(imagePath))
        return fail(QStringLiteral("файл изображения не найден"));

    const QVariantList profiles =
        config.value(QStringLiteral("image.profiles"), QVariantList{}).toList();
    const QString activeId = config.value(QStringLiteral("image.activeId"), QString()).toString();
    QVariantMap profile;
    for (const auto &value : profiles) {
        const QVariantMap map = value.toMap();
        if (map.value(QStringLiteral("id")).toString() == activeId) {
            profile = map;
            break;
        }
    }
    if (profile.isEmpty() && !profiles.isEmpty())
        profile = profiles.constFirst().toMap();
    if (profile.isEmpty())
        return fail(QStringLiteral("нет профиля изображений"));

    const QString providerId = profile.value(QStringLiteral("providerId")).toString();
    const QVariantList providers =
        config.value(QStringLiteral("providers.profiles"), QVariantList{}).toList();
    const auto providerById = [&providers](const QString &id) {
        for (const auto &value : providers) {
            const QVariantMap map = value.toMap();
            if (map.value(QStringLiteral("id")).toString() == id)
                return map;
        }
        return QVariantMap{};
    };
    const QVariantMap provider = providerById(providerId);
    if (provider.isEmpty())
        return fail(QStringLiteral("провайдер не найден: %1").arg(providerId));

    // Язык результата — глобальный image.to (селектор в главном окне).
    const QString rawPrompt = profile.value(QStringLiteral("prompt")).toString();
    const QString defaultPrompt = config.value(QStringLiteral("image.defaultPrompt"), QString())
                                      .toString();
    QString prompt = rawPrompt.isEmpty() ? defaultPrompt : rawPrompt;
    const QString to = config.value(QStringLiteral("image.to"), QStringLiteral("ru"))
                           .toString()
                           .toLower();
    prompt.replace(QStringLiteral("{target_lang}"), languageNameForCode(to));
    prompt.replace(QStringLiteral("{target_code}"), to);

    // Промпт пост-обработки OCR-текста: модель получает текст, а не картинку,
    // поэтому у fallback отдельный шаблон (пусто = image.defaultFallbackPrompt).
    const QString rawPostPrompt = profile.value(QStringLiteral("fallbackPrompt")).toString();
    const QString defaultPostPrompt =
        config.value(QStringLiteral("image.defaultFallbackPrompt"), QString()).toString();
    QString postPrompt = rawPostPrompt.isEmpty() ? defaultPostPrompt : rawPostPrompt;
    postPrompt.replace(QStringLiteral("{target_lang}"), languageNameForCode(to));
    postPrompt.replace(QStringLiteral("{target_code}"), to);

    const QString type = provider.value(QStringLiteral("type")).toString();
    // MT-провайдер (LibreTranslate/Lingva): vision нет — Tesseract читает
    // текст, перевод делает Translator (как в UI). Модель/промпты не нужны.
    const bool mt = type == QLatin1String("libretranslate") || type == QLatin1String("lingva");
    // fallbackMode: "none" — ошибка ИИ как есть, "ocr" — сырой текст,
    // "translate" — OCR + пост-обработка промптом (обычно перевод);
    // "forceOcr"/"forceTranslate" — всегда Tesseract, без запроса к vision.
    QString fallbackMode = profile.value(QStringLiteral("fallbackMode")).toString();
    if (fallbackMode != QLatin1String("none") && fallbackMode != QLatin1String("ocr")
        && fallbackMode != QLatin1String("translate")
        && fallbackMode != QLatin1String("forceOcr")
        && fallbackMode != QLatin1String("forceTranslate")) {
        fallbackMode = profile.value(QStringLiteral("fallbackTesseract"), true).toBool()
                           ? QStringLiteral("translate")
                           : QStringLiteral("none");
    }
    // MT-провайдер: всегда Tesseract, без пост-обработки промптом.
    const bool forceTesseract = mt || fallbackMode == QLatin1String("forceOcr")
                                || fallbackMode == QLatin1String("forceTranslate");
    const bool useFallback = fallbackMode != QLatin1String("none");
    const bool postProcess =
        !mt
        && (fallbackMode == QLatin1String("translate")
            || fallbackMode == QLatin1String("forceTranslate"))
        && !postPrompt.trimmed().isEmpty();

    // Tesseract-fallback: язык/путь/таймаут берём из первого профиля
    // провайдера type=="tesseract" (категория OCR). Нет профиля — дефолты.
    QString fallbackPath = QStringLiteral("tesseract");
    QString fallbackLang;
    QString tessdataDir;
    int fallbackTimeoutSec = 60;
    bool preprocess = true;
    for (const auto &value : providers) {
        const QVariantMap map = value.toMap();
        if (map.value(QStringLiteral("type")).toString() != QLatin1String("tesseract"))
            continue;
        const QString path = map.value(QStringLiteral("path")).toString().trimmed();
        if (!path.isEmpty())
            fallbackPath = path;
        fallbackLang = map.value(QStringLiteral("lang")).toString().trimmed();
        tessdataDir = map.value(QStringLiteral("tessdata")).toString().trimmed();
        fallbackTimeoutSec =
            qBound(5, map.value(QStringLiteral("timeout"), 60).toInt(), 600);
        preprocess = map.value(QStringLiteral("preprocess"), true).toBool();
        break;
    }

    QVariantMap params;
    params.insert(QStringLiteral("providerId"), providerId);
    params.insert(QStringLiteral("type"), type);
    params.insert(QStringLiteral("url"), provider.value(QStringLiteral("url")).toString());
    params.insert(QStringLiteral("path"), provider.value(QStringLiteral("path")).toString());
    params.insert(QStringLiteral("model"), mt ? QString() : profile.value(QStringLiteral("model")).toString());
    params.insert(QStringLiteral("prompt"), mt ? QString() : prompt);
    params.insert(QStringLiteral("postPrompt"), mt ? QString() : postPrompt);
    params.insert(QStringLiteral("imagePath"), imagePath);
    params.insert(QStringLiteral("lang"), fallbackLang);
    params.insert(QStringLiteral("tessdataDir"), tessdataDir);
    params.insert(QStringLiteral("fallbackType"),
                  useFallback ? QStringLiteral("tesseract") : QString());
    params.insert(QStringLiteral("fallbackPath"), fallbackPath);
    params.insert(QStringLiteral("fallbackTimeoutSec"), fallbackTimeoutSec);
    params.insert(QStringLiteral("preprocess"), preprocess);
    params.insert(QStringLiteral("useSystemTessdata"),
                  config.value(QStringLiteral("tessdata.showSystem"), true).toBool());
    params.insert(QStringLiteral("disableReasoning"),
                  profile.value(QStringLiteral("disableReasoning"), true).toBool());
    params.insert(QStringLiteral("temperature"),
                  profile.value(QStringLiteral("temperature"), 1.0).toDouble());
    params.insert(QStringLiteral("maxSide"), profile.value(QStringLiteral("maxSide"), 1568).toInt());
    params.insert(QStringLiteral("postProcessOcr"), postProcess);
    params.insert(QStringLiteral("forceTesseract"), forceTesseract);
    const int timeout =
        qBound(1, profile.value(QStringLiteral("timeout"), 120).toInt(), 3600);
    params.insert(QStringLiteral("timeoutSec"), timeout);

    int code = 4;
    QString requestId;
    QString recognized;
    QEventLoop loop;
    requestId = ocr.process(params);

    QObject::connect(&ocr, &Ocr::finished, &loop,
                     [&](const QString &id, bool ok, const QString &text, const QString &error) {
                         if (id != requestId)
                             return;
                         if (ok) {
                             if (!mt)
                                 std::printf("OCR-OK: %s\n", text.toUtf8().constData());
                             recognized = text;
                             code = 0;
                         } else {
                             std::printf("OCR-FAIL: %s\n", qPrintable(error));
                             code = 4;
                         }
                         std::fflush(stdout);
                         loop.quit();
                     });

    // Видение + возможный fallback + пост-обработка: запас на каждый этап.
    QTimer::singleShot((timeout * 3 + 10) * 1000, &loop, [&]() {
        std::printf("OCR-FAIL: таймаут\n");
        std::fflush(stdout);
        code = 4;
        loop.quit();
    });

    loop.exec();

    // MT-провайдер: распознанный текст переводим тем же Translator, что и UI.
    if (code != 0 || !mt)
        return code;

    // «Только OCR» в MT-профиле: распознанный текст остаётся без перевода.
    if (fallbackMode == QLatin1String("forceOcr")) {
        std::printf("OCR-OK: %s\n", recognized.toUtf8().constData());
        std::fflush(stdout);
        return 0;
    }

    int translateCode = 4;
    QEventLoop translateLoop;
    const QString translateId =
        translator.translate(providerId, type, provider.value(QStringLiteral("url")).toString(),
                             QString(), QString(), recognized, to, true, timeout);
    QObject::connect(
        &translator, &Translator::finished, &translateLoop,
        [&](const QString &id, bool ok, const QString &text, const QString &error) {
            if (id != translateId)
                return;
            if (ok) {
                std::printf("OCR-OK: %s\n", text.toUtf8().constData());
                translateCode = 0;
            } else {
                std::printf("OCR-FAIL: %s\n", qPrintable(error));
                translateCode = 4;
            }
            std::fflush(stdout);
            translateLoop.quit();
        });
    QTimer::singleShot((timeout + 10) * 1000, &translateLoop, [&]() {
        std::printf("OCR-FAIL: таймаут перевода\n");
        std::fflush(stdout);
        translateCode = 4;
        translateLoop.quit();
    });
    translateLoop.exec();
    return translateCode;
}

// --tts-test "ТЕКСТ": произнести текст системным движком Qt Speech.
// Печать TTS-OK/TTS-FAIL, код 0/4.
int runTtsTest(Tts &tts, const QString &text)
{
    const QStringList engines = tts.engines();
    if (engines.isEmpty()) {
        std::printf("TTS-FAIL: %s\n",
                    qPrintable(QCoreApplication::translate(
                        "main",
                        "Qt Speech: не найдены движки синтеза речи (установите speech-dispatcher или flite)")));
        std::fflush(stdout);
        return 4;
    }
    if (text.trimmed().isEmpty()) {
        std::printf("TTS-FAIL: не задан текст\n");
        std::fflush(stdout);
        return 4;
    }

    int code = 4;
    bool finished = false;
    bool started = false;
    QEventLoop loop;

    const auto fail = [&](const QString &error) {
        if (finished)
            return;
        finished = true;
        std::printf("TTS-FAIL: %s\n", qPrintable(error));
        std::fflush(stdout);
        code = 4;
        loop.quit();
    };

    QObject::connect(&tts, &Tts::stateChanged, &loop, [&]() {
        const int state = tts.state();
        if (state == static_cast<int>(QTextToSpeech::Speaking)) {
            started = true;
            return;
        }
        if (started && state == static_cast<int>(QTextToSpeech::Ready)) {
            if (finished)
                return;
            finished = true;
            std::printf("TTS-OK\n");
            std::fflush(stdout);
            code = 0;
            loop.quit();
            return;
        }
        if (state == static_cast<int>(QTextToSpeech::Error))
            fail(tts.lastError().isEmpty() ? QStringLiteral("ошибка движка синтеза")
                                           : tts.lastError());
    });
    QObject::connect(&tts, &Tts::errorOccurred, &loop,
                     [&](const QString &message) { fail(message); });

    QTimer::singleShot(60 * 1000, &loop, [&]() { fail(QStringLiteral("таймаут")); });

    tts.speak(text);
    loop.exec();
    return code;
}

// --stt-test PATH: расшифровка аудиофайла без UI. Профиль — по режиму движка
// (audio.sttEngine): "builtin" — только transcribecpp (модель в приложении),
// "external" — только внешние CLI (handy/whispercpp). Внутри режима:
// audio.sttProviderId, иначе первый профиль с рабочим файлом модели (для
// встроенного), иначе первый профиль режима. Печать STT-OK/STT-FAIL, код 0/4.
// Правило выбора общее с QML (qml/Main.qml sttProvider(), qml/SettingsWindow.qml
// audioSttId()) — режимы не переключаются молча: без Handy встроенный движок
// работает, без модели встроенный даёт понятную ошибку.
QString sttEngineMode(ConfigStore &config)
{
    const QString mode = config.value(QStringLiteral("audio.sttEngine"),
                                      QStringLiteral("builtin"))
                             .toString()
                             .trimmed()
                             .toLower();
    return mode == QLatin1String("external") ? QStringLiteral("external")
                                             : QStringLiteral("builtin");
}

// Текст ошибки «встроенный движок без модели» — дословно тот же в QML.
QString sttModelMissingText()
{
    return QStringLiteral("Модель не выбрана — откройте «Аудио → Распознавание речи → Модели»");
}

// Текст ошибки «внешний режим, а внешних профилей нет».
QString sttNoExternalEngineText()
{
    return QStringLiteral("Внешний движок не выбран — добавьте его в „Провайдеры“ "
                          "или переключитесь на встроенный");
}

QVariantMap resolveSttProfile(ConfigStore &config)
{
    const QString mode = sttEngineMode(config);
    const bool external = mode == QLatin1String("external");
    const QVariantList providers =
        config.value(QStringLiteral("providers.profiles"), QVariantList{}).toList();
    const QString wanted =
        config.value(QStringLiteral("audio.sttProviderId"), QString()).toString();
    // Локальный движок рабочий только с существующим файлом модели (.gguf).
    const auto hasModel = [](const QVariantMap &map) {
        const QString path = map.value(QStringLiteral("model")).toString().trimmed();
        if (path.isEmpty())
            return false;
        const QFileInfo info(path);
        return info.isFile() && info.isReadable();
    };

    QVariantMap savedProfile;      // профиль по audio.sttProviderId (свой тип)
    QVariantMap firstWithModel;    // встроенный: первый transcribecpp с файлом
    QVariantMap firstOfMode;       // первый профиль активного режима
    for (const QVariant &value : providers) {
        const QVariantMap map = value.toMap();
        const QString type = map.value(QStringLiteral("type")).toString();
        const bool fits = external ? providerTypeIsExternalStt(type)
                                   : providerTypeIsLocalStt(type);
        if (!fits)
            continue;
        if (firstOfMode.isEmpty())
            firstOfMode = map;
        if (!external && firstWithModel.isEmpty() && hasModel(map))
            firstWithModel = map;
        if (!wanted.isEmpty() && map.value(QStringLiteral("id")).toString() == wanted)
            savedProfile = map;
    }

    QVariantMap sttProfile = !savedProfile.isEmpty() ? savedProfile
                             : !firstWithModel.isEmpty() ? firstWithModel
                                                         : firstOfMode;
    if (!wanted.isEmpty() && !sttProfile.isEmpty()
        && sttProfile.value(QStringLiteral("id")).toString() != wanted) {
        std::fprintf(stderr, "STT: профиль «%s» не подходит для режима «%s» — использую «%s»\n",
                     qPrintable(wanted), qPrintable(mode),
                     qPrintable(sttProfile.value(QStringLiteral("name")).toString()));
        std::fflush(stderr);
    }
    if (sttProfile.isEmpty()) {
        std::fprintf(stderr, "STT: %s\n",
                     external ? qPrintable(sttNoExternalEngineText())
                              : qPrintable(sttModelMissingText()));
        std::fflush(stderr);
    }
    return sttProfile;
}

// Общие параметры Stt по профилю (без path): engine/command/model/language/timeout.
QVariantMap sttParams(const QVariantMap &sttProfile)
{
    QString engine = sttProfile.value(QStringLiteral("type")).toString();
    if (engine != QLatin1String("transcribecpp"))
        engine = QStringLiteral("handy");
    // Языковая подсказка: явный выбор в «Настройках распознавания» (modelLang);
    // «auto» и пусто — движок определяет язык сам. Чипы lang (массив) нужны
    // только для фильтра моделей в UI.
    QString language = sttProfile.value(QStringLiteral("modelLang")).toString();
    if (language == QLatin1String("auto"))
        language.clear();

    QVariantMap params;
    params.insert(QStringLiteral("profileName"),
                  sttProfile.value(QStringLiteral("name")).toString());
    params.insert(QStringLiteral("engine"), engine);
    // Только для диагностики CLI (Stt этот ключ не читает).
    params.insert(QStringLiteral("profileName"),
                  sttProfile.value(QStringLiteral("name")).toString());
    params.insert(QStringLiteral("command"), sttProfile.value(QStringLiteral("path")).toString());
    params.insert(QStringLiteral("model"), sttProfile.value(QStringLiteral("model")).toString());
    params.insert(QStringLiteral("language"), language);
    params.insert(QStringLiteral("timeoutSec"),
                  qBound(1, sttProfile.value(QStringLiteral("timeout"), 300).toInt(), 3600));
    return params;
}

int runSttTest(ConfigStore &config, Stt &stt, const QString &audioPath)
{
    const auto fail = [](const QString &error) {
        std::printf("STT-FAIL: %s\n", qPrintable(error));
        std::fflush(stdout);
        return 4;
    };

    if (audioPath.isEmpty() || !QFileInfo::exists(audioPath))
        return fail(QStringLiteral("аудиофайл не найден"));

    const QVariantMap profile = resolveSttProfile(config);
    const QString mode = sttEngineMode(config);
    if (profile.isEmpty()) {
        return fail(mode == QLatin1String("external") ? sttNoExternalEngineText()
                                                      : sttModelMissingText());
    }
    QVariantMap params = sttParams(profile);
    params.insert(QStringLiteral("path"), audioPath);
    // Выбранный профиль — в stderr: без UI не видно, какой движок работает
    // (важно при fallback внутри режима).
    std::fprintf(stderr, "STT: профиль «%s», движок %s, модель: %s\n",
                 qPrintable(params.value(QStringLiteral("profileName")).toString()),
                 qPrintable(params.value(QStringLiteral("engine")).toString()),
                 qPrintable(params.value(QStringLiteral("model")).toString().isEmpty()
                                ? QStringLiteral("нет")
                                : params.value(QStringLiteral("model")).toString()));
    std::fflush(stderr);
    // Встроенный движок без модели: подсказка, куда идти, вместо «файл модели
    // не найден». Профиль мог достаться по fallback (правило 3) — движок
    // ответил бы «не задан путь», это понятно, но не говорит, что делать.
    if (params.value(QStringLiteral("engine")).toString()
        == QLatin1String("transcribecpp")) {
        const QString modelPath =
            params.value(QStringLiteral("model")).toString().trimmed();
        if (modelPath.isEmpty() || !QFileInfo(modelPath).isFile())
            return fail(sttModelMissingText());
    }
    const int timeout = params.value(QStringLiteral("timeoutSec"), 300).toInt();

    int code = 4;
    QString requestId;
    QEventLoop loop;
    requestId = stt.process(params);

    QObject::connect(&stt, &Stt::finished, &loop,
                     [&](const QString &id, bool ok, const QString &text,
                         const QString &error) {
                         if (id != requestId)
                             return;
                         if (ok) {
                             std::printf("STT-OK: %s\n", text.toUtf8().constData());
                             code = 0;
                         } else {
                             std::printf("STT-FAIL: %s\n", qPrintable(error));
                             code = 4;
                         }
                         std::fflush(stdout);
                         loop.quit();
                     });

    // Конвертация + расшифровка: запас сверх таймаута самого запроса.
    QTimer::singleShot((timeout + 10) * 1000, &loop, [&]() {
        std::printf("STT-FAIL: таймаут\n");
        std::fflush(stdout);
        code = 4;
        loop.quit();
    });

    loop.exec();
    return code;
}

// --dictation-test МС: запись с микрофона заданной длительности, затем
// расшифровка через Stt::processPcm (путь «захват → PCM → текст» без файла).
// Печать DICTATION-OK: <текст> / DICTATION-FAIL, код 0/4. Тишина в микрофоне
// даёт пустой текст — это не ошибка конвейера, поэтому DICTATION-OK с пустым
// текстом. Общий таймаут 30 с.
int runDictationTest(ConfigStore &config, Stt &stt, Recorder &recorder, int durationMs)
{
    const QVariantMap profile = resolveSttProfile(config);
    const QVariantMap params = sttParams(profile);

    int code = 4;
    bool done = false;
    QString requestId;
    QEventLoop loop;
    const auto fail = [&](const QString &error) {
        if (done)
            return;
        done = true;
        std::printf("DICTATION-FAIL: %s\n", qPrintable(error));
        std::fflush(stdout);
        code = 4;
        loop.quit();
    };

    // Нет профиля активного режима (или встроенного без модели) — падаем до
    // записи: иначе движок ответит «не задана команда/модель».
    if (profile.isEmpty()) {
        fail(sttEngineMode(config) == QLatin1String("external") ? sttNoExternalEngineText()
                                                                : sttModelMissingText());
        return code;
    }
    if (params.value(QStringLiteral("engine")).toString()
        == QLatin1String("transcribecpp")) {
        const QString modelPath =
            params.value(QStringLiteral("model")).toString().trimmed();
        if (modelPath.isEmpty() || !QFileInfo(modelPath).isFile()) {
            fail(sttModelMissingText());
            return code;
        }
    }

    QObject::connect(&recorder, &Recorder::errorOccurred, &loop,
                     [&](const QString &message) { fail(message); });
    QObject::connect(&recorder, &Recorder::captured, &loop,
                     [&](const QByteArray &pcm, int sampleRate) {
                         if (done)
                             return;
                         requestId = stt.processPcm(pcm, sampleRate, params);
                     });
    QObject::connect(&stt, &Stt::finished, &loop,
                     [&](const QString &id, bool ok, const QString &text,
                         const QString &error) {
                         if (id != requestId || done)
                             return;
                         done = true;
                         if (ok) {
                             std::printf("DICTATION-OK: %s\n", text.toUtf8().constData());
                             code = 0;
                         } else if (text.trimmed().isEmpty()
                                    && error.contains(QStringLiteral("пустая расшифровка"))) {
                             // Речь не распознана (тишина/шум): путь отработал.
                             std::printf("DICTATION-OK: \n");
                             std::fprintf(stderr, "DICTATION: пустая расшифровка "
                                                  "(тишина или шум в микрофоне)\n");
                             std::fflush(stderr);
                             code = 0;
                         } else {
                             std::printf("DICTATION-FAIL: %s\n", qPrintable(error));
                             code = 4;
                         }
                         std::fflush(stdout);
                         loop.quit();
                     });

    QTimer::singleShot(30 * 1000, &loop, [&]() { fail(QStringLiteral("таймаут диктовки")); });
    if (!recorder.start()) {
        fail(recorder.lastError().isEmpty() ? QStringLiteral("не удалось открыть микрофон")
                                            : recorder.lastError());
    } else {
        QTimer::singleShot(qBound(500, durationMs, 60000), &loop,
                           [&recorder]() { recorder.stop(); });
    }
    if (!done)
        loop.exec();
    return code;
}

// --tessdata-download КОД: скачать языковые данные tesseract (best) в каталог
// приложения. Печать TESSDATA-OK/FAIL, код 0/4, таймаут 300 с.
int runTessdataDownloadTest(Tessdata &tessdata, const QString &rawCode)
{
    const QString code = rawCode.trimmed();
    if (code.isEmpty()) {
        std::printf("TESSDATA-FAIL: не задан код языка\n");
        std::fflush(stdout);
        return 4;
    }

    int exitCode = 4;
    bool done = false;
    QEventLoop loop;
    QObject::connect(&tessdata, &Tessdata::finished, &loop,
                     [&](const QString &finishedCode, bool ok, const QString &error) {
                         if (done || finishedCode != code)
                             return;
                         done = true;
                         if (ok) {
                             const QString path = QDir(tessdata.directory())
                                                      .filePath(code + QStringLiteral(".traineddata"));
                             std::printf("TESSDATA-OK: %s\n", qPrintable(path));
                             exitCode = 0;
                         } else {
                             std::printf("TESSDATA-FAIL: %s\n", qPrintable(error));
                             exitCode = 4;
                         }
                         std::fflush(stdout);
                         loop.quit();
                     });
    QTimer::singleShot(300 * 1000, &loop, [&]() {
        if (done)
            return;
        done = true;
        std::printf("TESSDATA-FAIL: таймаут\n");
        std::fflush(stdout);
        loop.quit();
    });

    const QString problem = tessdata.download(code);
    if (!problem.isEmpty()) {
        std::printf("TESSDATA-FAIL: %s\n", qPrintable(problem));
        std::fflush(stdout);
        return 4;
    }

    loop.exec();
    return exitCode;
}

// --stt-models-test ID[:Q8_0]: скачать модель STT с Hugging Face в каталог
// приложения и проверить результат. sha256 считается заново по готовому файлу
// (не тем же объектом, что писал загрузчик). Печать MODEL-OK/MODEL-FAIL,
// код 0/4. --stt-models-cancel-after МС отменяет загрузку через N мс вместо
// проверки: MODEL-CANCEL-OK, если .part удалён и файла нет.
int runSttModelsTest(SttModels &models, const QString &rawSpec, int cancelAfterMs)
{
    QString id = rawSpec.trimmed();
    QString quant;
    const int colon = id.indexOf(QLatin1Char(':'));
    if (colon > 0) {
        quant = id.mid(colon + 1).trimmed();
        id = id.left(colon).trimmed();
    }
    if (id.isEmpty()) {
        std::printf("MODEL-FAIL: не задан id модели\n");
        std::fflush(stdout);
        return 4;
    }

    const QString targetPath = models.pathFor(id, quant);
    if (targetPath.isEmpty()) {
        std::printf("MODEL-FAIL: модель «%s» не найдена в каталоге\n", qPrintable(id));
        std::fflush(stdout);
        return 4;
    }

    // Ожидаемые размер и хеш — из каталога (SttModels отдаёт их в catalog()).
    // Пустой quant — квант по умолчанию из каталога (иначе взялся бы последний).
    qint64 expectedSize = 0;
    QString expectedSha;
    QString wantedQuant = quant;
    const QVariantList catalog = models.catalog();
    for (const QVariant &value : catalog) {
        const QVariantMap item = value.toMap();
        if (item.value(QStringLiteral("id")).toString() != id)
            continue;
        if (wantedQuant.isEmpty())
            wantedQuant = item.value(QStringLiteral("quant")).toString();
        const QVariantList files = item.value(QStringLiteral("files")).toList();
        for (const QVariant &fileValue : files) {
            const QVariantMap file = fileValue.toMap();
            if (file.value(QStringLiteral("quant")).toString() != wantedQuant)
                continue;
            expectedSize = file.value(QStringLiteral("size")).toLongLong();
            expectedSha = file.value(QStringLiteral("sha256")).toString();
        }
    }

    std::printf("MODEL: %s\n", qPrintable(targetPath));
    std::fflush(stdout);

    int exitCode = cancelAfterMs > 0 ? 0 : 4;
    bool done = false;
    QEventLoop loop;
    QObject::connect(&models, &SttModels::downloadFinished, &loop,
                     [&](const QString &finishedId, bool ok, const QString &error) {
                         if (done || finishedId != id)
                             return;
                         done = true;

                         const QFileInfo info(targetPath);
                         const QFileInfo partInfo(targetPath + QStringLiteral(".part"));
                         if (cancelAfterMs > 0) {
                             if (ok || info.exists() || partInfo.exists()) {
                                 std::printf("MODEL-CANCEL-FAIL: ok=%d, файл=%d, .part=%d\n",
                                             ok ? 1 : 0, info.exists() ? 1 : 0,
                                             partInfo.exists() ? 1 : 0);
                                 exitCode = 4;
                             } else {
                                 std::printf("MODEL-CANCEL-OK: %s\n", qPrintable(targetPath));
                                 exitCode = 0;
                             }
                             std::fflush(stdout);
                             loop.quit();
                             return;
                         }

                         if (!ok) {
                             std::printf("MODEL-FAIL: %s\n", qPrintable(error));
                             std::fflush(stdout);
                             loop.quit();
                             return;
                         }

                         // Независимая проверка: файл, размер и sha256.
                         QString actual;
                         QFile file(targetPath);
                         if (file.open(QIODevice::ReadOnly)) {
                             QCryptographicHash hash(QCryptographicHash::Sha256);
                             if (hash.addData(&file))
                                 actual = QString::fromLatin1(hash.result().toHex());
                         }
                         QString problem;
                         if (!info.isFile()) {
                             problem = QStringLiteral("файл не найден: %1").arg(targetPath);
                         } else if (expectedSize > 0 && info.size() != expectedSize) {
                             problem = QStringLiteral("размер %1 вместо %2")
                                           .arg(info.size())
                                           .arg(expectedSize);
                         } else if (!expectedSha.isEmpty()
                                    && actual.compare(expectedSha, Qt::CaseInsensitive) != 0) {
                             problem = QStringLiteral("sha256 не совпал");
                         }
                         if (!problem.isEmpty()) {
                             std::printf("MODEL-FAIL: %s\n", qPrintable(problem));
                             exitCode = 4;
                         } else {
                             std::printf("MODEL-OK: %s (%lld байт, sha256 %.12s…)\n",
                                         qPrintable(targetPath),
                                         static_cast<long long>(info.size()),
                                         qPrintable(actual));
                             exitCode = 0;
                         }
                         std::fflush(stdout);
                         loop.quit();
                     });

    QTimer::singleShot(cancelAfterMs > 0 ? 60000 : 1800 * 1000, &loop, [&]() {
        if (done)
            return;
        done = true;
        std::printf("MODEL-FAIL: таймаут\n");
        std::fflush(stdout);
        exitCode = 4;
        loop.quit();
    });

    if (cancelAfterMs > 0) {
        // Отмена в процессе загрузки: проверяем, что .part удалён.
        QTimer::singleShot(cancelAfterMs, &models, [&models, id]() { models.cancel(id); });
    }

    models.download(id, quant);
    loop.exec();
    return exitCode;
}

// Перехват Ctrl+V с картинкой в главном окне: QML-Shortcut/Keys зависят от
// фокуса (он может быть в read-only TextArea или скрытом поле). Фильтр ловит
// KeyPress раньше QML-элементов; текст без картинки не трогаем — нативный paste.
class PasteImageFilter : public QObject
{
public:
    explicit PasteImageFilter(QObject *root, QObject *parent)
        : QObject(parent)
        , m_root(root)
    {
    }

protected:
    bool eventFilter(QObject *watched, QEvent *event) override
    {
        Q_UNUSED(watched)
        if (event->type() != QEvent::KeyPress)
            return false;
        auto *keyEvent = static_cast<QKeyEvent *>(event);
        if (!keyEvent->matches(QKeySequence::Paste))
            return false;
        const QMimeData *mime = QGuiApplication::clipboard()->mimeData();
        // Как у кнопки «Вставить»: QImage или локальные URL (Spectacle,
        // файловые менеджеры). Если URL не подойдёт, pasteFromClipboard сам
        // вставит текст в текстовом режиме.
        if (!mime || !(mime->hasImage() || mime->hasUrls()) || m_root.isNull())
            return false;
        if (QMetaObject::invokeMethod(m_root, "pasteFromClipboard", Qt::DirectConnection))
            return true;
        return false;
    }

private:
    QPointer<QObject> m_root;
};

// --selftest: печатает время до первого кадра и RSS, затем выходит.
// Используется только для замеров при разработке.
bool isSelfTest(const QGuiApplication &app)
{
    return app.arguments().contains(QStringLiteral("--selftest"));
}

// Трей: тот же значок, что и в окне; меню — показать/скрыть, настройки, выход.
QAction *setupTray(QApplication &app, QWindow *window, QObject *qmlRoot, const QIcon &icon)
{
    auto *tray = new QSystemTrayIcon(icon, &app);
    tray->setToolTip(QStringLiteral("FlexiTranslate"));

    auto *menu = new QMenu();
    const auto tr_ = [](const char *text) {
        return QCoreApplication::translate("Tray", text);
    };
    auto *toggle = menu->addAction(tr_("Скрыть окно"));
    menu->addSeparator();
    auto *settings = menu->addAction(tr_("Настройки…"));
    auto *quit = menu->addAction(tr_("Выход"));

    // --tray-toggle: программно нажать «Показать/Скрыть окно» (проверка без мыши)
    if (qApp->arguments().contains(QStringLiteral("--tray-toggle")))
        QTimer::singleShot(1200, toggle, &QAction::trigger);

    auto syncToggleText = [window, toggle]() {
        const bool visible = window->isVisible();
        toggle->setText(visible ? QCoreApplication::translate("Tray", "Скрыть окно")
                                : QCoreApplication::translate("Tray", "Показать окно"));
    };
    syncToggleText();

    // QWindow::hide() сбрасывает maximized на части платформ и в Qt 6.7+
    // (QTBUG-69711): окно возвращается полноэкранной геометрией, а кнопка
    // «восстановить» не работает. Как в KWindowConfig/KWindowStateSaver:
    // запоминаем windowStates() до скрытия и возвращаем их через
    // setWindowStates() ДО показа — окно появляется сразу развёрнутым.
    auto hiddenStates = std::make_shared<Qt::WindowStates>(Qt::WindowNoState);
    auto toggleWindow = [window, hiddenStates, syncToggleText]() {
        if (window->isVisible()) {
            *hiddenStates = window->windowStates();
            logWindowState(window, QStringLiteral("tray:hide"));
            window->hide();
        } else {
            logWindowState(window, QStringLiteral("tray:show-before"));
            if (*hiddenStates != Qt::WindowNoState)
                window->setWindowStates(*hiddenStates);
            window->show();
            window->requestActivate();
            logWindowState(window, QStringLiteral("tray:show-after"));
        }
        syncToggleText();
    };

    QObject::connect(toggle, &QAction::triggered, &app, toggleWindow);

    // Сигнатура openSettings() в Main.qml — БЕЗ аргументов: из C++ она
    // вызывается через QMetaObject::invokeMethod по имени+числу аргументов.
    // Вариант с разделом — openSettingsAt(sectionIndex) (только из QML/dev-флага).
    QObject::connect(settings, &QAction::triggered, &app, [qmlRoot]() {
        // только окно настроек: главное окно не поднимаем
        if (!QMetaObject::invokeMethod(qmlRoot, "openSettings"))
            qWarning("%s", qPrintable(QCoreApplication::translate(
                                "Tray", "Трей: не удалось вызвать openSettings() в QML")));
    });

    QObject::connect(quit, &QAction::triggered, &app, &QCoreApplication::quit);
    QObject::connect(tray, &QSystemTrayIcon::activated, &app,
                     [toggleWindow](QSystemTrayIcon::ActivationReason reason) {
                         if (reason != QSystemTrayIcon::Trigger
                             && reason != QSystemTrayIcon::MiddleClick)
                             return;
                         toggleWindow();
                     });

    tray->setContextMenu(menu);
    tray->show();
    return settings;
}

} // namespace

// --silence-test: детектор авто-стопа (SilenceDetector) на синтетическом PCM,
// без аудиоустройства. Сценарии: шум 500 мс + «речь» 800 мс + тишина при
// silenceMs=900 → стоп на 2200 мс; короткая фраза 200 мс (меньше порога
// подтверждения речи 300 мс) не должна останавливать запись.
// Печать SILENCE-OK/SILENCE-FAIL, код 0/4.
int runSilenceTest()
{
    struct Scenario {
        const char *name;
        int noiseMs;
        int speechMs;
        int silenceMs;
        int limitMs;
        bool expectStop;
    };
    const Scenario scenarios[] = {
        { "noise500-speech800-silence900", 500, 800, 1000, 900, true },
        { "short-phrase-200ms", 500, 200, 1500, 900, false },
        { "noisy-room-4x-louder", 500, 800, 1000, 900, true },
    };

    constexpr int kBlockMs = 20;
    constexpr int kRate = 16000;
    int code = 0;
    for (int index = 0; index < int(sizeof(scenarios) / sizeof(scenarios[0])); ++index) {
        const Scenario &scenario = scenarios[index];
        const bool noisy = index == 2;
        // RMS шума ≈ 0.0014 (тихая комната) и ≈ 0.0057 (шумная).
        const double noiseAmp = noisy ? 0.008 : 0.002;
        const double speechAmp = 0.12; // RMS ≈ 0.085

        SilenceDetector detector;
        detector.setSampleRate(kRate);
        detector.setSilenceMs(scenario.limitMs);
        detector.reset();

        const int blockSamples = kRate * kBlockMs / 1000;
        QVector<float> block(blockSamples);
        unsigned seed = 12345u;
        int elapsed = 0;
        int stopAt = -1;
        const int totalMs = scenario.noiseMs + scenario.speechMs + scenario.silenceMs;
        for (int time = 0; time < totalMs; time += kBlockMs) {
            const bool inSpeech = time >= scenario.noiseMs
                && time < scenario.noiseMs + scenario.speechMs;
            for (int i = 0; i < blockSamples; ++i) {
                if (inSpeech) {
                    const double t = double(i) / double(kRate);
                    block[i] = float(speechAmp * std::sin(2.0 * 3.14159265358979323846 * 300.0 * t));
                } else if (time < scenario.noiseMs) {
                    seed = seed * 1103515245u + 12345u;
                    const double r = (double((seed >> 16) & 0x7fff) / 32767.0) * 2.0 - 1.0;
                    block[i] = float(noiseAmp * r);
                } else {
                    block[i] = 0.0f;
                }
            }
            if (detector.process(block.constData(), blockSamples)) {
                stopAt = elapsed;
                break;
            }
            elapsed += kBlockMs;
        }

        const bool stopped = stopAt >= 0;
        const int expectedAt = scenario.noiseMs + scenario.speechMs + scenario.limitMs;
        // Допуск — два блока: калибровка и границы блоков.
        const bool ok = scenario.expectStop
            ? stopped && std::abs(stopAt - expectedAt) <= 2 * kBlockMs
            : !stopped;
        if (!ok)
            code = 4;
        std::printf("SILENCE-%s: %s stop=%s at=%d ms expected=%d ms threshold=%.4f "
                    "noise=%.4f speech=%d ms\n",
                    ok ? "OK" : "FAIL", scenario.name, stopped ? "yes" : "no", stopAt,
                    scenario.expectStop ? expectedAt : -1, detector.threshold(),
                    detector.noiseFloor(), detector.speechMs());
        std::fflush(stdout);
    }
    return code;
}

// --mute-test: mute выхода на реальной системе (wpctl/pactl) и восстановление
// состояния. Печать сырого вывода get-volume/get-sink-mute до и после —
// MUTE-BACKEND/MUTE-BEFORE/MUTE-MUTE/MUTE-AFTER/MUTE-RESTORE.
int runMuteTest(SystemAudio &audio)
{
    std::printf("MUTE-BACKEND: %s\n", qPrintable(audio.backendName()));
    std::fflush(stdout);
    if (!audio.available()) {
        std::printf("MUTE-SKIP: ни wpctl, ни pactl не найдены\n");
        std::fflush(stdout);
        return 0;
    }

    QEventLoop loop;
    int code = 4;
    int step = 0;
    QObject::connect(&audio, &SystemAudio::finished, &loop,
                     [&](const QString &action, bool ok, bool, bool, const QString &output) {
                         if (action == QLatin1String("query")) {
                             ++step;
                             if (step == 1) {
                                 std::printf("MUTE-BEFORE: %s\n", qPrintable(output));
                                 std::fflush(stdout);
                                 audio.muteOutput();
                             } else {
                                 std::printf("MUTE-AFTER: %s\n", qPrintable(output));
                                 std::fflush(stdout);
                                 audio.restoreOutput();
                             }
                             return;
                         }
                         if (action == QLatin1String("mute")) {
                             std::printf("MUTE-MUTE %s\n", ok ? "ok" : "FAILED");
                             std::fflush(stdout);
                             if (!ok) {
                                 code = 4;
                                 loop.quit();
                                 return;
                             }
                             audio.queryMuted();
                             return;
                         }
                         if (action == QLatin1String("restore")) {
                             std::printf("MUTE-RESTORE %s\n", ok ? "ok" : "FAILED");
                             std::fflush(stdout);
                             code = ok ? 0 : 4;
                             loop.quit();
                         }
                     });
    QTimer::singleShot(5000, &loop, [&]() {
        std::printf("MUTE-FAIL: таймаут\n");
        std::fflush(stdout);
        code = 4;
        loop.quit();
    });
    audio.queryMuted();
    loop.exec();
    return code;
}

// --feedback-test: WAV-сигналы из ресурсов загружаются и играют.
// Печать FEEDBACK-OK/FEEDBACK-FAIL со status() обоих эффектов, код 0/4.
int runFeedbackTest()
{
    QSoundEffect startSound;
    startSound.setSource(QUrl(QStringLiteral("qrc:/sounds/rec-start.wav")));
    QSoundEffect stopSound;
    stopSound.setSource(QUrl(QStringLiteral("qrc:/sounds/rec-stop.wav")));

    const auto statusName = [](QSoundEffect::Status status) -> QString {
        switch (status) {
        case QSoundEffect::Null: return QStringLiteral("Null");
        case QSoundEffect::Loading: return QStringLiteral("Loading");
        case QSoundEffect::Ready: return QStringLiteral("Ready");
        case QSoundEffect::Error: return QStringLiteral("Error");
        }
        return QStringLiteral("?");
    };

    QEventLoop loop;
    int code = 4;
    QTimer poll;
    poll.setInterval(50);
    QObject::connect(&poll, &QTimer::timeout, &loop, [&]() {
        if (startSound.status() == QSoundEffect::Loading
            && stopSound.status() == QSoundEffect::Loading)
            return;
        poll.stop();
        const bool ok = startSound.status() == QSoundEffect::Ready
            && stopSound.status() == QSoundEffect::Ready;
        std::printf("FEEDBACK-%s: start=%s stop=%s device=%s\n",
                    ok ? "OK" : "FAIL", qPrintable(statusName(startSound.status())),
                    qPrintable(statusName(stopSound.status())),
                    qPrintable(startSound.audioDevice().description()));
        std::fflush(stdout);
        if (ok) {
            startSound.setVolume(0.5);
            startSound.play();
        }
        QTimer::singleShot(250, &loop, [&]() {
            code = ok ? 0 : 4;
            loop.quit();
        });
    });
    QTimer::singleShot(4000, &loop, [&]() {
        std::printf("FEEDBACK-FAIL: таймаут загрузки\n");
        std::fflush(stdout);
        code = 4;
        loop.quit();
    });
    poll.start();
    loop.exec();
    return code;
}

#ifndef FLT_VERSION
#define FLT_VERSION "0.0.0"
#endif
#ifndef FLT_GIT_COMMIT
#define FLT_GIT_COMMIT "unknown"
#endif
#ifndef FLT_BUILD_DATE
#define FLT_BUILD_DATE "unknown"
#endif

// --version/--help обрабатываются до создания QApplication: вывод работает
// без дисплея и без открытия БД настроек (нужно для проверки установки).
static int handleVersionAndHelp(int argc, char *argv[])
{
    for (int i = 1; i < argc; ++i) {
        const QLatin1String arg(argv[i]);
        if (arg == QLatin1String("--version") || arg == QLatin1String("-v")) {
            std::printf("flexitranslate %s (commit %s, built %s, Qt %s)\n",
                        FLT_VERSION, FLT_GIT_COMMIT, FLT_BUILD_DATE, qVersion());
            return 0;
        }
        if (arg == QLatin1String("--help") || arg == QLatin1String("-h")) {
            std::printf("FlexiTranslate %s — офлайн-переводчик (перевод, OCR, диктовка, озвучка)\n"
                        "\n"
                        "Использование: flexitranslate [параметры]\n"
                        "\n"
                        "  --version, -v        версия сборки, коммит и версия Qt\n"
                        "  --help, -h           эта справка\n"
                        "  --selftest           время до первого кадра и RSS, затем выход\n"
                        "  --set ключ=значение  правка одного параметра настроек\n"
                        "\n"
                        "Диагностические ключи (--translate-test, --ocr-test, --stt-test и др.)\n"
                        "описаны в STATE.md.\n",
                        FLT_VERSION);
            return 0;
        }
    }
    return -1;
}

int main(int argc, char *argv[])
{
    if (const int rc = handleVersionAndHelp(argc, argv); rc >= 0)
        return rc;

    QApplication app(argc, argv);
    QApplication::setApplicationName(QStringLiteral("FlexiTranslate"));
    QApplication::setApplicationDisplayName(QStringLiteral("FlexiTranslate"));
    QApplication::setApplicationVersion(QStringLiteral("0.1.0"));
    QApplication::setOrganizationName(QStringLiteral("FlexiTranslate"));
    QApplication::setDesktopFileName(QStringLiteral("io.github.flexitranslate"));
    // Окно можно закрыть в трей — приложение не должно завершаться.
    QApplication::setQuitOnLastWindowClosed(false);

    // «Basic» — предсказуемая база: всё оформление задаёт наша QML-тема.
    QQuickStyle::setStyle(QStringLiteral("Basic"));

    // Один экземпляр на одну базу настроек. Два процесса на одном SQLite уже
    // приводили к тому, что окно одного «не видело» профилей, а миграция
    // второго писала дефолт. Лок — файл рядом с БД (каталог общий с базой,
    // поэтому разные XDG_DATA_HOME = разные экземпляры, как в тестах).
    // Диагностические и CLI-режимы (--set, --*-test, --selftest) работают без
    // UI и на короткой дистанции: им лок не нужен и только мешал бы.
    const QStringList args = app.arguments();
    const bool headless = [&args] {
        static const QLatin1String flags[] = {
            QLatin1String("--set"),
            QLatin1String("--selftest"),
            QLatin1String("--translate-test"),
            QLatin1String("--ocr-test"),
            QLatin1String("--tts-test"),
            QLatin1String("--stt-test"),
            QLatin1String("--stt-models-test"),
            QLatin1String("--stt-models-remove"),
            QLatin1String("--tessdata-download"),
            QLatin1String("--silence-test"),
            QLatin1String("--mute-test"),
            QLatin1String("--feedback-test"),
            QLatin1String("--dictation-test"),
        };
        for (const QString &arg : args) {
            for (const QLatin1String &flag : flags) {
                if (arg == flag)
                    return true;
            }
        }
        return false;
    }();

    std::unique_ptr<QLockFile> instanceLock;
    if (!headless) {
        const QString dataDir =
            QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
            + QStringLiteral("/flexitranslate");
        QDir().mkpath(dataDir);
        instanceLock = std::make_unique<QLockFile>(
            dataDir + QStringLiteral("/flexitranslate.lock"));
        // Живой экземпляр держит лок с актуальным PID: «протухший» лок
        // (аварийное завершение) QLockFile снимает сам.
        instanceLock->setStaleLockTime(30000);
        if (!instanceLock->tryLock(200)) {
            const QString message = QCoreApplication::translate(
                "main", "FlexiTranslate уже запущен — второй экземпляр на той же базе "
                        "настроек не создаётся.");
            std::fprintf(stderr, "FlexiTranslate: %s\n", qPrintable(message));
            std::fflush(stderr);
            if (QGuiApplication::platformName() != QLatin1String("offscreen")) {
                QMessageBox::information(nullptr,
                                         QCoreApplication::translate("main", "FlexiTranslate"),
                                         message);
            }
            return 0;
        }
    }

    // Настройки: SQLite, по строке на параметр (--set ключ=значение правит точечно).
    ConfigStore config;

    // Виджетная часть (диалоги файлов и т.п.) должна совпадать по теме с QML.
    const QPalette systemPalette = QApplication::palette();
    auto applyWidgetTheme = [systemPalette](const QString &theme) {
        if (theme == QLatin1String("system")) {
            QApplication::setPalette(systemPalette);
            return;
        }
        if (theme == QLatin1String("light")) {
            QApplication::setPalette(systemPalette);
            return;
        }
        QPalette p;
        p.setColor(QPalette::Window, QColor(QStringLiteral("#161b26")));
        p.setColor(QPalette::WindowText, QColor(QStringLiteral("#e7ebf3")));
        p.setColor(QPalette::Base, QColor(QStringLiteral("#0e1117")));
        p.setColor(QPalette::AlternateBase, QColor(QStringLiteral("#1b2130")));
        p.setColor(QPalette::Text, QColor(QStringLiteral("#e7ebf3")));
        p.setColor(QPalette::Button, QColor(QStringLiteral("#1b2130")));
        p.setColor(QPalette::ButtonText, QColor(QStringLiteral("#e7ebf3")));
        p.setColor(QPalette::BrightText, QColor(QStringLiteral("#ffffff")));
        p.setColor(QPalette::Highlight, QColor(QStringLiteral("#5b8cff")));
        p.setColor(QPalette::HighlightedText, QColor(QStringLiteral("#ffffff")));
        p.setColor(QPalette::ToolTipBase, QColor(QStringLiteral("#1b2130")));
        p.setColor(QPalette::ToolTipText, QColor(QStringLiteral("#e7ebf3")));
        p.setColor(QPalette::PlaceholderText, QColor(QStringLiteral("#6a7484")));
        p.setColor(QPalette::Disabled, QPalette::Text, QColor(QStringLiteral("#6a7484")));
        p.setColor(QPalette::Disabled, QPalette::ButtonText, QColor(QStringLiteral("#6a7484")));
        QApplication::setPalette(p);
    };
    applyWidgetTheme(config.value(QStringLiteral("ui.theme"), QStringLiteral("dark")).toString());
    QObject::connect(&config, &ConfigStore::changed, &app, [applyWidgetTheme, &config](const QString &key) {
        if (key == QLatin1String("ui.theme"))
            applyWidgetTheme(config.value(QStringLiteral("ui.theme"), QStringLiteral("dark")).toString());
    });

    // Иконка окна: несколько размеров из ресурсов (PNG — не требует плагина SVG).
    QIcon appIcon;
    for (int size : {16, 22, 24, 32, 48, 64, 128, 256})
        appIcon.addFile(QStringLiteral(":/icons/flexitranslate-%1.png").arg(size));
    QGuiApplication::setWindowIcon(appIcon);

    const QStringList changedKeys = config.applyCommandLine(app.arguments());
    if (!changedKeys.isEmpty()) {
        std::printf("FlexiTranslate: обновлено в %s: %s\n",
                    qPrintable(config.databasePath()), qPrintable(changedKeys.join(", ")));
        std::fflush(stdout);
        return 0;
    }
    // Иконки: тему не подменяем (в KDE она системная), кнопки QML перекрашиваются
    // через icon.color. Принудительный "breeze-dark" ломал значки в диалоге файлов.

    // Локализация: русский — исходный язык, для остальных грузим .qm из ресурсов.
    QTranslator *appTranslator = nullptr;
    auto applyLanguage = [&app, &appTranslator](const QString &language,
                                                QQmlApplicationEngine *engine) {
        QString effective = language;
        if (effective.isEmpty() || effective == QLatin1String("system")) {
            const QString system = QLocale::system().name(); // ru_RU, en_US, ...
            effective = system.startsWith(QLatin1String("ru")) ? QStringLiteral("ru")
                                                               : QStringLiteral("en");
        }
        if (appTranslator) {
            QCoreApplication::removeTranslator(appTranslator);
            delete appTranslator;
            appTranslator = nullptr;
        }
        if (effective != QLatin1String("ru")) {
            auto *translator = new QTranslator(&app);
            if (translator->load(QStringLiteral(":/i18n/flexitranslate_%1.qm").arg(effective))) {
                QCoreApplication::installTranslator(translator);
                appTranslator = translator;
            } else {
                delete translator;
            }
        }
        if (engine)
            engine->retranslate();
    };

    applyLanguage(config.value(QStringLiteral("ui.language"), QStringLiteral("system")).toString(),
                  nullptr);

    // Текст: старые translate.* однократно переносятся в профиль text.profiles
    // (имя профиля — через уже установленный переводчик). До регистрации
    // синглтонов и app.exec(), чтобы главное окно видело готовый text.activeId.
    config.migrateTextProfiles();

    // Изображения: старые ocr.* однократно переносятся в профиль image.profiles,
    // затем профили приводятся к актуальной схеме (mode/prompt/fallback). До app.exec().
    config.migrateImageProfiles();
    config.normalizeImageProfiles();

    // Tesseract: старые ключи tesseract.* однократно переносятся в профиль
    // провайдера type=="tesseract" (категория OCR). До app.exec(), чтобы окно
    // настроек и главное окно видели готовый профиль.
    config.migrateTesseractProvider();

    // Локальный STT: если профиля transcribecpp нет — добавляется «Transcribe»
    // без модели (выбирается в каталоге «Модели распознавания речи»). До
    // app.exec(), чтобы вкладка «Аудио» и главное окно видели профиль сразу.
    config.migrateSttProvider();

    // Режим движка распознавания (audio.sttEngine): builtin по умолчанию;
    // external — если audio.sttProviderId явно указывает на внешний CLI.
    // До app.exec(), чтобы главное окно и «Аудио» видели режим сразу.
    config.migrateSttEngine();

    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Config", &config);

    FileService files;
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Files", &files);

    // Секреты провайдеров (API-ключи) — в системном keyring (KWallet), не в БД.
    // Старые открытые ключи из providers.profiles переносятся один раз при старте.
    Secrets secrets(&config);
    secrets.migrateProfiles(&config);
    // Читаемые id: старые технические "p…" → слаг из имени, секрет переносится
    // в keyring на новый ключ. Тоже до app.exec(), чтобы UI видел готовый id.
    secrets.migrateReadableIds(&config);
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Secrets", &secrets);

    // Дочистка «сирот» (id без профиля, запись в keyring осталась после
    // неудачного удаления профиля) — после миграции, уже в цикле событий.
    QTimer::singleShot(0, &secrets, [&secrets]() { secrets.pruneOrphans(); });

    // Проверка доступности провайдеров (окно настроек): сети и локальные команды.
    // Ключ для запроса проверка берёт из Secrets сама.
    ProviderProbe providers(&secrets);
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Providers", &providers);

    // Диагностический лог запросов к моделям (P-13): файл в каталоге данных,
    // включается в настройках, уровни ERROR..DEBUG.
    RequestLog requestLog(&config);
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "RequestLog", &requestLog);

    // Определение chat template модели (P-02): Ollama /api/show, llama.cpp /props,
    // vLLM /tokenizer_info; результат кэшируется и пишется в лог.
    ChatTemplate templates(&requestLog);
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Templates", &templates);

    // Перевод текста по активному профилю: HTTP-запросы и разбор ответа.
    // API-ключ синглтон берёт из Secrets по id провайдера.
    Translator translator(&secrets, &requestLog, &templates);
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Translator", &translator);

    // Распознавание текста на картинках: tesseract и/или vision-модель.
    Ocr ocr(&secrets, &requestLog);
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Ocr", &ocr);

    // Синтез речи: системный Qt Speech (провайдеры типа qt-tts и кнопка
    // «Прослушать перевод» в главном окне).
    Tts tts;
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Tts", &tts);

    // Расшифровка аудиофайлов (STT) внешним CLI Handy: QProcess, как tesseract.
    // Профиль выбирается ключом audio.sttProviderId, настройки — в профиле
    // провайдера (command/model/timeout).
    Stt stt(&requestLog);
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Stt", &stt);

    // Запись с микрофона для диктовки в главное окно (этап 5a): QAudioSource,
    // моно float32, конфиг audio.micDevice/audio.inputChannel.
    Recorder recorder(&config);
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Recorder", &recorder);

    // Аудиоустройства (Qt Multimedia) — комбо «Микрофон»/«Устройство вывода»
    // в разделе настроек «Аудио». Захват звука — следующий этап.
    AudioDevices audioDevices;
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "AudioDevices", &audioDevices);

    // Данные Tesseract в каталоге приложения: скачивание tessdata_best и
    // проверка установленных языков (форма «OCR · Tesseract»).
    Tessdata tessdata;
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Tessdata", &tessdata);

    // Модели распознавания речи (SttModels): каталог catalog.json Handy
    // (ASR-модели), загрузка *.gguf с Hugging Face с проверкой sha256,
    // удаление; диалог «Модели распознавания речи» в окне настроек.
    SttModels sttModels;
    // Кэш переводов описаний и прогон «Доперевести» — через общий Translator.
    sttModels.setTranslationContext(&translator, &config);
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "SttModels", &sttModels);

    // --translate-test "ТЕКСТ": проверка перевода без UI (Ollama/переводчик).
    const QStringList testArgs = app.arguments();
    const int translateTestIndex = testArgs.indexOf(QStringLiteral("--translate-test"));
    if (translateTestIndex >= 0) {
        if (translateTestIndex + 1 >= testArgs.size()) {
            std::printf("TRANSLATE-FAIL: не задан текст\n");
            std::fflush(stdout);
            return 4;
        }
        return runTranslateTest(config, translator, templates,
                                testArgs.at(translateTestIndex + 1));
    }

    // --ocr-test PATH: проверка распознавания картинки без UI.
    const int ocrTestIndex = testArgs.indexOf(QStringLiteral("--ocr-test"));
    if (ocrTestIndex >= 0) {
        if (ocrTestIndex + 1 >= testArgs.size()) {
            std::printf("OCR-FAIL: не задан путь к изображению\n");
            std::fflush(stdout);
            return 4;
        }
        return runOcrTest(config, ocr, translator, testArgs.at(ocrTestIndex + 1));
    }

    // --tts-test "ТЕКСТ": проверка синтеза речи без UI.
    const int ttsTestIndex = testArgs.indexOf(QStringLiteral("--tts-test"));
    if (ttsTestIndex >= 0) {
        if (ttsTestIndex + 1 >= testArgs.size()) {
            std::printf("TTS-FAIL: не задан текст\n");
            std::fflush(stdout);
            return 4;
        }
        return runTtsTest(tts, testArgs.at(ttsTestIndex + 1));
    }

    // --stt-test PATH: проверка расшифровки аудиофайла (Handy) без UI.
    const int sttTestIndex = testArgs.indexOf(QStringLiteral("--stt-test"));
    if (sttTestIndex >= 0) {
        if (sttTestIndex + 1 >= testArgs.size()) {
            std::printf("STT-FAIL: не задан путь к аудиофайлу\n");
            std::fflush(stdout);
            return 4;
        }
        return runSttTest(config, stt, testArgs.at(sttTestIndex + 1));
    }

    // --dictation-test МС: запись с микрофона + расшифровка без UI.
    const int dictationTestIndex = testArgs.indexOf(QStringLiteral("--dictation-test"));
    if (dictationTestIndex >= 0) {
        const int durationMs = dictationTestIndex + 1 < testArgs.size()
            ? testArgs.at(dictationTestIndex + 1).toInt()
            : 0;
        if (durationMs <= 0) {
            std::printf("DICTATION-FAIL: не задана длительность записи\n");
            std::fflush(stdout);
            return 4;
        }
        return runDictationTest(config, stt, recorder, durationMs);
    }

    // --silence-test: детектор авто-стопа по тишине на синтетическом PCM.
    if (testArgs.contains(QStringLiteral("--silence-test")))
        return runSilenceTest();

    // --mute-test: mute выхода через wpctl/pactl и восстановление состояния.
    if (testArgs.contains(QStringLiteral("--mute-test"))) {
        SystemAudio systemAudio;
        return runMuteTest(systemAudio);
    }

    // --feedback-test: WAV-сигналы из ресурсов загружаются (status Ready).
    if (testArgs.contains(QStringLiteral("--feedback-test")))
        return runFeedbackTest();

    // --tessdata-download КОД: скачать язык tesseract в каталог приложения.
    const int tessdataTestIndex = testArgs.indexOf(QStringLiteral("--tessdata-download"));
    if (tessdataTestIndex >= 0) {
        if (tessdataTestIndex + 1 >= testArgs.size()) {
            std::printf("TESSDATA-FAIL: не задан код языка\n");
            std::fflush(stdout);
            return 4;
        }
        return runTessdataDownloadTest(tessdata, testArgs.at(tessdataTestIndex + 1));
    }

    // --stt-models-test ID[:Q8_0]: скачать модель STT в каталог приложения и
    // проверить файл/sha256 без UI. --stt-models-cancel-after МС — отменить
    // загрузку через N мс (проверка отмены и удаления .part).
    const int sttModelsTestIndex = testArgs.indexOf(QStringLiteral("--stt-models-test"));
    if (sttModelsTestIndex >= 0) {
        if (sttModelsTestIndex + 1 >= testArgs.size()) {
            std::printf("MODEL-FAIL: не задан id модели\n");
            std::fflush(stdout);
            return 4;
        }
        int cancelAfterMs = 0;
        const int cancelIndex = testArgs.indexOf(QStringLiteral("--stt-models-cancel-after"));
        if (cancelIndex >= 0 && cancelIndex + 1 < testArgs.size())
            cancelAfterMs = testArgs.at(cancelIndex + 1).toInt();
        return runSttModelsTest(sttModels, testArgs.at(sttModelsTestIndex + 1), cancelAfterMs);
    }

    // --stt-models-remove ID[:QUANT]: удалить модель из каталога приложения
    // (проверка удаления без UI). Печать MODEL-REMOVE-OK/FAIL, код 0/4.
    const int sttModelsRemoveIndex = testArgs.indexOf(QStringLiteral("--stt-models-remove"));
    if (sttModelsRemoveIndex >= 0) {
        if (sttModelsRemoveIndex + 1 >= testArgs.size()) {
            std::printf("MODEL-REMOVE-FAIL: не задан id модели\n");
            std::fflush(stdout);
            return 4;
        }
        QString spec = testArgs.at(sttModelsRemoveIndex + 1);
        QString removeQuant;
        const int colon = spec.indexOf(QLatin1Char(':'));
        if (colon > 0) {
            removeQuant = spec.mid(colon + 1).trimmed();
            spec = spec.left(colon).trimmed();
        }
        const QString path = sttModels.pathFor(spec, removeQuant);
        const bool ok = sttModels.remove(spec, removeQuant);
        std::printf("%s: %s\n", ok ? "MODEL-REMOVE-OK" : "MODEL-REMOVE-FAIL",
                    qPrintable(path));
        std::fflush(stdout);
        return ok ? 0 : 4;
    }

    QQmlApplicationEngine engine;
    QObject::connect(
        &engine, &QQmlApplicationEngine::objectCreationFailed, &app,
        [] { QCoreApplication::exit(1); }, Qt::QueuedConnection);

    engine.load(QUrl(QStringLiteral("qrc:/qml/Main.qml")));

    QObject::connect(&config, &ConfigStore::changed, &app,
                     [&config, applyLanguage, &engine](const QString &key) {
                         if (key == QLatin1String("ui.language"))
                             applyLanguage(config.value(QStringLiteral("ui.language")).toString(),
                                           &engine);
                     });
    if (engine.rootObjects().isEmpty())
        return 1;

    if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst())) {
        // --grab-recording: нарисовать кнопку микрофона в состоянии записи без
        // реального захвата (снимок для документации/проверки вида).
        if (app.arguments().contains(QStringLiteral("--grab-recording")))
            engine.rootObjects().constFirst()->setProperty("previewRecording", true);

        // Диагностика геометрии окна (см. logWindowState) — только по флагу
        // --window-log: старт, visibility/states/размер, экран, закрытие,
        // записи ui.window*. Без флага журнал не пишется.
        if (app.arguments().contains(QStringLiteral("--window-log"))) {
            QFile::remove(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
                          + QStringLiteral("/flexitranslate/window.log"));
            logWindowState(window, QStringLiteral("start"));
            QObject::connect(window, &QWindow::visibilityChanged, window,
                             [window](QWindow::Visibility) {
                                 logWindowState(window, QStringLiteral("visibility"));
                             });
            QObject::connect(window, &QWindow::windowStateChanged, window,
                             [window](Qt::WindowState) {
                                 logWindowState(window, QStringLiteral("state"));
                             });
            QObject::connect(window, &QWindow::widthChanged, window,
                             [window](int) { logWindowState(window, QStringLiteral("width")); });
            QObject::connect(window, &QWindow::heightChanged, window,
                             [window](int) { logWindowState(window, QStringLiteral("height")); });
            QObject::connect(window, &QWindow::screenChanged, window,
                             [window](QScreen *) {
                                 logWindowState(window, QStringLiteral("screen"));
                             });
            QObject::connect(window, &QQuickWindow::closing, window,
                             [window](QQuickCloseEvent *) {
                                 logWindowState(window, QStringLiteral("closing"));
                             });
            QObject::connect(&config, &ConfigStore::changed, window,
                             [window](const QString &key) {
                                 if (key.startsWith(QLatin1String("ui.window")))
                                     logWindowState(window, QStringLiteral("config:") + key);
                             });
        }

        // Ctrl+V с картинкой — независимо от того, где фокус (srcText/dstText/viewText).
        window->installEventFilter(
            new PasteImageFilter(engine.rootObjects().constFirst(), window));
        QAction *settingsAction = setupTray(app, window, engine.rootObjects().constFirst(),
                                            QIcon::fromTheme(QStringLiteral("io.github.flexitranslate"),
                                                             appIcon));
        // --tray-settings: проверить пункт меню трея без клика мышью;
        // --check-tray-settings — то же + авто-проверка, что окно реально открылось
        // (регрессионный тест: ломается при смене сигнатуры openSettings в Main.qml).
        const bool checkTray =
            app.arguments().contains(QStringLiteral("--check-tray-settings"));
        if (app.arguments().contains(QStringLiteral("--tray-settings")) || checkTray)
            QTimer::singleShot(700, settingsAction, &QAction::trigger);
        if (checkTray) {
            QObject *root = engine.rootObjects().constFirst();
            QTimer::singleShot(1600, &app, [root]() {
                QObject *settings = root->property("settingsWindow").value<QObject *>();
                auto *settingsWindow = qobject_cast<QQuickWindow *>(settings);
                const bool ok = settingsWindow != nullptr && settingsWindow->isVisible();
                std::printf("TRAY-SETTINGS %s\n", ok ? "ok" : "FAILED");
                std::fflush(stdout);
                QCoreApplication::exit(ok ? 0 : 3);
            });
        }
    }

    // --grab ПУТЬ: сохранить содержимое окна в PNG (для скриншотов без композитора).
    const int grabIndex = args.indexOf(QStringLiteral("--grab"));
    if (grabIndex >= 0 && grabIndex + 1 < args.size()) {
        const QString path = args.at(grabIndex + 1);
        int grabDelay = 600;
        const int delayIndex = args.indexOf(QStringLiteral("--grab-delay"));
        if (delayIndex >= 0 && delayIndex + 1 < args.size())
            grabDelay = args.at(delayIndex + 1).toInt();
        if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst())) {
            QTimer::singleShot(grabDelay, &app, [window, path]() {
                window->grabWindow().save(path);
                std::printf("GRAB %s\n", qPrintable(path));
                std::fflush(stdout);
                QCoreApplication::quit();
            });
        }
    }

    // --grab-settings ПУТЬ: сохранить окно настроек (нужен --settings или
    // --settings-section N), удобно для снимков формы без композитора.
    const int grabSettingsIndex = args.indexOf(QStringLiteral("--grab-settings"));
    if (grabSettingsIndex >= 0 && grabSettingsIndex + 1 < args.size()) {
        const QString path = args.at(grabSettingsIndex + 1);
        int grabDelay = 1200;
        const int delayIndex = args.indexOf(QStringLiteral("--grab-delay"));
        if (delayIndex >= 0 && delayIndex + 1 < args.size())
            grabDelay = args.at(delayIndex + 1).toInt();
        QObject *root = engine.rootObjects().constFirst();
        QTimer::singleShot(grabDelay, &app, [root, path]() {
            QObject *settings = root->property("settingsWindow").value<QObject *>();
            if (auto *window = qobject_cast<QQuickWindow *>(settings)) {
                window->grabWindow().save(path);
                std::printf("GRAB %s\n", qPrintable(path));
                std::fflush(stdout);
            }
            QCoreApplication::quit();
        });
        // Dev: FLT_GRAB_SETTINGS_ENGINE=builtin|external — переключить режим
        // движка распознавания в живом окне (проверка «применяется без
        // перезапуска»): снимок делается после переключения, в том же процессе.
        const QString grabEngine =
            qEnvironmentVariable("FLT_GRAB_SETTINGS_ENGINE").trimmed();
        if (!grabEngine.isEmpty()) {
            QTimer::singleShot(400, root, [root, grabEngine]() {
                QObject *settings = root->property("settingsWindow").value<QObject *>();
                if (settings == nullptr)
                    return;
                const bool ok = QMetaObject::invokeMethod(
                    settings, "setSttEngine", Q_ARG(QVariant, QVariant(grabEngine)));
                std::printf("GRAB-SETTINGS-ENGINE %s %s\n",
                            qPrintable(grabEngine), ok ? "ok" : "FAILED");
                std::fflush(stdout);
            });
        }
    }

    // --grab-models ПУТЬ: снимок диалога «Модели распознавания речи» без
    // композитора. Окно настроек открывается на разделе «Аудио» и получает
    // размер больше диалога (880×620 по умолчанию его не вмещает).
    const int grabModelsIndex = args.indexOf(QStringLiteral("--grab-models"));
    if (grabModelsIndex >= 0 && grabModelsIndex + 1 < args.size()) {
        const QString path = args.at(grabModelsIndex + 1);
        int grabDelay = 1800;
        const int delayIndex = args.indexOf(QStringLiteral("--grab-delay"));
        if (delayIndex >= 0 && delayIndex + 1 < args.size())
            grabDelay = args.at(delayIndex + 1).toInt();
        QObject *root = engine.rootObjects().constFirst();
        QTimer::singleShot(300, &app, [root, path, grabDelay, &sttModels]() {
            QMetaObject::invokeMethod(root, "openSettings");
            QTimer::singleShot(400, qApp, [root, path, grabDelay, &sttModels]() {
                QObject *settings = root->property("settingsWindow").value<QObject *>();
                auto *window = qobject_cast<QQuickWindow *>(settings);
                if (window == nullptr) {
                    std::printf("GRAB-FAIL: окно настроек не создано\n");
                    std::fflush(stdout);
                    QCoreApplication::exit(1);
                    return;
                }
                // Dev: FLT_GRAB_MODELS_SIZE=880x720 — снимок на минимальной
                // ширине окна настроек (проверка адаптивной ширины диалога).
                int grabWidth = 960;
                int grabHeight = 720;
                const QString sizeSpec = qEnvironmentVariable("FLT_GRAB_MODELS_SIZE");
                if (sizeSpec.contains(QLatin1Char('x'))) {
                    const QStringList parts = sizeSpec.split(QLatin1Char('x'));
                    if (parts.size() == 2 && parts.at(0).toInt() > 0 && parts.at(1).toInt() > 0) {
                        grabWidth = parts.at(0).toInt();
                        grabHeight = parts.at(1).toInt();
                    }
                }
                window->resize(grabWidth, grabHeight);
                window->setProperty("section", 4);
                window->setProperty("sttModelsOpen", true);
                // Dev: снимки мини-диалога «Доперевести» и прогона перевода.
                if (QObject *modelsDialog = window->findChild<QObject *>(
                        QStringLiteral("sttModelsDialog"))) {
                    if (qEnvironmentVariableIsSet("FLT_GRAB_MODELS_TRANSLATE_DIALOG")) {
                        QTimer::singleShot(300, modelsDialog, [modelsDialog]() {
                            QMetaObject::invokeMethod(modelsDialog, "openTranslateDialog");
                        });
                    }
                }
                const QString translateProfile =
                    qEnvironmentVariable("FLT_GRAB_MODELS_TRANSLATE");
                if (!translateProfile.isEmpty()) {
                    QTimer::singleShot(600, &sttModels, [&sttModels, translateProfile]() {
                        sttModels.translateMissing(translateProfile);
                    });
                    // Dev: отмена в середине прогона (снимок/проверка кэша).
                    const int cancelMs =
                        qEnvironmentVariable("FLT_GRAB_MODELS_TRANSLATE_CANCEL_MS").toInt();
                    if (cancelMs > 0) {
                        QTimer::singleShot(cancelMs, &sttModels, [&sttModels]() {
                            sttModels.cancelTranslation();
                        });
                    }
                }
                // Dev: FLT_GRAB_MODELS_DOWNLOAD=<id> запускает загрузку перед
                // снимком — так проверяется вид строки прогресса.
                const QString downloadId = qEnvironmentVariable("FLT_GRAB_MODELS_DOWNLOAD");
                if (!downloadId.isEmpty()) {
                    QTimer::singleShot(200, &sttModels,
                                       [&sttModels, downloadId]() { sttModels.download(downloadId); });
                }
                // Dev: FLT_GRAB_MODELS_QUERY=<текст> — снимок с поиском/фильтром
                // (строка «без RU» и т.п. уезжают далеко в список).
                const QString query = qEnvironmentVariable("FLT_GRAB_MODELS_QUERY");
                if (!query.isEmpty()) {
                    QTimer::singleShot(300, window, [window, query]() {
                        QObject *search = window->findChild<QObject *>(
                            QStringLiteral("sttModelsSearch"));
                        if (search != nullptr)
                            search->setProperty("text", query);
                    });
                }
                QTimer::singleShot(grabDelay, window, [window, path]() {
                    window->grabWindow().save(path);
                    std::printf("GRAB %s\n", qPrintable(path));
                    std::fflush(stdout);
                    QCoreApplication::quit();
                });
            });
        });
    }

    if (isSelfTest(app)) {
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst());
        if (window) {
            QElapsedTimer timer;
            timer.start();
            QObject::connect(window, &QQuickWindow::frameSwapped, window, [window, timer]() mutable {
                static bool reported = false;
                if (reported)
                    return;
                reported = true;
                qint64 rssKb = 0;
                if (QFile status(QStringLiteral("/proc/self/status")); status.open(QIODevice::ReadOnly)) {
                    for (const auto &line : status.readAll().split('\n')) {
                        if (line.startsWith("VmRSS:")) {
                            rssKb = line.mid(6).trimmed().split(' ').value(0).toLongLong();
                            break;
                        }
                    }
                }
                std::printf("SELFTEST ready_ms=%lld rss_kb=%lld qt=%s\n",
                            static_cast<long long>(timer.elapsed()),
                            static_cast<long long>(rssKb), qVersion());
                std::fflush(stdout);
                QTimer::singleShot(150, qApp, &QCoreApplication::quit);
            });
        }
    }

    return app.exec();
}
