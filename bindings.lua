-- Alt-Tab window switcher (plugin: iwonderdesigns.alttab)
-- Loaded at runtime by Switcher.qml. A config reload restores displaced
-- shortcuts (including any user overrides) and clears this Lua state.
local modifier, key = ...
local releases = {
  Alt = { "Alt_L", "Alt_R" },
  Super = { "Super_L", "Super_R" },
  Ctrl = { "Control_L", "Control_R" },
}
assert(releases[modifier] and key:match("^%w+$"))
local chord = modifier:upper() .. " + " .. key
if iwonder_alttab_chord then
  if iwonder_alttab_chord ~= chord then hl.exec_cmd("hyprctl reload config-only") end
  return
end
local alttab_cmd = "omarchy-shell -q shell summon iwonderdesigns.alttab "
local alttab_active = false
local alttab_count = 0
local alttab_session = ""
local function alttab_step(n)
  return function()
    if not alttab_active then
      alttab_count = alttab_count + 1
      alttab_session = os.time() .. "-" .. alttab_count
    end
    alttab_active = true
    hl.exec_cmd(alttab_cmd .. "'{\"step\":" .. n .. ",\"session\":\"" .. alttab_session .. "\"}'")
  end
end
local function alttab_commit()
  if alttab_active then
    alttab_active = false
    hl.exec_cmd(alttab_cmd .. "'{\"commit\":true,\"session\":\"" .. alttab_session .. "\"}'")
  end
end
local reverse = modifier:upper() .. " + SHIFT + " .. key
local function bind_switcher(describe)
  o.bind(chord, describe and "Window switcher" or nil, alttab_step(1))
  o.bind(reverse, describe and "Window switcher (previous)" or nil, alttab_step(-1))
  for _, release in ipairs(releases[modifier]) do
    o.bind(release, nil, alttab_commit, { release = true, transparent = true, ignore_mods = true, non_consuming = true })
  end
end
hl.unbind(chord)
hl.unbind(reverse)
bind_switcher(true)

-- Let the focused overlay receive Escape (including Super+Escape) directly.
-- Tie the submap to the Wayland layer, so even a shell exit restores shortcuts.
local overlay = "omarchy-alttab"
-- No compositor fade: it starts before the card has drawn, so it only adds delay.
hl.layer_rule({ match = { namespace = overlay }, no_anim = true, animation = "none" })
hl.define_submap(overlay, function() bind_switcher(false) end)
local function enter_switcher()
  if hl.get_current_submap() == "" then hl.dispatch(hl.dsp.submap(overlay)) end
end
local function leave_switcher()
  if hl.get_current_submap() == overlay then hl.dispatch(hl.dsp.submap("reset")) end
end
hl.on("layer.opened", function(layer)
  if layer.namespace ~= overlay then return end
  enter_switcher()

  -- A quick release can fall between the submap change and Qt taking
  -- keyboard focus. Check once after mapping, only for this same hold.
  if not alttab_active or not hl.is_key_down then return end
  local session = alttab_session
  local left, right = table.unpack(releases[modifier])
  hl.timer(function()
    if alttab_active and alttab_session == session
      and not hl.is_key_down(left) and not hl.is_key_down(right) then
      alttab_commit()
    end
  end, { timeout = 80, type = "oneshot" })
end)
hl.on("layer.closed", function(layer)
  if layer.namespace == overlay then
    alttab_active = false
    leave_switcher()
  end
end)
-- Hyprland may reload while the overlay is already mapped.
if #hl.get_layers({ namespace = overlay }) > 0 then enter_switcher() else leave_switcher() end
iwonder_alttab_chord = chord
