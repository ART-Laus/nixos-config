{ ... }:
{
  home.file.".config/nvim/lua/notes/attachments.lua".text = ''
-- notes/attachments.lua — image paste & attachment links
-- (obsidian-paste-image-rename / url-into-selection / auto-link-title parity).
--
-- Paste image: saved into the attachments dir with a prompted name, link
-- inserted in the canonical syntax. Paste URL over a selection wraps it.
-- Requires wl-paste/xclip (Wayland/X) for clipboard image support.

local M = {}

local cfg = require("notes.config")
local vault = require("notes.vault")

local function attachments_root()
  return vault.join(vault.root(), cfg.attachments_dir)
end

local function clipboard_image()
  local cmds
  if vim.env.WAYLAND_DISPLAY then
    cmds = {
      { "wl-paste", "--type", "image/png" },
      { "wl-paste", "--type", "image/jpeg" },
    }
  elseif vim.env.DISPLAY then
    cmds = { { "xclip", "-selection", "clipboard", "-t", "image/png", "-o" } }
  else
    return nil
  end
  for _, cmd in ipairs(cmds) do
    local res = vim.system(cmd, { text = false }):wait()
    if res.code == 0 and res.stdout and #res.stdout > 0 then
      return res.stdout
    end
  end
  return nil
end

local function insert_link(text)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local newline = line:sub(1, col) .. text .. line:sub(col + 1)
  vim.api.nvim_set_current_line(newline)
  pcall(vim.api.nvim_win_set_cursor, 0, { row, col + #text })
end

--- Save clipboard image as an attachment and insert a link.
function M.paste_image()
  local data = clipboard_image()
  if not data then
    vim.notify("Notes: no image in clipboard (need wl-paste or xclip)", vim.log.levels.WARN)
    return false
  end

  local function save(name)
    name = vim.trim(name or "")
    if name == "" then name = os.date("image-%Y%m%d-%H%M%S") end
    name = name:gsub("%s+", "-"):gsub("[^%w%-_.]", "")
    if not name:match("%.(png|jpe?g|gif|webp)$") then name = name .. ".png" end
    local dir = attachments_root()
    vim.fn.mkdir(dir, "p")
    local path = vault.join(dir, name)
    if vim.fn.filereadable(path) == 1 and vim.fn.confirm("Overwrite " .. name .. "?", "&Yes\n&No") ~= 1 then
      return
    end
    local f = io.open(path, "wb")
    if not f then
      vim.notify("Notes: cannot write " .. path, vim.log.levels.ERROR)
      return
    end
    f:write(data)
    f:close()
    local rel = vault.rel(path)
    insert_link(string.format("![[%s][%s]]", vim.fn.fnamemodify(name, ":r"), rel))
    vim.notify("Notes: image saved to " .. rel, vim.log.levels.INFO)
  end

  local mb_ok, mb = pcall(require, "minibuffer")
  if mb_ok then
    mb.prompt({ title = "Image name", default = os.date("image-%Y%m%d-%H%M%S"), on_submit = save })
  else
    vim.ui.input({ prompt = "Image name: " }, save)
  end
  return true
end

--- Attach a file: copy it into attachments and link it.
function M.attach_file()
  local function attach(src)
    src = vim.trim(src or "")
    if src == "" then return end
    if not vim.loop.fs_stat(src) then
      vim.notify("Notes: file not found: " .. src, vim.log.levels.ERROR)
      return
    end
    local name = vim.fn.fnamemodify(src, ":t")
    local dir = attachments_root()
    vim.fn.mkdir(dir, "p")
    local dst = vault.join(dir, name)
    if vim.fn.filereadable(dst) == 1 and vim.fn.confirm("Overwrite " .. name .. "?", "&Yes\n&No") ~= 1 then
      return
    end
    local ok = vim.uv.fs_copyfile(src, dst)
    if not ok then
      vim.notify("Notes: copy failed", vim.log.levels.ERROR)
      return
    end
    local rel = vault.rel(dst)
    insert_link(string.format("[[%s][%s]]", vim.fn.fnamemodify(name, ":r"), rel))
  end
  local mb_ok, mb = pcall(require, "minibuffer")
  if mb_ok then
    mb.prompt({ title = "Attach file (absolute path)", on_submit = attach })
  else
    vim.ui.input({ prompt = "File to attach: " }, attach)
  end
end

--- Paste a URL: wrap the visual selection (url-into-selection parity) or
--- fetch the page title (auto-link-title parity) and insert as a link.
function M.paste_url()
  local reg = vim.fn.getreg("+")
  local url = vim.trim(reg or "")
  if url == "" or not url:match("^%a[%w+.-]*://") then
    vim.notify("Notes: clipboard has no URL", vim.log.levels.WARN)
    return false
  end

  local mode = vim.fn.mode()
  if mode:match("[vV\22]") then
    -- wrap the selection, keep the URL reachable
    vim.cmd('normal! "zy')
    local t = vim.fn.getreg("z")
    vim.fn.setreg("z", string.format("[[%s][%s]]", t, url))
    vim.cmd('normal! gv"zp')
    return true
  end

  local function insert(title)
    title = vim.trim(title or "")
    if title == "" or title == url then title = url end
    insert_link(string.format("[[%s][%s]]", title, url))
  end

  -- try to fetch the page title (curl is optional)
  if vim.fn.executable("curl") == 1 then
    vim.system({ "curl", "-Ls", "--max-time", "8", url }, { text = true }, function(res)
      vim.schedule(function()
        local title = (res.stdout or ""):match("<title[^>]*>(.-)</title>")
        if title then
          title = title:gsub("%s+", " "):gsub("&amp;", "&"):gsub("&lt;", "<"):gsub("&gt;", ">"):gsub('&quot;', '"')
        end
        insert(title)
      end)
    end)
  else
    insert(url)
  end
  return true
end

return M

'';
}
