// Synthé de basse v2 : une voix, jouée en temps réel par le moteur.
// Caractère analogique :
//  - oscillateurs à bande limitée (polyBLEP), scie / carré à largeur variable / sinus / triangle,
//    2e oscillateur (désaccord, octave), unisson jusqu'à 7 voix (reese, hoover) ;
//  - dérive analogique : désaccord aléatoire par note, lente instabilité de hauteur et de filtre,
//    phase libre des oscillateurs ;
//  - filtres « échelle » non linéaires (saturation à chaque étage) suréchantillonnés ×2 :
//    ladder 24 dB (Moog), diode 18 dB (303, réinjection filtrée), 12 dB chaud, passe-bande ;
//  - accent (303), glissando, rebond et plongée de hauteur, LFO (synchro au tempo possible) ;
//  - repliement d'onde, saturations lampe / dure / fuzz, coupe-bas du corps,
//    sub propre ajouté après la saturation (gras mais pas boueux).
#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>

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

// tanh rapide (approximation rationnelle, exacte à ±3 près de 2 %)
inline float ftanh(float x) {
    x = clampf(x, -3.0f, 3.0f);
    const float x2 = x * x;
    return x * (27.0f + x2) / (27.0f + 9.0f * x2);
}

// Valeurs par défaut des réglages ajoutés en v2 (index SC_B_FILTER_TYPE et suivants).
inline void bassDefaultsV2(float *p) {
    p[SC_B_FILTER_TYPE] = 0;
    p[SC_B_PWM] = 0.5f;
    p[SC_B_UNISON] = 1;
    p[SC_B_SPREAD] = 12;
    p[SC_B_DRIFT] = 0.25f;
    p[SC_B_ACCENT] = 0.5f;
    p[SC_B_GLIDE] = 0;
    p[SC_B_FOLD] = 0;
    p[SC_B_DRIVE_TYPE] = 0;
    p[SC_B_LFO_RATE] = 2;
    p[SC_B_LFO_DEPTH] = 0;
    p[SC_B_LFO_DEST] = 0;
    p[SC_B_LFO_SYNC] = 1;
    p[SC_B_NOISE] = 0;
    p[SC_B_KEYTRACK] = 0.3f;
    p[SC_B_SUB_OCT] = 0;
    p[SC_B_DIVE] = 0;
    p[SC_B_DIVE_TIME] = 300;
    p[SC_B_OSC2_OCT] = 0;
    p[SC_B_OSC2_LEVEL] = -1;  // -1 : comme la v1 (le 2e oscillateur entre avec le désaccord)
    p[SC_B_HPF] = 20;
    p[SC_B_SUSTAIN] = 1;
    p[SC_B_DECAY] = 0;     // 0 : courbe de volume v2
    p[SC_B_RELEASE] = 8;
    p[SC_B_PREDRIVE] = 0;
    p[SC_B_GATE] = 0;
    p[SC_B_FM_INDEX] = 0.3f;
    p[SC_B_FM_RATIO] = 2;
}

struct BassVoiceDSP {
    static constexpr int kUni = 7;
    static constexpr int kTaps = 31;
    float p[SC_B_COUNT]{};
    float sr = 48000, sr2 = 96000;
    double t = 0;          // secondes depuis le début de la note (enveloppes de hauteur, filtre)
    double tAmp = 0;       // secondes depuis le début (ou la reprise en glissando) de l'amplitude
    float baseFreq = 65.4f, glideFrom = 0, glideCur = 0;
    float octMul = 1;      // fx octave (punch-in) : x2 / x0,5 sur la note en cours
    float fmIndex = 0, fmRatio = 2, fmNow = 0;  // fmNow : indice du moment (l'enveloppe de filtre l'ouvre aussi)
    float vel = 1, accent = 0;
    float ph1[kUni]{}, uniDet[kUni]{};
    float ph2 = 0, phSub = 0, lfoPh = 0;
    float det1 = 1, det2 = 1, cutRand = 1;   // dérive tirée à chaque note
    float walk = 0, walkTarget = 0;          // instabilité lente
    int walkCount = 0;
    float s1 = 0, s2 = 0, s3 = 0, s4 = 0, fbHp = 0;  // filtre
    float g = 0.1f, k = 0;
    float hpZ = 0, hpA = 0;                   // coupe-bas du corps
    float fa1[2]{}, fa2[2]{}, fa3[2]{}, fk[2]{}, fic1[2]{}, fic2[2]{};  // formant : deux passe-bande résonants
    float dcX = 0, dcY = 0;
    float fir[kTaps * 2]{};                   // décimation ×2
    int firPos = 0;
    float firH[kTaps]{};
    uint32_t rng = 22222;
    int coefCounter = 0;
    float length = 0.3f, stepSec = 0.125f;
    bool done = false;

