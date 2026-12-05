// Interface C du moteur audio C++.
// Swift ne parle qu'à ces fonctions, appelées via le bridging header.
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SamplerCore SamplerCore;

/// Crée le moteur pour une fréquence d'échantillonnage donnée (ex. 48000).
SamplerCore *sc_create(double sampleRate);

/// Libère le moteur.
void sc_destroy(SamplerCore *core);

/// Déclenche un pad (0 à 15). Sans verrou : appelable depuis l'interface.
void sc_trigger(SamplerCore *core, int pad, float velocity);

/// Remplit deux buffers float (gauche, droite). Appelé par le thread audio.
void sc_render(SamplerCore *core, float *left, float *right, int frames);

#ifdef __cplusplus
}
#endif
