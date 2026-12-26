# Serves the clipboard of this Wayland session on two sockets, see clipboard.nix.
socat -u UNIX-LISTEN:/run/homelab-browser/copy,fork,mode=660 EXEC:"wl-copy --type text/plain" &
socat -U UNIX-LISTEN:/run/homelab-browser/paste,fork,mode=660 EXEC:"wl-paste --no-newline --type text" &
