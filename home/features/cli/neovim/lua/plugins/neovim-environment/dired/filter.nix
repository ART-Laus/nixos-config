# neovim_environment/dired/filter.nix — фильтрация, скрытие подкаталогов и kill lines в Dired.
{ ... }:
{
  home.file.".config/nvim/lua/dired/filter.lua".text = ''
-- dired/filter.lua — последовательная фильтрация, скрытие подкаталогов и
-- временное исключение строк из отображения (kill lines) без удаления файлов.

local dstate = require("dired.state")
local ui = require("dired.ui")
local minibuffer = require("minibuffer")

local M = {}

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "Dired" })
end

local function compile_regex(pattern, case_sensitive)
  local prefix = case_sensitive and "\\C" or "\\c"
  local ok, rx = pcall(vim.regex, prefix .. pattern)
  if not ok or not rx then
    return nil, "некорректное регулярное выражение: " .. tostring(rx)
  end
  return rx, nil
end

local function parse_size(raw)
  if not raw then
    return nil
  end
  local num, unit = raw:lower():match("^(%d+%.?%d*)([bkmgt]?)$")
  if not num then
    return nil
  end
  local val = tonumber(num)
  local mult = {
    [""] = 1,
    b = 1,
    k = 1024,
    m = 1024 * 1024,
    g = 1024 * 1024 * 1024,
    t = 1024 * 1024 * 1024 * 1024,
  }
  return math.floor(val * (mult[unit] or 1))
end

