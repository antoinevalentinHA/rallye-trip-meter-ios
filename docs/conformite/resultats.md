# Résultats de conformité Android/iOS

Ce que donne la comparaison, et ce qu'elle permet d'affirmer. Le tableau complet, scénario par scénario, est produit à chaque exécution de la [CI](https://github.com/antoinevalentinHA/rallye-trip-meter-ios/actions/workflows/coeur.yml) ; il se régénère aussi en local ([procédure](../developpement.md)).

## Méthode

Le code Kotlin du [commit de référence](../references.md) est compilé tel quel et exécuté sur 61 scénarios : 11 enregistrements réels (arrêt, marche, voiture), un enregistrement synthétique d'origine, la sortie du 16 juin rejouée avec sa pause, la batterie T1 à T10 et M4, des cas limites et 12 suites aléatoires. Les [tolérances](tolerances.md) ont été fixées avant la première comparaison.

| Comparaison | Qui calcule le résultat attendu |
|---|---|
| **Moteur seul** | Le code Android, avec exactement les mêmes entrées |
| **Application complète** | Un programme Python indépendant, écrit d'après le [contrat d'acquisition](../contrats/acquisition_ios.md), décide quelles positions sont mesurables. Le code Android calcule ensuite les distances à partir de celles-là seulement. |

À chaque événement, le banc compare l'état de session, le verdict, la machine à états, ses compteurs, l'ancre, le centre, la distance ajoutée, les deux totaux, les textes affichés et le sort de chaque position. Il échoue aussi si des références manquent. Des tests altèrent une seule valeur d'une référence et vérifient que le banc le voit.

## 1. Le moteur est équivalent

| Contrôle | Volume | Écart |
|---|---:|---:|
| Décisions et états | 38 022 événements | **aucun** |
| Distances et textes affichés | 27 242 événements | au plus 3 × 10⁻¹¹ m, soit 7 % de la tolérance |
| Nombres écrits (JSONL, GPX, écran) | 3 020 | **aucun** |
| Journaux réels réencodés et GPX produits | 12 | **aucun**, à l'octet près |
| Fichiers écrits par iOS et relus par le code Android | 3 JSONL, 3 GPX | aucun rejet, total retrouvé |

Sur des entrées identiques, les deux moteurs prennent les mêmes décisions. Le scénario d'endurance n'écrit ses distances que tous les 100 événements ; ses décisions sont toutes comparées.

## 2. L'application complète fait ce que son contrat annonce

37 621 événements de 60 scénarios, **aucune divergence** avec la référence indépendante. Le scénario restant contient des positions sans date, ce que Core Location ne produit jamais.

Autour du même moteur, iOS applique des règles que le code Android n'applique pas encore. Leur effet sur les enregistrements réels :

| Enregistrement réel | Android | iOS | Écart | Cause |
|---|---:|---:|---:|---|
| Route, 12 juin | 6 703,3 m | 6 708,2 m | +4,9 m | position périmée au départ |
| Ville, 12 juin, 14 h 04 | 2 140,1 m | 2 149,8 m | +9,7 m | position périmée au départ |
| Ville, 12 juin, 14 h 26 | 1 841,8 m | 1 843,2 m | +1,5 m | position périmée au départ |
| Ville, 12 juin, 8,20 km au compteur | 7 988,5 m | 7 988,5 m | 0 | |
| Ville, 15 juin, référence 7,8 km | 7 708,3 m | 7 721,3 m | +13,0 m | position périmée au départ |
| Ville, 16 juin, avec sa pause | 7 706,4 m | 7 703,0 m | −3,3 m | position livrée deux fois, reprise |
| Marche, 13 juin, référence 533 m | 300,1 m | 300,1 m | 0 | |
| Marche, 15 juin, référence 784 m | 787,7 m | 540,6 m | **−247,0 m** | position en cache, voir [D-04](divergences.md) |
| Arrêt, 11 juin (deux enregistrements) | 0 m | 0 m | 0 | |

Écarts voulus sur les scénarios de contrat :

| Scénario | Android | iOS | Distance réellement mesurable |
|---|---:|---:|---:|
| Pause en roulant, aucun signal pendant la pause | 1 920 m | 1 785 m | 1 785 m |
| Arrêt puis nouvelle session en roulant | 1 950 m | 1 785 m | 1 785 m |
| Trou de réception de 120 s | 2 880 m | 2 380 m | 2 380 m |
| Marche rapide livrée à 2 Hz | 354 m | 450 m | 450 m |
| Positions périmées en roulant | 840 m | 765 m | 765 m |
| Trois départs lancés, avec position en cache | 2 434 m | 2 175 m | 2 175 m |
| Remises à zéro pendant trois départs | 900 m | 825 m | 825 m |

## 3. Ce que cela ne démontre pas

- **Les positions reçues.** Un iPhone et un téléphone Android posés côte à côte ne reçoivent pas les mêmes. Seul un essai avec les deux appareils peut le mesurer.
- **L'arrêt sans vitesse fiable.** Les deux moteurs peuvent alors compter des kilomètres sans bouger : [batterie T1 à T10](batterie_t1_t10.md).
- **L'exactitude.** Deux moteurs identiques partagent leurs erreurs. Sur les deux marches enregistrées, le filtre compte environ 31 % et 44 % de moins que la référence. Les compteurs de voiture servant de référence aux autres trajets ne sont pas des étalons.

Ces deux questions relèvent du [protocole d'essais](../validation/protocole_terrain.md).
