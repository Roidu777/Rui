# Écran MFD — Audi A4 B9

Tableau de bord façon écran multifonction des années 2000 : boost (avec boost demandé par le calculateur), régime,
températures, papillon, huile, graphe, chrono et accélérations, diagnostic. Données réelles via un adaptateur OBD-II ELM327.

| Où l'afficher | Comment | Dossier |
|---|---|---|
| **Téléphone** (tout de suite) | Page web dans l'app **Bluefy** (iPhone) ou **Chrome** (Android) | lien ci-dessous |
| **Écran de l'Audi** (solution réaliste) | Boîtier Android CarPlay (« AI Box ») + app Android MFD | [`android/`](android/LISEZMOI.md) |
| **Écran de l'Audi** (via iPhone) | App iPhone MFD + autorisation CarPlay d'Apple | [`carplay/`](carplay/LISEZMOI.md), [`DEMANDE-APPLE.md`](carplay/DEMANDE-APPLE.md) |

## Sur le téléphone

Lien (toujours la dernière version) :
**https://raw.githack.com/Roidu777/Rui/claude/sweet-dirac-a311rs/ecran-mfd-a4/index.html**

1. iPhone : installez **Bluefy – Web BLE Browser** (Safari ne sait pas faire de Bluetooth) et ouvrez le lien dedans.
   Android : ouvrez le lien dans **Chrome**.
2. Branchez l'adaptateur (prise OBD sous le volant, à gauche), mettez le contact, fermez les autres apps OBD.
3. Touchez l'indicateur **DÉMO** en haut (ou **RÉGLAGES → Bluetooth**) et choisissez l'adaptateur (« OBD BLE »…).
4. Ensuite la page **se reconnecte toute seule** : à l'ouverture, quand l'adaptateur s'éteint et se rallume, quand le
   contact est coupé puis remis.

## L'indicateur en haut de l'écran

| Affichage | Signification |
|---|---|
| **DÉMO** (filigrane « DÉMO ») | Valeurs simulées : aucun adaptateur connecté. Un toucher lance la connexion. |
| **CONNEXION…** | Connexion à l'adaptateur et préparation de la voiture. |
| **OBD 12 Hz** | Données en direct (nombre de lectures par seconde). |
| **CONTACT ?** | Adaptateur connecté mais la voiture ne répond pas (contact coupé). Reprise automatique dès que le contact est mis. La tension batterie reste affichée. |
| **LIAISON PERDUE** | Adaptateur éteint ou hors de portée : reconnexion automatique. |

Hors données en direct, les valeurs affichent **« -- »** : l'écran n'invente jamais de valeurs.

## Fonctions

- **MONITEUR** : boost (bar relatif) avec le repère ▲ du boost **demandé** par le calculateur (Simos 18) et le pic
  (toucher la jauge remet le pic à zéro), charge moteur ou **température d'huile** (Simos 18 : trouvée automatiquement),
  eau, papillon, air d'admission, maxima.
- **GRAPHE** : 30 dernières secondes (boost avec le boost demandé en pointillés, eau, admission, huile…).
- **CHRONO** : chrono au tour, vitesse et régime, **0-100 km/h** et **80-120 km/h** mesurés automatiquement (records gardés).
- **DIAG** : codes défaut OBD (confirmés, en attente, permanents) et effacement (avec confirmation), **scan des
  calculateurs** (moteur, boîte, ABS, airbag, confort, tableau de bord…), tests antipollution, VIN, valeurs Audi,
  **rapport technique** à copier / partager.
- **RÉGLAGES** : connexion, température d'huile (recherche manuelle avec température de référence), seuils d'alerte
  (bandeau, bip, vibration), **thèmes de couleur**, témoin de passage de rapport, plein écran.
- Lecture **groupée** (plusieurs valeurs par requête) et réponse rapide quand l'adaptateur le permet : affichage plus fluide.
- La lecture est **sans danger** : uniquement des demandes de lecture (OBD et « mode 22 »). La session de diagnostic
  étendue sert seulement à lire l'huile sur certains calculateurs ; rien n'est écrit dans la voiture. Seul l'effacement
  des codes défaut agit, et uniquement après confirmation.

## Si quelque chose ne marche pas

**DIAG → COPIER LE RAPPORT** (ou PARTAGER) puis collez le texte dans la conversation : il contient les réponses brutes de
l'adaptateur et de la voiture (sans le numéro VIN), de quoi corriger à distance.

## Tests

Le dossier [`tests/`](tests/LISEZMOI.md) contient un simulateur d'adaptateur ELM327 et de calculateurs Audi, et les
scénarios qui vérifient la page (connexion, contact coupé, perte de liaison, diagnostic, apps Android et iPhone…).
