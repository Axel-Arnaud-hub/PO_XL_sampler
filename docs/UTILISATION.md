# Mode d'emploi, v1

L'écran principal tient en une grille de 16 pads. Le sélecteur du haut choisit
ce que font les pads, celui du dessous choisit la banque (A à D, soit 64 pads).

## Les six modes

| Onglet | Toucher un pad... |
|---|---|
| **sons** | choisit et joue un son de la banque (A à D). Avec « sampler » armé, maintenir = enregistrer dedans |
| **jouer** | joue le son choisi : 16 notes de la gamme (son mélodique) ou ses 16 chops (son batterie) |
| **pas** | allume ou éteint un pas. Le pas reprend la dernière note ou le dernier chop joué en mode jouer |
| **fx** | active un effet tant que le doigt reste posé |
| **mix** | mute, ou solo si « solo » est allumé. L'onde du master sur un pas s'affiche au-dessus |
| **pat** | choisit le pattern, ou construit une chaîne si « chaîne » est allumé |

## Sons mélodiques et sons batterie

Comme sur le PO-33, les pads 1 à 8 de chaque banque sont mélodiques et les pads
9 à 16 sont des pads batterie. Un son enregistré ou importé sur un pad batterie
est découpé tout de suite à chaque attaque : en mode **jouer**, chaque pad
joue un de ces morceaux. Un son mélodique se joue en gamme sur les 16 pads.
Tu peux changer le type d'un pad dans **éditer**, et y redécouper le son
(aux attaques, en 8 ou 16 parts égales).

## Sampler en moins de 10 secondes

1. Touche **sampler** en bas : l'appli passe en mode sons.
2. Maintiens un pad : l'enregistrement dure tant que le doigt reste posé.
3. Relâche : le silence du début est coupé, le son est normalisé, puis assigné
   au pad (et découpé si c'est un pad batterie).

## Importer des fichiers

**Importer** ouvre l'app Fichiers. WAV, AIFF, CAF, FLAC, M4A et MP3 sont acceptés,
convertis en 48 kHz avec le convertisseur haute qualité d'Apple. Si tu choisis
plusieurs fichiers, ils remplissent les pads à partir du pad sélectionné.
Pour le son du PC : exporte un WAV depuis FL Studio, puis AirDrop ou iCloud Drive.

## Éditer un pad

**éditer** ouvre le pad sélectionné : type (mélodique ou batterie), forme
d'onde (fais glisser le doigt pour déplacer le début ou la fin, les traits
fins marquent les chops), volume, pan, hauteur, filtre (à gauche passe-bas, à
droite passe-haut), résonance, attaque, fondu de fin, envoi reverb, lecture
inversée. Le fichier d'origine n'est jamais modifié.

## Effets par pad (onglet « effets » de l'éditeur)

- **Saturation** : six types (douce, lampe, dure, repli, gabber) calculés sans
  repliement audible, avec drive, tonalité et mix. Presets : chaud, tape,
  crunch, hard techno, hardcore, gabber, fold.
- **Lofi** : réduction des bits (24 = off) et de la fréquence (48 kHz = off).
- **Envois** vers la reverb et le delay partagés. Leur durée, le temps du
  delay (1/16 à 1/2, synchronisé au tempo), la réinjection, la tonalité et le
  ping-pong se règlent dans Réglages.
- **Sidechain** : le son se creuse sur les pas choisis, puis remonte selon la
  courbe (comme Kickstart). Profondeur, courbe, durée (1/4 de pas à 2 temps),
  pas déclencheurs (16 cases, ou presets noires, croches, contretemps...).
  Il agit pendant la lecture.
- « copier ces effets sur la banque » applique les réglages aux 15 autres pads.

## Synthé de kick

Dans **éditer**, sur un pad vide : « créer un synthé de kick » (ou « → synthé
kick » sur un pad qui contient un sample). L'écran du synthé montre la forme
d'onde (touche-la pour écouter) et cinq presets : bouncy, hardbounce, hard
techno, hardcore, gabber. Réglages : accord (avec la note), punch et vitesse de
la chute de hauteur, longueur, courbe (bouncy ou tenu), grondement de la
queue, click, saturation (douce, dure, gabber), drive et tonalité.

Le kick est calculé à 4x la fréquence puis filtré, donc sans aliasing même en
gabber. Il passe ensuite par les effets du pad (sidechain, delay...) comme un
sample. En mode **jouer**, il se joue sur la gamme.

## Synthé de basse

Dans **éditer**, sur un pad vide : « synthé de basse ». Presets : donky,
hardbounce, bouncy, reverse bass, reese, hyperpop, B3K. Un mini-clavier permet
d'essayer les notes et les sauts d'octave directement sur l'écran du synthé.

Réglages : forme d'onde (scie, carré, sinus), octave, désaccord (reese), sub,
couche à l'octave supérieure, rebond de hauteur et sa vitesse, filtre
(coupure, résonance, enveloppe et sa durée), enveloppe inversée (reverse
bass), longueur, courbe, attaque, drive, niveau.

