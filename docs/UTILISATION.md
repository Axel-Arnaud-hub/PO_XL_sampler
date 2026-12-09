# Mode d'emploi, v1

Depuis la v1.19, toute l'interface est en anglais (sounds, play, steps, fx,
mix, pat, edit, settings…). Ce guide reste en français.

L'écran principal tient en une grille de 16 pads. Le sélecteur du haut choisit
ce que font les pads, celui du dessous choisit la banque (A à D, soit 64 pads).

## Les six modes

| Onglet | Toucher un pad... |
|---|---|
| **sons** | choisit et joue un son de la banque (A à D). Avec « sampler » armé, maintenir = enregistrer dedans |
| **jouer** | joue le son choisi : 16 notes de la gamme (son mélodique) ou ses 16 chops (son batterie) |
| **pas** | allume ou éteint un pas. Le pas prend la note active : dernière note jouée en mode jouer ou réglée sur un pas tenu |
| **fx** | active un effet tant que le doigt reste posé |
| **mix** | mute du pad sur le pattern affiché seulement (un pad muté ne joue plus rien, même au doigt) (chaque pattern a ses mutes, copiés avec « copy pN »), ou solo si « solo » est allumé. L'onde du master sur un pas s'affiche au-dessus |
| **pat** | choisit le pattern. Au-dessus des pads, la chaîne en 16 cases (voir « Chaîne ») |

## Sons mélodiques et sons batterie

Comme sur le PO-33, les pads 1 à 8 de chaque banque sont mélodiques et les pads
9 à 16 sont des pads batterie. Un son enregistré ou importé sur un pad batterie
est découpé tout de suite à chaque attaque : en mode **jouer**, chaque pad
joue un de ces morceaux. Un son mélodique se joue en gamme sur les 16 pads.
Tu peux changer le type d'un pad dans **éditer**, et y redécouper le son
(sur les temps, aux attaques, en 8 ou 16 parts égales).

## Sampler en moins de 10 secondes

