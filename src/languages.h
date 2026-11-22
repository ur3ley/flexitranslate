// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QVariantList>

// Единый список языков приложения: [{ code, name, en }, …].
// Названия нативные (как в списках переводчиков), en — английское имя для
// промптов моделей. Таблицу используют главное окно и диалог настроек
// распознавания, поэтому она живёт в C++ (Config.languages), а не в QML:
// копий в двух QML-файлах больше нет (тот же приём, что у реестра типов
// провайдеров в src/providertypes.cpp).
QVariantList languageTable();
