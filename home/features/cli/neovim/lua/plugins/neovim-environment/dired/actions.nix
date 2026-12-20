# neovim_environment/dired/actions.nix — действия и операции Dired.
{ pkgs, ... }:
{
  home.file.".config/nvim/lua/dired/actions.lua".text = ''
-- dired/actions.lua — навигация, пометки, файловые операции, clipboard и справка.

local fs = require("dired.fs")
local clipboard = require("dired.clipboard")
local ui = require("dired.ui")
local dstate = require("dired.state")
local marks = require("dired.marks")

local M = {}

-- wdired sessions kept out of vim.b (vim.b converts nested tables to userdata).
local wdired_sessions = {}

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "Dired" })
end

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function resolve_input_path(base_dir, raw)
  local s = trim(raw)
  if s == "" then
    return nil
  end
  if s == "~" or s:sub(1, 2) == "~/" then
    s = vim.fn.expand(s)
  elseif s:sub(1, 1) ~= "/" then
    s = fs.join(base_dir, s)
  end
  return fs.normalize(s)
end

local minibuffer = require("minibuffer")

local function confirm_action(prompt, on_yes, on_no, opts)
  opts = opts or {}
  local prompt_text = opts.prompt_text or prompt
  if type(prompt_text) == "string" then
    prompt_text = prompt_text:gsub("\n", " | ")
  end
  minibuffer.choice({
    title = opts.title or "Confirm",
    prompt_text = prompt_text,
    status = opts.status,
    hint = opts.hint or "y/Enter: да | n/Esc: нет",
    keys = {
      ["y"] = function(api) api.close(true); vim.schedule(function() if on_yes then on_yes() end end) end,
      ["<CR>"] = function(api) api.close(true); vim.schedule(function() if on_yes then on_yes() end end) end,
      ["n"] = function(api) api.close(true); vim.schedule(function() if on_no then on_no() end end) end,
    },
    on_cancel = function() vim.schedule(function() if on_no then on_no() end end) end,
  })
end

local function prompt_input(prompt, opts, cb)
  opts = opts or {}
  minibuffer.prompt({
    title = prompt,
    default = opts.default or "",
    category = opts.history,
    allow_empty = opts.allow_empty or false,
    hint = opts.completion and ("Tab: заполнение (" .. opts.completion .. ")") or nil,
    on_submit = function(q) vim.schedule(function() cb(q) end) end,
    on_cancel = function() vim.schedule(function() cb(nil) end) end,
  })
end

local function get_targets(ctrl, state)
  return marks.get_targets(ctrl, state)
end

local function confirm_overwrite(dst, on_yes, on_no)
  confirm_action("Цель уже существует:\n" .. dst .. "\n\nПерезаписать?", on_yes, on_no)
end

local function copy_one(src, dst)
  if src == dst then
    return false, "источник и цель совпадают"
  end
  if fs.exists(dst) then
    if not confirm_overwrite(dst) then
      return false, "пропущено"
    end
    local ok_rm, err_rm = fs.delete(dst)
    if not ok_rm then
      return false, err_rm
    end
  end
  return fs.copy(src, dst)
end

local function move_one(src, dst)
  if src == dst then
    return false, "источник и цель совпадают"
  end
  if fs.exists(dst) then
    if not confirm_overwrite(dst) then
      return false, "пропущено"
    end
    local ok_rm, err_rm = fs.delete(dst)
    if not ok_rm then
      return false, err_rm
    end
  end
  return fs.move(src, dst)
end

function M.move_cursor(ctrl, state, delta)
  local count = #(state.entries or {})
  if count == 0 then
    return
  end
  local cur_line = vim.api.nvim_win_get_cursor(0)[1]
  local idx = state.line_to_idx[cur_line]
  if not idx then
    -- на строке совпадения/заголовка: перейти к ближайшей строке записи
    local best
    for line, i in pairs(state.line_to_idx or {}) do
      if delta > 0 and line > cur_line and (not best or line < best.line) then
        best = { line = line, idx = i }
      elseif delta < 0 and line < cur_line and (not best or line > best.line) then
        best = { line = line, idx = i }
      end
    end
    if best then
      vim.api.nvim_win_set_cursor(0, { best.line, 0 })
    else
      local target_line = state.idx_to_line[delta > 0 and 1 or count]
      if target_line then vim.api.nvim_win_set_cursor(0, { target_line, 0 }) end
    end
    return
  end
  local next_idx = math.max(1, math.min(count, idx + delta))
  local target_line = state.idx_to_line[next_idx]
  if target_line then
    vim.api.nvim_win_set_cursor(0, { target_line, 0 })
  end
end

function M.enter(ctrl, state)
  local hit = ctrl.current_match and ctrl.current_match(state) or nil
  if hit and hit.path then
    vim.cmd("edit " .. vim.fn.fnameescape(hit.path))
    pcall(vim.api.nvim_win_set_cursor, 0, { hit.lnum or 1, math.max(0, (hit.col or 1) - 1) })
    pcall(vim.cmd, "normal! zz")
    return
  end
  local entry = ctrl.current_entry(state)
  if not entry then
    return
  end
  if entry.is_dir then
    ctrl.open(entry.path, { win = vim.api.nvim_get_current_win() })
  else
    vim.cmd("edit " .. vim.fn.fnameescape(entry.path))
  end
end

function M.up(ctrl, state)
  local parent = fs.parent(state.dir)
  if parent == state.dir then
    return
  end
  local child_name = vim.fs.basename(state.dir)
  ctrl.open(parent, {
    win = vim.api.nvim_get_current_win(),
    focus_name = child_name,
  })
