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

#include "BassSynth.hpp"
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
    int slice;
};

constexpr int kScopeBins = SC_SCOPE_BINS;

struct PadParams {
    std::atomic<float> v[SC_P_COUNT];
    PadParams() {
        const float defaults[SC_P_COUNT] = {1.0f, 0.0f, 0.0f, 0.0f, 1.0f, 1.0f, 5.0f, 0.0f, 0.0f, 0.0f, 0.0f,
                                            0.0f,                       // delay
                                            0.0f, 0.5f, 1.0f, 1.0f,     // drive : type, quantité, tonalité, mix
                                            24.0f, 192000.0f,           // lofi : bits, fréquence
                                            0.0f, 4.0f, 0.5f, 4369.0f,  // sidechain : profondeur, durée, courbe, pas 1-5-9-13
                                            0.0f, 1.0f, 0.0f,           // mode, vitesse, sync
                                            80.0f, 4.0f, 0.05f, 0.5f, 0.2f,  // grain : taille, densité, dispersion, scan, spread
                                            0.0f, 0.0f, 1.0f, 0.0f};    // boucle : on, début, fin, durée (tenu)
        for (int i = 0; i < SC_P_COUNT; ++i) v[i].store(defaults[i], std::memory_order_relaxed);
    }
    float get(int p) const { return v[p].load(std::memory_order_relaxed); }
};

// Un grain : une courte fenêtre de Hann lue dans le sample.
struct Grain {
    double pos = 0, inc = 1;
    int age = 0, len = 0;
    float pl = 1, pr = 1;
    bool on = false;
};
constexpr int kGrains = 16;

struct Voice {
    bool active = false;
    int pad = -1;
    int sampleId = -1;
    const SampleBuffer *buf = nullptr;
    double pos = 0, inc = 1;
    double regionStart = 0, regionEnd = 0;
    float gainL = 1, gainR = 1;
    float env = 0, attackInc = 1;
    float releaseLen = 64;
    bool stopping = false;
    float fade = 1, fadeInc = 0;
    int filterMode = 0;  // 0 aucun, 1 passe-bas, 2 passe-haut
    dsp::SVF fL, fR;
    uint32_t age = 0;
    bool synth = false;  // voix du synthé de basse
    dsp::BassVoiceDSP bass;
    // modes stretch (1) et grain (2)
    int mode = 0;
    double scan = 0, scanInc = 0;     // position lue dans la zone et avance par sample
    double grainHop = 1, grainClock = 0;
    int grainLen = 1024;
    float spray = 0, spread = 0, grainGain = 1;
    double pitchRatio = 1;
    bool grainReverse = false;
    int64_t life = 0, lifeMax = 0;    // grain : durée de la note
    uint32_t rng = 1;
    int lastGrain = -1;
    // boucle
    bool loop = false;
    double loopA = 0, loopB = 0, loopXf = 0;
    bool gated = false;               // s'arrête au doigt levé
    float note = 0;
    int slice = -1;               // stretch : grain précédent, pour aligner le suivant (WSOLA)
    std::array<Grain, kGrains> grains{};
};

constexpr int kMaxBlock = 1024;
constexpr int kMaxBlockSteps = 16;

// État des effets d'insert d'un pad.
struct PadFx {
    dsp::Shaper s1L, s1R, s2L, s2R;
    dsp::DCBlock dcL, dcR;
    dsp::OnePole toneL, toneR;
    float toneSet = -1;
    float holdL = 0, holdR = 0, holdCount = 0;
    double scPos = -1;  // samples depuis le dernier déclenchement du sidechain, -1 = repos
};

