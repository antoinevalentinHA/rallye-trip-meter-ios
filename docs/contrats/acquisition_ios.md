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
| Position datée d'avant START, REPRISE ou NOUVEAU PARCOURS | | refus `STALE_LOCATION` |
| Relecture exacte de la dernière position admise | | `DUPLICATE`, sans effet sur le filtre |
| Précision insuffisante | plus de 30 m | refus `ACCURACY_TOO_POOR` |
| Date égale ou antérieure à la dernière position admise | | refus `NON_MONOTONIC_TIMESTAMP`, sauf recul d'horloge (A-5) |
| Écart avec la dernière position admise | plus de 10 s | admise, mais comme nouvelle référence |
| Trop proche de la dernière position mesurée | moins de 900 ms | `BETWEEN_SAMPLES` : prouve que le GPS reçoit, mais n'est pas mesurée |
| Aucun des cas précédents | | `MEASURED`, transmise au filtre |

**A-3.** Une position refusée ne modifie ni les compteurs, ni l'ancre du filtre, ni la référence de temps.

**A-4.** Core Location rejoue souvent sa dernière position connue au démarrage. Datée d'avant START, REPRISE ou NOUVEAU PARCOURS, elle n'est jamais comptée, même récente.

**A-5.** L'heure de l'iPhone n'est pas fiable : un équipage la règle parfois sur l'heure officielle du rallye. L'application estime l'écart avec l'heure des positions, et s'en sert pour juger leur âge.
- L'écart vaut zéro à l'ouverture de l'application et reste connu d'une session à l'autre. Une position qui paraît venir du futur le relève aussitôt : aucune ne précède sa date.
- Il n'est abaissé que si, pendant 5 s, même la position livrée le plus vite a plus de 2 s de retard. En dessous, rien ne distingue un iPhone en avance d'une livraison lente.
- Dès que l'écart retenu dépasse 0,2 s, l'application suppose que la position la plus rapide a pu mettre 2 s à arriver, et juge toutes les positions 2 s plus anciennes. Elle perd ainsi 2 à 4 s de route à chaque START ou REPRISE en roulant, mais ne compte pas de distance roulée en pause. La perte s'ajoute à celles que l'alerte A-10 surveille.
- Au-delà de 5 s d'écart, toutes les positions paraissent périmées. Le flux est reconnu vivant si, pendant 3 s, ses dates avancent au rythme du temps écoulé, à 1,5 s près, sans silence de plus de 5 s. Une position en cache ou un lot livré en retard ne remplissent pas cette condition.
- Si l'heure recule en route, la dernière position admise paraît dater de plus d'une seconde dans le futur. La suivante devient alors la nouvelle référence : le compteur ne se fige pas.
- Si l'écart corrigé révèle que la référence datait d'avant START ou REPRISE, la position suivante la remplace.
- Si l'iPhone avance de plus de 2 s, les positions reçues dans les premières secondes du premier départ sont refusées, le temps de le constater.

Trois cas restent indiscernables d'un fonctionnement normal. Un iPhone en retard d'une durée inférieure au délai de livraison paraît à l'heure : la distance roulée pendant ce retard, juste avant une REPRISE, est comptée (25 m à 90 km/h pour 1 s, 50 m au plus). Des positions toutes livrées avec plus de 2 s de retard font compter de même ce qui dépasse 2 s, et une heure reculée quelques secondes avant une REPRISE jusqu'à 1,5 s de route.

**A-9.** Le filtre ne reçoit jamais plus d'une position par 900 ms. Il a été réglé sur des positions espacées d'une seconde. À 2 Hz, il prendrait une marche rapide pour du surplace et perdrait 21 % de la distance (essai T10). Si l'iPhone livre plus d'une position par seconde, la vitesse sous laquelle rien n'est compté passe de 1,4 à 1,56 m/s.

## 5. Ruptures de référence

| Cause | Machine à états | Distance |
|---|---|---|
| Départ d'une session | repart à l'arrêt | rien n'est rattrapé |
| Reprise, trou de plus de 10 s, perte du GPS, changement d'heure, référence trop ancienne (A-5), nouveau parcours | conservée | rien n'est rattrapé |

La machine est conservée à la reprise, comme sur Android : la remettre à l'arrêt ferait attendre 8 positions à un véhicule qui roule déjà.

**A-6.** Après une rupture, la première position admise ne sert que de référence.

