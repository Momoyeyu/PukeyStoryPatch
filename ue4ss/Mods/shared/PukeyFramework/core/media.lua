local Conn  = require("PukeyFramework.core.conn")
local Hooks = require("PukeyFramework.core.hooks")
local Log   = require("PukeyFramework.core.log")
local Pak   = require("PukeyFramework.core.pak")

local Media = {}

local state = {
    worldAddr = 0,
    videoPlayer = nil,
    videoTexture = nil,
    videoSound = nil,
    audioPlayer = nil,
    audioSound = nil,
    bgmPlayer = nil,
    bgmSound = nil,
    currentBgmPath = nil,
    bgm2Player = nil,
    bgm2Sound = nil,
    currentBgm2Path = nil,
    paddedWavCache = {},
}

local function cleanup_padded_wavs()
    for _, p in pairs(state.paddedWavCache) do
        pcall(os.remove, p)
    end
    state.paddedWavCache = {}
end

--- UE5 WmfMedia 在短 WAV 播放至 EOF 时会提前冲刷音频环形缓冲（导致末尾 0.5~0.8s 被剪切）。
--- 运行期在临时 WAV 副本尾部补 1.1 秒静音（绝不改动原文件），让语音完整播完不截断。
local function ensure_padded_wav(realPath, padSeconds)
    if not realPath or not string.match(string.lower(realPath), "%.wav$") then
        return realPath
    end
    if state.paddedWavCache[realPath] then
        local cf = io.open(state.paddedWavCache[realPath], "rb")
        if cf then
            cf:close()
            return state.paddedWavCache[realPath]
        end
    end

    local f = io.open(realPath, "rb")
    if not f then return realPath end
    local data = f:read("*a")
    f:close()
    if not data or #data < 44 or data:sub(1, 4) ~= "RIFF" or data:sub(9, 12) ~= "WAVE" then
        return realPath
    end

    local audioFmt, byteRate, blockAlign, bitsPerSample = 0, 0, 2, 16
    local dataPos, dataSize = nil, nil
    local pos = 13
    local len = #data
    while pos + 7 <= len do
        local cid = data:sub(pos, pos + 3)
        local csize = string.unpack("<I4", data, pos + 4)
        if cid == "fmt " and csize >= 16 and pos + 23 <= len then
            audioFmt = string.unpack("<I2", data, pos + 8)
            byteRate = string.unpack("<I4", data, pos + 16)
            blockAlign = string.unpack("<I2", data, pos + 20)
            bitsPerSample = string.unpack("<I2", data, pos + 22)
        elseif cid == "data" then
            dataPos = pos
            dataSize = csize
        end
        local step = 8 + csize + (csize % 2)
        if step <= 8 then break end
        pos = pos + step
    end

    if not dataPos or (audioFmt ~= 1 and audioFmt ~= 3) or byteRate <= 0 then
        return realPath
    end
    if blockAlign <= 0 then blockAlign = 2 end

    local padBytes = math.floor(byteRate * (padSeconds or 1.1))
    padBytes = padBytes - (padBytes % blockAlign)
    if padBytes <= 0 then return realPath end

    local silenceByte = (audioFmt == 1 and bitsPerSample == 8) and "\128" or "\0"
    local silence = string.rep(silenceByte, padBytes)
    local dataStart = dataPos + 8
    local dataEnd = math.min(len, dataStart + dataSize - 1)
    local actualData = data:sub(dataStart, dataEnd)
    local trailing = (dataEnd < len) and data:sub(dataEnd + 1) or ""
    local newDataSize = #actualData + padBytes
    local padOdd = ((newDataSize % 2) == 1) and "\0" or ""

    local bodyAfterRiffSize = data:sub(9, dataPos + 3)
        .. string.pack("<I4", newDataSize)
        .. actualData
        .. silence
        .. padOdd
        .. trailing
    local outBytes = "RIFF" .. string.pack("<I4", #bodyAfterRiffSize) .. bodyAfterRiffSize

    local outPath = realPath .. ".pad.wav"
    local wf = io.open(outPath, "wb")
    if not wf then return realPath end
    wf:write(outBytes)
    wf:close()
    state.paddedWavCache[realPath] = outPath
    return outPath
end

local function reset_media()
    if Conn.IsValid(state.videoPlayer) then pcall(function() state.videoPlayer:Close() end) end
    if Conn.IsValid(state.audioPlayer) then pcall(function() state.audioPlayer:Close() end) end
    if Conn.IsValid(state.bgmPlayer) then pcall(function() state.bgmPlayer:Close() end) end
    if Conn.IsValid(state.bgm2Player) then pcall(function() state.bgm2Player:Close() end) end
    cleanup_padded_wavs()
    Pak.CleanupMedia()
    state.worldAddr = 0
    state.videoPlayer = nil
    state.videoTexture = nil
    state.videoSound = nil
    state.audioPlayer = nil
    state.audioSound = nil
    state.bgmPlayer = nil
    state.bgmSound = nil
    state.currentBgmPath = nil
    state.bgm2Player = nil
    state.bgm2Sound = nil
    state.currentBgm2Path = nil
end

Hooks.OnMapLoaded(function() reset_media() end)
Hooks.OnGameStateReady(function() reset_media() end)

local function current_world_addr()
    local w = Conn.GetWorld()
    if not Conn.IsValid(w) then return 0 end
    local ok, addr = pcall(function() return w:GetAddress() end)
    return ok and addr or 0
end

local IDENTITY_TRANSFORM = {
    Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 },
    Translation = { X = 0.0, Y = 0.0, Z = 0.0 },
    Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
}

