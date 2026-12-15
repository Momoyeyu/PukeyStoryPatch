local PukeyFramework = {
    Version   = "0.6.1",
    Log       = require("PukeyFramework.core.log"),
    Conn      = require("PukeyFramework.core.conn"),
    Hooks     = require("PukeyFramework.core.hooks"),
    Values    = require("PukeyFramework.core.values"),
    Assets    = require("PukeyFramework.core.assets"),
    Gameplay  = require("PukeyFramework.core.gameplay"),
    Inspector = require("PukeyFramework.core.inspector"),
    UI        = require("PukeyFramework.core.ui"),
    IPC       = require("PukeyFramework.core.ipc"),
    Json      = require("PukeyFramework.core.json"),
    Pak       = require("PukeyFramework.core.pak"),
    Media     = require("PukeyFramework.core.media"),
    Story     = require("PukeyFramework.core.story"),
    Game      = require("PukeyFramework.game.bacchus"),
}

return PukeyFramework
