"""Draws the Kitted app icon: a slanted K in volt green on near-black.

    pip install pillow
    python tools/make_icon.py icon-1024.png
"""
import sys

from PIL import Image, ImageDraw

SCALE = 4  # Drawn at 4x and shrunk, for smooth edges.
SIZE = 1024 * SCALE
DARK = (9, 10, 12)

BASE_Y, TOP_Y = 792, 232
SLANT = 0.22  # Every point moves right as it goes up.
SHIFT_X = -47  # Centers the slanted letter.


def slanted(*points):
    return [((x + (BASE_Y - y) * SLANT + SHIFT_X) * SCALE, y * SCALE) for x, y in points]


def background():
    """Near-black, with a slight lift toward the top so it isn't a flat black square on the home screen."""
    lift = Image.new("L", (1, 256))
    for y in range(256):
        lift.putpixel((0, y), int(16 * (1 - y / 255) ** 2))
    return Image.composite(Image.new("RGB", (SIZE, SIZE), (46, 50, 56)), Image.new("RGB", (SIZE, SIZE), DARK), lift.resize((SIZE, SIZE)))


def letter_mask():
    mask = Image.new("L", (SIZE, SIZE), 0)
    draw = ImageDraw.Draw(mask)
    draw.polygon(slanted((196, BASE_Y), (366, BASE_Y), (366, TOP_Y), (196, TOP_Y)), fill=255)  # Stem.
    # Upper arm: leaves the stem low and sharp, ends square at the cap height.
    draw.polygon(slanted((366, 452), (600, TOP_Y), (800, TOP_Y), (366, 631)), fill=255)
    # Leg: runs out to the baseline. Its edges are parallel and it starts inside the arm, so there is no seam.
    draw.polygon(slanted((476, 524), (770, BASE_Y), (560, BASE_Y), (366, 631)), fill=255)
    return mask


def volt():
    """Volt green, slightly brighter at the top."""
    fill = Image.new("RGB", (SIZE, SIZE))
    draw = ImageDraw.Draw(fill)
    for y in range(SIZE):
        t = y / SIZE
        draw.line([(0, y), (SIZE, y)], fill=(int(226 - 58 * t), int(255 - 33 * t), int(84 - 66 * t)))
    return fill


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "icon-1024.png"
    icon = background()
    icon.paste(volt(), (0, 0), letter_mask())
    # The scan line from the reveal, cutting through the letter.
    ImageDraw.Draw(icon).rectangle([0, 676 * SCALE, SIZE, 691 * SCALE], fill=DARK)
    icon = icon.resize((1024, 1024), Image.LANCZOS)
    icon.save(out, "PNG")
    print("wrote", out)


if __name__ == "__main__":
    main()
