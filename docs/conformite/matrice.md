# Matrice de conformité

Une ligne par exigence normative. Les textes d'origine sont dans [`exigences.tsv`](../references/exigences.tsv), extraits des [contrats de référence](../references.md). `tools/tracabilite.py` vérifie en CI qu'aucune exigence ne manque et que les tests cités existent.

| Statut | Sens |
|---|---|
| Démontré | Test automatique. Son titre porte l'identifiant (`grep -r "DE-06"`), ou il est cité ici. |
| Simulateur | Constaté dans l'application en fonctionnement, par un test d'interface |
| Structure | Garanti par la construction du code et relu, sans test dédié |
| Adapté | Exigence propre à Android, transposée ou interprétée |
| Partiel | Une partie seulement est satisfaite |
| Non livré | Fonction absente aussi de la version Android de référence |
| Terrain | Ne peut se constater que sur un véritable iPhone |

**Aucune ligne ne vaut validation sur appareil réel ni certification métrologique.** Voir le [protocole d'essais](../validation/protocole_terrain.md).

## LocationEngine

| Exigence | Statut | Preuve |
|---|---|---|
| LE-01, LE-02, LE-08, LE-08b, LE-10 | Structure | `CoreLocationSource` transmet des `RawLocationFix` et n'a accès ni à l'état ni aux compteurs |
| LE-03 | Démontré | « T10 : à 0,5 Hz comme à 1 Hz », « LE-11 : plus de 10 s entre deux positions exploitables » |
| LE-04, LE-05, LE-06, LE-09, LE-11, LE-14, LE-16 | Démontré | |
| LE-07 | Partiel | Toute position admise, imprécise ou invalide est horodatée. Une position périmée, relue ou plus ancienne que la précédente ne l'est pas : elle ne prouve pas que le GPS reçoit. |
| LE-12 | Adapté | D-30. Arrière-plan : `test2_ArrierePlanEtFermeture` sur simulateur. Écran verrouillé : terrain. |
| LE-13 | Adapté | D-30. « Déclarations sans lesquelles l'acquisition serait refusée ou suspendue » |
| LE-15 | Adapté | Les délais utilisent une horloge monotone. Core Location ne date ses positions qu'en heure murale : un recul est détecté (A-5). |

## DistanceEngine

| Exigence | Statut | Preuve |
|---|---|---|
| DE-01 | Structure | Le filtre est une fonction pure qui rend un incrément |
| DE-02, DE-03, DE-04, DE-06, DE-07, DE-08, DE-09, DE-10, DE-11, DE-12, DE-13, DE-14, DE-15, DE-16, DE-18, DE-21, DE-22, DE-25 | Démontré | |
| DE-05 | Partiel | Vrai pour toute position refusée à l'admission (A-3) et à l'arrêt. En mouvement, une position rejetée par le filtre devient l'ancre, comme l'exige I-AVANCE-MOUV (D-26). |
| DE-17 | Adapté | « DE-17 : horodatage non croissant refusé ». Exception : après un recul de l'heure de l'iPhone, la mesure repart d'une nouvelle référence (A-5). |
| DE-19, DE-20 | Adapté | Les verdicts d'Android et le sort donné à chaque position (`ios_admission`) remplacent les 4 décisions du contrat. « chaque position ou silence en session active donne exactement un tick motivé » |
| DE-23 | Adapté | La vitesse affichée ne dépend pas du verdict : elle est nulle sous 0,5 m/s (DE-24) |
| DE-24 | Partiel | Vitesse native et plancher démontrés. La vitesse calculée de secours n'est pas livrée, comme sur Android ; un tiret s'affiche. |

## GpsAccumulationFilter

| Exigence | Statut | Preuve |
|---|---|---|
| I-VERDICT, I-GEL-ARRÊT, I-AVANCE-MOUV, I-CRÉDIT-DÉPART, I-RETOUR-ARRÊT, I-DÉMARRAGE, I-TUNING-FIGÉ, I-SEP | Démontré | |
| I-MIROIR-PRIMITIVE | Démontré | « Moteur, application et formats conformes à la référence Android » |
| I-TRANSPORT | Adapté | `TripRuntime` ne décide rien à partir de `FilterState`. Il en crée un neuf à chaque rupture de référence (D-02, D-03). |

## TripState

| Exigence | Statut | Preuve |
|---|---|---|
| I-01, I-02, I-03, I-04, I-05, I-06, I-07, I-08, I-10, I-11, I-12, I-13, I-15, I-17, I-20 | Démontré | |
| I-19 | Partiel | Comme DE-05 (D-26) |
| I-14 | Démontré | NOUVEAU PARCOURS est la RESET TOTAL des contrats (D-27) : « I-14, TC-08 » |
| I-05b, I-09, I-18 | Non livré | Saisie du total, corrections du total et historique des corrections : registre, section D |
| I-16 | Partiel | La distance enregistrée ne change jamais. L'affichage, lui, est recalculé en entier (D-25). |
| I-21 | Structure | Seul `SignalMonitor` date les réceptions ; aucune commande n'y a accès |

## TripController

| Exigence | Statut | Preuve |
|---|---|---|
| TC-01, TC-02, TC-20 | Structure | L'interface reçoit une copie en lecture seule ; l'état n'est modifiable que par `TripRuntime.perform` |
| TC-03 | Adapté | Toute commande est définie dans tous les états. Son effet se lit dans l'état, l'échec d'écriture dans `hasPersistenceFailure`. |
| TC-05 | Adapté | Aucune commande n'est refusée par le cœur. START l'est par l'application faute d'autorisation : « Refus : session non démarrée » |
| TC-04, TC-06, TC-09, TC-10, TC-12, TC-14, TC-15, TC-16, TC-17, TC-22, TC-23 | Démontré | |
| TC-08 | Démontré | Voir I-14 (D-27) |
| TC-07 | Simulateur | Les deux remises à zéro du total demandent confirmation : `test1_SessionComplete` et préparation de chaque essai |
| TC-18 | Simulateur | Arrêt, remises à zéro du total : `test1_SessionComplete`. START conserve les compteurs (D-20). |
| TC-11, TC-19, TC-24 | Non livré | Registre, section D |
| TC-13 | Démontré | « DE-08, DE-09, I-10 : hors session active, aucune distance » |
| TC-21 | Adapté | Voir DE-23 |

## TripDisplay

| Exigence | Statut | Preuve |
|---|---|---|
| TD-01, TD-02 | Structure | Voir TC-01 |
| TD-03, TD-04 | Simulateur | `test4_Disposition` |
| TD-05, TD-08, TD-10, TD-12, TD-13, TD-14, TD-15, TD-16, TD-22 | Démontré | |
| TD-21 | Structure | Un minuteur de `AppModel` lit l'état trois fois par seconde. L'écran suit la mesure sans événement GPS : « TD-21 : l'écran suit la mesure » |
| TD-06, TD-07 | Simulateur | `test1_SessionComplete` |
| TD-09 | Simulateur | `test4_Disposition` : aucun élément n'en recouvre un autre, alerte affichée. `test0_PositionRefusee` : alerte de localisation. |
| TD-11 | Terrain | Réglage posé par `TripView` en session active et en pause ; la mise en veille ne s'observe pas sur simulateur |
| TD-17 | Structure | Alertes en bandeau ; dialogues réservés aux confirmations et aux autorisations |
| TD-18 | Simulateur | `test4_Disposition` : tout tient sans défilement, sur petit et grand iPhone |
| TD-19 | Terrain | Contrastes choisis à cet effet ; lecture en plein soleil à constater |
| TD-20 | Structure | Aucune animation sur les valeurs |
| TD-23 | Structure | Libellé PARTIEL de `TripView`, visible sur les captures |
| TD-24, TD-25 | Partiel | Taille, place et indice visible : `test4_Disposition`. Usage avec des gants : terrain. |

## Observabilité JSONL

| Exigence | Statut | Preuve |
|---|---|---|
| JSONL-I1, JSONL-I2, JSONL-I3, JSONL-I4, JSONL-I5, JSONL-I6, JSONL-I7, JSONL-I8, JSONL-I9, JSONL-C1, JSONL-C2, JSONL-C3, JSONL-C4, JSONL-C5 | Démontré | Les journaux d'iOS sont aussi relus en CI par le code Android |
| JSONL-C6 | Démontré | « Moteur, application et formats conformes à la référence Android » : les 12 journaux du corpus sont réencodés à l'octet près |

## Contrat fonctionnel

Ces exigences n'ont pas d'identifiant dans le contrat d'origine.

| Exigence | Statut | Preuve |
|---|---|---|
| §6 Le total ne diminue jamais seul ; la remise à zéro du partiel ne le touche pas | Démontré | I-05, I-07 |
| §6 Points GPS incohérents ignorés | Démontré | DE-07, DE-17, DE-18, DE-21 |
| §6 Session active sauvegardée automatiquement | Démontré | TC-23 |
| §6 Écran allumé en session | Terrain | TD-11 |
| §9 Survivre à la rotation, à l'arrière-plan et au redémarrage de l'application | Simulateur | `test1_SessionComplete`, `test2_ArrierePlanEtFermeture` |
| §9 Survivre au verrouillage de l'écran | Terrain | Mode d'arrière-plan déclaré (LE-13), verrouillage non reproductible sur simulateur |
| §9 Heure de départ et historique des corrections sauvegardés | Partiel | Heure de départ dans le journal de session. Historique non livré. |
| Interdiction ferme : aucune trace pendant une session | Démontré | Quatre tests « Interdiction ferme », et `test1_SessionComplete` |

## Contrats iOS

| Exigence | Statut | Preuve |
|---|---|---|
| A-1 | Démontré | « Refus : session non démarrée », « Position approximative : la position exacte est demandée » |
| A-2 | Démontré | « l'acquisition suit la session » |
| A-3 | Démontré | « une position refusée ne devient jamais la référence temporelle » |
| A-4 | Démontré | « A-4, TC-15 », « A-4 : NOUVEAU PARCOURS en roulant ne compte rien de ce qui précède la commande » |
| A-5 | Démontré | « A-5 : heure de l'iPhone réglée à la main, positions datées à l'heure GPS », « A-5 : ni une position en cache répétée, ni un lot livré en retard ne passent pour un flux vivant », « A-5 : iPhone en retard de quelques secondes », « A-4, A-5 : heure fausse et livraison lente, aucune position d'avant la reprise n'est mesurée », « A-5 : iPhone à l'heure, la reprise est immédiate », « A-5 : l'écart d'heure reste connu d'une session à l'autre ». Neuf scénarios du banc faussent ou changent l'heure. Le contrat exclut deux cas indiscernables. |
| A-6 | Démontré | « T7a, DE-11, DE-12, DE-13 », « M4, I-12 » |
| A-7 | Démontré | « Une distance figée faute de GPS est annoncée comme non mesurée » |
| A-8 | Démontré | « absente si inconnue ou périmée » |
| A-9 | Démontré | « A-9 : la distance ne dépend pas du nombre de positions livrées par seconde » |
| A-10 | Démontré | « A-10 : une distance roulée sans signal reste annoncée », « A-10 : boucle sans signal », « A-10 : départ interrompu avant d'être confirmé », « A-10 : PAUSE ou arrêt sans signal », « A-10 : première position tardive », « A-10 : START en roulant, première position moins de 2 s après », « A-10 : première position sans vitesse », « A-10 : la livraison lente d'une position n'est pas une perte », « A-10 : les fins de phase en roulant s'additionnent », « A-10 : REPRISE en roulant, signal perdu », « A-10 : les pertes s'additionnent d'une phase à l'autre de la session », « A-10 : une longue route sans perte n'excuse pas un tunnel », « A-10 : dans un bouchon », « A-10 : demi-tour au départ », « A-10 : vitesse reçue nulle en roulant », « Une heure à l'arrêt en réception médiocre », « Téléphone posé, positions bruitées et vitesses parasites », « A-10 : après une avancée jugée », « Aucune distance perdue ou inventée sans que l'écran le dise ». Certaines pertes restent muettes : voir l'[état](../ETAT.md). |
| A-11 | Démontré | « A-11 : quatre vitesses entre l'arrêt et 1,56 m/s sur dix », « A-11 : l'alerte accompagne les vrais trajets sous-comptés » |
| V-1, V-2 | Démontré | « une session active interrompue revient en pause » |
| V-3 | Terrain | Voir TD-11 |
| V-4 | Démontré | « toute commande est écrite aussitôt », « une coupure ne perd jamais plus de 5 s ». L'appel à `saveNow` quand l'application quitte l'écran est relu, sans test dédié. |
| V-5 | Structure | Écriture atomique de Foundation |
| V-6 | Démontré | « Fichier illisible : signalé d'un lancement à l'autre, mis de côté, jamais effacé », « V-6 : une lecture qui échoue un instant », « V-6 : si la copie est impossible » |
| V-7 | Démontré | « un échec d'écriture est signalé et ne modifie pas la mesure » |
