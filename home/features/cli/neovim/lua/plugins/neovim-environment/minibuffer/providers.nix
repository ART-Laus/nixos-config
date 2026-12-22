# neovim_environment/minibuffer/providers.nix — компонент Minibuffer.
# Lua-код встроен дословно: содержимое развёртываемого файла
# .config/nvim/lua/minibuffer/providers.lua не изменилось ни на байт.
{ ... }:
{
  home.file.".config/nvim/lua/minibuffer/providers.lua".text = ''
-- minibuffer/providers.lua — источники результатов и fuzzy-фильтрация.
--
-- Философия: публичный API Neovim (vim.fs, vim.system, vim.fn) и внешние
-- инструменты ripgrep/fd через vim.system. Minibuffer — самостоятельный
-- компонент, без сторонних picker-библиотек.

local actions = require("minibuffer.actions")
local cfg = require("minibuffer.config")
local scopes = require("minibuffer.scopes")

local M = {}

-- ─────────────────────────────────────────────────────────────────────────
-- Проект / пути
-- ─────────────────────────────────────────────────────────────────────────

local ROOT_MARKERS = {
  ".git",
  ".hg",
  ".svn",
  "flake.nix",
  "package.json",
  "go.mod",
  "Cargo.toml",
  "pyproject.toml",
  "Makefile",
}

--- Корень проекта: встроенный vim.fs.root, cwd как fallback.
function M.project_root(bufnr)
  local ok, root = pcall(vim.fs.root, bufnr or 0, ROOT_MARKERS)
  if ok and root then
    return root
  end
  return vim.fn.getcwd()
end

local function display_path(path)
  return vim.fn.fnamemodify(path, ":.")
end

-- ─────────────────────────────────────────────────────────────────────────
-- Fuzzy matching (subsequence, score + byte positions)
-- ─────────────────────────────────────────────────────────────────────────

local BOUNDARY = "[/%._%-%s%(%)%[%]{}]"

local function match_from(lower, pattern, start)
  local positions = {}
  local vi, last, score, first = start, -2, 0, nil
  for pi = 1, #pattern do
    local ch = pattern:sub(pi, pi)
    local idx = lower:find(ch, vi, true)
    if not idx then
      return nil
    end
    first = first or idx
    if idx == last + 1 then
      score = score + 12
    else
      score = score + 4
    end
    if idx == 1 or lower:sub(idx - 1, idx - 1):match(BOUNDARY) then
      score = score + 15
    end
    positions[#positions + 1] = idx
    last = idx
    vi = idx + 1
  end
  score = score - math.min(40, first - start)
  score = score - math.min(20, math.floor(#lower / 8))
  return score, positions
end

--- Совпадение по всему пути, но с сильным приоритетом имени файла
--- (после последнего "/"). Это даёт ожидаемый порядок: "b.lua" → b.lua первым.
local function fuzzy_match(lower, pattern)
  local slash = lower:find("/[^/]*$")
  local base = slash and slash + 1 or 1

  local best_score, best_positions
  local s1, p1 = match_from(lower, pattern, 1)
  if s1 then
    best_score, best_positions = s1, p1
  end

  if base > 1 then
    local s2, p2 = match_from(lower, pattern, base)
    if s2 then
      s2 = s2 + 45
      if not best_score or s2 > best_score then
        best_score, best_positions = s2, p2
      end
    end
  end

  if best_score then
    local basename = lower:sub(base)
    if basename == pattern then
      best_score = best_score + 100
    elseif basename:sub(1, #pattern) == pattern then
      best_score = best_score + 40
    end
  end

  return best_score, best_positions
end

--- Отфильтровать и отсортировать записи по запросу.
function M.filter(entries, query, limit)
  if not query or query == "" then
    return entries
  end
  local pattern = query:lower()
  local matched = {}
  for i = 1, #entries do
    local e = entries[i]
    local lower = e._lower
    if not lower then
      lower = (e.value or ""):lower()
      e._lower = lower
    end
    local score, positions = fuzzy_match(lower, pattern)
    if score then
      matched[#matched + 1] = { entry = e, score = score, positions = positions, index = i }
    end
  end
  table.sort(matched, function(a, b)
    if a.score ~= b.score then
      return a.score > b.score
    end
    return a.index < b.index
  end)
  local out = {}
  local max = math.min(#matched, limit or #matched)
  for i = 1, max do
    local m = matched[i]
    local e = m.entry
    out[#out + 1] = {
      value = e.value,
      display = e.display,
      match_offset = e.match_offset,
      dim_prefix = e.dim_prefix,
      current = e.current,
      data = e.data,
      _lower = e._lower,
      positions = m.positions,
      score = m.score,
    }
  end
  return out
end

local function plain_positions(text, query)
  local lower, q = text:lower(), query:lower()
  local positions = {}
  local init = 1
  while true do
    local s, e = lower:find(q, init, true)
    if not s then
      break
    end
    for i = s, e do
      positions[#positions + 1] = i
    end
    init = e + 1
    if #positions > 200 then
      break
    end
  end
  return positions
end

-- ─────────────────────────────────────────────────────────────────────────
-- Общие провайдеры
-- ─────────────────────────────────────────────────────────────────────────

local P = {}
local ORDER = {
  "commands",
  "buffers",
  "files",
  "directories",
  "recent",
  "grep",
  "lines",
  "help",
  "keymaps",
  "colors",
  "zoxide",
  "clipboard",
  "git",
}

function M.names()
  return vim.deepcopy(ORDER)
end

function M.get(name)
  return P[name]
end

--- Register/override a provider (used by external components like Notes).
function M.register(name, provider, opts)
  if type(name) ~= "string" or name == "" or type(provider) ~= "table" then
    return false
  end
  P[name] = provider
  local exists = false
  for _, n in ipairs(ORDER) do
    if n == name then exists = true break end
  end
  if not exists then
    local pos = tonumber(opts and opts.order)
    if pos and pos >= 1 and pos <= (#ORDER + 1) then
      table.insert(ORDER, pos, name)
    else
      ORDER[#ORDER + 1] = name
    end
  end
  return true
end

-- ── Buffers ──────────────────────────────────────────────────────────────

P.buffers = {
  title = "Buffers",
  action = function(state, entry)
    actions.open_buffer(entry.data.bufnr)(state)
  end,
  load = function(state, done)
    local infos = vim.fn.getbufinfo({ buflisted = 1 })
    table.sort(infos, function(a, b)
      return (a.lastused or 0) > (b.lastused or 0)
    end)
    local entries = {}
    for _, info in ipairs(infos) do
      local name = info.name
      local display
      if name == "" then
        display = "[No Name]"
      else
        display = display_path(name)
      end
      entries[#entries + 1] = {
        value = display,
        display = display,
        data = { bufnr = info.bufnr },
        current = info.bufnr == state.origin_buf,
      }
    end
    done(entries)
  end,
}

-- ── Files ────────────────────────────────────────────────────────────────

local files_cache = {}

local function scope_display(path, scope)
  if scope.id == "filesystem" then
    return path
  end
  local home = scopes.home_dir()
  if scope.id == "home" then
    if path == home then
      return "~"
    end
    if path:sub(1, #home + 1) == home .. "/" then
      return "~" .. path:sub(#home + 1)
    end
    return path
  end
  -- Project / Launch / Custom: путь относительно корня области, а не cwd.
  local root = scope.root
  if root and root ~= "/" and path:sub(1, #root + 1) == root .. "/" then
    return path:sub(#root + 2)
  end
  if scope.id == "launch" then
    if path == home then
      return "~"
    end
    if path:sub(1, #home + 1) == home .. "/" then
      return "~" .. path:sub(#home + 1)
    end
  end
  return path
end

local function file_entries(root, lines, scope)
  local entries = {}
  for _, line in ipairs(lines) do
    local path
    if line:sub(1, 1) == "/" then
      path = line
    elseif root == "/" then
      path = "/" .. line:gsub("^%./", "")
    else
      path = root .. "/" .. line:gsub("^%./", "")
    end
    local shown = scope_display(path, scope)
    entries[#entries + 1] = {
      value = shown,
      display = shown,
      data = { path = path },
    }
  end
  return entries
end

local function filesystem_excluded(scope, line)
  if scope.id ~= "filesystem" then
    return false
  end
  local rel = line:gsub("^%./", ""):gsub("^/", "")
  for _, prefix in ipairs(cfg.files.filesystem_excludes) do
    local p = prefix:gsub("^/", ""):gsub("/+$", "")
    if p ~= "" and (rel == p or rel:sub(1, #p + 1) == p .. "/") then
      return true
    end
  end
  return false
end

local function files_command(scope, search_path)
  -- Используем fd/find: нужно находить и файлы, и каталоги.
  if vim.fn.executable("fd") == 1 then
    local cmd = {
      "fd",
      "--hidden",
      "--color",
      "never",
      "--exclude",
      ".git",
    }
    if scope.id == "filesystem" then
      for _, prefix in ipairs(cfg.files.filesystem_excludes) do
        local name = prefix:match("[^/]+$")
        if name then
          cmd[#cmd + 1] = "--exclude"
          cmd[#cmd + 1] = name
        end
      end
    end
    if search_path then
      cmd[#cmd + 1] = "--search-path"
      cmd[#cmd + 1] = search_path
    end
    return cmd
  end
  -- Fallback: find (возвращает и файлы, и каталоги).
  local cmd = { "find", search_path or ".", "-mindepth", "1" }
  if scope.id == "filesystem" then
    for _, prefix in ipairs(cfg.files.filesystem_excludes) do
      local name = prefix:match("[^/]+$")
      if name then
        cmd[#cmd + 1] = "-name"
        cmd[#cmd + 1] = name
        cmd[#cmd + 1] = "-prune"
        cmd[#cmd + 1] = "-o"
      end
    end
  end
  cmd[#cmd + 1] = "-name"
  cmd[#cmd + 1] = ".git"
  cmd[#cmd + 1] = "-prune"
  cmd[#cmd + 1] = "-o"
  cmd[#cmd + 1] = "-print"
  return cmd
end

local FS_PRIORITY = {
  ["/nix"] = 1,
  ["/etc"] = 2,
  ["/home"] = 3,
  ["/var"] = 4,
  ["/usr"] = 5,
  ["/opt"] = 6,
  ["/mnt"] = 7,
  ["/media"] = 8,
  ["/srv"] = 9,
  ["/root"] = 10,
  ["/tmp"] = 11,
  ["/run"] = 12,
  ["/boot"] = 13,
}

--- Верхнеуровневые каталоги для Filesystem. Вместо одного гигантского
--- обхода / (где cap заполняется раньше, чем доходит до /nix) запускаем
--- по одному процессу на корневой каталог с честной квотой. Это сохраняет
--- /nix/store, /home, /etc и т.д. в выдаче.
local function filesystem_roots()
  local uv = vim.uv or vim.loop
  local excluded = {}
  for _, p in ipairs(cfg.files.filesystem_excludes) do
    excluded[p] = true
  end

  local roots = {}
  local ok, handle = pcall(uv.fs_scandir, "/")
  if ok and handle then
    while true do
      local name, typ = uv.fs_scandir_next(handle)
      if not name then
        break
      end
      local path = "/" .. name
      local is_dir = typ == "directory" or typ == "link"
      if typ == nil then
        local okst, st = pcall(uv.fs_stat, path)
        is_dir = okst and st ~= nil and st.type == "directory"
      end
      if not excluded[path] and is_dir then
        roots[#roots + 1] = path
      end
    end
  end
  if #roots == 0 then
    roots[1] = "/"
  end

  table.sort(roots, function(a, b)
    local pa = FS_PRIORITY[a] or 100
    local pb = FS_PRIORITY[b] or 100
    if pa ~= pb then
      return pa < pb
    end
    return a < b
  end)

  local max = cfg.files.filesystem_max_roots or 24
  if #roots > max then
    local trimmed = {}
    for i = 1, max do
      trimmed[i] = roots[i]
    end
    roots = trimmed
  end
  return roots
end

--- Потоковое чтение списка файлов: не держим в памяти весь вывод rg
--- (важно для Filesystem) и останавливаемся на лимите.
local function stream_files(cmd, root, scope, state, token, limit, done)
  local lines = {}
  local partial = ""
  local stderr = {}
  local stopped = false
  local job

  local function add_line(raw)
    local line = raw:gsub("\r$", "")
    if line ~= "" and not filesystem_excluded(scope, line) then
      lines[#lines + 1] = line
      if #lines >= (limit or cfg.max_files) then
        stopped = true
      end
    end
  end

  local function on_stdout(_, data)
    if not data or stopped then
      return
    end
    partial = partial .. data
    local start = 1
    while not stopped do
      local nl = partial:find("\n", start, true)
      if not nl then
        break
      end
      add_line(partial:sub(start, nl - 1))
      start = nl + 1
    end
    partial = partial:sub(start)
    if stopped and job then
      vim.schedule(function()
        pcall(job.kill, job, 15)
      end)
    end
  end

  local function on_stderr(_, data)
    if data and #stderr < 20 then
      stderr[#stderr + 1] = data
    end
  end

  local function on_exit(res)
    vim.schedule(function()
      if state.track_job then
        state.track_job(job, false)
      end
      if not state.active or state.closing or state.load_token ~= token then
        return
      end
      if not stopped and partial ~= "" then
        add_line(partial)
        partial = ""
      end
      if not stopped and #lines == 0 and res and res.code ~= 0 then
        local msg = table.concat(stderr, ""):gsub("\n", " ")
        done(nil, "rg: " .. (msg ~= "" and msg or ("exit " .. tostring(res.code))))
        return
      end
      done(file_entries(root, lines, scope), nil, stopped)
    end)
  end

  local ok, err = pcall(function()
    job = vim.system(cmd, {
      cwd = root,
      text = true,
      stdout = on_stdout,
      stderr = on_stderr,
    }, on_exit)
  end)
  if not ok then
    done(nil, "не удалось запустить поиск: " .. tostring(err))
    return
  end
  if state.track_job then
    state.track_job(job, true)
  end
end

function M.invalidate_files()
  files_cache = {}
end

P.files = {
  title = "Find Files",
  initial_status = "Searching files…",
  title_fn = function(state)
    local scope = state.scope or scopes.make("project")
    return "Find Files [" .. scope.label .. "]"
  end,
  direct = function(state)
    local q = state.query or ""
    if q == "" then
      return nil
    end
    local raw = q:match('^"(.*)"$') or q:match("^'(.*)'$") or q
    local path = raw
    if path == "~" or path:sub(1, 2) == "~/" then
      path = vim.fn.expand(path)
    end
    if path:sub(1, 1) ~= "/" then
      return nil
    end
    local ok, st = pcall((vim.uv or vim.loop).fs_stat, path)
    if not ok or not st then
      return nil
    end
    if st.type == "directory" then
      return { path = path, kind = "directory" }
    end
    return { path = path, kind = "file" }
  end,
  action = function(state, entry)
    actions.edit_file(entry.data.path)(state)
  end,
  load = function(state, done)
    local scope = scopes.resolve(state.scope, state.origin_buf)
    state.scope = scope
    local root = scope.root
    if not root then
      done(nil, "не удалось определить область поиска")
      return
    end

    local cache_key = scope.id .. "\0" .. root .. "\0" .. vim.fn.getcwd()
    local use_cache = scope.id == "project" or scope.id == "custom"
    local cached = files_cache[cache_key]
    if use_cache and cached and (os.time() - cached.ts) <= cfg.files_cache_ttl then
      done(cached.entries)
      return
    end

    local cmd = files_command(scope)
    if not cmd then
      done(nil, "ripgrep/fd не найдены")
      return
    end

    local token = state.load_token

    if scope.id == "filesystem" then
      local roots = filesystem_roots()
      local per_root = math.max(
        cfg.files.filesystem_min_per_root or 1000,
        math.floor(cfg.max_files / #roots)
      )
      local results = {}
      local pending = #roots
      local first_err

      for _, subroot in ipairs(roots) do
        local subcmd = files_command(scope, subroot) or cmd
        stream_files(subcmd, "/", scope, state, token, per_root, function(entries, err)
          if err then
            first_err = first_err or err
          end
          if entries then
            vim.list_extend(results, entries)
          end
          pending = pending - 1
          if pending == 0 then
            if #results == 0 and first_err then
              done(nil, first_err)
            else
              done(results)
            end
          end
        end)
      end
      return
    end

    stream_files(cmd, root, scope, state, token, cfg.max_files, function(entries, err, capped)
      if not err and use_cache and not capped and entries then
        files_cache[cache_key] = { ts = os.time(), entries = entries }
      end
      done(entries, err)
    end)
  end,
}

-- ── Recent ───────────────────────────────────────────────────────────────

P.recent = {
  title = "Recent Files",
  action = function(state, entry)
    actions.edit_file(entry.data.path)(state)
  end,
  load = function(_, done)
    local entries = {}
    local seen = {}
    for _, path in ipairs(vim.v.oldfiles) do
      if not seen[path] and vim.fn.filereadable(path) == 1 then
        seen[path] = true
        local rel = display_path(path)
        entries[#entries + 1] = {
          value = rel,
          display = rel,
          data = { path = path },
        }
      end
    end
    done(entries)
  end,
}

-- ── Grep ─────────────────────────────────────────────────────────────────

local function truncate(text, max)
  if #text <= max then
    return text
  end
  return text:sub(1, max) .. "…"
end

local function parse_grep(out, root, query)
  local entries = {}
  for line in out:gmatch("[^\r\n]+") do
    local file, lnum, col, text = line:match("^([^:]+):(%d+):(%d+):(.*)$")
    if file then
      local path
      if file:sub(1, 1) == "/" then
        path = file
      elseif root == "/" then
        path = "/" .. file:gsub("^%./", "")
      else
        path = root .. "/" .. file
      end
      local shown = truncate((text:gsub("^%s+", "")), 300)
      local relpath
      if root and root ~= "/" and path:sub(1, #root + 1) == root .. "/" then
        relpath = path:sub(#root + 2)
      else
        relpath = display_path(path)
      end
      relpath = relpath:gsub("^%./", "")
      local prefix = string.format("%s:%s:%s: ", relpath, lnum, col)
      entries[#entries + 1] = {
        value = shown,
        display = prefix .. shown,
        match_offset = #prefix,
        dim_prefix = #prefix,
        positions = plain_positions(shown, query),
        data = { path = path, lnum = tonumber(lnum), col = tonumber(col) },
      }
      if #entries >= cfg.max_grep then
        break
      end
    end
  end
  return entries
end

P.grep = {
  title = "Grep",
  filter = false,
  initial_status = "Type to search…",
  keep_status = true,
  title_fn = function(state)
    local scope = state.scope or scopes.make("project")
    return "Grep [" .. scope.label .. "]"
  end,
  action = function(state, entry)
    actions.edit_file(entry.data.path, entry.data.lnum, entry.data.col)(state)
  end,
  load = function(_, done)
    done({})
  end,
  on_query = function(state, query)
    state.grep_token = (state.grep_token or 0) + 1
    local token = state.grep_token

    if state.grep_job then
      pcall(state.grep_job.kill, state.grep_job, 15)
      state.grep_job = nil
    end

    if #query < cfg.min_grep_length then
      state.raw = {}
      state.status = "Type at least " .. cfg.min_grep_length .. " characters"
      state.refilter()
      return
    end

    local scope = scopes.resolve(state.scope, state.origin_buf)
    state.scope = scope
    local root = scope.root or vim.fn.getcwd()
    state.raw = {}
    state.status = "Searching… [" .. scope.label .. "]"
    state.refilter()

    vim.defer_fn(function()
      if not state.active or state.closing or state.grep_token ~= token then
        return
      end
      if vim.fn.executable("rg") ~= 1 then
        state.status = "ripgrep не найден"
        state.refilter()
        return
      end
      local cmd = {
        "rg",
        "--vimgrep",
        "--smart-case",
        "--hidden",
        "--glob",
        "!.git/**",
        "--max-count",
        "50",
        "--max-columns",
        "300",
        "--no-messages",
        "-e",
        query,
        ".",
      }
      if scope.id == "filesystem" then
        for _, prefix in ipairs(cfg.files.filesystem_excludes) do
          cmd[#cmd + 1] = "--glob"
          cmd[#cmd + 1] = "!" .. prefix:gsub("^/", "") .. "/**"
        end
      end
      local job
      local ok, spawn_err = pcall(function()
        job = vim.system(cmd, {
          cwd = root,
          text = true,
          timeout = cfg.grep_timeout,
        }, function(res)
          vim.schedule(function()
            if state.track_job then
              state.track_job(job, false)
            end
            if not state.active or state.closing or state.grep_token ~= token then
              return
            end
            state.grep_job = nil
            local out = res.stdout or ""
            if out ~= "" then
              state.raw = parse_grep(out, root, query)
              state.status = nil
            elseif res.code == 1 then
              state.raw = {}
              state.status = nil
            else
              state.raw = {}
              state.status = "rg: " .. (res.stderr or ("exit " .. tostring(res.code)))
            end
            state.refilter()
          end)
        end)
      end)
      if not ok then
        state.status = "не удалось запустить rg: " .. tostring(spawn_err)
        state.refilter()
        return
      end
      state.grep_job = job
      if state.track_job then
        state.track_job(job, true)
      end
    end, cfg.debounce)
  end,
}

-- ── Lines ────────────────────────────────────────────────────────────────

P.lines = {
  title = "Lines",
  action = function(state, entry)
    actions.goto_line(entry.data.lnum)(state)
  end,
  load = function(state, done)
    local buf = state.origin_buf
    if not (buf and vim.api.nvim_buf_is_valid(buf)) then
      done({})
      return
    end
    local count = math.min(vim.api.nvim_buf_line_count(buf), cfg.max_lines)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, count, false)
    local entries = {}
    for i, line in ipairs(lines) do
      local text = truncate(line, 300)
      if text ~= "" then
        local prefix = string.format("%d: ", i)
        entries[#entries + 1] = {
          value = text,
          display = prefix .. text,
          match_offset = #prefix,
          dim_prefix = #prefix,
          data = { lnum = i },
        }
      end
    end
    done(entries)
  end,
}

-- ── Help ─────────────────────────────────────────────────────────────────

local help_cache

local function help_tags()
  if help_cache then
    return help_cache
  end
  local tags, seen = {}, {}
  local tagfiles = vim.api.nvim_get_runtime_file("doc/tags", true)
  for _, tagfile in ipairs(tagfiles) do
    local ok, lines = pcall(vim.fn.readfile, tagfile)
    if ok then
      for _, line in ipairs(lines) do
        if not vim.startswith(line, "!_TAG_") then
          local name = line:match("^([^\t]+)\t[^\t]+\t")
          if name and not seen[name] then
            seen[name] = true
            tags[#tags + 1] = name
          end
        end
      end
    end
  end
  help_cache = tags
  return tags
end

P.help = {
  title = "Help",
  action = function(state, entry)
    actions.open_help(entry.data.tag)(state)
  end,
  load = function(_, done)
    local entries = {}
    for _, tag in ipairs(help_tags()) do
      entries[#entries + 1] = {
        value = tag,
        display = tag,
        data = { tag = tag },
      }
    end
    done(entries)
  end,
}

-- ── Keymaps ──────────────────────────────────────────────────────────────

local KEYMAP_MODES = { "n", "v", "x", "s", "o", "i", "l", "c", "t" }

P.keymaps = {
  title = "Keymaps",
  action = function(state, entry)
    actions.feed_keys(entry.data.lhs)(state)
  end,
  load = function(_, done)
    local entries = {}
    local seen = {}
    for _, mode in ipairs(KEYMAP_MODES) do
      local maps = vim.api.nvim_get_keymap(mode)
      for _, m in ipairs(maps) do
        local lhs = m.lhs or ""
        if
          lhs ~= ""
          and not vim.startswith(lhs, "<Plug>")
          and not vim.startswith(lhs, "<SNR>")
        then
          local key = mode .. "\0" .. lhs
          if not seen[key] then
            seen[key] = true
            local desc = m.desc
            if not desc or desc == "" then
              desc = (m.rhs or ""):gsub("\n", " ")
            end
            local display = string.format("[%s] %-22s %s", mode, lhs, desc)
            entries[#entries + 1] = {
              value = lhs .. " " .. desc,
              display = display,
              dim_prefix = #string.format("[%s] ", mode),
              data = { lhs = lhs, mode = mode },
            }
          end
        end
      end
    end
    table.sort(entries, function(a, b)
      return a.value < b.value
    end)
    done(entries)
  end,
}

-- ── Commands (центральный интерфейс) ─────────────────────────────────────

local COMMAND_ENTRIES = {
  { provider = "files", scope = "project", label = "Find Files (Project)", desc = "project files" },
  { provider = "files", scope = "launch", label = "Find Files (Launch)", desc = "launch directory" },
  { provider = "files", scope = "home", label = "Find Files (Home)", desc = "home directory" },
  { provider = "files", scope = "filesystem", label = "Find Files (Filesystem)", desc = "whole filesystem" },
  { provider = "directories", label = "Directories", desc = "jump to directories (current + zoxide)" },
  { provider = "buffers", label = "Buffers", desc = "open buffers" },
  { provider = "recent", label = "Recent Files", desc = "recently used files" },
  { provider = "grep", label = "Grep", desc = "search text" },
  { provider = "lines", label = "Lines", desc = "lines of current buffer" },
  { provider = "help", label = "Help", desc = "help tags" },
  { provider = "keymaps", label = "Keymaps", desc = "keyboard mappings" },
  { provider = "colors", label = "Colorscheme", desc = "switch theme" },
  { provider = "zoxide", label = "Zoxide", desc = "jump to directory" },
}

P.commands = {
  title = "Minibuffer",
  load = function(_, done)
    local entries = {}
    for _, item in ipairs(COMMAND_ENTRIES) do
      entries[#entries + 1] = {
        value = item.label .. " " .. item.desc,
        display = item.label,
        data = { provider = item.provider, scope_id = item.scope },
      }
    end
    done(entries)
  end,
}

-- ── Directories (быстрый переход по каталогам) ───────────────────────────

local function current_context_dir(bufnr)
  local ok_d, dired = pcall(require, "dired")
  if ok_d and dired and dired.get_state then
    local st = dired.get_state(bufnr or 0)
    if st and st.dir and st.dir ~= "" then return st.dir end
  end
  local name = vim.api.nvim_buf_get_name(bufnr or 0)
  if name ~= "" and not name:match("^dired://") then
    local dir = vim.fn.fnamemodify(name, ":p:h")
    if dir and dir ~= "" then return dir end
  end
  return vim.fn.getcwd()
end

local function dir_entries(root, query)
  local uv = vim.uv or vim.loop
  local entries = {}
  local seen = {}

  local function add(path, label, kind)
    if not path or path == "" or seen[path] then return end
    local st = uv.fs_stat(path)
    if not st or st.type ~= "directory" then return end
    seen[path] = true
    entries[#entries + 1] = {
      value = (label or path) .. " " .. path,
      display = label or path,
      dim_prefix = kind == "action" and 0 or nil,
      data = { path = path, dir = true, kind = kind or "dir" },
    }
  end

  add(vim.fs.dirname(root) or root, "..  (parent)", "action")
  add(root, ".   (current)", "action")

  -- Direct child directories
  local handle = uv.fs_scandir(root)
  if handle then
    local names = {}
    while true do
      local name, typ = uv.fs_scandir_next(handle)
      if not name then break end
      local is_dir = typ == "directory"
      if not is_dir and typ == "link" then
        local st = uv.fs_stat(root .. "/" .. name)
        is_dir = st and st.type == "directory"
      end
      if is_dir and name:sub(1, 1) ~= "." then
        names[#names + 1] = name
      end
    end
    table.sort(names, function(a, b) return a:lower() < b:lower() end)
    for _, name in ipairs(names) do
      local p = (root == "/" and ("/" .. name) or (root .. "/" .. name))
      add(p, name .. "/", "child")
    end
  end

  -- Zoxide directories (fuzzy-jump) when query present or as extra options
  if vim.fn.executable("zoxide") == 1 then
    local cmd = { "zoxide", "query", "-l" }
    if query and query ~= "" then
      cmd = { "zoxide", "query", "-l", "--", query }
    end
    local ok, res = pcall(function() return vim.system(cmd, { text = true }):wait() end)
    if ok and res and res.code == 0 then
      local n = 0
      for line in (res.stdout or ""):gmatch("[^\r\n]+") do
        add(line, "z  " .. vim.fn.fnamemodify(line, ":~"), "zoxide")
        n = n + 1
        if n >= 80 then break end
      end
    end
  end

  return entries
end

P.directories = {
  title = "Directories",
  filter = true,
  initial_status = "Каталоги текущей области…",
  title_fn = function(state)
    local root = state.dir_root or "?"
    return "Directories [" .. vim.fn.fnamemodify(root, ":~") .. "]"
  end,
  load = function(state, done)
    local root = current_context_dir(state.origin_buf)
    state.dir_root = root
    state.raw = dir_entries(root, "")
    state.title = "Directories [" .. vim.fn.fnamemodify(root, ":~") .. "]"
    done(state.raw)
  end,
  on_query = function(state, query)
    local root = state.dir_root or current_context_dir(state.origin_buf)
    -- Always refresh zoxide results for query, keep children visible via filter
    state.raw = dir_entries(root, query)
    state.refilter()
  end,
  action = function(state, entry)
    local path = entry.data and entry.data.path
    if not path then return end
    vim.schedule(function()
      local ok_d, dired = pcall(require, "dired")
      if ok_d and dired and dired.open then
        dired.open(path)
      else
        pcall(vim.cmd, "edit " .. vim.fn.fnameescape(path))
      end
    end)
  end,
}

-- ── Clipboard (несколько файлов из системного буфера) ────────────────────

P.clipboard = {
  title = "Clipboard",
  load = function(state, done)
    done(state.clipboard_entries or {})
  end,
  action = function(state, entry)
    actions.edit_file(entry.data.path)(state)
  end,
}

-- ── Colorscheme ──────────────────────────────────────────────────────────

P.colors = {
  title = "Colorschemes",
  action = function(_, entry)
    local name = entry.data.name
    local ok, err = pcall(vim.cmd.colorscheme, name)
    if not ok then
      vim.notify("minibuffer: " .. tostring(err), vim.log.levels.ERROR)
    end
  end,
  load = function(_, done)
    local names = vim.fn.getcompletion("", "color")
    local entries = {}
    for _, name in ipairs(names) do
      entries[#entries + 1] = { value = name, display = name, data = { name = name } }
    end
    table.sort(entries, function(a, b) return a.value < b.value end)
    done(entries)
  end,
}

-- ── Zoxide ───────────────────────────────────────────────────────────────

P.zoxide = {
  title = "Zoxide",
  initial_status = "Loading zoxide…",
  action = function(_, entry)
    local path = entry.data.path
    vim.schedule(function()
      local ok, err = pcall(vim.api.nvim_set_current_dir, path)
      if not ok then
        vim.notify("minibuffer: " .. tostring(err), vim.log.levels.ERROR)
      else
        vim.notify("minibuffer: cwd = " .. path, vim.log.levels.INFO)
      end
    end)
  end,
  load = function(state, done)
    if vim.fn.executable("zoxide") ~= 1 then
      done(nil, "zoxide не найден")
      return
    end
    local job
    job = vim.system({ "zoxide", "query", "-l" }, { text = true }, function(res)
      vim.schedule(function()
        if state.track_job then state.track_job(job, false) end
        if not state.active or state.closing then return end
        if res.code ~= 0 then
          done(nil, "zoxide: " .. (res.stderr or ("exit " .. tostring(res.code))))
          return
        end
        local entries = {}
        for line in (res.stdout or ""):gmatch("[^\r\n]+") do
          entries[#entries + 1] = {
            value = line,
            display = vim.fn.fnamemodify(line, ":~"),
            data = { path = line },
          }
        end
        done(entries)
      end)
    end)
    if state.track_job then state.track_job(job, true) end
  end,
}

-- ── Git (Magit-like status) ─────────────────────────────────────────────

P.git = {
  title = "Git",
  action = function(state, entry)
    local action = entry.data and entry.data.action
    if action == "status" then
      vim.schedule(function()
        local ok, git = pcall(require, "git")
        if ok and git and git.open then git.open() end
      end)
    elseif action == "log" then
      vim.schedule(function()
        local ok, git = pcall(require, "git")
        if ok and git and git.open then
          git.open()
          local st = git.get_state()
          if st then require("git.actions").log(git, st) end
        end
      end)
    elseif action == "branches" then
      vim.schedule(function()
        local ok, git = pcall(require, "git")
        if ok and git and git.open then
          git.open()
          local st = git.get_state()
          if st then require("git.actions").branch(git, st) end
        end
      end)
    elseif action == "stash" then
      vim.schedule(function()
        local ok, git = pcall(require, "git")
        if ok and git and git.open then
          git.open()
          local st = git.get_state()
          if st then require("git.actions").stash(git, st) end
        end
      end)
    end
  end,
  load = function(_, done)
    done({
      { value = "status", display = "Git status (Magit-like)", data = { action = "status" } },
      { value = "log", display = "Git log", data = { action = "log" } },
      { value = "branches", display = "Git branches / checkout", data = { action = "branches" } },
      { value = "stash", display = "Git stash", data = { action = "stash" } },
    })
  end,
}

--- Сбросить кэши (используется командами при необходимости).
function M.invalidate()
  files_cache = {}
  help_cache = nil
end

return M
'';
}
