{ ... }:
{
  home.file.".config/nvim/lua/notes/media_renderer_kitty.lua".text = ''
-- notes/media_renderer_kitty.lua — Kitty Graphics Protocol renderer.
-- Images and video frames are transmitted as raw RGB (f=24, direct) and shown
-- through Unicode placeholders (U=1 virtual placement + U+10EEEE cells), so the
-- picture is anchored to the note text and follows scroll/resize automatically.
-- Playback is NOT handled here: frames arrive from notes.media_player.
-- Protocol reference: https://sw.kovidgoyal.net/kitty/graphics-protocol/

local M = {}
local api = vim.api
local cfg = require("notes.config")
local uv = vim.uv or vim.loop

local ESC = string.char(27)
local ST = ESC .. string.char(92)
local CHUNK = 4096
local PLACEHOLDER = 0x10EEEE
local MAX_ID = 0xFFFF00

-- kitty gen/rowcolumn-diacritics.txt (value 0 -> first entry).
local DIACRITICS = {}
for hex in ("305,30D,30E,310,312,33D,33E,33F,346,34A,34B,34C,350,351,352,357,35B,363,364,365,366,367,368,369,36A,36B,36C,36D,36E,36F,483,484,485,486,487,592,593,594,595,597,598,599,59C,59D,59E,59F,5A0,5A1,5A8,5A9,5AB,5AC,5AF,5C4,610,611,612,613,614,615,616,617,657,658,659,65A,65B,65D,65E,6D6,6D7,6D8,6D9,6DA,6DB,6DC,6DF,6E0,6E1,6E2,6E4,6E7,6E8,6EB,6EC,730,732,733,735,736,73A,73D,73F,740,741,743,745,747,749,74A,7EB,7EC,7ED,7EE,7EF,7F0,7F1,7F3,816,817,818,819,81B,81C,81D,81E,81F,820,821,822,823,825,826,827,829,82A,82B,82C,82D,951,953,954,F82,F83,F86,F87,135D,135E,135F,17DD,193A,1A17,1A75,1A76,1A77,1A78,1A79,1A7A,1A7B,1A7C,1B6B,1B6D,1B6E,1B6F,1B70,1B71,1B72,1B73,1CD0,1CD1,1CD2,1CDA,1CDB,1CE0,1DC0,1DC1,1DC3,1DC4,1DC5,1DC6,1DC7,1DC8,1DC9,1DCB,1DCC,1DD1,1DD2,1DD3,1DD4,1DD5,1DD6,1DD7,1DD8,1DD9,1DDA,1DDB,1DDC,1DDD,1DDE,1DDF,1DE0,1DE1,1DE2,1DE3,1DE4,1DE5,1DE6,1DFE,20D0,20D1,20D4,20D5,20D6,20D7,20DB,20DC,20E1,20E7,20E9,20F0,2CEF,2CF0,2CF1,2DE0,2DE1,2DE2,2DE3,2DE4,2DE5,2DE6,2DE7,2DE8,2DE9,2DEA,2DEB,2DEC,2DED,2DEE,2DEF,2DF0,2DF1,2DF2,2DF3,2DF4,2DF5,2DF6,2DF7,2DF8,2DF9,2DFA,2DFB,2DFC,2DFD,2DFE,2DFF,A66F,A67C,A67D,A6F0,A6F1,A8E0,A8E1,A8E2,A8E3,A8E4,A8E5,A8E6,A8E7,A8E8,A8E9,A8EA,A8EB,A8EC,A8ED,A8EE,A8EF,A8F0,A8F1,AAB0,AAB2,AAB3,AAB7,AAB8,AABE,AABF,AAC1,FE20,FE21,FE22,FE23,FE24,FE25,FE26,10A0F,10A38,1D185,1D186,1D187,1D188,1D189,1D1AA,1D1AB,1D1AC,1D1AD,1D242,1D243,1D244"):gmatch("%x+") do DIACRITICS[#DIACRITICS + 1] = tonumber(hex, 16) end

M.name = "kitty"
M.ns = api.nvim_create_namespace("notes_media_kitty")
M.DIACRITICS = DIACRITICS

local next_id = 1
local images = {}
local marks = {}
local groups = {}
local tty

local function apc(control, payload)
  if payload == nil then return ESC .. "_G" .. control .. ST end
  return ESC .. "_G" .. control .. ";" .. payload .. ST
end

local function emit(data)
  if M._sink then return M._sink(data) end
  if not tty then
    local ok, handle = pcall(uv.new_tty, 1, false)
    if not ok or not handle then return false, "нет доступа к терминалу" end
    tty = handle
  end
  local ok, err = pcall(function() tty:write(data) end)
  if not ok then return false, tostring(err) end
  return true
end

local function write(data)
  local ok, err = emit(data)
  if not ok then error(err or "kitty: запись в терминал не удалась") end
end

local function allocate_id()
  local id = next_id
  next_id = next_id + 1
  if next_id > MAX_ID then next_id = 1 end
  return id
end

function M.capabilities()
  return { image = true, video = true, audio = false, graphics = true, cell = false, truecolor = true }
end

function M.supports(kind) return kind == "image" or kind == "video" end

--- Query action + DA1, as recommended by the protocol. Only used when the
--- environment hints at kitty but does not prove it.
function M.probe(timeout)
  timeout = timeout or 200
  if vim.fn.exists("##TermResponse") ~= 1 then return false, "Neovim не поддерживает TermResponse" end
  local seen
  local au = api.nvim_create_autocmd("TermResponse", {
    once = true,
    callback = function() seen = vim.v.termresponse end,
  })
  local ok = emit(apc("i=31,s=1,v=1,a=q,t=d,f=24", "AAAA") .. ESC .. "[c")
  if not ok then
    pcall(api.nvim_del_autocmd, au)
    return false, "нет доступа к терминалу"
  end
  vim.wait(timeout, function() return seen ~= nil end, 10)
  pcall(api.nvim_del_autocmd, au)
  if seen and tostring(seen):find("i=31", 1, true) then return true end
  return false, "терминал не ответил на graphics query"
end

function M.available()
  if not (vim.base64 and vim.base64.encode) then return false, "vim.base64 недоступен" end
  if not vim.o.termguicolors then return false, "нужен truecolor для кодирования image id" end
  if vim.env.TMUX or vim.env.STY then
    return false, "мультиплексор: passthrough графики не гарантирован"
  end
  if vim.env.KITTY_WINDOW_ID and vim.env.KITTY_WINDOW_ID ~= "" then return true end
  local term = vim.env.TERM or ""
  local prog = vim.env.TERM_PROGRAM or ""
  if term == "xterm-kitty" or prog == "kitty" then
    if (cfg.media or {}).probe == false then
      return false, "kitty не подтверждён (media.probe = false)"
    end
    return M.probe()
  end
  return false, "нет признаков Kitty Graphics Protocol"
end

--- Chunked direct transmission of raw RGB (control data only on first chunk).
function M.transmit(id, raw, width, height)
  local b64 = vim.base64.encode(raw)
  local head = string.format("a=t,f=24,t=d,i=%d,q=2,s=%d,v=%d", id, width, height)
  if b64 == "" then return apc(head .. ",m=0", "") end
  local out = {}
  local pos, total = 1, #b64
  while pos <= total do
    local chunk = b64:sub(pos, pos + CHUNK - 1)
    local last = (pos + CHUNK - 1) >= total
    local control = (pos == 1 and head or "") .. ",m=" .. (last and 0 or 1)
    if pos ~= 1 then control = "m=" .. (last and 0 or 1) end
    out[#out + 1] = apc(control, chunk)
    pos = pos + CHUNK
  end
  return table.concat(out)
end

function M.virtual_placement(id, cols, rows)
  return apc(string.format("a=p,U=1,i=%d,c=%d,r=%d,q=2", id, cols, rows))
end

function M.delete_image(id, free)
  return apc(string.format("a=d,d=%s,i=%d,q=2", free and "I" or "i", id))
end

function M.placeholder_cell(row, col)
  return vim.fn.nr2char(PLACEHOLDER)
    .. vim.fn.nr2char(DIACRITICS[row + 1] or DIACRITICS[1])
    .. vim.fn.nr2char(DIACRITICS[col + 1] or DIACRITICS[1])
end

function M.image_group(id)
  local name = groups[id]
  if not name then
    name = "NotesKittyImg" .. id
    api.nvim_set_hl(0, name, { fg = string.format("#%06X", id) })
    groups[id] = name
  end
  return name
end

local function drop_mark(media_id)
  local m = marks[media_id]
  if not m then return end
  marks[media_id] = nil
  if api.nvim_buf_is_valid(m.buf) then
    pcall(api.nvim_buf_del_extmark, m.buf, M.ns, m.id)
  end
end

local function drop_images(media_id)
  local ids = images[media_id]
  if not ids then return end
  images[media_id] = nil
  for _, id in ipairs(ids) do write(M.delete_image(id, true)) end
end

local function arg(a, b) if b ~= nil then return b end return a end

function M.render(self, media)
  media = arg(self, media)
  local a = media.anchor
  if not a or not api.nvim_buf_is_valid(a.buf) then return end
  local cols, rows = media.cols, media.rows
  if not cols or not rows or not media.frame or not media.width or not media.height then return end
  local mark = api.nvim_buf_get_extmark_by_id(a.buf, a.ns, a.id, {})
  if #mark == 0 then return end

  local id = allocate_id()
  write(M.transmit(id, media.frame, media.width, media.height))
  write(M.virtual_placement(id, cols, rows))

  local group = M.image_group(id)
  local grid = {}
  for y = 0, rows - 1 do
    local line = {}
    for x = 0, cols - 1 do line[x + 1] = { M.placeholder_cell(y, x), group } end
    grid[y + 1] = line
  end

  api.nvim_buf_set_extmark(a.buf, a.ns, mark[1], mark[2], { id = a.id, virt_lines = grid })

  local previous = images[media.id]
  images[media.id] = { ids = { id }, anchor = a }
  if previous and previous.ids then
    for _, old in ipairs(previous.ids) do
      if old ~= id then pcall(write, M.delete_image(old, true)) end
    end
  end
end

function M.update(self, media) return M.render(self, media) end

function M.clear(self, media)
  media = arg(self, media)
  if not media then return end
  local a = media.anchor
  if a and api.nvim_buf_is_valid(a.buf) then
    local mark = api.nvim_buf_get_extmark_by_id(a.buf, a.ns, a.id, {})
    if #mark > 0 then api.nvim_buf_set_extmark(a.buf, a.ns, mark[1], mark[2], { id = a.id }) end
  end
  local entry = images[media.id]
  if entry and entry.ids then
    for _, id in ipairs(entry.ids) do pcall(write, M.delete_image(id, true)) end
  end
  images[media.id] = nil
end

function M.clear_all()
  for _, entry in pairs(images) do
    if entry.ids then
      for _, id in ipairs(entry.ids) do pcall(write, M.delete_image(id, true)) end
    end
    local a = entry.anchor
    if a and api.nvim_buf_is_valid(a.buf) then
      local mark = api.nvim_buf_get_extmark_by_id(a.buf, a.ns, a.id, {})
      if #mark > 0 then api.nvim_buf_set_extmark(a.buf, a.ns, mark[1], mark[2], { id = a.id }) end
    end
  end
  images = {}
end

function M.setup() end

function M.cleanup()
  M.clear_all()
  groups = {}
  if tty then
    pcall(function() tty:close() end)
    tty = nil
  end
end

return M

'';
}
