# Décisions d'architecture

Une décision par section, avec la raison et ce qui la ferait changer.

## 1. Un cœur Swift sans dépendance à iOS

`TripMeterCore` ne connaît ni Core Location ni SwiftUI. Il se teste sous Linux en quelques secondes, et la même source tourne dans l'application. L'horloge, le stockage et le journal lui sont fournis.

## 2. Portage littéral du filtre, règles des contrats autour

`GpsAccumulationFilter.swift` suit le Kotlin opération par opération, y compris l'ordre des calculs flottants. Les règles que le code Android n'applique pas (fraîcheur, précision, trous, reprise) sont placées avant lui, dans `SampleAdmission` et `TripRuntime`. Le moteur reste ainsi comparable au bit près, et chaque écart de l'application a une cause nommée.

## 3. La référence est le code Android exécuté

Les traces attendues viennent du Kotlin d'origine, compilé sans modification au commit épinglé. Une transcription aurait pu contenir la même erreur que le portage. La CI recalcule ces traces à chaque fois.

Pour l'application complète, aucun code Android ne peut servir de modèle : ses règles d'acquisition n'y sont pas. Un second programme, en Python, les applique d'après le contrat, et le code Android calcule les distances. Une première version du banc demandait à l'application elle-même d'expliquer ses écarts ; elle ne pouvait pas échouer.

Le programme Python et l'application partagent le même contrat, donc ses erreurs. Des sorties simulées sont comparées à la distance vraie pour trouver celles-là (`TruthTests`).

## 4. `CLLocationManager` plutôt que `CLLocationUpdate`

L'interface à délégué donne la précision, le mode d'arrière-plan et la suspension automatique, réglage par réglage. À revoir si Apple la déprécie.

## 5. Autorisation « Lorsque l'app est active » seulement

Une session démarrée à l'écran continue écran verrouillé avec cette autorisation. « Toujours » n'apporterait que la relance en tâche de fond, dont l'application n'a pas l'usage : une session interrompue revient en pause.

## 6. Fichiers JSON écrits d'un seul coup

Deux nombres, un état et un coefficient ne justifient ni base de données ni Core Data. `UserDefaults` ne signale pas ses échecs d'écriture, or le contrat exige de les afficher (TC-22).

## 7. Lecture de l'état à 3 Hz

L'écran interroge le cœur trois fois par seconde (TD-21) au lieu de réagir à chaque position. Ce minuteur constate aussi la perte du GPS, qu'aucun événement n'annonce.

## 8. iOS 17, iPhone, aucune dépendance externe

iOS 17 apporte `@Observable` et couvre les iPhone depuis 2018. L'interface est pensée pour un téléphone fixé au tableau de bord.

## 9. Projet Xcode versionné

Pas de générateur à installer. Les dossiers sont synchronisés avec le système de fichiers : ajouter un fichier Swift ne modifie pas le projet.

## 10. Tests mutés

Chaque règle critique est violée à dessein par `tools/mutation.py`. Un test qui continue de passer est un test inutile. La campagne distingue les violations vues par les tests de contrat de celles que seul le banc de conformité détecte.

## 11. Exécuteur macOS Intel

Le 30 décembre 2026, GitHub n'attribuait pas d'exécuteur macOS arm64 au dépôt, faute de capacité. La chaîne iOS utilise donc `macos-15-intel`. Le simulateur y tourne en x86_64 ; l'application compilée pour iPhone reste arm64. À revoir quand GitHub retirera ces machines.

Les essais couvrent iOS 18.5 (Xcode 16.4) et iOS 26.2 (Xcode 26.3). Les parcours tournent sur la seconde version : les simulateurs iOS 18.5 et 18.6 ne livrent qu'une position par abonnement, quel que soit le réglage de Core Location, alors que celui d'iOS 26.2 en livre une par seconde à la même application. Les essais donnent eux-mêmes les positions par `XCUIDevice.location`, car les trajets de `simctl location` ont une vitesse invalide.

Un simulateur iOS 26 qui vient de démarrer sature un Mac Intel pendant plusieurs minutes. `tools/simulateur.sh` attend que la charge retombe avant de lancer un essai d'interface.

## 12. Dire quand la distance n'est pas fiable

Le filtre est commun aux deux applications : iOS ne le corrige pas. Mais il sait quand ses conditions d'emploi ne sont pas réunies, et l'écran le dit : « DISTANCE NON MESURÉE », « DISTANCE INCOMPLÈTE » ou « DISTANCE INCERTAINE ».

La perte se mesure avec la vitesse reçue, pas avec la ligne droite entre deux positions. Une première version comparait des positions : elle ignorait un tunnel en boucle et un demi-tour, et s'alarmait d'une dérive à l'arrêt. Deux seuils viennent des enregistrements réels. L'alerte part à 30 m, une fois retiré 1 % de la distance comptée : les sept trajets en voiture restent tous sous ce seuil, les deux marches sous-comptées le dépassent largement. Une avancée sans suite est ignorée si elle n'a pas atteint 4 m/s, parce qu'un téléphone posé reçoit des vitesses allant jusqu'à 3,1 m/s.
