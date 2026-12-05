// Moteur audio temps réel : lecture de samples, séquenceur, effets, master.
// Règles du thread audio : pas d'allocation, pas de verrou, pas d'I/O.
// Les échanges avec l'interface passent par des atomiques et une file sans verrou.
#include "SamplerCore.h"

#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

#include "DSP.hpp"

using dsp::clampf;

namespace {

constexpr int kVoices = 32;
constexpr int kEventQueue = 256;
constexpr int kRetired = 512;

struct SampleBuffer {
    std::vector<float> left, right;
    int frames = 0;
};

struct TriggerEvent {
    int pad;
    float velocity;
    float semitones;
};

struct PadParams {
    std::atomic<float> v[SC_P_COUNT];
    PadParams() {
        const float defaults[SC_P_COUNT] = {1.0f, 0.0f, 0.0f, 0.0f, 1.0f, 1.0f, 5.0f, 0.0f, 0.0f, 0.0f, 0.0f};
        for (int i = 0; i < SC_P_COUNT; ++i) v[i].store(defaults[i], std::memory_order_relaxed);
    }
    float get(int p) const { return v[p].load(std::memory_order_relaxed); }
};

struct Voice {
    bool active = false;
    int pad = -1;
    int sampleId = -1;
    const SampleBuffer *buf = nullptr;
    double pos = 0, inc = 1;
    double regionStart = 0, regionEnd = 0;
    float gainL = 1, gainR = 1, send = 0;
    float env = 0, attackInc = 1;
    float releaseLen = 64;
    bool stopping = false;
    float fade = 1, fadeInc = 0;
    int filterMode = 0;  // 0 aucun, 1 passe-bas, 2 passe-haut
    dsp::SVF fL, fR;
    uint32_t age = 0;
};

}  // namespace

struct SamplerCore {
    float sr;

    // --- samples
    std::array<std::atomic<SampleBuffer *>, SC_MAX_SAMPLES> samples{};
    struct Retired {
        SampleBuffer *buf;
        uint64_t stamp;
    };
    std::array<Retired, kRetired> retired{};
    int retiredCount = 0;
    std::atomic<uint64_t> renderCount{0};

    // --- pads
    std::array<std::atomic<int>, SC_NUM_PADS> padSample{};
    std::array<PadParams, SC_NUM_PADS> params;
    std::array<std::atomic<int>, SC_NUM_PADS> mute{};
    std::array<std::atomic<int>, SC_NUM_PADS> solo{};

    // --- file d'événements UI -> audio (un producteur, un consommateur)
    std::array<TriggerEvent, kEventQueue> queue{};
    std::atomic<int> qHead{0}, qTail{0};

    // --- voix
    std::array<Voice, kVoices> voices{};
    uint32_t ageCounter = 0;
    std::array<std::atomic<uint32_t>, SC_NUM_BANKS> activeMask{};

    // --- séquenceur
    std::atomic<float> bpm{120.0f};
    std::atomic<float> swing{0.0f};
    std::atomic<int> playing{0};
    std::atomic<int> recording{0};
    std::atomic<int> metronome{0};
    std::atomic<int> currentStep{-1};
    std::atomic<int> currentPattern{0};
    std::atomic<int> queuedPattern{-1};
    std::array<std::atomic<int>, SC_MAX_CHAIN> chain{};
    std::atomic<int> chainLen{0};
    int chainIndex = 0;
    std::array<std::atomic<int>, SC_NUM_PATTERNS> patternLength{};
    // pas : vélocité 0..255 (0 = éteint) et transposition en demi-tons
    std::vector<std::atomic<uint8_t>> stepVel;
    std::vector<std::atomic<int8_t>> stepNote;
    bool wasPlaying = false;
    int step = 0;
    double stepPhase = 0;
    bool stepFired = false;
    std::array<int, SC_NUM_PADS> skipStep{};
    float clickPhase = 0, clickEnv = 0, clickFreq = 1000;

    // --- effets master
    std::array<std::atomic<int>, SC_NUM_FX> fxOn{};
    std::vector<float> capL, capR;
    int capSize = 0, capPos = 0;
    bool frozen = false;
    int bufFx = -1;
    double bufLen = 0, bufRead = 0;
    int anchor = 0;
    float bufMix = 0;
    float pitchMix = 0;
    int pitchFx = -1;
    dsp::PitchShifter shiftA, shiftB, shiftC;
    float lpMix = 0, hpMix = 0, distMix = 0, crushMix = 0, throwMix = 0;
    dsp::SVF fxLpL, fxLpR, fxHpL, fxHpR;
    dsp::TanhADAA distL, distR;
    dsp::DCBlock dcL, dcR, dcDistL, dcDistR;
    float crushHoldL = 0, crushHoldR = 0, crushCount = 0;
    dsp::Reverb reverb;
    dsp::Limiter limiter;
    std::atomic<float> peak{0};
    float smooth;  // pas de lissage des effets (~5 ms)

