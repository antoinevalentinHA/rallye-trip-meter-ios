# Critères et tolérances de la conformité Android/iOS

Fixés **avant** la première comparaison. L'historique Git fait foi : ce fichier précède
le comparateur et ses résultats. Une tolérance ne change qu'avec une nouvelle analyse
d'erreur, jamais pour faire réussir un essai.

## 1. Ce qui doit être strictement identique

Aucune tolérance, à chaque événement :

- état de session ;
- verdict, caractère nouveau de l'échantillon, horodatage de l'ancre précédente ;
- état de la machine (`STATIONARY` / `MOVING`) et ses deux compteurs d'hystérésis ;
- ancre et centre, par empreinte des bits de latitude, longitude, horodatage, précision
  et vitesse ;
- textes affichés, calibration comprise ;
- écriture des nombres dans le JSONL et le GPX, à entrée égale.

Si un écart d'arrondi faisait basculer une décision placée exactement sur un seuil, la
comparaison échouerait. Le cas serait analysé et consigné ; il n'est pas toléré d'avance.

## 2. Ce qui admet un écart : les distances calculées

Les deux moteurs exécutent les mêmes opérations IEEE 754 dans le même ordre. Addition,
multiplication, division et racine carrée sont correctement arrondies, donc identiques.
Seules `sin`, `cos` et `atan2` dépendent de la bibliothèque mathématique : la JVM, la
glibc et la bibliothèque d'Apple peuvent renvoyer des voisins différents.

### Par segment

Notons `u = 2⁻⁵³`. La documentation de Java borne l'erreur à 1 ulp pour `sin` et `cos`,
et à 2 ulp pour `atan2`. Nous admettons 1 ulp pour chaque fonction de l'autre
bibliothèque. Un ulp vaut au plus `2u` en relatif, et chaque opération arrondie ajoute au
plus `2u` d'écart entre les deux moteurs.

| Étape | Écart relatif maximal |
|---|---:|
| `sin`, `cos` | 4u |
| `sin(Δφ/2)²` | 2·4u + 2u = 10u |
| `cos φ₁ · cos φ₂ · sin(Δλ/2)²` | 4·4u + 3·2u = 22u |
| somme `a` des deux termes positifs | 22u + 2u = 24u |
| `√a` | 12u + 2u = 14u |
| `√(1−a)`, avec `a` petit | 4u |
| `atan2` | 14u + 4u + 6u = 24u |
| produit par le rayon terrestre | 24u + 2u = 26u |

**Tolérance par segment : 32u = 2⁻⁴⁸ ≈ 3,6 × 10⁻¹⁵ en relatif**, soit la puissance de
deux immédiatement supérieure. Pour un segment de 30 m, cela fait 10⁻¹³ m.

### Sur un compteur

Chaque addition arrondie ajoute au plus un ulp du compteur à l'écart. Après `n` segments
acceptés, pour un compteur dont la plus grande valeur atteinte est `T` :

```text
tolérance(n) = 2⁻⁴⁸ × D + n × ulp(T)
```

où `D` est la distance acceptée depuis le début du scénario. Pour 8 km et 800 segments,
cela fait environ 8 × 10⁻¹⁰ m. L'afficheur a une résolution de 10 m.

La tolérance de 10⁻⁶ m utilisée par les tests de rejeu Android n'est pas reprise : elle
masquerait mille fois l'écart que l'on sait justifier.

## 3. Ce que cette conformité ne dit pas

- Elle porte sur des **entrées identiques**. Un iPhone et un appareil Android posés côte
  à côte ne reçoivent pas les mêmes positions : cette différence d'acquisition ne se
  mesure que sur des appareils réels.
- Elle ne dit rien de l'exactitude de la distance. Un moteur identique à la référence
  partage aussi ses erreurs. La précision métrologique exige des essais sur parcours
  étalonné (voir `docs/validation/protocole_terrain.md`).
