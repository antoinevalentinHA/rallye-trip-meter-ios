# Rallye Trip Meter pour iPhone

Compteur de distance GPS pour rallyes au roadbook : partiel remis à zéro d'un toucher, total, vitesse, corrections de ±10 et ±100 m. Version iOS native de [Rallye Trip Meter pour Android](https://github.com/antoinevalentinHA/rallye-trip-meter-android), écrite en Swift et SwiftUI, sans dépendance externe.

| Portrait | Paysage |
|---|---|
| ![Session active en portrait](docs/captures/portrait-actif.png) | ![Session active en paysage](docs/captures/paysage-actif.png) |

*Captures de l'application en fonctionnement sur simulateur, position simulée à 15 m/s.*

**L'application n'a encore jamais été essayée sur un véritable iPhone ni sur la route.** Ce qui est démontré et ce qui ne l'est pas : [état du projet](docs/ETAT.md).

## Utilisation

- **START**, **PAUSE**, **REPRISE** : la mesure continue écran verrouillé.
- **Toucher le partiel** le remet à zéro. **−100, −10, +10, +100** le corrigent sans changer le total.
- **Options** : terminer la session, nouveau parcours, calibration, traces.
- « DISTANCE NON MESURÉE » s'affiche dès que le GPS ne permet plus de compter. Rien n'est rattrapé au retour du signal : corrigez le partiel au repère suivant.
- « DISTANCE INCOMPLÈTE » dit que plus de 30 m n'ont pas été comptés, « DISTANCE INCERTAINE » que la vitesse reçue ne suffit pas à distinguer un arrêt d'un déplacement lent.

L'application ne guide pas et n'affiche aucune carte. La trace d'un parcours se consulte une fois la session terminée.

## Installer

Il faut un Mac avec Xcode et un compte Apple : [procédure](docs/installation.md). L'application n'est pas sur l'App Store ([pourquoi](docs/distribution_app_store.md)).

## Comment la mesure est vérifiée

Le même parcours doit donner la même distance sur Android et sur iOS. En CI, le code Android d'origine est compilé et exécuté sur 83 scénarios, dont 11 enregistrements réels, puis chaque décision est comparée à celle du code Swift : [résultats](docs/conformite/resultats.md).

Cette équivalence ne dit rien de l'exactitude. Deux limites sont déjà connues : la marche lente est sous-comptée, et un véhicule arrêté peut compter si le GPS fournit une vitesse fausse. [Toutes les limites](docs/ETAT.md#limites-connues).

## Documentation

| Pour | Lire |
|---|---|
| Savoir ce qui marche, ce qui manque et ce qui reste à démontrer | [État](docs/ETAT.md) |
| Compiler, tester, comprendre la CI | [Développement](docs/developpement.md) |
| Connaître les règles de mesure | [Références](docs/references.md), [acquisition iOS](docs/contrats/acquisition_ios.md), [cycle de vie iOS](docs/contrats/cycle_de_vie_ios.md) |
| Vérifier une exigence | [Matrice](docs/conformite/matrice.md) |
| Comprendre un écart avec Android | [Divergences](docs/conformite/divergences.md) |
| Comprendre un choix technique | [Décisions](docs/decisions.md) |
| Essayer sur iPhone et sur route | [Protocole](docs/validation/protocole_terrain.md) |

## Organisation du dépôt

```
App/                      application : Core Location, SwiftUI, tests sur simulateur
Packages/TripMeterCore/   cœur : mesure, sessions, sauvegarde, journaux, sans dépendance à iOS
conformance/              code Android de référence, scénarios et traces attendues
tools/                    campagne sur simulateur, mutation, traçabilité
```

## Licence

GPL-3.0-or-later, comme l'original. Copyright (C) 2026 Antoine VALENTIN. Texte intégral : [LICENSE](LICENSE). Pour contribuer : [CONTRIBUTING.md](CONTRIBUTING.md).
