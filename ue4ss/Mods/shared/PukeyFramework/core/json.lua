-- Lightweight pure-Lua 5.4 JSON decoder for PukeyFramework
local Json = {}

local function skip_ws(str, idx)
    local _, nxt = str:find("^[ \t\r\n]*", idx)
    return (nxt or (idx - 1)) + 1
end

local function codepoint_to_utf8(cp)
    if cp <= 0x7F then
        return string.char(cp)
    elseif cp <= 0x7FF then
        return string.char(
            0xC0 | (cp >> 6),
            0x80 | (cp & 0x3F)
        )
    elseif cp <= 0xFFFF then
        return string.char(
            0xE0 | (cp >> 12),
            0x80 | ((cp >> 6) & 0x3F),
            0x80 | (cp & 0x3F)
        )
    else
        return string.char(
            0xF0 | (cp >> 18),
            0x80 | ((cp >> 12) & 0x3F),
            0x80 | ((cp >> 6) & 0x3F),
            0x80 | (cp & 0x3F)
        )
    end
end

local escape_map = {
    ['"']  = '"',
    ['\\'] = '\\',
    ['/']  = '/',
    ['b']  = '\b',
    ['f']  = '\f',
    ['n']  = '\n',
    ['r']  = '\r',
    ['t']  = '\t',
}

local parse_value

local function parse_string(str, idx)
    -- str:sub(idx, idx) == '"'
    idx = idx + 1
    local out = {}
    local n = #str
    while idx <= n do
        local ch = str:sub(idx, idx)
        if ch == '"' then
            return table.concat(out), idx + 1
        elseif ch == '\\' then
            idx = idx + 1
            local esc = str:sub(idx, idx)
            if esc == 'u' then
                local hex = str:sub(idx + 1, idx + 4)
                local cp = tonumber(hex, 16)
                if not cp then error("Invalid \\u escape at " .. idx) end
                idx = idx + 5
                -- Handle UTF-16 surrogate pairs
                if cp >= 0xD800 and cp <= 0xDBFF and str:sub(idx, idx + 1) == '\\u' then
                    local hex2 = str:sub(idx + 2, idx + 5)
                    local cp2 = tonumber(hex2, 16)
                    if cp2 and cp2 >= 0xDC00 and cp2 <= 0xDFFF then
                        cp = 0x10000 + ((cp - 0xD800) << 10) + (cp2 - 0xDC00)
                        idx = idx + 6
                    end
                end
                out[#out + 1] = codepoint_to_utf8(cp)
            elseif escape_map[esc] then
                out[#out + 1] = escape_map[esc]
                idx = idx + 1
            else
                error("Invalid escape \\" .. tostring(esc) .. " at " .. idx)
            end
        else
            out[#out + 1] = ch
            idx = idx + 1
        end
    end
    error("Unterminated JSON string")
end

local function parse_number(str, idx)
    local s, e = str:find("^-?%d+%.?%d*[eE]?[+-]?%d*", idx)
    if not s then error("Invalid number at " .. idx) end
    local num = tonumber(str:sub(s, e))
    if not num then error("Malformed number at " .. idx) end
    return num, e + 1
end

local function parse_array(str, idx)
    idx = skip_ws(str, idx + 1)
    local arr = {}
    if str:sub(idx, idx) == ']' then
        return arr, idx + 1
    end
    while true do
        local val
        val, idx = parse_value(str, idx)
        arr[#arr + 1] = val
        idx = skip_ws(str, idx)
        local ch = str:sub(idx, idx)
        if ch == ']' then
            return arr, idx + 1
        elseif ch == ',' then
            idx = skip_ws(str, idx + 1)
        else
            error("Expected ',' or ']' in array at " .. idx)
        end
    end
end

local function parse_object(str, idx)
    idx = skip_ws(str, idx + 1)
    local obj = {}
    if str:sub(idx, idx) == '}' then
        return obj, idx + 1
    end
    while true do
        if str:sub(idx, idx) ~= '"' then
            error("Expected string key in object at " .. idx)
        end
        local key
        key, idx = parse_string(str, idx)
        idx = skip_ws(str, idx)
        if str:sub(idx, idx) ~= ':' then
            error("Expected ':' after key '" .. key .. "' at " .. idx)
        end
        idx = skip_ws(str, idx + 1)
        local val
        val, idx = parse_value(str, idx)
        obj[key] = val
        idx = skip_ws(str, idx)
        local ch = str:sub(idx, idx)
        if ch == '}' then
            return obj, idx + 1
        elseif ch == ',' then
            idx = skip_ws(str, idx + 1)
        else
            error("Expected ',' or '}' in object at " .. idx)
        end
    end
end

parse_value = function(str, idx)
    idx = skip_ws(str, idx)
    local ch = str:sub(idx, idx)
    if ch == '"' then
        return parse_string(str, idx)
    elseif ch == '{' then
        return parse_object(str, idx)
    elseif ch == '[' then
        return parse_array(str, idx)
    elseif ch == 't' and str:sub(idx, idx + 3) == 'true' then
        return true, idx + 4
    elseif ch == 'f' and str:sub(idx, idx + 4) == 'false' then
        return false, idx + 5
    elseif ch == 'n' and str:sub(idx, idx + 3) == 'null' then
        return nil, idx + 4
    elseif ch == '-' or (ch >= '0' and ch <= '9') then
        return parse_number(str, idx)
    else
        error("Unexpected character '" .. tostring(ch) .. "' at " .. idx)
    end
end

function Json.Decode(str)
    if type(str) ~= "string" then
        return nil, "Input must be a string"
    end
    -- Strip UTF-8 BOM if present
    if str:sub(1, 3) == "\xEF\xBB\xBF" then
        str = str:sub(4)
    end
    local ok, res = pcall(function()
        local val, _ = parse_value(str, 1)
        return val
    end)
    if not ok then
        return nil, tostring(res)
    end
    return res, nil
end

return Json
