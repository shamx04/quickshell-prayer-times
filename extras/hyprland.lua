-- The reminders start with your desktop
hl.on("hyprland.start", function()
  hl.exec_cmd("~/.local/bin/prayer start")
end)

-- Alt+P opens and closes the window
hl.bind("ALT + P", hl.dsp.exec_cmd("~/.local/bin/prayer toggle"))

-- Blur behind the window and the reminders
for _, name in ipairs({ "prayer", "prayer-reminder" }) do
  hl.layer_rule({ match = { namespace = "^" .. name .. "$" }, blur = true, ignore_alpha = 0.6 })
end
