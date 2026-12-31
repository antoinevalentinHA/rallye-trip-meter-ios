# État du projet

Version 0.1.0, non publiée, au 31 décembre 2026. Ce document dit ce qui est fait et ce qui reste à démontrer ; les preuves sont dans la [matrice](conformite/matrice.md) et les [résultats](conformite/resultats.md).

| Niveau | Ce qui l'a atteint |
|---|---|
| Écrit | Toutes les fonctions de la version Android de référence |
| Compilé | Le cœur sous Linux et macOS ; l'application pour simulateur, et pour iPhone sans signature |
| Testé automatiquement | Le cœur (tests, banc Android/iOS, mutation) ; l'application (tests unitaires et d'interface) |
| Exécuté sur simulateur | L'application : parcours complet, arrière-plan, fermeture, dispositions portrait et paysage, sur iOS 26.2 ; tests unitaires et disposition sur petit et grand iPhone, sur iOS 18.5 |
| Validé sur un véritable iPhone | **Rien** |
| Validé sur route, exactitude | **Rien** |

## Ce qu'un simulateur ne peut pas montrer

Réception GPS réelle, écran verrouillé, consommation, chaleur, lecture en plein soleil, usage avec des gants, exactitude de la distance. Tout cela relève du [protocole d'essais](validation/protocole_terrain.md).

## Limites connues

**Mesure, communes à Android**

- **Un véhicule arrêté peut compter**, parfois des kilomètres, si le GPS fournit une vitesse fausse ou aucune vitesse ([taux mesurés](conformite/batterie_t1_t10.md)). « DISTANCE INCERTAINE » s'affiche si la vitesse manque ou reste sous 5,6 km/h ; une vitesse fausse plus élevée passe inaperçue. À l'arrêt prolongé, touchez PAUSE.
- **La marche lente est sous-comptée** : 31 % et 44 % de moins que la référence sur les deux marches enregistrées. Sous 5 km/h environ, presque rien n'est compté ; « DISTANCE INCERTAINE » s'affiche.
- **Le départ s'affiche avec retard.** Le filtre attend huit positions avant de le confirmer : les compteurs restent figés environ 8 s, puis rattrapent la distance d'un coup.
- **Une avancée courte ne compte pas**, dans un bouchon par exemple. Il faut encore rouler à la huitième position reçue à plus de 15 m du point d'arrêt : jusqu'à 84 m en 12 s peuvent être perdus d'un coup.
- **Un demi-tour juste après un départ est compté en ligne droite** : 50 à 60 m de moins.
- **Une vitesse absente peut faire perdre un segment**, si la précision est moins bonne que la distance parcourue en une seconde.
- **La calibration agit sur toute la distance affichée**, corrections comprises : à 1,020, « +100 » ajoute 102 m à l'écran.

**Mesure, propres à iOS**

- La distance parcourue sans signal n'est jamais comblée, ni un lot de positions livré en retard après une suspension. Une perte de signal, un changement d'heure, une pause ou un arrêt dans les 8 s qui suivent un départ fait perdre ce début de trajet.
- « DISTANCE INCOMPLÈTE » s'affiche quand les pertes cumulées dépassent 30 m ([A-10](contrats/acquisition_ios.md)). En dessous, ou si elles restent inférieures à 1 % de la distance comptée, rien ne s'affiche. Des pertes plus grandes peuvent rester muettes :
  - START ou REPRISE sans signal en roulant, puis première position reçue à l'arrêt : seul « GPS RECHERCHE » ou « GPS PERDU » était affiché. À la REPRISE, un déplacement de plus de 100 m est annoncé si l'attente a dépassé 10 s ;
  - START ou REPRISE sans signal en roulant, puis PAUSE ou STOP dans les 10 s ;
  - premières positions sans vitesse pendant plus de 3 s : seul « GPS DÉGRADÉ » s'affiche ;
  - véhicule arrêté qui perd le signal, repart, puis s'arrête à moins de 100 m avant de le retrouver, comme dans un parking souterrain, ou touche PAUSE ou STOP sans l'avoir retrouvé : seuls la vitesse « — », puis « GPS PERDU » après 10 s, étaient affichés ;
  - avancées à moins de 14 km/h : annoncées après une centaine de mètres en ligne droite, jamais en tournant autour du point d'arrêt ;
  - lacets très serrés : le filtre coupe moins de 5 m par virage, soit environ 1 % de la distance.
- L'alerte peut aussi s'afficher à tort ou exagérer la perte : vitesse fausse de plus de 14 km/h à l'arrêt, signal perdu juste avant de se garer ou pendant un arrêt, REPRISE sans signal après un déplacement en pause.
- Sur un long trajet sans incident, l'alerte finit parfois par s'afficher, car le filtre perd réellement plus que son écart ordinaire de 1 %. C'est le cas de trois des sept trajets enregistrés, rejoués en boucle, après 5 à 8 km.
- START et REPRISE en roulant perdent jusqu'à une seconde de route, le temps de recevoir une position ; PAUSE en perd autant, plus le délai de livraison. Si l'heure de l'iPhone est fausse, START et REPRISE en perdent 2 à 4 s. Ces pertes s'ajoutent aux autres pour l'alerte : quelques pauses à vive allure suffisent à l'afficher.
- Un iPhone en retard de moins de 2 s, dont les positions arrivent avec au moins autant de retard, compte à tort ce qui a été roulé pendant cette durée avant une REPRISE : 25 m à 90 km/h pour 1 s. Réglez l'heure sur « automatique ».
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
