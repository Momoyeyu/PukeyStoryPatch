local Log = require("PukeyFramework.core.log")

local IPC = {}

--- 轻量纯 Lua JSON 编码器（支持 nil/boolean/number/string/array/object）
local function escape_str(s)
    s = tostring(s)
    s = s:gsub("\\", "\\\\")
         :gsub('"', '\\"')
         :gsub("\n", "\\n")
         :gsub("\r", "\\r")
         :gsub("\t", "\\t")
    return '"' .. s .. '"'
end

local function is_array(t)
    local n = 0
    for k, _ in pairs(t) do
        if type(k) ~= "number" or k <= 0 or math.floor(k) ~= k then
            return false
        end
        if k > n then n = k end
    end
    return n == #t
end

function IPC.EncodeJSON(val)
    local tv = type(val)
    if val == nil then
        return "null"
    elseif tv == "boolean" then
        return val and "true" or "false"
    elseif tv == "number" then
        if val ~= val or val == math.huge or val == -math.huge then
            return "0"
        end
        return tostring(val)
    elseif tv == "string" then
        return escape_str(val)
    elseif tv == "table" then
        if is_array(val) then
            local parts = {}
            for i = 1, #val do
                parts[i] = IPC.EncodeJSON(val[i])
            end
            return "[" .. table.concat(parts, ",") .. "]"
        else
            local parts = {}
            for k, v in pairs(val) do
                table.insert(parts, escape_str(k) .. ":" .. IPC.EncodeJSON(v))
            end
            return "{" .. table.concat(parts, ",") .. "}"
        end
    end
    return escape_str(tostring(val))
end

--- 原子写入状态 JSON（供外部悬浮窗/控制面板读取）
function IPC.WriteState(path, tbl)
    local json = IPC.EncodeJSON(tbl)
    local tmpPath = path .. ".tmp"
    local f = io.open(tmpPath, "w")
    if not f then
        -- 兜底直接写
        f = io.open(path, "w")
        if not f then return false end
        f:write(json)
        f:close()
        return true
    end
    f:write(json)
    f:close()
    os.remove(path)
    os.rename(tmpPath, path)
    return true
end

--- 读取并消费外部命令文件（每行格式: cmd|arg1|arg2）
function IPC.ConsumeCommands(path)
    local f = io.open(path, "r")
    if not f then return {} end
    local content = f:read("*a")
    f:close()
    if not content or content == "" then return {} end

    -- 清空命令文件
    local w = io.open(path, "w")
    if w then w:close() end

    local cmds = {}
    for line in content:gmatch("[^\r\n]+") do
        local parts = {}
        for token in (line .. "|"):gmatch("([^|]*)|") do
            table.insert(parts, token)
        end
        if parts[1] and parts[1] ~= "" then
            table.insert(cmds, parts)
        end
    end
    return cmds
end

return IPC
