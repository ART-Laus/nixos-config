{ theme, ... }:

let
  c = theme.colors;
in
{
  imports = [
    ./config.nix
    ./vault.nix
    ./parser.nix
    ./strike.nix
    ./links.nix
    ./index.nix
    ./daily.nix
    ./templates.nix
    ./migrate.nix
    ./search.nix
    ./tables.nix
    ./outline.nix
    ./actions.nix
    ./export.nix
    ./calendar.nix
    ./properties.nix
    ./attachments.nix
    ./media.nix
    ./media_player.nix
    ./media_visual.nix
    ./media_renderer_alacritty.nix
    ./media_renderer_kitty.nix
    ./media_renderer_fallback.nix
    ./templater.nix
    ./commands_registry.nix
    ./commands.nix
    ./render.nix
    ./init.nix
  ];

  home.file = {
    ".config/nvim/lua/notes/theme.lua".text = ''
      local hi = function(group, opts) vim.api.nvim_set_hl(0, group, opts) end
      hi("NotesTitle", { fg = "${c.secondary}", bg = "NONE", bold = true })
      hi("NotesLink", { fg = "${c.accentBlue}", bg = "NONE", underline = true })
      hi("NotesBacklink", { fg = "${c.muted}", bg = "NONE" })
      hi("NotesHeading", { fg = "#FFFFFF", bg = "NONE", bold = true })
      hi("NotesStrike", { fg = "${c.muted}", bg = "NONE", strikethrough = true })
      hi("NotesUnderline", { fg = "${c.fg}", bg = "NONE", underline = true })
      hi("NotesNewLink", { fg = "${c.accentBlue}", bg = "NONE", underline = true })
      hi("NotesBullet", { fg = "${c.primary}", bg = "NONE", bold = true })
      hi("NotesListGuide", { fg = "${c.lineNr}", bg = "NONE" })
      hi("NotesCheckbox", { fg = "${c.muted}", bg = "NONE" })
      hi("NotesCheckboxDone", { fg = "${c.primary}", bg = "NONE", bold = true })

      -- Full Obsidian-like renderer.
      hi("NotesBold", { fg = "${c.fg}", bg = "NONE", bold = true })
      hi("NotesItalic", { fg = "${c.fg}", bg = "NONE", italic = true })
      hi("NotesBoldItalic", { fg = "${c.fg}", bg = "NONE", bold = true, italic = true })
      hi("NotesInlineCode", { fg = "${c.secondary}", bg = "${c.bgAlt}" })
      hi("NotesMarkHighlight", { fg = "${c.secondary}", bg = "${c.bgAlt}", bold = true })
      hi("NotesSubscript", { fg = "${c.secondary}", bg = "NONE" })
      hi("NotesSuperscript", { fg = "${c.secondary}", bg = "NONE" })
      hi("NotesTag", { fg = "${c.accentBlue}", bg = "NONE", italic = true })
      hi("NotesFootnote", { fg = "${c.secondary}", bg = "NONE" })
      hi("NotesHtml", { fg = "${c.muted}", bg = "NONE" })
      hi("NotesMath", { fg = "${c.secondary}", bg = "${c.bgAlt}" })
      hi("NotesLinkIcon", { fg = "${c.accentBlue}", bg = "NONE" })
      hi("NotesImage", { fg = "${c.secondary}", bg = "NONE", underline = true })
      hi("NotesImageIcon", { fg = "${c.secondary}", bg = "NONE" })
      hi("NotesMedia", { fg = "${c.primary}", bg = "${c.bgAlt}" })
      hi("NotesWikilinkIcon", { fg = "${c.accentBlue}", bg = "NONE" })
      hi("NotesH1", { fg = "#FFFFFF", bg = "NONE", bold = true })
      hi("NotesH2", { fg = "#FFFFFF", bg = "NONE", bold = true })
      hi("NotesH3", { fg = "#FFFFFF", bg = "NONE", bold = true })
      hi("NotesH4", { fg = "#FFFFFF", bg = "NONE", bold = true })
      hi("NotesH5", { fg = "#FFFFFF", bg = "NONE", bold = true })
      hi("NotesH6", { fg = "#FFFFFF", bg = "NONE", bold = true })
      hi("NotesQuoteBar", { fg = "${c.primaryDim}", bg = "NONE" })
      hi("NotesQuoteBarAlt", { fg = "${c.muted}", bg = "NONE" })
      hi("NotesCallout", { fg = "${c.fg}", bg = "${c.bgAlt}" })
      hi("NotesCalloutIcon", { fg = "${c.primary}", bg = "${c.bgAlt}" })
      hi("NotesCalloutTitle", { fg = "${c.secondary}", bg = "${c.bgAlt}", bold = true })
      hi("NotesTask", { fg = "${c.fg}", bg = "NONE" })
      hi("NotesTaskDone", { fg = "${c.muted}", bg = "NONE", strikethrough = true })
      hi("NotesListNumber", { fg = "${c.accentBlue}", bg = "NONE" })
      hi("NotesBullet2", { fg = "${c.secondary}", bg = "NONE", bold = true })
      hi("NotesBullet3", { fg = "${c.accentBlue}", bg = "NONE", bold = true })
      hi("NotesHr", { fg = "${c.primaryDim}", bg = "NONE" })
      hi("NotesTableBorder", { fg = "${c.muted}", bg = "NONE" })
      hi("NotesTableText", { fg = "${c.fg}", bg = "NONE" })
      hi("NotesTableHeader", { fg = "${c.primary}", bg = "NONE", bold = true })
      hi("NotesFrontmatter", { fg = "${c.muted}", bg = "NONE" })
      hi("NotesPropertyKey", { fg = "${c.secondary}", bg = "NONE", bold = true })
      hi("NotesPropertyValue", { fg = "${c.fg}", bg = "NONE" })
      hi("NotesFence", { fg = "${c.muted}", bg = "${c.bgAlt}" })
      hi("NotesFenceLabel", { fg = "${c.secondary}", bg = "${c.bgAlt}", bold = true })
      hi("NotesCodeBlock", { fg = "NONE", bg = "${c.bgAlt}" })
    '';

    ".config/nvim/plugin/notes.lua".text = ''
      require("notes.theme")
      require("notes").setup()
    '';
  };
}
