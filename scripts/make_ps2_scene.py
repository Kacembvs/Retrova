"""Prépare les deux vues de la PS2 fournies par Kacem (Gemini, 6 déc.) pour la séquence de démarrage :
fond blanc retiré (l'ombre grise devient une ombre noire translucide), logo « PS2 » en miroir effacé
du dessus de la vue de face. Sources : artwork/ps2 ; résultats : assets/boot/ps2/scene."""
import sys
from collections import deque
from pathlib import Path
from PIL import Image

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
source = root / "artwork/ps2"
out = root / "assets/boot/ps2/scene"
out.mkdir(parents=True, exist_ok=True)

LIGHT = 200          # au-dessus : fond ou ombre (relié au bord de l'image)
WHITE = 246          # luminosité du fond blanc

def cutout(image: Image.Image) -> Image.Image:
    rgb = image.convert("RGB")
    w, h = rgb.size
    px = rgb.load()
    lum = lambda p: (p[0] * 299 + p[1] * 587 + p[2] * 114) // 1000
    background = bytearray(w * h)
    queue = deque()
    for x in range(w):
        queue.append((x, 0)); queue.append((x, h - 1))
    for y in range(h):
        queue.append((0, y)); queue.append((w - 1, y))
    while queue:
        x, y = queue.popleft()
        i = y * w + x
        if background[i] or lum(px[x, y]) < LIGHT:
            continue
        background[i] = 1
        for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if 0 <= nx < w and 0 <= ny < h and not background[ny * w + nx]:
                queue.append((nx, ny))
    result = Image.new("RGBA", (w, h))
    rp = result.load()
    for y in range(h):
        for x in range(w):
            p = px[x, y]
            if background[y * w + x]:
                # fond blanc → transparent ; ombre grise → noir translucide
                a = max(0, min(255, (WHITE - lum(p)) * 255 // 60))
                rp[x, y] = (0, 0, 0, a)
            else:
                rp[x, y] = (p[0], p[1], p[2], 255)
    return result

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
cutout(front).save(out / "front.png", optimize=True)
cutout(Image.open(source / "top-tray-open.jpg")).save(out / "top_open.png", optimize=True)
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
