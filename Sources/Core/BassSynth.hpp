// Synthé de basse : une voix monophonique, jouée en temps réel par le moteur.
// Oscillateurs à bande limitée (polyBLEP), filtre passe-bas résonant avec
// enveloppe, rebond de hauteur, enveloppe inversible, saturation anti-aliasée.
#pragma once

#include <algorithm>
#include <cmath>

#include "DSP.hpp"
#include "SamplerCore.h"

namespace dsp {

inline float polyblep(float t, float dt) {
    if (t < dt) {
        t /= dt;
        return t + t - t * t - 1.0f;
    }
    if (t > 1.0f - dt) {
        t = (t - 1.0f) / dt;
        return t * t + t + t + 1.0f;
    }
    return 0.0f;
}

struct BassVoiceDSP {
    float p[SC_B_COUNT]{};
    float sr = 48000;
    double t = 0;          // secondes depuis le début de la note
    float baseFreq = 65.4f;
    float vel = 1;
    float ph[4] = {0, 0, 0, 0};  // osc 1, osc 2 désaccordé, sub, octave +
    SVF filter;
    Shaper drv;
    DCBlock dc;
    int coefCounter = 0;
    float length = 0.3f;
    bool done = false;

    void start(const float *params, float sampleRate, float semitones, float velocity) {
        for (int i = 0; i < SC_B_COUNT; ++i) p[i] = params[i];
        sr = sampleRate;
        t = 0;
        vel = clampf(velocity, 0.0f, 1.0f);
        const float octave = std::round(clampf(p[SC_B_OCTAVE], -3.0f, 2.0f));
        baseFreq = 65.406f * std::pow(2.0f, octave + semitones / 12.0f);  // do2 + transposition
        ph[0] = 0;
        ph[1] = 0.37f;
        ph[2] = 0;
        ph[3] = 0.11f;
        filter.reset();
        drv = Shaper{};
        dc = DCBlock{};
        dc.set(sr);
        coefCounter = 0;
        length = clampf(p[SC_B_LENGTH], 30.0f, 4000.0f) * 0.001f;
        done = false;
    }

    inline float osc(int wave, float phase, float dt) const {
        switch (wave) {
            case 1: {  // carré
                float s = phase < 0.5f ? 1.0f : -1.0f;
                s += polyblep(phase, dt);
                float p2 = phase + 0.5f;
                if (p2 >= 1.0f) p2 -= 1.0f;
                s -= polyblep(p2, dt);
                return s;
            }
            case 2: return std::sin(2.0f * kPi * phase);  // sinus
            default: return 2.0f * phase - 1.0f - polyblep(phase, dt);  // dent de scie
        }
    }

    // Renvoie un échantillon mono ; done passe à true à la fin de la note.
    inline float process() {
        if (done) return 0.0f;
        const float tf = static_cast<float>(t);
        const bool reverse = p[SC_B_REVERSE] > 0.5f;
        const float x = tf / length;
        if (x >= 1.0f) {
            done = true;
            return 0.0f;
        }

        // hauteur : rebond depuis le haut
        const float bounceT = std::max(0.001f, p[SC_B_BOUNCE_TIME] * 0.001f);
        const float semis = p[SC_B_BOUNCE] * std::exp(-tf / bounceT);
        const float f = baseFreq * std::pow(2.0f, semis / 12.0f);
        const int wave = static_cast<int>(p[SC_B_WAVE]);
        const float detune = std::pow(2.0f, p[SC_B_DETUNE] / 1200.0f);
        const float freqs[4] = {f, f * detune, f, f * 2.0f};  // le "sub" renforce la fondamentale en sinus
        float s = 0;
        float o[4];
        for (int i = 0; i < 4; ++i) {
            const float dt = std::min(0.45f, freqs[i] / sr);
            o[i] = (i == 2) ? std::sin(2.0f * kPi * ph[i]) : osc(wave, ph[i], dt);
            ph[i] += dt;
            if (ph[i] >= 1.0f) ph[i] -= 1.0f;
        }
        const float det = clampf(p[SC_B_DETUNE] / 50.0f, 0.0f, 1.0f);  // la 2e voix entre avec le désaccord
        s = o[0] * (1.0f - 0.4f * det) + o[1] * 0.7f * det + o[3] * clampf(p[SC_B_OCT_UP], 0.0f, 1.0f) * 0.6f;
        // le sub est ajouté après le filtre et la saturation : il reste propre, sans boue
        const float sub = o[2] * clampf(p[SC_B_SUB], 0.0f, 1.0f) * 0.85f;

        // enveloppes
        const float attack = std::max(0.0005f, p[SC_B_ATTACK] * 0.001f);
        float amp, fenv;
        if (reverse) {
            amp = std::pow(x, 1.5f) * std::min(1.0f, (1.0f - x) * length / 0.004f);  // monte puis coupe net
            fenv = x * x;
        } else {
            const float curveExp = 0.3f + clampf(p[SC_B_CURVE], 0.0f, 1.0f) * 3.7f;
            amp = std::min(1.0f, tf / attack) * std::pow(1.0f - x, curveExp);
            fenv = std::exp(-tf / std::max(0.002f, p[SC_B_FDECAY] * 0.001f));
        }

        // filtre (coefficients recalculés tous les 8 échantillons)
        if ((coefCounter++ & 7) == 0) {
            const float cutoff = clampf(p[SC_B_CUTOFF], 20.0f, 16000.0f) *
                                 std::pow(2.0f, clampf(p[SC_B_FENV], 0.0f, 1.0f) * 7.0f * fenv) * (0.7f + 0.3f * vel);
            const float q = 0.6f + clampf(p[SC_B_RESO], 0.0f, 1.0f) * 9.0f;
            filter.set(std::min(cutoff, sr * 0.45f), q, sr);
        }
        float lp, hp;
        filter.process(s, lp, hp);
        s = lp;

        // saturation
        const float drive = clampf(p[SC_B_DRIVE], 0.0f, 1.0f);
        if (drive > 0.001f) {
            const float g = dbToGain(drive * 30.0f);
            s = drv.process(1, s * g) * (0.9f / std::tanh(std::max(1.0f, g * 0.5f)));
            s = dc.process(s);
        }

        s += sub;
        t += 1.0 / sr;
        return s * amp * vel * clampf(p[SC_B_LEVEL], 0.0f, 2.0f) * 0.6f;
    }
};

}  // namespace dsp