1. Touche **sampler** en bas : l'appli passe en mode sons.
2. Maintiens un pad : l'enregistrement dure tant que le doigt reste posé.
3. Relâche : le silence du début est coupé, le son est normalisé, puis assigné
   au pad (et découpé si c'est un pad batterie).

## Importer des fichiers

**import** ouvre le navigateur de samples, pour le pad sélectionné.
- « + » ajoute un dossier (ton drumkit, iCloud, sur l'iPhone…). Il reste dans la
  liste, plus besoin de le rechercher. Appui long sur son nom : « remove ».
- Tap sur un fichier : il est sélectionné et préécouté (« auto ▶ » pour couper la
  préécoute). Deuxième tap, ou « load → A1 » : il est chargé sur le pad.
- ◀ ▶ : charge directement le fichier précédent / suivant du dossier.
- ★ : met le fichier en favori. Le bouton ★ en haut liste tous les favoris.
- « files… » : l'ancien explorateur de l'app Fichiers (plusieurs fichiers d'un
  coup, qui remplissent les pads à partir du pad sélectionné).

Si le pad avait déjà un sample, il garde ses réglages (volume, filtre, effets,
envois) : seuls le sample, ses bornes et ses chops changent. Dans l'onglet
sounds, les flèches ◀ ▶ à droite du nom du pad passent au sample voisin du même
dossier sans ouvrir le navigateur, même pendant la lecture.

WAV, AIFF, CAF, FLAC, M4A et MP3 sont acceptés, convertis en 48 kHz avec le
convertisseur haute qualité d'Apple.
Pour le son du PC : exporte un WAV depuis FL Studio, puis AirDrop ou iCloud Drive.

## Éditer un pad

**edit** ouvre le pad sélectionné. En haut, toujours visibles : le nom, la
forme d'onde (glisse pour déplacer le début ou la fin ; les traits fins
marquent les chops ; pinch pour zoomer, et une fois zoomé, glisse sur la
bande du dessous pour te déplacer), reverse et play. En dessous, un bouton par section, avec
un résumé de ses réglages ; touche-le pour l'ouvrir, retouche-le pour le fermer :

- **MAIN** : volume, pan, pitch, **nudge** (décalage du pad dans le
  séquenceur, de −50 % à +50 % d'un pas : − = en avance, + = en retard) ;
- **PLAY** : resample / stretch / grain, boucle, tenue ;
- **CHOP** (pads batterie) : découpe et retouche slice par slice ;
- **FILTER** : filtre (à gauche passe-bas, à droite passe-haut), résonance ;
- **ENV** : attaque, fondu de fin ;
- **VOICES** : polyphonie ;
- **FX** : saturation, lofi, envois vers les bus, sidechain ;
- **TOOLS** : type (melodic / drum), normalize, → kick synth, copy, export, clear pad.

Pads synthé : **SYNTH** remplace PLAY et CHOP. Le fichier d'origine n'est
jamais modifié.

## Copier-coller un pad

Dans l'éditeur du pad, TOOLS > « copy » ferme l'éditeur et passe en mode collage.
Choisis « sound » (sample, slices, synthé, effets, envois) ou « sound + steps »
(remplace aussi la séquence du pad de destination dans les 16 patterns), puis
touche le pad de destination, dans n'importe quelle banque. « cancel » sort
sans rien coller. Le mute et le solo de la destination ne changent pas.

## Exporter un sample

TOOLS > « export » : tape le nom du fichier, puis choisis le dossier (Fichiers,
iCloud Drive, clé USB…). Le sample complet du pad est enregistré en WAV 24 bits
stéréo, tel qu'il est stocké dans le projet (sans les effets ni les réglages du
pad). Pour un pad kick synth, c'est le kick rendu. Pas d'export pour la basse
synthé, qui est jouée en temps réel.

## Exporter le mix

Réglages > Export > « Mix · pattern N » ou « Mix · chain » : le morceau entier en
stéréo, joué une fois depuis le début (mutes, solos, fx enregistrés et master
comme à l'écoute), suivi de la queue des reverb et delay (coupée au silence, 8 s
max). Tape un nom, puis choisis le format :
- **WAV** 24 bits, sans perte ;
- **M4A** (AAC 256 kb/s), léger, lisible partout (iPhone, Discord, WhatsApp...).
  iOS ne sait pas encoder le MP3 sans librairie externe ; l'AAC est aussi bon à
  débit égal.
Puis choisis le dossier où l'enregistrer.

## Exporter une vidéo

Réglages > Export > « Video · pattern N » ou « Video · chain » : le même mix
(queue de reverb coupée à 4 s), avec un visualiseur dessiné dessus, en .mp4
vertical 1080 × 1920, 30 images/s (H.264 + AAC 256 kb/s), prêt pour un story
ou un réel. Tape un nom, puis touche le visualiseur voulu (face, hands, mascot,
giant, sun, ghost). Il réagit exactement comme en direct : déclenchements des
pads, fx enregistrés, pas et tempo pour la mascotte, couleur d'accent du thème.
Pendant un rendu (mix, stems ou vidéo), une fenêtre montre la progression et
bloque le reste ; « cancel » l'arrête. Tu peux quitter l'appli : le rendu
continue en arrière-plan (iOS 26 : la progression s'affiche aussi dans le
système). Si iOS coupe la tâche, le rendu s'arrête proprement.
Puis choisis le dossier où l'enregistrer.

## Stems pour FL Studio

Réglages > Export > « Stems · pattern N » (le pattern affiché) ou « Stems ·
chain » (toute la chaîne, si elle existe). Tape un nom, puis choisis le
dossier. Un WAV 24 bits stéréo par pad qui a des pas, tous exactement de la
même longueur (une boucle), avec les effets du pad, ses envois de bus et les fx
punch-in enregistrés. Les queues de la fin retombent au début, comme pour le
resample. Les fichiers s'appellent « nom 174bpm A1 kick.wav » : dans FL Studio,
glisse-les tous dans la playlist au même endroit, au tempo indiqué.

## Effets par pad (onglet « effets » de l'éditeur)

L'onglet FX est un **rack** : seuls les effets ajoutés s'affichent, chacun dans
une carte repliable (en-tête : nom, résumé ; touche-la pour l'ouvrir). Dans une
carte ouverte, « bypass » coupe l'effet sans perdre ses réglages et
« ✕ remove » le retire. « + fx » ouvre le choix des 9 effets (« on » = déjà
dans le rack). L'ordre de traitement est fixe :
eq → drive → lofi → comp → ott → chorus → res → sidechain → out (les envois partent après le sidechain).

- **eq** : grave (100 Hz), médium balayable (200 Hz à 6 kHz) et aigu (8 kHz),
  ±12 dB.
- **drive** : six types (douce, lampe, dure, repli, gabber) calculés sans
  repliement audible, avec drive, tonalité et mix. Presets : chaud, tape,
  crunch, hard techno, hardcore, gabber, fold.
- **lofi** : réduction des bits (24 = off) et de la fréquence (48 kHz = off).
- **comp** : compresseur 4:1, « amount » descend le seuil (−6 à −36 dB) avec
  rattrapage automatique ; « punch » : attaque de 0,5 ms (écrase) à 30 ms
  (laisse passer l'attaque).
- **ott** : compresseur multibande façon OTT (recodé, OTT lui-même est un
  plugin fermé). Trois bandes (coupures 88 Hz et 2,5 kHz), chacune compressée
  vers le bas au-dessus d'un seuil et remontée en dessous d'un autre. Mêmes
  réglages qu'OTT : depth (mix), time (attaque et retour, ×0,1 à ×10), in, out,
  upward, downward, et le gain de chaque bande (L, M, H).
- **chorus** : deux voix stéréo (12 à 24 ms), mix et vitesse.
- **res** : résonateur, trois cordes accordées sur la fondamentale, la tierce et
  la quinte de la gamme du projet (Réglages). − / + change l'octave ; mix et
  decay (durée de résonance). La résonance continue après le son.
- **sends** : envois vers la reverb et le delay (bus au choix).
- **sidechain** : le son se creuse sur les pas choisis, puis remonte selon la
  courbe (comme Kickstart). Profondeur, courbe, durée (1/4 de pas à 2 temps),
  pas déclencheurs (16 cases, ou presets noires, croches, contretemps...).
  Il agit pendant la lecture.
- **out level** (toujours en bas) : volume du pad après tous ses effets, envois
  compris. Le « volume » de MAIN reste avant les effets.
- « copy → bank » copie le rack et ses réglages sur les 15 autres pads.

## Synthé de kick

Dans **éditer**, sur un pad vide : « créer un synthé de kick » (ou « → synthé
kick » sur un pad qui contient un sample). L'écran du synthé montre la forme
d'onde (touche-la pour écouter) et ses presets : init (sinus simple avec chute
de hauteur, sans clic ni saturation), bouncy, hardbounce, hard techno, hardcore,
gabber, hardstyle, zaag, double, puis des classiques courts (120 à 300 ms) :
909, 808 short, house, tight, punchy, thud, electro, minimal. Tous sont accordés sur C2 (65,41 Hz), comme le synthé de basse. Réglages : accord (avec la note), punch et vitesse de
la chute de hauteur, longueur, courbe (bouncy ou tenu), grondement de la
queue, click, saturation (douce, dure, gabber), drive et tonalité.

- **tail tone** : la queue perd ses aigus après l'attaque (un filtre se ferme
  pendant la chute de hauteur) ; le clic reste brillant.
- **wave** : forme d'onde du corps, du sinus au triangle puis à la scie (zaag).
- **attack** : couche d'attaque séparée, un « tok » aigu et court très saturé,
  l'attaque caractéristique du hardstyle.
- **mid / mid gain** : filtre résonant après la saturation, puis une saturation
  douce : c'est ce qui fait « chanter » la queue des kicks hardstyle.
- **volume** : courbe de volume dessinée au doigt sur un temps (repères à chaque
  pas). Plate par défaut. « double » : à fond à l'attaque, creux jusqu'au 2e pas,
  puis un deuxième coup (kick rebondissant). Elle suit le tempo du projet : le
  kick est recalculé quand le tempo change.

Le kick est calculé à 4x la fréquence puis filtré, donc sans aliasing même en
gabber. Il passe ensuite par les effets du pad (sidechain, delay...) comme un
sample. En mode **jouer**, il se joue sur la gamme.

## Synthé de basse

Dans **éditer**, sur un pad vide : « synthé de basse ». Presets : donky,
hardbounce, bouncy, reverse bass, reese, hyperpop, B3K. Un mini-clavier permet
d'essayer les notes et les sauts d'octave directement sur l'écran du synthé.
Les réglages changés pendant la lecture s'entendent tout de suite, y compris
sur une note liée en glissando qui sonne depuis longtemps.

Réglages : forme d'onde (scie, carré, sinus), octave, désaccord (reese), sub,
couche à l'octave supérieure, rebond de hauteur et sa vitesse, filtre
(coupure, résonance, enveloppe et sa durée), enveloppe inversée (reverse
bass), longueur, courbe, attaque, drive, niveau.

La basse est jouée en temps réel : chaque note garde la même durée quelle que
soit sa hauteur. En mode **jouer**, les pads suivent la gamme. Pour le style
B3K, alterne la tonique et son octave dans le séquenceur. Guide détaillé :
`docs/SYNTHE-BASSE.md`.

## Lecture : resample, stretch, grain, boucle

Les réglages (volume, pan, filtre, hauteur, vitesse du stretch) s'appliquent tout de suite, même à un son long qui joue déjà.

Éditeur du pad, onglet « son » :
- **resample** : comme le PO-33, hauteur et vitesse liées.
- **stretch** : la vitesse change sans toucher la hauteur. « calé » ajuste la
  durée de la zone sur 4 à 64 pas au tempo (comme le stretch de FL Studio).
  Sans calage, le stretch **suit le tempo** : quand tu passes un pad en stretch,
  le tempo du projet est retenu (« follow 150.0 bpm »). Si tu montes ensuite le
  projet à 180 BPM, la boucle joue à 180, même pendant qu'elle sonne. Touche
  « follow » pour l'arrêter, puis encore une fois pour le reposer au tempo actuel
  (utile si la boucle n'était pas au tempo du projet au départ).
- **grain** : taille, densité, position (dispersion), scan (x0 = figé), spread.
- **boucle** (resample et stretch, pads mélodiques) : les crochets `[ ]` sur la
  forme d'onde règlent début et fin. « tenue » : doigt (tant que le pad est
  tenu) ou 1 à 16 pas. Au séquenceur, « doigt » = 16 pas.

## Mode pas

- Tap sur un pas : allumé / éteint. **Appui long** : réglages du pas (note ou
  chop, vélocité, début et fin du sample propres au pas, retrig ×2 à ×8).
  Vélocité à 0 % : le pas reste allumé mais ne joue rien (synthé basse compris), il coupe le son d'un pad mono.
  Changer de pad ramène la grille sur une page qui existe pour sa séquence (un pad de 16 pas après un pad de 64 n'affiche plus une page vide).
  **Accords** : « + note » ajoute jusqu'à 3 notes (ou chops) jouées avec celle du
  pas, réglables avec − / + / ±12, ✕ pour en retirer une. Le pad passe en 4 voix
  s'il était mono. En enregistrement live, des notes jouées ensemble (moins de
  45 ms d'écart) s'ajoutent au même pas en accord (le pad doit être en poly pour
  les entendre toutes). Sur la grille, un pas à plusieurs notes affiche sa note
  principale et un point par note.
- **Piano roll** : bouton « roll » dans la barre du mode pas. 16 lignes × les 16
  pas de la page. Pad mélodique : « all » montre tous les demi-tons, « scale »
  seulement ceux de la gamme du projet (la tonique est en couleur). Pad batterie :
  une ligne par chop. ▲ ▼ font défiler les lignes.
  - Tap sur une case vide : pose une note (elle joue jusqu'au bout du sample,
    comme un pas normal). Tap sur une note : l'enlève.
  - Glisser depuis une note : l'étire ou la raccourcit (le son est coupé à la fin
    de la note). Glisser depuis une case vide : pose une note et la tire.
  - Bande « vel » en bas : glisser pour régler la vélocité de chaque pas.
  - Jusqu'à 4 notes par pas ; le pad passe en 4 voix s'il était mono.
- La note (ou le chop) d'un pas tenu devient la **note active** : les pas
  allumés ensuite la prennent. Elle s'affiche à côté de la banque (♪ C3, chop 2).
- Menu `N/M pas ▾` : longueur de la séquence du pad choisi (3 à 64 pas). Chaque
  pad boucle sur sa longueur ; le pattern dure autant que la plus longue.
- Même menu, « copy track → pattern » : copie la séquence du pad choisi (pas,
  notes, réglages des pas, longueur) vers un autre pattern. Les autres pads de ce
  pattern ne bougent pas.

## Enregistrement live

- ● armé : jouer, sons ou fx s'enregistrent. À l'arrêt, le premier coup lance
  la lecture et tombe sur le pas 1.
- Mode fx : les effets tenus s'enregistrent et rejouent à chaque tour. Le tour des
  effets dure autant que la plus longue séquence du pattern : avec une piste de 64 pas,
  ils s'enregistrent sur 64 pas au lieu de se répéter tous les 16.
  « no fx » (maintenir) coupe tout et efface les effets des pas touchés.
- fx « reverse » (comme le PO-33) : chaque son déclenché pendant qu'il est
  tenu (ou enregistré sur le pas) joue à l'envers ; le rythme ne bouge pas.
- ■ (à côté de ▶) : arrête la lecture et coupe tous les sons.

## Polyphonie d'un pad

Dans l'éditeur du pad (onglet « son »), la ligne « voix » choisit combien de
fois le son peut se superposer : mono (chaque coup coupe le précédent, comme sur
le PO-33), 2, 4 ou 8 voix. Au-delà, la voix la plus ancienne s'efface en 2 ms.
Pour un pad mono joué par le séquenceur, le son précédent descend à 0 dans les
4 ms qui précèdent le coup suivant : la fin d'un kick long ne se mélange jamais
à l'attaque du suivant (pas de problème de phase), même avec le swing ou le
nudge. Au doigt, le coup ne peut pas être anticipé : coupure en 2 ms.
Un pad polyphonique affiche une rangée de points en haut (modes sons et mix) :
un point par voix possible, allumé quand la voix sonne. Pratique pour jouer des
accords en mode jouer ou laisser traîner les queues de reverb d'un sample.

## Habillage

- DA « Terminal » : noir, cadres fins, angles droits, tout en mono, une seule couleur d'accent. Réglages > Apparence > Thème : sombre, clair (blanc cassé beige) ou auto.

- L'icône de l'appli est ton image avec le bonhomme au centre.
- La mascotte de la barre du haut est un danseur en pixels (écran façon PO,
  casque et pantalon large). Il danse sur le tempo du séquenceur et change de
  pas toutes les 2 mesures (groove, shuffle, mains en l'air), avec parfois un pas
  spécial (headbang, robot, saut). Au-dessus de 160 BPM, il passe au hakken, vu de profil.
  Sous 80 BPM, il s'endort assis en tailleur, avec des z qui montent.
- La mascotte réagit aux fx joués (tenus ou enregistrés) :
  - **mouvements** (un seul à la fois, le dernier fx enfoncé gagne ; relâché, on
    revient au précédent encore tenu) : loops = bégaie, stutter / repeat = glitch,
    octave + = bondit, octave − = accroupi, reverse = moonwalk en miroir,
    filter lp = sous l'eau (lent, bulles), filter hp = nerveux, disto = rage
    (étincelles, l'écran tremble), scratch = DJ (platine), tape stop = s'effondre,
    ring mod = robot (antenne), half speed = ralenti, pitch dive = plonge dans le sol,
    delay throw = lance un bras et ses copies repartent à gauche puis à droite,
    wow = son corps ondule, roll accel = bout de headbang qui se répète de plus en plus
    vite (un point par répétition), glitch = frappes numériques (macroblocs, mini-lui
    en 2 × 2, miroir, gros pixels, double décalé, négatif, rangées de bits), freeze =
    se fige pendant que le givre monte du sol, noise riser = du bruit monte du sol et
    il se dresse les bras en l'air ;
  - **calques** (s'ajoutent à n'importe quel mouvement) : unison = deux clones,
    reverb = traînée, pump = écrasé à chaque temps, bitcrush = gros pixels.
  Un tap dessus lance un pas spécial. À l'arrêt, il respire tranquillement.
- Retour haptique au contact d'un pad, plus fort quand tu tapes vers le haut du
  pad (vélocité). Se coupe dans Réglages > Jeu.

## Visualiseur

- **Appui long sur la mascotte** : visualiseur plein écran. Rien d'autre que l'image
  tant que tu ne touches pas l'écran. Un tap fait apparaître ✕ (fermer) et le choix
  du visualiseur, qui se cachent seuls au bout de 3 s. L'écran ne se met pas en veille.
- Six visualiseurs, tous dans la couleur d'accent du thème :
  - **face** : une vraie tête scannée, vue comme par un capteur Kinect (grille de
    points ronds). La tête reste immobile, seules les expressions bougent. Elle change
    d'humeur à chaque mesure (endormi, surpris, triste, cri, grand sourire, sourcil
    levé, rictus, joues gonflées, moue, grimace) selon l'intensité du morceau.
    Clap = tic d'un côté (joue + œil, rictus, clin d'œil ou sursaut), hats = sourcils,
    basse = mâchoire et dents, kick = le regard saute, drop = yeux grands ouverts
    qui s'allument. Yeux fermés dans l'intro et les breaks.
  - **hands** : des mains en points tramés qui montent du bas de l'écran (11 gestes
    tirés de vraies photos). Kick = la grande main change de geste, clap = les mains
    des côtés font un signe (cornes, pistolet, index), hats = les doigts tremblent,
    basse = les bras montent, drop = mains tendues vers le haut, grandes ouvertes.
    De temps en temps (plus souvent dans le drop), les doigts d'une main s'étirent
    et ondulent en formes absurdes, puis reviennent.
  - **mascot** : la mascotte au centre en gros points, avec ses pas habituels
    (tempo, hakken, sommeil, réactions aux fx), entourée de glitchs en pointillé.
    Kick = blocs de mémoire corrompus et une ligne du corps qui se décale, clap =
    bandes de l'écran arrachées, hats = pixels morts, basse = coulures sous ses pieds,
    drop = clones corrompus et fenêtres d'erreur.
  - **giant** : un visage géant couché dans l'eau, une minuscule silhouette devant.
    Il respire avec la basse, les kicks font onduler l'eau, un œil s'ouvre au drop.
  - **sun** : un soleil au visage endormi. Le sub gonfle le halo, les hats lancent
    des éruptions, le clap le fait grimacer, il ouvre les yeux au drop.
  - **ghost** : un visage pâle sous une éclipse noire, dans la brume. Chaque kick
    laisse un flou de bougé, le clap le dédouble.
