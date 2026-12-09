// Moteur audio temps réel : lecture de samples, séquenceur, effets, master.
// Règles du thread audio : pas d'allocation, pas de verrou, pas d'I/O.
// Les échanges avec l'interface passent par des atomiques et une file sans verrou.
#include "SamplerCore.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

#include "BassSynth.hpp"
#include "DSP.hpp"
#include "Buses.hpp"
#include "MoreFx.hpp"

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
                                            0.0f, 0.0f, 1.0f, 0.0f,     // boucle : on, début, fin, durée (tenu)
                                            0.0f, 1.0f,                 // bus reverb, bus delay
                                            0.0f,                       // nudge
                                            0.0f,                       // tempo de référence du stretch
                                            1.0f,                       // volume après effets
                                            0.0f, 0.5f,                 // compresseur : quantité, punch
                                            0.0f, 0.0f, 1000.0f, 0.0f,  // EQ : grave, médium, fréquence, aigu
                                            0.0f, 0.8f,                 // chorus : mix, vitesse
                                            0.0f, 0.5f, 48.0f, 3.0f, 7.0f,  // résonateur : mix, durée, C3, tierce, quinte
                                            0.0f, 0.5f, 0.0f, 0.0f, 1.0f, 1.0f,  // OTT : depth, time, in, out, up, down
                                            0.0f, 0.0f, 0.0f};          // OTT : gains grave, médium, aigu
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
    uint32_t bassVer = 0; // version des réglages de basse chargés dans la voix
    bool bassRev = false; // note de basse jouée à l'envers (fx reverse), lue dans un rendu de la note
    // réglages du pad suivis en direct pendant la note
    float velGain = 1;                // part de la vélocité dans le gain
    int64_t gateLeft = 0;             // note du piano roll : samples avant le relâché (0 = libre)
    float lastFilter = -9, lastReso = -9;
    dsp::BassVoiceDSP bass;
    // modes stretch (1) et grain (2)
    int mode = 0;
    double scan = 0, scanInc = 0;     // position lue dans la zone et avance par sample
    double grainHop = 1, grainClock = 0;
    int grainLen = 1024;
    float spray = 0, spread = 0, grainGain = 1;
    double pitchRatio = 1;
    float oct = 0;                    // fx octave appliqué à cette voix (demi-tons)
    bool grainReverse = false;
    // stretch : vitesse recalculée à chaque bloc pour suivre le tempo du projet
    double stretchBase = 1, stretchRef = 0;
    float stretchSync = 0;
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
constexpr double kFxPreRelease = 0.006;  // fx relâchés 6 ms avant le pas où ils s'arrêtent
constexpr int kMaxBlockSteps = 16;

// État des effets d'insert d'un pad.
struct PadFx {
    dsp::Shaper s1L, s1R, s2L, s2R;
    dsp::DCBlock dcL, dcR;
    dsp::OnePole toneL, toneR;
    float toneSet = -1;
    float holdL = 0, holdR = 0, holdCount = 0;
    double scPos = -1;  // samples depuis le dernier déclenchement du sidechain, -1 = repos
    float level = 1;    // volume après effets, lissé
    dsp::Eq3 eq;
    dsp::Compressor comp;
    dsp::Chorus chorus;
    dsp::Resonator res;
    dsp::Ott ott;
    int tail = 0;       // samples restant à calculer après le dernier son (queues du chorus et du résonateur)
};

// Gain du sidechain à la position x (0..1 de sa durée).
inline float sidechainGain(float x, float depth, float curve, float attackFrac) {
    if (x < 0 || x >= 1) return 1.0f;
    const float p = 0.35f + clampf(curve, 0.0f, 1.0f) * 3.5f;
    const float a = attackFrac > 0 ? std::min(1.0f, x / attackFrac) : 1.0f;
    return 1.0f - clampf(depth, 0.0f, 1.0f) * a * (1.0f - std::pow(x, p));
}

}  // namespace

// Traitement d'un bus : un seul des trois moteurs est alloué, selon le type.
struct BusDSP {
    int type = SC_BUS_OFF;
    dsp::FDNReverb rev;
    dsp::TapeDelay dly;
    dsp::Convolver conv;
    std::vector<float> pre;  // pré-délai de la convolution
    int preW = 0;
    dsp::SVF lcL, lcR, hcL, hcR;
    float lastLow = -1, lastHigh = -1;
    float duckEnv = 0, level = 1, width = 1;
    double scPos = -1;  // sidechain du retour : samples depuis le dernier déclenchement, -1 = repos
    std::vector<float> mono, wl, wr;
    BusDSP(int t, float sr) : type(t) {
        if (t == SC_BUS_REVERB) rev.init(sr);
        if (t == SC_BUS_DELAY) dly.init(sr);
        if (t == SC_BUS_CONVO) {
            conv.init(SC_MAX_IR_FRAMES);
            pre.assign(static_cast<size_t>(0.3f * sr) + 4, 0.0f);
        }
        mono.assign(1024, 0.0f);
        wl.assign(1024, 0.0f);
        wr.assign(1024, 0.0f);
    }
};

struct SamplerCore {
    float sr;

    // --- samples
    std::array<std::atomic<SampleBuffer *>, SC_MAX_SAMPLES> samples{};
    // fx reverse sur le synthé basse : une note rendue d'avance (à la note de base) par pad, lue à l'envers
    std::array<std::atomic<SampleBuffer *>, SC_NUM_PADS> bassRevBuf{};
    std::array<float, SC_NUM_PADS> bassRevBpm{};  // tempo du rendu (thread interface)
    struct Retired {
        void *buf;
        void (*del)(void *);
        uint64_t stamp;
    };
    std::array<Retired, kRetired> retired{};
    int retiredCount = 0;
    std::atomic<uint64_t> renderCount{0};

    // --- pads
    std::array<std::atomic<int>, SC_NUM_PADS> padSample{};
    std::array<PadParams, SC_NUM_PADS> params;
    std::array<std::atomic<int>, SC_NUM_PADS> mute{};
    std::array<std::atomic<uint8_t>, SC_NUM_PATTERNS * SC_NUM_PADS> patMute{};  // mute propre à chaque pattern
    std::array<std::atomic<int>, SC_NUM_PADS> solo{};
    std::array<std::atomic<int>, SC_NUM_PADS> padKind{};  // 0 mélodique, 1 batterie
    std::array<std::array<std::atomic<float>, SC_MAX_SLICES>, SC_NUM_PADS> sliceStart{};
    std::array<std::atomic<int>, SC_NUM_PADS> sliceCount{};
    std::array<std::array<std::atomic<float>, SC_MAX_SLICES>, SC_NUM_PADS> sliceEnd{};  // 0 = jusqu'à la slice suivante
    std::atomic<float> globalPitch{0.0f};
    std::array<std::atomic<int>, SC_NUM_PADS> padBass{};
    std::array<std::atomic<uint32_t>, SC_NUM_PADS> bassVer{};  // change à chaque réglage du synthé basse
    std::array<std::atomic<int>, SC_NUM_PADS> padPoly{};        // voix max par pad (1 = mono)
    std::array<std::atomic<int>, SC_NUM_PADS> padVoiceCount{};  // voix qui sonnent, pour l'affichage
    std::array<std::array<std::atomic<float>, SC_B_COUNT>, SC_NUM_PADS> bassParams{};

    // --- bus de pads et bus d'effets partagés
    std::vector<float> padBufL, padBufR;
    std::array<bool, SC_NUM_PADS> padUsed{};
    std::array<PadFx, SC_NUM_PADS> padFx{};
    std::vector<float> mixL, mixR, revInL, revInR, dlyInL, dlyInR, clickBuf;
    std::vector<float> busInL, busInR;  // SC_NUM_BUSES * kMaxBlock
    std::array<std::atomic<int>, SC_NUM_BUSES> busType{};
    std::array<std::array<std::atomic<float>, SC_BUS_COUNT>, SC_NUM_BUSES> busParams{};
    std::array<std::atomic<BusDSP *>, SC_NUM_BUSES> busDsp{};
    std::array<std::atomic<dsp::ConvIR *>, SC_NUM_BUSES> busIr{};
    std::array<std::atomic<float>, SC_NUM_BUSES> busPeak{};
    std::array<bool, SC_NUM_BUSES> busUsed{};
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
    // --- visualiseur : derniers échantillons du master (mono, sans métronome) et déclenchements classés
    static constexpr int kVisRing = 4096;
    std::array<std::atomic<float>, kVisRing> visRing{};
    std::atomic<uint32_t> visWrite{0};
    std::array<std::atomic<uint32_t>, SC_VIS_NUM_HITS> visHits{};

    // --- file d'événements UI -> audio (un producteur, un consommateur)
    std::array<TriggerEvent, kEventQueue> queue{};
    std::atomic<int> qHead{0}, qTail{0};

    // --- voix
    std::array<Voice, kVoices> voices{};
    uint32_t ageCounter = 0;
    uint32_t bassSeed = 1;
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
    std::atomic<int> chainPos{0};  // copie de chainIndex lisible par l'interface
    std::array<std::atomic<int>, SC_NUM_PATTERNS> patternLength{};
    // pas : vélocité 0..255 (0 = éteint) et transposition en demi-tons
    std::vector<std::atomic<uint8_t>> stepVel;
    std::vector<std::atomic<int8_t>> stepNote;
    // réglages par pas : début et fin du sample (0 = réglage du pad, sinon 1..255 → 0..1), retrigger (0/1 = une fois)
    std::vector<std::atomic<uint8_t>> stepStart, stepEnd, stepRetrig;
    // accords : jusqu'à 3 notes (ou chops) en plus de la note du pas ; -128 = vide
    static constexpr int kChord = 3;
    static constexpr int8_t kNoNote = -128;
    std::vector<std::atomic<int8_t>> stepChord;
    // durée de chaque note du pas (case 0 = note principale, 1..3 = accord), en pas ; 0 = libre (son entier)
    std::vector<std::atomic<uint8_t>> stepLen;
    // enregistrement live : deux notes jouées ensemble (< 45 ms) sur le même pas font un accord
    std::array<int, SC_NUM_PADS> lastRecIdx{};
    std::array<uint64_t, SC_NUM_PADS> lastRecClock{};
    uint64_t sampleClock = 0;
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
    // Coupure anticipée des pads mono : la voix en cours descend à 0 juste avant le prochain coup
    // du séquenceur (pas de chevauchement de phase entre la fin d'un kick et l'attaque du suivant).
    static constexpr double kPreChokeSec = 0.004;
    uint32_t seqTick = 0;                              // pas joués depuis le départ
    std::array<uint32_t, SC_NUM_PADS> chokeTick{};     // pas pour lequel la coupure est déjà faite
    std::array<int, SC_NUM_PADS> retrigChoked{};       // retrigger (left) déjà préparé
    // nudge : pas joués en retard (compte à rebours) ou en avance (déjà joués avant leur heure)
    struct Late {
        double countdown = 0;
        int pat = 0, ls = 0;
        bool on = false;
    };
    std::array<Late, SC_NUM_PADS> late{};
    std::array<bool, SC_NUM_PADS> earlyDone{};
    std::array<float, SC_NUM_PADS> nudgeNow{};
    int lateCount = 0;
    int retrigActive = 0;
    // automation des effets punch-in : effets tenus à chaque pas du pattern, enregistrés avec ● en lecture
    std::vector<std::atomic<uint32_t>> fxAuto;
    int autoMask = 0;
    std::atomic<int> autoMaskShown{0};  // copie de autoMask lisible par l'interface
    // intensité des effets : valeur du doigt (UI), valeur enregistrée par pas (0 = aucune, sinon 1..255),
    // valeur rejouée au pas courant, valeur lissée
    std::array<std::atomic<float>, SC_NUM_FX> fxAmt{};
    std::vector<std::atomic<uint8_t>> fxAutoAmt;
    std::array<float, SC_NUM_FX> autoAmt{};
    std::array<float, SC_NUM_FX> amtS{};
    int fxCoefCount = 0;
    static float defaultAmount(int f) {
        switch (f) {
            case SC_FX_LOWPASS: return 0.37f;       // ~500 Hz
            case SC_FX_HIGHPASS: return 0.62f;      // ~1,2 kHz
            case SC_FX_DISTORTION: return 0.5f;     // drive x6
            case SC_FX_REVERB_THROW: return 0.625f; // envoi plein
            case SC_FX_BITCRUSH: return 0.45f;      // ~8 bits, ~7,5 kHz
            case SC_FX_TAPE_STOP: return 0.43f;     // ~4 pas
            case SC_FX_RING_MOD: return 0.4f;       // ~160 Hz
            case SC_FX_PUMP: return 0.8f;
            case SC_FX_PITCH_DIVE: return 0.5f;     // une octave
            case SC_FX_DELAY_THROW: return 0.5f;    // réinjection 60 %
            case SC_FX_WOW: return 0.5f;
            case SC_FX_GLITCH: return 0.5f;
            case SC_FX_FREEZE: return 0.4f;         // grains de ~100 ms
            case SC_FX_NOISE_RISER: return 0.33f;   // ~8 pas
            default: return 1.0f;
        }
    }
    static uint8_t encAmt(float a) { return static_cast<uint8_t>(1 + std::lround(clampf(a, 0.0f, 1.0f) * 254.0f)); }
    static float decAmt(uint8_t u, int f) { return u == 0 ? defaultAmount(f) : (u - 1) / 254.0f; }
    float amountTarget(int f) const {
        if (fxOn[f].load(std::memory_order_relaxed)) return fxAmt[f].load(std::memory_order_relaxed);
        if ((autoMask >> f) & 1) return autoAmt[f];
        return fxAmt[f].load(std::memory_order_relaxed);
    }
    std::atomic<int> killAll{0};
    std::atomic<int> noFx{0};  // bouton « no fx » tenu : coupe l'automation (et l'efface si ● armé)

    bool fxActive(int f) const {
        if (fxOn[f].load(std::memory_order_relaxed)) return true;
        return !noFx.load(std::memory_order_relaxed) && ((autoMask >> f) & 1);
    }
    bool wasPlaying = false;
    int step = 0;
    double stepPhase = 0;
    int lastSub = 0;
    std::atomic<int> fxStepShown{-1};  // pour l'interface (fx roll)
    int fxStep = 0;  // pas de l'automation des effets (boucle sur la plus longue séquence du pattern)

    // --- arpégiateur du mode jouer : touches tenues (écrites par l'interface), lues par le thread audio
    struct ArpKey {
        std::atomic<int> on{0};
        std::atomic<float> semis{0}, vel{1};
        std::atomic<int> slice{-1};
    };
    std::array<ArpKey, 16> arpKeys;
    std::atomic<int> arpMode{0};     // 0 off, 1 montant, 2 descendant, 3 montant puis descendant
    std::atomic<float> arpRate{1};   // durée d'une note en pas (0,5 = 1/32, 1 = 1/16, 2 = 1/8)
    std::atomic<int> arpPad{-1};
    double arpClock = 0;
    int64_t arpTick = 0;
    int arpIdx = 0, arpDir = 1;
    bool arpIdle = true, arpSounding = false;
    int arpVPad = -1, arpVSlice = -1;
    float arpVSemis = 0;

    void arpRelease() {
        if (arpSounding) releaseNotes(arpVPad, arpVSemis, arpVSlice);
        arpSounding = false;
    }

    // Avance l'arpège d'un sample ; joue la note suivante à chaque division (calée sur les pas en lecture).
    void arpSample(bool isPlaying, double sps, bool rec) {
        const int mode = arpMode.load(std::memory_order_relaxed);
        const int pad = arpPad.load(std::memory_order_relaxed);
        int keys[16], nk = 0;
        if (mode > 0 && pad >= 0 && pad < SC_NUM_PADS)
            for (int i = 0; i < 16; ++i)
                if (arpKeys[i].on.load(std::memory_order_relaxed)) keys[nk++] = i;
        if (nk == 0) {
            arpRelease();
            arpIdle = true;
            return;
        }
        const double rate = clampf(arpRate.load(std::memory_order_relaxed), 0.25f, 4.0f);
        if (isPlaying) arpClock = std::max(0, absStep) + stepPhase;
        else arpClock += 1.0 / sps;
        const int64_t tick = static_cast<int64_t>(std::floor(arpClock / rate));
        if (!arpIdle && tick == arpTick) return;
        const bool first = arpIdle;
        arpIdle = false;
        arpTick = tick;
        // touches rangées de la plus grave à la plus aiguë (chop : numéro de slice)
        const bool drum = padKind[pad].load(std::memory_order_relaxed) == 1;
        auto val = [&](int k) {
            return drum ? static_cast<float>(arpKeys[k].slice.load(std::memory_order_relaxed))
                        : arpKeys[k].semis.load(std::memory_order_relaxed);
        };
        for (int i = 1; i < nk; ++i)
            for (int j = i; j > 0 && val(keys[j]) < val(keys[j - 1]); --j) std::swap(keys[j], keys[j - 1]);
        if (first) {
            arpIdx = mode == 2 ? nk - 1 : 0;
            arpDir = mode == 2 ? -1 : 1;
        } else if (mode == 1) {
            arpIdx = (arpIdx + 1) % nk;
        } else if (mode == 2) {
            arpIdx = (std::min(arpIdx, nk) - 1 + nk) % nk;
        } else if (nk == 1) {
            arpIdx = 0;
        } else {
            int next = arpIdx + arpDir;
            if (next >= nk) { arpDir = -1; next = nk - 2; }
            if (next < 0) { arpDir = 1; next = 1; }
            arpIdx = next;
        }
        arpIdx = std::max(0, std::min(nk - 1, arpIdx));
        const ArpKey &k = arpKeys[keys[arpIdx]];
        arpRelease();
        const float semis = drum ? 0.0f : k.semis.load(std::memory_order_relaxed);
        const int slice = drum ? k.slice.load(std::memory_order_relaxed) : -1;
        const float vel = k.vel.load(std::memory_order_relaxed);
        startVoice(pad, vel, semis, slice);
        if (rec) recordLive(pad, vel, semis, slice, false);
        arpSounding = true;
        arpVPad = pad;
        arpVSemis = semis;
        arpVSlice = slice;
    }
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
    // tape stop, demi-tempo, ring mod, pompage
    bool tsOn = false, hsOn = false;
    double tsPos = 0, tsSpeed = 1, hsAnchor = 0, hsTime = 0, rmPhase = 0, pumpPh = 0;
    float tsMix = 0, hsMix = 0, rmMix = 0, pumpMix = 0, pumpG = 1;
    float pitchMix = 0;
    int pitchFx = -1;
    dsp::PitchShifter shiftA, shiftB, shiftC, shiftDive;
    float diveMix = 0, diveSemis = 0;
    float lpMix = 0, hpMix = 0, distMix = 0, crushMix = 0, throwMix = 0;
    // fx qui s'arrêtent : relâchés quelques ms AVANT le pas suivant (masque par échantillon du bloc),
    // pour que le premier coup après les fx sorte entier (sinon il est « aspiré »)
    uint32_t fxOffAt[kMaxBlock] = {};
    // garde de volume : sous fx, le son ne dépasse jamais le niveau du pattern sans fx
    float guardDry = 0, guardWet = 0, guardRef = 0, guardG = 1, guardDryL = 0, guardWetL = 0;
    float guardEnvK = 0, guardAttK = 0, guardRelK = 0, guardRefK = 0, guardLongK = 0;
    dsp::SVF fxLpL, fxLpR, fxHpL, fxHpR;
    dsp::TanhADAA distL, distR;
    dsp::DCBlock dcL, dcR, dcDistL, dcDistR;
    float crushHoldL = 0, crushHoldR = 0, crushCount = 0;
    float crushStep = 4, crushLevels = 127, distDrive = 6, distOut = 0.5f, amtSmooth = 0.001f;
    dsp::Reverb reverb;
    // fx ajoutés : delay throw, wow, roll accel, glitch, freeze, noise riser
    dsp::Delay throwDelay;
    float dtMix = 0;
    dsp::Wow wow;
    float wowMix = 0;
    std::vector<float> rollL, rollR;
    bool rollOn = false;
    int rollSeg0 = 1, rollPos = 0, rollLen = 1;
    double rollElapsed = 0;
    float rollMix = 0;
    float glMix = 0;
    bool glOn = false;
    int glMode = 0;
    double glPh = 0, glAnchor = 0;
    uint32_t glRng = 0x9E3779B9u;
    std::vector<float> frzL, frzR;
    bool frzOn = false;
    int frzLen = 1;
    float frzMix = 0;
    struct FrzGrain { double pos = 0; int age = 0, len = 1; };
    FrzGrain frzGrains[4];
    int frzNext = 0;
    uint32_t frzRng = 0x1234567u;
    bool rsOn = false;
    double rsElapsed = 0;
    float rsMix = 0;
    uint32_t rsRng = 0x7F4A7C15u;
    dsp::SVF rsL, rsR;
    int rsCoef = 0;
    dsp::Clipper clipper;  // clipper suréchantillonné du master (remplace l'ancien limiteur)
    std::atomic<float> peak{0};
    float smooth;  // pas de lissage des effets (~5 ms)

