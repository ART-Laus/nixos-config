# neovim_environment/git/config.nix — конфигурация компонента Git.
{ ... }:
{
  home.file.".config/nvim/lua/git/config.lua".text = ''
-- git/config.lua — настройки Git-интерфейса (Magit-inspired).

local M = {
  global_keymaps = {
    status = "<leader>gg",
  },

  keymaps = {
    refresh = "g",
    quit = "q",
    help = "?",

    -- navigation
    next = { "j", "<Down>" },
    prev = { "k", "<Up>" },
    next_section = { "]]", "<Tab>" },
    prev_section = { "[[", "<S-Tab>" },

    -- actions (Magit-like)
    stage = "s",
    unstage = "u",
    stage_all = "S",
    unstage_all = "U",
    discard = "x",
    commit = "c",
    amend = "C",
    push = "p",
    pull = "P",
    branch = "b",
    log = "l",
    stash = "z",
    stash_pop = "Z",

    -- open
    enter = { "<CR>", "l" },
    vsplit = "v",
    tab = "t",

    -- diff
    toggle_inline_diff = "<Tab>",
  },
}

return M
'';
}
