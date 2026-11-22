// SPDX-License-Identifier: GPL-3.0-or-later
#include "sttmodels.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QStorageInfo>
#include <QUrl>

#include <algorithm>

namespace {

// id модели и квант попадают в имя файла — только безопасные символы.
bool validToken(const QString &token)
{
    static const QRegularExpression pattern(QStringLiteral("^[A-Za-z0-9][A-Za-z0-9._-]{0,80}$"));
    return pattern.match(token).hasMatch();
}

// «ru-RU»/«ru_RU» → «ru»: регион не делает из языка другой язык.
QString primarySubtag(const QString &code)
{
    const QString lower = code.trimmed().toLower();
    int end = lower.size();
    const int dash = lower.indexOf(QLatin1Char('-'));
    if (dash >= 0)
        end = qMin(end, dash);
    const int underscore = lower.indexOf(QLatin1Char('_'));
    if (underscore >= 0)
        end = qMin(end, underscore);
    return lower.left(end);
}

// «ru», «ru-RU», «ru_RU» — модель понимает русский (у Nemotron коды с регионом).
bool isRussianCode(const QString &code)
{
    return primarySubtag(code) == QLatin1String("ru");
}

// «A−» и «—» — типографика макета: минус U+2212, длинное тире.
const QString kNoGrade = QStringLiteral("\u2014");
const QString kAMinus = QStringLiteral("A\u2212");
const QString kCMinus = QStringLiteral("C+");

} // namespace

SttModels::SttModels(QObject *parent)
    : QObject(parent)
    , m_nam(new QNetworkAccessManager(this))
{
    // Как ConfigStore::makeDbPath: <GenericDataLocation>/flexitranslate, без
    // org/app-вложенности Qt. Сам каталог создаётся в directory().
    m_directory = QDir(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation))
                      .filePath(QStringLiteral("flexitranslate/models"));
}

SttModels::~SttModels()
{
    if (m_reply) {
        m_reply->disconnect(this);
        m_reply->abort();
        m_reply->deleteLater();
    }
    if (m_partFile) {
        m_partFile->flush();
        m_partFile->close();
        m_partFile->deleteLater();
    }
    // m_partPath не удаляем: докачка продолжится при следующем запуске.
}

QString SttModels::directory() const
{
    ensureDirectory();
    return m_directory;
}

QString SttModels::displayDirectory() const
{
    const QString home = QDir::homePath();
    if (!home.isEmpty() && m_directory.startsWith(home))
        return QStringLiteral("~") + m_directory.mid(home.size());
    return m_directory;
}

bool SttModels::ensureDirectory() const
{
    if (QDir(m_directory).exists())
        return true;
    if (!QDir().mkpath(m_directory))
        return false;
    // Модели — данные приложения: только владельцу (0700), как у настроек.
    QFile::setPermissions(m_directory, QFileDevice::ReadOwner | QFileDevice::WriteOwner
                                          | QFileDevice::ExeOwner);
    return true;
}

