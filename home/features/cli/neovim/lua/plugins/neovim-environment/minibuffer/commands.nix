# neovim_environment/minibuffer/commands.nix — компонент Minibuffer.
# Lua-код встроен дословно: содержимое развёртываемого файла
# .config/nvim/lua/minibuffer/commands.lua не изменилось ни на байт.
{ ... }:
{
  home.file.".config/nvim/lua/minibuffer/commands.lua".text = ''
-- minibuffer/commands.lua — пользовательские команды и глобальные клавиши.

local M = {}

local config = require("minibuffer.config")

local COMMANDS = {
  Buffers = "buffers",
  Files = "files",
  Directories = "directories",
  Recent = "recent",
  Grep = "grep",
  Lines = "lines",
  Help = "help",
  Keymaps = "keymaps",
  Colors = "colors",
  Zoxide = "zoxide",
}

local registered = false

function M.register(core)
  for cmd, provider in pairs(COMMANDS) do
    vim.api.nvim_create_user_command(cmd, function()
      core.open(provider)
    end, {
      desc = "Minibuffer: " .. provider,
      force = true,
    })
  end

  vim.api.nvim_create_user_command("Minibuffer", function(opts)
    core.open(opts.args ~= "" and opts.args or "commands")
  end, {
    nargs = "?",
    desc = "Minibuffer",
    force = true,
    complete = function()
      return require("minibuffer.providers").names()
    end,
  })

  local labels = {
    commands = "Minibuffer: commands",
    buffers = "Minibuffer: buffers",
    files = "Minibuffer: files",
    directories = "Minibuffer: directories",
    recent = "Minibuffer: recent",
    grep = "Minibuffer: grep",
    lines = "Minibuffer: lines",
    help = "Minibuffer: help",
    keymaps = "Minibuffer: keymaps",
  }

  local function bind(name, lhs)
    if not lhs or lhs == "" then
      return
    end
    vim.keymap.set("n", lhs, function()
      core.open(name)
    end, { desc = labels[name] or ("Minibuffer: " .. name) })
  end

  for name, lhs in pairs(config.global_keymaps) do
    bind(name, lhs)
  end
  for lhs, name in pairs(config.global_aliases or {}) do
    bind(name, lhs)
  end

  -- Бывший Telescope grep_string: искать слово под курсором, а не пустой Grep.
  vim.keymap.set("n", "<leader>fw", function()
    local word = vim.fn.expand("<cword>")
    if word == "" then
      core.open("grep")
    else
      core.open_with_query("grep", word)
    end
  end, { desc = "Minibuffer: grep word under cursor" })

  registered = true
end

function M.is_registered()
  return registered
end

return M
'';
}
