# neovim_environment/dired/dired.nix — точка входа компонента Dired.
{ theme, ... }:

let
  c = theme.colors;
in
{
  imports = [
    ./actions.nix
    ./clipboard.nix
    ./commands.nix
    ./config.nix
    ./filter.nix
    ./fs.nix
    ./init.nix
    ./marks.nix
    ./search.nix
    ./state.nix
    ./ui.nix
  ];

  home.file = {
    ".config/nvim/lua/dired/theme.lua".text = ''
      local hi = function(group, opts)
        vim.api.nvim_set_hl(0, group, opts)
      end

      hi("DiredHeader", { fg = "${c.secondary}", bg = "NONE", bold = true })
      hi("DiredMeta", { fg = "${c.muted}", bg = "NONE" })
      hi("DiredPerm", { fg = "${c.comment}", bg = "NONE" })
      hi("DiredSize", { fg = "${c.cyan}", bg = "NONE" })
      hi("DiredDate", { fg = "${c.muted}", bg = "NONE" })
      hi("DiredDir", { fg = "${c.primary}", bg = "NONE", bold = true })
      hi("DiredFile", { fg = "${c.fg}", bg = "NONE" })
      hi("DiredExec", { fg = "${c.emeraldBright}", bg = "NONE", bold = true })
      hi("DiredLink", { fg = "${c.accentBlue}", bg = "NONE" })
      hi("DiredBrokenLink", { fg = "${c.error}", bg = "NONE", bold = true })
      hi("DiredDotfile", { fg = "${c.verdant.sage}", bg = "NONE" })
      hi("DiredMark", { fg = "${c.warning}", bg = "${c.verdant.selection}", bold = true })
      hi("DiredDelete", { fg = "${c.error}", bg = "${c.verdant.selection}", bold = true })
      hi("DiredSearch", { fg = "${c.cyan}", bg = "NONE", bold = true })
      hi("DiredMatchLine", { fg = "${c.muted}", bg = "NONE" })
      hi("DiredHelpBorder", { fg = "${c.primaryDim}", bg = "NONE" })
    '';

    ".config/nvim/plugin/dired.lua".text = ''
      vim.g.loaded_netrw = 1
      vim.g.loaded_netrwPlugin = 1

      require("dired.theme")
      require("dired").setup()
    '';

    ".config/nvim/after/plugin/dired.lua".text = ''
      require("dired.commands").register_global_keymaps(require("dired"))
    '';
  };
}