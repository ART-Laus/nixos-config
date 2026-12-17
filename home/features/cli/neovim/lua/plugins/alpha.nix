{ pkgs, theme, ... }:

with pkgs.vimPlugins;
[
  {
    type = "lua";
    plugin = alpha-nvim;
    config = ''
      local alpha = require("alpha")
      local dashboard = require("alpha.themes.dashboard")

      dashboard.section.header.val = {
        "Welcome, Ilya!"
      }

      dashboard.section.buttons.val = {
        dashboard.button("e", "New Protocol", ":ene <BAR> startinsert <CR>"),
        dashboard.button("b", "File Matrix", ":Dired<CR>"),
        dashboard.button("z", "Directory Grid", ":Minibuffer zoxide<CR>"),
        dashboard.button("f", "Locate Node", ":Minibuffer files<CR>"),
        dashboard.button("r", "Recent Access", ":Minibuffer recent<CR>"),
        dashboard.button("s", "Session Core", ":Dired<CR>"),
        dashboard.button("l", "Health Check", ":checkhealth<CR>"),
        dashboard.button("q", "System Shutdown", ":qa<CR>"),
      }
      alpha.setup(dashboard.opts)
    '';
  }
]
