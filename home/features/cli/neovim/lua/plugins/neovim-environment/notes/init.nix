{ ... }:
{
  home.file.".config/nvim/lua/notes/init.lua".text = ''
-- notes/init.lua — entry point.
local M = {}
local cfg = require("notes.config")
local vault = require("notes.vault")
local links = require("notes.links")
local search = require("notes.search")
local index = require("notes.index")
local daily = require("notes.daily")
local templates = require("notes.templates")
local migrate = require("notes.migrate")
local parser = require("notes.parser")
local strike = require("notes.strike")
local outline = require("notes.outline")
local tables = require("notes.tables")
local actions = require("notes.actions")
local properties = require("notes.properties")
local export = require("notes.export")
local calendar = require("notes.calendar")
local attachments = require("notes.attachments")
local templater = require("notes.templater")
local render = require("notes.render")

M.config = cfg

local function strike_opts()
  return {
    tilde = true,
    underscore = cfg.syntax and cfg.syntax.strikethrough_underscore ~= false,
    slash = cfg.syntax and cfg.syntax.strikethrough_slash ~= false,
  }
end

local function apply_note_view(buf)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or not name:match("%.md$") then return end
  local ok_v, v = pcall(require, "notes.vault")
  if not ok_v or not v.is_inside(name) then return end
  local win = vim.fn.bufwinid(buf)
  if win == -1 then return end
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].breakindent = true
  vim.wo[win].conceallevel = 2
  vim.wo[win].concealcursor = "nc"
end

-- All syntax rendering is delegated to notes.render (full Obsidian renderer).
local function apply_note_syntax(buf)
  render.render(buf)
end

local function setup_property_completion()
  local ok_cmp, cmp = pcall(require, "cmp")
  if not ok_cmp or type(cmp.register_source) ~= "function" then return end
  if M._cmp_source_registered then return end
  M._cmp_source_registered = true
  local source = {}
  function source:is_available()
    local name = vim.api.nvim_buf_get_name(0)
    local ok_v, v = pcall(require, "notes.vault")
    return name:match("%.md$") ~= nil and ok_v and v.is_inside(name)
  end
  function source:complete(params, callback)
    local line = params.context.cursor_before_line or ""
    local lnum = params.context.cursor.row
    local lines = vim.api.nvim_buf_get_lines(0, 0, lnum, false)
    local in_fm = #lines > 0 and lines[1]:match("^---%s*$")
    if in_fm then
      for i = 2, #lines - 1 do if (lines[i] or ""):match("^---%s*$") then in_fm = false break end end
    end
    if not in_fm then return callback({ items = {}, isIncomplete = false }) end
    local key = line:match("^([%w_А-Яа-яЁё]+):%s*(.*)$")
    if not key then
      local cur = line:match("^%s*%-%s*(.*)$")
      if cur then
        local up = lnum - 1
        while up >= 1 do
          local l = vim.api.nvim_buf_get_lines(0, up - 1, up, false)[1] or ""
          local k = l:match("^([%w_А-Яа-яЁё]+):")
          if k then key = k; line = cur break end
          if not l:match("^%s*%-") and not l:match("^%s*$") then break end
          up = up - 1
        end
      end
    end
    if not key then return callback({ items = {}, isIncomplete = false }) end
    key = key:lower()
    if key ~= "тема" and key ~= "theme" and key ~= "область" and key ~= "area" and key ~= "oblast" then
      return callback({ items = {}, isIncomplete = false })
    end
    local base = line:match("^%s*%-%s*(.*)$") or line:match("^[%w_А-Яа-яЁё]+:%s*(.*)$") or ""
    local base = vim.trim(base)
    local vals = require("notes.properties").collect_values()
    local pool = vals[key] or {}
    local out = {}
    local base_l = base:lower()
    for v, _ in pairs(pool) do
      if base_l == "" or v:lower():find(base_l, 1, true) then
        out[#out + 1] = { label = v, insertText = v, kind = cmp.lsp.CompletionItemKind.Value }
      end
    end
    table.sort(out, function(a,b) return a.label < b.label end)
    callback({ items = out, isIncomplete = false })
  end
  cmp.register_source("notes_properties", source)
  pcall(function()
    local cfg_cmp = cmp.get_config()
    -- do not mutate global config destructively; source is available() gated
  end)
end

function M.setup(opts)
  if opts then
    for k, v in pairs(opts) do cfg[k] = v end
  end
  search.register_minibuffer()
  require("notes.commands").register(M)
  setup_property_completion()
  render.setup()
  require('notes.media').setup()
  local grp = vim.api.nvim_create_augroup("NotesView", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "BufWinEnter", "BufReadPost", "TextChanged", "TextChangedI", "InsertLeave" }, {
    group = grp,
    callback = function(ev)
      apply_note_view(ev.buf)
      apply_note_syntax(ev.buf)
      actions.refresh_panel()
    end,
  })
  tables.setup_autocmds()
  properties.setup_autocmds()