    explicit SamplerCore(double sampleRate)
        : sr(static_cast<float>(sampleRate)),
          stepVel(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS),
          stepNote(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS) {
        for (auto &s : samples) s.store(nullptr);
        for (auto &p : padSample) p.store(-1);
        for (auto &m : mute) m.store(0);
        for (auto &s : solo) s.store(0);
        for (auto &m : activeMask) m.store(0);
        for (auto &c : chain) c.store(0);
        for (auto &l : patternLength) l.store(16);
        for (auto &f : fxOn) f.store(0);
        for (auto &v : stepVel) v.store(0, std::memory_order_relaxed);
        for (auto &n : stepNote) n.store(0, std::memory_order_relaxed);
        skipStep.fill(-1);

        capSize = static_cast<int>(sr * 4.0f);
        capL.assign(capSize, 0.0f);
        capR.assign(capSize, 0.0f);
        shiftA.init(sr, 45.0f);
        shiftB.init(sr, 45.0f);
        shiftC.init(sr, 70.0f);
        fxLpL.set(500.0f, 2.0f, sr);
        fxLpR.set(500.0f, 2.0f, sr);
        fxHpL.set(1200.0f, 1.5f, sr);
        fxHpR.set(1200.0f, 1.5f, sr);
        dcL.set(sr);
        dcR.set(sr);
        dcDistL.set(sr);
        dcDistR.set(sr);
        reverb.init(sr);
        limiter.init(sr);
        smooth = 1.0f / (0.005f * sr);
    }

    ~SamplerCore() {
        for (auto &s : samples) delete s.load();
        for (int i = 0; i < retiredCount; ++i) delete retired[i].buf;
    }

    static int stepIndex(int pattern, int pad, int s) {
        return (pattern * SC_NUM_PADS + pad) * SC_MAX_STEPS + s;
    }

    double samplesPerStep() const {
        const float b = clampf(bpm.load(std::memory_order_relaxed), 20.0f, 400.0f);
        return sr * 60.0 / b / 4.0;  // un pas = une double-croche
    }

    bool padAudible(int pad, bool anySolo) const {
        if (mute[pad].load(std::memory_order_relaxed)) return false;
        if (anySolo && !solo[pad].load(std::memory_order_relaxed)) return false;
        return true;
    }

    // ---------------------------------------------------------------- voix
    void startVoice(int pad, float velocity, float semitones) {
        const int sid = padSample[pad].load(std::memory_order_relaxed);
        if (sid < 0 || sid >= SC_MAX_SAMPLES) return;
        const SampleBuffer *buf = samples[sid].load(std::memory_order_acquire);
        if (!buf || buf->frames < 4) return;

        const PadParams &p = params[pad];
        // coupe la voix précédente du même pad (fondu de 3 ms)
        for (auto &v : voices) {
            if (v.active && v.pad == pad && !v.stopping) {
                v.stopping = true;
                v.fadeInc = 1.0f / (0.003f * sr);
            }
        }
        // voix libre, sinon la plus ancienne
        Voice *voice = nullptr;
        for (auto &v : voices)
            if (!v.active) {
                voice = &v;
                break;
            }
        if (!voice) {
            voice = &voices[0];
            for (auto &v : voices)
                if (v.age < voice->age) voice = &v;
        }

        Voice &v = *voice;
        v = Voice{};
        v.active = true;
        v.pad = pad;
        v.sampleId = sid;
        v.buf = buf;
        v.age = ++ageCounter;

        float start = clampf(p.get(SC_P_START), 0.0f, 1.0f);
        float end = clampf(p.get(SC_P_END), 0.0f, 1.0f);
        if (end < start) std::swap(start, end);
        v.regionStart = start * (buf->frames - 1);
        v.regionEnd = end * (buf->frames - 1);
        if (v.regionEnd - v.regionStart < 32) {
            v.active = false;
            return;
        }
        const double ratio = std::pow(2.0, (p.get(SC_P_PITCH) + semitones) / 12.0);
        const bool reverse = p.get(SC_P_REVERSE) > 0.5f;
        v.inc = reverse ? -ratio : ratio;
        v.pos = reverse ? v.regionEnd : v.regionStart;

        const float gain = p.get(SC_P_GAIN) * clampf(velocity, 0.0f, 1.0f);
        const float pan = clampf(p.get(SC_P_PAN), -1.0f, 1.0f);
        const float angle = (pan + 1.0f) * 0.25f * dsp::kPi;  // panoramique à puissance constante
        v.gainL = gain * std::cos(angle) * 1.41421356f;
        v.gainR = gain * std::sin(angle) * 1.41421356f;
        v.send = clampf(p.get(SC_P_REVERB), 0.0f, 1.0f);

        const float attackMs = std::max(0.5f, p.get(SC_P_ATTACK));
        v.attackInc = 1.0f / (attackMs * 0.001f * sr);
        v.releaseLen = std::max(64.0f, p.get(SC_P_RELEASE) * 0.001f * sr);

        const float f = clampf(p.get(SC_P_FILTER), -1.0f, 1.0f);
        const float q = 0.707f + clampf(p.get(SC_P_RESO), 0.0f, 1.0f) * 8.0f;
        if (f < -0.01f) {
            v.filterMode = 1;
            const float fc = 20000.0f * std::pow(0.0015f, -f);  // 20 kHz -> 30 Hz
            v.fL.set(fc, q, sr);
            v.fR.set(fc, q, sr);
        } else if (f > 0.01f) {
            v.filterMode = 2;
            const float fc = 20.0f * std::pow(1000.0f, f);  // 20 Hz -> 20 kHz
            v.fL.set(fc, q, sr);
            v.fR.set(fc, q, sr);
        }
    }

