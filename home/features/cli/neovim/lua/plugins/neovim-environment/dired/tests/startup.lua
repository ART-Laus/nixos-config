-- Run in a terminal: nvim -i NONE -c 'luafile /path/to/startup.lua' [file|dir|-]
local launch = vim.fn.getcwd()
local target = vim.fn.argv(0)
local function check()
  local dired = require('dired')
  if vim.tbl_contains(vim.v.argv, '-') then
    assert(not dired.is_dired(), 'stdin replaced by Dired')
    return
  end
  if vim.fn.argc() > 0 and vim.fn.isdirectory(target) == 0 then
    assert(not dired.is_dired(), 'file replaced by Dired')
    assert(vim.api.nvim_buf_get_name(0) == vim.fn.fnamemodify(target, ':p'))
    return
  end
  local expected = target ~= '' and vim.fs.normalize(vim.fn.fnamemodify(target, ':p')) or launch
  assert(dired.get_state() and dired.get_state().dir == expected, 'wrong startup directory')
  local buf = vim.api.nvim_get_current_buf()
  local vault = vim.fn.tempname() .. ' notes'
  vim.fn.mkdir(vault, 'p')
  require('notes.config').vault_path = vault
  vim.api.nvim_feedkeys(' n', 'mx', false)
  assert(vim.api.nvim_get_current_buf() == buf and dired.get_state().dir == vault, 'Space n failed')
  assert(vim.fn.getcwd() == vault, 'working directory did not follow notes')
  assert(vim.fn.getcwd(-1) == launch, 'global directory changed')
  vim.cmd.Dired()
  assert(dired.get_state().dir == vault)
end

vim.api.nvim_create_autocmd('VimEnter', { once = true, callback = function()
  vim.schedule(function()
    local ok, reason = pcall(check)
    io.stderr:write(ok and 'DIRED_STARTUP_OK' or 'DIRED_STARTUP_FAILED: ' .. tostring(reason), '\n')
    vim.cmd(ok and 'qa!' or 'cquit!')
  end)
end })
