# Contrat d'acquisition iOS

Traduit pour Core Location les obligations de LocationEngine et de DistanceEngine. Code : `App/Sources/LocationSource.swift`, `Packages/TripMeterCore/Sources/TripMeterCore/Acquisition/`.

## 1. Autorisations

| Situation | Comportement |
|---|---|
| Jamais demandée | START la demande. La session ne démarre qu'une fois l'autorisation accordée. |
| « Lorsque l'app est active », position exacte | Suffisant, écran verrouillé compris (§2). L'autorisation « Toujours » n'est jamais demandée. |
| Position approximative | Refusée : l'incertitude se compte en kilomètres. La position exacte est demandée pour la session. En cas de refus, la session ne démarre pas. |
| Refusée, restreinte ou service coupé | La session ne démarre pas. Un message explique pourquoi et ouvre Réglages. |
| Retirée pendant une session | « GPS NON AUTORISÉ » reste affiché. La pause et l'arrêt restent possibles, la reprise non. |

**A-1.** Aucune session ne démarre ni ne reprend sans position exacte autorisée.

## 2. Réglages de Core Location

| Réglage | Valeur | Raison |
|---|---|---|
| `desiredAccuracy` | `BestForNavigation` en session, `Best` en pause | Meilleure précision quand on mesure, moindre consommation sinon |
| `distanceFilter` | aucun | Le filtre du cœur a besoin de toutes les positions, même à l'arrêt |
| `activityType` | `otherNavigation` | Véhicule. `automotiveNavigation` est écarté : il peut recaler la position sur la route |
| `pausesLocationUpdatesAutomatically` | non | iOS couperait la mesure lors d'un arrêt prolongé |
| `allowsBackgroundLocationUpdates` | oui, tant qu'une session existe | Sans lui, verrouiller l'écran suspend la mesure |
| `showsBackgroundLocationIndicator` | oui | Équivalent de la notification persistante d'Android (LE-12) |

**A-2.** L'acquisition tourne en session active et en pause, jamais à l'arrêt.

## 3. Conversion

- `horizontalAccuracy` négative ou coordonnées hors limites : position invalide.
- `speed` ou `speedAccuracy` négatives : vitesse **absente**, jamais 0. Le filtre traite ces deux cas différemment.
- L'horodatage est celui de la position, en millisecondes, pas l'heure de réception.

## 4. Admission

Chaque position passe ces contrôles, dans cet ordre, avant d'atteindre le filtre.

| Contrôle | Seuil | Effet |
|---|---|---|
| Coordonnées invalides | | refus `INVALID_COORDINATES` |
| Position trop ancienne (ou datée du futur) | plus de 5 s | refus `STALE_LOCATION` |
| Relecture exacte de la dernière position admise | | ignorée, sans effet sur le filtre |
| Précision insuffisante | plus de 30 m | refus `ACCURACY_TOO_POOR`, « GPS INVALIDE » |
| Horodatage non croissant | | refus `NON_MONOTONIC_TIMESTAMP`, sauf recul d'horloge |
| Écart avec la dernière position admise | plus de 10 s | admise, mais comme nouvelle référence |

**A-3.** Une position refusée ne modifie ni les compteurs, ni l'ancre du filtre, ni la référence de temps.

**A-4.** Core Location rejoue souvent sa dernière position connue au démarrage. Cette position n'est jamais comptée : c'est ce qui protège le début de session.

**A-5.** Un recul de l'heure de l'iPhone ne doit pas figer le compteur. Si la dernière position admise se retrouve dans le futur, la suivante devient la nouvelle référence.

## 5. Ruptures de référence

| Cause | Machine à états | Distance |
|---|---|---|
| Départ, reprise | repart à l'arrêt | rien n'est rattrapé |
| Trou de plus de 10 s, perte du GPS, changement d'heure, nouveau parcours | conservée | rien n'est rattrapé |

**A-6.** Après une rupture, la première position admise ne sert que de référence.

## 6. Surveillance

La perte du signal se constate sur une horloge monotone, qui avance aussi pendant la veille : un GPS muet n'émet aucun événement.

| État affiché | Condition |
|---|---|
| GPS RECHERCHE | aucune position exploitable depuis le début |
| GPS OK | précision de 15 m ou mieux |
| GPS DÉGRADÉ | entre 15 et 30 m |
| GPS INVALIDE | dernière position refusée |
| GPS PERDU | aucune position exploitable depuis plus de 10 s |

**A-7.** En session active, dès que le GPS n'est ni OK ni DÉGRADÉ, l'écran annonce « DISTANCE NON MESURÉE ».

**A-8.** Au-delà de 3 s sans position admise, la vitesse affichée est « — », pas la dernière connue.
