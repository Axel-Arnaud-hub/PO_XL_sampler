# Sampler

Sampler iOS perso inspiré du PO-33, pour iPhone 16.

- `Sources/App` : interface SwiftUI et lien avec AVAudioEngine.
- `Sources/Core` : moteur audio temps réel en C++ (aucune allocation ni verrou dans le thread audio).
- `project.yml` : description du projet, transformée en `.xcodeproj` par XcodeGen pendant la compilation.
- `.github/workflows/build-ipa.yml` : compile sur un Mac de GitHub et produit `Sampler.ipa`.
- `docs/INSTALLATION.md` : guide pas à pas depuis Windows.

Version 0.1 : 16 pads (kick, snare, hats, et 12 notes de basse en la mineur
pentatonique) synthétisés en 48 kHz float, pour valider toute la chaîne
compilation, installation et son. Les samples arrivent ensuite.
