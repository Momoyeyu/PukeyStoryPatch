local Conn = require("PukeyFramework.core.conn")
local Log = require("PukeyFramework.core.log")

local Inspector = {}

local function safe_str(val)
    local ok, s = pcall(tostring, val)
    return ok and s or "<unprintable>"
end

--- 检查单个 UObject 的类、属性与函数（运行时反射，无需逆向蓝图）
function Inspector.InspectObject(obj, maxProps)
    if not Conn.IsValid(obj) then
        return { error = "Invalid UObject" }
    end

    maxProps = maxProps or 120
    local info = {
        fullName = obj:GetFullName(),
        className = obj:GetClass():GetFullName(),
        properties = {},
        functions = {},
    }

    local cls = obj:GetClass()
    if cls and cls:IsValid() then
        -- 遍历类及其父类属性
        local propCount = 0
        pcall(function()
            cls:ForEachProperty(function(prop)
                if propCount >= maxProps then return true end
                propCount = propCount + 1
                local pName = prop:GetFName():ToString()
                local pClass = prop:GetClass():GetFName():ToString()
                local okVal, val = pcall(function() return obj[pName] end)
                table.insert(info.properties, {
                    name = pName,
                    type = pClass,
                    value = okVal and safe_str(val) or "<inaccessible>"
                })
            end)
        end)

        -- 遍历类函数
        pcall(function()
            cls:ForEachFunction(function(fn)
                local fName = fn:GetFName():ToString()
                table.insert(info.functions, fName)
            end)
        end)
    end

    return info
end

--- 按关键词搜索当前已加载的对象与类（用于快速定位酒杯、女神、酒精值、回合系统等）
function Inspector.SearchLoaded(keyword, limit)
    limit = limit or 60
    local kw = string.lower(keyword)
    local results = {}
    local count = 0

    ForEachUObject(function(obj)
        if count >= limit then return true end
        if obj and obj:IsValid() then
            local name = obj:GetFullName()
            if string.find(string.lower(name), kw, 1, true) then
                -- 过滤掉纯 Default__ 或 Engine 内部噪声，优先显示游戏实例
                if not string.find(name, "/Script/Engine.", 1, true) and not string.find(name, "/Script/CoreUObject.", 1, true) then
                    count = count + 1
                    table.insert(results, name)
                end
            end
        end
    end)

    return results
end

--- 导出当前游戏世界的核心快照到文本文件，方便离线查看蓝图类名/变量名/函数名
function Inspector.DumpSnapshot(outPath)
    local lines = {}
    local function add(s) table.insert(lines, s) end

    add("=== PukeyFramework Runtime Snapshot ===")
    add("Time: " .. os.date("%Y-%m-%d %H:%M:%S"))
    add("")

    local targets = {
        { label = "World", obj = Conn.GetWorld() },
        { label = "GameInstance", obj = Conn.GetGameInstance() },
        { label = "GameMode", obj = Conn.GetGameMode() },
        { label = "GameState", obj = Conn.GetGameState() },
        { label = "PlayerController", obj = Conn.GetPlayerController() },
        { label = "PlayerPawn", obj = Conn.GetPlayer() },
        { label = "HUD", obj = Conn.GetHUD() },
    }

    for _, t in ipairs(targets) do
        add("--- " .. t.label .. " ---")
        if Conn.IsValid(t.obj) then
            local info = Inspector.InspectObject(t.obj, 80)
            add("FullName: " .. info.fullName)
            add("Class:    " .. info.className)
            add("Properties (" .. #info.properties .. "):")
            for _, p in ipairs(info.properties) do
                add(string.format("  [%-20s] %-32s = %s", p.type, p.name, p.value))
            end
            add("Functions (" .. #info.functions .. "):")
            for _, fn in ipairs(info.functions) do
                add("  fn " .. fn)
            end
        else
            add("  <Not Valid / Not Loaded>")
        end
        add("")
    end

    -- 扫描可见的 UserWidget 与 Image 控件（立绘替换目标）
    add("--- Active UserWidgets ---")
    local widgets = Conn.FindAll("UserWidget")
    for i, w in ipairs(widgets) do
        if i > 60 then break end
        if Conn.IsValid(w) then
            add("  " .. w:GetFullName())
        end
    end
    add("")

    add("--- Active Image Widgets ---")
    local imgs = Conn.FindAll("Image")
    for i, img in ipairs(imgs) do
        if i > 80 then break end
        if Conn.IsValid(img) then
            add("  " .. img:GetFullName())
        end
    end

    local content = table.concat(lines, "\n")
    if outPath then
        local f = io.open(outPath, "w")
        if f then
            f:write(content)
            f:close()
            Log.Info("Inspector", "Snapshot dumped to: " .. outPath)
            return true, outPath
        else
            Log.Error("Inspector", "Failed to write snapshot to: " .. tostring(outPath))
            return false, "File open failed"
        end
    end
    return true, content
end

return Inspector
