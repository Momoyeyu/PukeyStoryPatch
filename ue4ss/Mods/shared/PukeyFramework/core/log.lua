local Log = {}

local log_file_path = nil

local function get_timestamp()
    return os.date("%H:%M:%S")
end

function Log.SetLogFile(path)
    log_file_path = path
end

local function write_line(level, tag, msg)
    local line = string.format("[%s][PukeyFramework][%s][%s] %s", get_timestamp(), level, tag or "Core", tostring(msg))
    print(line .. "\n")
    if log_file_path then
        local f = io.open(log_file_path, "a")
        if f then
            f:write(line .. "\n")
            f:close()
        end
    end
end

function Log.Info(tag, msg)
    write_line("INFO", tag, msg)
end

function Log.Warn(tag, msg)
    write_line("WARN", tag, msg)
end

function Log.Error(tag, msg)
    write_line("ERROR", tag, msg)
end

function Log.Debug(tag, msg)
    write_line("DEBUG", tag, msg)
end

return Log