local function matches_one(state, f, entry)
  if f.kind == "regex" then
    local target = f.full_path and (entry.rel or entry.path) or entry.name
    local hit = f.rx:match_str(target) ~= nil
    return f.exclude and (not hit) or hit
  elseif f.kind == "ext" then
    local name = entry.name:lower()
    local ext = f.value:lower():gsub("^%.", "")
    local hit = (not entry.is_dir) and (name:sub(-(#ext + 1)) == "." .. ext)
    return f.exclude and (not hit) or hit
  elseif f.kind == "type" then
    local t = f.value
    local hit = false
    if t == "f" or t == "file" then
      hit = not entry.is_dir and not entry.is_link
    elseif t == "d" or t == "dir" or t == "directory" then
      hit = entry.is_dir
    elseif t == "l" or t == "link" or t == "symlink" then
      hit = entry.is_link
    elseif t == "x" or t == "exec" or t == "executable" then
      hit = entry.is_exec
    elseif t == "hidden" or t == "dot" then
      hit = entry.hidden
    end
    return f.exclude and (not hit) or hit
  elseif f.kind == "size" then
    local sz = entry.size or 0
    local hit = false
    if f.op == ">" then
      hit = sz > f.value
    elseif f.op == ">=" then
      hit = sz >= f.value
    elseif f.op == "<" then
      hit = sz < f.value
    elseif f.op == "<=" then
      hit = sz <= f.value
    else
      hit = sz == f.value
    end
    return f.exclude and (not hit) or hit
  elseif f.kind == "mtime" then
    local now = os.time()
    local cutoff = now - (f.value * 86400)
    local mt = entry.mtime or 0
    -- "<Nd" => новее N дней; ">Nd" => старше N дней
    local hit = (f.op == "<" or f.op == "<=") and (mt >= cutoff) or (mt <= cutoff)
    return f.exclude and (not hit) or hit
  elseif f.kind == "perm" then
    local hit = (entry.perms or ""):find(f.value, 1, true) ~= nil
    return f.exclude and (not hit) or hit
  end
  return true
end

function M.matches_all(state, entry)
  for _, f in ipairs(state.filters or {}) do
    if not matches_one(state, f, entry) then
      return false
    end
  end
  return true
end

function M.describe(f)
  local prefix = f.exclude and "!" or ""
  return prefix .. (f.label or f.kind)
end

local function apply_filter(ctrl, state, f)
  state.filters = state.filters or {}
  state.filters[#state.filters + 1] = f
  state.last_filter = f
  dstate.rebuild(state)
  ui.render(state)
  notify(string.format("Фильтр добавлен: %s (%d/%d)", M.describe(f), #(state.entries or {}), #(state.search and state.search.results or state.raw_entries or {})))
end

--- Фильтр по регулярному выражению (оставить совпадающие или исключить).
function M.by_regex(ctrl, state, exclude, preset)
  local function run(raw)
    local case_sensitive = raw:match("%u") ~= nil
    local full_path = false
    local pat = raw
    if pat:sub(1, 5) == "path:" then
      full_path = true
      pat = pat:sub(6)
    end
    if pat:match("^/.+/[ic]+$") then
      local body, flags = pat:match("^/(.+)/([ic]+)$")
      pat = body
      case_sensitive = flags:find("c", 1, true) ~= nil
    end
    local rx, err = compile_regex(pat, case_sensitive)
    if not rx then
      notify(err, vim.log.levels.ERROR)
      return
    end
    apply_filter(ctrl, state, {
      kind = "regex",
      exclude = exclude == true,
      full_path = full_path,
      rx = rx,
      raw = raw,
      label = "/" .. raw .. "/",
    })
  end

  if preset then
    run(preset)
    return
  end

  local title = exclude and "Filter exclude (regex)" or "Filter keep (regex)"
  minibuffer.prompt({
    title = title,
    category = "dired_filter",
    hint = "Vim regex (smart-case; path: для относительного пути; <M-h> история)",
    on_submit = function(val)
      state.last_op = {
        label = title .. ": " .. val,
        run = function()
          M.by_regex(ctrl, state, exclude, val)
        end,
      }
      run(val)
    end,
  })
end

--- Универсальный фильтр по атрибутам:
---   ext:lua, type:dir|file|link|exec|hidden, size:>10k, size:<1m,
---   mtime:<7d (новее 7 дней), mtime:>30d (старше 30 дней), perm:rwx, !expr
function M.by_attr(ctrl, state, preset)
  local function run(raw)
    local s = vim.trim(raw)
    local exclude = false
    if s:sub(1, 1) == "!" then
      exclude = true
      s = vim.trim(s:sub(2))
    end
    local key, val = s:match("^([%a]+):(.+)$")
    if not key or not val then
      notify("Формат: ext:lua | type:file|dir|link|exec|hidden | size:>10k | mtime:<7d | perm:rwx (! для исключения)", vim.log.levels.WARN)
      return
    end
    key = key:lower()
    val = vim.trim(val)

    if key == "ext" then
      apply_filter(ctrl, state, {
        kind = "ext",
        exclude = exclude,
        value = val,
        label = "ext:" .. val,
      })
    elseif key == "type" then
      apply_filter(ctrl, state, {
        kind = "type",
        exclude = exclude,
        value = val:lower(),
        label = "type:" .. val:lower(),
      })
    elseif key == "size" then
      local op, num = val:match("^([<>]=?|=?)(.+)$")
      local bytes = parse_size(num)
      if not bytes then
        notify("Некорректный размер: " .. val .. " (пример: >10k, <2m)", vim.log.levels.ERROR)
        return
      end
      apply_filter(ctrl, state, {
        kind = "size",
        exclude = exclude,
        op = op == "" and ">" or op,
        value = bytes,
        label = "size:" .. (op == "" and ">" or op) .. num,
      })
    elseif key == "mtime" then
      local op, days = val:match("^([<>]=?)(%d+)d?$")
      if not op or not days then
        notify("Некорректное время: " .. val .. " (пример: <7d, >30d)", vim.log.levels.ERROR)
        return
      end
      apply_filter(ctrl, state, {
        kind = "mtime",
        exclude = exclude,
        op = op,
        value = tonumber(days),
        label = "mtime:" .. op .. days .. "d",
      })
    elseif key == "perm" then
      apply_filter(ctrl, state, {
        kind = "perm",
        exclude = exclude,
        value = val,
        label = "perm:" .. val,
      })
    else
      notify("Неизвестный атрибут фильтра: " .. key, vim.log.levels.ERROR)
    end
  end

  if preset then
    run(preset)
    return
  end

  minibuffer.prompt({
    title = "Filter attribute",
    category = "dired_filter",
    hint = "ext:lua | type:dir|file|link|exec|hidden | size:>10k | mtime:<7d | perm:rwx | !expr",
    on_submit = function(val)
      state.last_op = {
        label = "Filter attr: " .. val,
        run = function()
          M.by_attr(ctrl, state, val)
        end,
      }
      run(val)
    end,
  })
end

--- Повторно применить последний фильтр.
function M.reapply_last(ctrl, state)
  if state.last_filter then
    apply_filter(ctrl, state, state.last_filter)
    return
  end
  local last = minibuffer.history.last("dired_filter")
  if last then
    if last:match("^!?[%a]+:") then
      M.by_attr(ctrl, state, last)
    else
      M.by_regex(ctrl, state, false, last)
    end
    return
  end
  notify("Нет предыдущего фильтра")
end

--- Сбросить стек фильтров (не трогает marks, flags и результаты поиска).
function M.clear(ctrl, state)
  state.filters = {}
  dstate.rebuild(state)
  ui.render(state)
  notify("Фильтры сброшены")
end

--- Временно скрыть текущую или отмеченные строки из отображения (kill lines).
--- Файлы на диске не удаляются; маркировка сохраняется.
function M.kill_lines(ctrl, state)
  local marks = require("dired.marks")
  local targets = marks.get_targets(ctrl, state)
  if #targets == 0 then
    return
  end
  state.killed = state.killed or {}
  for _, entry in ipairs(targets) do
    state.killed[entry.path] = true
  end
  dstate.rebuild(state)
  ui.render(state)
  notify("Скрыто строк из отображения: " .. #targets .. " (восстановить: M C или g)")
end

--- Восстановить все временно скрытые строки (kill lines).
function M.restore_killed(ctrl, state)
  state.killed = {}
  dstate.rebuild(state)
  ui.render(state)
  notify("Скрытые строки восстановлены")
end

--- Переключить скрытие текущего подкаталога ($).
--- Не снимает маркировку объектов внутри него.
function M.toggle_subdir(ctrl, state)
  local entry = ctrl.current_entry(state)
  if not entry then
    return
  end
  local sd = entry.is_dir and (entry.rel or entry.name) or dstate.entry_subdir(state, entry)
  if not sd or sd == "" then
    notify("Нет подкаталога для скрытия")
    return
  end
  state.hidden_subdirs = state.hidden_subdirs or {}
  if state.hidden_subdirs[sd] then
    state.hidden_subdirs[sd] = nil
    notify("Показан подкаталог: " .. sd)
  else
    state.hidden_subdirs[sd] = true
    notify("Скрыт подкаталог: " .. sd)
  end
  dstate.rebuild(state)
  ui.render(state)
end

--- Скрыть или восстановить все подкаталоги (M-$).
function M.toggle_all_subdirs(ctrl, state)
  state.hidden_subdirs = state.hidden_subdirs or {}
  if next(state.hidden_subdirs) ~= nil then
    state.hidden_subdirs = {}
    dstate.rebuild(state)
    ui.render(state)
    notify("Все подкаталоги показаны")
    return
  end
  local source = (state.search and state.search.results) or state.raw_entries or {}
  local count = 0
  for _, entry in ipairs(source) do
    local sd = dstate.entry_subdir(state, entry)
    if sd ~= "" and not state.hidden_subdirs[sd] then
      state.hidden_subdirs[sd] = true
      count = count + 1
    end
  end
  if count == 0 then
    notify("В текущем списке нет вложенных подкаталогов")
    return
  end
  dstate.rebuild(state)
  ui.render(state)
  notify("Скрыто подкаталогов: " .. count)
end

return M
'';
}
