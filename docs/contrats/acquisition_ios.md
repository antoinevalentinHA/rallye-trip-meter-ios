# Contrat d'acquisition iOS

Traduit pour Core Location les obligations de LocationEngine et de DistanceEngine. Code : `App/Sources/LocationSource.swift`, `Packages/TripMeterCore/Sources/TripMeterCore/Acquisition/`.

## 1. Autorisations

| Situation | Comportement |
|---|---|
| Jamais demandée | START la demande. La session ne démarre qu'une fois l'autorisation accordée. |
| « Lorsque l'app est active », position exacte | Suffisant, écran verrouillé compris (§2). L'autorisation « Toujours » n'est jamais demandée. |
| Position approximative | Refusée : l'incertitude se compte en kilomètres. La position exacte est demandée pour la session. En cas de refus, la session ne démarre pas. |
| Refusée, restreinte ou service coupé | La session ne démarre pas. Un message explique pourquoi et ouvre Réglages. |
| Retirée pendant une session | « GPS NON AUTORISÉ » reste affiché. La pause et l'arrêt restent possibles, la reprise non. Si elle est rendue, l'acquisition repart seule. |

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

Chaque position passe ces contrôles, dans cet ordre, avant d'atteindre le filtre. Le résultat est inscrit au journal (`ios_admission`).

| Contrôle | Seuil | Résultat |
|---|---|---|
| Coordonnées ou précision invalides | | refus `INVALID_COORDINATES` |
| Position trop ancienne ou datée du futur | plus de 5 s | refus `STALE_LOCATION` |
| Position datée d'avant START ou REPRISE | | refus `STALE_LOCATION` |
| Relecture exacte de la dernière position admise | | `DUPLICATE`, sans effet sur le filtre |
| Précision insuffisante | plus de 30 m | refus `ACCURACY_TOO_POOR` |
| Date égale ou antérieure à la dernière position admise | | refus `NON_MONOTONIC_TIMESTAMP`, sauf recul d'horloge (A-5) |
| Écart avec la dernière position admise | plus de 10 s | admise, mais comme nouvelle référence |
| Trop proche de la dernière position mesurée | moins de 900 ms | `BETWEEN_SAMPLES` : prouve que le GPS reçoit, mais n'est pas mesurée |
| Aucun des cas précédents | | `MEASURED`, transmise au filtre |

**A-3.** Une position refusée ne modifie ni les compteurs, ni l'ancre du filtre, ni la référence de temps.

**A-4.** Core Location rejoue souvent sa dernière position connue au démarrage. Datée d'avant START ou REPRISE, elle n'est jamais comptée, même récente.

**A-5.** L'heure de l'iPhone n'est pas fiable : un équipage la règle parfois sur l'heure officielle du rallye.
- Si les positions paraissent toutes périmées mais que leurs dates avancent régulièrement, l'écart est reconnu en 3 s puis compensé.
- Une position en cache ou un lot livré en retard n'ont pas ces dates régulières et restent refusés.
- Si l'heure recule en route, la position suivante devient la nouvelle référence : le compteur ne se fige pas.

**A-9.** Le filtre ne reçoit jamais plus d'une position par 900 ms. Il a été réglé sur des positions espacées d'une seconde. À 2 Hz, il prendrait une marche rapide pour du surplace et perdrait 21 % de la distance (essai T10).

## 5. Ruptures de référence

| Cause | Machine à états | Distance |
|---|---|---|
| Départ d'une session | repart à l'arrêt | rien n'est rattrapé |
| Reprise, trou de plus de 10 s, perte du GPS, changement d'heure, nouveau parcours | conservée | rien n'est rattrapé |

La machine est conservée à la reprise, comme sur Android : la remettre à l'arrêt ferait attendre 8 positions à un véhicule qui roule déjà.

**A-6.** Après une rupture, la première position admise ne sert que de référence.

## 6. Surveillance

La perte du signal se constate sur une horloge monotone, qui avance aussi pendant la veille : un GPS muet n'émet aucun événement.

| État affiché | Condition |
|---|---|
| GPS RECHERCHE | aucune position exploitable depuis le début |
| GPS OK | précision de 15 m ou mieux |
| GPS DÉGRADÉ | précision entre 15 et 30 m, ou aucune vitesse fournie depuis plus de 5 s |
| GPS INVALIDE | dernière position refusée pour sa précision ou ses coordonnées, et aucune bonne position depuis plus de 3 s |
| GPS PERDU | aucune position exploitable depuis plus de 10 s |

Sans vitesse, le filtre exige un déplacement supérieur à l'incertitude de la position : il compte moins à basse vitesse. D'où le statut DÉGRADÉ.

**A-7.** En session active, dès que le GPS n'est ni OK ni DÉGRADÉ, l'écran annonce « DISTANCE NON MESURÉE ».

**A-8.** Au-delà de 3 s sans position admise, la vitesse affichée est « — », pas la dernière connue.
