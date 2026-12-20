# home/features/cli/default.nix — агрегатор CLI кубиков
{
  imports = [
    ./shell/zsh.nix
    ./shell/starship.nix
    ./nix.nix
    ./terminal/kitty.nix
    ./git.nix
    ./yazi.nix
    ./fastfetch.nix
    ./neovim
    ./tools.nix
    ./yoinks.nix
  ];
}