    explicit SamplerCore(double sampleRate)
        : sr(static_cast<float>(sampleRate)),
          stepVel(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS),
          stepNote(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS),
          stepStart(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS),
          stepEnd(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS),
          stepRetrig(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS),
          stepChord(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS * kChord),
          stepLen(SC_NUM_PATTERNS * SC_NUM_PADS * SC_MAX_STEPS * (kChord + 1)),
          trackLength(SC_NUM_PATTERNS * SC_NUM_PADS),
          fxAuto(SC_NUM_PATTERNS * SC_MAX_STEPS),
          fxAutoAmt(SC_NUM_PATTERNS * SC_MAX_STEPS * SC_NUM_FX * SC_FX_SUBSTEPS) {
        for (auto &s : samples) s.store(nullptr);
        for (auto &p : padSample) p.store(-1);
        for (auto &m : mute) m.store(0);
        for (auto &m : patMute) m.store(0);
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
        for (auto &pad : sliceEnd)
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
        for (auto &x : stepChord) x.store(kNoNote, std::memory_order_relaxed);
        for (auto &x : stepLen) x.store(0, std::memory_order_relaxed);
        lastRecIdx.fill(-1);
        for (auto &x : trackLength) x.store(0, std::memory_order_relaxed);
        for (auto &x : fxAuto) x.store(0, std::memory_order_relaxed);
        for (auto &x : fxAutoAmt) x.store(0, std::memory_order_relaxed);
        for (int f = 0; f < SC_NUM_FX; ++f) {
            fxAmt[f].store(defaultAmount(f), std::memory_order_relaxed);
            autoAmt[f] = amtS[f] = defaultAmount(f);
        }
        for (auto &x : trackStepNow) x.store(-1, std::memory_order_relaxed);
        skipStep.fill(-1);

        padBufL.assign(SC_NUM_PADS * kMaxBlock, 0.0f);
        padBufR.assign(SC_NUM_PADS * kMaxBlock, 0.0f);
        for (auto *b : {&mixL, &mixR, &revInL, &revInR, &dlyInL, &dlyInR, &clickBuf}) b->assign(kMaxBlock, 0.0f);
        busInL.assign(SC_NUM_BUSES * kMaxBlock, 0.0f);
        busInR.assign(SC_NUM_BUSES * kMaxBlock, 0.0f);
        for (int b = 0; b < SC_NUM_BUSES; ++b) {
            busType[b].store(SC_BUS_OFF);
            busDsp[b].store(nullptr);
            busIr[b].store(nullptr);
            busPeak[b].store(0);
            busUsed[b] = false;
            defaultBusParams(b);
        }
        // par défaut : bus 0 = reverb, bus 1 = delay
        busType[0].store(SC_BUS_REVERB);
        busDsp[0].store(new BusDSP(SC_BUS_REVERB, sr));
        busType[1].store(SC_BUS_DELAY);
        busDsp[1].store(new BusDSP(SC_BUS_DELAY, sr));
        padUsed.fill(false);
        for (auto &f : padFx) {
            f.dcL.set(sr);
            f.dcR.set(sr);
            f.ott.init(sr);
        }
        const float gdefaults[SC_G_COUNT] = {2.4f, 0.35f, 3.0f, 0.4f, 0.6f, 1.0f, 0.3f};
        for (int i = 0; i < SC_G_COUNT; ++i) globals[i].store(gdefaults[i]);

        capSize = static_cast<int>(sr * 4.0f);
        capL.assign(capSize, 0.0f);
        capR.assign(capSize, 0.0f);
        shiftA.init(sr, 45.0f);
        shiftB.init(sr, 45.0f);
        shiftC.init(sr, 70.0f);
        shiftDive.init(sr, 60.0f);
        fxLpL.set(500.0f, 2.0f, sr);
        fxLpR.set(500.0f, 2.0f, sr);
        fxHpL.set(1200.0f, 1.5f, sr);
        fxHpR.set(1200.0f, 1.5f, sr);
        dcL.set(sr);
        dcR.set(sr);
        dcDistL.set(sr);
        dcDistR.set(sr);
        reverb.init(sr);
        throwDelay.init(sr, 3.0f);
        rollL.assign(static_cast<size_t>(sr * 2), 0.0f);
        rollR.assign(static_cast<size_t>(sr * 2), 0.0f);
        frzL.assign(static_cast<size_t>(sr * 0.5f), 0.0f);
        frzR.assign(static_cast<size_t>(sr * 0.5f), 0.0f);
        rsL.set(400.0f, 1.2f, sr);
        rsR.set(400.0f, 1.2f, sr);
        clipper.init();
        smooth = 1.0f / (0.005f * sr);
        guardEnvK = 1.0f - std::exp(-1.0f / (0.15f * static_cast<float>(sr)));
        guardAttK = 1.0f - std::exp(-1.0f / (0.01f * static_cast<float>(sr)));
        guardRelK = 1.0f - std::exp(-1.0f / (0.12f * static_cast<float>(sr)));
        guardRefK = 1.0f - std::exp(-1.0f / (1.5f * static_cast<float>(sr)));
        guardLongK = 1.0f - std::exp(-1.0f / (0.8f * static_cast<float>(sr)));
        amtSmooth = 1.0f / (0.02f * sr);
    }

    bool ownsSamples = true;  // false pour une copie de rendu hors temps réel (resample)

    ~SamplerCore() {
        if (ownsSamples) {
            for (auto &s : samples) delete s.load();
            for (auto &ir : busIr) delete ir.load();
            for (auto &b : bassRevBuf) delete b.load();
        }
        for (auto &d : busDsp) delete d.load();
        for (int i = 0; i < retiredCount; ++i) retired[i].del(retired[i].buf);
    }

    void defaultBusParams(int b) {
        const float d[SC_BUS_COUNT] = {
            1.0f, 120.0f, 12000.0f, 1.0f, 0.0f,  // niveau, coupe-bas, coupe-haut, largeur, ducking
            20.0f, 0.5f, 2.4f, 0.35f, 0.7f,      // pré-délai, taille, durée, amortissement, diffusion
            0.3f, 0.0f,                          // modulation, gel
            3.0f, 375.0f, 1.0f, 0.4f, 1.0f,      // pas, ms, synchro, réinjection, ping-pong
            0.2f, 0.0f,                          // saturation, muet
            0.0f,                                // shimmer
            0.0f, 4.0f, 0.5f, 4369.0f};          // sidechain : profondeur, durée, courbe, pas 1-5-9-13
        for (int i = 0; i < SC_BUS_COUNT; ++i) busParams[b][i].store(d[i], std::memory_order_relaxed);
    }

    // Bus : envois de tous les pads → reverb / delay / convolution → ajouté au mix
    void processBuses(int frames, double sps, bool isPlaying) {
        for (int b = 0; b < SC_NUM_BUSES; ++b) {
            float *inL = &busInL[b * kMaxBlock], *inR = &busInR[b * kMaxBlock];
            BusDSP *d = busDsp[b].load(std::memory_order_acquire);
            const int type = busType[b].load(std::memory_order_relaxed);
            if (!d || d->type != type || type == SC_BUS_OFF) {
                for (int n = 0; n < frames; ++n) inL[n] = inR[n] = 0;
                continue;
            }
            auto P = [&](int k) { return busParams[b][k].load(std::memory_order_relaxed); };
            const float low = clampf(P(SC_BUS_LOWCUT), 20.0f, 2000.0f), high = clampf(P(SC_BUS_HIGHCUT), 500.0f, 20000.0f);
            if (low != d->lastLow || high != d->lastHigh) {
                d->lastLow = low;
                d->lastHigh = high;
                d->lcL.set(low, 0.707f, sr);
                d->lcR.set(low, 0.707f, sr);
                d->hcL.set(high, 0.707f, sr);
                d->hcR.set(high, 0.707f, sr);
                if (type == SC_BUS_DELAY) d->dly.setFilters(low, high);
            }
            const float levelT = P(SC_BUS_MUTE) > 0.5f ? 0.0f : clampf(P(SC_BUS_LEVEL), 0.0f, 1.5f);
            const float widthT = clampf(P(SC_BUS_WIDTH), 0.0f, 1.5f);
            const float duck = clampf(P(SC_BUS_DUCK), 0.0f, 1.0f);
            const float duckRel = std::exp(-1.0f / (0.25f * sr));
            // sidechain du retour (façon Kickstart), calé sur les pas comme celui des pads
            const float scDepth = clampf(P(SC_BUS_SC_DEPTH), 0.0f, 1.0f);
            const bool scOn = scDepth > 0.001f && isPlaying;
            if (!scOn) d->scPos = -1;
            const int scMask = static_cast<int>(P(SC_BUS_SC_MASK)) & 0xFFFF;
            const double scLen = std::max(16.0, sps * clampf(P(SC_BUS_SC_LENGTH), 0.25f, 8.0f));
            const float scCurve = P(SC_BUS_SC_CURVE);
            const float scAttack = static_cast<float>(0.0015 * sr / scLen);
            int scNext = 0;
            float *wl = d->wl.data(), *wr = d->wr.data();

            if (type == SC_BUS_REVERB) {
                d->rev.setParams(P(SC_BUS_SIZE), P(SC_BUS_DECAY), P(SC_BUS_PREDELAY), P(SC_BUS_DAMP),
                                 P(SC_BUS_DIFFUSION), P(SC_BUS_MOD), P(SC_BUS_FREEZE) > 0.5f, P(SC_BUS_SHIMMER));
                for (int n = 0; n < frames; ++n) d->rev.process(inL[n], inR[n], wl[n], wr[n]);
            } else if (type == SC_BUS_DELAY) {
                const float steps = clampf(P(SC_BUS_TIME), 0.25f, 16.0f);
                const float ms = clampf(P(SC_BUS_TIME_MS), 1.0f, 2000.0f);
                const float t = P(SC_BUS_SYNC) > 0.5f ? static_cast<float>(sps * steps) : ms * 0.001f * sr;
                d->dly.target = clampf(t, 2.0f, static_cast<float>(d->dly.size - 8));
                const float fb = clampf(P(SC_BUS_FEEDBACK), 0.0f, 1.1f);
                const bool pp = P(SC_BUS_PINGPONG) > 0.5f;
                const float mod = clampf(P(SC_BUS_MOD), 0.0f, 1.0f), drive = clampf(P(SC_BUS_DRIVE), 0.0f, 1.0f);
                for (int n = 0; n < frames; ++n) d->dly.process(inL[n], inR[n], fb, pp, mod, drive, wl[n], wr[n]);
            } else {  // convolution
                const float preLen = clampf(P(SC_BUS_PREDELAY), 0.0f, 250.0f) * 0.001f * sr;
                const int pn = static_cast<int>(d->pre.size());
                float *mono = d->mono.data();
                for (int n = 0; n < frames; ++n) {
                    d->pre[d->preW] = 0.5f * (inL[n] + inR[n]);
                    int rp = d->preW - static_cast<int>(preLen);
                    if (rp < 0) rp += pn;
                    mono[n] = d->pre[rp];
                    if (++d->preW >= pn) d->preW = 0;
                }
                d->conv.process(mono, wl, wr, frames, busIr[b].load(std::memory_order_acquire));
            }

            float pk = 0;
            for (int n = 0; n < frames; ++n) {
                float l = wl[n], r = wr[n];
                if (type != SC_BUS_DELAY) {  // le delay filtre déjà dans sa boucle
                    float lp, hp;
                    d->lcL.process(l, lp, hp);
                    l = hp;
                    d->lcR.process(r, lp, hp);
                    r = hp;
                    d->hcL.process(l, lp, hp);
                    l = lp;
                    d->hcR.process(r, lp, hp);
                    r = lp;
                }
                d->width += 0.002f * (widthT - d->width);
                const float m = 0.5f * (l + r), s2 = 0.5f * (l - r) * d->width;
                l = m + s2;
                r = m - s2;
                // ducking : suit le niveau envoyé, le retour baisse pendant que le son joue
                const float x = std::max(std::fabs(inL[n]), std::fabs(inR[n]));
                d->duckEnv = x > d->duckEnv ? x : d->duckEnv * duckRel;
                float g = 1.0f - duck * clampf(d->duckEnv * 3.0f, 0.0f, 1.0f);
                if (scOn) {
                    while (scNext < blockStepCount && blockSteps[scNext].first <= n) {
                        if (scMask & (1 << (blockSteps[scNext].second % 16))) d->scPos = 0;
                        ++scNext;
                    }
                    if (d->scPos >= 0) {
                        g *= sidechainGain(static_cast<float>(d->scPos / scLen), scDepth, scCurve, scAttack);
                        d->scPos += 1.0;
                        if (d->scPos >= scLen) d->scPos = -1;
                    }
                }
                d->level += 0.002f * (levelT - d->level);
                l *= g * d->level;
                r *= g * d->level;
                mixL[n] += l;
                mixR[n] += r;
                pk = std::max(pk, std::max(std::fabs(l), std::fabs(r)));
                inL[n] = inR[n] = 0;
            }
            if (pk > busPeak[b].load(std::memory_order_relaxed)) busPeak[b].store(pk, std::memory_order_relaxed);
        }
    }

    static int stepIndex(int pattern, int pad, int s) {
        return (pattern * SC_NUM_PADS + pad) * SC_MAX_STEPS + s;
    }

    double samplesPerStep() const {
        const float b = clampf(bpm.load(std::memory_order_relaxed), 20.0f, 400.0f);
        return sr * 60.0 / b / 4.0;  // un pas = une double-croche
    }

    bool anySoloNow = false;  // un pad en solo (relu à chaque bloc)

    bool padAudible(int pad, bool anySolo, int pat = -1) const {
        if (mute[pad].load(std::memory_order_relaxed)) return false;
        if (pat < 0) pat = currentPattern.load(std::memory_order_relaxed);
        if (patMute[pat * SC_NUM_PADS + pad].load(std::memory_order_relaxed)) return false;
        if (anySolo && !solo[pad].load(std::memory_order_relaxed)) return false;
        return true;
    }

    // ---------------------------------------------------------------- voix
    // slice >= 0 : joue seulement ce morceau (pads batterie)
    void startVoice(int pad, float velocity, float semitones, int slice = -1, bool fromSeq = false,
                    float ovStart = -1, float ovEnd = -1) {
        if (!(velocity > 0.0f)) return;                          // vélocité nulle : rien ne joue
        if (!fromSeq && !padAudible(pad, anySoloNow)) return;    // pad muté joué au doigt : silence, pas de clic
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
            float s1 = (k + 1 < nSlices) ? clampf(sliceStart[pad][k + 1].load(std::memory_order_relaxed), 0.0f, 1.0f)
                                         : end;
            const float e = sliceEnd[pad][k].load(std::memory_order_relaxed);  // fin retouchée à la main
            if (e > s0) s1 = clampf(e, 0.0f, 1.0f);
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
        v.oct = octaveFx();
        const double ratio = std::pow(
            2.0, (p.get(SC_P_PITCH) + semitones + v.oct + globalPitch.load(std::memory_order_relaxed)) / 12.0);
        // effet « reverse » (comme le PO-33) : tant qu'il est tenu ou enregistré, chaque son joue à l'envers
        const bool reverse = (p.get(SC_P_REVERSE) > 0.5f) != fxActive(SC_FX_REVERSE);
        v.inc = reverse ? -ratio : ratio;
        v.pos = reverse ? v.regionEnd : v.regionStart;
        v.note = semitones;
        v.slice = slice;
        const int mode = static_cast<int>(p.get(SC_P_MODE) + 0.5f);
        if (mode == 1 || mode == 2) setupGrains(v, p, mode, ratio, reverse);
        setupLoop(v, p, mode, slice, fromSeq, *buf);

        v.velGain = clampf(velocity, 0.0f, 1.0f);
        if (v.velGain > 0.0f) visHits[classifyHit(*buf, v.pos, v.inc)].fetch_add(1, std::memory_order_relaxed);
        const float gain = p.get(SC_P_GAIN) * v.velGain;
        const float pan = clampf(p.get(SC_P_PAN), -1.0f, 1.0f);
        const float angle = (pan + 1.0f) * 0.25f * dsp::kPi;  // panoramique à puissance constante
        v.gainL = gain * std::cos(angle) * 1.41421356f;
        v.gainR = gain * std::sin(angle) * 1.41421356f;

        const float attackMs = std::max(0.5f, p.get(SC_P_ATTACK));
        v.attackInc = 1.0f / (attackMs * 0.001f * sr);
        v.releaseLen = std::max(64.0f, p.get(SC_P_RELEASE) * 0.001f * sr);

        setVoiceFilter(v, p);
    }

