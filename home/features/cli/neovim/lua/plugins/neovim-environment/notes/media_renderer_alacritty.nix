{ ... }:
{
  home.file.".config/nvim/lua/notes/media_renderer_alacritty.lua".text = ''
-- notes/media_renderer_alacritty.lua — character-cell renderer for terminals
-- without a graphics protocol (Alacritty). Truecolor Unicode half-blocks are
-- drawn as extmark virt_lines on the media anchor, so the picture scrolls with
-- the text, is clipped by the window and never touches buffer contents.
-- Renderer only draws; playback stays in notes.media_player.

local M = {}
local api = vim.api

local BLOCK = vim.fn.nr2char(0x2584)
local colors = {}
local drawn = {}

M.name = "alacritty"

function M.capabilities()
  return { image = true, video = true, audio = false, graphics = true, cell = true, truecolor = true }
end

function M.available()
  if vim.o.termguicolors then return true end
  local ct = vim.env.COLORTERM or ""
  if ct:match("truecolor") or ct:match("24bit") then return true end
  return false, "нужен truecolor (termguicolors или COLORTERM=truecolor)"
end

function M.supports(kind) return kind == "image" or kind == "video" end

function M.reset_colors() colors = {} end

-- Bound the number of global highlights, including during long video playback:
-- quantize to a 6x6x6 cube plus a gray ramp instead of one group per color.
local function color(r, g, b, layer)
  local function quant(v) return math.floor(v / 51 + 0.5) * 51 end
  local rgb = quant(r) * 65536 + quant(g) * 256 + quant(b)
  if math.max(r, g, b) - math.min(r, g, b) < 12 then
    rgb = math.floor(g / 17 + 0.5) * 17 * 65793
  end
  local id = rgb * 2 + (layer == "bg" and 1 or 0)
  if not colors[id] then
    local name = "NotesPixel" .. id
    api.nvim_set_hl(0, name, { [layer] = rgb })
    colors[id] = api.nvim_get_hl_id_by_name(name)
  end
  return colors[id]
end

local function sample(media, cols, rows, x, y, layer)
  local w, h = media.width, media.height
  local k = (math.floor(y * h / (rows * 2)) * w + math.floor(x * w / cols)) * 3 + 1
  local r, g, b = media.frame:byte(k, k + 2)
  return color(r, g, b, layer)
end

function M.render(self, media)
  if media == nil then media = self end
  local a = media.anchor
  if not a or not api.nvim_buf_is_valid(a.buf) then return end
  local cols, rows = media.cols, media.rows
  if not cols or not rows or not media.frame then return end
  local mark = api.nvim_buf_get_extmark_by_id(a.buf, a.ns, a.id, {})
  if #mark == 0 then return end
  local grid = {}
  for y = 0, rows - 1 do
    local line = {}
    for x = 0, cols - 1 do
      line[x + 1] = { BLOCK, { sample(media, cols, rows, x, y * 2, "bg"), sample(media, cols, rows, x, y * 2 + 1, "fg") } }
    end
    grid[y + 1] = line
  end
  api.nvim_buf_set_extmark(a.buf, a.ns, mark[1], mark[2], { id = a.id, virt_lines = grid })
  drawn[media.id] = { buf = a.buf, ns = a.ns, id = a.id }
end

function M.update(self, media) return M.render(self, media) end

function M.clear(self, media)
  if media == nil then media = self end
  local a = media and media.anchor
  if not a or not api.nvim_buf_is_valid(a.buf) then return end
  local mark = api.nvim_buf_get_extmark_by_id(a.buf, a.ns, a.id, {})
  if #mark > 0 then api.nvim_buf_set_extmark(a.buf, a.ns, mark[1], mark[2], { id = a.id }) end
  if media then drawn[media.id] = nil end
end

function M.clear_all()
  for _, d in pairs(drawn) do
    if api.nvim_buf_is_valid(d.buf) then
      local mark = api.nvim_buf_get_extmark_by_id(d.buf, d.ns, d.id, {})
      if #mark > 0 then api.nvim_buf_set_extmark(d.buf, d.ns, mark[1], mark[2], { id = d.id }) end
    end
  end
  drawn = {}
end

function M.setup() end

function M.cleanup()
  M.clear_all()
  colors = {}
end

return M

'';
}
