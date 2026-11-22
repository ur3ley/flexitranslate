// SPDX-License-Identifier: GPL-3.0-or-later
#include "providerprobe.h"

#include "aimodel.h"
#include "secrets.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QStandardPaths>
#include <QTextToSpeech>
#include <QTimer>
#include <QUrl>
#include <QUrlQuery>

#include <utility>

namespace {

// Хвостовой «/» мешает склейке с путём endpoint'а; пустой url — ошибка.
QString normalizeUrl(const QString &url)
{
    QString u = url.trimmed();
    while (u.endsWith(QLatin1Char('/')))
        u.chop(1);
    return u;
}

// Типы, у которых проверяется не сеть, а исполняемый файл.
bool isExecutableType(const QString &type)
{
    return type == QLatin1String("piper") || type == QLatin1String("edge-tts")
        || type == QLatin1String("whispercpp") || type == QLatin1String("handy")
        || type == QLatin1String("tesseract");
}

QString defaultExecutable(const QString &type)
{
    if (type == QLatin1String("piper"))
        return QStringLiteral("piper");
    if (type == QLatin1String("edge-tts"))
        return QStringLiteral("edge-tts");
    if (type == QLatin1String("whispercpp"))
        return QStringLiteral("whisper-cli");
    if (type == QLatin1String("handy"))
        return QStringLiteral("handy");
    if (type == QLatin1String("tesseract"))
        return QStringLiteral("tesseract");
    return QString();
}

// Данные Tesseract, скачанные приложением:
// <GenericDataLocation>/flexitranslate/tessdata (как ConfigStore::makeDbPath).
QString appTessdataDir()
{
    return QDir(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation))
        .filePath(QStringLiteral("flexitranslate/tessdata"));
}

// Коды языков каталога: имена *.traineddata без расширения, без osd.
QStringList languageCodes(const QString &root)
{
    const QDir dir(root);
    if (!dir.exists())
        return {};
    const QStringList files =
        dir.entryList(QStringList{QStringLiteral("*.traineddata")}, QDir::Files, QDir::Name);
    const QString suffix = QStringLiteral(".traineddata");
    QStringList codes;
    for (const QString &file : files) {
        const QString code = file.left(file.size() - suffix.size());
        // osd — данные ориентации/скрипта, а не язык распознавания.
        if (!code.isEmpty() && code != QLatin1String("osd"))
            codes << code;
    }
    if (!codes.isEmpty()) {
        codes.sort();
        codes.removeDuplicates();
    }
    return codes;
}

// Каталоги tessdata в порядке приоритета: tesseract берёт данные из одного,
// поэтому и мы возвращаем языки первого каталога, где они есть. Первым —
// данные приложения (скачанные из UI), чтобы не требовать системной установки.
QStringList tessdataRoots(const QString &exePath)
{
    QStringList roots;
    roots << appTessdataDir();
    const QString env = qEnvironmentVariable("TESSDATA_PREFIX").trimmed();
    if (!env.isEmpty()) {
        // TESSDATA_PREFIX — либо сам каталог с данными, либо его родитель.
        const QDir dir(env);
        roots << (dir.exists(QStringLiteral("tessdata")) ? dir.filePath(QStringLiteral("tessdata"))
                                                         : env);
    }
    roots << QDir::home().filePath(QStringLiteral(".local/share/tessdata"));
    roots << QStringLiteral("/usr/share/tessdata");
    // Дистрибутивы кладут данные в /usr/share/tesseract-ocr/<версия>/tessdata.
    const QDir share(QStringLiteral("/usr/share/tesseract-ocr"));
    const QStringList versions = share.entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    for (const QString &version : versions)
        roots << share.filePath(version + QStringLiteral("/tessdata"));
    // Рядом с указанным бинарём: <prefix>/bin/tesseract → <prefix>/share/tessdata.
    const QString trimmed = exePath.trimmed();
    if (!trimmed.isEmpty()) {
        const QFileInfo info(trimmed);
        if (info.isAbsolute() && info.isFile()) {
            QDir binDir = info.absoluteDir();
            if (binDir.cdUp())
                roots << binDir.filePath(QStringLiteral("share/tessdata"));
        }
    }
    roots.removeDuplicates();
    return roots;
}

