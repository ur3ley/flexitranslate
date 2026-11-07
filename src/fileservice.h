// SPDX-License-Identifier: GPL-3.0-or-later
// Небольшой мост к файловой системе для QML: имена, размеры, чтение/запись текста.
#pragma once

#include <QObject>
#include <QString>
#include <QUrl>

class FileService : public QObject
{
    Q_OBJECT

public:
    explicit FileService(QObject *parent = nullptr) : QObject(parent) {}

    Q_INVOKABLE QString name(const QUrl &url) const;
    Q_INVOKABLE QString path(const QUrl &url) const;
    Q_INVOKABLE QString suffix(const QUrl &url) const;
    /// Размер в килобайтах (округлённо, для подписи в списке).
    Q_INVOKABLE double sizeKb(const QUrl &url) const;

    Q_INVOKABLE QString readText(const QUrl &url) const;
    Q_INVOKABLE bool writeText(const QUrl &url, const QString &text) const;
};
