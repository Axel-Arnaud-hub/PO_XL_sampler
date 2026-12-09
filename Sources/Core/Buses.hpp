// Bus d'effets : reverb algorithmique, delay à bande et reverb à convolution.
// Les objets sont créés sur le thread UI (allocations), puis seulement lus et
// calculés par le thread audio (aucune allocation dans process).
#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

#include "DSP.hpp"

namespace dsp {

// ---------------------------------------------------------------------------
// FFT complexe radix 2, tables précalculées (utilisable en temps réel).
struct FFT {
    int n = 0;
    std::vector<int> rev;
    std::vector<float> cosT, sinT;

    void init(int size) {
        n = size;
        int bits = 0;
        while ((1 << bits) < n) ++bits;
        rev.assign(n, 0);
        for (int i = 0; i < n; ++i) {
            int r = 0;
            for (int b = 0; b < bits; ++b)
                if (i & (1 << b)) r |= 1 << (bits - 1 - b);
            rev[i] = r;
        }
        cosT.resize(n / 2);
        sinT.resize(n / 2);
        for (int i = 0; i < n / 2; ++i) {
            cosT[i] = static_cast<float>(std::cos(2.0 * 3.14159265358979323846 * i / n));
            sinT[i] = static_cast<float>(-std::sin(2.0 * 3.14159265358979323846 * i / n));
        }
    }
    void transform(float *re, float *im, bool inverse) const {
        for (int i = 0; i < n; ++i)
            if (i < rev[i]) {
                std::swap(re[i], re[rev[i]]);
                std::swap(im[i], im[rev[i]]);
            }
        for (int len = 2; len <= n; len <<= 1) {
            const int half = len / 2, step = n / len;
            for (int i = 0; i < n; i += len)
                for (int k = 0; k < half; ++k) {
                    const float wr = cosT[k * step], wi = inverse ? -sinT[k * step] : sinT[k * step];
                    const int a = i + k, b = a + half;
                    const float tr = re[b] * wr - im[b] * wi, ti = re[b] * wi + im[b] * wr;
                    re[b] = re[a] - tr;
                    im[b] = im[a] - ti;
                    re[a] += tr;
                    im[a] += ti;
                }
        }
        if (inverse) {
            const float s = 1.0f / n;
            for (int i = 0; i < n; ++i) {
                re[i] *= s;
                im[i] *= s;
            }
        }
    }
};

// ---------------------------------------------------------------------------
// Réponse impulsionnelle découpée en partitions, prête pour la convolution.
struct ConvIR {
    static constexpr int B = 512, N = 1024, K = B + 1;
    int parts = 0;
    std::vector<float> hr[2], hi[2];  // parts * K, canal gauche et droit

    void build(const float *left, const float *right, int frames) {
        parts = std::max(1, (frames + B - 1) / B);
        FFT fft;
        fft.init(N);
        std::vector<float> re(N), im(N);
        for (int ch = 0; ch < 2; ++ch) {
            const float *src = ch == 0 ? left : (right ? right : left);
            hr[ch].assign(static_cast<size_t>(parts) * K, 0.0f);
            hi[ch].assign(static_cast<size_t>(parts) * K, 0.0f);
            for (int p = 0; p < parts; ++p) {
                std::fill(re.begin(), re.end(), 0.0f);
                std::fill(im.begin(), im.end(), 0.0f);
                for (int i = 0; i < B; ++i) {
                    const int k = p * B + i;
                    if (k < frames) re[i] = src[k];
                }
                fft.transform(re.data(), im.data(), false);
                for (int k = 0; k < K; ++k) {
                    hr[ch][static_cast<size_t>(p) * K + k] = re[k];
                    hi[ch][static_cast<size_t>(p) * K + k] = im[k];
                }
            }
        }
    }
};

// Convolution partitionnée uniforme (overlap-save), latence B samples.
// Le calcul des partitions anciennes est étalé entre deux blocs : pas de pic de charge.
struct Convolver {
    static constexpr int B = ConvIR::B, N = ConvIR::N, K = ConvIR::K;
    FFT fft;
    int maxParts = 0;
    std::vector<float> xr, xi;          // spectres des blocs d'entrée (anneau de maxParts)
    int newest = -1;                    // index du dernier bloc dans l'anneau
    std::vector<float> accR[2], accI[2];
    std::vector<float> prev, cur, out[2], re, im;
    int pos = 0, done = 1;
    const ConvIR *ir = nullptr;

