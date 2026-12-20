{ ... }:
{
  home.file.".config/nvim/lua/notes/links.lua".text = ''
-- notes/links.lua — resolve/follow links.
local M = {}
local vault = require("notes.vault")
local parser = require("notes.parser")

local uv = vim.uv or vim.loop

local function strip_anchor(target)
  local t, a = target:match("^(.-)#(.+)$")
  return t or target, a
end

local function normalize_target(target)
  target = (target or ""):gsub("^<", ""):gsub(">$", "")
  target = target:gsub("\\ ", " ")
  return target
end

function M.resolve(target, current_path)
  target = normalize_target(target)
  local path_part, anchor = strip_anchor(target)
  path_part = vim.trim(path_part)
  if path_part == "" then
    return { type = "anchor", path = current_path, anchor = anchor }
  end
  if parser.is_url(path_part) then
    return { type = "url", url = target }
  end
  if path_part:match("^mailto:") or path_part:match("^file:") then
    return { type = "url", url = target }
  end

  -- absolute/local path
  local cand = {}
  if path_part:sub(1,1) == "/" or path_part:match("^%a:[/\\]") then
    cand[#cand+1] = path_part
  else
    -- relative to current note
    if current_path then
      cand[#cand+1] = vim.fn.fnamemodify(current_path, ":h") .. "/" .. path_part
    end
    -- vault-relative
    cand[#cand+1] = vault.join(vault.root(), path_part)
  end

  -- try as-is and with .md
  local tried = {}
  local function push(p)
    p = vim.fn.fnamemodify(p, ":p"):gsub("/+$", "")
    if not tried[p] then tried[p]=true; cand[#cand+1]=p end
  end
  local base = {}
  for _,p in ipairs(cand) do base[#base+1]=p end
  cand = {}
  for _,p in ipairs(base) do
    push(p)
    if not p:match("%.%w+$") then push(p .. ".md") end
  end

  for _, p in ipairs(cand) do
    local ok, st = pcall(uv.fs_stat, p)
    if ok and st then
      return { type = st.type == "directory" and "dir" or "file", path = p, anchor = anchor, exists = true }
    end
  end

  -- fallback: search by basename in vault
  local name = vim.fn.fnamemodify(path_part, ":t")
  if name ~= "" then
    local needle = name
    if not needle:match("%.md$") then needle = needle .. ".md" end
    local matches = vim.fs.find(needle, { path = vault.root(), type = "file", limit = 5 })
    if #matches == 1 then
      return { type = "file", path = matches[1], anchor = anchor, exists = true }
    elseif #matches > 1 then
      return { type = "ambiguous", path = matches[1], candidates = matches, anchor = anchor }
    end
  end

  -- default to vault-relative .md path (new note)
  local newp = path_part
  if not newp:match("%.%w+$") then newp = newp .. ".md" end
  local abs = newp:sub(1,1) == "/" and newp or vault.join(vault.root(), newp)
  return { type = "file", path = abs, anchor = anchor, exists = false }
end

local function jump_to_anchor(anchor)
  if not anchor or anchor == "" then return end
  local needle = anchor:gsub("^#+", ""):gsub("-", " "):lower()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  for i, line in ipairs(lines) do
    local h = line:match("^#+%s+(.+)$")
    if h then
      local norm = h:gsub("%s+#*$", ""):lower()
      if norm == needle or norm:gsub("[^%w%p%s]", "") == needle then
        pcall(vim.api.nvim_win_set_cursor, 0, { i, 0 })
        vim.cmd("normal! zv")
        return
      end
    end
  end
end

function M.follow(target, current_path)
  local ok_m, media = pcall(require, "notes.media")
  if ok_m and media.open_target and media.open_target(target) then
    return { type = "media", target = target }
  end
  local r = M.resolve(target, current_path)
  if r.type == "url" then
    vim.ui.open(r.url)
    return r
  end
  if r.type == "anchor" then
    jump_to_anchor(r.anchor)
    return r
  end
  if r.type == "dir" then
    vim.cmd("edit " .. vim.fn.fnameescape(r.path))
    return r
  end
  if r.type == "file" then
    if not r.exists then
      local dir = vim.fn.fnamemodify(r.path, ":h")
      pcall(vim.fn.mkdir, dir, "p")
    end
    vim.cmd("edit " .. vim.fn.fnameescape(r.path))
    if r.anchor then jump_to_anchor(r.anchor) end
    return r
  end
  if r.type == "ambiguous" then
    vim.ui.select(r.candidates, { prompt = "Multiple notes match" }, function(choice)
      if choice then
        vim.cmd("edit " .. vim.fn.fnameescape(choice))
        if r.anchor then jump_to_anchor(r.anchor) end
      end
    end)
    return r
  end
  return r
end

function M.follow_link_at_cursor()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local link = parser.link_at_col(line, col)
  if not link then
    vim.notify("Notes: no link under cursor", vim.log.levels.INFO)
    return nil
  end
  return M.follow(link.target, vim.api.nvim_buf_get_name(0))
end

return M

'';
}
