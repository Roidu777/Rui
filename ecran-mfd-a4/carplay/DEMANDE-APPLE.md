# Demande d'autorisation CarPlay à Apple

Nécessaire seulement pour l'affichage en **plein écran** par CarPlay : « À l'écoute » et la carte en direct s'en passent
(voir [`LISEZMOI.md`](LISEZMOI.md)).

1. Compte **Apple Developer** payant (99 €/an) : https://developer.apple.com/programs/
2. Formulaire : https://developer.apple.com/contact/carplay/ (connecté avec ce compte).
3. Le formulaire est en anglais. Réponses proposées :

| Champ | Réponse |
|---|---|
| App category | **Navigation** (la seule catégorie qui autorise un affichage personnalisé). Si refusé : **Driving Task**. |
| App name | MFD |
| Bundle ID | celui choisi dans Xcode (ex. `com.votrenom.mfd`) |
| Description | voir ci-dessous |

Description (à copier) :

> MFD is a personal driving-companion app that shows live engine data (boost pressure, coolant and intake temperature, throttle, engine load) read from an OBD-II Bluetooth LE adapter, on a large, glanceable gauge screen. It has no text entry, no video and no lists to scroll while driving; the CarPlay screen only shows gauges, with three bar buttons (next page, lap timer, reset). It is intended for my own vehicle (Audi A4 B9, 2021) and personal use.

4. Apple répond par e-mail (de quelques jours à quelques semaines). Si c'est accepté :
   developer.apple.com → Certificates, IDs & Profiles → votre App ID → cochez la capacité CarPlay accordée → régénérez le profil,
   puis suivez la partie 3 de `LISEZMOI.md`.

**Honnêtement :** Apple accorde la catégorie Navigation aux vraies apps de guidage ; un refus est possible.
En « Driving Task », l'écran CarPlay serait limité à des listes de valeurs (sans la jauge) : je peux adapter l'app si c'est la catégorie obtenue.
