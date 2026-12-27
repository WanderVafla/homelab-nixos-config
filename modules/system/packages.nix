# Base command-line tools available system-wide.
{ pkgs, ... }:

{
  environment.enableAllTerminfo = true;

  environment.systemPackages = with pkgs; [
    git
    herdr-core # `hc`: terminals that keep running here, opened from Herdr on the laptop
  ];
}
