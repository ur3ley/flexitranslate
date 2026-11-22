// SPDX-License-Identifier: GPL-3.0-or-later
// Аудиоустройства системы для раздела настроек «Аудио» (QML-синглтон
// AudioDevices). Список берётся из Qt Multimedia (QMediaDevices): PipeWire,
// PulseAudio или ALSA — что есть в системе. Захват и воспроизведение звука
// здесь не выполняются, это только выбор устройств для будущей диктовки.
//
// QMediaDevices создаётся лениво: если списки не запрашивали (раздел настроек
// не открывался), аудиобэкенд не инициализируется. Пустой ответ (нет звуковых
// карт, нет плагина) — не ошибка: возвращаются пустые списки.
#pragma once

#include <QObject>
#include <QString>
#include <QVariantList>

class QMediaDevices;

class AudioDevices : public QObject
{
    Q_OBJECT

public:
    explicit AudioDevices(QObject *parent = nullptr);
    ~AudioDevices() override;

    // [{ id: "<device id>", name: "<описание>" }, …]; id — то, что пишется в
    // audio.micDevice / audio.outputDevice (пусто — системный по умолчанию).
    Q_INVOKABLE QVariantList inputs() const;
    Q_INVOKABLE QVariantList outputs() const;
    // id устройства по умолчанию; пусто — система не сообщает (или их нет).
    Q_INVOKABLE QString defaultInputId() const;
    Q_INVOKABLE QString defaultOutputId() const;
    // Перечитать список вручную (кнопка ⟳): QMediaDevices отвечает за
    // отслеживание изменений сам, здесь только повторная эмиссия сигнала.
    Q_INVOKABLE void refresh();

signals:
    // Устройства добавились/пропали или сменилось устройство по умолчанию.
    void devicesChanged();

private:
    // Создаёт QMediaDevices и подписывается на его сигналы (один раз).
    void ensureDevices() const;

    mutable QMediaDevices *m_devices = nullptr;
};