// Gain du sidechain à la position x (0..1 de sa durée).
inline float sidechainGain(float x, float depth, float curve, float attackFrac) {
    if (x < 0 || x >= 1) return 1.0f;
    const float p = 0.35f + clampf(curve, 0.0f, 1.0f) * 3.5f;
    const float a = attackFrac > 0 ? std::min(1.0f, x / attackFrac) : 1.0f;
    return 1.0f - clampf(depth, 0.0f, 1.0f) * a * (1.0f - std::pow(x, p));
}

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
    std::array<std::atomic<int>, SC_NUM_PADS> padKind{};  // 0 mélodique, 1 batterie
    std::array<std::array<std::atomic<float>, SC_MAX_SLICES>, SC_NUM_PADS> sliceStart{};
    std::array<std::atomic<int>, SC_NUM_PADS> sliceCount{};
    std::atomic<float> globalPitch{0.0f};
    std::array<std::atomic<int>, SC_NUM_PADS> padBass{};
    std::array<std::atomic<int>, SC_NUM_PADS> padPoly{};        // voix max par pad (1 = mono)
    std::array<std::atomic<int>, SC_NUM_PADS> padVoiceCount{};  // voix qui sonnent, pour l'affichage
    std::array<std::array<std::atomic<float>, SC_B_COUNT>, SC_NUM_PADS> bassParams{};

    // --- bus de pads et bus d'effets partagés
    std::vector<float> padBufL, padBufR;
    std::array<bool, SC_NUM_PADS> padUsed{};
    std::array<PadFx, SC_NUM_PADS> padFx{};
    std::vector<float> mixL, mixR, revInL, revInR, dlyInL, dlyInR, clickBuf;
    std::array<std::pair<int, int>, kMaxBlockSteps> blockSteps{};
    int blockStepCount = 0;
    std::array<std::atomic<float>, SC_G_COUNT> globals{};
    dsp::Delay delay;
    float lastDelayTone = -1, lastReverbDecay = -1;

    // --- oscilloscope : forme d'onde du master sur la durée d'un pas
    std::array<std::atomic<float>, kScopeBins> scopeMin{}, scopeMax{};
    std::array<float, kScopeBins> scopeWorkMin{}, scopeWorkMax{};
    double scopePos = 0;
    std::atomic<uint32_t> scopeVersion{0};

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
    // réglages par pas : début et fin du sample (0 = réglage du pad, sinon 1..255 → 0..1), retrigger (0/1 = une fois)
    std::vector<std::atomic<uint8_t>> stepStart, stepEnd, stepRetrig;
    // longueur de la séquence de chaque pad, par pattern (0 = longueur du pattern)
    std::vector<std::atomic<int>> trackLength;
    std::array<std::atomic<int>, SC_NUM_PADS> trackStepNow{};
    int absStep = 0;  // pas écoulés depuis le début du pattern, sans retour à 0 quand il boucle
    struct Retrig {
        int left = 0;
        double interval = 0, countdown = 0;
        float vel = 0, note = 0, s0 = -1, s1 = -1;
        int slice = -1;
    };
    std::array<Retrig, SC_NUM_PADS> retrig{};
    int retrigActive = 0;
    // automation des effets punch-in : effets tenus à chaque pas du pattern, enregistrés avec ● en lecture
    std::vector<std::atomic<uint16_t>> fxAuto;
    int autoMask = 0;
    std::atomic<int> killAll{0};
    std::atomic<int> noFx{0};  // bouton « no fx » tenu : coupe l'automation (et l'efface si ● armé)

    bool fxActive(int f) const {
        if (fxOn[f].load(std::memory_order_relaxed)) return true;
        return !noFx.load(std::memory_order_relaxed) && ((autoMask >> f) & 1);
    }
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
          stepNote(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS),
          stepStart(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS),
          stepEnd(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS),
          stepRetrig(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS),
          trackLength(SC_NUM_PATTERNS * SC_NUM_PADS),
          fxAuto(SC_NUM_PATTERNS * SC_MAX_STEPS) {
        for (auto &s : samples) s.store(nullptr);
        for (auto &p : padSample) p.store(-1);
        for (auto &m : mute) m.store(0);
        for (auto &s : solo) s.store(0);
        for (auto &k : padKind) k.store(0);
        for (auto &b : padBass) b.store(0);
        for (auto &n : padPoly) n.store(1);
        for (auto &n : padVoiceCount) n.store(0);
        for (auto &pad : bassParams)
            for (auto &x : pad) x.store(0.0f);
        for (auto &c : sliceCount) c.store(0);
        for (auto &pad : sliceStart)
            for (auto &x : pad) x.store(0.0f);
        for (int i = 0; i < kScopeBins; ++i) {
            scopeMin[i].store(0);
            scopeMax[i].store(0);
            scopeWorkMin[i] = scopeWorkMax[i] = 0;
        }
        for (auto &m : activeMask) m.store(0);
        for (auto &c : chain) c.store(0);
        for (auto &l : patternLength) l.store(16);
        for (auto &f : fxOn) f.store(0);
        for (auto &v : stepVel) v.store(0, std::memory_order_relaxed);
        for (auto &n : stepNote) n.store(0, std::memory_order_relaxed);
        for (auto &x : stepStart) x.store(0, std::memory_order_relaxed);
        for (auto &x : stepEnd) x.store(0, std::memory_order_relaxed);
        for (auto &x : stepRetrig) x.store(0, std::memory_order_relaxed);
        for (auto &x : trackLength) x.store(0, std::memory_order_relaxed);
        for (auto &x : fxAuto) x.store(0, std::memory_order_relaxed);
        for (auto &x : trackStepNow) x.store(-1, std::memory_order_relaxed);
        skipStep.fill(-1);

        padBufL.assign(SC_NUM_PADS * kMaxBlock, 0.0f);
        padBufR.assign(SC_NUM_PADS * kMaxBlock, 0.0f);
        for (auto *b : {&mixL, &mixR, &revInL, &revInR, &dlyInL, &dlyInR, &clickBuf}) b->assign(kMaxBlock, 0.0f);
        padUsed.fill(false);
        for (auto &f : padFx) {
            f.dcL.set(sr);
            f.dcR.set(sr);
        }
        const float gdefaults[SC_G_COUNT] = {2.4f, 0.35f, 3.0f, 0.4f, 0.6f, 1.0f};
        for (int i = 0; i < SC_G_COUNT; ++i) globals[i].store(gdefaults[i]);
        delay.init(sr);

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
    // slice >= 0 : joue seulement ce morceau (pads batterie)
    void startVoice(int pad, float velocity, float semitones, int slice = -1, bool fromSeq = false,
                    float ovStart = -1, float ovEnd = -1) {
        if (padBass[pad].load(std::memory_order_relaxed)) {
            startBassVoice(pad, velocity, semitones);
            return;
        }
        const int sid = padSample[pad].load(std::memory_order_relaxed);
        if (sid < 0 || sid >= SC_MAX_SAMPLES) return;
        const SampleBuffer *buf = samples[sid].load(std::memory_order_acquire);
        if (!buf || buf->frames < 4) return;

        const PadParams &p = params[pad];
        Voice &v = allocateVoice(pad);
        v = Voice{};
        v.active = true;
        v.pad = pad;
        v.sampleId = sid;
        v.buf = buf;
        v.age = ++ageCounter;

        float start = clampf(p.get(SC_P_START), 0.0f, 1.0f);
        float end = clampf(p.get(SC_P_END), 0.0f, 1.0f);
        if (end < start) std::swap(start, end);
        const int nSlices = sliceCount[pad].load(std::memory_order_relaxed);
        if (slice >= 0 && nSlices > 0) {
            const int k = slice % nSlices;
            const float s0 = clampf(sliceStart[pad][k].load(std::memory_order_relaxed), 0.0f, 1.0f);
            const float s1 = (k + 1 < nSlices) ? clampf(sliceStart[pad][k + 1].load(std::memory_order_relaxed), 0.0f, 1.0f)
                                               : end;
            if (s1 > s0) {
                start = s0;
                end = s1;
            }
        }
        // réglage du pas (appui long en mode pas) : début et fin propres à ce pas
        if (ovStart >= 0) start = clampf(ovStart, 0.0f, 1.0f);
        if (ovEnd >= 0) end = clampf(ovEnd, 0.0f, 1.0f);
        if (end < start) std::swap(start, end);
        v.regionStart = start * (buf->frames - 1);
        v.regionEnd = end * (buf->frames - 1);
        if (v.regionEnd - v.regionStart < 32) {
            v.active = false;
            return;
        }
        const double ratio = std::pow(
            2.0, (p.get(SC_P_PITCH) + semitones + globalPitch.load(std::memory_order_relaxed)) / 12.0);
        const bool reverse = p.get(SC_P_REVERSE) > 0.5f;
        v.inc = reverse ? -ratio : ratio;
        v.pos = reverse ? v.regionEnd : v.regionStart;
        v.note = semitones;
        v.slice = slice;
        const int mode = static_cast<int>(p.get(SC_P_MODE) + 0.5f);
        if (mode == 1 || mode == 2) setupGrains(v, p, mode, ratio, reverse);
        setupLoop(v, p, mode, slice, fromSeq, *buf);

        const float gain = p.get(SC_P_GAIN) * clampf(velocity, 0.0f, 1.0f);
        const float pan = clampf(p.get(SC_P_PAN), -1.0f, 1.0f);
        const float angle = (pan + 1.0f) * 0.25f * dsp::kPi;  // panoramique à puissance constante
        v.gainL = gain * std::cos(angle) * 1.41421356f;
        v.gainR = gain * std::sin(angle) * 1.41421356f;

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

    // Respecte la polyphonie du pad : en mono, coupe la voix précédente (fondu de 3 ms) ;
    // en poly, coupe seulement les plus anciennes au-delà du nombre de voix choisi.
    // ---------------------------------------------------------------- boucle
    void setupLoop(Voice &v, const PadParams &p, int mode, int slice, bool fromSeq, const SampleBuffer &buf) {
        const double samplesPerStepNow = sr * 60.0 / std::max(20.0f, bpm.load(std::memory_order_relaxed)) / 4.0;
        const float hold = clampf(p.get(SC_P_HOLD_STEPS), 0.0f, 256.0f);
        const bool wantLoop = p.get(SC_P_LOOP) > 0.5f && slice < 0;
        if (wantLoop && mode != 2) {
            double a = clampf(p.get(SC_P_LOOP_START), 0.0f, 1.0f) * (buf.frames - 1);
            double b = clampf(p.get(SC_P_LOOP_END), 0.0f, 1.0f) * (buf.frames - 1);
            if (b < a) std::swap(a, b);
            a = std::max(a, v.regionStart);
            b = std::min(b, v.regionEnd);
            if (b - a >= 64) {
                v.loop = true;
                v.loopA = a;
                v.loopB = b;
                v.loopXf = std::min(0.01 * sr, (b - a) * 0.25);  // fondu enchaîné au point de boucle
            }
        }
        if (v.loop || mode == 2) {
            if (hold > 0.0f) v.lifeMax = static_cast<int64_t>(hold * samplesPerStepNow);
            else if (fromSeq) v.lifeMax = v.lifeMax > 0 ? v.lifeMax : static_cast<int64_t>(16 * samplesPerStepNow);
            else {
                v.gated = true;  // tenu : jusqu'au doigt levé
                v.lifeMax = static_cast<int64_t>(120.0 * sr);  // garde-fou
            }
        }
    }

    void releaseNotes(int pad, float semitones, int slice) {
        for (auto &v : voices)
            if (v.active && v.gated && !v.stopping && v.pad == pad && v.note == semitones && v.slice == slice) {
                v.stopping = true;
                v.fadeInc = 1.0f / std::max(64.0f, v.releaseLen);
            }
    }

    inline float readAt(const SampleBuffer &b, double pos, bool right) const {
        const int last = b.frames - 1;
        const double fl = std::floor(pos);
        const int i = std::min(last, std::max(0, static_cast<int>(fl)));
        const float t = static_cast<float>(pos - fl);
        const int im1 = std::max(0, i - 1), i1 = std::min(last, i + 1), i2 = std::min(last, i + 2);
        const float *d = right ? b.right.data() : b.left.data();
        return dsp::hermite(d[im1], d[i], d[i1], d[i2], t);
    }

    // ---------------------------------------------------------------- stretch et grain
    static float rand01(uint32_t &s) {
        s = s * 1664525u + 1013904223u;
        return static_cast<float>(s >> 8) * (1.0f / 16777216.0f);
    }

    void setupGrains(Voice &v, const PadParams &p, int mode, double ratio, bool reverse) {
        v.mode = mode;
        v.pitchRatio = ratio;
        v.grainReverse = reverse;
        v.rng = v.age * 2654435761u + 12345u;
        const double regionLen = v.regionEnd - v.regionStart;
        const double samplesPerStep = sr * 60.0 / std::max(20.0f, bpm.load(std::memory_order_relaxed)) / 4.0;
        const float sync = clampf(p.get(SC_P_SYNC), 0.0f, 256.0f);
        if (mode == 1) {
            // stretch : grains de 70 ms, 4 à la fois, aucune dispersion → la hauteur reste, la durée change
            double speed = clampf(p.get(SC_P_SPEED), 0.1f, 4.0f);
            if (sync > 0.0f) speed = regionLen / (sync * samplesPerStep);
            speed = std::min(8.0, std::max(0.05, speed));
            v.grainLen = std::max(64, static_cast<int>(0.07 * sr));
            v.grainHop = v.grainLen / 4.0;
            v.grainGain = 0.5f;
            v.spray = 0;
            v.spread = 0;
            v.scanInc = reverse ? -speed : speed;
        } else {
            const float sizeMs = clampf(p.get(SC_P_GRAIN_SIZE), 10.0f, 500.0f);
            const float overlap = clampf(p.get(SC_P_GRAIN_DENSITY), 1.0f, 8.0f);
            v.grainLen = std::max(32, static_cast<int>(sizeMs * 0.001f * sr));
            v.grainHop = v.grainLen / overlap;
            v.grainGain = std::min(1.0f, 2.0f / overlap);
            v.spray = clampf(p.get(SC_P_GRAIN_SPRAY), 0.0f, 1.0f);
            v.spread = clampf(p.get(SC_P_GRAIN_SPREAD), 0.0f, 1.0f);
            const double scan = clampf(p.get(SC_P_GRAIN_SCAN), -2.0f, 2.0f);
            v.scanInc = reverse ? -scan : scan;
            double life;
            if (sync > 0.0f) life = sync * samplesPerStep;
            else if (std::fabs(scan) > 0.05) life = regionLen / std::fabs(scan);
            else life = 16 * samplesPerStep;
            v.lifeMax = static_cast<int64_t>(std::min(life, 60.0 * sr));
        }
        v.scan = reverse ? v.regionEnd : v.regionStart;
        v.grainClock = 0;
        v.life = 0;
    }

    void spawnGrain(Voice &v) {
        Grain *g = nullptr;
        for (auto &gr : v.grains)
            if (!gr.on) {
                g = &gr;
                break;
            }
        if (!g) return;
        const double regionLen = v.regionEnd - v.regionStart;
        double pos = v.scan;
        if (v.spray > 0) pos += (rand01(v.rng) * 2.0f - 1.0f) * v.spray * regionLen;
        if (v.mode == 2) {  // grain : la zone boucle
            pos = v.regionStart + std::fmod(std::fmod(pos - v.regionStart, regionLen) + regionLen, regionLen);
        }
        double inc = v.pitchRatio;
        float pan = 0;
        if (v.spread > 0) {
            inc *= std::pow(2.0, (rand01(v.rng) * 2.0f - 1.0f) * v.spread * 0.5 / 12.0);  // ±0,5 demi-ton max
            pan = (rand01(v.rng) * 2.0f - 1.0f) * v.spread;
        }
        if (v.grainReverse) inc = -inc;
        // stretch : on cale le nouveau grain sur la suite naturelle du précédent (WSOLA),
        // sinon les grains se superposent hors phase et le son « phase ».
        if (v.mode == 1 && v.lastGrain >= 0 && v.grains[v.lastGrain].on)
            pos = alignGrain(*v.buf, v.grains[v.lastGrain].pos, pos, inc);
        v.lastGrain = static_cast<int>(g - v.grains.data());
        g->on = true;
        g->pos = pos;
        g->inc = inc;
        g->age = 0;
        g->len = v.grainLen;
        const float angle = (pan + 1.0f) * 0.25f * dsp::kPi;
        g->pl = std::cos(angle) * 1.41421356f;
        g->pr = std::sin(angle) * 1.41421356f;
    }

    // Cherche autour de target la position qui ressemble le plus à la suite du grain précédent.
    double alignGrain(const SampleBuffer &b, double cont, double target, double inc) const {
        const int last = b.frames - 1;
        const int n = 128;               // points comparés
        const int stride = 2;
        const int tol = static_cast<int>(0.012 * sr);
        auto at = [&](double p) -> float {
            const int i = static_cast<int>(p);
            if (i < 0 || i > last) return 0.0f;
            return b.left[i] + b.right[i];
        };
        float ref[n];
        for (int k = 0; k < n; ++k) ref[k] = at(cont + k * stride * inc);
        double best = target;
        float bestScore = -1e30f;
        for (int d = -tol; d <= tol; d += 2) {
            const double start = target + d;
            float score = 0;
            for (int k = 0; k < n; ++k) score += ref[k] * at(start + k * stride * inc);
            if (score > bestScore) {
                bestScore = score;
                best = start;
            }
        }
        return best;
    }

    // Somme des grains d'une voix ; renvoie false quand la voix est terminée.
    bool renderGrains(Voice &v, float &l, float &r, float &endGain) {
        const SampleBuffer &b = *v.buf;
        const int last = b.frames - 1;
        endGain = 1.0f;
        bool spawning = true;
        if (v.mode == 1) {
            const double remaining = v.scanInc > 0 ? (v.regionEnd - v.scan) : (v.scan - v.regionStart);
            if (remaining <= 0) spawning = false;
            else {
                const double remainingOut = remaining / std::fabs(v.scanInc);
                if (remainingOut < v.releaseLen) endGain = static_cast<float>(remainingOut / v.releaseLen);
            }
        }
        if (v.mode == 1 && v.loop) {
            spawning = true;
            endGain = 1.0f;
        }
        if (spawning) {
            v.grainClock -= 1.0;
            if (v.grainClock <= 0) {
                spawnGrain(v);
                v.grainClock += v.grainHop;
            }
        }
        l = r = 0;
        bool any = false;
        const float twoPiOverLen = 2.0f * dsp::kPi / static_cast<float>(v.grainLen);
        for (auto &g : v.grains) {
            if (!g.on) continue;
            any = true;
            if (g.pos >= 0 && g.pos < last) {
                const float w = 0.5f - 0.5f * std::cos(twoPiOverLen * static_cast<float>(g.age));
                const double fl = std::floor(g.pos);
                const int i = static_cast<int>(fl);
                const float t = static_cast<float>(g.pos - fl);
                const int im1 = std::max(0, i - 1), i1 = std::min(last, i + 1), i2 = std::min(last, i + 2);
                l += w * g.pl * dsp::hermite(b.left[im1], b.left[i], b.left[i1], b.left[i2], t);
                r += w * g.pr * dsp::hermite(b.right[im1], b.right[i], b.right[i1], b.right[i2], t);
            }
            g.pos += g.inc;
            if (++g.age >= g.len) g.on = false;
        }
        l *= v.grainGain;
        r *= v.grainGain;
        v.scan += v.scanInc;
        if (v.mode == 2) {
            const double regionLen = v.regionEnd - v.regionStart;
            if (v.scan > v.regionEnd) v.scan -= regionLen;
            if (v.scan < v.regionStart) v.scan += regionLen;
        } else if (v.loop) {
            const double len = v.loopB - v.loopA;
            if (v.scanInc > 0 && v.scan >= v.loopB) v.scan -= len;
            if (v.scanInc < 0 && v.scan <= v.loopA) v.scan += len;
        }
        return spawning || any;
    }

    Voice &allocateVoice(int pad) {
        const int poly = std::max(1, padPoly[pad].load(std::memory_order_relaxed));
        for (;;) {
            int count = 0;
            Voice *oldest = nullptr;
            for (auto &v : voices)
                if (v.active && v.pad == pad && !v.stopping) {
                    ++count;
                    if (!oldest || v.age < oldest->age) oldest = &v;
                }
            if (count < poly || !oldest) break;
            oldest->stopping = true;
            oldest->fadeInc = 1.0f / (0.003f * sr);
        }
        for (auto &v : voices)
            if (!v.active) return v;
        Voice *oldest = &voices[0];
        for (auto &v : voices)
            if (v.age < oldest->age) oldest = &v;
        return *oldest;
    }

    void startBassVoice(int pad, float velocity, float semitones) {
        const PadParams &p = params[pad];
        Voice &v = allocateVoice(pad);
        v = Voice{};
        v.active = true;
        v.synth = true;
        v.pad = pad;
        v.age = ++ageCounter;
        float bp[SC_B_COUNT];
        for (int i = 0; i < SC_B_COUNT; ++i) bp[i] = bassParams[pad][i].load(std::memory_order_relaxed);
        const float semis = semitones + p.get(SC_P_PITCH) + globalPitch.load(std::memory_order_relaxed);
        v.bass.start(bp, sr, semis, velocity);
        const float gain = p.get(SC_P_GAIN);
        const float pan = clampf(p.get(SC_P_PAN), -1.0f, 1.0f);
        const float angle = (pan + 1.0f) * 0.25f * dsp::kPi;
        v.gainL = gain * std::cos(angle) * 1.41421356f;
        v.gainR = gain * std::sin(angle) * 1.41421356f;
        v.env = 1.0f;
        v.attackInc = 1.0f;
    }

    inline void renderVoice(Voice &v, float &outL, float &outR) {
        if (v.synth) {
            float s = v.bass.process();
            if (v.bass.done) {
                v.active = false;
                return;
            }
            if (v.stopping) {
                v.fade -= v.fadeInc;
                if (v.fade <= 0) {
                    v.active = false;
                    return;
                }
                s *= v.fade;
            }
            outL += s * v.gainL;
            outR += s * v.gainR;
            return;
        }
        if (v.lifeMax > 0 && ++v.life >= v.lifeMax && !v.stopping) {
            v.stopping = true;
            v.fadeInc = 1.0f / std::max(64.0f, v.releaseLen);
        }
        float l, r, endGain = 1.0f;
        if (v.mode != 0) {
            if (!renderGrains(v, l, r, endGain)) {
                v.active = false;
                return;
            }
        } else {
            const SampleBuffer &b = *v.buf;
            const bool forward = v.inc > 0;
            const double remaining = forward ? (v.regionEnd - v.pos) : (v.pos - v.regionStart);
            if (remaining <= 0) {
                v.active = false;
                return;
            }
            l = readAt(b, v.pos, false);
            r = readAt(b, v.pos, true);
            if (v.loop) {
                // fondu enchaîné : près de la fin de boucle, on mélange avec le début (et inversement à l'envers)
                const double len = v.loopB - v.loopA;
                double a = -1, other = 0;
                if (forward && v.pos > v.loopB - v.loopXf && v.pos < v.loopB) {
                    a = (v.pos - (v.loopB - v.loopXf)) / v.loopXf;
                    other = v.pos - len;
                } else if (!forward && v.pos < v.loopA + v.loopXf && v.pos > v.loopA) {
                    a = ((v.loopA + v.loopXf) - v.pos) / v.loopXf;
                    other = v.pos + len;
                }
                if (a >= 0) {
                    const float ga = std::sqrt(static_cast<float>(a)), gb = std::sqrt(static_cast<float>(1 - a));
                    l = gb * l + ga * readAt(b, other, false);
                    r = gb * r + ga * readAt(b, other, true);
                }
                v.pos += v.inc;
                if (forward && v.pos >= v.loopB) v.pos -= len;
                if (!forward && v.pos <= v.loopA) v.pos += len;
            } else {
                v.pos += v.inc;
                const double releaseSamples = v.releaseLen * std::fabs(v.inc);
                if (remaining < releaseSamples) endGain = static_cast<float>(remaining / releaseSamples);
            }
        }

        if (v.filterMode) {
            float lp, hp;
            v.fL.process(l, lp, hp);
            l = (v.filterMode == 1) ? lp : hp;
            v.fR.process(r, lp, hp);
            r = (v.filterMode == 1) ? lp : hp;
        }

        if (v.env < 1.0f) v.env = std::min(1.0f, v.env + v.attackInc);
        float g = v.env * endGain;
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
    }

    // ---------------------------------------------------------------- séquenceur
    int trackLen(int pat, int pad) const {
        const int t = trackLength[pat * SC_NUM_PADS + pad].load(std::memory_order_relaxed);
        const int l = t > 0 ? t : patternLength[pat].load(std::memory_order_relaxed);
        return std::max(1, std::min(l, static_cast<int>(SC_MAX_STEPS)));
    }

    static float decodePos(uint8_t u) { return u == 0 ? -1.0f : (u - 1) / 254.0f; }

    void fireStep(int s, bool anySolo, double sps) {
        const int pat = currentPattern.load(std::memory_order_relaxed);
        // effets : ceux tenus au doigt s'enregistrent sur ce pas (● armé), puis rejouent à chaque tour
        {
            int ui = 0;
            for (int f = 0; f < SC_NUM_FX; ++f)
                if (fxOn[f].load(std::memory_order_relaxed)) ui |= 1 << f;
            std::atomic<uint16_t> &slot = fxAuto[pat * SC_MAX_STEPS + s];
            const bool rec = recording.load(std::memory_order_relaxed);
            if (noFx.load(std::memory_order_relaxed)) {
                if (rec) slot.store(0, std::memory_order_relaxed);  // « no fx » enregistré sur ce pas
            } else if (ui && rec) {
                slot.store(static_cast<uint16_t>(ui), std::memory_order_relaxed);
            }
            autoMask = slot.load(std::memory_order_relaxed);
        }
        for (int pad = 0; pad < SC_NUM_PADS; ++pad) {
            const int ls = absStep % trackLen(pat, pad);  // pas local de la séquence du pad
            trackStepNow[pad].store(ls, std::memory_order_relaxed);
            const int idx = stepIndex(pat, pad, ls);
            const uint8_t vel = stepVel[idx].load(std::memory_order_relaxed);
            if (!vel) continue;
            if (skipStep[pad] == ls) {  // déjà joué en live juste avant ce pas
                skipStep[pad] = -1;
                continue;
            }
            if (!padAudible(pad, anySolo)) continue;
            const int note = stepNote[idx].load(std::memory_order_relaxed);
            const float s0 = decodePos(stepStart[idx].load(std::memory_order_relaxed));
            const float s1 = decodePos(stepEnd[idx].load(std::memory_order_relaxed));
            const bool drum = padKind[pad].load(std::memory_order_relaxed) == 1;
            const float semis = drum ? 0.0f : static_cast<float>(note);
            const int slice = drum ? note : -1;
            startVoice(pad, vel / 255.0f, semis, slice, true, s0, s1);
            const int r = stepRetrig[idx].load(std::memory_order_relaxed);
            if (r > 1) {
                Retrig &rt = retrig[pad];
                if (rt.left == 0) ++retrigActive;
                rt.left = r - 1;
                rt.interval = sps / r;
                rt.countdown = rt.interval;
                rt.vel = vel / 255.0f;
                rt.note = semis;
                rt.slice = slice;
                rt.s0 = s0;
                rt.s1 = s1;
            } else if (retrig[pad].left > 0) {
                retrig[pad].left = 0;
                --retrigActive;
            }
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
            const int next = chain[chainIndex].load(std::memory_order_relaxed);
            if (next != currentPattern.load(std::memory_order_relaxed)) absStep = -1;
            currentPattern.store(next, std::memory_order_relaxed);
            return;
        }
        const int q = queuedPattern.exchange(-1, std::memory_order_relaxed);
        if (q >= 0 && q != currentPattern.load(std::memory_order_relaxed)) {
            currentPattern.store(q, std::memory_order_relaxed);
            absStep = -1;  // les séquences repartent du début avec le nouveau pattern
        }
    }

    void recordLive(int pad, float velocity, float semitones, int slice) {
        // pads batterie : le pas mémorise le numéro de slice ; mélodiques : la transposition
        if (padKind[pad].load(std::memory_order_relaxed) == 1) semitones = static_cast<float>(std::max(0, slice));
        // quantification au pas le plus proche
        const int pat = currentPattern.load(std::memory_order_relaxed);
        const int len = trackLen(pat, pad);
        const int cur = std::max(0, absStep);
        int s = cur % len;
        if (stepPhase >= 0.5) {
            s = (cur + 1) % len;
            skipStep[pad] = s;  // le son vient d'être joué, on n'en rejoue pas un second
        } else if (!stepFired) {
            skipStep[pad] = s;  // le pas n'est pas encore parti (swing, départ) : pas de double
        }
        const int idx = stepIndex(pat, pad, s);
        stepVel[idx].store(static_cast<uint8_t>(clampf(velocity, 0.004f, 1.0f) * 255.0f), std::memory_order_relaxed);
        stepNote[idx].store(static_cast<int8_t>(clampf(std::round(semitones), -48, 48)), std::memory_order_relaxed);
        stepStart[idx].store(0, std::memory_order_relaxed);
        stepEnd[idx].store(0, std::memory_order_relaxed);
        stepRetrig[idx].store(0, std::memory_order_relaxed);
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

    // Effets d'insert d'un pad sur le bloc : saturation, lofi, sidechain, puis envois.
    void processPad(int p, int frames, bool isPlaying, double sps) {
        const PadParams &prm = params[p];
        PadFx &fx = padFx[p];
        const float depth = prm.get(SC_P_SC_DEPTH);
        const bool sidechain = depth > 0.001f && isPlaying;
        if (!isPlaying) fx.scPos = -1;
        if (!padUsed[p] && !sidechain) return;

        const int mask = static_cast<int>(prm.get(SC_P_SC_MASK)) & 0xFFFF;
        const double scLen = std::max(16.0, sps * clampf(prm.get(SC_P_SC_LENGTH), 0.25f, 8.0f));
        const float scCurve = prm.get(SC_P_SC_CURVE);
        const float attackFrac = static_cast<float>(0.0015 * sr / scLen);

        if (!padUsed[p]) {  // pad silencieux : on fait seulement avancer l'enveloppe du sidechain
            int lastTrig = -1;
            for (int k = 0; k < blockStepCount; ++k)
                if (mask & (1 << (blockSteps[k].second % 16))) lastTrig = blockSteps[k].first;
            if (lastTrig >= 0) fx.scPos = frames - lastTrig;
            else if (fx.scPos >= 0) fx.scPos += frames;
            return;
        }

        const int type = static_cast<int>(prm.get(SC_P_DRIVE_TYPE));
        const float drive = clampf(prm.get(SC_P_DRIVE), 0.0f, 1.0f);
        const float mix = clampf(prm.get(SC_P_DRIVE_MIX), 0.0f, 1.0f);
        const float tone = clampf(prm.get(SC_P_DRIVE_TONE), 0.0f, 1.0f);
        if (tone != fx.toneSet) {
            fx.toneSet = tone;
            const float fc = 600.0f * std::pow(35.0f, tone);  // 600 Hz .. 21 kHz
            fx.toneL.set(fc, sr);
            fx.toneR.set(fc, sr);
        }
        const float inGain = (type == 4) ? (1.0f + drive * 9.0f) : dsp::dbToGain(drive * 36.0f);
        const float bits = clampf(prm.get(SC_P_LOFI_BITS), 2.0f, 24.0f);
        const float rate = prm.get(SC_P_LOFI_RATE);
        const bool lofiBits = bits < 23.5f;
        const bool lofiRate = rate < sr * 0.98f;
        const float levels = std::pow(2.0f, bits - 1.0f);
        const float holdStep = lofiRate ? sr / std::max(200.0f, rate) : 1.0f;
        const float revSend = clampf(prm.get(SC_P_REVERB), 0.0f, 1.0f);
        const float dlySend = clampf(prm.get(SC_P_DELAY), 0.0f, 1.0f);

        float *bl = &padBufL[p * kMaxBlock];
        float *br = &padBufR[p * kMaxBlock];
        int nextStep = 0;
        for (int n = 0; n < frames; ++n) {
            float l = bl[n], r = br[n];
            bl[n] = br[n] = 0.0f;  // le bus est vidé au passage

            if (type > 0) {
                float wl, wr;
                if (type == 5) {  // gabber : deux étages, doux puis dur
                    wl = fx.s2L.process(3, 1.8f * fx.s1L.process(1, l * inGain));
                    wr = fx.s2R.process(3, 1.8f * fx.s1R.process(1, r * inGain));
                } else {
                    wl = fx.s1L.process(type, l * inGain);
                    wr = fx.s1R.process(type, r * inGain);
                }
                wl = fx.dcL.process(wl) * 0.8f;
                wr = fx.dcR.process(wr) * 0.8f;
                if (tone < 0.999f) {
                    wl = fx.toneL.process(wl);
                    wr = fx.toneR.process(wr);
                }
                l += (wl - l) * mix;
                r += (wr - r) * mix;
            }

            if (lofiRate) {
                fx.holdCount += 1.0f;
                if (fx.holdCount >= holdStep) {
                    fx.holdCount -= holdStep;
                    fx.holdL = l;
                    fx.holdR = r;
                }
                l = fx.holdL;
                r = fx.holdR;
            }
            if (lofiBits) {
                l = std::round(l * levels) / levels;
                r = std::round(r * levels) / levels;
            }

            if (sidechain) {
                while (nextStep < blockStepCount && blockSteps[nextStep].first <= n) {
                    if (mask & (1 << (blockSteps[nextStep].second % 16))) fx.scPos = 0;
                    ++nextStep;
                }
                if (fx.scPos >= 0) {
                    const float g = sidechainGain(static_cast<float>(fx.scPos / scLen), depth, scCurve, attackFrac);
                    l *= g;
                    r *= g;
                    fx.scPos += 1.0;
                    if (fx.scPos >= scLen) fx.scPos = -1;
                }
            }

            mixL[n] += l;
            mixR[n] += r;
            revInL[n] += l * revSend;
            revInR[n] += r * revSend;
            dlyInL[n] += l * dlySend;
            dlyInR[n] += r * dlySend;
        }
        padUsed[p] = false;
    }

    void publishScope() {
        for (int i = 0; i < kScopeBins; ++i) {
            scopeMin[i].store(scopeWorkMin[i], std::memory_order_relaxed);
            scopeMax[i].store(scopeWorkMax[i], std::memory_order_relaxed);
            scopeWorkMin[i] = scopeWorkMax[i] = 0;
        }
        scopePos = 0;
        scopeVersion.fetch_add(1, std::memory_order_release);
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
            if (v.active && !v.synth && samples[v.sampleId].load(std::memory_order_acquire) != v.buf) v.active = false;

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
            absStep = 0;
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
        if (!isPlaying && wasPlaying) {
            currentStep.store(-1, std::memory_order_relaxed);
            for (auto &x : trackStepNow) x.store(-1, std::memory_order_relaxed);
            for (auto &rt : retrig) rt.left = 0;
            retrigActive = 0;
            autoMask = 0;
        }
        if (killAll.exchange(0, std::memory_order_relaxed)) {  // bouton stop : on coupe tout (fondu de 5 ms)
            for (auto &v : voices)
                if (v.active && !v.stopping) {
                    v.stopping = true;
                    v.fadeInc = 1.0f / (0.005f * sr);
                }
            for (auto &rt : retrig) rt.left = 0;
            retrigActive = 0;
        }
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
            if (e.velocity < 0) {
                releaseNotes(e.pad, e.semitones, e.slice);
            } else {
                startVoice(e.pad, e.velocity, e.semitones, e.slice);
                if (rec) recordLive(e.pad, e.velocity, e.semitones, e.slice);
            }
            head = (head + 1) % kEventQueue;
        }
        qHead.store(head, std::memory_order_release);

        // 4. effets demandés
        int wantBuf = -1, wantPitch = -1;
        const int bufFxList[] = {SC_FX_LOOP16, SC_FX_LOOP12, SC_FX_LOOP_SHORT, SC_FX_LOOP_SHORTER,
                                 SC_FX_STUTTER4, SC_FX_STUTTER3, SC_FX_REVERSE};
        for (int f : bufFxList)
            if (fxActive(f)) {
                wantBuf = f;
                break;
            }
        const int pitchList[] = {SC_FX_UNISON, SC_FX_UNISON_LOW, SC_FX_OCTAVE_UP, SC_FX_OCTAVE_DOWN};
        for (int f : pitchList)
            if (fxActive(f)) {
                wantPitch = f;
                break;
            }
        if (wantBuf >= 0 && wantBuf != bufFx) engageBufferFx(wantBuf, sps);
        if (wantPitch >= 0 && wantPitch != pitchFx) configurePitchFx(wantPitch);
        const float lpT = fxActive(SC_FX_LOWPASS) ? 1.0f : 0.0f;
        const float hpT = fxActive(SC_FX_HIGHPASS) ? 1.0f : 0.0f;
        const float distT = fxActive(SC_FX_DISTORTION) ? 1.0f : 0.0f;
        const float crushT = fxActive(SC_FX_BITCRUSH) ? 1.0f : 0.0f;
        const float throwT = fxActive(SC_FX_REVERB_THROW) ? 1.0f : 0.0f;
        const float bufT = wantBuf >= 0 ? 1.0f : 0.0f;
        const float pitchT = wantPitch >= 0 ? 1.0f : 0.0f;
        const float crushStep = sr / 11025.0f;

        // ---- Étape A : séquenceur et voix, chaque voix écrit dans le bus de son pad
        blockStepCount = 0;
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
                    fireStep(step, anySolo, sps);
                    publishScope();
                    if (blockStepCount < kMaxBlockSteps) blockSteps[blockStepCount++] = {n, step};
                }
                stepPhase += 1.0 / sps;
                if (stepPhase >= 1.0) {
                    stepPhase -= 1.0;
                    stepFired = false;
                    ++step;
                    ++absStep;
                    if (step >= len) {
                        step = 0;
                        advancePattern();
                        if (absStep < 0) absStep = 0;
                    }
                }
            }

            // --- retriggers en cours (pas répétés 2 à 8 fois)
            if (retrigActive > 0) {
                for (int pad = 0; pad < SC_NUM_PADS; ++pad) {
                    Retrig &rt = retrig[pad];
                    if (rt.left <= 0) continue;
                    rt.countdown -= 1.0;
                    if (rt.countdown <= 0) {
                        if (padAudible(pad, anySolo)) startVoice(pad, rt.vel, rt.note, rt.slice, true, rt.s0, rt.s1);
                        rt.countdown += rt.interval;
                        if (--rt.left == 0) --retrigActive;
                    }
                }
            }

            // --- voix -> bus des pads
            for (auto &v : voices)
                if (v.active) {
                    const int base = v.pad * kMaxBlock + n;
                    renderVoice(v, padBufL[base], padBufR[base]);
                    padUsed[v.pad] = true;
                }

            // --- métronome (pas envoyé dans les effets)
            float click = 0;
            if (clickEnv > 1e-4f) {
                clickPhase += clickFreq / sr;
                click = clickEnv * std::sin(2.0f * dsp::kPi * clickPhase);
                clickEnv *= 0.9985f;
            }
            clickBuf[n] = click;
        }

        // ---- Étape B : effets d'insert de chaque pad, puis envois reverb / delay
        for (int n = 0; n < frames; ++n) mixL[n] = mixR[n] = revInL[n] = revInR[n] = dlyInL[n] = dlyInR[n] = 0;
        for (int p = 0; p < SC_NUM_PADS; ++p) processPad(p, frames, isPlaying, sps);

        // ---- Étape C : master
        const float dlyFb = clampf(globals[SC_G_DELAY_FEEDBACK].load(std::memory_order_relaxed), 0.0f, 0.95f);
        const bool pingpong = globals[SC_G_DELAY_PINGPONG].load(std::memory_order_relaxed) > 0.5f;
        delay.target = static_cast<float>(sps * clampf(globals[SC_G_DELAY_STEPS].load(std::memory_order_relaxed), 0.25f, 16.0f));
        const float dTone = clampf(globals[SC_G_DELAY_TONE].load(std::memory_order_relaxed), 0.0f, 1.0f);
        if (dTone != lastDelayTone) {
            lastDelayTone = dTone;
            delay.toneL.set(500.0f * std::pow(36.0f, dTone), sr);
            delay.toneR.set(500.0f * std::pow(36.0f, dTone), sr);
        }
        const float rDecay = globals[SC_G_REVERB_DECAY].load(std::memory_order_relaxed);
        if (rDecay != lastReverbDecay) {
            lastReverbDecay = rDecay;
            reverb.setDecay(rDecay);
        }
        reverb.damp = clampf(globals[SC_G_REVERB_DAMP].load(std::memory_order_relaxed), 0.0f, 0.95f);

        float blockPeak = 0;
        for (int n = 0; n < frames; ++n) {
            float l = mixL[n], r = mixR[n];
            const float sendL = revInL[n], sendR = revInR[n];
            const float click = clickBuf[n];
            float dl, dr;
            delay.process(dlyInL[n], dlyInR[n], dlyFb, pingpong, dl, dr);
            l += dl;
            r += dr;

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
            {
                // oscilloscope : une fenêtre = un pas (calée sur les pas pendant la lecture)
                const int bin = std::min(kScopeBins - 1, static_cast<int>(scopePos / sps * kScopeBins));
                const float m = 0.5f * (l + r);
                scopeWorkMin[bin] = std::min(scopeWorkMin[bin], m);
                scopeWorkMax[bin] = std::max(scopeWorkMax[bin], m);
                scopePos += 1.0;
                if (scopePos >= sps && !isPlaying) publishScope();
                if (scopePos >= sps * 2) publishScope();  // sécurité si le tempo change
            }
            outL[n] = l;
            if (outR != outL) outR[n] = r;
        }

        // 5. publication pour l'interface
        float prev = peak.load(std::memory_order_relaxed);
        while (blockPeak > prev && !peak.compare_exchange_weak(prev, blockPeak, std::memory_order_relaxed)) {
        }
        uint32_t masks[SC_NUM_BANKS] = {0, 0, 0, 0};
        int counts[SC_NUM_PADS] = {};
        for (auto &v : voices)
            if (v.active && !v.stopping) {
                masks[v.pad / SC_PADS_PER_BANK] |= 1u << (v.pad % SC_PADS_PER_BANK);
                ++counts[v.pad];
            }
        for (int p = 0; p < SC_NUM_PADS; ++p) padVoiceCount[p].store(counts[p], std::memory_order_relaxed);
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

