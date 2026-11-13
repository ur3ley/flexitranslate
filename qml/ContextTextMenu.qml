// SPDX-License-Identifier: GPL-3.0-or-later
// Одно контекстное меню для всех текстовых полей (B-10): одинаковая структура,
// иконки темы и язык интерфейса у «Оригинала», «Перевода» и просмотра
// результата. У read-only поля пункты правки не исчезают — становятся
// неактивными, поэтому меню выглядит одинаково.
import QtQuick
import QtQuick.Controls

Menu {
    id: ctx

    // Поле, с которым работает меню (TextArea/TextEdit).
    property var editor: null
    // true — поле только для чтения: правка и вставка недоступны.
    property bool readOnly: false
    // Вставка идёт через приложение: у «Оригинала» это pasteFromClipboard(),
    // который умеет картинку из буфера, у остальных полей — недоступна.
    property bool canPaste: false
    signal pasteRequested()

    readonly property bool hasSelection: editor !== null && editor.selectedText.length > 0
    readonly property bool editable: editor !== null && !readOnly

    MenuItem {
        text: qsTr("Отменить ввод")
        icon.name: "edit-undo"
        enabled: ctx.editable && ctx.editor.canUndo
        onTriggered: ctx.editor.undo()
    }
    MenuItem {
        text: qsTr("Повторить ввод")
        icon.name: "edit-redo"
        enabled: ctx.editable && ctx.editor.canRedo
        onTriggered: ctx.editor.redo()
    }
    MenuSeparator {}
    MenuItem {
        text: qsTr("Вырезать")
        icon.name: "edit-cut"
        enabled: ctx.editable && ctx.hasSelection
        onTriggered: ctx.editor.cut()
    }
    MenuItem {
        text: qsTr("Копировать")
        icon.name: "edit-copy"
        enabled: ctx.hasSelection
        onTriggered: ctx.editor.copy()
    }
    MenuItem {
        text: qsTr("Вставить")
        icon.name: "edit-paste"
        enabled: ctx.editable && ctx.canPaste
        onTriggered: ctx.pasteRequested()
    }
    MenuItem {
        text: qsTr("Удалить")
        icon.name: "edit-delete"
        enabled: ctx.editable && ctx.hasSelection
        onTriggered: ctx.editor.remove(ctx.editor.selectionStart, ctx.editor.selectionEnd)
    }
    MenuSeparator {}
    MenuItem {
        text: qsTr("Выделить всё")
        icon.name: "edit-select-all"
        enabled: ctx.editor !== null
        onTriggered: ctx.editor.selectAll()
    }
}
