# neovim_environment/dired/init.nix — контроллер состояния и буферов Dired.
{ ... }:
{
  home.file.".config/nvim/lua/dired/init.lua".text = ''
-- dired/init.lua — контроллер Dired, управление буферами и привязка клавиш.

local config = require("dired.config")
local fs = require("dired.fs")
local ui = require("dired.ui")
local actions = require("dired.actions")
local dstate = require("dired.state")
local marks = require("dired.marks")
local filter = require("dired.filter")
local search = require("dired.search")
local minibuffer = require("minibuffer")

local M = {}

M.state = dstate
M.marks = marks
M.filter = filter
M.search = search

local states = {}
local last_cursor = {}

local function map_keys(buf, keys, fn, modes)
  if keys == nil then return end
  local list = type(keys) == "table" and keys or { keys }
  modes = modes or { "n" }
  for _, lhs in ipairs(list) do
    for _, mode in ipairs(modes) do
      vim.keymap.set(mode, lhs, fn, {
        buffer = buf,
        -- Одиночный пробел ставит отметку, длинные <leader>… остаются доступны.
        nowait = mode == "n" and vim.keycode(lhs) ~= vim.g.mapleader,
        silent = true,
      })
    end
  end
end

local function bind_buffer_keymaps(buf)
  local km = config.keymaps
  local function with_state(fn)
    return function()
      local st = states[buf]
      if st and not vim.b[buf].dired_wdired then
        fn(M, st)
      end
    end
  end

  map_keys(buf, km.next, with_state(function(c, s) actions.move_cursor(c, s, 1) end))
  map_keys(buf, km.prev, with_state(function(c, s) actions.move_cursor(c, s, -1) end))
  map_keys(buf, km.enter, with_state(actions.enter))
  map_keys(buf, km.up, with_state(actions.up))
  map_keys(buf, km.other_window, with_state(actions.open_other_window))
  map_keys(buf, km.vsplit, with_state(actions.open_vsplit))
  map_keys(buf, km.tab, with_state(actions.open_tab))
  map_keys(buf, km.refresh, with_state(function(c, s) c.refresh(s.buf) end))
  map_keys(buf, km.quit, with_state(function(c, s) c.close(s.buf) end))
  map_keys(buf, km.toggle_hidden, with_state(actions.toggle_hidden))
  map_keys(buf, km.cycle_sort, with_state(actions.cycle_sort))

  map_keys(buf, km.mark, with_state(actions.mark), { "n" })
  map_keys(buf, km.mark, with_state(actions.mark_visual), { "x" })
  map_keys(buf, km.unmark, with_state(actions.unmark))
  map_keys(buf, km.unmark_all, with_state(actions.unmark_all))
  map_keys(buf, km.flag_delete, with_state(actions.flag_delete))
  map_keys(buf, km.toggle_marks, with_state(actions.toggle_marks))
  map_keys(buf, km.toggle_mark, with_state(actions.toggle_mark))

  map_keys(buf, km.copy, with_state(actions.copy))
  map_keys(buf, km.move, with_state(actions.move_targets))
  map_keys(buf, km.delete_now, with_state(actions.delete_now))
  map_keys(buf, km.execute, with_state(actions.execute))
  if km.mkdir then map_keys(buf, km.mkdir, with_state(actions.mkdir)) end
  if km.new_file then map_keys(buf, km.new_file, with_state(actions.new_file)) end
  map_keys(buf, km.chmod, with_state(actions.chmod))

  map_keys(buf, km.archive, with_state(actions.archive))
  map_keys(buf, km.symlink, with_state(actions.symlink))
  map_keys(buf, km.hardlink, with_state(actions.hardlink))
  map_keys(buf, km.shell_sync, with_state(actions.shell_sync))
  map_keys(buf, km.shell_async, with_state(actions.shell_async))
  map_keys(buf, km.regex_rename, with_state(actions.regex_rename))

  map_keys(buf, km.copy_path, with_state(actions.copy_path))
  map_keys(buf, km.yank_files, with_state(actions.yank_files))
  map_keys(buf, km.paste_files, with_state(actions.paste_files))
  if km.wdired then map_keys(buf, km.wdired, with_state(actions.wdired)) end
  if km.down then map_keys(buf, km.down, with_state(actions.down)) end

  -- Emacs Dired: прямые сочетания
  map_keys(buf, km.mark_regex, with_state(function(c, s) marks.mark_by_regex(c, s) end))
  map_keys(buf, km.flag_regex, with_state(function(c, s) marks.mark_by_regex(c, s, { flag_delete = true }) end))
  map_keys(buf, km.mark_content, with_state(function(c, s) marks.mark_by_content(c, s) end))
  map_keys(buf, km.toggle_subdir, with_state(filter.toggle_subdir))
  map_keys(buf, km.toggle_all_subdirs, with_state(filter.toggle_all_subdirs))
  map_keys(buf, km.find_regexp, with_state(search.find_regexp_in_marked))
  map_keys(buf, km.replace_regexp, with_state(search.replace_in_marked))
  map_keys(buf, km.flag_backups, with_state(marks.flag_backups))
  map_keys(buf, km.flag_autosave, with_state(marks.flag_autosave))
  local function repeat_last(c, s)
    if s.last_op and s.last_op.run then
      s.last_op.run()
    else
      vim.notify("Нет последней операции для повтора", vim.log.levels.INFO, { title = "Dired" })
    end
  end
  map_keys(buf, km.repeat_op, with_state(repeat_last))
  map_keys(buf, km.next_marked, with_state(function(c, s) marks.jump_marked(c, s, 1) end))
  map_keys(buf, km.prev_marked, with_state(function(c, s) marks.jump_marked(c, s, -1) end))
  map_keys(buf, km.next_match, with_state(function(c, s) search.jump_match(c, s, 1) end))
  map_keys(buf, km.prev_match, with_state(function(c, s) search.jump_match(c, s, -1) end))

  -- Единый Leader M в Dired
  map_keys(buf, km.search_find_name, with_state(search.find_name))
  map_keys(buf, km.search_find_fs, with_state(search.find_fs))
  map_keys(buf, km.search_grep, with_state(search.find_grep))
  map_keys(buf, km.search_locate, with_state(search.locate))
  map_keys(buf, km.isearch, with_state(function(c, s) search.isearch(c, s, { regex = false }) end))
  map_keys(buf, km.isearch_regex, with_state(function(c, s) search.isearch(c, s, { regex = true }) end))
  map_keys(buf, km.isearch_next, with_state(function(c, s) search.isearch_repeat(c, s, 1) end))
  map_keys(buf, km.isearch_prev, with_state(function(c, s) search.isearch_repeat(c, s, -1) end))
  map_keys(buf, km.replace_undo, with_state(search.undo_last_replace))

  map_keys(buf, km.filter_keep, with_state(function(c, s) filter.by_regex(c, s, false) end))
  map_keys(buf, km.filter_exclude, with_state(function(c, s) filter.by_regex(c, s, true) end))
  map_keys(buf, km.filter_attr, with_state(filter.by_attr))
  map_keys(buf, km.filter_reapply, with_state(filter.reapply_last))
  map_keys(buf, km.kill_lines, with_state(filter.kill_lines))
  map_keys(buf, km.restore_killed, with_state(filter.restore_killed))

  map_keys(buf, km.mark_exec, with_state(function(c, s) marks.mark_executables(c, s, false) end))
  map_keys(buf, km.mark_links, with_state(function(c, s) marks.mark_symlinks(c, s, false) end))
  map_keys(buf, km.mark_dirs, with_state(function(c, s) marks.mark_directories(c, s, false) end))
  map_keys(buf, km.mark_subdir, with_state(function(c, s) marks.mark_subdir(c, s, false) end))
  map_keys(buf, km.leader_mark_regex, with_state(function(c, s) marks.mark_by_regex(c, s) end))
  map_keys(buf, km.leader_mark_content, with_state(function(c, s) marks.mark_by_content(c, s) end))
  map_keys(buf, km.mark_custom, with_state(marks.mark_custom))
  map_keys(buf, km.leader_flag_backups, with_state(marks.flag_backups))
  map_keys(buf, km.leader_flag_autosave, with_state(marks.flag_autosave))
  map_keys(buf, km.leader_flag_regex, with_state(function(c, s) marks.mark_by_regex(c, s, { flag_delete = true }) end))

  map_keys(buf, km.leader_unmark_all, with_state(marks.unmark_all))
  map_keys(buf, km.unmark_char, with_state(marks.unmark_char))
  map_keys(buf, km.unmark_regex, with_state(function(c, s) marks.mark_by_regex(c, s, { unmark = true }) end))
  map_keys(buf, km.unmark_exec, with_state(function(c, s) marks.mark_executables(c, s, true) end))
  map_keys(buf, km.unmark_links, with_state(function(c, s) marks.mark_symlinks(c, s, true) end))
  map_keys(buf, km.unmark_dirs, with_state(function(c, s) marks.mark_directories(c, s, true) end))
  map_keys(buf, km.unmark_subdir, with_state(function(c, s) marks.mark_subdir(c, s, true) end))
  map_keys(buf, km.unflag_all, with_state(marks.unflag_all))

  map_keys(buf, km.leader_invert_marks, with_state(marks.invert_marks))
  map_keys(buf, km.change_mark_char, with_state(marks.change_mark_char))
  map_keys(buf, km.undo_marks, with_state(marks.undo_marks))
  map_keys(buf, km.mark_info, with_state(marks.info))

  map_keys(buf, km.clear_search, with_state(search.clear_search))
  map_keys(buf, km.clear_filters, with_state(filter.clear))
  map_keys(buf, km.clear_killed, with_state(filter.restore_killed))
  map_keys(buf, km.clear_all, with_state(function(c, s)
    dstate.cancel_op(s)
    s.search = nil
    s.filters = {}
    s.killed = {}
    s.hidden_subdirs = {}
    dstate.rebuild(s)
    ui.render(s)
    vim.notify("Поиск, фильтры и скрытые строки очищены (отметки и флаги сохранены)", vim.log.levels.INFO, { title = "Dired" })
  end))

  local function hist_bind(category, title, run_fn, edit_fn)
    return with_state(function(c, s)
      minibuffer.pick_history(category, {
        title = title,
        on_select = function(val) run_fn(c, s, val) end,
        on_edit = function(val) edit_fn(c, s, val) end,
      })
    end)
  end
  map_keys(buf, km.hist_find, hist_bind("dired_find_name", "History: Find Name",
    function(c, s, v) search.find_name(c, s, { query = v }) end,
    function(c, s, v) search.find_name(c, s, { default = v }) end))
  map_keys(buf, km.hist_grep, hist_bind("dired_find_grep", "History: Grep",
    function(c, s, v) search.find_grep(c, s, { query = v }) end,
    function(c, s, v) search.find_grep(c, s, { default = v }) end))
  map_keys(buf, km.hist_mark, hist_bind("dired_regex_mark", "History: Mark Regex",
    function(c, s, v) marks.mark_by_regex(c, s, { query = v }) end,
    function(c, s, v) marks.mark_by_regex(c, s, { default = v }) end))
  map_keys(buf, km.hist_filter, hist_bind("dired_filter", "History: Filter",
    function(c, s, v)
      if v:match("^!?[%a]+:") then filter.by_attr(c, s, v) else filter.by_regex(c, s, false, v) end
    end,
    function(c, s, v) filter.by_regex(c, s, false, v) end))
  map_keys(buf, km.hist_locate, hist_bind("dired_locate", "History: Locate",
    function(c, s, v) search.locate(c, s, { query = v }) end,
    function(c, s, v) search.locate(c, s, { default = v }) end))
  map_keys(buf, km.hist_replace, hist_bind("dired_replace", "History: Replace",
    function(c, s) search.replace_in_marked(c, s) end,
    function(c, s) search.replace_in_marked(c, s) end))
  map_keys(buf, km.leader_repeat_op, with_state(repeat_last))

  map_keys(buf, km.help, function() actions.help() end)
end

function M.current_match(state)
  if not state or not state.line_to_match then
    return nil
  end
  local win = vim.api.nvim_get_current_buf() == state.buf and 0 or vim.fn.bufwinid(state.buf)
  if win == -1 then
    return nil
  end
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  return state.line_to_match[lnum]
end

function M.current_entry(state)
  if not state or not state.line_to_idx then
    return nil
  end
  local win = vim.api.nvim_get_current_buf() == state.buf and 0 or vim.fn.bufwinid(state.buf)
  if win == -1 then
    return nil
  end
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  local idx = state.line_to_idx[lnum]
  if not idx then
    return nil
  end
  return state.entries[idx]
end

local function focus_entry(state, win, target_name)
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return
  end
  if #(state.entries or {}) == 0 then
    pcall(vim.api.nvim_win_set_cursor, win, { 3, 0 })
    return
  end

  local name = target_name or last_cursor[state.dir]
  if name then
    for idx, entry in ipairs(state.entries) do
      if entry.name == name then
        local lnum = state.idx_to_line[idx]
        if lnum then
          pcall(vim.api.nvim_win_set_cursor, win, { lnum, 0 })
          return
        end
      end
    end
  end

  local first = state.idx_to_line[1] or 3
  pcall(vim.api.nvim_win_set_cursor, win, { first, 0 })
end

function M.get_state(buf)
  return states[buf or vim.api.nvim_get_current_buf()]
end

function M.is_dired(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  return states[buf] ~= nil
end

function M.is_active(buf)
  return M.is_dired(buf)
end

function M.refresh(buf, focus_name)
  local st = states[buf]
  if not st then
    return
  end

  local cur_entry = M.current_entry(st)
  local wanted = focus_name or (cur_entry and cur_entry.name) or last_cursor[st.dir]

  local entries, err = fs.list_dir(st.dir, {
    show_hidden = st.show_hidden,
    sort = st.sort,
    dirs_first = config.dirs_first,
    date_format = config.date_format,
  })
  if not entries then
    vim.notify(tostring(err), vim.log.levels.ERROR, { title = "Dired" })
    return
  end

  st.raw_entries = entries
  dstate.rebuild(st)
  ui.render(st)

  local win = vim.fn.bufwinid(buf)
  if win ~= -1 then
    ui.configure_win(win)
    focus_entry(st, win, wanted)
  end
end

M._bind_buffer_keymaps = bind_buffer_keymaps

function M.open(path, opts)
  opts = opts or {}
  local raw = path
  if not raw or raw == "" then
    local cur_name = vim.api.nvim_buf_get_name(0)
    if cur_name ~= "" and not cur_name:match("^dired://") then
      raw = cur_name
    else
      raw = vim.fn.getcwd()
    end
  end

  local norm = fs.normalize(raw)
  local focus_name = opts.focus_name
  if not fs.is_dir(norm) then
    if fs.exists(norm) then
      focus_name = focus_name or vim.fs.basename(norm)
      norm = fs.parent(norm)
    else
      norm = fs.normalize(vim.fn.getcwd())
    end
  end

  local win = opts.win or vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_win_get_buf(win)
  local cur_state = states[cur_buf]

  if cur_state then
    local cur_entry = M.current_entry(cur_state)
    if cur_entry then
      last_cursor[cur_state.dir] = cur_entry.name
    end
  end

  local buf
  if cur_state and not opts.new_buf then
    buf = cur_buf
    dstate.cancel_op(cur_state)
    cur_state.dir = norm
    cur_state.search = nil
    cur_state.filters = {}
    cur_state.killed = {}
    cur_state.hidden_subdirs = {}
    cur_state.marks = {}
    cur_state.flags = {}
    cur_state.mark_undo = {}
  else
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = "dired"
    vim.api.nvim_win_set_buf(win, buf)

    states[buf] = dstate.new(buf, norm)
    bind_buffer_keymaps(buf)

    vim.api.nvim_create_autocmd("BufWipeout", {
      buffer = buf,
      once = true,
      callback = function()
        if states[buf] then
          dstate.cancel_op(states[buf])
        end
        states[buf] = nil
      end,
    })

    vim.api.nvim_create_autocmd("CursorMoved", {
      buffer = buf,
      callback = function()
        local st = states[buf]
        if st then
          local e = M.current_entry(st)
          if e then
            last_cursor[st.dir] = e.name
          end
        end
      end,
    })
  end

  pcall(vim.api.nvim_buf_set_name, buf, "dired://" .. norm)
  M.refresh(buf, focus_name)

  if opts.replace_buf and vim.api.nvim_buf_is_valid(opts.replace_buf) and opts.replace_buf ~= buf then
    pcall(vim.api.nvim_buf_delete, opts.replace_buf, { force = true })
  end

  return buf
end

function M.close(buf)
  local b = buf or vim.api.nvim_get_current_buf()
  local wins = vim.api.nvim_tabpage_list_wins(0)
  local alt = vim.fn.bufnr("#")
  if alt > 0 and vim.api.nvim_buf_is_valid(alt) and alt ~= b and vim.bo[alt].filetype ~= "dired" then
    vim.api.nvim_set_current_buf(alt)
    return
  end
  if #wins > 1 then
    vim.cmd("close")
    return
  end
  vim.cmd("enew")
end

function M.setup(opts)
  if opts then
    for k, v in pairs(opts) do
      config[k] = v
    end
  end
  require("dired.commands").setup(M)
end

return M
'';
}