void sc_release(SamplerCore *core, int pad, float semitones, int slice) {
    if (!core || pad < 0 || pad >= SC_NUM_PADS) return;
    const int tail = core->qTail.load(std::memory_order_relaxed);
    const int next = (tail + 1) % kEventQueue;
    if (next == core->qHead.load(std::memory_order_acquire)) return;
    core->queue[tail] = {pad, -1.0f, semitones, slice};
    core->qTail.store(next, std::memory_order_release);
}

void sc_trigger(SamplerCore *core, int pad, float velocity, float semitones, int slice) {
    if (!core || pad < 0 || pad >= SC_NUM_PADS) return;
    const int tail = core->qTail.load(std::memory_order_relaxed);
    const int next = (tail + 1) % kEventQueue;
    if (next == core->qHead.load(std::memory_order_acquire)) return;  // file pleine
    core->queue[tail] = {pad, velocity, semitones, slice};
    core->qTail.store(next, std::memory_order_release);
}

void sc_set_mute(SamplerCore *core, int pad, int muted) {
    if (core && pad >= 0 && pad < SC_NUM_PADS) core->mute[pad].store(muted ? 1 : 0);
}

void sc_set_pad_kind(SamplerCore *core, int pad, int kind) {
    if (core && pad >= 0 && pad < SC_NUM_PADS) core->padKind[pad].store(kind == 1 ? 1 : 0);
}