local function create_rooted_sound_component(pc, msCls, fallbackName)
    if Conn.IsValid(pc) then
        local okA, comp = pcall(function()
            return pc:AddComponentByClass(msCls, false, IDENTITY_TRANSFORM, false)
        end)
        if okA and Conn.IsValid(comp) then
            return comp, true
        end
    end
    local outer = Conn.IsValid(pc) and pc or Conn.GetGameInstance()
    local comp = StaticConstructObject(msCls, outer, FName(fallbackName))
    if Conn.IsValid(comp) then
        pcall(function() comp:RegisterComponent() end)
    end
    return comp, false
end

local function ensure_video_pipeline()
    local addr = current_world_addr()
    if addr == 0 then return false end
    if addr ~= state.worldAddr then
        reset_media()
        state.worldAddr = addr
    end
    if Conn.IsValid(state.videoPlayer) and Conn.IsValid(state.videoTexture) then
        return true
    end

    local pc = Conn.GetPlayerController()
    local outer = Conn.IsValid(pc) and pc or Conn.GetGameInstance()
    local mpCls = Conn.StaticFind("/Script/MediaAssets.MediaPlayer")
    local mtCls = Conn.StaticFind("/Script/MediaAssets.MediaTexture")
    local msCls = Conn.StaticFind("/Script/MediaAssets.MediaSoundComponent")
    if not Conn.IsValid(outer) or not Conn.IsValid(mpCls) or not Conn.IsValid(mtCls) then
        Log.Error("Media", "MediaAssets classes not found")
        return false
    end

    local ok, err = pcall(function()
        local ms = nil
        local rooted = false
        if Conn.IsValid(msCls) and Conn.IsValid(pc) then
            ms, rooted = create_rooted_sound_component(pc, msCls, "PF_VideoSound")
        end
        local mpOuter = Conn.IsValid(ms) and ms or outer
        local mp = StaticConstructObject(mpCls, mpOuter, FName("PF_VideoPlayer"))
        local mt = StaticConstructObject(mtCls, mpOuter, FName("PF_VideoTexture"))
        mt:SetMediaPlayer(mp)
        mt:UpdateResource()

        if Conn.IsValid(ms) then
            pcall(function() ms.MediaPlayer = mp end)
            ms:SetMediaPlayer(mp)
            pcall(function() ms:Start() end)
        end

        state.videoPlayer = mp
        state.videoTexture = mt
        state.videoSound = ms
        local propOk = Conn.IsValid(ms) and pcall(function() return Conn.IsValid(ms.MediaPlayer) end)
        Log.Info("Media", "Video pipeline ready (AddComponentByClass=" .. tostring(rooted) .. ", MediaPlayerProp=" .. tostring(propOk) .. ")")
    end)

    if not ok then
        Log.Error("Media", "Failed to build video pipeline: " .. tostring(err))
        return false
    end
    return true
