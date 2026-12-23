# MFD sur l'écran de l'Audi avec un iPhone (CarPlay)

L'écran de l'Audi (MMI) n'accepte aucune app extérieure : la tuile **ACHATS** ne vend que des options Audi. En revanche, il
affiche CarPlay. Trois façons d'y mettre MFD, de la plus simple à la plus complète :

| | Ce qu'on voit sur l'Audi | Ce qu'il faut |
|---|---|---|
| **1. « À l'écoute »** | L'image du MFD (boost, températures) et les valeurs en texte, une fois par seconde | Rien à installer : la page web dans **Bluefy** |
| **2. App iPhone** | Pareil, même iPhone verrouillé, plus une **carte en direct** sur le tableau de bord CarPlay (iOS 26 ou plus) | Un ordinateur (PC ou Mac) et un compte Apple **gratuit** |
| **3. App iPhone en plein écran** | Tout l'écran, comme sur le téléphone | Un compte Apple payant (99 €/an) **et** l'accord d'Apple |

Pour un affichage en plein écran sans Apple, un boîtier Android reste la solution : [`../android/`](../android/LISEZMOI.md).

**Pas de CarPlay dans le menu de l'Audi ?** C'est une option d'Audi, « Audi smartphone interface ». Dans certains pays, Audi la
vend aussi après coup pour les A4 à partir de 2020 : regardez dans **ACHATS** ou dans l'app **myAudi**.

## 1. « À l'écoute », sans rien installer

CarPlay montre le titre et la pochette du son joué par l'iPhone, même s'il vient d'une page web. MFD joue donc un son muet et
met ses valeurs à la place du titre et de la pochette.