void sc_set_pad_poly(SamplerCore *core, int pad, int voices) {
    if (core && pad >= 0 && pad < SC_NUM_PADS) core->padPoly[pad].store(std::max(1, std::min(voices, 8)));
}

void sc_pad_voice_counts(SamplerCore *core, int bank, int *out16) {
    if (!core || !out16 || bank < 0 || bank >= SC_NUM_BANKS) return;
    for (int i = 0; i < SC_PADS_PER_BANK; ++i)
        out16[i] = core->padVoiceCount[bank * SC_PADS_PER_BANK + i].load(std::memory_order_relaxed);
}

void sc_set_pad_slices(SamplerCore *core, int pad, const float *starts, int count) {
    if (!core || pad < 0 || pad >= SC_NUM_PADS) return;
    count = std::max(0, std::min(count, static_cast<int>(SC_MAX_SLICES)));
    core->sliceCount[pad].store(0);  // désactive pendant l'écriture
    for (int i = 0; i < count; ++i) core->sliceStart[pad][i].store(starts ? clampf(starts[i], 0.0f, 1.0f) : 0.0f);
    core->sliceCount[pad].store(count);
}

void sc_set_pad_bass(SamplerCore *core, int pad, const float *params, int count) {
    if (!core || pad < 0 || pad >= SC_NUM_PADS) return;
    if (!params) {
        core->padBass[pad].store(0);
        return;
    }
    count = std::min(count, static_cast<int>(SC_B_COUNT));
    for (int i = 0; i < count; ++i)
        if (std::isfinite(params[i])) core->bassParams[pad][i].store(params[i], std::memory_order_relaxed);
    core->padBass[pad].store(1);
}

