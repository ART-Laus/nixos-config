# Точка входа Neovim Environment — единый проект с отдельными функциональными
# компонентами. В составе: Minibuffer, Dired, Notes, Git.
#
# Каждый компонент лежит в neovim-environment/<компонент>/
# и подключается здесь. Способ развёртывания компонентов не меняется.
{ ... }:
{
  imports = [
    ./neovim-environment/minibuffer/minibuffer.nix
    ./neovim-environment/dired/dired.nix
    ./neovim-environment/notes/notes.nix
    ./neovim-environment/git/git.nix
    ./neovim-environment/terminal/terminal.nix
  ];
}
