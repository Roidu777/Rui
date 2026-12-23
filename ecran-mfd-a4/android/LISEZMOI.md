# Écran MFD sur l'Audi A4 B9 avec un boîtier Android CarPlay

Le MMI de l'Audi n'accepte pas d'application extérieure. Un **boîtier « CarPlay → Android »** (« AI Box ») contourne ça :
il se branche sur le port USB CarPlay, l'Audi le prend pour un iPhone et affiche son écran (tactile compris).
Le boîtier fait tourner Android, donc l'app **MFD** (`MFD-2.1.apk`) peut y être installée. Elle marche aussi sur une
tablette ou un téléphone Android (Android 7 ou plus récent) fixé dans la voiture.

## Choisir le boîtier

- **Android** avec accès aux fichiers / installation d'APK (presque tous les « AI Box »).
- **Bluetooth** intégré (pour l'adaptateur OBD).
- Compatible **Audi MIB3** (Audi 2020-2021 et après) et **CarPlay filaire** d'origine.
- 100 à 200 € (Carlinkit, Ottocast, etc.).

## Installer l'app

1. Copiez `MFD-2.1.apk` sur une clé USB / carte micro-SD, ou téléchargez-le directement sur le boîtier.
2. Sur le boîtier : ouvrez le fichier avec le gestionnaire de fichiers → **Installer**.
   Si Android bloque : autorisez « Installer des applis inconnues » pour le gestionnaire de fichiers.
3. Ouvrez **MFD** → acceptez l'autorisation **Appareils à proximité / Bluetooth**.

Mise à jour : installez la nouvelle version par-dessus l'ancienne, les réglages sont gardés.

## Connecter l'OBD

- Fermez toute autre app OBD (sur le boîtier **et** sur votre téléphone, sinon le téléphone garde l'adaptateur).
- MFD → **RÉGLAGES** → **CONNEXION BLUETOOTH (ELM327)**, ou le grand bouton **CONNECTER L'ADAPTATEUR OBD** de la première
  page. S'il n'y a qu'un adaptateur OBD en vue (« OBD BLE », « OBDII »…), la connexion se fait toute seule ; sinon, choisissez
  le vôtre dans la liste.
- La recherche dure 5 secondes au plus. Si rien n'est trouvé, un message dit quoi vérifier (contact, autre app OBD ouverte,
  Bluetooth éteint, autorisation refusée…) et propose de réessayer.
- Ensuite, **à chaque démarrage, l'app se reconnecte toute seule**, même si l'adaptateur s'éteint et se rallume, ou si le
  Bluetooth du boîtier ne s'allume qu'après l'app.
  Contact coupé, l'indicateur affiche **CONTACT ?** puis la lecture reprend seule dès que le contact est mis.
- Fonctionne avec les adaptateurs Bluetooth LE, Bluetooth classique (appairez-le d'abord dans les paramètres Android, code
  souvent 1234 ou 0000) et Wi-Fi (bouton **CONNEXION WI-FI**, après avoir rejoint le Wi-Fi de l'adaptateur).
- **MODE DÉMO (DÉCONNECTER)** coupe la connexion et oublie l'adaptateur.

## Ce que fait l'app

L'app affiche la même page que la version web et lui fournit seulement la liaison (Bluetooth LE, Bluetooth classique ou
Wi-Fi). Toutes les fonctions sont donc identiques sur le téléphone et sur l'écran de l'Audi : boost demandé, huile Simos 18,
chronos 0-100 / 80-120, onglet **DIAG** complet (test complet, codes défaut, scan des calculateurs), thèmes, alertes.
En plus : **DIAG → PARTAGER** envoie le rapport par e-mail ou messagerie, et l'annonce vocale des alertes utilise la voix
d'Android (si une voix française est installée).

## Démarrage automatique avec la voiture

- Dans MFD : **RÉGLAGES → S'OUVRIR AU DÉMARRAGE**. Le bouton indique **OUI** ou **NON**.
- S'il indique **NON** (Android 10 et plus) : touchez-le, choisissez **MFD** dans la liste, puis autorisez l'affichage
  par-dessus les autres applis.
- Beaucoup de boîtiers ont aussi leur propre réglage « Lancement automatique » / « Auto start app » : choisissez MFD.

## Bon à savoir

- Bouton retour : l'app passe en arrière-plan ; la liaison avec l'adaptateur reste ouverte et l'affichage reprend dès qu'on revient sur MFD.
- L'app garde l'écran allumé tant qu'elle est affichée.
- L'affichage est le même sur un vieux boîtier ou une vieille tablette jamais mis à jour (à partir d'Android 9). Si l'app
  affiche « Le composant web de cet appareil est trop ancien », mettez à jour **Android System WebView** et **Chrome** dans
  le Play Store.
- **L'app se ferme toute seule juste après son ouverture ?** Rouvrez-la. Certains composants web jamais mis à jour (constaté
  avec la version 74, celle d'origine d'Android 10) plantent quand ils dessinent la page avec la puce graphique. Au lancement
  suivant, MFD s'en passe : c'est l'« affichage de secours », sans lueurs et un peu moins fluide, signalé dans le journal de
  l'onglet DIAG. Mettre à jour **Android System WebView** rend l'affichage normal.
- L'APK est signé avec une clé de développement : si une mise à jour refuse de s'installer (« conflit avec un package existant »), désinstallez d'abord l'ancienne version (les réglages de la page sont alors remis à zéro).