int sc_render_bass(const float *params, int count, double sampleRate, float semitones, float *out, int maxFrames) {
    if (!params || !out || maxFrames <= 0 || count < SC_B_COUNT) return 0;
    dsp::BassVoiceDSP v;
    v.start(params, static_cast<float>(sampleRate), semitones, 1.0f);
    int n = 0;
    while (n < maxFrames) {
        const float s = v.process();
        if (v.done) break;
        out[n++] = s;
    }
    return n;
}

void sc_set_global_pitch(SamplerCore *core, float semitones) {
    if (core && std::isfinite(semitones)) core->globalPitch.store(clampf(semitones, -24.0f, 24.0f));
}

unsigned int sc_read_scope(SamplerCore *core, float *minOut, float *maxOut, int bins) {
    if (!core || !minOut || !maxOut) return 0;
    bins = std::min(bins, static_cast<int>(SC_SCOPE_BINS));
    for (int i = 0; i < bins; ++i) {
        minOut[i] = core->scopeMin[i].load(std::memory_order_relaxed);
        maxOut[i] = core->scopeMax[i].load(std::memory_order_relaxed);
    }
    return core->scopeVersion.load(std::memory_order_acquire);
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

void sc_set_step_detail(SamplerCore *core, int pattern, int pad, int step, float start, float end, int retrigger) {
    if (!core || !validStep(pattern, pad, step)) return;
    const int idx = SamplerCore::stepIndex(pattern, pad, step);
    auto enc = [](float x) -> uint8_t {
        if (!std::isfinite(x) || x < 0) return 0;
        return static_cast<uint8_t>(1 + std::round(clampf(x, 0.0f, 1.0f) * 254.0f));
    };
    core->stepStart[idx].store(enc(start));
    core->stepEnd[idx].store(enc(end));
    core->stepRetrig[idx].store(static_cast<uint8_t>(std::max(0, std::min(retrigger, 8))));
}

float sc_get_step_start(SamplerCore *core, int pattern, int pad, int step) {
    if (!core || !validStep(pattern, pad, step)) return -1;
    return SamplerCore::decodePos(core->stepStart[SamplerCore::stepIndex(pattern, pad, step)].load());
}

float sc_get_step_end(SamplerCore *core, int pattern, int pad, int step) {
    if (!core || !validStep(pattern, pad, step)) return -1;
    return SamplerCore::decodePos(core->stepEnd[SamplerCore::stepIndex(pattern, pad, step)].load());
}

int sc_get_step_retrigger(SamplerCore *core, int pattern, int pad, int step) {
    if (!core || !validStep(pattern, pad, step)) return 0;
    return core->stepRetrig[SamplerCore::stepIndex(pattern, pad, step)].load();
}

void sc_set_track_length(SamplerCore *core, int pattern, int pad, int steps) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS || pad < 0 || pad >= SC_NUM_PADS) return;
    core->trackLength[pattern * SC_NUM_PADS + pad].store(std::max(0, std::min(steps, static_cast<int>(SC_MAX_STEPS))));
}

