# Registre des divergences

Ce qui distingue l'application iOS du code Android de référence, et pourquoi. Le moteur de filtrage prend les mêmes décisions sur toutes les entrées comparées ([résultats](resultats.md)). Une seule règle y a été ajoutée, D-01, pour des coordonnées qu'aucun GPS ne fournit.

## A. Le code Android s'écarte d'un contrat : iOS suit le contrat

| N° | Contrat | Android au commit de référence | iOS |
|---|---|---|---|
| D-02 | I-12, DE-10, TC-14, TC-16 | L'ancre du filtre survit à une pause. Si aucun tick n'arrive pendant la pause, la distance roulée est comptée à la reprise. | Nouvelle référence à chaque départ, reprise et nouveau parcours |
| D-03 | DE-11 à DE-13, LE-11, DE §8.4 | Un trou de réception est comblé par une ligne droite, sans limite de durée | Au-delà de 10 s, nouvelle référence |
| D-04 | DE §7.2, DE-25 | Une position en cache, livrée au départ, sert d'ancre et peut être créditée | Refus au-delà de 5 s d'ancienneté, et de toute position datée d'avant START ou REPRISE |
| D-05 | DE-06 | Aucune limite de précision | Refus au-delà de 30 m |
| D-06 | DE-17 | À l'arrêt, une position plus ancienne que la précédente compte comme un échantillon. En mouvement, elle devient l'ancre : le tronçon est compté deux fois (T8 : 840 m pour 765 m parcourus). | Refusée dans les deux cas |
| D-07 | LE-09, LE-04 | Pas de surveillance active de la perte du GPS | Perte constatée sur horloge monotone après 10 s |
| D-08 | I-17, TC-17 | Session active restaurée active | Restaurée en pause, avec une alerte |
| D-09 | TC-23, contrat fonctionnel §9 | Distance écrite toutes les 15 s | Toutes les 5 s |
| D-10 | TD-11 | Écran allumé en session active seulement | Aussi en pause |
| D-11 | DE-24, TD-12 | Dernière vitesse conservée à l'écran | 0 en pause et à l'arrêt, 0 sous 0,5 m/s, « — » si inconnue ou vieille de plus de 3 s |
| D-12 | Contrat fonctionnel §4.3, TripState §2 | Corrections du partiel désactivées à l'arrêt | Actives dans tous les états |
| D-13 | I-06, contrat fonctionnel §4.2 | Partiel remis à zéro pendant les huit premières secondes d'un départ : la distance déjà parcourue revient quand le départ est confirmé (+75 m à 45 km/h) | Cette distance est retirée du compteur remis à zéro. Les 15 premiers mètres, que le filtre ne distingue pas d'une dérive, ne le sont pas : jusqu'à 24 m de trop à vive allure. |
| D-01 | I-02 | Une coordonnée extrême peut produire une distance non finie, qui contaminerait le compteur | Segment rejeté |

D-04 a un effet visible sur un journal réel, la marche du 15 juin 2026 (référence 784 m). Sa première position date de 11 minutes avant le début de l'enregistrement. Android compte 257 m en ligne droite entre cette position et la première reçue en direct. Son écran affichait 799,9 m ; le journal rejoué donne 787,7 m. Sans ce segment, iOS affiche 540,6 m. L'accord apparent avec la référence ne démontre donc pas la précision du filtre à la marche : il masque un sous-comptage d'environ 31 %.

## B. Les contrats se contredisent ou se taisent

| N° | Point | Choix iOS |
|---|---|---|
| D-20 | START remet-il les compteurs à zéro ? Oui selon TripState §7.1 et TripController (`START_SESSION`). Non selon I-05 et TC-18, qui exigent une confirmation, et TripState §2.2, qui en fait un choix de l'utilisateur. | Il les conserve, comme Android : aucune donnée n'est effacée sans confirmation. « Nouveau parcours » les remet à zéro. **À arbitrer par le mainteneur.** |
| D-21 | « 10 s entre positions reçues » (LE §8.1) laisse passer une longue suite de positions inexploitables | Le délai se mesure entre positions admises, règle plus stricte |
| D-22 | START désactivé sans autorisation (TripDisplay §16.2, LE §9.4) | Le bouton reste touchable, explique le refus et ouvre Réglages. La session ne démarre pas. |
| D-23 | La même position livrée deux fois à l'arrêt compte pour deux échantillons sur Android | Ignorée. Effet sur la sortie du 16 juin : −2,9 m sur 5 474 m. |
| D-24 | STOP sur l'écran principal (TripDisplay §11.1), ou à l'écart des commandes rapides (TD-07, TD-25) ? | Dans le menu, avec confirmation, comme Android |
| D-25 | La calibration agit-elle seulement sur les distances à venir (TripState §5.9, I-16), ou sur toute la distance affichée (contrat fonctionnel §7.2, I-SEP) ? | Sur toute la distance affichée, comme Android. Conséquence : à 1,020, une correction de +100 m ajoute 102 m à l'écran. **À arbitrer par le mainteneur.** |
| D-26 | Une position rejetée ne devient jamais la référence (DE-05, I-19), ou l'ancre avance même sur rejet en mouvement (I-AVANCE-MOUV) ? | I-AVANCE-MOUV, comme Android : le contrat du filtre est le plus récent et ses tests l'imposent. Une position aberrante en mouvement devient donc l'ancre ; la suivante, trop loin d'elle, est rejetée à son tour, puis la mesure repart. **À arbitrer par le mainteneur.** |
| D-27 | RESET TOTAL efface le total et le partiel (TC-08, I-14, TripDisplay §12.1). Android a deux commandes : « Réinitialiser total », qui conserve le partiel, et « Nouveau parcours », qui efface les deux. | Les deux commandes d'Android. « Nouveau parcours » est la RESET TOTAL des contrats. |
| D-28 | Distance négligeable à moins de 3 m (DistanceEngine §10.2), ou planchers de 1,4 m et 2 m (contrat du filtre, §6) ? | Contrat du filtre, plus récent |
| D-29 | Cadence réduite en pause (LE §9.3) | Seule la précision demandée baisse : Core Location ne propose pas de réglage de cadence |

