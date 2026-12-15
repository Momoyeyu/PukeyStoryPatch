local PF = require("PukeyFramework")

-- Optional cross-Lua-state client; standalone StoryPatch remains functional without it.
do
    local path = "ue4ss/Mods/PukeyModManager/Scripts/client.lua"
    local f = io.open(path, "rb")
    if f then
        f:close()
        local ok, client = pcall(dofile, path)
        if ok and type(client) == "table" then
            client.Init(PF)
            PF.ModManager = client
        else
            PF.Log.Warn("StoryPatch", "Mod Manager client could not load: " .. tostring(client))
        end
    end
end

PF.Log.Info("StoryPatch", "=== PukeyStoryPatch v0.4.0 (JSON Story Graph + Mod Manager) Initializing ===")

local cfg = require("config.patch_config")

-- 解析本模组根目录，挂载加密资源包 story_data.pukeypak
local function get_mod_root()
    local info = debug.getinfo(1, "S")
    local src = (info and info.source or ""):gsub("^@", ""):gsub("\\", "/")
    local modRoot = src:match("^(.*)/Scripts/")
    return modRoot or "ue4ss/Mods/PukeyStoryPatch"
end

local MOD_ROOT = get_mod_root()
local ASSETS_ROOT = MOD_ROOT .. "/assets_src/"
local DISABLED_FILE = MOD_ROOT .. "/.story_patch_disabled"

local function file_exists(path)
    local f = io.open(path, "rb")
    if f then
        f:close()
        return true
    end
    return false
end

local function has_story_resources()
    if cfg.pakFile and file_exists(MOD_ROOT .. "/" .. cfg.pakFile) then
        return true
    end
    return file_exists(ASSETS_ROOT .. "story_040.json")
end

local storyResourcesAvailable = has_story_resources()
-- 资源缺失或用户上次选择关闭时，模组仍可安全加载，但不会注册任何补丁功能。
local patchEnabled = storyResourcesAvailable and not file_exists(DISABLED_FILE)

if cfg.pakFile and cfg.pakKey and file_exists(MOD_ROOT .. "/" .. cfg.pakFile) then
    PF.Pak.Mount(MOD_ROOT .. "/" .. cfg.pakFile, cfg.pakKey)
end

local function resolve_path(p)
    if not p or p == "" then return "" end
    if PF.Pak.IsPakPath(p) then
        return p
    end
    if string.match(p, "^[A-Za-z]:[/\\]") then
        return p:gsub("\\", "/")
    end
    return ASSETS_ROOT .. p:gsub("\\", "/")
end

-- 解析配置里的图片替换路径
for _, rep in ipairs(cfg.replaceImages or {}) do
    rep.file = resolve_path(rep.file)
end

-- 加载 040 结束后无缝衔接的 JSON 线性/多结局剧情图（启用时按需加载）。
local loadedStoryGraph = nil
local postEventContinuations = {}
local graphCfg = cfg.postEventStoryGraph

local function ensure_story_graph_loaded()
    if loadedStoryGraph or not graphCfg or graphCfg.enabled == false or not graphCfg.graphFile then
        return loadedStoryGraph ~= nil
    end
    postEventContinuations = {}
    local gPath = resolve_path(graphCfg.graphFile)
    loadedStoryGraph = PF.Story.LoadGraph(gPath, resolve_path)
    if loadedStoryGraph then
        postEventContinuations = {
            {
                enabled = true,
                targetPattern = graphCfg.targetPattern or "T_EVENT_040_040",
                onFinished = function()
                    PF.Log.Info("StoryPatch", "Starting 040 JSON Story Graph continuation")
                    PF.Story.PlayGraph(loadedStoryGraph)
                end,
            },
        }
    end
    return loadedStoryGraph ~= nil
end

if patchEnabled then
    ensure_story_graph_loaded()
    if graphCfg and graphCfg.forceCgFit ~= nil then
        PF.Story.SetGlobalFitOverride(graphCfg.forceCgFit)
    end
    PF.Story.SetPostEventContinuations(postEventContinuations)
    PF.Story.SetImageReplacements(cfg.replaceImages or {})