    inline void renderVoice(Voice &v, float &outL, float &outR, float &sendL, float &sendR) {
        const SampleBuffer &b = *v.buf;
        const bool forward = v.inc > 0;
        const double remaining = forward ? (v.regionEnd - v.pos) : (v.pos - v.regionStart);
        if (remaining <= 0) {
            v.active = false;
            return;
        }
        const double fl = std::floor(v.pos);
        const int i = static_cast<int>(fl);
        const float t = static_cast<float>(v.pos - fl);
        const int last = b.frames - 1;
        const int im1 = std::max(0, i - 1), i1 = std::min(last, i + 1), i2 = std::min(last, i + 2);
        float l = dsp::hermite(b.left[im1], b.left[i], b.left[i1], b.left[i2], t);
        float r = dsp::hermite(b.right[im1], b.right[i], b.right[i1], b.right[i2], t);
        v.pos += v.inc;

        if (v.filterMode) {
            float lp, hp;
            v.fL.process(l, lp, hp);
            l = (v.filterMode == 1) ? lp : hp;
            v.fR.process(r, lp, hp);
            r = (v.filterMode == 1) ? lp : hp;
        }

        if (v.env < 1.0f) v.env = std::min(1.0f, v.env + v.attackInc);
        float g = v.env;
        const double releaseSamples = v.releaseLen * std::fabs(v.inc);
        if (remaining < releaseSamples) g *= static_cast<float>(remaining / releaseSamples);
        if (v.stopping) {
            v.fade -= v.fadeInc;
            if (v.fade <= 0) {
                v.active = false;
                return;
            }
            g *= v.fade;
        }
        l *= g * v.gainL;
        r *= g * v.gainR;
        outL += l;
        outR += r;
        sendL += l * v.send;
        sendR += r * v.send;
    }

    // ---------------------------------------------------------------- séquenceur
    void fireStep(int s, bool anySolo) {
        const int pat = currentPattern.load(std::memory_order_relaxed);
        for (int pad = 0; pad < SC_NUM_PADS; ++pad) {
            const int idx = stepIndex(pat, pad, s);
            const uint8_t vel = stepVel[idx].load(std::memory_order_relaxed);
            if (!vel) continue;
            if (skipStep[pad] == s) {  // déjà joué en live juste avant ce pas
                skipStep[pad] = -1;
                continue;
            }
            if (!padAudible(pad, anySolo)) continue;
            startVoice(pad, vel / 255.0f, stepNote[idx].load(std::memory_order_relaxed));
        }
        if (metronome.load(std::memory_order_relaxed) && (s % 4) == 0) {
            clickEnv = 0.35f;
            clickFreq = (s == 0) ? 1800.0f : 1200.0f;
            clickPhase = 0;
        }
    }

    void advancePattern() {
        const int len = chainLen.load(std::memory_order_relaxed);
        if (len > 0) {
            chainIndex = (chainIndex + 1) % len;
            currentPattern.store(chain[chainIndex].load(std::memory_order_relaxed), std::memory_order_relaxed);
            return;
        }
        const int q = queuedPattern.exchange(-1, std::memory_order_relaxed);
        if (q >= 0) currentPattern.store(q, std::memory_order_relaxed);
    }

    void recordLive(int pad, float velocity, float semitones) {
        // quantification au pas le plus proche
        const int pat = currentPattern.load(std::memory_order_relaxed);
        const int len = std::max(1, patternLength[pat].load(std::memory_order_relaxed));
        int s = step;
        if (stepPhase >= 0.5) {
            s = (step + 1) % len;
            skipStep[pad] = s;  // le son vient d'être joué, on n'en rejoue pas un second
        }
        const int idx = stepIndex(pat, pad, s);
        stepVel[idx].store(static_cast<uint8_t>(clampf(velocity, 0.004f, 1.0f) * 255.0f), std::memory_order_relaxed);
        stepNote[idx].store(static_cast<int8_t>(clampf(std::round(semitones), -48, 48)), std::memory_order_relaxed);
    }

