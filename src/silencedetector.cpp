// SPDX-License-Identifier: GPL-3.0-or-later
#include "silencedetector.h"

#include <algorithm>
#include <cmath>

namespace {
// Below this the "noise" is digital silence; keeping it small avoids a
// zero threshold on muted inputs.
constexpr double kNoiseEpsilon = 1e-5;
} // namespace

void SilenceDetector::setSampleRate(int sampleRate)
{
    m_sampleRate = qMax(8000, sampleRate);
    m_blockSize = qMax(1, m_sampleRate * kBlockMs / 1000);
    reset();
}

void SilenceDetector::setSilenceMs(int ms)
{
    m_silenceLimitMs = qBound(300, ms, 5000);
}

void SilenceDetector::reset()
{
    m_blockFill = 0;
    m_blockSquares = 0.0;
    m_calibration.clear();
    m_noise = 0.0;
    m_threshold = kMinThreshold;
    m_speechMs = 0;
    m_trailingSilenceMs = 0;
    m_speechStarted = false;
    m_autoStop = false;
}

bool SilenceDetector::process(const float *samples, qsizetype count)
{
    if (m_autoStop || samples == nullptr)
        return m_autoStop;
    for (qsizetype i = 0; i < count; ++i) {
        const double value = double(samples[i]);
        m_blockSquares += value * value;
        if (++m_blockFill < m_blockSize)
            continue;
        feedBlock(std::sqrt(m_blockSquares / double(m_blockSize)));
        m_blockFill = 0;
        m_blockSquares = 0.0;
        if (m_autoStop)
            return true;
    }
    return m_autoStop;
}

void SilenceDetector::feedBlock(double rms)
{
    if (m_calibration.size() < (kNoiseWindowMs / kBlockMs)) {
        m_calibration.append(rms);
        if (m_calibration.size() == (kNoiseWindowMs / kBlockMs))
            finalizeCalibration();
        return;
    }

    if (rms >= m_threshold) {
        m_speechMs += kBlockMs;
        m_trailingSilenceMs = 0;
        if (m_speechMs >= kSpeechConfirmMs)
            m_speechStarted = true;
        return;
    }

    if (!m_speechStarted)
        return;
    m_trailingSilenceMs += kBlockMs;
    if (m_trailingSilenceMs >= m_silenceLimitMs)
        m_autoStop = true;
}

void SilenceDetector::finalizeCalibration()
{
    QVector<double> sorted = m_calibration;
    std::sort(sorted.begin(), sorted.end());
    const int middle = sorted.size() / 2;
    const double median = sorted.size() % 2 == 0
        ? (sorted.at(middle - 1) + sorted.at(middle)) / 2.0
        : sorted.at(middle);
    m_noise = qMax(median, kNoiseEpsilon);
    m_threshold = qMax(m_noise * kNoiseFactor, kMinThreshold);
}
