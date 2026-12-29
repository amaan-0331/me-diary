"""The pictures over Settings' 2D and 3D switch, into assets/looks.

    python3 tool/look_shots.py <folder>

The folder has day.png, dusk.png and night.png, screenshots of
tool/look_shots.dart, and pages.png, one of the Life page (tool/diary_mock.dart,
dragged back to March 2024, where Sami's line has just left their parents').
"""
import pathlib
import sys

from PIL import Image

src, out = pathlib.Path(sys.argv[1]), pathlib.Path(__file__).parent.parent / "assets/looks"
for name in ("day", "dusk", "night", "pages"):
    im = Image.open(src / f"{name}.png").convert("RGB")
    # In the phone's own units, 384 wide.
    u = im.width / 384
    x, y, w = (5, 196, 350) if name == "pages" else (0, 61, 384)
    im = im.crop((round(x * u), round(y * u), round((x + w) * u), round(y * u) + round(w * u * .85) - (0 if name == "pages" else 6)))
    im.resize((1080, 918), Image.LANCZOS).save(out / f"{name}.webp", quality=90, method=6)
