{ ... }:
{
  home.file.".config/nvim/lua/notes/outline.lua".text = ''
-- notes/outline.lua — section (subtree) operations on markdown headings.
--
-- A section = a heading line plus every following line up to the next
-- heading of the same or higher level.

local M = {}

local function buf_lines(bufnr)
  return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
end

local function heading_level(line)
  local hashes = line:match("^(#+)%s")
  if not hashes or #hashes > 6 then return nil end
  return #hashes
end

--- lnum is 1-based. Returns first,last (1-based, inclusive) of the section.
function M.section_range(bufnr, lnum)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  lnum = lnum or vim.api.nvim_win_get_cursor(0)[1]
  local lines = buf_lines(bufnr)
  local level = heading_level(lines[lnum] or "")
  if not level then return nil end
  local last = lnum
  for i = lnum + 1, #lines do
    local lv = heading_level(lines[i])
    if lv and lv <= level then break end
    last = i
  end
  return lnum, last, level
end

local function find_prev_heading(lines, from, level)
  for i = from - 1, 1, -1 do
    local lv = heading_level(lines[i])
    if lv and lv <= level then return i end
  end
  return nil
end

local function find_next_heading(lines, from, level)
  for i = from + 1, #lines do
    local lv = heading_level(lines[i])
    if lv and lv <= level then return i end
  end
  return nil
end

--- Move the section under the cursor up (dir=-1) or down (dir=1).
function M.move_section(dir)
  local bufnr = vim.api.nvim_get_current_buf()
  local lines = buf_lines(bufnr)
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local first, last, level = M.section_range(bufnr, lnum)
  if not first then
    vim.notify("Notes: cursor is not on a heading", vim.log.levels.WARN)
    return false
  end

  local block = vim.list_slice(lines, first, last)

  if dir < 0 then
    local prev = find_prev_heading(lines, first, level)
    if not prev then return false end
    local pfirst, plast = M.section_range(bufnr, prev)
    local pblock = vim.list_slice(lines, pfirst, plast)
    local out = {}
    vim.list_extend(out, vim.list_slice(lines, 1, pfirst - 1))
    vim.list_extend(out, block)
    vim.list_extend(out, pblock)
    vim.list_extend(out, vim.list_slice(lines, plast + 1, #lines))
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, out)
    pcall(vim.api.nvim_win_set_cursor, 0, { pfirst, 0 })
    return true
  end

  local next_h = find_next_heading(lines, last, level)
  if not next_h then return false end
  local nfirst, nlast = M.section_range(bufnr, next_h)
  local nblock = vim.list_slice(lines, nfirst, nlast)
  local out = {}
  vim.list_extend(out, vim.list_slice(lines, 1, first - 1))
  vim.list_extend(out, nblock)
  vim.list_extend(out, block)
  vim.list_extend(out, vim.list_slice(lines, nlast + 1, #lines))
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, out)
  pcall(vim.api.nvim_win_set_cursor, 0, { first + #nblock, 0 })
  return true
end

--- Promote (dir=-1) or demote (dir=1) the whole subtree.
function M.shift_level(dir)
  local bufnr = vim.api.nvim_get_current_buf()
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local first, last, level = M.section_range(bufnr, lnum)
  if not first then
    vim.notify("Notes: cursor is not on a heading", vim.log.levels.WARN)
    return false
  end
  local new_level = level + dir
  if new_level < 1 or new_level > 6 then
    vim.notify("Notes: heading level limit reached", vim.log.levels.WARN)
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, first - 1, last, false)
  local delta = dir
  for i, line in ipairs(lines) do
    local lv = heading_level(line)
    if lv then
      local target = math.max(1, math.min(6, lv + delta))
      lines[i] = string.rep("#", target) .. line:sub(lv + 1)
    end
  end
  vim.api.nvim_buf_set_lines(bufnr, first - 1, last, false, lines)
  return true
end

function M.promote() return M.shift_level(-1) end
function M.demote() return M.shift_level(1) end

--- Fold / unfold the section under the cursor.
function M.fold()
  local bufnr = vim.api.nvim_get_current_buf()
  local first, last = M.section_range(bufnr)
  if not first then return false end
  vim.cmd("normal! zc")
  return true, first, last
end

function M.unfold()
  vim.cmd("normal! zo")
  return true
end

--- Fold every section whose level >= given level (default: fold all).
function M.fold_all(level)
  local bufnr = vim.api.nvim_get_current_buf()
  local lines = buf_lines(bufnr)
  local win = vim.fn.bufwinid(bufnr)
  if win == -1 then return false end
  vim.api.nvim_win_call(win, function()
    for i, line in ipairs(lines) do
      local lv = heading_level(line)
      if lv and (not level or lv >= level) then
        pcall(vim.api.nvim_win_set_cursor, win, { i, 0 })
        vim.cmd("normal! zc")
      end
    end
  end)
  return true
end

function M.unfold_all()
  vim.cmd("normal! zR")
  return true
end

--- Outline entries (level, text, lnum) for pickers.
function M.entries(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local parser = require("notes.parser")
  local out = {}
  for _, h in ipairs(parser.headings(buf_lines(bufnr))) do
    out[#out + 1] = { lnum = h.line, level = h.level, text = h.text }
  end
  return out
end

return M

'';
}
