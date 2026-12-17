{ ... }:
{
  home.file.".config/nvim/lua/notes/config.lua".text = ''
-- notes/config.lua — configuration for Notes component.
local M = {
  vault_path = "/home/artlaus/Documents/ALN",
  attachments_dir = "Meta/Attachments/img",
  templates_dir = "Meta/Templates",
  daily_dir = "Daily",
  daily_format = "DD.MM.YYYY",
  new_note_dir = "Ideas",
  -- Notes mode leader (reliable). <leader>n is the Notes namespace.
  prefix = "<leader>n",
  -- also register Obsidian-style bindings in markdown buffers inside vault
  buffer_mappings = true,
  -- custom markdown extensions
  syntax = {
    strikethrough_underscore = true,
    strikethrough_slash = true,
    new_link_syntax = true, -- [[Title][addr]]
  },
  -- folder templates (Templater trigger_on_file_creation parity)
  folder_templates = {
    Daily = "TEMPLATE - diary.md",
  },
  -- property date format (property-date-format parity)
  property_date_format = "%d.%m.%Y %H:%M",
  -- set "modified" property on save
  track_modified = false,
  -- migration
  migration = {
    report_dir = vim.fn.stdpath("state") .. "/notes-migration",
    exclude_dirs = { ".git", ".obsidian", ".stfolder", ".trash", ".smart-env" },
  },
}

return M

'';
}
