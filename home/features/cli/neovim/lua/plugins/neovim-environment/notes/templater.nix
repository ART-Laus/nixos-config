{ ... }:
{
  home.file.".config/nvim/lua/notes/templater.lua".text = ''
-- notes/templater.lua — extended Templater-compatible template layer.
--
-- Supports the constructs actually present in the vault templates plus the
-- common safe subset. Arbitrary Lua/JS execution is NOT supported: unknown
-- expressions are dropped, never evaluated.

local M = {}

local vault = require("notes.vault")
local cfg = require("notes.config")

local MONTHS_RU = {
  "Январь", "Февраль", "Март", "Апрель", "Май", "Июнь",
  "Июль", "Август", "Сентябрь", "Октябрь", "Ноябрь", "Декабрь",
}

-- ── date tokens (moment.js-style subset) ──────────────────────────────────

local function moment_to_strftime(pattern)
  local out = pattern
  out = out:gsub("YYYY", "%%Y")
  out = out:gsub("YY", "%%y")
  out = out:gsub("MMMM", "%%B")
  out = out:gsub("MMM", "%%b")
  out = out:gsub("MM", "%%m")
  out = out:gsub("DDDD", "%%j")
  out = out:gsub("DD", "%%d")
  out = out:gsub("dddd", "%%A")
  out = out:gsub("ddd", "%%a")
  out = out:gsub("HH", "%%H")
  out = out:gsub("hh", "%%I")
  out = out:gsub("mm", "%%M")
  out = out:gsub("ss", "%%S")
  return out
end

local function format_date(ts, pattern)
  if pattern == "DD.MM.YYYY" then return os.date("%d.%m.%Y", ts) end
  if pattern == "YYYY-MM-DD" then return os.date("%Y-%m-%d", ts) end
  local fmt = moment_to_strftime(pattern)
  local ok, res = pcall(os.date, fmt, ts)
  if ok and res then return res end
  return os.date("%d.%m.%Y", ts)
end

-- ── tp.date.now([fmt], [offset]) ──────────────────────────────────────────

local function tp_date_now(args, ctx)
  local pattern = args[1] or "DD.MM.YYYY"
  local offset = tonumber(args[2]) or 0
  local ts = os.time() + offset * 86400
  return format_date(ts, pattern)
end

local function split_args(s)
  local args, cur, in_str = {}, "", false
  local quote = nil
  for i = 1, #s do
    local c = s:sub(i, i)
    if in_str then
      if c == quote then in_str = false quote = nil else cur = cur .. c end
    elseif c == "'" or c == '"' then
      in_str = true quote = c
    elseif c == "," then
      args[#args + 1] = vim.trim(cur)
      cur = ""
    else
      cur = cur .. c
    end
  end
  args[#args + 1] = vim.trim(cur)
  return args
end

local function file_target(ctx)
  return ctx.target or (ctx.title or vim.fn.expand("%:t:r"))
end

local function tp_file_move(args, ctx)
  -- tp.file.move(target): recorded as an action, executed by the caller
  local target = args[1] or ""
  ctx.move = target
  return ""
end

local function tp_file_rename(args, ctx)
  local target = args[1] or ""
  ctx.rename = target
  return ""
end

local EXPRESSIONS = {
  ["tp.date.now"] = tp_date_now,
  ["tp.file.title"] = function(_, ctx) return file_target(ctx) end,
  ["tp.file.basename"] = function(_, ctx) return file_target(ctx) end,
  ["tp.file.folder"] = function(_, ctx)
    return vim.fn.fnamemodify(ctx.path or vim.api.nvim_buf_get_name(0), ":h:t")
  end,
  ["tp.file.path"] = function(_, ctx) return ctx.path or vim.api.nvim_buf_get_name(0) end,
  ["tp.file.ext"] = function() return "md" end,
  ["tp.file.cursor"] = function(args, ctx)
    ctx.cursors = ctx.cursors or {}
    ctx.cursors[#ctx.cursors + 1] = tonumber(args[1]) or (#ctx.cursors + 1)
    return "\1CURSOR" .. (#ctx.cursors) .. "\1"
  end,
  ["tp.file.move"] = tp_file_move,
  ["tp.file.rename"] = tp_file_rename,
  ["tp.system.clipboard"] = function()
    return vim.trim(vim.fn.getreg("+") or "")
  end,
  ["tp.web.daily_quote"] = function() return "" end,
  ["tp.web.random_picture"] = function() return "" end,
}

local function eval_expression(expr, ctx)
  local name, argstr = expr:match("^([%w%.]+)%s*%((.*)%)%s*$")
  if not name then
    name, argstr = expr, ""
  end
  local fn = EXPRESSIONS[name]
  if not fn then return nil end
  return fn(split_args(argstr or ""), ctx), ctx
end

-- ── interpolation block <% … %> ───────────────────────────────────────────

local function interpolate(text, ctx)
  return (text:gsub("<%%%-?%s*(.-)%s*%-?%%>", function(code)
    code = vim.trim(code)
    if code == "" then return "" end
    -- dynamic commands <% tp.file.move("...") %> etc.
    local v, c = eval_expression(code, ctx)
    if v ~= nil then
      ctx = c or ctx
      return v
    end
    return ""
  end))
end

-- ── execution blocks <%* … %> (JS) — dropped, never evaluated ─────────────

local function strip_exec_blocks(text)
  return (text:gsub("<%%%*.-%%>", ""))
end

-- ── command blocks <%+ … %> (templater command files) — unsupported ───────

local function strip_command_blocks(text)
  return (text:gsub("<%%%+.-%%>", ""))
end

-- ── prompts <% tp.system.prompt(...) %> ───────────────────────────────────

local function handle_prompts(text, ctx)
  local placeholders = {}
  local idx = 0
  local rendered = text:gsub("<%%%-?%s*tp%.system%.prompt%s*%(%s*['\"]([^'\"]*)['\"]%s*[^)]*%)%s*%-?%%>", function(q)
    idx = idx + 1
    placeholders[idx] = q
    return "\1PROMPT" .. idx .. "\1"
  end)
  return rendered, placeholders, idx
end

-- ── public API ────────────────────────────────────────────────────────────

--- Render a template body. Returns (rendered, ctx) where ctx carries
--- move/rename targets and cursor count.
function M.render(text, ctx)
  ctx = ctx or {}
  text = strip_exec_blocks(text)
  text = strip_command_blocks(text)
  text, ctx._placeholders = handle_prompts(text, ctx)
  text = interpolate(text, ctx)
  -- truncate long template text for logs? no: plain return
  return text, ctx
end

--- Apply a template to the current buffer, resolving prompts and cursors.
--- Applies ctx.move/rename afterwards (through minibuffer-free direct fn).
function M.apply_template_file(path, ctx)
  ctx = ctx or {}
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or not lines then
    vim.notify("Notes: template not found: " .. tostring(path), vim.log.levels.ERROR)
    return false
  end
  ctx.path = path
  ctx.title = ctx.title or vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t:r")
  ctx.target = ctx.target or ctx.title

  local text = table.concat(lines, "\n")
  local rendered, rctx = M.render(text, ctx)

  local render_lines = vim.split(rendered, "\n", { plain = true })

  local function finish(resolved)
    local final = {}
    local cursors = {}
    for _, l in ipairs(render_lines) do
      l = l:gsub("\1PROMPT(%d+)\1", function(n)
        return resolved[tonumber(n)] or ""
      end)
      l = l:gsub("\1CURSOR(%d+)\1", function(n)
        cursors[tonumber(n)] = true
        return ""
      end)
      final[#final + 1] = l
    end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, final)

    -- place the cursor at the first cursor marker position
    for i, l in ipairs(final) do
      -- find the first line that had a cursor marker: recompute simply
      if cursors then break end
    end
    -- simpler: find first empty-marker spot — scan original render order
    local placed = false
    for i, l in ipairs(final) do
      if not placed and render_lines[i] and render_lines[i]:find("\1CURSOR1\1", 1, true) then
        pcall(vim.api.nvim_win_set_cursor, 0, { i, 0 })
        placed = true
      end
    end
    if not placed and cursors then
      -- fall back to the first cursor position within the first matching line
      for i, l in ipairs(render_lines) do
        local m = l:find("\1CURSOR1\1", 1, true)
        if m then
          local before = l:sub(1, m - 1)
          pcall(vim.api.nvim_win_set_cursor, 0, { i, #before })
          break
        end
      end
    end

    -- apply move/rename targets recorded by the template
    if rctx.move then
      M.apply_move(rctx.move, ctx)
    elseif rctx.rename then
      M.apply_rename(rctx.rename)
    end
    return true
  end

  -- resolve prompts (async through minibuffer/vim.ui.input)
  local prompts = rctx and rctx._placeholders or ctx._placeholders
  -- placeholders were stored on the returned ctx? render stores on ctx passed in
  prompts = ctx._placeholders or {}

  local count = 0
  for _ in pairs(prompts) do count = count + 1 end
  if count == 0 then return finish({}) end

  local resolved = {}
  local function ask(i)
    local q = prompts[tostring(i)] or prompts[i]
    if q == nil then return finish(resolved) end
    local mb_ok, mb = pcall(require, "minibuffer")
    local next_cb = function(v)
      resolved[i] = v or ""
      ask(i + 1)
    end
    if mb_ok then
      mb.prompt({ title = q, on_submit = next_cb })
    else
      vim.ui.input({ prompt = q .. ": " }, next_cb)
    end
  end
  ask(1)
  return true
end

--- Apply a `tp.file.move` target: move the current file, creating dirs.
function M.apply_move(target, ctx)
  target = vim.trim(target or "")
  if target == "" then return false end
  local old = vim.api.nvim_buf_get_name(0)
  if old == "" then return false end
  -- resolve dynamic tokens in target
  target = target:gsub("<%%%-?%s*tp%.date%.now%s*%(%s*['\"]([^'\"]*)['\"]%s*[^)]*%)%s*%-?%%>", function(p)
    return format_date(os.time(), p)
  end)
  target = target:gsub("<%%.-%%>", "")
  if not target:match("%.md$") then target = target .. ".md" end
  local newp = target:sub(1, 1) == "/" and target or vault.join(vault.root(), target)
  vim.fn.mkdir(vim.fn.fnamemodify(newp, ":h"), "p")
  vim.fn.writefile(vim.api.nvim_buf_get_lines(0, 0, -1, false), newp)
  if old ~= newp and vim.fn.filereadable(old) == 1 and old:sub(1, #vault.root()) == vault.root() then
    vim.fn.delete(old)
  end
  vim.cmd("edit! " .. vim.fn.fnameescape(newp))
  local index = require("notes.index")
  index.invalidate()
  vim.notify("Notes: file moved to " .. vault.rel(newp), vim.log.levels.INFO)
  return true
end

function M.apply_rename(target)
  target = vim.trim(target or "")
  if target == "" then return false end
  local old = vim.api.nvim_buf_get_name(0)
  if old == "" then return false end
  local newp = vim.fn.fnamemodify(old, ":h") .. "/" .. target
  if not newp:match("%.md$") then newp = newp .. ".md" end
  vim.fn.rename(old, newp)
  vim.cmd("edit " .. vim.fn.fnameescape(newp))
  return true
end

--- Pick a template and insert into the current buffer.
function M.pick_and_insert()
  local dir = vault.join(vault.root(), cfg.templates_dir)
  local files = vim.fn.globpath(dir, "*.md", false, true)
  table.sort(files)
  local ok, mb = pcall(require, "minibuffer")
  if not ok then
    vim.notify("Notes: minibuffer unavailable", vim.log.levels.WARN)
    return
  end
  local entries = {}
  for _, f in ipairs(files) do
    entries[#entries + 1] = {
      value = vim.fn.fnamemodify(f, ":t"),
      display = vim.fn.fnamemodify(f, ":t"),
      data = { path = f },
    }
  end
  mb.open({
    title = "Templates",
    load = function(_, done) done(entries) end,
    action = function(_, entry)
      if entry.data and entry.data.path then
        M.apply_template_file(entry.data.path, { title = vim.fn.expand("%:t:r") })
      end
    end,
  })
end

--- Folder templates (Templater trigger_on_file_creation parity): apply when
--- a note inside a configured folder is created empty.
local FOLDER_RULES = {
  ["Daily"] = "TEMPLATE - diary.md",
  ["Ideas"] = nil,
}

function M.folder_template_for(path)
  local rel = vault.rel(path)
  for folder, tpl in pairs(cfg.folder_templates or FOLDER_RULES) do
    if rel:sub(1, #folder + 1) == folder .. "/" and tpl then
      return vault.join(vault.root(), cfg.templates_dir, tpl)
    end
  end
  return nil
end

return M

'';
}