end

function M.toggle_render() return render.toggle(vim.api.nvim_get_current_buf()) end
function M.open(path) if path then vim.cmd("edit " .. vim.fn.fnameescape(path)) end end
function M.open_vault() 
  local ok_d, dired = pcall(require, "dired")
  if ok_d and dired and dired.open then dired.open(vault.root()) return end
  vim.cmd("cd " .. vim.fn.fnameescape(vault.root()))
end
function M.pick_note() search.pick_note() end
function M.grep() search.grep() end
function M.headings() search.headings() end
function M.backlinks() search.backlinks() end
function M.outgoing_links() search.outgoing_links() end
function M.follow_link()
  if not require('notes.media').follow() then links.follow_link_at_cursor() end
end
function M.daily_open() daily.open() end
function M.new_note()
  local mb_ok, mb = pcall(require, "minibuffer")
  local dir = vault.join(vault.root(), cfg.new_note_dir)
  local function create(name)
    name = vim.trim(name or "")
    if name == "" then return end
    if not name:match("%.md$") then name = name .. ".md" end
    local path = vault.join(dir, name)
    vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
    vim.cmd("edit " .. vim.fn.fnameescape(path))
  end
  if mb_ok then
    mb.prompt({ title = "New note name", on_submit = create })
  else
    vim.ui.input({ prompt = "New note name: " }, create)
  end
end
function M.insert_template() templates.pick_and_insert() end
function M.insert_link()
  local mb_ok, mb = pcall(require, "minibuffer")
  if not mb_ok then return end
  mb.prompt({ title = "Link title", on_submit = function(title)
    mb.prompt({ title = "Link target (path/url)", on_submit = function(target)
      local s = string.format("[[%s][%s]]", title or target or "", target or "")
      vim.api.nvim_put({ s }, "c", true, true)
    end })
  end })
