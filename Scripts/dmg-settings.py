application = defines["app"]  # noqa: F821
background = defines["background"]  # noqa: F821
icon = application + "/Contents/Resources/AppIcon.icns"

format = "UDZO"
filesystem = "HFS+"
compression_level = 9

files = [(application, "MeetingAssist.app")]
symlinks = {"Программы": "/Applications"}
# Do not set Finder attributes on the signed .app; its contents and metadata stay intact.
icon_locations = {
    "MeetingAssist.app": (172, 210),
    "Программы": (508, 210),
}

# Leave room for the footer even when Finder's global preferences show its bottom bars.
window_rect = ((200, 200), (680, 460))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = True
include_icon_view_settings = True

arrange_by = None
grid_offset = (0, 0)
grid_spacing = 90
scroll_position = (0, 0)
label_pos = "bottom"
text_size = 14
icon_size = 112
