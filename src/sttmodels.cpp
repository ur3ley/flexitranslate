// SPDX-License-Identifier: GPL-3.0-or-later
#include "sttmodels.h"

#include "configstore.h"
#include "languages.h"
#include "translator.h"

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
#include <QSet>
#include <QStandardPaths>
#include <QStorageInfo>
#include <QTimer>
#include <QUrl>

#include <algorithm>
#include <cmath>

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

// «—», «?» и «−» — типографика Handy: длинное тире, вопросительный знак для
// языка без замера, настоящий минус U+2212 в подгрейде (A−, а не A-).
const QString kNoGrade = QStringLiteral("\u2014");
const QString kNoMeasurement = QStringLiteral("?");
const QString kMinus = QStringLiteral("\u2212");

// Полоски скорости: сколько порогов обработки 30-секундной диктовки пройдено.
int speedLevelForWait(double wait)
{
    static const double cutoffs[] = {1.5, 3.0, 5.0, 10.0, 20.0};
    if (!(wait > 0.0))
        return 0;
    int level = 0;
    for (double cutoff : cutoffs) {
        if (wait < cutoff)
            ++level;
    }
    return level;
}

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
    const ModelInfo *model = modelById(id.trimmed());
    if (model == nullptr)
        return false;
    const QString resolved = resolveQuant(*model, quant);
    if (resolved.isEmpty())
        return false;
    const QFileInfo info(QDir(directory()).filePath(model->id + QLatin1Char('-') + resolved
                                                     + QStringLiteral(".gguf")));
    if (!info.isFile() || info.size() <= 0)
        return false;
    // Файл другого размера — недокачанный/битый: установленной не считаем,
    // чтобы «Скачать» заменил его заново.
    const qint64 expected = model->files.value(resolved).size;
    return expected <= 0 || info.size() == expected;
}

QString SttModels::gradeForWer(double wer)
{
    if (wer < 0)
        return kNoGrade;

    // Порт 1:1 из @handy-computer/models 0.2.3 (recommendations.js):
    // потолки A 5 %, B 10 %, C 20 %, D 30 %; подгрейд — шаг ∛2 от потолка.
    constexpr double step = 1.2599210498948732; // std::cbrt(2)
    if (wer >= 30.0)
        return QStringLiteral("F");
    if (wer >= 20.0)
        return QStringLiteral("D");

    struct Band {
        const char *letter;
        double ceiling;
    };
    static const Band bands[] = {{"A", 5.0}, {"B", 10.0}, {"C", 20.0}};
    for (const Band &band : bands) {
        if (wer >= band.ceiling)
            continue;
        const QString letter = QString::fromLatin1(band.letter);
        if (wer < band.ceiling / (step * step))
            return letter + QLatin1Char('+');
        if (wer < band.ceiling / step)
            return letter;
        return letter + kMinus;
    }
    return kNoGrade;
}

double SttModels::waitSecondsFor(const ModelInfo &model)
{
    // Как Handy: xrt = ускоренный прогон, иначе CPU; эталон — 30 с диктовки.
    double xrt = model.speedGpu;
    if (!(xrt > 0.0))
        xrt = model.speedCpu;
    if (!(xrt > 0.0))
        return 0.0;
    return 30.0 / xrt;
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
        const qint64 actualSize = info.isFile() ? info.size() : 0;
        // Файл на месте, но размер не как в каталоге — битый (прерванная
        // загрузка, обрезанный файл): показываем «повреждена», не «установлена».
        const bool corrupted = actualSize > 0 && file.size > 0 && actualSize != file.size;
        const bool installed = actualSize > 0 && !corrupted;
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
        bool machineDescription = false;
        const QString displayDescription =
            translatedDescription(model, translationTargetCode(), &machineDescription);
        item.insert(QStringLiteral("displayDescription"), displayDescription);
        item.insert(QStringLiteral("descriptionMachine"), machineDescription);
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
        item.insert(QStringLiteral("corrupted"), corrupted);
        item.insert(QStringLiteral("path"), installed ? path : QString());
        // Путь, куда файл должен лечь, — даже если он не установлен/битый:
        // по нему диалог находит имя модели для подзаголовка «Сейчас: …».
        item.insert(QStringLiteral("targetPath"), path);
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
        const double wait = waitSecondsFor(model);
        item.insert(QStringLiteral("waitSeconds"), wait);
        item.insert(QStringLiteral("speedLevel"), speedLevelForWait(wait));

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
    const ModelInfo *model = modelById(id.trimmed());
    if (model == nullptr)
        return kNoGrade;
    // Язык не поддерживается — «—»; поддерживается, но замера нет — «?».
    if (!supportsLanguage(id, lang))
        return kNoGrade;
    const double wer = werFor(id, lang);
    if (wer < 0)
        return kNoMeasurement;
    return gradeForWer(wer);
}