1. Reliez l'iPhone à l'Audi en CarPlay : par câble sur la prise USB, ou sans fil (associez-le en Bluetooth depuis l'Audi, puis
   acceptez CarPlay sur l'iPhone).
2. Dans Bluefy, ouvrez la page MFD et connectez l'adaptateur OBD comme d'habitude.
3. **RÉGLAGES → AFFICHER SUR L'ÉCRAN DE LA VOITURE.**
4. Sur l'écran de l'Audi, ouvrez **« À l'écoute »** dans CarPlay.

- **Suivant / précédent** (écran ou volant) changent de vue : boost, températures, tout.
- **Écran vide, ou encore la musique d'avant ?** Quittez « À l'écoute » et rouvrez-le : il faut l'ouvrir après avoir lancé MFD.
- **Pour voir le cadran en image**, et pas seulement les valeurs en texte : dans CarPlay, ouvrez **Réglages** et activez
  **« Afficher l'illustration d'album »** (peut-être dans **Affichage**).
- La musique et la radio s'arrêtent pendant ce temps : pour la voiture, MFD est le son en cours.
- Gardez la page ouverte. Si vous quittez Bluefy, l'écran de la voiture affiche **EN PAUSE** au lieu d'anciennes valeurs.
- Une alerte de température s'affiche en rouge, dans l'image et dans le titre.
- La fois suivante, l'affichage reprend dès que vous connectez l'adaptateur.

### Sans CarPlay, en audio Bluetooth (pas encore essayé)

Relié en simple Bluetooth, un téléphone envoie aussi à l'Audi le titre du morceau en cours : MFD y met ses valeurs de la même façon.

1. Reliez l'iPhone à l'Audi en Bluetooth, comme pour écouter de la musique.
2. Dans la page MFD, touchez le même bouton **AFFICHER SUR L'ÉCRAN DE LA VOITURE**.
3. Sur l'Audi, ouvrez **Média** (♫) et choisissez l'iPhone.

Ici, pas d'image : seulement le titre, et parfois les deux lignes du dessous. La vue **TOUT** met donc l'essentiel dans le titre :
`1.10 bar · H 92° · E 90°` (H : huile, E : eau).

**Derrière le volant :** d'après des propriétaires d'A4, l'onglet Média du virtual cockpit montre lui aussi le titre envoyé par
l'iPhone. À regarder dans la vôtre, avec CarPlay comme en Bluetooth.

## 2. App iPhone, sans autorisation d'Apple

Elle lit l'adaptateur elle-même et continue iPhone verrouillé ou dans une autre app. Elle ajoute :

- **« À l'écoute »**, avec le même bouton dans RÉGLAGES. Ensuite, l'affichage reprend tout seul dès que l'app est ouverte dans
  la voiture et reçoit des données, et il s'arrête quand vous quittez la voiture ;
- une **carte en direct** (huile, eau, boost) sur l'écran verrouillé et, à partir d'iOS 26, sur le **tableau de bord CarPlay**.
  Elle apparaît toute seule quand les données arrivent et que l'app est ouverte. La musique et la radio continuent. iOS ne
  la redessine que toutes les quelques secondes : parfait pour les températures, pas pour suivre le boost. La première fois,
  l'iPhone demande sur l'écran verrouillé s'il doit l'accepter : **Autoriser**.

### L'installer depuis un PC ou un Mac

Il faut le fichier `MFD.ipa` et un outil comme [Sideloadly](https://sideloadly.io) :

1. Branchez l'iPhone à l'ordinateur par câble, ouvrez Sideloadly et glissez-y `MFD.ipa`.
2. Entrez votre identifiant Apple (gratuit) et lancez l'installation.
3. Sur l'iPhone : **Réglages → Confidentialité et sécurité → Mode développeur** (l'iPhone redémarre), puis
   **Réglages → Général → VPN et gestion de l'appareil** → faites confiance à votre compte.
4. Avec un compte gratuit, Apple limite l'app à **7 jours** : refaites l'installation chaque semaine, les réglages sont gardés.

### La lancer toute seule en montant en voiture

App **Raccourcis** → **Automatisation** → **CarPlay** → **Se connecte** → **Exécuter immédiatement** → action
**« Afficher MFD sur CarPlay »**.

## 3. App iPhone en plein écran

Apple réserve le dessin libre sur CarPlay aux apps de navigation, après accord. Demande : [`DEMANDE-APPLE.md`](DEMANDE-APPLE.md).
Il faut un Mac avec Xcode et un compte Apple Developer payant.

1. Dans le Terminal du Mac, depuis ce dossier : `brew install xcodegen`, `xcodegen`, puis `open MFD.xcodeproj`.
2. Une fois l'accord obtenu : developer.apple.com → votre App ID → cochez **CarPlay Navigation** et régénérez le profil.
3. Dans Xcode, choisissez votre équipe et un identifiant à vous (`project.yml`, celui de la carte se termine par `.carte`).
4. Branchez l'iPhone et lancez l'app.

CarPlay ne transmet pas les touchers à l'écran dessiné : les boutons de la barre du haut servent à changer de page (**Page**),
à lancer le chrono (**Chrono**) et à le remettre à zéro (**RAZ**).

## Adaptateur OBD

| Type | Exemples | Avec l'iPhone |
|---|---|---|
| **Bluetooth LE (4.0)**, recommandé | OBD BLE, Vgate iCar Pro BLE, OBDLink CX, Veepeak OBDCheck BLE+ | ✅ Marche aussi avec CarPlay **sans fil**. Reconnexion automatique. |
| **Wi-Fi** | ELM327 « WiFi_OBDII » | ✅ App iPhone seulement, et **CarPlay par câble** : l'iPhone doit rejoindre le Wi-Fi de l'adaptateur. |
| Bluetooth « classique » (2.0, sans LE) | Certains ELM327 anciens | ❌ Impossible sur iPhone (limite d'Apple). |

Fermez les autres apps OBD avant de vous connecter : l'adaptateur n'accepte qu'une connexion à la fois.

## Bon à savoir

- L'indicateur affiche **CONNEXION…**, **OBD** (en direct), **CONTACT ?** (contact coupé, reprise automatique) ou
  **LIAISON PERDUE** (reconnexion automatique). Sans données, les valeurs affichent « -- », jamais d'anciens chiffres.
- **Température d'huile** : cherchée automatiquement aux adresses connues, en lecture seule. L'A4 de 2021 (calculateur 8W0907115R) ne
  répond à aucune : l'app affiche alors la charge moteur.
- L'onglet **DIAG** ne marche que dans la page web (Bluefy) : l'app iPhone fait l'affichage.

## Ce qui a été essayé

Sur un iPhone et un écran CarPlay **simulés** par Xcode (iOS 26.2 et 26.5, écran de 800 × 480), avec un faux adaptateur OBD.
**Pas encore dans une vraie Audi.**

| | Résultat |
|---|---|
| Page seule, dans Safari | Titre, valeurs et image transmis à l'iPhone chaque seconde ; valeurs lues dans « À l'écoute » |
| App, sans l'accord d'Apple | Valeurs en direct dans « À l'écoute », iPhone verrouillé compris ; pause et reprise depuis la voiture |
| App fermée | L'écran de la voiture se vide ; le bouton lecture de la voiture relance l'app |
| Carte en direct | Affichée sur l'écran verrouillé ; tableau de bord CarPlay pas vérifié : il ne s'ouvre pas dans le simulateur |

- **L'image** n'apparaît pas toujours : sur un petit écran, iOS n'en garde qu'un fond coloré et affiche les valeurs en texte. Sur
  un écran large, elle dépend du réglage de la pochette dans CarPlay : **Réglages → Affichage**.