// Разбирает тело ответа в список имён. Возвращает false только на явно
// неверной структуре; пустой список — это «онлайн, но ничего не нашлось».
bool parseItems(const QString &type, const QJsonDocument &doc, QStringList *items,
                QString *error)
{
    if (type == QLatin1String("ollama")) {
        const QJsonArray models = doc.object().value(QLatin1String("models")).toArray();
        for (const auto &value : models) {
            const QJsonObject object = value.toObject();
            QString name = object.value(QLatin1String("name")).toString();
            if (name.isEmpty())
                name = object.value(QLatin1String("model")).toString();
            if (!name.isEmpty())
                items->append(name);
        }
        return true;
    }

    if (type == QLatin1String("fastflowlm") || type == QLatin1String("lmstudio")
        || type == QLatin1String("openai")) {
        const QJsonArray data = doc.object().value(QLatin1String("data")).toArray();
        for (const auto &value : data) {
            const QString id = value.toObject().value(QLatin1String("id")).toString();
            // Gemini отдаёт «models/gemini-2.5-flash» — в UI и в запросе нужен
            // короткий id, иначе chat/completions отвечает 404.
            const QString name = aiModelName(id);
            if (!name.isEmpty())
                items->append(name);
        }
        return true;
    }

    if (type == QLatin1String("gemini")) {
        // Нативный каталог: {"models":[{"name":"models/gemini-2.5-flash",
        // "supportedGenerationMethods":["generateContent",…]}]}.
        const QJsonArray models = doc.object().value(QLatin1String("models")).toArray();
        for (const auto &value : models) {
            const QJsonObject object = value.toObject();
            bool generates = false;
            for (const auto &method :
                 object.value(QLatin1String("supportedGenerationMethods")).toArray()) {
                if (method.toString() == QLatin1String("generateContent")) {
                    generates = true;
                    break;
                }
            }
            if (!generates)
                continue;
            const QString name = aiModelName(object.value(QLatin1String("name")).toString());
            if (!name.isEmpty())
                items->append(name);
        }
        return true;
    }

    if (type == QLatin1String("libretranslate")) {
        if (!doc.isArray()) {
            *error = QCoreApplication::translate("ProviderProbe", "ожидался список языков");
            return false;
        }
        for (const auto &value : doc.array()) {
            const QJsonObject object = value.toObject();
            QString code = object.value(QLatin1String("code")).toString();
            if (code.isEmpty())
                code = object.value(QLatin1String("name")).toString();
            if (!code.isEmpty())
                items->append(code);
        }
        return true;
    }

    if (type == QLatin1String("lingva")) {
        // Достаточно валидного JSON: сам факт ответа = сервис жив.
        if (!doc.isObject() && !doc.isArray()) {
            *error = QCoreApplication::translate("ProviderProbe", "некорректный ответ");
            return false;
        }
        return true;
    }

    // custom и всё неизвестное: любой успешный HTTP-ответ считается признаком жизни.
    return true;
}

} // namespace

QStringList TesseractData::languages(const QString &exePath, const QString &preferredDir,
                                     bool includeSystem)
{
    // Список объединяем по всем каталогам: приложение может докачать язык в
    // свой каталог, и системные языки при этом не должны исчезать из UI.
    // Совместимость при распознавании обеспечивает dataDir() (симлинки).
    // includeSystem=false — только каталог профиля и каталог приложения.
    QStringList roots;
    const QString preferred = preferredDir.trimmed();
    if (!preferred.isEmpty())
        roots << preferred;
    roots << appTessdataDir();
    if (includeSystem) {
        for (const QString &root : tessdataRoots(exePath)) {
            if (!roots.contains(root))
                roots << root;
        }
    }

    QStringList codes;
    for (const QString &root : roots) {
        const QStringList found = languageCodes(root);
        for (const QString &code : found) {
            if (!codes.contains(code))
                codes << code;
        }
    }
    codes.sort();
    codes.removeDuplicates();
    return codes;
}

QString TesseractData::appDir()
{
    return appTessdataDir();
}

