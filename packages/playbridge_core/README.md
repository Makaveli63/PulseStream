# playbridge_core

Plugin Flutter + moteur natif de PulseStream : protocole Remote Play PS4/PS5 (libchiaki, projet chiaki-ng),
décodage audio/vidéo et entrées manette, exposés à Dart via `dart:ffi`.

- `src/` : moteur C (`pb_core.h` = API publique) et sous-module `chiaki-ng`
- `lib/` : bindings FFI et API Dart haut niveau (`PulseStreamCore`)
- `android/`, `linux/`, `windows/` : texture vidéo, manettes Android, plein écran

Licence : AGPL-3.0 (voir LICENSE).