La basse est jouée en temps réel : chaque note garde la même durée quelle que
soit sa hauteur. En mode **jouer**, les pads suivent la gamme. Pour le style
B3K, alterne la tonique et son octave dans le séquenceur. Guide détaillé :
`docs/SYNTHE-BASSE.md`.

## Lecture : resample, stretch, grain, boucle

Éditeur du pad, onglet « son » :
- **resample** : comme le PO-33, hauteur et vitesse liées.
- **stretch** : la vitesse change sans toucher la hauteur. « calé » ajuste la
  durée de la zone sur 4 à 64 pas au tempo (comme le stretch de FL Studio).
- **grain** : taille, densité, position (dispersion), scan (x0 = figé), spread.
- **boucle** (resample et stretch, pads mélodiques) : les crochets `[ ]` sur la
  forme d'onde règlent début et fin. « tenue » : doigt (tant que le pad est
  tenu) ou 1 à 16 pas. Au séquenceur, « doigt » = 16 pas.

## Mode pas

- Tap sur un pas : allumé / éteint. **Appui long** : réglages du pas (note ou
  chop, vélocité, début et fin du sample propres au pas, retrig ×2 à ×8).
- Menu `N/M pas ▾` : longueur de la séquence du pad choisi (3 à 64 pas). Chaque
  pad boucle sur sa longueur ; le pattern dure autant que la plus longue.

## Enregistrement live

- ● armé : jouer, sons ou fx s'enregistrent. À l'arrêt, le premier coup lance
  la lecture et tombe sur le pas 1.
- Mode fx : les effets tenus s'enregistrent et rejouent à chaque tour.
  « no fx » (maintenir) coupe tout et efface les effets des pas touchés.
- ■ (à côté de ▶) : arrête la lecture et coupe tous les sons.

## Polyphonie d'un pad

Dans l'éditeur du pad (onglet « son »), la ligne « voix » choisit combien de
fois le son peut se superposer : mono (chaque coup coupe le précédent, comme sur
le PO-33), 2, 4 ou 8 voix. Au-delà, la voix la plus ancienne s'efface en 3 ms.
Un pad polyphonique affiche une rangée de points en haut (modes sons et mix) :
un point par voix possible, allumé quand la voix sonne. Pratique pour jouer des
accords en mode jouer ou laisser traîner les queues de reverb d'un sample.

## Habillage

- DA « Terminal » : noir, cadres fins, angles droits, tout en mono, une seule couleur d'accent. Réglages > Apparence > Thème : sombre, clair (blanc cassé beige) ou auto.

- L'icône de l'appli est ton image avec le bonhomme au centre.
- Le petit bonhomme de la barre du haut danse sur les temps quand le séquenceur
  tourne, place parfois un pas spécial (pirouette, headbang, robot, grand écart)
  et saute sur les grosses crêtes. Au-dessus de 160 BPM, il passe au hakken.
  À l'arrêt, il cligne des yeux.
- Retour haptique au contact d'un pad, plus fort quand tu tapes vers le haut du
  pad (vélocité). Se coupe dans Réglages > Jeu.

## Réglages

Tempo au dixième, swing, **transposition de tout le projet** (de −12 à +12
demi-tons), gamme du mode jouer, couleur d'accent, vélocité selon la position
du doigt, réglages du sampling.

## Séquencer

- **▶** lance la lecture, **●** active l'enregistrement live : ce que tu joues
  en mode sons ou jouer s'écrit dans le pattern, calé sur le pas le plus proche.
- Le bouton métronome ajoute un clic sur chaque temps (il n'est pas enregistré).
- En mode **pas**, la rangée de numéros choisit la piste, et le menu « 16 pas ▾ » change la longueur (8 à 64 pas) et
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

## Projets

Au lancement : « reprendre » (dernier projet), « + nouveau projet » (avec un nom)
ou la liste. Appui long sur un projet : renommer, dupliquer, supprimer.
Dans Réglages > Projet : nom, Enregistrer, Enregistrer sous…, Mes projets.
Ton ancien projet est rangé sous « mon projet ».

## Import

L'explorateur s'ouvre dans le dossier de l'ancien sample du pad choisi, sinon
dans le dernier dossier utilisé.

## Sauvegarde

Le projet (Documents/Projets/…) se sauvegarde tout seul quelques secondes après chaque modification
et quand l'app passe en arrière-plan. Les samples (CAF 32 bits flottants) et le
fichier `journal.txt` sont visibles dans Fichiers > Sur mon iPhone > Sampler.
Si quelque chose plante, envoie-moi le contenu de `journal.txt`.

## Pas encore dans cette version

Probabilité et micro-timing, mode chanson
éditable, export WAV et stems pour FL Studio,
interpolation sinc (la lecture utilise pour l'instant une interpolation de
Hermite à 4 points), mètre LUFS.
