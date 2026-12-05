// Moteur audio temps réel, version squelette.
// Règles du thread audio : pas d'allocation, pas de verrou, pas d'I/O.
// Pour l'instant les pads jouent des sons de synthèse. Les samples viendront ensuite.
#include "SamplerCore.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>

namespace {

constexpr int kPads = 16;
constexpr double kTwoPi = 6.283185307179586;

// Pads 4 à 15 : gamme de la mineur pentatonique, en partant du la grave (55 Hz).
constexpr std::array<int, 12> kNotes = {33, 36, 38, 40, 43, 45, 48, 50, 52, 55, 57, 60};

double midiToHz(int note) { return 440.0 * std::pow(2.0, (note - 69) / 12.0); }

struct Voice {
    bool active = false;
    double t = 0.0;       // secondes depuis le déclenchement
    double phase = 0.0;   // phase de l'oscillateur
    double lp = 0.0;      // état d'un filtre passe-bas
    double hpPrev = 0.0;  // état d'un filtre passe-haut
    float velocity = 1.0f;
    uint32_t seed = 0x9E3779B9u;

    float noise() {  // bruit blanc rapide (xorshift)
        seed ^= seed << 13;
        seed ^= seed >> 17;
        seed ^= seed << 5;
        return static_cast<float>(seed) * (2.0f / 4294967295.0f) - 1.0f;
    }
};

}  // namespace

struct SamplerCore {
    double sampleRate;
    double dt;
    std::array<std::atomic<int>, kPads> pending{};  // vélocité x 1000, 0 = rien
    std::array<Voice, kPads> voices{};

    explicit SamplerCore(double sr) : sampleRate(sr), dt(1.0 / sr) {
        for (auto &p : pending) p.store(0, std::memory_order_relaxed);
        for (int i = 0; i < kPads; ++i) voices[i].seed += static_cast<uint32_t>(i * 7919);
    }

    float renderVoice(int pad, Voice &v) {
        const double t = v.t;
        double out = 0.0;
        double length = 1.0;

        if (pad == 0) {  // Kick : sinus avec chute de hauteur, légère saturation
            const double freq = 45.0 + 110.0 * std::exp(-t * 28.0);
            v.phase += kTwoPi * freq * dt;
            out = std::tanh(1.8 * std::sin(v.phase)) * std::exp(-t * 6.0);
            length = 0.9;
        } else if (pad == 1) {  // Snare : corps à 185 Hz + bruit
            v.phase += kTwoPi * 185.0 * dt;
            const double body = std::sin(v.phase) * std::exp(-t * 25.0);
            const double n = v.noise() * std::exp(-t * 16.0);
            out = 0.6 * body + 0.5 * n;
            length = 0.4;
        } else if (pad == 2 || pad == 3) {  // Hats : bruit passe-haut
            const double n = v.noise();
            const double hp = n - v.hpPrev;
            v.hpPrev = n;
            const double decay = (pad == 2) ? 45.0 : 7.0;
            out = 0.35 * hp * std::exp(-t * decay);
            length = (pad == 2) ? 0.15 : 0.8;
        } else {  // Basse / mélodie : dent de scie filtrée, enveloppe courte
            const double freq = midiToHz(kNotes[pad - 4]);
            v.phase += freq * dt;
            if (v.phase >= 1.0) v.phase -= 1.0;
            const double saw = 2.0 * v.phase - 1.0;
            const double cutoff = 180.0 + 2200.0 * std::exp(-t * 9.0);
            const double a = 1.0 - std::exp(-kTwoPi * cutoff * dt);
            v.lp += a * (saw - v.lp);
            const double env = std::min(1.0, t * 400.0) * std::exp(-t * 3.0);
            out = std::tanh(1.5 * v.lp) * env * 0.7;
            length = 1.6;
        }

        v.t += dt;
        if (v.t > length) v.active = false;
        return static_cast<float>(out) * v.velocity;
    }
};

extern "C" {

SamplerCore *sc_create(double sampleRate) { return new SamplerCore(sampleRate); }

void sc_destroy(SamplerCore *core) { delete core; }

void sc_trigger(SamplerCore *core, int pad, float velocity) {
    if (!core || pad < 0 || pad >= kPads) return;
    int v = static_cast<int>(velocity * 1000.0f);
    if (v < 1) v = 1;
    core->pending[pad].store(v, std::memory_order_release);
}

void sc_render(SamplerCore *core, float *left, float *right, int frames) {
    // Prise en compte des pads déclenchés depuis le dernier buffer.
    for (int p = 0; p < kPads; ++p) {
        const int v = core->pending[p].exchange(0, std::memory_order_acquire);
        if (v > 0) {
            Voice &voice = core->voices[p];
            const uint32_t seed = voice.seed;
            voice = Voice{};
            voice.seed = seed;
            voice.active = true;
            voice.velocity = static_cast<float>(v) / 1000.0f;
        }
    }

    for (int i = 0; i < frames; ++i) {
        float mix = 0.0f;
        for (int p = 0; p < kPads; ++p) {
            Voice &voice = core->voices[p];
            if (voice.active) mix += core->renderVoice(p, voice);
        }
        // Limiteur doux pour éviter l'écrêtage numérique.
        const float out = std::tanh(mix * 0.8f);
        left[i] = out;
        if (right != left) right[i] = out;
    }
}

}  // extern "C"