- **face** et **hands** réagissent aussi aux fx tenus ou enregistrés (et dans l'export
  vidéo), plusieurs à la fois :
  - loop : l'image tourne en boucle, crochets en pointillé ; repeat : le dernier temps
    rejoué, le présent en trame dessous ; stutter : l'image figée, redessinée de haut
    en bas à chaque répétition ;
  - unison : des doubles en damier ; octave + : sourcils hauts, yeux ronds / mains
    écartées qui montent ; octave − : visage lourd, mâchoire basse / poings plus gros ;
  - reverse : masque en creux en miroir / mains qui tombent d'en haut ;
  - filter lp : sous l'eau (yeux fermés, flou, bulles) ; filter hp : seulement les
    arêtes, tics nerveux / mains qui pointent ; disto : rage, 2 niveaux, tremblement ;
  - reverb : fantômes qui montent ; bitcrush : gros blocs ; scratch : on gratte dans
    le temps avec un flou de vitesse ; tape stop : tout ralentit, s'affaisse, s'éteint ;
  - ring mod : reflet chromé sur chaque temps ; pump : zoom et lumière qui s'écrase
    sur le temps ; half speed : ralenti avec traînées ; pitch dive : le visage coule
    et crie / les doigts fondent ;
  - delay throw : copies lancées à gauche puis à droite (3/16 de temps), le visage
    crie et suit les échos du regard ; wow : tout ondule lentement, sourcils qui tanguent ;
  - roll accel : le dernier demi-temps se répète deux fois plus vite à chaque temps
    tenu, avec un zoom ; yeux qui s'ouvrent / mains crispées ;
  - glitch : sur 3 pas sur 4, une frappe numérique (macroblocs, pixel sort, tuiles,
    miroir, gros pixels, double décalé, négatif) et des rangées de bits ; un tic / une
    main qui change de geste d'un coup ;
  - freeze : l'image se fige, le givre avance des bords vers le centre ;
  - noise riser : du bruit monte du bas sur 8 temps, l'image se soulève ; sourcils et
    mâchoire qui montent / mains qui se tendent vers le haut.
