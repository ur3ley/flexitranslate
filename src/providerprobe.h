// SPDX-License-Identifier: GPL-3.0-or-later
// Проверка доступности провайдеров для окна настроек (QML-синглтон Providers).
// Сетевые типы опрашиваются короткими GET-запросами, локальные (TTS/STT) —
// поиском исполняемого файла в PATH; qt-tts — по списку движков Qt Speech.
// Результат приходит сигналом finished();
// повторный probe для того же id отменяет предыдущий запрос.
// API-ключ проверка берёт из keyring самостоятельно (Secrets), из QML он не приходит.
#pragma once

#include <QHash>
#include <QMetaObject>
#include <QObject>
#include <QString>
#include <QStringList>

class QNetworkAccessManager;
class QNetworkReply;
class Secrets;

// Языки tesseract из каталога tessdata: используется и синглтоном Providers
// (список языков в настройках), и миграцией ConfigStore (язык по умолчанию),
// чтобы поиск каталогов не дублировался.
namespace TesseractData {

// Коды языков (имя *.traineddata без расширения, кроме osd) из первого
// найденного каталога: preferredDir (если задан и непуст), каталог приложения
// (<GenericData>/flexitranslate/tessdata), TESSDATA_PREFIX,
// ~/.local/share/tessdata, /usr/share/tessdata,
// /usr/share/tesseract-ocr/<версия>/tessdata. Пусто — данных нет.
// includeSystem = false — только preferredDir и каталог приложения (без
// TESSDATA_PREFIX, ~/.local/share/tessdata и системных).
QStringList languages(const QString &exePath = QString(),
                      const QString &preferredDir = QString(),
                      bool includeSystem = true);

// «rus+eng», если есть оба языка; иначе первый код; пусто — ничего нет.
QString preferredLanguage(const QString &exePath = QString());

// Каталог данных приложения (<GenericData>/flexitranslate/tessdata).
QString appDir();

// Каталог, где есть ВСЕ <lang>.traineddata: preferredDir → каталог приложения
// → остальные корни (includeSystem=false — только первые два). Пусто — ни
// один не подходит (tesseract ищет сам).
QString dataDir(const QString &exePath, const QStringList &langs,
                const QString &preferredDir = QString(), bool includeSystem = true);

} // namespace TesseractData

class ProviderProbe : public QObject
{
    Q_OBJECT

public:
    explicit ProviderProbe(Secrets *secrets, QObject *parent = nullptr);
    ~ProviderProbe() override;

    // id — ключ профиля в QML-мапе статусов; timeoutSec зажимается в 2..10 с.
    // targetCode — целевой язык профиля: Lingva проверяется на реальной паре
    // языков, иначе проверка врёт (B-04). Пусто — «en».
    // Ключ для Authorization: Bearer (?api_key= у LibreTranslate) берётся из
    // Secrets по id профиля.
    Q_INVOKABLE void probe(const QString &id, const QString &type, const QString &url,
                           const QString &path, int timeoutSec = 5,
                           const QString &targetCode = QString(),
                           const QString &model = QString());
    Q_INVOKABLE void abort(const QString &id);
    Q_INVOKABLE void clear();

    // Языки из tessdata (без osd) для чипов «Языки документа» в профиле OCR.
    // exePath — путь к tesseract из профиля провайдера (может быть пустым),
    // preferredDir — каталог tessdata профиля (пусто — автоопределение).
    Q_INVOKABLE QStringList tessdataLanguages(const QString &exePath = QString(),
                                              const QString &preferredDir = QString(),
                                              bool includeSystem = true) const;

signals:
    void started(const QString &id);
    // items — модели (ИИ), коды языков (перевод) или найденный путь (TTS/STT).
    void finished(const QString &id, bool online, const QStringList &items, const QString &error);
    // Проверять нечего: профиль есть, но не настроен (локальный STT без файла
    // модели). note — короткое пояснение для тултипа («модель не выбрана»).
    void idle(const QString &id, const QString &note);

private:
    void dropReply(const QString &id);
    void cancelKeyWait(const QString &id);
    void sendRequest(const QString &id, const QString &type, const QString &endpoint,
                     const QString &apiKey, int timeoutSec, int generation);
    QString resolveExecutable(const QString &name) const;

    Secrets *m_secrets = nullptr;
    QNetworkAccessManager *m_nam = nullptr;
    QHash<QString, QNetworkReply *> m_replies;
    // Ожидание ключа из keyring: id → соединение с Secrets::loaded.
    QHash<QString, QMetaObject::Connection> m_keyWaiters;
    // Поколение запроса: ответы отменённых/устаревших проверок игнорируются.
    QHash<QString, int> m_generation;
};
