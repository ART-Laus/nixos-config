# neovim_environment/dired/search.nix — поисковая подсистема, isearch, locate и замена для Dired.
{ ... }:
{
  home.file.".config/nvim/lua/dired/search.lua".text = ''
-- dired/search.lua — вся логика поиска принадлежит Dired:
--   find-name-dired, find-grep-dired, find-dired, locate,
--   dired-isearch-filenames(-regexp), A (find-regexp), Q (find-regexp-and-replace).
-- Minibuffer используется только как интерфейс ввода/подтверждения/истории.
-- Результаты отображаются непосредственно в уже открытом окне Dired.

local fs = require("dired.fs")
local ui = require("dired.ui")
local dstate = require("dired.state")
local minibuffer = require("minibuffer")

local M = {}

local MAX_RESULTS = 2000
local MAX_MATCHES_PER_FILE = 8
local DEFAULT_EXCLUDES = { ".git", "node_modules", ".cache" }

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "Dired" })
end

local function split_args(str)
  local args = {}
  local i = 1
  local n = #str
  while i <= n do
    while i <= n and str:sub(i, i):match("%s") do
      i = i + 1
    end
    if i > n then
      break
    end
    local buf = {}
    local quote = nil
    while i <= n do
      local ch = str:sub(i, i)
      if quote then
        if ch == quote then
          quote = nil
        elseif ch == "\\" and quote == '"' and i < n then
          i = i + 1
          buf[#buf + 1] = str:sub(i, i)
        else
          buf[#buf + 1] = ch
        end
      else
        if ch == "'" or ch == '"' then
          quote = ch
        elseif ch == "\\" and i < n then
          i = i + 1
          buf[#buf + 1] = str:sub(i, i)
        elseif ch:match("%s") then
          break
        else
          buf[#buf + 1] = ch
        end
      end
      i = i + 1
    end
    args[#args + 1] = table.concat(buf)
  end
  return args
end

local function parse_search_opts(raw, defaults)
  defaults = defaults or {}
  local opts = {
    query = "",
    dir = defaults.dir,
    mode = defaults.mode or "substr", -- substr | exact | glob | regex
    ext = nil,
    type = defaults.type, -- f | d | l | nil
    hidden = defaults.hidden,
    case_sensitive = defaults.case_sensitive,
    recursive = defaults.recursive ~= false,
    excludes = vim.deepcopy(DEFAULT_EXCLUDES),
    all_words = false,
    file_types = {},
  }
  local parts = {}
  for _, tok in ipairs(split_args(raw or "")) do
    local k, v = tok:match("^([%w_]+):(.*)$")
    if k == "dir" and v ~= "" then
      if v == "~" or v:sub(1, 2) == "~/" then
        opts.dir = vim.fn.expand(v)
      elseif v:sub(1, 1) == "/" then
        opts.dir = v
      elseif defaults.dir then
        opts.dir = fs.join(defaults.dir, v)
      end
    elseif k == "ext" and v ~= "" then
      opts.ext = v:gsub("^%.", "")
    elseif k == "type" and v ~= "" then
      opts.type = v:lower()
    elseif k == "excl" and v ~= "" then
      opts.excludes[#opts.excludes + 1] = v
    elseif k == "t" and v ~= "" then
      opts.file_types[#opts.file_types + 1] = v
    elseif tok == "re:" or tok == "mode:regex" then
      opts.mode = "regex"
    elseif k == "mode" and v ~= "" then
      opts.mode = v:lower()
    elseif tok == "hidden:1" or tok == "hidden:true" or tok == "hidden:yes" then
      opts.hidden = true
    elseif tok == "hidden:0" or tok == "hidden:false" or tok == "hidden:no" then
      opts.hidden = false
    elseif tok == "case:1" or tok == "case:true" or tok == "case:yes" then
      opts.case_sensitive = true
    elseif tok == "case:0" or tok == "case:false" or tok == "case:no" then
      opts.case_sensitive = false
    elseif tok == "rec:0" or tok == "rec:false" or tok == "rec:no" then
      opts.recursive = false
    elseif tok == "all:1" or tok == "all:true" then
      opts.all_words = true
    elseif k == "glob" and v ~= "" then
      opts.mode = "glob"
      parts[#parts + 1] = v
    elseif k == "re" and v ~= "" then
      opts.mode = "regex"
      parts[#parts + 1] = v
    elseif k == "exact" and v ~= "" then
      opts.mode = "exact"
      parts[#parts + 1] = v
    else
      parts[#parts + 1] = tok
    end
  end
  opts.query = table.concat(parts, " ")
  return opts
end

local function glob_to_lua_pattern(glob)
  local pat = glob:gsub("([%^%$%(%)%%%.%[%]%+%-])", "%%%1")
  pat = pat:gsub("%*", ".*")
  pat = pat:gsub("%?", ".")
  return "^" .. pat .. "$"
end

local function make_name_matcher(opts)
  local q = opts.query
  local cs = opts.case_sensitive
  if cs == nil then
    cs = q:match("%u") ~= nil
  end
  if q == "" then
    return function() return true end
  end
  if opts.mode == "exact" then
    local target = cs and q or q:lower()
    return function(name)
      return (cs and name or name:lower()) == target
    end
  elseif opts.mode == "glob" then
    local pat = glob_to_lua_pattern(cs and q or q:lower())
    return function(name)
      return (cs and name or name:lower()):match(pat) ~= nil
    end
  elseif opts.mode == "regex" then
    local ok, rx = pcall(vim.regex, (cs and "\\C" or "\\c") .. q)
    if not ok or not rx then
      return nil, "некорректное регулярное выражение: " .. tostring(rx)
    end
    return function(name)
      return rx:match_str(name) ~= nil
    end
  else
    local needle = cs and q or q:lower()
    return function(name)
      return (cs and name or name:lower()):find(needle, 1, true) ~= nil
    end
  end
end

local function stream_lines(cmd, opts, state, token, on_line, on_done)
  local partial = ""
  local stderr = {}
  local stopped = false
  local job

  local function finish_line(raw)
    local line = raw:gsub("\r$", "")
    if line ~= "" then
      if on_line(line) == false then
        stopped = true
      end
    end
  end

  local ok_sys, err = pcall(function()
    job = vim.system(cmd, {
      cwd = opts.cwd,
      text = true,
      stdout = function(_, data)
        if not data or stopped then
          return
        end
        partial = partial .. data
        local s = 1
        while not stopped do
          local nl = partial:find("\n", s, true)
          if not nl then
            break
          end
          finish_line(partial:sub(s, nl - 1))
          s = nl + 1
        end
        partial = partial:sub(s)
        if stopped and job then
          vim.schedule(function()
            pcall(job.kill, job, 15)
          end)
        end
      end,
      stderr = function(_, data)
        if data and #stderr < 20 then
          stderr[#stderr + 1] = data
        end
      end,
    }, function(res)
      vim.schedule(function()
        if state.op_token ~= token then
          return
        end
        state.active_op = nil
        if not stopped and partial ~= "" then
          finish_line(partial)
          partial = ""
        end
        on_done(res, stopped, table.concat(stderr, ""))
      end)
    end)
  end)

  if not ok_sys then
    on_done({ code = -1 }, false, tostring(err))
    return
  end

  state.active_op = {
    job = job,
    token = token,
    cancel = function()
      stopped = true
      if job then
        pcall(job.kill, job, 15)
      end
    end,
  }
end

local function render_if_visible(state)
  dstate.rebuild(state)
  ui.render(state)
end

--- Очистить результаты поиска и вернуться к обычному отображению каталога.
--- Не сбрасывает marks и flags.
function M.clear_search(ctrl, state)
  dstate.cancel_op(state)
  state.search = nil
  dstate.rebuild(state)
  ui.render(state)
  notify("Результаты поиска очищены")
end

--- 5.1. Поиск по имени файла (find-name-dired).
function M.find_name(ctrl, state, opts)
  opts = opts or {}
  local function execute(raw)
    local o = parse_search_opts(raw, {
      dir = state.dir,
      mode = opts.mode or "substr",
      hidden = state.show_hidden,
      recursive = true,
    })
    local matcher, merr = make_name_matcher(o)
    if not matcher then
      notify(merr, vim.log.levels.ERROR)
      return
    end
    local root = fs.normalize(o.dir or state.dir)
    if not fs.is_dir(root) then
      notify("Каталог не существует: " .. root, vim.log.levels.ERROR)
      return
    end

    dstate.cancel_op(state)
    local token = state.op_token
    state.search = {
      mode = "find-name",
      query = raw,
      root = root,
      running = true,
      results = {},
      matches_by_path = nil,
      total_matches = 0,
      note = nil,
    }
    render_if_visible(state)

    local want_dirs = (o.type == "d" or o.type == "dir" or o.type == "directory")
    local want_files = (o.type == "f" or o.type == "file")
    local want_links = (o.type == "l" or o.type == "link" or o.type == "symlink")
    -- find-name должен находить и каталоги, и файлы, поэтому используем find.
    -- (rg --files не возвращает каталоги.)
    local cmd = { "find", "." }
    for _, ex in ipairs(o.excludes) do
      cmd[#cmd + 1] = "-name"
      cmd[#cmd + 1] = ex
      cmd[#cmd + 1] = "-prune"
      cmd[#cmd + 1] = "-o"
    end
    if not o.hidden then
      cmd[#cmd + 1] = "-name"
      cmd[#cmd + 1] = ".*"
      cmd[#cmd + 1] = "!"
      cmd[#cmd + 1] = "-name"
      cmd[#cmd + 1] = "."
      cmd[#cmd + 1] = "-prune"
      cmd[#cmd + 1] = "-o"
    end
    if not o.recursive then
      cmd[#cmd + 1] = "-maxdepth"
      cmd[#cmd + 1] = "1"
    end
    if want_dirs then
      cmd[#cmd + 1] = "-type"
      cmd[#cmd + 1] = "d"
    elseif want_files then
      cmd[#cmd + 1] = "-type"
      cmd[#cmd + 1] = "f"
    elseif want_links then
      cmd[#cmd + 1] = "-type"
      cmd[#cmd + 1] = "l"
    end
    if o.ext then
      cmd[#cmd + 1] = "-name"
      cmd[#cmd + 1] = "*." .. o.ext
    end
    cmd[#cmd + 1] = "-print"

    local results = {}
    local seen = {}
    local last_render = 0
    local uv = vim.uv or vim.loop

    stream_lines(cmd, { cwd = root }, state, token, function(line)
      local rel = line:gsub("^%./", "")
      if rel == "" or rel == "." then
        return true
      end
      local full = fs.join(root, rel)
      if seen[full] then
        return true
      end
      local name = vim.fs.basename(full)
      if not matcher(name) then
        return true
      end
      if o.ext and (name:lower():sub(-(#o.ext + 1)) ~= "." .. o.ext:lower()) then
        return true
      end
      seen[full] = true
      local entry = dstate.stat_entry(full, root)
      if want_dirs and not entry.is_dir then
        return true
      end
      if want_files and (entry.is_dir or entry.is_link) then
        return true
      end
      if want_links and not entry.is_link then
        return true
      end
      results[#results + 1] = entry
      if #results >= MAX_RESULTS then
        state.search.note = "limit:" .. MAX_RESULTS
        return false
      end
      local now = uv.now()
      if now - last_render >= 80 then
        last_render = now
        state.search.results = results
        vim.schedule(function()
          if state.op_token == token and state.search then
            render_if_visible(state)
          end
        end)
      end
      return true
    end, function(res, _, stderr)
      if not state.search then
        return
      end
      state.search.results = results
      state.search.running = false
      if #results == 0 and res and res.code ~= 0 and stderr ~= "" then
        state.search.note = vim.trim(stderr):sub(1, 120)
      end
      render_if_visible(state)
      notify(string.format("Find name: %d объектов%s", #results, state.search.note and (" (" .. state.search.note .. ")") or ""))
    end)
  end

  if opts.query then
    execute(opts.query)
    return
  end

  minibuffer.prompt({
    title = "Find Name (Dired)",
    category = "dired_find_name",
    hint = "подстрока | glob:*.lua | re:... | exact:... | ext:nix | type:d|f|l | hidden:1 | case:1 | dir:.. | excl:build",
    default = opts.default or "",
    on_submit = function(val)
      state.last_op = {
        label = "Find name: " .. val,
        run = function()
          M.find_name(ctrl, state, { query = val })
        end,
      }
      execute(val)
    end,
  })
end

--- 5.2. Поиск по содержимому файлов (find-grep-dired) через ripgrep.
function M.find_grep(ctrl, state, opts)
  opts = opts or {}
  local function execute(raw)
    if vim.fn.executable("rg") ~= 1 then
      notify("ripgrep (rg) не найден в PATH", vim.log.levels.ERROR)
      return
    end
    local o = parse_search_opts(raw, {
      dir = state.dir,
      mode = opts.mode or "regex",
      hidden = state.show_hidden,
      recursive = true,
    })
    if o.query == "" then
      notify("Пустой поисковый запрос", vim.log.levels.WARN)
      return
    end
    local root = fs.normalize(o.dir or state.dir)
    if not fs.is_dir(root) then
      notify("Каталог не существует: " .. root, vim.log.levels.ERROR)
      return
    end

    dstate.cancel_op(state)
    local token = state.op_token
    state.search = {
      mode = opts.label or "grep",
      query = raw,
      root = root,
      running = true,
      results = {},
      matches_by_path = {},
      total_matches = 0,
      note = nil,
    }
    render_if_visible(state)

    local cmd = {
      "rg",
      "--vimgrep",
      "--no-messages",
      "--color=never",
      "--max-columns=240",
      "--max-count=30",
    }
    if o.mode == "exact" then
      cmd[#cmd + 1] = "--fixed-strings"
    end
    if o.case_sensitive == true then
      cmd[#cmd + 1] = "--case-sensitive"
    elseif o.case_sensitive == false then
      cmd[#cmd + 1] = "--ignore-case"
    else
      cmd[#cmd + 1] = "--smart-case"
    end
    if o.hidden then
      cmd[#cmd + 1] = "--hidden"
    end
    if not o.recursive then
      cmd[#cmd + 1] = "--max-depth"
      cmd[#cmd + 1] = "1"
    end
    for _, ex in ipairs(o.excludes) do
      cmd[#cmd + 1] = "--glob"
      cmd[#cmd + 1] = "!" .. ex
      cmd[#cmd + 1] = "--glob"
      cmd[#cmd + 1] = "!" .. ex .. "/**"
    end
    if o.ext then
      cmd[#cmd + 1] = "--glob"
      cmd[#cmd + 1] = "*." .. o.ext
    end
    for _, ft in ipairs(o.file_types) do
      cmd[#cmd + 1] = "--type"
      cmd[#cmd + 1] = ft
    end
    if o.all_words then
      local words = split_args(o.query)
      local escaped = {}
      for _, w in ipairs(words) do
        escaped[#escaped + 1] = "(?=.*" .. w .. ")"
      end
      cmd[#cmd + 1] = "--pcre2"
      cmd[#cmd + 1] = "-e"
      cmd[#cmd + 1] = table.concat(escaped, "")
    else
      cmd[#cmd + 1] = "-e"
      cmd[#cmd + 1] = o.query
    end
    if opts.paths and #opts.paths > 0 then
      for _, p in ipairs(opts.paths) do
        cmd[#cmd + 1] = p
      end
    else
      cmd[#cmd + 1] = "."
    end

    local results = {}
    local seen = {}
    local matches_by_path = {}
    local total_matches = 0
    local last_render = 0
    local uv = vim.uv or vim.loop

    stream_lines(cmd, { cwd = root }, state, token, function(line)
      local file, lnum, col, text = line:match("^([^:]+):(%d+):(%d+):(.*)$")
      if not file then
        return true
      end
      local full = file:sub(1, 1) == "/" and fs.normalize(file) or fs.join(root, file:gsub("^%./", ""))
      total_matches = total_matches + 1
      local list = matches_by_path[full]
      if not list then
        list = {}
        matches_by_path[full] = list
      end
      if #list < MAX_MATCHES_PER_FILE then
        list[#list + 1] = {
          path = full,
          lnum = tonumber(lnum) or 1,
          col = tonumber(col) or 1,
          text = vim.trim(text),
        }
      end
      if not seen[full] then
        seen[full] = true
        results[#results + 1] = dstate.stat_entry(full, root)
        if #results >= MAX_RESULTS then
          state.search.note = "limit:" .. MAX_RESULTS
          return false
        end
      end
      local now = uv.now()
      if now - last_render >= 80 then
        last_render = now
        state.search.results = results
        state.search.matches_by_path = matches_by_path
        state.search.total_matches = total_matches
        vim.schedule(function()
          if state.op_token == token and state.search then
            render_if_visible(state)
          end
        end)
      end
      return true
    end, function(res, _, stderr)
      if not state.search then
        return
      end
      state.search.results = results
      state.search.matches_by_path = matches_by_path
      state.search.total_matches = total_matches
      state.search.running = false
      if res and res.code == 2 and stderr ~= "" then
        state.search.note = vim.trim(stderr):sub(1, 160)
        notify("Ошибка grep: " .. state.search.note, vim.log.levels.ERROR)
      else
        notify(string.format("Grep: %d файлов, %d совпадений", #results, total_matches))
      end
      render_if_visible(state)
    end)
  end

  if opts.query then
    execute(opts.query)
    return
  end

  minibuffer.prompt({
    title = opts.title or "Find Grep (Dired)",
    category = "dired_find_grep",
    hint = "regex | exact:текст | all:1 слово1 слово2 | t:lua | ext:nix | case:1 | excl:dist | dir:..",
    default = opts.default or "",
    on_submit = function(val)
      state.last_op = {
        label = (opts.title or "Grep") .. ": " .. val,
        run = function()
          M.find_grep(ctrl, state, vim.tbl_extend("force", opts, { query = val }))
        end,
      }
      execute(val)
    end,
  })
end

--- 5.3. Универсальный поиск по файловой системе (find-dired).
function M.find_fs(ctrl, state, opts)
  opts = opts or {}
  local function execute(raw)
    if vim.fn.executable("find") ~= 1 then
      notify("Утилита find не найдена", vim.log.levels.ERROR)
      return
    end
    local args = split_args(raw)
    if #args == 0 then
      notify("Укажите аргументы find (например: -type f -size +1M -mtime -7)", vim.log.levels.WARN)
      return
    end
    local root = state.dir
    local cmd = { "find", "." }
    for _, a in ipairs(args) do
      cmd[#cmd + 1] = a
    end
    cmd[#cmd + 1] = "-print"

    dstate.cancel_op(state)
    local token = state.op_token
    state.search = {
      mode = "find",
      query = raw,
      root = root,
      running = true,
      results = {},
      matches_by_path = nil,
      total_matches = 0,
      note = nil,
    }
    render_if_visible(state)

    local results = {}
    local seen = {}
    stream_lines(cmd, { cwd = root }, state, token, function(line)
      local rel = line:gsub("^%./", "")
      if rel == "" or rel == "." then
        return true
      end
      local full = fs.join(root, rel)
      if seen[full] then
        return true
      end
      seen[full] = true
      results[#results + 1] = dstate.stat_entry(full, root)
      if #results >= MAX_RESULTS then
        state.search.note = "limit:" .. MAX_RESULTS
        return false
      end
      return true
    end, function(res, _, stderr)
      if not state.search then
        return
      end
      state.search.results = results
      state.search.running = false
      if #results == 0 and res and res.code ~= 0 and stderr ~= "" then
        state.search.note = vim.trim(stderr):sub(1, 160)
      end
      render_if_visible(state)
      notify(string.format("Find: %d объектов", #results))
    end)
  end

  if opts.query then
    execute(opts.query)
    return
  end

  minibuffer.prompt({
    title = "Find (find-dired)",
    category = "dired_find_name",
    hint = "Аргументы find: -name '*.nix' -type f -size +10k -mtime -7 -perm /111",
    default = opts.default or "",
    on_submit = function(val)
      state.last_op = {
        label = "Find: " .. val,
        run = function()
          M.find_fs(ctrl, state, { query = val })
        end,
      }
      execute(val)
    end,
  })
end

--- 5.4. Locate (locate / locate-with-filter).
function M.locate(ctrl, state, opts)
  opts = opts or {}
  local bin = nil
  if vim.fn.executable("plocate") == 1 then
    bin = "plocate"
  elseif vim.fn.executable("locate") == 1 then
    bin = "locate"
  end
  if not bin then
    minibuffer.message("Locate", "Системная утилита locate / plocate не установлена", vim.log.levels.WARN)
    return
  end

  local function execute(raw)
    local pattern, filter_pat = raw:match("^(.-)%s+|%s+(.+)$")
    if not pattern then
      pattern = raw
    end
    pattern = vim.trim(pattern)
    if pattern == "" then
      notify("Пустой запрос locate", vim.log.levels.WARN)
      return
    end
    local rx = nil
    if filter_pat and filter_pat ~= "" then
      local ok_rx, compiled = pcall(vim.regex, filter_pat)
      if not ok_rx then
        notify("Некорректный фильтр regex: " .. tostring(compiled), vim.log.levels.ERROR)
        return
      end
      rx = compiled
    end

    dstate.cancel_op(state)
    local token = state.op_token
    state.search = {
      mode = "locate",
      query = raw,
      root = "/",
      running = true,
      results = {},
      matches_by_path = nil,
      total_matches = 0,
      note = bin,
    }
    render_if_visible(state)

    local results = {}
    stream_lines({ bin, "-i", "--limit", tostring(MAX_RESULTS), "--", pattern }, {}, state, token, function(line)
      if rx and rx:match_str(line) == nil then
        return true
      end
      results[#results + 1] = dstate.stat_entry(line, "/")
      if #results >= MAX_RESULTS then
        state.search.note = "limit:" .. MAX_RESULTS
        return false
      end
      return true
    end, function(res, _, stderr)
      if not state.search then
        return
      end
      state.search.results = results
      state.search.running = false
      if #results == 0 and res and res.code ~= 0 and stderr ~= "" then
        state.search.note = vim.trim(stderr):sub(1, 160)
      end
      render_if_visible(state)
      notify(string.format("Locate: %d объектов", #results))
    end)
  end

  if opts.query then
    execute(opts.query)
    return
  end

  minibuffer.prompt({
    title = "Locate",
    category = "dired_locate",
    hint = "имя или: имя | regex-фильтр (<M-h> история)",
    default = opts.default or "",
    on_submit = function(val)
      state.last_op = {
        label = "Locate: " .. val,
        run = function()
          M.locate(ctrl, state, { query = val })
        end,
      }
      execute(val)
    end,
  })
end

--- 6. Инкрементальный поиск по именам в текущем списке Dired.
local function isearch_entry_name(entry)
  return entry.name or vim.fs.basename(entry.path or "") or ""
end

local function find_isearch_matches(state, query, regex, case_sensitive)
  local matches = {}
  if not query or query == "" then
    return matches
  end
  local rx = nil
  if regex then
    local ok, compiled = pcall(vim.regex, (case_sensitive and "\\C" or "\\c") .. query)
    if not ok then
      return nil, "некорректный regex"
    end
    rx = compiled
  end
  local needle = case_sensitive and query or query:lower()
  -- Поиск идёт по raw entries (а не только по отображаемым), чтобы совпадение
  -- можно было найти даже если запись скрыта фильтром/killed/hidden_subdir.
  for _, entry in ipairs(state.raw_entries or {}) do
    local name = isearch_entry_name(entry)
    local hit = false
    if rx then
      hit = rx:match_str(name) ~= nil
    else
      hit = (case_sensitive and name or name:lower()):find(needle, 1, true) ~= nil
    end
    if hit then
      matches[#matches + 1] = entry.path
    end
  end
  return matches
end

local function reveal_entry_for_isearch(state, path)
  local changed = dstate.reveal_entry(state, path)
  if changed then
    ui.render(state)
  end
  return changed
end

local function goto_isearch_idx(state, pos)
  local list = state.isearch.matches or {}
  if #list == 0 then
    return
  end
  pos = ((pos - 1) % #list) + 1
  state.isearch.idx = pos
  local path = list[pos]
  reveal_entry_for_isearch(state, path)
  local lnum = nil
  for idx, entry in ipairs(state.entries or {}) do
    if entry.path == path then
      lnum = state.idx_to_line[idx]
      break
    end
  end
  local win = vim.fn.bufwinid(state.buf)
  if win ~= -1 and lnum then
    pcall(vim.api.nvim_win_set_cursor, win, { lnum, 0 })
  end
end

function M.isearch(ctrl, state, opts)
  opts = opts or {}
  local win = vim.api.nvim_get_current_win()
  local start_cursor = vim.api.nvim_win_get_cursor(win)
  local is = state.isearch
  is.regex = opts.regex == true
  is.case_sensitive = opts.case_sensitive == true

  local function current_name()
    local path = (is.matches or {})[is.idx or 0]
    if not path then
      return ""
    end
    for _, e in ipairs(state.raw_entries or {}) do
      if e.path == path then
        return isearch_entry_name(e)
      end
    end
    return vim.fs.basename(path)
  end

  local function update_title(api)
    local mode = is.regex and "Isearch-re" or "Isearch"
    local cs = is.case_sensitive and " [C]" or " [c]"
    api.set_title(mode .. cs)
  end

  local function run_match(q, api)
    is.query = q
    local matches, err = find_isearch_matches(state, q, is.regex, is.case_sensitive)
    if err then
      api.set_status(err)
      api.set_counter("!")
      return
    end
    is.matches = matches
    if #matches == 0 then
      api.set_counter(q == "" and "" or "0/0")
      api.set_status(q == "" and "Ввод имени; <C-n>/<C-p> совпадения, <M-c> регистр, <M-r> regex" or "Нет совпадений")
    else
      goto_isearch_idx(state, 1)
      api.set_counter(string.format("%d/%d", is.idx, #matches))
      api.set_status(current_name())
    end
  end

  minibuffer.prompt({
    title = (is.regex and "Isearch-re" or "Isearch") .. (is.case_sensitive and " [C]" or " [c]"),
    category = "dired_find_name",
    default = opts.default or "",
    trigger_initial_change = (opts.default and opts.default ~= ""),
    allow_empty = true,
    hint = "<C-j>/<C-n>: след. | <C-k>/<C-p>: пред. | <M-c>: регистр | <M-r>: regex | Esc: возврат",
    on_change = function(q, api)
      run_match(q, api)
    end,
    on_move = function(delta, api)
      if #(is.matches or {}) > 0 then
        goto_isearch_idx(state, (is.idx or 1) + delta)
        api.set_counter(string.format("%d/%d", is.idx, #is.matches))
        api.set_status(current_name())
      end
    end,
    on_submit = function(q)
      is.query = q
      state.last_op = {
        label = "Isearch: " .. q,
        run = function()
          M.isearch_repeat(ctrl, state, 1)
        end,
      }
    end,
    on_cancel = function()
      if vim.api.nvim_win_is_valid(win) then
        pcall(vim.api.nvim_win_set_cursor, win, start_cursor)
      end
    end,
    keymaps = {
      ["<C-n>"] = function(_, api)
        if #(is.matches or {}) > 0 then
          goto_isearch_idx(state, (is.idx or 1) + 1)
          api.set_counter(string.format("%d/%d", is.idx, #is.matches))
          api.set_status(current_name())
        end
      end,
      ["<C-p>"] = function(_, api)
        if #(is.matches or {}) > 0 then
          goto_isearch_idx(state, (is.idx or 1) - 1)
          api.set_counter(string.format("%d/%d", is.idx, #is.matches))
          api.set_status(current_name())
        end
      end,
      ["<M-c>"] = function(q, api)
        is.case_sensitive = not is.case_sensitive
        update_title(api)
        run_match(q, api)
      end,
      ["<M-r>"] = function(q, api)
        is.regex = not is.regex
        update_title(api)
        run_match(q, api)
      end,
    },
  })
end

function M.isearch_repeat(ctrl, state, dir)
  local is = state.isearch
  if not is or not is.query or is.query == "" then
    M.isearch(ctrl, state)
    return
  end
  local matches, err = find_isearch_matches(state, is.query, is.regex, is.case_sensitive)
  if err then
    notify("Isearch: " .. err, vim.log.levels.ERROR)
    return
  end
  if not matches or #matches == 0 then
    notify("Совпадений нет: " .. is.query)
    return
  end
  is.matches = matches
  -- При повторе стараемся продолжить от текущего пути, если он есть в списке.
  local cur_path = (is.matches and is.matches[is.idx]) or nil
  local start = is.idx or 0
  if cur_path then
    for i, p in ipairs(matches) do
      if p == cur_path then
        start = i
        break
      end
    end
  end
  goto_isearch_idx(state, start + (dir or 1))
  local name = ""
  local p = is.matches[is.idx]
  for _, e in ipairs(state.raw_entries or {}) do
    if e.path == p then
      name = isearch_entry_name(e)
      break
    end
  end
  if name == "" and p then
    name = vim.fs.basename(p)
  end
  notify(string.format("Isearch '%s': %d/%d %s", is.query, is.idx, #matches, name))
end

--- 10.1. Поиск regexp по выбранным файлам (A — dired-do-find-regexp).
function M.find_regexp_in_marked(ctrl, state, opts)
  local marks = require("dired.marks")
  local targets = marks.get_targets(ctrl, state)
  if #targets == 0 then
    notify("Нет выбранных файлов")
    return
  end
  local paths = {}
  for _, e in ipairs(targets) do
    paths[#paths + 1] = e.path
  end
  M.find_grep(ctrl, state, vim.tbl_extend("force", opts or {}, {
    title = "Find Regexp in Marked (A)",
    label = "find-regexp",
    paths = paths,
  }))
end

--- 10.2. Интерактивная замена regexp в выбранных файлах (Q).
local function collect_files_recursive(targets)
  local files = {}
  local seen_files = {}
  local seen_dirs = {}

  local function walk(path)
    local ok_real, real = pcall(vim.uv.fs_realpath, path)
    local key = (ok_real and real) or path
    if fs.is_dir(path) then
      if seen_dirs[key] then
        return
      end
      seen_dirs[key] = true
      local handle = vim.uv.fs_scandir(path)
      if not handle then
        return
      end
      while true do
        local name = vim.uv.fs_scandir_next(handle)
        if not name then
          break
        end
        if name ~= ".git" and name ~= "node_modules" then
          walk(fs.join(path, name))
        end
      end
    else
      if not seen_files[key] then
        seen_files[key] = true
        files[#files + 1] = path
      end
    end
  end

  for _, e in ipairs(targets) do
    walk(e.path)
  end
  return files
end

local function replace_pattern_for(session)
  local prefix = session.case_sensitive and "\\C" or "\\c"
  if session.use_regex then
    return prefix .. session.pattern
  end
  return prefix .. "\\V" .. vim.fn.escape(session.pattern, "\\")
end

local function replace_preview_line(old_line, session)
  local pat = replace_pattern_for(session)
  local ok, replaced = pcall(vim.fn.substitute, old_line, pat, session.replacement, "g")
  if not ok then
    return nil, tostring(replaced)
  end
  return replaced, nil
end

local function collect_replace_matches(session)
  local matches = {}
  local file_data = {}
  local files = session.files or {}
  local pat = replace_pattern_for(session)
  local rx_ok, rx = pcall(vim.regex, pat)
  if not rx_ok or not rx then
    return nil, nil, "Некорректный шаблон: " .. tostring(rx)
  end
  for _, path in ipairs(files) do
    local prev = (session.file_data or {})[path]
    local lines = prev and prev.lines or nil
    local orig = prev and prev.orig_lines or nil
    if not lines then
      local ok_r, read_lines = pcall(vim.fn.readfile, path)
      if ok_r and type(read_lines) == "table" then
        lines = read_lines
        orig = vim.deepcopy(read_lines)
      end
    else
      -- work on a copy of current in-memory (possibly partially replaced) lines
      lines = vim.deepcopy(lines)
      orig = orig or vim.deepcopy(lines)
    end
    if type(lines) == "table" then
      local file_hit = false
      for lnum, line in ipairs(lines) do
        if rx:match_str(line) ~= nil then
          local ok_s, replaced = pcall(vim.fn.substitute, line, pat, session.replacement, "g")
          if ok_s and replaced ~= line then
            file_hit = true
            matches[#matches + 1] = {
              path = path,
              lnum = lnum,
              old_line = line,
              new_line = replaced,
            }
          end
        end
      end
      if file_hit then
        file_data[path] = {
          lines = lines,
          orig_lines = orig,
          changed = prev and prev.changed or false,
        }
      end
    end
  end
  return matches, file_data, nil
end

local function ensure_replace_undo(state, session, path)
  state.replace_undo = state.replace_undo or { files = {}, order = {} }
  local undo = state.replace_undo
  undo.files = undo.files or {}
  undo.order = undo.order or {}
  if undo.files[path] == nil then
    local fd = session.file_data[path]
    if fd and fd.orig_lines then
      undo.files[path] = vim.deepcopy(fd.orig_lines)
      undo.order[#undo.order + 1] = path
    end
  end
end

local function restore_replace_undo(state)
  local undo = state.replace_undo
  if type(undo) ~= "table" then
    return 0
  end
  -- Toчный откат: снимаем только применённые замены из журнала, сохраняя
  -- правки, сделанные в файлах после замены.
  local journal = undo.journal
  if journal and #journal > 0 then
    local restored = 0
    for i = #journal, 1, -1 do
      local rec = journal[i]
      local ok_r, lines = pcall(vim.fn.readfile, rec.path)
      if ok_r and type(lines) == "table" and rec.lnum <= #lines then
        if lines[rec.lnum] == rec.new_line then
          lines[rec.lnum] = rec.old_line
          if pcall(vim.fn.writefile, lines, rec.path) then
            restored = restored + 1
          end
        end
      end
    end
    return restored
  end
  -- Обратная совместимость: плоская карта path -> orig_lines или files-обёртка.
  local files = undo.files or undo
  local restored = 0
  for path, orig_lines in pairs(files) do
    if type(path) == "string" and type(orig_lines) == "table" and path ~= "files" and path ~= "order" and path ~= "journal" then
      if pcall(vim.fn.writefile, orig_lines, path) then
        restored = restored + 1
      end
    end
  end
  return restored
end

local function record_replace_change(session, path, lnum, old_line, new_line)
  if old_line == new_line then
    return false
  end
  session.journal = session.journal or {}
  session.journal[#session.journal + 1] = {
    path = path,
    lnum = lnum,
    old_line = old_line,
    new_line = new_line,
  }
  return true
end

local function undo_last_replace_change(ctrl, state, session, quiet)
  session.journal = session.journal or {}
  if #session.journal == 0 then
    if not quiet then
      notify("Нет применённых замен для отката")
    end
    return false
  end
  local rec = table.remove(session.journal)
  local ok, lines = pcall(vim.fn.readfile, rec.path)
  if not ok or type(lines) ~= "table" or rec.lnum > #lines then
    if not quiet then
      notify("Не удалось прочитать файл для отката: " .. rec.path, vim.log.levels.WARN)
    end
    return false
  end
  if lines[rec.lnum] ~= rec.new_line then
    if not quiet then
      notify("Строка изменена снаружи, откат пропущен: " .. rec.path .. ":" .. rec.lnum, vim.log.levels.WARN)
    end
    return false
  end
  lines[rec.lnum] = rec.old_line
  if not pcall(vim.fn.writefile, lines, rec.path) then
    if not quiet then
      notify("Ошибка записи при откате: " .. rec.path, vim.log.levels.ERROR)
    end
    return false
  end
  local f = session.file_data and session.file_data[rec.path]
  if f then
    f.lines[rec.lnum] = rec.old_line
  end
  session.replaced = math.max(0, (session.replaced or 0) - 1)
  for i, m in ipairs(session.matches or {}) do
    if m.path == rec.path and m.lnum == rec.lnum then
      session.idx = i
      break
    end
  end
  return true
end


local function run_replace_session(ctrl, state, session)
  local function finish_session(msg)
    state.replace_session = nil
    dstate.rebuild(state)
    ui.render(state)
    notify(msg or string.format("Замена завершена: %d изменений в %d файлах", session.replaced, session.files_changed))
  end

  local function write_file_lines(path, lines)
    local ok, err = pcall(vim.fn.writefile, lines, path)
    if not ok then
      notify("Ошибка записи (" .. path .. "): " .. tostring(err), vim.log.levels.ERROR)
      return false
    end
    ensure_replace_undo(state, session, path)
    return true
  end

  local function apply_change_to_match(cur)
    local f = session.file_data[cur.path]
    if not f then
      return false
    end
    local old_line = f.lines[cur.lnum]
    if not old_line then
      return false
    end
    f.lines[cur.lnum] = cur.new_line
    if not write_file_lines(cur.path, f.lines) then
      f.lines[cur.lnum] = old_line
      return false
    end
    record_replace_change(session, cur.path, cur.lnum, old_line, cur.new_line)
    session.replaced = session.replaced + 1
    if not f.changed then
      f.changed = true
      session.files_changed = session.files_changed + 1
    end
    return true
  end

  local function session_title()
    local mode = session.use_regex and "regex" or "literal"
    local cs = session.case_sensitive and "Aa" or "aa"
    return string.format("Replace %d/%d [%s %s]", math.min(session.idx, #session.matches), #session.matches, mode, cs)
  end

  local function session_hint()
    return "y/n/!/a/s/e/l/u/q  |  C-r: детали  C-s: case  C-t: regex"
  end

  local function show_details(cur)
    local lines = {
      "Файл: " .. cur.path,
      "Строка: " .. tostring(cur.lnum),
      "Паттерн: " .. session.pattern,
      "Замена: " .. session.replacement,
      "Режим: " .. (session.use_regex and "regex" or "literal") .. ", case: " .. (session.case_sensitive and "on" or "off"),
      "",
      "Было:",
      cur.old_line,
      "",
      "Станет:",
      cur.new_line,
    }
    minibuffer.message("Replace details", table.concat(lines, "\n"), vim.log.levels.INFO)
  end

  local function restart_with_current_settings(new_idx)
    local prev_file_data = session.file_data or {}
    local matches, file_data, err = collect_replace_matches(session)
    if err then
      notify(err, vim.log.levels.ERROR)
      return false
    end
    -- preserve changed flags for files already written this session
    for path, fd in pairs(file_data or {}) do
      local prev = prev_file_data[path]
      if prev and prev.changed then
        fd.changed = true
      end
    end
    session.matches = matches or {}
    session.file_data = file_data or {}
    session.idx = math.max(1, math.min(new_idx or 1, math.max(1, #session.matches)))
    if #session.matches == 0 then
      finish_session("Совпадений после изменения настроек не найдено")
      return false
    end
    return true
  end

  local function step()
    local cur = session.matches[session.idx]
    if not cur then
      finish_session()
      return
    end
    -- Пересчитать предпросмотр на случай переключения regex/case или правки replacement.
    local preview, perr = replace_preview_line(cur.old_line, session)
    if not preview then
      notify("Ошибка замены: " .. tostring(perr), vim.log.levels.ERROR)
      return
    end
    cur.new_line = preview
    local line_preview = vim.trim(cur.old_line) .. "  ==>  " .. vim.trim(cur.new_line)
    minibuffer.choice({
      title = session_title(),
      prompt_text = vim.fn.fnamemodify(cur.path, ":.") .. ":" .. cur.lnum,
      status = line_preview,
      hint = session_hint(),
      keys = {
        ["y"] = function(api)
          api.close(true)
          apply_change_to_match(cur)
          session.idx = session.idx + 1
          vim.schedule(step)
        end,
        ["n"] = function(api)
          api.close(true)
          session.idx = session.idx + 1
          vim.schedule(step)
        end,
        ["!"] = function(api)
          api.close(true)
          local failed = false
          while session.matches[session.idx] do
            local m = session.matches[session.idx]
            local p2, perr2 = replace_preview_line(m.old_line, session)
            if not p2 then
              notify("Ошибка замены: " .. tostring(perr2), vim.log.levels.ERROR)
              failed = true
              break
            end
            m.new_line = p2
            if not apply_change_to_match(m) then
              failed = true
            end
            session.idx = session.idx + 1
          end
          if failed then
            notify("Часть файлов не удалось записать; журнал отката сохранён", vim.log.levels.WARN)
            finish_session(string.format("Замена завершена с ошибками записи: %d изменений в %d файлах", session.replaced, session.files_changed))
          else
            finish_session()
          end
        end,
        ["a"] = function(api)
          api.close(true)
          local restored = restore_replace_undo(state)
          state.replace_undo = nil
          state.replace_session = nil
          dstate.rebuild(state)
          ui.render(state)
          notify(string.format("Замена прервана (abort). Восстановлено файлов: %d", restored))
        end,
        ["s"] = function(api)
          api.close(true)
          local skip_path = cur.path
          while session.matches[session.idx] and session.matches[session.idx].path == skip_path do
            session.idx = session.idx + 1
          end
          vim.schedule(step)
        end,
        ["e"] = function(api)
          api.close(true)
          minibuffer.prompt({
            title = "Edit replacement",
            category = "dired_replace",
            default = session.replacement or "",
            allow_empty = true,
            hint = "Новая строка замены; Enter — перезапуск с текущей позиции",
            on_submit = function(new_rep)
              if vim.startswith(new_rep, "\\=") then
                notify("Выражения Vim \\= не поддерживаются", vim.log.levels.ERROR)
                vim.schedule(step)
                return
              end
              session.replacement = new_rep
              if restart_with_current_settings(session.idx) then
                vim.schedule(step)
              end
            end,
            on_cancel = function()
              vim.schedule(step)
            end,
          })
        end,
        ["l"] = function(api)
          api.close(true)
          local path = cur.path
          local lnum = cur.lnum
          local origin_win = vim.api.nvim_get_current_win()
          vim.cmd("edit " .. vim.fn.fnameescape(path))
          pcall(vim.api.nvim_win_set_cursor, 0, { lnum, 0 })
          vim.cmd("normal! zz")
          minibuffer.choice({
            title = "Replace (visiting match)",
            prompt_text = vim.fn.fnamemodify(path, ":.") .. ":" .. lnum,
            status = "Файл открыт на совпадении. Enter/r — вернуться к замене, q — пауза.",
            hint = "r/Enter: вернуться | q/Esc: пауза",
            keys = {
              ["r"] = function(a2)
                a2.close(true)
                if origin_win and vim.api.nvim_win_is_valid(origin_win) then
                  pcall(vim.api.nvim_set_current_win, origin_win)
                end
                vim.schedule(step)
              end,
              ["<CR>"] = function(a2)
                a2.close(true)
                if origin_win and vim.api.nvim_win_is_valid(origin_win) then
                  pcall(vim.api.nvim_set_current_win, origin_win)
                end
                vim.schedule(step)
              end,
              ["q"] = function(a2)
                a2.close(true)
                if origin_win and vim.api.nvim_win_is_valid(origin_win) then
                  pcall(vim.api.nvim_set_current_win, origin_win)
                end
                notify(string.format("Замена приостановлена (%d/%d). Повтор Q продолжит.", session.idx, #session.matches))
              end,
            },
            on_cancel = function()
              if origin_win and vim.api.nvim_win_is_valid(origin_win) then
                pcall(vim.api.nvim_set_current_win, origin_win)
              end
              vim.schedule(step)
            end,
          })
        end,
        ["u"] = function(api)
          api.close(true)
          undo_last_replace_change(ctrl, state, session)
          vim.schedule(step)
        end,
        ["q"] = function(api)
          api.close(true)
          notify(string.format("Замена приостановлена (%d/%d). Повтор Q продолжит.", session.idx, #session.matches))
        end,
        ["<C-r>"] = function(api)
          api.close(true)
          show_details(cur)
          vim.schedule(step)
        end,
        ["<C-s>"] = function(api)
          api.close(true)
          session.case_sensitive = not session.case_sensitive
          if restart_with_current_settings(session.idx) then
            vim.schedule(step)
          end
        end,
        ["<C-t>"] = function(api)
          api.close(true)
          session.use_regex = not session.use_regex
          if restart_with_current_settings(session.idx) then
            vim.schedule(step)
          end
        end,
      },
      on_cancel = function()
        notify(string.format("Замена приостановлена (%d/%d). Повтор Q продолжит.", session.idx, #session.matches))
      end,
    })
  end

  step()
end

function M.replace_in_marked(ctrl, state)
  if state.replace_session then
    local sess = state.replace_session
    minibuffer.choice({
      title = "Replace paused",
      prompt_text = string.format("Осталось %d/%d совпадений", math.max(0, #sess.matches - sess.idx + 1), #sess.matches),
      status = string.format("pattern: %s  replacement: %s  [%s %s]", sess.pattern or "", sess.replacement or "", sess.use_regex and "regex" or "literal", sess.case_sensitive and "Aa" or "aa"),
      hint = "c: продолжить | n: начать заново | a: abort+undo | q: закрыть",
      keys = {
        ["c"] = function(api)
          api.close(true)
          vim.schedule(function() run_replace_session(ctrl, state, sess) end)
        end,
        ["n"] = function(api)
          api.close(true)
          state.replace_session = nil
          vim.schedule(function() M.replace_in_marked(ctrl, state) end)
        end,
        ["a"] = function(api)
          api.close(true)
          local restored = restore_replace_undo(state)
          state.replace_undo = nil
          state.replace_session = nil
          dstate.rebuild(state)
          ui.render(state)
          notify(string.format("Замена прервана (abort). Восстановлено файлов: %d", restored))
        end,
        ["q"] = function(api)
          api.close(true)
        end,
      },
    })
    return
  end

  local marks = require("dired.marks")
  local targets = marks.get_targets(ctrl, state)
  if #targets == 0 then
    notify("Нет выбранных файлов")
    return
  end

  minibuffer.prompt({
    title = "Replace (pattern)",
    category = "dired_replace",
    hint = "Шаблон (по умолчанию literal; C-t/C-s в сессии). Каталоги обходятся рекурсивно.",
    on_submit = function(pattern)
      minibuffer.prompt({
        title = "Replace '" .. pattern .. "' with",
        category = "dired_replace",
        allow_empty = true,
        hint = "Текст замены (\\1, \\2, ... для regex)",
        on_submit = function(replacement)
          if vim.startswith(replacement, "\\=") then
            notify("Выражения Vim \\= не поддерживаются", vim.log.levels.ERROR)
            return
          end
          local files = collect_files_recursive(targets)
          local session = {
            pattern = pattern,
            replacement = replacement,
            use_regex = false,
            case_sensitive = true,
            files = files,
            matches = {},
            file_data = {},
            idx = 1,
            replaced = 0,
            files_changed = 0,
          }
          local matches, file_data, err = collect_replace_matches(session)
          if err then
            notify(err, vim.log.levels.ERROR)
            return
          end
          session.matches = matches or {}
          session.file_data = file_data or {}
          if #session.matches == 0 then
            notify("Совпадений для замены не найдено")
            return
          end
          state.replace_undo = { files = {}, order = {}, journal = {} }
          session.journal = state.replace_undo.journal
          state.replace_session = session
          run_replace_session(ctrl, state, session)
        end,
      })
    end,
  })
end

function M.undo_last_replace(ctrl, state)
  local undo = state.replace_undo
  if not undo or (type(undo) == "table" and next(undo) == nil) then
    notify("Нет данных для отката замены")
    return
  end
  local restored
  if undo.journal and #undo.journal > 0 then
    local session = state.replace_session or { file_data = {}, matches = {}, replaced = 0 }
    session.journal = undo.journal
    restored = 0
    while #undo.journal > 0 do
      if not undo_last_replace_change(ctrl, state, session, true) then
        break
      end
      restored = restored + 1
    end
    state.replace_session = nil
  else
    restored = restore_replace_undo(state)
  end
  state.replace_undo = nil
  dstate.rebuild(state)
  ui.render(state)
  notify("Восстановлено изменений после замены: " .. restored)
end

--- Перейти к следующему / предыдущему совпадению в результатах поиска Dired.
function M.jump_match(ctrl, state, dir)
  local list = state.match_lines or {}
  if #list == 0 then
    notify("В текущем списке нет строк совпадений")
    return
  end
  local cur_line = vim.api.nvim_win_get_cursor(0)[1]
  local target
  if dir > 0 then
    for _, lnum in ipairs(list) do
      if lnum > cur_line then
        target = lnum
        break
      end
    end
    target = target or list[1]
  else
    for i = #list, 1, -1 do
      if list[i] < cur_line then
        target = list[i]
        break
      end
    end
    target = target or list[#list]
  end
  if target then
    vim.api.nvim_win_set_cursor(0, { target, 0 })
  end
end

return M
'';
}
