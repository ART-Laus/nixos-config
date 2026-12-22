# neovim_environment/git/repo.nix — операции git (без shell, через vim.system).
{ pkgs, ... }:
{
  home.file.".config/nvim/lua/git/repo.lua".text = ''
-- git/repo.lua — обёртки над git CLI. Все команды выполняются через vim.system
-- с массивом аргументов (без shell). Это слой данных для Magit-like UI.

local M = {}

function M.run(args, opts)
  opts = opts or {}
  local cmd = { "${pkgs.git}/bin/git" }
  if opts.cwd then
    cmd[#cmd + 1] = "-C"
    cmd[#cmd + 1] = opts.cwd
  end
  for _, a in ipairs(args) do
    cmd[#cmd + 1] = a
  end
  local ok, res = pcall(function()
    return vim.system(cmd, { text = true, cwd = opts.cwd }):wait()
  end)
  if not ok then
    return { code = -1, stdout = "", stderr = tostring(res), cmd = cmd }
  end
  res.cmd = cmd
  return res
end

function M.ok(res)
  return res and res.code == 0 and (res.signal or 0) == 0
end

function M.out(res)
  if not res then return "" end
  local s = res.stdout or ""
  -- trim single trailing newline
  return (s:gsub("\n$", ""))
end

function M.err(res)
  if not res then return "unknown error" end
  local s = vim.trim(res.stderr or "")
  if s ~= "" then return s end
  return ("git exited with code %s"):format(tostring(res.code))
end

function M.root(cwd)
  local res = M.run({ "rev-parse", "--show-toplevel" }, { cwd = cwd })
  if M.ok(res) then
    local p = M.out(res)
    if p ~= "" then return p end
  end
  return nil
end

function M.branch(root)
  local res = M.run({ "rev-parse", "--abbrev-ref", "HEAD" }, { cwd = root })
  if M.ok(res) then return M.out(res) end
  return "?"
end

function M.upstream(root)
  local res = M.run({ "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}" }, { cwd = root })
  if M.ok(res) then return M.out(res) end
  return nil
end

function M.ahead_behind(root)
  local res = M.run({ "rev-list", "--left-right", "--count", "@{upstream}...HEAD" }, { cwd = root })
  if not M.ok(res) then return nil, nil end
  local behind, ahead = M.out(res):match("^(%d+)%s+(%d+)$")
  if behind then return tonumber(ahead), tonumber(behind) end
  return nil, nil
end

function M.last_commit(root)
  local res = M.run({ "log", "-1", "--pretty=format:%h %s" }, { cwd = root })
  if M.ok(res) then return M.out(res) end
  return nil
end

--- Parse `git status --porcelain=v1 -b`.
function M.status(root)
  local res = M.run({ "status", "--porcelain=v1", "-b" }, { cwd = root })
  if not M.ok(res) then
    return nil, M.err(res)
  end
  local st = {
    branch = M.branch(root),
    upstream = M.upstream(root),
    ahead = nil,
    behind = nil,
    last = M.last_commit(root),
    staged = {},
    unstaged = {},
    untracked = {},
    conflicts = {},
  }
  st.ahead, st.behind = M.ahead_behind(root)

  for line in (M.out(res) .. "\n"):gmatch("([^\n]*)\n") do
    if line == "" or line:match("^## ") then
      -- branch header already handled
    else
      local x = line:sub(1, 1)
      local y = line:sub(2, 2)
      local path = line:sub(4)
      -- rename "old -> new"
      local rename_to = path:match("^.- %-> (.+)$")
      local display = path
      if rename_to then display = path end
      local item = { x = x, y = y, path = rename_to or path, display = display, raw = line }

      local is_unmerged = (x == "U" or y == "U" or (x == "A" and y == "A") or (x == "D" and y == "D"))
      if is_unmerged then
        table.insert(st.conflicts, item)
      end

      if x == "?" and y == "?" then
        table.insert(st.untracked, item)
      else
        if x ~= " " and x ~= "?" then
          table.insert(st.staged, vim.tbl_extend("force", item, { kind = M.kind_char(x) }))
        end
        if y ~= " " and y ~= "?" then
          table.insert(st.unstaged, vim.tbl_extend("force", item, { kind = M.kind_char(y) }))
        end
      end
    end
  end
  return st, nil
end

function M.kind_char(c)
  if c == "A" then return "added" end
  if c == "M" then return "modified" end
  if c == "D" then return "deleted" end
  if c == "R" then return "renamed" end
  if c == "C" then return "copied" end
  if c == "U" then return "conflict" end
  return "changed"
end

function M.kind_hl(kind)
  if kind == "added" then return "GitAdded" end
  if kind == "deleted" then return "GitDeleted" end
  if kind == "modified" then return "GitModified" end
  if kind == "renamed" then return "GitModified" end
  if kind == "conflict" then return "GitDeleted" end
  return "GitFile"
end

function M.stage(root, path)
  return M.run({ "add", "--", path }, { cwd = root })
end

function M.unstage(root, path)
  -- restore --staged works for both tracked and newly added
  local res = M.run({ "restore", "--staged", "--", path }, { cwd = root })
  if M.ok(res) then return res end
  -- fallback for repos without restore support / initial commit edge cases
  return M.run({ "reset", "HEAD", "--", path }, { cwd = root })
end

function M.stage_all(root)
  return M.run({ "add", "-A" }, { cwd = root })
end

function M.unstage_all(root)
  local res = M.run({ "restore", "--staged", "." }, { cwd = root })
  if M.ok(res) then return res end
  return M.run({ "reset", "HEAD" }, { cwd = root })
end

function M.discard_unstaged(root, path)
  return M.run({ "restore", "--", path }, { cwd = root })
end

function M.discard_untracked(root, path)
  return M.run({ "clean", "-f", "--", path }, { cwd = root })
end

function M.commit(root, message, opts)
  opts = opts or {}
  local args = { "commit" }
  if opts.amend then args[#args + 1] = "--amend" end
  args[#args + 1] = "-m"
  args[#args + 1] = message
  return M.run(args, { cwd = root })
end

function M.push(root)
  return M.run({ "push" }, { cwd = root })
end

function M.pull(root)
  return M.run({ "pull", "--rebase=false" }, { cwd = root })
end

function M.log(root, limit)
  limit = limit or 50
  local res = M.run({ "log", "--pretty=format:%h%x09%ad%x09%s", "--date=short", "-n", tostring(limit) }, { cwd = root })
  if not M.ok(res) then return nil, M.err(res) end
  local items = {}
  for line in (M.out(res) .. "\n"):gmatch("([^\n]*)\n") do
    if line ~= "" then
      local hash, date, subject = line:match("^(%S+)\t([^\t]*)\t(.*)$")
      if hash then
        items[#items + 1] = { hash = hash, date = date, subject = subject }
      end
    end
  end
  return items, nil
end

function M.branches(root)
  local res = M.run({ "branch", "--format=%(refname:short)%09%(HEAD)" }, { cwd = root })
  if not M.ok(res) then return nil, M.err(res) end
  local items = {}
  for line in (M.out(res) .. "\n"):gmatch("([^\n]*)\n") do
    if line ~= "" then
      local name, head = line:match("^(.-)\t(.*)$")
      name = name or line
      items[#items + 1] = { name = vim.trim(name), current = (head == "*") }
    end
  end
  return items, nil
end

function M.checkout(root, name)
  return M.run({ "checkout", name }, { cwd = root })
end

function M.create_branch(root, name)
  return M.run({ "checkout", "-b", name }, { cwd = root })
end

function M.stash(root, message)
  local args = { "stash", "push" }
  if message and message ~= "" then
    args[#args + 1] = "-m"
    args[#args + 1] = message
  end
  return M.run(args, { cwd = root })
end

function M.stash_pop(root)
  return M.run({ "stash", "pop" }, { cwd = root })
end

function M.stash_list(root)
  local res = M.run({ "stash", "list", "--pretty=format:%gd%x09%s" }, { cwd = root })
  if not M.ok(res) then return {}, M.err(res) end
  local items = {}
  for line in (M.out(res) .. "\n"):gmatch("([^\n]*)\n") do
    if line ~= "" then
      local ref, msg = line:match("^(%S+)\t(.*)$")
      items[#items + 1] = { ref = ref or line, msg = msg or "" }
    end
  end
  return items, nil
end

function M.diff_file(root, path, staged)
  local args = { "diff", "--no-color" }
  if staged then args[#args + 1] = "--cached" end
  args[#args + 1] = "--"
  args[#args + 1] = path
  local res = M.run(args, { cwd = root })
  if M.ok(res) then return M.out(res) end
  -- for untracked files show full content as add
  if not staged then
    local fres = M.run({ "ls-files", "--error-unmatch", "--", path }, { cwd = root })
    if not M.ok(fres) then
      local abs = root .. "/" .. path
      local ok, lines = pcall(vim.fn.readfile, abs)
      if ok and type(lines) == "table" then
        local out = { "diff --git a/" .. path .. " b/" .. path, "new file", "--- /dev/null", "+++ b/" .. path }
        for _, l in ipairs(lines) do out[#out + 1] = "+" .. l end
        return table.concat(out, "\n")
      end
    end
  end
  return M.out(res)
end

return M
'';
}
