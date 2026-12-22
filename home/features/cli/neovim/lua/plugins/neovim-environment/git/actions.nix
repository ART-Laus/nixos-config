# neovim_environment/git/actions.nix — действия над статусом.
{ ... }:
{
  home.file.".config/nvim/lua/git/actions.lua".text = ''
-- git/actions.lua — команды Magit-like статус-буфера.

local repo = require("git.repo")
local ui = require("git.ui")

local M = {}

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "Git" })
end

local function err(res)
  notify(repo.err(res), vim.log.levels.ERROR)
end

local function current_info(state)
  local win = vim.fn.bufwinid(state.buf)
  if win == -1 then return nil end
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  return state.line_info and state.line_info[lnum] or nil
end

local function refresh(ctrl, state)
  ctrl.refresh(state.buf)
end

function M.move(ctrl, state, delta)
  local win = vim.fn.bufwinid(state.buf)
  if win == -1 then return end
  local cur = vim.api.nvim_win_get_cursor(win)[1]
  local total = vim.api.nvim_buf_line_count(state.buf)
  local next_line = math.max(1, math.min(total, cur + delta))
  vim.api.nvim_win_set_cursor(win, { next_line, 0 })
end

local function find_section_line(state, from, dir, want_file)
  local total = vim.api.nvim_buf_line_count(state.buf)
  local i = from + dir
  while i >= 1 and i <= total do
    local info = state.line_info[i]
    if info then
      if want_file and info.kind == "file" then return i end
      if (not want_file) and info.kind == "section" then return i end
    end
    i = i + dir
  end
  return nil
end

function M.next_section(ctrl, state)
  local win = vim.fn.bufwinid(state.buf)
  if win == -1 then return end
  local cur = vim.api.nvim_win_get_cursor(win)[1]
  local target = find_section_line(state, cur, 1, true) or find_section_line(state, cur, 1, false)
  if target then vim.api.nvim_win_set_cursor(win, { target, 0 }) end
end

function M.prev_section(ctrl, state)
  local win = vim.fn.bufwinid(state.buf)
  if win == -1 then return end
  local cur = vim.api.nvim_win_get_cursor(win)[1]
  local target = find_section_line(state, cur, -1, true) or find_section_line(state, cur, -1, false)
  if target then vim.api.nvim_win_set_cursor(win, { target, 0 }) end
end

function M.stage(ctrl, state)
  local info = current_info(state)
  if not info then return end
  if info.kind == "section" then
    if info.section == "unstaged" or info.section == "untracked" or info.section == "conflicts" then
      local res = repo.stage_all(state.root)
      if repo.ok(res) then notify("Staged all changes") refresh(ctrl, state) else err(res) end
    end
    return
  end
  if info.kind ~= "file" or not info.item then return end
  if info.section == "staged" then
    notify("Already staged", vim.log.levels.INFO)
    return
  end
  local res = repo.stage(state.root, info.item.path)
  if repo.ok(res) then notify("Staged: " .. info.item.path) refresh(ctrl, state) else err(res) end
end

function M.unstage(ctrl, state)
  local info = current_info(state)
  if not info then return end
  if info.kind == "section" then
    if info.section == "staged" then
      local res = repo.unstage_all(state.root)
      if repo.ok(res) then notify("Unstaged all changes") refresh(ctrl, state) else err(res) end
    end
    return
  end
  if info.kind ~= "file" or not info.item then return end
  if info.section ~= "staged" then
    notify("File is not staged", vim.log.levels.INFO)
    return
  end
  local res = repo.unstage(state.root, info.item.path)
  if repo.ok(res) then notify("Unstaged: " .. info.item.path) refresh(ctrl, state) else err(res) end
end

function M.stage_all(ctrl, state)
  local res = repo.stage_all(state.root)
  if repo.ok(res) then notify("Staged all changes") refresh(ctrl, state) else err(res) end
end