    inline float rnd() {  // -1..1
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return (rng & 0xFFFFFF) / 8388607.5f - 1.0f;
    }

    // seed : change d'une note à l'autre (dérive) ; stepSeconds : durée d'un pas (LFO synchro)
    void start(const float *params, float sampleRate, float semitones, float velocity, float stepSeconds = 0.125f,
               uint32_t seed = 0) {
        for (int i = 0; i < SC_B_COUNT; ++i) p[i] = params[i];
        sr = sampleRate;
        sr2 = 2 * sr;
        stepSec = std::max(0.01f, stepSeconds);
        t = tAmp = 0;
        vel = clampf(velocity, 0.0f, 1.0f);
        accent = vel > 0.8f ? clampf(p[SC_B_ACCENT], 0.0f, 1.0f) : 0.0f;
        const float octave = std::round(clampf(p[SC_B_OCTAVE], -3.0f, 2.0f));
        baseFreq = 65.406f * std::pow(2.0f, octave + semitones / 12.0f);  // do2 + transposition
        glideFrom = glideCur = 0;
        if (seed) rng = seed * 2654435761u + 1;
        const float drift = clampf(p[SC_B_DRIFT], 0.0f, 1.0f);
        det1 = std::pow(2.0f, drift * 6.0f * rnd() / 1200.0f);
        det2 = std::pow(2.0f, drift * 6.0f * rnd() / 1200.0f);
        cutRand = 1.0f + 0.12f * drift * rnd();
        walk = walkTarget = 0;
        // unisson : voix réparties symétriquement
        const int uni = std::max(1, std::min(kUni, static_cast<int>(p[SC_B_UNISON] + 0.5f)));
        for (int i = 0; i < kUni; ++i) {
            const float pos = uni > 1 ? (2.0f * i / (uni - 1) - 1.0f) : 0.0f;
            uniDet[i] = std::pow(2.0f, pos * clampf(p[SC_B_SPREAD], 0.0f, 60.0f) / 1200.0f);
            // phase libre (analogique) : départ au hasard, d'autant plus que la dérive est forte
            ph1[i] = (uni > 1 || drift > 0.01f) ? 0.5f + 0.5f * rnd() * std::max(drift, uni > 1 ? 1.0f : 0.0f) : 0.0f;
            if (ph1[i] < 0) ph1[i] += 1.0f;
        }
        ph2 = drift > 0.01f ? 0.5f + 0.49f * rnd() : 0.37f;
        phSub = 0;  // le sub part toujours de zéro : attaque nette et identique
        lfoPh = 0;
        s1 = s2 = s3 = s4 = fbHp = 0;
        hpZ = dcX = dcY = 0;
        hpA = 1.0f - std::exp(-2.0f * kPi * clampf(p[SC_B_HPF], 10.0f, 400.0f) / sr);
        for (float &x : fir) x = 0;
        firPos = 0;
        // passe-bas de décimation : sinus cardinal fenêtré, coupure au quart de la fréquence ×2
        double sum = 0;
        for (int i = 0; i < kTaps; ++i) {
            const double n = i - (kTaps - 1) / 2.0;
            const double sinc = n == 0 ? 0.5 : std::sin(3.14159265358979 * 0.5 * n) / (3.14159265358979 * n);
            const double w = 0.42 - 0.5 * std::cos(2 * 3.14159265358979 * i / (kTaps - 1)) +
                             0.08 * std::cos(4 * 3.14159265358979 * i / (kTaps - 1));
            firH[i] = static_cast<float>(sinc * w);
            sum += firH[i];
        }
        for (float &h : firH) h = static_cast<float>(h / sum);
        coefCounter = 0;
        length = clampf(p[SC_B_LENGTH], 30.0f, 8000.0f) * 0.001f;
        fmIndex = clampf(p[SC_B_FM_INDEX], 0.0f, 1.0f) * 6.0f;
        fmRatio = std::round(clampf(p[SC_B_FM_RATIO], 1.0f, 4.0f));
        if (p[SC_B_GATE] > 0.01f) length = clampf(p[SC_B_GATE], 0.05f, 64.0f) * stepSec;
        for (int i = 0; i < 2; ++i) fic1[i] = fic2[i] = 0;
        done = false;
    }

