// SPDX-License-Identifier: GPL-3.0-or-later
#include "fileservice.h"

#include <QClipboard>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QImage>
#include <QMimeData>
#include <QStandardPaths>

QString FileService::path(const QUrl &url) const
{
    return url.isLocalFile() ? url.toLocalFile() : QString();
}

QString FileService::name(const QUrl &url) const
{
    return QFileInfo(path(url)).fileName();
}

QString FileService::suffix(const QUrl &url) const
{
    return QFileInfo(path(url)).suffix().toLower();
}

bool FileService::isFile(const QUrl &url) const
{
    return QFileInfo(path(url)).isFile();
}

double FileService::sizeKb(const QUrl &url) const
{
    const qint64 bytes = QFileInfo(path(url)).size();
    return static_cast<double>(bytes) / 1024.0;
}

QString FileService::readText(const QUrl &url) const
{
    QFile file(path(url));
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
        return {};
    return QString::fromUtf8(file.readAll());
}

bool FileService::writeText(const QUrl &url, const QString &text) const
{
    QFile file(path(url));
    if (!file.open(QIODevice::WriteOnly | QIODevice::Text | QIODevice::Truncate))
        return false;
    return file.write(text.toUtf8()) >= 0;
}

bool FileService::clipboardHasImage() const
{
    QClipboard *clipboard = QGuiApplication::clipboard();
    if (!clipboard)
        return false;
    const QMimeData *mime = clipboard->mimeData();
    if (!mime)
        return false;
    if (mime->hasImage())
        return true;
    const QList<QUrl> urls = mime->urls();
    for (const QUrl &url : urls) {
        if (url.isLocalFile() && QFileInfo(url.toLocalFile()).isFile())
            return true;
    }
    return false;
}

QString FileService::saveClipboardImage() const
{
    QClipboard *clipboard = QGuiApplication::clipboard();
    if (!clipboard)
        return {};

    const QMimeData *mime = clipboard->mimeData();
    if (mime && mime->hasImage()) {
        const QImage image = clipboard->image();
        if (image.isNull())
            return {};
        const QString tempRoot = QStandardPaths::writableLocation(QStandardPaths::TempLocation);
        if (tempRoot.isEmpty())
            return {};
        const QString dirPath = QDir(tempRoot).filePath(QStringLiteral("flexitranslate"));
        QDir dir;
        if (!dir.exists(dirPath)) {
            dir.mkpath(dirPath);
            // личные данные: каталог только владельцу (0700)
            QFile::setPermissions(dirPath, QFileDevice::ReadOwner | QFileDevice::WriteOwner
                                                | QFileDevice::ExeOwner);
        }
        const QString fileName =
            QStringLiteral("clipboard-%1.png")
                .arg(QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss-zzz")));
        const QString filePath = QDir(dirPath).filePath(fileName);
        if (!image.save(filePath, "PNG"))
            return {};
        // содержимое буфера — личные данные: файл только владельцу (0600)
        QFile::setPermissions(filePath,
                              QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        return QUrl::fromLocalFile(filePath).toString();
    }

    // Скопированный в файловом менеджере файл-картинка (или любой локальный файл).
    if (mime) {
        const QList<QUrl> urls = mime->urls();
        for (const QUrl &url : urls) {
            if (url.isLocalFile() && QFileInfo(url.toLocalFile()).isFile())
                return url.toString();
        }
    }
    return {};
}

QUrl FileService::suggestedSaveUrl(const QString &fileName) const
{
    QString dir = QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation);
    if (dir.isEmpty())
        dir = QStandardPaths::writableLocation(QStandardPaths::HomeLocation);
    const QString name = fileName.trimmed().isEmpty() ? QStringLiteral("translation.txt")
                                                       : fileName.trimmed();
    return QUrl::fromLocalFile(dir + QLatin1Char('/') + name);
}

QUrl FileService::childUrl(const QUrl &dir, const QString &fileName) const
{
    const QString base = dir.isLocalFile() ? dir.toLocalFile() : QString();
    return QUrl::fromLocalFile(QDir(base).filePath(fileName));
}

bool FileService::exists(const QUrl &url) const
{
    return QFileInfo::exists(path(url));
}
