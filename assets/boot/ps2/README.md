# Séquence de démarrage PS2 — visuels attendus

Tant que `console.png` et `tray.png` ne sont pas ici, une maquette provisoire tient leur place dans la séquence.

## Calques (PNG transparents, tous à la même taille, même angle)
PS2 d'origine (noire, à plat), vue de trois quarts face, caméra environ 20° au-dessus. Largeur conseillée : 2400 px.

| Fichier | Contenu |
|---|---|
| `console.png` | la console, tiroir rentré, LED éteintes |
| `tray.png` | le tiroir seul, à sa place tiroir rentré (Rétrova le fait glisser) |
| `eject_pressed.png` | le bouton d'éjection enfoncé (seul) |
| `reset_pressed.png` | le bouton RESET enfoncé (seul) |
| `led_red.png`, `led_green.png`, `led_blue.png` | chaque LED allumée (seule) |

## Sons (facultatifs) : `eject`, `tray_open`, `tray_close`, `disc`, `power` en .wav, .caf ou .m4a

Course du tiroir et place du disque : `BootRig.swift` (fractions de la toile), à ajuster une fois les calques posés.

Visuels actuels : image de PS2 fournie par Kacem (générée avec ChatGPT), découpée par Rétrova en calques
(fond retiré, façade du tiroir séparée, fente sombre à sa place, boutons enfoncés et LED ajoutés).
