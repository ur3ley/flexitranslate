// SPDX-License-Identifier: GPL-3.0-or-later
// Small audio helpers shared by the STT engine and the microphone recorder:
// sample access for any Qt audio format, resampling to the engine rate and
// encoding float samples to a 16-bit WAV. Kept in one place so the recorder and
// the file decoder cannot drift apart.
#pragma once

#include <QAudioFormat>
#include <QByteArray>
#include <QVector>

namespace AudioUtil {

// One sample of an interleaved buffer as float in [-1, 1].
float sampleAt(const char *data, qsizetype index, QAudioFormat::SampleFormat format);

// Windowed-sinc (Blackman) resampler. Quality is enough for ASR and keeps the
// project free of an extra DSP dependency.
QVector<float> resampleToRate(const QVector<float> &in, int inRate, int outRate);

// Float samples → RIFF/WAVE, mono, 16-bit PCM.
QByteArray wav16(const QVector<float> &pcm, int sampleRate);

} // namespace AudioUtil
