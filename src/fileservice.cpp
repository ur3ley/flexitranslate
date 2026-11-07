// SPDX-License-Identifier: GPL-3.0-or-later
#include "fileservice.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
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