    // Nouveaux réglages pendant que la note sonne : phases, enveloppes et filtre gardent leur état.
    void updateParams(const float *params) {
        const float oldOct = std::round(clampf(p[SC_B_OCTAVE], -3.0f, 2.0f));
        for (int i = 0; i < SC_B_COUNT; ++i) p[i] = params[i];
        const float newOct = std::round(clampf(p[SC_B_OCTAVE], -3.0f, 2.0f));
        if (newOct != oldOct) {
            const float m = std::pow(2.0f, newOct - oldOct);
            baseFreq *= m;
            if (glideFrom > 0) glideFrom *= m;
            if (glideCur > 0) glideCur *= m;
        }
        const int uni = std::max(1, std::min(kUni, static_cast<int>(p[SC_B_UNISON] + 0.5f)));
        for (int i = 0; i < kUni; ++i) {
            const float pos = uni > 1 ? (2.0f * i / (uni - 1) - 1.0f) : 0.0f;
            uniDet[i] = std::pow(2.0f, pos * clampf(p[SC_B_SPREAD], 0.0f, 60.0f) / 1200.0f);
        }
        hpA = 1.0f - std::exp(-2.0f * kPi * clampf(p[SC_B_HPF], 10.0f, 400.0f) / sr);
        fmIndex = clampf(p[SC_B_FM_INDEX], 0.0f, 1.0f) * 6.0f;
        fmRatio = std::round(clampf(p[SC_B_FM_RATIO], 1.0f, 4.0f));
        length = clampf(p[SC_B_LENGTH], 30.0f, 8000.0f) * 0.001f;
        if (p[SC_B_GATE] > 0.01f) length = clampf(p[SC_B_GATE], 0.05f, 64.0f) * stepSec;
        if (vel > 0.8f) accent = clampf(p[SC_B_ACCENT], 0.0f, 1.0f);
        coefCounter = 0;  // coefficients du filtre recalculés au prochain échantillon
    }

    // Glissando (note liée) : la hauteur glisse vers la nouvelle note, sans relancer
    // l'enveloppe de filtre (comme la 303) ; la durée de la note repart.
    void glideTo(float semitones, float velocity) {
        const float octave = std::round(clampf(p[SC_B_OCTAVE], -3.0f, 2.0f));
        glideFrom = currentFreq();
        glideCur = glideFrom;
        baseFreq = 65.406f * std::pow(2.0f, octave + semitones / 12.0f);
        vel = clampf(velocity, 0.0f, 1.0f);
        accent = vel > 0.8f ? clampf(p[SC_B_ACCENT], 0.0f, 1.0f) : 0.0f;
        tAmp = std::max(0.0005f, p[SC_B_ATTACK] * 0.001f);  // pas de nouvelle attaque
        if (p[SC_B_DECAY] > 0.5f) tAmp += 4.0 * p[SC_B_DECAY] * 0.001f;  // reprise au niveau tenu
        done = false;
    }