double SttModels::waitSeconds(const QString &id) const
{
    const ModelInfo *model = modelById(id.trimmed());
    return model != nullptr ? waitSecondsFor(*model) : 0.0;
}

int SttModels::speedLevel(const QString &id) const
{
    return speedLevelForWait(waitSeconds(id));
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

void SttModels::setTranslationContext(Translator *translator, ConfigStore *config)
{
    m_translator = translator;
    m_config = config;
    if (m_config == nullptr)
        return;
    // Старые записи (без языка в ключе) и тексты, которых больше нет в каталоге,
    // на старте вычищаем — кэш не растёт бесконечно.
    pruneTranslations();
    connect(m_config, &ConfigStore::changed, this, [this](const QString &key) {
        if (key == QLatin1String("sttModels.translations")) {
            m_translationsLoaded = false;
            return;
        }
        // Смена языка интерфейса меняет целевой язык: переводов для него нет.
        if (key == QLatin1String("ui.language")) {
            m_translationsLoaded = false;
            emit catalogChanged();
        }
    });
}

QVariantMap SttModels::translationsMap() const
{
    if (m_config == nullptr)
        return {};
    if (!m_translationsLoaded) {
        m_translationsCache = m_config->value(QStringLiteral("sttModels.translations"),
                                              QVariantMap{}).toMap();
        m_translationsLoaded = true;
    }
    return m_translationsCache;
}

QString SttModels::textHash(const QString &lang, const QString &text)
{
    // Язык входит в ключ: после смены языка интерфейса старые переводы не
    // подхватываются, а остаются в кэше под своим языком.
    const QByteArray data = (lang + QLatin1Char('\n') + text).toUtf8();
    return QString::fromLatin1(QCryptographicHash::hash(data, QCryptographicHash::Sha1).toHex());
}

void SttModels::saveTranslation(const QString &hash, const QString &text)
{
    if (m_config == nullptr)
        return;
    QVariantMap map = translationsMap();
    map.insert(hash, text);
    m_config->setValue(QStringLiteral("sttModels.translations"), map);
    m_translationsCache = map;
    m_translationsLoaded = true;
}

void SttModels::pruneTranslations()
{
    if (m_config == nullptr)
        return;
    QVariantMap cache = translationsMap();
    if (cache.isEmpty())
        return;
    loadCatalog();
    // Валидны только ключи для реальных английских описаний и языков из таблицы.
    QSet<QString> valid;
    const QVariantList languages = languageTable();
    for (const ModelInfo &model : m_models) {
        if (model.description.isEmpty())
            continue;
        for (const QVariant &language : languages) {
            const QString code =
                primarySubtag(language.toMap().value(QStringLiteral("code")).toString());
            valid.insert(textHash(code, model.description));
        }
    }
    bool dropped = false;
    for (auto it = cache.begin(); it != cache.end();) {
        if (valid.contains(it.key())) {
            ++it;
            continue;
        }
        it = cache.erase(it);
        dropped = true;
    }
    if (dropped)
        m_config->setValue(QStringLiteral("sttModels.translations"), cache);
    m_translationsCache = cache;
    m_translationsLoaded = true;
}

QString SttModels::translationTargetCode() const
{
    if (m_config == nullptr)
        return QStringLiteral("ru");
    QString code = m_config->value(QStringLiteral("ui.language"), QStringLiteral("system"))
                       .toString().trimmed().toLower();
    if (code.isEmpty() || code == QLatin1String("system")) {
        code = QLocale::system().uiLanguages().value(0)
                   .section(QLatin1Char('-'), 0, 0).toLower();
    }
    for (const QVariant &language : languageTable()) {
        const QString knownCode = language.toMap().value(QStringLiteral("code")).toString();
        if (primarySubtag(knownCode) == primarySubtag(code))
            return primarySubtag(knownCode);
    }
    return QStringLiteral("ru");
}

QString SttModels::translatedDescription(const ModelInfo &model, const QString &target,
                                         bool *machine) const
{
    if (machine != nullptr)
        *machine = false;
    // Описания в каталоге — английские (исходник Handy): для en показываем как есть
    // и русские ручные оверрайды не подмешиваем.
    if (primarySubtag(target) == QLatin1String("en"))
        return model.description;
    // Ручные оверрайды и предпереведённое из JSON — всегда первые.
    if (!model.descriptionRu.isEmpty())
        return model.descriptionRu;
    if (m_config != nullptr && !model.description.isEmpty()) {
        const QString key = textHash(target, model.description);
        const QString text = translationsMap().value(key).toString().trimmed();
        if (!text.isEmpty()) {
            if (machine != nullptr)
                *machine = true;
            return text;
        }
    }
    return model.description;
}

QString SttModels::translationTarget() const
{
    return translationTargetCode();
}

int SttModels::untranslatedCount() const
{
    loadCatalog();
    const bool hasCache = m_config != nullptr;
    if (!hasCache)
        return 0;
    const QString target = translationTargetCode();
    // Язык интерфейса совпадает с языком исходника — переводить нечего.
    if (primarySubtag(target) == QLatin1String("en"))
        return 0;
    const QVariantMap cache = translationsMap();
    int count = 0;
    for (const ModelInfo &model : m_models) {
        if (!model.descriptionRu.isEmpty() || model.description.trimmed().isEmpty())
            continue;
        if (!cache.value(textHash(target, model.description)).toString().trimmed().isEmpty())
            continue;
        ++count;
    }
    return count;
}

QString SttModels::sanitizeTranslation(const QString &raw, const QString &source)
{
    QString text = raw;
    text.replace(QLatin1Char('\r'), QLatin1Char(' '));
    text.replace(QLatin1Char('\n'), QLatin1Char(' '));
    text = text.simplified();
    static const QStringList prefixes = {
        QStringLiteral("Вот перевод:"), QStringLiteral("Перевод:"),
        QStringLiteral("Here is the translation:"), QStringLiteral("Translation:")};
    for (const QString &prefix : prefixes) {
        if (text.startsWith(prefix, Qt::CaseInsensitive)) {
            text = text.mid(prefix.size()).trimmed();
            break;
        }
    }
    static const QString quotes = QStringLiteral("\"'«»“”„‚");
    while (!text.isEmpty() && quotes.contains(text.front()))
        text.remove(0, 1);
    while (!text.isEmpty() && quotes.contains(text.back()))
        text.chop(1);
    text = text.trimmed();
    if (text.isEmpty())
        return QString();
    // Ответ, совпавший с исходником, не считаем переводом.
    if (text.compare(source.trimmed(), Qt::CaseInsensitive) == 0)
        return QString();
    return text;
}

void SttModels::translateMissing(const QString &profileId)
{
    if (m_translating)
        return;

    const auto failSoon = [this](const QString &error) {
        QTimer::singleShot(0, this, [this, error]() {
            emit translateFinished(false, 0, 0, error);
        });
    };
    if (m_translator == nullptr || m_config == nullptr) {
        failSoon(tr("перевод недоступен"));
        return;
    }

    const QVariantList profiles =
        m_config->value(QStringLiteral("text.profiles"), QVariantList{}).toList();
    QVariantMap profile;
    if (!profileId.isEmpty()) {
        for (const QVariant &value : profiles) {
            const QVariantMap map = value.toMap();
            if (map.value(QStringLiteral("id")).toString() == profileId) {
                profile = map;
                break;
            }
        }
    }
    if (profile.isEmpty()) {
        const QString activeId =
            m_config->value(QStringLiteral("text.activeId"), QString()).toString();
        for (const QVariant &value : profiles) {
            const QVariantMap map = value.toMap();
            if (map.value(QStringLiteral("id")).toString() == activeId) {
                profile = map;
                break;
            }
        }
    }
    if (profile.isEmpty() && !profiles.isEmpty())
        profile = profiles.constFirst().toMap();
    if (profile.isEmpty()) {
        failSoon(tr("нет профиля перевода"));
        return;
    }

    const QString providerId = profile.value(QStringLiteral("providerId")).toString();
    QVariantMap provider;
    const QVariantList providers =
        m_config->value(QStringLiteral("providers.profiles"), QVariantList{}).toList();
    for (const QVariant &value : providers) {
        const QVariantMap map = value.toMap();
        if (map.value(QStringLiteral("id")).toString() == providerId) {
            provider = map;
            break;
        }
    }
    if (provider.isEmpty()) {
        failSoon(tr("провайдер не найден: %1").arg(providerId));
        return;
    }

    m_trProviderId = providerId;
    m_trType = provider.value(QStringLiteral("type")).toString();
    m_trUrl = provider.value(QStringLiteral("url")).toString().trimmed();
    m_trModel = profile.value(QStringLiteral("model")).toString().trimmed();
    if (m_trModel.isEmpty())
        m_trModel = provider.value(QStringLiteral("model")).toString().trimmed();
    if (m_trUrl.isEmpty()) {
        failSoon(tr("URL провайдера не задан"));
        return;
    }
    m_trTarget = translationTargetCode();
    if (primarySubtag(m_trTarget) == QLatin1String("en")) {
        QTimer::singleShot(0, this, [this]() {
            emit translateFinished(true, 0, 0, tr("описания уже на английском"));
        });
        return;
    }
    m_trTimeout = qBound(1, profile.value(QStringLiteral("timeout"), 120).toInt(), 3600);
    m_trDisableReasoning = profile.value(QStringLiteral("disableReasoning"), true).toBool();

    loadCatalog();
    m_translationQueue.clear();
    const QVariantMap cache = translationsMap();
    for (const ModelInfo &model : m_models) {
        // Ручной перевод из JSON не перезаписываем.
        if (!model.descriptionRu.isEmpty() || model.description.trimmed().isEmpty())
            continue;
        const QString hash = textHash(m_trTarget, model.description);
        if (!cache.value(hash).toString().trimmed().isEmpty())
            continue;
        m_translationQueue.append(TranslationJob{model.id, model.description, hash});
    }
    m_translationTotal = m_translationQueue.size();
    m_translationDone = 0;
    m_translationTranslated = 0;
    m_translationFailed = 0;
    m_translationError.clear();
    if (m_translationTotal == 0) {
        QTimer::singleShot(0, this, [this]() { emit translateFinished(true, 0, 0, QString()); });
        return;
    }

    m_translating = true;
    connect(m_translator, &Translator::finished, this, &SttModels::onTranslationReply,
            Qt::UniqueConnection);
    emit translateProgress(0, m_translationTotal);
    startNextTranslation();
}

void SttModels::startNextTranslation()
{
    if (!m_translating)
        return;
    if (m_translationQueue.isEmpty()) {
        pruneTranslations();
        finishTranslation(true, QString());
        return;
    }
    m_translationCurrent = m_translationQueue.takeFirst();

    QString languageName = QStringLiteral("русский");
    if (m_trTarget != QLatin1String("ru")) {
        for (const QVariant &language : languageTable()) {
            const QVariantMap map = language.toMap();
            if (primarySubtag(map.value(QStringLiteral("code")).toString()) == m_trTarget) {
                languageName = map.value(QStringLiteral("name")).toString();
                break;
            }
        }
    }
    const QString prompt = QStringLiteral(
        "Переведи описание модели на %1. Ответь только переводом, одной строкой, "
        "без пояснений и кавычек.\n\n%2").arg(languageName, m_translationCurrent.description);

    m_translationRequestId = m_translator->translate(
        m_trProviderId, m_trType, m_trUrl, m_trModel, prompt,
        m_translationCurrent.description, m_trTarget, m_trDisableReasoning,
        m_trTimeout, 0.0, QString());
}

void SttModels::onTranslationReply(const QString &id, bool ok, const QString &text,
                                   const QString &error)
{
    if (!m_translating || id != m_translationRequestId)
        return;
    m_translationRequestId.clear();

    bool accepted = false;
    if (ok) {
        const QString clean = sanitizeTranslation(text, m_translationCurrent.description);
        if (!clean.isEmpty()) {
            saveTranslation(m_translationCurrent.hash, clean);
            ++m_translationTranslated;
            accepted = true;
        } else {
            qWarning("SttModels: пустой перевод для %s", qPrintable(m_translationCurrent.id));
        }
    } else {
        qWarning("SttModels: перевод %s: %s", qPrintable(m_translationCurrent.id),
                 qPrintable(error));
    }
    if (!accepted)
        ++m_translationFailed;
    ++m_translationDone;
    emit translateProgress(m_translationDone, m_translationTotal);
    startNextTranslation();
}

void SttModels::finishTranslation(bool ok, const QString &error)
{
    m_translating = false;
    m_translationRequestId.clear();
    m_translationQueue.clear();
    m_translationError = error;
    pruneTranslations();
    emit translateFinished(ok, m_translationTranslated, m_translationFailed, error);
    emit catalogChanged();
}

void SttModels::cancelTranslation()
{
    if (!m_translating)
        return;
    if (m_translator != nullptr && !m_translationRequestId.isEmpty())
        m_translator->abort(m_translationRequestId);
    m_translationRequestId.clear();
    finishTranslation(false, tr("перевод отменён"));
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
    // Порт formatModelSize из Handy (src/lib/utils/format.ts): sizeMb — целое,
    // усечение bytes / (1024*1024) (в бэкенде u64, без округления). До 1 ГиБ —
    // МБ (до 100 — один знак, дальше целые), от 1 ГиБ — ГБ с одним знаком
    // (от 10 ГиБ — без знаков). Подписи «МБ»/«ГБ» локализуются (в en — MB/GB).
    if (bytes <= 0)
        return kNoGrade; // «—»: размер неизвестен
    constexpr qint64 mib = 1024LL * 1024;
    const qint64 mb = bytes / mib;
    if (mb >= 1024) {
        const double gb = static_cast<double>(mb) / 1024.0;
        const int digits = gb >= 10.0 ? 0 : 1;
        return tr("%1 ГБ").arg(formatNumber(gb, digits));
    }
    const int digits = mb >= 100 ? 0 : 1;
    return tr("%1 МБ").arg(formatNumber(static_cast<double>(mb), digits));
}