    // Classe d'un déclenchement pour le visualiseur : on regarde ~70 ms du son à partir du point
    // de départ (grave -> kick, très aigu/bruité -> hat, entre les deux -> snare/clap).
    int classifyHit(const SampleBuffer &b, double pos, double inc) const {
        const int n = static_cast<int>(sr * 0.07);
        const int dir = inc < 0 ? -1 : 1;
        int i = static_cast<int>(pos);
        const float a = 1.0f - std::exp(-2.0f * dsp::kPi * 150.0f / sr);
        float lp = 0, prev = 0, e = 0, eLow = 0, eHigh = 0;
        for (int k = 0; k < n && i >= 0 && i < b.frames; ++k, i += dir) {
            const float x = 0.5f * (b.left[i] + (b.right.empty() ? b.left[i] : b.right[i]));
            lp += a * (x - lp);
            const float d = x - prev;
            prev = x;
            e += x * x;
            eLow += lp * lp;
            eHigh += d * d;
        }
        if (e < 1e-6f) return SC_VIS_OTHER;
        const float low = eLow / e, high = eHigh / e;
        if (low > 0.45f) return SC_VIS_KICK;
        // énergie de la dérivée / énergie = 4 sin²(pi f / sr) pour une sinusoïde : ~0,5 vers 5,5 kHz,
        // ~0,012 vers 800 Hz (claps, snares) ; en dessous : toms, notes, voix -> « autre »
        if (high > 0.5f) return SC_VIS_HAT;
        if (high > 0.012f) return SC_VIS_SNARE;
        return SC_VIS_OTHER;
    }

    // Filtre LP/HP du pad (section FILTER), commun aux samples et au synthé basse.
    void setVoiceFilter(Voice &v, const PadParams &p) {
        const float f = clampf(p.get(SC_P_FILTER), -1.0f, 1.0f);
        v.lastFilter = p.get(SC_P_FILTER);
        v.lastReso = p.get(SC_P_RESO);
        const float q = 0.707f + clampf(p.get(SC_P_RESO), 0.0f, 1.0f) * 8.0f;
        v.filterMode = 0;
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

    // Vitesse de lecture du stretch au tempo actuel : calé sur N pas (sync), ou vitesse × tempo / tempo
    // de référence (la boucle posée à 150 BPM suit le projet passé à 180 BPM).
    double stretchSpeed(const Voice &v) const {
        const double b = std::max(20.0f, bpm.load(std::memory_order_relaxed));
        double speed = v.stretchBase;
        if (v.stretchSync > 0.0f) speed = (v.regionEnd - v.regionStart) / (v.stretchSync * sr * 60.0 / b / 4.0);
        else if (v.stretchRef >= 20.0) speed *= b / v.stretchRef;
        return std::min(8.0, std::max(0.05, speed));
    }

    void refreshVoice(Voice &v) {
        const PadParams &p = params[v.pad];
        const float gain = p.get(SC_P_GAIN) * v.velGain;
        const float pan = clampf(p.get(SC_P_PAN), -1.0f, 1.0f);
        const float angle = (pan + 1.0f) * 0.25f * dsp::kPi;
        v.gainL = gain * std::cos(angle) * 1.41421356f;
        v.gainR = gain * std::sin(angle) * 1.41421356f;
        if (p.get(SC_P_FILTER) != v.lastFilter || p.get(SC_P_RESO) != v.lastReso) setVoiceFilter(v, p);
        if (v.synth) {
            // réglages du synthé basse appliqués à la note qui sonne (une note liée en glissando
            // peut durer tant que la lecture tourne)
            const uint32_t ver = bassVer[v.pad].load(std::memory_order_acquire);
            if (ver != v.bassVer) {
                v.bassVer = ver;
                float bp[SC_B_COUNT];
                for (int i = 0; i < SC_B_COUNT; ++i) bp[i] = bassParams[v.pad][i].load(std::memory_order_relaxed);
                v.bass.updateParams(bp);
            }
            return;
        }
        if (v.bassRev) return;
        const double ratio = std::pow(
            2.0, (p.get(SC_P_PITCH) + v.note + v.oct + globalPitch.load(std::memory_order_relaxed)) / 12.0);
        if (v.mode == 0) v.inc = v.inc < 0 ? -ratio : ratio;
        else v.pitchRatio = ratio;
        if (v.mode == 1) {
            const double sp = stretchSpeed(v);
            v.scanInc = v.scanInc < 0 ? -sp : sp;
        }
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
            v.stretchBase = clampf(p.get(SC_P_SPEED), 0.1f, 4.0f);
            v.stretchRef = clampf(p.get(SC_P_STRETCH_BPM), 0.0f, 400.0f);
            v.stretchSync = sync;
            const double speed = stretchSpeed(v);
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
            oldest->fadeInc = std::max(oldest->fadeInc, 1.0f / (0.002f * sr));
        }
        for (auto &v : voices)
            if (!v.active) return v;
        Voice *oldest = &voices[0];
        for (auto &v : voices)
            if (v.age < oldest->age) oldest = &v;
        return *oldest;
    }

    // fx octave + / − (comme le PO-33) : la lecture des sons monte ou descend d'une octave,
    // par rééchantillonnage (pas de pitch-shift granulaire) ; les voix en cours suivent aussitôt.
    float octaveFx() const {
        if (fxActive(SC_FX_OCTAVE_UP)) return 12.0f;
        if (fxActive(SC_FX_OCTAVE_DOWN)) return -12.0f;
        return 0.0f;
    }

    void applyOctaveFx() {
        const float want = octaveFx();
        for (auto &v : voices) {
            if (!v.active || v.oct == want) continue;
            const double f = std::pow(2.0, (want - v.oct) / 12.0);
            if (v.synth) v.bass.octMul = std::pow(2.0f, want / 12.0f);
            else if (v.mode == 0) v.inc *= f;
            else v.pitchRatio *= f;
            v.oct = want;
        }
    }

    // fx reverse : la note rendue d'avance est lue à l'envers, transposée par vitesse de lecture.
    bool startBassReverse(int pad, float velocity, float semisNow) {
        const SampleBuffer *buf = bassRevBuf[pad].load(std::memory_order_acquire);
        if (!buf || buf->frames < 64) return false;
        const PadParams &p = params[pad];
        Voice &v = allocateVoice(pad);
        v = Voice{};
        v.active = true;
        v.bassRev = true;
        v.pad = pad;
        v.buf = buf;
        v.age = ++ageCounter;
        v.regionStart = 0;
        v.regionEnd = buf->frames - 1;
        v.oct = octaveFx();
        const double ratio = std::pow(2.0, (semisNow + v.oct) / 12.0);
        v.inc = -ratio;
        v.pos = v.regionEnd;
        v.note = semisNow;
        v.velGain = clampf(0.35f + 0.65f * velocity, 0.0f, 1.0f);
        const float gain = p.get(SC_P_GAIN) * v.velGain;
        const float pan = clampf(p.get(SC_P_PAN), -1.0f, 1.0f);
        const float angle = (pan + 1.0f) * 0.25f * dsp::kPi;
        v.gainL = gain * std::cos(angle) * 1.41421356f;
        v.gainR = gain * std::sin(angle) * 1.41421356f;
        v.attackInc = 1.0f / (0.003f * sr);  // 3 ms : pas de clic sur la queue de la note
        v.releaseLen = 64.0f;
        setVoiceFilter(v, p);
        return true;
    }

    void startBassVoice(int pad, float velocity, float semitones) {
        if (velocity > 0.0f) visHits[SC_VIS_BASS].fetch_add(1, std::memory_order_relaxed);
        const PadParams &p = params[pad];
        const float semisNow = semitones + p.get(SC_P_PITCH) + globalPitch.load(std::memory_order_relaxed);
        if ((p.get(SC_P_REVERSE) > 0.5f) != fxActive(SC_FX_REVERSE) && startBassReverse(pad, velocity, semisNow)) return;
        // glissando : une note qui arrive pendant la précédente la fait glisser au lieu de la relancer
        if (bassParams[pad][SC_B_GLIDE].load(std::memory_order_relaxed) > 0.5f) {
            for (auto &o : voices)
                if (o.active && o.synth && o.pad == pad && !o.stopping && !o.bass.done) {
                    o.bass.glideTo(semisNow, velocity);
                    o.age = ++ageCounter;
                    return;
                }
        }
        Voice &v = allocateVoice(pad);
        v = Voice{};
        v.active = true;
        v.synth = true;
        v.pad = pad;
        v.age = ++ageCounter;
        float bp[SC_B_COUNT];
        for (int i = 0; i < SC_B_COUNT; ++i) bp[i] = bassParams[pad][i].load(std::memory_order_relaxed);
        const float stepSec = 60.0f / std::max(20.0f, bpm.load(std::memory_order_relaxed)) / 4.0f;
        v.bass.start(bp, sr, semisNow, velocity, stepSec, ++bassSeed);
        v.bassVer = bassVer[pad].load(std::memory_order_relaxed);
        v.oct = octaveFx();
        v.bass.octMul = std::pow(2.0f, v.oct / 12.0f);
        const float gain = p.get(SC_P_GAIN);
        const float pan = clampf(p.get(SC_P_PAN), -1.0f, 1.0f);
        const float angle = (pan + 1.0f) * 0.25f * dsp::kPi;
        v.gainL = gain * std::cos(angle) * 1.41421356f;
        v.gainR = gain * std::sin(angle) * 1.41421356f;
        v.env = 1.0f;
        v.attackInc = 1.0f;
        setVoiceFilter(v, p);
    }

