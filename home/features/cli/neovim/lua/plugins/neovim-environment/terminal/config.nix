# neovim_environment/terminal/config.nix — конфигурация компонента Terminal.
{ ... }:
{
  home.file.".config/nvim/lua/terminal/config.lua".text = ''
-- terminal/config.lua — настройки терминала.

local M = {
  -- Высота нижнего сплита (в строках). Достаточно, чтобы писать команду.
  height = 12,

  -- Позиция сплита: "belowright" (под текущим окном) или "botright" (внизу экрана).
  position = "belowright",

  -- Команда оболочки (nil = $SHELL / shell Neovim).
  shell = nil,

  -- Запускать терминал в cwd Neovim (true) или в каталоге текущего файла (false).
  use_cwd = true,

  global_keymaps = {
    toggle = "<leader>tt",
    toggle_alt = "<A-t>",
  },
}

return M
'';
}
