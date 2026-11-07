// SPDX-License-Identifier: GPL-3.0-or-later
// FlexiTranslate — офлайн-переводчик: перевод, OCR, диктовка, озвучка.

#include <QElapsedTimer>
#include <QFile>
#include <QGuiApplication>
#include <QIcon>
#include <QQmlApplicationEngine>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QTimer>

#include <cstdio>

namespace {

// --selftest: печатает время до первого кадра и RSS, затем выходит.
// Используется только для замеров при разработке.
bool isSelfTest(const QGuiApplication &app)
{
    return app.arguments().contains(QStringLiteral("--selftest"));
}

} // namespace

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    QGuiApplication::setApplicationName(QStringLiteral("FlexiTranslate"));
    QGuiApplication::setApplicationDisplayName(QStringLiteral("FlexiTranslate"));
    QGuiApplication::setApplicationVersion(QStringLiteral("0.1.0"));
    QGuiApplication::setOrganizationName(QStringLiteral("FlexiTranslate"));
    QGuiApplication::setDesktopFileName(QStringLiteral("io.github.flexitranslate"));

    // «Basic» — предсказуемая база: всё оформление задаёт наша QML-тема.
    QQuickStyle::setStyle(QStringLiteral("Basic"));

    // Иконка окна: несколько размеров из ресурсов (PNG — не требует плагина SVG).
    QIcon appIcon;
    for (int size : {16, 22, 24, 32, 48, 64, 128, 256})
        appIcon.addFile(QStringLiteral(":/icons/flexitranslate-%1.png").arg(size));
    QGuiApplication::setWindowIcon(appIcon);

    QQmlApplicationEngine engine;
    QObject::connect(
        &engine, &QQmlApplicationEngine::objectCreationFailed, &app,
        [] { QCoreApplication::exit(1); }, Qt::QueuedConnection);

    engine.load(QUrl(QStringLiteral("qrc:/qml/Main.qml")));
    if (engine.rootObjects().isEmpty())
        return 1;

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
