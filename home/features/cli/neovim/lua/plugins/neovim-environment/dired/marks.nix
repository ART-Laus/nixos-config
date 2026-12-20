# neovim_environment/dired/marks.nix — система Marks (многосимвольные) и Flags (D) в Dired.
{ ... }:
{
  home.file.".config/nvim/lua/dired/marks.lua".text = ''
-- dired/marks.lua — раздельные подсистемы Marks и Flags (D).
-- Marks хранятся в state.marks[path] = char ("*" или пользовательский символ).
-- Flags хранятся в state.flags[path] = "D" и никогда не смешиваются с marks.

local fs = require("dired.fs")
local ui = require("dired.ui")
local dstate = require("dired.state")
local minibuffer = require("minibuffer")

local M = {}

local MAX_UNDO = 40

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "Dired" })
end

local function copy_map(tbl)
  local out = {}
  for k, v in pairs(tbl or {}) do
    out[k] = v
  end
  return out
end

function M.push_undo(state)
  state.mark_undo = state.mark_undo or {}
  state.mark_undo[#state.mark_undo + 1] = copy_map(state.marks)
  if #state.mark_undo > MAX_UNDO then
    table.remove(state.mark_undo, 1)
  end
end

local function compile_regex(pattern, case_sensitive)
  if not pattern or pattern == "" then
    return nil, "пустой шаблон"
  end
  local prefix = case_sensitive and "\\C" or "\\c"
  local ok, rx = pcall(vim.regex, prefix .. pattern)
  if not ok or not rx then
    return nil, "некорректное регулярное выражение: " .. tostring(rx)
  end
  return rx, nil
end

local function move_cursor(ctrl, state, delta)
  local count = #(state.entries or {})
  if count == 0 then
    return
  end
  local cur_line = vim.api.nvim_win_get_cursor(0)[1]
  local idx = state.line_to_idx[cur_line]
  local next_idx = idx and math.max(1, math.min(count, idx + delta)) or (delta > 0 and 1 or count)
  local target_line = state.idx_to_line[next_idx]
  if target_line then
    vim.api.nvim_win_set_cursor(0, { target_line, 0 })
  end
end

--- Выбрать отображаемые отмеченные записи (опционально конкретным символом).
function M.get_marked_entries(state, char)
  local out = {}
  for _, entry in ipairs(state.entries or {}) do
    local m = state.marks[entry.path]
    if m ~= nil and (not char or m == char) then
      local sd = dstate.entry_subdir(state, entry)
      if not dstate.is_subdir_hidden(state, sd) then
        out[#out + 1] = entry
      end
    end
  end
  return out
end

--- Выбрать цели для файловой операции: отмеченные (marks) или текущая строка.
function M.get_targets(ctrl, state)
  local marked = M.get_marked_entries(state)
  if #marked > 0 then
    return marked, true
  end
  local cur = ctrl.current_entry(state)
  if cur then
    return { cur }, false
  end
  return {}, false
end

--- Получить отмеченные (или текущую) записи с учётом count из Vim (v:count).
local function range_entries(ctrl, state)
  local count = math.max(1, vim.v.count)
  local cur_line = vim.api.nvim_win_get_cursor(0)[1]
  local start_idx = state.line_to_idx[cur_line]
  if not start_idx then
    return {}
  end
  local out = {}
  for i = start_idx, math.min(#(state.entries or {}), start_idx + count - 1) do
    out[#out + 1] = state.entries[i]
  end
  return out, count
end

--- Пометить текущую (или N последовательных) записей символом char (по умолчанию "*").
function M.mark(ctrl, state, char)
  char = char or "*"
  local list, count = range_entries(ctrl, state)
  if #list == 0 then
    return
  end
  M.push_undo(state)
  for _, entry in ipairs(list) do
    state.marks[entry.path] = char
  end
  ui.render(state)
  move_cursor(ctrl, state, count)
end

--- Пометить пользовательским символом через Minibuffer.
function M.mark_custom(ctrl, state)
  minibuffer.prompt({
    title = "Mark char",
    hint = "Один символ метки (a-z, A-Z, *, #, ! и т.п.; по умолчанию *)",
    default = "*",
    on_submit = function(val)
      local ch = val:sub(1, 1)
      if ch == "" or ch == " " or ch == "D" then
        notify("Символ '" .. ch .. "' зарезервирован (D — для флагов удаления)", vim.log.levels.WARN)
        return
      end
      M.mark(ctrl, state, ch)
    end,
  })
end

--- Снять отметку с текущей (или N последовательных) записей; также снимает флаг D.
function M.unmark(ctrl, state)
  local list, count = range_entries(ctrl, state)
  if #list == 0 then
    return
  end
  M.push_undo(state)
  for _, entry in ipairs(list) do
    state.marks[entry.path] = nil
    state.flags[entry.path] = nil
  end
  ui.render(state)
  move_cursor(ctrl, state, count)
end

--- Переключить отметку текущей строки (без движения курсора).
function M.toggle_mark(ctrl, state)
  local entry = ctrl.current_entry(state)
  if not entry then
    return
  end
  M.push_undo(state)
  if state.marks[entry.path] ~= nil then
    state.marks[entry.path] = nil
  else
    state.marks[entry.path] = "*"
  end
  ui.render(state)
end

--- Визуальное массовое выделение: пробелом по выделенным строкам ставим/снимаем "*".
--- Если в выделении есть непомеченные строки — помечаем все; если все помечены — снимаем все.
function M.toggle_visual(ctrl, state)
  local line1 = vim.fn.line("v")
  local line2 = vim.fn.line(".")
  local lo = math.min(line1, line2)
  local hi = math.max(line1, line2)

  local paths = {}
  local all_marked = true
  for lnum = lo, hi do
    local idx = state.line_to_idx[lnum]
    local entry = idx and state.entries[idx] or nil
    if entry then
      paths[#paths + 1] = entry.path
      if state.marks[entry.path] == nil then
        all_marked = false
      end
    end
  end
  if #paths == 0 then
    return
  end

  M.push_undo(state)
  for _, p in ipairs(paths) do
    if all_marked then
      state.marks[p] = nil
    else
      state.marks[p] = "*"
    end
  end
  ui.render(state)

  -- Выйти из visual-режима, чтобы видно было результат.
  local esc = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
  vim.api.nvim_feedkeys(esc, "nx", false)
end

--- Снять все marks (не трогает flags).
function M.unmark_all(ctrl, state)
  if next(state.marks) == nil then
    notify("Нет активных отметок")
    return
  end
  M.push_undo(state)
  state.marks = {}
  ui.render(state)
  notify("Все отметки сняты")
end

--- Снять отметки только указанного символа.
function M.unmark_char(ctrl, state)
  minibuffer.prompt({
    title = "Unmark char",
    hint = "Введите символ метки для снятия (например * или a)",
    default = "*",
    on_submit = function(val)
      local ch = val:sub(1, 1)
      if ch == "" then
        return
      end
      M.push_undo(state)
      local removed = 0
      for path, m in pairs(state.marks) do
        if m == ch then
          state.marks[path] = nil
          removed = removed + 1
        end
      end
      ui.render(state)
      notify(string.format("Снято отметок '%s': %d", ch, removed))
    end,
  })
end

--- Инвертировать отметки среди отображаемых записей (не трогает flags).
function M.invert_marks(ctrl, state)
  M.push_undo(state)
  for _, entry in ipairs(state.entries or {}) do
    if state.marks[entry.path] ~= nil then
      state.marks[entry.path] = nil
    else
      state.marks[entry.path] = "*"
    end
  end
  ui.render(state)
end

--- Изменить символ отметки (из old_char в new_char).
function M.change_mark_char(ctrl, state)
  minibuffer.prompt({
    title = "Change mark (old)",
    hint = "Какой символ метки заменить (например *)",
    default = "*",
    on_submit = function(old_val)
      local old_ch = old_val:sub(1, 1)
      if old_ch == "" then
        return
      end
      minibuffer.prompt({
        title = "Change mark '" .. old_ch .. "' -> (new)",
        hint = "Новый символ метки (кроме пробела и D)",
        on_submit = function(new_val)
          local new_ch = new_val:sub(1, 1)
          if new_ch == "" or new_ch == " " or new_ch == "D" then
            notify("Недопустимый символ метки", vim.log.levels.WARN)
            return
          end
          M.push_undo(state)
          local changed = 0
          for path, m in pairs(state.marks) do
            if m == old_ch then
              state.marks[path] = new_ch
              changed = changed + 1
            end
          end
          ui.render(state)
          notify(string.format("Заменено отметок '%s' -> '%s': %d", old_ch, new_ch, changed))
        end,
      })
    end,
  })
end

--- Откатить последнее изменение marks.
function M.undo_marks(ctrl, state)
  local stack = state.mark_undo or {}
  if #stack == 0 then
    notify("Нет истории изменений отметок")
    return
  end
  state.marks = table.remove(stack)
  ui.render(state)
  notify("Отметки восстановлены (осталось шагов undo: " .. #stack .. ")")
end

--- Перейти к следующему / предыдущему отмеченному объекту.
function M.jump_marked(ctrl, state, dir)
  local entries = state.entries or {}
  if #entries == 0 then
    return
  end
  local cur_line = vim.api.nvim_win_get_cursor(0)[1]
  local cur_idx = state.line_to_idx[cur_line] or (dir > 0 and 0 or (#entries + 1))
  local n = #entries
  for step = 1, n do
    local idx = ((cur_idx - 1 + dir * step) % n) + 1
    local e = entries[idx]
    if e and state.marks[e.path] ~= nil then
      local lnum = state.idx_to_line[idx]
      if lnum then
        vim.api.nvim_win_set_cursor(0, { lnum, 0 })
        return
      end
    end
  end
  notify("Нет отмеченных объектов")
end

--- Показать статистику отмеченных объектов (количество, группы по символам, общий размер).
function M.info(ctrl, state)
  local count = 0
  local total_size = 0
  local by_char = {}
  for _, entry in ipairs(state.entries or {}) do
    local m = state.marks[entry.path]
    if m ~= nil then
      count = count + 1
      total_size = total_size + (entry.size or 0)
      by_char[m] = (by_char[m] or 0) + 1
    end
  end
  local flag_count = 0
  for _, entry in ipairs(state.entries or {}) do
    if state.flags[entry.path] == "D" then
      flag_count = flag_count + 1
    end
  end
  if count == 0 and flag_count == 0 then
    notify("Отмеченных объектов нет")
    return
  end
  local groups = {}
  for ch, n in pairs(by_char) do
    groups[#groups + 1] = string.format("'%s':%d", ch, n)
  end
  table.sort(groups)
  local msg = string.format(
    "Отмечено: %d (%s), общий размер: %s%s",
    count,
    #groups > 0 and table.concat(groups, ", ") or "-",
    vim.trim(fs.format_size(total_size)),
    flag_count > 0 and (" | Флагов D: " .. flag_count) or ""
  )
  notify(msg)
end

--- Массовая пометка/снятие по предикату.
local function bulk_apply(ctrl, state, pred, unmark, char, label)
  M.push_undo(state)
  local changed = 0
  for _, entry in ipairs(state.entries or {}) do
    if pred(entry) then
      if unmark then
        if state.marks[entry.path] ~= nil then
          state.marks[entry.path] = nil
          changed = changed + 1
        end
      else
        state.marks[entry.path] = char or "*"
        changed = changed + 1
      end
    end
  end
  ui.render(state)
  notify(string.format("%s: %d", label, changed))
end

function M.mark_executables(ctrl, state, unmark)
  bulk_apply(ctrl, state, function(e) return e.is_exec end, unmark, "*",
    unmark and "Сняты отметки с исполняемых" or "Отмечены исполняемые")
end

function M.mark_symlinks(ctrl, state, unmark)
  bulk_apply(ctrl, state, function(e) return e.is_link end, unmark, "*",
    unmark and "Сняты отметки с симлинков" or "Отмечены симлинки")
end

function M.mark_directories(ctrl, state, unmark)
  bulk_apply(ctrl, state, function(e) return e.is_dir end, unmark, "*",
    unmark and "Сняты отметки с каталогов" or "Отмечены каталоги")
end

function M.mark_subdir(ctrl, state, unmark)
  local cur = ctrl.current_entry(state)
  local target_sd = cur and dstate.entry_subdir(state, cur) or ""
  bulk_apply(ctrl, state, function(e)
    return dstate.entry_subdir(state, e) == target_sd
  end, unmark, "*",
    (unmark and "Сняты отметки в подкаталоге " or "Отмечены объекты подкаталога ") .. (target_sd == "" and "." or target_sd))
end

--- Разобрать строку вида "pattern" или "/pattern/i" или "path:pattern" / "case:yes pattern".
local function parse_regex_input(raw)
  local case_sensitive = false
  local full_path = false
  local pat = raw
  if pat:sub(1, 5) == "path:" then
    full_path = true
    pat = pat:sub(6)
  elseif pat:sub(1, 5) == "case:" then
    case_sensitive = true
    pat = pat:sub(6)
  end
  if pat:match("^/.+/[ic]+$") then
    local body, flags = pat:match("^/(.+)/([ic]+)$")
    pat = body
    if flags:find("c", 1, true) then
      case_sensitive = true
    end
    if flags:find("i", 1, true) then
      case_sensitive = false
    end
  elseif pat:match("%u") then
    -- Smart-case: заглавные буквы включают чувствительность к регистру.
    case_sensitive = true
  end
  return pat, case_sensitive, full_path
end

--- Пометка / снятие отметки по регулярному выражению имени файла (%m).
function M.mark_by_regex(ctrl, state, opts)
  opts = opts or {}
  local unmark = opts.unmark == true
  local flag_delete = opts.flag_delete == true
  local title = flag_delete and "Flag delete regex (%d)"
    or (unmark and "Unmark regex" or "Mark regex (%m)")

  local function run(raw)
    local pat, case_sensitive, full_path = parse_regex_input(raw)
    local rx, err = compile_regex(pat, case_sensitive)
    if not rx then
      notify(err, vim.log.levels.ERROR)
      return
    end
    if not flag_delete then
      M.push_undo(state)
    end
    local matched = 0
    for _, entry in ipairs(state.entries or {}) do
      local target = full_path and (entry.rel or entry.path) or entry.name
      if rx:match_str(target) ~= nil then
        matched = matched + 1
        if flag_delete then
          state.flags[entry.path] = "D"
        elseif unmark then
          state.marks[entry.path] = nil
        else
          state.marks[entry.path] = opts.char or "*"
        end
      end
    end
    ui.render(state)
    local verb = flag_delete and "Помечено флагом D" or (unmark and "Снято отметок" or "Отмечено")
    notify(string.format("%s: %d (шаблон: %s)", verb, matched, raw))
  end

  if opts.query then
    run(opts.query)
    return
  end

  minibuffer.prompt({
    title = title,
    category = "dired_regex_mark",
    hint = "Vim regex (^, $, smart-case; префикс path: для пути, /pat/i для игнора регистра; <M-h> история)",
    default = opts.default or "",
    on_submit = function(val)
      state.last_op = {
        label = title .. ": " .. val,
        run = function()
          M.mark_by_regex(ctrl, state, vim.tbl_extend("force", opts, { query = val }))
        end,
      }
      run(val)
    end,
  })
end

--- Пометка файлов по содержимому (%g) через ripgrep асинхронно.
--- Исключает каталоги и бинарные файлы, обрабатывает ошибки чтения.
function M.mark_by_content(ctrl, state, opts)
  opts = opts or {}
  local function run(pattern)
    local files = {}
    local path_set = {}
    for _, entry in ipairs(state.entries or {}) do
      if not entry.is_dir and not entry.broken_link then
        files[#files + 1] = entry.path
        path_set[entry.path] = true
      end
    end
    if #files == 0 then
      notify("Нет файлов для проверки содержимого")
      return
    end
    if vim.fn.executable("rg") ~= 1 then
      notify("ripgrep (rg) не найден в PATH", vim.log.levels.ERROR)
      return
    end

    dstate.cancel_op(state)
    local token = state.op_token
    local cmd = {
      "rg",
      "--files-with-matches",
      "--no-messages",
      "--color=never",
      "--smart-case",
      "--",
      pattern,
    }
    for _, p in ipairs(files) do
      cmd[#cmd + 1] = p
    end

    notify("Поиск совпадений по содержимому (" .. #files .. " файлов)...")
    local job
    local ok_sys, res_or_err = pcall(function()
      job = vim.system(cmd, { text = true }, function(res)
        vim.schedule(function()
          if state.op_token ~= token then
            return
          end
          state.active_op = nil
          if res.code == 2 then
            local err = vim.trim(res.stderr or "")
            notify("Ошибка шаблона: " .. (err ~= "" and err or "rg exit 2"), vim.log.levels.ERROR)
            return
          end
          local matched = 0
          M.push_undo(state)
          for line in (res.stdout or ""):gmatch("[^\r\n]+") do
            local norm = fs.normalize(line)
            if path_set[norm] then
              state.marks[norm] = "*"
              matched = matched + 1
            end
          end
          ui.render(state)
          notify(string.format("Отмечено по содержимому: %d из %d файлов", matched, #files))
        end)
      end)
    end)
    if not ok_sys then
      notify("Не удалось запустить rg: " .. tostring(res_or_err), vim.log.levels.ERROR)
      return
    end
    state.active_op = { job = job, token = token, label = "mark-content" }
  end

  if opts.query then
    run(opts.query)
    return
  end

  minibuffer.prompt({
    title = "Mark by content (%g)",
    category = "dired_find_grep",
    hint = "Regex по содержимому файлов (бинарные и каталоги пропускаются; <M-h> история)",
    default = opts.default or "",
    on_submit = function(val)
      state.last_op = {
        label = "Mark content: " .. val,
        run = function()
          M.mark_by_content(ctrl, state, { query = val })
        end,
      }
      run(val)
    end,
  })
end

-- === FLAGS (D) — строго отдельно от Marks ===

function M.flag_delete(ctrl, state)
  local list, count = range_entries(ctrl, state)
  if #list == 0 then
    return
  end
  for _, entry in ipairs(list) do
    state.flags[entry.path] = "D"
  end
  ui.render(state)
  move_cursor(ctrl, state, count)
end

function M.unflag_all(ctrl, state)
  local n = 0
  for k in pairs(state.flags) do
    state.flags[k] = nil
    n = n + 1
  end
  ui.render(state)
  notify("Снято флагов удаления (D): " .. n)
end

local function flag_by_pred(ctrl, state, pred, label)
  local n = 0
  for _, entry in ipairs(state.entries or {}) do
    if not entry.is_dir and pred(entry) then
      state.flags[entry.path] = "D"
      n = n + 1
    end
  end
  ui.render(state)
  notify(string.format("%s (D): %d", label, n))
end

function M.flag_backups(ctrl, state)
  flag_by_pred(ctrl, state, function(e)
    return e.name:sub(-1) == "~" or e.name:match("%.bak$") ~= nil or e.name:match("%.orig$") ~= nil
  end, "Флаг на резервные файлы")
end

function M.flag_autosave(ctrl, state)
  flag_by_pred(ctrl, state, function(e)
    return (e.name:sub(1, 1) == "#" and e.name:sub(-1) == "#") or e.name:match("^%.#") ~= nil
  end, "Флаг на автосохранения")
end

function M.flag_temp(ctrl, state)
  flag_by_pred(ctrl, state, function(e)
    return e.name:match("%.tmp$") ~= nil
      or e.name:match("%.temp$") ~= nil
      or e.name:match("%.swp$") ~= nil
      or e.name:match("%.swo$") ~= nil
      or e.name:sub(-1) == "~"
      or (e.name:sub(1, 1) == "#" and e.name:sub(-1) == "#")
  end, "Флаг на временные файлы")
end

function M.get_flagged_entries(state)
  local out = {}
  for _, entry in ipairs(state.entries or {}) do
    if state.flags[entry.path] == "D" then
      out[#out + 1] = entry
    end
  end
  return out
end

return M
'';
}
