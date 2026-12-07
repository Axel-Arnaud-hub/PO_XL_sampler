// Briques DSP du moteur. Tout est préalloué : aucune allocation dans process().
#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

namespace dsp {

constexpr float kPi = 3.14159265358979f;

inline float clampf(float x, float lo, float hi) { return std::min(hi, std::max(lo, x)); }
inline float dbToGain(float db) { return std::pow(10.0f, db / 20.0f); }

// Interpolation de Hermite 4 points (lecture de samples et lignes à retard).
inline float hermite(float xm1, float x0, float x1, float x2, float t) {
    const float c0 = x0;
    const float c1 = 0.5f * (x1 - xm1);
    const float c2 = xm1 - 2.5f * x0 + 2.0f * x1 - 0.5f * x2;
    const float c3 = 0.5f * (x2 - xm1) + 1.5f * (x0 - x1);
    return ((c3 * t + c2) * t + c1) * t + c0;
}

// Filtre d'état variable "TPT" (Cytomic). Gain unitaire dans le grave en passe-bas.
struct SVF {
    float ic1 = 0, ic2 = 0, a1 = 1, a2 = 0, a3 = 0, k = 1.414f;
    void reset() { ic1 = ic2 = 0; }
    void set(float fc, float q, float sr) {
        fc = clampf(fc, 10.0f, sr * 0.45f);
        const float g = std::tan(kPi * fc / sr);
        k = 1.0f / q;
        a1 = 1.0f / (1.0f + g * (g + k));
        a2 = g * a1;
        a3 = g * a2;
    }
    inline void process(float v0, float &lp, float &hp) {
        const float v3 = v0 - ic2;
        const float v1 = a1 * ic1 + a2 * v3;
        const float v2 = ic2 + a2 * ic1 + a3 * v3;
        ic1 = 2.0f * v1 - ic1;
        ic2 = 2.0f * v2 - ic2;
        lp = v2;
        hp = v0 - k * v1 - v2;
    }
};

// Saturation tanh avec anti-aliasing par antidérivée (ADAA, 1er ordre).
// Réduit fortement le repliement sans suréchantillonnage.
struct TanhADAA {
    float x1 = 0;
    static inline float F(float x) {  // log(cosh(x)), stable
        const float a = std::fabs(x);
        return a + std::log1p(std::exp(-2.0f * a)) - 0.693147181f;
    }
    inline float process(float x) {
        const float dx = x - x1;
        float y;
        if (std::fabs(dx) < 1e-4f) y = std::tanh(0.5f * (x + x1));
        else y = (F(x) - F(x1)) / dx;
        x1 = x;
        return y;
    }
};

// Filtre anti-DC (passe-haut ~5 Hz) : ne touche pas au sub.
struct DCBlock {
    float x1 = 0, y1 = 0, r = 0.9995f;
    void set(float sr) { r = 1.0f - (2.0f * kPi * 5.0f / sr); }
    inline float process(float x) {
        const float y = x - x1 + r * y1;
        x1 = x;
        y1 = y;
        return y;
    }
};

// Pitch shifter temps réel à deux têtes de lecture croisées (fenêtre de Hann).
struct PitchShifter {
    static constexpr int kSize = 16384;  // puissance de 2
    std::vector<float> bufL, bufR;
    int w = 0;
    float phase = 0;
    float ratio = 1;
    float window = 2400;  // en samples

    void init(float sr, float windowMs) {
        bufL.assign(kSize, 0.0f);
        bufR.assign(kSize, 0.0f);
        window = std::min(windowMs * 0.001f * sr, kSize / 2.0f - 8.0f);
    }
    void setSemitones(float s) { ratio = std::pow(2.0f, s / 12.0f); }
    inline float read(const std::vector<float> &b, float delay) const {
        const float rp = static_cast<float>(w) - delay;
        const float fl = std::floor(rp);
        const int i = static_cast<int>(fl);
        const float t = rp - fl;
        const int m = kSize - 1;
        return hermite(b[(i - 1) & m], b[i & m], b[(i + 1) & m], b[(i + 2) & m], t);
    }
    inline void write(float l, float r) {
        bufL[w] = l;
        bufR[w] = r;
    }
    inline void process(float &outL, float &outR) {
        phase += (1.0f - ratio) / window;
        phase -= std::floor(phase);
        float p2 = phase + 0.5f;
        p2 -= std::floor(p2);
        const float d1 = 4.0f + phase * window;
        const float d2 = 4.0f + p2 * window;
        const float g1 = 0.5f - 0.5f * std::cos(2.0f * kPi * phase);
        const float g2 = 1.0f - g1;
        outL = g1 * read(bufL, d1) + g2 * read(bufL, d2);
        outR = g1 * read(bufR, d1) + g2 * read(bufR, d2);
    }
    inline void advance() { w = (w + 1) & (kSize - 1); }
};

// Reverb FDN 8 lignes, matrice de Householder, amortissement des aigus.
struct Reverb {
    static constexpr int N = 8;
    std::vector<float> lines[N];
    int len[N]{}, pos[N]{};
    float g[N]{}, lp[N]{};
    float damp = 0.35f;
    std::vector<float> pre;
    int preLen = 1, prePos = 0;