else
    PF.Story.SetPostEventContinuations({})
    PF.Story.SetImageReplacements({})
    if not storyResourcesAvailable then
        PF.Log.Warn("StoryPatch", "Story resources not found; patch features are disabled. Add story_data.pukeypak or assets_src/story_040.json, then press F12.")
    end
end

-- ============================================================
-- 标题页可点击图片 + 「用户须知」弹窗
-- ============================================================
local NOTICE_DISMISSED_FILE = MOD_ROOT .. "/.notice_dismissed"

local function is_notice_permanently_dismissed()
    local f = io.open(NOTICE_DISMISSED_FILE, "rb")
    if f then
        f:close()
        return true
    end
    return false
end

local function mark_notice_permanently_dismissed()
    local f = io.open(NOTICE_DISMISSED_FILE, "wb")
    if f then
        f:write("dismissed=1\n")
        f:close()
    end
end

local titleUI = {
    worldAddr = 0,
    widget = nil,
    bannerBtn = nil,
    wasPressed = false,
    built = false,
    scale = 1.0,
    dismissed = is_notice_permanently_dismissed(),
}

local patchUnloaded = false
local noticePanel

local function clear_title_banner_refs()
    titleUI.worldAddr = 0
    titleUI.widget = nil
    titleUI.bannerBtn = nil
    titleUI.wasPressed = false
    titleUI.built = false
    titleUI.scale = 1.0
end

local function destroy_title_banner()
    local world = PF.Conn.GetWorld()
    local okA, curAddr = pcall(function() return PF.Conn.IsValid(world) and world:GetAddress() or 0 end)
    -- 仅在同地图内才调用 UMG 隐藏/移除；跨图时旧 World 的控件已由引擎销毁，直接清引用避免闪退
    if okA and curAddr ~= 0 and curAddr == titleUI.worldAddr and PF.Conn.IsValid(titleUI.widget) then
        pcall(function() titleUI.widget:SetVisibility(1) end)
        pcall(function() titleUI.widget:RemoveFromParent() end)
    end
    clear_title_banner_refs()
end

local function unlock_title_input()
    local pc = PF.Conn.GetPlayerController()
    local wbl = PF.Conn.StaticFind("/Script/UMG.Default__WidgetBlueprintLibrary")
    if PF.Conn.IsValid(pc) then
        pcall(function()
            pc.bShowMouseCursor = true
            pc.DefaultMouseCursor = 1
            pc.CurrentMouseCursor = 1
        end)
        if PF.Conn.IsValid(wbl) then
            pcall(function() wbl:SetInputMode_GameAndUIEx(pc, nil, 0, false, false) end)
        end
    end
end

local function close_notice(permanent)
    if permanent then
        mark_notice_permanently_dismissed()
        PF.Log.Info("StoryPatch", "User chose 'Don't show again'; saved .notice_dismissed")
    end
    titleUI.dismissed = true
    destroy_title_banner()
    if noticePanel then
        noticePanel:SetVisible(false)
    end
    unlock_title_input()
end

local function hide_notice_only()
    -- 点击右上角 × 或按 ESC 时仅退回初始图片界面，仍拦截开始游戏，必须点击下方「同意/熟知」按钮才放行
    if noticePanel then
        noticePanel:SetVisible(false)
    end
    if PF.Conn.IsValid(titleUI.bannerBtn) then
        pcall(function() titleUI.bannerBtn:SetVisibility(0) end)
    end
end

local function open_notice()
    if patchUnloaded or titleUI.dismissed or titleUI.openingNotice or (noticePanel and noticePanel.visible) then
        return
    end
    titleUI.openingNotice = true
    -- 保持底层全屏遮罩拦截标题页按钮，仅隐藏图片按钮本身并弹出用户须知
    if PF.Conn.IsValid(titleUI.bannerBtn) then
        pcall(function() titleUI.bannerBtn:SetVisibility(1) end)
    end
    if noticePanel then
        noticePanel:SetVisible(true)
    end
    titleUI.openingNotice = false
end

