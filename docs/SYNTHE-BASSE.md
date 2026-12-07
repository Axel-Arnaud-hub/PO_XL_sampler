# Le synthé de basse en 2 minutes

## Créer et jouer
1. Mode **sons** : touche un pad vide (de préférence 1 à 8, ce sont les pads mélodiques).
2. **éditer** > « synthé de basse ». Le preset hardbounce se charge.
3. Choisis un preset en haut. Touche la forme d'onde ou le mini-clavier pour écouter.
4. Ferme l'éditeur, passe en mode **jouer** : les 16 pads jouent la basse sur la gamme
   (tonique et gamme dans Réglages).
5. Pour séquencer : mode **pas**, choisis la piste du pad, allume les pas. Chaque pas
   reprend la dernière note jouée en mode jouer. Ou bien ● (enregistrement live) puis
   joue en mode jouer pendant la lecture.

## Les réglages, du plus utile au plus fin
| Réglage | Ce que ça fait | Astuce |
|---|---|---|
| **scie / carré / sinus** | le timbre de départ | scie = gras, carré = creux, sinus = 808 |
| **oct** | l'octave de base | −1 pour descendre très bas |
| **sub** | sinus propre sur la fondamentale, ajouté après la disto | monte-le pour du poids sans boue |
| **désaccord** | une 2e scie légèrement fausse | 20-30 cents = reese |
| **octave au-dessus** | couche une octave plus haut | ajoute de la présence sur petits haut-parleurs |
| **rebond de hauteur / vitesse** | la note démarre plus haut et retombe | court (10-30 ms) = "bounce", long (100+ ms) = dive 808 |
| **coupure** | ferme ou ouvre le filtre | bas = sourd, haut = brillant |
| **résonance** | accentue la coupure | au-delà de 50 %, ça siffle |
| **enveloppe / durée** | le filtre s'ouvre à l'attaque puis se referme | c'est le "wow" des basses bouncy |
| **enveloppe inversée** | le son monte puis coupe net | reverse bass, à placer juste avant le kick |
| **longueur / courbe** | durée de la note, tenue ou sèche | notes courtes = bounce, longues = reese |
| **drive** | saturation | 70-90 % pour hard techno et B3K |
| **niveau** | volume du synthé | la limite globale reste gérée par le clipper du master |

Les effets du pad (onglet **effets**) s'appliquent aussi : un sidechain sur les noires
fait respirer la basse avec le kick.

## Recettes
- **B3K** : preset B3K, notes en contretemps, alterne tonique et octave (do, do +8).
- **Reverse bass** : preset reverse bass sur le pas 3 de chaque temps (3, 7, 11, 15).
- **Reese** : notes longues, une par mesure, sidechain profondeur 60 %.

## v3 : réglages ajoutés
| Réglage | Ce que ça fait | Astuce |
|---|---|---|
| **fm** (onde) | deux opérateurs : porteuse à « fm ratio » x la note, modulée à la note | ratio 2, profondeur 20 % = basse ronde et creuse façon « nanana » ; l'enveloppe de filtre ouvre aussi la FM |
| **formant** (filtre) | deux passe-bande résonants (coupure et 2,6 x coupure) | voix « o / a » ; keytrack à 0 pour que la voyelle ne bouge pas |
| **gate** | durée de la note en pas (au lieu de ms) | 1,8 pas = tout le contretemps, la note s'arrête juste avant le kick, à tous les tempos |
| **decay / sustain / release** | enveloppe de volume tenue (decay sur off = ancienne courbe) | sustain 100 % = niveau plat, comme dans les exemples |
| **pre drive** | saturation avant le filtre | le filtre arrondit les harmoniques ajoutées, plus doux que le drive |

## Filtre du pad (section FILTER)
Le même filtre que sur les samples, après tout le synthé : à gauche passe-bas
(20 kHz → 30 Hz), à droite passe-haut (20 Hz → 20 kHz), plus la résonance.
Il s'ajoute au filtre du synthé : pratique pour enlever le sub d'une basse
(passe-haut) ou l'assombrir sans toucher au preset. Il est pris au début de
chaque note.

## Presets calés sur tes exemples
Mesurés sur le contretemps des trois extraits (fondamentale, poids de chaque harmonique,
éclat de l'attaque, durée), sans le kick.
- **hardbounce** (HORA 2:40, 160 BPM, notes G1 à C2) : scie dans un ladder très résonant
  à 190 Hz, l'enveloppe balaie la résonance (le « bounce »), saturation dure, note tenue
  sur tout le contretemps. Peu de fondamentale, beaucoup d'harmoniques 2 à 4.
- **1tbsp** (Dolly Destructiva, 150 BPM, notes C#2 à A#2) : sinus saturé en fuzz,
  fondamentale qui domine, grain d'harmoniques à -20 dB, niveau plat.
- **nanana** (Mietze Conte, 180 BPM, notes C#1 à A1) : FM ratio 2, la note la plus grave
  reste discrète, l'octave au-dessus porte le son, attaque un peu plus brillante.
