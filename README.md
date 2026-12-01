<p align="center"><img src="assets/icon/app_icon.png" width="128" alt="PulseStream"></p>

# PulseStream

Jouez à votre **PS5 / PS4** à la manette, sur **PC (Windows, Linux)** et **Android** (téléphones, tablettes, Android TV, consoles portables Android), à la maison comme à l'extérieur.

**⬇️ Télécharger la dernière version : [page Releases](https://github.com/Makaveli63/PulseStream/releases/tag/latest)** (APK Android, Windows, Linux).

Inspiré de PS Remote Play, Chiaki / chiaki-ng, PXPlay et Asobi : une seule application Flutter, un moteur natif en C, et le protocole Remote Play de **libchiaki** (projet [chiaki-ng](https://github.com/streetpea/chiaki-ng)).

> Projet non affilié à Sony Interactive Entertainment. « PlayStation », « PS4 », « PS5 » et « DualSense » sont des marques de leurs propriétaires respectifs.

## Fonctionnalités

| | PC (Windows / Linux) | Android |
|---|---|---|
| Découverte automatique des consoles sur le réseau local | ✅ | ✅ |
| Connexion avec votre compte PlayStation Network | ✅ (navigateur) | ✅ (dans l'app) |
| Jeu hors de chez soi via PSN, sans redirection de ports ni code PIN | ✅ | ✅ |
| Appairage par code PIN (PS5, PS4 toutes versions) | ✅ | ✅ |
| Fond avec la jaquette du dernier jeu lancé | ✅ | ✅ |
| Super résolution (netteté adaptative jusqu'à la résolution de l'écran) | ✅ | ✅ |
| Interface « verre liquide » (style Apple) | ✅ | ✅ |
| Réveil depuis le mode repos (automatique avant le stream) | ✅ | ✅ |
| Console sur un autre réseau (VPN / redirection de ports) | ✅ | ✅ |
| Vidéo H.264 / H.265 (HEVC, PS5) jusqu'à 1080p 60 i/s | ✅ FFmpeg + D3D11VA / VAAPI | ✅ MediaCodec matériel |
| Débit vidéo réglable (1 à 50 Mb/s) | ✅ | ✅ |
| Audio Opus faible latence, tampon réglable | ✅ WASAPI / PulseAudio / ALSA | ✅ AAudio / OpenSL ES |
| Manettes physiques (DualSense, DualShock 4, Xbox, Switch Pro…) | ✅ SDL2 : vibrations, gyroscope, pavé tactile DualSense | ✅ Bluetooth/USB, vibrations |
| Manette tactile à l'écran (multi-touch, pavé tactile, L3/R3) | optionnel | ✅ |
| Clavier | ✅ | ✅ (clavier virtuel PS) |
| Clavier virtuel de la console (saisie de texte) | ✅ | ✅ |
| Statistiques (débit, i/s, RTT, latence audio) | ✅ | ✅ |
| Plein écran / maintien de l'écran allumé | ✅ | ✅ (immersif) |
| Navigation de l'interface à la manette | ✅ | ✅ (Android TV) |

## Architecture

```
┌────────────────────────── Application Flutter (lib/) ──────────────────────────┐
│ Accueil (consoles) • Appairage • Réglages • Stream (texture vidéo, manette      │
│ tactile, clavier, menu) • Journal                                               │
└──────────────┬─────────────────────────────────────────────┬────────────────────┘
               │ dart:ffi (contrôle, événements JSON)         │ MethodChannel (texture, écran)
┌──────────────▼──────── packages/playbridge_core ────────────▼────────────────────┐
│ src/pb_core.c        découverte, réveil, appairage, session, fusion des entrées  │
│ src/pb_audio.c       Opus → tampon anti-gigue → miniaudio                        │
│ src/pb_video_ffmpeg.c   (PC) FFmpeg + accélération matérielle → RGBA → texture   │
│ src/pb_video_android.c  (Android) MediaCodec → Surface Flutter (zéro copie)      │
│ src/pb_gamepad_sdl.c (PC) manettes SDL2 : boutons, vibrations, gyro, pavé tactile│
│ android/ linux/ windows/  plugins plateforme (texture vidéo, manettes Android)   │
│ src/chiaki-ng (sous-module) → libchiaki : protocole Remote Play complet          │
│   (enregistrement, Takion, FEC, chiffrement, contrôleur, PS4/PS5)                │
└──────────────────────────────────────────────────────────────────────────────────┘
```

Sur Android, les événements des manettes physiques partent directement de l'`Activity` vers le moteur natif (JNI) sans passer par Dart, pour une latence minimale. La vidéo est décodée par MediaCodec directement dans la `Surface` d'une texture Flutter.

## Utilisation

1. **Sur la console** : activez *Lecture à distance*.
   - PS5 : *Paramètres → Système → Lecture à distance → Activer la Lecture à distance*.
   - PS4 : *Paramètres → Paramètres de connexion de la Lecture à distance*.
   - Pour le réveil à distance : *Paramètres → Système → Économie d'énergie → Fonctions disponibles en mode repos → Rester connecté à Internet* + *Activer l'allumage de la PS5 via le réseau*.
2. **Dans PulseStream**, touchez **Se connecter** (PlayStation Network) : vos consoles apparaissent dans « Sur votre compte PlayStation ».
3. Appuyez sur **Jouer**. À la maison, la connexion se fait directement sur le réseau local ; à l'extérieur (4G/5G, autre Wi-Fi), elle passe par PSN. Aucun code ni réglage de box n'est nécessaire, la console est appairée automatiquement.

Sans compte PSN, vous pouvez aussi appairer une console du réseau local avec le **code à 8 chiffres** affiché par la console (*Associer un appareil* sur PS5, *Ajouter un appareil* sur PS4).

### Obtenir son ID de compte PSN

Requis pour PS5 et PS4 ≥ 7.0 (ce n'est **pas** votre identifiant en ligne). Il s'agit d'un nombre sur 64 bits, saisi en **Base64** (ex. `AbCdEfGhIjk=`) ou en **décimal** :

- connectez-vous sur [playstation.com](https://www.playstation.com) puis utilisez un outil de récupération d'ID (par ex. le script `scripts/psn-account-id.py` de chiaki-ng, inclus dans `packages/playbridge_core/src/chiaki-ng/scripts/`) ;
- ou réutilisez l'ID déjà utilisé dans chiaki / chiaki-ng / PXPlay.

L'ID est mémorisé dans *Réglages → Connexion*.

### Jouer hors de chez soi

Ajoutez la console avec l'option **« Console sur un autre réseau »** et une adresse joignable (VPN type WireGuard / Tailscale vers votre réseau, ou IP publique avec redirection des ports UDP/TCP 9295-9304 et 987 pour la PS4).

### Clavier (PC)

Disposition par **position des touches** (ZQSD en AZERTY = WASD en QWERTY) :

| Fonction | Touche | Fonction | Touche |
|---|---|---|---|
| Stick gauche | Z Q S D | Stick droit | I J K L |
| Croix directionnelle | Flèches | ✕ | Entrée / Espace |
| ○ | Retour arrière | □ / △ | R / F |
| L1 / R1 | A / E | L2 / R2 | 1 / 3 |
| L3 / R3 | Maj gauche / V | OPTIONS / SHARE | Tab / P |
| Bouton PS | Origine (Home) | Clic pavé tactile | T |
| Menu du stream | Échap | Plein écran / Stats | F11 / F3 |

## Compilation

Prérequis communs : [Flutter](https://docs.flutter.dev/get-started/install) ≥ 3.50, CMake ≥ 3.16, Python 3 avec `protobuf`, `protoc`.

```bash
git clone <url-du-dépôt> playbridge
cd playbridge
git submodule update --init            # chiaki-ng (sans ses sous-modules inutiles)
git -C packages/playbridge_core/src/chiaki-ng submodule update --init --depth 1 \
  third-party/nanopb third-party/jerasure third-party/gf-complete third-party/curl
flutter pub get
```

### Linux

```bash
sudo apt install ninja-build clang cmake pkg-config libgtk-3-dev libssl-dev libjson-c-dev \
  libminiupnpc-dev libevent-dev libopus-dev libsdl2-dev libavcodec-dev libavutil-dev \
  libswscale-dev protobuf-compiler python3-protobuf
flutter build linux --release        # → build/linux/x64/release/bundle/
```

### Android

Android SDK + NDK 28.2.13676358 (téléchargé automatiquement par Gradle), `protoc` et `python3-protobuf` sur la machine hôte. OpenSSL, json-c, miniupnpc et Opus sont compilés depuis les sources.

```bash
flutter build apk --release          # → build/app/outputs/flutter-apk/app-release.apk
```

### Windows

Le moteur natif est compilé avec clang-cl (comme chiaki-ng), puis l'application Flutter :

```powershell
# Developer PowerShell for VS 2022, avec vcpkg (VCPKG_ROOT), Ninja, protoc, pip install protobuf
# FFmpeg partagé (ex. BtbN ffmpeg-master-latest-win64-lgpl-shared) extrait dans deps\ffmpeg
./scripts/build_core_windows.ps1
$env:PLAYBRIDGE_CORE_DIR = "$PWD\core-install"
flutter build windows --release      # → build\windows\x64\runner\Release\
```

### Intégration continue

`.github/workflows/build.yml` compile automatiquement les trois cibles à chaque push et publie l'APK, l'archive Linux et l'archive Windows comme artefacts (et en *Release* GitHub pour un tag `v*`).

## Feuille de route

- Gyroscope du téléphone comme capteur de mouvement, haptique DualSense et gâchettes adaptatives
- Micro (chat vocal) et capture d'écran / enregistrement
- Éditeur de disposition de la manette tactile, profils par console
- Rendu HDR sur PC, builds macOS / iOS

## Licence et crédits

PulseStream est distribué sous **GNU AGPL v3** (avec l'exception OpenSSL de chiaki), voir [LICENSE](LICENSE).

- Protocole Remote Play : [chiaki-ng](https://github.com/streetpea/chiaki-ng) (fork de [Chiaki](https://git.sr.ht/~thestr4ng3r/chiaki)), AGPL-3.0.
- Audio : [miniaudio](https://miniaud.io) (domaine public / MIT-0), [Opus](https://opus-codec.org) (BSD).
- Vidéo PC : [FFmpeg](https://ffmpeg.org) (LGPL). Manettes PC : [SDL2](https://libsdl.org) (zlib).
