# neovim_environment/terminal/terminal.nix — точка входа компонента Terminal.
{ theme, ... }:

let
  c = theme.colors;
in
{
  imports = [
    ./config.nix
    ./init.nix
    ./commands.nix
  ];

  home.file = {
    ".config/nvim/lua/terminal/theme.lua".text = ''
      local hi = function(group, opts)
        vim.api.nvim_set_hl(0, group, opts)
      end
      hi("TerminalBorder", { fg = "${c.primaryDim}", bg = "NONE" })
    '';

    ".config/nvim/plugin/terminal.lua".text = ''
      require("terminal.theme")
      require("terminal").setup()
    '';

    ".config/nvim/after/plugin/terminal.lua".text = ''
      require("terminal.commands").register_global_keymaps(require("terminal"))
    '';
  };
}