    float currentFreq() const { return glideCur > 0 ? glideCur : baseFreq; }

    inline float waveAt(int wave, float phase, float dt, float pw) const {
        switch (wave) {
            case 1: {  // carré / impulsion
                float s = phase < pw ? 1.0f : -1.0f;
                s += polyblep(phase, dt);
                float p2 = phase + 1.0f - pw;
                if (p2 >= 1.0f) p2 -= 1.0f;
                s -= polyblep(p2, dt);
                return s;
            }
            case 2: return std::sin(2.0f * kPi * phase);
            case 3: return 4.0f * std::fabs(phase - 0.5f) - 1.0f;  // triangle (peu d'harmoniques, repliement négligeable)
            case 4:  // FM à 2 opérateurs : porteuse à fmRatio x la note, modulée à la note (le grave reste sur la note)
                return std::sin(2.0f * kPi * fmRatio * phase + fmNow * std::sin(2.0f * kPi * phase));
            default: return 2.0f * phase - 1.0f - polyblep(phase, dt);
        }
    }

    inline float fold(float x, float amt) const {
        if (amt < 0.001f) return x;
        float y = x * (1.0f + 5.0f * amt);
        // repliement en triangle : au-delà de ±1 l'onde revient sur elle-même
        y = 0.25f * (y + 1.0f);
        y = y - std::floor(y);
        y = 4.0f * std::fabs(y - 0.5f) - 1.0f;
        return x + (y - x) * std::min(1.0f, amt * 2.0f);
    }

    inline float saturate(float x, int type, float drive) const {
        if (drive < 0.001f) return x;
        const float gIn = dbToGain(drive * 30.0f);
        switch (type) {
            case 1: {  // dure (gabber) : douce puis écrêtage franc
                const float a = ftanh(x * gIn * 0.7f) * 1.25f;
                return clampf(a, -0.8f, 0.8f) * 1.1f;
            }
            case 2: {  // fuzz : redressement partiel, harmoniques paires agressives
                const float a = x * gIn;
                return ftanh(a + 0.6f * std::fabs(a)) * 0.8f;
            }
            default: {  // lampe : asymétrique, chaude
                const float a = x * gIn;
                return (ftanh(a + 0.2f) - 0.19738f) * 0.9f / std::max(0.4f, ftanh(std::min(3.0f, gIn * 0.5f)));
            }
        }
    }