    // ---------------------------------------------------------------- effets
    // Choisit la boucle à lire : longueur et mode selon l'effet.
    void engageBufferFx(int fx, double sps) {
        if (!frozen) {
            frozen = true;
            anchor = capPos;
        }
        bufFx = fx;
        bufRead = 0;
        switch (fx) {
            case SC_FX_LOOP16: bufLen = sps; break;
            case SC_FX_LOOP12: bufLen = sps * 4.0 / 3.0; break;
            case SC_FX_LOOP_SHORT: bufLen = sps / 2.0; break;
            case SC_FX_LOOP_SHORTER: bufLen = sps / 4.0; break;
            case SC_FX_STUTTER4: bufLen = sps; break;
            case SC_FX_STUTTER3: bufLen = sps * 4.0 / 3.0; break;
            case SC_FX_REVERSE: bufLen = sps * 4.0; break;
            default: bufLen = sps;
        }
        bufLen = std::min(bufLen, static_cast<double>(capSize - 8));
        bufLen = std::max(bufLen, 64.0);
    }

    inline void readBufferFx(float &l, float &r) {
        const double t = bufRead;
        double idx;
        if (bufFx == SC_FX_REVERSE) idx = anchor - 1 - t;
        else idx = anchor - bufLen + t;
        while (idx < 0) idx += capSize;
        const int i = static_cast<int>(idx) % capSize;
        l = capL[i];
        r = capR[i];
        // fondus de 2 ms aux bords de la boucle (anti-clic)
        const double edge = std::min(0.002 * sr, bufLen * 0.25);
        double g = 1.0;
        if (t < edge) g = t / edge;
        else if (bufLen - t < edge) g = (bufLen - t) / edge;
        // stutter : porte à 50 %
        if ((bufFx == SC_FX_STUTTER4 || bufFx == SC_FX_STUTTER3) && t > bufLen * 0.5) {
            const double tail = t - bufLen * 0.5;
            g *= std::max(0.0, 1.0 - tail / edge);
        }
        l *= static_cast<float>(g);
        r *= static_cast<float>(g);
        bufRead += 1.0;
        if (bufRead >= bufLen) bufRead -= bufLen;
    }

    void configurePitchFx(int fx) {
        pitchFx = fx;
        switch (fx) {
            case SC_FX_UNISON:
                shiftA.setSemitones(0.12f);
                shiftB.setSemitones(-0.12f);
                break;
            case SC_FX_UNISON_LOW:
                shiftA.setSemitones(0.08f);
                shiftB.setSemitones(-0.08f);
                shiftC.setSemitones(-12.0f);
                break;
            case SC_FX_OCTAVE_UP: shiftC.setSemitones(12.0f); break;
            case SC_FX_OCTAVE_DOWN: shiftC.setSemitones(-12.0f); break;
            default: break;
        }
    }

    static inline float approach(float cur, float target, float step) {
        if (cur < target) return std::min(target, cur + step);
        if (cur > target) return std::max(target, cur - step);
        return cur;
    }

