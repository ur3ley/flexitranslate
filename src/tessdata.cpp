// SPDX-License-Identifier: GPL-3.0-or-later
#include "tessdata.h"

#include <QCoreApplication>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QUrl>

#include <algorithm>

namespace {

// Только код языка: без путей и «..» — имя файла строится из него.
bool validCode(const QString &code)
{
    static const QRegularExpression pattern(QStringLiteral("^[a-z0-9_]{2,32}$"));
    return pattern.match(code).hasMatch();
}

// QLocale отдаёт нативные названия со строчной буквы («русский»).
QString capitalized(QString text)
{
    if (!text.isEmpty())
        text[0] = text.at(0).toUpper();
    return text;
}

} // namespace

Tessdata::Tessdata(QObject *parent)
    : QObject(parent)
    , m_nam(new QNetworkAccessManager(this))
{
    // Как ConfigStore::makeDbPath: ~/.local/share/flexitranslate, без
    // org/app-вложенности Qt. Каталог создаётся при первой загрузке.
    m_directory = QDir(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation))
                      .filePath(QStringLiteral("flexitranslate/tessdata"));
}

Tessdata::~Tessdata()
{
    const auto codes = m_transfers.keys();
    for (const QString &code : codes) {
        Transfer transfer = m_transfers.take(code);
        if (transfer.reply) {
            transfer.reply->disconnect(this);
            transfer.reply->abort();
            transfer.reply->deleteLater();
        }
        if (transfer.file) {
            transfer.file->close();
            transfer.file->deleteLater();
        }
        QFile::remove(transfer.partPath);
    }
}

QString Tessdata::displayDirectory() const
{
    const QString home = QDir::homePath();
    if (!home.isEmpty() && m_directory.startsWith(home))
        return QStringLiteral("~") + m_directory.mid(home.size());
    return m_directory;
}

bool Tessdata::installed(const QString &code) const
{
    const QString trimmed = code.trimmed();
    if (!validCode(trimmed))
        return false;
    const QFileInfo info(QDir(m_directory).filePath(trimmed + QStringLiteral(".traineddata")));
    return info.isFile() && info.size() > 0;
}

void Tessdata::loadCatalog() const
{
    if (!m_catalog.isEmpty())
        return;
    QFile file(QStringLiteral(":/data/tessdata-languages.json"));
    if (!file.open(QIODevice::ReadOnly))
        return;
    const QJsonArray array = QJsonDocument::fromJson(file.readAll()).array();
    for (const QJsonValue &value : array) {
        const QJsonObject object = value.toObject();
        const QString code = object.value(QLatin1String("code")).toString();
        if (!validCode(code))
            continue;
        QString name = object.value(QLatin1String("name")).toString();
        // Нативное название языка, если есть двухбуквенный код (Русский,
        // Deutsch, Français); для вариантов (chi_sim, srp_latn) — английское.
        const QString alpha2 = object.value(QLatin1String("alpha2")).toString();
        if (!alpha2.isEmpty()) {
            const QString native = QLocale(alpha2).nativeLanguageName();
            if (!native.isEmpty())
                name = capitalized(native);
        }
        // QLocale("en") по умолчанию — «American English»; в списке нужен English.
        if (code == QLatin1String("eng"))
            name = QStringLiteral("English");
        if (name.isEmpty())
            name = code;
        m_catalog.append({code, name});
    }
    std::sort(m_catalog.begin(), m_catalog.end(),
              [](const CatalogEntry &left, const CatalogEntry &right) {
                  return left.name.localeAwareCompare(right.name) < 0;
              });
}

QVariantList Tessdata::catalog() const
{
    loadCatalog();
    QVariantList out;
    out.reserve(m_catalog.size());
    for (const CatalogEntry &entry : m_catalog) {
        QVariantMap item;
        item.insert(QStringLiteral("code"), entry.code);
        item.insert(QStringLiteral("name"), entry.name);
        out.append(item);
    }
    return out;
}

QStringList Tessdata::installedCodes() const
{
    const QDir dir(m_directory);
    if (!dir.exists())
        return {};
    // NoSymLinks: симлинки на системные данные (их делает dataDir при смешении
    // языков) не считаются «установленными в приложение» — удалять их нечего.
    const QStringList files =
        dir.entryList(QStringList{QStringLiteral("*.traineddata")},
                      QDir::Files | QDir::NoSymLinks, QDir::Name);
    const QString suffix = QStringLiteral(".traineddata");
    QStringList codes;
    for (const QString &file : files) {
        const QString code = file.left(file.size() - suffix.size());
        if (!code.isEmpty() && code != QLatin1String("osd"))
            codes << code;
    }
    codes.sort();
    codes.removeDuplicates();
    return codes;
}

bool Tessdata::ensureDirectory() const
{
    return QDir().mkpath(m_directory);
}

bool Tessdata::openDirectory(const QString &path) const
{
    const QString dir = path.trimmed().isEmpty() ? m_directory : path.trimmed();
    if (!QDir().mkpath(dir))
        return false;
    return QDesktopServices::openUrl(QUrl::fromLocalFile(dir));
}

bool Tessdata::remove(const QString &rawCode)
{
    const QString code = rawCode.trimmed();
    if (!validCode(code))
        return false;
    bool ok = true;
    const QString target = QDir(m_directory).filePath(code + QStringLiteral(".traineddata"));
    if (QFileInfo::exists(target) && !QFile::remove(target))
        ok = false;
    // Незавершённая загрузка тоже не должна оставаться.
    const QString part = target + QStringLiteral(".part");
    if (QFileInfo::exists(part) && !QFile::remove(part))
        ok = false;
    return ok;
}

