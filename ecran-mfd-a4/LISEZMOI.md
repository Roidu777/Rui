# Écran MFD — Audi A4 B9

Tableau de bord façon écran multifonction des années 2000 : boost (avec boost demandé par le calculateur), régime,
températures, papillon, huile, graphe, chrono et accélérations, diagnostic. Données réelles via un adaptateur OBD-II ELM327.

| Où l'afficher | Comment | Dossier |
|---|---|---|
| **Téléphone** (tout de suite) | Page web dans l'app **Bluefy** (iPhone) ou **Chrome** (Android) | lien ci-dessous |
| **Écran de l'Audi, sans rien acheter ni installer** | La même page, dans « À l'écoute » de CarPlay : image et valeurs, une fois par seconde | [`carplay/`](carplay/LISEZMOI.md) |
| **Écran de l'Audi, avec l'app iPhone** | Pareil iPhone verrouillé, et une carte sur le tableau de bord CarPlay | [`carplay/`](carplay/LISEZMOI.md) |
| **Écran de l'Audi, en plein écran** | Boîtier Android CarPlay (« AI Box ») + app Android MFD | [`android/`](android/LISEZMOI.md) |

## Sur le téléphone

Lien (toujours la dernière version) :
**https://raw.githack.com/Roidu777/Rui/claude/sweet-dirac-a311rs/ecran-mfd-a4/index.html**

Le numéro de version est tout en bas de RÉGLAGES. Après une mise à jour, l'ancienne page peut encore s'afficher à la première
ouverture : rechargez-la une fois ou deux.

1. iPhone : installez **Bluefy – Web BLE Browser** (Safari ne sait pas faire de Bluetooth) et ouvrez le lien dedans.
   Android : ouvrez le lien dans **Chrome**.
2. Branchez l'adaptateur (prise OBD sous le volant, à gauche), mettez le contact, fermez les autres apps OBD.
3. Touchez le grand bouton **CONNECTER L'ADAPTATEUR OBD** et choisissez l'adaptateur (« OBD BLE »…).
4. Tant que la page reste ouverte, elle **se reconnecte toute seule** : adaptateur éteint puis rallumé, contact coupé puis
   remis. À la réouverture de la page, la connexion est automatique si le navigateur se souvient de l'adaptateur (versions
   récentes de Bluefy) ; sinon, touchez **RECONNECTER « … »**.
5. **La première fois** : **DIAG → LANCER LE TEST COMPLET** (voiture garée, moteur chaud au ralenti, environ 5 minutes ; 1 minute
   une fois la température d'huile trouvée), puis
   **COPIER LE RAPPORT** et collez-le dans la conversation : il sert à régler l'écran sur votre voiture.

## Sur l'écran de l'Audi, avec CarPlay

1. Reliez l'iPhone à l'Audi en CarPlay, ouvrez la page dans Bluefy et connectez l'adaptateur.
2. **RÉGLAGES → AFFICHER SUR L'ÉCRAN DE LA VOITURE**, puis sur l'Audi, dans CarPlay, ouvrez **« À l'écoute »**.

L'image du MFD et les valeurs y sont mises à jour une fois par seconde ; suivant et précédent changent de vue. La musique et
la radio s'arrêtent pendant ce temps, et la page doit rester ouverte.

Sans CarPlay, les valeurs passent aussi en texte par l'audio Bluetooth, dans **Média** sur l'Audi (pas encore essayé). Détails et
app iPhone : [`carplay/`](carplay/LISEZMOI.md).

## L'indicateur en haut de l'écran

| Affichage | Signification |
|---|---|
| **DÉMO** (filigrane « DÉMO ») | Valeurs simulées : aucun adaptateur connecté. |
| **CONNEXION…** | Connexion à l'adaptateur et préparation de la voiture. |
| **OBD 12 Hz** | Données en direct. Le nombre indique combien de fois par seconde la valeur principale de la page affichée est rafraîchie (boost, vitesse…). |
| **CONTACT ?** | Adaptateur connecté mais la voiture ne répond pas (contact coupé). Reprise automatique dès que le contact est mis. La tension batterie reste affichée. |
| **LIAISON PERDUE** | Adaptateur éteint ou hors de portée : reconnexion automatique (un toucher relance tout de suite). |

Hors données en direct, ou si la voiture cesse de donner une valeur, l'écran affiche **« -- »** : il n'invente jamais rien.

## Fonctions

- **MONITEUR** : boost (bar relatif) avec le repère ▲ du boost **demandé** par le calculateur (s'il le donne) et le pic,
  charge moteur ou **température d'huile** (cherchée automatiquement), eau, papillon, air d'admission, maximums.
  En **bleu** : eau ou huile sous 70 °C, moteur encore froid. Toucher une case ou la jauge remet son maximum à zéro.
- **GRAPHE** : 30 dernières secondes, valeur actuelle en grand, mini et maxi (boost avec le boost demandé en pointillés,
  régime, papillon, eau, huile, admission).
- **CHRONO** : chrono au tour, vitesse et régime, **0-100 km/h** et **80-120 km/h** mesurés automatiquement (records gardés ;
  « ≈ » quand les mesures étaient trop espacées pour compter comme record).
- **DIAG** : **TEST COMPLET** en un bouton (tant que la température d'huile n'est pas trouvée, il demande ce que montre la
  jauge de l'Audi et relève toutes les adresses qui répondent, pour la reconnaître ensuite), codes défaut OBD (confirmés, en attente, permanents, avec le calculateur
  concerné) et effacement avec confirmation, **scan des calculateurs** (moteur, boîte, ABS, airbags, combiné, clim, MMI…),
  tests antipollution, VIN, valeurs Audi, **rapport technique** à copier ou partager.
- **RÉGLAGES** : connexion, température d'huile (recherche manuelle), seuils d'alerte (bandeau, bip, vibration, **annonce
  vocale** au choix), **thèmes de couleur**, témoin de passage de rapport, plein écran.
- **Glissez le doigt** à gauche ou à droite pour changer de page. L'écran reste allumé tant que la page est affichée.
- **Appareil lent** (moins de 22 images par seconde) : l'écran enlève tout seul les lueurs et les lignes de balayage, ce
  qui rend l'affichage et la lecture OBD plus rapides, puis il les réessaie une fois une minute après. C'est noté dans le
  journal de l'onglet DIAG.
- Lecture **par priorité** : boost, papillon et vitesse arrivent ensemble dans une seule réponse, et la valeur de la page
  affichée passe en premier ; les températures, qui changent lentement, sont lues moins souvent.
- La lecture est **sans danger** : uniquement des demandes de lecture (OBD et « mode 22 »). La session de diagnostic
  étendue sert seulement à lire l'huile sur certains calculateurs ; rien n'est écrit dans la voiture. Seul l'effacement
  des codes défaut agit, et uniquement après confirmation.

## Si quelque chose ne marche pas

**DIAG → LANCER LE TEST COMPLET → COPIER LE RAPPORT** (ou PARTAGER), puis collez le texte dans la conversation : il contient
les réponses brutes de l'adaptateur et de la voiture (sans le numéro VIN), de quoi corriger à distance. Si la connexion ne
se fait pas, **COPIER LE RAPPORT** seul suffit : il contient le journal de connexion.

## Tests

Le dossier [`tests/`](tests/LISEZMOI.md) contient un simulateur d'adaptateur ELM327 et de calculateurs Audi, et les
scénarios qui vérifient la page (connexion, contact coupé, perte de liaison, diagnostic, apps Android et iPhone…).
Ils ne remplacent pas un essai dans la voiture.
