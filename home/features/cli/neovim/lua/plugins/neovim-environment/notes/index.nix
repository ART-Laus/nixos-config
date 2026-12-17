{ ... }:
{
  home.file.".config/nvim/lua/notes/index.lua".text = ''
-- notes/index.lua — lightweight derived index (rebuildable).
local M = {}
local vault = require("notes.vault")
local parser = require("notes.parser")

local state = { notes = {}, by_name = {}, backlinks = {}, mtime = 0 }

local function add_backlink(target_key, entry)
  if not target_key or target_key == "" then return end
  local k = target_key:lower()
  state.backlinks[k] = state.backlinks[k] or {}
  table.insert(state.backlinks[k], entry)
end

function M.build()
  local notes = {}
  local by_name = {}
  local backlinks = {}
  state.backlinks = backlinks
  local files = vault.scan_notes()
  for _, path in ipairs(files) do
    local rel = vault.rel(path)
    local name = vault.note_name(path)
    local item = { path = path, rel = rel, name = name, title = name }
    notes[#notes + 1] = item
    by_name[name:lower()] = by_name[name:lower()] or {}
    table.insert(by_name[name:lower()], item)
    by_name[rel:lower()] = { item }

    local ok, lines = pcall(vim.fn.readfile, path)
    if ok and lines then
      for lnum, line in ipairs(lines) do
        for _, link in ipairs(parser.links_in_line(line)) do
          local target = link.target or ""
          local t = target:gsub("#.*$", "")
          t = t:gsub("^<", ""):gsub(">$", "")
          if t ~= "" then
            add_backlink(t, { source = path, source_rel = rel, lnum = lnum, line = line, link = link })
            add_backlink(vim.fn.fnamemodify(t, ":t:r"), { source = path, source_rel = rel, lnum = lnum, line = line, link = link })
          end
        end
      end
    end
  end
  state.notes = notes
  state.by_name = by_name
  state.backlinks = backlinks
  state.mtime = os.time()
  return state
end

function M.ensure()
  if #state.notes == 0 then M.build() end
  return state
end

function M.notes()
  return M.ensure().notes
end

function M.backlinks_for(path_or_name)
  M.ensure()
  local key = tostring(path_or_name or "")
  key = key:gsub("#.*$", "")
  local rel = vault.rel(key)
  local name = vim.fn.fnamemodify(key, ":t:r")
  local out = {}
  local seen = {}
  local function add(list)
    for _, e in ipairs(list or {}) do
      local id = e.source .. ":" .. e.lnum
      if not seen[id] then seen[id] = true out[#out+1] = e end
    end
  end
  add(state.backlinks[key:lower()])
  add(state.backlinks[rel:lower()])
  add(state.backlinks[name:lower()])
  add(state.backlinks[(name .. ".md"):lower()])
  return out
end

function M.invalidate()
  state.notes = {}
  state.by_name = {}
  state.backlinks = {}
  state.mtime = 0
end

return M

'';
}
