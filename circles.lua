-- oO ( circles ) Oo
-- v1.6.4 @jakecarter
-- llllllll.co/t/22951
-- 
-- ENC 2 & 3 move cursor
-- ENC 1: engine.cutoff
-- KEY 2 + ENC 1: root note
-- KEY 2 + ENC 2: wiggle circle (under cursor, else random)
-- KEY 2 + ENC 3: relocate ~2/3 of circles
-- 
-- KEY 3: Place circle
-- KEY 2: Remove circle at cursor
-- KEY 1: Hold removes all circles
-- 
-- Notes divided along screen x
-- Timbre divided along screen y
-- Bigger circles, longer release
--
-- Enjoy
--

engine.name = 'PolyPerc'

-- inclues
local music_util = require("musicutil")
local UI = require("ui")
local math_helpers = include("lib/math_helpers")
local libc = include("lib/libCircles")

-- state
local scale_notes
local message = nil
local active_note_age_map = {}
local scale_names = {}
local isRunning = true
local k2_down = false
local k2_down_t = 0
local k2_used_as_mod = false
local param_flash = nil -- { label, value, until_t }
local wiggle_target = nil -- sticky circle while K2 held + E2
local scatter_targets = nil -- sticky 2/3 subset while K2 held
local scatter_last_t = 0
local SCATTER_COOLDOWN = 0.35 -- seconds between scatters while K2 held
-- must hold K2 this long before E1/E2/E3 count as modifier combos
local K2_MOD_DELAY = 0.28

local function k2_mod_active()
  return k2_down and (util.time() - k2_down_t) >= K2_MOD_DELAY
end

-- enums
local outputs = { audio = 1, midi = 2, crow = 3, crow_jf = 4 }
local radius_affects = { release = 1, amp = 2 }
local midi_continue_modes = { always_play = 1, toggle= 2 }

local midi_devices
local midi_out_device
local midi_out_channel
local midi_continue_device
local midi_continue_mode

-- companion file path for circle state saved alongside a .pset
local function circles_data_path(pset_filename)
  return pset_filename:gsub("%.pset$", "") .. "-circles.data"
end

function build_midi_device_list()
  midi_devices = {}
  for i = 1,#midi.vports do
    local long_name = midi.vports[i].name
    local short_name = string.len(long_name) > 15 and util.acronym(long_name) or long_name
    table.insert(midi_devices,i..": "..short_name)
  end
end

function setupParams()  
  params:add_separator("circles_header", "CIRCLES")
  
  -- output
  params:add_group("outs", "outs", 3)
  params:add_option("circles_output", "out", { "audio", "midi", "crow", "crow + jf" }, outputs.audio)
  params:set_action("circles_output", function(value)
    if value == outputs.crow then
      crow.output[1].action = "pulse(0.1, 5, 1)"
    elseif value == outputs.crow_jf then
      crow.ii.pullup(true)
      crow.ii.jf.mode(1)
    else
      crow.ii.jf.mode(0)
      crow.ii.pullup(false)
    end
  end)    
  params:add({type = "option", id = "midi_out_device", name = "midi out device",
    options = midi_devices, default = 1,
    action = function(value)
      midi_out_device = midi.connect(value) 
    end
  })
  params:add({type = "number", id = "midi_out_channel", name = "midi out channel",
    min = 1, max = 16, default = 1,
    action = function(value)
      -- JCTODO: Turn all notes off
      midi_out_channel = value
    end
  })
  
  -- circles_output: audio
  params:add_group("audio", "audio", 2)
  params:add_option("radius_affects", "radius affects", { "release", "amp" })
  params:add_control("cutoff", "cutoff", controlspec.new(50,20000,'exp',0,1000,'hz'))
  params:set_action("cutoff", function(x)
    engine.cutoff(x)
  end)
    
  -- scale
  params:add_group("scale", "scale", 2)
  -- scale: root note
  params:add({type = "number", id = "root_note", name = "root note",
    min = 0, max = 127, default = 60,
    formatter = function(param) return music_util.note_num_to_name(param:get(), true) end,
    action = function() build_scale_notes() end
  })
  -- scale: mode
  params:add({type = "option", id = "scale_mode", name = "scale mode",
    options = scale_names, default = 5,
    action = function() build_scale_notes() end
  })
  
  -- midi continue
  params:add_group("midi_continue", "midi continue", 2)
  params:add({type = "option", id = "midi_continue_device", name = "device",
    options = midi_devices, default = 1,
    action = function(value)
      midi_continue_device = midi.connect(value)
    end
  })
  params:add_option("midi_continue_mode", "mode", { "always play", "toggle" })
  params:set_action("midi_continue_mode", function(value)
    midi_continue_mode = value
  end)
  
  -- libCircles
  params:add_option("keep_on_screen", "keep on screen", { "no", "yes" })
  params:set_action("keep_on_screen", function(value)
    if value == 1 then
      -- no
      libc.shouldBurstOnScreenEdge = false
    else
      -- yes
      libc.shouldBurstOnScreenEdge = true
    end
  end)
  params:add_option("burst_type", "burst type", { "random", "deterministic"})
  params:set_action("burst_type", function(value)
    libc.burst_type = value
  end)
  params:add({type = "number", id = "step_div", name = "step division", min = 1, max = 16, default = 4})

  -- PSET callbacks: params are saved by the system; circle layout is not.
  -- Persist circles + cursor alongside each .pset (see monome params docs).
  params.action_write = function(filename, name, number)
    local path = circles_data_path(filename)
    tab.save(libc.getState(), path)
    print("circles >> wrote state: " .. path)
  end

  params.action_read = function(filename, silent, number)
    local path = circles_data_path(filename)
    local state = tab.load(path)
    if state then
      -- silence any notes tied to the previous layout before replacing it
      for active_note, _ in pairs(active_note_age_map) do
        if midi_out_device then
          midi_out_device:send({type = 'note_off', note = active_note, ch = midi_out_channel})
        end
        active_note_age_map[active_note] = nil
      end
      libc.setState(state)
      print("circles >> read state: " .. path)
      redraw()
    else
      print("circles >> no state file: " .. path)
    end
  end

  params.action_delete = function(filename, name, number)
    local path = circles_data_path(filename)
    os.remove(path)
    print("circles >> deleted state: " .. path)
  end
  
  params:default()