**A-10.** Une distance perdue est annoncée : « DISTANCE INCOMPLÈTE » reste affiché jusqu'à la prochaine commande de l'équipage. Si l'application est fermée pendant une session active, « SESSION INTERROMPUE » prend sa place. L'application compare ce que la vitesse reçue dit avoir été roulé à ce que le filtre a compté. La vitesse suit les virages et reste nulle quand la position dérive à l'arrêt. Les pertes s'additionnent pendant toute la session, pauses comprises. Chaque distance comptée en retire 1 %, l'écart ordinaire du compteur dans les virages, sans que le cumul descende sous zéro : une longue route sans perte n'excuse pas un tunnel. L'alerte s'affiche au-dessus de 30 m. Un nouveau parcours, ou la commande qui efface l'alerte, remet le cumul à zéro. Cette estimation ne modifie jamais les compteurs.

| Situation | Distance perdue retenue |
|---|---|
| Silence, changement d'heure, position aberrante, départ qui n'aboutit pas | durée multipliée par la vitesse moyenne avant et après |
| Segment compté en ligne droite par-dessus un virage ou un demi-tour | ce que la vitesse donne en plus, au-delà de 5 m |
| Retour près du point d'arrêt | l'aller et le retour, si la vitesse a atteint 4 m/s pendant ce mouvement ; en dessous, un téléphone posé donne les mêmes valeurs |
| De START, REPRISE ou NOUVEAU PARCOURS à la date de la première position | durée multipliée par la vitesse moyenne avant et après ; sans position dans les 3 s qui précèdent la commande, par la première vitesse reçue |
| REPRISE sans signal, puis plus de 10 s d'attente | déplacement depuis la dernière position connue, s'il dépasse 100 m |
| De la date de la dernière position à PAUSE ou à l'arrêt | durée multipliée par la dernière vitesse, plus le départ non confirmé |
| PAUSE ou arrêt après plus de 10 s sans aucune position, ni juste avant la phase | alerte dans tous les cas |
| Vitesse reçue nulle en roulant | déplacement de plus de 100 m en ligne droite sans rien compter |

Une vitesse absente est remplacée par la dernière reçue pendant 3 s, puis vaut zéro. Pour la première position, elle est remplacée par la suivante, si elle arrive dans les 3 s. Une vitesse inférieure à 0,5 m/s vaut zéro.

Le délai de livraison d'une position n'est pas une perte : la durée s'arrête à sa date, corrigée selon A-5. Si l'heure de l'iPhone est fausse, ce délai est inconnu : la perte est alors exagérée d'autant au départ, et sous-estimée à la PAUSE.

## 6. Surveillance

La perte du signal se constate sur une horloge monotone, qui avance aussi pendant la veille : un GPS muet n'émet aucun événement.

| État affiché | Condition |
|---|---|
| GPS RECHERCHE | aucune position exploitable depuis le début |
| GPS OK | précision de 15 m ou mieux |
| GPS DÉGRADÉ | précision entre 15 et 30 m, ou au moins 2 des 10 dernières positions mesurées sans vitesse |
| GPS INVALIDE | dernière position refusée pour sa précision ou ses coordonnées, et aucune bonne position depuis plus de 3 s |
| GPS PERDU | aucune position exploitable depuis plus de 10 s |

Sans vitesse, le filtre exige un déplacement supérieur à l'incertitude de la position. À 50 km/h et 15 m de précision, il ne compte presque plus rien. D'où le statut DÉGRADÉ.

**A-7.** En session active, dès que le GPS n'est ni OK ni DÉGRADÉ, l'écran annonce « DISTANCE NON MESURÉE ».

**A-8.** Au-delà de 3 s sans position admise, la vitesse affichée est « — », pas la dernière connue.

**A-11.** « DISTANCE INCERTAINE » s'affiche quand la vitesse reçue ne permet pas au filtre de distinguer un arrêt d'un déplacement lent : au moins 2 des 10 dernières positions mesurées n'ont pas de vitesse, ou au moins 4 en ont une comprise entre 0,5 et 1,56 m/s. Le filtre peut alors sous-compter ou, à l'arrêt, inventer une distance ([batterie T1 à T10](../conformite/batterie_t1_t10.md)). Sur les sept enregistrements réels en voiture, l'alerte occupe 0 à 6 % du temps, lors de passages au pas ; sur les deux marches lentes, réellement sous-comptées, plus de 80 %.