int sc_get_track_length(SamplerCore *core, int pattern, int pad) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS || pad < 0 || pad >= SC_NUM_PADS) return 16;
    return core->trackLen(pattern, pad);
}

int sc_get_track_step(SamplerCore *core, int pad) {
    if (!core || pad < 0 || pad >= SC_NUM_PADS) return -1;
    return core->trackStepNow[pad].load(std::memory_order_relaxed);
}

void sc_clear_pattern(SamplerCore *core, int pattern) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS) return;
    for (int pad = 0; pad < SC_NUM_PADS; ++pad)
        for (int s = 0; s < SC_MAX_STEPS; ++s) {
            const int idx = SamplerCore::stepIndex(pattern, pad, s);
            core->stepVel[idx].store(0);
            core->stepStart[idx].store(0);
            core->stepEnd[idx].store(0);
            core->stepRetrig[idx].store(0);
        }
    sc_clear_fx_automation(core, pattern);
}

void sc_copy_pattern(SamplerCore *core, int from, int to) {
    if (!core || from < 0 || from >= SC_NUM_PATTERNS || to < 0 || to >= SC_NUM_PATTERNS || from == to) return;
    for (int pad = 0; pad < SC_NUM_PADS; ++pad)
        for (int s = 0; s < SC_MAX_STEPS; ++s) {
            const int a = SamplerCore::stepIndex(from, pad, s), b = SamplerCore::stepIndex(to, pad, s);
            core->stepNote[b].store(core->stepNote[a].load());
            core->stepVel[b].store(core->stepVel[a].load());
            core->stepStart[b].store(core->stepStart[a].load());
            core->stepEnd[b].store(core->stepEnd[a].load());
            core->stepRetrig[b].store(core->stepRetrig[a].load());
        }
    for (int pad = 0; pad < SC_NUM_PADS; ++pad)
        core->trackLength[to * SC_NUM_PADS + pad].store(core->trackLength[from * SC_NUM_PADS + pad].load());
    for (int s = 0; s < SC_MAX_STEPS; ++s)
        core->fxAuto[to * SC_MAX_STEPS + s].store(core->fxAuto[from * SC_MAX_STEPS + s].load());
    core->patternLength[to].store(core->patternLength[from].load());
}