    inline void renderVoice(Voice &v, float &outL, float &outR) {
        if (v.synth) {
            float s = v.bass.process();
            if (v.bass.done) {
                v.active = false;
                return;
            }
            if (v.filterMode) {
                float lp, hp;
                v.fL.process(s, lp, hp);
                s = (v.filterMode == 1) ? lp : hp;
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

    // Longueur de l'automation des effets : la plus longue séquence du pattern (pattern ou piste
    // plus longue), pour que des effets enregistrés sur une piste de 64 pas ne se répètent pas tous les 16.
    int fxLen(int pat) const {
        int l = patternLength[pat].load(std::memory_order_relaxed);
        for (int pad = 0; pad < SC_NUM_PADS; ++pad)
            l = std::max(l, trackLength[pat * SC_NUM_PADS + pad].load(std::memory_order_relaxed));
        return std::max(1, std::min(l, static_cast<int>(SC_MAX_STEPS)));
    }

    static float decodePos(uint8_t u) { return u == 0 ? -1.0f : (u - 1) / 254.0f; }

    static int amtIndex(int pat, int s, int f, int k) { return ((pat * SC_MAX_STEPS + s) * SC_NUM_FX + f) * SC_FX_SUBSTEPS + k; }

    // Intensités des effets, 8 fois par pas : enregistre celles tenues au doigt (● armé) et rejoue
    // celles du pas (le lissage de ~20 ms relie les points : un balayage de filtre reste continu).
    void fxSubTick(int s, int k) {
        lastSub = k;
        const int pat = currentPattern.load(std::memory_order_relaxed);
        if (recording.load(std::memory_order_relaxed) && !noFx.load(std::memory_order_relaxed))
            for (int f = 0; f < SC_NUM_FX; ++f)
                if (fxOn[f].load(std::memory_order_relaxed))
                    fxAutoAmt[amtIndex(pat, s, f, k)].store(encAmt(fxAmt[f].load(std::memory_order_relaxed)),
                                                           std::memory_order_relaxed);
        for (int f = 0; f < SC_NUM_FX; ++f)
            if ((autoMask >> f) & 1)
                autoAmt[f] = decAmt(fxAutoAmt[amtIndex(pat, s, f, k)].load(std::memory_order_relaxed), f);
    }

    void fireStep(int s, bool anySolo, double sps) {
        ++seqTick;
        const int pat = currentPattern.load(std::memory_order_relaxed);
        if (s % 4 == 0) pumpPh = 0;  // le pompage retombe sur chaque temps
        // effets : ceux tenus au doigt s'enregistrent sur ce pas (● armé), puis rejouent à chaque tour
        {
            int ui = 0;
            for (int f = 0; f < SC_NUM_FX; ++f)
                if (fxOn[f].load(std::memory_order_relaxed)) ui |= 1 << f;
            fxStep = std::max(0, absStep) % fxLen(pat);
            fxStepShown.store(fxStep, std::memory_order_relaxed);
            std::atomic<uint32_t> &slot = fxAuto[pat * SC_MAX_STEPS + fxStep];
            const bool rec = recording.load(std::memory_order_relaxed);
            if (noFx.load(std::memory_order_relaxed)) {
                if (rec) slot.store(0, std::memory_order_relaxed);  // « no fx » enregistré sur ce pas
            } else if (ui && rec) {
                slot.store(static_cast<uint32_t>(ui), std::memory_order_relaxed);
            }
            autoMask = slot.load(std::memory_order_relaxed); autoMaskShown.store(autoMask, std::memory_order_relaxed);
            applyOctaveFx();
            fxSubTick(fxStep, std::min(SC_FX_SUBSTEPS - 1, static_cast<int>(stepPhase * SC_FX_SUBSTEPS)));
        }
        for (int pad = 0; pad < SC_NUM_PADS; ++pad) {
            const int ls = absStep % trackLen(pat, pad);  // pas local de la séquence du pad
            trackStepNow[pad].store(ls, std::memory_order_relaxed);
            if (earlyDone[pad]) {  // nudge − : ce pas a déjà été joué en avance
                earlyDone[pad] = false;
                continue;
            }
            const float nudge = nudgeNow[pad];
            if (nudge > 0.001f) {  // nudge + : joué un peu plus tard
                Late &lt = late[pad];
                if (lt.on) firePadStep(pad, lt.pat, lt.ls, anySolo, sps);  // le précédent n'a pas encore sonné
                else ++lateCount;
                lt = {nudge * sps, pat, ls, true};
                continue;
            }
            firePadStep(pad, pat, ls, anySolo, sps);
        }
        if (metronome.load(std::memory_order_relaxed) && (s % 4) == 0) {
            clickEnv = 0.35f;
            clickFreq = (s == 0) ? 1800.0f : 1200.0f;
            clickPhase = 0;
        }
    }

    // Durée d'une note du piano roll : la voix qui vient de partir se relâche au bout de len pas.
    void setGate(int pad, int len, double sps) {
        if (len <= 0) return;
        for (auto &v : voices)
            if (v.active && v.pad == pad && v.age == ageCounter) {
                if (v.synth && !v.bassRev)  // synthé basse : la note dure la longueur du roll, avec sa propre relâche
                    v.bass.length = std::max(0.03f, static_cast<float>(len * sps / sr));
                else
                    v.gateLeft = std::max<int64_t>(1, static_cast<int64_t>(len * sps));
            }
    }

    void firePadStep(int pad, int pat, int ls, bool anySolo, double sps) {
        const int idx = stepIndex(pat, pad, ls);
        const uint8_t vel = stepVel[idx].load(std::memory_order_relaxed);
        if (!vel) return;
        if (skipStep[pad] == ls) {  // déjà joué en live juste avant ce pas
            skipStep[pad] = -1;
            return;
        }
        if (!padAudible(pad, anySolo, pat)) return;
        const int note = stepNote[idx].load(std::memory_order_relaxed);
        const float s0 = decodePos(stepStart[idx].load(std::memory_order_relaxed));
        const float s1 = decodePos(stepEnd[idx].load(std::memory_order_relaxed));
        const bool drum = padKind[pad].load(std::memory_order_relaxed) == 1;
        const float semis = drum ? 0.0f : static_cast<float>(note);
        const int slice = drum ? note : -1;
        // vélocité minimale (1/255) = pas muet : il coupe la voix d'un pad mono sans rien jouer
        if (vel <= 1) {
            if (padPoly[pad].load(std::memory_order_relaxed) <= 1) fadePadVoices(pad, 0.002 * sr);
            if (retrig[pad].left > 0) {
                retrig[pad].left = 0;
                --retrigActive;
            }
            return;
        }
        const float velF = vel / 255.0f;
        startVoice(pad, velF, semis, slice, true, s0, s1);
        setGate(pad, stepLen[idx * (kChord + 1)].load(std::memory_order_relaxed), sps);
        for (int c = 0; c < kChord; ++c) {  // notes de l'accord
            const int8_t n2 = stepChord[idx * kChord + c].load(std::memory_order_relaxed);
            if (n2 == kNoNote) continue;
            startVoice(pad, velF, drum ? 0.0f : static_cast<float>(n2), drum ? n2 : -1, true, s0, s1);
            setGate(pad, stepLen[idx * (kChord + 1) + 1 + c].load(std::memory_order_relaxed), sps);
        }
        const int r = stepRetrig[idx].load(std::memory_order_relaxed);
        if (r > 1) {
            Retrig &rt = retrig[pad];
            if (rt.left == 0) ++retrigActive;
            rt.left = r - 1;
            retrigChoked[pad] = 0;
            rt.interval = sps / r;
            rt.countdown = rt.interval;
            rt.vel = velF;
            rt.note = semis;
            rt.slice = slice;
            rt.s0 = s0;
            rt.s1 = s1;
        } else if (retrig[pad].left > 0) {
            retrig[pad].left = 0;
            --retrigActive;
        }
    }

    /// Fait descendre à 0 les voix d'un pad en `samples` échantillons (coupure anticipée).
    void fadePadVoices(int pad, double samples) {
        const float inc = 1.0f / static_cast<float>(std::max(1.0, samples));
        for (auto &v : voices)
            if (v.active && v.pad == pad) {
                if (!v.stopping || v.fadeInc < inc) v.fadeInc = inc;
                v.stopping = true;
            }
    }

    /// Pattern et pas absolu du prochain pas (en tenant compte de la fin du pattern et de la chaîne).
    void nextTarget(int len, int &pat, int &abs) const {
        abs = absStep + 1;
        if (step + 1 >= len) {
            int nextPat = pat;
            const int cl = chainLen.load(std::memory_order_relaxed);
            if (cl > 0) nextPat = chain[(chainIndex + 1) % cl].load(std::memory_order_relaxed);
            else {
                const int q = queuedPattern.load(std::memory_order_relaxed);
                if (q >= 0) nextPat = q;
            }
            if (nextPat != pat) abs = 0;
            pat = nextPat;
        }
        abs = std::max(0, abs);
    }

    /// Pads mono : quelques ms avant leur prochain coup au séquenceur, la voix en cours descend à 0.
    void preChoke(int len, double sw, bool anySolo, double sps) {
        const double win = kPreChokeSec * sr;
        int pat = currentPattern.load(std::memory_order_relaxed);
        int abs = std::max(0, absStep);
        double at = (step & 1) ? sw : 0.0;
        if (stepFired) {
            nextTarget(len, pat, abs);
            at = 1.0 + (((step + 1) & 1) ? sw : 0.0);
        }
        if ((at - 0.5 - stepPhase) * sps > win) return;  // trop loin, même avec le nudge le plus en avance
        const uint32_t target = seqTick + 1;
        for (int pad = 0; pad < SC_NUM_PADS; ++pad) {
            if (chokeTick[pad] == target || earlyDone[pad]) continue;
            const double left = (at + nudgeNow[pad] - stepPhase) * sps;
            if (left <= 0 || left > win) continue;
            if (padPoly[pad].load(std::memory_order_relaxed) > 1 || padBass[pad].load(std::memory_order_relaxed)) continue;
            chokeTick[pad] = target;
            const int ls = abs % trackLen(pat, pad);
            if (skipStep[pad] == ls) continue;  // déjà joué en live juste avant ce pas
            const int idx = stepIndex(pat, pad, ls);
            if (!stepVel[idx].load(std::memory_order_relaxed) || !padAudible(pad, anySolo, pat)) continue;
            fadePadVoices(pad, left);
        }
    }

    /// Nudge − : à l'approche du pas suivant, on joue en avance les pads décalés vers l'avant.
    void fireEarly(int len, double sw, bool anySolo, double sps) {
        int pat = currentPattern.load(std::memory_order_relaxed);
        if (!stepFired) {
            // pas courant retardé par le swing, pas encore joué : on peut encore l'avancer
            const double at = (step & 1) ? sw : 0.0;
            for (int pad = 0; pad < SC_NUM_PADS; ++pad) {
                const float nudge = nudgeNow[pad];
                if (nudge >= -0.001f || earlyDone[pad] || stepPhase < at + nudge) continue;
                earlyDone[pad] = true;
                firePadStep(pad, pat, std::max(0, absStep) % trackLen(pat, pad), anySolo, sps);
            }
            return;
        }
        const int nextStep = step + 1;
        const double nextAt = 1.0 + ((nextStep & 1) ? sw : 0.0);  // heure du pas suivant, en pas
        int abs = absStep + 1;
        if (nextStep >= len) {  // fin du pattern : quel pattern vient ensuite ?
            int nextPat = pat;
            const int cl = chainLen.load(std::memory_order_relaxed);
            if (cl > 0) nextPat = chain[(chainIndex + 1) % cl].load(std::memory_order_relaxed);
            else {
                const int q = queuedPattern.load(std::memory_order_relaxed);
                if (q >= 0) nextPat = q;
            }
            if (nextPat != pat) abs = 0;
            pat = nextPat;
        }
        for (int pad = 0; pad < SC_NUM_PADS; ++pad) {
            const float nudge = nudgeNow[pad];
            if (nudge >= -0.001f || earlyDone[pad]) continue;
            if (stepPhase < nextAt + nudge) continue;
            earlyDone[pad] = true;
            firePadStep(pad, pat, abs % trackLen(pat, pad), anySolo, sps);
        }
    }

    void advancePattern() {
        const int len = chainLen.load(std::memory_order_relaxed);
        if (len > 0) {
            chainIndex = (chainIndex + 1) % len;
            chainPos.store(chainIndex, std::memory_order_relaxed);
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

    void recordLive(int pad, float velocity, float semitones, int slice, bool allowChord = true) {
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
        const int8_t nq = static_cast<int8_t>(clampf(std::round(semitones), -48, 48));
        // jouée en même temps que la précédente sur ce pas : elle s'ajoute à l'accord
        if (allowChord && lastRecIdx[pad] == idx && sampleClock - lastRecClock[pad] < static_cast<uint64_t>(0.045 * sr) &&
            stepVel[idx].load(std::memory_order_relaxed) > 0) {
            if (stepNote[idx].load(std::memory_order_relaxed) == nq) return;
            for (int c = 0; c < kChord; ++c) {
                auto &slot = stepChord[idx * kChord + c];
                const int8_t cur = slot.load(std::memory_order_relaxed);
                if (cur == nq) return;
                if (cur == kNoNote) {
                    slot.store(nq, std::memory_order_relaxed);
                    return;
                }
            }
            return;
        }
        lastRecIdx[pad] = idx;
        lastRecClock[pad] = sampleClock;
        for (int c = 0; c <= kChord; ++c) stepLen[idx * (kChord + 1) + c].store(0, std::memory_order_relaxed);
        for (int c = 0; c < kChord; ++c) stepChord[idx * kChord + c].store(kNoNote, std::memory_order_relaxed);
        stepVel[idx].store(static_cast<uint8_t>(clampf(velocity, 0.004f, 1.0f) * 255.0f), std::memory_order_relaxed);
        stepNote[idx].store(nq, std::memory_order_relaxed);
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
            case SC_FX_SCRATCH: bufLen = sps * 2.0; break;
            case SC_FX_SCRATCH_FAST: bufLen = sps; break;
            case SC_FX_REPEAT: bufLen = sps * 4.0; break;
            default: bufLen = sps;
        }
        bufLen = std::min(bufLen, static_cast<double>(capSize - 8));
        bufLen = std::max(bufLen, 64.0);
    }

    // Scratch : la « platine » avance puis recule sur le dernier bout du master, une fois par période.
    // Position = anchor - A + A·(1 - cos 2πt/T)/2 : vitesse en sinus, max ≈ 1,9× ; le son s'éteint
    // quand la vitesse passe par zéro, comme un disque qu'on arrête à la main.
    inline void readScratch(float &l, float &r) {
        const double T = bufLen, t = bufRead;
        const double A = T * 0.6;
        const double ph = 2.0 * dsp::kPi * t / T;
        double idx = anchor - A + A * 0.5 * (1.0 - std::cos(ph));
        while (idx < 0) idx += capSize;
        const int i0 = static_cast<int>(idx) % capSize, i1 = (i0 + 1) % capSize;
        const float fr = static_cast<float>(idx - std::floor(idx));
        const float speed = static_cast<float>(std::fabs(A * dsp::kPi / T * std::sin(ph)));
        const float g = std::min(1.0f, speed / 0.35f);
        l = (capL[i0] + (capL[i1] - capL[i0]) * fr) * g;
        r = (capR[i0] + (capR[i1] - capR[i0]) * fr) * g;
        bufRead += 1.0;
        if (bufRead >= bufLen) bufRead -= bufLen;
    }

    // Lecture interpolée de la capture du master.
    inline void readCap(double idx, float &l, float &r) const {
        const int i0 = static_cast<int>(idx) % capSize, i1 = (i0 + 1) % capSize;
        const float fr = static_cast<float>(idx - std::floor(idx));
        l = capL[i0] + (capL[i1] - capL[i0]) * fr;
        r = capR[i0] + (capR[i1] - capR[i0]) * fr;
    }

    // Lecture de la capture du master à rebours de `back` samples depuis la position d'écriture.
    inline void capBack(double back, float &l, float &r) const {
        double idx = capPos - back;
        while (idx < 0) idx += capSize;
        readCap(idx, l, r);
    }

    // wow, roll accel, glitch, freeze, noise riser (après le bitcrush, avant la garde de volume)
    inline void processMoreFx(float &l, float &r, float wowT, float wowDepth, float rollT, float glT, float glChaos,
                              float frzT, int frzGrain, float rsT, double rsDur, double sps) {
        // wow
        wowMix = approach(wowMix, wowT, smooth);
        if (wowMix > 0) wow.process(l, r, wowMix, wowDepth, sr);
        else wow.process(l, r, 0.0f, wowDepth, sr);  // la ligne reste remplie : pas de trou au départ

        // roll accel : la dernière croche rejouée, de plus en plus courte (1/8 → 1/32 sur 8 pas)
        if (rollT > 0 && !rollOn) {
            rollOn = true;
            rollSeg0 = static_cast<int>(std::min<double>(sps * 2.0, rollL.size()));
            for (int i = 0; i < rollSeg0; ++i) {
                float a, b;
                capBack(rollSeg0 - i, a, b);
                rollL[i] = a;
                rollR[i] = b;
            }
            rollPos = 0;
            rollLen = rollSeg0;
            rollElapsed = 0;
        }
        rollMix = approach(rollMix, rollT, smooth);
        if (rollOn) {
            if (rollMix > 0) {
                const int fade = std::max(1, std::min(rollLen / 4, static_cast<int>(0.002f * sr)));
                const float g = std::min({1.0f, static_cast<float>(rollPos + 1) / fade,
                                          static_cast<float>(rollLen - rollPos) / fade});
                l += (rollL[rollPos] * g - l) * rollMix;
                r += (rollR[rollPos] * g - r) * rollMix;
            }
            rollElapsed += 1.0;
            if (++rollPos >= rollLen) {
                rollPos = 0;
                const double x = std::min(1.0, rollElapsed / (sps * 8.0));
                rollLen = std::max(16, static_cast<int>(rollSeg0 * std::pow(0.25, x)));
            }
            if (rollT == 0 && rollMix <= 0) rollOn = false;
        }

        // glitch : un tirage par pas
        glMix = approach(glMix, glT, smooth);
        if (glT > 0 && !glOn) {
            glOn = true;
            glPh = sps;  // tirage tout de suite
        }
        if (glOn) {
            if (glPh >= sps) {
                glPh = 0;
                glAnchor = 0;
                glMode = rand01(glRng) < glChaos ? 1 + static_cast<int>(rand01(glRng) * 5.0f) % 5 : 0;
            }
            if (glMix > 0 && glMode > 0) {
                float wl = l, wr = r;
                const double ph = glPh;
                switch (glMode) {
                    case 1: capBack(sps * 0.5 + ph - std::fmod(ph, sps * 0.5), wl, wr); break;   // stutter 1/32
                    case 2: capBack(2.0 * ph + 1.0, wl, wr); break;                              // reverse du pas d'avant
                    case 3: capBack(ph + sps - std::fmod(2.0 * ph, sps), wl, wr); break;         // octave haut
                    case 4: capBack(ph + sps - 0.5 * ph, wl, wr); break;                         // octave bas
                    default: {                                                                   // hachage 1/32
                        const float on = std::fmod(ph, sps * 0.25) < sps * 0.125 ? 1.0f : 0.0f;
                        wl = l * on;
                        wr = r * on;
                    }
                }
                const float fade = static_cast<float>(std::max(1.0, 0.0015 * sr));
                const float g = std::min({1.0f, static_cast<float>(ph + 1) / fade, static_cast<float>(sps - ph) / fade}) * glMix;
                l += (wl - l) * g;
                r += (wr - r) * g;
            }
            glPh += 1.0;
            if (glT == 0 && glMix <= 0) glOn = false;
        }

        // freeze : nappe granulaire sur le dernier quart de seconde
        if (frzT > 0 && !frzOn) {
            frzOn = true;
            frzLen = static_cast<int>(frzL.size());
            for (int i = 0; i < frzLen; ++i) {
                float a, b;
                capBack(frzLen - i, a, b);
                frzL[i] = a;
                frzR[i] = b;
            }
            for (auto &g : frzGrains) g.age = g.len = 1;
            frzNext = 0;
        }
        frzMix = approach(frzMix, frzT, smooth);
        if (frzOn) {
            if (--frzNext <= 0) {  // un nouveau grain tous les quarts de grain (4 grains se recouvrent)
                const int len = std::max(64, std::min(frzGrain, frzLen - 2));
                frzNext = len / 4;
                for (auto &g : frzGrains)
                    if (g.age >= g.len) {
                        g.len = len;
                        g.age = 0;
                        g.pos = rand01(frzRng) * (frzLen - len - 1);
                        break;
                    }
            }
            float sl = 0, sr2 = 0;
            for (auto &g : frzGrains)
                if (g.age < g.len) {
                    const float w = 0.5f - 0.5f * std::cos(2.0f * dsp::kPi * g.age / g.len);
                    const int i = static_cast<int>(g.pos) + g.age;
                    sl += frzL[i] * w;
                    sr2 += frzR[i] * w;
                    ++g.age;
                }
            if (frzMix > 0) {
                l += (0.5f * sl - l) * frzMix;
                r += (0.5f * sr2 - r) * frzMix;
            }
            if (frzT == 0 && frzMix <= 0) frzOn = false;
        }

        // noise riser : bruit filtré qui monte de 300 Hz à 12 kHz
        if (rsT > 0 && !rsOn) {
            rsOn = true;
            rsElapsed = 0;
            rsL.reset();
            rsR.reset();
        }
        rsMix = approach(rsMix, rsT, smooth);
        if (rsOn) {
            const float x = static_cast<float>(std::min(1.0, rsElapsed / std::max(1.0, rsDur)));
            if ((rsCoef++ & 15) == 0) {
                const float fc = 300.0f * std::pow(40.0f, x);
                rsL.set(fc, 1.4f, sr);
                rsR.set(fc, 1.4f, sr);
            }
            float lp, hp;
            rsL.process(rand01(rsRng) * 2.0f - 1.0f, lp, hp);
            const float nl = hp;
            rsR.process(rand01(rsRng) * 2.0f - 1.0f, lp, hp);
            const float nr = hp;
            const float lev = (0.04f + 0.22f * x * x) * rsMix;
            l += nl * lev;
            r += nr * lev;
            rsElapsed += 1.0;
            if (rsT == 0 && rsMix <= 0) rsOn = false;
        }
    }

    inline void readBufferFx(float &l, float &r) {
        if (bufFx == SC_FX_SCRATCH || bufFx == SC_FX_SCRATCH_FAST) { readScratch(l, r); return; }
        const double t = bufRead;
        double idx;
        idx = anchor - bufLen + t;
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
        const float chorusMix = clampf(prm.get(SC_P_CHORUS), 0.0f, 1.0f);
        const float resMix = clampf(prm.get(SC_P_RES), 0.0f, 1.0f);
        const bool tails = chorusMix > 0.001f || resMix > 0.001f;
        if (padUsed[p]) fx.tail = tails ? static_cast<int>(sr * 3.0f) : 0;
        else if (fx.tail > 0 && tails) { fx.tail -= frames; padUsed[p] = true; }  // bus déjà à zéro : on fait sonner la queue
        else fx.tail = 0;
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
        const int revBus = static_cast<int>(prm.get(SC_P_REVERB_BUS) + 0.5f);
        const int dlyBus = static_cast<int>(prm.get(SC_P_DELAY_BUS) + 0.5f);
        float *rbL = (revSend > 0 && revBus >= 0 && revBus < SC_NUM_BUSES) ? &busInL[revBus * kMaxBlock] : nullptr;
        float *rbR = rbL ? &busInR[revBus * kMaxBlock] : nullptr;
        float *dbL = (dlySend > 0 && dlyBus >= 0 && dlyBus < SC_NUM_BUSES) ? &busInL[dlyBus * kMaxBlock] : nullptr;
        float *dbR = dbL ? &busInR[dlyBus * kMaxBlock] : nullptr;

        float *bl = &padBufL[p * kMaxBlock];
        float *br = &padBufR[p * kMaxBlock];
        const float levelT = clampf(prm.get(SC_P_LEVEL), 0.0f, 2.0f);
        fx.eq.update(clampf(prm.get(SC_P_EQ_LOW), -12.0f, 12.0f), clampf(prm.get(SC_P_EQ_MID), -12.0f, 12.0f),
                     clampf(prm.get(SC_P_EQ_MID_FREQ), 200.0f, 6000.0f), clampf(prm.get(SC_P_EQ_HIGH), -12.0f, 12.0f), sr);
        const float compAmt = clampf(prm.get(SC_P_COMP), 0.0f, 1.0f);
        const bool compOn = compAmt > 0.001f;
        if (compOn) fx.comp.update(compAmt, prm.get(SC_P_COMP_PUNCH), sr);
        const float chorusRate = clampf(prm.get(SC_P_CHORUS_RATE), 0.1f, 5.0f);
        const float ottDepth = clampf(prm.get(SC_P_OTT), 0.0f, 1.0f);
        const bool ottOn = ottDepth > 0.001f;
        float ottIn = 1, ottOut = 1, ottUp = 1, ottDown = 1, ottBand[3] = {1, 1, 1};
        if (ottOn) {
            fx.ott.setTimeScale(prm.get(SC_P_OTT_TIME));
            ottIn = dsp::dbToGain(clampf(prm.get(SC_P_OTT_IN), -24.0f, 24.0f));
            ottOut = dsp::dbToGain(clampf(prm.get(SC_P_OTT_OUT), -24.0f, 24.0f));
            ottUp = clampf(prm.get(SC_P_OTT_UP), 0.0f, 1.0f);
            ottDown = clampf(prm.get(SC_P_OTT_DOWN), 0.0f, 1.0f);
            ottBand[0] = dsp::dbToGain(clampf(prm.get(SC_P_OTT_LOW), -24.0f, 24.0f));
            ottBand[1] = dsp::dbToGain(clampf(prm.get(SC_P_OTT_MID), -24.0f, 24.0f));
            ottBand[2] = dsp::dbToGain(clampf(prm.get(SC_P_OTT_HIGH), -24.0f, 24.0f));
        }
        const float resDecay = clampf(prm.get(SC_P_RES_DECAY), 0.0f, 1.0f);
        float resFreq[3];
        {
            const float root = clampf(prm.get(SC_P_RES_ROOT), 12.0f, 96.0f);
            const float n[3] = {root, root + prm.get(SC_P_RES_N2), root + prm.get(SC_P_RES_N3)};
            for (int k = 0; k < 3; ++k) resFreq[k] = 440.0f * std::pow(2.0f, (n[k] - 69.0f) / 12.0f);
        }
        const float levelK = 1.0f - std::exp(-1.0f / (0.01f * static_cast<float>(sr)));
        int nextStep = 0;
        for (int n = 0; n < frames; ++n) {
            float l = bl[n], r = br[n];
            bl[n] = br[n] = 0.0f;  // le bus est vidé au passage
            if (fx.eq.active) fx.eq.process(l, r);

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

            if (compOn) fx.comp.process(l, r);
            if (ottOn) fx.ott.process(l, r, ottDepth, ottUp, ottDown, ottIn, ottOut, ottBand);
            if (chorusMix > 0.001f) fx.chorus.process(l, r, chorusMix, chorusRate, sr);
            if (resMix > 0.001f) fx.res.process(l, r, resMix, resDecay, resFreq, sr);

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

            fx.level += (levelT - fx.level) * levelK;
            l *= fx.level;
            r *= fx.level;
            mixL[n] += l;
            mixR[n] += r;
            if (rbL) {
                rbL[n] += l * revSend;
                rbR[n] += r * revSend;
            }
            if (dbL) {
                dbL[n] += l * dlySend;
                dbR[n] += r * dlySend;
            }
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
            if (v.active && !v.synth) {
                const SampleBuffer *cur = v.bassRev ? bassRevBuf[v.pad].load(std::memory_order_acquire)
                                                    : samples[v.sampleId].load(std::memory_order_acquire);
                if (cur != v.buf) v.active = false;
            }

        // réglages du pad appliqués en direct aux notes qui sonnent (volume, pan, filtre, hauteur, stretch)
        for (auto &v : voices)
            if (v.active) {
                refreshVoice(v);
                if (v.gateLeft > 0) {  // fin d'une note du piano roll
                    v.gateLeft -= frames;
                    if (v.gateLeft <= 0 && !v.stopping) {
                        v.stopping = true;
                        v.fadeInc = 1.0f / (v.synth ? 0.01f * sr : std::max(64.0f, v.releaseLen));
                    }
                }
            }

        bool anySolo = false;
        for (int p = 0; p < SC_NUM_PADS; ++p)
            if (solo[p].load(std::memory_order_relaxed)) {
                anySolo = true;
                break;
            }
        anySoloNow = anySolo;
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
            chainPos.store(0, std::memory_order_relaxed);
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
            autoMaskShown.store(0, std::memory_order_relaxed);
            for (auto &lt : late) lt.on = false;
            lateCount = 0;
            earlyDone.fill(false);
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
                                 SC_FX_STUTTER4, SC_FX_STUTTER3, SC_FX_SCRATCH, SC_FX_SCRATCH_FAST, SC_FX_REPEAT};
        for (int f : bufFxList)
            if (fxActive(f)) {
                wantBuf = f;
                break;
            }
        uint32_t blockFx = 0;   // fx actifs au début du bloc (ceux dont les cibles valent 1 ci-dessous)
        for (int f = 0; f < SC_NUM_FX; ++f)
            if (fxActive(f)) blockFx |= 1u << f;
        uint32_t heldFx = 0;
        for (int f = 0; f < SC_NUM_FX; ++f)
            if (fxOn[f].load(std::memory_order_relaxed)) heldFx |= 1u << f;
        const bool noFxNow = noFx.load(std::memory_order_relaxed) != 0;
        const bool voiceFx = fxActive(SC_FX_OCTAVE_UP) || fxActive(SC_FX_OCTAVE_DOWN) || fxActive(SC_FX_REVERSE);
        const int pitchList[] = {SC_FX_UNISON, SC_FX_UNISON_LOW};
        applyOctaveFx();
        for (int f : pitchList)
            if (fxActive(f)) {
                wantPitch = f;
                break;
            }
        if (wantBuf >= 0 && wantBuf != bufFx) engageBufferFx(wantBuf, sps);
        if (wantPitch >= 0 && wantPitch != pitchFx) configurePitchFx(wantPitch);
        const float lpTB = fxActive(SC_FX_LOWPASS) ? 1.0f : 0.0f;
        const float hpTB = fxActive(SC_FX_HIGHPASS) ? 1.0f : 0.0f;
        const float distTB = fxActive(SC_FX_DISTORTION) ? 1.0f : 0.0f;
        const float crushTB = fxActive(SC_FX_BITCRUSH) ? 1.0f : 0.0f;
        const float throwTB = fxActive(SC_FX_REVERB_THROW) ? 1.0f : 0.0f;
        const float bufTB = wantBuf >= 0 ? 1.0f : 0.0f;
        const float pitchTB = wantPitch >= 0 ? 1.0f : 0.0f;
        const float tsTB = fxActive(SC_FX_TAPE_STOP) ? 1.0f : 0.0f;
        const float hsTB = fxActive(SC_FX_HALF_SPEED) ? 1.0f : 0.0f;
        const float rmTB = fxActive(SC_FX_RING_MOD) ? 1.0f : 0.0f;
        const float pumpTB = fxActive(SC_FX_PUMP) ? 1.0f : 0.0f;
        // pitch dive : descend de 0 à la profondeur choisie en 8 pas, puis y reste ; repart de 0 au relâché
        const bool diveOnB = fxActive(SC_FX_PITCH_DIVE);
        if (diveOnB) {
            const float depth = 1.0f + 23.0f * clampf(amountTarget(SC_FX_PITCH_DIVE), 0.0f, 1.0f);
            diveSemis = std::max(-depth, diveSemis - static_cast<float>(depth * frames / (sps * 8.0)));
        } else if (diveMix <= 0) {
            diveSemis = 0;
        }
        shiftDive.setSemitones(diveSemis);
        const double tsDec = 1.0 / std::min(3.0 * sr, sps * (1.0 + 7.0 * clampf(amountTarget(SC_FX_TAPE_STOP), 0.0f, 1.0f)));
        const double hsWin = std::min(sps * 8.0, capSize * 0.45);  // 2 temps joués pour 1 temps lu
        const float pumpCoef = 1.0f - std::exp(-1.0f / (0.002f * sr));
        const float dtTB = fxActive(SC_FX_DELAY_THROW) ? 1.0f : 0.0f;
        const float wowTB = fxActive(SC_FX_WOW) ? 1.0f : 0.0f;
        const float rollTB = fxActive(SC_FX_ROLL_ACCEL) ? 1.0f : 0.0f;
        const float glTB = fxActive(SC_FX_GLITCH) ? 1.0f : 0.0f;
        const float frzTB = fxActive(SC_FX_FREEZE) ? 1.0f : 0.0f;
        const float rsTB = fxActive(SC_FX_NOISE_RISER) ? 1.0f : 0.0f;
        throwDelay.target = static_cast<float>(std::min(sps * 3.0, sr * 2.9));
        const float dtFb = 0.35f + 0.5f * clampf(amountTarget(SC_FX_DELAY_THROW), 0.0f, 1.0f);
        const float wowDepth = 0.2f + 0.8f * clampf(amountTarget(SC_FX_WOW), 0.0f, 1.0f);
        const float glChaos = 0.4f + 0.6f * clampf(amountTarget(SC_FX_GLITCH), 0.0f, 1.0f);
        const int frzGrain = static_cast<int>(sr * (0.04f + 0.16f * clampf(amountTarget(SC_FX_FREEZE), 0.0f, 1.0f)));
        const double rsDur = sps * (4.0 + 12.0 * clampf(amountTarget(SC_FX_NOISE_RISER), 0.0f, 1.0f));

        // nudge de chaque pad (lu une fois par bloc)
        bool anyEarly = false;
        for (int pad = 0; pad < SC_NUM_PADS; ++pad) {
            nudgeNow[pad] = clampf(params[pad].get(SC_P_NUDGE), -0.5f, 0.5f);
            if (nudgeNow[pad] < -0.001f) anyEarly = true;
        }

        // ---- Étape A : séquenceur et voix, chaque voix écrit dans le bus de son pad
        blockStepCount = 0;
        for (int n = 0; n < frames; ++n) {
            arpSample(isPlaying, sps, rec);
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
                if (anyEarly) fireEarly(len, sw, anySolo, sps);
                preChoke(len, sw, anySolo, sps);
                if (lateCount > 0) {
                    for (int pad = 0; pad < SC_NUM_PADS; ++pad) {
                        Late &lt = late[pad];
                        if (!lt.on) continue;
                        lt.countdown -= 1.0;
                        if (lt.countdown <= 0) {
                            lt.on = false;
                            --lateCount;
                            firePadStep(pad, lt.pat, lt.ls, anySolo, sps);
                        }
                    }
                }
                stepPhase += 1.0 / sps;
                if (stepFired) {
                    const int k = std::min(SC_FX_SUBSTEPS - 1, static_cast<int>(stepPhase * SC_FX_SUBSTEPS));
                    if (k > lastSub) fxSubTick(fxStep, k);
                }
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
                // fx en cours à cet échantillon ; ceux qui s'arrêtent au pas suivant sont relâchés juste avant
                uint32_t now = heldFx | (noFxNow ? 0u : autoMask);
                if (!noFxNow && autoMask) {
                    const int cp = currentPattern.load(std::memory_order_relaxed);
                    const int clen = std::max(1, std::min(static_cast<int>(SC_MAX_STEPS), patternLength[cp].load(std::memory_order_relaxed)));
                    const double at = stepFired ? 1.0 + (((step + 1) & 1) ? sw : 0.0) : ((step & 1) ? sw : 0.0);
                    const double left = (at - stepPhase) * sps;
                    if (left > 0 && left <= kFxPreRelease * sr) {
                        int np = cp, na = std::max(0, absStep);
                        if (stepFired) nextTarget(clen, np, na);
                        const uint32_t nextMask = fxAuto[np * SC_MAX_STEPS + na % fxLen(np)].load(std::memory_order_relaxed);
                        now = heldFx | (autoMask & nextMask);
                    }
                }
                fxOffAt[n] = blockFx & ~now;
            } else {
                fxOffAt[n] = 0;
            }

            // --- retriggers en cours (pas répétés 2 à 8 fois)
            if (retrigActive > 0) {
                for (int pad = 0; pad < SC_NUM_PADS; ++pad) {
                    Retrig &rt = retrig[pad];
                    if (rt.left <= 0) continue;
                    rt.countdown -= 1.0;
                    if (retrigChoked[pad] != rt.left && rt.countdown > 0 && rt.countdown <= kPreChokeSec * sr &&
                        padPoly[pad].load(std::memory_order_relaxed) <= 1 && !padBass[pad].load(std::memory_order_relaxed)) {
                        retrigChoked[pad] = rt.left;
                        if (padAudible(pad, anySolo)) fadePadVoices(pad, rt.countdown);
                    }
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
        processBuses(frames, sps, isPlaying);

        // ---- Étape C : master
        // reverb du « throw » (effet punch-in du master)
        const float rDecay = globals[SC_G_REVERB_DECAY].load(std::memory_order_relaxed);
        if (rDecay != lastReverbDecay) {
            lastReverbDecay = rDecay;
            reverb.setDecay(rDecay);
        }
        reverb.damp = clampf(globals[SC_G_REVERB_DAMP].load(std::memory_order_relaxed), 0.0f, 0.95f);
        clipper.soft = clampf(globals[SC_G_CLIP_SOFT].load(std::memory_order_relaxed), 0.0f, 1.0f);

        float blockPeak = 0;
        for (int n = 0; n < frames; ++n) {
            float l = mixL[n], r = mixR[n];
            const float click = clickBuf[n];
            // cibles de cet échantillon : celles du bloc, moins les fx déjà relâchés (pas suivant ou fin d'automation)
            const uint32_t off = fxOffAt[n];
            const auto gate = [off](int f, float t) { return ((off >> f) & 1u) ? 0.0f : t; };
            const float throwT = gate(SC_FX_REVERB_THROW, throwTB);
            const float bufT = wantBuf >= 0 ? gate(wantBuf, bufTB) : bufTB;
            const float pitchT = wantPitch >= 0 ? gate(wantPitch, pitchTB) : pitchTB;
            const float lpT = gate(SC_FX_LOWPASS, lpTB), hpT = gate(SC_FX_HIGHPASS, hpTB);
            const float distT = gate(SC_FX_DISTORTION, distTB), crushT = gate(SC_FX_BITCRUSH, crushTB);
            const float tsT = gate(SC_FX_TAPE_STOP, tsTB), hsT = gate(SC_FX_HALF_SPEED, hsTB);
            const float rmT = gate(SC_FX_RING_MOD, rmTB), pumpT = gate(SC_FX_PUMP, pumpTB);
            const bool diveOn = diveOnB && !((off >> SC_FX_PITCH_DIVE) & 1u);
            const float dtT = gate(SC_FX_DELAY_THROW, dtTB), wowT = gate(SC_FX_WOW, wowTB);
            const float rollT = gate(SC_FX_ROLL_ACCEL, rollTB), glT = gate(SC_FX_GLITCH, glTB);
            const float frzT = gate(SC_FX_FREEZE, frzTB), rsT = gate(SC_FX_NOISE_RISER, rsTB);
            // niveau sans fx (avant les effets du master), lissé ~150 ms
            const float kEnv = guardEnvK;
            guardDry += (0.5f * (l * l + r * r) - guardDry) * kEnv;
            // niveau de référence : énergie du mix sans fx, montée immédiate, retombée lente (1,5 s) pour que
            // les fx qui rejouent le passé (repeat, loop, stutter…) gardent le niveau du pattern ;
            // octave / reverse jouent sur les voix : on garde le niveau d'avant
            if (!voiceFx) {
                guardDryL += (0.5f * (l * l + r * r) - guardDryL) * guardLongK;
                guardRef = guardDry > guardRef ? guardDry : guardRef + (guardDry - guardRef) * guardRefK;
            }

            // --- reverb (envois des pads + "throw" du master)
            throwMix = approach(throwMix, throwT, smooth);
            // intensités lissées (~20 ms) ; coefficients des filtres recalculés toutes les 16 frames
            for (int f = SC_FX_LOWPASS; f < SC_NUM_FX; ++f) amtS[f] += (amountTarget(f) - amtS[f]) * amtSmooth;
            if (++fxCoefCount >= 16) {
                fxCoefCount = 0;
                const float aL = amtS[SC_FX_LOWPASS], aH = amtS[SC_FX_HIGHPASS];
                const float fcL = 60.0f * std::pow(300.0f, aL), fcH = 30.0f * std::pow(400.0f, aH);
                const float qL = 1.0f + 1.2f * (1.0f - aL);  // un peu plus de résonance filtre fermé
                fxLpL.set(fcL, qL, sr);
                fxLpR.set(fcL, qL, sr);
                fxHpL.set(fcH, 1.2f, sr);
                fxHpR.set(fcH, 1.2f, sr);
                distDrive = 1.5f * std::pow(16.0f, amtS[SC_FX_DISTORTION]);
                distOut = 1.22f / std::sqrt(distDrive);
                const float aC = amtS[SC_FX_BITCRUSH];
                crushLevels = std::exp2(11.0f - 9.0f * aC);
                crushStep = sr / (22050.0f * std::pow(2000.0f / 22050.0f, aC));
            }
            const float throwAmt = 1.6f * amtS[SC_FX_REVERB_THROW];
            float rvL, rvR;
            reverb.process(l * throwMix * throwAmt, r * throwMix * throwAmt, rvL, rvR);
            l += rvL;
            r += rvR;

            // --- delay throw : écho ping-pong de 3 pas, la queue continue après le relâché
            dtMix = approach(dtMix, dtT, smooth);
            {
                float el, er;
                throwDelay.process(l * dtMix * 0.8f, r * dtMix * 0.8f, dtFb, true, el, er);
                l += el;
                r += er;
            }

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

            // --- tape stop : la lecture de la capture ralentit jusqu'à zéro
            tsMix = approach(tsMix, tsT, smooth);
            if (tsT > 0 && !tsOn) {
                tsOn = true;
                tsSpeed = 1.0;
                tsPos = capPos - 1.0;
                if (tsPos < 0) tsPos += capSize;
            }
            if (tsOn && tsMix > 0) {
                float a, b;
                readCap(tsPos, a, b);
                const float g = static_cast<float>(std::min(1.0, tsSpeed / 0.08));
                l += (a * g - l) * tsMix;
                r += (b * g - r) * tsMix;
                tsPos += tsSpeed;
                if (tsPos >= capSize) tsPos -= capSize;
                tsSpeed = std::max(0.0, tsSpeed - tsDec);
            } else if (tsT == 0) {
                tsOn = false;
            }

            // --- demi-tempo : chaque fenêtre de 2 temps rejoue le 1er temps à vitesse moitié
            hsMix = approach(hsMix, hsT, smooth);
            if (hsT > 0 && !hsOn) {
                hsOn = true;
                hsTime = 0;
                hsAnchor = capPos - 2.0;
                if (hsAnchor < 0) hsAnchor += capSize;
            }
            if (hsOn && hsMix > 0) {
                const double k = std::floor(hsTime / hsWin), tw = hsTime - k * hsWin;
                double pos = std::fmod(hsAnchor + k * hsWin + 0.5 * tw, static_cast<double>(capSize));
                float a, b;
                readCap(pos, a, b);
                const double edge = 0.003 * sr;
                const float g = static_cast<float>(std::min(1.0, std::min(tw / edge, (hsWin - tw) / edge)));
                l += (a * g - l) * hsMix;
                r += (b * g - r) * hsMix;
                hsTime += 1.0;
            } else if (hsT == 0) {
                hsOn = false;
            }

            // --- ring mod
            rmMix = approach(rmMix, rmT, smooth);
            if (rmMix > 0) {
                rmPhase += 30.0 * std::exp2(6.0 * amtS[SC_FX_RING_MOD]) / sr;
                if (rmPhase >= 1.0) rmPhase -= 1.0;
                const float m = 1.0f + (static_cast<float>(std::sin(2.0 * dsp::kPi * rmPhase)) * 1.3f - 1.0f) * rmMix;
                l *= m;
                r *= m;
            }

            // --- pompage sidechain, calé sur les temps du séquenceur
            pumpPh += 1.0 / (4.0 * sps);
            if (pumpPh >= 1.0) pumpPh -= 1.0;
            pumpMix = approach(pumpMix, pumpT, smooth);
            if (pumpMix > 0) {
                const double x = std::min(1.0, pumpPh / 0.6);
                const float target = 1.0f - amtS[SC_FX_PUMP] * static_cast<float>(1.0 - x * x * (3.0 - 2.0 * x));
                pumpG += (target - pumpG) * pumpCoef;
                const float g = 1.0f + (pumpG - 1.0f) * pumpMix;
                l *= g;
                r *= g;
            } else {
                pumpG = 1.0f;
            }

            // --- pitch dive
            shiftDive.write(l, r);
            diveMix = approach(diveMix, diveOn ? 1.0f : 0.0f, smooth);
            if (diveMix > 0) {
                float dl, dr;
                shiftDive.process(dl, dr);
                l += (dl - l) * diveMix;
                r += (dr - r) * diveMix;
            }
            shiftDive.advance();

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
                const float dl = dcDistL.process(distL.process(l * distDrive)) * distOut;
                const float dr = dcDistR.process(distR.process(r * distDrive)) * distOut;
                l = l + (dl - l) * distMix;
                r = r + (dr - r) * distMix;
            } else {
                distL.process(l * distDrive);
                distR.process(r * distDrive);
            }

            // --- bitcrush (8 bits, ~11 kHz)
            crushMix = approach(crushMix, crushT, smooth);
            if (crushMix > 0) {
                crushCount += 1.0f;
                if (crushCount >= crushStep) {
                    crushCount -= crushStep;
                    crushHoldL = std::round(l * crushLevels) / crushLevels;
                    crushHoldR = std::round(r * crushLevels) / crushLevels;
                }
                l = l + (crushHoldL - l) * crushMix;
                r = r + (crushHoldR - r) * crushMix;
            }

            processMoreFx(l, r, wowT, wowDepth, rollT, glT, glChaos, frzT, frzGrain, rsT, rsDur, sps);

            // --- garde de volume : sous fx, jamais plus fort que le pattern sans fx
            {
                guardWet += (0.5f * (l * l + r * r) - guardWet) * kEnv;
                const float amt = std::max({throwMix, bufMix, tsMix, hsMix, rmMix, pumpMix, diveMix, pitchMix, lpMix, hpMix,
                                            distMix, crushMix, dtMix, wowMix, rollMix, glMix, frzMix, rsMix, voiceFx ? 1.0f : 0.0f});
                guardWetL += (0.5f * (l * l + r * r) - guardWetL) * guardLongK;
                // court terme (150 ms) contre le niveau tenu du mix sec, et long terme (0,8 s) contre sa moyenne
                float want = guardWet > guardRef && guardWet > 1e-9f ? std::sqrt(guardRef / guardWet) : 1.0f;
                // (sauf fx qui rejouent un bout du master : même niveau, juste plus souvent)
                if (bufMix < 0.5f && guardWetL > guardDryL && guardWetL > 1e-9f) want = std::min(want, std::sqrt(guardDryL / guardWetL));
                want = std::max(0.25f, want);
                guardG += (want - guardG) * (want < guardG ? guardAttK : guardRelK);
                const float g = 1.0f + (std::min(1.0f, guardG) - 1.0f) * std::min(1.0f, amt);
                l *= g;
                r *= g;
            }

            // --- master : anti-DC, clipper, métronome
            l = dcL.process(l);
            r = dcR.process(r);
            clipper.process(l, r);
            {
                const uint32_t w = visWrite.load(std::memory_order_relaxed);
                visRing[w & (kVisRing - 1)].store(0.5f * (l + r), std::memory_order_relaxed);
                visWrite.store(w + 1, std::memory_order_release);
            }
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
        sampleClock += static_cast<uint64_t>(frames);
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

}  // extern "C"
template <typename T>
static void retire(SamplerCore *core, T *buf) {
    if (!buf) return;
    if (core->retiredCount >= kRetired) sc_collect_garbage(core);
    if (core->retiredCount >= kRetired) return;  // fuite plutôt qu'un crash
    core->retired[core->retiredCount++] = {buf, [](void *p) { delete static_cast<T *>(p); },
                                           core->renderCount.load(std::memory_order_acquire)};
}
extern "C" {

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
        if (now >= r.stamp + 2) r.del(r.buf);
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

void sc_arp_set(SamplerCore *core, int mode, float rateSteps) {
    if (!core) return;
    core->arpMode.store(std::max(0, std::min(3, mode)));
    if (std::isfinite(rateSteps)) core->arpRate.store(clampf(rateSteps, 0.25f, 4.0f));
    if (mode <= 0)
        for (auto &k : core->arpKeys) k.on.store(0);
}

void sc_arp_key(SamplerCore *core, int key, int on, int pad, float velocity, float semitones, int slice) {
    if (!core || key < 0 || key >= 16) return;
    auto &k = core->arpKeys[key];
    if (on) {
        if (pad < 0 || pad >= SC_NUM_PADS) return;
        // une autre piste choisie : on repart de zéro
        if (core->arpPad.load() != pad)
            for (auto &o : core->arpKeys) o.on.store(0);
        core->arpPad.store(pad);
        k.semis.store(std::isfinite(semitones) ? semitones : 0.0f);
        k.slice.store(slice);
        k.vel.store(clampf(std::isfinite(velocity) ? velocity : 1.0f, 0.0f, 1.0f));
        k.on.store(1, std::memory_order_release);
    } else {
        k.on.store(0, std::memory_order_release);
    }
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

void sc_set_pattern_mute(SamplerCore *core, int pattern, int pad, int muted) {
    if (core && pad >= 0 && pad < SC_NUM_PADS && pattern >= 0 && pattern < SC_NUM_PATTERNS)
        core->patMute[pattern * SC_NUM_PADS + pad].store(muted ? 1 : 0);
}

int sc_get_pattern_mute(SamplerCore *core, int pattern, int pad) {
    if (!core || pad < 0 || pad >= SC_NUM_PADS || pattern < 0 || pattern >= SC_NUM_PATTERNS) return 0;
    return core->patMute[pattern * SC_NUM_PADS + pad].load();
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

void sc_set_pad_slice_ends(SamplerCore *core, int pad, const float *ends, int count) {
    if (!core || pad < 0 || pad >= SC_NUM_PADS) return;
    for (int i = 0; i < SC_MAX_SLICES; ++i)
        core->sliceEnd[pad][i].store((ends && i < count && std::isfinite(ends[i])) ? clampf(ends[i], 0.0f, 1.0f) : 0.0f);
}

// Rend une note de basse (note de base, vélocité pleine, tempo courant) pour le fx reverse.
static void renderBassReverse(SamplerCore *core, int pad) {
    float full[SC_B_COUNT];
    for (int i = 0; i < SC_B_COUNT; ++i) full[i] = core->bassParams[pad][i].load(std::memory_order_relaxed);
    const float bpm = core->bpm.load(std::memory_order_relaxed);
    const float stepSec = 60.0f / std::max(20.0f, bpm) / 4.0f;
    dsp::BassVoiceDSP v;
    v.start(full, core->sr, 0.0f, 1.0f, stepSec, 1);
    const int maxFrames = static_cast<int>(core->sr * 4.0f);
    auto *buf = new SampleBuffer();
    buf->left.reserve(maxFrames);
    while (static_cast<int>(buf->left.size()) < maxFrames) {
        const float x = v.process();
        if (v.done) break;
        buf->left.push_back(x);
    }
    // queue silencieuse retirée : à l'envers, le son démarre tout de suite
    while (!buf->left.empty() && std::fabs(buf->left.back()) < 1e-4f) buf->left.pop_back();
    buf->frames = static_cast<int>(buf->left.size());
    buf->right = buf->left;
    core->bassRevBpm[pad] = bpm;
    retire(core, core->bassRevBuf[pad].exchange(buf, std::memory_order_acq_rel));
}

void sc_set_pad_bass(SamplerCore *core, int pad, const float *params, int count) {
    if (!core || pad < 0 || pad >= SC_NUM_PADS) return;
    if (!params) {
        core->padBass[pad].store(0);
        retire(core, core->bassRevBuf[pad].exchange(nullptr, std::memory_order_acq_rel));
        return;
    }
    float full[SC_B_COUNT] = {};
    dsp::bassDefaultsV2(full);
    count = std::min(count, static_cast<int>(SC_B_COUNT));
    for (int i = 0; i < count; ++i)
        if (std::isfinite(params[i])) full[i] = params[i];
    for (int i = 0; i < SC_B_COUNT; ++i) core->bassParams[pad][i].store(full[i], std::memory_order_relaxed);
    core->bassVer[pad].fetch_add(1, std::memory_order_release);
    renderBassReverse(core, pad);
    core->padBass[pad].store(1);
}

int sc_render_bass(const float *params, int count, double sampleRate, float semitones, float *out, int maxFrames) {
    if (!params || !out || maxFrames <= 0 || count < SC_B_LEVEL + 1) return 0;
    float full[SC_B_COUNT] = {};
    dsp::bassDefaultsV2(full);
    for (int i = 0; i < std::min(count, static_cast<int>(SC_B_COUNT)); ++i) full[i] = params[i];
    dsp::BassVoiceDSP v;
    v.start(full, static_cast<float>(sampleRate), semitones, 1.0f);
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

int sc_read_vis_audio(SamplerCore *core, float *out, int n) {
    if (!core || !out || n <= 0) return 0;
    n = std::min(n, SamplerCore::kVisRing);
    const uint32_t w = core->visWrite.load(std::memory_order_acquire);
    for (int i = 0; i < n; ++i)
        out[i] = core->visRing[(w - static_cast<uint32_t>(n) + static_cast<uint32_t>(i)) & (SamplerCore::kVisRing - 1)]
                     .load(std::memory_order_relaxed);
    return n;
}

void sc_get_vis_hits(SamplerCore *core, unsigned int *out) {
    if (!out) return;
    for (int i = 0; i < SC_VIS_NUM_HITS; ++i) out[i] = core ? core->visHits[i].load(std::memory_order_relaxed) : 0;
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
    if (!core || !std::isfinite(bpm)) return;
    core->bpm.store(clampf(bpm, 20.0f, 400.0f));
    // notes de basse calées en pas (gate) : le rendu du fx reverse suit le tempo
    for (int p = 0; p < SC_NUM_PADS; ++p)
        if (core->padBass[p].load() && core->bassParams[p][SC_B_GATE].load(std::memory_order_relaxed) > 0 &&
            std::fabs(core->bassRevBpm[p] - core->bpm.load()) > 0.05f)
            renderBassReverse(core, p);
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

int sc_get_chain_index(SamplerCore *core) {
    if (!core) return -1;
    const int len = core->chainLen.load();
    return len > 0 ? core->chainPos.load(std::memory_order_relaxed) % len : -1;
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
    if (q == 0) {  // pas éteint : l'accord et les durées partent avec
        for (int c = 0; c < SamplerCore::kChord; ++c) core->stepChord[idx * SamplerCore::kChord + c].store(SamplerCore::kNoNote);
        for (int c = 0; c <= SamplerCore::kChord; ++c) core->stepLen[idx * (SamplerCore::kChord + 1) + c].store(0);
    }
}

void sc_set_step_notes(SamplerCore *core, int pattern, int pad, int step, const int *notes, const int *lens, int count,
                       float velocity) {
    if (!core || !validStep(pattern, pad, step)) return;
    const int idx = SamplerCore::stepIndex(pattern, pad, step);
    const int K = SamplerCore::kChord;
    count = notes ? std::max(0, std::min(count, K + 1)) : 0;
    if (count == 0) {
        sc_set_step(core, pattern, pad, step, 0, 0);
        return;
    }
    const float v = std::isfinite(velocity) ? clampf(velocity, 0.0f, 1.0f) : 1.0f;
    core->stepNote[idx].store(static_cast<int8_t>(std::max(-48, std::min(48, notes[0]))));
    for (int c = 0; c < K; ++c)
        core->stepChord[idx * K + c].store(c + 1 < count ? static_cast<int8_t>(std::max(-48, std::min(48, notes[c + 1])))
                                                         : SamplerCore::kNoNote);
    for (int c = 0; c <= K; ++c)
        core->stepLen[idx * (K + 1) + c].store(lens && c < count ? static_cast<uint8_t>(std::max(0, std::min(64, lens[c]))) : 0);
    core->stepVel[idx].store(static_cast<uint8_t>(std::max(1.0f, v * 255.0f)));
}

int sc_get_step_notes(SamplerCore *core, int pattern, int pad, int step, int *notes, int *lens, int maxNotes) {
    if (!core || !validStep(pattern, pad, step) || !notes || maxNotes <= 0) return 0;
    const int idx = SamplerCore::stepIndex(pattern, pad, step);
    if (core->stepVel[idx].load() == 0) return 0;
    const int K = SamplerCore::kChord;
    int n = 0;
    notes[n] = core->stepNote[idx].load();
    if (lens) lens[n] = core->stepLen[idx * (K + 1)].load();
    ++n;
    for (int c = 0; c < K && n < maxNotes; ++c) {
        const int8_t x = core->stepChord[idx * K + c].load();
        if (x == SamplerCore::kNoNote) continue;
        notes[n] = x;
        if (lens) lens[n] = core->stepLen[idx * (K + 1) + 1 + c].load();
        ++n;
    }
    return n;
}

int sc_get_step_chord(SamplerCore *core, int pattern, int pad, int step, int *notes, int maxNotes) {
    if (!core || !validStep(pattern, pad, step) || !notes) return 0;
    const int idx = SamplerCore::stepIndex(pattern, pad, step);
    int n = 0;
    for (int c = 0; c < SamplerCore::kChord && n < maxNotes; ++c) {
        const int8_t v = core->stepChord[idx * SamplerCore::kChord + c].load();
        if (v != SamplerCore::kNoNote) notes[n++] = v;
    }
    return n;
}

void sc_set_step_chord(SamplerCore *core, int pattern, int pad, int step, const int *notes, int count) {
    if (!core || !validStep(pattern, pad, step)) return;
    const int idx = SamplerCore::stepIndex(pattern, pad, step);
    for (int c = 0; c < SamplerCore::kChord; ++c) {
        const bool has = notes && c < count;
        core->stepChord[idx * SamplerCore::kChord + c].store(
            has ? static_cast<int8_t>(std::max(-48, std::min(48, notes[c]))) : SamplerCore::kNoNote);
    }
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
            for (int c = 0; c < SamplerCore::kChord; ++c) core->stepChord[idx * SamplerCore::kChord + c].store(SamplerCore::kNoNote);
            for (int c = 0; c <= SamplerCore::kChord; ++c) core->stepLen[idx * (SamplerCore::kChord + 1) + c].store(0);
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
            for (int c = 0; c < SamplerCore::kChord; ++c)
                core->stepChord[b * SamplerCore::kChord + c].store(core->stepChord[a * SamplerCore::kChord + c].load());
            for (int c = 0; c <= SamplerCore::kChord; ++c)
                core->stepLen[b * (SamplerCore::kChord + 1) + c].store(core->stepLen[a * (SamplerCore::kChord + 1) + c].load());
        }
    for (int pad = 0; pad < SC_NUM_PADS; ++pad)
        core->trackLength[to * SC_NUM_PADS + pad].store(core->trackLength[from * SC_NUM_PADS + pad].load());
    for (int s = 0; s < SC_MAX_STEPS; ++s)
        core->fxAuto[to * SC_MAX_STEPS + s].store(core->fxAuto[from * SC_MAX_STEPS + s].load());
    const int per = SC_MAX_STEPS * SC_NUM_FX * SC_FX_SUBSTEPS;
    for (int i = 0; i < per; ++i) core->fxAutoAmt[to * per + i].store(core->fxAutoAmt[from * per + i].load());
    core->patternLength[to].store(core->patternLength[from].load());
    for (int pad = 0; pad < SC_NUM_PADS; ++pad)
        core->patMute[to * SC_NUM_PADS + pad].store(core->patMute[from * SC_NUM_PADS + pad].load());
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
    const int per = SC_MAX_STEPS * SC_NUM_FX * SC_FX_SUBSTEPS;
    for (int i = 0; i < per; ++i) core->fxAutoAmt[pattern * per + i].store(0);
}

int sc_get_fx_automation(SamplerCore *core, int pattern, int step) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS || step < 0 || step >= SC_MAX_STEPS) return 0;
    return core->fxAuto[pattern * SC_MAX_STEPS + step].load();
}

void sc_set_fx_automation(SamplerCore *core, int pattern, int step, int mask) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS || step < 0 || step >= SC_MAX_STEPS) return;
    core->fxAuto[pattern * SC_MAX_STEPS + step].store(static_cast<uint32_t>(mask) & ((1u << SC_NUM_FX) - 1));
}

void sc_set_fx_amount(SamplerCore *core, int fx, float amount) {
    if (core && fx >= 0 && fx < SC_NUM_FX && std::isfinite(amount)) core->fxAmt[fx].store(clampf(amount, 0.0f, 1.0f));
}

float sc_fx_default_amount(int fx) { return SamplerCore::defaultAmount(fx); }

float sc_get_fx_auto_amount(SamplerCore *core, int pattern, int step, int fx) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS || step < 0 || step >= SC_MAX_STEPS || fx < 0 || fx >= SC_NUM_FX) return -1;
    const uint8_t u = core->fxAutoAmt[SamplerCore::amtIndex(pattern, step, fx, 0)].load();
    return u == 0 ? -1.0f : (u - 1) / 254.0f;
}

float sc_get_fx_auto_amount_sub(SamplerCore *core, int pattern, int step, int fx, int sub) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS || step < 0 || step >= SC_MAX_STEPS || fx < 0 ||
        fx >= SC_NUM_FX || sub < 0 || sub >= SC_FX_SUBSTEPS) return -1;
    const uint8_t u = core->fxAutoAmt[SamplerCore::amtIndex(pattern, step, fx, sub)].load();
    return u == 0 ? -1.0f : (u - 1) / 254.0f;
}

void sc_set_fx_auto_amount_sub(SamplerCore *core, int pattern, int step, int fx, int sub, float amount) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS || step < 0 || step >= SC_MAX_STEPS || fx < 0 ||
        fx >= SC_NUM_FX || sub < 0 || sub >= SC_FX_SUBSTEPS) return;
    core->fxAutoAmt[SamplerCore::amtIndex(pattern, step, fx, sub)].store(
        amount < 0 || !std::isfinite(amount) ? 0 : SamplerCore::encAmt(amount));
}

void sc_set_fx_auto_amount(SamplerCore *core, int pattern, int step, int fx, float amount) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS || step < 0 || step >= SC_MAX_STEPS || fx < 0 || fx >= SC_NUM_FX) return;
    const uint8_t u = amount < 0 || !std::isfinite(amount) ? 0 : SamplerCore::encAmt(amount);
    for (int k = 0; k < SC_FX_SUBSTEPS; ++k) core->fxAutoAmt[SamplerCore::amtIndex(pattern, step, fx, k)].store(u);
}

