{ ... }:
{
  home.file.".config/nvim/lua/notes/commands_registry.lua".text = ''
-- notes/commands_registry.lua — full Obsidian command registry.
--
-- Every entry from .obsidian/hotkeys.json resolves to a Notes action here,
-- including stale/legacy plugin commands. The Minibuffer "notes_commands"
-- provider exposes them all; keys map to buffer-local bindings where safe.

local M = {}

local function notepad()
  return vim.bo.filetype == "markdown"
end

local function inside_vault()
  local ok_v, vault = pcall(require, "notes.vault")
  if not ok_v then return false end
  return vault.is_inside(vim.api.nvim_buf_get_name(0))
end

--- id → { title, action, legacy?, key }
--- key: buffer-local binding candidate (nil = command-only).
function M.build(notes)
  local actions = require("notes.actions")
  local outline = require("notes.outline")
  local tables = require("notes.tables")
  local properties = require("notes.properties")
  local export = require("notes.export")
  local calendar = require("notes.calendar")
  local attachments = require("notes.attachments")
  local templater = require("notes.templater")

  local R = {}

  local function add(id, title, fn, opts)
    opts = opts or {}
    R[id] = {
      id = id,
      title = title,
      action = fn,
      legacy = opts.legacy,
      stale = opts.stale,
      key = opts.key,
    }
  end

  local function in_note(fn)
    return function()
      if not notepad() or not inside_vault() then
        actions.unavailable("this command", "works in vault markdown notes")
        return
      end
      fn()
    end
  end

  -- ── editor core ────────────────────────────────────────────────────────
  add("editor:toggle-checklist-status", "Toggle checkbox", in_note(function() notes.toggle_checkbox() end))
  add("obsidian-tasks-plugin:edit-task", "Edit task line (legacy tasks)", in_note(function()
    notes.toggle_checkbox()
  end), { legacy = true, key = "<leader>nc" })
  add("editor:toggle-bold", "Toggle bold", in_note(function() notes.toggle_bold() end), { key = "<leader>nB" })
  add("editor:toggle-italics", "Toggle italic", in_note(function() notes.toggle_italic() end), { key = "<leader>nI" })
  add("editor:toggle-strikethrough", "Toggle strikethrough", in_note(function() notes.toggle_strikethrough() end), { key = "<leader>nX" })
  add("notes:toggle-underline", "Toggle underline", in_note(function() notes.toggle_underline() end), { key = "<leader>nU" })
  add("editor:toggle-bullet-list", "Toggle bullet list", in_note(function() actions.toggle_bullet_list() end), { key = "<leader>nx" })
  add("obsidian-outliner:indent-list", "Indent list item", in_note(function() vim.cmd("normal! >>") end))
  add("obsidian-outliner:outdent-list", "Outdent list item", in_note(function() vim.cmd("normal! <<") end))
  add("obsidian-outliner:fold", "Fold heading/list", in_note(function() outline.fold() end), { key = "<leader>nz" })
  add("obsidian-outliner:unfold", "Unfold heading/list", in_note(function() outline.unfold() end), { key = "<leader>nZ" })
  add("obsidian-outliner:move-list-item-up", "Move section up", in_note(function() outline.move_section(-1) end))
  add("obsidian-outliner:move-list-item-down", "Move section down", in_note(function() outline.move_section(1) end))
  add("obsidian-outliner:system-info", "Outline info", in_note(function()
    local first, last, level = outline.section_range()
    if first then vim.notify(("Section L%d–L%d (level %d)"):format(first, last, level), vim.log.levels.INFO) end
  end))
  add("editor:insert-callout", "Insert callout", in_note(function() actions.pick_callout() end))
  add("callout-integrator:callout-integrate", "Insert callout (legacy)", in_note(function() actions.pick_callout() end), { stale = true, key = "<leader>nC" })
  add("callout-manager:manage-callouts", "Manage callouts (legacy)", in_note(function() actions.pick_callout() end), { stale = true })
  add("editor:insert-link", "Insert link", in_note(function() notes.insert_link() end), { key = "<leader>ni" })
  add("editor:open-link-in-new-leaf", "Open link in split", in_note(function() actions.open_link_in_split() end))
  add("editor:open-link-in-new-split", "Open link in new tab", in_note(function() actions.open_link_in_tab() end))
  add("insert-template", "Insert template", in_note(function() templater.pick_and_insert() end))
  add("templater-obsidian:insert-templater", "Insert template (Templater)", in_note(function() templater.pick_and_insert() end), { key = "<leader>nt" })
  add("templater-obsidian:replace-in-file-templater", "Re-apply template to file", in_note(function()
    templater.pick_and_insert()
  end))

  -- templater file-based hotkeys (stale paths → functional equivalents)
  add("templater-obsidian:99 - Meta/00 - Templates/(TEMPLATE) alt md link.md",
    "Insert alt md link (legacy path)",
    in_note(function() notes.insert_link() end), { stale = true })
  add("templater-obsidian:99 - Meta/00 - Templates/(TEMPLATE) md link.md",
    "Insert md link (legacy path)",
    in_note(function() notes.insert_link() end), { stale = true })
  add("templater-obsidian:99 - Meta/00 - Templates/Better link inserter.md",
    "Better link inserter (legacy path)",
    in_note(function() notes.insert_link() end), { stale = true })

  -- ── highlights (highlightr, legacy) ────────────────────────────────────
  for _, color in ipairs({ "Blue", "Cyan", "Green", "Grey", "Orange", "Pink", "Purple", "Red", "Yellow" }) do
    add("highlightr-plugin:" .. color, "Highlight: " .. color, in_note(function()
      actions.highlight(color)
    end), { stale = true })
  end
  add("highlightr-plugin:unhighlight", "Remove highlight", in_note(function() actions.unhighlight() end), { stale = true })

  -- ── text format (obsidian-text-format, legacy) ─────────────────────────
  add("obsidian-text-format::private:uppercase", "Uppercase word/selection",
    in_note(function() actions.text_case("upper") end), { stale = true })
  add("obsidian-text-format::private:lowercase", "Lowercase word/selection",
    in_note(function() actions.text_case("lower") end), { stale = true })
  add("obsidian-text-format:heading-lower", "Demote heading", in_note(function()
    notes.heading_demote()
  end), { stale = true, key = "<leader>n-" })

  -- ── headings (shortcuts-extender, legacy) ──────────────────────────────
  for lvl = 1, 6 do
    add("shortcuts-extender:heading-" .. lvl, "Heading " .. lvl, in_note(function()
      notes.set_heading(lvl)
    end), { stale = true, key = "<leader>n" .. lvl })
  end
  add("shortcuts-extender:shortcut-python-code", "Insert python code block",
    in_note(function() actions.insert_code_block("python") end), { stale = true })

  -- ── translation / transcription (legacy) ───────────────────────────────
  add("translate:translator-selection-default", "Translate selection", in_note(function()
    actions.translate_selection()
  end), { stale = true })
  add("obsidian-transcription:obsidian-transcription-transcribe-specific-file-in-view",
    "Transcribe file (legacy)", in_note(function()
      actions.unavailable("transcription", "no transcription backend in Notes")
    end), { stale = true })

  -- ── excalidraw (legacy) ────────────────────────────────────────────────
  add("obsidian-excalidraw-plugin:insert-link", "Insert link (excalidraw legacy)",
    in_note(function() notes.insert_link() end), { stale = true })

  -- ── search / switcher ──────────────────────────────────────────────────
  add("omnisearch:show-modal", "Search vault", function() notes.grep() end, { key = "<leader>ng" })
  add("switcher:open", "Find note", function() notes.pick_note() end, { key = "<leader>nf" })

  -- ── daily / calendar ───────────────────────────────────────────────────
  add("daily-notes", "Open daily note", function() notes.daily_open() end, { key = "<leader>nd" })
  add("calendar:reveal-active-note", "Calendar: reveal active note", function()
    calendar.reveal_active()
  end, { key = "<leader>nQ" })

  -- ── navigation (quick-explorer + neighbouring-files) ───────────────────
  add("quick-explorer:browse-current", "Browse current folder", function()
    notes.quick_explorer()
  end, { legacy = true, key = "<leader>na" })
  add("quick-explorer:go-first", "First note in folder", in_note(function()
    notes.goto_first_last("first")
  end), { legacy = true })
  add("quick-explorer:go-last", "Last note in folder", in_note(function()
    notes.goto_first_last("last")
  end), { legacy = true })
  add("quick-explorer:go-next", "Next note in folder", in_note(function()
    notes.neighbour(1)
  end), { legacy = true })
  add("quick-explorer:go-prev", "Previous note in folder", in_note(function()
    notes.neighbour(-1)
  end), { legacy = true })
  add("neighbouring-files:next", "Next file in folder", in_note(function()
    notes.neighbour(1)
  end), { key = "<leader>n>" })
  add("neighbouring-files:prev", "Previous file in folder", in_note(function()
    notes.neighbour(-1)
  end), { key = "<leader>n<" })
  add("neighbouring-files:folder-up", "Folder up", in_note(function()
    notes.folder_note(-1)
  end))
  add("neighbouring-files:folder-down", "Folder down", in_note(function()
    notes.folder_note(1)
  end))

  -- ── file ops ───────────────────────────────────────────────────────────
  add("file-explorer:move-file", "Move/rename note", in_note(function()
    notes.rename_note()
  end), { key = "<leader>nr" })
  add("file-explorer:new-file", "New note", function() notes.new_note() end, { key = "<leader>nn" })
  add("file-explorer:new-file-in-new-pane", "New note in split", function()
    vim.cmd("vsplit")
    notes.new_note()
  end)
  add("workspace:new-tab", "New tab", function() actions.new_tab() end)
  add("workspace:goto-tab-1", "Go to buffer 1", function() actions.goto_buffer(1) end)
  add("workspace:goto-tab-2", "Go to buffer 2", function() actions.goto_buffer(2) end)
  add("workspace:goto-tab-3", "Go to buffer 3", function() actions.goto_buffer(3) end)
  add("workspace:goto-tab-4", "Go to buffer 4", function() actions.goto_buffer(4) end)
  add("workspace:goto-tab-5", "Go to buffer 5", function() actions.goto_buffer(5) end)
  add("workspace:goto-tab-6", "Go to buffer 6", function() actions.goto_buffer(6) end)
  add("workspace:goto-tab-7", "Go to buffer 7", function() actions.goto_buffer(7) end)
  add("app:go-back", "Jump back", function() actions.go_back() end)
  add("app:go-forward", "Jump forward", function() actions.go_forward() end)

  -- ── panels ─────────────────────────────────────────────────────────────
  add("app:toggle-left-sidebar", "Toggle notes panel", function() actions.toggle_panel() end)
  add("app:toggle-right-sidebar", "Toggle notes panel (right)", function() actions.toggle_panel() end)

  -- ── properties / attachments / tables / export ─────────────────────────
  add("multi-properties:bulk", "Bulk add property", function() properties.bulk_add() end)
  add("property-date-format:edit", "Edit properties", in_note(function()
    properties.edit_current()
  end), { key = "<leader>nP" })
  add("obsidian-paste-image-rename:paste", "Paste image", in_note(function()
    attachments.paste_image()
  end), { key = "<leader>nv" })
  add("url-into-selection:paste", "Paste URL (wrap selection)", in_note(function()
    attachments.paste_url()
  end), { key = "<leader>nV" })
  add("obsidian-auto-link-title:paste", "Paste URL with title", in_note(function()
    attachments.paste_url()
  end))
  add("obsidian-pandoc:export", "Export via pandoc", in_note(function()
    export.pick_format()
  end), { key = "<leader>ne" })
  add("table-editor-obsidian:format", "Format table", in_note(function()
    tables.format()
  end), { key = "<leader>nF" })
  add("table-editor-obsidian:sort-asc", "Sort table by column (asc)", in_note(function()
    tables.sort_column(true)
  end))
  add("table-editor-obsidian:sort-desc", "Sort table by column (desc)", in_note(function()
    tables.sort_column(false)
  end))

  -- ── backlinks / outline / migration (Notes-native additions) ───────────
  add("notes:backlinks", "Backlinks", function() notes.backlinks() end, { key = "<leader>nb" })
  add("notes:outline", "Outline", function() notes.headings() end, { key = "<leader>no" })
  add("notes:links", "Outgoing links", function() notes.outgoing_links() end, {key="<leader>nl"})
  add("notes:calendar", "Calendar", notes.calendar_pick, {key="<leader>nq"})
  add("notes:attach", "Attach file", in_note(notes.attach_file), {key="<leader>nA"})
  for _, spec in ipairs({
    {"Row below", "J", notes.table_add_row_below}, {"Row above", "K", notes.table_add_row_above},
    {"Column left", "H", notes.table_add_column_left}, {"Column right", "L", notes.table_add_column_right},
    {"Delete row", "D", notes.table_delete_row}, {"Delete column", "W", notes.table_delete_column},
    {"Move row up", "h", function() notes.table_move_row(-1) end},
    {"Move row down", "j", function() notes.table_move_row(1) end},
  }) do
    add("notes:table-" .. spec[2], "Table: " .. spec[1], in_note(spec[3]), {key="<leader>n" .. spec[2]})
  end
  R["table-editor-obsidian:sort-asc"].key = "<leader>nS"
  R["table-editor-obsidian:sort-desc"].key = "<leader>nR"
  R["notes:promote"] = nil
  add("notes:follow", "Follow link", in_note(function() notes.follow_link() end), { key = "<leader>n<CR>" })
  for _,a in ipairs(require('notes.media').actions) do
    add('notes:media-'..a[1], 'Media: '..a[3],a[4],{key='<leader>nw'..a[2]})
  end
  add("notes:toggle-render", "Toggle full Obsidian renderer", in_note(function() notes.toggle_render() end), { key = "<leader>nO" })
  add("notes:promote", "Promote section", in_note(outline.promote), {key="<leader>n+"})
  add("notes:demote", "Demote section", in_note(outline.demote), {key="<leader>n-"})
  add("notes:up", "Move section up", in_note(function() outline.move_section(-1) end), {key="<leader>n{"})
  add("notes:down", "Move section down", in_note(function() outline.move_section(1) end), {key="<leader>n}"})
  add("notes:migrate-report", "Migration report", function() notes.migrate_report() end, { key = "<leader>nm" })
  add("notes:migrate-apply", "Migration apply", function() notes.migrate_apply() end, { key = "<leader>nM" })
  add("notes:reindex", "Rebuild index", function()
    require("notes.index").build()
    vim.notify("Notes: index rebuilt", vim.log.levels.INFO)
  end)

  return R
end

--- Minibuffer provider listing every command with optional filtering.
function M.provider(notes)
  local R = M.build(notes)
  local entries = {}
  for _, cmd in pairs(R) do
    local marks = {}
    if cmd.legacy then marks[#marks + 1] = "legacy" end
    if cmd.stale then marks[#marks + 1] = "stale-plugin" end
    local suffix = #marks > 0 and ("  [" .. table.concat(marks, ",") .. "]") or ""
    entries[#entries + 1] = {
      value = cmd.id .. " " .. cmd.title,
      display = cmd.title .. suffix .. (cmd.key and ("   " .. cmd.key:gsub("<leader>n", "Space n ")) or ""),
      data = { id = cmd.id },
    }
  end
  table.sort(entries, function(a, b) return a.display < b.display end)
  return {
    title = "Notes commands",
    load = function(_, done) done(entries) end,
    action = function(_, entry)
      local cmd = R[entry.data.id]
      if cmd then cmd.action() end
    end,
  }
end

return M

'';
}
