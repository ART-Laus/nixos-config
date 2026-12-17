{ ... }:
{
  home.file.".config/nvim/lua/notes/search.lua".text = ''
-- notes/search.lua — Notes providers/actions for Minibuffer.
local M = {}
local vault = require("notes.vault")
local index = require("notes.index")
local parser = require("notes.parser")
local links = require("notes.links")
local cfg = require("notes.config")

local function note_entries()
  local items = {}
  for _, n in ipairs(index.notes()) do
    items[#items + 1] = {
      value = n.rel .. " " .. n.name,
      display = n.rel,
      data = { path = n.path, kind = "note" },
    }
  end
  return items
end

local function open_path(path, anchor)
  if not path then return end
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  if anchor and anchor ~= "" then
    local needle = anchor:gsub("^#+", ""):lower()
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    for i, line in ipairs(lines) do
      local h = line:match("^#+%s+(.+)$")
      if h and h:gsub("%s+#*$", ""):lower() == needle then
        pcall(vim.api.nvim_win_set_cursor, 0, { i, 0 })
        vim.cmd("normal! zv")
        break
      end
    end
  end
end

function M.register_minibuffer()
  local ok, providers = pcall(require, "minibuffer.providers")
  if not ok or type(providers.register) ~= "function" then return false end

  providers.register("notes", {
    title = "Notes",
    load = function(_, done)
      local entries = {
        { value = "find note files", display = "Find notes", data = { action = "find" } },
        { value = "grep vault search text", display = "Grep vault (text)", data = { action = "grep" } },
        { value = "headings outline current note", display = "Headings (current note)", data = { action = "headings" } },
        { value = "backlinks current note", display = "Backlinks (current note)", data = { action = "backlinks" } },
        { value = "links outgoing current note", display = "Outgoing links (current note)", data = { action = "links" } },
        { value = "daily today", display = "Daily note (today)", data = { action = "daily" } },
        { value = "new note capture", display = "New note", data = { action = "new" } },
        { value = "new from template", display = "New from template", data = { action = "template" } },
        { value = "insert link", display = "Insert link", data = { action = "insert_link" } },
        { value = "rename note safe", display = "Rename/move current note", data = { action = "rename" } },
        { value = "migration report", display = "Migration report (dry-run)", data = { action = "migrate_report" } },
        { value = "migration apply", display = "Migration apply (confirmed)", data = { action = "migrate_apply" } },
        { value = "rebuild index", display = "Rebuild notes index", data = { action = "reindex" } },
      }
      done(entries)
    end,
    action = function(state, entry)
      local a = entry.data and entry.data.action
      local notes = require("notes")
      if a == "find" then notes.pick_note()
      elseif a == "grep" then notes.grep()
      elseif a == "headings" then notes.headings()
      elseif a == "backlinks" then notes.backlinks()
      elseif a == "links" then notes.outgoing_links()
      elseif a == "daily" then notes.daily_open()
      elseif a == "new" then notes.new_note()
      elseif a == "template" then notes.insert_template()
      elseif a == "insert_link" then notes.insert_link()
      elseif a == "rename" then notes.rename_note()
      elseif a == "migrate_report" then notes.migrate_report()
      elseif a == "migrate_apply" then notes.migrate_apply()
      elseif a == "reindex" then index.build(); vim.notify("Notes: index rebuilt", vim.log.levels.INFO)
      end
    end,
  })

  providers.register("notes_files", {
    title = "Notes: Files",
    load = function(_, done) done(note_entries()) end,
    action = function(_, entry)
      if entry.data and entry.data.path then open_path(entry.data.path) end
    end,
  })

  -- Grep provider specialized to vault
  providers.register("notes_grep", {
    title = "Notes: Grep",
    filter = false,
    initial_status = "Type to search vault…",
    keep_status = true,
    load = function(_, done) done({}) end,
    action = function(_, entry)
      local d = entry.data or {}
      if d.path then
        open_path(d.path)
        if d.lnum then pcall(vim.api.nvim_win_set_cursor, 0, { d.lnum, math.max(0, (d.col or 1) - 1) }) end
      end
    end,
    on_query = function(state, query)
      state.grep_token = (state.grep_token or 0) + 1
      local token = state.grep_token
      if state.grep_job then pcall(state.grep_job.kill, state.grep_job, 15); state.grep_job = nil end
      if #query < 2 then
        state.raw = {}; state.status = "Type at least 2 characters"; state.refilter(); return
      end
      state.raw = {}; state.status = "Searching vault…"; state.refilter()
      vim.defer_fn(function()
        if not state.active or state.closing or state.grep_token ~= token then return end
        if vim.fn.executable("rg") ~= 1 then state.status = "rg not found"; state.refilter(); return end
        local root = vault.root()
        local cmd = { "rg", "--vimgrep", "--smart-case", "--hidden", "--glob", "!.git/**", "--glob", "!.obsidian/**", "--glob", "!.trash/**", "--max-count", "50", "-e", query, "." }
        local job
        job = vim.system(cmd, { cwd = root, text = true }, function(res)
          vim.schedule(function()
            if state.track_job then state.track_job(job, false) end
            if not state.active or state.closing or state.grep_token ~= token then return end
            state.grep_job = nil
            local entries = {}
            for line in (res.stdout or ""):gmatch("[^\r\n]+") do
              local file, lnum, col, text = line:match("^([^:]+):(%d+):(%d+):(.*)$")
              if file then
                local path = file:sub(1,1) == "/" and file or (root .. "/" .. file)
                local rel = vault.rel(path)
                local shown = (text:gsub("^%s+", ""))
                local prefix = string.format("%s:%s:%s: ", rel, lnum, col)
                entries[#entries + 1] = {
                  value = shown,
                  display = prefix .. shown,
                  match_offset = #prefix,
                  dim_prefix = #prefix,
                  data = { path = path, lnum = tonumber(lnum), col = tonumber(col) },
                }
              end
              if #entries >= 500 then break end
            end
            state.raw = entries
            state.status = (#entries == 0) and "No matches" or nil
            state.refilter()
          end)
        end)
        state.grep_job = job
        if state.track_job then state.track_job(job, true) end
      end, 150)
    end,
  })

  return true
end

function M.pick_note()
  local ok, mb = pcall(require, "minibuffer")
  if not ok then return end
  mb.open("notes_files")
end

function M.grep()
  local ok, mb = pcall(require, "minibuffer")
  if not ok then return end
  mb.open("notes_grep")
end

function M.headings()
  local ok, mb = pcall(require, "minibuffer")
  if not ok then return end
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local hs = parser.headings(lines)
  local entries = {}
  for _, h in ipairs(hs) do
    entries[#entries + 1] = {
      value = h.text,
      display = string.rep("  ", h.level - 1) .. h.text,
      data = { lnum = h.line },
    }
  end
  mb.open({
    title = "Headings",
    load = function(_, done) done(entries) end,
    action = function(_, entry)
      if entry.data and entry.data.lnum then pcall(vim.api.nvim_win_set_cursor, 0, { entry.data.lnum, 0 }); vim.cmd("normal! zv") end
    end,
  })
end

function M.backlinks()
  local ok, mb = pcall(require, "minibuffer")
  if not ok then return end
  local path = vim.api.nvim_buf_get_name(0)
  local bl = index.backlinks_for(path)
  local entries = {}
  for _, e in ipairs(bl) do
    entries[#entries + 1] = {
      value = e.source_rel .. " " .. (e.line or ""),
      display = string.format("%s:%d: %s", e.source_rel, e.lnum, (e.line or ""):gsub("^%s+", "")),
      data = { path = e.source, lnum = e.lnum },
    }
  end
  if #entries == 0 then entries = {{ value = "none", display = "(no backlinks)", data = {} }} end
  mb.open({
    title = "Backlinks",
    load = function(_, done) done(entries) end,
    action = function(_, entry)
      if entry.data and entry.data.path then
        vim.cmd("edit " .. vim.fn.fnameescape(entry.data.path))
        if entry.data.lnum then pcall(vim.api.nvim_win_set_cursor, 0, { entry.data.lnum, 0 }) end
      end
    end,
  })
end

function M.outgoing_links()
  local ok, mb = pcall(require, "minibuffer")
  if not ok then return end
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local entries = {}
  for i, line in ipairs(lines) do
    for _, l in ipairs(parser.links_in_line(line)) do
      entries[#entries + 1] = {
        value = (l.text or "") .. " " .. (l.target or ""),
        display = string.format("%d: %s -> %s", i, l.text or "", l.target or ""),
        data = { lnum = i, target = l.target },
      }
    end
  end
  if #entries == 0 then entries = {{ value="none", display="(no links)", data={} }} end
  mb.open({
    title = "Outgoing links",
    load = function(_, done) done(entries) end,
    action = function(_, entry)
      local d = entry.data or {}
      if d.target then links.follow(d.target, vim.api.nvim_buf_get_name(0))
      elseif d.lnum then pcall(vim.api.nvim_win_set_cursor, 0, { d.lnum, 0 }) end
    end,
  })
end

return M

'';
}
