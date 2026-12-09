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
    SC_FX_SUBSTEPS = 8,   // intensités des effets enregistrées 8 fois par pas
    SC_MAX_SAMPLES = 256,
    SC_NUM_FX = 30,
    SC_MAX_CHAIN = 1024, // 64 cases × 16 répétitions, dépliées
    SC_MAX_SLICES = 16,
    SC_SCOPE_BINS = 128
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
    SC_P_DELAY,        // envoi delay 0..1
    SC_P_DRIVE_TYPE,   // 0 off, 1 douce, 2 lampe, 3 dure, 4 repliement, 5 gabber
    SC_P_DRIVE,        // 0..1 (0 à +36 dB avant saturation)
    SC_P_DRIVE_TONE,   // 0..1 (1 = aucun filtrage après la saturation)
    SC_P_DRIVE_MIX,    // 0..1
    SC_P_LOFI_BITS,    // 4..24 (24 = off)
    SC_P_LOFI_RATE,    // Hz, 500..48000 (au-delà de la fréquence moteur = off)
    SC_P_SC_DEPTH,     // sidechain : profondeur 0..1 (0 = off)
    SC_P_SC_LENGTH,    // sidechain : durée en pas, 0.25..8
    SC_P_SC_CURVE,     // sidechain : 0 remontée rapide .. 1 creux long
    SC_P_SC_MASK,      // sidechain : pas déclencheurs, bits 0..15 (entier stocké en float)
    SC_P_MODE,         // lecture : 0 resample (hauteur et vitesse liées), 1 stretch, 2 grain
    SC_P_SPEED,        // stretch : vitesse 0.1..4 sans changer la hauteur (1 = normal)
    SC_P_SYNC,         // stretch : durée calée sur N pas au tempo (0 = off) ; grain : durée en pas (0 = auto)
    SC_P_GRAIN_SIZE,   // grain : taille en ms, 10..500
    SC_P_GRAIN_DENSITY,// grain : recouvrement 1..8 grains à la fois
    SC_P_GRAIN_SPRAY,  // grain : dispersion de la position 0..1 de la zone
    SC_P_GRAIN_SCAN,   // grain : vitesse de lecture de la zone -2..2 (0 = figé)
    SC_P_GRAIN_SPREAD, // grain : dispersion de hauteur et de stéréo 0..1
    SC_P_LOOP,         // boucle 0/1 (resample et stretch ; le grain boucle toujours)
    SC_P_LOOP_START,   // début de la boucle, 0..1 du sample
    SC_P_LOOP_END,     // fin de la boucle, 0..1 du sample
    SC_P_HOLD_STEPS,   // durée d'une note en boucle ou en grain : 0 = tant que le pad est tenu
                       // (séquenceur : SC_P_SYNC en grain, sinon 16 pas), sinon N pas
    SC_P_REVERB_BUS,   // bus qui reçoit l'envoi reverb (0..SC_NUM_BUSES-1)
    SC_P_DELAY_BUS,    // bus qui reçoit l'envoi delay
    SC_P_NUDGE,        // décalage des pas du séquenceur, en fraction de pas -0.5..0.5 (− = en avance)
    SC_P_STRETCH_BPM,  // stretch sans sync : tempo du projet quand le stretch a été posé (0 = ne suit pas)
    SC_P_LEVEL,        // volume après les effets du pad (saturation, lofi, sidechain), 0..2 (1 = 0 dB), envois compris
    SC_P_COMP,         // compresseur : quantité 0..1 (0 = off), seuil −6 à −36 dB, ratio 4:1, rattrapage auto
    SC_P_COMP_PUNCH,   // compresseur : attaque 0 (0,5 ms, écrase) .. 1 (30 ms, garde l'attaque)
    SC_P_EQ_LOW,       // EQ : grave 100 Hz, dB −12..12
    SC_P_EQ_MID,       // EQ : médium, dB −12..12
    SC_P_EQ_MID_FREQ,  // EQ : fréquence du médium, Hz 200..6000
    SC_P_EQ_HIGH,      // EQ : aigu 8 kHz, dB −12..12
    SC_P_CHORUS,       // chorus : mix 0..1 (0 = off)
    SC_P_CHORUS_RATE,  // chorus : vitesse Hz 0.1..5
    SC_P_RES,          // résonateur : mix 0..1 (0 = off)
    SC_P_RES_DECAY,    // résonateur : durée de résonance 0..1
    SC_P_RES_ROOT,     // résonateur : note MIDI de la fondamentale (ex. 48 = C3)
    SC_P_RES_N2,       // résonateur : 2e note, demi-tons au-dessus de la fondamentale (tierce de la gamme)
    SC_P_RES_N3,       // résonateur : 3e note, demi-tons au-dessus (quinte de la gamme)
    SC_P_OTT,          // multibande façon OTT : depth (mix) 0..1 (0 = off)
    SC_P_OTT_TIME,     // OTT : temps d'attaque et de retour 0..1 (0,5 = normal)
    SC_P_OTT_IN,       // OTT : gain d'entrée, dB −24..24
    SC_P_OTT_OUT,      // OTT : gain de sortie, dB −24..24
    SC_P_OTT_UP,       // OTT : compression montante 0..1
    SC_P_OTT_DOWN,     // OTT : compression descendante 0..1
    SC_P_OTT_LOW,      // OTT : gain de la bande grave (sous 88 Hz), dB −24..24
    SC_P_OTT_MID,      // OTT : gain de la bande médium, dB −24..24
    SC_P_OTT_HIGH,     // OTT : gain de la bande aiguë (au-dessus de 2,5 kHz), dB −24..24
    SC_P_COUNT
};