    void init(int maxIrFrames) {
        fft.init(N);
        maxParts = std::max(1, (maxIrFrames + B - 1) / B);
        xr.assign(static_cast<size_t>(maxParts) * K, 0.0f);
        xi.assign(static_cast<size_t>(maxParts) * K, 0.0f);
        for (int c = 0; c < 2; ++c) {
            accR[c].assign(K, 0.0f);
            accI[c].assign(K, 0.0f);
            out[c].assign(B, 0.0f);
        }
        prev.assign(B, 0.0f);
        cur.assign(B, 0.0f);
        re.assign(N, 0.0f);
        im.assign(N, 0.0f);
        newest = -1;
        pos = 0;
        done = 1;
    }

    // ajoute la partition p (>= 1) au spectre de la prochaine sortie : bloc d'entrée (newest - (p - 1))
    void accumulate(int p) {
        const int parts = std::min(ir->parts, maxParts);
        if (p >= parts || newest < 0) return;
        const int slot = ((newest - (p - 1)) % maxParts + maxParts) % maxParts;
        const float *x0 = &xr[static_cast<size_t>(slot) * K], *x1 = &xi[static_cast<size_t>(slot) * K];
        for (int c = 0; c < 2; ++c) {
            const float *h0 = &ir->hr[c][static_cast<size_t>(p) * K], *h1 = &ir->hi[c][static_cast<size_t>(p) * K];
            float *a0 = accR[c].data(), *a1 = accI[c].data();
            for (int k = 0; k < K; ++k) {
                a0[k] += x0[k] * h0[k] - x1[k] * h1[k];
                a1[k] += x0[k] * h1[k] + x1[k] * h0[k];
            }
        }
    }

    void resetState() {
        std::fill(xr.begin(), xr.end(), 0.0f);
        std::fill(xi.begin(), xi.end(), 0.0f);
        for (int c = 0; c < 2; ++c) {
            std::fill(accR[c].begin(), accR[c].end(), 0.0f);
            std::fill(accI[c].begin(), accI[c].end(), 0.0f);
            std::fill(out[c].begin(), out[c].end(), 0.0f);
        }
        newest = -1;
        done = 1;
    }

