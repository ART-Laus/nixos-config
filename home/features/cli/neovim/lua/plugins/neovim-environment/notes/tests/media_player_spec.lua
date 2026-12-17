-- notes/tests/media_player_spec.lua — standalone integration spec for notes.media_player.
--
-- Run standalone:
--   nvim --headless --clean -l notes/tests/media_player_spec.lua
--
-- Uses real mpv with --ao=null and synthetic audio/video generated via ffmpeg.

local uv = vim.uv or vim.loop
local failures, checks = {}, 0

local function ok(cond, msg)
  checks = checks + 1
  if not cond then
    failures[#failures + 1] = msg
    io.stderr:write("FAIL: " .. msg .. "\n")
  end
end

local function eq(a, b, msg)
  ok(a == b, string.format("%s: expected %s, got %s", msg, vim.inspect(b), vim.inspect(a)))
end

local function wait_for(pred, timeout_ms, interval_ms)
  return vim.wait(timeout_ms or 5000, pred, interval_ms or 25)
end

-- Load notes.media_player from runtimepath or extract directly from ../media_player.nix.
local function load_media_player()
  local found, mod = pcall(require, "notes.media_player")
  if found then
    return mod
  end
  local src_file = debug.getinfo(1, "S").source:sub(2)
  local spec_dir = vim.fn.fnamemodify(src_file, ":p:h")
  local nix_path = vim.fn.fnamemodify(spec_dir .. "/../media_player.nix", ":p")
  local f = assert(io.open(nix_path, "r"), "cannot open " .. nix_path)
  local content = f:read("*a")
  f:close()
  local lua_src = content:match('home%.file%."%.config/nvim/lua/notes/media_player%.lua"%.text%s*=%s*\'\'(.-)\'\';')
  assert(lua_src, "could not extract media_player.lua from " .. nix_path)
  lua_src = lua_src:gsub("''%${", "${"):gsub("'''", "''")
  local chunk = assert(loadstring(lua_src, "@media_player.lua"))
  return chunk()
end

-- Generate synthetic audio & video fixtures with ffmpeg.
local fixture_dir = assert(uv.fs_mkdtemp("/tmp/nmpv-spec-XXXXXX"))
local function cleanup_fixtures()
  vim.fn.delete(fixture_dir, "rf")
end

local function run_ffmpeg(args)
  local res = vim.system(vim.list_extend({ "ffmpeg", "-y", "-hide_banner", "-loglevel", "error" }, args)):wait()
  assert(res.code == 0, "ffmpeg failed: " .. tostring(res.stderr))
end

local tone1 = fixture_dir .. "/tone1.wav"
local tone2 = fixture_dir .. "/tone2.wav"
local clip_av = fixture_dir .. "/clip_av.mp4"
local clip_silent = fixture_dir .. "/clip_silent.mp4"

run_ffmpeg({ "-f", "lavfi", "-i", "sine=frequency=440:duration=4", tone1 })
run_ffmpeg({ "-f", "lavfi", "-i", "sine=frequency=880:duration=4", tone2 })
run_ffmpeg({
  "-f", "lavfi", "-i", "testsrc=duration=4:size=160x120:rate=10",
  "-f", "lavfi", "-i", "sine=frequency=440:duration=4",
  "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", clip_av,
})
run_ffmpeg({
  "-f", "lavfi", "-i", "testsrc=duration=4:size=160x120:rate=10",
  "-c:v", "libx264", "-pix_fmt", "yuv420p", "-an", clip_silent,
})

local function run_tests()
  local M = load_media_player()

  local events, errors = {}, {}
  local player = M.new({
    audio_output = "null",
    on_change = function(state, ev)
      events[#events + 1] = { event = ev, phase = state.phase, path = state.path, pos = state.position }
    end,
    on_error = function(msg)
      errors[#errors + 1] = msg
    end,
  })

  -- 1. Initial state
  eq(player.state.phase, "idle", "initial phase")
  eq(player.state.path, nil, "initial path")
  eq(player.state.kind, nil, "initial kind")
  eq(player.state.position, 0, "initial position")
  eq(player.state.duration, 0, "initial duration")
  eq(player.state.volume, 100, "initial volume")

  -- 2. Play synthetic audio
  player:play(tone1, "audio")
  eq(player.state.phase, "loading", "phase transitions immediately to loading")
  eq(player.state.path, tone1, "path set on play")
  eq(player.state.kind, "audio", "kind set on play")

  ok(wait_for(function() return player.state.phase == "playing" end, 5000), "audio reaches playing phase")
  ok(wait_for(function() return player.state.duration > 3.5 and player.state.position > 0.15 end, 4000),
    "audio reports duration and advancing position")

  local pid1 = player._pid
  local pipe1 = player._pipe
  local sock_dir = player._sock_dir
  ok(type(pid1) == "number" and pid1 > 0, "mpv process pid recorded")
  ok(pipe1 ~= nil, "persistent pipe created")

  -- 3. Secure socket private dir (0700)
  local st = sock_dir and uv.fs_stat(sock_dir)
  ok(st ~= nil, "socket dir exists")
  if st then
    eq(bit.band(st.mode, tonumber("777", 8)), tonumber("700", 8), "socket dir mode is 0700")
  end

  -- 4. Toggle pause/resume over same process & pipe
  player:toggle()
  ok(wait_for(function() return player.state.phase == "paused" end, 3000), "toggle pauses playback")
  local paused_pos = player.state.position
  vim.wait(250, function() return false end, 50)
  ok(math.abs(player.state.position - paused_pos) < 0.15, "position stays steady while paused")

  player:toggle()
  ok(wait_for(function() return player.state.phase == "playing" end, 3000), "toggle resumes playback")

  -- 5. Seek forward
  local before_seek = player.state.position
  player:seek(1.5)
  ok(wait_for(function() return player.state.position >= before_seek + 1.0 end, 3000), "seek advances position")

  -- 6. Volume delta
  player:volume(-25)
  ok(wait_for(function() return math.abs(player.state.volume - 75) < 1 end, 3000), "volume decreases by delta")
  player:volume(10)
  ok(wait_for(function() return math.abs(player.state.volume - 85) < 1 end, 3000), "volume increases by delta")

  -- 7. Switch track keeps same process & pipe
  player:play(tone2, "audio")
  ok(wait_for(function() return player.state.phase == "playing" and player.state.path == tone2 end, 4000),
    "second audio track plays")
  eq(player._pid, pid1, "same mpv process reused across play")
  eq(player._pipe, pipe1, "same persistent pipe reused across commands")

  -- 8. Video with audio (--vo=null --force-window=no)
  player:play(clip_av, "video")
  ok(wait_for(function()
    return player.state.phase == "playing"
      and player.state.kind == "video"
      and player.state.duration > 3.5
      and player.state.position > 0.15
  end, 5000), "video with audio plays and advances clock with --vo=null")
  eq(player._pid, pid1, "same mpv process reused for video")

  -- 9. Video-only (no audio track) keeps clock active with --vo=null
  player:play(clip_silent, "video")
  ok(wait_for(function()
    return player.state.phase == "playing"
      and player.state.path == clip_silent
      and player.state.duration > 3.5
      and player.state.position > 0.2
  end, 5000), "video-only file advances mpv clock with --vo=null")
  eq(player._pid, pid1, "same mpv process reused for silent video")

  -- 10. Stop returns to idle while keeping process alive
  player:stop()
  ok(wait_for(function() return player.state.phase == "idle" and player.state.path == nil end, 3000),
    "stop returns to idle")
  eq(player._pid, pid1, "mpv process remains alive after stop")

  -- 11. Error on nonexistent media file
  local err_before = #errors
  player:play(fixture_dir .. "/does_not_exist.mp3", "audio")
  ok(wait_for(function() return #errors > err_before and player.state.phase == "idle" end, 4000),
    "missing file triggers on_error and returns to idle")

  -- 12. Transient IPC disconnect recovery (same mpv process)
  player:play(tone1, "audio")
  ok(wait_for(function() return player.state.phase == "playing" end, 4000), "playing before simulated disconnect")
  local old_pipe = player._pipe
  old_pipe:read_stop()
  old_pipe:close()
  if player._on_disconnect then
    player:_on_disconnect("simulated disconnect")
  end
  ok(wait_for(function()
    return player._connected and player._pipe ~= nil and player._pipe ~= old_pipe
  end, 4000), "transient disconnect reconnects persistent pipe")
  eq(player._pid, pid1, "mpv process preserved across transient disconnect")
  player:toggle()
  ok(wait_for(function() return player.state.phase == "paused" end, 3000),
    "commands and property observation work after reconnect")

  -- 13. Process crash recovery on next :play()
  local err_before_crash = #errors
  uv.kill(pid1, "sigkill")
  ok(wait_for(function() return #errors > err_before_crash and player.state.phase == "idle" end, 4000),
    "unexpected mpv exit reports error and resets to idle")
  player:play(tone1, "audio")
  ok(wait_for(function() return player.state.phase == "playing" and player.state.position > 0.1 end, 5000),
    "next :play() spawns fresh mpv and resumes playback")
  ok(player._pid ~= nil and player._pid ~= pid1, "fresh mpv pid spawned after crash")

  -- 14. Clean close removes socket & private dir and is idempotent
  local final_sock_dir = player._sock_dir
  local final_sock_path = player._sock_path
  player:close()
  eq(player.state.phase, "idle", "phase idle after close")
  ok(wait_for(function()
    return uv.fs_stat(final_sock_path) == nil and uv.fs_stat(final_sock_dir) == nil
  end, 3000), "close cleans up socket and private directory")
  local ok_close = pcall(function() player:close() end)
  ok(ok_close, "second close is safe")

  -- 15. Invalid executable reports on_error cleanly
  local bad_errs = {}
  local bad = M.new({
    executable = "/nonexistent/notes-mpv-binary",
    on_error = function(msg) bad_errs[#bad_errs + 1] = msg end,
  })
  bad:play(tone1, "audio")
  ok(wait_for(function() return #bad_errs > 0 and bad.state.phase == "idle" end, 2000),
    "bad executable reports error and stays idle")
  bad:close()
  ok(not bad._sock_dir or uv.fs_stat(bad._sock_dir) == nil, "bad player cleans up socket dir")
end

local ran_ok, run_err = pcall(run_tests)
cleanup_fixtures()

if not ran_ok then
  io.stderr:write("FATAL: " .. tostring(run_err) .. "\n")
  vim.cmd("cq 1")
end

if #failures > 0 then
  io.stderr:write(string.format("media_player_spec: %d/%d FAILED\n", #failures, checks))
  vim.cmd("cq 1")
end

print(string.format("notes media_player spec: %d checks OK", checks))
vim.cmd.qa()
