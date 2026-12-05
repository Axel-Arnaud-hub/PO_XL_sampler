# Sampler

Sampler iOS perso inspiré du PO-33, pour iPhone 16.

- `Sources/App` : interface SwiftUI, sampling, import, sauvegarde du projet.
- `Sources/Core` : moteur audio temps réel en C++ (lecture de samples, séquenceur, effets, limiteur). Aucune allocation ni verrou dans le thread audio.
- `Tests/test_core.cpp` : tests du moteur C++, compilables sur PC ou Mac.
- `project.yml` : description du projet, transformée en `.xcodeproj` par XcodeGen pendant la compilation.
- `.github/workflows/build-ipa.yml` : compile sur un Mac de GitHub et produit `Sampler.ipa`.
- `docs/INSTALLATION.md` : installation depuis Windows.
- `docs/UTILISATION.md` : mode d'emploi.

## Tester le moteur sur un ordinateur

```
g++ -std=c++20 -O2 -I Sources/Core Sources/Core/SamplerCore.cpp Sources/Core/KickSynth.cpp Tests/test_core.cpp -o test_core
./test_core
```
