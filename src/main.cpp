// SPDX-License-Identifier: GPL-3.0-or-later
// FlexiTranslate — офлайн-переводчик: перевод, OCR, диктовка, озвучка.

#include <QAction>
#include <QApplication>
#include <QLocale>
#include <QTranslator>
#include <QDir>
#include <QQmlContext>
#include <QQmlEngine>
#include <QElapsedTimer>
#include <QFile>
#include <QIcon>
#include <QMenu>
#include <QQmlApplicationEngine>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QSystemTrayIcon>
#include <QTimer>

#include "configstore.h"
#include "fileservice.h"

#include <cstdio>

namespace {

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

    // Открываем именно окно настроек (QML-функция openSettings в корневом объекте).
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

    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Config", &config);

    FileService files;
    qmlRegisterSingletonInstance("FlexiTranslate", 1, 0, "Files", &files);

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
        // --tray-settings: проверить пункт меню трея без клика мышью
        if (app.arguments().contains(QStringLiteral("--tray-settings")))
            QTimer::singleShot(700, settingsAction, &QAction::trigger);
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
