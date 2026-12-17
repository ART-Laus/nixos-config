{ ... }:
{
  home.file.".config/nvim/lua/notes/daily.lua".text = ''
-- notes/daily.lua — daily notes.
local M = {}
local cfg = require("notes.config")
local vault = require("notes.vault")
local templates = require("notes.templates")

local MONTHS_RU = { "Январь","Февраль","Март","Апрель","Май","Июнь","Июль","Август","Сентябрь","Октябрь","Ноябрь","Декабрь" }

local function fmt_date(ts)
  return os.date("%d.%m.%Y", ts)
end

--- Prefer the real vault layout Daily/YYYY/<Russian month>/DD.MM.YYYY.md
--- when it exists, falling back to Daily/DD.MM.YYYY.md.
function M.path_for(ts)
  ts = ts or os.time()
  local d = fmt_date(ts)
  local y = os.date("%Y", ts)
  local month = MONTHS_RU[tonumber(os.date("%m", ts))]
  local nested = vault.join(vault.root(), cfg.daily_dir, y, month, d .. ".md")
  if vim.fn.filereadable(nested) == 1 then return nested end
  return vault.join(vault.root(), cfg.daily_dir, d .. ".md")
end

function M.open(ts)
  ts = ts or os.time()
  local path = M.path_for(ts)
  local exists = vim.fn.filereadable(path) == 1
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  if not exists then
    -- apply daily template if exists
    local tpath = vault.join(vault.root(), cfg.templates_dir, "TEMPLATE - diary.md")
    if vim.fn.filereadable(tpath) == 1 then
      templates.apply_template_file(tpath, { date = fmt_date(ts), title = fmt_date(ts) })
    else
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# " .. fmt_date(ts), "" })
    end
  end
  return path
end

return M

'';
}
