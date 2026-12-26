# Cage for a display that is used from the laptop: the cursor is visible only while a mouse is in use,
# and programs without a window can use the clipboard, which wl-clipboard needs.
{ cage }:

cage.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ [ ./kiosk.patch ];
})