end

local function ensure_audio_pipeline()
    local addr = current_world_addr()
    if addr == 0 then return false end
    if addr ~= state.worldAddr then
        reset_media()
        state.worldAddr = addr
    end
    if Conn.IsValid(state.audioPlayer) and Conn.IsValid(state.audioSound) then
        return true
    end

    local pc = Conn.GetPlayerController()
    local outer = Conn.IsValid(pc) and pc or Conn.GetGameInstance()
    local mpCls = Conn.StaticFind("/Script/MediaAssets.MediaPlayer")
    local msCls = Conn.StaticFind("/Script/MediaAssets.MediaSoundComponent")
    if not Conn.IsValid(outer) or not Conn.IsValid(mpCls) or not Conn.IsValid(msCls) then
        Log.Error("Media", "MediaSoundComponent or MediaPlayer not found")
        return false
    end

    local ok, err = pcall(function()
        local ms, rooted = create_rooted_sound_component(pc, msCls, "PF_AudioSound")
        local mp = StaticConstructObject(mpCls, Conn.IsValid(ms) and ms or outer, FName("PF_AudioPlayer"))
        pcall(function() ms.MediaPlayer = mp end)
        ms:SetMediaPlayer(mp)
        pcall(function() ms:Start() end)
        state.audioPlayer = mp
        state.audioSound = ms
        local okProp, propValid = pcall(function() return Conn.IsValid(ms.MediaPlayer) end)
        Log.Info("Media", "Audio pipeline ready (AddComponentByClass=" .. tostring(rooted) .. ", MediaPlayerProp=" .. tostring(okProp and propValid) .. ")")
    end)

    if not ok then
        Log.Error("Media", "Failed to build audio pipeline: " .. tostring(err))
        return false
    end
    return true
end

--- 播放本地或 pak:// 加密 .mp4 视频，并绑定到目标 UImage 控件（无需虚幻引擎烘焙）
function Media.PlayVideoOnImage(targetImage, mp4Path, looping)
    if not Conn.IsValid(targetImage) or not mp4Path or mp4Path == "" then return false end
    if not ensure_video_pipeline() then return false end

    local realPath = Pak.IsPakPath(mp4Path) and Pak.MaterializeMedia(mp4Path) or mp4Path
    if not realPath then return false end

    local ok, err = pcall(function()
        state.videoPlayer:Close()
        state.videoPlayer:SetLooping(looping == true)
        pcall(function() state.videoPlayer.PlayOnOpen = true end)
        targetImage:SetBrushResourceObject(state.videoTexture)
        state.videoPlayer:OpenFile(realPath)
        state.videoPlayer:Play()
    end)
    if not ok then
        Log.Error("Media", "PlayVideoOnImage failed: " .. tostring(err))
        return false
    end
    Log.Info("Media", "Playing video: " .. mp4Path)
    return true
end

function Media.StopVideo()
    if Conn.IsValid(state.videoPlayer) then
        pcall(function() state.videoPlayer:Close() end)
    end
end

function Media.IsVideoPlaying()
    if not Conn.IsValid(state.videoPlayer) then return false end
    local ok, playing = pcall(function() return state.videoPlayer:IsPlaying() end)
    return ok and playing == true
end

