// SPDX-License-Identifier: GPL-3.0-or-later
#include "audioutil.h"

#include <QtEndian>

#include <algorithm>
#include <cmath>
#include <cstring>

namespace AudioUtil {

namespace {
constexpr double kPi = 3.14159265358979323846;
}

float sampleAt(const char *data, qsizetype index, QAudioFormat::SampleFormat format)
{
    switch (format) {
    case QAudioFormat::UInt8: {
        const auto value = static_cast<quint8>(data[index]);
        return (float(value) - 128.0f) / 128.0f;
    }
    case QAudioFormat::Int16: {
        qint16 value = 0;
        std::memcpy(&value, data + index * 2, sizeof(value));
        return float(value) / 32768.0f;
    }
    case QAudioFormat::Int32: {
        qint32 value = 0;
        std::memcpy(&value, data + index * 4, sizeof(value));
        return float(double(value) / 2147483648.0);
    }
    case QAudioFormat::Float: {
        float value = 0.0f;
        std::memcpy(&value, data + index * 4, sizeof(value));
        return value;
    }
    default:
        return 0.0f;
    }
}

QVector<float> resampleToRate(const QVector<float> &in, int inRate, int outRate)
{
    if (in.isEmpty() || inRate <= 0 || outRate <= 0 || inRate == outRate)
        return in;
    const double ratio = double(outRate) / double(inRate);
    const qsizetype outCount = qsizetype(std::llround(double(in.size()) * ratio));
    if (outCount <= 0)
        return {};

    QVector<float> out(outCount);
    constexpr int half = 12; // 24 taps
    for (qsizetype i = 0; i < outCount; ++i) {
        const double t = double(i) / ratio;
        const int center = int(std::floor(t));
        double acc = 0.0;
        double weightSum = 0.0;
        for (int k = center - half + 1; k <= center + half; ++k) {
            if (k < 0 || k >= in.size())
                continue;
            const double x = t - double(k);
            const double sinc = std::abs(x) < 1e-9 ? 1.0 : std::sin(kPi * x) / (kPi * x);
            const double window = 0.42 + 0.5 * std::cos(kPi * x / half)
                                + 0.08 * std::cos(2.0 * kPi * x / half);
            acc += double(in[k]) * sinc * window;
            weightSum += sinc * window;
        }
        out[i] = weightSum != 0.0 ? float(acc / weightSum) : 0.0f;
    }
    return out;
}

QByteArray wav16(const QVector<float> &pcm, int sampleRate)
{
    const quint32 dataBytes = quint32(pcm.size()) * 2u;
    QByteArray out;
    out.reserve(44 + int(dataBytes));
    auto appendLe16 = [&out](quint16 value) {
        char bytes[2];
        qToLittleEndian(value, bytes);
        out.append(bytes, 2);
    };
    auto appendLe32 = [&out](quint32 value) {
        char bytes[4];
        qToLittleEndian(value, bytes);
        out.append(bytes, 4);
    };
    auto appendTag = [&out](const char *tag) { out.append(tag, 4); };

    appendTag("RIFF");
    appendLe32(36u + dataBytes);
    appendTag("WAVE");
    appendTag("fmt ");
    appendLe32(16);                    // PCM chunk size
    appendLe16(1);                     // PCM
    appendLe16(1);                     // mono
    appendLe32(quint32(sampleRate));   // sample rate
    appendLe32(quint32(sampleRate) * 2u); // byte rate
    appendLe16(2);                     // block align
    appendLe16(16);                    // bits per sample
    appendTag("data");
    appendLe32(dataBytes);
    for (const float sample : pcm) {
        const float clamped = std::clamp(sample, -1.0f, 1.0f);
        const auto value = qint16(std::lround(double(clamped) * 32767.0));
        char bytes[2];
        qToLittleEndian(value, bytes);
        out.append(bytes, 2);
    }
    return out;
}

} // namespace AudioUtil
