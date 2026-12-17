{ ... }:
{
  home.file.".config/nvim/lua/notes/tables.lua".text = ''
-- notes/tables.lua — Advanced Tables-like behaviour for markdown tables.
--
-- Features: cell navigation (Tab / Shift-Tab / Enter), auto-format with
-- column alignment, row/column insert & delete, row move, sort by column.
-- Enter/Tab are only bound while the cursor is inside a table.

local M = {}

local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Split a row into raw cell ranges (1-based byte columns), honouring \|.
local function split_cells(line)
  local cells, seg_start, i, n = {}, 1, 1, #line
  while i <= n do
    local c = line:sub(i, i)
    if c == "\\" then
      i = i + 2
    elseif c == "|" then
      cells[#cells + 1] = { s = seg_start, e = i - 1 }
      seg_start = i + 1
      i = i + 1
    else
      i = i + 1
    end
  end
  cells[#cells + 1] = { s = seg_start, e = n }

  local function empty(c)
    return trim(line:sub(c.s, c.e)) == ""
  end
  if #cells > 1 and line:sub(1, 1) == "|" and empty(cells[1]) then
    table.remove(cells, 1)
  end
  if #cells > 1 and line:sub(n, n) == "|" and empty(cells[#cells]) then
    table.remove(cells)
  end
  return cells
end

local function cell_texts(line)
  local out = {}
  for _, c in ipairs(split_cells(line)) do
    out[#out + 1] = trim(line:sub(c.s, c.e))
  end
  return out
end

local function is_row(line)
  return type(line) == "string" and line:find("|", 1, true) ~= nil
end

local function is_separator(line)
  if not is_row(line) then return false end
  local body = trim((line:gsub("|", "")))
  return body ~= "" and body:match("^[:%-%s]+$") ~= nil
end

local function parse_align(cell)
  local c = trim(cell or "")
  local left, right = c:sub(1, 1) == ":", c:sub(-1) == ":"
  if left and right then return "center" end
  if left then return "left" end
  if right then return "right" end
  return "default"
end

local function align_marker(align)
  if align == "center" then return ":---:" end
  if align == "left" then return ":---" end
  if align == "right" then return "---:" end
  return "---"
end

local function pad(text, width, align)
  local diff = math.max(0, width - vim.fn.strdisplaywidth(text))
  if align == "right" then return string.rep(" ", diff) .. text end
  if align == "center" then
    local l = math.floor(diff / 2)
    return string.rep(" ", l) .. text .. string.rep(" ", diff - l)
  end
  return text .. string.rep(" ", diff)
end

local function sep_cell(width, align)
  local dashes = math.max(3, width)
  if align == "center" then return ":" .. string.rep("-", dashes - 2) .. ":" end
  if align == "left" then return ":" .. string.rep("-", dashes - 1) end
  if align == "right" then return string.rep("-", dashes - 1) .. ":" end
  return string.rep("-", dashes)
end

-- ── detection ─────────────────────────────────────────────────────────────

function M.in_table(bufnr, lnum)
  bufnr = bufnr or 0
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  lnum = lnum or vim.api.nvim_win_get_cursor(0)[1]
  if not is_row(lines[lnum]) then return false end
  return is_row(lines[lnum - 1]) or is_row(lines[lnum + 1])
end

function M.table_range(bufnr, lnum)
  bufnr = bufnr or 0
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  lnum = lnum or vim.api.nvim_win_get_cursor(0)[1]
  if not is_row(lines[lnum]) then return nil end
  local first = lnum
  while first > 1 and is_row(lines[first - 1]) do first = first - 1 end
  local last = lnum
  while last < #lines and is_row(lines[last + 1]) do last = last + 1 end
  return first, last
end

local function get_rows(bufnr)
  bufnr = bufnr or 0
  local first, last = M.table_range(bufnr)
  if not first then return nil end
  local lines = vim.api.nvim_buf_get_lines(bufnr, first - 1, last, false)
  local rows, ncols = {}, 0
  for i, line in ipairs(lines) do
    local cells = cell_texts(line)
    local sep = is_separator(line)
    local aligns
    if sep then
      aligns = {}
      for c, cell in ipairs(cells) do aligns[c] = parse_align(cell) end
    end
    rows[i] = { cells = cells, sep = sep, aligns = aligns }
    ncols = math.max(ncols, #cells)
  end
  for _, r in ipairs(rows) do
    for c = #r.cells + 1, ncols do r.cells[c] = "" end
  end
  return first, last, rows, ncols
end

local function write_rows(bufnr, first, last, rows)
  local out = {}
  for _, r in ipairs(rows) do
    local parts = {}
    for c, cell in ipairs(r.cells) do
      parts[#parts + 1] = r.sep and align_marker((r.aligns or {})[c] or "default") or cell
    end
    out[#out + 1] = "| " .. table.concat(parts, " | ") .. " |"
  end
  vim.api.nvim_buf_set_lines(bufnr, first - 1, last, false, out)
end

--- Rebuild the table with aligned columns.
function M.format(bufnr)
  bufnr = bufnr or 0
  local first, last, rows, ncols = get_rows(bufnr)
  if not first then return false end

  local aligns = {}
  for _, r in ipairs(rows) do
    if r.sep then
      for c = 1, ncols do aligns[c] = (r.aligns or {})[c] or "default" end
      break
    end
  end

  local widths = {}
  for c = 1, ncols do widths[c] = 3 end
  for _, r in ipairs(rows) do
    if not r.sep then
      for c = 1, ncols do
        widths[c] = math.max(widths[c], vim.fn.strdisplaywidth(r.cells[c] or ""))
      end
    end
  end

  local out = {}
  for _, r in ipairs(rows) do
    local parts = {}
    for c = 1, ncols do
      if r.sep then
        parts[#parts + 1] = sep_cell(widths[c], aligns[c] or "default")
      else
        parts[#parts + 1] = pad(r.cells[c] or "", widths[c], aligns[c] or "default")
      end
    end
    out[#out + 1] = "| " .. table.concat(parts, " | ") .. " |"
  end
  vim.api.nvim_buf_set_lines(bufnr, first - 1, last, false, out)
  return true
end

-- ── cursor helpers ────────────────────────────────────────────────────────

--- Index and trimmed start column of the cell under the cursor.
local function cell_under_cursor(bufnr, lnum)
  local line = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1] or ""
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local cells = split_cells(line)
  for i, c in ipairs(cells) do
    if col >= c.s and col <= c.e + 1 then
      local text = line:sub(c.s, c.e)
      local lead = text:match("^%s*") or ""
      return i, c.s + #lead, c.e
    end
  end
  return nil
end

local function goto_cell(bufnr, lnum, index)
  local line = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1] or ""
  local cells = split_cells(line)
  local c = cells[index]
  if not c then return false end
  local text = line:sub(c.s, c.e)
  local lead = text:match("^%s*") or ""
  pcall(vim.api.nvim_win_set_cursor, 0, { lnum, c.s + #lead - 1 })
  return true
end

local function row_index(first, rows, lnum)
  local idx = lnum - first + 1
  if idx < 1 or idx > #rows then return nil end
  return idx
end

local function next_data_row(rows, from, dir)
  local i = from + dir
  while i >= 1 and i <= #rows do
    if not rows[i].sep then return i end
    i = i + dir
  end
  return nil
end

-- ── navigation ────────────────────────────────────────────────────────────

function M.next_cell()
  local bufnr = vim.api.nvim_get_current_buf()
  local first, last, rows, ncols = get_rows(bufnr)
  if not first then return false end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local idx = row_index(first, rows, lnum)
  if not idx then return false end

  if rows[idx].sep then
    local nxt = next_data_row(rows, idx, 1)
    if nxt then
      vim.api.nvim_win_set_cursor(0, { first + nxt - 1, 0 })
      return true
    end
    return false
  end

  local ci = cell_under_cursor(bufnr, lnum) or 1
  if ci < ncols then
    goto_cell(bufnr, lnum, ci + 1)
    return true
  end

  local nxt = next_data_row(rows, idx, 1)
  if nxt then
    vim.api.nvim_win_set_cursor(0, { first + nxt - 1, 0 })
    goto_cell(bufnr, first + nxt - 1, 1)
    return true
  end

  M.add_row_below()
  return true
end

function M.prev_cell()
  local bufnr = vim.api.nvim_get_current_buf()
  local first, last, rows, ncols = get_rows(bufnr)
  if not first then return false end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local idx = row_index(first, rows, lnum)
  if not idx then return false end

  local ci = cell_under_cursor(bufnr, lnum) or 1
  if not rows[idx].sep and ci > 1 then
    goto_cell(bufnr, lnum, ci - 1)
    return true
  end

  local prev = next_data_row(rows, idx, -1)
  if prev then
    local target = first + prev - 1
    vim.api.nvim_win_set_cursor(0, { target, 0 })
    goto_cell(bufnr, target, ncols)
    return true
  end
  return false
end

--- Enter: same column in the next row; appends a row at the end.
function M.enter()
  local bufnr = vim.api.nvim_get_current_buf()
  local first, last, rows, ncols = get_rows(bufnr)
  if not first then return false end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local idx = row_index(first, rows, lnum)
  if not idx then return false end
  local ci = cell_under_cursor(bufnr, lnum) or 1

  local nxt = next_data_row(rows, idx, 1)
  if nxt then
    local target = first + nxt - 1
    vim.api.nvim_win_set_cursor(0, { target, 0 })
    goto_cell(bufnr, target, ci)
    return true
  end
  M.add_row_below()
  return true
end

-- ── mutations ─────────────────────────────────────────────────────────────

local function empty_row(ncols)
  local cells = {}
  for c = 1, ncols do cells[c] = "" end
  return { cells = cells, sep = false }
end

function M.add_row_below()
  local bufnr = vim.api.nvim_get_current_buf()
  local first, last, rows, ncols = get_rows(bufnr)
  if not first then return false end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local idx = row_index(first, rows, lnum) or #rows
  table.insert(rows, idx + 1, empty_row(ncols))
  write_rows(bufnr, first, last, rows)
  M.format(bufnr)
  local target = first + idx
  vim.api.nvim_win_set_cursor(0, { target, 0 })
  goto_cell(bufnr, target, 1)
  return true
end

function M.add_row_above()
  local bufnr = vim.api.nvim_get_current_buf()
  local first, last, rows, ncols = get_rows(bufnr)
  if not first then return false end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local idx = row_index(first, rows, lnum) or 1
  table.insert(rows, idx, empty_row(ncols))
  write_rows(bufnr, first, last, rows)
  M.format(bufnr)
  local target = first + idx - 1
  vim.api.nvim_win_set_cursor(0, { target, 0 })
  goto_cell(bufnr, target, 1)
  return true
end

local function add_column(where)
  local bufnr = vim.api.nvim_get_current_buf()
  local first, last, rows, ncols = get_rows(bufnr)
  if not first then return false end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local ci = cell_under_cursor(bufnr, lnum) or ncols
  local pos = where == "left" and ci or ci + 1
  for _, r in ipairs(rows) do
    table.insert(r.cells, pos, r.sep and align_marker("default") or "")
    if r.aligns then table.insert(r.aligns, pos, "default") end
  end
  write_rows(bufnr, first, last, rows)
  M.format(bufnr)
  goto_cell(bufnr, lnum, pos)
  return true
end

function M.add_column_left() return add_column("left") end
function M.add_column_right() return add_column("right") end

function M.delete_row()
  local bufnr = vim.api.nvim_get_current_buf()
  local first, last, rows = get_rows(bufnr)
  if not first then return false end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local idx = row_index(first, rows, lnum)
  if not idx then return false end
  if rows[idx].sep then
    vim.notify("Notes: separator row cannot be deleted", vim.log.levels.WARN)
    return false
  end
  if #rows <= 2 then
    vim.notify("Notes: table needs at least a header and one row", vim.log.levels.WARN)
    return false
  end
  table.remove(rows, idx)
  write_rows(bufnr, first, last, rows)
  M.format(bufnr)
  pcall(vim.api.nvim_win_set_cursor, 0, { math.min(lnum, first + #rows - 1), 0 })
  return true
end

function M.delete_column()
  local bufnr = vim.api.nvim_get_current_buf()
  local first, last, rows, ncols = get_rows(bufnr)
  if not first then return false end
  if ncols <= 1 then
    vim.notify("Notes: cannot delete the last column", vim.log.levels.WARN)
    return false
  end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local ci = cell_under_cursor(bufnr, lnum) or 1
  for _, r in ipairs(rows) do
    table.remove(r.cells, ci)
    if r.aligns then table.remove(r.aligns, ci) end
  end
  write_rows(bufnr, first, last, rows)
  M.format(bufnr)
  goto_cell(bufnr, lnum, math.min(ci, ncols - 1))
  return true
end

function M.move_row(dir)
  local bufnr = vim.api.nvim_get_current_buf()
  local first, last, rows = get_rows(bufnr)
  if not first then return false end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local idx = row_index(first, rows, lnum)
  if not idx or rows[idx].sep then return false end
  local other = next_data_row(rows, idx, dir)
  if not other then return false end
  rows[idx], rows[other] = rows[other], rows[idx]
  write_rows(bufnr, first, last, rows)
  M.format(bufnr)
  vim.api.nvim_win_set_cursor(0, { first + other - 1, 0 })
  return true
end

function M.sort_column(asc)
  local bufnr = vim.api.nvim_get_current_buf()
  local first, last, rows, ncols = get_rows(bufnr)
  if not first then return false end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local ci = cell_under_cursor(bufnr, lnum) or 1
  local sep_idx
  for i, r in ipairs(rows) do
    if r.sep then sep_idx = i break end
  end
  local head_end = sep_idx and (sep_idx - 1) or 1
  local body = {}
  for i = head_end + 1, #rows do
    if not rows[i].sep then body[#body + 1] = rows[i] end
  end
  table.sort(body, function(a, b)
    local x, y = a.cells[ci] or "", b.cells[ci] or ""
    local nx, ny = tonumber(x), tonumber(y)
    if nx and ny then return asc and nx < ny or nx > ny end
    if asc then return x:lower() < y:lower() end
    return x:lower() > y:lower()
  end)
  local out, bi = {}, 1
  for i = 1, #rows do
    if i <= head_end or rows[i].sep then
      out[#out + 1] = rows[i]
    else
      out[#out + 1] = body[bi]
      bi = bi + 1
    end
  end
  write_rows(bufnr, first, last, out)
  M.format(bufnr)
  return true
end

-- ── buffer-local Tab/Enter binding ────────────────────────────────────────

local function set_table_maps(bufnr, on)
  local function apply(lhs, fn, desc)
    if on then
      vim.keymap.set("n", lhs, fn, { buffer = bufnr, silent = true, desc = desc })
    else
      pcall(vim.keymap.del, "n", lhs, { buffer = bufnr })
    end
  end
  apply("<Tab>", M.next_cell, "Notes table: next cell")
  apply("<S-Tab>", M.prev_cell, "Notes table: previous cell")
  apply("<CR>", M.enter, "Notes table: next row")
end

function M.setup_autocmds()
  local grp = vim.api.nvim_create_augroup("NotesTables", { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = grp,
    callback = function(ev)
      local name = vim.api.nvim_buf_get_name(ev.buf)
      if name == "" or not name:match("%.md$") then return end
      local ok_v, vault = pcall(require, "notes.vault")
      if not ok_v or not vault.is_inside(name) then return end
      local in_table = M.in_table(ev.buf)
      local state = vim.b[ev.buf].notes_table_maps
      if in_table and not state then
        vim.b[ev.buf].notes_table_maps = true
        set_table_maps(ev.buf, true)
      elseif not in_table and state then
        vim.b[ev.buf].notes_table_maps = nil
        set_table_maps(ev.buf, false)
      end
    end,
  })
end

return M

'';
}
