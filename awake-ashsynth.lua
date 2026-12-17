-- awake-ashsynth: time changes + Ash engine
-- based on awake-passersby / awake @tehn
--
-- top loop plays notes
-- transposed by bottom loop
--
-- (grid optional)
--
-- E1 changes modes:
-- STEP/LOOP/SOUND/OPTION
--
-- K1 held is alt *
--
-- STEP
-- E2/E3 move/change
-- K2 toggle *clear
-- K3 morph *rand
-- K1 + grid: toggle TIE (legato into next step; dim step column + dark note = tied)
--
-- LOOP
-- E2/E3 loop length
-- K2 reset position
-- K3 jump position
--
-- SOUND
-- K2/K3 selects
-- E2/E3 changes
--
-- OPTION
-- *toggle
-- E2/E3 changes

-- Awake TouchOSC Live 1.1 | update LEDs only on pattern or position changes
engine.name = "Ash"
local Ash = include "lib/ash_engine"

local MusicUtil = require "musicutil"

local options = {}
options.OUTPUT = {"audio", "midi", "audio + midi", "crow out 1+2", "crow ii JF", "crow ii JF + cv"}
options.STEP_LENGTH_NAMES = {"1 bar", "1/2", "1/3", "1/4", "1/6", "1/8", "1/12", "1/16", "1/24", "1/32", "1/48", "1/64"}
options.STEP_LENGTH_DIVIDERS = {1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64}

local use_toga_grid = util.file_exists(_path.code.."toga")
local grid = use_toga_grid and include "toga/lib/togagrid" or grid
local arc = use_toga_grid and include "toga/lib/togaarc" or arc

local g = grid.connect()
local grid_dirty = true

-- Group parameter actions from a single preset or edit into one grid frame.
-- The screen timer also catches edits from PARAMS and crow while stopped.
local function flush_grid()
  if grid_dirty then gridredraw() end
end

local function grid_refresh(force)
  if not g or not g.refresh then return end
  pcall(function()
    if force and use_toga_grid then
      g:refresh(true)
    else
      g:refresh()
    end
  end)
end

local function grid_clear()
  if not g then return end
  pcall(function()
    g:all(0)
    grid_refresh(true)
    g.key = nil
  end)
end

local alt = false

local mode = 1
local mode_names = {"STEP","LOOP","SOUND","OPTION"}

