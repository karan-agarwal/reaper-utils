local helpers = {}

local SEARCH_RADIUS_SECONDS = 0.5
local ANALYSIS_WINDOW_SECONDS = 0.04
local SAMPLE_RATE = 8000
local CANDIDATE_HOP_SECONDS = 0.01
local POSITION_EPSILON = 0.0001
local MIN_INTERVAL_SECONDS = 0.1
local MAX_INTERVAL_SECONDS = 86400
local MAX_SPLIT_POINTS = 10000

local function show_error(message)
  reaper.ShowMessageBox(message, "outlaw: Add track splits", 0)
end

local function get_selected_target_track()
  if reaper.CountSelectedTracks(0) ~= 1 then
    return nil, "Select exactly one target track before running this action."
  end

  local track = reaper.GetSelectedTrack(0, 0)
  if reaper.CountTrackMediaItems(track) == 0 then
    return nil, "The selected target track contains no media items."
  end

  return track
end

local function track_has_audio_items(track)
  for index = 0, reaper.CountTrackMediaItems(track) - 1 do
    local item = reaper.GetTrackMediaItem(track, index)
    local take = reaper.GetActiveTake(item)
    if take and not reaper.TakeIsMIDI(take) then
      return true
    end
  end

  return false
end

local function track_label(track)
  local _, name = reaper.GetTrackName(track, "")
  local number = math.floor(reaper.GetMediaTrackInfo_Value(track, "IP_TRACKNUMBER"))
  return string.format("%d: %s", number, name ~= "" and name or "(unnamed)")
end

local function choose_reference_track(target_track)
  local lines = {}
  for index = 0, reaper.CountTracks(0) - 1 do
    local track = reaper.GetTrack(0, index)
    table.insert(lines, track_label(track))
  end

  reaper.ShowMessageBox(
    "Choose the reference audio track by its number.\n\n" .. table.concat(lines, "\n"),
    "outlaw: Reference track",
    0
  )

  local accepted, input = reaper.GetUserInputs(
    "outlaw: Reference track",
    1,
    "Reference track number:",
    ""
  )
  if not accepted then
    return nil
  end

  local number = tonumber(input)
  if not number or number % 1 ~= 0 or number < 1 or number > reaper.CountTracks(0) then
    return nil, "Enter a valid reference track number."
  end

  local reference_track = reaper.GetTrack(0, number - 1)
  if reference_track == target_track then
    return nil, "The reference track must be different from the selected target track."
  end

  if reaper.CountTrackMediaItems(reference_track) == 0 or not track_has_audio_items(reference_track) then
    return nil, "The selected reference track must contain at least one audio media item."
  end

  return reference_track
end

local function get_item_bounds(track)
  local items = {}
  local earliest
  local latest

  for index = 0, reaper.CountTrackMediaItems(track) - 1 do
    local item = reaper.GetTrackMediaItem(track, index)
    local start_time = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
    local end_time = start_time + reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
    items[#items + 1] = {
      item = item,
      start_time = start_time,
      end_time = end_time,
    }

    earliest = earliest and math.min(earliest, start_time) or start_time
    latest = latest and math.max(latest, end_time) or end_time
  end

  return items, earliest, latest
end

