# GPL et App Store

Note d'analyse, pas un avis juridique. L'application est sous GPL-3.0-or-later et rien n'est publié.

## Le problème

L'article 10 de la GPL v3 interdit d'imposer des restrictions supplémentaires à ceux qui reçoivent le programme. L'article 6 demande, pour un appareil grand public, les informations permettant d'installer une version modifiée. Or l'App Store ajoute ses conditions d'usage et ses mesures techniques. La FSF juge depuis 2010 ces conditions incompatibles avec la GPL, et VLC a été retiré de l'App Store en 2011 après la plainte d'un de ses contributeurs.

## Qui peut agir

Le titulaire du copyright n'est pas lié par la licence qu'il accorde aux autres. Tant qu'Antoine VALENTIN détient tous les droits, il peut distribuer l'application autrement.

Dès qu'un tiers contribue sous GPL, son accord devient nécessaire. Le DCO n'y change rien : il atteste l'origine d'une contribution, il ne transfère aucun droit.

## Les possibilités

| Voie | Effet |
|---|---|
| Installation depuis Xcode | Aucun conflit. Voir [installation](installation.md). |
| Permission additionnelle (article 7) autorisant l'App Store | Reste libre. Demande l'accord de tous les titulaires, à obtenir avant les contributions externes. |
| Double licence par le titulaire | Même condition |
| TestFlight | Mêmes conditions d'Apple, donc même question |

Une décision avant la première contribution externe est la plus simple à prendre.