local function load_notice_text()
    local tbCfg = cfg.titleBanner or {}
    local title = tbCfg.noticeTitle or "非官方补丁 · 用户须知"
    local body  = tbCfg.noticeBody or ""
    local noticeFile = MOD_ROOT .. "/" .. (tbCfg.noticeFile or "notice.txt")
    local f = io.open(noticeFile, "rb")
    if f then
        local raw = f:read("*a")
        f:close()
        if raw and #raw > 0 then
            -- 去掉记事本可能附加的 UTF-8 BOM 并统一换行符
            raw = raw:gsub("^\239\187\191", ""):gsub("\r\n", "\n"):gsub("\r", "\n")
            local firstLine, rest = raw:match("^([^\n]*)\n?(.*)$")
            local customTitle = firstLine and (
                firstLine:match("^标题：(.+)$")
                or firstLine:match("^标题:(.+)$")
                or firstLine:match("^TITLE:(.+)$")
            )
            if customTitle and customTitle ~= "" then
                title = customTitle:match("^%s*(.-)%s*$")
                body  = (rest or ""):gsub("^\n+", "")
            else
                body = raw
            end
        end
    end
    return title, body
end

local noticeTitleText, noticeBodyText = load_notice_text()

local function decline_and_unload_mod()
    PF.Log.Info("StoryPatch", "User declined agreement -> unloading PukeyStoryPatch for this session (restart game to use again)")
    patchUnloaded = true
    patchEnabled = false
    loadedStoryGraph = nil
    titleUI.dismissed = true
    -- 清空全部图片替换、040 剧情接管与加密包挂载，彻底回归原版游戏流程
    pcall(function() PF.Story.SetImageReplacements({}) end)
    pcall(function() PF.Story.SetPostEventContinuations({}) end)
    pcall(function() PF.Story.SetGlobalFitOverride(nil) end)
    pcall(function() PF.Media.StopAll() end)
    -- 保留轻量标题轮询（patchUnloaded 时直接返回），允许之后用 F12 重新开启。
    destroy_title_banner()
    if noticePanel then
        noticePanel:SetVisible(false)
    end
    unlock_title_input()
end

noticePanel = PF.UI.CreateInGamePanel("PukeyStoryNotice", function(p)
    local tbCfg = cfg.titleBanner or {}
    p:AddText(noticeBodyText, 11, PF.UI.Colors.TextLight, 4, 8)
    p:AddButton(tbCfg.closeLabel or "我已阅读并同意 / 开始游戏", "", function()
        PF.Log.Info("StoryPatch", "Notice agree button clicked")
        close_notice(false)
    end)
    p:AddButton(tbCfg.dontShowAgainLabel or "已熟知，不再显示", "", function()
        PF.Log.Info("StoryPatch", "Notice 'don't show again' button clicked")
        close_notice(true)
    end)
    p:AddButton(tbCfg.declineLabel or "不同意（本次卸载本补丁）", "", function()
        decline_and_unload_mod()
    end)
end, {
    title = noticeTitleText,
    center = true,
    x = 0,
    y = 0,
    width = 560,
    height = 500,
    angle = 0.0,
})

local function persist_patch_enabled(enabled)
    if enabled then
        pcall(os.remove, DISABLED_FILE)
        return
    end
    local f = io.open(DISABLED_FILE, "wb")
    if f then
        f:write("disabled=1\n")
        f:close()
    end
end

local function set_patch_enabled(enabled)
    if enabled then
        storyResourcesAvailable = has_story_resources()
        if not storyResourcesAvailable then
            PF.Log.Error("StoryPatch", "Cannot enable: story_data.pukeypak or assets_src/story_040.json is missing.")
            return false
        end
    end

    patchEnabled = enabled
    patchUnloaded = false
    persist_patch_enabled(enabled)

    if enabled then
        titleUI.dismissed = is_notice_permanently_dismissed()
        ensure_story_graph_loaded()
        if graphCfg and graphCfg.forceCgFit ~= nil then
            PF.Story.SetGlobalFitOverride(graphCfg.forceCgFit)
        end
        PF.Story.SetPostEventContinuations(postEventContinuations)
        PF.Story.SetImageReplacements(cfg.replaceImages or {})
        PF.Log.Info("StoryPatch", "Patch ENABLED (visual manager / standalone F12; state saved)")
    else
        -- 只清空本模组的声明式规则，不卸载共享框架或其他模组。
        PF.Story.SetPostEventContinuations({})
        PF.Story.SetImageReplacements({})
        PF.Story.SetGlobalFitOverride(nil)
        destroy_title_banner()
        if noticePanel then noticePanel:SetVisible(false) end
        if PF.Story.IsGraphActive() then
            -- 当前自定义剧情继续安全播完；保持剧情输入控制，不再触发新的替换或接管。
            PF.Log.Warn("StoryPatch", "Patch DISABLED; the active custom story will finish safely before returning to the original game.")
        else
            unlock_title_input()
            PF.Media.StopAll()
            PF.Log.Info("StoryPatch", "Patch DISABLED (F12 toggles; state saved)")
        end
    end
    return true
