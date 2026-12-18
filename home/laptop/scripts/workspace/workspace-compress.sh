#!/usr/bin/env bash
# Packs occupied numbered workspaces down to 1, 2, 3, ... in order, closing
# gaps left by empty workspaces (e.g. windows on 2 and 4 become 1 and 2).
#
# Uses Hyprland's in-place `hl.dsp.workspace.change_id` dispatcher via
# `hyprctl eval` instead of moving windows one-by-one. Renumbering the
# workspace itself keeps the entire layout tree, window ordering, split
# orientations/ratios, floating geometry, fullscreen state, groups, and focus
# history completely intact.
set -euo pipefail

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && [ -d "$XDG_RUNTIME_DIR/hypr" ]; then
    HYPRLAND_INSTANCE_SIGNATURE=$(ls -1 "$XDG_RUNTIME_DIR/hypr" 2>/dev/null | head -n 1 || true)
    export HYPRLAND_INSTANCE_SIGNATURE
fi

hyprctl eval '
local active_mon = hl.get_active_monitor()
local active_mon_name = active_mon and active_mon.name or nil

local occupied = {}
local max_id = 0

for _, w in ipairs(hl.get_workspaces()) do
    if not w.special and w.id ~= nil and w.id > 0 then
        if w.id > max_id then max_id = w.id end
        if w.windows > 0 then
            table.insert(occupied, { id = w.id, ws = w })
        end
    end
end

table.sort(occupied, function(a, b) return a.id < b.id end)

local k = #occupied
if k > max_id then max_id = k end

-- Track workspaces currently visible on any monitor so we never steal an
-- already-visible workspace from another monitor.
local visible_ids = {}
for _, m in ipairs(hl.get_monitors()) do
    local aw = m.active_workspace
    if aw and not aw.special and aw.id ~= nil and aw.id > 0 then
        visible_ids[aw.id] = m.name
    end
end

-- Step 1: If a monitor is focused on an empty numbered workspace within 1..k,
-- switch it to the occupied workspace about to land in that slot (if it lives
-- on the same monitor and is not already visible elsewhere). That lets
-- Hyprland drop the empty workspace and keeps the user on the same slot number
-- once workspaces slide down.
local switched_mon = false
if k > 0 then
    for _, m in ipairs(hl.get_monitors()) do
        local aw = m.active_workspace
        if aw and not aw.special and aw.id ~= nil and aw.id > 0
           and aw.windows == 0 and aw.id <= k then
            local target = occupied[aw.id]
            local target_mon = target.ws.monitor and target.ws.monitor.name or nil
            if (target_mon == nil or target_mon == m.name) and visible_ids[target.id] == nil then
                if active_mon_name and m.name ~= active_mon_name then
                    hl.dispatch(hl.dsp.focus({ monitor = m.name }))
                    switched_mon = true
                end
                hl.dispatch(hl.dsp.focus({ workspace = target.id }))
                visible_ids[aw.id] = nil
                visible_ids[target.id] = m.name
            end
        end
    end
    if switched_mon and active_mon_name then
        hl.dispatch(hl.dsp.focus({ monitor = active_mon_name }))
    end
end

-- Step 2: Move any remaining empty numbered workspaces with id <= k to free
-- temporary IDs above max_id (covers multi-monitor collisions, persistent
-- empty workspaces, or fading unfocused empty workspaces) so 1..k are free.
local next_temp = max_id + 1
for _, w in ipairs(hl.get_workspaces()) do
    if not w.special and w.id ~= nil and w.id > 0 and w.windows == 0 and w.id <= k then
        while hl.get_workspace(next_temp) ~= nil do
            next_temp = next_temp + 1
        end
        hl.dispatch(hl.dsp.workspace.change_id({ workspace = w.id, id = next_temp }))
        next_temp = next_temp + 1
    end
end

-- Step 3: Renumber occupied workspaces in-place to 1..k (ascending order
-- guarantees target ID i <= entry.id is free).
for i, entry in ipairs(occupied) do
    if entry.id ~= i then
        hl.dispatch(hl.dsp.workspace.change_id({ workspace = entry.id, id = i }))
    end
end

-- Step 4: Compact any remaining active/visible empty numbered workspaces
-- (e.g. sitting on empty workspace 5 with occupied 2 and 4 -> becomes 3, or
-- sitting on empty workspace 3 with no windows open -> becomes 1).
local active_empty = {}
for _, w in ipairs(hl.get_workspaces()) do
    if not w.special and w.id ~= nil and w.id > k and w.windows == 0
       and (w.active or w.visible) then
        table.insert(active_empty, w.id)
    end
end
table.sort(active_empty)

local next_slot = k + 1
for _, eid in ipairs(active_empty) do
    while hl.get_workspace(next_slot) ~= nil and next_slot < eid do
        next_slot = next_slot + 1
    end
    if eid ~= next_slot then
        hl.dispatch(hl.dsp.workspace.change_id({ workspace = eid, id = next_slot }))
    end
    next_slot = next_slot + 1
end
' >/dev/null

pkill -x -RTMIN+8 '(\.waybar-wrapped|waybar)' 2>/dev/null || true