end

--- _ — перейти в дочерний каталог (обратное к up). Если курсор на каталоге — открыть его.
--- Иначе открыть первый каталог в списке; если дочерних каталогов нет — перейти в родительский контекст
--- через Minibuffer-подсказку не требуется, просто noop с уведомлением.
function M.down(ctrl, state)
  local entry = ctrl.current_entry(state)
  if entry and entry.is_dir then
    ctrl.open(entry.path, { win = vim.api.nvim_get_current_win() })
    return
  end
  for _, e in ipairs(state.entries or {}) do
    if e.is_dir then
      ctrl.open(e.path, { win = vim.api.nvim_get_current_win() })
      return
    end
  end
  notify("Нет дочерних каталогов", vim.log.levels.INFO)
end

local function open_in_target_win(ctrl, entry, mode)
  if mode == "other" then
    local wins = vim.api.nvim_tabpage_list_wins(0)
    if #wins > 1 then
      vim.cmd("wincmd w")
    else
      vim.cmd("vsplit")
    end
  elseif mode == "vsplit" then
    vim.cmd("vsplit")
  elseif mode == "tab" then
    vim.cmd("tabnew")
  end

  if entry.is_dir then
    ctrl.open(entry.path, { win = vim.api.nvim_get_current_win(), new_buf = true })
  else
    vim.cmd("edit " .. vim.fn.fnameescape(entry.path))
  end
end

function M.open_other_window(ctrl, state)
  local entry = ctrl.current_entry(state)
  if entry then
    open_in_target_win(ctrl, entry, "other")
  end
end

function M.open_vsplit(ctrl, state)
  local entry = ctrl.current_entry(state)
  if entry then
    open_in_target_win(ctrl, entry, "vsplit")
  end
end

function M.open_tab(ctrl, state)
  local entry = ctrl.current_entry(state)
  if entry then
    open_in_target_win(ctrl, entry, "tab")
  end
end

function M.toggle_hidden(ctrl, state)
  state.show_hidden = not state.show_hidden
  ctrl.refresh(state.buf)
end

