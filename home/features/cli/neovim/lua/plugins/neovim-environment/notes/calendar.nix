{ ... }:
{
  home.file.".config/nvim/lua/notes/calendar.lua".text = ''
-- notes/calendar.lua — date navigation over daily notes (oz-calendar parity).
--
-- Daily note location follows the vault convention: Daily/YYYY/<Russian
-- month>/DD.MM.YYYY.md when that layout exists, otherwise Daily/DD.MM.YYYY.md.

local M = {}

local cfg = require("notes.config")
local vault = require("notes.vault")

local MONTHS_RU = {
  "Январь", "Февраль", "Март", "Апрель", "Май", "Июнь",
  "Июль", "Август", "Сентябрь", "Октябрь", "Ноябрь", "Декабрь",
}

local function fmt(ts, pattern)
  return os.date(pattern, ts)
end

local function daily_candidates(ts)
  local d = fmt(ts, "%d.%m.%Y")
  local year = fmt(ts, "%Y")
  local month = MONTHS_RU[tonumber(fmt(ts, "%m"))]
  local root = vault.root()
  return {
    vault.join(root, cfg.daily_dir, year, month, d .. ".md"),
    vault.join(root, cfg.daily_dir, d .. ".md"),
  }
end

function M.path_for(ts)
  ts = ts or os.time()
  for _, p in ipairs(daily_candidates(ts)) do
    if vim.fn.filereadable(p) == 1 then return p end
  end
  return daily_candidates(ts)[1]
end

function M.exists(ts)
  return vim.fn.filereadable(M.path_for(ts)) == 1
end

function M.open_date(ts)
  ts = ts or os.time()
  local daily = require("notes.daily")
  -- open_date honours the same template flow as daily.open but for a target ts
  local path
  for _, p in ipairs(daily_candidates(ts)) do
    if vim.fn.filereadable(p) == 1 then path = p break end
  end
  path = path or daily_candidates(ts)[1]
  local exists = vim.fn.filereadable(path) == 1
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  if not exists then
    local tpath = vault.join(vault.root(), cfg.templates_dir, "TEMPLATE - diary.md")
    if vim.fn.filereadable(tpath) == 1 then
      require("notes.templates").apply_template_file(tpath, { date = fmt(ts, "%d.%m.%Y"), title = fmt(ts, "%d.%m.%Y") })
    else
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# " .. fmt(ts, "%d.%m.%Y"), "" })
    end
  end
  return path
end

function M.reveal_active()
  -- calendar:reveal-active-note: open the daily note of the current buffer's
  -- file date when the filename looks like DD.MM.YYYY, else today.
  local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t:r")
  local d, m, y = name:match("^(%d%d)%.(%d%d)%.(%d%d%d%d)$")
  local ts
  if d and m and y then
    ts = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
  else
    ts = os.time()
  end
  return M.open_date(ts)
end

local function week_label(ts)
  return "W" .. fmt(ts, "%V")
end

--- Calendar picker: list days of a month around `ts` with existence marks.
function M.pick(ts)
  ts = ts or os.time()
  local ok, mb = pcall(require, "minibuffer")
  if not ok then return M.open_date(ts) end

  local function month_entries(anchor)
    local y, m = fmt(anchor, "%Y"), tonumber(fmt(anchor, "%m"))
    local first = os.time({ year = tonumber(y), month = m, day = 1, hour = 12 })
    local days = tonumber(fmt(anchor, "%d") == "01" and os.date("*t", first).day or 0)
    -- number of days in month
    local next_month = m + 1
    local ny = tonumber(y)
    if next_month > 12 then next_month, ny = 1, ny + 1 end
    local first_next = os.time({ year = ny, month = next_month, day = 1, hour = 12 })
    local ndays = math.floor(os.difftime(first_next, first) / 86400)

    local entries = {
      { value = "__prev__", display = "<< previous month", data = { nav = "prev" } },
      { value = "__next__", display = ">> next month", data = { nav = "next" } },
      { value = "__today__", display = "[ today ]", data = { nav = "today" } },
    }
    for d = 1, ndays do
      local t = os.time({ year = tonumber(y), month = m, day = d, hour = 12 })
      local mark = M.exists(t) and " ●" or ""
      local label = fmt(t, "%a %d.%m.%Y") .. "  " .. week_label(t) .. mark
      entries[#entries + 1] = {
        value = label,
        display = label,
        data = { ts = t },
      }
    end
    return entries
  end

  mb.open({
    title = "Notes calendar (" .. fmt(ts, "%B %Y") .. ")",
    load = function(_, done) done(month_entries(ts)) end,
    action = function(state, entry)
      local d = entry.data or {}
      if d.nav == "prev" then
        local prev = os.time({ year = tonumber(fmt(ts, "%Y")), month = tonumber(fmt(ts, "%m")) - 1, day = 1, hour = 12 })
        M.pick(prev)
      elseif d.nav == "next" then
        local nxt = os.time({ year = tonumber(fmt(ts, "%Y")), month = tonumber(fmt(ts, "%m")) + 1, day = 1, hour = 12 })
        M.pick(nxt)
      elseif d.nav == "today" then
        M.open_date(os.time())
      elseif d.ts then
        M.open_date(d.ts)
      end
    end,
  })
end

return M

'';
}
