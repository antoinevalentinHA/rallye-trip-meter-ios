# Batterie T1 à T10 et M4

Le dépôt Android a [spécifié ces essais](https://github.com/antoinevalentinHA/rallye-trip-meter-android/blob/5eadd08a95d83d384efaa2776e99a138e55c6758/docs/plan/tests_filtre_specification_T1_T10_M4_2026_06_15.md) le 15 juin 2026 sans les réaliser. Ils sont réalisés ici, sur iOS. **Ils ne valent pas validation de la version Android**, même si les totaux « Moteur » ci-dessous sont aussi ceux que calcule son code.

Entrées : `conformance/scenarios/t*.tsv` et `m4_*.tsv`. Tests : `SpecificationBatteryTests` et `ContinuityTests`.

| Essai | Attendu | Moteur | Application iOS | Verdict |
|---|---|---:|---:|---|
| T1 bruit à l'arrêt, 600 s | ≤ 5 m | 0 m | 0 m | satisfait |
| T2 vitesses parasites à l'arrêt | ≤ 5 m | 0 m | 0 m | satisfait |
| T3 excursion de 10 m et retour | rien | 0 m | 0 m | satisfait |
| T4 marche à 1 m/s, 300 m | 294 à 300 m | 23 m | 23 m | **non satisfait** |
| T4 bis marche à 1,5 m/s, 450 m | variante ajoutée | 450 m | 450 m | satisfait |
| T5 dix arrêts et départs, 600 m | 600 m | 600,1 m | 600,1 m | satisfait |
| T6 premier point dégradé | rien | 0 m | 0 m | satisfait |
| T7a trou de 120 s, 500 m | rien n'est comblé | 500 m comblés | rien | satisfait par iOS seulement |
| T7b trou de 3 s | crédité | crédité | crédité | satisfait |
| T8 positions périmées ou dupliquées | aucun effet | sans effet sur le total | sans effet | satisfait |
| T9 point aberrant | l'ancre ne bouge pas | bouge en mouvement | idem | satisfait à l'arrêt ; en mouvement, contredit I-AVANCE-MOUV |
| T10 arrêt à 0,5 et 2 Hz | ≤ 5 m | 0 m | 0 m | satisfait |
| T10 marche à 1,5 m/s, 0,5 Hz, 450 m | 450 m | 450 m | 450 m | satisfait |
| T10 marche à 1,5 m/s, 2 Hz, 450 m | 450 m | 354 m | 354 m | **non satisfait** |
| M4 distance roulée en pause | jamais comptée | jusqu'à 165 m comptés | rien | satisfait par iOS seulement |

## Les écarts non satisfaits

**T4 et T10 à 2 Hz.** En mouvement, le filtre rejette tout segment plus court que 1,4 m. C'est le cas à 1 m/s et 1 Hz comme à 1,5 m/s et 2 Hz. L'ancre avance malgré tout, et la distance est perdue, sauf celle que rattrape chaque nouveau départ. C'est le comportement voulu par le contrat du filtre (I-AVANCE-MOUV). Le corriger changerait le moteur commun ; ce serait une évolution des deux applications, pas un portage. À 1 Hz, la perte cesse au-dessus d'environ 5 km/h ; à 2 Hz, d'environ 10 km/h.

**T9 en mouvement.** La spécification et le contrat du filtre se contredisent. Le contrat l'emporte.