void SttModels::loadCatalog() const
{
    if (m_catalogLoaded)
        return;
    m_catalogLoaded = true;

    QFile file(QStringLiteral(":/data/stt-models.json"));
    if (!file.open(QIODevice::ReadOnly))
        return;
    const QJsonObject root = QJsonDocument::fromJson(file.readAll()).object();
    const QJsonArray models = root.value(QLatin1String("models")).toArray();
    m_models.reserve(models.size());

    for (const QJsonValue &value : models) {
        const QJsonObject object = value.toObject();
        ModelInfo info;
        info.id = object.value(QLatin1String("id")).toString();
        if (!validToken(info.id))
            continue;
        info.name = object.value(QLatin1String("name")).toString();
        info.description = object.value(QLatin1String("description")).toString();
        info.descriptionRu = object.value(QLatin1String("descriptionRu")).toString();
        info.repository = object.value(QLatin1String("repository")).toString();
        info.revision = object.value(QLatin1String("revision")).toString();
        info.license = object.value(QLatin1String("license")).toString();
        info.family = object.value(QLatin1String("family")).toString();
        info.parameters = object.value(QLatin1String("parameters")).toString();
        info.quant = object.value(QLatin1String("quant")).toString();
        info.curated = object.value(QLatin1String("curated")).toBool();
        for (const QJsonValue &lang : object.value(QLatin1String("languages")).toArray())
            info.languages.append(lang.toString());
        info.capabilities = object.value(QLatin1String("capabilities")).toObject().toVariantMap();

        const QJsonArray files = object.value(QLatin1String("files")).toArray();
        for (const QJsonValue &fileValue : files) {
            const QJsonObject fileObject = fileValue.toObject();
            FileEntry entry;
            entry.quant = fileObject.value(QLatin1String("quant")).toString();
            entry.filename = fileObject.value(QLatin1String("filename")).toString();
            entry.sha256 = fileObject.value(QLatin1String("sha256")).toString().toLower();
            entry.size = static_cast<qint64>(fileObject.value(QLatin1String("size")).toDouble());
            if (!validToken(entry.quant) || entry.filename.isEmpty())
                continue;
            info.files.insert(entry.quant, entry);
        }
        if (info.files.isEmpty())
            continue;
        if (!info.files.contains(info.quant))
            info.quant = info.files.constBegin().key();

        const QJsonObject wer = object.value(QLatin1String("wer")).toObject();
        for (auto it = wer.constBegin(); it != wer.constEnd(); ++it)
            info.wer.insert(it.key(), it.value().toDouble());

        const QJsonObject speed = object.value(QLatin1String("speed")).toObject();
        if (speed.value(QLatin1String("gpu")).isDouble())
            info.speedGpu = speed.value(QLatin1String("gpu")).toDouble();
        if (speed.value(QLatin1String("cpu")).isDouble())
            info.speedCpu = speed.value(QLatin1String("cpu")).toDouble();

        m_models.append(info);
    }

    std::sort(m_models.begin(), m_models.end(),
              [](const ModelInfo &left, const ModelInfo &right) { return left.id < right.id; });
}

const SttModels::ModelInfo *SttModels::modelById(const QString &id) const
{
    loadCatalog();
    for (const ModelInfo &model : m_models) {
        if (model.id == id)
            return &model;
    }
    return nullptr;
}

QString SttModels::resolveQuant(const ModelInfo &model, const QString &quant) const
{
    const QString wanted = quant.trimmed();
    if (wanted.isEmpty())
        return model.quant;
    return model.files.contains(wanted) ? wanted : QString();
}

QString SttModels::pathFor(const QString &id, const QString &quant) const
{
    const ModelInfo *model = modelById(id.trimmed());
    if (model == nullptr)
        return QString();
    const QString resolved = resolveQuant(*model, quant);
    if (resolved.isEmpty())
        return QString();
    return QDir(directory()).filePath(model->id + QLatin1Char('-') + resolved
                                      + QStringLiteral(".gguf"));
}

bool SttModels::isInstalled(const QString &id, const QString &quant) const
{
    const QString path = pathFor(id, quant);
    if (path.isEmpty())
        return false;
    const QFileInfo info(path);
    return info.isFile() && info.size() > 0;
}

QString SttModels::gradeForWer(double wer)
{
    if (wer < 0)
        return kNoGrade;
    if (wer < 5.0)
        return QStringLiteral("A");
    if (wer < 6.0)
        return kAMinus;
    if (wer < 7.5)
        return QStringLiteral("B+");
    if (wer < 10.0)
        return QStringLiteral("B");
    if (wer < 15.0)
        return QStringLiteral("B\u2212");
    if (wer < 25.0)
        return kCMinus;
    return QStringLiteral("C");
}

QString SttModels::gradeForRtf(double rtf)
{
    if (rtf < 0)
        return kNoGrade;
    if (rtf >= 25.0)
        return QStringLiteral("A");
    if (rtf >= 15.0)
        return kAMinus;
    if (rtf >= 8.0)
        return QStringLiteral("B+");
    if (rtf >= 3.0)
        return QStringLiteral("B");
    if (rtf >= 1.5)
        return kCMinus;
    return QStringLiteral("C");
}

