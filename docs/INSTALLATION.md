# Installer le sampler sur ton iPhone, depuis Windows

Le chemin complet : ton PC envoie le code sur GitHub, un Mac de GitHub compile
l'appli et produit un fichier `Sampler.ipa`, puis Sideloadly signe ce fichier
avec ton Apple ID gratuit et l'installe sur l'iPhone.

## Étape 1. Préparer le PC (une seule fois)

1. Installe **Git for Windows** : https://git-scm.com/download/win (options par défaut).
2. Crée un compte sur https://github.com si ce n'est pas fait.
3. Dans un terminal (Git Bash ou PowerShell), configure ton identité :
   ```
   git config --global user.name "Ton pseudo"
   git config --global user.email "ton-email-github"
   ```

## Étape 2. Créer le dépôt et envoyer le code

1. Sur github.com, clique **New repository**. Nom : `sampler`. Coche
   **Private**. Ne coche aucune case d'initialisation (pas de README, pas de .gitignore).
2. Décompresse le dossier `sampler` fourni où tu veux, par exemple `C:\dev\sampler`.
3. Dans un terminal ouvert dans ce dossier :
   ```
   git init -b main
   git add .
   git commit -m "Squelette du sampler"
   git remote add origin https://github.com/TON-PSEUDO/sampler.git
   git push -u origin main
   ```
   Windows ouvre une fenêtre de connexion GitHub au premier push : accepte.

Vérifie que le dossier `.github/workflows` est bien parti (il commence par un
point, certains explorateurs le cachent).

## Étape 3. Récupérer le .ipa

1. Sur la page du dépôt, onglet **Actions**. Le workflow **Build IPA** démarre
   tout seul à chaque push sur `main`. Tu peux aussi le lancer à la main avec
   **Run workflow**.
2. Attends la coche verte (environ 5 minutes).
3. Clique sur le run, puis en bas dans **Artifacts**, télécharge `Sampler-ipa`.
   C'est un .zip : décompresse-le pour obtenir `Sampler.ipa`.

Si le run est rouge, ouvre l'étape en échec et copie-moi les dernières lignes du log.

**Minutes gratuites** : un dépôt privé a 2 000 minutes d'Actions par mois, mais
une minute sur Mac en compte 10. Ça fait environ 200 minutes de Mac, soit à peu
près 40 compilations par mois. Un dépôt public n'a pas de limite, mais tout le
monde verrait le code.

## Étape 4. Préparer l'iPhone (une seule fois)

1. Active le **Mode développeur** : Réglages > Confidentialité et sécurité >
   Mode développeur. L'iPhone redémarre. Si l'option n'apparaît pas, elle
   apparaîtra après la première installation par Sideloadly.

## Étape 5. Installer avec Sideloadly

1. Installe **iTunes** et **iCloud** depuis le site d'Apple (les versions
   « hors Microsoft Store » recommandées par Sideloadly), puis **Sideloadly** :
   https://sideloadly.io
2. Branche l'iPhone en USB-C, déverrouille-le et accepte « Faire confiance à cet ordinateur ».
3. Dans Sideloadly : glisse `Sampler.ipa` dans la fenêtre, choisis ton iPhone,
   entre ton Apple ID, puis **Start**. Le mot de passe sert à demander un
   certificat gratuit à Apple, il n'est pas envoyé ailleurs.
4. Sur l'iPhone : Réglages > Général > VPN et gestion de l'appareil > ton
   Apple ID > **Faire confiance**.
5. Lance **Sampler** et tape sur les pads. Le haut de l'écran affiche la
   fréquence (48 000 Hz attendu) et la taille du buffer audio.

Avec un Apple ID gratuit, l'appli expire au bout de 7 jours : refais l'étape 5
avec le même .ipa (tes données sont conservées si tu réinstalles par-dessus).
Pour éviter ça, SideStore peut renouveler l'appli depuis l'iPhone ; on le
mettra en place plus tard.

## À chaque nouvelle version

Dans PowerShell, depuis le dossier du dépôt :
```powershell
git add -A
git commit -m "Ce qui a changé"
git push
```
Puis étapes 3 et 5. Réinstaller par-dessus avec Sideloadly garde tes samples et
ton projet, tant que l'identifiant de l'appli (com.axel.sampler) ne change pas.