QString TesseractData::dataDir(const QString &exePath, const QStringList &langs,
                              const QString &preferredDir, bool includeSystem)
{
    QStringList languages;
    for (const QString &lang : langs) {
        const QString code = lang.trimmed();
        // Код идёт в имя файла — «/» и «..» здесь недопустимы.
        if (code.isEmpty() || code.contains(QLatin1Char('/'))
            || code.contains(QStringLiteral("..")))
            continue;
        languages << code;
    }
    if (languages.isEmpty())
        return QString();

    QStringList roots;
    const QString preferred = preferredDir.trimmed();
    if (!preferred.isEmpty())
        roots << preferred;
    roots << appTessdataDir();
    if (includeSystem) {
        for (const QString &root : tessdataRoots(exePath)) {
            if (!roots.contains(root))
                roots << root;
        }
    }

    // tesseract читает все -l языки из одного каталога: нужен каталог,
    // где есть ВСЕ файлы, иначе «language not found».
    for (const QString &root : roots) {
        const QDir dir(root);
        if (!dir.exists())
            continue;
        bool complete = true;
        for (const QString &code : languages) {
            if (!dir.exists(code + QStringLiteral(".traineddata"))) {
                complete = false;
                break;
            }
        }
        if (complete)
            return root;
    }

    // Ни один каталог не содержит все языки (например, rus+eng системные, а
    // deu скачан приложением): собираем набор в каталоге приложения
    // симлинками, чтобы tesseract получил один --tessdata-dir.
    const QString merged = appTessdataDir();
    if (!QDir().mkpath(merged))
        return QString();
    for (const QString &code : languages) {
        const QString target = QDir(merged).filePath(code + QStringLiteral(".traineddata"));
        if (QFileInfo::exists(target))
            continue;
        QString source;
        for (const QString &root : roots) {
            if (root == merged)
                continue;
            const QString candidate = QDir(root).filePath(code + QStringLiteral(".traineddata"));
            if (QFileInfo::exists(candidate)) {
                source = candidate;
                break;
            }
        }
        if (source.isEmpty())
            return QString();
        // Битая ссылка от прошлой попытки мешает создать новую.
        if (QFileInfo(target).isSymLink())
            QFile::remove(target);
        if (!QFile::link(source, target))
            return QString();
    }
    return merged;
}

QString TesseractData::preferredLanguage(const QString &exePath)
{
    const QStringList codes = languages(exePath);
    // Русский документ чаще всего содержит и латиницу (термины, адреса).
    if (codes.contains(QStringLiteral("rus")) && codes.contains(QStringLiteral("eng")))
        return QStringLiteral("rus+eng");
    return codes.isEmpty() ? QString() : codes.constFirst();
}

ProviderProbe::ProviderProbe(Secrets *secrets, QObject *parent)
    : QObject(parent)
    , m_secrets(secrets)
    , m_nam(new QNetworkAccessManager(this))
{
}

ProviderProbe::~ProviderProbe()
{
    const auto replies = m_replies;
    for (QNetworkReply *reply : replies) {
        reply->disconnect(this);
        reply->abort();
        reply->deleteLater();
    }
    for (auto it = m_keyWaiters.constBegin(); it != m_keyWaiters.constEnd(); ++it)
        disconnect(it.value());
}

void ProviderProbe::cancelKeyWait(const QString &id)
{
    const auto it = m_keyWaiters.constFind(id);
    if (it == m_keyWaiters.constEnd())
        return;
    disconnect(it.value());
    m_keyWaiters.erase(it);
}

void ProviderProbe::dropReply(const QString &id)
{
    cancelKeyWait(id);
    if (QNetworkReply *reply = m_replies.take(id)) {
        reply->disconnect(this);
        reply->abort();
        reply->deleteLater();
    }
}

QString ProviderProbe::resolveExecutable(const QString &name) const
{
    const QString trimmed = name.trimmed();
    if (trimmed.isEmpty())
        return QString();
    const QFileInfo info(trimmed);
    if (info.isAbsolute())
        return (info.isFile() && info.isExecutable()) ? info.absoluteFilePath() : QString();
    return QStandardPaths::findExecutable(trimmed);
}

