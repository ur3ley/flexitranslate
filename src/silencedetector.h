// SPDX-License-Identifier: GPL-3.0-or-later
// Auto-stop on trailing silence for dictation (stage 5b).
//
// Operates on mono float PCM in [-1, 1]. Audio is cut into 20 ms blocks and
// only block RMS is examined:
//   * noise floor — median block RMS of the first 300 ms of the recording;
//   * threshold    — max(noise * 2.5, 0.005): in a quiet room the absolute
//     floor wins, in a noisy one the measured floor does;
//   * speech counts as started after ~300 ms of above-threshold audio
//     (accumulated, so short pauses inside a phrase do not reset it) — this
//     keeps the first third of a second of a short phrase from being taken
//     for trailing silence;
//   * from then on a trailing silence of silenceMs triggers the stop.
// Kept apart from Recorder so --silence-test can feed synthetic PCM without
// an audio device.
#pragma once

#include <QVector>
#include <QtGlobal>

class SilenceDetector
{
public:
    static constexpr int kBlockMs = 20;
    static constexpr int kNoiseWindowMs = 300;
    static constexpr int kSpeechConfirmMs = 300;
    static constexpr double kMinThreshold = 0.005;
    static constexpr double kNoiseFactor = 2.5;

    void setSampleRate(int sampleRate);
    void setSilenceMs(int ms);
    void reset();

    // Feeds mono float samples. Returns true once the silence limit has been
    // reached after speech started; afterwards every call keeps returning true
    // until reset().
    bool process(const float *samples, qsizetype count);

    double threshold() const { return m_threshold; }
    double noiseFloor() const { return m_noise; }
    int silenceElapsedMs() const { return m_trailingSilenceMs; }
    int speechMs() const { return m_speechMs; }
    bool speechStarted() const { return m_speechStarted; }
    bool stopped() const { return m_autoStop; }
    int sampleRate() const { return m_sampleRate; }
    int silenceLimitMs() const { return m_silenceLimitMs; }

private:
    void feedBlock(double rms);
    void finalizeCalibration();

    int m_sampleRate = 16000;
    int m_silenceLimitMs = 900;
    int m_blockSize = 320;           // samples per 20 ms block
    qsizetype m_blockFill = 0;
    double m_blockSquares = 0.0;
    QVector<double> m_calibration;   // block RMS of the first 300 ms
    double m_noise = 0.0;
    double m_threshold = kMinThreshold;
    int m_speechMs = 0;              // accumulated above-threshold audio
    int m_trailingSilenceMs = 0;
    bool m_speechStarted = false;
    bool m_autoStop = false;
};