    // entrée mono, sortie stéréo
    void process(const float *in, float *outL, float *outR, int frames, const ConvIR *newIr) {
        if (newIr != ir) {
            ir = newIr;
            resetState();
        }
        if (!ir) {
            for (int i = 0; i < frames; ++i) outL[i] = outR[i] = 0.0f;
            return;
        }
        const int parts = std::min(ir->parts, maxParts);
        int i = 0;
        while (i < frames) {
            const int n = std::min(frames - i, B - pos);
            for (int k = 0; k < n; ++k) {
                cur[pos + k] = in[i + k];
                outL[i + k] = out[0][pos + k];
                outR[i + k] = out[1][pos + k];
            }
            pos += n;
            i += n;
            // partitions anciennes, au prorata de l'avancement dans le bloc
            const int target = 1 + static_cast<int>(static_cast<int64_t>(parts - 1) * pos / B);
            while (done < target) accumulate(done++);
            if (pos == B) {
                // bloc complet : spectre de [précédent, courant]
                for (int k = 0; k < B; ++k) {
                    re[k] = prev[k];
                    re[B + k] = cur[k];
                }
                std::fill(im.begin(), im.end(), 0.0f);
                fft.transform(re.data(), im.data(), false);
                newest = (newest + 1) % maxParts;
                float *x0 = &xr[static_cast<size_t>(newest) * K], *x1 = &xi[static_cast<size_t>(newest) * K];
                for (int k = 0; k < K; ++k) {
                    x0[k] = re[k];
                    x1[k] = im[k];
                }
                for (int c = 0; c < 2; ++c) {
                    const float *h0 = &ir->hr[c][0], *h1 = &ir->hi[c][0];
                    for (int k = 0; k < K; ++k) {
                        re[k] = accR[c][k] + x0[k] * h0[k] - x1[k] * h1[k];
                        im[k] = accI[c][k] + x0[k] * h1[k] + x1[k] * h0[k];
                    }
                    for (int k = 1; k < B; ++k) {  // symétrie hermitienne
                        re[N - k] = re[k];
                        im[N - k] = -im[k];
                    }
                    fft.transform(re.data(), im.data(), true);
                    for (int k = 0; k < B; ++k) out[c][k] = re[B + k];
                    std::fill(accR[c].begin(), accR[c].end(), 0.0f);
                    std::fill(accI[c].begin(), accI[c].end(), 0.0f);
                }
                std::swap(prev, cur);
                pos = 0;
                done = 1;
            }
        }
    }
};

// ---------------------------------------------------------------------------
// Reverb algorithmique : diffusion d'entrée (4 passe-tout), réseau de 8 lignes
// mélangées par une matrice de Hadamard, amortissement des aigus dans la boucle,
// lignes modulées (queue plus vivante, sans métal), taille variable sans clic.
struct FDNReverb {
    static constexpr int L = 8;
    float sr = 48000;
    std::vector<float> line[L];
    int size[L]{}, w[L]{};
    float curLen[L]{}, target[L]{}, g[L]{}, lpz[L]{};
    float dampA = 0.5f;
    struct AP {
        std::vector<float> b;
        int pos = 0;
        inline float process(float x, float c) {
            const float d = b[pos];
            const float y = d - c * x;
            b[pos] = x + c * y;
            if (++pos >= static_cast<int>(b.size())) pos = 0;
            return y;
        }
    } ap[4];
    std::vector<float> pre;
    int preW = 0;
    float preLen = 0;
    float lfo[4]{}, lfoInc[4]{};
    float rt60 = 2.4f, diffusion = 0.7f, mod = 0.3f;
    bool freeze = false;
    // shimmer : la sortie, montée d'une octave, est réinjectée dans l'entrée ; chaque tour ajoute une octave
    PitchShifter shim;
    float shimmer = 0, shimGain = 0, shimFb = 0, shimHp = 0, shimLp = 0, shimHpA = 0, shimLpA = 0;

    void init(float rate) {
        sr = rate;
        static const float base[L] = {1153, 1327, 1559, 1801, 2053, 2311, 2633, 2939};
        for (int i = 0; i < L; ++i) {
            size[i] = static_cast<int>(base[i] * 2.0f * sr / 48000.0f) + 64;
            line[i].assign(size[i], 0.0f);
            w[i] = 0;
            curLen[i] = target[i] = base[i] * sr / 48000.0f;
            lpz[i] = 0;
        }
        static const int apLen[4] = {142, 107, 379, 277};
        for (int i = 0; i < 4; ++i) {
            ap[i].b.assign(std::max(4, static_cast<int>(apLen[i] * sr / 29761.0f)), 0.0f);
            ap[i].pos = 0;
        }
        pre.assign(static_cast<size_t>(0.3f * sr) + 4, 0.0f);
        preW = 0;
        static const float rates[4] = {0.13f, 0.21f, 0.29f, 0.37f};
        for (int i = 0; i < 4; ++i) {
            lfo[i] = 0.25f * i;
            lfoInc[i] = rates[i] / sr;
        }
        shim.init(sr, 90.0f);
        shim.setSemitones(12.0f);
        shimHpA = 1.0f - std::exp(-2.0f * kPi * 300.0f / sr);
        shimLpA = 1.0f - std::exp(-2.0f * kPi * 6500.0f / sr);
        setParams(0.5f, 2.4f, 20.0f, 0.35f, 0.7f, 0.3f, false, 0.0f);
    }

