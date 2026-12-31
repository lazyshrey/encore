# Layout of the disk image, read by dmgbuild. Called by build-dmg.sh
app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
icon = defines["icon"]
background = defines["background"]

format = "ULFO"
filesystem = "HFS+"

# Includes the title bar. Finder may open the window at another size; make-dmg-background.swift allows for that
window_rect = ((240, 200), (920, 436))
default_view = "icon-view"
# The same places as in make-dmg-background.swift
icon_locations = {"Encore.app": (290, 138), "Applications": (630, 138)}
# No hide_extensions: it writes Finder data onto the app, which breaks its signature
icon_size = 116
text_size = 13
