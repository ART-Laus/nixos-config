# neovim_environment/minibuffer/config.nix — компонент Minibuffer.
# Lua-код встроен дословно: содержимое развёртываемого файла
# .config/nvim/lua/minibuffer/config.lua не изменилось ни на байт.
{ ... }:
{
  home.file.".config/nvim/lua/minibuffer/config.lua".text = ''
-- minibuffer/config.lua — единая точка настройки компонента.
-- Все значения можно переопределить через require("minibuffer").setup({ ... }).

local M = {
  -- Максимальная высота списка результатов (без строки ввода).
  height = 15,

  -- Задержка перед запросом к внешним источникам (rg), мс.
  debounce = 150,

  -- Сколько результатов хранить после фильтрации (защита от гигантских списков).
  max_filtered = 3000,

  -- Предохранители для экстремально больших рабочих директорий/буферов.
  max_files = 120000,
  max_lines = 100000,

  -- Сколько совпадений grep просить у ripgrep суммарно.
  max_grep = 500,

  -- Минимальная длина запроса для запуска grep.
  min_grep_length = 2,

  -- Кэш списка файлов: сколько секунд считать его свежим.
  files_cache_ttl = 30,

  -- Предохранитель для grep по всей файловой системе.
  grep_timeout = 15000,

  -- Области поиска файлов.
  files = {
    default_scope = "project",
    -- Исключения только для Filesystem. /nix, /home, /etc, /var, /opt,
    -- /mnt, /media сознательно НЕ исключаются.
    filesystem_excludes = { "/proc", "/sys", "/dev" },
    -- Filesystem обходится по верхнеуровневым каталогам с честной квотой:
    -- иначе /home успевает заполнить лимит раньше /nix.
    filesystem_min_per_root = 1000,
    filesystem_max_roots = 24,
  },

  -- Сочетания клавиш внутри Minibuffer.
  keymaps = {
    next = "<C-j>",
    prev = "<C-k>",
    select = "<CR>",
    close = "<Esc>",
    cancel = "<C-c>",
    clear = "<C-u>",
    home = "<C-a>",
    finish = "<C-e>",

    -- Вставка системного clipboard (только в prompt-буфер Minibuffer).
    -- Prompt сразу в insert mode, поэтому основная клавиша — P.
    -- <M-p> оставлен как альтернатива; литерал "P" можно ввести через
    -- <C-v>P, если он действительно нужен в запросе.
    paste = "P",
    paste_insert = "P",
    paste_insert_alt = "<M-p>",

    -- Переключение области поиска без закрытия интерфейса.
    scope_cycle = "<M-s>",
    scopes = {
      project = "<M-1>",
      launch = "<M-2>",
      home = "<M-3>",
      filesystem = "<M-4>",
    },

    -- Переключение режимов без закрытия интерфейса.
    modes = {
      commands = "<M-c>",
      files = "<M-f>",
      buffers = "<M-b>",
      recent = "<M-r>",
      grep = "<M-g>",
      lines = "<M-l>",
      help = "<M-h>",
      keymaps = "<M-k>",
    },
  },

  -- Глобальные сочетания (normal mode). Основные клавиши — алиасы в стиле
  -- бывшего Telescope ниже; <leader>m* больше не используются.
  global_keymaps = {},

  -- Алиасы: прямые маппинги вместо бывших Telescope.
  global_aliases = {
    ["<leader>ff"] = "files",
    ["<leader>fd"] = "directories",
    ["<leader>fb"] = "buffers",
    ["<leader>fh"] = "help",
    ["<leader>fo"] = "recent",
    -- <leader>fw ставится отдельно в commands.lua: grep по слову под курсором.
    ["<leader>fk"] = "keymaps",
    ["<leader>fz"] = "lines",
    ["<leader>thm"] = "colors",
    ["<leader>z"] = "zoxide",
    ["<leader>p"] = "commands",
  },
}

return M
'';
}
