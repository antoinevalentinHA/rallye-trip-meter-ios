# Compiler et qualifier

## Le cœur, sous Linux ou macOS

Swift 6.0 ou plus.

```sh
swift test --package-path Packages/TripMeterCore
swift run -c release --package-path Packages/TripMeterCore tripmeter-conformance conformance --report reports/conformite.md
python3 tools/tracabilite.py
tools/mutation.py --jobs 4 --report reports/mutation.md
```

La dernière commande modifie des copies du code, jamais le dépôt. Elle dure plusieurs minutes ; `--only texte` limite la campagne aux règles qui contiennent ce texte.

## Les références Android

Il faut `kotlinc` 2.2 ou plus et un JDK 21. Le script télécharge le commit épinglé, compile son code, recalcule tout et compare aux fichiers versionnés.

```sh
conformance/verifier_reference.sh               # échoue à la première différence
conformance/verifier_reference.sh --regenerer   # après un changement de scénario ou de règle d'acquisition
```

| Dossier de `conformance/` | Contenu | Produit par |
|---|---|---|
| `corpus/` | journaux réels copiés du dépôt Android | copie |
| `scenarios/` | entrées communes aux deux moteurs | `tools/generate_scenarios.py` |
| `golden/` | ce que fait le code Android | `android-reference/Harness.kt` |
| `application/` | sort attendu de chaque position dans l'application iOS | `tools/oracle_application.py` |
| `golden-application/` | ce que calcule le code Android à partir des seules positions mesurables | `android-reference/Harness.kt` |

Une référence ne se modifie jamais à la main. `oracle_application.py` est écrit d'après le [contrat d'acquisition](contrats/acquisition_ios.md), sans regarder le code Swift : une règle se change d'abord dans le contrat, puis dans les deux programmes.

## L'application, sous macOS

Xcode 16 ou plus ; Xcode 26 pour `interface`, car les simulateurs iOS 18 ne livrent [qu'une position](decisions.md).

```sh
tools/simulateur.sh compiler      # d'abord
tools/simulateur.sh unitaires     # cœur, conformité et modèle de l'application, sur iOS
tools/simulateur.sh interface     # parcours réels, position simulée à 15 m/s
tools/simulateur.sh petit         # disposition sur petit iPhone ; « grand » pour le grand
tools/simulateur.sh captures      # images dans reports/captures/
```

## Chaînes GitHub Actions

| Chaîne | Exécuteur | Rôle |
|---|---|---|
| Cœur et conformité | Linux | traçabilité, références recalculées, tests, banc, relecture croisée des fichiers |
| Application iOS | macOS | compilation, tests sur simulateur, captures, banc avec la bibliothèque mathématique d'Apple |
| Mutation | Linux | chaque règle critique violée doit faire échouer un test |

Les rapports et captures sont joints à chaque exécution. Les dernières captures sont aussi sur la branche `captures`.

## Avant de fusionner

- Les trois chaînes sont vertes.
- Un changement de comportement est inscrit dans la [matrice](conformite/matrice.md) ou le [registre des divergences](conformite/divergences.md).
- Une tolérance ne s'élargit jamais pour faire passer un essai : voir [tolérances](conformite/tolerances.md).
