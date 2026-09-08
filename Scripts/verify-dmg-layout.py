#!/usr/bin/env python3
"""Verify the actual mounted installer's contents and persistent Finder layout."""
import sys
from pathlib import Path

from ds_store import DSStore


def require(condition, message):
    if not condition:
        raise SystemExit("Invalid MeetingAssist DMG: " + message)


require(len(sys.argv) == 2, "expected the mounted volume path")
root = Path(sys.argv[1])
require(root.is_dir(), "mount point is missing")
visible = {p.name for p in root.iterdir() if not p.name.startswith(".")}
require(visible == {"MeetingAssist.app", "Программы"}, "unexpected visible files")
require((root / "MeetingAssist.app/Contents/MacOS/MeetingAssist").is_file(), "app is missing")
link = root / "Программы"
require(link.is_symlink() and str(link.readlink()) == "/Applications", "Applications link is invalid")
require((root / ".background.tiff").is_file(), "Retina installer background is missing")
require((root / ".DS_Store").is_file(), "Finder layout is missing")

entries = {}
with DSStore.open(str(root / ".DS_Store"), "r") as store:
    for entry in store:
        entries[(entry.filename, entry.code)] = entry.value

for name, location in {"MeetingAssist.app": (172, 210), "Программы": (508, 210)}.items():
    require(entries.get((name, b"Iloc")) == location, name + " icon position is incorrect")

window = entries.get((".", b"bwsp"), {})
require(window.get("WindowBounds") == "{{200, 200}, {680, 460}}", "window size is incorrect")
for control in ("ShowStatusBar", "ShowToolbar", "ShowSidebar", "ShowPathbar", "ShowTabView"):
    require(window.get(control) is False, control + " must be hidden")
view = entries.get((".", b"icvp"), {})
require(view.get("arrangeBy") == "none", "Finder must preserve icon positions")
require(view.get("iconSize") == 112.0, "icon size is incorrect")
require(view.get("backgroundType") == 2 and bool(view.get("backgroundImageAlias")), "image background is not configured")
require(entries.get((".", b"icvl")) == b"icnv", "Finder must open in icon view")
print("DMG_LAYOUT_OK: application, Applications link, background, window and icon positions")