// --- Bus d'effets (onglet mix) ------------------------------------------------
enum { SC_NUM_BUSES = 8, SC_MAX_IR_FRAMES = 4 * 48000 };
// Types de bus (sc_set_bus_type).
enum { SC_BUS_OFF = -1, SC_BUS_REVERB = 0, SC_BUS_CONVO = 1, SC_BUS_DELAY = 2 };
// Réglages d'un bus (sc_set_bus_param).
enum {
    SC_BUS_LEVEL = 0,   // retour 0..1.5
    SC_BUS_LOWCUT,      // Hz 20..2000 (delay : dans la boucle)
    SC_BUS_HIGHCUT,     // Hz 500..20000 (delay : dans la boucle)
    SC_BUS_WIDTH,       // stéréo 0..1.5
    SC_BUS_DUCK,        // le retour baisse quand le son envoyé joue, 0..1
    SC_BUS_PREDELAY,    // ms 0..250 (reverb, convolution)
    SC_BUS_SIZE,        // 0..1 (reverb)
    SC_BUS_DECAY,       // s 0.2..60 (reverb)
    SC_BUS_DAMP,        // amortissement des aigus 0..1 (reverb)
    SC_BUS_DIFFUSION,   // 0..1 (reverb)
    SC_BUS_MOD,         // 0..1 (reverb : modulation de la queue ; delay : wow & flutter)
    SC_BUS_FREEZE,      // 0/1 (reverb)
    SC_BUS_TIME,        // pas 0.25..16 (delay synchro)
    SC_BUS_TIME_MS,     // ms 1..2000 (delay libre)
    SC_BUS_SYNC,        // 0/1 (delay)
    SC_BUS_FEEDBACK,    // 0..1.1 (delay)
    SC_BUS_PINGPONG,    // 0/1 (delay)
    SC_BUS_DRIVE,       // saturation à bande 0..1 (delay)
    SC_BUS_MUTE,        // 0/1
    SC_BUS_SHIMMER,     // reverb : octave au-dessus réinjectée dans la queue 0..1 (façon shimmer)
    SC_BUS_SC_DEPTH,    // sidechain du retour : profondeur 0..1 (0 = off)
    SC_BUS_SC_LENGTH,   // sidechain : durée en pas 0.25..8
    SC_BUS_SC_CURVE,    // sidechain : 0 remontée rapide .. 1 creux long
    SC_BUS_SC_MASK,     // sidechain : pas déclencheurs, bits 0..15 (entier stocké en float)
    SC_BUS_COUNT
};
void sc_set_bus_type(SamplerCore *core, int bus, int type);  // alloue : thread UI
int sc_get_bus_type(SamplerCore *core, int bus);
void sc_set_bus_param(SamplerCore *core, int bus, int param, float value);
// Réponse impulsionnelle d'un bus de convolution (copiée et préparée ; NULL = aucune).
void sc_set_bus_ir(SamplerCore *core, int bus, const float *left, const float *right, int frames);
// Réponses intégrées : 0 pièce, 1 hall, 2 plate, 3 cathédrale, 4 ressort, 5 tôle, 6 lo-fi, 7 inversée.
int sc_make_ir(int type, float seconds, double sampleRate, float *outL, float *outR, int maxFrames);
// Niveau de sortie d'un bus depuis le dernier appel (crête), pour l'affichage.
float sc_bus_peak(SamplerCore *core, int bus);

