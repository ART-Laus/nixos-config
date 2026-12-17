# neovim_environment/minibuffer/clipboard.nix — компонент Minibuffer.
# Lua-код встроен дословно: содержимое развёртываемого файла
# .config/nvim/lua/minibuffer/clipboard.lua не изменилось ни на байт.
{ ... }:
{
  home.file.".config/nvim/lua/minibuffer/clipboard.lua".text = ''
-- minibuffer/clipboard.lua — чтение системного clipboard и разбор форматов.
--
-- Поддерживаются Wayland (wl-paste), X11 (xclip/xsel) и fallback на регистр
-- "+" Neovim. Содержимое clipboard рассматривается только как данные:
-- никакие строки не передаются shell и не исполняются.

local M = {}

local uv = vim.uv or vim.loop

local function executable(name)
  return vim.fn.executable(name) == 1
end

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function split_lines(text)
  local lines = {}
  text = tostring(text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  for line in (text .. "\n"):gmatch("(.-)\n") do
    lines[#lines + 1] = line
  end
  return lines
end

local function percent_decode(s)
  return (tostring(s or ""):gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

local function unquote(s)
  local q = s:match('^"(.*)"$') or s:match("^'(.*)'$")
  return q or s
end

local function file_uri_to_path(uri)
  if type(uri) ~= "string" then
    return nil
  end
  local s = trim(uri)
  local rest
  if s:sub(1, 7):lower() == "file://" then
    rest = s:sub(8)
    if rest:sub(1, 1) ~= "/" then
      local slash = rest:find("/", 1, true)
      if not slash then
        return nil
      end
      rest = rest:sub(slash)
    end
  elseif s:sub(1, 5):lower() == "file:" then
    rest = s:sub(6)
  else
    return nil
  end
  if rest == "" then
    return nil
  end
  return percent_decode(rest)
end

local function expand_path(path)
  path = unquote(trim(path))
  if path == "~" then
    return vim.fn.expand("~")
  elseif path:sub(1, 2) == "~/" then
    return vim.fn.expand("~") .. path:sub(2)
  end
  return path
end

local function is_path_like(path)
  if path:sub(1, 1) == "/" then
    return true
  end
  return path == "~" or path:sub(1, 2) == "~/"
end

local function stat(path)
  local ok, st = pcall(uv.fs_stat, path)
  if ok then
    return st
  end
  return nil
end

local function classify_one(path)
  path = expand_path(path)
  if not stat(path) and path:find("\\", 1, true) then
    local alt = path:gsub("\\", "/")
    if alt ~= path and stat(alt) then
      path = alt
    end
  end
  local st = stat(path)
  local kind = "missing"
  if st then
    if st.type == "directory" then
      kind = "directory"
    elseif st.type == "file" then
      kind = "file"
    elseif st.type == "link" then
      kind = "link"
    else
      kind = st.type or "other"
    end
  end
  return { path = path, type = kind, exists = st ~= nil }
end

local function paths_result(paths, raw)
  local entries = {}
  for _, path in ipairs(paths) do
    entries[#entries + 1] = classify_one(path)
  end
  return { kind = "paths", entries = entries, text = raw }
end

local function parse_uri_list(text, gnome)
  local paths, others = {}, {}
  local lines = split_lines(text)
  local start = 1
  if gnome then
    local first = trim(lines[1] or ""):lower()
    if first == "copy" or first == "cut" then
      start = 2
    end
  end
  for i = start, #lines do
    local line = trim(lines[i])
    if line ~= "" and line:sub(1, 1) ~= "#" then
      local path = file_uri_to_path(line)
      if path then
        paths[#paths + 1] = path
      else
        others[#others + 1] = line
      end
    end
  end
  if #paths == 0 then
    if #others > 0 then
      return { kind = "text", text = table.concat(others, "\n") }
    end
    return { kind = "empty" }
  end
  return paths_result(paths, nil)
end

local function parse_plain(text)
  local raw = tostring(text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  local lines = split_lines(raw)
  local items = {}
  for _, line in ipairs(lines) do
    local item = trim(line)
    if item ~= "" then
      items[#items + 1] = item
    end
  end

  if #items == 0 then
    return { kind = "empty" }
  end

  if #items == 1 then
    local item = items[1]
    local uri_path = file_uri_to_path(item)
    local path = uri_path or expand_path(unquote(item))
    if uri_path or is_path_like(path) then
      return paths_result({ path }, raw)
    end
    return { kind = "text", text = item }
  end

  local all_uris, all_paths = true, true
  for _, item in ipairs(items) do
    if not file_uri_to_path(item) then
      all_uris = false
    end
    if not is_path_like(expand_path(unquote(item))) then
      all_paths = false
    end
  end

  if all_uris then
    return parse_uri_list(table.concat(items, "\n"), false)
  end

  if all_paths then
    local paths = {}
    for _, item in ipairs(items) do
      paths[#paths + 1] = expand_path(unquote(item))
    end
    return paths_result(paths, raw)
  end

  local clean = raw:gsub("^\n+", ""):gsub("\n+$", "")
  return { kind = "text", text = clean }
end

--- Разобрать содержимое выбранного MIME-типа.
function M.parse(mime, text)
  local m = tostring(mime or ""):lower()
  if m == "x-special/gnome-copied-files" then
    return parse_uri_list(text, true)
  elseif m == "text/uri-list" then
    return parse_uri_list(text, false)
  end
  return parse_plain(text)
end

-- Публичные функции для тестов и повторного использования.
M.parse_plain = parse_plain
M.parse_uri_list = function(text)
  return parse_uri_list(text, false)
end
M.parse_gnome = function(text)
  return parse_uri_list(text, true)
end
M.uri_to_path = file_uri_to_path
M.percent_decode = percent_decode
M.expand_path = expand_path
M.classify = classify_one

-- ─────────────────────────────────────────────────────────────────────────
-- Системный backend
-- ─────────────────────────────────────────────────────────────────────────

local function run(cmd, cb)
  local ok, err = pcall(function()
    return vim.system(cmd, { text = true, timeout = 2500 }, function(res)
      vim.schedule(function()
        cb(res or { code = -1 })
      end)
    end)
  end)
  if not ok then
    vim.schedule(function()
      cb({ code = -1, stderr = tostring(err) })
    end)
  end
end

local function parse_type_list(out)
  local types = {}
  for _, line in ipairs(split_lines(out)) do
    local t = trim(line)
    if t ~= "" then
      types[#types + 1] = t
    end
  end
  return types
end

local function detect_backend()
  if vim.env.WAYLAND_DISPLAY and executable("wl-paste") then
    return "wl"
  end
  if vim.env.DISPLAY and executable("xclip") then
    return "xclip"
  end
  if vim.env.DISPLAY and executable("xsel") then
    return "xsel"
  end
  return "register"
end

local function read_types(backend, cb)
  if backend == "wl" then
    run({ "wl-paste", "--list-types" }, function(res)
      cb(res.code == 0 and parse_type_list(res.stdout) or {})
    end)
  elseif backend == "xclip" then
    run({ "xclip", "-selection", "clipboard", "-t", "TARGETS", "-o" }, function(res)
      cb(res.code == 0 and parse_type_list(res.stdout) or {})
    end)
  else
    cb({ "text/plain" })
  end
end

local function order_types(types)
  local priority = {
    ["x-special/gnome-copied-files"] = 10,
    ["text/uri-list"] = 20,
    ["text/plain;charset=utf-8"] = 30,
    ["utf8_string"] = 40,
    ["text/plain"] = 50,
    ["string"] = 60,
    ["text"] = 70,
  }
  local list = {}
  for _, t in ipairs(types) do
    local lt = t:lower()
    local p = priority[lt]
    if not p then
      if lt:find("text/plain", 1, true) then
        p = 55
      elseif lt:find("utf8_string", 1, true) then
        p = 45
      end
    end
    if p then
      list[#list + 1] = { mime = t, prio = p }
    end
  end
  table.sort(list, function(a, b)
    return a.prio < b.prio
  end)
  local out = {}
  for _, item in ipairs(list) do
    out[#out + 1] = item.mime
  end
  if #out == 0 then
    out[1] = "text/plain"
  end
  return out
end

local function read_type(backend, mime, cb)
  local cmd
  if backend == "wl" then
    cmd = { "wl-paste", "--no-newline", "--type", mime }
  elseif backend == "xclip" then
    cmd = { "xclip", "-selection", "clipboard", "-t", mime, "-o" }
  else
    cmd = { "xsel", "--clipboard", "--output" }
  end
  run(cmd, function(res)
    if res.code == 0 then
      cb(true, res.stdout or "")
    else
      cb(false, res.stderr or ("exit " .. tostring(res.code)))
    end
  end)
end

local function read_register(cb)
  local ok, text = pcall(vim.fn.getreg, "+")
  if not ok then
    cb({ kind = "error", message = "clipboard: " .. tostring(text) })
    return
  end
  if text == "" then
    local ok2, text2 = pcall(vim.fn.getreg, "*")
    if ok2 and text2 ~= "" then
      text = text2
    else
      cb({ kind = "empty" })
      return
    end
  end
  cb(parse_plain(text))
end

--- Прочитать clipboard асинхронно и вернуть разобранный результат.
--- cb({ kind = "text"|"paths"|"empty"|"error", ... })
function M.read(cb)
  local backend = detect_backend()
  if backend == "register" then
    read_register(cb)
    return
  end

  read_types(backend, function(types)
    local candidates = order_types(types)
    local index = 0
    local saw_empty = false

    local function try_next()
      index = index + 1
      local mime = candidates[index]
      if not mime then
        if saw_empty then
          cb({ kind = "empty" })
        else
          cb({ kind = "error", message = "clipboard: no readable text in selection" })
        end
        return
      end
      read_type(backend, mime, function(ok, text)
        if ok and text and text ~= "" then
          cb(M.parse(mime, text))
        else
          if ok then
            saw_empty = true
          end
          try_next()
        end
      end)
    end

    try_next()
  end)
end

--- Доступен ли системный backend (для диагностики/тестов).
function M.backend()
  return detect_backend()
end

return M
'';
}
