# neovim_environment/dired/clipboard.nix — интеграция Dired с системным clipboard.
{ ... }:
{
  home.file.".config/nvim/lua/dired/clipboard.lua".text = ''
-- dired/clipboard.lua — чтение и запись путей/файлов через системный clipboard
-- (Wayland wl-copy/wl-paste, X11 xclip/xsel, fallback на регистр "+").
-- Строки clipboard обрабатываются только как данные, без shell.

local M = {}

local uv = vim.uv or vim.loop
local internal_yank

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

local function percent_encode_path(path)
  return (path:gsub("([^%w%-%._~/:])", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

local function path_to_uri(path)
  return "file://" .. percent_encode_path(path)
end

local function uri_to_path(uri)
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

local function detect_read_backend()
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

local function detect_write_backend()
  if vim.env.WAYLAND_DISPLAY and executable("wl-copy") then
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

local function run_async(cmd, stdin_text, cb)
  local ok, err = pcall(function()
    return vim.system(cmd, { text = true, stdin = stdin_text, timeout = 2500 }, function(res)
      vim.schedule(function()
        if cb then
          cb(res or { code = -1 })
        end
      end)
    end)
  end)
  if not ok and cb then
    vim.schedule(function()
      cb({ code = -1, stderr = tostring(err) })
    end)
  end
end

--- Записать список путей в системный clipboard как текст.
function M.write_paths(paths, cb)
  local text = table.concat(paths, "\n")
  pcall(vim.fn.setreg, "+", text)
  internal_yank = nil

  local backend = detect_write_backend()
  if backend == "wl" then
    run_async({ "wl-copy" }, text, function(res)
      if cb then cb(res.code == 0, res.stderr) end
    end)
  elseif backend == "xclip" then
    run_async({ "xclip", "-selection", "clipboard" }, text, function(res)
      if cb then cb(res.code == 0, res.stderr) end
    end)
  elseif backend == "xsel" then
    run_async({ "xsel", "--clipboard", "--input" }, text, function(res)
      if cb then cb(res.code == 0, res.stderr) end
    end)
  else
    if cb then cb(true, nil) end
  end
end

--- Скопировать файлы (URI-list + внутренний буфер) для вставки в Dired или другие приложения.
function M.yank_files(paths, cb)
  internal_yank = vim.deepcopy(paths)
  local uris = {}
  for _, p in ipairs(paths) do
    uris[#uris + 1] = path_to_uri(p)
  end
  local uri_text = table.concat(uris, "\n") .. "\n"
  local plain_text = table.concat(paths, "\n")
  pcall(vim.fn.setreg, "+", plain_text)

  local backend = detect_write_backend()
  if backend == "wl" then
    run_async({ "wl-copy", "--type", "text/uri-list" }, uri_text, function(res)
      if cb then cb(res.code == 0, res.stderr) end
    end)
  elseif backend == "xclip" then
    run_async({ "xclip", "-selection", "clipboard", "-t", "text/uri-list" }, uri_text, function(res)
      if cb then cb(res.code == 0, res.stderr) end
    end)
  elseif backend == "xsel" then
    run_async({ "xsel", "--clipboard", "--input" }, plain_text, function(res)
      if cb then cb(res.code == 0, res.stderr) end
    end)
  else
    if cb then cb(true, nil) end
  end
end

local function parse_paths_from_text(mime, text)
  local m = tostring(mime or ""):lower()
  local lines = split_lines(text)
  local start = 1
  if m == "x-special/gnome-copied-files" then
    local first = trim(lines[1] or ""):lower()
    if first == "copy" or first == "cut" then
      start = 2
    end
  end

  local paths = {}
  for i = start, #lines do
    local line = trim(lines[i])
    if line ~= "" and line:sub(1, 1) ~= "#" then
      local p = uri_to_path(line)
      if not p then
        p = line:match('^"(.*)"$') or line:match("^'(.*)'$") or line
        if p == "~" or p:sub(1, 2) == "~/" then
          p = vim.fn.expand(p)
        end
      end
      if p:sub(1, 1) == "/" then
        local ok, st = pcall(uv.fs_lstat, p)
        if ok and st then
          paths[#paths + 1] = p
        end
      end
    end
  end
  return paths
end

--- Прочитать список существующих файлов/каталогов из системного clipboard или внутреннего буфера.
function M.read_files(cb)
  local backend = detect_read_backend()
  if backend == "register" then
    local ok, text = pcall(vim.fn.getreg, "+")
    local paths = (ok and text ~= "") and parse_paths_from_text("text/plain", text) or {}
    if #paths == 0 and internal_yank and #internal_yank > 0 then
      paths = vim.deepcopy(internal_yank)
    end
    cb(paths)
    return
  end

  local function read_plain()
    local cmd
    if backend == "wl" then
      cmd = { "wl-paste", "--no-newline", "--type", "text/plain" }
    elseif backend == "xclip" then
      cmd = { "xclip", "-selection", "clipboard", "-t", "text/plain", "-o" }
    else
      cmd = { "xsel", "--clipboard", "--output" }
    end
    run_async(cmd, nil, function(res)
      local paths = (res.code == 0 and res.stdout ~= "") and parse_paths_from_text("text/plain", res.stdout) or {}
      if #paths == 0 and internal_yank and #internal_yank > 0 then
        paths = vim.deepcopy(internal_yank)
      end
      cb(paths)
    end)
  end

  local function try_uri(types)
    local chosen
    for _, t in ipairs(types) do
      local lt = trim(t):lower()
      if lt == "x-special/gnome-copied-files" then
        chosen = t
        break
      elseif lt == "text/uri-list" then
        chosen = t
      end
    end
    if not chosen then
      read_plain()
      return
    end
    local cmd
    if backend == "wl" then
      cmd = { "wl-paste", "--no-newline", "--type", chosen }
    else
      cmd = { "xclip", "-selection", "clipboard", "-t", chosen, "-o" }
    end
    run_async(cmd, nil, function(res)
      if res.code == 0 and res.stdout and res.stdout ~= "" then
        local paths = parse_paths_from_text(chosen, res.stdout)
        if #paths > 0 then
          cb(paths)
          return
        end
      end
      read_plain()
    end)
  end

  if backend == "wl" then
    run_async({ "wl-paste", "--list-types" }, nil, function(res)
      try_uri(res.code == 0 and split_lines(res.stdout) or {})
    end)
  elseif backend == "xclip" then
    run_async({ "xclip", "-selection", "clipboard", "-t", "TARGETS", "-o" }, nil, function(res)
      try_uri(res.code == 0 and split_lines(res.stdout) or {})
    end)
  else
    read_plain()
  end
end

return M
'';
}