int sc_get_fx_len(SamplerCore *core, int pattern) {
    if (!core || pattern < 0 || pattern >= SC_NUM_PATTERNS) return 16;
    return core->fxLen(pattern);
}

int sc_get_fx_step(SamplerCore *core) {
    if (!core || !core->playing.load(std::memory_order_relaxed)) return -1;
    return core->fxStepShown.load(std::memory_order_relaxed);
}

int sc_get_active_fx(SamplerCore *core) {
    if (!core) return 0;
    int m = core->noFx.load(std::memory_order_relaxed) ? 0 : core->autoMaskShown.load(std::memory_order_relaxed);
    for (int f = 0; f < SC_NUM_FX; ++f)
        if (core->fxOn[f].load(std::memory_order_relaxed)) m |= 1 << f;
    return m;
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

// Détection des attaques pour la découpe des pads batterie.
// 1) flux spectral (STFT 1024 points, pas de 128) sur un spectre compressé en log, avec un filtre max en
//    fréquence (« superflux ») pour ignorer le vibrato et les sons tenus ;
// 2) seuil adaptatif (médiane locale + marge réglée par la sensibilité) et pics locaux ;
// 3) on garde les attaques les plus fortes réparties sur tout le sample (pas seulement les premières) ;
// 4) chaque coupe est recalée au début réel de l'attaque, juste avant le transitoire.
namespace {
void fftRadix2(std::vector<float> &re, std::vector<float> &im) {
    const int n = static_cast<int>(re.size());
    for (int i = 1, j = 0; i < n; ++i) {
        int bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) {
            std::swap(re[i], re[j]);
            std::swap(im[i], im[j]);
        }
    }
    for (int len = 2; len <= n; len <<= 1) {
        const double ang = -2.0 * 3.14159265358979323846 / len;
        const float wr = static_cast<float>(std::cos(ang)), wi = static_cast<float>(std::sin(ang));
        for (int i = 0; i < n; i += len) {
            float cr = 1, ci = 0;
            for (int k = 0; k < len / 2; ++k) {
                const int a = i + k, b = i + k + len / 2;
                const float tr = re[b] * cr - im[b] * ci, ti = re[b] * ci + im[b] * cr;
                re[b] = re[a] - tr;
                im[b] = im[a] - ti;
                re[a] += tr;
                im[a] += ti;
                const float nr = cr * wr - ci * wi;
                ci = cr * wi + ci * wr;
                cr = nr;
            }
        }
    }
}
}  // namespace

