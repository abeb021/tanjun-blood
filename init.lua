-- Tanjun Desktop: the Tanjun shell as a bloodshell configuration.
local Config = require("config")
local Theme = require("theme")
require("motion")

defaults { font = Theme.fontUi(), size = Theme.fontPx(), color = Theme.colors().fg }

require("state")
require("clock")
require("weather")
local Compositor = require("compositor")
local Screens = require("screens")
local Wall = require("wall")
local Idle = require("idle")
require("lock")
require("notifications")
require("osd")
require("polkit")
require("sidebar")
require("bar")
require("launcher")
require("overview")
require("clipboard")
require("settings")
require("ipc")

if Screens and Screens.boot then pcall(Screens.boot) end
if Idle and Idle.setup then pcall(Idle.setup) end
if Compositor and Compositor.start then pcall(Compositor.start) end