// Réglages globaux (sc_set_global). Ne servent plus qu'au « reverb throw » du master ;
// la reverb et le delay des pads passent par les bus.
enum {
    SC_G_REVERB_DECAY = 0,  // secondes (RT60)
    SC_G_REVERB_DAMP,       // 0..1
    SC_G_DELAY_STEPS,       // durée du delay en pas (double-croches)
    SC_G_DELAY_FEEDBACK,    // 0..0.95
    SC_G_DELAY_TONE,        // 0..1
    SC_G_DELAY_PINGPONG,    // 0 ou 1
    SC_G_CLIP_SOFT,         // clipper du master : 0 coupure franche .. 1 genou très doux
    SC_G_COUNT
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
    SC_FX_BITCRUSH,
    SC_FX_SCRATCH,       // platine qui va et vient sur le dernier bout du master (2 pas)
    SC_FX_SCRATCH_FAST,  // même chose sur 1 pas
    SC_FX_REPEAT,        // rejoue en boucle le dernier temps (4 pas)
    SC_FX_TAPE_STOP,     // le master ralentit jusqu'à l'arrêt (intensité = durée, 1 à 8 pas)
    SC_FX_RING_MOD,      // modulation en anneau (intensité = fréquence, 30 Hz à 1,9 kHz)
    SC_FX_PUMP,          // pompage sidechain à chaque temps (intensité = profondeur)
    SC_FX_HALF_SPEED,    // demi-tempo : chaque temps est rejoué sur deux, une octave plus bas
    SC_FX_PITCH_DIVE,    // la hauteur du master plonge sur 2 temps (intensité = profondeur, 1 à 24 demi-tons)
    SC_FX_DELAY_THROW,   // envoie le mix dans un écho ping-pong de 3 pas (intensité = réinjection), l'écho continue après
    SC_FX_WOW,           // bande qui ondule : hauteur qui flotte lentement (intensité = profondeur)
    SC_FX_ROLL_ACCEL,    // roll qui accélère : rejoue la dernière croche, de 1/8 à 1/32 sur 8 pas
    SC_FX_GLITCH,        // à chaque pas, au hasard : stutter, reverse, octave ±, hachage (intensité = chaos)
    SC_FX_FREEZE,        // fige le son en nappe granulaire (intensité = taille des grains)
    SC_FX_NOISE_RISER    // bruit blanc filtré qui monte (intensité = durée, 4 à 16 pas)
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
// slice = -1 : toute la zone ; sinon numéro de slice (pads batterie).
// Doigt levé : arrête les notes tenues (boucle en mode « tenu ») de ce pad, même note ou slice.
void sc_release(SamplerCore *core, int pad, float semitones, int slice);
void sc_trigger(SamplerCore *core, int pad, float velocity, float semitones, int slice);
// Arpégiateur du mode jouer : mode 0 off, 1 montant, 2 descendant, 3 montant puis descendant ;
// rateSteps = durée d'une note en pas (0.5 = 1/32, 1 = 1/16, 2 = 1/8). Calé sur les pas en lecture.
void sc_arp_set(SamplerCore *core, int mode, float rateSteps);
// Touche tenue (key = case 0..15) : la note ou le chop entre dans l'arpège, ou en sort (on = 0).
void sc_arp_key(SamplerCore *core, int key, int on, int pad, float velocity, float semitones, int slice);
// kind : 0 mélodique (les pas mémorisent une transposition), 1 batterie (un numéro de slice).
void sc_set_pad_kind(SamplerCore *core, int pad, int kind);
// Polyphonie d'un pad : 1 (mono, chaque coup coupe le précédent), 2, 4 ou 8 voix.
void sc_set_pad_poly(SamplerCore *core, int pad, int voices);
// Nombre de voix qui sonnent pour les 16 pads d'une banque (out16 : 16 entiers).
void sc_pad_voice_counts(SamplerCore *core, int bank, int *out16);
// Débuts des slices, en fraction 0..1 de la longueur du sample, triés.
// Fin propre à chaque slice (0..1, 0 = jusqu'à la slice suivante). À appeler après sc_set_pad_slices.
void sc_set_pad_slice_ends(SamplerCore *core, int pad, const float *ends, int count);
void sc_set_pad_slices(SamplerCore *core, int pad, const float *starts, int count);
// Transposition de tout le projet, en demi-tons.
void sc_set_global_pitch(SamplerCore *core, float semitones);
void sc_set_global(SamplerCore *core, int param, float value);
// Courbe de gain du sidechain d'un pad, pour l'affichage (points sur toute la durée).
void sc_sidechain_curve(float depth, float curve, float *out, int points);
void sc_set_mute(SamplerCore *core, int pad, int muted);  // mute sur tous les patterns
// Mute propre à un pattern : le pad se tait seulement quand ce pattern joue.
void sc_set_pattern_mute(SamplerCore *core, int pattern, int pad, int muted);
int sc_get_pattern_mute(SamplerCore *core, int pattern, int pad);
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
int sc_get_chain_index(SamplerCore *core);  // position dans la chaîne en cours de lecture (-1 sans chaîne)
void sc_set_pattern_length(SamplerCore *core, int pattern, int steps);
int sc_get_pattern_length(SamplerCore *core, int pattern);
// velocity 0 = pas éteint. semitones = transposition de la note du pas.
void sc_set_step(SamplerCore *core, int pattern, int pad, int step, float velocity, float semitones);
// Accord du pas : jusqu'à 3 notes (ou chops) jouées avec la note du pas. Éteindre le pas efface l'accord.
int sc_get_step_chord(SamplerCore *core, int pattern, int pad, int step, int *notes, int maxNotes);
void sc_set_step_chord(SamplerCore *core, int pattern, int pad, int step, const int *notes, int count);
// Piano roll : toutes les notes du pas d'un coup (note principale puis accord, 4 max) avec leur durée
// en pas (0 = libre, le son joue en entier ; N = relâché au bout de N pas). count 0 = pas éteint.
void sc_set_step_notes(SamplerCore *core, int pattern, int pad, int step, const int *notes, const int *lens, int count,
                       float velocity);
int sc_get_step_notes(SamplerCore *core, int pattern, int pad, int step, int *notes, int *lens, int maxNotes);
float sc_get_step_velocity(SamplerCore *core, int pattern, int pad, int step);
float sc_get_step_semitones(SamplerCore *core, int pattern, int pad, int step);
// Réglages d'un pas (appui long en mode pas) : début et fin du sample (0..1, -1 = réglage du pad),
// retrigger 0/1 = une fois, 2..8 = répété dans la durée du pas.
void sc_set_step_detail(SamplerCore *core, int pattern, int pad, int step, float start, float end, int retrigger);
float sc_get_step_start(SamplerCore *core, int pattern, int pad, int step);
float sc_get_step_end(SamplerCore *core, int pattern, int pad, int step);
int sc_get_step_retrigger(SamplerCore *core, int pattern, int pad, int step);
// Longueur de la séquence d'un pad dans un pattern (0 = longueur du pattern). Les pads bouclent chacun
// sur leur longueur (polymétrie) ; le pattern passe au suivant après sa propre longueur.
void sc_set_track_length(SamplerCore *core, int pattern, int pad, int steps);
int sc_get_track_length(SamplerCore *core, int pattern, int pad);
// Pas en cours de la séquence d'un pad (-1 à l'arrêt).
int sc_get_track_step(SamplerCore *core, int pad);
void sc_clear_pattern(SamplerCore *core, int pattern);
void sc_copy_pattern(SamplerCore *core, int from, int to);

// --- Effets ---------------------------------------------------------------
// Bouton « no fx » (comme sur le PO-33) : tant qu'il est tenu, aucun effet ; avec ● armé, efface les effets des pas.
void sc_set_no_fx(SamplerCore *core, int on);
// Bouton stop : coupe tous les sons en cours (fondu de 5 ms).
void sc_stop_all(SamplerCore *core);
// Automation des effets punch-in : masque des effets (bit = SC_FX_*) par pas du pattern.
// Avec l'enregistrement armé et la lecture en cours, les effets tenus s'écrivent sur les pas.
void sc_clear_fx_automation(SamplerCore *core, int pattern);
int sc_get_active_fx(SamplerCore *core);  // effets qui agissent maintenant (tenus ou enregistrés), bit = SC_FX_*
int sc_get_fx_automation(SamplerCore *core, int pattern, int step);
void sc_set_fx_automation(SamplerCore *core, int pattern, int step, int mask);
// Longueur de l'automation des effets (plus longue séquence du pattern) et pas d'automation en cours (-1 à l'arrêt).
int sc_get_fx_len(SamplerCore *core, int pattern);
int sc_get_fx_step(SamplerCore *core);
void sc_set_fx(SamplerCore *core, int fx, int on);
// Intensité d'un effet punch-in (0..1, position du doigt sur le pad tenu). Concerne filtre lp
// (coupure), filtre hp (coupure), disto (drive), reverb (envoi) et bitcrush (bits + échantillonnage).
// Avec ● armé, l'intensité s'enregistre sur les pas avec l'effet.
void sc_set_fx_amount(SamplerCore *core, int fx, float amount);
float sc_fx_default_amount(int fx);
// Intensité enregistrée sur un pas (-1 = aucune, valeur par défaut).
float sc_get_fx_auto_amount(SamplerCore *core, int pattern, int step, int fx);
void sc_set_fx_auto_amount(SamplerCore *core, int pattern, int step, int fx, float amount);  // tout le pas
// Intensité à un huitième de pas (sub 0..SC_FX_SUBSTEPS-1).
float sc_get_fx_auto_amount_sub(SamplerCore *core, int pattern, int step, int fx, int sub);
void sc_set_fx_auto_amount_sub(SamplerCore *core, int pattern, int step, int fx, int sub, float amount);

// --- Audio ----------------------------------------------------------------
// Remplit deux buffers float. Thread audio uniquement.
void sc_render(SamplerCore *core, float *left, float *right, int frames);
// Crête de sortie depuis la dernière lecture (0..1).
float sc_read_peak(SamplerCore *core);
// Bitmask des pads de la banque qui sonnent en ce moment (pour l'affichage).
unsigned int sc_active_pads(SamplerCore *core, int bank);
// Forme d'onde du master sur la durée d'un pas (SC_SCOPE_BINS points min/max).
// Renvoie un numéro de version qui change à chaque nouvelle fenêtre.
unsigned int sc_read_scope(SamplerCore *core, float *minOut, float *maxOut, int bins);

// --- Visualiseur (thread UI) ---------------------------------------------
// Classes de déclenchement : chaque voix lancée est classée d'après son début de son.
enum { SC_VIS_KICK = 0, SC_VIS_SNARE, SC_VIS_HAT, SC_VIS_BASS, SC_VIS_OTHER, SC_VIS_NUM_HITS };
// Copie les n derniers échantillons du master (mono, n <= 4096). Renvoie n.
int sc_read_vis_audio(SamplerCore *core, float *out, int n);
// Compteurs de déclenchements par classe (SC_VIS_NUM_HITS valeurs, ne font qu'augmenter).
void sc_get_vis_hits(SamplerCore *core, unsigned int *out);

// --- Synthé de kick (thread UI) -----------------------------------------
enum {
    SC_K_TUNE = 0,      // Hz de la note finale, 25..120
    SC_K_PUNCH,         // départ de la chute de hauteur, en demi-tons
    SC_K_PITCH_DECAY,   // durée de la chute de hauteur, ms
    SC_K_LENGTH,        // longueur, ms
    SC_K_CURVE,         // 0 chute rapide (bouncy) .. 1 tenue puis coupure (hardcore)
    SC_K_CLICK,         // attaque bruitée 0..1
    SC_K_DRIVE_TYPE,    // 0 off, 1 douce, 2 dure, 3 gabber
    SC_K_DRIVE,         // 0..1
    SC_K_TONE,          // 0..1 (1 = ouvert)
    SC_K_TAIL,          // grondement de la queue 0..1
    SC_K_TAIL_TONE,     // 0..1 : la queue perd ses aigus après l'attaque (filtre qui se ferme)
    SC_K_WAVE,          // forme d'onde du corps : 0 sinus, 0.5 triangle, 1 scie (zaag)
    SC_K_ATTACK,        // couche d'attaque séparée (« tok » hardstyle) 0..1
    SC_K_MID_FREQ,      // filtre résonant après la saturation, Hz 200..4000
    SC_K_MID_GAIN,      // son gain, dB 0..18 (0 = coupé)
    SC_K_BEAT_MS,       // durée d'un temps (courbe de volume), ms
    SC_K_SHAPE0,        // courbe de volume sur un temps : SC_K_SHAPE_POINTS valeurs 0..1
    SC_K_SHAPE_POINTS = 32,
    SC_K_COUNT = SC_K_SHAPE0 + SC_K_SHAPE_POINTS
};
// Calcule un kick mono dans out. Renvoie le nombre de frames écrites.
int sc_render_kick(const float *params, int count, double sampleRate, float *out, int maxFrames);

// --- Synthé de basse (temps réel) ---------------------------------------
enum {
    SC_B_WAVE = 0,      // 0 dent de scie, 1 carré, 2 sinus, 3 triangle, 4 FM
    SC_B_DETUNE,        // désaccord de la 2e voix, cents 0..50 (reese)
    SC_B_SUB,           // sinus sur la fondamentale (poids dans le grave) 0..1
    SC_B_OCT_UP,        // couche une octave au-dessus 0..1
    SC_B_OCTAVE,        // octave de base, -3..2 (0 = do2, 65 Hz)
    SC_B_BOUNCE,        // rebond de hauteur, demi-tons
    SC_B_BOUNCE_TIME,   // ms
    SC_B_CUTOFF,        // Hz
    SC_B_RESO,          // 0..1
    SC_B_FENV,          // profondeur de l'enveloppe de filtre 0..1
    SC_B_FDECAY,        // ms
    SC_B_ATTACK,        // ms
    SC_B_LENGTH,        // ms
    SC_B_CURVE,         // 0 tenu .. 1 court et sec
    SC_B_REVERSE,       // 1 = enveloppe inversée (reverse bass)
    SC_B_DRIVE,         // 0..1
    SC_B_LEVEL,         // 0..2
    // v2
    SC_B_FILTER_TYPE,   // 0 ladder 24 dB, 1 diode (303), 2 12 dB chaud, 3 passe-bande, 4 formant (voyelle)
    SC_B_PWM,           // largeur d'impulsion du carré 0.05..0.95
    SC_B_UNISON,        // voix de l'oscillateur 1 : 1..7
    SC_B_SPREAD,        // écart de l'unisson, cents 0..60
    SC_B_DRIFT,         // dérive analogique 0..1
    SC_B_ACCENT,        // accent (vélocité > 80 %) 0..1
    SC_B_GLIDE,         // glissando ms (notes qui se chevauchent)
    SC_B_FOLD,          // repliement d'onde 0..1
    SC_B_DRIVE_TYPE,    // 0 lampe, 1 dure, 2 fuzz
    SC_B_LFO_RATE,      // pas par cycle (synchro) ou Hz
    SC_B_LFO_DEPTH,     // 0..1
    SC_B_LFO_DEST,      // 0 filtre, 1 hauteur, 2 volume, 3 largeur d'impulsion
    SC_B_LFO_SYNC,      // 0/1
    SC_B_NOISE,         // bruit avant le filtre 0..1
    SC_B_KEYTRACK,      // le filtre suit la note 0..1
    SC_B_SUB_OCT,       // 0 sub sur la fondamentale, 1 une octave en dessous
    SC_B_DIVE,          // plongée de hauteur, demi-tons
    SC_B_DIVE_TIME,     // ms
    SC_B_OSC2_OCT,      // octave du 2e oscillateur -2..2
    SC_B_OSC2_LEVEL,    // 0..1 (-1 = selon le désaccord, comme la v1)
    SC_B_HPF,           // coupe-bas du corps (avant le sub), Hz
    // v3
    SC_B_SUSTAIN,       // niveau tenu 0..1 (enveloppe attaque / déclin / tenue / relâche)
    SC_B_DECAY,         // déclin vers le niveau tenu, ms ; 0 = courbe de volume v2 (SC_B_CURVE)
    SC_B_RELEASE,       // relâche en fin de note, ms
    SC_B_PREDRIVE,      // saturation avant le filtre 0..1 (le filtre arrondit les harmoniques ajoutées)
    SC_B_GATE,          // durée de la note en pas (0 = SC_B_LENGTH en ms)
    SC_B_FM_INDEX,      // onde FM : profondeur de modulation 0..1 (indice 0..6)
    SC_B_FM_RATIO,      // onde FM : rapport porteuse / modulante 1..4
    SC_B_COUNT
};
// Fait jouer le pad par le synthé de basse (params = SC_B_COUNT valeurs, ou 17 pour un réglage v1 :
// le reste prend les valeurs par défaut), ou le rend au sample (params = NULL).
void sc_set_pad_bass(SamplerCore *core, int pad, const float *params, int count);
// Calcule une note de basse hors temps réel (aperçu, export). Renvoie le nombre de frames.
int sc_render_bass(const float *params, int count, double sampleRate, float semitones, float *out, int maxFrames);

// --- Resample (thread UI) -------------------------------------------------
// Rend hors temps réel, dans une copie du moteur (la lecture en cours n'est pas touchée) :
// source 0 = un coup du pad (jusqu'à la fin des queues), 1 = la piste du pad dans le pattern,
// 2 = tout le pattern (une boucle exacte). pattern = -1 : pattern en cours. Renvoie le nombre de frames.
int sc_bounce(SamplerCore *core, int pad, int source, int pattern, float *outL, float *outR, int maxFrames);
// Stems (export pour FL Studio) : la piste d'un pad sur le pattern (useChain = 0) ou sur toute la
// chaîne (useChain = 1), avec les fx punch-in enregistrés, en boucle exacte. Même longueur pour tous
// les pads : sc_stem_frames. sc_pad_has_steps : le pad a-t-il au moins un pas sur cette étendue.
int sc_stem_frames(SamplerCore *core, int pattern, int useChain);
int sc_pad_has_steps(SamplerCore *core, int pad, int pattern, int useChain);
int sc_bounce_stem(SamplerCore *core, int pad, int pattern, int useChain, float *outL, float *outR, int maxFrames);
// Mix stéréo complet (pattern ou chaîne joué une fois depuis le début, mutes et solos comme à l'écoute,
// fx enregistrés, master), suivi de la queue des reverb / delay (au plus tailFrames, coupée au silence).
int sc_bounce_mix(SamplerCore *core, int pattern, int useChain, int tailFrames, float *outL, float *outR, int maxFrames);
// Même rendu, avec des repères pour l'export vidéo, un par bloc de 256 échantillons : pas en cours
// (-1 après la fin), fx actifs, compteurs de déclenchements (SC_VIS_NUM_HITS par bloc, cumulés).
int sc_bounce_mix_timeline(SamplerCore *core, int pattern, int useChain, int tailFrames, float *outL, float *outR,
                           int maxFrames, int *steps, unsigned int *fx, unsigned int *hits, int maxBlocks);

// --- Analyse (thread UI) --------------------------------------------------
// Détecte les attaques d'un signal mono. Écrit les positions (en frames)
// dans out, la première est toujours 0. Renvoie le nombre trouvé.
int sc_detect_onsets(const float *mono, int frames, double sampleRate, int *out, int maxOut,
                     float sensitivity);
// Découpe calée sur les temps du sample : tempo estimé (bpmHint = tempo du projet, 0 = aucun),
// grille de temps/croches/doubles recalée sur les attaques. Écrit le tempo trouvé dans bpmOut.
int sc_detect_beat_slices(const float *mono, int frames, double sampleRate, float bpmHint, int *out, int maxOut,
                          float *bpmOut);

#ifdef __cplusplus
}
#endif
