local PF = require("PukeyFramework")

local LOG_PATH = "ue4ss/PukeyFramework.log"
local SNAPSHOT_PATH = "ue4ss/PukeySnapshot.txt"
local RULES_MODULE = "config.assets_rules"

PF.Log.SetLogFile(LOG_PATH)
PF.Log.Info("Host", "=== PukeyModFramework v" .. PF.Version .. " Initializing ===")

local function load_asset_rules()
    package.loaded[RULES_MODULE] = nil
    local ok, rules = pcall(require, RULES_MODULE)
    if not ok then
        PF.Log.Warn("Host", "No asset rules loaded: " .. tostring(rules))
        return {}
    end
    return rules
end

local function apply_assets()
    local rules = load_asset_rules()
    local count = PF.Assets.ApplyRules(rules)
    PF.Log.Info("Host", "Applied asset rules, modified targets: " .. tostring(count))
    return count
end

-- 生命周期挂钩：地图加载 & GameState 就绪
PF.Hooks.OnMapLoaded(function(engine, worldName)
    local wName = PF.Conn.Unwrap(worldName)
    PF.Log.Info("Lifecycle", "Map loaded: " .. tostring(wName))
    PF.Gameplay.Emit("OnMapLoaded", wName)
    ExecuteWithDelay(1500, function()
        ExecuteInGameThread(function()
            apply_assets()
        end)
    end)
end)

PF.Hooks.OnGameStateReady(function(gameMode)
    local gm = PF.Conn.Unwrap(gameMode)
    PF.Log.Info("Lifecycle", "GameState ready: " .. (PF.Conn.IsValid(gm) and gm:GetFullName() or "<nil>"))
    PF.Gameplay.Emit("OnGameStateReady", gm)
end)

local devMods = (ModifierKey and ModifierKey.CONTROL and ModifierKey.SHIFT)
    and { ModifierKey.CONTROL, ModifierKey.SHIFT } or {}

-- 快捷键 Ctrl+Shift+F8：一键导出当前游戏世界快照（免逆向蓝图查看所有类名/变量/函数）
PF.Gameplay.BindKey(Key.F8, devMods, "DumpGameSnapshot", function()
    local ok, res = PF.Inspector.DumpSnapshot(SNAPSHOT_PATH)
    if ok then
        PF.Log.Info("Host", "Snapshot saved! Open: " .. tostring(res))
    end
end)

-- 快捷键 Ctrl+Shift+F9：一键生成 UHT 兼容头文件工程（避免与玩家按键或剧情调试 F9 冲突）
PF.Gameplay.BindKey(Key.F9, devMods, "GenerateUHTHeaders", function()
    PF.Log.Info("Host", "Generating UHT compatible headers (may freeze 2-5s)...")
    GenerateUHTCompatibleHeaders()
    PF.Log.Info("Host", "UHT headers generated in ue4ss/UHTHeaderDump/")
end)

-- 快捷键 Ctrl+Shift+F11：一键生成 .usmap 映射文件
PF.Gameplay.BindKey(Key.F11, devMods, "DumpUSMAP", function()
    PF.Log.Info("Host", "Dumping USMAP...")
    DumpUSMAP()
    PF.Log.Info("Host", "USMAP dumped in ue4ss/")
end)

-- 控制台命令
PF.Gameplay.RegisterCommand("pf_help", "Show PukeyModFramework commands", function(params, fullCmd, out)
    local lines = {
        "[PukeyModFramework Commands]",
        "  pf_dump                 - Dump World/GameMode/Player/Widgets/Images to ue4ss/PukeySnapshot.txt (Shortcut: F8)",
        "  pf_find <keyword>       - Search loaded UObjects by keyword",
        "  pf_inspect <className>  - Inspect properties & functions of first matching class",
        "  pf_reload_assets        - Reload assets_rules.lua and re-apply texture replacements",
    }
    for _, l in ipairs(lines) do
        print(l .. "\n")
        if out and out:IsValid() then out:Log(l) end
    end
end)

PF.Gameplay.RegisterCommand("pf_dump", "Dump runtime snapshot", function(params, fullCmd, out)
    local ok, res = PF.Inspector.DumpSnapshot(SNAPSHOT_PATH)
    local msg = ok and ("Snapshot saved to: " .. tostring(res)) or ("Dump failed: " .. tostring(res))
    print(msg .. "\n")
    if out and out:IsValid() then out:Log(msg) end
end)

PF.Gameplay.RegisterCommand("pf_find", "Search loaded UObjects", function(params, fullCmd, out)
    local kw = params[1]
    if not kw or kw == "" then
        if out and out:IsValid() then out:Log("Usage: pf_find <keyword>") end
        return
    end
    local hits = PF.Inspector.SearchLoaded(kw, 50)
    local header = string.format("Found %d matches for '%s':", #hits, kw)
    print(header .. "\n")
    if out and out:IsValid() then out:Log(header) end
    for _, h in ipairs(hits) do
        print("  " .. h .. "\n")
        if out and out:IsValid() then out:Log("  " .. h) end
    end
end)

PF.Gameplay.RegisterCommand("pf_inspect", "Inspect class properties and functions", function(params, fullCmd, out)
    local clsName = params[1]
    if not clsName or clsName == "" then
        if out and out:IsValid() then out:Log("Usage: pf_inspect <ClassName>") end
        return
    end
    local obj = PF.Conn.FindFirst(clsName)
    if not PF.Conn.IsValid(obj) then
        local msg = "No valid instance found for: " .. clsName
        print(msg .. "\n")
        if out and out:IsValid() then out:Log(msg) end
        return
    end
    local info = PF.Inspector.InspectObject(obj, 100)
    local function emit(s)
        print(s .. "\n")
        if out and out:IsValid() then out:Log(s) end
    end
    emit("Class: " .. info.className)
    emit("Instance: " .. info.fullName)
    emit("Properties:")
    for _, p in ipairs(info.properties) do
        emit(string.format("  [%s] %s = %s", p.type, p.name, p.value))
    end
    emit("Functions:")
    for _, fn in ipairs(info.functions) do
        emit("  fn " .. fn)
    end
end)

PF.Gameplay.RegisterCommand("pf_reload_assets", "Reload and apply asset rules", function(params, fullCmd, out)
    PF.Assets.ClearCache()
    local count = apply_assets()
    local msg = "Reloaded asset rules. Applied count: " .. tostring(count)
    print(msg .. "\n")
    if out and out:IsValid() then out:Log(msg) end
end)

PF.Log.Info("Host", "PukeyModFramework ready! Press F8 to dump snapshot or type 'pf_help' in console.")