    // ---------------------------------------------------------------- rendu
    void render(float *outL, float *outR, int frames) {
        // 1. voix dont le sample a été retiré : on les coupe
        for (auto &v : voices)
            if (v.active && samples[v.sampleId].load(std::memory_order_acquire) != v.buf) v.active = false;

        bool anySolo = false;
        for (int p = 0; p < SC_NUM_PADS; ++p)
            if (solo[p].load(std::memory_order_relaxed)) {
                anySolo = true;
                break;
            }
        // pads mutés : fondu des voix en cours
        for (auto &v : voices)
            if (v.active && !v.stopping && !padAudible(v.pad, anySolo)) {
                v.stopping = true;
                v.fadeInc = 1.0f / (0.01f * sr);
            }

        // 2. transport
        const bool isPlaying = playing.load(std::memory_order_relaxed) != 0;
        if (isPlaying && !wasPlaying) {
            step = 0;
            stepPhase = 0;
            stepFired = false;
            chainIndex = 0;
            const int len = chainLen.load(std::memory_order_relaxed);
            if (len > 0) currentPattern.store(chain[0].load(std::memory_order_relaxed), std::memory_order_relaxed);
            else {
                const int q = queuedPattern.exchange(-1, std::memory_order_relaxed);
                if (q >= 0) currentPattern.store(q, std::memory_order_relaxed);
            }
            skipStep.fill(-1);
        }
        if (!isPlaying && wasPlaying) currentStep.store(-1, std::memory_order_relaxed);
        if (!isPlaying) {
            const int q = queuedPattern.exchange(-1, std::memory_order_relaxed);
            if (q >= 0) currentPattern.store(q, std::memory_order_relaxed);
        }
        wasPlaying = isPlaying;
        const double sps = samplesPerStep();
        const double sw = clampf(swing.load(std::memory_order_relaxed), 0.0f, 0.5f);

        // 3. déclenchements venant de l'interface
        const bool rec = isPlaying && recording.load(std::memory_order_relaxed);
        int head = qHead.load(std::memory_order_relaxed);
        const int tail = qTail.load(std::memory_order_acquire);
        while (head != tail) {
            const TriggerEvent &e = queue[head];
            startVoice(e.pad, e.velocity, e.semitones);
            if (rec) recordLive(e.pad, e.velocity, e.semitones);
            head = (head + 1) % kEventQueue;
        }
        qHead.store(head, std::memory_order_release);

        // 4. effets demandés
        int wantBuf = -1, wantPitch = -1;
        const int bufFxList[] = {SC_FX_LOOP16, SC_FX_LOOP12, SC_FX_LOOP_SHORT, SC_FX_LOOP_SHORTER,
                                 SC_FX_STUTTER4, SC_FX_STUTTER3, SC_FX_REVERSE};
        for (int f : bufFxList)
            if (fxOn[f].load(std::memory_order_relaxed)) {
                wantBuf = f;
                break;
            }
        const int pitchList[] = {SC_FX_UNISON, SC_FX_UNISON_LOW, SC_FX_OCTAVE_UP, SC_FX_OCTAVE_DOWN};
        for (int f : pitchList)
            if (fxOn[f].load(std::memory_order_relaxed)) {
                wantPitch = f;
                break;
            }
        if (wantBuf >= 0 && wantBuf != bufFx) engageBufferFx(wantBuf, sps);
        if (wantPitch >= 0 && wantPitch != pitchFx) configurePitchFx(wantPitch);
        const float lpT = fxOn[SC_FX_LOWPASS].load(std::memory_order_relaxed) ? 1.0f : 0.0f;
        const float hpT = fxOn[SC_FX_HIGHPASS].load(std::memory_order_relaxed) ? 1.0f : 0.0f;
        const float distT = fxOn[SC_FX_DISTORTION].load(std::memory_order_relaxed) ? 1.0f : 0.0f;
        const float crushT = fxOn[SC_FX_BITCRUSH].load(std::memory_order_relaxed) ? 1.0f : 0.0f;
        const float throwT = fxOn[SC_FX_REVERB_THROW].load(std::memory_order_relaxed) ? 1.0f : 0.0f;
        const float bufT = wantBuf >= 0 ? 1.0f : 0.0f;
        const float pitchT = wantPitch >= 0 ? 1.0f : 0.0f;
        const float crushStep = sr / 11025.0f;

        float blockPeak = 0;
        for (int n = 0; n < frames; ++n) {
            // --- séquenceur, précis à l'échantillon près
            if (isPlaying) {
                const int pat = currentPattern.load(std::memory_order_relaxed);
                const int len = std::max(1, std::min(static_cast<int>(SC_MAX_STEPS), patternLength[pat].load(std::memory_order_relaxed)));
                if (step >= len) step = 0;
                const double fireAt = (step & 1) ? sw : 0.0;
                if (!stepFired && stepPhase >= fireAt) {
                    stepFired = true;
                    currentStep.store(step, std::memory_order_relaxed);
                    fireStep(step, anySolo);
                }
                stepPhase += 1.0 / sps;
                if (stepPhase >= 1.0) {
                    stepPhase -= 1.0;
                    stepFired = false;
                    ++step;
                    if (step >= len) {
                        step = 0;
                        advancePattern();
                    }
                }
            }

            // --- voix
            float l = 0, r = 0, sendL = 0, sendR = 0;
            for (auto &v : voices)
                if (v.active) renderVoice(v, l, r, sendL, sendR);

            // --- métronome (pas envoyé dans les effets)
            float click = 0;
            if (clickEnv > 1e-4f) {
                clickPhase += clickFreq / sr;
                click = clickEnv * std::sin(2.0f * dsp::kPi * clickPhase);
                clickEnv *= 0.9985f;
            }

            // --- reverb (envois des pads + "throw" du master)
            throwMix = approach(throwMix, throwT, smooth);
            float rvL, rvR;
            reverb.process(sendL + l * throwMix, sendR + r * throwMix, rvL, rvR);
            l += rvL;
            r += rvR;

            // --- capture du master pour les boucles
            if (!frozen) {
                capL[capPos] = l;
                capR[capPos] = r;
                capPos = (capPos + 1) % capSize;
            }
            bufMix = approach(bufMix, bufT, smooth);
            if (bufMix > 0) {
                float bl, br;
                readBufferFx(bl, br);
                l = l + (bl - l) * bufMix;
                r = r + (br - r) * bufMix;
            } else if (bufT == 0 && frozen) {
                frozen = false;
                bufFx = -1;
            }

            // --- effets de hauteur (unison, octave)
            shiftA.write(l, r);
            shiftB.write(l, r);
            shiftC.write(l, r);
            pitchMix = approach(pitchMix, pitchT, smooth);
            if (pitchMix > 0 && pitchFx >= 0) {
                float wl = l, wr = r;
                float al, ar, bl, br, cl, cr;
                switch (pitchFx) {
                    case SC_FX_UNISON:
                        shiftA.process(al, ar);
                        shiftB.process(bl, br);
                        wl = 0.6f * l + 0.55f * al + 0.25f * bl;
                        wr = 0.6f * r + 0.25f * ar + 0.55f * br;
                        break;
                    case SC_FX_UNISON_LOW:
                        shiftA.process(al, ar);
                        shiftB.process(bl, br);
                        shiftC.process(cl, cr);
                        wl = 0.5f * l + 0.35f * al + 0.15f * bl + 0.6f * cl;
                        wr = 0.5f * r + 0.15f * ar + 0.35f * br + 0.6f * cr;
                        break;
                    default:  // octave haut / bas
                        shiftC.process(cl, cr);
                        wl = cl;
                        wr = cr;
                        break;
                }
                l = l + (wl - l) * pitchMix;
                r = r + (wr - r) * pitchMix;
            } else if (pitchT == 0) {
                pitchFx = -1;
            }
            shiftA.advance();
            shiftB.advance();
            shiftC.advance();

            // --- filtres punch-in (toujours calculés pour éviter les clics)
            float lpL, hpL, lpR, hpR, tmp;
            fxLpL.process(l, lpL, tmp);
            fxLpR.process(r, lpR, tmp);
            lpMix = approach(lpMix, lpT, smooth);
            l = l + (lpL - l) * lpMix;
            r = r + (lpR - r) * lpMix;
            fxHpL.process(l, tmp, hpL);
            fxHpR.process(r, tmp, hpR);
            hpMix = approach(hpMix, hpT, smooth);
            l = l + (hpL - l) * hpMix;
            r = r + (hpR - r) * hpMix;

            // --- distorsion anti-aliasée
            distMix = approach(distMix, distT, smooth);
            if (distMix > 0) {
                const float dl = dcDistL.process(distL.process(l * 6.0f)) * 0.5f;
                const float dr = dcDistR.process(distR.process(r * 6.0f)) * 0.5f;
                l = l + (dl - l) * distMix;
                r = r + (dr - r) * distMix;
            } else {
                distL.process(l * 6.0f);
                distR.process(r * 6.0f);
            }

            // --- bitcrush (8 bits, ~11 kHz)
            crushMix = approach(crushMix, crushT, smooth);
            if (crushMix > 0) {
                crushCount += 1.0f;
                if (crushCount >= crushStep) {
                    crushCount -= crushStep;
                    crushHoldL = std::round(l * 127.0f) / 127.0f;
                    crushHoldR = std::round(r * 127.0f) / 127.0f;
                }
                l = l + (crushHoldL - l) * crushMix;
                r = r + (crushHoldR - r) * crushMix;
            }

            // --- master : anti-DC, limiteur, métronome
            l = dcL.process(l);
            r = dcR.process(r);
            limiter.process(l, r);
            l = clampf(l + click, -1.0f, 1.0f);
            r = clampf(r + click, -1.0f, 1.0f);
            blockPeak = std::max(blockPeak, std::max(std::fabs(l), std::fabs(r)));
            outL[n] = l;
            if (outR != outL) outR[n] = r;
        }

        // 5. publication pour l'interface
        float prev = peak.load(std::memory_order_relaxed);
        while (blockPeak > prev && !peak.compare_exchange_weak(prev, blockPeak, std::memory_order_relaxed)) {
        }
        uint32_t masks[SC_NUM_BANKS] = {0, 0, 0, 0};
        for (auto &v : voices)
            if (v.active && !v.stopping) masks[v.pad / SC_PADS_PER_BANK] |= 1u << (v.pad % SC_PADS_PER_BANK);
        for (int b = 0; b < SC_NUM_BANKS; ++b) activeMask[b].store(masks[b], std::memory_order_relaxed);
        renderCount.fetch_add(1, std::memory_order_release);
    }
};

