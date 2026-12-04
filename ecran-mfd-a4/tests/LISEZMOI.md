# Tests automatiques de l'écran MFD

`simulateur.js` imite un adaptateur **ELM327** branché sur l'Audi (calculateur moteur Simos 18, boîte, quelques calculateurs
avec codes défaut). Il est injecté dans la page `index.html`, qui croit parler à un vrai adaptateur Bluetooth, à l'app Android
ou à l'app iPhone. `run.js` déroule les scénarios dans Chromium (Playwright) et vérifie ce qui s'affiche.

## Lancer les tests

```sh
cd ecran-mfd-a4/tests
npm install --no-save playwright@1.63.0
npx playwright install chromium
node run.js            # tous les scénarios
node run.js DIAG       # seulement ceux dont le nom contient « DIAG »
```

Les tests tournent aussi tout seuls sur GitHub à chaque modification de la page (`.github/workflows/mfd-tests.yml`).

## Ce qui est vérifié

- Mode démo (valeurs simulées, filigrane DÉMO).
- Connexion Bluetooth : lecture groupée de plusieurs valeurs par requête, réponse rapide, huile Audi en session étendue,
  boost demandé, tension batterie.
- Adaptateur « simple » (sans lecture groupée ni réponse rapide).
- Contact coupé puis remis : attente, reprise automatique, aucune valeur perdue.
- Liaison perdue : « -- » partout (jamais de valeur inventée), puis reconnexion automatique.
- Chronos 0-100 et 80-120 km/h.
- Onglet DIAG : codes OBD (trames multiples), VIN, scan des calculateurs, effacement, reprise de la lecture.
- Rapport technique copiable, alerte de température d'eau.
- Huile en session normale, et calculateur qui refuse l'OBD en session étendue.
- App Android (la page dialogue avec l'adaptateur à travers l'app) et app iPhone (valeurs et état envoyés par l'app).
- Thème mémorisé, témoin de passage de rapport, affichage portrait sans débordement.

## Limites

Le simulateur reproduit le comportement attendu d'un ELM327 et d'un calculateur Simos 18 ; il ne remplace pas un essai dans
la voiture. Les réponses réelles de la voiture peuvent être récupérées avec **DIAG → COPIER LE RAPPORT** pour enrichir le
simulateur.
