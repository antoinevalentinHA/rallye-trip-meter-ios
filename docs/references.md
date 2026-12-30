# Références normatives

## Commit de référence

Le portage suit le dépôt [rallye-trip-meter-android](https://github.com/antoinevalentinHA/rallye-trip-meter-android) au commit
[`5eadd08a95d83d384efaa2776e99a138e55c6758`](https://github.com/antoinevalentinHA/rallye-trip-meter-android/tree/5eadd08a95d83d384efaa2776e99a138e55c6758) (16 juin 2026).
Le même identifiant est lu par la chaîne de conformité dans [`conformance/android-reference/REFERENCE`](../conformance/android-reference/REFERENCE).

## Contrats applicables

Ces documents ne sont pas recopiés ici : ils font foi à leur emplacement d'origine, au commit ci-dessus.

| Contrat | Exigences |
|---|---|
| [Contrat fonctionnel v0.2](https://github.com/antoinevalentinHA/rallye-trip-meter-android/blob/5eadd08a95d83d384efaa2776e99a138e55c6758/docs/contrats/contrat_fonctionnel_v0_2.md) | §6 invariants, §9 persistance, interdiction ferme |
| [LocationEngine v0.1](https://github.com/antoinevalentinHA/rallye-trip-meter-android/blob/5eadd08a95d83d384efaa2776e99a138e55c6758/docs/contrats/locationengine_v0_1.md) | LE-01 à LE-16 |
| [DistanceEngine v0.1.2](https://github.com/antoinevalentinHA/rallye-trip-meter-android/blob/5eadd08a95d83d384efaa2776e99a138e55c6758/docs/contrats/distanceengine_v0_1_2.md) | DE-01 à DE-25 |
| [GpsAccumulationFilter v0.1](https://github.com/antoinevalentinHA/rallye-trip-meter-android/blob/5eadd08a95d83d384efaa2776e99a138e55c6758/docs/contrats/gps_accumulation_filter_v0_1.md) | invariants I-VERDICT à I-TRANSPORT |
| [TripState v0.1.2](https://github.com/antoinevalentinHA/rallye-trip-meter-android/blob/5eadd08a95d83d384efaa2776e99a138e55c6758/docs/contrats/tripstate_v0_1_2.md) | I-01 à I-21 |
| [TripController v0.1.2](https://github.com/antoinevalentinHA/rallye-trip-meter-android/blob/5eadd08a95d83d384efaa2776e99a138e55c6758/docs/contrats/tripcontroller_v0_1_2.md) | TC-01 à TC-24 |
| [TripDisplay v0.1.2](https://github.com/antoinevalentinHA/rallye-trip-meter-android/blob/5eadd08a95d83d384efaa2776e99a138e55c6758/docs/contrats/tripdisplay_v0_1_2.md) | TD-01 à TD-25 |
| [Observabilité JSONL v0.1](https://github.com/antoinevalentinHA/rallye-trip-meter-android/blob/5eadd08a95d83d384efaa2776e99a138e55c6758/docs/contrats/observabilite_jsonl_v0_1.md) | I1 à I9, C1 à C6 |

S'y ajoutent deux contrats propres à iOS : [acquisition](contrats/acquisition_ios.md) et [cycle de vie](contrats/cycle_de_vie_ios.md).

## Ordre d'autorité

1. Les contrats Android ci-dessus.
2. Les contrats iOS. Ils adaptent un moyen, jamais une exigence de mesure.
3. Le code Android de référence, pour ce que les contrats ne précisent pas.

Quand le code Android s'écarte d'un contrat, iOS suit le contrat et l'écart est inscrit au [registre des divergences](conformite/divergences.md).

## Suivre une nouvelle version Android

1. Changer `COMMIT` dans `conformance/android-reference/REFERENCE` et les liens de ce document.
2. Lancer `conformance/verifier_reference.sh`. Il compile le nouveau code, puis compare le corpus et les traces aux fichiers versionnés. Les différences affichées sont les changements de comportement d'Android.
3. Les étudier une par une. Si le corpus a changé, copier les nouveaux journaux dans `conformance/corpus/`.
4. Accepter la nouvelle référence : `conformance/verifier_reference.sh --regenerer`. Adapter ensuite le cœur Swift jusqu'à ce que le banc soit conforme.
5. Mettre à jour `docs/references/exigences.tsv` avec `python3 tools/tracabilite.py --extraire <dépôt Android>`, la matrice et le registre.