// ============================================================================
// API C
// ============================================================================
extern "C" {

SamplerCore *sc_create(double sampleRate) {
    if (sampleRate < 8000.0) sampleRate = 48000.0;
    return new SamplerCore(sampleRate);
}

void sc_destroy(SamplerCore *core) { delete core; }

static void retire(SamplerCore *core, SampleBuffer *buf) {
    if (!buf) return;
    if (core->retiredCount >= kRetired) sc_collect_garbage(core);
    if (core->retiredCount >= kRetired) return;  // fuite plutôt qu'un crash
    core->retired[core->retiredCount++] = {buf, core->renderCount.load(std::memory_order_acquire)};
}

int sc_load_sample(SamplerCore *core, int sampleId, const float *left, const float *right, int frames) {
    if (!core || sampleId < 0 || sampleId >= SC_MAX_SAMPLES || !left || frames <= 0) return 0;
    auto *buf = new SampleBuffer();
    buf->frames = frames;
    buf->left.assign(left, left + frames);
    buf->right.assign(right ? right : left, (right ? right : left) + frames);
    SampleBuffer *old = core->samples[sampleId].exchange(buf, std::memory_order_acq_rel);
    retire(core, old);
    return 1;
}

void sc_unload_sample(SamplerCore *core, int sampleId) {
    if (!core || sampleId < 0 || sampleId >= SC_MAX_SAMPLES) return;
    retire(core, core->samples[sampleId].exchange(nullptr, std::memory_order_acq_rel));
}

void sc_collect_garbage(SamplerCore *core) {
    if (!core) return;
    const uint64_t now = core->renderCount.load(std::memory_order_acquire);
    int kept = 0;
    for (int i = 0; i < core->retiredCount; ++i) {
        auto &r = core->retired[i];
        if (now >= r.stamp + 2) delete r.buf;
        else core->retired[kept++] = r;
    }
    core->retiredCount = kept;
}

void sc_set_pad_sample(SamplerCore *core, int pad, int sampleId) {
    if (!core || pad < 0 || pad >= SC_NUM_PADS) return;
    core->padSample[pad].store(sampleId, std::memory_order_relaxed);
}

void sc_set_pad_param(SamplerCore *core, int pad, int param, float value) {
    if (!core || pad < 0 || pad >= SC_NUM_PADS || param < 0 || param >= SC_P_COUNT) return;
    if (!std::isfinite(value)) return;
    core->params[pad].v[param].store(value, std::memory_order_relaxed);
}

void sc_trigger(SamplerCore *core, int pad, float velocity, float semitones) {
    if (!core || pad < 0 || pad >= SC_NUM_PADS) return;
    const int tail = core->qTail.load(std::memory_order_relaxed);
    const int next = (tail + 1) % kEventQueue;
    if (next == core->qHead.load(std::memory_order_acquire)) return;  // file pleine
    core->queue[tail] = {pad, velocity, semitones};
    core->qTail.store(next, std::memory_order_release);
}

void sc_set_mute(SamplerCore *core, int pad, int muted) {
    if (core && pad >= 0 && pad < SC_NUM_PADS) core->mute[pad].store(muted ? 1 : 0);
}

void sc_set_solo(SamplerCore *core, int pad, int soloed) {
    if (core && pad >= 0 && pad < SC_NUM_PADS) core->solo[pad].store(soloed ? 1 : 0);
}

void sc_set_tempo(SamplerCore *core, float bpm) {
    if (core && std::isfinite(bpm)) core->bpm.store(clampf(bpm, 20.0f, 400.0f));
}

void sc_set_swing(SamplerCore *core, float swing) {
    if (core && std::isfinite(swing)) core->swing.store(clampf(swing, 0.0f, 0.5f));
}

void sc_set_playing(SamplerCore *core, int playing) {
    if (core) core->playing.store(playing ? 1 : 0);
}

int sc_is_playing(SamplerCore *core) { return core ? core->playing.load() : 0; }

void sc_set_recording(SamplerCore *core, int recording) {
    if (core) core->recording.store(recording ? 1 : 0);
}

void sc_set_metronome(SamplerCore *core, int on) {
    if (core) core->metronome.store(on ? 1 : 0);
}

int sc_get_step(SamplerCore *core) { return core ? core->currentStep.load(std::memory_order_relaxed) : -1; }

int sc_get_pattern(SamplerCore *core) { return core ? core->currentPattern.load(std::memory_order_relaxed) : 0; }

void sc_set_pattern(SamplerCore *core, int pattern) {
    if (core && pattern >= 0 && pattern < SC_NUM_PATTERNS) core->queuedPattern.store(pattern);
}

void sc_set_chain(SamplerCore *core, const int *patterns, int count) {
    if (!core) return;
    count = std::max(0, std::min(count, static_cast<int>(SC_MAX_CHAIN)));
    // longueur à 0 pendant la mise à jour pour ne jamais lire une chaîne à moitié écrite
    core->chainLen.store(0);
    for (int i = 0; i < count; ++i) {
        const int p = patterns[i];
        core->chain[i].store((p >= 0 && p < SC_NUM_PATTERNS) ? p : 0);
    }
    core->chainLen.store(count);
}

void sc_set_pattern_length(SamplerCore *core, int pattern, int steps) {
    if (core && pattern >= 0 && pattern < SC_NUM_PATTERNS)
        core->patternLength[pattern].store(std::max(1, std::min(steps, static_cast<int>(SC_MAX_STEPS))));
}

int sc_get_pattern_length(SamplerCore *core, int pattern) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS) return 16;
    return core->patternLength[pattern].load();
}

