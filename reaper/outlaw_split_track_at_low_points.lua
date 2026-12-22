-- @description outlaw: Split selected track at low-energy points (4s, 2s pattern)
-- @version 1.0.4

local SCRIPT_DIR = ({reaper.get_action_context()})[2]:match("^(.*[\\/])")
local helpers = dofile(SCRIPT_DIR .. "split_track_helpers.lua")
helpers.run(false)