namespace {
// Début réel d'une attaque entre lo et hi : point où le niveau qui suit (4 ms) dépasse le plus
// le niveau qui précède (8 ms). Mesuré sur l'amplitude (coups graves : kick, basse) et sur la
// dérivée (coups aigus : charley, clap) ; on garde la mesure qui monte le plus.
// Renvoie la position (frames) et la montée en log (score), ou -1 si rien.
struct Attack { int pos; float score; float level; };
Attack findAttack(const float *x, int frames, double sr, int lo, int hi) {
    const int B = std::max(4, static_cast<int>(0.00025 * sr));  // blocs de 0,25 ms
    const int nb = 32, na = 16;                                  // 8 ms avant, 4 ms après
    lo = std::max(1, lo);
    hi = std::min(frames - 1, hi);
    Attack best{-1, 0.0f, 0.0f};
    if (hi - lo < 2 * B) return best;
    const int b0 = (lo - nb * B) / B, b1 = (hi + na * B) / B + 1;
    std::vector<float> A(b1 - b0 + 1, 0.0f), D(b1 - b0 + 1, 0.0f);
    for (int j = b0; j <= b1; ++j)
        for (int i = j * B; i < (j + 1) * B; ++i) {
            if (i < 1 || i >= frames) continue;
            A[j - b0] = std::max(A[j - b0], std::fabs(x[i]));
            D[j - b0] = std::max(D[j - b0], std::fabs(x[i] - x[i - 1]));
        }
    auto mx = [&](const std::vector<float> &v, int a, int b) {  // max des blocs [a, b)
        float m = 0;
        for (int j = std::max(b0, a); j < std::min(b1 + 1, b); ++j) m = std::max(m, v[j - b0]);
        return m;
    };
    float floorA = 1e-4f, floorD = 1e-5f;
    for (int j = lo / B; j <= hi / B; ++j) {
        const float aAfter = mx(A, j, j + na), aBefore = mx(A, j - nb, j);
        const float dAfter = mx(D, j, j + na), dBefore = mx(D, j - nb, j);
        const float sa = std::log((aAfter + floorA) / (aBefore + floorA));
        const float sd = std::log((dAfter + floorD) / (dBefore + floorD));
        const float sc = std::max(sa, sd);
        if (sc > best.score) best = {j * B, sc, aAfter};
    }
    if (best.pos < 0) return best;
    // la montée est maximale tant que l'attaque est dans la fenêtre « après » : on avance jusqu'au
    // premier sample qui dépasse nettement le niveau d'avant (20 % du chemin vers le niveau d'après)
    const int j = best.pos / B;
    const float aB = mx(A, j - nb, j), aA = mx(A, j, j + na);
    const float dB = mx(D, j - nb, j), dA = mx(D, j, j + na);
    const bool byAmp = std::log((aA + floorA) / (aB + floorA)) >= std::log((dA + floorD) / (dB + floorD));
    const float thr = byAmp ? aB + 0.2f * (aA - aB) : dB + 0.2f * (dA - dB);
    for (int i = std::max(1, best.pos); i < std::min(frames, best.pos + na * B); ++i) {
        const float v = byAmp ? std::fabs(x[i]) : std::fabs(x[i] - x[i - 1]);
        if (v > thr) {
            best.pos = i;
            break;
        }
    }
    return best;
}

int snapZero(const float *x, int frames, int pos, int radius) {
    int bestZ = pos;
    float bestA = 1e9f;
    for (int i = std::max(0, pos - radius); i <= std::min(frames - 1, pos + radius); ++i)
        if (std::fabs(x[i]) < bestA) { bestA = std::fabs(x[i]); bestZ = i; }
    return bestZ;
}
}  // namespace

