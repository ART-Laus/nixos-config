{ ... }:
{
  home.file.".config/nvim/lua/notes/templates.lua".text = ''
-- notes/templates.lua — basic templates (Templater-compatible subset).
local M = {}
local vault = require("notes.vault")
local cfg = require("notes.config")

local function read_file(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then return nil end
  return table.concat(lines, "\n")
end

local function eval_expr(expr, ctx)
  expr = vim.trim(expr)
  local q = expr:match('^tp%.date%.now%("([^"]+)"%)$')
  if q then
    -- minimal token mapping
    local fmt = q:gsub("YYYY", "%%Y"):gsub("MM", "%%m"):gsub("DD", "%%d")
    fmt = fmt:gsub("HH", "%%H"):gsub("mm", "%%M")
    return os.date(fmt, os.time())
  end
  if expr == "tp.file.title" then return ctx.title or vim.fn.expand("%:t:r") end
  if expr == "tp.file.cursor()" or expr == "tp.file.cursor(1)" then return "__NOTES_CURSOR__" end
  if expr == "tp.date.now()" then return os.date("%Y-%m-%d") end
  return nil
end

local function render(text, ctx)
  ctx = ctx or {}
  -- handle simple <% ... %> expressions (non-lua execution, safe subset)
  text = text:gsub("<%%%-?%s*(.-)%s*%-?%%>", function(code)
    code = vim.trim(code)
    -- ignore complex blocks
    if code:match("\n") or code:match("^%*") or code:match("^const ") or code:match("^await ") then
      return ""
    end
    local v = eval_expr(code, ctx)
    if v ~= nil then return tostring(v) end
    return ""
  end)
  -- remove leftover Templater execution blocks
  text = text:gsub("<%%[*%-]?.-%%>", "")
  return text
end

function M.apply_template_file(path, ctx)
  local text = read_file(path)
  if not text then
    vim.notify("Notes: template not found: " .. path, vim.log.levels.ERROR)
    return false
  end
  local rendered = render(text, ctx)
  local cursor_line, cursor_col
  local lines = vim.split(rendered, "\n", { plain = true })
  for i, line in ipairs(lines) do
    local s = line:find("__NOTES_CURSOR__", 1, true)
    if s then
      cursor_line = i
      cursor_col = s - 1
      lines[i] = line:gsub("__NOTES_CURSOR__", "", 1)
      break
    end
  end
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  if cursor_line then pcall(vim.api.nvim_win_set_cursor, 0, { cursor_line, cursor_col }) end
  return true
end

function M.pick_and_insert()
  local dir = vault.join(vault.root(), cfg.templates_dir)
  local files = vim.fn.globpath(dir, "*.md", false, true)
  table.sort(files)
  local ok, mb = pcall(require, "minibuffer")
  if not ok then return end
  local entries = {}
  for _, f in ipairs(files) do
    entries[#entries+1] = { value = vim.fn.fnamemodify(f, ":t"), display = vim.fn.fnamemodify(f, ":t"), data = { path = f } }
  end
  mb.open({
    title = "Templates",
    load = function(_, done) done(entries) end,
    action = function(_, entry)
      if entry.data and entry.data.path then M.apply_template_file(entry.data.path, { title = vim.fn.expand("%:t:r") }) end
    end,
  })
end

return M

'';
}