end

local function toggle_patch()
    set_patch_enabled(not patchEnabled)
end

if PF.ModManager then
    local ok, err = PF.ModManager.Register({
        id = "PukeyStoryPatch",
        name = "Fam's Love 剧情补丁",
        version = "0.4.0",
        description = "040 后续剧情、事件图片替换与标题页扩展内容。",
        isEnabled = function() return patchEnabled end,
        setEnabled = function(enabled) return set_patch_enabled(enabled) end,
        getDetail = function()
            if not storyResourcesAvailable then
                return "缺少剧情资源，请安装 story_data.pukeypak"
            end
            return "剧情资源已就绪"
        end,
    })
    if not ok then
        PF.Log.Warn("StoryPatch", "Mod Manager registration failed: " .. tostring(err))
    end
end

local function is_title_screen()
    local world = PF.Conn.GetWorld()
    if not PF.Conn.IsValid(world) then return false end
    local wName = world:GetFullName()
    if string.find(wName, "LV_Sandbox_MainGame", 1, true) then
        return false
    end
    if string.find(wName, "Boot", 1, true) or string.find(wName, "Title", 1, true) then
        return true
    end
    return false
end

local function ensure_title_banner()
    if not patchEnabled or patchUnloaded then return end
    local tbCfg = cfg.titleBanner
    if not tbCfg or tbCfg.enabled == false then return end
    if titleUI.dismissed then return end
    if not is_title_screen() then
        if titleUI.built then destroy_title_banner() end
        return
    end

    local world = PF.Conn.GetWorld()
    local pc = PF.Conn.GetPlayerController()
    if not PF.Conn.IsValid(world) or not PF.Conn.IsValid(pc) then return end

    local okA, addr = pcall(function() return world:GetAddress() end)
    if not okA or addr == 0 then return end
    local viewport = PF.UI.GetViewportMetrics(world)
    if titleUI.built and titleUI.worldAddr == addr and PF.Conn.IsValid(titleUI.widget) then
        if math.abs((titleUI.scale or 1.0) - viewport.scale) > 0.001 then
            destroy_title_banner()
        else
            return
        end
    end

    destroy_title_banner()

    local wbl = PF.Conn.StaticFind("/Script/UMG.Default__WidgetBlueprintLibrary")
    local uwCls = PF.Conn.StaticFind("/Script/UMG.UserWidget")
    local treeCls = PF.Conn.StaticFind("/Script/UMG.WidgetTree")
    if not PF.Conn.IsValid(wbl) or not PF.Conn.IsValid(uwCls) or not PF.Conn.IsValid(treeCls) then return end

    local imgPath = resolve_path(tbCfg.image)
    local tex = PF.Assets.LoadTextureFromFile(imgPath, true)
    if not PF.Conn.IsValid(tex) then return end

    local ok, err = pcall(function()
        local w = wbl:Create(world, uwCls, pc)
        if not PF.Conn.IsValid(w.WidgetTree) and PF.Conn.IsValid(treeCls) then
            w.WidgetTree = StaticConstructObject(treeCls, w, FName("TitleBannerTree"))
        end
        local tree = w.WidgetTree
        local function mk(clsPath, name)
            local c = PF.Conn.StaticFind(clsPath)
            return StaticConstructObject(c, tree, FName(name))
        end

        local canvas = mk("/Script/UMG.CanvasPanel", "TitleBannerCanvas")
        tree.RootWidget = canvas

        -- 全屏半透明交互拦截层：未阅读并点击同意用户须知前，阻止点击「新游戏 / 继续游戏」与键盘回车绕过
        local blocker = mk("/Script/UMG.Button", "TitleBannerBlocker")
        blocker.IsFocusable = false
        blocker:SetBackgroundColor({ R = 0.0, G = 0.0, B = 0.0, A = 0.55 })
        pcall(function() blocker:SetVisibility(0) end)
        local bSlot = canvas:AddChildToCanvas(blocker)
        if PF.Conn.IsValid(bSlot) then
            bSlot:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 1.0, Y = 1.0 } })
            bSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end

        local btn = mk("/Script/UMG.Button", "TitleBannerBtn")
        btn.IsFocusable = false
        btn:SetBackgroundColor(PF.UI.Colors.Transparent)
        pcall(function() btn:SetCursor(10) end) -- EMouseCursor::Hand

        local texW, texH = 0, 0
        pcall(function()
            texW = tonumber(tex:Blueprint_GetSizeX()) or 0
            texH = tonumber(tex:Blueprint_GetSizeY()) or 0
        end)
        local maxW = tbCfg.maxWidth or 960
        local maxH = tbCfg.maxHeight or 540
        local dispW = tbCfg.width or 360
        local dispH = tbCfg.height or 110
        if texW > 0 and texH > 0 then
            local scale = math.min(maxW / texW, maxH / texH)
            if tbCfg.noUpscale ~= false and scale > 1.0 then
                scale = 1.0
            end
            dispW = math.max(64, math.floor(texW * scale + 0.5))
            dispH = math.max(64, math.floor(texH * scale + 0.5))
        end
        dispW = dispW * viewport.scale
        dispH = dispH * viewport.scale

        local sizeBox = mk("/Script/UMG.SizeBox", "TitleBannerSizeBox")
        sizeBox:SetWidthOverride(dispW)
        sizeBox:SetHeightOverride(dispH)
        pcall(function() sizeBox:SetVisibility(3) end)

        local img = mk("/Script/UMG.Image", "TitleBannerImg")
        img:SetBrushFromTexture(tex, false)
        pcall(function() img:SetVisibility(3) end)
        sizeBox:AddChild(img)
        btn:AddChild(sizeBox)

        local slot = canvas:AddChildToCanvas(btn)
        if PF.Conn.IsValid(slot) then
            if tbCfg.center ~= false then
                slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
                slot:SetAlignment({ X = 0.5, Y = 0.5 })
                slot:SetPosition({ X = (tbCfg.x or 0) * viewport.scale, Y = -20 * viewport.scale })
            else
                slot:SetPosition({ X = (tbCfg.x or 0) * viewport.scale, Y = (tbCfg.y or 28) * viewport.scale })
            end
            slot:SetAutoSize(true)
        end

        w:AddToViewport(8000)
        pcall(function()
            pc.bShowMouseCursor = true
            pc.DefaultMouseCursor = 1
            pc.CurrentMouseCursor = 1
            wbl:SetInputMode_UIOnlyEx(pc, w, 0, false)
        end)

        titleUI.worldAddr = addr
        titleUI.widget = w
        titleUI.bannerBtn = btn
        titleUI.built = true
        titleUI.scale = viewport.scale
        PF.Log.Info("StoryPatch", string.format("Displayed title banner: physical %.0fx%.0f, logical %.0fx%.0f, DPI %.3f, scale %.3f: %s",
            viewport.physicalWidth, viewport.physicalHeight, viewport.width, viewport.height, viewport.dpiScale, viewport.scale, imgPath))
    end)

    if not ok then
        PF.Log.Error("StoryPatch", "Title banner build failed: " .. tostring(err))
        destroy_title_banner()
    end
