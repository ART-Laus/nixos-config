# neovim_environment/dired/config.nix — конфигурация компонента Dired.
{ ... }:
{
  home.file.".config/nvim/lua/dired/config.lua".text = ''
-- dired/config.lua — настройки файлового менеджера Dired.

local M = {
  -- Показывать скрытые файлы (начинающиеся с "."). Переключается клавишей H.
  show_hidden = true,

  -- Сортировка по умолчанию: "name" | "size" | "mtime".
  sort = "name",

  -- Каталоги всегда перед файлами.
  dirs_first = true,

  -- Формат даты изменения (os.date).
  date_format = "%Y-%m-%d %H:%M",

  -- Глобальные сочетания (normal mode).
  global_keymaps = {
    open = "<leader>e",
    parent = "-",
  },

  -- Сочетания внутри буфера Dired (в духе Emacs Dired).
  keymaps = {
    next = { "j", "<Down>" },
    prev = { "k", "<Up>" },
    enter = { "l", "<CR>" },
    up = { "h", "-" },
    down = "_",
    other_window = "o",
    vsplit = "v",
    tab = "t",
    refresh = "g",
    quit = "q",
    toggle_hidden = "H",
    cycle_sort = "s",

    mark = "<Space>",
    unmark = "u",
    unmark_all = "U",
    flag_delete = "d",
    toggle_marks = "T",
    toggle_mark = nil,

    copy = "C",
    move = "M",
    delete_now = "D",
    execute = "x",
    mkdir = nil,
    new_file = "a",
    chmod = "Mp",

    archive = "Z",
    symlink = "S",
    hardlink = "L",
    shell_sync = "X",
    shell_async = "&",
    regex_rename = "Mrr",

    copy_path = "w",
    yank_files = "Y",
    paste_files = { "P", "<M-p>" },
    wdired = { "i", "I" },

    -- Прямые сочетания (без дублей)
    mark_regex = "%m",
    flag_regex = "%d",
    mark_content = "%g",
    toggle_subdir = "$",
    toggle_all_subdirs = "M$",
    find_regexp = "A",
    replace_regexp = "r",
    flag_backups = "~",
    flag_autosave = "#",
    repeat_op = ".",
    next_marked = "]m",
    prev_marked = "[m",
    next_match = "]f",
    prev_match = "[f",

    -- Leader M в Dired
    search_find_name = "Mf",
    search_find_fs = "MF",
    search_grep = "Mg",
    search_locate = "Ml",
    isearch = "Mi",
    isearch_regex = "MI",
    isearch_next = "Mn",
    isearch_prev = "MN",
    replace_undo = "MU",

    filter_keep = "Mtf",
    filter_exclude = "Mte",
    filter_attr = "Mta",
    filter_reapply = "Mtr",
    kill_lines = "Mtk",
    restore_killed = "MtK",

    mark_exec = "Mm*",
    mark_links = "Mm@",
    mark_dirs = "Mm/",
    mark_subdir = "Mms",
    leader_mark_regex = "Mmm",
    leader_mark_content = "Mmg",
    mark_custom = "Mmc",
    leader_flag_backups = "Mm~",
    leader_flag_autosave = "Mm#",
    leader_flag_regex = "Mmd",

    leader_unmark_all = "Mua",
    unmark_char = "Muc",
    unmark_regex = "Mum",
    unmark_exec = "Mu*",
    unmark_links = "Mu@",
    unmark_dirs = "Mu/",
    unmark_subdir = "Mus",
    unflag_all = "Mud",

    leader_invert_marks = "Mvt",
    change_mark_char = "Mvc",
    undo_marks = "Mvu",
    mark_info = "Mvi",

    clear_search = "Mcs",
    clear_filters = "Mcf",
    clear_killed = "Mck",
    clear_all = "Mca",

    hist_find = "Mhf",
    hist_grep = "Mhg",
    hist_mark = "Mhm",
    hist_filter = "Mht",
    hist_locate = "Mhl",
    hist_replace = "Mhr",
    leader_repeat_op = "M.",

    help = "?",
  },
}

return M
'';
}
