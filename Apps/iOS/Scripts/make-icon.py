#!/usr/bin/env python3
"""Draws the iPhone and iPad icon from the Mac's (Scripts/make-icon.py).

The same letter of six lamps, on the same plate, drawn full bleed: iOS rounds
the corners itself, so the plate fills the square and has no alpha (App Store
Connect refuses an icon with an alpha channel).

    python3 Apps/iOS/Scripts/make-icon.py
"""

import importlib.util
import os

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
spec = importlib.util.spec_from_file_location("mac_icon", os.path.join(ROOT, "Scripts", "make-icon.py"))
mac = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mac)

# Full bleed: the tile is the whole square and has no corner of its own.
mac.TILE_RATIO = 1.0
mac.CORNER_RATIO = 0.0

# The lamps a little smaller than on the Mac's plate, so the letter sits inside
# the corners iOS cuts; the plate's top line is cut off with the edge.
EDGE = 6
image = mac.draw(1024 + 2 * EDGE, ornament=True, glass_ratio=mac.GLASS_RATIO * 0.82, supersample=2)
image = image.crop((EDGE, EDGE, 1024 + EDGE, 1024 + EDGE)).convert("RGB")
out = os.path.join(HERE, "..", "Resources", "Assets.xcassets", "AppIcon.appiconset", "AppIcon.png")
image.save(out, optimize=True)
print(os.path.normpath(out))