void ProviderProbe::probe(const QString &id, const QString &type, const QString &url,
                          const QString &path, int timeoutSec, const QString &targetCode,
                          const QString &model)
{
    if (id.isEmpty())
        return;

    // новый probe отменяет старый; старое поколение больше не долетит до QML
    const int generation = ++m_generation[id];
    dropReply(id);
    emit started(id);

    // Qt Speech — не бинарь и не сеть: наличие движков проверяет сам Qt.
    if (type == QLatin1String("qt-tts")) {
        QTimer::singleShot(0, this, [this, id, generation]() {
            if (m_generation.value(id) != generation)
                return;
            const QStringList engines = QTextToSpeech::availableEngines();
            if (engines.isEmpty())
                emit finished(id, false, {},
                              QCoreApplication::translate(
                                  "ProviderProbe",
                                  "Движки Qt Speech не найдены (установите speech-dispatcher или flite)"));
            else
                emit finished(id, true, engines, QString());
        });
        return;
    }

    // Локальный STT-движок: ни сеть, ни бинарь — проверяется файл модели
    // (.gguf), путь к которому живёт в поле model профиля. Модель не выбрана —
    // это не ошибка проверки: профиль просто не настроен (сигнал idle, серая
    // точка и подсказка «модель не выбрана»).
    if (type == QLatin1String("transcribecpp")) {
        const QString modelPath = model.trimmed();
        QTimer::singleShot(0, this, [this, id, generation, modelPath]() {
            if (m_generation.value(id) != generation)
                return;
            if (modelPath.isEmpty()) {
                emit idle(id, QCoreApplication::translate("ProviderProbe", "модель не выбрана"));
                return;
            }
            const QFileInfo info(modelPath);
            if (!info.isFile() || !info.isReadable()) {
                emit finished(id, false, {},
                              QCoreApplication::translate(
                                  "ProviderProbe", "файл модели не найден: %1").arg(modelPath));
                return;
            }
            emit finished(id, true, QStringList{info.absoluteFilePath()}, QString());
        });
        return;
    }

    if (isExecutableType(type)) {
        const QString requested = path.trimmed().isEmpty() ? defaultExecutable(type)
                                                           : path.trimmed();
        const QString found = resolveExecutable(requested);
        // Ответ асинхронный: QML успевает отрисовать «Проверка…».
        QTimer::singleShot(0, this, [this, id, generation, requested, found]() {
            if (m_generation.value(id) != generation)
                return;
            if (found.isEmpty())
                emit finished(id, false, {},
                                  QCoreApplication::translate("ProviderProbe",
                                                              "команда не найдена: %1").arg(requested));
            else
                emit finished(id, true, QStringList{found}, QString());
        });
        return;
    }

    const QString base = normalizeUrl(url);
    if (base.isEmpty()) {
        QTimer::singleShot(0, this, [this, id, generation]() {
            if (m_generation.value(id) != generation)
                return;
            emit finished(id, false, {},
                           QCoreApplication::translate("ProviderProbe", "URL не задан"));
        });
        return;
    }

    QString endpoint = base;
    if (type == QLatin1String("ollama")) {
        endpoint = base.endsWith(QLatin1String("/api"), Qt::CaseInsensitive)
                       ? base + QStringLiteral("/tags")
                       : base + QStringLiteral("/api/tags");
    } else if (type == QLatin1String("fastflowlm") || type == QLatin1String("lmstudio")
               || type == QLatin1String("openai")) {
        // Пользователи часто копируют базовый URL вместе с версией
        // (https://api.deepseek.com/v1) — второй /v1 дал бы 404.
        endpoint = base.endsWith(QLatin1String("/v1"), Qt::CaseInsensitive)
                       ? base + QStringLiteral("/models")
                       : base + QStringLiteral("/v1/models");
    } else if (type == QLatin1String("gemini")) {
        // Нативный каталог: только он отдаёт supportedGenerationMethods, по
        // которому отсеиваются tts/embedding/image-модели (их большинство).
        endpoint = geminiRoot(base) + QStringLiteral("/v1beta/models?pageSize=1000");
    } else if (type == QLatin1String("libretranslate")) {
        QString root = base;
        if (root.endsWith(QLatin1String("/translate"), Qt::CaseInsensitive))
            root.chop(10);
        endpoint = root + QStringLiteral("/languages");
    } else if (type == QLatin1String("lingva")) {
        QString root = base;
        if (root.endsWith(QLatin1String("/api"), Qt::CaseInsensitive))
            root.chop(4);
        // Направление берём из профиля: Lingva отвечает 400 на неизвестную
        // пару, а зашитая en→ru давала зелёную точку при нерабочем языке.
        QString target = targetCode.trimmed().toLower();
        if (target.isEmpty())
            target = QStringLiteral("en");
        endpoint = root + QStringLiteral("/api/v1/auto/")
                   + QString::fromLatin1(QUrl::toPercentEncoding(target))
                   + QStringLiteral("/hello");
    }

    // Ключ живёт в keyring: из кэша сразу, иначе — асинхронная загрузка с
    // продолжением запроса по сигналу loaded. Устаревшие проверки отсекает
    // поколение запроса.
    if (!m_secrets || m_secrets->isLoaded(id)) {
        sendRequest(id, type, endpoint, m_secrets ? m_secrets->cached(id) : QString(),
                    timeoutSec, generation);
        return;
    }

    cancelKeyWait(id);
    const QMetaObject::Connection connection =
        connect(m_secrets, &Secrets::loaded, this,
                [this, id, type, endpoint, timeoutSec, generation](const QString &secretId, bool ok,
                                                                  const QString &error) {
                    if (secretId != id)
                        return;
                    cancelKeyWait(id);
                    if (m_generation.value(id) != generation)
                        return;
                    if (!ok) {
                        // Keyring недоступен — проверяем без ключа, не падаем.
                        qWarning("FlexiTranslate: ключ провайдера недоступен: %s", qPrintable(error));
                    }
                    sendRequest(id, type, endpoint,
                                ok ? m_secrets->cached(id) : QString(), timeoutSec, generation);
                });
    m_keyWaiters.insert(id, connection);
    m_secrets->load(id);
}

