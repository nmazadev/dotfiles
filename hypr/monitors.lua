-- Laptop panel: native resolution at its highest refresh rate, so the same rule
-- fits different panels (1080p@240 here, maybe 1600p on a newer model)
hl.monitor({
    output = "eDP-1",
    mode = "highrr",
    position = "0x0",
    scale = 1,
})

-- Any other monitor (hotplug): its own preferred mode, placed to the right of
-- the existing ones. Not highrr: TVs list old 4:3 modes at 75Hz above their
-- 16:9 ones, so highrr picked a stretched 1024x768.
-- Samsung TVs only prefer 4K60 with Input Signal Plus on for that HDMI port
-- (otherwise 4K30). Don't force 4K60: without it the TV only takes 4:2:0 at
-- 4K60, so the screen goes black and the NVIDIA GPU sits at 99%.
hl.monitor({
    output = "",
    mode = "preferred",
    position = "auto-right",
    scale = 1,
})

-- Per-screen settings picked in the monitor menu (scripts/monitors.sh, the waybar
-- monitor icon). Machine-specific, so kept outside the repo; loaded last so they
-- win over the rules above.
pcall(dofile, (os.getenv("XDG_STATE_HOME") or ((os.getenv("HOME") or "") .. "/.local/state")) .. "/hypr/monitors.lua")
