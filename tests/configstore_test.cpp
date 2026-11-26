// SPDX-License-Identifier: GPL-3.0-or-later
// Регрессионные тесты ConfigStore: защита профилей перевода от потери.
// Инцидент: у пользователя пропали два текстовых профиля, а миграция при
// пустом списке молча записала дефолтный «Перевод». Здесь проверяется, что
//  * нечитаемое (битый JSON / SQL) значение миграция не перезаписывает;
//  * setProfiles отказывает пустому списку поверх непустого и кладёт снимок
//    в <key>.prev;
//  * пустой список восстанавливается из <key>.prev.
// База — своя (QTemporaryDir + XDG_DATA_HOME), пользовательская не трогается.

#include "configstore.h"
#include "providerprobe.h"

#include <QFile>
#include <QPointF>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QScopedPointer>
#include <QSqlDatabase>
#include <QSqlError>
#include <QSqlQuery>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QVariantList>
#include <QVariantMap>
#include <QtTest>

#include <memory>

// ConfigStore использует из providerprobe только TesseractData::preferredLanguage
// (дефолтные языки документа). Тестовый бинарь не линкует providerprobe.cpp
// (сеть/TTS/secrets) — подставляем константу: в тестах языки не проверяются.
namespace TesseractData {
QString preferredLanguage(const QString &)
{
    return QStringLiteral("eng");
}
} // namespace TesseractData

class ConfigProfilesTest : public QObject
{
    Q_OBJECT

private slots:
    void initTestCase();
    void init();
    void cleanup();

    void migrationKeepsUnreadableTextProfiles();
    void migrationCreatesDefaultWhenKeyMissing();
    void setProfilesRefusesEmptyOverNonEmpty();
    void setProfilesSavesPrevSnapshot();
    void setProfilesRejectsInvalidList();
    void restoreFromPrevWhenListEmpty();
    void restoreIgnoresBrokenPrev();
    void qmlArrayIsSerializedAsArrayNotAsNull();
    void nonSerializableValueDoesNotOverwriteStoredValue();

private:
    static QVariantMap profile(const QString &id);
    static QStringList ids(const QVariantList &list);
    void putRaw(const QString &key, const QByteArray &raw);
    QByteArray rawValue(const QString &key);

    std::unique_ptr<QTemporaryDir> m_dir;
    std::unique_ptr<ConfigStore> m_store;
    QString m_dbPath;
    int m_rawConnection = 0;
};

// Один каталог данных на весь прогон: XDG_DATA_HOME выставляется до первого
// ConfigStore, база между тестами удаляется (см. init()).
void ConfigProfilesTest::initTestCase()
{
    m_dir = std::make_unique<QTemporaryDir>();
    QVERIFY(m_dir->isValid());
    qputenv("XDG_DATA_HOME", m_dir->path().toUtf8());
}

void ConfigProfilesTest::init()
{
    // Чистая база для каждого теста.
    QFile::remove(m_dbPath);
    QFile::remove(m_dbPath + QStringLiteral("-wal"));
    QFile::remove(m_dbPath + QStringLiteral("-shm"));

    m_store = std::make_unique<ConfigStore>();
    m_dbPath = m_store->databasePath();
    QVERIFY2(m_dbPath.startsWith(m_dir->path()),
             qPrintable(QStringLiteral("база вне временного каталога: ") + m_dbPath));
    QVERIFY(!m_store->databasePath().isEmpty());
}

void ConfigProfilesTest::cleanup()
{
    m_store.reset();
}

QVariantMap ConfigProfilesTest::profile(const QString &id)
{
    return QVariantMap{
        {QStringLiteral("id"), id},
        {QStringLiteral("name"), id},
        {QStringLiteral("providerId"), QStringLiteral("ollama")},
        {QStringLiteral("model"), QStringLiteral("model")},
        {QStringLiteral("to"), QStringLiteral("ru")},
        {QStringLiteral("prompt"), QString()},
        {QStringLiteral("timeout"), 120},
        {QStringLiteral("disableReasoning"), true},
        {QStringLiteral("chunkChars"), 6000},
    };
}

QStringList ConfigProfilesTest::ids(const QVariantList &list)
{
    QStringList out;
    for (const QVariant &entry : list)
        out << entry.toMap().value(QStringLiteral("id")).toString();
    return out;
}

// Прямая запись сырого значения в settings — имитация повреждённой базы
// (битый JSON, значение не того типа). Отдельное соединение, чтобы не трогать
// соединение ConfigStore.
void ConfigProfilesTest::putRaw(const QString &key, const QByteArray &raw)
{
    const QString name = QStringLiteral("test-raw-%1").arg(++m_rawConnection);
    {
        QSqlDatabase db = QSqlDatabase::addDatabase(QStringLiteral("QSQLITE"), name);
        db.setDatabaseName(m_dbPath);
        QVERIFY(db.open());
        QSqlQuery q(db);
        q.prepare(QStringLiteral(
            "INSERT INTO settings(key, value, updated) VALUES(?, ?, 0) "
            "ON CONFLICT(key) DO UPDATE SET value = excluded.value"));
        q.addBindValue(key);
        q.addBindValue(QString::fromUtf8(raw));
        QVERIFY(q.exec());
        db.close();
    }
    QSqlDatabase::removeDatabase(name);
}

