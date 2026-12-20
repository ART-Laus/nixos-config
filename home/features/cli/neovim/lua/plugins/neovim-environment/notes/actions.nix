{ ... }:
{
  home.file.".config/nvim/lua/notes/actions.lua".text = ''
-- notes/actions.lua — editor-level actions used by commands, keymaps and the
-- Obsidian command registry (callouts, highlights, case, panels, link opens).

local M = {}

local CALLOUTS = {
  "note", "abstract", "summary", "tldr", "info", "todo", "tip", "hint",
  "important", "success", "check", "done", "question", "help", "faq",
  "warning", "caution", "attention", "failure", "fail", "missing",
  "danger", "error", "bug", "example", "quote", "cite",
}

local HIGHLIGHT_COLORS = {
  Blue = "#7fb4ff",
  Cyan = "#7fe3e3",
  Green = "#8fdc8f",
  Grey = "#b0b0b0",
  Orange = "#ffb066",
  Pink = "#ff9ecf",
  Purple = "#c39bff",
  Red = "#ff8080",
  Yellow = "#ffe066",
}

M.callouts = CALLOUTS
M.highlight_colors = HIGHLIGHT_COLORS

-- ── lists ─────────────────────────────────────────────────────────────────

function M.toggle_bullet_list()
  local line = vim.api.nvim_get_current_line()
  if line:match("^%s*[-*+] ") then
    vim.api.nvim_set_current_line((line:gsub("^(%s*)[-*+] ", "%1", 1)))
  else
    vim.api.nvim_set_current_line((line:gsub("^(%s*)", "%1- ", 1)))
  end
end

function M.toggle_numbered_list()
  local line = vim.api.nvim_get_current_line()
  local indent = line:match("^%s*") or ""
  if line:match("^%s*%d+[.)] ") then
    vim.api.nvim_set_current_line((line:gsub("^(%s*)%d+[.)] ", "%1", 1)))
  else
    vim.api.nvim_set_current_line(indent .. "1. " .. line:sub(#indent + 1))
  end
end

-- ── callouts ──────────────────────────────────────────────────────────────

function M.insert_callout(kind)
  kind = kind or "note"
  local line = vim.api.nvim_get_current_line()
  local indent = line:match("^%s*") or ""
  local body = vim.trim(line)
  if body == "" then
    vim.api.nvim_set_current_line(indent .. "> [!" .. kind .. "]")
  else
    vim.api.nvim_set_current_line(indent .. "> [!" .. kind .. "] " .. body)
  end
end

function M.pick_callout()
  local ok, mb = pcall(require, "minibuffer")
  local entries = {}
  for _, c in ipairs(CALLOUTS) do
    entries[#entries + 1] = { value = c, display = c, data = { kind = c } }
  end
  local function apply(entry)
    M.insert_callout(entry.data and entry.data.kind)
  end
  if ok then
    mb.open({ title = "Callout", load = function(_, done) done(entries) end, action = function(_, entry) apply(entry) end })
  else
    vim.ui.select(CALLOUTS, { prompt = "Callout" }, function(c)
      if c then M.insert_callout(c) end
    end)
  end
end

-- ── highlights (highlightr parity) ────────────────────────────────────────

local function wrap_visual(fn)
  vim.cmd('normal! "zy')
  local t = vim.fn.getreg("z")
  vim.fn.setreg("z", fn(t))
  vim.cmd('normal! gv"zp')
end

function M.highlight(color)
  color = color or "Yellow"
  local hex = HIGHLIGHT_COLORS[color]
  if not hex then
    vim.notify("Notes: unknown highlight color " .. tostring(color), vim.log.levels.WARN)
    return
  end
  local open = string.format('<mark style="background: %s">', hex)
  if vim.fn.mode():match("[vV\22]") then
    wrap_visual(function(t)
      if t:match("^<mark.->.*</mark>$") then
        return (t:gsub("^<mark[^>]*>", ""):gsub("</mark>$", ""))
      end
      return open .. t .. "</mark>"
    end)
  else
    local word = vim.fn.expand("<cword>")
    if word == "" then return end
    local line = vim.api.nvim_get_current_line()
    local col = vim.api.nvim_win_get_cursor(0)[2] + 1
    local s, e = line:find(vim.pesc(word), 1)
    local best
    while s do
      if col >= s and col <= e then best = { s, e } break end
      best = best or { s, e }
      s, e = line:find(vim.pesc(word), e + 1)
    end
    if not best then return end
    vim.api.nvim_set_current_line(
      line:sub(1, best[1] - 1) .. open .. line:sub(best[1], best[2]) .. "</mark>" .. line:sub(best[2] + 1)
    )
  end
end

function M.unhighlight()
  local line = vim.api.nvim_get_current_line()
  if line:find("<mark", 1, true) then
    vim.api.nvim_set_current_line((line:gsub("<mark[^>]*>", ""):gsub("</mark>", "")))
    return
  end
  if vim.fn.mode():match("[vV\22]") then
    wrap_visual(function(t)
      return (t:gsub("<mark[^>]*>", ""):gsub("</mark>", ""))
    end)
  end
end

-- ── text case ─────────────────────────────────────────────────────────────

function M.text_case(kind)
  local cmd = kind == "upper" and "gU" or "gu"
  if vim.fn.mode():match("[vV\22]") then
    vim.cmd("normal! " .. cmd)
  else
    vim.cmd("normal! " .. cmd .. "iw")
  end
end

-- ── code blocks ───────────────────────────────────────────────────────────

function M.insert_code_block(lang)
  lang = lang or "python"
  local line = vim.api.nvim_get_current_line()
  local indent = line:match("^%s*") or ""
  vim.api.nvim_set_current_line(indent .. "```" .. lang)
  vim.api.nvim_buf_set_lines(0, vim.api.nvim_win_get_cursor(0)[1], vim.api.nvim_win_get_cursor(0)[1], false, {
    indent .. "```",
  })
end

-- ── link opening variants ─────────────────────────────────────────────────

function M.open_link_in_split()
  local links = require("notes.links")
  local parser = require("notes.parser")
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local link = parser.link_at_col(line, col)
  if not link then
    vim.notify("Notes: no link under cursor", vim.log.levels.INFO)
    return
  end
  local ok_m, media = pcall(require, "notes.media")
  if ok_m and media.open_target and media.open_target(link.target) then return end
  local r = links.resolve(link.target, vim.api.nvim_buf_get_name(0))
  if r.type == "url" then
    vim.ui.open(r.url)
    return
  end
  if r.path then
    vim.cmd("vsplit " .. vim.fn.fnameescape(r.path))
  end
end

function M.open_link_in_tab()
  local links = require("notes.links")
  local parser = require("notes.parser")
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local link = parser.link_at_col(line, col)
  if not link then
    vim.notify("Notes: no link under cursor", vim.log.levels.INFO)
    return
  end
  local ok_m, media = pcall(require, "notes.media")
  if ok_m and media.open_target and media.open_target(link.target) then return end
  local r = links.resolve(link.target, vim.api.nvim_buf_get_name(0))
  if r.type == "url" then
    vim.ui.open(r.url)
    return
  end
  if r.path then
    vim.cmd("tabedit " .. vim.fn.fnameescape(r.path))
  end
end

-- ── buffers / tabs ────────────────────────────────────────────────────────

function M.goto_buffer(n)
  local bufs = vim.fn.getbufinfo({ buflisted = 1 })
  table.sort(bufs, function(a, b) return a.bufnr < b.bufnr end)
  local target = bufs[n]
  if target then
    vim.cmd("buffer " .. target.bufnr)
  else
    vim.notify("Notes: no buffer #" .. tostring(n), vim.log.levels.INFO)
  end
end

function M.go_back() vim.cmd("normal! \4") end
function M.go_forward() vim.cmd("normal! \5") end
function M.new_tab() vim.cmd("tabnew") end

-- ── side panel (outline + backlinks) ─────────────────────────────────────

local function panel_lines()
  local outline = require("notes.outline")
  local index = require("notes.index")
  local out = { "# Outline", "" }
  for _, e in ipairs(outline.entries()) do
    out[#out + 1] = string.rep("  ", e.level - 1) .. "- " .. e.text .. "  (L" .. e.lnum .. ")"
  end
  out[#out + 1] = ""
  out[#out + 1] = "# Backlinks"
  out[#out + 1] = ""
  for _, b in ipairs(index.backlinks_for(vim.api.nvim_buf_get_name(0))) do
    out[#out + 1] = string.format("- %s:%d", b.source_rel, b.lnum)
  end
  return out
end

function M.toggle_panel()
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.bo[b].filetype == "notes-panel" then
      pcall(vim.api.nvim_win_close, w, true)
      return true
    end
  end
  vim.cmd("botright vsplit")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(0, buf)
  vim.bo[buf].filetype = "notes-panel"
  vim.bo[buf].bufhidden = "wipe"
  vim.wo[0].wrap = true
  vim.wo[0].number = false
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, panel_lines())
  vim.keymap.set("n", "q", function()
    pcall(vim.api.nvim_win_close, 0, true)
  end, { buffer = buf, silent = true, desc = "Close notes panel" })
  vim.keymap.set("n", "r", function()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, panel_lines())
  end, { buffer = buf, silent = true, desc = "Refresh notes panel" })
  return true
end

function M.refresh_panel()
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.bo[b].filetype == "notes-panel" then
      vim.api.nvim_buf_set_lines(b, 0, -1, false, panel_lines())
    end
  end
end

-- ── external helpers ─────────────────────────────────────────────────────

--- Translate selection/word using translate-shell when available.
function M.translate_selection()
  if vim.fn.executable("trans") ~= 1 then
    vim.notify("Notes: translator unavailable (translate-shell `trans` not installed)", vim.log.levels.WARN)
    return false
  end
  local text
  if vim.fn.mode():match("[vV\22]") then
    vim.cmd('normal! "zy')
    text = vim.fn.getreg("z")
  else
    text = vim.fn.expand("<cword>")
  end
  if text == "" then return false end
  vim.system({ "trans", "-b", ":ru", text }, { text = true }, function(res)
    vim.schedule(function()
      local out = vim.trim(res.stdout or "")
      if out == "" then
        vim.notify("Notes: empty translation", vim.log.levels.WARN)
        return
      end
      vim.notify(out, vim.log.levels.INFO)
    end)
  end)
  return true
end

function M.unavailable(feature, hint)
  vim.notify("Notes: " .. feature .. " is not available in this environment" .. (hint and (" — " .. hint) or ""),
    vim.log.levels.WARN)
  return false
end

return M

'';
}