function M.unstage_all(ctrl, state)
  local res = repo.unstage_all(state.root)
  if repo.ok(res) then notify("Unstaged all changes") refresh(ctrl, state) else err(res) end
end

local function confirm(prompt, on_yes)
  local ok_mb, mb = pcall(require, "minibuffer")
  if ok_mb and mb and mb.choice then
    mb.choice({
      title = "Confirm",
      prompt_text = prompt,
      hint = "y/Enter: yes | n/Esc: no",
      keys = {
        ["y"] = function(api) api.close(true); vim.schedule(on_yes) end,
        ["<CR>"] = function(api) api.close(true); vim.schedule(on_yes) end,
        ["n"] = function(api) api.close(true) end,
      },
    })
  else
    local ans = vim.fn.confirm(prompt, "&Yes\n&No", 2)
    if ans == 1 then on_yes() end
  end
end

function M.discard(ctrl, state)
  local info = current_info(state)
  if not info or info.kind ~= "file" or not info.item then
    notify("Move cursor to a file to discard changes", vim.log.levels.WARN)
    return
  end
  local item = info.item
  local section = info.section
  local prompt
  local fn
  if section == "untracked" then
    prompt = "Delete untracked file?\n" .. item.path
    fn = function() return repo.discard_untracked(state.root, item.path) end
  elseif section == "unstaged" then
    prompt = "Discard unstaged changes?\n" .. item.path
    fn = function() return repo.discard_unstaged(state.root, item.path) end
  elseif section == "staged" then
    prompt = "Unstage and discard staged changes?\n" .. item.path
    fn = function()
      local r1 = repo.unstage(state.root, item.path)
      if not repo.ok(r1) then return r1 end
      return repo.discard_unstaged(state.root, item.path)
    end
  else
    notify("Cannot discard this item", vim.log.levels.WARN)
    return
  end

  confirm(prompt, function()
    local res = fn()
    if repo.ok(res) then notify("Discarded: " .. item.path) refresh(ctrl, state) else err(res) end
  end)
end

local function prompt_text(title, default, on_submit, opts)
  opts = opts or {}
  local ok_mb, mb = pcall(require, "minibuffer")
  if ok_mb and mb and mb.prompt then
    mb.prompt({
      title = title,
      default = default or "",
      allow_empty = opts.allow_empty or false,
      on_submit = function(v) vim.schedule(function() on_submit(v) end) end,
    })
  else
    vim.ui.input({ prompt = title .. ": ", default = default or "" }, function(v)
      if v ~= nil then on_submit(v) end
    end)
  end
end

function M.commit(ctrl, state, amend)
  local st = state.status or {}
  local staged = st.staged or {}
  if #staged == 0 and not amend then
    notify("No staged changes to commit. Stage files with 's' first.", vim.log.levels.WARN)
    return
  end
  local title = amend and "Amend commit message" or "Commit message"
  local default = ""
  if amend and st.last then
    -- get last message body
    local res = repo.run({ "log", "-1", "--pretty=%B" }, { cwd = state.root })
    if repo.ok(res) then default = (repo.out(res):gsub("\n+$", "")) end
  end
  prompt_text(title, default, function(msg)
    msg = vim.trim(msg or "")
    if msg == "" then notify("Empty commit message", vim.log.levels.WARN) return end
    local res = repo.commit(state.root, msg, { amend = amend })
    if repo.ok(res) then
      notify(amend and "Commit amended" or "Committed")
      refresh(ctrl, state)
    else
      err(res)
    end
  end, { allow_empty = false })
end

function M.push(ctrl, state)
  notify("Pushing…")
  vim.schedule(function()
    local res = repo.push(state.root)
    if repo.ok(res) then
      local out = vim.trim((res.stdout or "") .. "\n" .. (res.stderr or ""))
      notify(out ~= "" and out or "Push complete")
      refresh(ctrl, state)
    else
      err(res)
    end
  end)
end

