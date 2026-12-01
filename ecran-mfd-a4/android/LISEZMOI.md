# Écran MFD sur l'Audi A4 B9 avec un boîtier Android CarPlay

Le MMI de l'Audi n'accepte pas d'application extérieure. Un **boîtier « CarPlay → Android »** (« AI Box ») contourne ça :
il se branche sur le port USB CarPlay, l'Audi le prend pour un iPhone et affiche son écran (tactile compris).
Le boîtier fait tourner Android, donc l'app **MFD** (`app-release.apk`) peut y être installée.

## Choisir le boîtier

- **Android** avec accès aux fichiers / installation d'APK (presque tous les « AI Box »).
- **Bluetooth** intégré (pour l'adaptateur OBD).
- Compatible **Audi MIB3** (Audi 2020-2021 et après) et **CarPlay filaire** d'origine.
- 100 à 200 € (Carlinkit, Ottocast, etc.).

## Installer l'app

1. Copiez `app-release.apk` sur une clé USB / carte micro-SD, ou téléchargez-le directement sur le boîtier.
2. Sur le boîtier : ouvrez le fichier avec le gestionnaire de fichiers → **Installer**.
   Si Android bloque : autorisez « Installer des applis inconnues » pour le gestionnaire de fichiers.
3. Ouvrez **MFD** → acceptez l'autorisation **Appareils à proximité / Bluetooth**.

## Connecter l'OBD

- Fermez toute autre app OBD (sur le boîtier **et** sur votre téléphone, sinon le téléphone garde l'adaptateur).
- MFD → **RÉGLAGES** → **CONNEXION OBD-II (ELM327 BLUETOOTH)** → choisissez l'adaptateur (« OBD BLE », « OBDII »…).
- Ensuite, **à chaque démarrage, l'app se reconnecte toute seule**, même si l'adaptateur s'éteint et se rallume.
- Fonctionne avec les adaptateurs Bluetooth LE, Bluetooth classique (appairez-le d'abord dans les paramètres Android, code souvent 1234 ou 0000) et Wi-Fi (bouton Wi-Fi).

## Démarrage automatique avec la voiture

- L'app essaie de se lancer toute seule au démarrage du boîtier.
- Sur Android 10 et plus, il faut l'autoriser : Paramètres → Applis → MFD → **Afficher par-dessus les autres applis** → Autoriser.
- Beaucoup de boîtiers ont aussi leur propre réglage « Lancement automatique » / « Auto start app » : choisissez MFD.

## Bon à savoir

- Bouton retour : l'app passe en arrière-plan (elle continue de lire l'OBD).
- L'APK est signé avec une clé de développement : si une mise à jour refuse de s'installer, désinstallez d'abord l'ancienne version.
