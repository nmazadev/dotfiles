local home = os.getenv("HOME") or ""
local hotplug = home .. "/.config/hypr/scripts/monitor-hotplug.sh"
local monitors = home .. "/.config/hypr/scripts/monitors.sh"

hl.on("hyprland.start", function()
    -- Screen sharing: give systemd/D-Bus this session's environment, then restart the
    -- portal so it always runs with the Hyprland backend (a portal started earlier,
    -- e.g. before xdg-desktop-portal-hyprland was installed, has no ScreenCast)
    hl.exec_cmd("dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE QT_QPA_PLATFORMTHEME && systemctl --user restart xdg-desktop-portal-hyprland xdg-desktop-portal")
    hl.exec_cmd("awww-daemon")
    hl.exec_cmd(home .. "/.config/hypr/scripts/startup.sh")
    hl.exec_cmd("mako")
    -- starts hypridle with the plugged-in or on-battery times (power.conf), and
    -- switches profile when the charger is plugged in or out
    hl.exec_cmd(home .. "/.config/hypr/scripts/power-watch.sh")
    -- keeps hypridle from dimming/locking while music, video or a call is playing
    hl.exec_cmd(home .. "/.config/hypr/scripts/media-inhibit.sh")
    -- album art for the waybar music pill
    hl.exec_cmd(home .. "/.config/hypr/scripts/media-cover.sh")
    hl.exec_cmd("systemctl --user start hyprpolkitagent")
end)

-- New or removed monitors: wallpaper + waybar refresh (layout is handled by monitors.lua)
local function on_monitor(event)
    return function(mon)
        local name = type(mon) == "table" and mon.name or (type(mon) == "string" and mon or "")
        hl.exec_cmd(hotplug .. " " .. event .. " " .. name)
    end
end

hl.on("monitor.added", on_monitor("added"))
hl.on("monitor.removed", on_monitor("removed"))

-- A config reload re-applies hypr/monitors.lua, which turns the laptop panel back
-- on; monitors.sh turns it off again if a connected screen asks for that
hl.on("config.reloaded", function()
    hl.exec_cmd(monitors .. " apply")
end)
