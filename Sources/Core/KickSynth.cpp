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
    const double tailTone = std::clamp<double>(param(p, count, SC_K_TAIL_TONE, 0), 0, 1);
    const double wave = std::clamp<double>(param(p, count, SC_K_WAVE, 0), 0, 1);
    const double attack = std::clamp<double>(param(p, count, SC_K_ATTACK, 0), 0, 1);
    const double midFreq = std::clamp<double>(param(p, count, SC_K_MID_FREQ, 1000), 200, 4000);
    const double midGain = std::clamp<double>(param(p, count, SC_K_MID_GAIN, 0), 0, 18);
    const double beat = std::clamp<double>(param(p, count, SC_K_BEAT_MS, 500), 100, 2000) * 0.001;
    double shape[SC_K_SHAPE_POINTS];
    bool flat = true;
    for (int i = 0; i < SC_K_SHAPE_POINTS; ++i) {
        shape[i] = std::clamp<double>(param(p, count, SC_K_SHAPE0 + i, 1), 0, 1);
        if (shape[i] < 0.999) flat = false;
    }

    const double osr = sampleRate * kOver;
    const int frames = std::min(maxFrames, static_cast<int>((length + 0.01) * sampleRate));
    const int n = frames * kOver;
    std::vector<double> x(n + 256, 0.0);

    double phase = 0, aPhase = 0;
    uint32_t seed = 0x2545F491u;
    // filtre résonant (cloche) après la saturation : le « chant » des kicks hardstyle
    double mb0 = 1, mb1 = 0, mb2 = 0, ma1 = 0, ma2 = 0, mx1 = 0, mx2 = 0, my1 = 0, my2 = 0;
    if (midGain > 0.01) {
        const double A = std::pow(10.0, midGain / 40.0), w0 = 2 * kPi * midFreq / osr, q = 2.5;
        const double alpha = std::sin(w0) / (2 * q), a0 = 1 + alpha / A;
        mb0 = (1 + alpha * A) / a0;
        mb1 = -2 * std::cos(w0) / a0;
        mb2 = (1 - alpha * A) / a0;
        ma1 = -2 * std::cos(w0) / a0;
        ma2 = (1 - alpha / A) / a0;
    }
    double clickLp = 0;
    const double g = std::pow(10.0, drive * 36.0 / 20.0);
    for (int i = 0; i < n; ++i) {
        const double t = i / osr;
        // hauteur : départ "punch" demi-tons au-dessus, chute exponentielle vers la note
        const double f = tune * std::pow(2.0, punch / 12.0 * std::exp(-t / pitchDecay));
        phase += 2 * kPi * f / osr;
        if (phase > 2 * kPi) phase -= 2 * kPi;
        // forme d'onde : sinus -> triangle -> scie (scie corrigée par polyBLEP)
        double body = std::sin(phase);
        if (wave > 0.001) {
            const double u = phase / (2 * kPi);  // 0..1
            const double tri = u < 0.25 ? 4 * u : (u < 0.75 ? 2 - 4 * u : 4 * u - 4);
            double saw = 2 * std::fmod(u + 0.5, 1.0) - 1;  // même phase que le sinus au passage par 0
            const double dt = f / osr, v = std::fmod(u + 0.5, 1.0);
            if (v < dt) { const double z = v / dt; saw -= z + z - z * z - 1; }
            else if (v > 1 - dt) { const double z = (v - 1) / dt; saw -= z * z + z + z + 1; }
            body = wave < 0.5 ? body + (tri - body) * (wave * 2) : tri + (saw - tri) * (wave * 2 - 1);
        }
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

        // couche d'attaque : un « tok » aigu et court qui plonge, très saturé (hardstyle)
        double atk = 0;
        if (attack > 0.001 && t < 0.06) {
            const double af = 160.0 * std::pow(2.0, 5.0 * std::exp(-t / 0.004));
            aPhase += 2 * kPi * af / osr;
            atk = attack * std::tanh(3.0 * std::sin(aPhase)) * std::exp(-t / 0.011) * std::min(1.0, t / 0.0003);
        }

        double s = body * env + clk + atk;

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
        if (midGain > 0.01) {  // cloche résonante, puis une saturation douce pour la faire chanter
            const double y = mb0 * s + mb1 * mx1 + mb2 * mx2 - ma1 * my1 - ma2 * my2;
            mx2 = mx1; mx1 = s; my2 = my1; my1 = y;
            s = std::tanh(y * 1.2) / std::tanh(1.2);
        }
        x[i] = s;
    }

    // tonalité : passe-bas 2 pôles après la saturation ; avec « tail tone », il se ferme
    // après l'attaque (le clic reste brillant, la queue devient sourde)
    if (tone < 0.999 || tailTone > 0.001) {
        const double fc0 = 300.0 * std::pow(70.0, tone);  // 300 Hz .. 21 kHz
        const double fcTail = std::pow(fc0, 1 - tailTone) * std::pow(160.0, tailTone);
        const double T = std::max(0.02, pitchDecay * 1.5);
        double z1 = 0, z2 = 0;
        for (int i = 0; i < n; ++i) {
            const double u = std::min(1.0, (i / osr) / T);
            const double fc = std::min(osr * 0.45, fc0 * std::pow(fcTail / fc0, u));
            const double a = 1.0 - std::exp(-2 * kPi * fc / osr);
            z1 += a * (x[i] - z1);
            z2 += a * (z1 - z2);
            x[i] = z2;
        }
    }

    // courbe de volume dessinée sur un temps (au-delà : dernière valeur)
    if (!flat) {
        double g = shape[0];
        for (int i = 0; i < n; ++i) {
            const double pos = (i / osr) / beat * SC_K_SHAPE_POINTS;
            if (pos >= SC_K_SHAPE_POINTS - 1) g = shape[SC_K_SHAPE_POINTS - 1];
            else {
                const int k = static_cast<int>(pos);
                const double target = shape[k] + (shape[k + 1] - shape[k]) * (pos - k);
                g += (target - g) * 0.02;  // lissage léger : pas de clic aux cassures de la courbe
            }
            x[i] *= g;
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
