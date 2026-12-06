"""Prépare les deux vues de la PS2 fournies par Kacem (Gemini, 6 déc.) pour la séquence de démarrage :
fond blanc retiré (l'ombre grise devient une ombre noire translucide), logo « PS2 » en miroir effacé
du dessus de la vue de face. Sources : artwork/ps2 ; résultats : assets/boot/ps2/scene."""
import sys
from pathlib import Path
from PIL import Image

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
source = root / "artwork/ps2"
out = root / "assets/boot/ps2/scene"
out.mkdir(parents=True, exist_ok=True)

import numpy as np
from scipy import ndimage

LIGHT = 105          # au-dessus, et presque sans couleur : fond blanc ou ombre grise
NEUTRAL = 28         # écart maximal entre les canaux d'un gris
WHITE = 246          # luminosité du fond blanc
SHADOW = 0.8         # opacité de l'ombre la plus sombre
MIN_AREA = 1500      # zone claire enclavée assez grande (trou du tiroir, ombre) : du fond aussi

def cutout(image: Image.Image, light_min: int = LIGHT, floor_from: int | None = None) -> Image.Image:
    """Fond et ombre retirés de la photo : toute zone grise claire reliée au bord (ou assez grande pour ne pas
    être une inscription de la console) devient transparente, son gris devenant une ombre noire translucide."""
    rgb = np.asarray(image.convert("RGB")).astype(np.int32)
    lum = (rgb[..., 0] * 299 + rgb[..., 1] * 587 + rgb[..., 2] * 114) // 1000
    sat = rgb.max(axis=2) - rgb.min(axis=2)
    light = (lum >= light_min) & (sat <= NEUTRAL)
    labels, count = ndimage.label(light)
    sizes = ndimage.sum(light, labels, range(1, count + 1))
    brightest = ndimage.maximum(lum, labels, range(1, count + 1))
    border = set(np.unique(np.concatenate([labels[0], labels[-1], labels[:, 0], labels[:, -1]]))) - {0}
    keep = np.zeros(count + 1, dtype=bool)
    for i in range(1, count + 1):
        keep[i] = i in border or (sizes[i - 1] >= MIN_AREA and brightest[i - 1] >= 220)
    background = keep[labels]
    # Le liseré clair (anti-crénelage) laissé autour de la console passe aussi dans l'ombre
    # (seuil propre à chaque vue : le dessus de la console de face est un gris à 130)
    # Le liseré clair laissé autour de la console par l'anti-crénelage passe aussi dans l'ombre
    background |= ndimage.binary_dilation(background, iterations=1) & (lum >= 90) & (sat <= NEUTRAL)
    shadow = np.clip((WHITE - lum) / (WHITE - light_min), 0, 1) * SHADOW * 255
    if floor_from is not None:
        # Vue de face : sous le bas du châssis (dernier pixel sombre de chaque colonne), tout est le sol et son
        # ombre de contact, même plus sombre que le dessus gris de la console
        h = lum.shape[0]
        rows = np.arange(h)[:, None]
        dark = (lum < 45) & (rows >= floor_from)
        lowest = np.where(dark.any(axis=0), h - 1 - np.argmax(dark[::-1], axis=0), floor_from - 1)
        floor = (rows > lowest[None, :]) & (rows >= floor_from) & (sat <= NEUTRAL) & (lum >= 60)
        background |= floor
        shadow = np.where(floor, np.clip((WHITE - lum) / (WHITE - 60), 0, 1) * SHADOW * 255, shadow)
    out = np.zeros(rgb.shape[:2] + (4,), dtype=np.uint8)
    out[..., :3] = np.where(background[..., None], 0, rgb).astype(np.uint8)
    out[..., 3] = np.where(background, shadow, 255).astype(np.uint8)
    return Image.fromarray(out, "RGBA")

def erase_top_logo(image: Image.Image) -> Image.Image:
    # Logo « PS2 » et texte « PlayStation 2 » en miroir sur le dessus : remplacés par la surface voisine (à gauche)
    img = image.copy()
    px = img.load()
    x0, x1, y0, y1, shift, fade = 562, 704, 318, 412, 142, 6
    for y in range(y0, y1):
        for x in range(x0, x1):
            src = px[x - shift, y]
            t = min(1.0, (x - x0) / fade, (x1 - 1 - x) / fade)
            cur = px[x, y]
            px[x, y] = tuple(int(cur[c] * (1 - t) + src[c] * t) for c in range(3))
    return img

front = erase_top_logo(Image.open(source / "front-closed.jpg").convert("RGB"))
cutout(front, light_min=150, floor_from=560).save(out / "front.png", optimize=True)
cutout(Image.open(source / "top-tray-open-leds.jpg")).save(out / "top_open.png", optimize=True)
print("Vues PS2 prêtes :", sorted(p.name for p in out.iterdir()))

# Bouton d'allumage allumé (photos de Kacem, même cadrage que la vue de face) : rouge en veille, vert allumé.
# Seul le bouton est découpé, bords fondus, et posé par-dessus la vue de face (PhotoBootScene.powerPatch).
from PIL import ImageDraw, ImageFilter
LED_BOX = (1036, 432, 1084, 480)
mask = Image.new("L", (LED_BOX[2] - LED_BOX[0], LED_BOX[3] - LED_BOX[1]), 0)
ImageDraw.Draw(mask).rectangle((5, 5, mask.width - 6, mask.height - 6), fill=255)
mask = mask.filter(ImageFilter.GaussianBlur(2.5))
for colour in ("red", "green"):
    patch = Image.open(source / f"front-led-{colour}.jpg").convert("RGB").crop(LED_BOX).convert("RGBA")
    patch.putalpha(mask)
    patch.save(out / f"led_{colour}.png", optimize=True)
print("Bouton d'allumage : led_red.png, led_green.png")

# Bouton d'éjection éclairé en bleu, avec la petite lumière bleue à sa gauche (photo de Kacem, LED verte + bleue)
EJECT_BOX = (1024, 505, 1082, 552)
mask = Image.new("L", (EJECT_BOX[2] - EJECT_BOX[0], EJECT_BOX[3] - EJECT_BOX[1]), 0)
ImageDraw.Draw(mask).rectangle((5, 5, mask.width - 6, mask.height - 6), fill=255)
mask = mask.filter(ImageFilter.GaussianBlur(2.5))
patch = Image.open(source / "front-led-green-blue.jpg").convert("RGB").crop(EJECT_BOX).convert("RGBA")
patch.putalpha(mask)
patch.save(out / "led_blue.png", optimize=True)
print("Bouton d'éjection : led_blue.png")
