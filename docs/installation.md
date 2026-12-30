# Installer l'application sur un iPhone

Il faut un Mac avec Xcode 16 ou plus, un iPhone sous iOS 17 ou plus, un câble et un compte Apple. Le compte gratuit suffit ; l'application expire alors au bout de 7 jours et se réinstalle de la même façon.

Aucun fichier produit par la CI ne s'installe directement : ils ne sont pas signés.

1. Récupérer le code :
   ```sh
   git clone https://github.com/antoinevalentinHA/rallye-trip-meter-ios.git
   cd rallye-trip-meter-ios
   ```
2. Dans Xcode, **Settings > Accounts**, ajouter le compte Apple.
3. Ouvrir `RallyeTripMeter.xcodeproj`, cible **RallyeTripMeter**, onglet **Signing & Capabilities**, et choisir l'équipe dans **Team**. Xcode écrit alors son identifiant (dix caractères) à la ligne `DEVELOPMENT_TEAM` de `project.pbxproj` ; `git diff` le montre. C'est le seul endroit où un compte gratuit peut le lire.
4. Créer `Config/Local.xcconfig`, que Git ignore, puis annuler la modification du projet avec `git checkout RallyeTripMeter.xcodeproj` :
   ```
   DEVELOPMENT_TEAM = ABCDE12345
   APP_BUNDLE_IDENTIFIER = fr.votrenom.rallyetripmeter
   ```
   L'identifiant doit être unique : changez `votrenom`.
5. Brancher l'iPhone, le déverrouiller, accepter **Faire confiance à cet ordinateur**, et le choisir en haut de la fenêtre de Xcode.
6. Sur l'iPhone, **Réglages > Confidentialité et sécurité > Mode développeur** : activer, puis redémarrer. Cette ligne n'apparaît qu'après l'étape 5.
7. Lancer (⌘R).
8. Avec un compte gratuit, au premier lancement : **Réglages > Général > VPN et gestion de l'appareil**, faire confiance au compte.
9. Toucher START et choisir **Autoriser lorsque l'app est active**, avec **Position exacte** activée.

Chaque journal de session porte la version et la révision Git du code compilé.

Avant de s'y fier en rallye, suivre le [protocole d'essais](validation/protocole_terrain.md).

## Récupérer les traces

Application **Fichiers > Sur mon iPhone > Rallye Trip Meter > gpslogs**, ou bouton de partage dans **Options > Traces**. Une trace apparaît une fois la session terminée. L'application n'en supprime aucune : faites-le dans Fichiers.

## En rallye

Activez un mode de concentration : un appel ou une bannière masque les compteurs, même si la mesure continue. À l'arrêt prolongé, touchez PAUSE ([pourquoi](conformite/batterie_t1_t10.md)).
