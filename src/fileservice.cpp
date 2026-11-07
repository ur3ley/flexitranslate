// SPDX-License-Identifier: GPL-3.0-or-later
#include "fileservice.h"

#include <QFile>
#include <QFileInfo>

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
