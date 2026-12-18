{ ... }:
{
  home.file.".config/nvim/lua/notes/media_player.lua".text = ''
-- notes/media_player.lua — persistent mpv JSON IPC player for Notes.
-- Keeps one headless mpv process with optional captured terminal video output
-- and one persistent Unix domain socket pipe across commands.

local uv = vim.uv or vim.loop

local M = {}
local Player = {}
Player.__index = Player

local CONNECT_INTERVAL_MS = 25
local CONNECT_MAX_ATTEMPTS = 80
local RECONNECT_MAX_ATTEMPTS = 3
local OBSERVED = {
  { 1, "pause" },
  { 2, "time-pos" },
  { 3, "duration" },
  { 4, "volume" },
  { 5, "idle-active" },
}

local function close_handle(h)
  if not h then return end
  if h.stop then pcall(h.stop, h) end
  if h.read_stop then pcall(h.read_stop, h) end
  if not h:is_closing() then pcall(h.close, h) end
end

local function snapshot(state)
  return {
    path = state.path,
    kind = state.kind,
    phase = state.phase,
    position = state.position,
    duration = state.duration,
    volume = state.volume,
  }
end

function M.new(opts)
  opts = opts or {}
  local self = setmetatable({
    state = {
      path = nil,
      kind = nil,
      phase = "idle",
      position = 0,
      duration = 0,
      volume = 100,
    },
    _on_change = opts.on_change,
    _on_frame = opts.on_frame,
    _on_error = opts.on_error,
    _executable = opts.executable or "mpv",
    _audio_output = opts.audio_output,
    _proc = nil,
    _pid = nil,
    _pipe = nil,
    _timer = nil,
    _sock_dir = nil,
    _sock_path = nil,
    _connected = false,
    _connecting = false,
    _closing = false,
    _closed = false,
    _paused = false,
    _pending_loads = 0,
    _req_id = 0,
    _pending_reqs = {},
    _queue = {},
    _rx_buf = "",
    _reconnect_attempts = 0,
    _autocmd_id = nil,
  }, Player)

  self._autocmd_id = vim.api.nvim_create_autocmd("VimLeavePre", {
    callback = function() self:close() end,
  })
  return self
end

function Player:_emit_change(event)
  local cb = self._on_change
  if type(cb) ~= "function" then return end
  local snap = snapshot(self.state)
  vim.schedule(function() pcall(cb, snap, event) end)
end

function Player:_emit_error(message)
  local cb = self._on_error
  if type(cb) ~= "function" then return end
  vim.schedule(function() pcall(cb, tostring(message)) end)
end

function Player:_reset_idle(event)
  self.state.path = nil
  self.state.kind = nil
  self.state.phase = "idle"
  self.state.position = 0
  self.state.duration = 0
  self._paused = false
  if event then self:_emit_change(event) end
end

function Player:_cleanup_socket()
  if self._sock_path then
    pcall(uv.fs_unlink, self._sock_path)
    self._sock_path = nil
  end
  if self._sock_dir then
    pcall(uv.fs_rmdir, self._sock_dir)
    self._sock_dir = nil
  end
end

function Player:_write_cmd(cmd, tag)
  if not self._pipe or self._pipe:is_closing() then return end
  self._req_id = self._req_id + 1
  local id = self._req_id
  if tag then self._pending_reqs[id] = tag end
  local ok, encoded = pcall(vim.json.encode, { command = cmd, request_id = id })
  if not ok then
    self._pending_reqs[id] = nil
    self:_emit_error("mpv IPC encode failed: " .. tostring(encoded))
    return
  end
  local pipe = self._pipe
  pipe:write(encoded .. "\n", function(werr)
    if werr and self._pipe==pipe then self:_on_disconnect(werr) end
  end)
end

function Player:_send(cmd, tag)
  if self._connected and self._pipe and not self._pipe:is_closing() then
    self:_write_cmd(cmd, tag)
  else
    self._queue[#self._queue + 1] = { cmd = cmd, tag = tag }
  end
end

function Player:_flush_queue()
  local q = self._queue
  self._queue = {}
  for _, item in ipairs(q) do
    self:_write_cmd(item.cmd, item.tag)
  end
end

function Player:_handle_message(msg)
  if type(msg) ~= "table" then return end
  if msg.request_id and msg.error ~= nil then
    local tag = msg.request_id and self._pending_reqs[msg.request_id] or nil
    if msg.request_id then self._pending_reqs[msg.request_id] = nil end
    if msg.error ~= "success" then
      if tag == "loadfile" then
        self._pending_loads = math.max(0, self._pending_loads - 1)
        self:_reset_idle("end-file")
        self:_emit_error("mpv loadfile failed: " .. tostring(msg.error))
      elseif msg.error ~= "property unavailable" then
        self:_emit_error("mpv command error: " .. tostring(msg.error))
      end
    end
    return
  end

  local ev = msg.event
  if ev == "start-file" then
    if self.state.phase ~= "idle" and self.state.phase ~= "loading" then
      self.state.phase = "loading"
      self:_emit_change("start-file")
    end
  elseif ev == "file-loaded" then
    if self.state.phase=='idle' then return end
    self._pending_loads=0
    self.state.phase = self._paused and "paused" or "playing"
    self:_emit_change("file-loaded")
  elseif ev == "end-file" then
    if msg.reason == "error" then
      self._pending_loads = math.max(0, self._pending_loads - 1)
      self:_reset_idle("end-file")
      self:_emit_error("mpv playback error: " .. tostring(msg.file_error or msg.error or "unknown"))
    elseif self._pending_loads == 0 and self.state.phase ~= "idle" then
      self:_reset_idle("end-file")
    end
  elseif ev == "property-change" then
    local name, data = msg.name, msg.data
    if name == "pause" then
      self._paused = (data == true)
      if self.state.phase == "playing" or self.state.phase == "paused" then
        local next_phase = self._paused and "paused" or "playing"
        if next_phase ~= self.state.phase then
          self.state.phase = next_phase
          self:_emit_change("pause")
        end
      end
    elseif name == "time-pos" then
      if type(data) == "number" and self.state.phase ~= "idle" then
        self.state.position = data
        self:_emit_change("position")
      end
    elseif name == "duration" then
      if type(data) == "number" and self.state.phase ~= "idle" then
        self.state.duration = data
        self:_emit_change("duration")
      end
    elseif name == "volume" then
      if type(data) == "number" then
        self.state.volume = data
        self:_emit_change("volume")
      end
    elseif name == "idle-active" then
      if data == true and self._pending_loads == 0 and self.state.phase ~= "idle" then
        self:_reset_idle("idle")
      end
    end
  end
end

function Player:_schedule_connect(delay_ms, attempt)
  close_handle(self._timer)
  local timer = uv.new_timer()
  self._timer = timer
  timer:start(delay_ms, 0, function()
    close_handle(timer)
    if self._timer == timer then self._timer = nil end
    self:_connect(attempt)
  end)
end

function Player:_on_disconnect(reason)
  if self._closed or self._closing then return end
  close_handle(self._pipe)
  self._pipe = nil
  self._connected = false
  self._connecting = false
  self._rx_buf = ""

  if self._proc and not self._proc:is_closing() then
    if self._reconnect_attempts < RECONNECT_MAX_ATTEMPTS then
      self._reconnect_attempts = self._reconnect_attempts + 1
      self:_schedule_connect(50 * self._reconnect_attempts, 0)
      return
    end
    self:_emit_error("mpv IPC disconnected: " .. tostring(reason))
    pcall(self._proc.kill, self._proc, "sigterm")
  end
end

function Player:_connect(attempt)
  if self._closed or self._closing or not self._proc or self._proc:is_closing() then
    self._connecting = false
    return
  end
  self._connecting = true
  local proc=self._proc
  local pipe = uv.new_pipe(false)
  pipe:connect(self._sock_path, function(err)
    if self._proc~=proc then close_handle(pipe); return end
    if err then
      close_handle(pipe)
      if self._closed or self._closing or not self._proc or self._proc:is_closing() then
        self._connecting = false
        return
      end
      if attempt < CONNECT_MAX_ATTEMPTS then
        self:_schedule_connect(CONNECT_INTERVAL_MS, attempt + 1)
      else
        self._connecting = false
        self:_emit_error("mpv IPC connect failed: " .. tostring(err))
        pcall(self._proc.kill, self._proc, "sigterm")
      end
      return
    end

    if self._closed or self._closing then
      close_handle(pipe)
      return
    end
    self._pipe = pipe
    self._connected = true
    self._connecting = false
    self._reconnect_attempts = 0
    self._rx_buf = ""

    pipe:read_start(function(rerr, chunk)
      if self._pipe~=pipe then return end
      if rerr or not chunk then
        self:_on_disconnect(rerr or "eof")
        return
      end
      self._rx_buf = self._rx_buf .. chunk
      while true do
        local nl = self._rx_buf:find("\n", 1, true)
        if not nl then break end
        local line = self._rx_buf:sub(1, nl - 1)
        self._rx_buf = self._rx_buf:sub(nl + 1)
        if line ~= "" then
          local ok, msg = pcall(vim.json.decode, line)
          if ok then self:_handle_message(msg) end
        end
      end
    end)

    for _, obs in ipairs(OBSERVED) do
      self:_write_cmd({ "observe_property", obs[1], obs[2] })
    end
    if self.state.volume ~= 100 then
      self:_write_cmd({ "set_property", "volume", self.state.volume })
    end
    self:_flush_queue()
  end)
end

-- Drain stdout even when the note is hidden. Keep at most the last complete
-- frame and one partial frame, never queue a redraw per decoded video frame.
function Player:_capture(out)
  local tail,latest,scheduled = "",nil,false
  local function flush()
    scheduled=false
    local f=latest
    latest=nil
    if self._out==out and f and f.generation==self._generation then
      self._on_frame(f.path,f.data)
    end
  end
  out:read_start(function(err,data)
    if err or not data or self._out~=out then close_handle(out); return end
    local start=1
    while true do
      local last=data:find('\n',start,true)
      if not last then break end
      local frame = tail..data:sub(start,last-1)
      if self.state.kind=='video' then
        latest={path=self.state.path,data=frame,generation=self._generation}
        if not scheduled then
          scheduled=true
          vim.schedule(function() vim.defer_fn(flush,80) end)
        end
      end
      tail=""
      start=last+1
    end
    tail=tail..data:sub(start)
    if #tail>262144 then tail="" end
  end)
end

function Player:_ensure_process()
  if self._proc and not self._proc:is_closing() then
    if not self._connected and not self._connecting then
      self:_connect(0)
    end
    return true
  end

  self:_cleanup_socket()
  local dir, derr = uv.fs_mkdtemp((vim.env.XDG_RUNTIME_DIR or uv.os_tmpdir()).."/nmpv-XXXXXX")
  if not dir then
    self:_reset_idle("error")
    self:_emit_error("failed to create mpv socket dir: " .. tostring(derr))
    return false
  end
  pcall(uv.fs_chmod, dir, tonumber("700", 8))
  self._sock_dir = dir
  self._sock_path = dir .. "/s"

  local args = {
    "--idle=yes",
    "--no-config",
    "--no-terminal",
    "--force-window=no",
    self._on_frame and "--vo=tct" or "--vo=null",
    "--no-ytdl", "--no-load-scripts", "--no-sub-auto", "--no-audio-file-auto",
    "--audio-display=no",
    "--input-ipc-server=" .. self._sock_path,
  }
  if self._audio_output and self._audio_output ~= "" then
    args[#args + 1] = "--ao=" .. self._audio_output
  end

  if self._on_frame then
    vim.list_extend(args,{'--vo-tct-width=72','--vo-tct-height=22','--vo-tct-buffering=frame','--vo-tct-algo=half-blocks'})
    self._out=uv.new_pipe(false)
  end
  local proc, pid_or_err = uv.spawn(self._executable, {
    args = args,
    stdio = { nil, self._out, nil },
  }, function(code, signal)
    close_handle(self._out)
    self._out=nil
    close_handle(self._timer)
    close_handle(self._pipe)
    close_handle(self._proc)
    self._timer, self._pipe, self._proc, self._pid = nil, nil, nil, nil
    self._connected, self._connecting = false, false
    self._pending_loads, self._queue, self._pending_reqs, self._rx_buf = 0, {}, {}, ""
    self:_cleanup_socket()
    if not self._closing and not self._closed then
      self:_reset_idle("exit")
      self:_emit_error(string.format("mpv exited unexpectedly (code=%s, signal=%s)", tostring(code), tostring(signal)))
    end
  end)

  if not proc then
    close_handle(self._out)
    self._out=nil
    self:_cleanup_socket()
    self:_reset_idle("error")
    self:_emit_error("failed to spawn " .. self._executable .. ": " .. tostring(pid_or_err))
    return false
  end

  self._proc = proc
  if self._out then self:_capture(self._out) end
  self._pid = pid_or_err
  self._reconnect_attempts = 0
  self:_connect(0)
  return true
end

function Player:play(path, kind)
  if self._closed then
    self:_emit_error("player is closed")
    return false
  end
  if type(path) ~= "string" or path == "" then
    self:_emit_error("invalid media path")
    return false
  end
  self._generation=(self._generation or 0)+1
  self.state.path = path
  self.state.kind = kind or "audio"
  self.state.phase = "loading"
  self.state.position = 0
  self.state.duration = 0
  self._paused = false
  self:_emit_change("loading")

  if not self:_ensure_process() then return false end
  self._pending_loads = self._pending_loads + 1
  self:_send({ "set_property", "pause", false })
  self:_send({ "loadfile", path, "replace" }, "loadfile")
  return true
end

function Player:toggle()
  if self._closed or self.state.phase == "idle" then return end
  self:_send({ "cycle", "pause" })
end

function Player:stop()
  if self._closed then return end
  self._pending_loads = 0
  if self._proc and not self._proc:is_closing() then
    self:_send({ "stop" })
  end
  if self.state.phase ~= "idle" or self.state.path ~= nil then
    self:_reset_idle("stop")
  end
end

function Player:seek(seconds)
  if self._closed or self.state.phase == "idle" or type(seconds) ~= "number" then return end
  self:_send({ "seek", seconds, "relative+exact" })
end

function Player:volume(delta)
  if self._closed or type(delta) ~= "number" then return end
  if self._proc and not self._proc:is_closing() then
    self:_send({ "add", "volume", delta })
  else
    self.state.volume = math.max(0, math.min(130, self.state.volume + delta))
    self:_emit_change("volume")
  end
end

function Player:close()
  if self._closed then return end
  self._closing = true
  close_handle(self._out)
  self._out=nil
  self._closed = true
  if self._autocmd_id then
    pcall(vim.api.nvim_del_autocmd, self._autocmd_id)
    self._autocmd_id = nil
  end
  close_handle(self._timer)
  self._timer = nil
  if self._connected and self._pipe and not self._pipe:is_closing() then
    pcall(self._pipe.write, self._pipe, '{"command":["quit"]}\n')
  end
  close_handle(self._pipe)
  self._pipe = nil
  self._connected, self._connecting = false, false
  if self._proc and not self._proc:is_closing() then
    pcall(self._proc.kill, self._proc, "sigterm")
    close_handle(self._proc)
  end
  self._proc, self._pid = nil, nil
  self._pending_loads, self._queue, self._pending_reqs, self._rx_buf = 0, {}, {}, ""
  self:_cleanup_socket()
  self:_reset_idle("close")
end

return M
'';
}
