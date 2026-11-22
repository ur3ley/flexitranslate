// SPDX-License-Identifier: GPL-3.0-or-later
#include "audiodevices.h"

#include <QAudioDevice>
#include <QMediaDevices>
#include <QVariantMap>

namespace {

// Запись устройства в вид, удобный QML: стабильный id и описание. Пустой id
// устройства отбрасывается — по нему не отличить устройство от «по умолчанию».
QVariantMap deviceEntry(const QAudioDevice &device)
{
    return QVariantMap{{QStringLiteral("id"), QString::fromUtf8(device.id())},
                       {QStringLiteral("name"), device.description()}};
}

} // namespace

AudioDevices::AudioDevices(QObject *parent)
    : QObject(parent)
{
}

// m_devices — дочерний объект, удаляется вместе с синглтоном.
AudioDevices::~AudioDevices() = default;

void AudioDevices::ensureDevices() const
{
    if (m_devices != nullptr)
        return;

    auto *self = const_cast<AudioDevices *>(this);
    // Без QMediaDevices списки всегда пустые; создаётся один раз на процесс.
    m_devices = new QMediaDevices(self);

    // QMediaDevices переэмитит изменения своих списков: QML перечитывает
    // AudioDevices.inputs()/outputs() по сигналу devicesChanged(). Устройство
    // по умолчанию меняется вместе со списком — отдельного сигнала нет.
    connect(m_devices, &QMediaDevices::audioInputsChanged, self, &AudioDevices::devicesChanged);
    connect(m_devices, &QMediaDevices::audioOutputsChanged, self, &AudioDevices::devicesChanged);
}

QVariantList AudioDevices::inputs() const
{
    ensureDevices();
    QVariantList out;
    if (m_devices == nullptr)
        return out;
    const QList<QAudioDevice> devices = m_devices->audioInputs();
    for (const QAudioDevice &device : devices) {
        if (device.id().isEmpty())
            continue;
        out.append(deviceEntry(device));
    }
    return out;
}

QVariantList AudioDevices::outputs() const
{
    ensureDevices();
    QVariantList out;
    if (m_devices == nullptr)
        return out;
    const QList<QAudioDevice> devices = m_devices->audioOutputs();
    for (const QAudioDevice &device : devices) {
        if (device.id().isEmpty())
            continue;
        out.append(deviceEntry(device));
    }
    return out;
}

QString AudioDevices::defaultInputId() const
{
    ensureDevices();
    if (m_devices == nullptr)
        return {};
    return QString::fromUtf8(m_devices->defaultAudioInput().id());
}

QString AudioDevices::defaultOutputId() const
{
    ensureDevices();
    if (m_devices == nullptr)
        return {};
    return QString::fromUtf8(m_devices->defaultAudioOutput().id());
}

void AudioDevices::refresh()
{
    ensureDevices();
    emit devicesChanged();
}