static bool validStep(int pattern, int pad, int step) {
    return pattern >= 0 && pattern < SC_NUM_PATTERNS && pad >= 0 && pad < SC_NUM_PADS && step >= 0 &&
           step < SC_MAX_STEPS;
}

void sc_set_step(SamplerCore *core, int pattern, int pad, int step, float velocity, float semitones) {
    if (!core || !validStep(pattern, pad, step)) return;
    const int idx = SamplerCore::stepIndex(pattern, pad, step);
    const float v = std::isfinite(velocity) ? clampf(velocity, 0.0f, 1.0f) : 0.0f;
    const uint8_t q = v <= 0 ? 0 : static_cast<uint8_t>(std::max(1.0f, v * 255.0f));
    core->stepNote[idx].store(static_cast<int8_t>(clampf(std::round(semitones), -48, 48)));
    core->stepVel[idx].store(q);
}

float sc_get_step_velocity(SamplerCore *core, int pattern, int pad, int step) {
    if (!core || !validStep(pattern, pad, step)) return 0;
    return core->stepVel[SamplerCore::stepIndex(pattern, pad, step)].load(std::memory_order_relaxed) / 255.0f;
}

float sc_get_step_semitones(SamplerCore *core, int pattern, int pad, int step) {
    if (!core || !validStep(pattern, pad, step)) return 0;
    return core->stepNote[SamplerCore::stepIndex(pattern, pad, step)].load(std::memory_order_relaxed);
}

