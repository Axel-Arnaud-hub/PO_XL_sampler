// Interface C du moteur audio C++.
// Swift ne parle qu'à ces fonctions, via le bridging header.
//
// Règle de threads :
//  - sc_render est appelé uniquement par le thread audio.
//  - toutes les autres fonctions sont appelées depuis le thread principal (UI).
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SamplerCore SamplerCore;

enum {
    SC_NUM_BANKS = 4,
    SC_PADS_PER_BANK = 16,
    SC_NUM_PADS = 64,        // 4 banques x 16 pads = 64 pistes
    SC_NUM_PATTERNS = 16,
    SC_MAX_STEPS = 64,
    SC_MAX_SAMPLES = 256,
    SC_NUM_FX = 16,
    SC_MAX_CHAIN = 16
};

// Paramètres d'un pad (sc_set_pad_param).
enum {
    SC_P_GAIN = 0,     // gain linéaire, 0..2 (1 = 0 dB)
    SC_P_PAN,          // -1 (gauche) .. +1 (droite)
    SC_P_PITCH,        // demi-tons, -24..+24
    SC_P_START,        // début de la zone lue, 0..1 de la longueur du sample
    SC_P_END,          // fin de la zone lue, 0..1
    SC_P_ATTACK,       // millisecondes
    SC_P_RELEASE,      // millisecondes (fondu avant la fin de la zone)
    SC_P_FILTER,       // -1..0 passe-bas, 0 = off, 0..1 passe-haut
    SC_P_RESO,         // résonance 0..1
    SC_P_REVERSE,      // 0 ou 1
    SC_P_REVERB,       // envoi reverb 0..1
    SC_P_COUNT
};

// Effets punch-in du bus master (sc_set_fx). L'ordre suit la grille d'effets.
enum {
    SC_FX_LOOP16 = 0,
    SC_FX_LOOP12,
    SC_FX_LOOP_SHORT,
    SC_FX_LOOP_SHORTER,
    SC_FX_UNISON,
    SC_FX_UNISON_LOW,
    SC_FX_OCTAVE_UP,
    SC_FX_OCTAVE_DOWN,
    SC_FX_STUTTER4,
    SC_FX_STUTTER3,
    SC_FX_REVERSE,
    SC_FX_LOWPASS,
    SC_FX_HIGHPASS,
    SC_FX_DISTORTION,
    SC_FX_REVERB_THROW,
    SC_FX_BITCRUSH
};

// --- Cycle de vie --------------------------------------------------------
SamplerCore *sc_create(double sampleRate);
void sc_destroy(SamplerCore *core);

// --- Samples (copiés par le moteur) --------------------------------------
// Charge un sample stéréo dans l'emplacement sampleId (0..SC_MAX_SAMPLES-1).
// Renvoie 1 si OK. Un sample déjà présent est remplacé.
int sc_load_sample(SamplerCore *core, int sampleId, const float *left, const float *right, int frames);
void sc_unload_sample(SamplerCore *core, int sampleId);
// Libère la mémoire des samples retirés quand le thread audio ne peut plus les lire.
void sc_collect_garbage(SamplerCore *core);

// --- Pads -----------------------------------------------------------------
void sc_set_pad_sample(SamplerCore *core, int pad, int sampleId);  // -1 = vide
void sc_set_pad_param(SamplerCore *core, int pad, int param, float value);
void sc_trigger(SamplerCore *core, int pad, float velocity, float semitones);
void sc_set_mute(SamplerCore *core, int pad, int muted);
void sc_set_solo(SamplerCore *core, int pad, int soloed);

// --- Séquenceur -----------------------------------------------------------
void sc_set_tempo(SamplerCore *core, float bpm);
void sc_set_swing(SamplerCore *core, float swing);  // 0..0.5 (fraction de pas)
void sc_set_playing(SamplerCore *core, int playing);
int sc_is_playing(SamplerCore *core);
void sc_set_recording(SamplerCore *core, int recording);  // enregistrement live
void sc_set_metronome(SamplerCore *core, int on);
int sc_get_step(SamplerCore *core);       // pas courant, -1 à l'arrêt
int sc_get_pattern(SamplerCore *core);    // pattern en cours de lecture
void sc_set_pattern(SamplerCore *core, int pattern);  // appliqué à la fin du pattern
void sc_set_chain(SamplerCore *core, const int *patterns, int count);  // count = 0 : pas de chaîne
void sc_set_pattern_length(SamplerCore *core, int pattern, int steps);
int sc_get_pattern_length(SamplerCore *core, int pattern);
// velocity 0 = pas éteint. semitones = transposition de la note du pas.
void sc_set_step(SamplerCore *core, int pattern, int pad, int step, float velocity, float semitones);
float sc_get_step_velocity(SamplerCore *core, int pattern, int pad, int step);
float sc_get_step_semitones(SamplerCore *core, int pattern, int pad, int step);
void sc_clear_pattern(SamplerCore *core, int pattern);
void sc_copy_pattern(SamplerCore *core, int from, int to);

// --- Effets ---------------------------------------------------------------
void sc_set_fx(SamplerCore *core, int fx, int on);

// --- Audio ----------------------------------------------------------------
// Remplit deux buffers float. Thread audio uniquement.
void sc_render(SamplerCore *core, float *left, float *right, int frames);
// Crête de sortie depuis la dernière lecture (0..1).
float sc_read_peak(SamplerCore *core);
// Bitmask des pads de la banque qui sonnent en ce moment (pour l'affichage).
unsigned int sc_active_pads(SamplerCore *core, int bank);

// --- Analyse (thread UI) --------------------------------------------------
// Détecte les attaques d'un signal mono. Écrit les positions (en frames)
// dans out, la première est toujours 0. Renvoie le nombre trouvé.
int sc_detect_onsets(const float *mono, int frames, double sampleRate, int *out, int maxOut,
                     float sensitivity);

#ifdef __cplusplus
}
#endif
