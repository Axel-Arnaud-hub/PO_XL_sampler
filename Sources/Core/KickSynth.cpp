// Synthé de kick : le son est calculé hors temps réel (thread UI), puis
// chargé comme un sample. Calcul à 4x la fréquence puis filtrage et
// décimation : pas d'aliasing, même avec une saturation très forte.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

#include "SamplerCore.h"

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr int kOver = 4;

float param(const float *p, int count, int i, float fallback) {
    return (p && i < count && std::isfinite(p[i])) ? p[i] : fallback;
}

// Filtre passe-bas FIR (sinc fenêtré Blackman) pour la décimation.
std::vector<double> decimationFilter(int taps) {
    std::vector<double> h(taps);
    const double fc = 0.45 / kOver;  // fréquence de coupure, en cycles par échantillon suréchantillonné
    double sum = 0;
    for (int i = 0; i < taps; ++i) {
        const double m = i - (taps - 1) / 2.0;
        const double sinc = (m == 0) ? 2 * fc : std::sin(2 * kPi * fc * m) / (kPi * m);
        const double w = 0.42 - 0.5 * std::cos(2 * kPi * i / (taps - 1)) + 0.08 * std::cos(4 * kPi * i / (taps - 1));
        h[i] = sinc * w;
        sum += h[i];
    }
    for (auto &x : h) x /= sum;
    return h;
}

}  // namespace

extern "C" int sc_render_kick(const float *p, int count, double sampleRate, float *out, int maxFrames) {
    if (!out || maxFrames <= 0 || sampleRate < 8000) return 0;
    const double tune = std::clamp<double>(param(p, count, SC_K_TUNE, 50), 25, 120);
    const double punch = std::clamp<double>(param(p, count, SC_K_PUNCH, 24), 0, 60);       // demi-tons
    const double pitchDecay = std::clamp<double>(param(p, count, SC_K_PITCH_DECAY, 40), 2, 400) * 0.001;
    const double length = std::clamp<double>(param(p, count, SC_K_LENGTH, 400), 60, 2500) * 0.001;
    const double curve = std::clamp<double>(param(p, count, SC_K_CURVE, 0.3), 0, 1);
    const double click = std::clamp<double>(param(p, count, SC_K_CLICK, 0.3), 0, 1);
    const int driveType = static_cast<int>(param(p, count, SC_K_DRIVE_TYPE, 1));
    const double drive = std::clamp<double>(param(p, count, SC_K_DRIVE, 0.3), 0, 1);
    const double tone = std::clamp<double>(param(p, count, SC_K_TONE, 0.8), 0, 1);
    const double tail = std::clamp<double>(param(p, count, SC_K_TAIL, 0), 0, 1);

    const double osr = sampleRate * kOver;
    const int frames = std::min(maxFrames, static_cast<int>((length + 0.01) * sampleRate));
    const int n = frames * kOver;
    std::vector<double> x(n + 256, 0.0);

    double phase = 0;
    uint32_t seed = 0x2545F491u;
    double clickLp = 0;
    const double g = std::pow(10.0, drive * 36.0 / 20.0);
    for (int i = 0; i < n; ++i) {
        const double t = i / osr;
        // hauteur : départ "punch" demi-tons au-dessus, chute exponentielle vers la note
        const double f = tune * std::pow(2.0, punch / 12.0 * std::exp(-t / pitchDecay));
        phase += 2 * kPi * f / osr;
        double body = std::sin(phase);
        // queue : un peu de deuxième harmonique pour le grondement hardcore
        body += tail * 0.35 * std::sin(2 * phase + 0.5) * std::min(1.0, t / 0.03);

        // enveloppe d'amplitude : courbe 0 = chute rapide, 1 = tenue puis coupure
        const double xx = std::min(1.0, t / length);
        const double fast = std::pow(1.0 - xx, 6.0);
        const double held = 1.0 - std::pow(xx, 4.0);
        double env = (1.0 - curve) * fast + curve * held;
        env *= std::min(1.0, t / 0.0002);  // 0,2 ms d'attaque

        // click : bruit filtré très court
        seed ^= seed << 13;
        seed ^= seed >> 17;
        seed ^= seed << 5;
        const double noise = static_cast<double>(seed) / 4294967295.0 * 2 - 1;
        clickLp += 0.35 * (noise - clickLp);
        const double clk = click * (noise - clickLp) * std::exp(-t / 0.0025) * 1.2;

        double s = body * env + clk;

        // saturation (pas d'aliasing : on est à 4x)
        switch (driveType) {
            case 1: s = std::tanh(s * g); break;                                     // douce
            case 2: s = std::clamp(s * g, -1.0, 1.0); break;                          // dure
            case 3: {                                                                 // gabber
                s = std::tanh(s * g * 2.0);
                s = std::clamp(1.6 * s + 0.15 * s * s, -1.0, 1.0);
                break;
            }
            default: break;
        }
        x[i] = s;
    }

    // tonalité : passe-bas 2 pôles après la saturation
    if (tone < 0.999) {
        const double fc = 300.0 * std::pow(70.0, tone);  // 300 Hz .. 21 kHz
        const double a = 1.0 - std::exp(-2 * kPi * fc / osr);
        double z1 = 0, z2 = 0;
        for (int i = 0; i < n; ++i) {
            z1 += a * (x[i] - z1);
            z2 += a * (z1 - z2);
            x[i] = z2;
        }
    }

    // décimation
    const std::vector<double> h = decimationFilter(96);
    const int half = static_cast<int>(h.size()) / 2;
    double peak = 0;
    for (int o = 0; o < frames; ++o) {
        const int c = o * kOver;
        double acc = 0;
        for (int k = 0; k < static_cast<int>(h.size()); ++k) {
            const int idx = c + k - half;
            if (idx >= 0 && idx < n) acc += h[k] * x[idx];
        }
        out[o] = static_cast<float>(acc);
        peak = std::max(peak, std::fabs(acc));
    }

    // anti-DC, normalisation à -0,5 dBFS, fondu final de 4 ms
    double x1 = 0, y1 = 0;
    const double r = 1.0 - 2 * kPi * 5.0 / sampleRate;
    peak = 0;
    for (int o = 0; o < frames; ++o) {
        const double y = out[o] - x1 + r * y1;
        x1 = out[o];
        y1 = y;
        out[o] = static_cast<float>(y);
        peak = std::max(peak, std::fabs(y));
    }
    const double norm = peak > 1e-6 ? 0.944 / peak : 1.0;
    const int fade = std::max(1, static_cast<int>(0.004 * sampleRate));
    for (int o = 0; o < frames; ++o) {
        double gn = norm;
        if (o > frames - fade) gn *= static_cast<double>(frames - o) / fade;
        out[o] = static_cast<float>(out[o] * gn);
    }
    return frames;
}