int sc_detect_onsets(const float *mono, int frames, double sampleRate, int *out, int maxOut, float sensitivity) {
    if (!mono || !out || maxOut <= 0 || frames <= 0) return 0;
    out[0] = 0;
    const int N = 1024, hop = 128, bins = N / 2;
    const int nFrames = frames / hop;
    if (nFrames < 8 || maxOut < 2) return 1;
    const float s = clampf(sensitivity, 0.0f, 1.0f);

    // 1. flux spectral
    std::vector<float> win(N);
    for (int i = 0; i < N; ++i) win[i] = 0.5f - 0.5f * std::cos(2.0f * dsp::kPi * i / N);
    std::vector<float> re(N), im(N), prev(bins, 0.0f), cur(bins), prevMax(bins);
    std::vector<float> flux(nFrames, 0.0f);
    for (int f = 0; f < nFrames; ++f) {
        const int c = f * hop;  // trame centrée sur c
        for (int i = 0; i < N; ++i) {
            const int k = c - N / 2 + i;
            re[i] = (k >= 0 && k < frames) ? mono[k] * win[i] : 0.0f;
            im[i] = 0;
        }
        fftRadix2(re, im);
        for (int k = 0; k < bins; ++k) cur[k] = std::log1p(100.0f * std::sqrt(re[k] * re[k] + im[k] * im[k]));
        for (int k = 0; k < bins; ++k)
            prevMax[k] = std::max(prev[std::max(0, k - 1)], std::max(prev[k], prev[std::min(bins - 1, k + 1)]));
        if (f > 0) {
            double sum = 0;
            for (int k = 1; k < bins; ++k) {
                const float d = cur[k] - prevMax[k];
                if (d > 0) sum += d;
            }
            flux[f] = static_cast<float>(sum);
        }
        std::swap(prev, cur);
    }

    // 2. seuil adaptatif et pics
    std::vector<float> sorted(flux);
    std::sort(sorted.begin(), sorted.end());
    const float p95 = std::max(1e-6f, sorted[static_cast<size_t>(sorted.size() * 0.95)]);
    const float delta = (0.30f - 0.25f * s) * p95;  // sensibilité haute = seuil bas
    const int medHalf = std::max(2, static_cast<int>(0.05 * sampleRate / hop));
    const int peakHalf = std::max(1, static_cast<int>(0.012 * sampleRate / hop));
    struct Cand { int frame; float strength; };
    std::vector<Cand> cands;
    std::vector<float> window;
    for (int f = 1; f < nFrames; ++f) {
        bool isMax = true;
        for (int g = std::max(0, f - peakHalf); g <= std::min(nFrames - 1, f + peakHalf) && isMax; ++g)
            if (flux[g] > flux[f] || (flux[g] == flux[f] && g < f)) isMax = false;
        if (!isMax) continue;
        window.clear();
        for (int g = std::max(0, f - medHalf); g <= std::min(nFrames - 1, f + medHalf); ++g) window.push_back(flux[g]);
        std::nth_element(window.begin(), window.begin() + window.size() / 2, window.end());
        const float thr = window[window.size() / 2] + delta;
        if (flux[f] > thr) cands.push_back({f, flux[f] - thr});
    }

    // 3. les plus fortes d'abord, espacées d'au moins 45 ms, puis remises dans l'ordre
    // seuil absolu : un coup doit dépasser -26 dB du pic du sample
    float globalPeak = 0;
    for (int i = 0; i < frames; ++i) globalPeak = std::max(globalPeak, std::fabs(mono[i]));
    const float gate = globalPeak * (0.05f - 0.03f * s);
    // les coups forts passent en premier : force du flux × niveau du coup
    // niveau ajouté par le coup : crête après l'attaque moins crête juste avant (les sons tenus ne comptent pas)
    for (Cand &cd : cands) {
        const int c0 = cd.frame * hop;
        float after = 0, before = 0;
        for (int i = std::max(0, c0 - 2 * hop); i <= std::min(frames - 1, c0 + N / 2 + hop); ++i)
            after = std::max(after, std::fabs(mono[i]));
        for (int i = std::max(0, c0 - 2 * hop - static_cast<int>(0.03 * sampleRate)); i < std::max(0, c0 - 2 * hop); ++i)
            before = std::max(before, std::fabs(mono[i]));
        const float rise = std::max(0.02f * globalPeak, after - before);
        cd.strength = std::sqrt(cd.strength / p95) * (rise / std::max(1e-6f, globalPeak));
    }
    std::sort(cands.begin(), cands.end(), [](const Cand &a, const Cand &b) { return a.strength > b.strength; });
    const int minGap = static_cast<int>(0.045 * sampleRate);
    std::vector<int> chosen;
    for (const Cand &cd : cands) {
        if (static_cast<int>(chosen.size()) >= maxOut - 1) break;
        // 4. recalage au début réel de l'attaque : la trame centrée sur « center » voit le transitoire
        //    entrer par sa droite, on le cherche entre center - 2 pas et center + N/2 + 1 pas
        const int center = cd.frame * hop;
        const Attack at = findAttack(mono, frames, sampleRate, center - 2 * hop - static_cast<int>(0.005 * sampleRate),
                                     center + N / 2 + hop);
        if (at.pos < 0) continue;
        const float peakVal = at.level;
        int pos = std::max(0, at.pos - static_cast<int>(0.0003 * sampleRate));  // 0,3 ms de marge
        pos = snapZero(mono, frames, pos, static_cast<int>(0.0003 * sampleRate));
        if (peakVal < gate) continue;                         // trop faible : clic, fin de son, bruit
        if (pos < static_cast<int>(0.01 * sampleRate)) continue;  // se confond avec le début du sample
        bool far = true;
        for (int c : chosen)
            if (std::abs(c - pos) < minGap) { far = false; break; }
        if (far) chosen.push_back(pos);
    }
    std::sort(chosen.begin(), chosen.end());
    int count = 1;
    for (int c : chosen) out[count++] = c;
    return count;
}


// Découpe calée sur les temps : estime le tempo et la phase du sample à partir de l'énergie des attaques,
// pose une grille (temps, croches ou doubles selon la longueur, au plus maxOut slices), puis recale chaque
// point de grille sur l'attaque réelle la plus proche (sinon la coupe reste pile sur la grille).
int sc_detect_beat_slices(const float *mono, int frames, double sampleRate, float bpmHint, int *out, int maxOut,
                          float *bpmOut) {
    if (bpmOut) *bpmOut = 0;
    if (!mono || !out || maxOut <= 0 || frames <= 0) return 0;
    out[0] = 0;
    const int N = 1024, hop = 128, bins = N / 2;
    const int nFrames = frames / hop;
    const double fr = sampleRate / hop;  // trames d'analyse par seconde
    const double L = static_cast<double>(frames) / sampleRate;
    if (nFrames < 16 || maxOut < 2 || L < 0.25) return 1;

    // 1. énergie des attaques (même flux spectral que la détection d'attaques)
    std::vector<float> win(N);
    for (int i = 0; i < N; ++i) win[i] = 0.5f - 0.5f * std::cos(2.0f * dsp::kPi * i / N);
    std::vector<float> re(N), im(N), prev(bins, 0.0f), cur(bins);
    std::vector<float> flux(nFrames, 0.0f);
    for (int f = 0; f < nFrames; ++f) {
        const int c = f * hop;
        for (int i = 0; i < N; ++i) {
            const int k = c - N / 2 + i;
            re[i] = (k >= 0 && k < frames) ? mono[k] * win[i] : 0.0f;
            im[i] = 0;
        }
        fftRadix2(re, im);
        for (int k = 0; k < bins; ++k) cur[k] = std::log1p(100.0f * std::sqrt(re[k] * re[k] + im[k] * im[k]));
        if (f > 0) {
            double sum = 0;
            for (int k = 1; k < bins; ++k) {
                const float pm = std::max(prev[std::max(0, k - 1)], std::max(prev[k], prev[std::min(bins - 1, k + 1)]));
                const float d = cur[k] - pm;
                if (d > 0) sum += d;
            }
            flux[f] = static_cast<float>(sum);
        }
        std::swap(prev, cur);
    }
    // moyenne locale retirée : on ne garde que ce qui dépasse
    std::vector<float> on(nFrames, 0.0f);
    {
        const int h = std::max(2, static_cast<int>(0.1 * fr));
        double acc = 0;
        int cnt = 0, a = 0, b = -1;
        for (int f = 0; f < nFrames; ++f) {
            while (b < std::min(nFrames - 1, f + h)) acc += flux[++b], ++cnt;
            while (a < f - h) acc -= flux[a++], --cnt;
            on[f] = std::max(0.0f, flux[f] - static_cast<float>(acc / std::max(1, cnt)));
        }
        float mx = 0;
        for (float x : on) mx = std::max(mx, x);
        if (mx <= 0) return 1;
        for (float &x : on) x /= mx;
    }
    // l'attaque est vue un peu avant son vrai début par la trame centrée : on lit l'énergie avec ±1 trame de tolérance
    auto onAt = [&](double t) {  // t en secondes
        const double x = t * fr;
        const int i = static_cast<int>(std::floor(x));
        float m = 0;
        for (int k = i - 1; k <= i + 2; ++k)
            if (k >= 0 && k < nFrames) m = std::max(m, on[k]);
        return m;
    };

    // 2. tempo et phase : peigne de temps + demi-temps, plus un bonus si le sample fait un nombre rond de temps
    double bestScore = -1, bestPeriod = 0.5, bestPhase = 0;
    auto evalPeriod = [&](double period, double prior) {
        const int nPh = std::max(1, static_cast<int>(period * fr));
        for (int ph = 0; ph < nPh; ++ph) {
            const double phase = ph / fr;
            double sum = 0, sub = 0;
            int n = 0;
            for (double t = phase; t < L - 0.01; t += period, ++n) {
                sum += onAt(t);
                if (t + period / 2 < L) sub += onAt(t + period / 2);
            }
            if (n < 2) continue;
            double score = (sum + 0.5 * sub) / n * prior;
            if (phase < 0.015 || period - phase < 0.015) score *= 1.05;  // le sample commence souvent sur un temps
            if (score > bestScore) { bestScore = score; bestPeriod = period; bestPhase = phase; }
        }
    };
    auto hintPrior = [&](double bpm) {
        if (bpmHint <= 0) return 1.0;
        double d = std::log2(bpm / bpmHint);
        d -= std::round(d);  // à l'octave près
        return 1.0 + 0.08 * std::exp(-(d * d) / (2 * 0.015 * 0.015));
    };
    for (double bpm = 70; bpm <= 200; bpm += 0.5) evalPeriod(60.0 / bpm, hintPrior(bpm));
    // nombre rond de temps sur toute la longueur (boucle découpée à la mesure)
    for (int nb : {2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64}) {
        const double bpm = 60.0 * nb / L;
        if (bpm >= 70 && bpm <= 200) evalPeriod(L / nb, 1.06 * hintPrior(bpm));
    }
    // affinage autour du meilleur
    {
        const double p0 = bestPeriod;
        for (double d = -0.01; d <= 0.01; d += 0.0005) evalPeriod(p0 * (1 + d), hintPrior(60.0 / (p0 * (1 + d))));
    }
    double bpm = 60.0 / bestPeriod;
    // tempo affiché : à l'octave la plus proche du tempo du projet, sinon entre 90 et 180
    if (bpmHint > 0) {
        while (bpm * 1.4142 < bpmHint) bpm *= 2;
        while (bpm / 1.4142 > bpmHint) bpm /= 2;
    } else {
        while (bpm < 90) bpm *= 2;
        while (bpm > 180) bpm /= 2;
    }
    if (bpmOut) *bpmOut = static_cast<float>(bpm);

    // 3. grille : on divise le temps par 2 tant que ça tient dans maxOut slices
    double step = bestPeriod;
    while (step * 2 <= L && (L - bestPhase) / step > maxOut) step *= 2;
    while ((L - bestPhase) / (step / 2) <= maxOut + 0.01 && step / 2 > 0.05) step /= 2;
    std::vector<double> grid;
    double first = std::fmod(bestPhase, step);
    if (first > step - 0.012) first -= step;  // une coupe à quelques ms avant 0 = le début
    for (double t = first; t < L - 0.03; t += step) grid.push_back(std::max(0.0, t));

    // 4. chaque point de grille est recalé sur une vraie attaque proche (montée d'au moins ~8 dB),
    //    sinon la coupe reste sur la grille
    float globalPeak = 0;
    for (int i = 0; i < frames; ++i) globalPeak = std::max(globalPeak, std::fabs(mono[i]));
    const int zr = static_cast<int>(0.0003 * sampleRate);
    const int tol = static_cast<int>(std::min(0.025, step * 0.2) * sampleRate);
    std::vector<int> hitPos(grid.size(), -1);
    for (size_t k = 0; k < grid.size(); ++k) {
        const int g = static_cast<int>(grid[k] * sampleRate);
        const Attack at = findAttack(mono, frames, sampleRate, g - tol, g + tol);
        if (at.pos >= 0 && at.score > 0.9f && at.level > 0.03f * globalPeak) hitPos[k] = at.pos;
    }
    // la grille est recalée sur les attaques trouvées (droite des moindres carrés) : les points sans
    // attaque tombent ainsi pile dans le temps, même si l'estimation du tempo était un peu décalée
    {
        double si = 0, sp = 0, sii = 0, sip = 0;
        int n = 0;
        for (size_t k = 0; k < grid.size(); ++k)
            if (hitPos[k] >= 0) {
                si += k; sp += hitPos[k]; sii += double(k) * k; sip += double(k) * hitPos[k]; ++n;
            }
        const double den = n * sii - si * si;
        const double stepF = step * sampleRate;
        if (n >= 3 && den > 0) {
            const double b = (n * sip - si * sp) / den;
            if (std::fabs(b / stepF - 1.0) < 0.02) {  // pente plausible : on prend la droite
                const double a = (sp - b * si) / n;
                for (size_t k = 0; k < grid.size(); ++k) grid[k] = (a + b * k) / sampleRate;
            }
        } else if (n > 0) {
            double off = 0;
            for (size_t k = 0; k < grid.size(); ++k)
                if (hitPos[k] >= 0) off += hitPos[k] - grid[k] * sampleRate;
            off /= n;
            for (double &t : grid) t += off / sampleRate;
        }
    }
    std::vector<int> cuts;
    for (size_t k = 0; k < grid.size(); ++k) {
        const int g = std::max(0, static_cast<int>(std::lround(grid[k] * sampleRate)));
        int pos = hitPos[k] >= 0 ? snapZero(mono, frames, std::max(0, hitPos[k] - zr), zr)
                                 : snapZero(mono, frames, std::min(frames - 1, g), zr);
        if (pos < static_cast<int>(0.012 * sampleRate)) pos = 0;
        if (cuts.empty() || pos - cuts.back() > static_cast<int>(0.02 * sampleRate)) cuts.push_back(pos);
    }
    // ce qui précède le premier temps devient une slice seulement s'il est assez long pour servir
    if (cuts.empty() || cuts[0] > static_cast<int>(step * 0.5 * sampleRate)) cuts.insert(cuts.begin(), 0);
    const int count = std::min(maxOut, static_cast<int>(cuts.size()));
    for (int i = 0; i < count; ++i) out[i] = cuts[i];
    return count;
}