local function get_project_item_bounds()
  local items = {}
  local latest

  for track_index = 0, reaper.CountTracks(0) - 1 do
    local track = reaper.GetTrack(0, track_index)
    local track_items = get_item_bounds(track)
    for _, item_info in ipairs(track_items) do
      items[#items + 1] = item_info
      latest = latest and math.max(latest, item_info.end_time) or item_info.end_time
    end
  end

  return items, latest
end

local function choose_all_tracks_mode()
  local accepted, input = reaper.GetUserInputs(
    "outlaw: Split scope",
    1,
    "Apply to all tracks? 0=selected only / 1=all:",
    "0"
  )
  if not accepted then
    return nil
  end

  input = input:match("^%s*(.-)%s*$")
  if input == "" or input == "0" then
    return false
  end
  if input == "1" then
    return true
  end

  return nil, "Enter 0 to split the selected track only, or 1 to split all tracks."
end

local function choose_intervals()
  local accepted, input = reaper.GetUserInputs(
    "outlaw: Split intervals",
    1,
    "Repeating intervals in seconds:",
    "4,2"
  )
  if not accepted then
    return nil
  end

  local intervals = {}
  local start_index = 1
  while true do
    local comma = input:find(",", start_index, true)
    local token = input:sub(start_index, comma and comma - 1 or #input)
    token = token:match("^%s*(.-)%s*$")
    local interval = tonumber(token)
    if not interval or interval ~= interval or interval == math.huge
      or interval < MIN_INTERVAL_SECONDS or interval > MAX_INTERVAL_SECONDS then
      return nil, string.format(
        "Each interval must be between %.1f and %d seconds.",
        MIN_INTERVAL_SECONDS,
        MAX_INTERVAL_SECONDS
      )
    end
    intervals[#intervals + 1] = interval

    if not comma then
      break
    end
    start_index = comma + 1
  end

  return intervals
end

local function get_nominal_split_positions(start_time, end_time, intervals)
  local positions = {}
  local cursor = start_time
  local interval_index = 1

  while true do
    local next_position = cursor + intervals[interval_index]
    if next_position <= cursor then
      return nil, "An interval is too small to advance the current timeline position."
    end
    cursor = next_position
    if cursor >= end_time - POSITION_EPSILON then
      break
    end

    positions[#positions + 1] = cursor
    if #positions > MAX_SPLIT_POINTS then
      return nil, string.format(
        "This interval pattern would create more than %d split points. Increase the intervals and try again.",
        MAX_SPLIT_POINTS
      )
    end
    interval_index = interval_index % #intervals + 1
  end

  return positions
end

local function find_low_energy_position(accessor, nominal_position, channel_count)
  local window_samples = math.floor(ANALYSIS_WINDOW_SECONDS * SAMPLE_RATE + 0.5)
  local radius_samples = math.floor(SEARCH_RADIUS_SECONDS * SAMPLE_RATE + 0.5)
  local hop_samples = math.floor(CANDIDATE_HOP_SECONDS * SAMPLE_RATE + 0.5)
  local read_samples = radius_samples * 2 + window_samples
  local read_start = nominal_position - SEARCH_RADIUS_SECONDS - (ANALYSIS_WINDOW_SECONDS / 2)
  local sample_buffer = reaper.new_array(read_samples * channel_count)
  local read_result = reaper.GetAudioAccessorSamples(
    accessor, SAMPLE_RATE, channel_count, read_start, read_samples, sample_buffer
  )

  if read_result == -1 then
    sample_buffer.clear()
    return nil, "REAPER could not read audio near a proposed split point."
  end
  if read_result == 0 then
    sample_buffer.clear()
    return nominal_position
  end

  local samples = sample_buffer.table()
  sample_buffer.clear()

  local best_energy
  local best_offset
  local last_start = radius_samples * 2
  for window_start = 0, last_start, hop_samples do
    local energy = 0
    for frame_index = window_start, window_start + window_samples - 1 do
      for channel = 1, channel_count do
        local sample_index = frame_index * channel_count + channel
        local value = samples[sample_index]
        energy = energy + value * value
      end
    end
    energy = energy / (window_samples * channel_count)

    local offset_samples = window_start - radius_samples
    if not best_energy
      or energy < best_energy
      or (energy == best_energy and math.abs(offset_samples) < math.abs(best_offset)) then
      best_energy = energy
      best_offset = offset_samples
    end
  end

  return nominal_position + best_offset / SAMPLE_RATE
end

local function get_split_plan(target_items, split_positions)
  local plan = {}
  for _, item_info in ipairs(target_items) do
    local item_splits = {}
    for _, position in ipairs(split_positions) do
      if position > item_info.start_time + POSITION_EPSILON
        and position < item_info.end_time - POSITION_EPSILON then
        item_splits[#item_splits + 1] = position
      end
    end
    if #item_splits > 0 then
      plan[#plan + 1] = {
        item = item_info.item,
        positions = item_splits,
      }
    end
  end
  return plan
end

function helpers.run(use_reference_track)
  if type(reaper.new_array) ~= "function"
    or type(reaper.CreateTrackAudioAccessor) ~= "function"
    or type(reaper.GetAudioAccessorSamples) ~= "function" then
    show_error("This REAPER version does not provide the audio-accessor APIs required by this action.")
    return
  end

  local target_track, target_error = get_selected_target_track()
  if not target_track then
    show_error(target_error)
    return
  end

  local intervals, interval_error = choose_intervals()
  if not intervals then
    if interval_error then
      show_error(interval_error)
    end
    return
  end

  local apply_to_all_tracks, scope_error = choose_all_tracks_mode()
  if apply_to_all_tracks == nil then
    if scope_error then
      show_error(scope_error)
    end
    return
  end

  local analysis_track = target_track
  if use_reference_track then
    local reference_track, reference_error = choose_reference_track(target_track)
    if not reference_track then
      if reference_error then
        show_error(reference_error)
      end
      return
    end
    analysis_track = reference_track
  end

  if not track_has_audio_items(analysis_track) then
    show_error("The waveform source track must contain at least one audio media item.")
    return
  end

  local target_items, earliest, latest = get_item_bounds(target_track)
  if apply_to_all_tracks then
    target_items, latest = get_project_item_bounds()
  end
  local nominal_positions, positions_error = get_nominal_split_positions(earliest, latest, intervals)
  if not nominal_positions then
    show_error(positions_error)
    return
  end
  if #nominal_positions == 0 then
    show_error("The selected time range is too short for the chosen interval pattern.")
    return
  end

  local accessor = reaper.CreateTrackAudioAccessor(analysis_track)
  if not accessor then
    show_error("REAPER could not create an audio accessor for the waveform source track.")
    return
  end

  local channel_count = math.max(1, math.floor(
    tonumber(reaper.GetMediaTrackInfo_Value(analysis_track, "I_NCHAN")) or 2
  ))
  local split_positions = {}
  local analysis_error
  for _, nominal_position in ipairs(nominal_positions) do
    local position, position_error = find_low_energy_position(accessor, nominal_position, channel_count)
    if not position then
      analysis_error = position_error
      break
    end
    split_positions[#split_positions + 1] = position
  end
  reaper.DestroyAudioAccessor(accessor)

  if analysis_error then
    show_error(analysis_error)
    return
  end

  table.sort(split_positions)
  local plan = get_split_plan(target_items, split_positions)
  if #plan == 0 then
    show_error("No split points fall inside the selected track or project media items.")
    return
  end

  local description = use_reference_track
    and "outlaw: Split target track at reference audio low-energy points"
    or "outlaw: Split selected track at low-energy points"
  reaper.Undo_BeginBlock2(0)
  reaper.PreventUIRefresh(1)

  local split_error
  for _, item_plan in ipairs(plan) do
    for index = #item_plan.positions, 1, -1 do
      if not reaper.SplitMediaItem(item_plan.item, item_plan.positions[index]) then
        split_error = "REAPER could not split a media item at one of the analyzed positions."
        break
      end
    end
    if split_error then
      break
    end
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock2(0, description, -1)

  if split_error then
    show_error(split_error .. "\nAny splits already made are grouped in one undo step.")
  end
end

return helpers
