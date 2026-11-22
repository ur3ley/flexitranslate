// SPDX-License-Identifier: GPL-3.0-or-later
#include "languages.h"

#include <QString>
#include <QVariantMap>

namespace {

QVariantMap lang(const char *code, const char *name, const char *en)
{
    return QVariantMap{{QStringLiteral("code"), QString::fromUtf8(code)},
                       {QStringLiteral("name"), QString::fromUtf8(name)},
                       {QStringLiteral("en"), QString::fromUtf8(en)}};
}

} // namespace

QVariantList languageTable()
{
    return {
        lang("ru", "Русский", "Russian"),
        lang("en", "English", "English"),
        lang("ar", "العربية", "Arabic"),
        lang("bg", "Български", "Bulgarian"),
        lang("bn", "বাংলা", "Bengali"),
        lang("ca", "Català", "Catalan"),
        lang("cs", "Čeština", "Czech"),
        lang("da", "Dansk", "Danish"),
        lang("de", "Deutsch", "German"),
        lang("el", "Ελληνικά", "Greek"),
        lang("es", "Español", "Spanish"),
        lang("et", "Eesti", "Estonian"),
        lang("fa", "فارسی", "Persian"),
        lang("fi", "Suomi", "Finnish"),
        lang("fil-PH", "Filipino", "Filipino"),
        lang("fr", "Français", "French"),
        lang("gu", "ગુજરાતી", "Gujarati"),
        lang("he", "עברית", "Hebrew"),
        lang("hi", "हिन्दी", "Hindi"),
        lang("hr", "Hrvatski", "Croatian"),
        lang("hu", "Magyar", "Hungarian"),
        lang("id", "Bahasa Indonesia", "Indonesian"),
        lang("is", "Íslenska", "Icelandic"),
        lang("it", "Italiano", "Italian"),
        lang("ja", "日本語", "Japanese"),
        lang("kn", "ಕನ್ನಡ", "Kannada"),
        lang("ko", "한국어", "Korean"),
        lang("lt", "Lietuvių", "Lithuanian"),
        lang("lv", "Latviešu", "Latvian"),
        lang("ml", "മലയാളം", "Malayalam"),
        lang("mr", "मराठी", "Marathi"),
        lang("nl", "Nederlands", "Dutch"),
        lang("no", "Norsk", "Norwegian"),
        lang("pa", "ਪੰਜਾਬੀ", "Punjabi"),
        lang("pl", "Polski", "Polish"),
        lang("pt", "Português", "Portuguese"),
        lang("ro", "Română", "Romanian"),
        lang("sk", "Slovenčina", "Slovak"),
        lang("sl", "Slovenščina", "Slovenian"),
        lang("sr", "Српски", "Serbian"),
        lang("sv", "Svenska", "Swedish"),
        lang("sw", "Kiswahili", "Swahili"),
        lang("ta", "தமிழ்", "Tamil"),
        lang("te", "తెలుగు", "Telugu"),
        lang("th", "ไทย", "Thai"),
        lang("tr", "Türkçe", "Turkish"),
        lang("uk", "Українська", "Ukrainian"),
        lang("ur", "اردو", "Urdu"),
        lang("vi", "Tiếng Việt", "Vietnamese"),
        lang("zh", "中文", "Chinese"),
        lang("zu", "isiZulu", "Zulu"),
    };
}