end
M._update_links_on_rename = function(old_path, new_path)
  local old_rel = vault.rel(old_path)
  local new_rel = vault.rel(new_path)
  local old_name = vim.fn.fnamemodify(old_path, ":t:r")
  local new_name = vim.fn.fnamemodify(new_path, ":t:r")
  local old_noext = old_rel:gsub("%.md$", "")
  local new_noext = new_rel:gsub("%.md$", "")
  local changed_files, changed_links = 0, 0

  local function replace_target(target)
    if target == old_rel or target == old_noext then return new_rel end
    if target == old_name or target == (old_name .. ".md") then
      -- keep basename style only when it was basename style
      if not target:find("/") then return new_name .. (target:match("%.md$") and ".md" or "") end
    end
    -- handle anchors
    local base, anchor = target:match("^(.-)#(.+)$")
    if base then
      local nb = replace_target(base)
      if nb ~= base then return nb .. "#" .. anchor end
    end
    return target
  end

  for _, path in ipairs(vault.scan_notes()) do
    local ok, lines = pcall(vim.fn.readfile, path)
    if ok and lines then
      local out, dirty = {}, false
      for _, line in ipairs(lines) do
        local newline = line
        local links_in = parser.links_in_line(line)
        table.sort(links_in, function(a,b) return a.col_start > b.col_start end)
        for _, l in ipairs(links_in) do
          local nt = replace_target(l.target or "")
          if nt ~= l.target and l.raw and l.col_start and l.col_end then
            local replacement = l.raw
            if l.type == "wiki" then
              local alias = l.text ~= l.target and ("|" .. l.text) or ""
              replacement = "[[" .. nt .. alias .. "]]"
            elseif l.type == "embed" then
              local alias = l.text ~= l.target and ("|" .. l.text) or ""
              replacement = "![[" .. nt .. alias .. "]]"
            elseif l.type == "md" then
              replacement = string.format("[%s](%s)", l.text or nt, nt)
            elseif l.type == "md_image" then
              replacement = string.format("![%s](%s)", l.text or "", nt)
            elseif l.type == "new" then
              replacement = string.format("[[%s][%s]]", l.text or nt, nt)
            elseif l.type == "new_embed" then
              replacement = string.format("![[%s][%s]]", l.text or nt, nt)
            end
            if replacement ~= l.raw then
              newline = newline:sub(1, l.col_start - 1) .. replacement .. newline:sub(l.col_end + 1)
              dirty = true
              changed_links = changed_links + 1
            end
          end
        end
        out[#out+1] = newline
      end
      if dirty then
        vim.fn.writefile(out, path)
        changed_files = changed_files + 1
      end
    end
  end
  return changed_files, changed_links
end

function M.rename_note()
  local old = vim.api.nvim_buf_get_name(0)
  if old == "" then return end
  local mb_ok, mb = pcall(require, "minibuffer")
  local function do_rename(newp)
    newp = vim.trim(newp or "")
    if newp == "" then return end
    if not newp:match("^/") then newp = vault.join(vim.fn.fnamemodify(old, ":h"), newp) end
    if not newp:match("%.md$") then newp = newp .. ".md" end
    vim.fn.mkdir(vim.fn.fnamemodify(newp, ":h"), "p")
    local ok = vim.fn.rename(old, newp) == 0
    if ok then
      vim.cmd("edit " .. vim.fn.fnameescape(newp))
      local files, links_n = M._update_links_on_rename(old, newp)
      index.invalidate()
      vim.notify(string.format("Notes: renamed to %s (updated %d links in %d files)", vault.rel(newp), links_n, files), vim.log.levels.INFO)
    else
      vim.notify("Notes: rename failed", vim.log.levels.ERROR)
    end
  end
  if mb_ok then mb.prompt({ title = "Rename/move note to", default = vault.rel(old), on_submit = do_rename }) else vim.ui.input({ prompt = "New path: ", default = old }, do_rename) end
end
function M.migrate_report()
  local report = migrate.scan()
  local paths = migrate.write_report(report)
  vim.notify(string.format("Notes migration report: %d files, %d candidates. %s", report.total, report.candidates, paths.markdown), vim.log.levels.INFO)
  vim.cmd("edit " .. vim.fn.fnameescape(paths.markdown))
  M._last_migration_report = report
  return report, paths
end
function M.migrate_apply()
  local report = M._last_migration_report
  if not report then
    vim.notify("Notes: run :NotesMigrateReport first; apply requires the reviewed report", vim.log.levels.WARN)
    return
  end
  if (report.candidates or 0) == 0 then vim.notify("Notes: no migration candidates", vim.log.levels.INFO) return end
  local ok, mb = pcall(require, "minibuffer")
  local function apply()
    local res = migrate.apply(report)
    index.invalidate()
    vim.notify(string.format("Notes migration applied: %d files, %d links", res.files, res.links), vim.log.levels.INFO)
    M._last_migration_report = nil
  end
  if ok then
    mb.choice({ title = "Apply migration?", prompt_text = string.format("Apply %d link changes in %d files?", report.candidates, report.total), keys = { ["y"] = function(api) api.close(true); vim.schedule(apply) end, ["<CR>"] = function(api) api.close(true); vim.schedule(apply) end, ["n"] = function(api) api.close(true) end } })
  else
    apply()
  end
end
local function list_marker_prefix(line)
  -- checkbox: continue as unchecked (preserve marker style)
  local indent, marker, _ = line:match("^(%s*)([-*+]) %[.%]%s+.*$")
  if indent then
    return indent .. marker .. " [ ] "
  end
  -- bullet with content
  local i1, m1, rest = line:match("^(%s*)([-*+])%s+(.*)$")
  if i1 then
    -- avoid treating "- [ ] foo" as plain bullet (handled above)
    if not rest:match("^%[.%]%s+") and not rest:match("^%[.%]$") then
      return i1 .. m1 .. " "
    end
    return nil
  end
  -- numbered with content
  local i2, num, punct, _ = line:match("^(%s*)(%d+)([.)])%s+.+$")
  if i2 then
    return i2 .. tostring(tonumber(num) + 1) .. punct .. " "
  end
  return nil
end

function M.smart_list_enter()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_get_current_line()
  local before = line:sub(1, col)
  local after = line:sub(col + 1)

  -- empty list item -> exit list (remove marker)
  local empty_indent = line:match("^(%s*)[-*+]%s*$")
    or line:match("^(%s*)%d+[.)]%s*$")
    or line:match("^(%s*)[-*+] %[.%]%s*$")
  if empty_indent ~= nil then
    -- leave the list without inserting a spurious blank line
    if after:match("^%s*$") then
      vim.api.nvim_buf_set_lines(0, row - 1, row, false, { empty_indent })
    else
      vim.api.nvim_buf_set_lines(0, row - 1, row, false, { empty_indent, after })
    end
    vim.api.nvim_win_set_cursor(0, { row, #empty_indent })
    return
  end

  local prefix = list_marker_prefix(line)
  if prefix then
    vim.api.nvim_buf_set_lines(0, row - 1, row, false, { before, prefix .. after })
    vim.api.nvim_win_set_cursor(0, { row + 1, #prefix })
    return
  end

  -- plain newline fallback (deterministic; no feedkeys)
  vim.api.nvim_buf_set_lines(0, row - 1, row, false, { before, after })
  vim.api.nvim_win_set_cursor(0, { row + 1, 0 })
end

function M.toggle_checkbox()
  local line = vim.api.nvim_get_current_line()
  local new
  if line:match("^%s*[-*+] %[ %]") then new = line:gsub("^(%s*[-*+] )%[ %]", "%1[x]", 1)
  elseif line:match("^%s*[-*+] %[xX%]") then new = line:gsub("^(%s*[-*+] )%[[xX]%]", "%1[ ]", 1)
  elseif line:match("^%s*[-*+] ") then new = line:gsub("^(%s*[-*+] )", "%1[ ] ", 1)
  else new = "- [ ] " .. line end
  vim.api.nvim_set_current_line(new)
end
local function unwrap_text(t)
  for _, m in ipairs({ "~~", "_", "/" }) do
    local n = #m
    if #t > n * 2 and t:sub(1, n) == m and t:sub(-n) == m then
      local inner = t:sub(n + 1, -n - 1)
      if inner ~= "" and not inner:find(m, 1, true) then return inner end
    end
  end
  return nil
end

--- Toggle strikethrough: unwrap existing span under cursor / in selection,
--- otherwise wrap the word under cursor (only if the result is a safe span).
function M.toggle_strikethrough()
  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    vim.cmd('normal! "zy')
    local t = vim.fn.getreg("z")
    local inner = unwrap_text(t)
    vim.fn.setreg("z", inner or ("~~" .. t .. "~~"))
    vim.cmd('normal! gv"zp')
    return
  end

  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1

  local unwrapped = strike.unwrap_at(line, col, strike_opts())
  if unwrapped then
    vim.api.nvim_set_current_line(unwrapped)
    return
  end

  local word = vim.fn.expand("<cword>")
  if word == "" then return end
  local pat = vim.pesc(word)
  local best, found_under, found_after
  local s, e = line:find(pat, 1)
  while s do
    if col >= s and col <= e then
      best, found_under = { s, e }, true
      break
    end
    if s > col and not found_after then found_after = { s, e } end
    if not best then best = { s, e } end
    s, e = line:find(pat, e + 1)
  end
  if not found_under and found_after then best = found_after end
  if not best then return end

  local new_line = strike.wrap_range(line, best[1], best[2], "~~")
  local ok = false
  for _, sp in ipairs(strike.spans_in_line(new_line, strike_opts())) do
    if sp.s == best[1] and sp.e == best[2] + 4 then ok = true break end
  end
  if not ok then
    vim.notify("Notes: unsafe place for strikethrough (code/URL/path)", vim.log.levels.WARN)
    return
  end
  vim.api.nvim_set_current_line(new_line)
end

local function find_word_bounds(line, col)
  local word = vim.fn.expand("<cword>")
  if word == "" then return nil end
  local pat = vim.pesc(word)
  local best, found_under, found_after
  local s, e = line:find(pat, 1)
  while s do
    if col >= s and col <= e then
      best, found_under = { s, e }, true
      break
    end
    if s > col and not found_after then found_after = { s, e } end
    if not best then best = { s, e } end
    s, e = line:find(pat, e + 1)
  end
  if not found_under and found_after then best = found_after end
  return best
end

local function toggle_wrap(open_m, close_m, is_wrapped_fn, find_span_fn)
  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    vim.cmd('normal! "zy')
    local t = vim.fn.getreg("z")
    local inner = is_wrapped_fn(t)
    vim.fn.setreg("z", inner or (open_m .. t .. close_m))
    vim.cmd('normal! gv"zp')
    return
  end

  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local s, e, inner = find_span_fn(line, col)
  if s and e and inner then
    vim.api.nvim_set_current_line(line:sub(1, s - 1) .. inner .. line:sub(e + 1))
    return
  end

  local best = find_word_bounds(line, col)
  if not best then return end
  vim.api.nvim_set_current_line(
    line:sub(1, best[1] - 1) .. open_m .. line:sub(best[1], best[2]) .. close_m .. line:sub(best[2] + 1)
  )
end

function M.toggle_bold()
  toggle_wrap("**", "**",
    function(t)
      if #t > 4 and t:sub(1, 2) == "**" and t:sub(-2) == "**" then
        return t:sub(3, -3)
      end
    end,
    function(line, col)
      local i = 1
      while true do
        local s, e, inner = line:find("%*%*(.-)%*%*", i)
        if not s then break end
        if inner ~= "" and col >= s and col <= e then
          return s, e, inner
        end
        i = e + 1
      end
    end)
end

function M.toggle_italic()
  toggle_wrap("*", "*",
    function(t)
      if #t > 2 and t:sub(1, 1) == "*" and t:sub(-1) == "*" and t:sub(1, 2) ~= "**" and t:sub(-2) ~= "**" then
        return t:sub(2, -2)
      end
    end,
    function(line, col)
      local i = 1
      while i <= #line do
        local s = line:find("*", i, true)
        if not s then break end
        if line:sub(s, s + 1) == "**" then
          i = s + 2
        else
          local e = line:find("*", s + 1, true)
          while e and line:sub(e, e + 1) == "**" do
            e = line:find("*", e + 2, true)
          end
          if not e then break end
          local inner = line:sub(s + 1, e - 1)
          if inner ~= "" and col >= s and col <= e then
            return s, e, inner
          end
          i = e + 1
        end
      end
    end)
end

function M.toggle_underline()
  toggle_wrap("<u>", "</u>",
    function(t)
      return t:match("^<u>(.*)</u>$")
    end,
    function(line, col)
      local i = 1
      while true do
        local s, e, inner = line:find("<u>(.-)</u>", i)
        if not s then break end
        if col >= s and col <= e then
          return s, e, inner
        end
        i = e + 1
      end
    end)
end

function M.set_heading(level)
  local line = vim.api.nvim_get_current_line()
  line = line:gsub("^#+%s*", "")
  if level and level > 0 then
    line = string.rep("#", level) .. " " .. line
  end
  vim.api.nvim_set_current_line(line)
end
function M.heading_promote() M.set_heading_delta(1) end
function M.heading_demote() M.set_heading_delta(-1) end
function M.set_heading_delta(delta)
  local line = vim.api.nvim_get_current_line()
  local hashes, text = line:match("^(#+)%s+(.*)$")
  local level = hashes and #hashes or 0
  level = math.max(0, math.min(6, level + delta))
  M.set_heading(level)
end
function M.next_heading(dir)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local cur = vim.api.nvim_win_get_cursor(0)[1]
  local hs = parser.headings(lines)
  if #hs == 0 then return end
  if dir > 0 then
    for _, h in ipairs(hs) do if h.line > cur then vim.api.nvim_win_set_cursor(0,{h.line,0}); vim.cmd("normal! zv"); return end end
  else
    for i = #hs, 1, -1 do if hs[i].line < cur then vim.api.nvim_win_set_cursor(0,{hs[i].line,0}); vim.cmd("normal! zv"); return end end
  end
end
function M.open_link() M.follow_link() end
function M.neighbour(delta)
  local path = vim.api.nvim_buf_get_name(0)
  if path == "" then return end
  local dir = vim.fn.fnamemodify(path, ":h")
  local files = vim.fn.globpath(dir, "*.md", false, true)
  table.sort(files)
  local idx
  for i,f in ipairs(files) do if f == path then idx=i break end end
  if not idx then return end
  local nexti = ((idx - 1 + delta) % #files) + 1
  vim.cmd("edit " .. vim.fn.fnameescape(files[nexti]))
end
function M.folder_note(delta)
  local path = vim.api.nvim_buf_get_name(0)
  if path == "" then return end
  local dir = vim.fn.fnamemodify(path, ":h")
  local parent = vim.fn.fnamemodify(dir, ":h")
  local dirs = vim.fn.globpath(parent, "*/", false, true)
  table.sort(dirs)
  local cur = dir .. "/"
  local idx
  for i,d in ipairs(dirs) do if d == cur then idx=i break end end
  if not idx then return end
  local nexti = ((idx - 1 + delta) % #dirs) + 1
  local files = vim.fn.globpath(dirs[nexti], "*.md", false, true)
  table.sort(files)
  if files[1] then vim.cmd("edit " .. vim.fn.fnameescape(files[1])) end
end
function M.quick_explorer()
  local path = vim.api.nvim_buf_get_name(0)
  local dir = path ~= "" and vim.fn.fnamemodify(path, ":h") or vault.root()
  local files = vim.fn.globpath(dir, "*.md", false, true)
  table.sort(files)
  local ok, mb = pcall(require, "minibuffer")
  if not ok then return end
  local entries = {}
  for _,f in ipairs(files) do entries[#entries+1] = { value=vim.fn.fnamemodify(f,":t"), display=vim.fn.fnamemodify(f,":t"), data={path=f} } end
  mb.open({ title="Folder notes", load=function(_,done) done(entries) end, action=function(_,e) if e.data and e.data.path then vim.cmd("edit " .. vim.fn.fnameescape(e.data.path)) end end })
end
function M.goto_first_last(which)
  local path = vim.api.nvim_buf_get_name(0)
  local dir = path ~= "" and vim.fn.fnamemodify(path, ":h") or vault.root()
  local files = vim.fn.globpath(dir, "*.md", false, true)
  table.sort(files)
  local target = which == "first" and files[1] or files[#files]
  if target then vim.cmd("edit " .. vim.fn.fnameescape(target)) end
end

-- ── extended modules ──────────────────────────────────────────────────────

function M.move_section(dir) return outline.move_section(dir) end
function M.promote_section() return outline.promote() end
function M.demote_section() return outline.demote() end
function M.fold_section() return outline.fold() end
function M.unfold_section() return outline.unfold() end
function M.fold_all_sections() return outline.fold_all() end
function M.unfold_all_sections() return outline.unfold_all() end
function M.format_table() return tables.format() end
function M.table_next_cell() return tables.next_cell() end
function M.table_prev_cell() return tables.prev_cell() end
function M.table_enter() return tables.enter() end
function M.table_add_row_below() return tables.add_row_below() end
function M.table_add_row_above() return tables.add_row_above() end
function M.table_add_column_left() return tables.add_column_left() end
function M.table_add_column_right() return tables.add_column_right() end
function M.table_delete_row() return tables.delete_row() end
function M.table_delete_column() return tables.delete_column() end
function M.table_move_row(dir) return tables.move_row(dir) end
function M.table_sort_column(asc) return tables.sort_column(asc) end
function M.insert_callout(kind) return actions.insert_callout(kind) end
function M.pick_callout() return actions.pick_callout() end
function M.highlight(color) return actions.highlight(color) end
function M.unhighlight() return actions.unhighlight() end
function M.toggle_bullet_list() return actions.toggle_bullet_list() end
function M.toggle_panel() return actions.toggle_panel() end
function M.translate_selection() return actions.translate_selection() end
function M.edit_properties() return properties.edit_current() end
function M.bulk_properties(paths) return properties.bulk_add(paths) end
function M.export_note(format, opts) return export.export(nil, format, opts) end
function M.pick_export_format() return export.pick_format() end
function M.calendar_pick(ts) return calendar.pick(ts) end
function M.calendar_reveal() return calendar.reveal_active() end
function M.calendar_open_date(ts) return calendar.open_date(ts) end
function M.paste_image() return attachments.paste_image() end
function M.paste_url() return attachments.paste_url() end
function M.attach_file() return attachments.attach_file() end
function M.pick_template() return templater.pick_and_insert() end

return M

'';
}
