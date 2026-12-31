# Protocole d'essais sur iPhone et sur route

Ce protocole couvre ce que ni la CI ni le simulateur ne peuvent démontrer. **Aucun de ces essais n'a encore été réalisé.**

Trois questions distinctes, à ne pas mélanger :

1. L'application se comporte-t-elle correctement sur un véritable iPhone ? (partie A)
2. Que valent les positions reçues par cet iPhone ? (partie B)
3. Avec quelle exactitude l'instrument mesure-t-il ? (partie C)

Pour chaque essai, noter : modèle d'iPhone, version d'iOS, révision de l'application, date, support, et garder le journal JSONL.

**Sécurité.** Un passager manipule le téléphone, jamais le conducteur.

## A. Comportement sur l'appareil (à pied ou à l'arrêt, environ 1 h 30, hors A15)

| N° | Essai | Attendu |
|---|---|---|
| A1 | Premier START, autoriser avec position exacte | La session démarre dès l'autorisation |
| A2 | START avec position exacte désactivée, puis refuser | « POSITION EXACTE REQUISE », pas de session |
| A3 | START avec localisation refusée | Explication et accès à Réglages, pas de session |
| A4 | Marcher 200 m d'un pas vif, verrouiller à mi-parcours | La distance continue de croître, indicateur système visible |
| A5 | Session active 10 min sans toucher l'écran, puis en pause 10 min | L'écran reste allumé dans les deux cas |
| A6 | Recevoir un appel pendant une session | Pas de trou dans le journal |
| A7 | Fermer l'application en session, marcher 100 m, rouvrir | En pause, « SESSION INTERROMPUE », les 100 m ne sont pas comptés |
| A8 | Redémarrer l'iPhone en session | Comme A7 |
| A9 | Mode avion et poche métallique ou sous-sol pendant 30 s | « GPS PERDU » après 10 s, « DISTANCE NON MESURÉE » |
| A10 | Retirer l'autorisation dans Réglages en session, puis la rendre | « GPS NON AUTORISÉ », aucune distance ajoutée ; la mesure repart seule, ou l'application revient en pause si iOS l'a fermée |
| A11 | Rotation dans les deux sens pendant la mesure | Compteurs inchangés, écran complet |
| A12 | START, pause, reprise, corrections avec des gants | Aucune erreur de commande sur 20 appuis |
| A13 | Lecture en plein soleil, puis de nuit, à 80 cm | Partiel lisible d'un coup d'œil |
| A14 | Terminer, retrouver la trace dans Fichiers, l'exporter | JSONL et GPX présents, GPX lisible dans un autre outil |
| A15 | Session de 3 h écran allumé, sur chargeur | Pas d'arrêt, journal continu ; noter la batterie et la température |
| A16 | Véhicule arrêté 10 min, réception médiocre : sous un pont, entre deux immeubles, dans un garage ouvert | 0 m. **Essai le plus important** : sans vitesse fiable, le filtre peut compter des centaines de mètres ([batterie](../conformite/batterie_t1_t10.md)). S'il compte, « DISTANCE INCERTAINE » doit s'afficher |
| A17 | Avancer l'heure de l'iPhone de 2 min, démarrer une session et marcher ; recommencer en la reculant | Mesure en 3 s environ, puis distance normale |
| A18 | Changer l'heure pendant une session | La distance continue ; au plus quelques secondes perdues |
| A19 | En roulant, laisser le menu OPTIONS ouvert 10 s, puis choisir « Réinitialiser total » | Le menu reste stable, le bon élément répond |
| A20 | VoiceOver : lire les compteurs, remettre le partiel à zéro, corriger de +10 m, ouvrir OPTIONS en explorant l'écran du doigt | Tout est annoncé et utilisable |

## B. Positions reçues (environ 1 h)

L'équivalence des moteurs Android et iOS est démontrée sur des entrées identiques. Deux téléphones, eux, ne reçoivent jamais les mêmes positions.

1. Poser l'iPhone et le téléphone Android sur le même support, sessions démarrées ensemble.
2. Parcourir 10 km variés : ville, route, arrêts aux feux.
3. Comparer les deux journaux : cadence, précision annoncée, vitesse à l'arrêt, trous, sort des positions (`ios_admission`). Les positions non mesurées figurent au journal, avec leur date et leur précision.

À vérifier en priorité, car le filtre a été réglé sur des positions Android :

| Point | Pourquoi |
|---|---|
| Cadence de 1 Hz ou plus, et positions espacées d'environ 1 s une fois mesurées | Plus lente, elle retarde la détection du départ ; plus rapide, le surplus est écarté (A-9) |
| Aucune date redonnée par deux positions différentes | iOS refuse la seconde ; à relever, car sa fréquence est inconnue |
| Vitesse fournie avec chaque position | Sans elle, sous-comptage à basse vitesse et « GPS DÉGRADÉ » |
| Vitesse sous 0,5 m/s à l'arrêt | C'est elle qui bloque la dérive |
| « DISTANCE INCOMPLÈTE » absente des 5 premiers kilomètres d'un trajet sans incident, présente après un tunnel | Au-delà, trois des sept trajets rejoués la déclenchent, à raison. Les seuils de l'alerte viennent de sept trajets enregistrés sur Android ; noter chaque affichage et son motif apparent |
| Total inchangé après 10 min moteur tournant à l'arrêt | Dérive attendue : moins de 5 m |
| `BestForNavigation` sans recalage visible sur la route | La trace doit suivre les écarts réels, pas l'axe de la carte |

## C. Exactitude (plusieurs sorties)

**Référence.** Une distance connue mieux que la mesure à juger : bornes kilométriques, base étalonnée de rallye ou piste d'athlétisme. Un compteur de voiture n'est pas une référence : son erreur atteint plusieurs pour cent.

| Parcours | Répétitions |
|---|---:|
| Route dégagée, 10 km | 5 |
| Ville avec arrêts, 5 km | 5 |
| Forêt ou vallée, 5 km | 5 |
| Lacets serrés, 5 km | 5 |
| Vitesse inférieure à 10 km/h, 500 m | 5 |

Procédure : calibration à 1,000, remise à zéro véhicule arrêté sur le repère de départ, lecture véhicule arrêté sur le repère d'arrivée, sans correction manuelle.

Pour chaque parcours, calculer l'écart moyen et l'écart-type en pour cent. L'écart moyen se corrige par la calibration ; l'écart-type, non : c'est la vraie limite de l'instrument.

**Critères à fixer avant la première sortie**, et à ne pas modifier ensuite. Point de départ proposé, à ajuster selon l'usage visé : écart-type inférieur à 0,5 % sur route et à 1 % en ville.

Réussir la partie C donne une exactitude constatée sur un appareil. Ce n'est pas une certification métrologique.

## Compte rendu

Un fichier par campagne : `docs/validation/AAAA-MM-JJ_<appareil>.md`, avec le tableau des essais, les écarts et les journaux. Reporter ensuite les lignes « Terrain » concernées dans la [matrice](../conformite/matrice.md).
