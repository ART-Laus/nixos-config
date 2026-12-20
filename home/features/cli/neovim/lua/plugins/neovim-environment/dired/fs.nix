# neovim_environment/dired/fs.nix — работа с файловой системой для Dired.
{ pkgs, ... }:
{
  home.file.".config/nvim/lua/dired/fs.lua".text = ''
-- dired/fs.lua — чтение каталогов, stat/права и безопасные файловые операции.
-- Все внешние команды вызываются через vim.system с массивом аргументов (без shell).

local M = {}

local uv = vim.uv or vim.loop
local bit = require("bit")

local S_IFMT  = 0xf000
local S_IFDIR = 0x4000
local S_IFLNK = 0xa000
local S_IFREG = 0x8000
local S_IFIFO = 0x1000
local S_IFCHR = 0x2000
local S_IFBLK = 0x6000
local S_IFSOCK = 0xc000

function M.normalize(path)
  if not path or path == "" then
    return vim.fn.getcwd()
  end
  local abs = vim.fn.fnamemodify(path, ":p")
  if #abs > 1 then
    abs = abs:gsub("/+$", "")
  end
  return abs
end

function M.parent(path)
  local norm = M.normalize(path)
  if norm == "/" then
    return "/"
  end
  return vim.fs.dirname(norm) or "/"
end

function M.join(dir, name)
  if dir == "/" then
    return "/" .. name
  end
  return dir .. "/" .. name
end

function M.exists(path)
  local ok, st = pcall(uv.fs_lstat, path)
  return ok and st ~= nil
end

function M.is_dir(path)
  local ok, st = pcall(uv.fs_stat, path)
  return ok and st ~= nil and st.type == "directory"
end

function M.mkdir_p(path)
  if not path or path == "" then
    return false, "пустой путь"
  end
  local ok = pcall(vim.fn.mkdir, path, "p")
  if ok and M.is_dir(path) then
    return true
  end
  -- Fallback for odd edge cases.
  local res = M.run({ "${pkgs.coreutils}/bin/mkdir", "-p", path })
  local err = M.failure(res)
  if err then
    return false, err
  end
  return true
end

function M.format_mode(mode)
  if not mode then
    return "??????????"
  end
  local ftype = bit.band(mode, S_IFMT)
  local tchar = "-"
  if ftype == S_IFDIR then
    tchar = "d"
  elseif ftype == S_IFLNK then
    tchar = "l"
  elseif ftype == S_IFIFO then
    tchar = "p"
  elseif ftype == S_IFCHR then
    tchar = "c"
  elseif ftype == S_IFBLK then
    tchar = "b"
  elseif ftype == S_IFSOCK then
    tchar = "s"
  end

  local function rwx(shift)
    local r = bit.band(mode, bit.lshift(4, shift)) ~= 0 and "r" or "-"
    local w = bit.band(mode, bit.lshift(2, shift)) ~= 0 and "w" or "-"
    local x = bit.band(mode, bit.lshift(1, shift)) ~= 0 and "x" or "-"
    return r .. w .. x
  end

  local u = rwx(6)
  local g = rwx(3)
  local o = rwx(0)
  if bit.band(mode, 0x0800) ~= 0 then
    u = u:sub(1, 2) .. (u:sub(3, 3) == "x" and "s" or "S")
  end
  if bit.band(mode, 0x0400) ~= 0 then
    g = g:sub(1, 2) .. (g:sub(3, 3) == "x" and "s" or "S")
  end
  if bit.band(mode, 0x0200) ~= 0 then
    o = o:sub(1, 2) .. (o:sub(3, 3) == "x" and "t" or "T")
  end

  return tchar .. u .. g .. o
end

function M.format_size(size)
  if not size then
    return "     ?"
  end
  if size < 1024 then
    return string.format("%5dB", size)
  elseif size < 1024 * 1024 then
    return string.format("%5.1fK", size / 1024)
  elseif size < 1024 * 1024 * 1024 then
    return string.format("%5.1fM", size / (1024 * 1024))
  else
    return string.format("%5.1fG", size / (1024 * 1024 * 1024))
  end
end

function M.list_dir(dir, opts)
  opts = opts or {}
  local norm = M.normalize(dir)
  local handle, err = uv.fs_scandir(norm)
  if not handle then
    return nil, err or ("не удалось открыть каталог: " .. norm)
  end

  local entries = {}
  while true do
    local name, typ = uv.fs_scandir_next(handle)
    if not name then
      break
    end
    local hidden = name:sub(1, 1) == "."
    if opts.show_hidden or not hidden then
      local full = M.join(norm, name)
      local ok_l, lst = pcall(uv.fs_lstat, full)
      local lstat = ok_l and lst or nil
      local is_link = (lstat and lstat.type == "link") or typ == "link"
      local target_stat = lstat
      local broken_link = false
      local link_target

      if is_link then
        local ok_r, tgt = pcall(uv.fs_readlink, full)
        if ok_r and tgt then
          link_target = tgt
        end
        local ok_s, st = pcall(uv.fs_stat, full)
        if ok_s and st then
          target_stat = st
        else
          broken_link = true
        end
      end

      local is_dir = (target_stat and target_stat.type == "directory") or (not is_link and typ == "directory")
      local mode = lstat and lstat.mode or nil
      local is_exec = not is_dir and not is_link and mode ~= nil and bit.band(mode, 0x49) ~= 0
      local mtime = (lstat and lstat.mtime and lstat.mtime.sec) or 0
      local size = (lstat and lstat.size) or 0

      entries[#entries + 1] = {
        name = name,
        path = full,
        is_dir = is_dir,
        is_link = is_link,
        broken_link = broken_link,
        link_target = link_target,
        is_exec = is_exec,
        hidden = hidden,
        mode = mode,
        perms = M.format_mode(mode),
        size = size,
        size_str = M.format_size(lstat and lstat.size or nil),
        mtime = mtime,
        mtime_str = lstat and os.date(opts.date_format or "%Y-%m-%d %H:%M", mtime) or "                ",
      }
    end
  end

  local sort_by = opts.sort or "name"
  local dirs_first = opts.dirs_first ~= false

  table.sort(entries, function(a, b)
    if dirs_first and a.is_dir ~= b.is_dir then
      return a.is_dir
    end
    if sort_by == "size" and a.size ~= b.size then
      return a.size > b.size
    elseif sort_by == "mtime" and a.mtime ~= b.mtime then
      return a.mtime > b.mtime
    end
    local la, lb = a.name:lower(), b.name:lower()
    if la ~= lb then
      return la < lb
    end
    return a.name < b.name
  end)

  return entries, nil
end

function M.run(cmd, opts)
  local ok, res = pcall(function()
    return vim.system(cmd, { text = true, cwd = opts and opts.cwd }):wait()
  end)
  if not ok then
    return { code = -1, stderr = tostring(res) }
  end
  return res
end

function M.failure(res)
  if res.code ~= 0 or (res.signal or 0) ~= 0 then
    local msg = vim.trim(res.stderr or "")
    return msg ~= "" and msg or ("код %s, сигнал %s"):format(res.code, res.signal or 0)
  end
end

local function run_sync(cmd)
  local err = M.failure(M.run(cmd))
  return not err, err
end

function M.mkdir_p(path)
  if M.exists(path) then
    return false, "уже существует: " .. path
  end
  local ok, res = pcall(vim.fn.mkdir, path, "p")
  if not ok or res ~= 1 then
    -- mkdir() may return 0 for pre-existing paths or races; report real state.
    if M.is_dir(path) then
      return false, "уже существует: " .. path
    end
    local msg = tostring(res)
    if msg == "0" or msg == "nil" then msg = "не удалось создать каталог (проверь путь/права)" end
    return false, msg .. ": " .. path
  end
  if not M.is_dir(path) then
    return false, "каталог не создан: " .. path
  end
  return true, nil
end

function M.touch(path)
  if M.exists(path) then
    return false, "уже существует: " .. path
  end
  local parent = M.parent(path)
  if not M.exists(parent) then
    local ok_p, res_p = pcall(vim.fn.mkdir, parent, "p")
    if (not ok_p or res_p ~= 1) and not M.is_dir(parent) then
      return false, "не удалось создать родительский каталог: " .. parent
    end
  end
  local fd, err = uv.fs_open(path, "wx", 420)
  if not fd then
    return false, (err or "не удалось создать файл") .. ": " .. path
  end
  pcall(uv.fs_close, fd)
  return true, nil
end

function M.copy(src, dst)
  if not M.exists(src) then
    return false, "источник не найден: " .. src
  end
  if M.exists(dst) then
    return false, "цель уже существует: " .. dst
  end
  return run_sync({ "${pkgs.coreutils}/bin/cp", "-a", "--", src, dst })
end

function M.move(src, dst)
  if not M.exists(src) then
    return false, "источник не найден: " .. src
  end
  if M.exists(dst) then
    return false, "цель уже существует: " .. dst
  end
  local ok = pcall(uv.fs_rename, src, dst)
  if ok and M.exists(dst) then
    return true, nil
  end
  return run_sync({ "${pkgs.coreutils}/bin/mv", "-n", "--", src, dst })
end

function M.delete(path)
  if not M.exists(path) then
    return false, "не найден: " .. path
  end
  return run_sync({ "${pkgs.coreutils}/bin/rm", "-rf", "--", path })
end

function M.chmod(path, mode_str)
  if not M.exists(path) then
    return false, "не найден: " .. path
  end
  return run_sync({ "${pkgs.coreutils}/bin/chmod", mode_str, "--", path })
end

--- Асинхронно выполнить команду; cb(res) вызывается в основном цикле.
function M.run_async(cmd, opts, cb)
  opts = opts or {}
  local ok, err = pcall(function()
    return vim.system(cmd, { text = true, cwd = opts.cwd }, function(res)
      vim.schedule(function()
        cb(res or { code = -1 })
      end)
    end)
  end)
  if not ok then
    vim.schedule(function()
      cb({ code = -1, stderr = tostring(err) })
    end)
  end
end

-- Для переименования и публикации архивов: цель могла появиться после подтверждения.
function M.move_new(src, dst, done)
  M.run_async({ "${pkgs.coreutils}/bin/mv", "-T", "--update=none-fail", "--", src, dst }, {}, function(res)
    done(M.failure(res))
  end)
end

-- Обе операции отказываются заменять существующую цель на уровне ФС.
function M.link(target, link_path, hard, done)
  local callback = vim.schedule_wrap(function(err) done(err) end)
  local request, err
  if hard then
    request, err = uv.fs_link(target, link_path, callback)
  else
    request, err = uv.fs_symlink(target, link_path, {}, callback)
  end
  if not request then callback(err or "Не удалось создать ссылку") end
end

return M
'';
}