QString Tessdata::download(const QString &rawCode, const QString &variant)
{
    const QString code = rawCode.trimmed();
    if (!validCode(code))
        return QCoreApplication::translate("Tessdata", "недопустимый код языка: %1")
            .arg(code.isEmpty() ? QCoreApplication::translate("Tessdata", "пусто") : code);
    if (m_transfers.contains(code))
        return QCoreApplication::translate("Tessdata", "загрузка %1 уже идёт").arg(code);

    // Имена репозиториев на GitHub: tessdata_best — точнее, std — базовый,
    // fast — быстрый. UI использует best.
    QString repository;
    if (variant.isEmpty() || variant == QLatin1String("best"))
        repository = QStringLiteral("tessdata_best");
    else if (variant == QLatin1String("std"))
        repository = QStringLiteral("tessdata");
    else if (variant == QLatin1String("fast"))
        repository = QStringLiteral("tessdata_fast");
    else
        return QCoreApplication::translate("Tessdata", "неизвестный вариант данных: %1")
            .arg(variant);

    if (!QDir().mkpath(m_directory))
        return QCoreApplication::translate("Tessdata", "не удалось создать каталог: %1")
            .arg(m_directory);

    return start(code, repository, false);
}

QString Tessdata::start(const QString &code, const QString &repository, bool cdn)
{
    Transfer transfer;
    transfer.targetPath =
        QDir(m_directory).filePath(code + QStringLiteral(".traineddata"));
    transfer.partPath = transfer.targetPath + QStringLiteral(".part");

    auto *file = new QFile(transfer.partPath);
    if (!file->open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        const QString error = QCoreApplication::translate("Tessdata", "не удалось записать файл: %1")
                                  .arg(transfer.partPath);
        delete file;
        return error;
    }
    transfer.file = file;

    // Основной адрес — github.com/.../raw (редирект на CDN); если его edge
    // отвечает ошибкой, повторяем напрямую с raw.githubusercontent.com.
    const QUrl url(cdn ? QStringLiteral("https://raw.githubusercontent.com/tesseract-ocr/%1/main/%2.traineddata")
                             .arg(repository, code)
                       : QStringLiteral("https://github.com/tesseract-ocr/%1/raw/main/%2.traineddata")
                             .arg(repository, code));
    QNetworkRequest request(url);
    request.setTransferTimeout(180000);
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                         QNetworkRequest::NoLessSafeRedirectPolicy);
    request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("FlexiTranslate/0.1"));

    QNetworkReply *reply = m_nam->get(request);
    transfer.reply = reply;
    m_transfers.insert(code, transfer);

    // Пишем по мере прихода: файл небольшой, но прогресс нужен в UI.
    connect(reply, &QNetworkReply::readyRead, this, [this, code, reply]() {
        const auto it = m_transfers.find(code);
        if (it == m_transfers.end() || it.value().reply != reply)
            return;
        it.value().file->write(reply->readAll());
    });
    connect(reply, &QNetworkReply::downloadProgress, this,
            [this, code, reply](qint64 received, qint64 total) {
                if (m_transfers.value(code).reply != reply)
                    return;
                emit progress(code, received, total);
            });

    connect(reply, &QNetworkReply::finished, this, [this, code, repository, cdn, reply]() {
        const auto it = m_transfers.find(code);
        if (it == m_transfers.end() || it.value().reply != reply)
            return;
        Transfer transfer = m_transfers.take(code);
        transfer.reply = nullptr;

        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QNetworkReply::NetworkError networkError = reply->error();
        const QString networkText = reply->errorString();
        // Остаток тела после последнего readyRead (мелкие ответы).
        if (networkError == QNetworkReply::NoError)
            transfer.file->write(reply->readAll());
        reply->deleteLater();

        const auto cleanup = [&transfer]() {
            transfer.file->close();
            transfer.file->deleteLater();
            QFile::remove(transfer.partPath);
        };

        const bool failed = (networkError != QNetworkReply::NoError && status == 0)
                            || status < 200 || status >= 300;
        if (failed && !cdn) {
            // Первая попытка не удалась — пробуем тот же репозиторий на CDN.
            cleanup();
            const QString retryError = start(code, repository, true);
            if (!retryError.isEmpty())
                emit finished(code, false, retryError);
            return;
        }
        if (networkError != QNetworkReply::NoError && status == 0) {
            cleanup();
            emit finished(code, false, networkText);
            return;
        }
        if (status < 200 || status >= 300) {
            cleanup();
            emit finished(code, false,
                          QCoreApplication::translate("Tessdata", "HTTP %1").arg(status));
            return;
        }

        transfer.file->flush();
        // Пустой/крошечный файл — не модель (например, HTML-страница прокси).
        if (transfer.file->size() < 1024) {
            cleanup();
            emit finished(code, false,
                          QCoreApplication::translate("Tessdata", "сервер вернул пустой файл"));
            return;
        }
        transfer.file->close();
        transfer.file->deleteLater();
        transfer.file = nullptr;

        // Замена целевого файла: сначала убрать старый, чтобы rename не упал.
        if (QFile::exists(transfer.targetPath) && !QFile::remove(transfer.targetPath)) {
            QFile::remove(transfer.partPath);
            emit finished(code, false,
                          QCoreApplication::translate("Tessdata", "не удалось заменить файл: %1")
                              .arg(transfer.targetPath));
            return;
        }
        if (!QFile::rename(transfer.partPath, transfer.targetPath)) {
            QFile::remove(transfer.partPath);
            emit finished(code, false,
                          QCoreApplication::translate("Tessdata", "не удалось сохранить файл: %1")
                              .arg(transfer.targetPath));
            return;
        }
        emit finished(code, true, QString());
    });

    return QString();
}
