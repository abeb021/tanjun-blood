---@module 'hl'

hl.on("hyprland.start", function()
    -- Idle lives in the Tanjun Desktop config, not a compositor daemon.
    -- hyprsunset is the gamma daemon the shell drives over hyprctl.
    local home = os.getenv("HOME") or ""
    local data = (os.getenv("XDG_DATA_HOME") or (home .. "/.local/share")) .. "/tanjun-desktop"
    hl.exec_cmd('python3 "' .. data .. '/scripts/tanjun-paint.py" restore & bloodshell run "' .. data .. '" & hyprsunset')
    hl.exec_cmd("wl-paste --type text --watch cliphist store")
    hl.exec_cmd("wl-paste --type image --watch cliphist store")
end)
