# SonCapture

Petite app Mac qui **enregistre le son joué par le Mac** (YouTube dans le navigateur, Music, Spotify…)
et crée un fichier **WAV 24 bits / 48 kHz dans Téléchargements**.

Pas besoin de BlackHole ni de changer la sortie audio : l'app utilise ScreenCaptureKit d'Apple (macOS 13+).

## Installer / mettre à jour

Il faut les outils de développement d'Apple (une seule fois) :

```bash
xcode-select --install
```

Première installation :

```bash
cd ~/Desktop
git clone -b ccr-593e59df-vzk1dx https://github.com/feelingdiot/ma-premiere.-appli.git
cd ma-premiere.-appli
./build.sh install
```

Mise à jour (quand le code change) :

```bash
cd ~/Desktop/ma-premiere.-appli && git pull && ./build.sh install
```

Au premier enregistrement, macOS demande l'autorisation :
**Réglages Système → Confidentialité et sécurité → Enregistrement de l'écran et de l'audio système** →
active **SonCapture**, puis **quitte et relance l'app**.

### « Pas l'autorisation » alors que la case est cochée ?

macOS lie l'autorisation à la *signature* de l'app, qui change à chaque compilation.
La case cochée correspond alors à l'ancienne version. Réinitialise :

```bash
killall SonCapture 2>/dev/null; tccutil reset ScreenCapture com.feelingdiot.SonCapture; open /Applications/SonCapture.app
```

### Ne plus jamais avoir à redonner l'autorisation (recommandé, une seule fois)

Crée un certificat de signature local :

1. Ouvre **Trousseau d'accès** (Cmd + Espace, « Trousseau »).
2. Menu **Trousseau d'accès → Assistant de certification → Créer un certificat…**
3. Nom : **`SonCapture Dev`** (exactement) · Type d'identité : **Racine auto-signée** · Type de certificat : **Signature de code** → **Créer**.
4. Relance `./build.sh install` et donne l'autorisation une dernière fois.

`build.sh` utilise automatiquement ce certificat : l'autorisation reste valable après chaque mise à jour.

## Utiliser

- **Source** : « Tout le Mac » ou **une seule appli** (ex. Chrome, Safari) pour ne pas enregistrer les notifications.
- **Capturer YouTube** : gros bouton rouge (ou touche **espace**), lance la vidéo, reclique pour arrêter.
- **Un MP3 / WAV** : glisse-le dans la zone pointillée. L'app enregistre, lit le fichier et s'arrête toute seule à la fin.
- **Options** :
  - *Couper les silences* : retire le blanc au début et à la fin (sous -60 dB).
  - *Nommer avec le titre de la vidéo* : `Daft Punk - Around the World.wav` au lieu de la date.
    (Pour un fichier déposé : `nom du fichier (capture).wav`.)
- **Dernières captures** : écoute (▶︎), affichage dans le Finder, **glisser-déposer vers Ableton**,
  clic droit pour retirer ou mettre à la corbeille.
- **Barre des menus** : l'icône 〰︎ permet d'enregistrer sans ouvrir la fenêtre (elle devient ⏺ pendant l'enregistrement).
  Fermer la fenêtre ne quitte pas l'app : utilise « Quitter SonCapture » dans ce menu.