end

function init()
  screen.aa(1)
  
  for i = 1, #music_util.SCALES do
    table.insert(scale_names, string.lower(music_util.SCALES[i].name))
  end

  
  libc.handleCircleBurst = handleCircleBurst
  
  build_midi_device_list()
  
  setupParams()
  midi_continue_device.event = midi_continue_device_event
  
  clock.run(step)
end

function kill_old_notes()
  for active_note, active_note_age in pairs(active_note_age_map) do
    if active_note_age >= 1 then
      midi_out_device:send({type='note_off', note=active_note, ch=midi_out_channel})
      active_note_age_map[active_note] = nil
    else
      active_note_age_map[active_note] = active_note_age + 1
    end
  end
end

function step()
  while true do
    clock.sync(1/params:get("step_div"))
    kill_old_notes()
    
    if isRunning then
      libc.updateCircles()
      redraw()
    end
  end
end

function clock.transport.start()
  isRunning = true
end

function clock.transport.stop()
  isRunning = false
end

function midi_continue_device_event(data)
  msg = midi.to_msg(data)
    
  if msg.type == "continue" then
    if midi_continue_mode == midi_continue_modes.always_play then
      isRunning = true
    elseif midi_continue_mode == midi_continue_modes.toggle then
      isRunning = not isRunning
    end
  end 
end