    void setParams(float sizeAmt, float decay, float predelayMs, float damp, float diff, float modAmt, bool frz,
                   float shimmerAmt = 0.0f) {
        shimmer = clampf(shimmerAmt, 0.0f, 1.0f);
        static const float base[L] = {1153, 1327, 1559, 1801, 2053, 2311, 2633, 2939};
        const float scale = (0.35f + 1.6f * clampf(sizeAmt, 0.0f, 1.0f)) * sr / 48000.0f;
        for (int i = 0; i < L; ++i) target[i] = std::min(base[i] * scale, static_cast<float>(size[i] - 40));
        rt60 = clampf(decay, 0.2f, 60.0f);
        // queue très longue : on réinjecte un peu moins pour que l'octave ne s'accumule pas sans fin
        shimGain = 0.55f * shimmer * std::sqrt(std::min(1.0f, 15.0f / rt60));
        for (int i = 0; i < L; ++i) g[i] = std::pow(10.0f, -3.0f * target[i] / (rt60 * sr));
        preLen = clampf(predelayMs, 0.0f, 250.0f) * 0.001f * sr;
        const float fc = 18000.0f * std::pow(0.025f, clampf(damp, 0.0f, 1.0f));  // 18 kHz .. 450 Hz
        dampA = 1.0f - std::exp(-2.0f * kPi * fc / sr);
        diffusion = clampf(diff, 0.0f, 1.0f);
        mod = clampf(modAmt, 0.0f, 1.0f);
        freeze = frz;
    }

    inline float readFrac(const std::vector<float> &b, int wpos, float d) const {
        float rp = static_cast<float>(wpos) - d;
        const int n = static_cast<int>(b.size());
        while (rp < 0) rp += n;
        const int i0 = static_cast<int>(rp);
        const float t = rp - i0;
        const float a = b[i0 % n], c = b[(i0 + 1) % n];
        return a + (c - a) * t;
    }

    inline void process(float inL, float inR, float &outL, float &outR) {
        // pré-délai
        const int pn = static_cast<int>(pre.size());
        pre[preW] = 0.5f * (inL + inR);
        float x = preLen < 1.0f ? pre[preW] : readFrac(pre, preW, preLen);
        if (++preW >= pn) preW = 0;
        if (freeze) x = 0;
        else if (shimmer > 0.001f) x += std::tanh(shimFb * shimGain * 1.6f) / 1.6f;
        // diffusion d'entrée
        const float c = 0.75f * diffusion;
        for (auto &a : ap) x = a.process(x, c);

        float y[L];
        for (int i = 0; i < L; ++i) {
            curLen[i] += 0.0002f * (target[i] - curLen[i]);
            float d = curLen[i];
            if (i < 4) {
                lfo[i] += lfoInc[i];
                if (lfo[i] >= 1.0f) lfo[i] -= 1.0f;
                d += mod * 0.0004f * sr * std::sin(2.0f * kPi * lfo[i]);
            }
            y[i] = readFrac(line[i], w[i], d);
        }
        // matrice de Hadamard 8x8 (rapide), normalisée
        float h[L];
        for (int i = 0; i < L; ++i) h[i] = y[i];
        for (int len = 1; len < L; len <<= 1)
            for (int i = 0; i < L; i += 2 * len)
                for (int j = i; j < i + len; ++j) {
                    const float a = h[j], b = h[j + len];
                    h[j] = a + b;
                    h[j + len] = a - b;
                }
        const float norm = 0.35355339f;  // 1/sqrt(8)
        for (int i = 0; i < L; ++i) {
            float v = h[i] * norm;
            if (!freeze) {
                lpz[i] += dampA * (v - lpz[i]);
                v = lpz[i] * g[i];
            }
            v += (i & 1) ? -x : x;
            line[i][w[i]] = v;
            if (++w[i] >= size[i]) w[i] = 0;
        }
        outL = 0.5f * (y[0] + y[2] + y[4] + y[6]);
        outR = 0.5f * (y[1] + y[3] + y[5] + y[7]);
        if (shimmer > 0.001f || shimFb != 0.0f) {
            float sl, sr2;
            shim.write(outL, outR);
            shim.process(sl, sr2);
            shim.advance();
            const float m = 0.5f * (sl + sr2);
            shimLp += shimLpA * (m - shimLp);       // pas d'aigus qui sifflent
            shimHp += shimHpA * (shimLp - shimHp);  // ni de grave qui s'accumule
            shimFb = shimmer > 0.001f ? shimLp - shimHp : 0.0f;
        }
    }
};

// ---------------------------------------------------------------------------
// Delay à bande : temps lissé, wow & flutter, saturation et filtres dans la boucle,
// ping-pong. Une réinjection au-delà de 100 % s'emballe mais reste tenue par la saturation.
struct TapeDelay {
    float sr = 48000;
    std::vector<float> bl, br;
    int size = 1, w = 0;
    float time = 12000, target = 12000;
    OnePole lpL, lpR, hpL, hpR;
    float wow = 0, flutter = 0;

