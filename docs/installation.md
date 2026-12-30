# Installer l'application sur un iPhone

Il faut un Mac avec Xcode 16 ou plus, un iPhone sous iOS 17 ou plus, un câble et un compte Apple. Le compte gratuit suffit ; l'application expire alors au bout de 7 jours et se réinstalle de la même façon.

Aucun fichier produit par la CI ne s'installe directement : ils ne sont pas signés.

1. Récupérer le code :
   ```sh
   git clone https://github.com/antoinevalentinHA/rallye-trip-meter-ios.git
   cd rallye-trip-meter-ios
   ```
2. Dans Xcode, **Settings > Accounts**, ajouter le compte Apple. Relever l'identifiant d'équipe (dix caractères).
3. Créer `Config/Local.xcconfig`, que Git ignore :
   ```
   DEVELOPMENT_TEAM = ABCDE12345
   APP_BUNDLE_IDENTIFIER = fr.votrenom.rallyetripmeter
   ```
   L'identifiant doit être unique : changez `votrenom`.
4. Sur l'iPhone, **Réglages > Confidentialité et sécurité > Mode développeur**, activer puis redémarrer.
5. Brancher l'iPhone, ouvrir `RallyeTripMeter.xcodeproj`, choisir l'iPhone en haut de la fenêtre et lancer (⌘R).
6. Avec un compte gratuit, au premier lancement : **Réglages > Général > VPN et gestion de l'appareil**, faire confiance au compte.
7. Toucher START et choisir **Autoriser lorsque l'app est active**, avec **Position exacte** activée.

Pour garder la révision dans les journaux, ajouter à `Local.xcconfig` la ligne `RTM_SOURCE_REVISION = ` suivie du résultat de `git rev-parse --short HEAD`.

Avant de s'y fier en rallye, suivre le [protocole d'essais](validation/protocole_terrain.md).

## Récupérer les traces

Application **Fichiers > Sur mon iPhone > Rallye Trip Meter > gpslogs**, ou bouton de partage dans **Options > Traces**. Une trace apparaît une fois la session terminée.
