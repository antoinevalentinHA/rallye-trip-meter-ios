# État du projet

Version 0.1.0, non publiée, au 30 décembre 2026. Ce document dit ce qui est fait et ce qui reste à démontrer ; les preuves sont dans la [matrice](conformite/matrice.md) et les [résultats](conformite/resultats.md).

| Niveau | Ce qui l'a atteint |
|---|---|
| Écrit | Toutes les fonctions de la version Android de référence |
| Compilé | Le cœur, sous Linux. L'application : compilation Xcode en cours de mise au point |
| Testé automatiquement | Le cœur (tests, banc Android/iOS, mutation) |
| Exécuté sur simulateur | Pas encore |
| Validé sur un véritable iPhone | **Rien** |
| Validé sur route, exactitude | **Rien** |

## Ce qu'un simulateur ne peut pas montrer

Réception GPS réelle, écran verrouillé, consommation, chaleur, lecture en plein soleil, usage avec des gants, exactitude de la distance. Tout cela relève du [protocole d'essais](validation/protocole_terrain.md).

## Limites connues

**Mesure, communes à Android**

- **Un véhicule arrêté peut compter**, parfois des kilomètres, si le GPS fournit une vitesse fausse ou aucune vitesse ([taux mesurés](conformite/batterie_t1_t10.md)). « DISTANCE INCERTAINE » s'affiche si la vitesse manque ou reste sous 5,6 km/h ; une vitesse fausse plus élevée passe inaperçue. À l'arrêt prolongé, touchez PAUSE.
- **La marche lente est sous-comptée** : 31 % et 44 % de moins que la référence sur les deux marches enregistrées. Sous 5 km/h environ, presque rien n'est compté ; « DISTANCE INCERTAINE » s'affiche.
- **Le départ s'affiche avec retard.** Le filtre attend huit positions avant de le confirmer : les compteurs restent figés environ 8 s, puis rattrapent la distance d'un coup.
- **Une avancée courte ne compte pas**, dans un bouchon par exemple. Il faut encore rouler à la huitième position reçue à plus de 15 m du point d'arrêt : jusqu'à 84 m en 12 s peuvent être perdus d'un coup. Dès 30 m cumulés, « DISTANCE INCOMPLÈTE » s'affiche.
- **Une vitesse absente fait perdre un segment.** Une fois sur dix, il manque 10 % de la distance sans alerte ; au-delà, « GPS DÉGRADÉ » et « DISTANCE INCERTAINE » s'affichent.
- **La calibration agit sur toute la distance affichée**, corrections comprises : à 1,020, « +100 » ajoute 102 m à l'écran.

**Mesure, propres à iOS**

- La distance parcourue sans signal n'est jamais comblée, ni un lot de positions livré en retard après une suspension. « DISTANCE INCOMPLÈTE » reste affiché jusqu'à la prochaine commande. Moins de 30 m perdus ne sont pas annoncés.
- Une perte de signal, un changement d'heure, une pause ou un arrêt dans les 8 s qui suivent un départ fait perdre ce début de trajet. Même alerte.
- Si l'heure de l'iPhone est fausse, la mesure commence quelques secondes après le premier START. S'il avance de moins de 2 s, chaque START et chaque REPRISE perd ces 2 s de route au plus.
- Des positions toutes livrées avec plus de 2 s de retard se confondent avec un iPhone en avance. La distance roulée pendant ce retard, juste avant une REPRISE, serait comptée à tort (62 m au plus à 90 km/h pour 2,5 s).
- Partiel remis à zéro dans les 15 premiers mètres d'un départ : ces mètres restent comptés.
- Une application fermée ne mesure plus. À la réouverture, la session est en pause et l'écran le dit.
- L'indicateur bleu ou la pastille de localisation d'iOS reste visible pendant une session, y compris en pause.

**Application**

- iPhone seulement, iOS 17 ou plus, en français.
- Aucune suppression automatique des traces.
- Fonctions prévues par les contrats mais absentes aussi d'Android : [registre](conformite/divergences.md), section D.

## À arbitrer par le mainteneur

Les contrats se contredisent sur trois points. iOS suit chaque fois le comportement d'Android ; le détail est au [registre](conformite/divergences.md).

| N° | Question |
|---|---|
| D-20 | START doit-il remettre les compteurs à zéro ? |
| D-25 | La calibration doit-elle agir sur la distance déjà parcourue ? |
| D-26 | En mouvement, une position rejetée peut-elle servir d'ancre ? |

Les commits produits par l'IA sont signés de son nom. Le [DCO](../CONTRIBUTING.md) est une déclaration humaine : c'est au mainteneur de décider s'il la prend à son compte.