QByteArray ConfigProfilesTest::rawValue(const QString &key)
{
    const QString name = QStringLiteral("test-raw-%1").arg(++m_rawConnection);
    QByteArray out;
    {
        QSqlDatabase db = QSqlDatabase::addDatabase(QStringLiteral("QSQLITE"), name);
        db.setDatabaseName(m_dbPath);
        if (!db.open())
            return out;
        QSqlQuery q(db);
        q.prepare(QStringLiteral("SELECT value FROM settings WHERE key = ?"));
        q.addBindValue(key);
        if (q.exec() && q.next())
            out = q.value(0).toByteArray();
        db.close();
    }
    QSqlDatabase::removeDatabase(name);
    return out;
}

// Инцидент: битый JSON в text.profiles не должен превращаться в дефолт.
void ConfigProfilesTest::migrationKeepsUnreadableTextProfiles()
{
    const QByteArray broken = R"({"v": [{"id": "a", "name": )";
    putRaw(QStringLiteral("text.profiles"), broken);

    m_store->migrateTextProfiles();

    QCOMPARE(rawValue(QStringLiteral("text.profiles")), broken);
    QVERIFY(m_store->value(QStringLiteral("text.profiles"), QVariantList{}).toList().isEmpty());
    // Дефолт «Перевод» не создан: ключ описывает повреждённые данные пользователя.
    QVERIFY(!m_store->hasKey(QStringLiteral("text.profiles.prev")));
    QVERIFY(m_store->value(QStringLiteral("text.activeId"), QString()).toString().isEmpty());
}

// Ключа нет вовсе (свежая база) — дефолт создаётся, как раньше.
void ConfigProfilesTest::migrationCreatesDefaultWhenKeyMissing()
{
    // seedDefaults() уже положил ключ с пустым массивом — это «ключ есть, пусто».
    m_store->remove(QStringLiteral("text.profiles"));
    QVERIFY(!m_store->hasKey(QStringLiteral("text.profiles")));

    m_store->migrateTextProfiles();

    const QVariantList list = m_store->value(QStringLiteral("text.profiles")).toList();
    QCOMPARE(list.size(), 1);
    QCOMPARE(ids(list), QStringList{QStringLiteral("default")});
}

void ConfigProfilesTest::setProfilesRefusesEmptyOverNonEmpty()
{
    QVERIFY(m_store->setProfiles(QStringLiteral("text.profiles"),
                                 QVariantList{profile(QStringLiteral("a"))},
                                 QStringLiteral("test")));

    QVERIFY(!m_store->setProfiles(QStringLiteral("text.profiles"), QVariantList{},
                                  QStringLiteral("test")));

    const QVariantList saved = m_store->value(QStringLiteral("text.profiles")).toList();
    QCOMPARE(saved.size(), 1);
    QCOMPARE(ids(saved), QStringList{QStringLiteral("a")});
}

void ConfigProfilesTest::setProfilesSavesPrevSnapshot()
{
    QVERIFY(m_store->setProfiles(QStringLiteral("text.profiles"),
                                 QVariantList{profile(QStringLiteral("a"))},
                                 QStringLiteral("test")));
    // Первый снимок сохранять не из чего: до записи профилей не было.
    QVERIFY(!m_store->hasKey(QStringLiteral("text.profiles.prev")));

    QVERIFY(m_store->setProfiles(
        QStringLiteral("text.profiles"),
        QVariantList{profile(QStringLiteral("a")), profile(QStringLiteral("b"))},
        QStringLiteral("test")));

    QVERIFY(m_store->hasKey(QStringLiteral("text.profiles.prev")));
    const QVariantList prev = m_store->value(QStringLiteral("text.profiles.prev")).toList();
    QCOMPARE(prev.size(), 1);
    QCOMPARE(ids(prev), QStringList{QStringLiteral("a")});
    QCOMPARE(m_store->value(QStringLiteral("text.profiles")).toList().size(), 2);
}

void ConfigProfilesTest::setProfilesRejectsInvalidList()
{
    QVERIFY(m_store->setProfiles(QStringLiteral("image.profiles"),
                                 QVariantList{profile(QStringLiteral("i1")),
                                              profile(QStringLiteral("i2"))},
                                 QStringLiteral("test")));

    // Повторяющийся id.
    QVERIFY(!m_store->setProfiles(QStringLiteral("image.profiles"),
                                  QVariantList{profile(QStringLiteral("i1")),
                                               profile(QStringLiteral("i1"))},
                                  QStringLiteral("test")));
    // Пустой id.
    QVERIFY(!m_store->setProfiles(QStringLiteral("image.profiles"),
                                  QVariantList{profile(QString())}, QStringLiteral("test")));
    // Не словарь.
    QVERIFY(!m_store->setProfiles(QStringLiteral("image.profiles"),
                                  QVariantList{QStringLiteral("not-a-map")},
                                  QStringLiteral("test")));

    const QVariantList saved = m_store->value(QStringLiteral("image.profiles")).toList();
    QCOMPARE(ids(saved), (QStringList{QStringLiteral("i1"), QStringLiteral("i2")}));
}

