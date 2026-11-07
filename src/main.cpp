// SPDX-License-Identifier: GPL-3.0-or-later
// FlexiTranslate — офлайн-переводчик: перевод, OCR, диктовка, озвучка.

#include <QAction>
#include <QApplication>
#include <QLocale>
#include <QTranslator>
#include <QDir>
#include <QEventLoop>
#include <QQmlContext>
#include <QQmlEngine>
#include <QElapsedTimer>
#include <QFile>
#include <QHash>
#include <QIcon>
#include <QMenu>
#include <QQmlApplicationEngine>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QSystemTrayIcon>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>

#include "configstore.h"
#include "fileservice.h"
#include "providerprobe.h"
#include "secrets.h"
#include "translator.h"

#include <cstdio>

namespace {

// Дефолтный промпт (копия ConfigStore::defaultTextPrompt) — только запасной
// вариант, если в базе ключ пуст.
QString fallbackTextPrompt()
{
    return QStringLiteral(
        "You are a professional source text to {target_lang} ({target_code}) translator. "
        "Your goal is to accurately convey the meaning and nuances of the original text "
        "while adhering to {target_lang} grammar, vocabulary, and cultural sensitivities.\n"
        "Produce only the {target_lang} translation, without any additional explanations "
        "or commentary. Please translate the following source text into {target_lang}:\n\n\n"
        "{text}");
}

// --translate-test: рендер промпта как в Main.qml. Нативные названия языков
// продублированы здесь только для CLI-проверки (в UI — languageTable).
QString languageNameForCode(const QString &code)
{
    static const QHash<QString, QString> names{
        {QStringLiteral("ru"), QStringLiteral("Русский")},
        {QStringLiteral("en"), QStringLiteral("English")},
        {QStringLiteral("de"), QStringLiteral("Deutsch")},
        {QStringLiteral("fr"), QStringLiteral("Français")},
        {QStringLiteral("es"), QStringLiteral("Español")},
        {QStringLiteral("it"), QStringLiteral("Italiano")},
        {QStringLiteral("pl"), QStringLiteral("Polski")},
        {QStringLiteral("uk"), QStringLiteral("Українська")},
        {QStringLiteral("tr"), QStringLiteral("Türkçe")},
        {QStringLiteral("zh"), QStringLiteral("中文")},
        {QStringLiteral("ja"), QStringLiteral("日本語")},
        {QStringLiteral("ko"), QStringLiteral("한국어")},
        {QStringLiteral("ar"), QStringLiteral("العربية")},
        {QStringLiteral("pt"), QStringLiteral("Português")},
        {QStringLiteral("cs"), QStringLiteral("Čeština")},
        {QStringLiteral("nl"), QStringLiteral("Nederlands")},
        {QStringLiteral("sv"), QStringLiteral("Svenska")},
    };
    return names.value(code, code);
}

QString renderTestPrompt(const QString &sourceText, const QVariantMap &profile,
                         ConfigStore &config)
{
    QString prompt = profile.value(QStringLiteral("prompt")).toString();
    if (prompt.isEmpty())
        prompt = config.value(QStringLiteral("text.defaultPrompt"), QString()).toString();
    if (prompt.isEmpty())
        prompt = fallbackTextPrompt();

    const QString code = profile.value(QStringLiteral("to"), QStringLiteral("ru"))
                             .toString()
                             .toLower();
    QString rendered = prompt;
    rendered.replace(QStringLiteral("{target_lang}"), languageNameForCode(code));
    rendered.replace(QStringLiteral("{target_code}"), code);
    rendered.replace(QStringLiteral("{text}"), sourceText);
    if (!prompt.contains(QStringLiteral("{text}")))
        rendered += QStringLiteral("\n\n\n") + sourceText;
    return rendered;
}

// --translate-test "ТЕКСТ": активный (или первый) текстовый профиль, его
// провайдер, один запрос через Translator. Печать TRANSLATE-OK/FAIL, код 0/4.
int runTranslateTest(ConfigStore &config, Translator &translator, const QString &sourceText)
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

    const QString prompt = renderTestPrompt(sourceText, profile, config);

    int code = 4;
    QString requestId;
    QEventLoop loop;

    requestId = translator.translate(providerId, type, url, model, prompt, sourceText,
                                     target, disableReasoning, timeout);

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

    QObject::connect(toggle, &QAction::triggered, &app, [window, syncToggleText]() {
        if (window->isVisible()) {
            window->hide();
        } else {
            window->show();
            window->requestActivate();
        }
        syncToggleText();
    });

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
                     [window, syncToggleText](QSystemTrayIcon::ActivationReason reason) {
                         if (reason != QSystemTrayIcon::Trigger
                             && reason != QSystemTrayIcon::MiddleClick)
                             return;
                         if (window->isVisible()) {
                             window->hide();
                         } else {
                             window->show();
                             window->requestActivate();
                         }
                         syncToggleText();
                     });

    tray->setContextMenu(menu);
    tray->show();
    return settings;
}

} // namespace

int main(int argc, char *argv[])
{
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

    // Перевод текста по активному профилю: HTTP-запросы и разбор ответа.
    // API-ключ синглтон берёт из Secrets по id провайдера.
    Translator translator(&secrets);
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Translator", &translator);

    // --translate-test "ТЕКСТ": проверка перевода без UI (Ollama/переводчик).
    const QStringList testArgs = app.arguments();
    const int translateTestIndex = testArgs.indexOf(QStringLiteral("--translate-test"));
    if (translateTestIndex >= 0) {
        if (translateTestIndex + 1 >= testArgs.size()) {
            std::printf("TRANSLATE-FAIL: не задан текст\n");
            std::fflush(stdout);
            return 4;
        }
        return runTranslateTest(config, translator, testArgs.at(translateTestIndex + 1));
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
    const QStringList args = app.arguments();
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
