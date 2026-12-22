# neovim_environment/git/ui.nix — рендер Magit-like status буфера.
{ ... }:
{
  home.file.".config/nvim/lua/git/ui.lua".text = ''
-- git/ui.lua — отрисовка буфера статуса.

local M = {}
local repo = require("git.repo")

local ns = vim.api.nvim_create_namespace("git_status")

local function add_hl(marks, row, col_start, col_end, group)
  marks[#marks + 1] = { row = row, col_start = col_start, col_end = col_end, group = group }
end

local function section_header(lines, marks, title, count)
  local row = #lines
  local text = string.format("%s (%d)", title, count)
  lines[#lines + 1] = text
  add_hl(marks, row, 0, #text, "GitSection")
end

local function file_line(lines, marks, item, prefix_hl)
  local row = #lines
  local kind = item.kind or repo.kind_char(item.x ~= " " and item.x or item.y)
  local label = kind
  local text = string.format("  %s %s", label, item.display or item.path)
  lines[#lines + 1] = text
  add_hl(marks, row, 2, 2 + #label, prefix_hl or repo.kind_hl(kind))
  add_hl(marks, row, 2 + #label + 1, #text, "GitFile")
  return row
end

function M.render(state)
  local buf = state.buf
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then return end
  local st = state.status
  local lines = {}
  local marks = {}
  state.line_info = {}

  local function push_info(lnum, info)
    state.line_info[lnum] = info
  end

  -- Header
  local head = "Git: " .. (st.branch or "?")
  lines[#lines + 1] = head
  add_hl(marks, 0, 0, #head, "GitHeader")
  push_info(1, { kind = "header" })

  local root_line = "Root: " .. (state.root or "")
  lines[#lines + 1] = root_line
  add_hl(marks, 1, 0, 5, "GitDim")
  add_hl(marks, 1, 6, #root_line, "GitFile")
  push_info(2, { kind = "root" })

  local up = st.upstream or "(no upstream)"
  local ab = ""
  if st.ahead or st.behind then
    ab = string.format("  [ahead %d, behind %d]", st.ahead or 0, st.behind or 0)
  end
  local up_line = "Upstream: " .. up .. ab
  lines[#lines + 1] = up_line
  add_hl(marks, #lines - 1, 0, 9, "GitDim")
  add_hl(marks, #lines - 1, 10, 10 + #up, "GitBranch")
  if ab ~= "" then add_hl(marks, #lines - 1, 10 + #up, #up_line, "GitDim") end
  push_info(#lines, { kind = "upstream" })

  if st.last and st.last ~= "" then
    local ll = "Last: " .. st.last
    lines[#lines + 1] = ll
    add_hl(marks, #lines - 1, 0, 5, "GitDim")
    add_hl(marks, #lines - 1, 6, #ll, "GitHash")
    push_info(#lines, { kind = "last" })
  end

  lines[#lines + 1] = ""
  push_info(#lines, { kind = "blank" })

  local function render_section(title, items, section_kind, hl)
    section_header(lines, marks, title, #items)
    push_info(#lines, { kind = "section", section = section_kind })
    if #items == 0 then
      local row = #lines
      lines[#lines + 1] = "  (none)"
      add_hl(marks, row, 0, #lines[row + 1], "GitDim")
      push_info(#lines, { kind = "empty", section = section_kind })
    else
      for _, item in ipairs(items) do
        file_line(lines, marks, item, hl)
        push_info(#lines, { kind = "file", section = section_kind, item = item })
      end
    end
    lines[#lines + 1] = ""
    push_info(#lines, { kind = "blank" })
  end

  render_section("Unstaged changes", st.unstaged or {}, "unstaged", nil)
  render_section("Staged changes", st.staged or {}, "staged", "GitStaged")
  render_section("Untracked files", st.untracked or {}, "untracked", "GitUntracked")

  if st.conflicts and #st.conflicts > 0 then
    render_section("Conflicts", st.conflicts, "conflicts", "GitDeleted")
  end

  local hint = "s stage  u unstage  S/U all  x discard  c commit  b branch  l log  z stash  Z pop  p push  P pull  g refresh  ? help  q quit"
  lines[#lines + 1] = hint
  add_hl(marks, #lines - 1, 0, #hint, "GitDim")
  push_info(#lines, { kind = "hint" })

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    local end_col = m.col_end
    local line = lines[m.row + 1] or ""
    if end_col < 0 or end_col > #line then end_col = #line end
    if m.col_start < end_col then
      pcall(vim.api.nvim_buf_set_extmark, buf, ns, m.row, m.col_start, {
        end_col = end_col,
        hl_group = m.group,
      })
    end
  end
end

function M.apply_winopts(win)
  if not win or not vim.api.nvim_win_is_valid(win) then return end
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].wrap = false
  vim.wo[win].cursorline = true
  vim.wo[win].spell = false
end

return M
'';
}
