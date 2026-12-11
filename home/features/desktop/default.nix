# home/features/desktop/default.nix — агрегатор Desktop кубиков
{
  inputs,
  ...
}:
{
  imports = [
    ./compositor/hyprland.nix
    ./compositor/hyprpaper.nix
    ./bar/default.nix
    ./clipboard/default.nix
    ./keyweave
    ./vocalinux
    ./launcher/rofi.nix
    # Quickshell owns org.freedesktop.Notifications; dunst must not run too.
    ./udiskie.nix
    ./browsers.nix
    ./firefox/default.nix
    ./apps.nix
    ./file-manager
    inputs.orpheus.homeManagerModules.default
    ./password-manager
  ];
}