    float srate = 48000;
    // Durée de la queue (RT60), sans réallocation : utilisable depuis le thread audio.
    void setDecay(float rt60) {
        rt60 = clampf(rt60, 0.2f, 20.0f);
        for (int i = 0; i < N; ++i) g[i] = std::pow(10.0f, -3.0f * len[i] / (rt60 * srate));
    }
    void init(float sr, float rt60 = 2.4f) {
        srate = sr;
        static const int base[N] = {1031, 1327, 1523, 1801, 2053, 2311, 2633, 2939};
        const float scale = sr / 48000.0f;
        for (int i = 0; i < N; ++i) {
            len[i] = std::max(16, static_cast<int>(base[i] * scale * 1.3f));
            lines[i].assign(len[i], 0.0f);
            pos[i] = 0;
            lp[i] = 0;
            g[i] = std::pow(10.0f, -3.0f * len[i] / (rt60 * sr));
        }
        preLen = std::max(1, static_cast<int>(0.02f * sr));
        pre.assign(preLen * 2, 0.0f);
        prePos = 0;
    }
    inline void process(float inL, float inR, float &outL, float &outR) {
        // pré-délai de 20 ms
        float dl = pre[prePos * 2], dr = pre[prePos * 2 + 1];
        pre[prePos * 2] = inL;
        pre[prePos * 2 + 1] = inR;
        if (++prePos >= preLen) prePos = 0;

        float y[N];
        float sum = 0;
        for (int i = 0; i < N; ++i) {
            y[i] = lines[i][pos[i]];
            sum += y[i];
        }
        sum *= 2.0f / N;
        outL = 0;
        outR = 0;
        for (int i = 0; i < N; ++i) {
            float v = (y[i] - sum) * g[i];
            lp[i] += (1.0f - damp) * (v - lp[i]);
            v = lp[i] + ((i & 1) ? dr : dl);
            lines[i][pos[i]] = v;
            if (++pos[i] >= len[i]) pos[i] = 0;
            if (i & 1) outR += y[i];
            else outL += y[i];
        }
        outL *= 0.35f;
        outR *= 0.35f;
    }
};

// Limiteur à anticipation (lookahead) : la crête est vue avant d'arriver,
// le gain descend progressivement, pas d'écrêtage audible.
struct Limiter {
    static constexpr int kMax = 512;
    float ceiling = 0.97f;  // environ -0,3 dBFS
    int L = 64;
    float relCoef = 0.999f;
    float env = 1.0f;
    float dl[kMax]{}, dr[kMax]{};
    int dpos = 0;
    // file monotone pour le minimum glissant
    float qv[kMax]{};
    int qi[kMax]{};
    int qh = 0, qt = 0, n = 0;
    float box[kMax]{};
    int bpos = 0;
    double boxSum = 0;