end

PF.Hooks.OnMapLoaded(function()
    clear_title_banner_refs()
    noticePanel:SetVisible(false)
end)

PF.Values.RegisterTick("PukeyStoryPatch_TitleTick", function()
    if patchUnloaded or not patchEnabled then return end
    ensure_title_banner()
    if not noticePanel.visible and titleUI.built and PF.Conn.IsValid(titleUI.bannerBtn) then
        local okP, pressed = pcall(function() return titleUI.bannerBtn:IsPressed() end)
        if okP then
            if pressed and not titleUI.wasPressed then
                titleUI.wasPressed = true
                open_notice()
            elseif not pressed then
                titleUI.wasPressed = false
            end
        end
    end
end)

-- 标题页图片点击已由 PukeyStoryPatch_TitleTick 单线程 IsPressed() 统一处理，不再重复绑定 LMB 避免并发重入竞态
local lastStoryEscAt = 0

local function minimize_game_window()
    PF.Log.Info("StoryPatch", "Double-ESC detected during CG story -> posting native WM_SYSCOMMAND SC_MINIMIZE")
    PF.Story.RestoreCursor(true)
    local function do_min()
        -- 使用原生 PostMessage(WM_SYSCOMMAND=0x0112, SC_MINIMIZE=0xF020) 模拟正常最小化消息，
        -- 让 UE5 正确走完最小化/恢复全屏状态机，点任务栏图标即可完美回到全屏！
        local cmd = 'powershell -NoProfile -WindowStyle Hidden -Command "'
            .. "Add-Type -Name W -Namespace PF -MemberDefinition '[DllImport(\\\"user32.dll\\\")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);'; "
            .. "$p = Get-Process -Name 'PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping' -ErrorAction SilentlyContinue | Select-Object -First 1; "
            .. "if ($p -and $p.MainWindowHandle -ne [IntPtr]::Zero) { [PF.W]::PostMessage($p.MainWindowHandle, 0x0112, [IntPtr]0xF020, [IntPtr]::Zero) | Out-Null }"
            .. '"'
        pcall(os.execute, cmd)
    end
    if ExecuteAsync then
        ExecuteAsync(do_min)
    else
        do_min()
    end
