// Effets ajoutés : inserts de pad (EQ 3 bandes, compresseur, chorus, résonateur accordé)
// et briques des fx punch-in (wow). Tout est préalloué : aucune allocation dans process().
#pragma once

#include <cmath>
#include <cstdint>
#include <vector>

#include "DSP.hpp"

namespace dsp {

// Biquad RBJ (forme directe transposée II).
struct Biquad {
    float b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
    void setLowShelf(float fc, float db, float sr) { shelf(fc, db, sr, true); }
    void setHighShelf(float fc, float db, float sr) { shelf(fc, db, sr, false); }
    void setPeak(float fc, float db, float q, float sr) {
        const float A = std::pow(10.0f, db / 40.0f);
        const float w = 2.0f * kPi * clampf(fc, 20.0f, sr * 0.45f) / sr;
        const float al = std::sin(w) / (2.0f * q), c = std::cos(w);
        const float a0 = 1.0f + al / A;
        b0 = (1.0f + al * A) / a0;
        b1 = -2.0f * c / a0;
        b2 = (1.0f - al * A) / a0;
        a1 = -2.0f * c / a0;
        a2 = (1.0f - al / A) / a0;
    }
    void shelf(float fc, float db, float sr, bool low) {
        const float A = std::pow(10.0f, db / 40.0f);
        const float w = 2.0f * kPi * clampf(fc, 20.0f, sr * 0.45f) / sr;
        const float c = std::cos(w), s = std::sin(w);
        const float al = s / 2.0f * std::sqrt(2.0f);  // pente 1
        const float sq = 2.0f * std::sqrt(A) * al;
        float a0;
        if (low) {
            a0 = (A + 1) + (A - 1) * c + sq;
            b0 = A * ((A + 1) - (A - 1) * c + sq) / a0;
            b1 = 2 * A * ((A - 1) - (A + 1) * c) / a0;
            b2 = A * ((A + 1) - (A - 1) * c - sq) / a0;
            a1 = -2 * ((A - 1) + (A + 1) * c) / a0;
            a2 = ((A + 1) + (A - 1) * c - sq) / a0;
        } else {
            a0 = (A + 1) - (A - 1) * c + sq;
            b0 = A * ((A + 1) + (A - 1) * c + sq) / a0;
            b1 = -2 * A * ((A - 1) + (A + 1) * c) / a0;
            b2 = A * ((A + 1) + (A - 1) * c - sq) / a0;
            a1 = 2 * ((A - 1) - (A + 1) * c) / a0;
            a2 = ((A + 1) - (A - 1) * c - sq) / a0;
        }
    }
    inline float process(float x) {
        const float y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return y;
    }
};

// EQ 3 bandes stéréo : grave 100 Hz, médium balayable, aigu 8 kHz (±12 dB).
struct Eq3 {
    Biquad lo[2], mid[2], hi[2];
    float setLo = 99, setMid = 99, setFreq = -1, setHi = 99;
    bool active = false;
    void update(float loDb, float midDb, float freq, float hiDb, float sr) {
        if (loDb == setLo && midDb == setMid && freq == setFreq && hiDb == setHi) return;
        setLo = loDb; setMid = midDb; setFreq = freq; setHi = hiDb;
        for (int c = 0; c < 2; ++c) {
            lo[c].setLowShelf(100.0f, loDb, sr);
            mid[c].setPeak(freq, midDb, 0.9f, sr);
            hi[c].setHighShelf(8000.0f, hiDb, sr);
        }
        active = std::fabs(loDb) > 0.05f || std::fabs(midDb) > 0.05f || std::fabs(hiDb) > 0.05f;
    }
    inline void process(float &l, float &r) {
        l = hi[0].process(mid[0].process(lo[0].process(l)));
        r = hi[1].process(mid[1].process(lo[1].process(r)));
    }
};

// Compresseur stéréo lié. amount : seuil de −6 à −36 dB et rattrapage automatique ;
// punch : attaque de 0,5 ms (écrase) à 30 ms (laisse passer l'attaque).
struct Compressor {
    float env = 0, gr = 1;
    float atk = 0, rel = 0, thDb = 0, makeup = 1, setAmt = -1, setPunch = -1;
    void update(float amount, float punch, float sr) {
        if (amount == setAmt && punch == setPunch) return;
        setAmt = amount; setPunch = punch;
        const float atkMs = 0.5f * std::pow(60.0f, clampf(punch, 0.0f, 1.0f));
        atk = 1.0f - std::exp(-1.0f / (atkMs * 0.001f * sr));
        rel = 1.0f - std::exp(-1.0f / (0.12f * sr));
        thDb = -6.0f - 30.0f * clampf(amount, 0.0f, 1.0f);
        makeup = dbToGain((-thDb - 6.0f) * 0.75f * 0.72f);  // rattrapage partiel : le son compressé sort à peu près au même niveau
    }
    inline void process(float &l, float &r) {
        const float x = std::max(std::fabs(l), std::fabs(r));
        env += (x - env) * (x > env ? atk : rel);
        float g = 1.0f;
        if (env > 1e-6f) {
            const float db = 20.0f * std::log10(env);
            if (db > thDb) g = dbToGain((thDb - db) * 0.75f);  // ratio 4:1
        }
        gr = g;
        l *= g * makeup;
        r *= g * makeup;
    }
};

// Chorus stéréo à deux voix (12 à 24 ms), phases opposées à gauche et à droite.
struct Chorus {
    static constexpr int kSize = 4096;
    float bl[kSize]{}, br[kSize]{};
    int w = 0;
    float ph = 0;
    inline float read(const float *b, float d) const {
        float rp = static_cast<float>(w) - d;
        while (rp < 0) rp += kSize;
        const int i = static_cast<int>(rp);
        const float t = rp - i;
        return b[i & (kSize - 1)] + (b[(i + 1) & (kSize - 1)] - b[i & (kSize - 1)]) * t;
    }
    inline void process(float &l, float &r, float mix, float rate, float sr) {
        bl[w] = l;
        br[w] = r;
        ph += rate / sr;
        if (ph >= 1.0f) ph -= 1.0f;
        const float base = 0.018f * sr, depth = 0.004f * sr;
        const float s1 = std::sin(2.0f * kPi * ph), s2 = std::sin(2.0f * kPi * (ph + 0.33f));
        const float wl = 0.5f * (read(bl, base + depth * s1) + read(br, base - 0.6f * depth * s2));
        const float wr = 0.5f * (read(br, base - depth * s1) + read(bl, base + 0.6f * depth * s2));
        w = (w + 1) & (kSize - 1);
        l = l * (1.0f - 0.5f * mix) + wl * mix;
        r = r * (1.0f - 0.5f * mix) + wr * mix;
    }
};

// Résonateur : trois filtres en peigne accordés sur des notes (fondamentale, tierce, quinte
// de la gamme), amortis dans la boucle. Le son du pad les excite et ils sonnent comme des cordes.
struct Resonator {
    static constexpr int kSize = 4096;
    float buf[3][kSize]{};
    float damp[3]{};
    int w = 0;
    float len[3] = {500, 400, 330};
    float inGain = 6.0f, dampK = 0.8f, outGain = 0.3f;
    inline void process(float &l, float &r, float mix, float decay, const float *freqs, float sr) {
        const float in = 0.5f * (l + r) * inGain;
        const float dc = clampf(decay, 0.0f, 1.0f);
        const float fb = 0.95f + 0.0495f * dc;
        dampK = 0.55f + 0.4f * dc;  // plus la résonance est longue, moins elle perd d'aigus
        float out[3];
        for (int k = 0; k < 3; ++k) {
            const float target = clampf(sr / std::max(20.0f, freqs[k]), 2.0f, kSize - 4.0f);
            len[k] += (target - len[k]) * 0.002f;
            float rp = static_cast<float>(w) - len[k];
            while (rp < 0) rp += kSize;
            const int i = static_cast<int>(rp);
            const float t = rp - i;
            const float y = buf[k][i & (kSize - 1)] + (buf[k][(i + 1) & (kSize - 1)] - buf[k][i & (kSize - 1)]) * t;
            damp[k] += (y - damp[k]) * dampK;  // perte d'aigus à chaque aller-retour
            buf[k][w] = std::tanh(in + fb * damp[k]);
            out[k] = y;
        }
        w = (w + 1) & (kSize - 1);
        const float wet = (out[0] + 0.8f * out[1] + 0.8f * out[2]) * outGain;
        l = l * (1.0f - 0.5f * mix) + wet * mix;
        r = r * (1.0f - 0.5f * mix) + wet * mix;
    }
};

// Compresseur multibande montant / descendant façon OTT : 3 bandes (coupures 88 Hz et 2,5 kHz,
// Linkwitz-Riley 24 dB), chaque bande est compressée vers le bas au-dessus d'un seuil et remontée
// en dessous d'un autre. Réglages : depth (mix), time, in, out, upward, downward, gain de chaque bande.
struct OttBand {
    float env = 0, atk = 0, rel = 0;
};
struct Ott {
    SVF lp1a[2], lp1b[2], hp1a[2], hp1b[2];   // coupure 1 (88 Hz)
    SVF lp2a[2], lp2b[2], hp2a[2], hp2b[2];   // coupure 2 (2,5 kHz) sur le haut
    SVF apLa[2], apLb[2], apHa[2], apHb[2];   // passe-tout du grave (aligne les phases avec la coupure 2)
    OttBand band[3];
    float setTime = -1, sr = 48000;
    bool ready = false;
    void init(float sampleRate) {
        sr = sampleRate;
        for (int c = 0; c < 2; ++c) {
            for (SVF *f : {&lp1a[c], &lp1b[c], &hp1a[c], &hp1b[c]}) f->set(88.0f, 0.7071f, sr);
            for (SVF *f : {&lp2a[c], &lp2b[c], &hp2a[c], &hp2b[c], &apLa[c], &apLb[c], &apHa[c], &apHb[c]})
                f->set(2500.0f, 0.7071f, sr);
        }
        ready = true;
    }
    void setTimeScale(float time) {
        if (time == setTime) return;
        setTime = time;
        const float k = std::pow(10.0f, 2.0f * clampf(time, 0.0f, 1.0f) - 1.0f);  // ×0,1 .. ×10, ×1 au milieu
        const float atkMs[3] = {47.8f, 22.4f, 13.5f}, relMs[3] = {282.0f, 282.0f, 132.0f};  // grave, médium, aigu
        for (int b = 0; b < 3; ++b) {
            band[b].atk = 1.0f - std::exp(-1.0f / (std::max(0.05f, atkMs[b] * k) * 0.001f * sr));
            band[b].rel = 1.0f - std::exp(-1.0f / (std::max(1.0f, relMs[b] * k) * 0.001f * sr));
        }
    }
    static inline float lp(SVF &a, SVF &b, float x) { float l, h; a.process(x, l, h); float l2; b.process(l, l2, h); return l2; }
    static inline float hp(SVF &a, SVF &b, float x) { float l, h; a.process(x, l, h); float h2; b.process(h, l, h2); return h2; }
    // depth 0..1, upward / downward 0..1, gains en linéaire (in, out, bandes)
    inline void process(float &l, float &r, float depth, float up, float down, float inG, float outG, const float *bandG) {
        float bl[3], br[3];
        float x[2] = {l * inG, r * inG};
        float bands[2][3];
        for (int c = 0; c < 2; ++c) {
            const float lo = lp(lp1a[c], lp1b[c], x[c]);
            const float rest = hp(hp1a[c], hp1b[c], x[c]);
            const float mid = lp(lp2a[c], lp2b[c], rest);
            const float hi = hp(hp2a[c], hp2b[c], rest);
            const float loA = lp(apLa[c], apLb[c], lo) + hp(apHa[c], apHb[c], lo);
            bands[c][0] = loA;
            bands[c][1] = mid;
            bands[c][2] = hi;
        }
        // seuils (dB) : descendant / montant, par bande ; ratios 66:1 et 4,2:1 comme OTT
        const float thDown[3] = {-33.8f, -30.2f, -35.5f}, thUp[3] = {-40.8f, -41.8f, -40.8f};
        for (int b = 0; b < 3; ++b) {
            OttBand &bd = band[b];
            const float a = std::max(std::fabs(bands[0][b]), std::fabs(bands[1][b]));
            bd.env += (a - bd.env) * (a > bd.env ? bd.atk : bd.rel);
            const float lev = 20.0f * std::log10(std::max(1e-6f, bd.env));
            float gDb = 0;
            if (lev > thDown[b]) gDb += (thDown[b] - lev) * (1.0f - 1.0f / 66.7f) * down;
            if (lev < thUp[b]) {
                // on ne remonte pas le silence : au-dessous de −70 dB la remontée s'efface
                const float floorW = clampf((lev + 80.0f) / 10.0f, 0.0f, 1.0f);
                gDb += std::min(24.0f, (thUp[b] - lev) * (1.0f - 1.0f / 4.17f)) * up * floorW;
            }
            // rattrapage : une bande à −12 dB ressort à −12 dB (à 100 %, tout est ramené vers ce niveau)
            const float g = dbToGain(gDb + (-12.0f - thDown[b])) * bandG[b];
            bl[b] = bands[0][b] * g;
            br[b] = bands[1][b] * g;
        }
        const float wl = (bl[0] + bl[1] + bl[2]) * outG, wr = (br[0] + br[1] + br[2]) * outG;
        l += (wl - l) * depth;
        r += (wr - r) * depth;
    }
};

// Wow & flutter : lecture d'une ligne courte à retard modulé (ondulation lente + scintillement).
struct Wow {
    static constexpr int kSize = 8192;
    float bl[kSize]{}, br[kSize]{};
    int w = 0;
    double ph1 = 0, ph2 = 0;
    inline void process(float &l, float &r, float mix, float depth, float sr) {
        bl[w] = l;
        br[w] = r;
        ph1 += 0.55 / sr;
        ph2 += 6.5 / sr;
        if (ph1 >= 1) ph1 -= 1;
        if (ph2 >= 1) ph2 -= 1;
        const float d = (0.012f + depth * 0.009f * static_cast<float>(std::sin(2 * 3.14159265358979 * ph1)) +
                         depth * 0.0006f * static_cast<float>(std::sin(2 * 3.14159265358979 * ph2))) * sr;
        float rp = static_cast<float>(w) - d;
        while (rp < 0) rp += kSize;
        const int i = static_cast<int>(rp);
        const float t = rp - i;
        const float yl = bl[i & (kSize - 1)] + (bl[(i + 1) & (kSize - 1)] - bl[i & (kSize - 1)]) * t;
        const float yr = br[i & (kSize - 1)] + (br[(i + 1) & (kSize - 1)] - br[i & (kSize - 1)]) * t;
        w = (w + 1) & (kSize - 1);
        l += (yl - l) * mix;
        r += (yr - r) * mix;
    }
};

}  // namespace dsp