    void init(float sr) {
        L = std::min(kMax - 1, std::max(8, static_cast<int>(0.0015f * sr)));
        relCoef = std::exp(-1.0f / (0.08f * sr));
        env = 1.0f;
        dpos = qh = qt = n = bpos = 0;
        boxSum = L;
        for (int i = 0; i < kMax; ++i) {
            dl[i] = dr[i] = 0;
            box[i] = 1.0f;
        }
    }
    inline void process(float &l, float &r) {
        const float peak = std::max(std::fabs(l), std::fabs(r));
        const float target = peak > ceiling ? ceiling / peak : 1.0f;
        if (target < env) env = target;
        else env = target + (env - target) * relCoef;

        // minimum glissant sur L échantillons
        while (qt != qh && qv[(qt - 1 + kMax) % kMax] >= env) qt = (qt - 1 + kMax) % kMax;
        qv[qt] = env;
        qi[qt] = n;
        qt = (qt + 1) % kMax;
        while (qi[qh] <= n - L) qh = (qh + 1) % kMax;
        const float held = qv[qh];
        ++n;
        if (n > (1 << 30)) {  // évite le débordement de l'index
            for (int i = qh; i != qt; i = (i + 1) % kMax) qi[i] -= (1 << 29);
            n -= (1 << 29);
        }

        // moyenne glissante sur L échantillons : rampe douce
        boxSum += held - box[bpos];
        box[bpos] = held;
        bpos = (bpos + 1) % L;
        const float gain = static_cast<float>(boxSum / L);

        // retard de L échantillons sur le signal
        const float ol = dl[dpos], orr = dr[dpos];
        dl[dpos] = l;
        dr[dpos] = r;
        dpos = (dpos + 1) % L;

        l = clampf(ol * gain, -ceiling, ceiling);
        r = clampf(orr * gain, -ceiling, ceiling);
    }
};

// Saturations avec anti-aliasing par antidérivée (ADAA, 1er ordre), en double.
// type 1 : douce (tanh), 2 : lampe (asymétrique), 3 : écrêtage dur, 4 : repliement (sinus).
struct Shaper {
    double x1 = 0;
    static constexpr double kBias = 0.35;
    static double logcosh(double x) {
        const double a = std::fabs(x);
        return a + std::log1p(std::exp(-2.0 * a)) - 0.6931471805599453;
    }
    static double f(int type, double x) {
        switch (type) {
            case 1: return std::tanh(x);
            case 2: return std::tanh(x + kBias) - std::tanh(kBias);
            case 3: return x < -1 ? -1 : (x > 1 ? 1 : x);
            case 4: return std::sin(x);
            default: return x;
        }
    }
    static double F(int type, double x) {
        switch (type) {
            case 1: return logcosh(x);
            case 2: return logcosh(x + kBias) - x * std::tanh(kBias);
            case 3: return std::fabs(x) <= 1 ? 0.5 * x * x : std::fabs(x) - 0.5;
            case 4: return -std::cos(x);
            default: return 0.5 * x * x;
        }
    }
    inline float process(int type, float xf) {
        const double x = xf;
        const double dx = x - x1;
        double y;
        if (std::fabs(dx) < 1e-5) y = f(type, 0.5 * (x + x1));
        else y = (F(type, x) - F(type, x1)) / dx;
        x1 = x;
        return static_cast<float>(y);
    }
};

// Passe-bas à un pôle (tonalité).
struct OnePole {
    float z = 0, a = 1;
    void set(float fc, float sr) { a = 1.0f - std::exp(-2.0f * kPi * std::min(fc, sr * 0.49f) / sr); }
    inline float process(float x) {
        z += a * (x - z);
        return z;
    }
};

// Delay stéréo synchronisé au tempo, avec ping-pong et filtre dans la réinjection.
struct Delay {
    std::vector<float> bl, br;
    int size = 1, w = 0;
    float time = 1000;       // en samples, lissé
    float target = 1000;
    OnePole toneL, toneR;
    void init(float sr, float maxSeconds = 4.0f) {
        size = static_cast<int>(sr * maxSeconds) + 4;
        bl.assign(size, 0.0f);
        br.assign(size, 0.0f);
        w = 0;
        toneL.set(6000, sr);
        toneR.set(6000, sr);
    }
    inline float read(const std::vector<float> &b, float d) const {
        float rp = static_cast<float>(w) - d;
        while (rp < 0) rp += size;
        const int i = static_cast<int>(rp);
        const float t = rp - i;
        const float a = b[i % size], c = b[(i + 1) % size];
        return a + (c - a) * t;
    }
    inline void process(float inL, float inR, float feedback, bool pingpong, float &outL, float &outR) {
        time += 0.0005f * (target - time);  // glissement doux quand le tempo change
        const float d = clampf(time, 1.0f, static_cast<float>(size - 2));
        const float yl = read(bl, d), yr = read(br, d);
        const float fl = toneL.process(yl) * feedback, fr = toneR.process(yr) * feedback;
        if (pingpong) {
            bl[w] = std::tanh(0.5f * (inL + inR) + fr);
            br[w] = std::tanh(fl);
        } else {
            bl[w] = std::tanh(inL + fl);
            br[w] = std::tanh(inR + fr);
        }
        w = (w + 1) % size;
        outL = yl;
        outR = yr;
    }
};

}  // namespace dsp
