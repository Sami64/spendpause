"""Render the SpendPause mark traced from the submission banner."""

import json
from pathlib import Path

from PIL import Image, ImageDraw

MOBILE = Path(__file__).resolve().parents[1]
ANDROID = MOBILE / "android/app/src/main/res"
IOS = MOBILE / "ios/Runner/Assets.xcassets"
PAPER = "#F5F4EF"
INK = "#0A2228"
GREEN = "#087746"


def logo(dark=False):
    image = Image.new("RGBA", (1000, 650))
    draw = ImageDraw.Draw(image)
    draw.rounded_rectangle((24, 38, 785, 550), radius=141,
                           fill="#DAEEE3" if dark else INK)
    draw.rounded_rectangle((123, 162, 288, 205), radius=21,
                           fill=INK if dark else "#EDF5EA")
    draw.ellipse((421, 102, 982, 663), fill=(0, 0, 0, 0))
    draw.ellipse((461, 142, 960, 641), fill="#4CB87B" if dark else GREEN)
    for x in (654, 735):
        draw.rounded_rectangle((x, 300, x + 38, 477), radius=19,
                               fill=INK if dark else "#FFFFFF")
    return image


def export(image, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, optimize=True)


def tile(size, proportion, background=None):
    mode = "RGB" if background else "RGBA"
    image = Image.new(mode, (size, size), background or (0, 0, 0, 0))
    width = round(size * proportion)
    mark = logo().resize((width, round(width * 0.65)), Image.Resampling.LANCZOS)
    image.paste(mark, ((size - mark.width) // 2, (size - mark.height) // 2), mark)
    return image


def main():
    for dark in (False, True):
        suffix = "_dark" if dark else ""
        mark = logo(dark)
        export(mark.resize((240, 156), Image.Resampling.LANCZOS),
               MOBILE / f"assets/brand/mark{suffix}.png")
        for scale in (1, 2, 3):
            scale_suffix = f"@{scale}x" if scale > 1 else ""
            launch = mark.resize((66 * scale, 43 * scale), Image.Resampling.LANCZOS)
            export(launch, IOS / f"LaunchImage.imageset/LaunchImage{suffix}{scale_suffix}.png")

    icon_set = IOS / "AppIcon.appiconset"
    for entry in json.loads((icon_set / "Contents.json").read_text())["images"]:
        filename = entry.get("filename")
        if filename:
            side = round(float(entry["size"].split("x")[0]) * int(entry["scale"][0]))
            export(tile(side, 0.68, PAPER), icon_set / filename)

    for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96),
                          ("xxhdpi", 144), ("xxxhdpi", 192)):
        folder = ANDROID / f"mipmap-{density}"
        export(tile(size, 0.73, PAPER), folder / "ic_launcher.png")
        export(tile(round(size * 108 / 48), 0.56), folder / "ic_launcher_foreground.png")


if __name__ == "__main__":
    main()
