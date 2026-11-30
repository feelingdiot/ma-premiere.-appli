# SonCapture

Petite app Mac qui **enregistre le son joué par le Mac** (YouTube dans le navigateur, Music, Spotify…)
et crée un fichier **WAV 24 bits / 48 kHz dans Téléchargements**.

Pas besoin de BlackHole ni de changer la sortie audio : l'app utilise ScreenCaptureKit d'Apple (macOS 13+).

## Installer

Il faut les outils de développement d'Apple (une seule fois) :

```bash
xcode-select --install
```

Puis, dans le Terminal :

```bash
git clone -b ccr-593e59df-vzk1dx https://github.com/feelingdiot/ma-premiere.-appli.git
cd ma-premiere.-appli
chmod +x build.sh
./build.sh install
```

Au premier enregistrement, macOS demande l'autorisation :
**Réglages Système → Confidentialité et sécurité → Enregistrement de l'écran et de l'audio système** →
active **SonCapture**, puis **quitte et relance l'app**.

## Utiliser

- **Capturer YouTube** : clique sur le gros bouton rouge (ou touche **espace**), lance la vidéo, reclique pour arrêter.
- **Un MP3 / WAV** : glisse-le dans la zone pointillée (ou « Choisir un fichier… »).
  L'app lance l'enregistrement, lit le fichier et s'arrête toute seule à la fin.
- Le fichier apparaît dans Téléchargements : `Capture 2026-11-30 à 18.54.12.wav`.
  Le bouton **Afficher** l'ouvre dans le Finder.

⚠️ L'app capte **tout** le son du Mac : coupe les notifications pendant l'enregistrement.
