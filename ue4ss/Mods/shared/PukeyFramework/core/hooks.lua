local Log = require("PukeyFramework.core.log")

local Hooks = {}
local registered_hooks = {}

--- 安全注册 UFunction Hook（自动防重复 & 异常隔离）
--- @param name string 唯一标识名
--- @param funcPath string UE函数路径，如 "/Script/Engine.PlayerController:ClientRestart"
--- @param preFn function|nil 前置回调(self, ...)
--- @param postFn function|nil 后置回调(self, ...)
function Hooks.Register(name, funcPath, preFn, postFn)
    if registered_hooks[name] then
        Log.Warn("Hooks", "Hook already registered: " .. name)
        return registered_hooks[name]
    end

    local ok, preId, postId = pcall(RegisterHook, funcPath, function(self, ...)
        if preFn then
            local sOk, err = pcall(preFn, self, ...)
            if not sOk then
                Log.Error("Hooks:" .. name, "PreHook error: " .. tostring(err))
            end
        end
    end, function(self, ...)
        if postFn then
            local sOk, err = pcall(postFn, self, ...)
            if not sOk then
                Log.Error("Hooks:" .. name, "PostHook error: " .. tostring(err))
            end
        end
    end)

    if not ok then
        Log.Error("Hooks", string.format("Failed to register '%s' on '%s': %s", name, funcPath, tostring(preId)))
        return nil
    end

    registered_hooks[name] = { path = funcPath, preId = preId, postId = postId }
    Log.Info("Hooks", string.format("Registered '%s' -> %s", name, funcPath))
    return registered_hooks[name]
end

--- 监听特定类的新对象生成
function Hooks.OnNewObject(classPath, callback)
    local ok, err = pcall(NotifyOnNewObject, classPath, function(obj)
        local sOk, cbErr = pcall(callback, obj)
        if not sOk then
            Log.Error("Hooks:NewObject", tostring(cbErr))
        end
    end)
    if not ok then
        Log.Error("Hooks", "NotifyOnNewObject failed for " .. tostring(classPath) .. ": " .. tostring(err))
    end
end

--- 在 GameState 初始化后执行
function Hooks.OnGameStateReady(callback)
    RegisterInitGameStatePostHook(function(gameMode)
        local ok, err = pcall(callback, gameMode)
        if not ok then
            Log.Error("Hooks:GameStateReady", tostring(err))
        end
    end)
end

--- 在地图加载完成后执行
function Hooks.OnMapLoaded(callback)
    RegisterLoadMapPostHook(function(engine, worldName)
        local ok, err = pcall(callback, engine, worldName)
        if not ok then
            Log.Error("Hooks:MapLoaded", tostring(err))
        end
    end)
end

--- 在游戏线程安全执行
function Hooks.InGameThread(fn)
    ExecuteInGameThread(function()
        local ok, err = pcall(fn)
        if not ok then
            Log.Error("Hooks:GameThread", tostring(err))
        end
    end)
end

function Hooks.Unregister(name)
    local entry = registered_hooks[name]
    if not entry then return false end
    pcall(UnregisterHook, entry.path, entry.preId, entry.postId)
    registered_hooks[name] = nil
    Log.Info("Hooks", "Unregistered: " .. tostring(name))
    return true
end

function Hooks.List()
    return registered_hooks
end

return Hooks