--- 播放本地或 pak:// 加密配音/音频文件 (.wav / .mp3 / .m4a)
function Media.PlayAudio(audioPath, looping)
    if not audioPath or audioPath == "" then return false end
    if not ensure_audio_pipeline() then return false end

    local realPath = Pak.IsPakPath(audioPath) and Pak.MaterializeMedia(audioPath) or audioPath
    if not realPath then return false end
    if not looping then
        realPath = ensure_padded_wav(realPath, 1.1)
    end

    local ok, err = pcall(function()
        state.audioPlayer:Close()
        state.audioPlayer:SetLooping(looping == true)
        pcall(function() state.audioPlayer.PlayOnOpen = true end)
        state.audioPlayer:OpenFile(realPath)
        state.audioPlayer:Play()
    end)
    if not ok then
        Log.Error("Media", "PlayAudio failed: " .. tostring(err))
        return false
    end
    Log.Info("Media", "Playing audio: " .. audioPath)
    return true
end

function Media.StopAudio()
    if Conn.IsValid(state.audioPlayer) then
        pcall(function() state.audioPlayer:Close() end)
    end
end

local function ensure_bgm_pipeline()
    local addr = current_world_addr()
    if addr == 0 then return false end
    if addr ~= state.worldAddr then
        reset_media()
        state.worldAddr = addr
    end
    if Conn.IsValid(state.bgmPlayer) and Conn.IsValid(state.bgmSound) then
        return true
    end

    local pc = Conn.GetPlayerController()
    local outer = Conn.IsValid(pc) and pc or Conn.GetGameInstance()
    local mpCls = Conn.StaticFind("/Script/MediaAssets.MediaPlayer")
    local msCls = Conn.StaticFind("/Script/MediaAssets.MediaSoundComponent")
    if not Conn.IsValid(outer) or not Conn.IsValid(mpCls) or not Conn.IsValid(msCls) then
        Log.Error("Media", "MediaSoundComponent or MediaPlayer not found for BGM")
        return false
    end

    local ok, err = pcall(function()
        local ms, rooted = create_rooted_sound_component(pc, msCls, "PF_BgmSound")
        local mp = StaticConstructObject(mpCls, Conn.IsValid(ms) and ms or outer, FName("PF_BgmPlayer"))
        pcall(function() ms.MediaPlayer = mp end)
        ms:SetMediaPlayer(mp)
        pcall(function() ms:Start() end)
        state.bgmPlayer = mp
        state.bgmSound = ms
        local okProp, propValid = pcall(function() return Conn.IsValid(ms.MediaPlayer) end)
        Log.Info("Media", "BGM pipeline ready (AddComponentByClass=" .. tostring(rooted) .. ", MediaPlayerProp=" .. tostring(okProp and propValid) .. ")")
    end)

    if not ok then
        Log.Error("Media", "Failed to build BGM pipeline: " .. tostring(err))
        return false
    end
    return true
end

--- 播放本地或 pak:// 加密 CG 背景音频/环境音（独立音轨，可与角色台词配音同时混音播放）
function Media.PlayBgm(audioPath, looping)
    if not audioPath or audioPath == "" then
        Media.StopBgm()
        return false
    end
    if not ensure_bgm_pipeline() then return false end

    local shouldLoop = (looping ~= false)
    -- 若相邻 CG 节点使用同一首背景音频且正在播放，则无缝续播不重头打断
    if state.currentBgmPath == audioPath and Conn.IsValid(state.bgmPlayer) then
        local okP, playing = pcall(function() return state.bgmPlayer:IsPlaying() end)
        if okP and playing == true then
            pcall(function() state.bgmPlayer:SetLooping(shouldLoop) end)
            return true
        end
    end

    local realPath = Pak.IsPakPath(audioPath) and Pak.MaterializeMedia(audioPath) or audioPath
    if not realPath then return false end
    if not shouldLoop then
        realPath = ensure_padded_wav(realPath, 1.1)
    end

    local ok, err = pcall(function()
        state.bgmPlayer:Close()
        state.bgmPlayer:SetLooping(shouldLoop)
        pcall(function() state.bgmPlayer.PlayOnOpen = true end)
        state.bgmPlayer:OpenFile(realPath)
        state.bgmPlayer:Play()
    end)
    if not ok then
        Log.Error("Media", "PlayBgm failed: " .. tostring(err))
        return false
    end
    state.currentBgmPath = audioPath
    Log.Info("Media", string.format("Playing CG BGM (loop=%s): %s", tostring(shouldLoop), audioPath))
    return true
