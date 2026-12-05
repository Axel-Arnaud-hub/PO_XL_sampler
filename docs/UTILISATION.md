# Mode d'emploi, v1

L'écran principal tient en une grille de 16 pads. Le sélecteur du haut choisit
ce que font les pads, celui du dessous choisit la banque (A à D, soit 64 pads).

## Les six modes

| Mode | Toucher un pad... |
|---|---|
| **Jouer** | joue le sample et sélectionne le pad |
| **Pas** | allume ou éteint un pas de la piste choisie (rangée de numéros au-dessus) |
| **Clavier** | joue le pad sélectionné en suivant la gamme choisie dans Réglages |
| **FX** | active un effet tant que le doigt reste posé |
| **Mix** | coupe la piste (mute), ou la met en solo si le bouton Solo est allumé |
| **Pat.** | choisit le pattern (changement à la fin du pattern en cours), ou construit une chaîne si Chaîne est allumé |

## Sampler en moins de 10 secondes

1. Touche **Sampler** en bas (la première fois, iOS demande l'accès au micro).
2. Maintiens un pad : l'enregistrement dure tant que le doigt reste posé.
3. Relâche : le silence du début est coupé, le son est normalisé, puis assigné au pad.

L'entrée utilisée est celle d'iOS : micro de l'iPhone, ou micro / interface
USB-C si elle est branchée (visible dans Réglages > Sampling).

Touche à nouveau **Sampler** pour désarmer et rejouer les pads normalement.

## Importer des fichiers

**Importer** ouvre l'app Fichiers. WAV, AIFF, CAF, FLAC, M4A et MP3 sont acceptés,
convertis en 48 kHz avec le convertisseur haute qualité d'Apple. Si tu choisis
plusieurs fichiers, ils remplissent les pads à partir du pad sélectionné.
Pour le son du PC : exporte un WAV depuis FL Studio, puis AirDrop ou iCloud Drive.

## Éditer un pad

**Éditer** ouvre le pad sélectionné : forme d'onde (fais glisser le doigt pour
déplacer le début ou la fin), volume, panoramique, hauteur, filtre (à gauche
passe-bas, à droite passe-haut), résonance, attaque, fondu de fin, envoi
reverb, lecture inversée.

**Découper** remplace les pads de la banque courante par des slices de la zone
choisie : 16 parts égales, ou une slice par attaque détectée (règle la
sensibilité). Le fichier d'origine n'est jamais modifié.

## Séquencer

- **▶** lance la lecture, **●** active l'enregistrement live : ce que tu joues
  en mode Jouer ou Clavier s'écrit dans le pattern, calé sur le pas le plus proche.
- Le bouton métronome ajoute un clic sur chaque temps (il n'est pas enregistré).
- En mode **Pas**, le menu « 16 pas ▾ » change la longueur (8 à 64 pas) et
  permet d'effacer la piste ou le pattern. Au-delà de 16 pas, des pages apparaissent.
- Le tempo (au dixième près) et le swing se règlent dans **Réglages**, ou en
  touchant le BPM en haut à droite.

## Les 16 effets punch-in

Loop 16, Loop 12, Loop short, Loop shorter : rejouent en boucle le dernier
morceau du son (1/16, 1/12, 1/32, 1/64 de mesure). Unison et Unison low :
doublage désaccordé, la version low ajoute l'octave du dessous. Octave + et
Octave − : transposent tout le mix. Stutter 4 et 3 : boucles hachées. Reverse :
rejoue le dernier temps à l'envers. Filtre LP, Filtre HP, Disto (saturation
sans repliement), Reverb (envoie tout le mix dans la reverb), Bitcrush.

## Sauvegarde

Le projet se sauvegarde tout seul quelques secondes après chaque modification
et quand l'app passe en arrière-plan. Les samples (CAF 32 bits flottants) et le
fichier `journal.txt` sont visibles dans Fichiers > Sur mon iPhone > Sampler.
Si quelque chose plante, envoie-moi le contenu de `journal.txt`.

## Pas encore dans cette version

Mode stretch, parameter locks, probabilité et micro-timing, mode chanson
éditable, effets d'insert par piste, export WAV et stems pour FL Studio,
interpolation sinc (la lecture utilise pour l'instant une interpolation de
Hermite à 4 points), mètre LUFS.
