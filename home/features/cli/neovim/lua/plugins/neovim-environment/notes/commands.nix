{ ... }:
{
  home.file.".config/nvim/lua/notes/commands.lua".text = ''
-- notes/commands.lua — commands and keymaps for Notes.
local M = {}

local function map(lhs, rhs, desc)
  if not lhs or lhs == "" then return end
  vim.keymap.set("n", lhs, rhs, { desc = desc, silent = true })
end

function M.register(notes)
  local cfg = notes.config
  local prefix = cfg.prefix or "<leader>n"

  -- full Obsidian command registry as a Minibuffer provider
  local ok_p, providers = pcall(require, "minibuffer.providers")
  if ok_p and type(providers.register) == "function" then
    providers.register("notes_commands", require("notes.commands_registry").provider(notes))
  end

  vim.api.nvim_create_user_command("Notes", function(opts)
    local a = vim.trim(opts.args or "")
    if a == "" or a == "menu" then require("minibuffer").open("notes")
    elseif a == "vault" then notes.open_vault()
    elseif a == "find" then notes.pick_note()
    elseif a == "grep" then notes.grep()
    elseif a == "daily" then notes.daily_open()
    elseif a == "backlinks" then notes.backlinks()
    elseif a == "headings" then notes.headings()
    elseif a == "new" then notes.new_note()
    elseif a == "template" then notes.insert_template()
    elseif a == "migrate" then notes.migrate_report()
    elseif a == "migrate-apply" then notes.migrate_apply()
    else require("minibuffer").open("notes") end
  end, { nargs = "?", desc = "Notes", complete = function() return {"menu","vault","find","grep","daily","backlinks","headings","new","template","migrate","migrate-apply"} end })

  vim.api.nvim_create_user_command("NotesVault", function() notes.open_vault() end, { desc = "Notes: open ALN vault in Dired" })

  vim.api.nvim_create_user_command("NotesDaily", function() notes.daily_open() end, { desc = "Notes: daily note" })
  vim.api.nvim_create_user_command("NotesFind", function() notes.pick_note() end, { desc = "Notes: find note" })
  vim.api.nvim_create_user_command("NotesGrep", function() notes.grep() end, { desc = "Notes: grep vault" })
  vim.api.nvim_create_user_command("NotesBacklinks", function() notes.backlinks() end, { desc = "Notes: backlinks" })
  vim.api.nvim_create_user_command("NotesHeadings", function() notes.headings() end, { desc = "Notes: headings" })
  vim.api.nvim_create_user_command("NotesNew", function() notes.new_note() end, { desc = "Notes: new note" })
  vim.api.nvim_create_user_command("NotesTemplate", function() notes.insert_template() end, { desc = "Notes: insert template" })
  vim.api.nvim_create_user_command("NotesLink", function() notes.insert_link() end, { desc = "Notes: insert link" })
  vim.api.nvim_create_user_command("NotesRename", function() notes.rename_note() end, { desc = "Notes: rename/move note" })
  vim.api.nvim_create_user_command("NotesMigrateReport", function() notes.migrate_report() end, { desc = "Notes: migration report (dry-run)" })
  vim.api.nvim_create_user_command("NotesMigrateApply", function() notes.migrate_apply() end, { desc = "Notes: migration apply" })
  vim.api.nvim_create_user_command("NotesCommands", function() require("minibuffer").open("notes_commands") end, { desc = "Notes: all commands (registry)" })
  vim.api.nvim_create_user_command("NotesCallout", function(opts)
    if opts.args ~= "" then notes.insert_callout(opts.args) else notes.pick_callout() end
  end, { nargs = "?", desc = "Notes: insert callout", complete = function() return require("notes.actions").callouts end })
  vim.api.nvim_create_user_command("NotesHighlight", function(opts)
    notes.highlight(opts.args ~= "" and opts.args or nil)
  end, { nargs = "?", desc = "Notes: highlight", complete = function() return vim.tbl_keys(require("notes.actions").highlight_colors) end })
  vim.api.nvim_create_user_command("NotesExport", function() notes.pick_export_format() end, { desc = "Notes: export via pandoc" })
  vim.api.nvim_create_user_command("NotesCalendar", function() notes.calendar_pick() end, { desc = "Notes: calendar picker" })
  vim.api.nvim_create_user_command("NotesPasteImage", function() notes.paste_image() end, { desc = "Notes: paste image from clipboard" })
  vim.api.nvim_create_user_command("NotesPasteUrl", function() notes.paste_url() end, { desc = "Notes: paste URL (wrap selection)" })
  vim.api.nvim_create_user_command("NotesAttachFile", function() notes.attach_file() end, { desc = "Notes: attach file" })
  vim.api.nvim_create_user_command("NotesProperties", function() notes.edit_properties() end, { desc = "Notes: edit properties" })
  vim.api.nvim_create_user_command("NotesTableFormat", function() notes.format_table() end, { desc = "Notes: format table" })
  vim.api.nvim_create_user_command("NotesMoveSection", function(opts)
    notes.move_section(opts.args == "down" and 1 or -1)
  end, { nargs = "?", desc = "Notes: move section up/down", complete = function() return {"up","down"} end })
  vim.api.nvim_create_user_command("NotesPromote", function() notes.promote_section() end, { desc = "Notes: promote section" })
  vim.api.nvim_create_user_command("NotesDemote", function() notes.demote_section() end, { desc = "Notes: demote section" })
  vim.api.nvim_create_user_command("NotesBold", function() notes.toggle_bold() end, { desc = "Notes: toggle bold" })
  vim.api.nvim_create_user_command("NotesItalic", function() notes.toggle_italic() end, { desc = "Notes: toggle italic" })
  vim.api.nvim_create_user_command("NotesStrike", function() notes.toggle_strikethrough() end, { desc = "Notes: toggle strikethrough" })
  vim.api.nvim_create_user_command("NotesUnderline", function() notes.toggle_underline() end, { desc = "Notes: toggle underline" })
  vim.api.nvim_create_user_command("NotesRender", function() notes.toggle_render() end, { desc = "Notes: toggle Obsidian renderer" })
  vim.api.nvim_create_user_command("NotesRenderToggle", function() notes.toggle_render() end, { desc = "Notes: toggle Obsidian renderer" })
  vim.api.nvim_create_user_command("NotesFoldAll", function() notes.fold_all_sections() end, { desc = "Notes: fold all sections" })
  vim.api.nvim_create_user_command("NotesUnfoldAll", function() notes.unfold_all_sections() end, { desc = "Notes: unfold all sections" })

  -- Global Notes mode: Space+n jumps to ALN vault in Dired.
  map(prefix, function()
    local ok_d, dired = pcall(require, "dired")
    if ok_d and dired and dired.open then
      dired.open(notes.config.vault_path)
      return
    end
    vim.cmd("cd " .. vim.fn.fnameescape(notes.config.vault_path))
  end, "Notes: open ALN vault")
  map(prefix .. "f", function() notes.pick_note() end, "Notes: find")
  map(prefix .. "g", function() notes.grep() end, "Notes: grep")
  map(prefix .. "d", function() notes.daily_open() end, "Notes: daily")
  map(prefix .. "b", function() notes.backlinks() end, "Notes: backlinks")
  map(prefix .. "o", function() notes.headings() end, "Notes: outline/headings")
  map(prefix .. "n", function() notes.new_note() end, "Notes: new note")
  map(prefix .. "t", function() notes.insert_template() end, "Notes: template")
  map(prefix .. "l", function() notes.outgoing_links() end, "Notes: links")
  map(prefix .. "i", function() notes.insert_link() end, "Notes: insert link")
  map(prefix .. "r", function() notes.rename_note() end, "Notes: rename/move")
  map(prefix .. "m", function() notes.migrate_report() end, "Notes: migration report")
  map(prefix .. "M", function() notes.migrate_apply() end, "Notes: migration apply")
  map(prefix .. "<CR>", function() notes.follow_link() end, "Notes: follow link")
  local media_actions = {}
  for _,a in ipairs(require('notes.media').actions) do
    media_actions[a[1]]=a[4]
    map(prefix .. 'w' .. a[2],a[4],'Notes media: '..a[3])
  end
  vim.api.nvim_create_user_command('NotesMedia',function(opts)
    local action=media_actions[opts.args=="" and 'open' or opts.args]
    if action then action() else vim.notify('Notes: unknown media action '..opts.args,vim.log.levels.WARN) end
  end,{nargs='?',complete=function() return vim.tbl_keys(media_actions) end,desc='Notes: multimedia'})

  -- Direct aliases
  map(prefix .. "a", function() notes.quick_explorer() end, "Notes: browse current folder")
  map(prefix .. "N", function() require("minibuffer").open("notes_commands") end, "Notes: command registry")
  map(prefix .. "O", function() notes.toggle_render() end, "Notes: toggle Obsidian renderer")
  map(prefix .. "q", function() notes.calendar_pick() end, "Notes: calendar")

  -- Buffer-local Obsidian-style mappings for markdown files in vault
  local grp = vim.api.nvim_create_augroup("NotesKeymaps", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "BufReadPost" }, {
    group = grp,
    callback = function(ev)
      if not cfg.buffer_mappings then return end
      local name = vim.api.nvim_buf_get_name(ev.buf)
      if name == "" or not name:match("%.md$") then return end
      local ok_v, vault = pcall(require, "notes.vault")
      if not ok_v or not vault.is_inside(name) then return end
      local function b(lhs, rhs, desc)
        if not lhs or lhs == "" then return end
        vim.keymap.set("n", lhs, rhs, { buffer = ev.buf, silent = true, desc = desc })
        -- also support visual where sensible
      end
      local function bv(lhs, rhs, desc)
        if not lhs or lhs == "" then return end
        vim.keymap.set("v", lhs, rhs, { buffer = ev.buf, silent = true, desc = desc })
      end

      -- Obsidian-like behavior mapped to reliable keys (no Alt layer)
      b("<leader>nc", function() notes.toggle_checkbox() end, "Notes: toggle checkbox")
      b("<leader>nB", function() notes.toggle_bold() end, "Notes: toggle bold")
      b("<leader>nI", function() notes.toggle_italic() end, "Notes: toggle italic")
      b("<leader>nX", function() notes.toggle_strikethrough() end, "Notes: toggle strikethrough")
      b("<leader>nU", function() notes.toggle_underline() end, "Notes: toggle underline")
      vim.keymap.set("i", "<CR>", function()
        local ok, n = pcall(require, "notes")
        if ok and n.smart_list_enter then
          n.smart_list_enter()
          return
        end
        local row, col = unpack(vim.api.nvim_win_get_cursor(0))
        local line = vim.api.nvim_get_current_line()
        vim.api.nvim_buf_set_lines(0, row - 1, row, false, { line:sub(1, col), line:sub(col + 1) })
        vim.api.nvim_win_set_cursor(0, { row + 1, 0 })
      end, { buffer = ev.buf, silent = true, desc = "Notes: smart list enter" })
      b("<leader>n1", function() notes.set_heading(1) end, "Notes: heading 1")
      b("<leader>n2", function() notes.set_heading(2) end, "Notes: heading 2")
      b("<leader>n3", function() notes.set_heading(3) end, "Notes: heading 3")
      b("<leader>n4", function() notes.set_heading(4) end, "Notes: heading 4")
      b("<leader>n5", function() notes.set_heading(5) end, "Notes: heading 5")
      b("<leader>n6", function() notes.set_heading(6) end, "Notes: heading 6")
      b("<leader>nx", function() require("notes.actions").toggle_bullet_list() end, "Notes: toggle bullet list")
      b("<leader>nQ", function() notes.calendar_reveal() end, "Notes: daily for current date")
      b("<leader>nA", function() notes.attach_file() end, "Notes: attach file")
      bv("<leader>nV", function() notes.paste_url() end, "Notes: link selection to URL")
      b("<leader>nV", function() notes.paste_url() end, "Notes: paste URL")
      b("<leader>nv", function() notes.paste_image() end, "Notes: paste image")
      b("<leader>nP", function() notes.edit_properties() end, "Notes: edit properties")
      b("<leader>nC", function() notes.pick_callout() end, "Notes: insert callout")
      b("<leader>ne", function() notes.pick_export_format() end, "Notes: export via pandoc")
      b("<leader>nF", function() notes.format_table() end, "Notes: format table")
      b("<leader>nJ", function() notes.table_add_row_below() end, "Notes: table row below")
      b("<leader>nK", function() notes.table_add_row_above() end, "Notes: table row above")
      b("<leader>nH", function() notes.table_add_column_left() end, "Notes: table column left")
      b("<leader>nL", function() notes.table_add_column_right() end, "Notes: table column right")
      b("<leader>nD", notes.table_delete_row, "Notes: delete table row")
      b("<leader>nW", notes.table_delete_column, "Notes: delete table column")
      b("<leader>nS", function() notes.table_sort_column(true) end, "Notes: sort column ascending")
      b("<leader>nR", function() notes.table_sort_column(false) end, "Notes: sort column descending")
      b("<leader>nj", function() notes.table_move_row(1) end, "Notes: move row down")
      b("<leader>nh", function() notes.table_move_row(-1) end, "Notes: move row up")
      b("<leader>n{", function() notes.move_section(-1) end, "Notes: move section up")
      b("<leader>n}", function() notes.move_section(1) end, "Notes: move section down")
      b("<leader>nz", function() notes.fold_section() end, "Notes: fold section")
      b("<leader>nZ", function() notes.unfold_section() end, "Notes: unfold section")
      b("<leader>n+", function() notes.promote_section() end, "Notes: promote section")
      b("<leader>n-", function() notes.demote_section() end, "Notes: demote section")
      b("<leader>n>", function() notes.neighbour(1) end, "Notes: next note")
      b("<leader>n<", function() notes.neighbour(-1) end, "Notes: previous note")
      b("]]", function() notes.next_heading(1) end, "Notes: next heading")
      b("[[", function() notes.next_heading(-1) end, "Notes: prev heading")
      b("gf", function() notes.follow_link() end, "Notes: follow link")
      bv("<leader>nB", function() notes.toggle_bold() end, "Notes: toggle bold (visual)")
      bv("<leader>nI", function() notes.toggle_italic() end, "Notes: toggle italic (visual)")
      bv("<leader>nX", function() notes.toggle_strikethrough() end, "Notes: toggle strikethrough (visual)")
      bv("<leader>nU", function() notes.toggle_underline() end, "Notes: toggle underline (visual)")
      bv("<leader>nc", function() notes.toggle_checkbox() end, "Notes: toggle checkbox (visual)")

      -- Make notes readable (not one long horizontal line)
      vim.opt_local.wrap = true
      vim.opt_local.linebreak = true
      vim.opt_local.breakindent = true
      vim.opt_local.conceallevel = 2
      vim.opt_local.concealcursor = "nc"
      vim.opt_local.formatoptions:append("r")
      vim.opt_local.comments = "b:- [ ],b:- [x],b:-,b:*,b:+,n:>"

    end,
  })
end

return M

'';
}
