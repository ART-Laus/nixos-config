{ ... }:
{
  home.file.".config/nvim/lua/notes/properties.lua".text = ''
-- notes/properties.lua — frontmatter properties: edit, view, bulk-add
-- (multi-properties parity), date formatting (property-date-format parity).

local M = {}

local cfg = require("notes.config")

local DATE_FMT = cfg.property_date_format or "%d.%m.%Y %H:%M"

local function split_frontmatter(lines)
  if not lines[1] or lines[1] ~= "---" then return nil end
  for i = 2, #lines do
    if lines[i] == "---" then
      return 2, i - 1
    end
  end
  return nil
end

function M.get(bufnr)
  bufnr = bufnr or 0
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local s, e = split_frontmatter(lines)
  if not s then return {} end
  local props = {}
  for i = s, e do
    local key, value = lines[i]:match("^([%w_%-]+)%s*:%s*(.*)$")
    if key then
      props[key] = (value:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1"))
    end
  end
  return props
end

local function quote_value(value)
  if value == "" then return '""' end
  if value:match("^[%w_%-%.%/]+$") then return value end
  return '"' .. value:gsub('\\', '\\\\'):gsub('"', '\\"') .. '"'
end

--- Set (or add) a property, creating frontmatter when missing.
--- Returns true when the buffer changed.
function M.set(bufnr, key, value)
  bufnr = bufnr or 0
  key = vim.trim(key)
  if key == "" then return false end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local s, e = split_frontmatter(lines)

  if not s then
    local fm = { "---", key .. ": " .. quote_value(value), "---", "" }
    vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, fm)
    return true
  end

  for i = s, e do
    local k = lines[i]:match("^([%w_%-]+)%s*:")
    if k == key then
      lines[i] = key .. ": " .. quote_value(value)
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
      return true
    end
  end
  table.insert(lines, e + 1, key .. ": " .. quote_value(value))
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  return true
end

function M.delete(bufnr, key)
  bufnr = bufnr or 0
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local s, e = split_frontmatter(lines)
  if not s then return false end
  local out = {}
  for i = s, e do
    local k = lines[i]:match("^([%w_%-]+)%s*:")
    if k ~= key then out[#out + 1] = lines[i] end
  end
  local new = vim.list_slice(lines, 1, s - 1)
  vim.list_extend(new, out)
  vim.list_extend(new, vim.list_slice(lines, e + 1, #lines))
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, new)
  return true
end

--- Edit properties of the current note through Minibuffer.
function M.edit_current()
  local mb_ok, mb = pcall(require, "minibuffer")
  local props = M.get(0)
  local entries = {}
  for key, value in pairs(props) do
    entries[#entries + 1] = {
      value = key .. ": " .. value,
      display = key .. ": " .. value,
      data = { key = key, value = value },
    }
  end
  if #entries == 0 then
    entries = { { value = "none", display = "(no properties — type a new key)", data = { key = nil } } }
  end
  local function prompt_value(key)
    local function ask(val)
      M.set(0, key, val or "")
      vim.notify("Notes: property " .. key .. " set", vim.log.levels.INFO)
    end
    if mb_ok then
      mb.prompt({ title = "Value for " .. key, on_submit = ask })
    else
      vim.ui.input({ prompt = key .. " = " }, ask)
    end
  end
  local function apply(entry)
    local d = entry.data or {}
    if not d.key then
      local ask
      ask = function(k)
        k = vim.trim(k or "")
        if k == "" then return end
        prompt_value(k)
      end
      if mb_ok then
        mb.prompt({ title = "New property key", on_submit = ask })
      else
        vim.ui.input({ prompt = "Property key: " }, ask)
      end
      return
    end
    if mb_ok then
      mb.prompt({ title = "New value for " .. d.key, default = d.value, on_submit = function(v)
        M.set(0, d.key, v or "")
        vim.notify("Notes: property " .. d.key .. " set", vim.log.levels.INFO)
      end })
    else
      vim.ui.input({ prompt = d.key .. " = ", default = d.value }, function(v)
        M.set(0, d.key, v or "")
      end)
    end
  end
  if mb_ok then
    mb.open({ title = "Properties", load = function(_, done) done(entries) end, action = function(_, entry) apply(entry) end })
  else
    vim.ui.select(entries, { prompt = "Properties" }, function(e)
      if e then apply(e) end
    end)
  end
end

--- Bulk add a property to many notes (multi-properties parity).
function M.bulk_add(paths)
  paths = paths or {}
  if #paths == 0 then
    local index = require("notes.index")
    for _, n in ipairs(index.notes()) do paths[#paths + 1] = n.path end
  end

  local mb_ok, mb = pcall(require, "minibuffer")
  local function ask_value(key)
    local function apply(val)
      val = val or ""
      local changed = 0
      for _, p in ipairs(paths) do
        local bufnr = vim.fn.bufnr(p)
        local loaded = bufnr ~= -1
        if not loaded then
          local ok, lines = pcall(vim.fn.readfile, p)
          if not ok then goto continue end
          bufnr = vim.api.nvim_create_buf(false, true)
          vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
        end
        M.set(bufnr, key, val)
        if not loaded then
          local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
          vim.fn.writefile(lines, p)
          vim.api.nvim_buf_delete(bufnr, { force = true })
        end
        changed = changed + 1
        ::continue::
      end
      vim.notify(string.format("Notes: property %s set on %d notes", key, changed), vim.log.levels.INFO)
    end
    if mb_ok then
      mb.prompt({ title = "Value for " .. key, on_submit = apply })
    else
      vim.ui.input({ prompt = key .. " = " }, apply)
    end
  end

  local function ask_key()
    if mb_ok then
      mb.prompt({ title = "Property key (bulk)", on_submit = function(k)
        k = vim.trim(k or "")
        if k ~= "" then ask_value(k) end
      end })
    else
      vim.ui.input({ prompt = "Property key: " }, function(k)
        if k and vim.trim(k) ~= "" then ask_value(vim.trim(k)) end
      end)
    end
  end
  ask_key()
end

--- Format a timestamp as the vault property date format.
function M.format_date(ts)
  return os.date(DATE_FMT, ts or os.time())
end

--- Insert/refresh a `modified` timestamp property on save (opt-in via cfg).
function M.setup_autocmds()
  if not (cfg.track_modified and cfg.track_modified ~= false) then return end
  local grp = vim.api.nvim_create_augroup("NotesProperties", { clear = true })
  vim.api.nvim_create_autocmd("BufWritePre", {
    group = grp,
    callback = function(ev)
      local name = vim.api.nvim_buf_get_name(ev.buf)
      if name == "" or not name:match("%.md$") then return end
      local ok_v, vault = pcall(require, "notes.vault")
      if not ok_v or not vault.is_inside(name) then return end
      M.set(ev.buf, "modified", M.format_date())
    end,
  })
end

--- Simple omnifunc for YAML frontmatter: suggests remembered values for
--- `theme` and `область` (and `area`) properties. Values are collected from
--- vault notes and cached in memory.
local _value_cache = nil

function M.collect_values()
  if _value_cache then return _value_cache end
  local vault = require("notes.vault")
  local values = { ["тема"] = {}, theme = {}, ["область"] = {}, area = {}, oblast = {} }
  for _, path in ipairs(vault.scan_notes()) do
    local ok, lines = pcall(vim.fn.readfile, path, "", 40)
    if ok and lines then
      local in_fm = false
      for i, line in ipairs(lines) do
        if i == 1 and line:match("^---%s*$") then in_fm = true
        elseif in_fm and line:match("^---%s*$") then break
        elseif in_fm then
          local key, val = line:match("^([%w_А-Яа-яЁё]+):%s*(.*)$")
          if key and val and values[key] and val ~= "" and not val:match("^%[") and not val:match("^%s*$") then
            values[key][vim.trim(val)] = true
          end
          -- list item values: - foo
          local li = line:match("^%s*%-%s+(.+)$")
          if li and values._last_key and values[values._last_key] then
            values[values._last_key][vim.trim(li)] = true
          end
          if key and values[key] then values._last_key = key else values._last_key = nil end
        end
      end
    end
  end
  _value_cache = values
  return values
end

function M.invalidate_cache() _value_cache = nil end

function M.omnifunc(findstart, base)
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  if findstart == 1 then
    local start = col
    while start > 0 and line:sub(start, start):match("[%w_А-Яа-яЁё%- ]") do
      start = start - 1
    end
    return start
  end

  -- only inside frontmatter
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(0, 0, lnum, false)
  local in_fm = false
  if lines[1] and lines[1]:match("^---%s*$") then
    in_fm = true
    for i = 2, #lines - 1 do
      if lines[i]:match("^---%s*$") then in_fm = false break end
    end
  end
  if not in_fm then return {} end

  local key = line:match("^([%w_А-Яа-яЁё]+):")
  if not key then
    -- list item under a key
    local up = lnum - 1
    while up > 1 do
      local l = vim.api.nvim_buf_get_lines(0, up - 1, up, false)[1] or ""
      local k = l:match("^([%w_А-Яа-яЁё]+):")
      if k then key = k break end
      if not l:match("^%s*%-") and not l:match("^%s*$") then break end
      up = up - 1
    end
  end
  if not key then return {} end
  key = key:lower()
  if key == "aliases" or key == "alias" or key == "date" or key == "created" or key == "modified" then
    return {}
  end
  local values = M.collect_values()
  local pool = values[key] or {}
  local out = {}
  local base_l = (base or ""):lower()
  for v, _ in pairs(pool) do
    if base_l == "" or v:lower():find(base_l, 1, true) then
      out[#out + 1] = { word = v, menu = "[Notes " .. key .. "]" }
    end
  end
  table.sort(out, function(a, b) return a.word < b.word end)
  return out
end

return M

'';
}