local one = {
  pos = 0,
  length = 8,
  start = 1,
  data = {1,0,3,5,6,7,8,7,0,0,0,0,0,0,0,0},
  tie = {0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
}

local two = {
  pos = 0,
  length = 7,
  start = 1,
  data = {5,7,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
  tie = {0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
}

function add_pattern_params()
  params:add_separator()

  params:add{type = "number", id = "one_length", name = "<one> length]", min=1, max=16,
    default = one.length,
    action=function(x) one.length = x end }

  params:add{type = "number", id = "one_start", name = "<one> start]", min=1, max=16,
    default=one.start,
    action=function(x) one.start = x end }

  for i=1,16 do
    params:add{type = "number", id= ("one_data_"..i), name = ("<one> data "..i), min=0, max=8,
      default = one.data[i],
      action=function(x)one.data[i] = x; grid_dirty = true end }
    params:add{type = "number", id= ("one_tie_"..i), name = ("<one> tie "..i), min=0, max=1,
      default = one.tie[i],
      action=function(x) one.tie[i] = x; grid_dirty = true end }
  end

  params:add_separator()

  params:add{type = "number", id = "two_length", name = "<two> length]",  min=1, max=16,
    default = two.length,
    action=function(x)two.length = x end}

  params:add{type = "number", id = "two_start", name = "<two> start]",  min=1, max=16,
    default = two.start,
    action=function(x)two.start = x end }

  for i=1,16 do
    params:add{type = "number", id= "two_data_"..i, name = "<two> data "..i,  min=0, max=8,
      default = two.data[i],
      action=function(x) two.data[i] = x; grid_dirty = true end }
    params:add{type = "number", id= "two_tie_"..i, name = "<two> tie "..i, min=0, max=1,
      default = two.tie[i],
      action=function(x) two.tie[i] = x; grid_dirty = true end }
  end

  params:add_separator()
end

local set_loop_data = function(which, step, val)
  params:set(which.."_data_"..step, val)
end

local function set_loop_tie(which, step, val)
  params:set(which.."_tie_"..step, val)
end

local function toggle_loop_tie(which, step)
  set_loop_tie(which, step, 1 - params:get(which.."_tie_"..step))
end

-- A tie belongs to the note that is leaving this step.
local function ties_forward()
  if one.data[one.pos % one.length + 1] <= 0 then return false end
  return one.tie[one.pos] == 1 or
    (two.data[two.pos] > 0 and two.tie[two.pos] == 1)
end

local function grid_pitch_row(data)
  return 9 - data
end



local midi_out_device
local midi_out_channel

local scale_names = {}
local notes = {}
local midi_note, midi_port, midi_channel_held
local engine_held, tie_open = false, false

local edit_ch = 1
local edit_pos = 1

snd_sel = 1
local snd_names = {"cutoff", "reso", "drive", "reverb", "delay", "fdbk"}
local snd_params = {"lp_cutoff", "lp_resonance", "drive", "reverb_mix", "delay_mix", "delay_feedback"}
local NUM_SND_PARAMS = #snd_params

-- ashsynth grid default (0.85); MIDI uses vel/127
local NOTE_VEL = 0.85

-- MIDI CC map (same as ashsynth)
local builtin_cc = {
  [1] = "lp_env_amount", [7] = "drive", [71] = "lp_resonance", [74] = "lp_cutoff",
}

local assign_cc_options = {
  "none",
  "osc1_level", "osc2_level", "osc1_pitch", "osc2_pitch", "osc1_octave", "osc2_octave",
  "noise_level", "fm_amount", "glide", "lp_cutoff", "lp_resonance", "lp_env_amount",
  "filter_attack", "filter_decay", "amp_attack", "amp_decay",
  "lfo_rate", "lfo_master", "lfo_osc_amount", "lfo_filter_amount", "lfo_amp_amount",
  "lfo_filter_env_attack_amount", "lfo_filter_env_decay_amount", "lfo_filter_env_sustain_amount", "lfo_filter_env_release_amount",
  "lfo_pw_amount", "lfo_detune1_amount", "lfo_detune2_amount", "lfo_noise_amount", "lfo_fm_amount", "lfo_glide_amount",
  "lfo_delay_amount", "lfo_reverb_amount", "lfo_drive_amount",
  "lfo2_rate", "lfo2_master", "lfo2_osc_amount", "lfo2_filter_amount", "lfo2_amp_amount",
  "lfo2_filter_env_attack_amount", "lfo2_filter_env_decay_amount", "lfo2_filter_env_sustain_amount", "lfo2_filter_env_release_amount",
  "lfo2_pw_amount", "lfo2_detune1_amount", "lfo2_detune2_amount", "lfo2_noise_amount", "lfo2_fm_amount", "lfo2_glide_amount",
  "lfo2_delay_amount", "lfo2_reverb_amount", "lfo2_drive_amount",
  "delay_mix", "delay_feedback", "reverb_mix", "drive",
}

local function cc_to_param(cc)
  if builtin_cc[cc] then return builtin_cc[cc] end
  for i = 1, 4 do
    if params:get("cc_num_" .. i) == cc then
      local n = assign_cc_options[params:get("cc_assign_" .. i)]
      if n ~= "none" then return n end
    end
  end
end

local function set_cc_value(id, val)
  if not params.lookup[id] then return end
  local p = params:lookup_param(id)
  if p.controlspec then
    -- Use the synth's own control curve, including exponential cutoffs.
    params:set_raw(id, val)
  elseif p.options then
    params:set(id, 1 + math.floor(val * (#p.options-1) + 0.5))
  else
    local range, hi = params:get_range(id)
    local lo = range
    if type(range) == "table" then lo, hi = range[1], range[2] end
    if lo and hi then params:set(id, util.linlin(0, 1, lo, hi, val)) end
  end
end

local BeatClock = include 'lib/beatclock-crow'
local clk = BeatClock.new()
local clk_midi = midi.connect()
local last_delay
local last_step_time
local last_pc, last_pc_time
local preset_loading = false
local measured_bpm, window_start, tick_count, warmup
local function reset_tempo()
  measured_bpm, window_start, tick_count, warmup = nil, nil, 0, 6
  last_step_time = nil
end
reset_tempo()

-- Only the selected MIDI input drives step timing. Estimate its tempo over
-- a quarter note; ignore the first six intervals after Start/Continue.
local function sample_tick()
  if warmup > 0 then warmup = warmup - 1; return end
  if not window_start then window_start = util.time(); return end
  tick_count = tick_count + 1
  if tick_count < 24 then return end
  local now = util.time()
  local dt = now - window_start
  window_start, tick_count = now, 0
  if dt >= 0.125 and dt <= 3 then
    local bpm = 60 / dt
    if not measured_bpm or math.abs(bpm-measured_bpm) > 0.5 then
      measured_bpm = math.floor(bpm*10+0.5)/10
    end
  end
end

local function current_bpm()
  if clk.externalmidi then
    if measured_bpm then return measured_bpm end
    if clock.get_tempo and params:get("clock_source") == 2 then
      local bpm = clock.get_tempo()
      if bpm and bpm >= 20 and bpm <= 480 then return bpm end
    end
  end
  return math.max(1, clk.bpm)
end

local PRESET_DIR = "awake-ashsynth"
local PRESET_PREFIX = "awake-ashsynth-"

local stop, load_preset_file
local function clk_midi_event(data)
  local status = data[1]
  if not status then return end
  if status >= 0xF8 then
    if not clk.externalmidi then return end
    if status == 0xFA or status == 0xFB then
      stop()
      reset_tempo()
      if status == 0xFA then
        one.pos, two.pos = 0, 0
        grid_dirty = true
      end
    elseif status == 0xF8 then
      sample_tick()
    end
    local device = clk_midi.device
    clk:process_midi(data, device and device.id)
    return
  end
  if status >= 0xC0 and status <= 0xCF then
    local ch, pc = params:get("pc_channel"), data[2]
    if not pc or pc > 15 or (ch ~= 1 and ch ~= status - 0xC0 + 2) then return end
    local now = util.time()
    if pc == last_pc and now - last_pc_time < 0.25 then return end
    if load_preset_file(pc+1) then last_pc, last_pc_time = pc, now end
  elseif status >= 0xB0 and status <= 0xBF then
    local msg = midi.to_msg(data)
    local ch = params:get("midi_channel")
    if ch == 1 or msg.ch == ch-1 then
      local pid = cc_to_param(msg.cc)
      if pid then set_cc_value(pid, msg.val / 127) end
    end
  end
end

local SCREEN_FRAMERATE = 15
local screen_refresh_metro
local notes_off_metro = metro.init()
local engine_on_metro = metro.init()
local pending_freq, gate_due, off_due
-- EnvGen.kr(ADSR) retriggers only if gate stays 0 for ≥1 control block (~1.3ms).
-- The one-shot gate timer is independent of transport.
local GATE_RETRIG_SEC = 0.003

local function cancel_pending_note_on()
  pending_freq, gate_due = nil, nil
  engine_on_metro:stop()
end

local function step_duration()
  return 60 / current_bpm() / clk.steps_per_beat
end

local function cancel_note_off()
  notes_off_metro:stop()
  off_due = nil
end

local function schedule_note_off(hold)
  local length = params:get("note_length")
  if hold or length >= 4 then return end
  local seconds = math.max(step_duration() * length / 4, GATE_RETRIG_SEC + 0.002)
  off_due = util.time() + seconds
  notes_off_metro:start(seconds, 1)
end

function build_scale()
  notes = MusicUtil.generate_scale_of_length(params:get("root_note"), params:get("scale_mode"), 16)
  local num_to_add = 16 - #notes
  for i = 1, num_to_add do
    table.insert(notes, notes[16 - num_to_add])
  end
end

local function midi_release()
  if midi_note then
    midi_port:note_off(midi_note, nil, midi_channel_held)
    midi_note, midi_port, midi_channel_held = nil, nil, nil
  end
end

local function all_notes_off()
  cancel_pending_note_on()
  cancel_note_off()
  if engine_held and engine and engine.noteOff then engine.noteOff(1) end
  engine_held, tie_open = false, false
  midi_release()
end

local function midi_play(note)
  if midi_note == note and midi_out_device == midi_port and midi_out_channel == midi_channel_held then return end
  midi_out_device:note_on(note, 96, midi_out_channel)
  -- For a legato pitch change release the previous key after the new one.
  midi_release()
  midi_note, midi_port, midi_channel_held = note, midi_out_device, midi_out_channel
end

local function apply_glide_for_step(legato)
  if not engine or not engine.glideOn then return end
  if params:get("glide") <= 0 then
    engine.glideOn(0)
    return
  end
  local on = 0
  if params:get("glide_mode") == 1 then
    on = 1
  elseif params:get("glide_mode") == 2 and legato then
    on = 1
  end
  engine.glideOn(on)
end

local function engine_note_on(freq, legato)
  apply_glide_for_step(legato)
  if not engine or not engine.noteOn then return end
  cancel_pending_note_on()
  if legato then
    engine.noteOn(1, freq, NOTE_VEL)
    engine_held = true
    return
  end
  -- same-tick noteOff+noteOn collapses to gate=1; delay so each step gets a new envelope
  pending_freq, gate_due = freq, util.time()+GATE_RETRIG_SEC
  engine_on_metro:start(GATE_RETRIG_SEC, 1)
end

local function apply_delay_from_bpm()
  if not engine or not engine.delayTime or params:get("delay_sync") ~= 2 then return end
  local beats = Ash.delay_division_beats(params:get("delay_division"))
  local seconds = util.clamp(60 * beats / math.max(20, current_bpm()), 0.01, 2)
  if seconds ~= last_delay then
    engine.delayTime(seconds)
    last_delay = seconds
  end
end

local function morph(loop, which)
  for i=1,loop.length do
    if loop.data[i] > 0 then
      set_loop_data(which, i, util.clamp(loop.data[i]+math.floor(math.random()*3)-1,1,8))
    end
  end
end

local function random()
  for i=1,one.length do
    set_loop_data("one", i, math.floor(math.random()*9))
    set_loop_tie("one", i, 0)
  end
  for i=1,two.length do
    set_loop_data("two", i, math.floor(math.random()*9))
    set_loop_tie("two", i, 0)
  end
end

local function advance_loop_pos()
  one.pos = one.pos + 1
  if one.pos > one.length then one.pos = 1 end
  two.pos = two.pos + 1
  if two.pos > two.length then two.pos = 1 end
end

local function step()
  advance_loop_pos()
  grid_dirty = true
  -- Under an actual backlog advance the pattern without machine-gunning
  -- attacks. The first short interval after a normal Live start is allowed.
  if clk.externalmidi then
    local now = util.time()
    local gap = last_step_time and now-last_step_time
    last_step_time = now
    if gap and measured_bpm and params:get("burst_guard") == 2
        and gap >= 0 and gap < step_duration()*0.35 then
      tie_open = false
      return
    end
  end

  local play = one.data[one.pos] > 0 and math.random(100) <= params:get("probability")
  local legato = play and tie_open and (engine_held or midi_note ~= nil)
  if not legato then all_notes_off() else cancel_note_off() end
  if play then
    local note = notes[one.data[one.pos]+two.data[two.pos]]
    local output = params:get("output")
    if output == 1 or output == 3 then
      engine_note_on(MusicUtil.note_num_to_freq(note), legato and engine_held)
    end
    if output == 2 or output == 3 then midi_play(note) end
    if output == 4 or output == 6 then
      crow.output[1].volts = (note-60)/12
      crow.output[2]()
    end
    if output == 5 or output == 6 then crow.ii.jf.play_note((note-60)/12,5) end
    if output <= 3 then
      tie_open = ties_forward()
      schedule_note_off(tie_open)
    end
  end
  if params:get("crow_clock_out") == 2 then crow.output[4]() end
  -- Keep OSC behind the pending 3 ms envelope retrigger.
  if not gate_due then flush_grid() end
end

stop = function()
  all_notes_off()
  last_step_time = nil
  if engine and engine.noteOffAll then engine.noteOffAll() end
end

local function crow_init()

  local crow_tap = 0
  local crow_deltatap = 1

  crow.input[1].mode("change", 1, 0.05, "rising")
  crow.input[1].change = function(s)
    if params:get("crow_clock_input") ~= 2 then
      morph(one, "one")
      morph(two, "two")
    else
      step()
      local crow_tap1 = util.time()
      crow_deltatap = crow_tap1 - crow_tap
      crow_tap = crow_tap1
      local crow_tap_tempo = (60/crow_deltatap)/4
      params:set("bpm",math.floor(crow_tap_tempo+0.5))
    end
  end
  crow.input[2].mode("change", 1, 0.05, "rising")
  crow.input[2].change = function()
    if params:get("crow_clock_input") ~= 3 then
      random()
    else
      step()
    end
  end

  if params:get("output") == 4 then
    crow.output[2].action = "{to(5,0),to(0,0.25)}"
  end

end

norns.crow.add = function()
  norns.crow.init()
  crow_init()
end

load_preset_file = function(num)
  local path = _path.data .. PRESET_DIR .. "/" .. PRESET_PREFIX .. string.format("%02d", num) .. ".pset"
  if not util.file_exists(path) then return false end
  all_notes_off()
  last_delay = nil
  preset_loading = true
  local ok, err = pcall(function()
    -- Older presets predate ties. Clear only missing tie values.
    for i=1,16 do
      params:set("one_tie_"..i, 0, true)
      params:set("two_tie_"..i, 0, true)
    end
    params:read(path, true)
    params:bang()
    build_scale()
    apply_delay_from_bpm()
  end)
  preset_loading = false
  if not ok then print("Ash preset error", err); return false end
  gridredraw()
  return true
end

function load_preset(num)
  return load_preset_file(num)
end

local function update_delay_actions()
  params:set_action("delay_time", function(v)
    if params:get("delay_sync") == 1 then engine.delayTime(v) end
  end)
  params:set_action("delay_division", function()
    if params:get("delay_sync") == 1 then Ash.apply_delay_time() else apply_delay_from_bpm() end
  end)
  params:set_action("delay_sync", function()
    last_delay = nil
    if params:get("delay_sync") == 1 then Ash.apply_delay_time() else apply_delay_from_bpm() end
  end)
end

function init()
  for i = 1, #MusicUtil.SCALES do
    table.insert(scale_names, string.lower(MusicUtil.SCALES[i].name))
  end

  midi_out_device = midi.connect(1)

  clk.on_step = step
  clk.on_stop = stop
  clk.on_select_internal = function()
    all_notes_off()
    reset_tempo()
    clk:start()
    params:set("crow_clock_input",1)
  end
  clk.on_select_midi = function()
    all_notes_off()
    reset_tempo()
    one.pos, two.pos = 0, 0
    grid_dirty = true
    params:set("crow_clock_input",1)
  end
  clk.on_select_crow = function()
    all_notes_off()
    reset_tempo()
    params:set("crow_clock_input",2)
  end
  clk:add_clock_params()
  params:set_action("clock", function(v)
    if preset_loading and ((v == 2 and clk.externalmidi) or (v == 3 and clk.externalcrow)
        or (v == 1 and not clk.externalmidi and not clk.externalcrow)) then return end
    clk:clock_source_change(v)
  end)
  params:set("bpm", 91)
  params:set_action("bpm", function(v)
    clk:bpm_change(v)
    apply_delay_from_bpm()
  end)

  params:add{type = "trigger", id = "clear_crow", name = "reset/clear crow [K3]", action = function()
    norns.crow.init()
  end}

  -- A stopped metro may still have an old callback in the event queue.
  notes_off_metro.event = function()
    if off_due and util.time()+0.0001 >= off_due then all_notes_off() end
  end
  engine_on_metro.event = function()
    if not gate_due or util.time()+0.0001 < gate_due then return end
    local f = pending_freq
    pending_freq, gate_due = nil, nil
    if off_due and util.time() >= off_due then all_notes_off(); return end
    if f and engine and engine.noteOn then
      engine.noteOn(1, f, NOTE_VEL)
      engine_held = true
    end
    flush_grid()
  end

  params:add{type = "option", id = "output", name = "output",
    options = options.OUTPUT,
    action = function(value)
      all_notes_off()
      if value == 4 then crow.output[2].action = "{to(5,0),to(0,0.25)}"
      elseif value == 5 or value == 6 then
        crow.ii.pullup(true)
        crow.ii.jf.mode(1)
      end
    end}
  params:add{type = "trigger", id = "reset_jf_ii", name = "reset JF [K3]", action = function()
    crow.ii.jf.mode(0)
    end}
  params:add{type = "number", id = "midi_out_device", name = "midi out device",
    min = 1, max = 4, default = 1,
    action = function(value)
      midi_release()
      midi_out_device = midi.connect(value)
    end}
  params:add{type = "number", id = "midi_out_channel", name = "midi out channel",
    min = 1, max = 16, default = 1,
    action = function(value)
      all_notes_off()
      midi_out_channel = value
    end}
  params:add{type = "number", id = "midi_device", name = "midi in device",
    min = 1, max = 4, default = 1,
    action = function(value)
      clk_midi.event = nil
      clk_midi = midi.connect(value)
      clk_midi.event = clk_midi_event
    end}
  local midi_channels = {"All"}
  for i = 1, 16 do table.insert(midi_channels, i) end
  params:add{type = "option", id = "midi_channel", name = "midi in channel",
    options = midi_channels, default = 1}
  params:add{type = "option", id = "pc_channel", name = "preset PC channel",
    options = midi_channels, default = 6}
  params:add{type = "option", id = "burst_guard", name = "MIDI burst guard",
    options = {"off","on"}, default = 2}
  params:add_separator("midi cc assign")
  for i = 1, 4 do
    params:add{type = "number", id = "cc_num_" .. i, name = "CC #" .. i, min = 0, max = 127, default = 10 + i}
    params:add{type = "option", id = "cc_assign_" .. i, name = "CC " .. i .. " dest",
      options = assign_cc_options, default = 1}
  end
  params:add_separator()

  params:add{type = "option", id = "step_length", name = "step length", options = options.STEP_LENGTH_NAMES, default = 8,
    action = function(value)
      clk.ticks_per_step = 96 / options.STEP_LENGTH_DIVIDERS[value]
      clk.steps_per_beat = options.STEP_LENGTH_DIVIDERS[value] / 4
      clk:bpm_change(clk.bpm)
      apply_delay_from_bpm()
    end}
  params:add{type = "option", id = "note_length", name = "note length",
    options = {"25%", "50%", "75%", "100%"},
    default = 4}

  params:add{type = "option", id = "scale_mode", name = "scale mode",
    options = scale_names, default = 5,
    action = function() build_scale() end}
  params:add{type = "number", id = "root_note", name = "root note",
    min = 0, max = 127, default = 60, formatter = function(param) return MusicUtil.note_num_to_name(param:get(), true) end,
    action = function() build_scale() end}
  params:add{type = "number", id = "probability", name = "probability",
    min = 0, max = 100, default = 100,}
  params:add_separator()

  Ash.add_params()
  update_delay_actions()

  crow_init()

  -- Allow a script loaded mid-song to follow an already running F8 stream.
  clk.playing = true

  -- ashsynth: engine direct out only (no awake halfsecond softcut loop)
  audio.level_eng_cut(0)
  audio.level_adc_cut(0)
  audio.level_adc(0)
  softcut.enable(1, 0)

  add_pattern_params()
  params:default()
  build_scale()
  clk_midi.event = clk_midi_event

  screen_refresh_metro = metro.init()
  screen_refresh_metro.time = 1 / SCREEN_FRAMERATE
  screen_refresh_metro.event = function()
    apply_delay_from_bpm()
    redraw()
    if not gate_due then flush_grid() end
  end
  screen_refresh_metro:start()

  clock.run(function()
    for _ = 1, 50 do
      if engine and engine.osc1Wave then break end
      clock.sleep(0.1)
    end
    Ash.push_engine_state()
    last_delay = nil
    apply_delay_from_bpm()
  end)

  gridredraw()
  redraw()
end



function g.key(x, y, z)
  local grid_h = g.rows
  if z > 0 then
    if alt then
      if (grid_h == 8 and edit_ch == 1) or (grid_h == 16 and y <= 8) then
        if one.data[x] > 0 then toggle_loop_tie("one", x) end
      end
      if (grid_h == 8 and edit_ch == 2) or (grid_h == 16 and y > 8) then
        if two.data[x] > 0 then toggle_loop_tie("two", x) end
      end
    elseif (grid_h == 8 and edit_ch == 1) or (grid_h == 16 and y <= 8) then
      if one.data[x] == 9-y then
        set_loop_data("one", x, 0)
        set_loop_tie("one", x, 0)
      else
        set_loop_data("one", x, 9-y)
      end
    elseif (grid_h == 8 and edit_ch == 2) or (grid_h == 16 and y > 8) then
      if grid_h == 16 then y = y - 8 end
      if two.data[x] == 9-y then
        set_loop_data("two", x, 0)
        set_loop_tie("two", x, 0)
      else
        set_loop_data("two", x, 9-y)
      end
    end
    gridredraw()
    redraw()
  end
end

local function grid_draw_channel(loop, y_offset)
  for x = 1, 16 do
    if loop.data[x] > 0 and loop.tie[x] == 1 then
      local y = grid_pitch_row(loop.data[x]) + y_offset
      for row = 1, 8 do
        local grid_y = row + y_offset
        g:led(x, grid_y, grid_y == y and 0 or 2)
      end
    end
  end
  for x = 1, 16 do
    if loop.data[x] > 0 and loop.tie[x] ~= 1 then
      g:led(x, grid_pitch_row(loop.data[x]) + y_offset, 5)
    end
  end
  if loop.pos > 0 and loop.data[loop.pos] > 0 then
    g:led(loop.pos, grid_pitch_row(loop.data[loop.pos]) + y_offset, 15)
  elseif loop.pos > 0 then
    g:led(loop.pos, 1 + y_offset, 3)
  end
end

function gridredraw(force)
  grid_dirty = false
  if not g or not g.rows then return end
  local grid_h = g.rows
  g:all(0)
  if edit_ch == 1 or grid_h == 16 then
    grid_draw_channel(one, 0)
  end
  if edit_ch == 2 or grid_h == 16 then
    grid_draw_channel(two, grid_h == 16 and 8 or 0)
  end
  grid_refresh(force == true)
end

-- Optional full re-sync after reconnecting a tablet at the same IP.
function awake_grid_resync()
  gridredraw(true)
end

ash_grid_resync = awake_grid_resync

function enc(n, delta)
  if n==1 then
    mode = util.clamp(mode+delta,1,4)
  elseif mode == 1 then --step
    if n==2 then
      if alt then
        params:delta("probability", delta)
      else
        local p = (edit_ch == 1) and one.length or two.length
        edit_pos = util.clamp(edit_pos+delta,1,p)
      end
    elseif n==3 then
      if edit_ch == 1 then
        params:delta("one_data_"..edit_pos, delta)
      else
        params:delta("two_data_"..edit_pos, delta)
      end
    end
  elseif mode == 2 then --loop
    if n==2 then
      params:delta("one_length", delta)
    elseif n==3 then
      params:delta("two_length", delta)
    end
  elseif mode == 3 then --sound
    if n==2 then
      params:delta(snd_params[snd_sel], delta)
    elseif n==3 then
      params:delta(snd_params[snd_sel+1], delta)
    end
  elseif mode == 4 then --option
    if n==2 then
      if alt==false then
        params:delta("bpm", delta)
      else
        params:delta("step_length",delta)
      end
    elseif n==3 then
      if alt==false then
        params:delta("root_note", delta)
      else
        params:delta("scale_mode", delta)
      end
    end
  end
  flush_grid()
  redraw()
end

function key(n,z)
  if n==1 then
    alt = z==1

  elseif mode == 1 then --step
    if n==2 and z==1 then
      if not alt==true then
        grid_dirty = true
        if edit_ch == 1 then
          edit_ch = 2
          if edit_pos > two.length then edit_pos = two.length end
        else
          edit_ch = 1
          if edit_pos > one.length then edit_pos = one.length end
        end
      else
        for i=1,one.length do
          params:set("one_data_"..i, 0)
          params:set("one_tie_"..i, 0)
        end
        for i=1,two.length do
          params:set("two_data_"..i, 0)
          params:set("two_tie_"..i, 0)
        end

      end
    elseif n==3 and z==1 then
      if not alt==true then
        if edit_ch == 1 then morph(one, "one") else morph(two, "two") end
      else
        random()
      end
    end
  elseif mode == 2 then --loop
    if n==2 and z==1 then
      all_notes_off()
      one.pos = 0
      two.pos = 0
      grid_dirty = true
      if alt==true then clk:reset() end
    elseif n==3 and z==1 then
      one.pos = math.floor(math.random()*one.length)
      two.pos = math.floor(math.random()*two.length)
      grid_dirty = true
    end
  elseif mode == 3 then --sound
    if n==2 and z==1 then
      snd_sel = util.clamp(snd_sel - 2,1,NUM_SND_PARAMS-1)
    elseif n==3 and z==1 then
      snd_sel = util.clamp(snd_sel + 2,1,NUM_SND_PARAMS-1)
    end
  elseif mode == 4 then --option
    if n==2 then
    elseif n==3 then
    end
  end

  flush_grid()
  redraw()
end

function redraw()
  screen.clear()
  screen.line_width(1)
  screen.aa(0)
  if mode==1 then
    screen.move(26 + edit_pos*6, edit_ch==1 and 33 or 63)
    screen.line_rel(4,0)
    screen.level(15)
    if alt then
      screen.move(0, 22)
      screen.level(1)
      screen.text("tie")
      screen.move(0, 30)
      screen.level(1)
      screen.text("prob")
      screen.move(0, 45)
      screen.level(15)
      screen.text(params:get("probability"))
    end
    screen.stroke()
  end
  screen.move(32,30)
  screen.line_rel(one.length*6-2,0)
  screen.move(32,60)
  screen.line_rel(two.length*6-2,0)
  screen.level(mode==2 and 6 or 1)
  screen.stroke()

  local function screen_draw_track(loop, baseline_y, length, ch)
    local top_y = baseline_y - 24
    for i=1,length do
      if loop.data[i] > 0 and loop.tie[i] == 1 then
        local col_x = 28 + i*6
        local note_y = baseline_y - loop.data[i]*3
        screen.line_width(2)
        screen.level(i == loop.pos and 6 or 2)
        if note_y - 2 >= top_y then
          screen.move(col_x, top_y)
          screen.line_rel(0, note_y - top_y - 2)
          screen.stroke()
        end
        if note_y + 2 <= baseline_y then
          screen.move(col_x, note_y + 2)
          screen.line_rel(0, baseline_y - note_y - 2)
          screen.stroke()
        end
        screen.line_width(1)
      end
    end
    for i=1,length do
      if loop.data[i] > 0 and (loop.tie[i] ~= 1 or i == loop.pos) then
        local y = baseline_y - loop.data[i]*3
        screen.move(26 + i*6, y)
        screen.line_rel(4,0)
        if loop.tie[i] == 1 then
          screen.level(15)
        else
          screen.level(i == loop.pos and 15 or ((edit_ch == ch and loop.data[i] > 0) and 4 or (mode==2 and 6 or 1)))
        end
        screen.stroke()
      end
    end
  end

  screen_draw_track(one, 30, one.length, 1)
  screen_draw_track(two, 60, two.length, 2)

  screen.level(4)
  screen.move(0,10)
  screen.text(mode_names[mode])

  if mode==3 then
    screen.level(1)
    screen.move(0,30)
    screen.text(snd_names[snd_sel])
    screen.level(15)
    screen.move(0,40)
    screen.text(params:string(snd_params[snd_sel]))
    screen.level(1)
    screen.move(0,50)
    screen.text(snd_names[snd_sel+1])
    screen.level(15)
    screen.move(0,60)
    screen.text(params:string(snd_params[snd_sel+1]))
  elseif mode==4 then
    screen.level(1)
    screen.move(0,30)
    screen.text(alt==false and "bpm" or "div")
    screen.level(15)
    screen.move(0,40)
    screen.text(alt==false and math.floor(current_bpm()+0.5) or params:string("step_length"))
    screen.level(1)
    screen.move(0,50)
    screen.text(alt==false and "root" or "scale")
    screen.level(15)
    screen.move(0,60)
    screen.text(alt==false and params:string("root_note") or params:string("scale_mode"))
  end

  screen.update()
  screen.ping()
end

function cleanup()
  if clk_midi then clk_midi.event = nil end
  clk:stop()
  if screen_refresh_metro then
    screen_refresh_metro:stop()
    screen_refresh_metro = nil
  end
  grid_clear()
  if engine and engine.noteKillAll then engine.noteKillAll() end
end
