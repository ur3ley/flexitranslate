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
    /// Существующий обычный файл (не каталог/ссылка на поток).
    Q_INVOKABLE bool isFile(const QUrl &url) const;
    /// Размер в килобайтах (округлённо, для подписи в списке).
    Q_INVOKABLE double sizeKb(const QUrl &url) const;

    Q_INVOKABLE QString readText(const QUrl &url) const;
    Q_INVOKABLE bool writeText(const QUrl &url, const QString &text) const;
    /// Есть ли в буфере картинка (QImage или локальный файл-URL) — без
    /// создания временного файла.
    Q_INVOKABLE bool clipboardHasImage() const;
    /// Картинка из буфера: QImage → PNG во временном каталоге (или локальный URL
    /// скопированного файла-картинки). Пустая строка — в буфере нет картинки.
    Q_INVOKABLE QString saveClipboardImage() const;
    /// Абсолютный URL для диалога сохранения: имя файла в «Документах»
    /// (или в домашнем каталоге, если «Документы» недоступны).
    Q_INVOKABLE QUrl suggestedSaveUrl(const QString &fileName) const;
    /// URL файла внутри каталога (для сохранения набора результатов).
    Q_INVOKABLE QUrl childUrl(const QUrl &dir, const QString &fileName) const;
    Q_INVOKABLE bool exists(const QUrl &url) const;
};