void sc_set_no_fx(SamplerCore *core, int on) {
    if (!core) return;
    core->noFx.store(on ? 1 : 0);
    if (on)
        for (auto &f : core->fxOn) f.store(0);  // coupe aussi les effets tenus
}

void sc_stop_all(SamplerCore *core) {
    if (core) core->killAll.store(1);
}

void sc_clear_fx_automation(SamplerCore *core, int pattern) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS) return;
    for (int s = 0; s < SC_MAX_STEPS; ++s) core->fxAuto[pattern * SC_MAX_STEPS + s].store(0);
}

int sc_get_fx_automation(SamplerCore *core, int pattern, int step) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS || step < 0 || step >= SC_MAX_STEPS) return 0;
    return core->fxAuto[pattern * SC_MAX_STEPS + step].load();
}

void sc_set_fx_automation(SamplerCore *core, int pattern, int step, int mask) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS || step < 0 || step >= SC_MAX_STEPS) return;
    core->fxAuto[pattern * SC_MAX_STEPS + step].store(static_cast<uint16_t>(mask & 0xFFFF));
}

void sc_set_fx(SamplerCore *core, int fx, int on) {
    if (core && fx >= 0 && fx < SC_NUM_FX) core->fxOn[fx].store(on ? 1 : 0);
}

void sc_render(SamplerCore *core, float *left, float *right, int frames) {
    if (!core || !left || !right || frames <= 0) return;
    // découpe en blocs de kMaxBlock au plus (taille des bus internes)
    int done = 0;
    while (done < frames) {
        const int n = std::min(kMaxBlock, frames - done);
        core->render(left + done, right + done, n);
        done += n;
    }
}

void sc_set_global(SamplerCore *core, int param, float value) {
    if (core && param >= 0 && param < SC_G_COUNT && std::isfinite(value)) core->globals[param].store(value);
}

void sc_sidechain_curve(float depth, float curve, float *out, int points) {
    if (!out || points <= 0) return;
    for (int i = 0; i < points; ++i)
        out[i] = sidechainGain(static_cast<float>(i) / points, depth, curve, 0.01f);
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