end

function Media.StopBgm()
    if Conn.IsValid(state.bgmPlayer) then
        pcall(function() state.bgmPlayer:Close() end)
    end
    state.currentBgmPath = nil
end

local function ensure_bgm2_pipeline()
    local addr = current_world_addr()
    if addr == 0 then return false end
    if addr ~= state.worldAddr then
        reset_media()
        state.worldAddr = addr
    end
    if Conn.IsValid(state.bgm2Player) and Conn.IsValid(state.bgm2Sound) then
        return true
    end

    local pc = Conn.GetPlayerController()
    local outer = Conn.IsValid(pc) and pc or Conn.GetGameInstance()
    local mpCls = Conn.StaticFind("/Script/MediaAssets.MediaPlayer")
    local msCls = Conn.StaticFind("/Script/MediaAssets.MediaSoundComponent")
    if not Conn.IsValid(outer) or not Conn.IsValid(mpCls) or not Conn.IsValid(msCls) then
        Log.Error("Media", "MediaSoundComponent or MediaPlayer not found for BGM2")
        return false
    end

    local ok, err = pcall(function()
        local ms, rooted = create_rooted_sound_component(pc, msCls, "PF_Bgm2Sound")
        local mp = StaticConstructObject(mpCls, Conn.IsValid(ms) and ms or outer, FName("PF_Bgm2Player"))
        pcall(function() ms.MediaPlayer = mp end)
        ms:SetMediaPlayer(mp)
        pcall(function() ms:Start() end)
        state.bgm2Player = mp
        state.bgm2Sound = ms
        local okProp, propValid = pcall(function() return Conn.IsValid(ms.MediaPlayer) end)
        Log.Info("Media", "BGM2 pipeline ready (AddComponentByClass=" .. tostring(rooted) .. ", MediaPlayerProp=" .. tostring(okProp and propValid) .. ")")
    end)

    if not ok then
        Log.Error("Media", "Failed to build BGM2 pipeline: " .. tostring(err))
        return false
    end
    return true
end

--- 第二路独立背景音/环境音轨（可与 bgm + 角色配音三轨同时混音播放）
function Media.PlayBgm2(audioPath, looping)
    if not audioPath or audioPath == "" then
        Media.StopBgm2()
        return false
    end
    if not ensure_bgm2_pipeline() then return false end

    local shouldLoop = (looping ~= false)
    if state.currentBgm2Path == audioPath and Conn.IsValid(state.bgm2Player) then
        local okP, playing = pcall(function() return state.bgm2Player:IsPlaying() end)
        if okP and playing == true then
            pcall(function() state.bgm2Player:SetLooping(shouldLoop) end)
            return true
        end
    end

    local realPath = Pak.IsPakPath(audioPath) and Pak.MaterializeMedia(audioPath) or audioPath
    if not realPath then return false end
    if not shouldLoop then
        realPath = ensure_padded_wav(realPath, 1.1)
    end

    local ok, err = pcall(function()
        state.bgm2Player:Close()
        state.bgm2Player:SetLooping(shouldLoop)
        pcall(function() state.bgm2Player.PlayOnOpen = true end)
        state.bgm2Player:OpenFile(realPath)
        state.bgm2Player:Play()
    end)
    if not ok then
        Log.Error("Media", "PlayBgm2 failed: " .. tostring(err))
        return false
    end
    state.currentBgm2Path = audioPath
    Log.Info("Media", string.format("Playing CG BGM2 (loop=%s): %s", tostring(shouldLoop), audioPath))
    return true
end

function Media.StopBgm2()
    if Conn.IsValid(state.bgm2Player) then
        pcall(function() state.bgm2Player:Close() end)
    end
    state.currentBgm2Path = nil
end

function Media.StopAll()
    Media.StopVideo()
    Media.StopAudio()
    Media.StopBgm()
    Media.StopBgm2()
    cleanup_padded_wavs()
    Pak.CleanupMedia()
end

function Media.GetVideoTexture()
    return state.videoTexture
end

return Media
