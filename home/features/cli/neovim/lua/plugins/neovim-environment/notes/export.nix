{ ... }:
{
  home.file.".config/nvim/lua/notes/export.lua".text = ''
-- notes/export.lua — export current note via pandoc (obsidian-pandoc parity).
--
-- Pandoc is invoked synchronously with a timeout; output lands next to the
-- note (or in an explicit outdir). No secrets, no external service.

local M = {}

local FORMATS = {
  "html", "pdf", "docx", "odt", "epub", "latex", "rst", "org",
  "plain", "mediawiki", "asciidoc", "icml", "beamer",
}

M.formats = FORMATS

local function check_pandoc()
  if vim.fn.executable("pandoc") ~= 1 then
    vim.notify("Notes: pandoc not found (install it to enable export)", vim.log.levels.ERROR)
    return false
  end
  return true
end

--- Export a buffer/file to format. Returns output path or nil.
function M.export(path, format, opts)
  opts = opts or {}
  if not check_pandoc() then return nil end
  format = format or "html"
  path = path or vim.api.nvim_buf_get_name(0)
  if path == "" then
    vim.notify("Notes: buffer is not saved", vim.log.levels.WARN)
    return nil
  end

  local outdir = opts.outdir or vim.fn.fnamemodify(path, ":h")
  local base = vim.fn.fnamemodify(path, ":t:r")
  local out = vim.fs.joinpath(outdir, base .. "." .. format)

  local args = {
    "pandoc",
    "--from", "gfm",
    "--to", format,
    "--output", out,
    path,
  }
  if format == "pdf" then
    if vim.fn.executable("pdflatex") ~= 1 and vim.fn.executable("xelatex") ~= 1 then
      vim.notify("Notes: pdf export needs a LaTeX engine (pdflatex/xelatex)", vim.log.levels.ERROR)
      return nil
    end
    table.insert(args, 4, "--pdf-engine=xelatex")
  end
  if opts.standalone ~= false and format ~= "docx" and format ~= "pdf" then
    table.insert(args, 4, "--standalone")
  end
  if opts.toc then
    table.insert(args, 4, "--toc")
  end

  local res = vim.system(args, { text = true, timeout = opts.timeout or 60000 }):wait()
  if res.code ~= 0 then
    vim.notify("Notes: pandoc failed: " .. vim.trim(res.stderr or "unknown error"), vim.log.levels.ERROR)
    return nil
  end
  vim.notify("Notes: exported to " .. out, vim.log.levels.INFO)
  return out
end

function M.pick_format()
  local ok, mb = pcall(require, "minibuffer")
  local path = vim.api.nvim_buf_get_name(0)
  local entries = {}
  for _, f in ipairs(FORMATS) do
    entries[#entries + 1] = { value = f, display = f, data = { format = f } }
  end
  local function apply(entry)
    M.export(path, entry.data and entry.data.format)
  end
  if ok then
    mb.open({ title = "Export via pandoc", load = function(_, done) done(entries) end, action = function(_, entry) apply(entry) end })
  else
    vim.ui.select(FORMATS, { prompt = "Export format" }, function(f)
      if f then M.export(path, f) end
    end)
  end
end

return M

'';
}
