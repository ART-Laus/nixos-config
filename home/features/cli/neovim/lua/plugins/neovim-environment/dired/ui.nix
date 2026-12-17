# neovim_environment/dired/ui.nix — отображение детального списка Dired.
{ ... }:
{
  home.file.".config/nvim/lua/dired/ui.lua".text = ''
-- dired/ui.lua — рендер детального Dired-буфера (права, размер, дата, имя).

local M = {}

local ns = vim.api.nvim_create_namespace("dired")

local function count_marks_and_flags(state)
  local marked, flagged = 0, 0
  local mark_map = state.marks or {}
  local flag_map = state.flags or {}
  for _, entry in ipairs(state.entries or {}) do
    if mark_map[entry.path] ~= nil then
      marked = marked + 1
    end
    if flag_map[entry.path] == "D" then
      flagged = flagged + 1
    end
  end
  return marked, flagged
end

local function count_keys(tbl)
  local n = 0
  for _ in pairs(tbl or {}) do
    n = n + 1
  end
  return n
end

function M.configure_win(win)
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return
  end
  vim.wo[win].wrap = false
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].cursorline = true
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].spell = false
  vim.wo[win].list = false
end

function M.render(state)
  local buf = state.buf
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return
  end

  local marked, flagged = count_marks_and_flags(state)
  local base_dir = (state.search and state.search.root) or state.dir
  local display_dir = vim.fn.fnamemodify(base_dir, ":~")
  if display_dir == "" then
    display_dir = base_dir
  end
  if display_dir ~= "/" and not display_dir:match("/$") then
    display_dir = display_dir .. "/"
  end

  local status_parts = {}
  if state.search then
    local s = state.search
    local label = string.format("%s:%s", s.mode or "search", s.query or "")
    if s.running then
      label = label .. " [running]"
    elseif s.note then
      label = label .. " [" .. s.note .. "]"
    end
    status_parts[#status_parts + 1] = label
    if s.total_matches and s.total_matches > 0 then
      status_parts[#status_parts + 1] = tostring(s.total_matches) .. " matches"
    end
  else
    status_parts[#status_parts + 1] = "sort:" .. (state.sort or "name")
    status_parts[#status_parts + 1] = "hidden:" .. (state.show_hidden and "on" or "off")
  end

  local total = #(state.search and state.search.results or state.raw_entries or {})
  local shown = #(state.entries or {})
  if shown ~= total then
    status_parts[#status_parts + 1] = string.format("%d/%d items", shown, total)
  else
    status_parts[#status_parts + 1] = tostring(shown) .. " items"
  end

  if state.filters and #state.filters > 0 then
    local flabels = {}
    for _, f in ipairs(state.filters) do
      flabels[#flabels + 1] = (f.exclude and "!" or "") .. (f.label or f.kind)
    end
    status_parts[#status_parts + 1] = "filter:" .. table.concat(flabels, ",")
  end

  local folded = count_keys(state.hidden_subdirs)
  if folded > 0 then
    status_parts[#status_parts + 1] = "folded:" .. folded
  end
  local killed = count_keys(state.killed)
  if killed > 0 then
    status_parts[#status_parts + 1] = "killed:" .. killed
  end
  if marked > 0 then
    status_parts[#status_parts + 1] = "marked:" .. marked
  end
  if flagged > 0 then
    status_parts[#status_parts + 1] = "delete:" .. flagged
  end

  local header = "  " .. display_dir .. "  [" .. table.concat(status_parts, " | ") .. "]"
  local lines = { header, "" }
  local marks = {
    { 0, 0, #("  " .. display_dir), state.search and "DiredSearch" or "DiredHeader" },
    { 0, #("  " .. display_dir), -1, "DiredMeta" },
  }

  state.line_to_idx = {}
  state.idx_to_line = {}
  state.line_to_match = {}
  state.match_lines = {}

  if #(state.entries or {}) == 0 then
    if state.search and state.search.running then
      lines[#lines + 1] = "  (searching...)"
    elseif state.search then
      lines[#lines + 1] = "  (no matches)"
    elseif state.filters and #state.filters > 0 then
      lines[#lines + 1] = "  (no items match active filters)"
    else
      lines[#lines + 1] = "  (empty directory)"
    end
    marks[#marks + 1] = { #lines - 1, 0, -1, "DiredMeta" }
  else
    local matches_by_path = state.search and state.search.matches_by_path or nil
    for idx, entry in ipairs(state.entries) do
      local m = state.marks and state.marks[entry.path] or nil
      local f = state.flags and state.flags[entry.path] or nil
      local mchar = " "
      local col_hl = nil
      if f == "D" then
        mchar = "D"
        col_hl = "DiredDelete"
      elseif m ~= nil then
        mchar = (type(m) == "string" and #m > 0) and m:sub(1, 1) or "*"
        col_hl = "DiredMark"
      end

      local prefix = string.format("%s %s  %s  %s  ", mchar, entry.perms, entry.size_str, entry.mtime_str)
      local display_name = (state.search and entry.rel) or entry.name
      local name_part = display_name .. (entry.is_dir and "/" or "")
      local link_part = ""
      if entry.is_link and entry.link_target then
        link_part = " -> " .. entry.link_target
      end

      local line = prefix .. name_part .. link_part
      local row = #lines -- 0-based для extmarks
      lines[#lines + 1] = line

      local lnum = #lines -- 1-based для cursor
      state.line_to_idx[lnum] = idx
      state.idx_to_line[idx] = lnum

      if col_hl then
        marks[#marks + 1] = { row, 0, 1, col_hl }
      end

      local perm_start = 2
      local perm_end = perm_start + #entry.perms
      local size_start = perm_end + 2
      local size_end = size_start + #entry.size_str
      local date_start = size_end + 2
      local date_end = date_start + #entry.mtime_str

      marks[#marks + 1] = { row, perm_start, perm_end, "DiredPerm" }
      marks[#marks + 1] = { row, size_start, size_end, "DiredSize" }
      marks[#marks + 1] = { row, date_start, date_end, "DiredDate" }

      local name_start = #prefix
      local name_end = name_start + #name_part

      local name_hl = "DiredFile"
      if f == "D" then
        name_hl = "DiredDelete"
      elseif m ~= nil then
        name_hl = "DiredMark"
      elseif entry.broken_link then
        name_hl = "DiredBrokenLink"
      elseif entry.is_link then
        name_hl = "DiredLink"
      elseif entry.is_dir then
        name_hl = "DiredDir"
      elseif entry.is_exec then
        name_hl = "DiredExec"
      elseif entry.hidden then
        name_hl = "DiredDotfile"
      end

      marks[#marks + 1] = { row, name_start, name_end, name_hl }
      if link_part ~= "" then
        marks[#marks + 1] = {
          row,
          name_end,
          name_end + #link_part,
          entry.broken_link and "DiredBrokenLink" or "DiredMeta",
        }
      end

      if matches_by_path and matches_by_path[entry.path] then
        for _, hit in ipairs(matches_by_path[entry.path]) do
          local loc = string.format("    %d:%d  ", hit.lnum, hit.col)
          local mline = loc .. (hit.text or "")
          local mrow = #lines
          lines[#lines + 1] = mline
          local mlnum = #lines
          state.line_to_match[mlnum] = hit
          state.match_lines[#state.match_lines + 1] = mlnum
          marks[#marks + 1] = { mrow, 0, #loc, "DiredSize" }
          marks[#marks + 1] = { mrow, #loc, -1, "DiredMatchLine" }
        end
      end
    end
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    local row, s, e, group = m[1], m[2], m[3], m[4]
    if e == -1 then
      pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, s, {
        end_col = #lines[row + 1],
        hl_group = group,
      })
    else
      pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, s, {
        end_col = e,
        hl_group = group,
      })
    end
  end
end

return M
'';
}
