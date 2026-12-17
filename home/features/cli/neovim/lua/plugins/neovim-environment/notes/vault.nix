{ ... }:
{
  home.file.".config/nvim/lua/notes/vault.lua".text = ''
-- notes/vault.lua — vault path helpers and file scanning.
local M = {}
local cfg = require("notes.config")

local uv = vim.uv or vim.loop

local function norm(path)
  if not path or path == "" then return nil end
  local p = vim.fn.fnamemodify(path, ":p")
  if #p > 1 then p = p:gsub("/+$", "") end
  return p
end

function M.root()
  return norm(cfg.vault_path) or norm(vim.fn.getcwd())
end

function M.is_inside(path)
  local root = M.root()
  local p = norm(path)
  if not root or not p then return false end
  return p == root or p:sub(1, #root + 1) == root .. "/"
end

function M.join(...)
  return vim.fs.joinpath(...)
end

function M.rel(path)
  local root = M.root()
  local p = norm(path)
  if not root or not p then return path end
  if p == root then return "." end
  if p:sub(1, #root + 1) == root .. "/" then return p:sub(#root + 2) end
  return path
end

function M.abs(path)
  if not path or path == "" then return M.root() end
  if path:sub(1, 1) == "/" or path:match("^%a:[/\\]") then return norm(path) end
  return norm(M.join(M.root(), path))
end

function M.exists(path)
  local st = uv.fs_stat(path)
  return st ~= nil, st
end

local function is_excluded(name)
  for _, ex in ipairs(cfg.migration.exclude_dirs or {}) do
    if name == ex then return true end
  end
  return false
end

function M.scan_notes(opts)
  opts = opts or {}
  local root = opts.root or M.root()
  local out = {}
  local function walk(dir)
    local fd = uv.fs_scandir(dir)
    if not fd then return end
    while true do
      local name, t = uv.fs_scandir_next(fd)
      if not name then break end
      if not is_excluded(name) then
        local path = M.join(dir, name)
        if t == "directory" then
          walk(path)
        elseif t == "file" and name:match("%.md$") then
          out[#out + 1] = path
        end
      end
    end
  end
  walk(root)
  table.sort(out)
  return out
end

function M.read(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then return nil end
  return table.concat(lines, "\n")
end

function M.write(path, text)
  local dir = vim.fn.fnamemodify(path, ":h")
  pcall(vim.fn.mkdir, dir, "p")
  local lines = vim.split(text, "\n", { plain = true })
  return vim.fn.writefile(lines, path) == 0
end

function M.note_name(path)
  return (vim.fn.fnamemodify(path, ":t:r"))
end

return M

'';
}
