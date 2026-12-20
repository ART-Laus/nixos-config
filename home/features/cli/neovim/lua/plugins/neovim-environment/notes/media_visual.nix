{ ... }:
{
  home.file.".config/nvim/lua/notes/media_visual.lua".text = ''
-- notes/media_visual.lua — renderer facade for the Notes media layer.
-- Owns the media anchor, decodes media into raw RGB and delegates drawing to
-- the selected renderer backend (kitty / alacritty / fallback). It never
-- controls playback: that stays in notes.media_player.
-- Selection: cfg.media.renderer = "auto" | "kitty" | "alacritty" | "fallback".

local M = {}
local api = vim.api
local cfg = require("notes.config")

local ns = api.nvim_create_namespace("notes_media_visual")
local BLOCK = vim.fn.nr2char(0x2584)

M.order = { "kitty", "alacritty", "fallback" }

local REGISTRY = {
  kitty = "notes.media_renderer_kitty",
  alacritty = "notes.media_renderer_alacritty",
  fallback = "notes.media_renderer_fallback",
}

local backend, backend_name, backend_error
local failed, disabled, notified, depth = {}, false, false, 0
local current

-- ── backend selection ─────────────────────────────────────────────────────

function M.register(name, mod)
  REGISTRY[name] = mod
  if not vim.tbl_contains(M.order, name) then table.insert(M.order, name) end
  M.reset_backend()
end

function M.reset_backend()
  backend, backend_name, backend_error = nil, nil, nil
  failed, disabled, notified, depth = {}, false, false, 0
end

local function resolve(name)
  local mod = REGISTRY[name]
  if not mod then return nil, "неизвестный renderer: " .. tostring(name) end
  if type(mod) == "table" then return mod end
  local ok, b = pcall(require, mod)
  if not ok then return nil, "renderer " .. name .. " не загружается: " .. tostring(b) end
  return b
end

--- Pick a backend without caching. Returns name, reason (reason is a warning
--- when allow_fallback downgraded a manual request).
function M.select(opts)
  opts = opts or {}
  local media_cfg = cfg.media or {}
  local want = opts.renderer or media_cfg.renderer or "auto"
  if want ~= "auto" then
    local b, err = resolve(want)
    if not b then return nil, err end
    local ok, reason = b.available()
    if ok then return want end
    if media_cfg.allow_fallback then
      local name, auto_reason = M.select({ renderer = "auto" })
      if name then
        return name, string.format("renderer %s недоступен (%s) — включён %s",
          want, tostring(reason or "unknown"), name)
      end
      return nil, auto_reason
    end
    return nil, string.format("renderer %s недоступен: %s", want, tostring(reason or "unknown"))
  end
  for _, name in ipairs(M.order) do
    if not failed[name] then
      local b = resolve(name)
      if b then
        local ok = b.available()
        if ok then return name end
      end
    end
  end
  return nil, "нет доступного renderer"
end

function M.detect()
  local name, reason = M.select()
  return name, reason
end

local function fail(err)
  local media_cfg = cfg.media or {}
  vim.notify("Notes: renderer " .. tostring(backend_name) .. " ошибка: " .. tostring(err),
    vim.log.levels.WARN)
  if backend_name then failed[backend_name] = true end
  backend, backend_name = nil, nil
  if media_cfg.renderer and media_cfg.renderer ~= "auto" and not media_cfg.allow_fallback then
    disabled = true
    backend_error = "renderer " .. media_cfg.renderer .. " отключён после ошибки"
  end
end

function M.backend()
  if disabled then return nil end
  if backend then return backend end
  if depth > 3 then return nil end
  depth = depth + 1
  local name, reason = M.select()
  backend_error = reason
  if not name then
    depth = depth - 1
    return nil
  end
  local b, err = resolve(name)
  if not b then
    backend_error = err
    depth = depth - 1
    return nil
  end
  backend, backend_name = b, name
  local ok, serr = pcall(b.setup, b)
  if not ok then
    fail(serr)
    local again = M.backend()
    depth = depth - 1
    return again
  end
  if reason then vim.notify("Notes: " .. reason, vim.log.levels.WARN) end
  depth = depth - 1
  return backend
end

function M.backend_name()
  if backend then return backend_name end
  local name = M.select()
  return name
end

local function no_backend()
  if notified then return end
  notified = true
  vim.notify("Notes: визуальный backend недоступен (" .. tostring(backend_error or "нет")
    .. ") — аудио и статус работают", vim.log.levels.WARN)
end

local function dispatch(media, method)
  local b = M.backend()
  if not b then
    no_backend()
    return false
  end
  local fn = b[method]
  if type(fn) ~= "function" then return false end
  if method == "render" or method == "update" then
    if b.supports and not b.supports(media.kind) then return false end
  end
  local ok, err = pcall(fn, b, media)
  if not ok then
    fail(err)
    return false
  end
  return true
end

-- ── shared geometry / decoding ────────────────────────────────────────────

local function fit(buf, w, h)
  local win = vim.fn.bufwinid(buf)
  if win < 0 then return nil end
  local info = vim.fn.getwininfo(win)[1]
  if not info then return nil end
  local opts = cfg.media or {}
  if not w or not h or w <= 0 or h <= 0 then return nil end
  local max_cols = math.min(opts.visual_width or 72, math.min(vim.o.columns, info.width) - info.textoff - 1)
  local max_rows = math.min(opts.visual_height or 22, info.height - 3)
  if max_cols <= 0 or max_rows <= 0 then return nil end
  local scale = math.min(1, max_cols / w, max_rows * 2 / h)
  if scale <= 0 then return nil end
  return math.max(1, math.floor(w * scale + 0.5)), math.max(1, math.floor(h * scale / 2 + 0.5))
end

-- mpv vo_tct.c: every line ends in an SGR reset, a newline terminates a frame.
-- Accept only RGB pairs and lower half blocks; ignore cursor/terminal codes.
local function decode_tct(frame)
  local pixels, w = {}, nil
  local pair = "\27%[48;2;(%d+);(%d+);(%d+)m\27%[38;2;(%d+);(%d+);(%d+)m" .. BLOCK
  for row in frame:gmatch("(.-)\27%[0m") do
    local top, bottom = {}, {}
    for r, g, b, x, y, z in row:gmatch(pair) do
      top[#top + 1] = string.char(r, g, b)
      bottom[#bottom + 1] = string.char(x, y, z)
    end
    if #top > 0 then
      if w and w ~= #top then return nil end
      w = #top
      pixels[#pixels + 1] = table.concat(top)
      pixels[#pixels + 1] = table.concat(bottom)
    end
  end
  if not w then return nil end
  return table.concat(pixels), w, #pixels
end

local function descriptor()
  local s = current
  if not s or not api.nvim_buf_is_valid(s.buf) then return nil end
  local mark = api.nvim_buf_get_extmark_by_id(s.buf, ns, s.id, {})
  if #mark == 0 then return nil end
  local cols, rows = fit(s.buf, s.width, s.height)
  return {
    id = s.id,
    buf = s.buf,
    row = mark[1],
    col = mark[2],
    anchor = { buf = s.buf, ns = ns, id = s.id, row = mark[1], col = mark[2] },
    path = s.path,
    kind = s.kind,
    target = s.target,
    width = s.width,
    height = s.height,
    frame = s.frame,
    cols = cols,
    rows = rows,
    hidden = s.hidden,
  }
end

local function draw()
  local d = descriptor()
  if not d then return false end
  if d.hidden then return dispatch(d, "clear") end
  local b = M.backend()
  if not b then no_backend(); return false end
  if b.supports and not b.supports(d.kind) then return false end
  local caps = (type(b.capabilities) == "function" and b.capabilities()) or {}
  if not d.frame and caps.graphics ~= false then return false end
  local ok, err = pcall(b.render, b, d)
  if not ok then fail(err); return false end
  return true
end

-- ── public API (used by notes.media) ──────────────────────────────────────

function M.ns_id() return ns end

function M.visible() return current end

function M.position()
  if not current then return nil end
  return api.nvim_buf_get_extmark_by_id(current.buf, ns, current.id, {})
end

function M.show(buf, row, col, path, kind)
  M.hide()
  if not api.nvim_buf_is_valid(buf) then return end
  local id = api.nvim_buf_set_extmark(buf, ns, row, col, {})
  current = { buf = buf, row = row, col = col, path = path, kind = kind, id = id, hidden = false }
  local b = M.backend()
  if not b then
    no_backend()
    return
  end
  local caps = (type(b.capabilities) == "function" and b.capabilities()) or {}
  if caps.graphics == false then
    draw()
    return
  end
  if kind == "video" then return end
  -- One bounded PPM frame carries dimensions and raw RGB, no temp files.
  local ok, job = pcall(vim.system, { "ffmpeg", "-v", "error", "-nostdin", "-protocol_whitelist", "file,pipe",
    "-i", path, "-frames:v", "1", "-vf", "scale=96:64:force_original_aspect_ratio=decrease",
    "-f", "image2pipe", "-vcodec", "ppm", "pipe:1" }, { timeout = 10000 }, vim.schedule_wrap(function(r)
    if current == nil or current.id ~= id then return end
    current.job = nil
    local raw = r.stdout or ""
    local w, h, start = raw:match("^P6\n(%d+) (%d+)\n255\n()")
    if r.code ~= 0 or not start or #raw - start + 1 ~= w * h * 3 then
      M.hide()
      vim.notify("Notes: не удалось прочитать " .. path .. " " .. (r.stderr or ""):sub(1, 160),
        vim.log.levels.WARN)
      return
    end
    current.width, current.height, current.frame = tonumber(w), tonumber(h), raw:sub(start)
    draw()
  end))
  if ok then
    current.job = job
  else
    M.hide()
    vim.notify("Notes: " .. tostring(job), vim.log.levels.ERROR)
  end
end

function M.video(path, frame)
  local s = current
  if not s or s.kind ~= "video" or s.path ~= path then return end
  local data, w, h = decode_tct(frame)
  if not data then return end
  s.frame, s.width, s.height = data, w, h
  draw()
end

function M.conceal(hidden)
  local s = current
  if not s then return end
  s.hidden = hidden and true or false
  draw()
end

function M.refresh()
  if current then draw() end
end

function M.reset_colors()
  local b = backend
  if b and type(b.reset_colors) == "function" then pcall(b.reset_colors, b) end
  M.refresh()
end

function M.hide()
  local s = current
  current = nil
  if not s then return end
  if s.job and not s.job:is_closing() then pcall(function() s.job:kill(9) end) end
  local mark = api.nvim_buf_is_valid(s.buf) and api.nvim_buf_get_extmark_by_id(s.buf, ns, s.id, {}) or {}
  if backend and #mark > 0 then
    pcall(backend.clear, backend, {
      id = s.id, buf = s.buf, kind = s.kind, path = s.path,
      anchor = { buf = s.buf, ns = ns, id = s.id, row = mark[1], col = mark[2] },
    })
  end
  if api.nvim_buf_is_valid(s.buf) then api.nvim_buf_clear_namespace(s.buf, ns, 0, -1) end
end

function M.cleanup()
  local b = backend
  M.hide()
  if b and type(b.cleanup) == "function" then pcall(b.cleanup, b) end
  backend, backend_name = nil, nil
end

return M

'';
}
