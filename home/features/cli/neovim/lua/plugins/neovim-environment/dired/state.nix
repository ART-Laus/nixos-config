# neovim_environment/dired/state.nix — независимая модель состояния и конвейер отображения Dired.
{ ... }:
{
  home.file.".config/nvim/lua/dired/state.lua".text = ''
-- dired/state.lua — независимое хранение слоёв состояния Dired:
--   raw_entries, entries, search, filters, marks, flags, hidden_subdirs,
--   killed, active_op, last_op, isearch, replace_session, replace_undo.

local fs = require("dired.fs")
local config = require("dired.config")

local M = {}

local uv = vim.uv or vim.loop
local bit = require("bit")

function M.new(buf, dir)
  return {
    buf = buf,
    dir = dir,
    show_hidden = config.show_hidden,
    sort = config.sort,

    -- 1. Исходный список каталога
    raw_entries = {},
    -- 2. Текущий отображаемый список (после search/filters/killed/hidden_subdirs)
    entries = {},
    -- 3. Активные результаты поиска (nil, если обычный каталог)
    --    { mode, query, root, running, results, matches_by_path, total_matches, error, note }
    search = nil,
    -- 4. Стек активных фильтров (применяются последовательно)
    filters = {},
    last_filter = nil,
    -- 5. Marks: map[path] = char ("*" или произвольный символ), отдельно от flags
    marks = {},
    mark_undo = {},
    -- 6. Flags: map[path] = "D" (отложенное удаление), строго отдельно от marks
    flags = {},
    -- 7. Скрытые подкаталоги: map[subdir_rel_or_abs] = true
    hidden_subdirs = {},
    -- 8. Временно скрытые строки (kill lines): map[path] = true
    killed = {},
    -- 9. Активная асинхронная операция (для отмены)
    active_op = nil,
    op_token = 0,
    -- Последняя операция (для повтора)
    last_op = nil,
    -- Состояние инкрементального поиска
    isearch = {
      active = false,
      query = "",
      regex = false,
      case_sensitive = false,
      matches = {},
      idx = 0,
    },
    -- Сессия замены и откат
    replace_session = nil,
    replace_undo = nil,

    -- Индексы строк буфера -> элементы / строки совпадений / заголовки подкаталогов
    line_to_idx = {},
    idx_to_line = {},
    line_to_match = {},
    line_to_subdir = {},
    match_lines = {},
  }
end

--- Отменить активную асинхронную операцию (поиск, контент-пометку и т.п.).
function M.cancel_op(state)
  if not state then
    return false
  end
  state.op_token = (state.op_token or 0) + 1
  local op = state.active_op
  state.active_op = nil
  if op then
    if op.cancel then
      pcall(op.cancel)
    elseif op.job then
      pcall(op.job.kill, op.job, 15)
    end
    if state.search and state.search.running then
      state.search.running = false
      state.search.note = "cancelled"
    end
    return true
  end
  return false
end

--- Построить запись Dired для произвольного пути (используется поиском/find/locate).
function M.stat_entry(full_path, base_dir, date_format)
  local norm = fs.normalize(full_path)
  local base = base_dir and fs.normalize(base_dir) or nil
  local name = vim.fs.basename(norm)
  if name == "" then
    name = norm
  end

  local rel = name
  local subdir = ""
  if base then
    local prefix = base == "/" and "/" or (base .. "/")
    if norm:sub(1, #prefix) == prefix then
      rel = norm:sub(#prefix + 1)
      local parent_rel = vim.fs.dirname(rel)
      if parent_rel and parent_rel ~= "." and parent_rel ~= "" then
        subdir = parent_rel
      end
    else
      rel = norm
      subdir = vim.fs.dirname(norm) or ""
    end
  end

  local ok_l, lstat = pcall(uv.fs_lstat, norm)
  lstat = ok_l and lstat or nil
  local is_link = lstat and lstat.type == "link" or false
  local target_stat = lstat
  local broken_link = false
  local link_target

  if is_link then
    local ok_r, tgt = pcall(uv.fs_readlink, norm)
    if ok_r and tgt then
      link_target = tgt
    end
    local ok_s, st = pcall(uv.fs_stat, norm)
    if ok_s and st then
      target_stat = st
    else
      broken_link = true
    end
  end

  local is_dir = (target_stat and target_stat.type == "directory") or false
  local mode = lstat and lstat.mode or nil
  local is_exec = not is_dir and not is_link and mode ~= nil and bit.band(mode, 0x49) ~= 0
  local mtime = (lstat and lstat.mtime and lstat.mtime.sec) or 0
  local size = (lstat and lstat.size) or 0
  local hidden = name:sub(1, 1) == "." or rel:find("/%.", 1) ~= nil

  return {
    name = name,
    rel = rel,
    subdir = subdir,
    path = norm,
    is_dir = is_dir,
    is_link = is_link,
    broken_link = broken_link,
    link_target = link_target,
    is_exec = is_exec,
    hidden = hidden,
    mode = mode,
    perms = fs.format_mode(mode),
    size = size,
    size_str = fs.format_size(lstat and lstat.size or nil),
    mtime = mtime,
    mtime_str = lstat and os.date(date_format or config.date_format or "%Y-%m-%d %H:%M", mtime) or "                ",
  }
end

--- Определить подкаталог элемента (для скрытия подкаталогов и bulk-операций).
function M.entry_subdir(state, entry)
  if not entry then
    return ""
  end
  if entry.subdir and entry.subdir ~= "" then
    return entry.subdir
  end
  local parent = fs.parent(entry.path)
  if parent == state.dir then
    return ""
  end
  local prefix = state.dir == "/" and "/" or (state.dir .. "/")
  if parent:sub(1, #prefix) == prefix then
    return parent:sub(#prefix + 1)
  end
  return parent
end

--- Проверить, скрыт ли подкаталог (сам или любой его предок).
function M.is_subdir_hidden(state, subdir)
  if not subdir or subdir == "" then
    return false
  end
  local hidden = state.hidden_subdirs or {}
  if hidden[subdir] then
    return true
  end
  local cur = subdir
  while true do
    local slash = cur:match("^(.*)/[^/]+$")
    if not slash or slash == "" then
      break
    end
    if hidden[slash] then
      return true
    end
    cur = slash
  end
  return false
end

--- Применить сортировку к списку записей.
function M.sort_entries(entries, sort_by, dirs_first)
  sort_by = sort_by or "name"
  dirs_first = dirs_first ~= false
  table.sort(entries, function(a, b)
    if dirs_first and a.is_dir ~= b.is_dir then
      return a.is_dir
    end
    if sort_by == "size" and a.size ~= b.size then
      return a.size > b.size
    elseif sort_by == "mtime" and a.mtime ~= b.mtime then
      return a.mtime > b.mtime
    end
    local na = (a.rel or a.name or ""):lower()
    local nb = (b.rel or b.name or ""):lower()
    if na ~= nb then
      return na < nb
    end
    return (a.rel or a.name or "") < (b.rel or b.name or "")
  end)
end

--- Пересобрать state.entries из источника (search.results или raw_entries)
--- с учётом активных фильтров, убитых строк и скрытых подкаталогов.
--- Никогда не сбрасывает marks и flags.
function M.rebuild(state)
  local filter = require("dired.filter")
  local source = (state.search and state.search.results) or state.raw_entries or {}
  local out = {}

  for _, entry in ipairs(source) do
    local keep = true
    if state.killed and state.killed[entry.path] then
      keep = false
    end
    if keep and not state.search and not state.show_hidden and entry.hidden then
      keep = false
    end
    if keep then
      local sd = M.entry_subdir(state, entry)
      if sd ~= "" and M.is_subdir_hidden(state, sd) then
        keep = false
      end
    end
    if keep and state.filters and #state.filters > 0 then
      if not filter.matches_all(state, entry) then
        keep = false
      end
    end
    if keep then
      out[#out + 1] = entry
    end
  end

  if not state.search then
    M.sort_entries(out, state.sort, config.dirs_first)
  end

  state.entries = out
  return out
end

--- Сделать запись с путём path видимой в текущем Dired-списке.
--- Снимает слои, которые её скрывают: killed, скрытые подкаталоги, активные
--- фильтры и show_hidden для скрытых файлов. Возвращает changed, visible.
function M.reveal_entry(state, path)
  if not state or not path then
    return false, false
  end
  local changed = false
  if state.killed and state.killed[path] then
    state.killed[path] = nil
    changed = true
  end
  local entry = nil
  for _, e in ipairs(state.raw_entries or {}) do
    if e.path == path then
      entry = e
      break
    end
  end
  if not entry and state.search and state.search.results then
    for _, e in ipairs(state.search.results) do
      if e.path == path then
        entry = e
        break
      end
    end
  end
  if entry then
    local sd = M.entry_subdir(state, entry)
    local cur = sd
    while cur and cur ~= "" do
      if state.hidden_subdirs and state.hidden_subdirs[cur] then
        state.hidden_subdirs[cur] = nil
        changed = true
      end
      local slash = cur:match("^(.*)/[^/]+$")
      if not slash or slash == "" then
        break
      end
      cur = slash
    end
    if state.filters and #state.filters > 0 then
      local visible = false
      for _, e in ipairs(state.entries or {}) do
        if e.path == path then
          visible = true
          break
        end
      end
      if not visible then
        state.filters = {}
        changed = true
      end
    end
    if entry.hidden and state.show_hidden == false then
      state.show_hidden = true
      changed = true
    end
  end
  if changed then
    M.rebuild(state)
  end
  local visible = false
  for _, e in ipairs(state.entries or {}) do
    if e.path == path then
      visible = true
      break
    end
  end
  return changed, visible
end

--- Синхронизировать переименованный/удалённый путь в marks/flags/killed.
function M.on_path_removed(state, path)
  if not state or not path then
    return
  end
  state.marks[path] = nil
  state.flags[path] = nil
  state.killed[path] = nil
  if state.search and state.search.results then
    local kept = {}
    for _, e in ipairs(state.search.results) do
      if e.path ~= path then
        kept[#kept + 1] = e
      end
    end
    state.search.results = kept
    if state.search.matches_by_path then
      state.search.matches_by_path[path] = nil
    end
  end
end

function M.on_path_moved(state, old_path, new_path)
  if not state or not old_path then
    return
  end
  if new_path then
    if state.marks[old_path] ~= nil then
      state.marks[new_path] = state.marks[old_path]
      state.marks[old_path] = nil
    end
    if state.flags[old_path] ~= nil then
      state.flags[new_path] = state.flags[old_path]
      state.flags[old_path] = nil
    end
  else
    M.on_path_removed(state, old_path)
  end
  if state.search and state.search.results then
    local updated = {}
    for _, e in ipairs(state.search.results) do
      if e.path == old_path then
        if new_path and fs.exists(new_path) then
          updated[#updated + 1] = M.stat_entry(new_path, state.search.root or state.dir)
        end
      else
        updated[#updated + 1] = e
      end
    end
    state.search.results = updated
  end
end

return M
'';
}