QVariantList SttModels::catalog() const
{
    loadCatalog();
    const QDir dir(directory());
    QVariantList out;
    out.reserve(m_models.size());

    for (const ModelInfo &model : m_models) {
        const FileEntry file = model.files.value(model.quant);
        const QString path = dir.filePath(model.id + QLatin1Char('-') + model.quant
                                          + QStringLiteral(".gguf"));
        const QString partPath = path + QStringLiteral(".part");
        const QFileInfo info(path);
        const QFileInfo partInfo(partPath);
        const bool installed = info.isFile() && info.size() > 0;
        const Progress progress = m_progress.value(model.id);
        const double werRu = model.wer.contains(QStringLiteral("ru"))
                                 ? model.wer.value(QStringLiteral("ru")).toDouble()
                                 : -1.0;

        QVariantList files;
        files.reserve(model.files.size());
        for (const FileEntry &entry : model.files) {
            files.append(QVariantMap{{QStringLiteral("quant"), entry.quant},
                                     {QStringLiteral("filename"), entry.filename},
                                     {QStringLiteral("size"), entry.size},
                                     {QStringLiteral("sha256"), entry.sha256}});
        }

        QVariantMap item;
        item.insert(QStringLiteral("id"), model.id);
        item.insert(QStringLiteral("name"), model.name);
        item.insert(QStringLiteral("description"), model.description);
        item.insert(QStringLiteral("descriptionRu"), model.descriptionRu);
        item.insert(QStringLiteral("repository"), model.repository);
        item.insert(QStringLiteral("revision"), model.revision);
        item.insert(QStringLiteral("license"), model.license);
        item.insert(QStringLiteral("family"), model.family);
        item.insert(QStringLiteral("parameters"), model.parameters);
        item.insert(QStringLiteral("quant"), model.quant);
        item.insert(QStringLiteral("curated"), model.curated);
        item.insert(QStringLiteral("languages"), model.languages);
        item.insert(QStringLiteral("capabilities"), model.capabilities);
        item.insert(QStringLiteral("files"), files);

        item.insert(QStringLiteral("installed"), installed);
        item.insert(QStringLiteral("path"), installed ? path : QString());
        item.insert(QStringLiteral("sizeBytes"), installed ? info.size() : 0);
        item.insert(QStringLiteral("expectedBytes"), file.size);
        item.insert(QStringLiteral("downloading"), progress.downloading);
        item.insert(QStringLiteral("queued"), progress.queued);
        item.insert(QStringLiteral("downloadedBytes"),
                    progress.downloading ? progress.received : 0);
        item.insert(QStringLiteral("totalBytes"),
                    progress.downloading && progress.total > 0 ? progress.total : file.size);
        item.insert(QStringLiteral("progress"),
                    progress.downloading && progress.total > 0
                        ? std::clamp(static_cast<double>(progress.received)
                                         / static_cast<double>(progress.total),
                                     0.0, 1.0)
                        : 0.0);
        item.insert(QStringLiteral("hasPartial"),
                    !installed && partInfo.isFile() && partInfo.size() > 0);
        item.insert(QStringLiteral("partialBytes"),
                    !installed && partInfo.isFile() ? partInfo.size() : 0);
        item.insert(QStringLiteral("error"), progress.error);

        item.insert(QStringLiteral("werRu"), werRu);
        item.insert(QStringLiteral("speedGpu"), model.speedGpu);
        item.insert(QStringLiteral("speedCpu"), model.speedCpu);
        const bool hasRussian =
            std::any_of(model.languages.cbegin(), model.languages.cend(),
                        [](const QString &code) { return isRussianCode(code); });
        item.insert(QStringLiteral("hasRussian"), hasRussian);
        item.insert(QStringLiteral("gradeAccuracy"), gradeForWer(werRu));
        item.insert(QStringLiteral("gradeSpeed"), gradeForRtf(model.speedGpu));

        // WER по языкам: таблица колонок показывает точность для своего языка.
        QVariantMap werByLang;
        for (auto it = model.wer.constBegin(); it != model.wer.constEnd(); ++it)
            werByLang.insert(it.key(), it.value());
        item.insert(QStringLiteral("wer"), werByLang);
        out.append(item);
    }
    return out;
}

QString SttModels::accuracyGrade(const QString &id, const QString &lang) const
{
    return gradeForWer(werFor(id, lang));
}

QString SttModels::speedGrade(const QString &id) const
{
    const ModelInfo *model = modelById(id.trimmed());
    return model != nullptr ? gradeForRtf(model->speedGpu) : kNoGrade;
}

bool SttModels::supportsLanguage(const QString &id, const QString &lang) const
{
    const ModelInfo *model = modelById(id.trimmed());
    if (model == nullptr)
        return false;
    const QString wanted = primarySubtag(lang);
    if (wanted.isEmpty())
        return false;
    for (const QString &code : model->languages) {
        if (primarySubtag(code) == wanted)
            return true;
    }
    // Бывает, что WER для языка посчитан, а список языков неполный.
    for (auto it = model->wer.constBegin(); it != model->wer.constEnd(); ++it) {
        if (primarySubtag(it.key()) == wanted)
            return true;
    }
    return false;
}

