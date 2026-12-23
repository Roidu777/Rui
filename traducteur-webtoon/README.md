# Traducteur webtoon

Traduit en français les bulles d'un chapitre de vortexscans.org pendant que tu le fais défiler dans **Safari**, sur iPhone ou iPad. Le texte anglais est effacé et remplacé dans la bulle, plusieurs écrans avant que tu arrives.

## Installer (une seule fois)

1. Installe l'app gratuite [Userscripts](https://apps.apple.com/fr/app/userscripts/id1463298887) et ouvre-la une fois.
2. Va dans **Réglages > Apps > Safari > Extensions > Userscripts** (avant iOS 18 : Réglages > Safari > Extensions). Active « Autoriser l'extension » et mets « Tous les sites web » sur **Autoriser**.
3. Ouvre [ce lien](https://raw.githubusercontent.com/roidu777/rui/claude/laughing-rubin-hi24h0/traducteur-webtoon/traducteur-webtoon.user.js) dans Safari. Une page de code s'affiche, c'est normal.
4. Touche le bouton à gauche de l'adresse du site, puis **Userscripts**, puis **Install**.
5. Ouvre un chapitre sur vortexscans.org dans Safari et touche **Traduire en français**, en bas à droite.
6. Choisis une qualité, puis colle ta clé API Claude.

## La clé API

La traduction est faite par Claude et se paie à l'usage, à part d'un abonnement Claude.

1. Crée un compte sur [platform.claude.com](https://platform.claude.com) et achète un peu de crédit. Il n'est pas remboursable et expire au bout d'un an : commence petit.
2. Crée une clé sur la [page des clés](https://platform.claude.com/settings/keys) et copie-la. Elle commence par `sk-ant-`.
3. Tu peux fixer une limite de dépense mensuelle sur [cette page](https://platform.claude.com/spending/spend-limits).

Garde ta clé pour toi : quelqu'un qui l'a peut dépenser ton crédit.

| Qualité | Modèle | Coût estimé par chapitre |
|---|---|---|
| Rapide | Haiku | 0,03 $ |
| Soignée | Sonnet | 0,60 $ |
| Maximale | Opus | 1,30 $ |

Estimation pour un chapitre d'une quarantaine d'images. Le coût réel s'affiche dans le panneau. Relire un des 40 derniers chapitres ne coûte rien.

## Bon à savoir

- Compte environ 36 Mo par chapitre en plus de la lecture normale. Le Wi-Fi est préférable.
- Les images du chapitre sont envoyées à Anthropic pour être traduites. La clé reste dans l'extension : le site ne peut pas la lire.
- Les bruitages dessinés et les textes en japonais ou en coréen ne sont pas traduits.
- Les deux premiers écrans d'un chapitre peuvent apparaître en anglais quelques secondes.
- Le bouton rond en bas à droite permet de couper la traduction, de changer de qualité ou de refaire un chapitre.

## Si ça ne marche pas

- **Pas de bouton** : vérifie que tu es dans Safari, sur la page d'un chapitre, et que l'étape 2 est faite. Recharge la page.
- **Bouton rouge « ! »** : touche-le, le problème et la solution sont écrits dedans.
- **Mise à jour** : rouvre le lien de l'étape 3 et réinstalle. Ta clé et tes réglages restent.

## Développement

Tout est dans `traducteur-webtoon.user.js`, sans dépendance. Tests du moteur : `node dev/test.js`.

La police Comic Neue Bold est incluse dans le script, sous licence SIL Open Font License (`OFL.txt`).
