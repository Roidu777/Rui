# Tests automatiques de l'écran MFD

`simulateur.js` imite un adaptateur **ELM327** branché sur l'Audi (calculateur moteur Simos 18, boîte, quelques calculateurs
avec codes défaut), d'après la documentation de l'ELM327 : écho, en-têtes, filtres, contrôle de flux, réponses de plusieurs
calculateurs mélangées. Il est injecté dans la page `index.html`, qui croit parler à un vrai adaptateur Bluetooth, à l'app Android
ou à l'app iPhone. `run.js` déroule les scénarios dans Chromium (Playwright) et vérifie ce qui s'affiche.

## Lancer les tests

```sh
cd ecran-mfd-a4/tests
npm install --no-save playwright@1.63.0
npx playwright install chromium
node run.js            # tous les scénarios (environ 1 minute)
node run.js DIAG       # seulement ceux dont le nom contient « DIAG »
```

Les scénarios tournent en même temps, un par processeur ; ceux qui mesurent des temps passent à la fin, à part.

Les tests tournent aussi tout seuls sur GitHub à chaque modification de la page (`.github/workflows/mfd-tests.yml`).

## Ce qui est vérifié

**Liaison et lecture**
- Mode démo (valeurs simulées, filigrane, bouton de connexion) ; rien de la démo ne reste après la connexion.
- Connexion Bluetooth : lecture groupée, réponse rapide, huile Audi en session étendue, boost demandé, tension batterie.
- **Au rythme d'un vrai adaptateur** : connexion, test complet, puis reprise normale.
- La valeur de la page affichée est lue le plus souvent, sans oublier les autres.
- Adaptateur simple (sans lecture groupée ni réponse rapide), clone qui garde ses filtres ou sans contrôle de flux.
- Contact coupé puis remis, y compris pendant la recherche de l'huile ; adaptateur qui redémarre au démarrage du moteur.
- Liaison perdue : « -- » partout (jamais de valeur inventée), reconnexion automatique, maximums gardés.
- Réponse en retard (pas de décalage), envoi raté sans déconnexion, Bluetooth figé à la connexion.
- Valeur que la voiture ne donne plus : effacée au lieu de rester figée.
- Huile en session normale, calculateur qui refuse l'OBD en session étendue, retour à la charge moteur.

**Affichage et diagnostic**
- Test complet : résumé, rapport copié, jamais de numéro VIN dedans, message clair s'il est interrompu.
- Onglet DIAG : codes OBD par calculateur (trames multiples), VIN, scan, effacement confirmé, reprise de la lecture.
- Rien de coupé, de serré ni hors écran sur les 5 pages, dans 10 tailles d'écran, couché et debout.
- Moteur web ancien (boîtier Android jamais mis à jour) : même affichage que sur un appareil récent, sinon message clair.
- Appareil lent : lueurs et lignes de balayage enlevées toutes seules. Clavier d'Android : le champ à remplir reste visible.
- Alerte de température (bandeau, voix), moteur froid en bleu, thème, témoin de rapport, glissement entre pages.
- Chronos 0-100 et 80-120 km/h.
- Écran de la voiture (« À l'écoute » de CarPlay) : image et textes publiés, vues changées par les boutons du volant, alerte,
  pause quand la page n'est plus à l'écran, reprise en connectant l'adaptateur (jamais en démo).
- App Android (la page dialogue avec l'adaptateur à travers l'app, recherche visible, message si rien n'est trouvé) et app
  iPhone (valeurs et état envoyés par l'app, seuils et écran de la voiture transmis à l'app).

`android/essai.js` installe l'app dans un **vrai Android** (émulateurs Android 7, 9, 10, 11 et 14 lancés par
`.github/workflows/android-mfd.yml`) et la relie à ce même simulateur, comme à un adaptateur Wi-Fi : premier lancement,
autorisation refusée, connexion, test complet, partage, clavier, retour arrière, coupure et reprise, page arrêtée par
Android, affichage de secours après un plantage, vrai redémarrage du boîtier, mise à jour vers la version livrée.

Sur Android 14, l'app est aussi essayée en **Bluetooth LE** : `android/adaptateur_ble.py` imite un adaptateur « OBD BLE »
grâce à [Bumble](https://google.github.io/bumble/platforms/android.html), relié à la puce Bluetooth virtuelle de
l'émulateur. Recherche, connexion, test complet, adaptateur éteint puis rallumé, Bluetooth coupé puis remis, app fermée
puis rouverte, boîtier redémarré.

`ios/main.swift` fait la même chose pour le code de l'app iPhone (`carplay/MFD/OBDManager.swift`) : 62 vérifications,
lancées sur un Mac par `.github/workflows/ios-mfd.yml` avant la compilation de l'app.

## Limites

Le simulateur reproduit le comportement attendu d'un ELM327 et d'un calculateur Simos 18 ; il ne remplace pas un essai dans
la voiture. Le premier rapport de la vraie voiture (23 décembre 2026) a montré que son calculateur (8W0907115R) ne se comporte pas comme un
Simos 18 : il refuse les adresses connues de l'huile et du boost demandé. Trois scénarios reprennent ce cas.

Les réponses réelles de la voiture peuvent être récupérées avec **DIAG → COPIER LE RAPPORT** pour enrichir le
simulateur.
