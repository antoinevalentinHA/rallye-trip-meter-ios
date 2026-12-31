# Journal des modifications

## [Non publié] 0.1.0

Première version iOS, portée du commit Android `5eadd08a95d8`.

- Compteurs partiel et total, vitesse, corrections ±10 m et ±100 m, remises à zéro, calibration.
- Filtre anti-dérive identique à celui d'Android, vérifié sur des entrées communes.
- Règles des contrats qu'Android n'applique pas encore : fraîcheur et précision des positions, trous de réception, pause sans rattrapage. Voir le [registre des divergences](docs/conformite/divergences.md).
- Mesure écran verrouillé, sauvegarde automatique, reprise en pause après une interruption.
- Journal JSONL, export GPX, relecture des traces après la session. Les positions refusées y figurent avec leur motif.
- Heure de l'iPhone fausse ou changée en route compensée, cadence du GPS sans effet sur la distance.
- L'écran annonce une distance non mesurée, incomplète ou incertaine.
- Interface portrait et paysage pour iPhone.
