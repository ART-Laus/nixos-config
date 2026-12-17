# neovim_environment/minibuffer/scopes.nix — компонент Minibuffer.
# Lua-код встроен дословно: содержимое развёртываемого файла
# .config/nvim/lua/minibuffer/scopes.lua не изменилось ни на байт.
{ ... }:
{
  home.file.".config/nvim/lua/minibuffer/scopes.lua".text = ''
-- minibuffer/scopes.lua — области поиска файлов.
--
-- Project    — git root (или cwd, если git нет).
-- Launch     — каталог запуска Neovim, зафиксированный при старте.
-- Home       — домашний каталог пользователя.
-- Filesystem — корень / (без /proc, /sys, /dev).
-- Custom     — произвольный каталог (например, вставленный из clipboard).
--
-- Модуль не меняет cwd/lcd: область поиска передаётся только как cwd
-- дочернего процесса rg/fd.

local M = {}

local ROOT_MARKERS = {
  ".git",
  ".hg",
  ".svn",
  "flake.nix",
  "package.json",
  "go.mod",
  "Cargo.toml",
  "pyproject.toml",
  "Makefile",
}

local LABELS = {
  project = "Project",
  launch = "Launch",
  home = "Home",
  filesystem = "Filesystem",
  custom = "Custom",
}

local ORDER = { "project", "launch", "home", "filesystem" }

local launch_dir

local function normalize_dir(path)
  if not path or path == "" then
    return nil
  end
  local p = vim.fn.fnamemodify(path, ":p")
  if #p > 1 then
    p = p:gsub("/+$", "")
  end
  return p
end

--- Зафиксировать каталог запуска (вызывается один раз при setup).
function M.capture_launch(dir)
  if not launch_dir then
    launch_dir = normalize_dir(dir or vim.fn.getcwd()) or vim.fn.getcwd()
  end
  return launch_dir
end

function M.launch_dir()
  return launch_dir or normalize_dir(vim.fn.getcwd()) or vim.fn.getcwd()
end

function M.home_dir()
  local home = vim.env.HOME
  if home and home ~= "" then
    return normalize_dir(home) or home
  end
  return normalize_dir(vim.fn.expand("~")) or vim.fn.expand("~")
end

function M.project_root(bufnr)
  local ok, root = pcall(vim.fs.root, bufnr or 0, ROOT_MARKERS)
  if ok and root then
    return normalize_dir(root) or root
  end
  return normalize_dir(vim.fn.getcwd()) or vim.fn.getcwd()
end

function M.root(id, bufnr)
  if id == "project" then
    return M.project_root(bufnr)
  elseif id == "launch" then
    return M.launch_dir()
  elseif id == "home" then
    return M.home_dir()
  elseif id == "filesystem" then
    return "/"
  end
  return nil
end

function M.label(id)
  return LABELS[id] or id
end

function M.order()
  return vim.deepcopy(ORDER)
end

function M.make(id, opts)
  opts = opts or {}
  local scope = {
    id = id,
    label = opts.label or LABELS[id] or id,
  }
  if id == "custom" then
    scope.root = normalize_dir(opts.root)
  elseif id ~= nil then
    scope.root = opts.root and normalize_dir(opts.root) or M.root(id, opts.bufnr)
  end
  return scope
end

--- Вернуть область с актуальным корнем (project пересчитывается).
function M.resolve(scope, bufnr)
  if type(scope) == "string" then
    return M.make(scope, { bufnr = bufnr })
  end
  if not scope then
    return M.make("project", { bufnr = bufnr })
  end
  if scope.id == "custom" then
    local copy = vim.deepcopy(scope)
    copy.root = normalize_dir(copy.root) or copy.root
    return copy
  end
  local copy = vim.deepcopy(scope)
  copy.root = M.root(copy.id, bufnr)
  copy.label = LABELS[copy.id] or copy.label
  return copy
end

function M.cycle(current_id, delta)
  local idx = 1
  for i, id in ipairs(ORDER) do
    if id == current_id then
      idx = i
    end
  end
  idx = ((idx - 1 + (delta or 1)) % #ORDER) + 1
  return ORDER[idx]
end

return M
'';
}