// --- Resample : rendu hors temps réel dans une copie du moteur ----------------------------------
extern "C++" {
namespace {
template <typename A>
void copyAtomics(A &dst, const A &src) {
    for (size_t i = 0; i < src.size(); ++i) dst[i].store(src[i].load(std::memory_order_relaxed), std::memory_order_relaxed);
}
}  // namespace
}

// Copie du moteur pour un rendu hors temps réel (thread UI) : réglages, séquences, bus, tempo.
static SamplerCore *cloneForBounce(SamplerCore *core) {
    // la copie partage les samples (thread UI : aucun sample n'est libéré pendant le rendu)
    auto *c = new SamplerCore(core->sr);
    c->ownsSamples = false;
    for (int i = 0; i < SC_MAX_SAMPLES; ++i) c->samples[i].store(core->samples[i].load(std::memory_order_acquire));
    for (int i = 0; i < SC_NUM_PADS; ++i) c->bassRevBuf[i].store(core->bassRevBuf[i].load(std::memory_order_acquire));
    copyAtomics(c->padSample, core->padSample);
    for (int p = 0; p < SC_NUM_PADS; ++p) {
        for (int k = 0; k < SC_P_COUNT; ++k) c->params[p].v[k].store(core->params[p].get(k));
        copyAtomics(c->sliceStart[p], core->sliceStart[p]);
        copyAtomics(c->sliceEnd[p], core->sliceEnd[p]);
        copyAtomics(c->bassParams[p], core->bassParams[p]);
    }
    copyAtomics(c->mute, core->mute);
    copyAtomics(c->patMute, core->patMute);
    copyAtomics(c->solo, core->solo);
    copyAtomics(c->padKind, core->padKind);
    copyAtomics(c->sliceCount, core->sliceCount);
    copyAtomics(c->padBass, core->padBass);
    copyAtomics(c->padPoly, core->padPoly);
    copyAtomics(c->globals, core->globals);
    copyAtomics(c->patternLength, core->patternLength);
    copyAtomics(c->stepVel, core->stepVel);
    copyAtomics(c->stepNote, core->stepNote);
    copyAtomics(c->stepStart, core->stepStart);
    copyAtomics(c->stepEnd, core->stepEnd);
    copyAtomics(c->stepRetrig, core->stepRetrig);
    copyAtomics(c->stepChord, core->stepChord);
    copyAtomics(c->stepLen, core->stepLen);
    copyAtomics(c->trackLength, core->trackLength);
    for (int b = 0; b < SC_NUM_BUSES; ++b) {
        copyAtomics(c->busParams[b], core->busParams[b]);
        c->busIr[b].store(core->busIr[b].load(std::memory_order_acquire));  // partagée, non possédée
        sc_set_bus_type(c, b, core->busType[b].load());
    }
    c->globalPitch.store(core->globalPitch.load());
    c->bpm.store(core->bpm.load());
    c->swing.store(core->swing.load());
    return c;
}

int sc_bounce(SamplerCore *core, int pad, int source, int pattern, float *outL, float *outR, int maxFrames) {
    if (!core || !outL || !outR || maxFrames <= 0 || pad < 0 || pad >= SC_NUM_PADS) return 0;
    if (pattern < 0 || pattern >= SC_NUM_PATTERNS) pattern = core->currentPattern.load();
    auto *c = cloneForBounce(core);
    c->currentPattern.store(pattern);

    const float sr = c->sr;
    const int block = 256;
    std::vector<float> l(block), r(block);
    int written = 0;
    if (source == 0) {
        // un coup du pad, jusqu'à la fin du son et des queues (reverb, delay)
        for (int p = 0; p < SC_NUM_PADS; ++p) c->solo[p].store(p == pad ? 1 : 0);
        c->mute[pad].store(0);
        for (int q = 0; q < SC_NUM_PATTERNS; ++q) c->patMute[q * SC_NUM_PADS + pad].store(0);
        c->startVoice(pad, 1.0f, 0.0f, -1);
        const bool held = c->params[pad].get(SC_P_LOOP) > 0.5f || static_cast<int>(c->params[pad].get(SC_P_MODE) + 0.5f) == 2;
        int quiet = 0, released = 0;
        while (written < maxFrames) {
            const int n = std::min(block, maxFrames - written);
            c->render(l.data(), r.data(), n);
            float pk = 0;
            for (int i = 0; i < n; ++i) {
                outL[written + i] = l[i];
                outR[written + i] = r[i];
                pk = std::max(pk, std::max(std::fabs(l[i]), std::fabs(r[i])));
            }
            written += n;
            if (held && !released && written > 2 * sr) {  // note tenue : relâchée au bout de 2 s
                c->releaseNotes(pad, 0.0f, -1);
                released = 1;
            }
            bool voicesOn = false;
            for (auto &v : c->voices) voicesOn |= v.active;
            quiet = (!voicesOn && pk < 1e-4f) ? quiet + n : 0;
            if (quiet > 0.3f * sr) break;
        }
        // on retire le silence de fin
        written = std::max(0, written - quiet + static_cast<int>(0.05f * sr));
        written = std::min(written, maxFrames);
    } else {
        // la piste du pad (source 1) ou tout le pattern (source 2), joués deux fois : on garde le second
        // passage, qui contient les queues de la fin du premier → la boucle s'enchaîne sans trou
        if (source == 1) {
            for (int p = 0; p < SC_NUM_PADS; ++p) c->solo[p].store(p == pad ? 1 : 0);
            c->mute[pad].store(0);
        for (int q = 0; q < SC_NUM_PATTERNS; ++q) c->patMute[q * SC_NUM_PADS + pad].store(0);  // la piste seule
        }
        // piste comme pattern : avec les fx punch-in enregistrés (et leur intensité)
        copyAtomics(c->fxAuto, core->fxAuto);
        copyAtomics(c->fxAutoAmt, core->fxAutoAmt);
        for (int f = 0; f < SC_NUM_FX; ++f) c->fxAmt[f].store(core->fxAmt[f].load());
        int steps = c->patternLength[pattern].load();
        if (source == 1) {
            const int tl = c->trackLength[pattern * SC_NUM_PADS + pad].load();
            if (tl > 0) steps = tl;
        }
        const double stepSec = 60.0 / std::max(20.0f, c->bpm.load()) / 4.0;
        const int loopFrames = static_cast<int>(std::lround(steps * stepSec * sr));
        if (loopFrames <= 0) {
            delete c;
            return 0;
        }
        c->playing.store(1);
        int pos = 0;
        written = 0;
        while (pos < 2 * loopFrames) {
            const int n = std::min(block, 2 * loopFrames - pos);
            c->render(l.data(), r.data(), n);
            for (int i = 0; i < n; ++i) {
                const int k = pos + i - loopFrames;
                if (k >= 0 && k < maxFrames) {
                    outL[k] = l[i];
                    outR[k] = r[i];
                    written = std::max(written, k + 1);
                }
            }
            pos += n;
        }
    }
    delete c;
    return written;
}


// --- Stems : une boucle par pad, même longueur pour tous ---------------------------------------
static int stemSteps(SamplerCore *core, int pattern, int useChain) {
    const int cl = useChain ? core->chainLen.load() : 0;
    if (cl <= 0) return core->patternLength[pattern].load();
    int steps = 0;
    for (int i = 0; i < cl; ++i) steps += core->patternLength[core->chain[i].load()].load();
    return steps;
}

int sc_stem_frames(SamplerCore *core, int pattern, int useChain) {
    if (!core) return 0;
    if (pattern < 0 || pattern >= SC_NUM_PATTERNS) pattern = core->currentPattern.load();
    const double stepSec = 60.0 / std::max(20.0f, core->bpm.load()) / 4.0;
    return static_cast<int>(std::lround(stemSteps(core, pattern, useChain) * stepSec * core->sr));
}

int sc_pad_has_steps(SamplerCore *core, int pad, int pattern, int useChain) {
    if (!core || pad < 0 || pad >= SC_NUM_PADS) return 0;
    if (pattern < 0 || pattern >= SC_NUM_PATTERNS) pattern = core->currentPattern.load();
    const int cl = useChain ? core->chainLen.load() : 0;
    const int n = cl > 0 ? cl : 1;
    for (int i = 0; i < n; ++i) {
        const int pat = cl > 0 ? core->chain[i].load() : pattern;
        for (int st = 0; st < SC_MAX_STEPS; ++st)
            if (core->stepVel[SamplerCore::stepIndex(pat, pad, st)].load() > 0) return 1;
    }
    return 0;
}

int sc_bounce_stem(SamplerCore *core, int pad, int pattern, int useChain, float *outL, float *outR, int maxFrames) {
    if (!core || !outL || !outR || maxFrames <= 0 || pad < 0 || pad >= SC_NUM_PADS) return 0;
    if (pattern < 0 || pattern >= SC_NUM_PATTERNS) pattern = core->currentPattern.load();
    const int loopFrames = sc_stem_frames(core, pattern, useChain);
    if (loopFrames <= 0) return 0;
    auto *c = cloneForBounce(core);
    c->currentPattern.store(pattern);
    if (!useChain) c->chainLen.store(0);
    else {
        copyAtomics(c->chain, core->chain);
        c->chainLen.store(core->chainLen.load());
    }
    for (int p = 0; p < SC_NUM_PADS; ++p) c->solo[p].store(p == pad ? 1 : 0);
    c->mute[pad].store(0);
        for (int q = 0; q < SC_NUM_PATTERNS; ++q) c->patMute[q * SC_NUM_PADS + pad].store(0);
    copyAtomics(c->fxAuto, core->fxAuto);
    copyAtomics(c->fxAutoAmt, core->fxAutoAmt);
    for (int f = 0; f < SC_NUM_FX; ++f) c->fxAmt[f].store(core->fxAmt[f].load());
    // joué deux fois, on garde le second passage : les queues de la fin retombent au début
    const int block = 256;
    std::vector<float> l(block), r(block);
    c->playing.store(1);
    int pos = 0, written = 0;
    while (pos < 2 * loopFrames) {
        const int n = std::min(block, 2 * loopFrames - pos);
        c->render(l.data(), r.data(), n);
        for (int i = 0; i < n; ++i) {
            const int k = pos + i - loopFrames;
            if (k >= 0 && k < maxFrames) {
                outL[k] = l[i];
                outR[k] = r[i];
                written = std::max(written, k + 1);
            }
        }
        pos += n;
    }
    delete c;
    return written;
}

int sc_bounce_mix(SamplerCore *core, int pattern, int useChain, int tailFrames, float *outL, float *outR, int maxFrames) {
    return sc_bounce_mix_timeline(core, pattern, useChain, tailFrames, outL, outR, maxFrames, nullptr, nullptr, nullptr, 0);
}

int sc_bounce_mix_timeline(SamplerCore *core, int pattern, int useChain, int tailFrames, float *outL, float *outR,
                           int maxFrames, int *steps, unsigned int *fx, unsigned int *hits, int maxBlocks) {
    if (!core || !outL || !outR || maxFrames <= 0) return 0;
    if (pattern < 0 || pattern >= SC_NUM_PATTERNS) pattern = core->currentPattern.load();
    const int loopFrames = sc_stem_frames(core, pattern, useChain);
    if (loopFrames <= 0) return 0;
    auto *c = cloneForBounce(core);
    if (!useChain || core->chainLen.load() <= 0) {
        c->chainLen.store(0);
        c->currentPattern.store(pattern);
    } else {
        copyAtomics(c->chain, core->chain);
        c->chainLen.store(core->chainLen.load());
        c->currentPattern.store(c->chain[0].load());
    }
    copyAtomics(c->fxAuto, core->fxAuto);
    copyAtomics(c->fxAutoAmt, core->fxAutoAmt);
    for (int f = 0; f < SC_NUM_FX; ++f) c->fxAmt[f].store(core->fxAmt[f].load());
    const int total = std::min(maxFrames, loopFrames + std::max(0, tailFrames));
    const int block = 256;
    std::vector<float> l(block), r(block);
    c->playing.store(1);
    int pos = 0, lastLoud = loopFrames;
    while (pos < total) {
        const int n = std::min(block, total - pos);
        if (pos >= loopFrames) c->playing.store(0);  // fin du morceau : plus de nouveaux pas, les queues continuent
        c->render(l.data(), r.data(), n);
        const int b = pos / block;  // repères du visualiseur, un par bloc de 256 échantillons
        if (b < maxBlocks) {
            if (steps) steps[b] = c->playing.load() ? sc_get_step(c) : -1;
            if (fx) fx[b] = static_cast<unsigned int>(sc_get_active_fx(c));
            if (hits) sc_get_vis_hits(c, hits + b * SC_VIS_NUM_HITS);
        }
        for (int i = 0; i < n; ++i) {
            outL[pos + i] = l[i];
            outR[pos + i] = r[i];
            if (pos + i >= loopFrames && (std::fabs(l[i]) > 1e-4f || std::fabs(r[i]) > 1e-4f)) lastLoud = pos + i + 1;
        }
        pos += n;
    }
    delete c;
    // coupe la queue au silence, avec un petit fondu sur les 10 derniers ms
    const int end = std::min(pos, lastLoud + static_cast<int>(core->sr * 0.05));
    const int fade = std::min(end - loopFrames, static_cast<int>(core->sr * 0.01));
    for (int i = 0; i < fade; ++i) {
        const float g = static_cast<float>(i) / fade;
        outL[end - 1 - i] *= g;
        outR[end - 1 - i] *= g;
    }
    return end;
}

// --- Bus d'effets ----------------------------------------------------------------
void sc_set_bus_type(SamplerCore *core, int bus, int type) {
    if (!core || bus < 0 || bus >= SC_NUM_BUSES) return;
    if (type < SC_BUS_OFF || type > SC_BUS_DELAY) type = SC_BUS_OFF;
    BusDSP *cur = core->busDsp[bus].load(std::memory_order_acquire);
    if (cur && cur->type == type) {
        core->busType[bus].store(type);
        return;
    }
    BusDSP *fresh = type == SC_BUS_OFF ? nullptr : new BusDSP(type, core->sr);
    core->busType[bus].store(type);
    retire(core, core->busDsp[bus].exchange(fresh, std::memory_order_acq_rel));
}

int sc_get_bus_type(SamplerCore *core, int bus) {
    return (core && bus >= 0 && bus < SC_NUM_BUSES) ? core->busType[bus].load() : SC_BUS_OFF;
}

void sc_set_bus_param(SamplerCore *core, int bus, int param, float value) {
    if (!core || bus < 0 || bus >= SC_NUM_BUSES || param < 0 || param >= SC_BUS_COUNT || !std::isfinite(value)) return;
    core->busParams[bus][param].store(value, std::memory_order_relaxed);
}

void sc_set_bus_ir(SamplerCore *core, int bus, const float *left, const float *right, int frames) {
    if (!core || bus < 0 || bus >= SC_NUM_BUSES) return;
    dsp::ConvIR *ir = nullptr;
    if (left && frames > 0) {
        ir = new dsp::ConvIR();
        ir->build(left, right, std::min(frames, static_cast<int>(SC_MAX_IR_FRAMES)));
    }
    retire(core, core->busIr[bus].exchange(ir, std::memory_order_acq_rel));
}

int sc_make_ir(int type, float seconds, double sampleRate, float *outL, float *outR, int maxFrames) {
    if (!outL || !outR || maxFrames <= 0) return 0;
    return dsp::makeIR(type, clampf(seconds, 0.1f, 4.0f), static_cast<float>(sampleRate), outL, outR, maxFrames);
}

float sc_bus_peak(SamplerCore *core, int bus) {
    return (core && bus >= 0 && bus < SC_NUM_BUSES) ? core->busPeak[bus].exchange(0.0f) : 0.0f;
}

}  // extern "C"
