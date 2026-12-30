# Contribuer

Les contributions sont bienvenues, sans bureaucratie, aux mêmes conditions que le [projet Android](https://github.com/antoinevalentinHA/rallye-trip-meter-android/blob/5eadd08a95d83d384efaa2776e99a138e55c6758/CONTRIBUTING.md).

## Licence

Le projet est sous **GPL-3.0-or-later**. Toute contribution est distribuée sous cette même licence. Pas de CLA, aucune cession de droits : vous conservez votre copyright.

## DCO

Chaque commit porte une ligne `Signed-off-by`, ajoutée par `git commit -s`. Elle atteste, selon le [Developer Certificate of Origin 1.1](https://developercertificate.org), que vous avez le droit de proposer ce code. Pour signer après coup : `git rebase --signoff main`.

## Proposer un changement

1. Une branche par sujet, des commits signés.
2. Si le comportement change : partir du contrat, puis du test, puis du code.
3. Les contrôles de [developpement.md](docs/developpement.md) au vert.
4. Une pull request vers `main` qui explique pourquoi.

Le moteur de filtrage est commun aux deux applications. Une évolution de son comportement se propose d'abord dans le dépôt Android ; voir [references.md](docs/references.md).
