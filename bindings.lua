-- Alt-Tab window switcher (plugin: iwonderdesigns.alttab)
-- Replaces Omarchy's per-workspace Alt+Tab. Hold Alt, tap Tab to step through
-- every window on every workspace and monitor, let go of Alt to switch.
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
hl.unbind("ALT + TAB")
hl.unbind("ALT + SHIFT + TAB")
o.bind("ALT + TAB", "Window switcher", alttab_step(1))
o.bind("ALT + SHIFT + TAB", "Window switcher (previous)", alttab_step(-1))
-- Letting go of Alt switches. Transparent and non-consuming, so apps still get Alt.
for _, key in ipairs({ "Alt_L", "Alt_R" }) do
  o.bind(key, nil, alttab_commit, { release = true, transparent = true, ignore_mods = true, non_consuming = true })
end