## C. Adaptations à iOS

| N° | Android | iOS |
|---|---|---|
| D-30 | Service au premier plan et notification (LE-12, LE-13) | Mode d'arrière-plan « localisation » et indicateur système |
| D-31 | Export dans `Download/gpslogs/` | Dossier de l'application dans Fichiers, et bouton de partage |
| D-32 | `tick_elapsed_ms` en heure murale | Horloge monotone |
| D-33 | | Huit clés JSONL `ios_…`, admises par la règle C2 ([liste](../contrats/cycle_de_vie_ios.md)) |
| D-34 | Trace dessinée sans tenir compte de la latitude | Proportions corrigées (à Bordeaux, l'est-ouest était étiré d'environ 40 %) |
| D-35 | Remise à zéro du partiel d'un simple toucher, sans indice | Même geste, décision produit d'origine, mais annoncé sur la carte (TD-25) |
| D-36 | `4.9E-324` pour le plus petit nombre dénormalisé | `5.0E-324`. Les deux textes désignent le même nombre. Aucune mesure ne peut l'atteindre ; la table de comparaison exclut les dénormalisés. |
| D-37 | Le service lit la dernière position une fois par seconde | Core Location les livre à son rythme : une position au plus est mesurée par 900 ms (A-9) |
| D-38 | La pause arrête le service, ferme le journal et l'exporte. Chaque reprise en ouvre un autre. | Le GPS reste actif en pause et un seul journal couvre la session. Il n'est publié qu'à l'arrêt. |
| D-39 | Position approximative acceptée | Refusée (A-1) |
| D-40 | Écran rafraîchi une fois par seconde | Trois fois, comme le demande TD-21 |
| D-41 | Pas d'alerte de sauvegarde, de journal, de signal dégradé ni de distance non mesurée | Bandeau d'alerte unique, la plus grave d'abord |
| D-42 | Une distance perdue en route, ou comptée sans vitesse fiable, s'affiche comme les autres | « DISTANCE INCOMPLÈTE » (A-10) et « DISTANCE INCERTAINE » (A-11). Le calcul est inchangé : l'écran dit seulement quand ne pas s'y fier. |

### Écarts de présentation avec TripDisplay

Android les partage, sauf mention contraire.

| Contrat | Écart |
|---|---|
| §9.2, §18 | Pas de réglage GPS ni d'historique (section D) |
| §10, §13.3 | Le partiel se remet à zéro en touchant sa carte, pas par un bouton central (D-35) |
| §11.2 | « REPRISE » au lieu de « RESUME » |
| §12.1 | Commandes dans « OPTIONS », sans sous-menu « SESSION » |
| §15 | Pas de message pour une commande sans effet : aucune n'est proposée dans un état où elle échouerait |
| §16.2 | START reste touchable sans autorisation (D-22, iOS seulement) |
| §17 | Coefficient à trois décimales, pas quatre |
| §19 | Thème clair ou sombre selon l'iPhone, sans priorité au sombre |
| §20 | Proportions voisines, sans être celles du contrat |
| §36 | Pas de message après une commande réussie : le compteur change et l'iPhone vibre (iOS) |
| §30 | Le coefficient se saisit par pas de 0,001 et 0,010 ; il n'est pas calculé à partir d'une distance de référence |

## D. Prévu par les contrats, absent des deux applications

Ces fonctions ne sont pas livrées dans la version Android de référence. Conformément au périmètre du portage, elles ne le sont pas non plus sur iOS :

- saisie d'une valeur exacte pour le partiel ou le total (SET_STAGE, SET_TOTAL) ;
- corrections ± du total (I-09, TC-11) ;
- historique des corrections (I-18, TC-19) ;
- annulation de la dernière action ;
- vitesse calculée entre deux positions quand le GPS n'en fournit pas (DE-24) : « — » s'affiche.
