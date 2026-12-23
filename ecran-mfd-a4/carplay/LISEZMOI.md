# Écran MFD sur l'Audi A4 B9 via Apple CarPlay

Une app iPhone qui affiche le tableau de bord (`../index.html`) sur l'écran MMI quand l'iPhone est connecté en CarPlay.
Les données moteur viennent d'un adaptateur OBD-II Bluetooth branché sur la voiture.

## Ce qu'il vous faut

| | |
|---|---|
| Un **Mac** avec **Xcode 15 ou plus récent** | Obligatoire : on ne peut pas compiler une app iPhone sans ça. |
| Un **compte Apple Developer** payant (99 €/an) | Nécessaire pour l'autorisation CarPlay. Un compte gratuit ne suffit pas. |
| L'**autorisation CarPlay d'Apple** | À demander, voir l'étape 2. **Sans elle, l'app ne s'affichera pas dans la voiture** (elle marchera dans le simulateur seulement). |
| Un iPhone sous **iOS 16 ou plus récent** | |
| Un adaptateur **ELM327 Bluetooth LE (4.0) ou Wi-Fi** | Voir « Adaptateur OBD » ci-dessous. |

## Étapes

1. **Générer le projet Xcode** (dans le Terminal du Mac, depuis ce dossier) :
   ```sh
   brew install xcodegen
   xcodegen
   open MFD.xcodeproj
   ```
2. **Demander l'autorisation CarPlay** sur https://developer.apple.com/contact/carplay/
   - Catégorie : **Navigation** (c'est la seule qui permet d'afficher un écran personnalisé).
   - Apple répond en général sous quelques jours à quelques semaines. Elle peut refuser, puisque l'app ne fait pas de guidage. Dans ce cas, voir « Plan B » plus bas.
   - Une fois l'accès accordé : developer.apple.com → Certificates, IDs & Profiles → votre App ID → cochez **CarPlay Navigation**, puis créez un profil de provisionnement qui l'inclut.
3. **Dans Xcode** : cible MFD → onglet *Signing & Capabilities* → choisissez votre équipe et mettez un identifiant à vous (ex. `com.votrenom.mfd`, à reporter dans `project.yml`).
4. **Tester sans voiture** : lancez sur le simulateur iPhone puis menu *I/O → External Displays → CarPlay*. L'écran CarPlay s'ouvre avec le tableau de bord (ici l'autorisation d'Apple n'est pas vérifiée).
5. **Installer sur l'iPhone** : branchez l'iPhone au Mac, sélectionnez-le dans Xcode, ▶︎ Run.
6. **Dans la voiture** :
   - Branchez l'adaptateur OBD (prise sous le volant, à gauche), mettez le contact.
   - Ouvrez l'app MFD sur l'iPhone → onglet **RÉGLAGES** → **CONNEXION BLUETOOTH (ELM327)**. S'il n'y a qu'un adaptateur OBD en
     vue, la connexion se fait toute seule ; sinon, choisissez le vôtre dans la liste.
   - Connectez l'iPhone en CarPlay (câble USB ou sans fil selon votre MMI) et ouvrez l'icône **MFD** sur l'écran de l'Audi.

## Adaptateur OBD

| Type | Exemples | Avec l'iPhone |
|---|---|---|
| **Bluetooth LE (4.0)**, recommandé | Vgate iCar Pro BLE, OBDLink CX, Veepeak OBDCheck BLE+ | ✅ Marche aussi avec CarPlay **sans fil**. Reconnexion automatique à chaque démarrage. |
| **Wi-Fi** | ELM327 « WiFi_OBDII » | ✅ Mais l'iPhone doit rejoindre le Wi-Fi de l'adaptateur, donc **CarPlay par câble uniquement**. |
| Bluetooth « classique » uniquement (2.0, sans LE) | Certains ELM327 anciens | ❌ Impossible sur iPhone (limite d'Apple). Astuce : si l'adaptateur marche déjà avec une app OBD sur iPhone (Car Scanner…), il est en Bluetooth LE et convient. |

Fermez les autres apps OBD avant de vous connecter : l'adaptateur n'accepte qu'une connexion à la fois.
Connexion : app MFD sur l'iPhone → **RÉGLAGES** → bouton **Bluetooth** (choisir l'adaptateur s'il y en a plusieurs) ou bouton **Wi-Fi**.
Le journal sous les boutons indique où en est la connexion. « MODE DÉMO » coupe la connexion et oublie l'adaptateur.

## Utilisation sur l'écran de l'Audi

CarPlay ne transmet pas les touchers directement à l'écran personnalisé. On utilise donc les boutons de la barre du haut :

- **Page** : Moniteur → Graphe → Chrono
- **Chrono** : 1er appui démarre, appuis suivants = tour (à utiliser sur circuit)
- **RAZ** : remet le chrono à zéro

## Bon à savoir

- L'app lit l'OBD elle-même (même logique que la page web) et envoie les valeurs aux deux écrans, téléphone et CarPlay.
  Boost, papillon et vitesse sont lus ensemble et en priorité ; une valeur que la voiture ne donne plus s'efface.
- **Température d'huile** : trouvée automatiquement sur le calculateur Simos 18 (2.0 TFSI DMSA), en session normale ou
  en session de diagnostic étendue (lecture seule). Si elle n'est pas trouvée, la 4e case affiche la **charge moteur**.
- **Boost** = pression collecteur − pression atmosphérique. Le repère ▲ montre le boost **demandé** par le calculateur
  quand il est disponible (vérifié par rapport à la pression réelle).
- Indicateur en haut : **CONNEXION…**, **OBD** (données en direct), **CONTACT ?** (contact coupé : reprise automatique,
  tension batterie affichée), **LIAISON PERDUE** (reconnexion automatique, y compris si le Bluetooth de l'iPhone a été
  coupé puis remis). Sans données, les valeurs affichent « -- ».
  Sans adaptateur choisi, l'écran tourne en **mode démo** (filigrane « DÉMO »).
- L'onglet **DIAG** (test complet, codes défaut, scan des calculateurs) est disponible dans la version web (Bluefy) : l'app iPhone fait
  l'affichage.
- Une app de type « navigation » qui ne fait pas de navigation serait refusée sur l'App Store. Ce projet est fait pour **votre usage personnel**, installé depuis Xcode. Avec un compte payant, l'app installée reste valable 1 an avant d'être réinstallée.

## Plan B si Apple refuse l'autorisation Navigation

Apple propose depuis iOS 16 la catégorie **« Driving Task »** (tâches liées à la conduite), plus facile à obtenir. Elle n'autorise que des écrans standard (listes, grilles) et pas un dessin libre. On pourrait afficher les valeurs (boost, températures…) sous forme de liste mise à jour en direct, mais sans la jauge animée.