function M.cycle_sort(ctrl, state)
  local order = { "name", "size", "mtime" }
  local next_sort = "name"
  for i, s in ipairs(order) do
    if s == state.sort then
      next_sort = order[(i % #order) + 1]
      break
    end
  end
  state.sort = next_sort
  ctrl.refresh(state.buf)
  notify("Сортировка: " .. next_sort)
end

function M.mark(ctrl, state)
  marks.mark(ctrl, state, "*")
end

--- Visual mark: one Space marks/unmarks the whole selection.
function M.mark_visual(ctrl, state)
  marks.toggle_visual(ctrl, state)
end

function M.unmark(ctrl, state)
  marks.unmark(ctrl, state)
end

function M.unmark_all(ctrl, state)
  marks.unmark_all(ctrl, state)
end

function M.flag_delete(ctrl, state)
  marks.flag_delete(ctrl, state)
end

function M.toggle_marks(ctrl, state)
  marks.invert_marks(ctrl, state)
end

--- Переключить отметку текущей строки (пробел), не двигая курсор.
function M.toggle_mark(ctrl, state)
  marks.toggle_mark(ctrl, state)
end

local function with_copy_overwrite(src, dst, after)
  local function do_copy()
    if fs.exists(dst) then
      local ok_rm, err_rm = fs.delete(dst)
      if not ok_rm then
        notify("Ошибка перезаписи: " .. tostring(err_rm), vim.log.levels.ERROR)
        return
      end
    end
    local ok, err = fs.copy(src, dst)
    if not ok then
      notify("Ошибка копирования: " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    after(dst)
  end
  if src == dst then
    notify("Источник и цель совпадают", vim.log.levels.WARN)
    return
  end
  if fs.exists(dst) then
    confirm_overwrite(dst, do_copy, function() end)
  else
    do_copy()
  end
end

function M.copy(ctrl, state)
  local targets, has_marks = get_targets(ctrl, state)
  if #targets == 0 then return end

  if #targets == 1 and not has_marks then
    local src = targets[1]
    prompt_input("Copy " .. src.name .. " to: ", { default = src.path, completion = "file" }, function(raw)
      local dst = resolve_input_path(state.dir, raw)
      if not dst then return end
      local raw_trimmed = trim(raw)
      local dst_is_dir_target = (raw_trimmed:sub(-1) == "/") or (fs.exists(dst) and fs.is_dir(dst))
      if dst_is_dir_target then
        if not fs.exists(dst) then
          local ok_mk, err_mk = fs.mkdir_p(dst)
          if not ok_mk then
            notify("Не удалось создать каталог: " .. tostring(err_mk), vim.log.levels.ERROR)
            return
          end
        end
        dst = fs.join(dst, src.name)
      else
        local parent = vim.fs.dirname(dst)
        if parent and not fs.exists(parent) then
          local ok_mk, err_mk = fs.mkdir_p(parent)
          if not ok_mk then
            notify("Не удалось создать каталог: " .. tostring(err_mk), vim.log.levels.ERROR)
            return
          end
        end
      end
      with_copy_overwrite(src.path, dst, function(final)
        ctrl.refresh(state.buf, vim.fs.basename(final))
        notify("Скопировано: " .. final)
      end)
    end)
    return
  end

  prompt_input("Copy " .. #targets .. " items to dir: ", { default = state.dir .. "/", completion = "dir" }, function(raw)
    local dst_dir = resolve_input_path(state.dir, raw)
    if not dst_dir then return end
    if not fs.exists(dst_dir) then
      local ok_mk, err_mk = fs.mkdir_p(dst_dir)
      if not ok_mk then
        notify("Не удалось создать каталог: " .. tostring(err_mk), vim.log.levels.ERROR)
        return
      end
    end
    if not fs.is_dir(dst_dir) then
      notify("Цель не является каталогом: " .. tostring(dst_dir), vim.log.levels.ERROR)
      return
    end
    local i, copied = 1, 0
    local function step()
      local src = targets[i]
      if not src then
        ctrl.refresh(state.buf)
        notify("Скопировано объектов: " .. copied)
        return
      end
      i = i + 1
      local dst = fs.join(dst_dir, src.name)
      local function do_one()
        if fs.exists(dst) then
          local ok_rm = fs.delete(dst)
          if not ok_rm then notify("Ошибка перезаписи: " .. src.name, vim.log.levels.ERROR); return step() end
        end
        local ok, err = fs.copy(src.path, dst)
        if ok then copied = copied + 1; state.marks[src.path] = nil else notify("Ошибка (" .. src.name .. "): " .. tostring(err), vim.log.levels.ERROR) end
        step()
      end
      if src.path == dst then step(); return end
      if fs.exists(dst) then
        confirm_overwrite(dst, do_one, step)
      else
        do_one()
      end
    end
    step()
  end)
end

local function with_move_overwrite(src, dst, after)
  local function do_move()
    if fs.exists(dst) then
      local ok_rm, err_rm = fs.delete(dst)
      if not ok_rm then
        notify("Ошибка перезаписи: " .. tostring(err_rm), vim.log.levels.ERROR)
        return
      end
    end
    local ok, err = fs.move(src, dst)
    if not ok then
      notify("Ошибка перемещения: " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    after(dst)
  end
  if src == dst then
    notify("Источник и цель совпадают", vim.log.levels.WARN)
    return
  end
  if fs.exists(dst) then
    confirm_overwrite(dst, do_move, function() end)
  else
    do_move()
  end
end

--- R — переименовать/переместить (prompt). Сохраняет старое поведение.
function M.rename(ctrl, state)
  local targets, has_marks = get_targets(ctrl, state)
  if #targets == 0 then return end

  if #targets == 1 and not has_marks then
    local src = targets[1]
    prompt_input("Rename/Move " .. src.name .. " to: ", { default = src.path, completion = "file" }, function(raw)
      local dst = resolve_input_path(state.dir, raw)
      if not dst then return end
      local raw_trimmed = trim(raw)
      local dst_is_dir_target = (raw_trimmed:sub(-1) == "/") or (fs.exists(dst) and fs.is_dir(dst))
      if dst_is_dir_target then
        if not fs.exists(dst) then
          local ok_mk, err_mk = fs.mkdir_p(dst)
          if not ok_mk then
            notify("Не удалось создать каталог: " .. tostring(err_mk), vim.log.levels.ERROR)
            return
          end
        end
        dst = fs.join(dst, src.name)
      else
        local parent = vim.fs.dirname(dst)
        if parent and not fs.exists(parent) then
          local ok_mk, err_mk = fs.mkdir_p(parent)
          if not ok_mk then
            notify("Не удалось создать каталог: " .. tostring(err_mk), vim.log.levels.ERROR)
            return
          end
        end
      end
      with_move_overwrite(src.path, dst, function(final)
        dstate.on_path_moved(state, src.path, final)
        ctrl.refresh(state.buf, vim.fs.basename(final))
        notify("Перемещено: " .. final)
      end)
    end)
    return
  end

  prompt_input("Move " .. #targets .. " items to dir: ", { default = state.dir .. "/", completion = "dir" }, function(raw)
    local dst_dir = resolve_input_path(state.dir, raw)
    if not dst_dir then return end
    if not fs.exists(dst_dir) then
      local ok_mk, err_mk = fs.mkdir_p(dst_dir)
      if not ok_mk then
        notify("Не удалось создать каталог: " .. tostring(err_mk), vim.log.levels.ERROR)
        return
      end
    end
    if not fs.is_dir(dst_dir) then
      notify("Цель не является каталогом: " .. tostring(dst_dir), vim.log.levels.ERROR)
      return
    end
    local i, moved = 1, 0
    local function step()
      local src = targets[i]
      if not src then
        ctrl.refresh(state.buf)
        notify("Перемещено объектов: " .. moved)
        return
      end
      i = i + 1
      local dst = fs.join(dst_dir, src.name)
      local function do_one()
        if fs.exists(dst) then
          local ok_rm = fs.delete(dst)
          if not ok_rm then notify("Ошибка перезаписи: " .. src.name, vim.log.levels.ERROR); return step() end
        end
        local ok, err = fs.move(src.path, dst)
        if ok then moved = moved + 1; dstate.on_path_moved(state, src.path, dst) else notify("Ошибка (" .. src.name .. "): " .. tostring(err), vim.log.levels.ERROR) end
        step()
      end
      if src.path == dst then step(); return end
      if fs.exists(dst) then confirm_overwrite(dst, do_one, step) else do_one() end
    end
    step()
  end)
end

--- M — переместить отмеченные/текущий в каталог (без переименования по умолчанию).
function M.move_targets(ctrl, state)
  local targets, has_marks = get_targets(ctrl, state)
  if #targets == 0 then return end
  local prompt = (#targets == 1 and not has_marks)
    and ("Move " .. targets[1].name .. " to dir: ")
    or ("Move " .. #targets .. " items to dir: ")
  prompt_input(prompt, { default = state.dir .. "/", completion = "dir" }, function(raw)
    local dst_dir = resolve_input_path(state.dir, raw)
    if not dst_dir then return end
    if not fs.exists(dst_dir) then
      local ok_mk, err_mk = fs.mkdir_p(dst_dir)
      if not ok_mk then
        notify("Не удалось создать каталог: " .. tostring(err_mk), vim.log.levels.ERROR)
        return
      end
    end
    if not fs.is_dir(dst_dir) then
      notify("Цель не является каталогом: " .. tostring(dst_dir), vim.log.levels.ERROR)
      return
    end
    local i, moved = 1, 0
    local function step()
      local src = targets[i]
      if not src then
        ctrl.refresh(state.buf)
        notify("Перемещено объектов: " .. moved)
        return
      end
      i = i + 1
      local dst = fs.join(dst_dir, src.name)
      local function do_one()
        if fs.exists(dst) then
          local ok_rm = fs.delete(dst)
          if not ok_rm then notify("Ошибка перезаписи: " .. src.name, vim.log.levels.ERROR); return step() end
        end
        local ok, err = fs.move(src.path, dst)
        if ok then moved = moved + 1; dstate.on_path_moved(state, src.path, dst)
        else notify("Ошибка (" .. src.name .. "): " .. tostring(err), vim.log.levels.ERROR) end
        step()
      end
      if src.path == dst then step(); return end
      if fs.exists(dst) then confirm_overwrite(dst, do_one, step) else do_one() end
    end
    step()
  end)
end

--- Wdired-like rename mode (Emacs-style): keep the Dired buffer exactly the same,
--- but make names editable as plain text. Changes apply automatically on leave.
--- Dired normal keymaps stay intact, so files can be opened immediately after edit.
function M.wdired(ctrl, state)
  local buf = state.buf
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then return end
  if vim.b[buf].dired_wdired then return end

  local line_map = {}
  for idx, entry in ipairs(state.entries or {}) do
    local lnum = state.idx_to_line[idx]
    if lnum then
      local line = vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1] or ""
      local m = state.marks and state.marks[entry.path] or nil
      local f = state.flags and state.flags[entry.path] or nil
      local mchar = " "
      if f == "D" then
        mchar = "D"
      elseif m ~= nil then
        mchar = (type(m) == "string" and #m > 0) and m:sub(1, 1) or "*"
      end
      local prefix = string.format("%s %s  %s  %s  ", mchar, entry.perms, entry.size_str, entry.mtime_str)
      local display_name = (state.search and entry.rel) or entry.name
      local name_part = display_name .. (entry.is_dir and "/" or "")
      local suffix = ""
      if entry.is_link and entry.link_target then
        suffix = " -> " .. entry.link_target
      end
      local name_start = #prefix + 1
      local found = line:find(name_part, 1, true)
      if found then name_start = found end
      local name_end = name_start + #name_part - 1
      line_map[lnum] = {
        entry = entry,
        old_line = line,
        old_name = name_part,
        name_start = name_start,
        name_end = name_end,
        suffix = suffix,
      }
    end
  end

  local aug = vim.api.nvim_create_augroup("DiredWdired" .. buf, { clear = true })
  wdired_sessions[buf] = { map = line_map, dir = state.dir, aug = aug }

  vim.b[buf].dired_wdired = true
  vim.bo[buf].modifiable = true
  vim.bo[buf].readonly = false
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].modified = false

  local function apply_changes()
    if not vim.api.nvim_buf_is_valid(buf) or not vim.b[buf].dired_wdired then return end
    local session = wdired_sessions[buf]
    local map = session and session.map or {}
    local dir = session and session.dir or state.dir
    local changed_name = nil
    for lnum, info in pairs(map) do
      if type(lnum) == "number" and type(info) == "table" then
        local line = vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1]
        local entry = info.entry
        if line and entry then
          local new_name_part = nil
          if info.suffix ~= "" then
            local sfx_start = line:find(info.suffix, info.name_start, true)
            if sfx_start and sfx_start >= info.name_start then
              new_name_part = line:sub(info.name_start, sfx_start - 1)
            end
          else
            new_name_part = line:sub(info.name_start)
          end
          if new_name_part ~= nil and new_name_part ~= info.old_name then
            local clean = trim(new_name_part):gsub("/+$", "")
            local old_clean = trim(info.old_name):gsub("/+$", "")
            if clean ~= "" and old_clean ~= "" and clean ~= old_clean and not clean:find("/", 1, true) then
              local base_dir = vim.fs.dirname(entry.path) or dir
              local dst = fs.join(base_dir, clean)
              if dst ~= entry.path then
                local ok = fs.move(entry.path, dst)
                if ok then
                  dstate.on_path_moved(state, entry.path, dst)
                  changed_name = clean
                end
              end
            end
          end
        end
      end
    end

    vim.b[buf].dired_wdired = nil
    wdired_sessions[buf] = nil
    pcall(vim.keymap.del, "i", "<CR>", { buffer = buf })
    pcall(vim.api.nvim_del_augroup_by_id, aug)
    pcall(ctrl.refresh, buf)
    return changed_name
  end

  vim.api.nvim_create_autocmd("InsertLeave", {
    group = aug,
    buffer = buf,
    callback = function()
      if not vim.b[buf].dired_wdired then return end
      local win = vim.fn.bufwinid(buf)
      local cur = (win ~= -1) and vim.api.nvim_win_get_cursor(win)[1] or nil
      local changed_name = apply_changes()
      vim.schedule(function()
        if not vim.api.nvim_buf_is_valid(buf) then return end
        local st = ctrl.get_state and ctrl.get_state(buf) or state
        local win2 = vim.fn.bufwinid(buf)
        if win2 == -1 or not st then return end
        if changed_name then
          for idx, entry in ipairs(st.entries or {}) do
            if entry.name == changed_name then
              local lnum = st.idx_to_line[idx]
              if lnum then pcall(vim.api.nvim_win_set_cursor, win2, { lnum, 0 }) return end
            end
          end
        end
        if cur then
          local line_count = vim.api.nvim_buf_line_count(buf)
          pcall(vim.api.nvim_win_set_cursor, win2, { math.min(cur, math.max(1, line_count)), 0 })
        end
      end)
    end,
  })

  vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave", "BufHidden" }, {
    group = aug,
    buffer = buf,
    callback = function()
      if vim.b[buf].dired_wdired then
        pcall(apply_changes)
      end
    end,
  })

  -- Enter exits insert mode (and applies). Normal Dired keymaps are NOT touched.
  pcall(vim.keymap.set, "i", "<CR>", "<Esc>", { buffer = buf, silent = true, nowait = true })

  local win = vim.fn.bufwinid(buf)
  if win ~= -1 then
    local cur = vim.api.nvim_win_get_cursor(win)[1]
    local info = line_map[cur]
    if info then
      pcall(vim.api.nvim_win_set_cursor, win, { cur, math.max(0, info.name_end - 1) })
    end
  end
  vim.schedule(function()
    if vim.api.nvim_buf_is_valid(buf) and vim.b[buf].dired_wdired then
      local w = vim.fn.bufwinid(buf)
      if w ~= -1 then
        local cur = vim.api.nvim_win_get_cursor(w)[1]
        local session = wdired_sessions[buf]
        local info = session and session.map and session.map[cur]
        if info then pcall(vim.api.nvim_win_set_cursor, w, { cur, math.max(0, info.name_end - 1) }) end
      end
      pcall(vim.cmd, "startinsert!")
    end
  end)
end

local function delete_targets(ctrl, state, targets)
  if #targets == 0 then
    return
  end
  local names = {}
  for _, entry in ipairs(targets) do
    names[#names + 1] = entry.name .. (entry.is_dir and "/" or "")
  end
  local detail = table.concat(names, ", ")
  if #detail > 180 then detail = detail:sub(1, 177) .. "..." end
  confirm_action("Удалить " .. #targets .. " объект(ов) безвозвратно?", function()
    local deleted = 0
    for _, entry in ipairs(targets) do
      local ok, err = fs.delete(entry.path)
      if ok then
        deleted = deleted + 1
        dstate.on_path_removed(state, entry.path)
      else
        notify("Ошибка удаления (" .. entry.name .. "): " .. tostring(err), vim.log.levels.ERROR)
      end
    end
    ctrl.refresh(state.buf)
    notify("Удалено объектов: " .. deleted)
  end, nil, { title = "Delete", status = detail })
end

function M.delete_now(ctrl, state)
  local targets = get_targets(ctrl, state)
  if #targets == 0 then
    return
  end
  delete_targets(ctrl, state, targets)
end

function M.execute(ctrl, state)
  local targets = marks.get_flagged_entries(state)
  if #targets == 0 then
    notify("Нет файлов с флагом удаления (D)")
    return
  end
  delete_targets(ctrl, state, targets)
end

function M.mkdir(ctrl, state)
  prompt_input("Create directory: ", { completion = "dir" }, function(raw)
    local path = resolve_input_path(state.dir, raw)
    if not path then return end
    local ok, err = fs.mkdir_p(path)
    if not ok then
      notify("Не удалось создать каталог: " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    local name = vim.fs.basename(path)
    ctrl.refresh(state.buf, name)
    notify("Создан каталог: " .. name)
  end)
end

function M.new_file(ctrl, state)
  prompt_input("New (name.ext = file, name/ = dir): ", { completion = "file" }, function(raw)
    local input = trim(raw)
    if input == "" then return end
    local want_dir = input:sub(-1) == "/"
    local cleaned = input:gsub("/+$", "")
    local path = resolve_input_path(state.dir, cleaned)
    if not path or cleaned == "" then return end
    if want_dir then
      local ok, err = fs.mkdir_p(path)
      if not ok then
        notify("Не удалось создать каталог: " .. tostring(err), vim.log.levels.ERROR)
        return
      end
      ctrl.refresh(state.buf, vim.fs.basename(path))
      notify("Создан каталог: " .. vim.fs.basename(path))
      return
    end
    local ok, err = fs.touch(path)
    if not ok then
      notify("Не удалось создать файл: " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    local name = vim.fs.basename(path)
    ctrl.refresh(state.buf, name)
    vim.cmd("edit " .. vim.fn.fnameescape(path))
  end)
end

function M.chmod(ctrl, state)
  local targets = get_targets(ctrl, state)
  if #targets == 0 then return end
  prompt_input("Chmod mode (e.g. 755, +x): ", {}, function(mode_str)
    mode_str = trim(mode_str)
    if mode_str == "" then return end
    local mode = tonumber(mode_str, 8)
    local ok_count = 0
    if mode then
      for _, entry in ipairs(targets) do
        local ok, err = fs.chmod(entry.path, mode)
        if ok then ok_count = ok_count + 1
        else notify("Ошибка chmod (" .. entry.name .. "): " .. tostring(err), vim.log.levels.ERROR) end
      end
    else
      local argv = { "${pkgs.coreutils}/bin/chmod", mode_str }
      for _, entry in ipairs(targets) do argv[#argv + 1] = entry.path end
      local res = vim.system(argv, { text = true }):wait()
      if res.code ~= 0 then
        notify("chmod: " .. trim((res.stderr or "") ~= "" and res.stderr or res.stdout), vim.log.levels.ERROR)
        return
      end
      ok_count = #targets
    end
    ctrl.refresh(state.buf)
    notify("Права обновлены: " .. ok_count)
  end)
end

function M.copy_path(ctrl, state)
  local targets = get_targets(ctrl, state)
  if #targets == 0 then
    return
  end
  local paths = {}
  for _, entry in ipairs(targets) do
    paths[#paths + 1] = entry.path
  end
  clipboard.write_paths(paths, function(ok, err)
    if ok then
      notify("Скопировано путей в clipboard: " .. #paths)
    else
      notify("Clipboard warning: " .. tostring(err), vim.log.levels.WARN)
    end
  end)
end

function M.yank_files(ctrl, state)
  local targets = get_targets(ctrl, state)
  if #targets == 0 then
    return
  end
  local paths = {}
  for _, entry in ipairs(targets) do
    paths[#paths + 1] = entry.path
  end
  clipboard.yank_files(paths, function(ok, err)
    if ok then
      notify("Файлы помещены в clipboard: " .. #paths)
    else
      notify("Clipboard warning: " .. tostring(err), vim.log.levels.WARN)
    end
  end)
end

function M.paste_files(ctrl, state)
  local target_buf = state.buf
  local target_dir = state.dir
  clipboard.read_files(function(paths)
    if not paths or #paths == 0 then
      notify("В clipboard нет путей к файлам")
      return
    end
    local pasted = 0
    for _, src in ipairs(paths) do
      local dst = fs.join(target_dir, vim.fs.basename(src))
      local ok, err = copy_one(src, dst)
      if ok then
        pasted = pasted + 1
      elseif err ~= "пропущено" then
        notify("Ошибка вставки (" .. vim.fs.basename(src) .. "): " .. tostring(err), vim.log.levels.ERROR)
      end
    end
    if vim.api.nvim_buf_is_valid(target_buf) then
      ctrl.refresh(target_buf)
    end
    notify("Вставлено объектов: " .. pasted)
  end)
end

local function archive_kind(name)
  local n = name:lower()
  if n:match("%.tar%.gz$") or n:match("%.tgz$") then
    return "tar.gz"
  elseif n:match("%.tar%.xz$") or n:match("%.txz$") then
    return "tar.xz"
  elseif n:match("%.tar%.bz2$") or n:match("%.tbz2$") then
    return "tar.bz2"
  elseif n:match("%.tar%.zst$") then
    return "tar.zst"
  elseif n:match("%.tar$") then
    return "tar"
  elseif n:match("%.zip$") then
    return "zip"
  elseif n:match("%.7z$") then
    return "7z"
  end
  return nil
end

-- Последовательная очередь: одна операция в работе, одно обновление списка.
local function run_batch(ctrl, state, label, plan, start)
  local dir, marks = state.dir, state.marks
  local index, completed = 0, 0
  local function active()
    return ctrl.get_state(state.buf) == state and state.dir == dir
  end
  local function advance(err)
    local item = plan[index]
    if err then
      notify(label .. ": " .. item.dst .. "\n" .. err, vim.log.levels.ERROR)
    elseif item then
      completed = completed + 1
      if active() and state.marks == marks then
        for _, entry in ipairs(item.sources) do
          if marks[entry.path] ~= nil then
            marks[entry.path] = nil
          end
        end
      end
    end
    index = index + 1
    if not err and plan[index] then
      start(plan[index], dir, advance)
      return
    end
    if active() then
      ctrl.refresh(state.buf, completed > 0 and vim.fs.basename(plan[1].dst) or nil)
    end
    notify(("%s: %d из %d"):format(label, completed, #plan), err and vim.log.levels.WARN or nil)
  end
  advance()
end

-- bsdtar работает только с новым временным результатом рядом с целью.
-- Не сливаем распаковку с существующим деревом и не удаляем старый архив.
local function archive_job(item, dir, done)
  local tmp, err = vim.uv.fs_mkdtemp(fs.join(dir, ".dired-XXXXXX"))
  if not tmp then
    done(err)
    return
  end
  local tar = "${pkgs.libarchive}/bin/bsdtar"
  local cmd, output, cwd
  if item.kind then
    output, cwd = fs.join(tmp, "archive." .. item.kind), dir
    cmd = { tar, "-acf", output, "--" }
    for _, entry in ipairs(item.sources) do
      cmd[#cmd + 1] = "./" .. entry.name
    end
  else
    output, cwd = tmp, tmp
    cmd = { tar, "-xkf", item.sources[1].path, "--no-same-owner", "--no-same-permissions" }
  end
  local function finish(problem)
    if not problem then
      if item.kind then vim.uv.fs_rmdir(tmp) end
      done()
      return
    end
    fs.run_async({ "${pkgs.coreutils}/bin/rm", "-rf", "--", tmp }, {}, function(res)
      local cleanup = fs.failure(res)
      done(problem .. (cleanup and ("\nНе удалось убрать " .. tmp .. ": " .. cleanup) or ""))
    end)
  end
  fs.run_async(cmd, { cwd = cwd }, function(res)
    local problem = fs.failure(res)
    if problem then
      finish(problem)
    else
      fs.move_new(output, item.dst, finish)
    end
  end)
end

function M.archive(ctrl, state)
  local targets = get_targets(ctrl, state)
  if #targets == 0 then return end

  local arch, extr = {}, {}
  for _, entry in ipairs(targets) do
    local kind = archive_kind(entry.name)
    if kind then extr[#extr + 1] = { entry = entry, kind = kind }
    elseif entry.is_dir or entry.type == "file" then arch[#arch + 1] = entry
    end
  end
  if #arch > 0 and #extr > 0 then
    notify("Разделите выбор: архивы и обычные файлы вместе нельзя", vim.log.levels.WARN)
    return
  end

  local function run_plan(label, plan)
    local preview = { label .. ":" }
    for _, item in ipairs(plan) do
      if fs.exists(item.dst) then
        notify("Цель уже существует: " .. item.dst, vim.log.levels.ERROR)
        return
      end
      for _, entry in ipairs(item.sources) do
        preview[#preview + 1] = entry.name .. " → " .. vim.fs.basename(item.dst)
      end
    end
    local function go()
      notify(label .. " в фоне: " .. #targets .. " объект(ов)")
      run_batch(ctrl, state, label, plan, archive_job)
    end
    if #targets > 1 then
      confirm_action(table.concat(preview, "\n"), go)
    else
      go()
    end
  end

  if #extr > 0 then
    local plan = {}
    local label = "Распаковка"
    for _, item in ipairs(extr) do
      local entry = item.entry
      if #targets == 1 then
        prompt_input("Распаковать " .. entry.name .. " в каталог: ", { default = fs.join(state.dir, archive_base(entry.name, item.kind)) }, function(raw)
          local dst = resolve_input_path(state.dir, raw)
          if not dst then return end
          run_plan(label, { { sources = { entry }, dst = dst } })
        end)
        return
      end
      plan[#plan + 1] = { sources = { entry }, dst = entry.path .. ".unpacked" }
    end
    run_plan(label, plan)
    return
  end

  local default = (#targets == 1 and targets[1].name or "archive") .. ".tar.gz"
  prompt_input("Имя архива в текущем каталоге: ", { default = default }, function(name)
    if not name then return end
    name = trim(name)
    if name == "" then return end
    local kind = archive_kind(name)
    if not kind or name:find("/", 1, true) then
      notify("Укажите имя архива без пути: .zip, .7z, .tar, .tar.gz, .tar.xz, .tar.bz2, .tar.zst", vim.log.levels.ERROR)
      return
    end
    run_plan("Архивация", { { sources = targets, dst = fs.join(state.dir, name), kind = kind } })
  end)
end

local function link_targets(ctrl, state, hard)
  local targets = get_targets(ctrl, state)
  if #targets == 0 then return end
  local label = hard and "Жёсткая ссылка" or "Символическая ссылка"
  local many = #targets > 1
  local prompt = many and ": каталог назначения: " or ": имя или каталог: "
  prompt_input(label .. prompt, { default = many and fs.join(state.dir, "") or (targets[1].name .. ".link"), completion = many and "dir" or "file" }, function(raw)
    if not raw then return end
    local dest = resolve_input_path(state.dir, raw)
    local directory = fs.is_dir(dest)
    if (many or raw:sub(-1) == "/") and not directory then
      notify("Целевой каталог не существует: " .. dest, vim.log.levels.ERROR)
      return
    end
    local plan, preview = {}, { label .. ":" }
    for _, src in ipairs(targets) do
      if hard and src.is_dir then
        notify("Жёсткая ссылка на каталог невозможна: " .. src.path, vim.log.levels.ERROR)
        return
      end
      local dst = directory and fs.join(dest, src.name) or dest
      if fs.exists(dst) then
        notify("Цель уже существует: " .. dst, vim.log.levels.ERROR)
        return
      end
      plan[#plan + 1] = { sources = { src }, dst = dst }
      preview[#preview + 1] = src.name .. " → " .. dst
    end
    local function go()
      run_batch(ctrl, state, "Создано ссылок", plan, function(item, _, done)
        fs.link(item.sources[1].path, item.dst, hard, done)
      end)
    end
    if many then confirm_action(table.concat(preview, "\n"), go) else go() end
  end)
end

--- S — символические ссылки на выбранные файлы.
function M.symlink(ctrl, state)
  link_targets(ctrl, state, false)
end

--- h — жёсткие ссылки на выбранные файлы.
function M.hardlink(ctrl, state)
  link_targets(ctrl, state, true)
end

local function shell(ctrl, state, background)
  local targets = get_targets(ctrl, state)
  if #targets == 0 then return end
  prompt_input((background and "&" or "!") .. " ({} = выбранные пути): ", { history = "dired_find_name" }, function(raw)
    if not raw then return end
    -- В тексте команды нет имён файлов: они передаются отдельными argv после $0.
    local script = raw:gsub('"{}"', '{}'):gsub("'{}'", '{}'):gsub('{}', '"$@"')
    if not script:find("$@", 1, true) then
      script = script .. ' "$@"'
    end
    local dir, buf = state.dir, state.buf
    local argv = { "/bin/sh", "-c", script, "dired" }
    local preview = { background and "Выполнить в фоне?" or "Выполнить синхронно?", script, "" }
    for _, entry in ipairs(targets) do
      argv[#argv + 1] = entry.path
      preview[#preview + 1] = "  " .. entry.path
    end
    confirm_action(table.concat(preview, "\n"), function()
      local function finish(res)
        if ctrl.get_state(buf) == state and state.dir == dir then
          ctrl.refresh(buf)
        end
        local failed = res.code ~= 0 or (res.signal or 0) ~= 0
        local status = failed and ("Ошибка (код %s, сигнал %s)"):format(res.code, res.signal or 0) or "Готово"
        local output = vim.trim((res.stderr or "") .. "\n" .. (res.stdout or ""))
        if #output > 4096 then output = output:sub(1, 4096) .. "…" end
        notify(status .. ": " .. raw .. (output ~= "" and "\n" .. output or ""), failed and vim.log.levels.ERROR or nil)
      end
      if background then
        notify("Запущено в фоне: " .. raw)
        fs.run_async(argv, { cwd = dir }, finish)
      else
        finish(fs.run(argv, { cwd = dir }))
      end
    end)
  end)
end

function M.shell_sync(ctrl, state)
  shell(ctrl, state, false)
end

function M.shell_async(ctrl, state)
  shell(ctrl, state, true)
end

--- %R — массовое переименование выбранных файлов по регулярному выражению.
--- Mrr — простая замена текста в именах выбранных файлов (literal, как в Emacs bulk rename feel).
function M.regex_rename(ctrl, state)
  local targets = get_targets(ctrl, state)
  if #targets == 0 then return end
  prompt_input("Что заменить в именах: ", { history = "dired_regex_mark", allow_empty = false }, function(pattern)
    if not pattern or pattern == "" then return end
    prompt_input("На что заменить: ", { history = "dired_replace", allow_empty = true }, function(replacement)
      if replacement == nil then return end

      local plan = {}
      local conflicts = {}
      for _, entry in ipairs(targets) do
        local new_name = entry.name:gsub(vim.pesc(pattern), replacement:gsub("%%", "%%%%"))
        if new_name ~= entry.name then
          if new_name == "" or new_name:find("/", 1, true) then
            notify("Некорректное имя: " .. tostring(new_name), vim.log.levels.ERROR)
            return
          end
          local dst = fs.join(state.dir, new_name)
          if fs.exists(dst) and dst ~= entry.path then
            conflicts[#conflicts + 1] = "  " .. entry.name .. " → " .. new_name .. " (уже существует)"
          end
          plan[#plan + 1] = { entry = entry, dst = dst, new_name = new_name }
        end
      end

      if #plan == 0 then
        notify("Нет имён для переименования", vim.log.levels.WARN)
        return
      end

      local lines = { "Переименовать " .. #plan .. " объект(ов):" }
      for _, item in ipairs(plan) do
        lines[#lines + 1] = "  " .. item.entry.name .. " → " .. item.new_name
      end
      if #conflicts > 0 then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "Конфликты (будет запрошено подтверждение):"
        for _, c in ipairs(conflicts) do lines[#lines + 1] = c end
      end
      confirm_action(table.concat(lines, "\n"), function()
        local moved, i = 0, 1
        local function step()
          local item = plan[i]
          if not item then
            ctrl.refresh(state.buf)
            notify("Переименовано: " .. moved)
            return
          end
          i = i + 1
          local function do_move()
            if fs.exists(item.dst) and item.dst ~= item.entry.path then
              local ok_rm = fs.delete(item.dst)
              if not ok_rm then notify("Ошибка перезаписи: " .. item.new_name, vim.log.levels.ERROR); return step() end
            end
            local ok, err = fs.move(item.entry.path, item.dst)
            if ok then
              moved = moved + 1
              dstate.on_path_moved(state, item.entry.path, item.dst)
            else
              notify("Ошибка (" .. item.entry.name .. "): " .. tostring(err), vim.log.levels.ERROR)
            end
            step()
          end
          if fs.exists(item.dst) and item.dst ~= item.entry.path then
            confirm_overwrite(item.dst, do_move, step)
          else
            do_move()
          end
        end
        step()
      end)
    end)
  end)
end

function M.help()
  local lines = {
    "Dired — горячие клавиши",
    "",
    "Навигация:",
    "  j / k            — вниз / вверх",
    "  Enter / l        — открыть файл или каталог",
    "  h / -            — родительский каталог",
    "  _                — перейти в дочерний каталог",
    "  o / v / t        — открыть в split / vsplit / tab",
    "  g / H / s / q    — обновить / скрытые / сортировка / закрыть",
    "",
    "Marks / удаление:",
    "  m / u / U / T / Space — пометить / снять / снять все / инвертировать / toggle",
    "  d / x / D        — флаг D / выполнить флаги D / удалить сейчас",
    "",
    "Файлы:",
    "  C / M            — копировать / переместить в каталог",
    "  i / I            — Oil-like rename: редактировать имена как текст (автосохранение при выходе)",
    "  a                — создать: name.ext = файл, name/ = каталог",
    "  Mp               — chmod",
    "  Z / S / L        — архив-распаковка / symlink / hardlink",
    "  X / &            — shell sync/async ({} = выбранные пути)",
    "  Mrr              — простая замена текста в именах выбранных файлов",
    "  w / Y / P        — путь в clipboard / yank файлов / paste",
    "",
    "Поиск / замена (M):",
    "  Mf/Mg/MF/Ml      — find name (файлы+каталоги) / grep / find attrs / locate",
    "  Mi/MI/Mn/MN      — isearch имён / regex / next / prev",
    "  A                — regexp по marked files (результат в Dired)",
    "  r / MU           — query-replace по marked files / undo replace",
    "  Mtf/Mte/Mta/Mtr  — фильтры keep/exclude/attr/reapply",
    "  Mtk/MtK          — kill lines / восстановить",
    "  Mca              — очистить search/filters/killed",
    "  ?                — эта справка",
  }
  minibuffer.message("Dired help", table.concat(lines, "\n"), vim.log.levels.INFO)
end

return M
'';
}