// Пустой массив в БД (значение читается) — восстановление из .prev, а не дефолт.
void ConfigProfilesTest::restoreFromPrevWhenListEmpty()
{
    QVERIFY(m_store->setProfiles("text.profiles",
                                 QVariantList{profile(QStringLiteral("one")),
                                              profile(QStringLiteral("two"))},
                                 "test"));
    QVERIFY(m_store->setProfiles("text.profiles",
                                 QVariantList{profile(QStringLiteral("one"))}, "test"));
    QVERIFY(m_store->hasKey("text.profiles.prev"));

    // Имитация потери: список пуст, снимок на месте.
    m_store->setValue("text.profiles", QVariantList{}, "test");
    QVERIFY(m_store->value("text.profiles").toList().isEmpty());

    m_store->migrateTextProfiles();

    const QVariantList restored = m_store->value("text.profiles").toList();
    QCOMPARE(ids(restored), (QStringList{QStringLiteral("one"), QStringLiteral("two")}));
}

// Битый .prev не используется: значение не подменяется мусором, создаётся дефолт.
void ConfigProfilesTest::restoreIgnoresBrokenPrev()
{
    putRaw(QStringLiteral("text.profiles"), QByteArrayLiteral("{\"v\":[]}"));
    putRaw(QStringLiteral("text.profiles.prev"), QByteArrayLiteral("{\"v\":[{\"id\": ]"));

    m_store->migrateTextProfiles();

    const QVariantList list = m_store->value(QStringLiteral("text.profiles")).toList();
    QCOMPARE(ids(list), QStringList{QStringLiteral("default")});
}

// Регрессия Qt 6.12.1: JS-массив из QML приходил в Q_INVOKABLE(QVariant) как
// QJSValue и сериализовался в {"v":null} — так «пропадали» профили. Проверяем
// реальный путь QML → ConfigStore, а не только C++-вызовы.
void ConfigProfilesTest::qmlArrayIsSerializedAsArrayNotAsNull()
{
    QQmlEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("Config"), m_store.get());

    QQmlComponent component(&engine);
    component.setData(QByteArrayLiteral(R"(
        import QtQml

        QtObject {
            function writeArray() {
                Config.setValue("t.array", [{ id: "a" }, { id: "b" }])
            }
            function writeObject() {
                Config.setValue("t.object", { a: 1, b: [2, 3] })
            }
            function writeProfiles() {
                return Config.setProfiles("t.profiles", [{ id: "a" }, { id: "b" }],
                                          "test.qml")
            }
        }
    )"), QUrl());
    QScopedPointer<QObject> object(component.create());
    QVERIFY2(object != nullptr, qPrintable(component.errorString()));

    QVERIFY(QMetaObject::invokeMethod(object.data(), "writeArray"));
    const QByteArray stored = rawValue(QStringLiteral("t.array"));
    QVERIFY2(!stored.contains("null"), stored.constData());
    QCOMPARE(m_store->value(QStringLiteral("t.array")).toList().size(), 2);

    // Объект (JS object → QVariantMap) — тот же класс регрессии, что и массив.
    QVERIFY(QMetaObject::invokeMethod(object.data(), "writeObject"));
    const QByteArray storedObject = rawValue(QStringLiteral("t.object"));
    QVERIFY2(!storedObject.contains("null"), storedObject.constData());
    QCOMPARE(m_store->value(QStringLiteral("t.object")).toMap()
                 .value(QStringLiteral("a")).toInt(), 1);

    QVariant accepted;
    QVERIFY(QMetaObject::invokeMethod(object.data(), "writeProfiles",
                                      Q_RETURN_ARG(QVariant, accepted)));
    QVERIFY2(accepted.toBool(), "setProfiles отклонил массив из QML");
    const QVariantList profiles = m_store->value(QStringLiteral("t.profiles")).toList();
    QCOMPARE(ids(profiles), (QStringList{QStringLiteral("a"), QStringLiteral("b")}));
}

// Значение, которое сериализуется как null (не JSON-тип; раньше сюда попадал
// и QJSValue из QML), не затирает сохранённое.
void ConfigProfilesTest::nonSerializableValueDoesNotOverwriteStoredValue()
{
    QVERIFY(m_store->setProfiles("text.profiles",
                                 QVariantList{profile(QStringLiteral("keep"))}, "test"));
    const QByteArray before = rawValue(QStringLiteral("text.profiles"));

    m_store->setValue("text.profiles", QVariant::fromValue(QPointF(1.0, 2.0)), "test.null");

    QCOMPARE(rawValue(QStringLiteral("text.profiles")), before);
    QCOMPARE(ids(m_store->value(QStringLiteral("text.profiles")).toList()),
             QStringList{QStringLiteral("keep")});
}

QTEST_MAIN(ConfigProfilesTest)
#include "configstore_test.moc"
