# neovim_environment/git/git.nix — точка входа компонента Git (Magit-like).
{ theme, ... }:

let
  c = theme.colors;
in
{
  imports = [
    ./config.nix
    ./repo.nix
    ./ui.nix
    ./actions.nix
    ./init.nix
    ./commands.nix
  ];

  home.file = {
    ".config/nvim/lua/git/theme.lua".text = ''
      local hi = function(group, opts)
        vim.api.nvim_set_hl(0, group, opts)
      end

      hi("GitHeader", { fg = "${c.secondary}", bg = "NONE", bold = true })
      hi("GitSection", { fg = "${c.primary}", bg = "NONE", bold = true })
      hi("GitKey", { fg = "${c.warning}", bg = "NONE", bold = true })
      hi("GitDim", { fg = "${c.muted}", bg = "NONE" })
      hi("GitFile", { fg = "${c.fg}", bg = "NONE" })
      hi("GitAdded", { fg = "${c.emeraldBright}", bg = "NONE" })
      hi("GitModified", { fg = "${c.warning}", bg = "NONE" })
      hi("GitDeleted", { fg = "${c.error}", bg = "NONE" })
      hi("GitUntracked", { fg = "${c.accentBlue}", bg = "NONE" })
      hi("GitStaged", { fg = "${c.primary}", bg = "NONE", bold = true })
      hi("GitBranch", { fg = "${c.cyan}", bg = "NONE", bold = true })
      hi("GitHash", { fg = "${c.muted}", bg = "NONE" })
      hi("GitHunkHeader", { fg = "${c.accentBlue}", bg = "NONE" })
      hi("GitDiffAdd", { fg = "${c.emeraldBright}", bg = "NONE" })
      hi("GitDiffDel", { fg = "${c.error}", bg = "NONE" })
      hi("GitHelpBorder", { fg = "${c.primaryDim}", bg = "NONE" })
    '';

    ".config/nvim/plugin/git.lua".text = ''
      require("git.theme")
      require("git").setup()
    '';

    ".config/nvim/after/plugin/git.lua".text = ''
      require("git.commands").register_global_keymaps(require("git"))
    '';
  };
}