void sc_clear_pattern(SamplerCore *core, int pattern) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS) return;
    for (int pad = 0; pad < SC_NUM_PADS; ++pad)
        for (int s = 0; s < SC_MAX_STEPS; ++s) core->stepVel[SamplerCore::stepIndex(pattern, pad, s)].store(0);
}

void sc_copy_pattern(SamplerCore *core, int from, int to) {
    if (!core || from < 0 || from >= SC_NUM_PATTERNS || to < 0 || to >= SC_NUM_PATTERNS || from == to) return;
    for (int pad = 0; pad < SC_NUM_PADS; ++pad)
        for (int s = 0; s < SC_MAX_STEPS; ++s) {
            const int a = SamplerCore::stepIndex(from, pad, s), b = SamplerCore::stepIndex(to, pad, s);
            core->stepNote[b].store(core->stepNote[a].load());
            core->stepVel[b].store(core->stepVel[a].load());
        }
    core->patternLength[to].store(core->patternLength[from].load());
}

void sc_set_fx(SamplerCore *core, int fx, int on) {
    if (core && fx >= 0 && fx < SC_NUM_FX) core->fxOn[fx].store(on ? 1 : 0);
}

void sc_render(SamplerCore *core, float *left, float *right, int frames) {
    if (!core || !left || !right || frames <= 0) return;
    core->render(left, right, frames);
}

float sc_read_peak(SamplerCore *core) { return core ? core->peak.exchange(0.0f) : 0.0f; }

unsigned int sc_active_pads(SamplerCore *core, int bank) {
    if (!core || bank < 0 || bank >= SC_NUM_BANKS) return 0;
    return core->activeMask[bank].load(std::memory_order_relaxed);
}

int sc_detect_onsets(const float *mono, int frames, double sampleRate, int *out, int maxOut, float sensitivity) {
    if (!mono || !out || maxOut <= 0 || frames <= 0) return 0;
    out[0] = 0;
    int count = 1;
    const int hop = 256;
    const int nFrames = frames / hop;
    if (nFrames < 4) return count;
    // énergie par bloc, en dB
    std::vector<float> db(nFrames);
    for (int f = 0; f < nFrames; ++f) {
        double e = 0;
        for (int i = 0; i < hop; ++i) {
            const float x = mono[f * hop + i];
            e += x * x;
        }
        db[f] = 10.0f * std::log10(static_cast<float>(e / hop) + 1e-12f);
    }
    const float s = clampf(sensitivity, 0.0f, 1.0f);
    const float jump = 12.0f - 9.0f * s;  // hausse d'énergie demandée, en dB
    const float floorDb = -55.0f;
    const int minGap = std::max(1, static_cast<int>(0.06 * sampleRate / hop));
    int lastOnset = -minGap;
    for (int f = 3; f < nFrames && count < maxOut; ++f) {
        const float before = std::min(db[f - 1], std::min(db[f - 2], db[f - 3]));
        if (db[f] > floorDb && db[f] - before > jump && f - lastOnset >= minGap) {
            // remonte au début de l'attaque : premier échantillon au-dessus de 10 % du max du bloc
            const int start = (f - 1) * hop;
            float m = 0;
            for (int i = start; i < start + 2 * hop && i < frames; ++i) m = std::max(m, std::fabs(mono[i]));
            int pos = start;
            for (int i = start; i < start + 2 * hop && i < frames; ++i)
                if (std::fabs(mono[i]) > 0.1f * m) {
                    pos = i;
                    break;
                }
            pos = std::max(0, pos - static_cast<int>(0.001 * sampleRate));  // 1 ms de marge
            if (pos > out[count - 1] + hop) out[count++] = pos;
            lastOnset = f;
        }
    }
    return count;
}

}  // extern "C"