    void init(float rate, float maxSeconds = 4.0f) {
        sr = rate;
        size = static_cast<int>(sr * maxSeconds) + 8;
        bl.assign(size, 0.0f);
        br.assign(size, 0.0f);
        w = 0;
        setFilters(80, 9000);
    }
    void setFilters(float lowcut, float highcut) {
        lpL.set(highcut, sr);
        lpR.set(highcut, sr);
        hpL.set(lowcut, sr);
        hpR.set(lowcut, sr);
    }
    inline float read(const std::vector<float> &b, float d) const {
        float rp = static_cast<float>(w) - d;
        while (rp < 0) rp += size;
        const int i = static_cast<int>(rp);
        const float t = rp - i;
        return b[i % size] + (b[(i + 1) % size] - b[i % size]) * t;
    }
    inline void process(float inL, float inR, float feedback, bool pingpong, float modAmt, float drive,
                        float &outL, float &outR) {
        time += 0.0004f * (target - time);
        wow += 0.6f / sr;
        if (wow >= 1) wow -= 1;
        flutter += 5.7f / sr;
        if (flutter >= 1) flutter -= 1;
        const float m = modAmt * (0.0025f * sr * std::sin(2 * kPi * wow) + 0.00025f * sr * std::sin(2 * kPi * flutter));
        const float d = clampf(time + m, 2.0f, static_cast<float>(size - 4));
        float yl = read(bl, d), yr = read(br, d);
        // filtres dans la boucle : passe-bas puis passe-haut
        float fl = lpL.process(yl), fr = lpR.process(yr);
        fl -= hpL.process(fl);
        fr -= hpR.process(fr);
        const float k = 1.0f + 4.0f * drive;
        auto sat = [&](float v) { return std::tanh(v * k) / k * (1.0f + 0.3f * drive); };
        fl *= feedback;
        fr *= feedback;
        if (pingpong) {
            bl[w] = sat(0.5f * (inL + inR) + fr);
            br[w] = sat(fl);
        } else {
            bl[w] = sat(inL + fl);
            br[w] = sat(inR + fr);
        }
        if (++w >= size) w = 0;
        outL = yl;
        outR = yr;
    }
};

// ---------------------------------------------------------------------------
// Générateur de réponses impulsionnelles intégrées (bruit filtré à décroissance
// différente selon la fréquence, premières réflexions, caractères dédiés).
inline int makeIR(int type, float seconds, float sr, float *outL, float *outR, int maxFrames, uint32_t seed = 12345) {
    const int n = std::min(maxFrames, std::max(64, static_cast<int>(seconds * sr)));
    uint32_t s = seed;
    auto rnd = [&]() {  // xorshift, -1..1
        s ^= s << 13;
        s ^= s >> 17;
        s ^= s << 5;
        return (s & 0xFFFFFF) / 8388607.5f - 1.0f;
    };
    // durée de la queue (RT60) dans le grave, le médium et l'aigu, et caractère
    float rtLo = 2.0f, rtMid = 1.8f, rtHi = 1.0f, er = 0.6f, build = 0.01f;
    switch (type) {
        case 0: rtLo = 0.8f; rtMid = 0.7f; rtHi = 0.4f; er = 1.0f; build = 0.004f; break;   // pièce
        case 1: rtLo = 3.2f; rtMid = 2.6f; rtHi = 1.4f; er = 0.6f; build = 0.02f; break;    // hall
        case 2: rtLo = 2.2f; rtMid = 2.4f; rtHi = 2.0f; er = 0.0f; build = 0.002f; break;   // plate
        case 3: rtLo = 7.0f; rtMid = 5.5f; rtHi = 2.5f; er = 0.5f; build = 0.06f; break;    // cathédrale
        case 4: rtLo = 2.5f; rtMid = 2.2f; rtHi = 1.2f; er = 0.0f; build = 0.001f; break;   // ressort
        case 5: rtLo = 3.0f; rtMid = 3.0f; rtHi = 2.6f; er = 0.0f; build = 0.001f; break;   // tôle
        case 6: rtLo = 1.6f; rtMid = 1.2f; rtHi = 0.3f; er = 0.3f; build = 0.01f; break;    // lo-fi
        case 7: rtLo = 2.6f; rtMid = 2.2f; rtHi = 1.2f; er = 0.0f; build = 0.02f; break;    // inversée
        default: break;
    }
    const float sc = seconds / std::max(0.1f, rtMid * 1.2f);  // la durée demandée étire la queue
    rtLo *= sc; rtMid *= sc; rtHi *= sc;
    OnePole sl[2], sh[2];
    for (int c = 0; c < 2; ++c) {
        sl[c].set(300, sr);
        sh[c].set(3000, sr);
    }
    // résonances de la tôle et du ressort
    const float metalF[6] = {311, 467, 733, 1021, 1597, 2333};
    float mPh[6]{}, sprPh = 0;
    for (int i = 0; i < n; ++i) {
        const float t = i / sr;
        const float att = 1.0f - std::exp(-t / build);
        for (int c = 0; c < 2; ++c) {
            float x = rnd();
            const float lo = sl[c].process(x);
            const float hiPart = x - sh[c].process(x);
            const float mid = x - lo - hiPart;
            float v = lo * std::exp(-6.9f * t / rtLo) + mid * std::exp(-6.9f * t / rtMid) + hiPart * std::exp(-6.9f * t / rtHi);
            v *= att;
            if (type == 5) {  // tôle : résonances inharmoniques
                float r = 0;
                for (int k = 0; k < 6; ++k) {
                    mPh[k] += metalF[k] * (1.0f + 0.003f * c) / sr;
                    r += std::sin(2 * kPi * mPh[k]) * std::exp(-t * (1.2f + 0.3f * k));
                }
                v = 0.6f * v + 0.08f * r * (0.5f + 0.5f * rnd());
            }
            if (type == 4) {  // ressort : chirp descendant qui revient toutes les 33 ms
                const float period = 0.033f;
                const float tp = std::fmod(t, period) / period;
                if (c == 0) sprPh += (2600.0f - 2200.0f * tp) / sr;
                v = 0.5f * v + 0.35f * std::sin(2 * kPi * (sprPh + 0.25f * c)) * std::exp(-6.9f * t / rtMid) * (1.0f - tp);
            }
            if (type == 6) v = std::round(v * 24.0f) / 24.0f * 0.8f + 0.2f * v;  // lo-fi : grain
            (c == 0 ? outL : outR)[i] = v;
        }
    }
    // premières réflexions (rares, fortes, décorrélées)
    if (er > 0) {
        for (int k = 0; k < 14; ++k) {
            const float t = 0.004f + 0.07f * (0.5f + 0.5f * rnd()) * (k + 1) / 14.0f;
            const int p = static_cast<int>(t * sr);
            if (p >= n) continue;
            const float a = er * 0.6f * std::exp(-t * 12.0f) * (rnd() > 0 ? 1.0f : -1.0f);
            outL[p] += a;
            const int pr = std::min(n - 1, p + static_cast<int>(0.0007f * sr * (1 + k % 3)));
            outR[pr] += a * 0.9f;
        }
    }
    if (type == 7) {  // inversée : la queue monte au lieu de descendre
        std::reverse(outL, outL + n);
        std::reverse(outR, outR + n);
    }
    // fondu de fin et normalisation de l'énergie
    const int fade = std::min(n, static_cast<int>(0.05f * sr));
    for (int i = 0; i < fade; ++i) {
        const float g = static_cast<float>(i) / fade;
        outL[n - 1 - i] *= g;
        outR[n - 1 - i] *= g;
    }
    double e = 0;
    for (int i = 0; i < n; ++i) e += outL[i] * outL[i] + outR[i] * outR[i];
    const float gain = e > 0 ? static_cast<float>(std::sqrt(0.5 / e)) : 1.0f;
    for (int i = 0; i < n; ++i) {
        outL[i] *= gain;
        outR[i] *= gain;
    }
    return n;
}

}  // namespace dsp
