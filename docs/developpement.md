# Compiler et qualifier

## Le cœur, sous Linux ou macOS

Swift 6.0 ou plus.

```sh
swift test --package-path Packages/TripMeterCore
swift run -c release --package-path Packages/TripMeterCore tripmeter-conformance conformance --report reports/conformite.md
python3 tools/tracabilite.py
tools/mutation.py --jobs 4 --report reports/mutation.md
```

La dernière commande modifie des copies du code, jamais le dépôt.

## Les références Android

Il faut `kotlinc` 2.2 et un JDK 21. Le script télécharge le commit épinglé, compile son code, recalcule les traces et les compare aux fichiers versionnés.

```sh
conformance/verifier_reference.sh
```

Après un changement de scénario : `python3 conformance/tools/generate_scenarios.py`, puis régénérer `golden/` avec les commandes de ce script. Une référence ne se modifie jamais à la main.

## L'application, sous macOS

Xcode 16 ou plus.

```sh
tools/simulateur.sh compiler      # d'abord
tools/simulateur.sh unitaires     # cœur, conformité et modèle de l'application, sur iOS
tools/simulateur.sh interface     # parcours réels, position simulée à 15 m/s
tools/simulateur.sh dispositions  # petit et grand iPhone
tools/simulateur.sh captures      # images dans reports/captures/
```

## Chaînes GitHub Actions

| Chaîne | Exécuteur | Rôle |
|---|---|---|
| Cœur et conformité | Linux | traçabilité, références recalculées, tests, banc, relecture croisée des fichiers |
| Application iOS | macOS | compilation, tests sur simulateur, captures, banc avec la bibliothèque mathématique d'Apple |
| Mutation | Linux | chaque règle critique violée doit faire échouer un test |

Les rapports et captures sont joints à chaque exécution.

## Avant de fusionner

- Les trois chaînes sont vertes.
- Un changement de comportement est inscrit dans la [matrice](conformite/matrice.md) ou le [registre des divergences](conformite/divergences.md).
- Une tolérance ne s'élargit jamais pour faire passer un essai : voir [tolérances](conformite/tolerances.md).
