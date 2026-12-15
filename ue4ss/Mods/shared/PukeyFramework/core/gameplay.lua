local Conn = require("PukeyFramework.core.conn")
local Hooks = require("PukeyFramework.core.hooks")
local Log = require("PukeyFramework.core.log")

local Gameplay = {}
local events = {}
local registered_commands = {}

--- 轻量事件总线：订阅事件
function Gameplay.On(eventName, handler)
    events[eventName] = events[eventName] or {}
    table.insert(events[eventName], handler)
end

--- 轻量事件总线：派发事件
function Gameplay.Emit(eventName, ...)
    local handlers = events[eventName]
    if not handlers then return end
    for _, fn in ipairs(handlers) do
        local ok, err = pcall(fn, ...)
        if not ok then
            Log.Error("Gameplay:Event:" .. eventName, tostring(err))
        end
    end
end

--- 设置全局时间膨胀（游戏速度倍率）
function Gameplay.SetTimeDilation(scale)
    local kgl = Conn.StaticFind("/Script/Engine.Default__GameplayStatics")
    local world = Conn.GetWorld()
    if not Conn.IsValid(kgl) or not Conn.IsValid(world) then
        return false, "World or GameplayStatics invalid"
    end
    local ok, err = pcall(function()
        kgl:SetGlobalTimeDilation(world, scale)
    end)
    if not ok then
        Log.Error("Gameplay", "SetTimeDilation failed: " .. tostring(err))
        return false, err
    end
    Log.Info("Gameplay", string.format("TimeDilation set to %.2fx", scale))
    return true
end

--- 安全绑定快捷键
function Gameplay.BindKey(key, modifiers, label, callback)
    local ok, err = pcall(function()
        if modifiers and #modifiers > 0 then
            RegisterKeyBind(key, modifiers, function()
                ExecuteInGameThread(function()
                    local sOk, cbErr = pcall(callback)
                    if not sOk then
                        Log.Error("KeyBind:" .. label, tostring(cbErr))
                    end
                end)
            end)
        else
            RegisterKeyBind(key, function()
                ExecuteInGameThread(function()
                    local sOk, cbErr = pcall(callback)
                    if not sOk then
                        Log.Error("KeyBind:" .. label, tostring(cbErr))
                    end
                end)
            end)
        end
    end)
    if ok then
        Log.Info("Gameplay", "Bound key for: " .. label)
    else
        Log.Error("Gameplay", "BindKey failed (" .. label .. "): " .. tostring(err))
    end
    return ok
end

--- 注册 UE 控制台命令（按 ~ 打开控制台输入即可调用）
function Gameplay.RegisterCommand(cmdName, description, handler)
    registered_commands[cmdName] = description or ""
    RegisterConsoleCommandHandler(cmdName, function(FullCommand, Parameters, OutputDevice)
        local ok, res = pcall(handler, Parameters, FullCommand, OutputDevice)
        if not ok then
            local msg = string.format("[%s] Error: %s", cmdName, tostring(res))
            Log.Error("Command", msg)
            if OutputDevice and OutputDevice:IsValid() then
                OutputDevice:Log(msg)
            end
        end
        return true
    end)
end

--- 玩法规则覆写：在目标蓝图/C++函数前后注入自定义逻辑
function Gameplay.OverrideRule(name, funcPath, preFn, postFn)
    return Hooks.Register("Rule:" .. name, funcPath, preFn, postFn)
end

--- 尝试调用玩家 CheatManager 命令（如 Ghost / Walk / Fly / ToggleDebugCamera）
function Gameplay.ExecCheat(cmdString)
    local pc = Conn.GetPlayerController()
    if not Conn.IsValid(pc) then
        return false, "PlayerController not ready"
    end
    local ok, err = pcall(function()
        pc:ConsoleCommand(cmdString, true)
    end)
    if not ok then
        Log.Warn("Gameplay", "ConsoleCommand failed: " .. tostring(err))
        return false, err
    end
    return true
end

function Gameplay.GetCommands()
    return registered_commands
end

return Gameplay
