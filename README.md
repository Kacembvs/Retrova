# Rétrova

L'émulateur multi-consoles pour iPhone (puis Android). Première console : **Dreamcast**, avec le JIT activé par StikDebug sur iOS 26/27.

## Installer
1. GitHub › **Actions** › *Build iOS (IPA)* › **Run workflow** (ou un push sur `main`).
2. À la fin, ouvrir **Releases** et télécharger `Retrova.ipa` depuis l'iPhone.
3. Installer avec **AltStore**.
4. Lancer Rétrova **depuis StikDebug** (script `universal.js`) pour activer le JIT.

## Ajouter des jeux
- Bouton **+** dans l'app, ou Fichiers › Sur mon iPhone › Rétrova › `Dreamcast`.
- Formats : CHD (recommandé), CDI, GDI (avec ses pistes), CUE, M3U.
- BIOS facultatif : `dc_boot.bin` et `dc_flash.bin` dans `BIOS`. Uniquement le BIOS de ta propre console.
- Journal du cœur : `Journaux/flycast.log`.

## Comment c'est construit
- `Retrova/` : app SwiftUI + hôte libretro (Objective-C, OpenGL ES 3, AVAudioEngine, GameController).
- `scripts/build_flycast_ios.sh` : compile le cœur [Flycast](https://github.com/flyinghead/flycast) (commit figé) en framework iOS.
- `patches/flycast-ios-jit.patch` : JIT compatible iOS 26+ (TXM). Le code recompilé est écrit via une vue RW et exécuté via une vue RX préparée par StikDebug (`brk #0xf00d`, commande 1 de `universal.js`).

## Moteurs PS Vita et Xbox 360
- PS Vita : [Hinoki / Vita3K pour iPhone](https://github.com/oledz-i/Vita3KiOS) (GPL-2.0 ou ultérieure), `scripts/build_vita_kit.sh` ; licence dans le framework.
- Première Xbox : [xemu](https://xemu.app) (GPL-2.0), par [DukeX](https://github.com/MaftyManicEMU/DukeX) et [Xenith](https://github.com/GaelQuinta/Xenith), `scripts/build_xbox_kit.sh` ; voir `xboxkit/xenith/LISEZMOI.md`.
- Xbox 360 : [XeniOS](https://github.com/xenios-jp/XeniOS) / Xenia (BSD), `scripts/build_x360_kit.sh` ; licence dans le framework.

## Licence
GPL-2.0 (comme Flycast). Aucun jeu ni BIOS n'est fourni.
