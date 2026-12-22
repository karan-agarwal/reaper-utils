-- @description outlaw: Split selected track using reference track audio
-- @version 1.0.4

local SCRIPT_DIR = ({reaper.get_action_context()})[2]:match("^(.*[\\/])")
local helpers = dofile(SCRIPT_DIR .. "split_track_helpers.lua")
helpers.run(true)