double SttModels::werFor(const QString &id, const QString &lang) const
{
    const ModelInfo *model = modelById(id.trimmed());
    if (model == nullptr)
        return -1.0;
    const QString wanted = primarySubtag(lang);
    if (wanted.isEmpty())
        return -1.0;
    for (auto it = model->wer.constBegin(); it != model->wer.constEnd(); ++it) {
        if (primarySubtag(it.key()) == wanted)
            return it.value().toDouble();
    }
    return -1.0;
}

void SttModels::download(const QString &rawId, const QString &quant)
{
    const QString id = rawId.trimmed();
    const ModelInfo *model = modelById(id);
    if (model == nullptr) {
        emit downloadFinished(id, false, tr("модель не найдена в каталоге"));
        return;
    }
    const QString resolved = resolveQuant(*model, quant);
    if (resolved.isEmpty()) {
        emit downloadFinished(id, false, tr("нет файла в квантовании %1").arg(quant));
        return;
    }
    if (m_current.id == id) {
        emit downloadFinished(id, false, tr("загрузка уже идёт"));
        return;
    }
    for (const Job &job : m_queue) {
        if (job.id == id) {
            emit downloadFinished(id, false, tr("загрузка уже в очереди"));
            return;
        }
    }
    if (isInstalled(id, resolved)) {
        emit downloadFinished(id, true, QString());
        return;
    }
    if (!ensureDirectory()) {
        emit downloadFinished(id, false, tr("не удалось создать каталог: %1").arg(m_directory));
        return;
    }

    const qint64 size = model->files.value(resolved).size;
    Progress &progress = m_progress[id];
    progress = Progress{};
    progress.downloading = true;
    progress.queued = !m_queue.isEmpty() || m_active;
    progress.total = size;

    m_queue.append(Job{id, resolved});
    emit catalogChanged();
    if (!m_active)
        startNext();
}

void SttModels::startNext()
{
    while (!m_queue.isEmpty()) {
        const Job job = m_queue.takeFirst();
        const ModelInfo *model = modelById(job.id);
        if (model == nullptr || !model->files.contains(job.quant))
            continue;

        m_current = job;
        m_active = true;
        m_cancelRequested = false;
        m_received = 0;
        m_lastProgressMs = 0;
        const FileEntry entry = model->files.value(job.quant);
        m_expectedSha = entry.sha256;
        // Dev-проверка ветки «контрольная сумма не совпала» (--stt-models-test
        // с FLT_STT_MODELS_FAKE_SHA=<id>): ожидаемый хеш подменяется только в
        // памяти, каталог не меняется.
        if (qEnvironmentVariable("FLT_STT_MODELS_FAKE_SHA") == job.id)
            m_expectedSha = QString(64, QLatin1Char('0'));
        m_expectedSize = entry.size;
        m_targetPath =
            QDir(directory()).filePath(model->id + QLatin1Char('-') + job.quant
                                       + QStringLiteral(".gguf"));
        m_partPath = m_targetPath + QStringLiteral(".part");

        Progress &progress = m_progress[job.id];
        progress.downloading = true;
        progress.queued = false;
        progress.error.clear();
        progress.received = 0;
        progress.total = entry.size;

        startRequest(true);
        return;
    }
}

