# What the display connected to this server shows: the laptop's second screen while the laptop
# streams it, a browser the rest of the time.
{ ... }:

{
  imports = [
    ./second-screen.nix
    ./browser
    ./watch.nix
  ];
}
