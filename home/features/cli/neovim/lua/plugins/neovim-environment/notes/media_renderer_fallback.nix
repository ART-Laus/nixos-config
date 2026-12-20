{ ... }:
{
  home.file.".config/nvim/lua/notes/media_renderer_fallback.lua".text = ''
-- notes/media_renderer_fallback.lua — universal text-only renderer.
-- Used when no graphics backend is available: media layer (audio, status,
-- keys) keeps working, attachments are shown as readable text labels and no
-- terminal escape codes are ever written.

local M = {}
local api = vim.api

local drawn = {}

M.name = "fallback"

function M.capabilities()
  return { image = true, video = true, audio = true, graphics = false, cell = false, truecolor = false }
end

function M.available() return true end

function M.supports() return true end

local function kind_label(kind)
  if kind == "video" then return "Видео" end
  if kind == "audio" then return "Аудио" end
  return "Изображение"
end

local function label(media)
  local name = vim.fs.basename(media.path or "?")
  local dims = ""
  if media.width and media.height then dims = string.format(" %dx%d", media.width, media.height) end
  local note = ""
  if media.kind == "video" then
    note = " — кадры недоступны без графического backend"
  end
  return "[" .. kind_label(media.kind) .. "] " .. name .. dims .. note
end

function M.render(self, media)
  if media == nil then media = self end
  local a = media.anchor
  if not a or not api.nvim_buf_is_valid(a.buf) then return end
  local mark = api.nvim_buf_get_extmark_by_id(a.buf, a.ns, a.id, {})
  if #mark == 0 then return end
  api.nvim_buf_set_extmark(a.buf, a.ns, mark[1], mark[2], {
    id = a.id,
    virt_lines = { { { label(media), "NotesMedia" } } },
  })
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
function M.cleanup() M.clear_all() end

return M

'';
}