end

if Key.ESCAPE ~= nil then
    PF.Gameplay.BindKey(Key.ESCAPE, {}, "StoryPatch_CloseNotice", function()
        if patchUnloaded then return end
        if noticePanel.visible then
            hide_notice_only()
        elseif PF.Story.IsGraphActive() then
            local now = os.clock()
            if (now - lastStoryEscAt) <= 0.55 then
                lastStoryEscAt = 0
                minimize_game_window()
            else
                lastStoryEscAt = now
                PF.Story.RestoreCursor()
            end
        end
    end)
end

-- 快捷键：空格 / 回车推进 JSON 剧情图下一句，F7 随时预览测试剧情图
if Key.SPACE ~= nil then
    PF.Gameplay.BindKey(Key.SPACE, {}, "StoryPatch_NextSpace", function()
        if not patchUnloaded and (patchEnabled or PF.Story.IsGraphActive()) then PF.Story.NextStep() end
    end)
end
if Key.RETURN ~= nil then
    PF.Gameplay.BindKey(Key.RETURN, {}, "StoryPatch_NextEnter", function()
        if not patchUnloaded and (patchEnabled or PF.Story.IsGraphActive()) then PF.Story.NextStep() end
    end)
end
if Key.F7 ~= nil then
    PF.Gameplay.BindKey(Key.F7, {}, "StoryPatch_Preview", function()
        if patchEnabled and not patchUnloaded and loadedStoryGraph then
            PF.Story.PlayGraph(loadedStoryGraph)
        end
    end)
end
if Key.F9 ~= nil then
    PF.Gameplay.BindKey(Key.F9, {}, "StoryPatch_CycleFit", function()
        if patchEnabled and not patchUnloaded then PF.Story.CycleGlobalFitOverride() end
    end)
end
-- 有统一管理器时 F12 用于打开管理页；独立安装时保留旧的直接开关作为后备。
if not PF.ModManager and Key.F12 ~= nil then
    PF.Gameplay.BindKey(Key.F12, {}, "StoryPatch_Toggle", toggle_patch)
end

PF.Gameplay.RegisterCommand("psp_toggle", "Toggle PukeyStoryPatch on/off", function()
    toggle_patch()
end)
PF.Gameplay.RegisterCommand("psp_status", "Show PukeyStoryPatch status", function(params, fullCmd, out)
    local msg = string.format("[PukeyStoryPatch] enabled=%s, resources=%s", tostring(patchEnabled), tostring(storyResourcesAvailable))
    print(msg .. "\n")
    if out and out:IsValid() then out:Log(msg) end
end)

PF.Log.Info("StoryPatch", "PukeyStoryPatch v0.4.0 ready! Use the visual Mod Manager (or standalone F12) to toggle; F7 previews the story graph.")