function M.pull(ctrl, state)
  notify("Pulling…")
  vim.schedule(function()
    local res = repo.pull(state.root)
    if repo.ok(res) then
      local out = vim.trim(res.stdout or "")
      notify(out ~= "" and out or "Pull complete")
      refresh(ctrl, state)
    else
      err(res)
    end
  end)
end

function M.branch(ctrl, state)
  local branches, berr = repo.branches(state.root)
  if not branches then notify(berr or "Failed to list branches", vim.log.levels.ERROR) return end
  local ok_mb, mb = pcall(require, "minibuffer")
  local items = {}
  for _, b in ipairs(branches) do
    local label = (b.current and "* " or "  ") .. b.name
    items[#items + 1] = { value = b.name, display = label, data = b }
  end
  -- add action to create new branch
  items[#items + 1] = { value = "+ Create new branch…", display = "+ Create new branch…", data = { create = true } }

  if ok_mb and mb and mb.pick then
    mb.pick({
      title = "Checkout branch",
      items = items,
      on_submit = function(item)
        if not item or not item.data then return end
        if item.data.create then
          prompt_text("New branch name", "", function(name)
            name = vim.trim(name or "")
            if name == "" then return end
            local res = repo.create_branch(state.root, name)
            if repo.ok(res) then notify("Switched to new branch: " .. name) refresh(ctrl, state) else err(res) end
          end)
          return
        end
        local res = repo.checkout(state.root, item.data.name)
        if repo.ok(res) then notify("Checked out: " .. item.data.name) refresh(ctrl, state) else err(res) end
      end,
    })
    return
  end

  -- fallback: vim.ui.select
  vim.ui.select(items, {
    prompt = "Branch:",
    format_item = function(it) return it.display end,
  }, function(choice)
    if not choice or not choice.data then return end
    if choice.data.create then
      vim.ui.input({ prompt = "New branch name: " }, function(name)
        if not name or name == "" then return end
        local res = repo.create_branch(state.root, name)
        if repo.ok(res) then notify("Created: " .. name) refresh(ctrl, state) else err(res) end
      end)
      return
    end
    local res = repo.checkout(state.root, choice.data.name)
    if repo.ok(res) then notify("Checked out: " .. choice.data.name) refresh(ctrl, state) else err(res) end
  end)
end

function M.log(ctrl, state)
  local items, lerr = repo.log(state.root, 100)
  if not items then notify(lerr or "Log failed", vim.log.levels.ERROR) return end
  local entries = {}
  for _, it in ipairs(items) do
    local display = string.format("%s  %s  %s", it.hash, it.date, it.subject)
    entries[#entries + 1] = { value = it.hash .. " " .. it.subject, display = display, data = it }
  end
  local ok_mb, mb = pcall(require, "minibuffer")
  if ok_mb and mb and mb.pick then
    mb.pick({
      title = "Git log",
      items = entries,
      on_submit = function(item)
        if not item or not item.data then return end
        local hash = item.data.hash
        local res = repo.run({ "show", "--no-color", hash }, { cwd = state.root })
        if not repo.ok(res) then err(res) return end
        M._open_scratch("git://show/" .. hash, vim.split(repo.out(res), "\n", { plain = true }), "git")
      end,
    })
  else
    vim.ui.select(entries, { prompt = "Log:", format_item = function(e) return e.display end }, function(choice)
      if not choice then return end
      local res = repo.run({ "show", "--no-color", choice.data.hash }, { cwd = state.root })
      if repo.ok(res) then M._open_scratch("git://show/" .. choice.data.hash, vim.split(repo.out(res), "\n", { plain = true }), "git") end
    end)
  end
end

function M.stash(ctrl, state)
  prompt_text("Stash message (optional)", "", function(msg)
    local res = repo.stash(state.root, vim.trim(msg or ""))
    if repo.ok(res) then
      local out = vim.trim(res.stdout or "")
      notify(out ~= "" and out or "Stashed")
      refresh(ctrl, state)
    else
      err(res)
    end
  end, { allow_empty = true })
end

function M.stash_pop(ctrl, state)
  local res = repo.stash_pop(state.root)
  if repo.ok(res) then
    local out = vim.trim(res.stdout or "")
    notify(out ~= "" and out or "Stash popped")
    refresh(ctrl, state)
  else
    err(res)
  end
end

function M._open_scratch(name, lines, filetype)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = filetype or "diff"
  pcall(vim.api.nvim_buf_set_name, buf, name)
  vim.api.nvim_set_current_buf(buf)
  return buf
end

function M.open_diff(ctrl, state, mode)
  local info = current_info(state)
  if not info or info.kind ~= "file" or not info.item then
    notify("Move cursor to a file to view diff", vim.log.levels.WARN)
    return
  end
  local staged = info.section == "staged"
  local diff = repo.diff_file(state.root, info.item.path, staged)
  local lines = vim.split(diff or "", "\n", { plain = true })
  local name = string.format("git://diff/%s/%s", staged and "staged" or "unstaged", info.item.path)
  local buf = M._open_scratch(name, lines, "diff")
  vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, silent = true })
  if mode == "vsplit" then
    -- already in current window; vsplit was requested by caller
  end
end

function M.visit(ctrl, state, mode)
  local info = current_info(state)
  if not info or info.kind ~= "file" or not info.item then
    return
  end
  local path = state.root .. "/" .. info.item.path
  if mode == "vsplit" then
    vim.cmd("vsplit " .. vim.fn.fnameescape(path))
  elseif mode == "tab" then
    vim.cmd("tabedit " .. vim.fn.fnameescape(path))
  else
    -- open in previous/other window if possible
    local cur = vim.api.nvim_get_current_win()
    local wins = vim.api.nvim_tabpage_list_wins(0)
    local target = nil
    for _, w in ipairs(wins) do
      if w ~= cur then
        local b = vim.api.nvim_win_get_buf(w)
        local ft = vim.bo[b].filetype
        if ft ~= "gitstatus" then target = w break end
      end
    end
    if target then
      vim.api.nvim_set_current_win(target)
    end
    vim.cmd("edit " .. vim.fn.fnameescape(path))
  end
end

function M.toggle_inline_diff(ctrl, state)
  -- On a file line: open diff. On section header: stage/unstage is handled by 's'/'u',
  -- so Tab defaults to "open diff / inspect" for files.
  local info = current_info(state)
  if info and info.kind == "file" then
    M.open_diff(ctrl, state)
  else
    M.next_section(ctrl, state)
  end
end

function M.help()
  local lines = {
    "Git (Magit-like) — keybindings",
    "",
    "Navigation",
    "  j/k, arrows    move cursor",
    "  ]] / [[        next/prev section or file",
    "  Tab            open diff for file (or jump to next)",
    "  CR / l         visit file",
    "  v              visit in vsplit",
    "  t              visit in tab",
    "",
    "Staging",
    "  s              stage file (or stage all on unstaged section)",
    "  u              unstage file (or unstage all on staged section)",
    "  S              stage all",
    "  U              unstage all",
    "  x              discard (with confirmation)",
    "",
    "Commit / Sync",
    "  c              commit staged changes",
    "  C              amend last commit",
    "  p              push",
    "  P              pull (no rebase)",
    "",
    "Branches / History / Stash",
    "  b              checkout / create branch",
    "  l              log (open commit with Enter)",
    "  z              stash push",
    "  Z              stash pop",
    "",
    "Other",
    "  g              refresh",
    "  ?              this help",
    "  q              close",
    "",
    "Press q to close.",
  }
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "githelp"
  local width = 62
  local height = math.min(#lines, math.max(10, vim.o.lines - 6))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    style = "minimal",
    border = "rounded",
    width = width,
    height = height,
    row = math.max(1, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    title = " Git Help ",
    title_pos = "center",
  })
  vim.wo[win].cursorline = true
  vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, silent = true })
end

return M
'';
}
