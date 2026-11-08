// SPDX-License-Identifier: GPL-3.0-or-later
// Данные Tesseract в каталоге приложения (QML-синглтон Tessdata).
//
// Языковые модели (*.traineddata, лицензия Apache-2.0) не обязательны в
// системном каталоге: приложение хранит свои в
// <GenericDataLocation>/flexitranslate/tessdata (обычно
// ~/.local/share/flexitranslate/tessdata) и отдаёт их tesseract через
// --tessdata-dir. Скачивание — tessdata_best (или std/fast) с GitHub,
// асинхронно, без блокировки UI; повторная загрузка перезаписывает файл.
#pragma once

#include <QHash>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVector>

class QNetworkAccessManager;
class QFile;
class QNetworkReply;

class Tessdata : public QObject
{
    Q_OBJECT
    // Каталог данных приложения (CONSTANT: вычисляется при создании).
    Q_PROPERTY(QString directory READ directory CONSTANT)
    // Тот же путь с «~» вместо домашнего каталога — для подсказок в UI.
    Q_PROPERTY(QString displayDirectory READ displayDirectory CONSTANT)

public:
    explicit Tessdata(QObject *parent = nullptr);
    ~Tessdata() override;

    QString directory() const { return m_directory; }
    QString displayDirectory() const;

    // Есть ли <code>.traineddata в каталоге приложения (и не пустой ли он).
    Q_INVOKABLE bool installed(const QString &code) const;

    // Каталог tessdata_best: [{ code, name }, …], отсортирован по имени.
    // name — нативное название языка (QLocale), для вариантов — английское.
    Q_INVOKABLE QVariantList catalog() const;

    // Языки, физически лежащие в каталоге приложения (включая симлинки).
    Q_INVOKABLE QStringList installedCodes() const;

    // Удалить <code>.traineddata (и .part) из каталога приложения.
    Q_INVOKABLE bool remove(const QString &code);

    // Создать каталог данных, если его ещё нет (для «Открыть папку»).
    Q_INVOKABLE bool ensureDirectory() const;
    // Открыть каталог в файловом менеджере; пусто — каталог приложения.
    Q_INVOKABLE bool openDirectory(const QString &path = QString()) const;

    // Запускает загрузку <code>.traineddata из GitHub.
    // variant: "best" (tessdata_best, по умолчанию), "std" (tessdata) или
    // "fast" (tessdata_fast). Возвращает пустую строку, если загрузка
    // началась, иначе — понятный текст ошибки (недопустимый код, уже идёт
    // загрузка этого кода, не удалось создать каталог/файл).
    Q_INVOKABLE QString download(const QString &code, const QString &variant = QStringLiteral("best"));

signals:
    // total может быть 0, если сервер не сообщил размер.
    void progress(const QString &code, qint64 received, qint64 total);
    void finished(const QString &code, bool ok, const QString &error);

private:
    struct Transfer {
        QNetworkReply *reply = nullptr;
        QFile *file = nullptr;
        QString partPath;
        QString targetPath;
    };

    QString start(const QString &code, const QString &repository, bool cdn);

    struct CatalogEntry {
        QString code;
        QString name;
    };
    void loadCatalog() const;

    QString m_directory;
    QNetworkAccessManager *m_nam = nullptr;
    QHash<QString, Transfer> m_transfers;
    mutable QVector<CatalogEntry> m_catalog;
};