void SttModels::startRequest(bool allowResume)
{
    const QFileInfo partInfo(m_partPath);
    qint64 resumeFrom = allowResume && partInfo.isFile() ? partInfo.size() : 0;

    if (m_partFile != nullptr) {
        m_partFile->close();
        m_partFile->deleteLater();
        m_partFile = nullptr;
    }

    auto *file = new QFile(m_partPath);
    if (resumeFrom > 0) {
        // Докачка: хвост .part дописываем, хеш считаем по уже скачанному.
        if (!file->open(QIODevice::ReadWrite) || !file->seek(0)) {
            const QString error = tr("не удалось открыть файл: %1").arg(m_partPath);
            delete file;
            finishActive(false, error, true);
            return;
        }
        m_hash.reset();
        if (!m_hash.addData(file)) {
            file->close();
            delete file;
            finishActive(false, tr("не удалось прочитать частичный файл"), true);
            return;
        }
        if (!file->seek(file->size())) {
            file->close();
            delete file;
            finishActive(false, tr("не удалось продолжить загрузку"), true);
            return;
        }
    } else {
        if (!file->open(QIODevice::WriteOnly | QIODevice::Truncate)) {
            const QString error = tr("не удалось записать файл: %1").arg(m_partPath);
            delete file;
            finishActive(false, error, false);
            return;
        }
        m_hash.reset();
        resumeFrom = 0;
    }
    m_partFile = file;
    m_received = resumeFrom;
    m_rangeStart = resumeFrom;

    const ModelInfo *model = modelById(m_current.id);
    if (model == nullptr) {
        finishActive(false, tr("модель не найдена в каталоге"), true);
        return;
    }
    const FileEntry entry = model->files.value(m_current.quant);

    // HF отдаёт файл через 302 на CDN: Qt идёт по редиректам сам, заголовки
    // (включая Range) при этом сохраняются.
    const QUrl url(QStringLiteral("https://huggingface.co/%1/resolve/%2/%3")
                       .arg(model->repository, model->revision, entry.filename));
    QNetworkRequest request(url);
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                         QNetworkRequest::NoLessSafeRedirectPolicy);
    request.setHeader(QNetworkRequest::UserAgentHeader,
                      QStringLiteral("FlexiTranslate/0.1"));
    // Идёт загрузка большого файла: таймаут — на простой, не на всю загрузку.
    request.setTransferTimeout(120000);
    if (resumeFrom > 0)
        request.setRawHeader("Range",
                             "bytes=" + QByteArray::number(resumeFrom) + "-");

    QNetworkReply *reply = m_nam->get(request);
    m_reply = reply;

    connect(reply, &QNetworkReply::readyRead, this, [this, reply]() {
        if (reply != m_reply || m_partFile == nullptr)
            return;
        const QByteArray chunk = reply->readAll();
        if (chunk.isEmpty())
            return;
        m_partFile->write(chunk);
        m_hash.addData(chunk);
        m_received += chunk.size();
        emitProgress(false);
    });

    connect(reply, &QNetworkReply::finished, this, [this, reply]() {
        if (reply != m_reply)
            return;
        m_reply = nullptr;

        const int status =
            reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QNetworkReply::NetworkError networkError = reply->error();
        const QString networkText = reply->errorString();
        const QByteArray tail = reply->readAll();
        reply->deleteLater();

        if (m_cancelRequested) {
            m_cancelRequested = false;
            finishActive(false, QString(), true);
            return;
        }
        if (m_partFile == nullptr) {
            finishActive(false, tr("загрузка прервана"), true);
            return;
        }

        // Сервер не поддержал Range (ответ 200 вместо 206) — начинаем заново.
        if (status == 200 && m_rangeStart > 0) {
            m_partFile->close();
            m_partFile->deleteLater();
            m_partFile = nullptr;
            QFile::remove(m_partPath);
            startRequest(false);
            return;
        }

        if (!tail.isEmpty()) {
            m_partFile->write(tail);
            m_hash.addData(tail);
            m_received += tail.size();
        }
        emitProgress(true);

        if (networkError != QNetworkReply::NoError && status == 0) {
            // Сеть: .part оставляем — следующая попытка допишет с места.
            finishActive(false, tr("сетевая ошибка: %1").arg(networkText), false);
            return;
        }
        if (status < 200 || status >= 300) {
            finishActive(false, tr("HTTP %1").arg(status), true);
            return;
        }

        m_partFile->flush();
        const qint64 finalSize = m_partFile->size();
        m_partFile->close();
        m_partFile->deleteLater();
        m_partFile = nullptr;

        if (m_expectedSize > 0 && finalSize != m_expectedSize) {
            finishActive(false,
                         tr("размер файла не совпал: %1 из %2 байт")
                             .arg(finalSize)
                             .arg(m_expectedSize),
                         true);
            return;
        }
        if (!m_expectedSha.isEmpty()) {
            const QString actual = QString::fromLatin1(m_hash.result().toHex());
            if (actual.compare(m_expectedSha, Qt::CaseInsensitive) != 0) {
                finishActive(false, tr("контрольная сумма не совпала"), true);
                return;
            }
        }

        // Замена: сначала убрать старый файл, чтобы rename не упал.
        if (QFile::exists(m_targetPath) && !QFile::remove(m_targetPath)) {
            finishActive(false, tr("не удалось заменить файл: %1").arg(m_targetPath), true);
            return;
        }
        if (!QFile::rename(m_partPath, m_targetPath)) {
            finishActive(false, tr("не удалось сохранить файл: %1").arg(m_targetPath), true);
            return;
        }
        finishActive(true, QString(), false);
    });

    emit catalogChanged();
}

void SttModels::emitProgress(bool force)
{
    if (m_current.id.isEmpty())
        return;
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    if (!force && now - m_lastProgressMs < 120)
        return;
    m_lastProgressMs = now;

    Progress &progress = m_progress[m_current.id];
    progress.received = m_received;
    progress.total = m_expectedSize;
    emit downloadProgress(m_current.id, m_received,
                          m_expectedSize > 0 ? m_expectedSize : m_received);
}