void ProviderProbe::sendRequest(const QString &id, const QString &type, const QString &endpoint,
                               const QString &apiKey, int timeoutSec, int generation)
{
    QNetworkRequest request{QUrl(endpoint)};
    // Ключ нужен облачным OpenAI-совместимым серверам и LibreTranslate
    // (у последнего он принимается параметром запроса, а не заголовком).
    const QString key = apiKey.trimmed();
    if (!key.isEmpty()) {
        if (type == QLatin1String("libretranslate")) {
            QUrl withKey(endpoint);
            QUrlQuery query(withKey);
            query.addQueryItem(QStringLiteral("api_key"), key);
            withKey.setQuery(query);
            request.setUrl(withKey);
        } else if (type == QLatin1String("gemini")) {
            // Нативный REST Gemini: ключ отдельным заголовком, не Bearer.
            request.setRawHeader("x-goog-api-key", key.toUtf8());
        } else if (type != QLatin1String("lingva")) {
            request.setRawHeader("Authorization", "Bearer " + key.toUtf8());
        }
    }
    // Проверка не должна ждать рабочего таймаута профиля: 2..10 секунд хватает.
    request.setTransferTimeout(qBound(2, timeoutSec, 10) * 1000);
    request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("FlexiTranslate/0.1"));

    QNetworkReply *reply = m_nam->get(request);
    m_replies.insert(id, reply);

    connect(reply, &QNetworkReply::finished, this, [this, reply, id, type, generation]() {
        if (m_replies.value(id) == reply)
            m_replies.remove(id);

        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QNetworkReply::NetworkError networkError = reply->error();
        const QString networkText = reply->errorString();
        const QByteArray body = reply->readAll();
        reply->deleteLater();

        if (m_generation.value(id) != generation)
            return;

        // Нет HTTP-ответа вообще — сеть/соединение. Ошибка при наличии кода
        // (4xx/5xx) решается ниже, чтобы текст был «HTTP 401», а не «Unknown error».
        if (networkError != QNetworkReply::NoError && status == 0) {
            emit finished(id, false, {}, networkText);
            return;
        }
        if (status < 200 || status >= 300) {
            emit finished(id, false, {},
                           QCoreApplication::translate("ProviderProbe", "HTTP %1").arg(status));
            return;
        }

        if (type == QLatin1String("custom")) {
            emit finished(id, true, {}, QString());
            return;
        }

        QJsonParseError parseError{};
        const QJsonDocument doc = QJsonDocument::fromJson(body, &parseError);
        if (parseError.error != QJsonParseError::NoError) {
            emit finished(id, false, {},
                          QCoreApplication::translate("ProviderProbe", "некорректный ответ: %1")
                              .arg(parseError.errorString()));
            return;
        }

        QStringList items;
        QString error;
        if (!parseItems(type, doc, &items, &error)) {
            emit finished(id, false, {}, error);
            return;
        }
        emit finished(id, true, items, QString());
    });
}

void ProviderProbe::abort(const QString &id)
{
    ++m_generation[id];
    dropReply(id);
}

void ProviderProbe::clear()
{
    const auto ids = m_replies.keys();
    for (const QString &id : ids) {
        ++m_generation[id];
        dropReply(id);
    }
    const auto waiting = m_keyWaiters.keys();
    for (const QString &id : waiting) {
        ++m_generation[id];
        cancelKeyWait(id);
    }
    m_generation.clear();
}

QStringList ProviderProbe::tessdataLanguages(const QString &exePath,
                                             const QString &preferredDir,
                                             bool includeSystem) const
{
    return TesseractData::languages(exePath, preferredDir, includeSystem);
}