    // Renvoie un échantillon mono ; done passe à true à la fin de la note.
    inline float process() {
        if (done) return 0.0f;
        const float tf = static_cast<float>(t);
        const float ta = static_cast<float>(tAmp);
        const bool reverse = p[SC_B_REVERSE] > 0.5f;
        const float x = ta / length;
        if (x >= 1.0f) {
            done = true;
            return 0.0f;
        }

        // ---- hauteur : glissando, rebond, plongée, LFO, dérive
        float f = baseFreq;
        if (glideFrom > 0) {
            const float gl = std::max(0.001f, p[SC_B_GLIDE] * 0.001f);
            glideCur += (baseFreq - glideCur) * (1.0f - std::exp(-1.0f / (gl * 0.35f * sr)));
            f = glideCur;
        }
        const float bounceT = std::max(0.001f, p[SC_B_BOUNCE_TIME] * 0.001f);
        float semis = p[SC_B_BOUNCE] * std::exp(-tf / bounceT);
        const float diveT = std::max(0.005f, p[SC_B_DIVE_TIME] * 0.001f);
        semis -= p[SC_B_DIVE] * (1.0f - std::exp(-tf / diveT));
        // LFO
        const float lfoDepth = clampf(p[SC_B_LFO_DEPTH], 0.0f, 1.0f);
        const int lfoDest = static_cast<int>(p[SC_B_LFO_DEST] + 0.5f);
        float lfo = 0;
        if (lfoDepth > 0.001f) {
            const float rate = p[SC_B_LFO_SYNC] > 0.5f ? 1.0f / (std::max(0.25f, p[SC_B_LFO_RATE]) * stepSec)
                                                       : clampf(p[SC_B_LFO_RATE], 0.05f, 30.0f);
            lfoPh += rate / sr;
            if (lfoPh >= 1.0f) lfoPh -= 1.0f;
            lfo = std::sin(2.0f * kPi * lfoPh) * lfoDepth;
            if (lfoDest == 1) semis += lfo * 1.0f;
        }
        // instabilité lente (marche aléatoire lissée)
        const float drift = clampf(p[SC_B_DRIFT], 0.0f, 1.0f);
        if (drift > 0.001f) {
            if (--walkCount <= 0) {
                walkTarget = rnd();
                walkCount = static_cast<int>(sr * 0.15f);
            }
            walk += (walkTarget - walk) * (6.0f / sr);
        }
        f *= octMul * std::pow(2.0f, (semis + drift * 4.0f * walk / 100.0f) / 12.0f);

        // ---- enveloppes
        const float attack = std::max(0.0005f, p[SC_B_ATTACK] * 0.001f);
        float amp, fenv;
        if (reverse) {
            amp = std::pow(x, 1.5f) * std::min(1.0f, (1.0f - x) * length / 0.004f);  // monte puis coupe net
            fenv = x * x;
        } else if (p[SC_B_DECAY] > 0.5f) {
            // attaque, déclin vers le niveau tenu, tenue, relâche courte en fin de note
            const float sus = clampf(p[SC_B_SUSTAIN], 0.0f, 1.0f);
            const float dec = std::max(0.002f, p[SC_B_DECAY] * 0.001f);
            const float rel = std::max(0.002f, p[SC_B_RELEASE] * 0.001f);
            amp = ta < attack ? ta / attack : sus + (1.0f - sus) * std::exp(-(ta - attack) / dec);
            const float remain = (1.0f - x) * length;
            if (remain < rel) amp *= remain / rel;
            const float fd = std::max(0.002f, p[SC_B_FDECAY] * 0.001f * (1.0f - 0.5f * accent));
            fenv = std::exp(-tf / fd);
        } else {
            const float curveExp = 0.3f + clampf(p[SC_B_CURVE], 0.0f, 1.0f) * 3.7f;
            amp = std::min(1.0f, ta / attack) * std::pow(1.0f - x, curveExp);
            const float fd = std::max(0.002f, p[SC_B_FDECAY] * 0.001f * (1.0f - 0.5f * accent));
            fenv = std::exp(-tf / fd);
        }
        if (lfoDest == 2) amp *= 1.0f - 0.5f * (lfo + lfoDepth);

        // ---- coefficients du filtre (tous les 8 échantillons)
        const int ftype = static_cast<int>(p[SC_B_FILTER_TYPE] + 0.5f);
        if ((coefCounter++ & 7) == 0) {
            const float key = std::pow(f / 65.406f, clampf(p[SC_B_KEYTRACK], 0.0f, 1.0f));
            const float envAmt = clampf(p[SC_B_FENV], 0.0f, 1.0f) + 0.5f * accent;
            float cutoff = clampf(p[SC_B_CUTOFF], 20.0f, 18000.0f) * key * cutRand *
                           std::pow(2.0f, envAmt * 7.0f * fenv) * (0.75f + 0.25f * vel);
            if (lfoDest == 0) cutoff *= std::pow(2.0f, 2.5f * lfo);
            cutoff = std::min(cutoff, 0.42f * sr2);
            g = 1.0f - std::exp(-2.0f * kPi * cutoff / sr2);
            const float reso = clampf(p[SC_B_RESO] + 0.25f * accent, 0.0f, 1.0f);
            k = ftype == 2 ? reso * 1.9f : reso * 4.1f;
            if (ftype == 4) {  // formant : F1 = coupure, F2 = 2,6 x F1 (voyelle « a / o »)
                const float q = 0.8f + reso * 9.0f;
                for (int i = 0; i < 2; ++i) {
                    const float fc = std::min(cutoff * (i == 0 ? 1.0f : 2.6f), 0.4f * sr2);
                    const float gg = std::tan(kPi * fc / sr2);
                    fk[i] = 1.0f / q;
                    fa1[i] = 1.0f / (1.0f + gg * (gg + fk[i]));
                    fa2[i] = gg * fa1[i];
                    fa3[i] = gg * fa2[i];
                }
            }
        }

        // ---- deux échantillons à 96 kHz, puis décimation
        const int wave = static_cast<int>(p[SC_B_WAVE] + 0.5f);
        if (wave == 4) fmNow = fmIndex + 4.0f * (clampf(p[SC_B_FENV], 0.0f, 1.0f) + 0.5f * accent) * fenv;
        float pw = clampf(p[SC_B_PWM], 0.05f, 0.95f);
        if (lfoDest == 3) pw = clampf(pw + 0.4f * lfo, 0.05f, 0.95f);
        const int uni = std::max(1, std::min(kUni, static_cast<int>(p[SC_B_UNISON] + 0.5f)));
        const float uniNorm = 1.0f / std::sqrt(static_cast<float>(uni));
        const float detune = std::pow(2.0f, clampf(p[SC_B_DETUNE], 0.0f, 100.0f) / 1200.0f);
        const float o2oct = std::pow(2.0f, std::round(clampf(p[SC_B_OSC2_OCT], -2.0f, 2.0f)));
        float lvl2 = p[SC_B_OSC2_LEVEL];
        if (lvl2 < 0) lvl2 = 0.7f * clampf(p[SC_B_DETUNE] / 50.0f, 0.0f, 1.0f);  // comportement v1
        lvl2 = clampf(lvl2, 0.0f, 1.0f);
        const float octUp = clampf(p[SC_B_OCT_UP], 0.0f, 1.0f);
        const float noise = clampf(p[SC_B_NOISE], 0.0f, 1.0f);
        const float foldAmt = clampf(p[SC_B_FOLD], 0.0f, 1.0f);
        const int dtype = static_cast<int>(p[SC_B_DRIVE_TYPE] + 0.5f);
        const float drive = clampf(p[SC_B_DRIVE], 0.0f, 1.0f);
        const float pre = clampf(p[SC_B_PREDRIVE], 0.0f, 1.0f);
        const float preG = dbToGain(pre * 26.0f);
        const float preNorm = 1.0f / std::max(0.35f, ftanh(std::min(3.0f, preG * 0.6f)));
        // filtre grand ouvert, sans résonance ni modulation : contourné (onde brute, preset init)
        const bool filterOpen = ftype <= 2 && p[SC_B_CUTOFF] >= 11999.0f && p[SC_B_RESO] < 0.001f &&
                                p[SC_B_FENV] < 0.001f && accent <= 0.0f && !(lfoDest == 0 && lfoDepth > 0.001f);
        float out2[2];
        for (int h = 0; h < 2; ++h) {
            float s = 0;
            for (int i = 0; i < uni; ++i) {
                const float fi = f * det1 * uniDet[i];
                const float dt = std::min(0.45f, fi / sr2);
                s += waveAt(wave, ph1[i], dt, pw);
                ph1[i] += dt;
                if (ph1[i] >= 1.0f) ph1[i] -= 1.0f;
            }
            s *= uniNorm;
            {
                const float f2 = f * det2 * detune * o2oct;
                const float dt2 = std::min(0.45f, f2 / sr2);
                const float o2 = waveAt(wave, ph2, dt2, pw);
                ph2 += dt2;
                if (ph2 >= 1.0f) ph2 -= 1.0f;
                s = s * (1.0f - 0.4f * lvl2) + o2 * lvl2;
                if (octUp > 0) {  // couche une octave au-dessus (dérivée du 2e oscillateur : carré du sinus)
                    float po = ph2 * 2.0f;
                    po -= std::floor(po);
                    s += octUp * 0.6f * waveAt(wave, po, std::min(0.45f, 2 * dt2), pw);
                }
            }
            if (noise > 0) s += noise * 0.5f * rnd();
            if (pre > 0.001f) s = ftanh(s * preG) * preNorm * 0.8f;  // saturation avant le filtre

            // filtre en échelle non linéaire
            float y;
            if (filterOpen) {
                y = s;
            } else if (ftype == 1) {  // diode (303) : réinjection passée au passe-haut, 4e étage plus lent
                fbHp += 0.006f * (s4 - fbHp);
                const float u = ftanh(s - k * 1.1f * (s4 - fbHp));
                s1 += g * (u - ftanh(s1));
                s2 += g * (ftanh(s1) - ftanh(s2));
                s3 += g * (ftanh(s2) - ftanh(s3));
                s4 += 0.5f * g * (ftanh(s3) - ftanh(s4));
                y = s4 * (1.0f + 0.5f * k);
            } else if (ftype == 2) {  // 12 dB, chaud
                const float u = ftanh(s - k * s2);
                s1 += g * (u - ftanh(s1));
                s2 += g * (ftanh(s1) - ftanh(s2));
                y = s2 * (1.0f + 0.3f * k);
            } else if (ftype == 4) {  // formant : deux passe-bande résonants en parallèle
                float bp[2];
                for (int i = 0; i < 2; ++i) {
                    const float v3 = s - fic2[i];
                    const float v1 = fa1[i] * fic1[i] + fa2[i] * v3;
                    const float v2 = fic2[i] + fa2[i] * fic1[i] + fa3[i] * v3;
                    fic1[i] = 2.0f * v1 - fic1[i];
                    fic2[i] = 2.0f * v2 - fic2[i];
                    bp[i] = v1 * fk[i] * 2.0f;  // gain unité au sommet (x2)
                }
                y = ftanh(bp[0] + 0.7f * bp[1]);
            } else {  // ladder 24 dB (ou passe-bande)
                const float u = ftanh(s * (1.0f + 0.25f * k) - k * s4);  // compensation du grave
                s1 += g * (u - ftanh(s1));
                s2 += g * (ftanh(s1) - ftanh(s2));
                s3 += g * (ftanh(s2) - ftanh(s3));
                s4 += g * (ftanh(s3) - ftanh(s4));
                y = ftype == 3 ? 2.0f * (s2 - s4) : s4;
            }
            y = fold(y, foldAmt);
            y = saturate(y, dtype, drive);
            out2[h] = y;
        }
        // décimation (passe-bas FIR)
        float s = 0;
        for (int h = 0; h < 2; ++h) {
            fir[firPos] = fir[firPos + kTaps] = out2[h];
            if (++firPos >= kTaps) firPos = 0;
        }
        for (int i = 0; i < kTaps; ++i) s += firH[i] * fir[firPos + i];

        // coupe-bas du corps + blocage du continu, puis le sub, propre, par-dessus
        hpZ += hpA * (s - hpZ);
        s -= hpZ;
        const float dc = s - dcX + 0.9995f * dcY;
        dcX = s;
        dcY = dc;
        s = dc;
        const float subF = f * (p[SC_B_SUB_OCT] > 0.5f ? 0.5f : 1.0f);
        const float sub = std::sin(2.0f * kPi * phSub) * clampf(p[SC_B_SUB], 0.0f, 1.0f) * 0.85f;
        phSub += subF / sr;
        if (phSub >= 1.0f) phSub -= 1.0f;
        s += sub;

        t += 1.0 / sr;
        tAmp += 1.0 / sr;
        return s * amp * (0.6f + 0.4f * vel) * (1.0f + 0.35f * accent) * clampf(p[SC_B_LEVEL], 0.0f, 2.0f) * 0.6f;
    }
};

}  // namespace dsp