function noteForCircle(circle)
  local noteIndex = math.floor(math_helpers.scale(circle.x, 0, 128, 1, #scale_notes))
  local note = scale_notes[noteIndex]
  return note
end

function show_param_flash(label, value_str)
  param_flash = {
    label = label,
    value = value_str,
    until_t = util.time() + 1.0
  }
  redraw()
  clock.run(function()
    clock.sleep(1.05)
    if param_flash and util.time() >= param_flash.until_t then
      param_flash = nil
      redraw()
    end
  end)
end

function handleCircleBurst(circle)
  local note = noteForCircle(circle)

  if params:get("circles_output") == outputs.audio then
    if params:get("radius_affects") == radius_affects.release then
      engine.release(math_helpers.scale(circle.r, 1, 64, 0.03, 1))
      engine.amp(0.3)
    else
      engine.amp(math_helpers.scale(circle.r, 1, 64, 0.01, 1))
      engine.release(0.5)
    end
    
    engine.pw(math_helpers.scale(circle.y, 0, 64, 0.01, 1))
    engine.hz(note)
  elseif params:get("circles_output") == outputs.midi then
    play_note(note)
  elseif params:get("circles_output") == outputs.crow then
    crow.output[2].volts = (note - 60) / 12
    crow.output[3].volts = math_helpers.scale(circle.y, 1, 64, 0.01, 10)
    crow.output[4].volts = math_helpers.scale(circle.r, 0, 64, 0.01, 10)
    crow.output[1].execute()
  elseif params:get("circles_output") == outputs.crow_jf then
    crow.ii.jf.play_note((note - 60) / 12, math_helpers.scale(circle.r, 1, 64, 1, 10))
  end
end

function play_note(note)
  midi_out_device:send({type='note_off', note=note, ch=midi_out_channel})
  midi_out_device:send({type='note_on', note=note, ch=midi_out_channel})
  
  active_note_age_map[note] = 1
end

function build_scale_notes()
  scale_notes = music_util.generate_scale(params:get("root_note") - 1, params:get("scale_mode"), 1)
end

function redraw()
  screen.clear()
  
  if message then
    message:redraw()
  else
    -- draw cursor
    screen.pixel(libc.p.x, libc.p.y)
    screen.fill()
    
    -- draw circles
    libc.forEachCircle(function(c)
      screen.line_width(1)
      screen.circle(c.x,c.y,c.r)
      screen.close()
      screen.stroke()
    end)

    -- momentary param feedback while adjusting (e.g. root note)
    if param_flash and util.time() < param_flash.until_t then
      screen.level(15)
      screen.move(64, 10)
      screen.text_center(param_flash.label .. " " .. param_flash.value)
    end
  end
  
  screen.update()
end

function key(n,z)
  if n == 3 and z == 1 then
    if message then
      message = nil
      libc.forEachCircle(function(c)
        local note = noteForCircle(c)
        midi_out_device:send({type="note_off", note=note, ch=midi_out_channel})
        active_note_age_map[note] = nil
      end)
      libc.removeAllCircles()
    else
      libc.addCircle()
    end
  elseif n == 2 then
    if z == 1 then
      k2_down = true
      k2_down_t = util.time()
      k2_used_as_mod = false
      wiggle_target = nil
      -- new K2 hold: pick a fresh scatter subset on first E3 (after mod delay)
      scatter_targets = nil
      scatter_last_t = 0
      if message then
        message = nil
        k2_used_as_mod = true -- cancel confirm; don't remove on release
        redraw()
      end
    else
      k2_down = false
      wiggle_target = nil
      scatter_targets = nil
      scatter_last_t = 0
      if not k2_used_as_mod then
        local removedCircle = libc.removeCircleAt()
        if removedCircle then
          local note = noteForCircle(removedCircle)
          if midi_out_device then
            midi_out_device:send({type="note_off", note=note, ch=midi_out_channel})
          end
          active_note_age_map[note] = nil
        end
      end
      k2_used_as_mod = false
      redraw()
    end
  elseif n == 1 and z == 1 then
    message = UI.Message.new({"Remove all circles?.", "", "KEY2 to cancel", "KEY3 to confirm"})
  end
end

function enc(n,d)
  local mod = k2_mod_active()
  if n == 1 then
    if mod then
      params:delta("root_note", d)
      k2_used_as_mod = true
      show_param_flash("root", params:string("root_note"))
      return
    else
      params:delta("cutoff", d)
    end
  elseif n == 2 then
    if mod then
      k2_used_as_mod = true
      -- sticky target for this K2 hold: under cursor, else random
      if not libc.hasCircle(wiggle_target) then
        wiggle_target = libc.circleAt() or libc.randomCircle()
      end
      if wiggle_target then
        local steps = math.max(1, math.abs(d))
        for _ = 1, steps do
          libc.wiggleCircle(wiggle_target, 3)
        end
        local note = noteForCircle(wiggle_target)
        local name = music_util.note_num_to_name(note, true)
        show_param_flash("wiggle", name)
      else
        show_param_flash("wiggle", "—")
      end
      return
    else
      libc.updateCursor(d,0)
    end
  elseif n == 3 then
    if mod then
      k2_used_as_mod = true
      if libc.circleCount() == 0 then
        show_param_flash("scatter", "—")
        return
      end
      -- lock movable subset for this K2 hold (protected 1/3 never changes)
      if scatter_targets == nil then
        scatter_targets = libc.pickCirclesFraction(2 / 3)
      end
      local now = util.time()
      if scatter_last_t > 0 and (now - scatter_last_t) < SCATTER_COOLDOWN then
        return -- ignore encoder chatter; subset stays locked
      end
      local moved = libc.relocateCircles(scatter_targets)
      scatter_last_t = now
      if moved > 0 then
        show_param_flash("scatter", moved .. "/" .. libc.circleCount())
      else
        show_param_flash("scatter", "—")
      end
      return
    else
      libc.updateCursor(0,d)
    end
  end
  redraw()
end
