local UEHelpers = require("UEHelpers")
local Log = require("PukeyFramework.core.log")

local Conn = {}

--- 解包 RemoteUnrealParam（Hook 回调参数可能是包装对象）
function Conn.Unwrap(obj)
    if obj ~= nil and type(obj) == "userdata" and obj.get and type(obj.get) == "function" then
        local ok, inner = pcall(function() return obj:get() end)
        if ok then return inner end
    end
    return obj
end

--- 检查 UObject 是否有效
function Conn.IsValid(obj)
    obj = Conn.Unwrap(obj)
    if obj == nil then return false end
    if type(obj) ~= "userdata" then return false end
    if not obj.IsValid or type(obj.IsValid) ~= "function" then return false end
    local ok, valid = pcall(function() return obj:IsValid() end)
    return ok and valid == true
end

function Conn.GetEngine()
    return UEHelpers.GetEngine()
end

function Conn.GetGameInstance()
    return UEHelpers.GetGameInstance()
end

function Conn.GetWorld()
    return UEHelpers.GetWorld()
end

function Conn.GetPlayerController()
    return UEHelpers.GetPlayerController()
end

function Conn.GetPlayer()
    return UEHelpers.GetPlayer()
end

function Conn.GetGameMode()
    local world = Conn.GetWorld()
    if Conn.IsValid(world) and world.AuthorityGameMode then
        return world.AuthorityGameMode
    end
    return CreateInvalidObject()
end

function Conn.GetGameState()
    local world = Conn.GetWorld()
    if Conn.IsValid(world) and world.GameState then
        return world.GameState
    end
    return CreateInvalidObject()
end

function Conn.GetHUD()
    local pc = Conn.GetPlayerController()
    if Conn.IsValid(pc) and pc.MyHUD then
        return pc.MyHUD
    end
    return CreateInvalidObject()
end

function Conn.FindFirst(className)
    local ok, obj = pcall(FindFirstOf, className)
    if ok and Conn.IsValid(obj) then
        return obj
    end
    return CreateInvalidObject()
end

function Conn.FindAll(className)
    local ok, list = pcall(FindAllOf, className)
    if ok and list then
        return list
    end
    return {}
end

function Conn.StaticFind(fullName)
    local ok, obj = pcall(StaticFindObject, fullName)
    if ok and Conn.IsValid(obj) then
        return obj
    end
    return CreateInvalidObject()
end

function Conn.Call(obj, fnName, ...)
    if not Conn.IsValid(obj) then
        return false, "Invalid UObject"
    end
    local fn = obj[fnName]
    if not fn then
        return false, "Method not found: " .. tostring(fnName)
    end
    local results = { pcall(fn, obj, ...) }
    local ok = table.remove(results, 1)
    if not ok then
        Log.Error("Conn", string.format("Call %s failed: %s", tostring(fnName), tostring(results[1])))
        return false, results[1]
    end
    return true, table.unpack(results)
end

function Conn.WhenExists(className, callback)
    local existing = Conn.FindFirst(className)
    if Conn.IsValid(existing) then
        pcall(callback, existing)
    end
    NotifyOnNewObject("/Script/CoreUObject.Object", function(obj)
        if Conn.IsValid(obj) and obj:IsA(className) then
            pcall(callback, obj)
        end
    end)
end

return Conn
