{ theme, ... }:

let
  c = theme.colors;
in
{
  # Компонент Minibuffer: собственный Emacs-like интерфейс внизу экрана.
  # Реализация — только публичный API Neovim (vim.fs, vim.system, floats),
  # ripgrep/fd как backend поиска.
  #
  # Модули Lua поставляются соседними nix-файлами (по одному на модуль),
  # здесь — только общие точки входа и палитра.
  imports = [
    ./actions.nix
    ./clipboard.nix
    ./commands.nix
    ./config.nix
    ./history.nix
    ./init.nix
    ./input.nix
    ./providers.nix
    ./scopes.nix
    ./ui.nix
  ];

  home.file = {
      # Палитра берётся из единого источника theme/colors.nix.
      ".config/nvim/lua/minibuffer/theme.lua".text = ''
        local hi = function(group, opts)
          vim.api.nvim_set_hl(0, group, opts)
        end

        hi("MinibufferNormal", { fg = "${c.fg}", bg = "NONE" })
        hi("MinibufferTitle", { fg = "${c.secondary}", bg = "NONE", bold = true })
        hi("MinibufferInput", { fg = "${c.primary}", bg = "NONE" })
        hi("MinibufferSelection", { fg = "${c.primary}", bg = "${c.verdant.selection}", bold = true })
        hi("MinibufferMatch", { fg = "${c.warning}", bg = "NONE", bold = true })
        hi("MinibufferDim", { fg = "${c.muted}", bg = "NONE" })
        hi("MinibufferCounter", { fg = "${c.muted}", bg = "NONE" })
      '';

      # Автозагрузка модуля после init.lua (все плагины уже настроены).
      ".config/nvim/plugin/minibuffer.lua".text = ''
        require("minibuffer.theme")
        require("minibuffer").setup()
      '';

      # after/plugin загружается последним в runtimepath — уже после plugin/
      # всех плагинов. Поэтому "/" здесь гарантированно не будет перебит.
      # Не трогаем "?", ":", ".", "," и визуальный "/".
      ".config/nvim/after/plugin/minibuffer.lua".text = ''
        -- langmapper подменяет vim.api.nvim_set_keymap и добавляет
        -- перевод для русской раскладки. Для "/" перевод — ".", а "." уже
        -- занят обычным поиском вперёд. Поэтому ставим маппинг в обход
        -- langmapper: original_set_keymap — чистый nvim_set_keymap,
        -- захваченный до подмены (original_set = vim.keymap.set не подходит:
        -- внутри он всё равно вызывает подменённый nvim_set_keymap).
        local function set_normal(lhs, rhs, opts)
          local ok, lm = pcall(require, "langmapper")
          if ok and type(lm.original_set_keymap) == "function" then
            lm.original_set_keymap("n", lhs, rhs, opts)
          else
            vim.keymap.set("n", lhs, rhs, opts)
          end
        end

        set_normal("/", "<cmd>Minibuffer commands<CR>", {
          noremap = true,
          silent = true,
          desc = "Minibuffer: commands",
        })
      '';
  };
}