- Ce qui fait réagir les visages : chaque pad déclenché (classé kick, snare/clap ou
  hat d'après le début de son son) et l'analyse du son de sortie (FFT : graves,
  mediums, aigus, attaques), donc ça marche aussi avec une boucle sur un seul pad.
- Tête du visualiseur « face » : « Infinite, 3D Head Scan » par Lee Perry-Smith
  (Infinite Realities), licence Creative Commons Attribution 3.0
  (https://creativecommons.org/licenses/by/3.0/). Le scan a été converti en carte
  de profondeur, de normales et de texture (Resources/VisFace.json).

## Réglages

Tempo au dixième, swing, **transposition de tout le projet** (de −12 à +12
demi-tons), gamme du mode jouer, couleur d'accent, vélocité selon la position
du doigt, réglages du sampling.

**Clipper** : le master passe par un clipper suréchantillonné ×4 (avec
anti-repliement), plafond −1 dBFS. Il rabote les crêtes sans pomper (l'ancien
limiteur baissait puis remontait le volume, d'où le rendu « aspiré »).
« Knee » règle la dureté : hard = coupure franche, plus haut = genou de plus en
plus doux (la saturation commence jusqu'à 6 dB sous le plafond). Réglage
enregistré dans le projet.

## Arpégiateur (mode jouer)

Dans la barre du mode **jouer** : « arp » off / up / down / up-dn. Tiens
plusieurs pads : les notes (ou les chops d'un pad batterie) sont jouées une par
une, de la plus grave à la plus aiguë (up), l'inverse (down), ou en aller-retour
(up-dn). La vitesse : 1/8, 1/16 ou 1/32, calée sur les pas pendant la lecture.
Avec ● armé, les notes de l'arpège s'enregistrent dans la piste.

## Séquencer

- **▶** lance la lecture, **●** active l'enregistrement live : ce que tu joues
  en mode sons ou jouer s'écrit dans le pattern, calé sur le pas le plus proche.
- Le bouton métronome ajoute un clic sur chaque temps (il n'est pas enregistré).
- En mode **pas**, la rangée de numéros choisit la piste, et le menu « 16 pas ▾ » change la longueur (8 à 64 pas) et
  permet d'effacer la piste ou le pattern. Au-delà de 16 pas, des pages apparaissent.
- Le tempo (au dixième près) et le swing se règlent dans **Réglages**, ou en
  touchant le BPM en haut à droite.

## Les effets punch-in

Loop 16, Loop 12, Loop short, Loop shorter : rejouent en boucle le dernier
morceau du son (1/16, 1/12, 1/32, 1/64 de mesure). Unison et Unison low :
doublage désaccordé, la version low ajoute l'octave du dessous. Octave + et
Octave − : comme sur le PO-33, les sons sont lus une octave plus haut ou plus
bas (vitesse x2 / x0,5, sans pitch-shift), y compris ceux qui jouent déjà.
Stutter 4 et 3 : boucles hachées. Reverse : chaque son déclenché pendant
l'effet joue à l'envers. Filtre LP, Filtre HP, Disto (saturation
sans repliement), Reverb (envoie tout le mix dans la reverb), Bitcrush.

Volume : sous fx, le mix n'est jamais plus fort que le même pattern sans fx
(garde de volume du master, rendue à 1 dès que les fx se relâchent). Les fx
enregistrés sur des pas se relâchent 6 ms avant le pas qui ne les a plus,
pour que le premier temps du pattern suivant (chaîne) garde toute son attaque.

Scratch et Scratch fast, comme sur le PO-33 : le dernier bout du son est
« gratté » en avant puis en arrière, une fois tous les 2 pas (scratch) ou à
chaque pas (scratch fast). Repeat : rejoue en boucle le dernier temps
(4 pas, un coup de kick en four on the floor).
Tape stop : le son ralentit jusqu'à l'arrêt, comme une platine qu'on coupe.
Ring mod : son métallique (modulation en anneau). Pump : pompage façon
sidechain sur chaque temps, même sans kick. Half speed : demi-tempo, chaque
temps est rejoué sur deux, une octave plus bas. Pitch dive : la hauteur
plonge sur 2 temps puis reste en bas tant que le pad est tenu.
Delay throw : le mix part dans un écho ping-pong de 3 pas ; l'écho continue
après le relâché. Wow : la bande ondule, la hauteur flotte. Roll accel : la
dernière croche est rejouée de plus en plus vite (1/8 → 1/32 sur 8 pas).
Glitch : à chaque pas, au hasard, stutter, reverse, octave haut ou bas, ou
hachage. Freeze : le son se fige en nappe granulaire. Noise riser : un bruit
blanc filtré monte de 300 Hz à 12 kHz.
Reverse marche aussi sur le synthé basse et le kick.

**Choisir les effets de la grille** : bouton « edit » au-dessus de « no fx »,
puis touche une case et choisis l'effet (« · » = déjà sur la grille, « empty »
vide la case). Re-touche « edit » pour jouer. La grille est gardée avec le
projet ; les effets déjà enregistrés sur les pas restent, même s'ils ne sont
plus sur la grille.
**Roll fx** : bouton « roll » dans la barre fx. Un rang par effet de la grille
du projet, 16 pas par page (◀ ▶ pour les pages suivantes), sur toute la
longueur de l'automation (la plus longue séquence du pattern). Touche une case
pour poser ou enlever l'effet sur ce pas ; glisse sur le rang pour en poser (ou
en effacer) plusieurs d'un coup. Un effet posé ici joue à son intensité par
défaut ; les intensités enregistrées au doigt restent. Re-touche « roll » pour
revenir aux pads.

Sur l'accueil, « fx grid » règle la grille de départ de tous les **nouveaux**
projets (« reset » = grille d'origine). Les projets existants gardent la leur.

**Intensité au doigt** (filtre lp, filtre hp, disto, reverb, bitcrush, tape stop, ring mod, pump, pitch dive,
delay throw, wow, glitch, freeze, noise riser) : tiens le
pad et glisse vers le haut ou le bas. Une jauge remplit le pad et affiche la
valeur (0 à 100).
- filtre lp : vers le haut, il s'ouvre ; vers le bas, il se ferme (60 Hz à 18 kHz) ;
- filtre hp : vers le haut, il coupe plus de grave (30 Hz à 12 kHz) ;
- disto : drive de ×1,5 à ×24, volume compensé ;
- reverb : quantité envoyée dans la reverb ;
- bitcrush : de 11 bits à 22 kHz jusqu'à 2 bits à 2 kHz.
- tape stop : durée de l'arrêt, de 1 à 8 pas ;
- ring mod : fréquence, de 30 Hz à 1,9 kHz ;
- pump : profondeur du pompage ;
- pitch dive : profondeur, de 1 à 24 demi-tons (50 = une octave).
- delay throw : réinjection de l'écho (35 à 85 %) ;
- wow : profondeur de l'ondulation ;
- glitch : chaos (part des pas qui partent en glitch, de 40 à 100 %) ;
- freeze : taille des grains (40 à 200 ms) ;
- noise riser : durée de la montée, de 4 à 16 pas.
L'intensité est gardée pour le prochain appui et sauvée avec le projet. Avec ●
armé, elle s'enregistre sur chaque pas avec l'effet : un balayage de filtre
se rejoue à chaque tour. L'intensité est notée 8 fois par pas, le balayage
rejoué est donc continu.

## Projets

Au lancement : « reprendre » (dernier projet), « + nouveau projet » (avec un nom)
ou la liste. Appui long sur un projet : renommer, dupliquer, supprimer.
Dans Réglages > Projet : nom, Enregistrer, Enregistrer sous…, Mes projets.
Ton ancien projet est rangé sous « mon projet ».

## Import

Le navigateur s'ouvre dans le dossier du sample du pad choisi, sinon dans le
dernier dossier ouvert. « files… » ouvre l'app Fichiers dans le dossier de l'ancien
sample du pad, sinon dans le dernier dossier utilisé.

## Sauvegarde

Le projet (Documents/Projets/…) se sauvegarde tout seul quelques secondes après chaque modification
et quand l'app passe en arrière-plan. Les samples (CAF 32 bits flottants) et le
fichier `journal.txt` sont visibles dans Fichiers > Sur mon iPhone > Sampler.
Si quelque chose plante, envoie-moi le contenu de `journal.txt`.

## Découpe (chop)

- **temps** (par défaut) : trouve le tempo du sample (le tempo du projet sert
  d'indice), pose une grille de temps, croches ou doubles croches selon la
  longueur (16 chops max), puis cale chaque coupe sur le coup réel le plus
  proche. Là où il n'y a pas de coup, la coupe reste pile sur la grille.
- **attaques** : coupe sur les coups les plus forts, où qu'ils tombent. La
  sensibilité règle combien de petits coups sont retenus.
- **8 / 16** : parts égales.

Retouche (comme sur le PO) : sous la découpe, `chop ‹ 03 ›` choisit la
slice (par défaut la dernière jouée). La loupe montre la slice : glisse le
trait blanc (début) ou le trait de couleur (fin). `◂ ▸` déplacent d'1 ms.
La slice est rejouée quand tu lâches.

## Resample

Appui long sur **sampler** (ça vibre) : le bouton passe en **resample**.
1. Choisis la source en haut : `son` (un coup du pad, avec ses effets et ses
   queues de reverb/delay), `piste` (la séquence du pad dans le pattern, une
   boucle exacte), `pattern` (tout le pattern). `piste` et `pattern` gardent les
   fx punch-in enregistrés.
2. `son` / `piste` : touche le pad source. `pattern` : pas besoin.
3. Touche le pad de destination (tu peux changer de banque entre les deux).

Le rendu se fait hors temps réel : instantané, la lecture n'est pas coupée.
Une boucle est rendue deux fois et on garde la seconde, donc les queues de la
fin retombent au début et la boucle s'enchaîne sans trou. Tap sur
« resample » pour annuler.

## Bus d'effets (onglet mix)

Chaque pad a deux envois (éditer > fx > envois) : **reverb** et **delay**,
chacun avec son bus de destination (`→ rev 1 ▾`).

Dans l'onglet **mix**, la ligne `bus` montre les bus du projet :
- tap : muet / actif ;
- appui long : réglages du bus ;
- `+` : nouveau bus (reverb, convolution ou delay), 8 au plus dont 2 convolutions.

Réglages :
- **reverb** : taille, durée (jusqu'à 60 s), pré-délai, amorti, diffusion,
  modulation, gel (la queue tient à l'infini), **shimmer** : la queue est
  remontée d'une octave et réinjectée, chaque tour ajoute une octave (reverb
  ambiante façon Valhalla, recodée). « shimmer preset » règle tout d'un coup :
  taille 100 %, 18 s, diffusion 90 %, modulation 60 %, shimmer 60 % ;
- **convolution** : réponse intégrée (pièce, hall, plate, cathédrale,
  ressort, tôle, lo-fi, inversée) ou **importée** (n'importe quel fichier
  audio : vraie salle, ampli, objet tapé…), longueur, inversée, pré-délai ;
- **delay** : synchro (1/32 à 1 mesure, pointé, triolet) ou en ms,
  réinjection (au-delà de 100 % ça s'emballe, la saturation le retient),
  ping-pong, wow (bande qui flotte), saturation ;
- pour tous : retour, coupe-bas, coupe-haut (dans la boucle pour le delay),
  largeur stéréo, ducking (le retour se creuse quand le son envoyé joue) ;
- **sidechain** (pour tous, en bas de l'écran du bus) : le retour pompe sur les
  temps comme le sidechain des pads : profondeur, courbe, durée (1/4 de pas à
  2 temps) et pas déclencheurs (1/4, 1/8, contretemps, 1 & 3, tous, ou à la main).
  Il ne joue que quand le séquenceur tourne. Pratique pour une reverb ou un delay
  qui respire avec le kick.

Les anciens projets gardent leur réglage : la reverb et le delay globaux
deviennent « rev 1 » et « dly 1 ».

## Synthé de basse v2

Pad en mode basse > éditer. 16 presets : init, acid, donk, hardbounce, 1tbsp,
nanana, B3K, reese, hoover, 808 dive, house, gabber, wobble, reverse,
electroclash, lofi. « init » = dent de scie brute (filtre contourné tant que la
coupure est au maximum sans résonance ni enveloppe, pas de dérive, enveloppe
tenue). Dans le piano roll, une note étirée fixe la durée de la note de basse.

- **oscillateurs** : scie, carré (largeur réglable), sinus, triangle ;
  unisson 1 à 7 voix ; 2e oscillateur (octave, niveau, désaccord) ; bruit.
- **sub** : sinus propre ajouté après la saturation (fondamentale ou −1 oct) ;
  coupe-bas du corps pour laisser la place au sub.
- **filtre** : ladder 24 dB, 303 (diode), 12 dB, passe-bande ; enveloppe,
  suivi clavier, accent (vélocité > 80 % : plus de filtre et de résonance).
- **hauteur** : rebond (vers le haut ou le bas), plongée (808 qui descend),
  glissando (quand deux notes se chevauchent, la seconde glisse).
- **saturation** : lampe, dure, fuzz, + repli d'onde.
- **lfo** : filtre, hauteur, volume ou largeur ; synchro au tempo (en pas) ou libre.
- **caractère** : dérive analogique (désaccord et filtre qui bougent un peu).

Les anciens réglages de basse sont relus tels quels (le son passe par les
nouveaux filtres).

## Son au retour dans l'appli

Le moteur audio se relance seul au retour dans l'appli, après un appel, un
changement de sortie (casque, Bluetooth) ou une réinitialisation du système.

## Pas encore dans cette version

Probabilité et micro-timing, interpolation sinc (la lecture utilise pour l'instant une interpolation de
Hermite à 4 points), mètre LUFS.

## Chaîne (onglet pat)

16 cases au-dessus des pads (jusqu'à 64 : « +8 » ajoute une rangée,
« −8 » retire une rangée vide), chacune avec un pattern et un nombre de
répétitions. Tap sur une case : elle est choisie (cadre en couleur).
Au-delà de 3 rangées, la grille des cases défile.
- « chain » éteint : la chaîne est repliée sur une ligne (p1×2 p3 …, la case
  qui joue en couleur). Tap sur la ligne = la déplier.
- « chain » allumé : tap sur un pattern → il va dans la case choisie (il
  remplace celui qui y était, ou s'ajoute en fin de chaîne), puis la case
  suivante est choisie. Chain éteint : tap sur un pattern = l'éditer, comme avant.
- ◀ ▶ déplacent la case choisie, − ×N + règlent ses répétitions (×1 à ×16),
  « dup » la duplique juste après, ✕ la supprime.
- Pendant la lecture, la case qui joue est en couleur, avec la répétition en
  cours (2/4).
- « play chain » éteint : la chaîne est gardée mais seul le pattern choisi joue.
  « clear » vide la chaîne.
