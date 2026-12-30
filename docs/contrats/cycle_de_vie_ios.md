# Contrat de cycle de vie iOS

Sessions, sauvegarde et fichiers face aux règles d'iOS. Code : `App/Sources/AppModel.swift`, `Packages/TripMeterCore/Sources/TripMeterCore/{Runtime,Persistence,Diagnostics}/`.

## 1. Ce que devient une session

| Événement | Effet |
|---|---|
| Rotation, appel, autre application au premier plan | La mesure continue |
| Écran verrouillé | La mesure continue, grâce au mode d'arrière-plan « localisation » |
| Application fermée par l'utilisateur ou par iOS | La mesure s'arrête |
| Réouverture après une fermeture en session active | Session **en pause**, compteurs restaurés, « SESSION INTERROMPUE » affiché |
| Réouverture après une pause ou un arrêt | Même état qu'avant |
| Redémarrage de l'iPhone | Comme une fermeture |

**V-1.** Une session interrompue n'est jamais présentée comme active : la distance roulée entre-temps n'a pas été mesurée.

**V-2.** iOS ne relance pas l'application pour reprendre la mesure. C'est une différence avec un service Android au premier plan. L'utilisateur touche REPRISE, puis corrige le partiel si besoin. « SESSION INTERROMPUE » reste affiché, même après un second lancement, jusqu'à la reprise, l'arrêt ou un nouveau parcours.

**V-3.** L'écran reste allumé en session active et en pause, tant que l'application est affichée (TD-11).

## 2. Sauvegarde

| Fichier | Emplacement | Contenu |
|---|---|---|
| `trip-state.json` | privé | état de session et deux compteurs |
| `calibration.json` | privé | coefficient |
| `sessions/` | privé | journaux non encore publiés |
| `gpslogs/` | Documents, visible dans Fichiers | journaux JSONL et traces GPX terminés |

**V-4.** Chaque commande est écrite aussitôt. La distance GPS l'est au plus toutes les 5 s, et quand l'application quitte l'écran.

**V-5.** Chaque écriture remplace le fichier d'un seul coup : une coupure laisse l'ancienne ou la nouvelle version, jamais un mélange.

**V-6.** Un fichier que l'application n'a pas pu lire au lancement, ou écrit par une version inconnue, est copié en `.unreadable` avant toute écriture. Si la copie échoue, rien n'est écrit et « ERREUR SAUVEGARDE » s'affiche. Les compteurs repartent de zéro et « SAUVEGARDE ILLISIBLE » s'affiche, ou « CALIBRATION ILLISIBLE » pour le coefficient.

**V-7.** Un échec d'écriture ne modifie jamais les compteurs affichés. « ERREUR SAUVEGARDE » reste affiché et l'écriture est retentée au plus tard 5 s après, en session active.

## 3. Journaux et traces

- Un journal va de START à STOP, reprises comprises. Rien n'y est inscrit en pause. Après une fermeture brutale, la reprise ouvre un second journal.
- Les lignes sont écrites par groupes de 30, à chaque pause et quand l'application quitte l'écran. Une fermeture brutale en perd donc au plus une trentaine ; les compteurs, eux, suivent V-4.
- Le journal et sa trace GPX ne deviennent visibles qu'une fois la session arrêtée. C'est l'« interdiction ferme » du contrat fonctionnel.
- Après une fermeture brutale, le journal est publié à l'arrêt de la session, ou au lancement suivant si elle est déjà arrêtée. Une dernière ligne coupée est ignorée. Une publication impossible est signalée dans **Traces** et retentée au lancement suivant.
- Si l'écriture du journal échoue, la mesure continue et « JOURNAL INTERROMPU » s'affiche jusqu'à l'arrêt, même si une reprise ouvre un nouveau journal. Si seule la fin du journal n'a pas pu être écrite, à l'arrêt, l'alerte reste affichée jusqu'au START suivant.
- iOS ajoute des clés au format, comme la règle C2 l'autorise. Le code Android relit ces fichiers sans erreur.

| Clé | Contenu |
|---|---|
| `ios_admission` | sort de la position reçue ([acquisition](acquisition_ios.md), §4) |
| `ios_reference_reset` | cause d'une rupture de référence |
| `ios_age_ms` | âge de la position à sa réception |
| `ios_fix_ts_ms`, `ios_fix_lat`, `ios_fix_lon`, `ios_fix_accuracy_m`, `ios_fix_speed_mps` | position reçue mais non mesurée |

- `tick_elapsed_ms` vient d'une horloge monotone sur iOS et de l'heure murale sur Android. Seules ses différences ont un sens.

## 4. Confidentialité

Les positions restent sur l'iPhone. L'application n'utilise pas le réseau et exclut les journaux et les traces de la sauvegarde iCloud. L'utilisateur seul peut exporter une trace. L'application n'en efface aucune : il les supprime dans Fichiers. Une session de 10 h occupe environ 25 Mo.