void SttModels::finishActive(bool ok, const QString &error, bool removePart)
{
    const QString id = m_current.id;

    if (m_reply != nullptr) {
        m_reply->disconnect(this);
        m_reply->abort();
        m_reply->deleteLater();
        m_reply = nullptr;
    }
    if (m_partFile != nullptr) {
        m_partFile->flush();
        m_partFile->close();
        m_partFile->deleteLater();
        m_partFile = nullptr;
    }
    if (removePart)
        QFile::remove(m_partPath);

    if (m_progress.contains(id)) {
        Progress &progress = m_progress[id];
        progress.downloading = false;
        progress.queued = false;
        progress.received = 0;
        progress.error = ok ? QString() : error;
    }

    m_active = false;
    m_current = Job{};
    m_expectedSha.clear();
    m_expectedSize = 0;
    m_received = 0;
    m_rangeStart = 0;
    m_partPath.clear();
    m_targetPath.clear();

    emit downloadFinished(id, ok, error);
    emit catalogChanged();
    startNext();
}

void SttModels::cancel(const QString &id)
{
    for (int i = 0; i < m_queue.size(); ++i) {
        if (m_queue.at(i).id != id)
            continue;
        m_queue.removeAt(i);
        m_progress.remove(id);
        emit downloadFinished(id, false, QString());
        emit catalogChanged();
        return;
    }

    if (!m_active || m_current.id != id || m_reply == nullptr)
        return;

    m_cancelRequested = true;
    m_reply->abort();
    // Если abort не дошёл до finished (ответ уже завершился) — убираем сами.
    if (m_cancelRequested && m_reply != nullptr) {
        m_cancelRequested = false;
        finishActive(false, QString(), true);
    }
}

bool SttModels::remove(const QString &rawId, const QString &quant)
{
    const QString id = rawId.trimmed();
    if (m_active && m_current.id == id)
        cancel(id);

    const QString path = pathFor(id, quant);
    if (path.isEmpty())
        return false;

    // Только свой каталог и только обычные файлы: симлинк не удаляем.
    const QFileInfo info(path);
    if (info.isSymLink())
        return false;
    const QString canonicalDir = QFileInfo(m_directory).canonicalFilePath();
    const QString canonicalPath = info.canonicalFilePath();
    if (!canonicalDir.isEmpty() && !canonicalPath.isEmpty()
        && !canonicalPath.startsWith(canonicalDir + QLatin1Char('/')))
        return false;

    bool ok = true;
    const bool existed = info.isFile();
    if (existed && !QFile::remove(path))
        ok = false;
    const QString partPath = path + QStringLiteral(".part");
    if (QFileInfo::exists(partPath) && !QFile::remove(partPath))
        ok = false;
    if (!existed && !QFileInfo::exists(partPath))
        return false;

    m_progress.remove(id);
    emit modelRemoved(id);
    emit catalogChanged();
    return ok;
}

qint64 SttModels::installedBytes() const
{
    const QDir dir(m_directory);
    if (!dir.exists())
        return 0;
    qint64 total = 0;
    const QStringList files = dir.entryList(QStringList{QStringLiteral("*.gguf")},
                                            QDir::Files | QDir::NoSymLinks, QDir::Name);
    for (const QString &file : files)
        total += QFileInfo(dir.filePath(file)).size();
    return total;
}

qint64 SttModels::freeBytes() const
{
    const QStorageInfo storage(m_directory);
    return storage.isValid() ? storage.bytesAvailable() : 0;
}

QString SttModels::formatNumber(double value, int digits) const
{
    return QLocale().toString(value, 'f', qBound(0, digits, 3));
}

QString SttModels::formatBytes(qint64 bytes) const
{
    // Десятичные единицы, как в макете и на Hugging Face (272 МБ, а не 259):
    // МБ до 1 ГБ, дальше — ГБ с одной цифрой после запятой в локали приложения.
    if (bytes <= 0)
        return tr("%1 МБ").arg(formatNumber(0, 0));
    constexpr double mb = 1000.0 * 1000.0;
    if (bytes >= 1000000000LL)
        return tr("%1 ГБ").arg(formatNumber(static_cast<double>(bytes) / (1000.0 * mb), 1));
    return tr("%1 МБ").arg(formatNumber(static_cast<double>(bytes) / mb, 0));
}
