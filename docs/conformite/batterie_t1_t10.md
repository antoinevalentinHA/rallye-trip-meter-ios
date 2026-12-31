# Batterie T1 à T10 et M4

Le dépôt Android a [spécifié ces essais](https://github.com/antoinevalentinHA/rallye-trip-meter-android/blob/5eadd08a95d83d384efaa2776e99a138e55c6758/docs/plan/tests_filtre_specification_T1_T10_M4_2026_06_15.md) le 15 juin 2026 sans les réaliser. Ils sont réalisés ici, sur iOS. **Ils ne valent pas validation de la version Android**, même si les totaux « Moteur » ci-dessous sont aussi ceux que calcule son code.

Entrées : `conformance/scenarios/t*.tsv` et `m4_*.tsv`. Tests : `SpecificationBatteryTests` et `ContinuityTests`.

« Moteur » : le filtre seul, avec les mêmes totaux que le code Android. « Application » : le même filtre derrière les règles d'acquisition iOS.

| Essai | Attendu | Moteur | Application iOS | Verdict |
|---|---|---:|---:|---|
| T1 bruit à l'arrêt, vitesse 0, 600 s | ≤ 5 m | 0 m | 0 m | satisfait, sur 1 200 tirages |
| T1 bis, vitesse absente | ≤ 5 m | voir plus bas | idem | **non satisfait** |
| T2 vitesses parasites à l'arrêt | ≤ 5 m | voir plus bas | idem | **non satisfait** |
| T3 excursion de 10 m et retour | rien | 0 m | 0 m | satisfait |
| T4 marche à 1 m/s, 300 m | 294 à 300 m | 23 m | 23 m | **non satisfait** |
| T4 bis marche à 1,5 m/s, 450 m | variante ajoutée | 450 m | 450 m | satisfait |
| T5 dix arrêts et départs, 600 m | 600 m, rien à l'arrêt | 600,1 m | 600,1 m | satisfait |
| T6 premier point à 40 m, vitesse 0 | rien | 0 m | 0 m | satisfait |
| T6 bis, vitesse parasite de 0,6 m/s | rien | 40 m | 20 m | **non satisfait** |
| T7a trou de 120 s, 500 m | rien n'est comblé | 500 m comblés | rien | satisfait par iOS seulement |
| T7b trou de 3 s | crédité | crédité | crédité | satisfait |
| T8 positions périmées ou dupliquées, 765 m | aucun effet | 840 m | 765 m | satisfait par iOS seulement |
| T9 point aberrant | l'ancre ne bouge pas | bouge en mouvement | idem | satisfait à l'arrêt ; en mouvement, contredit I-AVANCE-MOUV (D-26) |
| T10 arrêt à 0,5 et 2 Hz | ≤ 5 m | 0 m | 0 m | satisfait |
| T10 marche à 1,5 m/s, 0,5 Hz, 450 m | 450 m | 450 m | 450 m | satisfait |
| T10 marche à 1,5 m/s, 2 Hz, 450 m | 450 m | 354 m | 450 m | satisfait par iOS seulement (A-9) |
| M4 distance roulée en pause | jamais comptée | jusqu'à 165 m comptés | rien | satisfait par iOS seulement |

## Un véhicule arrêté peut compter

C'est la limite la plus importante de l'instrument, commune aux deux applications. Le filtre reconnaît l'arrêt à la vitesse du GPS, inférieure à 0,5 m/s. Quand cette vitesse est absente ou fausse, seul le déplacement compte : huit positions de suite à plus de 15 m du centre font croire à un départ.

Part des arrêts de 10 minutes qui comptent plus de 5 m, sur 300 tirages par cas :

| Bruit de position | Vitesse absente | Vitesse parasite de 0,5 à 1,5 m/s | Distance comptée alors (médiane) |
|---|---:|---:|---|
| 3 m, sans mémoire | 0 % | 0 % | |
| 3 m, dérive lente | 2 % | 2 % | 16 m ; 320 m |
| 8 m, sans mémoire | 32 % | 32 % | 5,8 km ; 7,6 km |
| 8 m, dérive lente | 99 % | 99 % | 140 m ; 2,5 km |

Le premier scénario de cette batterie n'utilisait qu'un tirage, favorable, et concluait « satisfait » à tort.

Dans ces deux cas, l'application iOS affiche « DISTANCE INCERTAINE » pendant 99 % du temps (A-11). Elle n'empêche pas l'erreur, elle la signale.

Ces bruits sont des hypothèses. Les deux enregistrements réels à l'arrêt comptent 0 m, avec une vitesse nulle. Ce que fait un iPhone garé sous un pont ou entre deux immeubles reste à constater : essais A16 et B du [protocole](../validation/protocole_terrain.md). À l'arrêt prolongé, touchez PAUSE.

## Les autres écarts

**T4.** En mouvement, le filtre rejette tout segment plus court que 1,4 m, et l'ancre avance malgré tout (I-AVANCE-MOUV). À 1 Hz, la distance se perd donc sous 5 km/h environ ; iOS affiche alors « DISTANCE INCERTAINE ». Le corriger changerait le moteur commun : ce serait une évolution des deux applications, pas un portage.

**T6 bis.** Le premier point, à 40 m, sert de centre. La convergence passe alors pour un départ. iOS refuse les points à plus de 30 m de précision, ce qui réduit l'erreur sans l'annuler.

**T9 en mouvement.** La spécification et le contrat du filtre se contredisent. Le contrat l'emporte.
