local Assets  = require("PukeyFramework.core.assets")
local Bacchus = require("PukeyFramework.game.bacchus")
local Conn    = require("PukeyFramework.core.conn")
local Hooks  = require("PukeyFramework.core.hooks")
local Json   = require("PukeyFramework.core.json")
local Log    = require("PukeyFramework.core.log")
local Media  = require("PukeyFramework.core.media")
local Pak    = require("PukeyFramework.core.pak")
local UI     = require("PukeyFramework.core.ui")
local Values = require("PukeyFramework.core.values")

local Story = {}

local image_replacements = {}
local cutscene_overrides = {}
local post_event_rules = {}
local preloaded_paths = {}
local watcher_registered = false
local hooks_registered = false
local cached_sub = nil
local cached_choice_class = nil
local last_cutscene_res = ""

-- ============================================================
-- 通用原生工具函数
-- ============================================================
local function find_game_font()
    local fonts = Conn.FindAll("Font")
    for _, f in ipairs(fonts) do
        if Conn.IsValid(f) and not string.find(f:GetFullName(), "Default__", 1, true) then
            if string.find(f:GetFullName(), "/Game/", 1, true) then
                return f
            end
        end
    end
    return nil
end

local function style_text(tb, text, size, color, fontObj)
    if fontObj and Conn.IsValid(fontObj) then
        pcall(function() tb.Font.FontObject = fontObj end)
    end
    if size then pcall(function() tb.Font.Size = size end) end
    if color then pcall(function() tb:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 }) end) end
    if text ~= nil then pcall(function() tb:SetText(FText(tostring(text))) end) end
end

local function set_native_dialogue(dlgSub, visible, text, speaker, style, textSpeed)
    if not Conn.IsValid(dlgSub) then return false end
    if visible then
        local okId, newId = pcall(function() return dlgSub:AllocateDialogueRequestId() end)
        local reqId = (okId and type(newId) == "number" and newId > 0) and newId or 1
        pcall(function()
            dlgSub:ChangeCurrentDialogueForRequest({
                Text = FText(tostring(text or "")),
                RequestID = reqId,
                Speaker = FName(tostring(speaker or "None")),
                Style = tonumber(style) or 0, -- 0=Normal, 1=Shout(大号), 2=Monologue(旁白)
                TextSpeed = tonumber(textSpeed) or 1.0, -- 1.0 = 游戏原生默认出字倍率（跟随玩家设置）
                bIgnoreUserTextSpeed = false,
            })
        end)
        pcall(function() dlgSub:SetDialogueVisible(true, 0.15) end)
    else
        -- 仅清空文本，绝不调用 SetDialogueVisible(false)！
        -- 游戏原版事件脚本默认 bDialogueVisible=true，若设为 false 会导致第二次进入原版剧情时台词机消失。
        pcall(function() dlgSub:ChangeCurrentDialogueText(FText("")) end)
    end
    return true
end

local function set_game_menu_blocked(blocked)
    local sub = Conn.FindFirst("BCS_UserSettingsSubsystem")
    if not Conn.IsValid(sub) then return end
    if blocked then
        pcall(function() sub:AddGameMenuBlock(FName("PukeyStoryGraph")) end)
    else
        pcall(function() sub:RemoveGameMenuBlock(FName("PukeyStoryGraph")) end)
    end
end

local function lock_player_control(locked, focusWidget)
    set_game_menu_blocked(locked == true)
    local pc = Conn.GetPlayerController()
    local wbl = Conn.StaticFind("/Script/UMG.Default__WidgetBlueprintLibrary")
    if not Conn.IsValid(pc) then return end
    if locked then
        pcall(function() pc:ResetIgnoreMoveInput() end)
        pcall(function() pc:ResetIgnoreLookInput() end)
        pcall(function() pc:SetIgnoreMoveInput(true) end)
        pcall(function() pc:SetIgnoreLookInput(true) end)
        pcall(function() pc.bShowMouseCursor = true end)
        pcall(function() pc.DefaultMouseCursor = 1 end) -- EMouseCursor::Default
        pcall(function() pc.CurrentMouseCursor = 1 end) -- EMouseCursor::Default
        if Conn.IsValid(wbl) then
            -- 与游戏原版剧情一致：使用 UIOnlyEx 锁住 ESC 暂停菜单与 3D 移动/视角输入，彻底杜绝剧情中误触 ESC 引发光标消失或 UINav 冲突闪退
            pcall(function() wbl:SetInputMode_UIOnlyEx(pc, focusWidget, 0, false) end)
        end
    else
        pcall(function() pc:ResetIgnoreMoveInput() end)
        pcall(function() pc:ResetIgnoreLookInput() end)
        pcall(function() pc:ResetIgnoreInputFlags() end)
        pcall(function() pc.bShowMouseCursor = false end)
        if Conn.IsValid(wbl) then
            pcall(function() wbl:SetInputMode_GameOnly(pc, false) end)
            -- 显式把 Slate 键盘与鼠标焦点归还给 3D 游戏视口，确保退出剧情后键盘与鼠标视角立刻恢复
            pcall(function() wbl:SetFocusToGameViewport() end)
        end
    end
end

-- ============================================================
-- JSON 线性 / 多结局节点图引擎（无缝延续原版 UBCS_ComicEventWidget 框架）
-- ============================================================
-- ============================================================
-- 地图级持久化对象池（每张地图仅创建一次，避免二次进入时重复 LoadAsset / Create 导致死机）
-- ============================================================
local graph_pool = {
    initialized = false,
    dlgContainer = nil,
    dlgWidget = nil,
    dlgFullName = nil,
    stageWidget = nil,
    stageTree = nil,
    stageCanvas = nil,
    cgImage = nil,
    cgSlot = nil,
    frameImage = nil,
    frameSlot = nil,
    shadowImage = nil,
    shadowSlot = nil,
    dlgSlot = nil,
    clickBtn = nil,
    fallbackTitleTxt = nil,
    flashWidget = nil,
    flashBorder = nil,
    outTexN = nil,
    outTexH = nil,
    usingNativeBtnTex = false,
    texPins = {},
    pinnedPaths = {},
}

local function is_pool_dlg(obj)
    if not Conn.IsValid(obj) or not graph_pool.dlgFullName then return false end
    local ok, fn = pcall(function() return obj:GetFullName() end)
    return ok and fn == graph_pool.dlgFullName
end

local function destroy_graph_pool(refsOnly)
    if not refsOnly then
        for _, w in ipairs({ graph_pool.dlgContainer, graph_pool.dlgWidget, graph_pool.stageWidget, graph_pool.flashWidget }) do
            if Conn.IsValid(w) then
                pcall(function() w:SetVisibility(1) end)
                pcall(function() w:RemoveFromParent() end)
            end
        end
    end
    graph_pool.initialized = false
    graph_pool.dlgContainer = nil
    graph_pool.dlgWidget = nil
    graph_pool.dlgFullName = nil
    graph_pool.stageWidget = nil
    graph_pool.stageTree = nil
    graph_pool.stageCanvas = nil
    graph_pool.cgImage = nil
    graph_pool.cgSlot = nil
    graph_pool.frameImage = nil
    graph_pool.frameSlot = nil
    graph_pool.shadowImage = nil
    graph_pool.shadowSlot = nil
    graph_pool.dlgSlot = nil
    graph_pool.clickBtn = nil
    graph_pool.fallbackTitleTxt = nil
    graph_pool.flashWidget = nil
    graph_pool.flashBorder = nil
    graph_pool.outTexN = nil
    graph_pool.outTexH = nil
    graph_pool.usingNativeBtnTex = false
    graph_pool.texPins = {}
    graph_pool.pinnedPaths = {}
end

local active_graph = {
    active = false,
    state = "idle", -- "line" | "choice" | "flash"
    graph = nil,
    currentNodeId = nil,
    currentNode = nil,
    currentLineObj = nil,
    lineIndex = 0,
    onComplete = nil,
    startedAt = 0,
    lastAdvanceAt = 0,

    -- 运行期原生引用（指向 graph_pool 或子系统）
    nativeComic = nil,
    nativeDialogueSub = nil,
    nativeDialogueWidget = nil,
    hiddenDlgWidgets = {},
    nativeChoiceWidget = nil,
    nativeChoiceButtons = {},

    -- 舞台与选项控件引用
    stageWidget = nil,
    stageTree = nil,
    stageCanvas = nil,
    clickBtn = nil,
    clickWasPressed = false,
    fallbackBgImg = nil,
    fallbackTitleTxt = nil,
    fallbackChoiceWidget = nil,
    fallbackChoiceButtons = {},
    flashWidget = nil,
    flashBorder = nil,
    flashStartedAt = 0,
    flashCount = 0,
    flashDuration = 0.9,
    flashOpacity = 0.95,
    flashNextNodeId = nil,
    outTexN = nil,
    outTexH = nil,
    usingNativeBtnTex = false,
}

local function pin_texture(texObj, key)
    if not Conn.IsValid(texObj) or not Conn.IsValid(graph_pool.stageTree) or not Conn.IsValid(graph_pool.stageCanvas) then
        return
    end
    if key and graph_pool.pinnedPaths[key] then return end
    local imgCls = Conn.StaticFind("/Script/UMG.Image")
    if not Conn.IsValid(imgCls) then return end
    local pin = StaticConstructObject(imgCls, graph_pool.stageTree, FName("GraphTexPin_" .. tostring(#graph_pool.texPins + 1)))
    if Conn.IsValid(pin) then
        pcall(function()
            pin:SetBrushFromTexture(texObj, false)
            pin:SetVisibility(1) -- Collapsed (强引用防 GC)
            graph_pool.stageCanvas:AddChildToCanvas(pin)
        end)
        table.insert(graph_pool.texPins, pin)
        if key then graph_pool.pinnedPaths[key] = true end
    end
end

local function hide_graph_choices()
    if Conn.IsValid(active_graph.nativeChoiceWidget) then
        pcall(function() active_graph.nativeChoiceWidget:SetVisibility(1) end)
        pcall(function() active_graph.nativeChoiceWidget:RemoveFromParent() end)
    end
    if Conn.IsValid(active_graph.fallbackChoiceWidget) then
        pcall(function() active_graph.fallbackChoiceWidget:SetVisibility(1) end)
        pcall(function() active_graph.fallbackChoiceWidget:RemoveFromParent() end)
    end
    active_graph.nativeChoiceButtons = {}
    active_graph.fallbackChoiceButtons = {}
    active_graph.fallbackChoiceWidget = nil
end

local function cleanup_graph_ui()
    local wasActive = active_graph.active
    Media.StopAll()
    hide_graph_choices()
    if Conn.IsValid(active_graph.nativeDialogueSub) then
        set_native_dialogue(active_graph.nativeDialogueSub, false)
    end
    -- 仅隐藏持久化对象池控件，绝不 RemoveFromParent()，也不触碰游戏原版任何台词/剧情控件
    if Conn.IsValid(graph_pool.dlgContainer) then
        pcall(function() graph_pool.dlgContainer:SetVisibility(1) end)
    end
    if Conn.IsValid(graph_pool.dlgWidget) then
        pcall(function()
            local wImg = Values.Get(graph_pool.dlgWidget, "Image_WaitNext")
            if Conn.IsValid(wImg) then wImg:SetVisibility(1) end
            graph_pool.dlgWidget:SetVisibility(1)
        end)
    end
    if Conn.IsValid(graph_pool.stageWidget) then
        pcall(function() graph_pool.stageWidget:SetVisibility(1) end)
    end
    if Conn.IsValid(graph_pool.flashWidget) then
        pcall(function() graph_pool.flashWidget:SetVisibility(1) end)
    end
    if Conn.IsValid(graph_pool.flashBorder) then
        pcall(function()
            graph_pool.flashBorder:SetRenderOpacity(0.0)
            graph_pool.flashBorder:SetVisibility(1)
        end)
    end
    active_graph.active = false
    active_graph.state = "idle"
    active_graph.graph = nil
    active_graph.currentNodeId = nil
    active_graph.currentNode = nil
    active_graph.currentLineObj = nil
    active_graph.lineIndex = 0
    active_graph.onComplete = nil
    active_graph.startedAt = 0
    active_graph.nativeComic = nil
    active_graph.nativeDialogueSub = nil
    active_graph.nativeDialogueWidget = nil
    active_graph.hiddenDlgWidgets = {}
    active_graph.nativeChoiceWidget = nil
    active_graph.stageWidget = nil
    active_graph.stageTree = nil
    active_graph.stageCanvas = nil
    active_graph.clickBtn = nil
    active_graph.flashWidget = nil
    active_graph.flashBorder = nil
    active_graph.flashStartedAt = 0
    active_graph.flashCount = 0
    active_graph.flashDuration = 0.9
    active_graph.flashOpacity = 0.95
    active_graph.flashNextNodeId = nil
    active_graph.pendingEnding = nil
    active_graph.clickWasPressed = false
    active_graph.fallbackBgImg = nil
    active_graph.fallbackTitleTxt = nil
    if wasActive then
        lock_player_control(false, nil)
    end
end

local function request_finish_graph()
    if not active_graph.active or active_graph.state == "closing" then return end
    Media.StopAll()
    hide_graph_choices()
    if Conn.IsValid(active_graph.clickBtn) then
        pcall(function() active_graph.clickBtn:SetVisibility(1) end)
    end
    if Conn.IsValid(active_graph.nativeDialogueSub) then
        set_native_dialogue(active_graph.nativeDialogueSub, false)
    end
    if Conn.IsValid(graph_pool.dlgWidget) then
        pcall(function()
            local wImg = Values.Get(graph_pool.dlgWidget, "Image_WaitNext")
            if Conn.IsValid(wImg) then wImg:SetVisibility(1) end
        end)
    end
    -- 延迟 0.18s 等待 Slate 释放左键捕获与音频安全关闭，避免无闪白结局直接切回 3D 时崩溃
    active_graph.state = "closing"
    active_graph.closeAt = os.clock() + 0.18
end

local ENDING_SCRIPT_MAP = {
    bad     = { path = "/Game/Bacchus/EventScript/Event/EVENT_100/CS_EVENT_100_00.CS_EVENT_100_00", kw = "CS_EVENT_100" },
    end_000 = { path = "/Game/Bacchus/EventScript/Event/EVENT_020/CS_EVENT_020_00.CS_EVENT_020_00", kw = "CS_EVENT_020" },
    end_010 = { path = "/Game/Bacchus/EventScript/Event/EVENT_100/CS_EVENT_100_00.CS_EVENT_100_00", kw = "CS_EVENT_100" },
    end_020 = { path = "/Game/Bacchus/EventScript/Event/EVENT_END02/CS_EVENT_END02_00.CS_EVENT_END02_00", kw = "CS_EVENT_END02" },
    end_030 = { path = "/Game/Bacchus/EventScript/Event/EVENT_END03/CS_EVENT_END03_00.CS_EVENT_END03_00", kw = "CS_EVENT_END03" },
    end_040 = { path = "/Game/Bacchus/EventScript/Event/EVENT_END05/CS_EVENT_END05_00.CS_EVENT_END05_00", kw = "CS_EVENT_END05" },
    end_050 = { path = "/Game/Bacchus/EventScript/Event/EVENT_END06/CS_EVENT_END06_00.CS_EVENT_END06_00", kw = "CS_EVENT_END06" },
    end_060 = { path = "/Game/Bacchus/EventScript/Event/EVENT_END07/CS_EVENT_END07_00.CS_EVENT_END07_00", kw = "CS_EVENT_END07" },
    end_070 = { path = "/Game/Bacchus/EventScript/Event/EVENT_END08/CS_EVENT_END08_00.CS_EVENT_END08_00", kw = "CS_EVENT_END08" },
    end_080 = { path = "/Game/Bacchus/EventScript/Event/EVENT_END09/CS_EVENT_END09_00.CS_EVENT_END09_00", kw = "CS_EVENT_END09" },
    end_090 = { path = "/Game/Bacchus/EventScript/Event/EVENT_END10/CS_EVENT_END10_00.CS_EVENT_END10_00", kw = "CS_EVENT_END10" },
}

local function return_to_title_screen()
    local world = Conn.GetWorld()
    local gs = Conn.StaticFind("/Script/Engine.Default__GameplayStatics")
    if Conn.IsValid(world) and Conn.IsValid(gs) then
        Log.Info("Story", "Returning to Title Screen (/Game/Bacchus/Maps/Boot)...")
        pcall(function() gs:OpenLevel(world, FName("/Game/Bacchus/Maps/Boot"), true, "") end)
        return true
    end
    return false
end

local function trigger_story_ending(endingSpec)
    if not endingSpec or endingSpec == false then return end
    local key = (endingSpec == true) and "bad" or string.lower(tostring(endingSpec))
    if key == "title" or key == "boot" then
        return_to_title_screen()
        return
    end
    local preset = ENDING_SCRIPT_MAP[key]
    local targetPath = preset and preset.path or tostring(endingSpec)
    local targetKw = preset and preset.kw or key
    Log.Info("Story", string.format("Triggering game ending [%s] -> %s", tostring(endingSpec), tostring(targetPath)))
    local ok, info = Bacchus.RunChobiScript(targetPath, targetKw)
    if not ok then
        Log.Warn("Story", "Ending script failed (" .. tostring(info) .. "), falling back to Title Screen")
        return_to_title_screen()
    end
end

local function finish_graph()
    local cb = active_graph.onComplete
    local endingSpec = active_graph.pendingEnding
    Log.Info("Story", "JSON Story Graph finished.")
    cleanup_graph_ui()
    if cb then pcall(cb) end
    if endingSpec then
        trigger_story_ending(endingSpec)
    end
end

local global_fit_override = nil -- nil/"auto" = 按 JSON 各自配置；"frame" = 强制全部缩进画框；"full" = 强制全部全屏

--- 计算游戏原版 16:9 黑边（LetterBox / Pillarbox）居中安全区域
--- 在 16:10 / 21:9 / 4:3 等非 16:9 分辨率下，游戏本体与哥特画框严格限定在居中 16:9 区域内，四周为纯黑边。
local function get_16x9_safe_rect()
    local screenAspect = 16.0 / 9.0
    local world = Conn.GetWorld()
    local wll = Conn.StaticFind("/Script/UMG.Default__WidgetLayoutLibrary")
    if Conn.IsValid(world) and Conn.IsValid(wll) then
        local okVp, vp = pcall(function() return wll:GetViewportSize(world) end)
        if okVp and vp then
            local vx = tonumber(vp.X) or 0
            local vy = tonumber(vp.Y) or 0
            if vx > 10 and vy > 10 then
                screenAspect = vx / vy
            end
        end
    end

    local targetAspect = 16.0 / 9.0
    local safeMinX, safeMaxX = 0.0, 1.0
    local safeMinY, safeMaxY = 0.0, 1.0
    if screenAspect > targetAspect + 0.002 then
        -- 宽屏（如 21:9 / 32:9）：左右黑边
        local sw = targetAspect / screenAspect
        safeMinX = 0.5 - sw * 0.5
        safeMaxX = 0.5 + sw * 0.5
    elseif screenAspect < targetAspect - 0.002 then
        -- 偏方屏（如 16:10 / 4:3）：上下黑边
        local sh = screenAspect / targetAspect
        safeMinY = 0.5 - sh * 0.5
        safeMaxY = 0.5 + sh * 0.5
    end
    return safeMinX, safeMinY, safeMaxX, safeMaxY, (safeMaxX - safeMinX), (safeMaxY - safeMinY)
end

--- 将画框、顶部字幕暗带、原生字幕容器统一对齐到当前分辨率的 16:9 安全区，确保切入补丁零割裂
local function sync_stage_to_16x9_safe_rect()
    local sMinX, sMinY, sMaxX, sMaxY, _, sH = get_16x9_safe_rect()
    if Conn.IsValid(graph_pool.frameSlot) then
        pcall(function()
            graph_pool.frameSlot:SetAnchors({ Minimum = { X = sMinX, Y = sMinY }, Maximum = { X = sMaxX, Y = sMaxY } })
            graph_pool.frameSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end)
    end
    if Conn.IsValid(graph_pool.shadowSlot) then
        pcall(function()
            graph_pool.shadowSlot:SetAnchors({ Minimum = { X = sMinX, Y = sMinY }, Maximum = { X = sMaxX, Y = sMinY + 0.30 * sH } })
            graph_pool.shadowSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end)
    end
    if Conn.IsValid(graph_pool.dlgSlot) then
        pcall(function()
            graph_pool.dlgSlot:SetAnchors({ Minimum = { X = sMinX, Y = sMinY + 0.02 * sH }, Maximum = { X = sMaxX, Y = sMinY + 0.26 * sH } })
            graph_pool.dlgSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end)
    end
end

local function apply_graph_cg_layout(node, tex)
    if not Conn.IsValid(graph_pool.cgSlot) then return end
    local g = active_graph.graph or {}

    -- 每次切图或切缩放时同步 16:9 黑边安全区（玩家中途切分辨率/拉窗口也能自动贴合）
    local sMinX, sMinY, sMaxX, sMaxY, sW, sH = get_16x9_safe_rect()
    sync_stage_to_16x9_safe_rect()

    -- 1. 是否缩进哥特画框内部区域（优先级：全局调试总开关 global_fit_override > 单节点配置 > JSON 顶层 cgFit）
    local fitVal = node and node.fit
    local fitFrame = false
    if global_fit_override == "frame" or global_fit_override == true then
        fitFrame = true
    elseif global_fit_override == "full" or global_fit_override == false then
        fitFrame = false
    elseif node and node.fitFrame ~= nil then
        fitFrame = (node.fitFrame == true)
    elseif fitVal ~= nil then
        fitFrame = (fitVal == true or fitVal == "frame" or fitVal == "inner")
    elseif g.cgFit ~= nil then
        fitFrame = (g.cgFit == true or g.cgFit == "frame" or g.cgFit == "inner")
    end

    -- 在 16:9 安全区坐标系内计算目标边界盒（frame = 画框内部可视区 0.864 x 0.740；full = 16:9 完整画面 1.0 x 1.0）
    local targetAspect = 16.0 / 9.0
    local boxRelW = fitFrame and 0.864 or 1.0
    local boxRelH = fitFrame and 0.740 or 1.0

    local texW, texH = 1920, 1080
    if Conn.IsValid(tex) then
        local okW, tw = pcall(function() return tex:Blueprint_GetSizeX() end)
        local okH, th = pcall(function() return tex:Blueprint_GetSizeY() end)
        if okW and okH and type(tw) == "number" and type(th) == "number" and tw > 0 and th > 0 then
            texW, texH = tw, th
        end
    end
    local imgAspect = texW / texH
    local boxAspect = (boxRelW * targetAspect) / boxRelH

    local relW, relH
    if imgAspect > boxAspect then
        relW = boxRelW
        relH = (boxRelW * targetAspect) / imgAspect
    else
        relH = boxRelH
        relW = (boxRelH * imgAspect) / targetAspect
    end

    -- 2. 自由缩放倍率（支持数字如 0.85，或分别指定宽高 { x = 0.86, y = 0.74 }）
    local sc = (node and node.scale ~= nil) and node.scale or g.cgScale
    local sx, sy = 1.0, 1.0
    if type(sc) == "number" then
        sx = math.max(0.1, sc)
        sy = sx
    elseif type(sc) == "table" then
        sx = math.max(0.1, tonumber(sc.x) or 1.0)
        sy = math.max(0.1, tonumber(sc.y) or sx)
    end

    -- 映射回 16:9 安全区内的最终视口锚点（绝不越出黑边区域）
    local w = math.min(sW, sW * relW * sx)
    local h = math.min(sH, sH * relH * sy)
    local minX = 0.5 - w * 0.5
    local maxX = 0.5 + w * 0.5
    local minY = 0.5 - h * 0.5
    local maxY = 0.5 + h * 0.5

    -- 3. 可选像素微调偏移（如 { x = 0, y = 20 } 向下微移避开顶部字幕）
    local ox, oy = 0, 0
    local off = node and node.offset
    if type(off) == "table" then
        ox = tonumber(off.x) or 0
        oy = tonumber(off.y) or 0
    end

    pcall(function()
        graph_pool.cgSlot:SetAnchors({ Minimum = { X = minX, Y = minY }, Maximum = { X = maxX, Y = maxY } })
        graph_pool.cgSlot:SetOffsets({ Left = ox, Top = oy, Right = -ox, Bottom = -oy })
    end)
end

local function apply_graph_cg(cgPath, node)
    if not cgPath or cgPath == "" then return end
    local tex = Assets.LoadTextureFromFile(cgPath, true)
    if not Conn.IsValid(tex) then
        Log.Warn("Story", "Failed to load graph CG: " .. tostring(cgPath))
        return
    end
    pin_texture(tex, cgPath)
    active_graph.currentCgTex = tex

    if Conn.IsValid(graph_pool.cgImage) then
        apply_graph_cg_layout(node, tex)
        pcall(function()
            graph_pool.cgImage:SetBrushResourceObject(tex)
            graph_pool.cgImage:SetRenderOpacity(1.0)
            graph_pool.cgImage:SetVisibility(0)
        end)
    end
end

local function set_native_wait_icon(visible)
    if not Conn.IsValid(graph_pool.dlgWidget) then return end
    local wImg = Values.Get(graph_pool.dlgWidget, "Image_WaitNext")
    if not Conn.IsValid(wImg) then return end
    pcall(function()
        if visible then
            wImg:SetVisibility(3) -- HitTestInvisible（原生挂载在文本末尾处）
            local anim = Values.Get(graph_pool.dlgWidget, "WaitLoop")
            if Conn.IsValid(anim) then
                local okP, playing = pcall(function() return graph_pool.dlgWidget:IsAnimationPlaying(anim) end)
                if not okP or not playing then
                    pcall(function() graph_pool.dlgWidget:PlayAnimation(anim, 0.0, 0, 0, 1.0, false) end)
                end
            end
        else
            wImg:SetVisibility(1) -- Collapsed
        end
    end)
end

local function is_current_line_revealed()
    local lineObj = active_graph.currentLineObj
    if not lineObj then return false end
    local fullText = tostring(lineObj.text or "")
    if fullText == "" then return true end
    local elapsed = os.clock() - (active_graph.lineShownAt or 0)
    if elapsed < 0.15 then return false end

    -- 直接读取原生 WB_MainGame_DialogueText 蓝图自带的布尔属性 FinishRead：
    -- 打字期间严格为 false，最后一个字打完执行 CompleteTextReveal 时由游戏自身翻为 true，100% 精准零提前！
    if Conn.IsValid(graph_pool.dlgWidget) then
        local fr = Values.Get(graph_pool.dlgWidget, "FinishRead")
        if type(fr) == "boolean" then
            return fr == true
        end
    end

    -- 仅当读不到 FinishRead 属性时才走兜底估算
    local _, charCount = string.gsub(fullText, "[^\128-\191]", "")
    local speed = math.max(0.2, tonumber(lineObj.textSpeed) or 1.0)
    local est = math.max(0.8, math.min(8.0, (charCount * 0.10) / speed))
    return elapsed >= est
end

local function show_graph_line(lineObj)
    Media.StopAudio()
    active_graph.currentLineObj = lineObj
    active_graph.lineShownAt = os.clock()
    active_graph.lineAnimFinished = false
    active_graph.sawPartialReveal = false
    active_graph.waitIconShown = false
    if Conn.IsValid(graph_pool.dlgWidget) then
        Values.Set(graph_pool.dlgWidget, "FinishRead", false)
    end
    set_native_wait_icon(false)
    if not lineObj then return end

    local text = lineObj.text or ""
    local speaker = lineObj.speaker or "None"
    local style = lineObj.style or 0
    local textSpeed = lineObj.textSpeed or 1.0

    if Conn.IsValid(active_graph.nativeDialogueWidget) then
        pcall(function()
            -- 注意：绝不调用 StopAllAnimations()，否则会杀掉台词机末尾跳动的等待三角动画！
            active_graph.nativeDialogueWidget:SetVisibility(3) -- HitTestInvisible（不遮挡下方点击推进）
            active_graph.nativeDialogueWidget:SetRenderOpacity(1.0)
        end)
    end
    local usedNative = set_native_dialogue(active_graph.nativeDialogueSub, true, text, speaker, style, textSpeed)

    if Conn.IsValid(active_graph.fallbackTitleTxt) then
        if not usedNative or not Conn.IsValid(active_graph.nativeDialogueWidget) then
            local fsize = (style == 1) and 32 or 24
            style_text(active_graph.fallbackTitleTxt, text, fsize, UI.Colors.White, nil)
            pcall(function() active_graph.fallbackTitleTxt:SetVisibility(3) end)
        else
            pcall(function() active_graph.fallbackTitleTxt:SetVisibility(1) end)
        end
    end

    if lineObj.bgm ~= nil then
        if lineObj.bgm == false or lineObj.bgm == "" or lineObj.bgm == "stop" then
            Media.StopBgm()
        elseif type(lineObj.bgm) == "string" then
            Media.PlayBgm(lineObj.bgm, lineObj.bgmLoop ~= false)
        end
    end
    if lineObj.bgm2 ~= nil then
        if lineObj.bgm2 == false or lineObj.bgm2 == "" or lineObj.bgm2 == "stop" then
            Media.StopBgm2()
        elseif type(lineObj.bgm2) == "string" then
            Media.PlayBgm2(lineObj.bgm2, lineObj.bgm2Loop ~= false)
        end
    end

    if lineObj.voice and lineObj.voice ~= "" then
        Media.PlayAudio(lineObj.voice, false)
    end
end

local NATIVE_BTN_NORMAL_PATHS = {
    "/Game/Bacchus/Art/UI/Common/Texture/Base_Button_Normal_.Base_Button_Normal_",
    "/Game/Bacchus/Art/UI/Common/Texture/title03_Button_Normal_.title03_Button_Normal_",
}
local NATIVE_BTN_HOVER_PATHS = {
    "/Game/Bacchus/Art/UI/Common/Texture/Base_Button_Hovered_.Base_Button_Hovered_",
    "/Game/Bacchus/Art/UI/Common/Texture/title03_Button_Hovered_.title03_Button_Hovered_",
}
local NATIVE_COMIC_PATHS = {
    "/Game/Bacchus/Art/UI/Comic/WB_ComicEvent.WB_ComicEvent_C",
}
local NATIVE_FRAME_TEX_PATHS = {
    "/Game/Bacchus/Art/UI/MainGame/RunSkill/T_MainGame_RunSkillFrame.T_MainGame_RunSkillFrame",
}

local function load_native_asset(paths)
    for _, p in ipairs(paths) do
        local obj = Conn.StaticFind(p)
        if Conn.IsValid(obj) then return obj end
        if LoadAsset then
            local ok, loaded = pcall(LoadAsset, p)
            if ok and Conn.IsValid(loaded) then return loaded end
            obj = Conn.StaticFind(p)
            if Conn.IsValid(obj) then return obj end
        end
    end
    return nil
end

local function show_graph_choices(choices)
    hide_graph_choices()
    active_graph.state = "choice"
    if Conn.IsValid(active_graph.clickBtn) then
        pcall(function() active_graph.clickBtn:SetVisibility(1) end) -- Collapsed，让选项按钮接收点击
    end

    local world = Conn.GetWorld()
    local pc = Conn.GetPlayerController()
    local wbl = Conn.StaticFind("/Script/UMG.Default__WidgetBlueprintLibrary")
    local uwCls = Conn.StaticFind("/Script/UMG.UserWidget")
    local treeCls = Conn.StaticFind("/Script/UMG.WidgetTree")
    if not Conn.IsValid(wbl) or not Conn.IsValid(uwCls) or not Conn.IsValid(world) or not Conn.IsValid(pc) then
        return
    end

    -- 使用原生游戏按钮贴图 (Base_Button_Normal_ / Base_Button_Hovered_) + 原生字体 + 标准 UButton
    -- 避免在 UINavPCComponent 菜单栈之外触发 UUINavComponent::OnClickedEvent 导致 C++ 崩溃
    pcall(function()
        local fontObj = find_game_font()
        local cw = wbl:Create(world, uwCls, pc)
        if not Conn.IsValid(cw.WidgetTree) and Conn.IsValid(treeCls) then
            cw.WidgetTree = StaticConstructObject(treeCls, cw, FName("GraphChoiceTree"))
        end
        local ctree = cw.WidgetTree
        local function cmk(clsPath, name)
            local c = Conn.StaticFind(clsPath)
            return StaticConstructObject(c, ctree, FName(name))
        end

        local ccanvas = cmk("/Script/UMG.CanvasPanel", "GraphChoiceCanvas")
        pcall(function() ccanvas:SetVisibility(4) end)
        ctree.RootWidget = ccanvas

        local vbox = cmk("/Script/UMG.VerticalBox", "GraphChoiceVBox")
        local vSlot = ccanvas:AddChildToCanvas(vbox)
        if Conn.IsValid(vSlot) then
            vSlot:SetAnchors({ Minimum = { X = 0.5, Y = 0.72 }, Maximum = { X = 0.5, Y = 0.72 } })
            vSlot:SetAlignment({ X = 0.5, Y = 0.5 })
            vSlot:SetAutoSize(true)
        end

        local hasNativeTex = active_graph.usingNativeBtnTex == true
        local normalTint = hasNativeTex and UI.Colors.White or UI.Colors.CardBg

        for i, c in ipairs(choices) do
            local btn = cmk("/Script/UMG.Button", "GraphChoiceBtn_" .. tostring(i))
            btn.IsFocusable = false
            btn:SetBackgroundColor(UI.Colors.Transparent)
            pcall(function() btn:SetCursor(10) end) -- EMouseCursor::Hand
            local sz = cmk("/Script/UMG.SizeBox", "GraphChoiceSz_" .. tostring(i))
            sz:SetWidthOverride(500)
            sz:SetHeightOverride(58)
            pcall(function() sz:SetVisibility(3) end)
            local bg = cmk("/Script/UMG.Border", "GraphChoiceBg_" .. tostring(i))
            pcall(function()
                bg:SetVisibility(3)
                bg:SetHorizontalAlignment(2)
                bg:SetVerticalAlignment(2)
                bg:SetPadding({ Left = 20, Top = 8, Right = 20, Bottom = 8 })
                if Conn.IsValid(active_graph.outTexN) then
                    bg.Background.ImageType = 0
                    bg:SetBrushFromTexture(active_graph.outTexN)
                end
                bg:SetBrushColor(normalTint)
            end)
            local tb = cmk("/Script/UMG.TextBlock", "GraphChoiceTxt_" .. tostring(i))
            style_text(tb, tostring(c.label or ("选项 " .. tostring(i))), 18, UI.Colors.TextLight, fontObj)
            pcall(function() tb:SetVisibility(3) end)
            bg:AddChild(tb)
            sz:AddChild(bg)
            btn:AddChild(sz)

            local slot = vbox:AddChildToVerticalBox(btn)
            if Conn.IsValid(slot) then
                pcall(function() slot:SetPadding({ Left = 0, Top = 6, Right = 0, Bottom = 6 }) end)
            end
            table.insert(active_graph.fallbackChoiceButtons, {
                btn = btn, bg = bg, tb = tb, nextId = c.next, label = c.label,
                wasHovered = false, wasPressed = false,
            })
        end

        cw:AddToViewport(18) -- 低于游戏 ESC 暂停菜单层，按 ESC 时暂停菜单自然覆盖在选项按钮之上
        active_graph.fallbackChoiceWidget = cw
        lock_player_control(true, cw)
        Log.Info("Story", string.format("Displayed %d safe native-styled choice buttons (nativeTex=%s)", #choices, tostring(hasNativeTex)))
    end)
end

local function enter_graph_node(nodeId)
    if not active_graph.active or not active_graph.graph then return end
    if not nodeId or nodeId == "" then
        request_finish_graph()
        return
    end
    local nodes = active_graph.graph.nodes or {}
    local node = nodes[nodeId]
    if not node then
        Log.Warn("Story", "Story graph node not found: " .. tostring(nodeId))
        request_finish_graph()
        return
    end

    hide_graph_choices()
    active_graph.currentNodeId = nodeId
    active_graph.currentNode = node
    active_graph.lineIndex = 0
    active_graph.lastAdvanceAt = os.clock()
    active_graph.clickWasPressed = true -- 要求抬起左键后才响应下一次点击，防止残留按键连跳

    Log.Info("Story", "Entering graph node: " .. tostring(nodeId))
    apply_graph_cg(node.cg, node)

    -- 节点级背景音频（支持跨 CG 无缝续播）：
    -- 1. 写了 "bgm": "bgm/xxx.wav" -> 开始播放（若与当前正在播的是同一首则无缝续播不重头）
    -- 2. 省略 "bgm" 字段 -> 跨 CG 继续保持上一首背景音频不断流
    -- 3. 写了 "bgm": "stop" / "" / false -> 在本张 CG 停止背景音频（剧情全部结束时也会自动停止）
    if node.bgm ~= nil then
        if node.bgm == false or node.bgm == "" or node.bgm == "stop" then
            Media.StopBgm()
        elseif type(node.bgm) == "string" then
            Media.PlayBgm(node.bgm, node.bgmLoop ~= false)
        end
    end
    if node.bgm2 ~= nil then
        if node.bgm2 == false or node.bgm2 == "" or node.bgm2 == "stop" then
            Media.StopBgm2()
        elseif type(node.bgm2) == "string" then
            Media.PlayBgm2(node.bgm2, node.bgm2Loop ~= false)
        end
    end

    local lines = node.lines or {}
    if #lines > 0 then
        active_graph.state = "line"
        active_graph.lineIndex = 1
        if Conn.IsValid(active_graph.clickBtn) then
            pcall(function() active_graph.clickBtn:SetVisibility(0) end)
        end
        show_graph_line(lines[1])
    elseif node.choices and #node.choices > 0 then
        show_graph_choices(node.choices)
    else
        enter_graph_node(node.next)
    end
end

local function normalize_end_flash(ef)
    if not ef or ef == false then return nil end
    if ef == true then
        return { count = 3, duration = 0.9, opacity = 0.95 }
    elseif type(ef) == "number" then
        local c = math.max(1, math.floor(ef))
        return { count = c, duration = 0.9, opacity = 0.95 }
    elseif type(ef) == "table" then
        return {
            count = math.max(1, math.floor(tonumber(ef.count) or 3)),
            duration = math.max(0.2, tonumber(ef.duration) or 0.9),
            opacity = math.max(0.1, math.min(1.0, tonumber(ef.opacity) or 0.95)),
        }
    end
    return nil
end

local function transition_from_current_node(targetNextId)
    local node = active_graph.currentNode
    if (not targetNextId or targetNextId == "") and node and node.ending then
        active_graph.pendingEnding = node.ending
    end
    local flashCfg = node and normalize_end_flash(node.endFlash) or nil
    if flashCfg and Conn.IsValid(active_graph.flashBorder) then
        hide_graph_choices()
        Media.StopAudio()
        if Conn.IsValid(active_graph.clickBtn) then
            pcall(function() active_graph.clickBtn:SetVisibility(1) end)
        end
        if Conn.IsValid(active_graph.nativeDialogueSub) then
            set_native_dialogue(active_graph.nativeDialogueSub, false)
        end
        if Conn.IsValid(active_graph.fallbackTitleTxt) then
            pcall(function() active_graph.fallbackTitleTxt:SetVisibility(1) end)
        end
        set_native_wait_icon(false)
        active_graph.state = "flash"
        active_graph.flashStartedAt = os.clock()
        active_graph.flashCount = flashCfg.count
        active_graph.flashDuration = flashCfg.duration
        active_graph.flashOpacity = flashCfg.opacity
        active_graph.flashNextNodeId = targetNextId
        pcall(function()
            active_graph.flashBorder:SetRenderOpacity(0.0)
            active_graph.flashBorder:SetVisibility(3) -- HitTestInvisible
        end)
        Log.Info("Story", string.format("Playing endFlash (%d times, %.2fs each) -> %s", flashCfg.count, flashCfg.duration, tostring(targetNextId)))
        return
    end
    enter_graph_node(targetNextId)
end

function Story.SelectGraphChoice(choiceIdx)
    if not active_graph.active or active_graph.state ~= "choice" then return end
    local node = active_graph.currentNode
    local choices = (node and node.choices) or {}
    local chosen = choices[choiceIdx]
    if not chosen then return end
    Log.Info("Story", string.format("Choice selected [%d]: '%s' -> %s", choiceIdx, tostring(chosen.label), tostring(chosen.next)))
    transition_from_current_node(chosen.next)
end

function Story.AdvanceGraph()
    if not active_graph.active then return end
    if active_graph.state == "flash" or active_graph.state == "closing" then return end
    active_graph.watchMinimizeRestore = false
    local now = os.clock()
    if (now - active_graph.lastAdvanceAt) < 0.35 then return end
    active_graph.lastAdvanceAt = now

    if active_graph.state == "choice" then
        -- 若当前只有 1 个选项，按空格/回车可直接确认该选项
        local node = active_graph.currentNode
        if node and node.choices and #node.choices == 1 then
            Story.SelectGraphChoice(1)
        end
        return
    end

    if active_graph.state == "line" then
        local node = active_graph.currentNode
        local lines = (node and node.lines) or {}
        if active_graph.lineIndex < #lines then
            active_graph.lineIndex = active_graph.lineIndex + 1
            show_graph_line(lines[active_graph.lineIndex])
        else
            if node and node.choices and #node.choices > 0 then
                show_graph_choices(node.choices)
            else
                transition_from_current_node(node and node.next or nil)
            end
        end
    end
end

--- 从磁盘或 pak:// 加载并解析 JSON 剧情图，自动将相对路径转为可加载路径并登记预加载
function Story.LoadGraph(jsonPath, resolveFn)
    local raw = nil
    if Pak.IsPakPath(jsonPath) then
        local bytes, err = Pak.ReadBytes(jsonPath)
        if not bytes then
            Log.Error("Story", "Failed to read pak JSON '" .. tostring(jsonPath) .. "': " .. tostring(err))
            return nil
        end
        raw = bytes
    else
        local f = io.open(jsonPath, "rb")
        if not f then
            Log.Error("Story", "Failed to open JSON file: " .. tostring(jsonPath))
            return nil
        end
        raw = f:read("*a")
        f:close()
    end

    local graph, derr = Json.Decode(raw)
    if not graph or type(graph) ~= "table" or type(graph.nodes) ~= "table" then
        Log.Error("Story", "Invalid JSON story graph: " .. tostring(derr or "missing nodes table"))
        return nil
    end

    local fromPak = Pak.IsPakPath(jsonPath)
    local res = resolveFn or function(p) return p end
    local function resolve_asset(p)
        if not p or p == "" then return "" end
        if Pak.IsPakPath(p) or string.match(p, "^[A-Za-z]:[/\\]") then
            return res(p)
        end
        if fromPak then
            return "pak://" .. p:gsub("\\", "/"):gsub("^/+", "")
        end
        return res(p)
    end

    local nodeCount = 0
    for _, node in pairs(graph.nodes) do
        nodeCount = nodeCount + 1
        if node.cg and node.cg ~= "" then
            node.cg = resolve_asset(node.cg)
            preloaded_paths[node.cg] = true
        end
        if type(node.bgm) == "string" and node.bgm ~= "" and node.bgm ~= "stop" then
            node.bgm = resolve_asset(node.bgm)
        end
        if type(node.bgm2) == "string" and node.bgm2 ~= "" and node.bgm2 ~= "stop" then
            node.bgm2 = resolve_asset(node.bgm2)
        end
        if node.next == nil and node["goto"] ~= nil then
            node.next = node["goto"]
        end
        -- 支持简化写法：lines 元素可直接写纯字符串，或 { text, voice, big, mono }
        local normLines = {}
        for _, ln in ipairs(node.lines or {}) do
            if type(ln) == "string" then
                table.insert(normLines, { text = ln, voice = "", speaker = "None", style = 0, textSpeed = 1.0 })
            elseif type(ln) == "table" then
                local st = ln.style
                if st == nil then
                    if ln.big then st = 1 elseif ln.mono then st = 2 else st = 0 end
                end
                local lineBgm = ln.bgm
                if type(lineBgm) == "string" and lineBgm ~= "" and lineBgm ~= "stop" then
                    lineBgm = resolve_asset(lineBgm)
                end
                local lineBgm2 = ln.bgm2
                if type(lineBgm2) == "string" and lineBgm2 ~= "" and lineBgm2 ~= "stop" then
                    lineBgm2 = resolve_asset(lineBgm2)
                end
                table.insert(normLines, {
                    text = ln.text or "",
                    voice = resolve_asset(ln.voice),
                    bgm = lineBgm,
                    bgmLoop = ln.bgmLoop,
                    bgm2 = lineBgm2,
                    bgm2Loop = ln.bgm2Loop,
                    speaker = ln.speaker or "None",
                    style = st,
                    textSpeed = ln.textSpeed or 1.0,
                })
            end
        end
        node.lines = normLines
        -- 支持简化写法：choices 元素支持 text/label 与 goto/next
        if type(node.choices) == "table" then
            for _, c in ipairs(node.choices) do
                if c.label == nil and c.text ~= nil then c.label = c.text end
                if c.next == nil and c["goto"] ~= nil then c.next = c["goto"] end
            end
        end
    end

    if not graph.startNode and graph.start then
        graph.startNode = graph.start
    end

    Log.Info("Story", string.format("Loaded JSON Story Graph '%s' (%d nodes, start=%s)", tostring(jsonPath), nodeCount, tostring(graph.startNode)))
    return graph
end

local function ensure_graph_pool()
    if graph_pool.initialized and Conn.IsValid(graph_pool.stageWidget) then
        return true
    end
    destroy_graph_pool()

    local world = Conn.GetWorld()
    local pc = Conn.GetPlayerController()
    local wbl = Conn.StaticFind("/Script/UMG.Default__WidgetBlueprintLibrary")
    local uwCls = Conn.StaticFind("/Script/UMG.UserWidget")
    local treeCls = Conn.StaticFind("/Script/UMG.WidgetTree")
    if not Conn.IsValid(world) or not Conn.IsValid(pc) or not Conn.IsValid(wbl) or not Conn.IsValid(uwCls) then
        return false
    end

    -- 1. 从游戏原版 UBCS_ComicEventWidget 提取原生 BK（边框/底图）与 DialogueShadow（顶部字幕暗带）贴图资源
    --    绝不实例化第二个 UBCS_ComicEventWidget，避免 ChobiScript 二次触发剧情时误绑到我们的隐藏实例导致无画面！
    local nativeBkRes = nil
    local nativeShadowRes = nil
    for _, c in ipairs(Conn.FindAll("BCS_ComicEventWidget")) do
        if Conn.IsValid(c) and not string.find(c:GetFullName(), "Default__", 1, true) then
            local okI, inVp = pcall(function() return c:IsInViewport() end)
            if okI and inVp == true then
                local bkImg = Values.Get(c, "BK")
                if Conn.IsValid(bkImg) then
                    local okB, res = pcall(function() return bkImg.Brush.ResourceObject end)
                    if okB and Conn.IsValid(res) then nativeBkRes = res end
                end
                local shImg = Values.Get(c, "DialogueShadow")
                if Conn.IsValid(shImg) then
                    local okS, res = pcall(function() return shImg.Brush.ResourceObject end)
                    if okS and Conn.IsValid(res) then nativeShadowRes = res end
                end
                if Conn.IsValid(nativeBkRes) or Conn.IsValid(nativeShadowRes) then break end
            end
        end
    end

    -- 1b. 直接加载原版 1920x1080 RGBA 哥特雕花外框贴图 T_MainGame_RunSkillFrame
    --     不克隆 WB_Common_Frame 蓝图，直接贴在 stageWidget 的全屏 UImage (Anchors 0..1) 上，
    --     在 1080p / 2K / 4K / 16:10 / 超宽屏下 100% 四周精准贴合屏幕边缘、绝不偏左！
    local nativeFrameTex = load_native_asset(NATIVE_FRAME_TEX_PATHS)

    -- 2. 克隆一个专属原生 UBCS_DialogueTextWidget，套在顶部锚点容器内并置于 ZOrder=15
    --    （原生 UBCS_DialogueTextWidget 自身居中，必须放在顶部 CanvasPanelSlot 中才能对齐原版 DialogueShadow 上方位置）
    local dlgCls = nil
    for _, dw in ipairs(Conn.FindAll("BCS_DialogueTextWidget")) do
        if Conn.IsValid(dw) and not string.find(dw:GetFullName(), "Default__", 1, true) then
            local okD, cls = pcall(function() return dw:GetClass() end)
            if okD and Conn.IsValid(cls) then dlgCls = cls break end
        end
    end
    if Conn.IsValid(dlgCls) then
        local okDw, myDlg = pcall(function() return wbl:Create(world, dlgCls, pc) end)
        if okDw and Conn.IsValid(myDlg) then
            local dlgHost = nil
            pcall(function()
                local host = wbl:Create(world, uwCls, pc)
                if not Conn.IsValid(host.WidgetTree) and Conn.IsValid(treeCls) then
                    host.WidgetTree = StaticConstructObject(treeCls, host, FName("GraphDlgHostTree"))
                end
                local htree = host.WidgetTree
                local canvasCls = Conn.StaticFind("/Script/UMG.CanvasPanel")
                local hcanvas = StaticConstructObject(canvasCls, htree, FName("GraphDlgHostCanvas"))
                pcall(function() hcanvas:SetVisibility(3) end) -- HitTestInvisible
                htree.RootWidget = hcanvas
                local dSlot = hcanvas:AddChildToCanvas(myDlg)
                if Conn.IsValid(dSlot) then
                    dSlot:SetAnchors({ Minimum = { X = 0.0, Y = 0.02 }, Maximum = { X = 1.0, Y = 0.26 } })
                    dSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
                    graph_pool.dlgSlot = dSlot
                end

                host:AddToViewport(15)
                host:SetVisibility(1)
                dlgHost = host
            end)
            if Conn.IsValid(dlgHost) then
                graph_pool.dlgContainer = dlgHost
                pcall(function() myDlg:SetVisibility(3) end)
            else
                pcall(function()
                    myDlg:AddToViewport(15)
                    myDlg:SetVisibility(1)
                end)
            end
            graph_pool.dlgWidget = myDlg
            local okFn, fn = pcall(function() return myDlg:GetFullName() end)
            if okFn then graph_pool.dlgFullName = fn end
        end
    end

    -- 3. 创建纯净 UMG 剧情舞台层（ZOrder=50）：黑底 + 全屏 CG + 原生顶部字幕暗带 + 点击推进按钮 + 贴图防 GC 锚点
    local w = wbl:Create(world, uwCls, pc)
    if not Conn.IsValid(w.WidgetTree) and Conn.IsValid(treeCls) then
        w.WidgetTree = StaticConstructObject(treeCls, w, FName("GraphStageTree"))
    end
    local tree = w.WidgetTree
    local function mk(clsPath, name)
        local c = Conn.StaticFind(clsPath)
        return StaticConstructObject(c, tree, FName(name))
    end

    local canvas = mk("/Script/UMG.CanvasPanel", "GraphStageCanvas")
    pcall(function() canvas:SetVisibility(4) end)
    tree.RootWidget = canvas

    graph_pool.stageWidget = w
    graph_pool.stageTree = tree
    graph_pool.stageCanvas = canvas

    -- 纯黑底衬（覆盖底层正在淡出的原版 040，零透出 3D 场景）
    local dim = mk("/Script/UMG.Border", "GraphStageDim")
    dim:SetBrushColor({ R = 0.0, G = 0.0, B = 0.0, A = 1.0 })
    pcall(function() dim:SetVisibility(3) end)
    local dSlot = canvas:AddChildToCanvas(dim)
    if Conn.IsValid(dSlot) then
        dSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
        dSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    end

    -- 全屏 CG 显示层（与原版 WB_ComicEvent.ImageFull 同规格全屏铺满）
    local cgImg = mk("/Script/UMG.Image", "GraphStageCG")
    pcall(function() cgImg:SetVisibility(3) end)
    local cgSlot = canvas:AddChildToCanvas(cgImg)
    if Conn.IsValid(cgSlot) then
        cgSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
        cgSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    end
    graph_pool.cgImage = cgImg
    graph_pool.cgSlot = cgSlot

    -- 原生顶部字幕暗带（DialogueShadow，若提取到原版贴图则直接复用）
    if Conn.IsValid(nativeShadowRes) then
        local shImg = mk("/Script/UMG.Image", "GraphStageDlgShadow")
        pcall(function()
            shImg:SetBrushResourceObject(nativeShadowRes)
            shImg:SetVisibility(3)
        end)
        local shSlot = canvas:AddChildToCanvas(shImg)
        if Conn.IsValid(shSlot) then
            shSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 0.30 } })
            shSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end
        graph_pool.shadowImage = shImg
        graph_pool.shadowSlot = shSlot
    end

    -- 原版 1920x1080 RGBA 哥特雕花外框（严格对齐 16:9 黑边安全区，与游戏原版画框无缝衔接！）
    if Conn.IsValid(nativeFrameTex) then
        local frImg = mk("/Script/UMG.Image", "GraphStageGothicFrame")
        pcall(function()
            frImg:SetBrushFromTexture(nativeFrameTex, false)
            frImg:SetVisibility(3) -- HitTestInvisible
        end)
        local frSlot = canvas:AddChildToCanvas(frImg)
        if Conn.IsValid(frSlot) then
            frSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
            frSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end
        graph_pool.frameImage = frImg
        graph_pool.frameSlot = frSlot
        pin_texture(nativeFrameTex, "__gothic_frame")
    end
    sync_stage_to_16x9_safe_rect()

    -- 一次性加载并永久钉住原生按钮贴图（同一张地图后续再次进入剧情不再调用 LoadAsset）
    local nativeBtnN = load_native_asset(NATIVE_BTN_NORMAL_PATHS)
    local nativeBtnH = load_native_asset(NATIVE_BTN_HOVER_PATHS)
    if Conn.IsValid(nativeBtnN) and Conn.IsValid(nativeBtnH) then
        graph_pool.outTexN = nativeBtnN
        graph_pool.outTexH = nativeBtnH
        graph_pool.usingNativeBtnTex = true
    else
        local uiBase = "Mods/PukeyModFramework/assets/ui/"
        graph_pool.outTexN = Assets.LoadTextureFromFile(uiBase .. "btn_outline.png", true)
        graph_pool.outTexH = Assets.LoadTextureFromFile(uiBase .. "btn_outline_hover.png", true)
        graph_pool.usingNativeBtnTex = false
    end
    pin_texture(graph_pool.outTexN, "__btn_n")
    pin_texture(graph_pool.outTexH, "__btn_h")
    if Conn.IsValid(nativeBkRes) then pin_texture(nativeBkRes, "__bk") end
    if Conn.IsValid(nativeShadowRes) then pin_texture(nativeShadowRes, "__sh") end

    if not Conn.IsValid(graph_pool.dlgWidget) then
        local fontObj = find_game_font()
        local titleTxt = mk("/Script/UMG.TextBlock", "GraphFallbackTxt")
        style_text(titleTxt, "", 26, UI.Colors.White, fontObj)
        pcall(function()
            titleTxt:SetJustification(1)
            titleTxt:SetShadowOffset({ X = 2, Y = 2 })
            titleTxt:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 0.9 })
            titleTxt:SetVisibility(1)
        end)
        local tSlot = canvas:AddChildToCanvas(titleTxt)
        if Conn.IsValid(tSlot) then
            tSlot:SetAnchors({ Minimum = { X = 0.5, Y = 0.12 }, Maximum = { X = 0.5, Y = 0.12 } })
            tSlot:SetAlignment({ X = 0.5, Y = 0.5 })
            tSlot:SetAutoSize(true)
        end
        graph_pool.fallbackTitleTxt = titleTxt
    end

    local clickBtn = mk("/Script/UMG.Button", "GraphClickAdvanceBtn")
    clickBtn.IsFocusable = false
    clickBtn:SetBackgroundColor(UI.Colors.Transparent)
    pcall(function() clickBtn:SetCursor(1) end) -- EMouseCursor::Default，强制显示箭头光标
    pcall(function() w:SetCursor(1) end)
    local cSlot = canvas:AddChildToCanvas(clickBtn)
    if Conn.IsValid(cSlot) then
        cSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
        cSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    end
    graph_pool.clickBtn = clickBtn

    w:AddToViewport(10)
    pcall(function() w:SetVisibility(1) end)

    -- 4. 独立全屏闪白特效层（ZOrder=20，位于剧情/选项之上、游戏 ESC 暂停菜单之下，默认隐藏）
    pcall(function()
        local fw = wbl:Create(world, uwCls, pc)
        if not Conn.IsValid(fw.WidgetTree) and Conn.IsValid(treeCls) then
            fw.WidgetTree = StaticConstructObject(treeCls, fw, FName("GraphFlashTree"))
        end
        local ftree = fw.WidgetTree
        local function fmk(clsPath, name)
            local c = Conn.StaticFind(clsPath)
            return StaticConstructObject(c, ftree, FName(name))
        end
        local fcanvas = fmk("/Script/UMG.CanvasPanel", "GraphFlashCanvas")
        pcall(function() fcanvas:SetVisibility(3) end)
        ftree.RootWidget = fcanvas

        local fborder = fmk("/Script/UMG.Border", "GraphFlashBorder")
        fborder:SetBrushColor({ R = 1.0, G = 1.0, B = 1.0, A = 1.0 })
        pcall(function()
            fborder:SetRenderOpacity(0.0)
            fborder:SetVisibility(1)
        end)
        local fSlot = fcanvas:AddChildToCanvas(fborder)
        if Conn.IsValid(fSlot) then
            fSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
            fSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end
        fw:AddToViewport(20)
        pcall(function() fw:SetVisibility(1) end)
        graph_pool.flashWidget = fw
        graph_pool.flashBorder = fborder
    end)

    graph_pool.initialized = true
    Log.Info("Story", string.format("Initialized clean Story Graph pool (frameTex=%s, shadow=%s, nativeDlg=%s, nativeBtn=%s)",
        tostring(Conn.IsValid(nativeFrameTex)), tostring(Conn.IsValid(nativeShadowRes)), tostring(Conn.IsValid(graph_pool.dlgWidget)), tostring(graph_pool.usingNativeBtnTex)))
    return true
end

--- 在游戏原生剧情框架内无缝启动 JSON 线性 / 多结局剧情图
function Story.PlayGraph(graph, startNodeId, onComplete)
    if type(graph) ~= "table" or type(graph.nodes) ~= "table" then return false end
    cleanup_graph_ui()

    if not ensure_graph_pool() then
        Log.Error("Story", "PlayGraph failed: could not initialize graph pool")
        return false
    end

    -- 绝不修改/隐藏游戏原版 BCS_DialogueTextWidget（我方不透明舞台 ZOrder=10 已天然遮盖底层原版台词），
    -- 从而彻底保证第二次进入原版剧情时原版台词机 100% 完好无损！
    local dlgSub = Conn.FindFirst("BCS_DialogueSubsystem")
    active_graph.hiddenDlgWidgets = {}

    local ok, err = pcall(function()
        if Conn.IsValid(graph_pool.dlgContainer) then
            pcall(function() graph_pool.dlgContainer:SetVisibility(3) end) -- HitTestInvisible
        end
        if Conn.IsValid(graph_pool.dlgWidget) then
            pcall(function()
                graph_pool.dlgWidget:SetVisibility(3) -- HitTestInvisible
                graph_pool.dlgWidget:SetRenderOpacity(1.0)
            end)
        end
        if Conn.IsValid(graph_pool.stageWidget) then
            pcall(function() graph_pool.stageWidget:SetVisibility(0) end)
        end
        if Conn.IsValid(graph_pool.flashWidget) then
            pcall(function() graph_pool.flashWidget:SetVisibility(3) end)
        end

        active_graph.active = true
        active_graph.startedAt = os.clock()
        active_graph.graph = graph
        active_graph.onComplete = onComplete
        active_graph.nativeComic = nil
        active_graph.nativeDialogueSub = dlgSub
        active_graph.nativeDialogueWidget = graph_pool.dlgWidget
        active_graph.stageWidget = graph_pool.stageWidget
        active_graph.stageTree = graph_pool.stageTree
        active_graph.stageCanvas = graph_pool.stageCanvas
        active_graph.clickBtn = graph_pool.clickBtn
        active_graph.fallbackBgImg = graph_pool.cgImage
        active_graph.fallbackTitleTxt = graph_pool.fallbackTitleTxt
        active_graph.flashWidget = graph_pool.flashWidget
        active_graph.flashBorder = graph_pool.flashBorder
        active_graph.outTexN = graph_pool.outTexN
        active_graph.outTexH = graph_pool.outTexH
        active_graph.usingNativeBtnTex = graph_pool.usingNativeBtnTex

        lock_player_control(true, graph_pool.stageWidget)
        enter_graph_node(startNodeId or graph.startNode)
    end)

    if not ok then
        Log.Error("Story", "PlayGraph failed: " .. tostring(err))
        cleanup_graph_ui()
        return false
    end
    return true
end

function Story.IsGraphActive()
    return active_graph.active == true
end

function Story.RestoreCursor(afterMinimize)
    if not active_graph.active or active_graph.state == "closing" then return end
    active_graph.pendingCursorRestoreAt = os.clock() + 0.05
    if afterMinimize then
        -- 最小化切回窗口时持续监听并恢复光标，直到玩家推进下一句/选分支为止
        active_graph.watchMinimizeRestore = true
        active_graph.lastMinRestoreAt = 0
    end
end

function Story.NextStep()
    if active_graph.active then
        Story.RestoreCursor()
        Story.AdvanceGraph()
        return
    end
end

-- ============================================================
-- 原版 Event 画面替换 / 淡出劫持与统一轮询器
-- ============================================================
local function find_replacement_for_name(resName)
    for _, rep in ipairs(image_replacements) do
        if rep.enabled ~= false and rep.targetPattern and rep.file and string.find(resName, rep.targetPattern, 1, true) then
            return rep
        end
    end
    return nil
end

local function arm_post_rules_for_name(resName)
    for _, r in ipairs(post_event_rules) do
        if r.enabled ~= false and r.targetPattern and string.find(resName, r.targetPattern, 1, true) then
            if not r._armed then
                r._armed = true
                r._armedAt = os.clock()
                r._sawComicVisible = false
                Log.Info("Story", "Armed post-event continuation for: " .. r.targetPattern)
            end
        end
    end
end

local function trigger_armed_rules()
    for _, r in ipairs(post_event_rules) do
        if r._armed then
            r._armed = false
            r._sawComicVisible = false
            if r.onFinished then pcall(r.onFinished) end
            return true
        end
    end
    return false
end

local event_scan_until = 0

local function has_story_work()
    return active_graph.active
        or #image_replacements > 0
        or #cutscene_overrides > 0
        or #post_event_rules > 0
end

local function ensure_image_hooks()
    if hooks_registered then return end
    hooks_registered = true

    local function register_native_hook(name, path, callback)
        -- UE4SS defers native-hook removal until a later invocation. Repeatedly
        -- unregistering/re-registering during play can invalidate Lua callbacks.
        Hooks.Register("Story." .. name, path, callback)
    end

    local function on_tex_param_hook(hookName, selfObj, texParam)
        event_scan_until = os.clock() + 8.0
        if #image_replacements == 0 and #post_event_rules == 0 then return end
        local texObj = Conn.Unwrap(texParam)
        if not Conn.IsValid(texObj) then return end
        local okN, resName = pcall(function() return texObj:GetFullName() end)
        if not okN or not resName then return end

        arm_post_rules_for_name(resName)

        local rep = find_replacement_for_name(resName)
        if rep then
            local repTex = Assets.LoadTextureFromFile(rep.file, true)
            if Conn.IsValid(repTex) then
                pcall(function() texParam:set(repTex) end)
                Log.Info("Story", string.format("Pre-hook [%s] replaced '%s' -> %s", hookName, rep.targetPattern, rep.file))
            end
        end
    end

    -- 仅保留原生 UFunction Hook（ShowOverlayImage），移除 UInterface 蓝图脚本 Hook（ChobiChangeImage/ChobiSetTexture），
    -- 避免 UE4SS v4.0.0 在多轮游戏切换/重开时因 ProcessLocalScriptFunction 接口参数解析触发 FField::GetClass 崩溃
    local targets = {
        { name = "ShowOverlayImage",        path = "/Script/Bacchus.BCS_ComicEventWidget:ShowOverlayImage" },
    }
    for _, t in ipairs(targets) do
        register_native_hook(t.name, t.path, function(selfObj, texParam)
            on_tex_param_hook(t.name, selfObj, texParam)
        end)
    end

    for _, evFn in ipairs({
        "/Script/Bacchus.BCS_DialogueSubsystem:SetDialogueVisible",
        "/Script/Bacchus.BCS_ComicEventWidget:HandleDialogueVisibleChanged",
    }) do
        local hookName = evFn:match(":([^:]+)$") or evFn
        register_native_hook(hookName, evFn, function()
            event_scan_until = os.clock() + 30.0
        end)
    end

    for _, dlgFn in ipairs({
        "/Script/Bacchus.BCS_DialogueSubsystem:BroadcastFinishDialogueTextAnimation",
        "/Script/Bacchus.BCS_DialogueSubsystem:BroadcastFinishDialogueTextAnimationForRequest",
    }) do
        local hookName = dlgFn:match(":([^:]+)$") or dlgFn
        register_native_hook(hookName, dlgFn, function()
            event_scan_until = os.clock() + 30.0
            if active_graph.active and active_graph.state == "line" then
                if (os.clock() - (active_graph.lineShownAt or 0)) >= 0.08 then
                    active_graph.lineAnimFinished = true
                end
            end
        end)
    end
end

local function stop_watcher()
    if watcher_registered then
        Values.UnregisterTick("PF_StoryWatcher")
        watcher_registered = false
    end
    -- Keep any already-registered native hooks as inert trampolines. Their
    -- callbacks return immediately without work while the patch is disabled.
end

Hooks.OnMapLoaded(function()
    set_game_menu_blocked(false)
    last_cutscene_res = ""
    cached_sub = nil
    cached_choice_class = nil
    for _, r in ipairs(post_event_rules) do
        r._armed = false
        r._sawComicVisible = false
        r._endedAt = nil
    end
    -- 切图时旧 World 的 UMG 控件已由 UE 自动卸载，只清空 Lua 引用，绝不跨图调用 SetVisibility/RemoveFromParent
    active_graph.active = false
    active_graph.state = "idle"
    active_graph.graph = nil
    active_graph.currentNodeId = nil
    active_graph.currentNode = nil
    active_graph.currentLineObj = nil
    active_graph.nativeComic = nil
    active_graph.nativeDialogueSub = nil
    active_graph.nativeDialogueWidget = nil
    active_graph.hiddenDlgWidgets = {}
    active_graph.nativeChoiceWidget = nil
    active_graph.fallbackChoiceWidget = nil
    active_graph.fallbackChoiceButtons = {}
    active_graph.stageWidget = nil
    active_graph.flashWidget = nil
    destroy_graph_pool(true)
end)

local function ensure_watcher()
    -- A disabled patch must do no UObject polling. Cold-disabled installs also
    -- register no native hooks; hooks used by a previous enable stay inert.
    if not has_story_work() then
        stop_watcher()
        return
    end
    ensure_image_hooks()
    if watcher_registered then return end
    local last_idle_scan_at = 0
    local restore_watch_keys = {}
    for _, kn in ipairs({ "SpaceBar", "Enter", "Up", "Down", "Left", "Right", "W", "A", "S", "D", "Tab" }) do
        local okFn, fn = pcall(FName, kn)
        if okFn and fn then
            table.insert(restore_watch_keys, { KeyName = fn })
        end
    end
    watcher_registered = true

    Values.RegisterTick("PF_StoryWatcher", function()
        if not has_story_work() then
            stop_watcher()
            return
        end
        -- 0. JSON 剧情图运行期状态机：持续保活原生 ComicEventWidget + 监听推进/选项点击
        if active_graph.active then
            if Conn.IsValid(active_graph.nativeComic) then
                pcall(function()
                    active_graph.nativeComic:StopAllAnimations()
                    active_graph.nativeComic:SetVisibility(0)
                    active_graph.nativeComic:SetRenderOpacity(1.0)
                    local innerBlk = Values.Get(active_graph.nativeComic, "BCS_InnerBlackImage")
                    if Conn.IsValid(innerBlk) then innerBlk:SetVisibility(1) end
                end)
            end
            -- 若底层原版 040 在接管后 1.5s 内收尾时把 DialogueSubsystem 隐藏，立即自动恢复当前字幕
            if active_graph.state == "line" and active_graph.currentLineObj and (os.clock() - (active_graph.startedAt or 0)) < 1.5 then
                if Conn.IsValid(active_graph.nativeDialogueSub) then
                    local okVis, isVis = pcall(function() return active_graph.nativeDialogueSub:IsDialogueVisible() end)
                    if okVis and isVis == false then
                        show_graph_line(active_graph.currentLineObj)
                    end
                end
                if Conn.IsValid(active_graph.nativeDialogueWidget) then
                    pcall(function()
                        active_graph.nativeDialogueWidget:SetVisibility(3)
                        active_graph.nativeDialogueWidget:SetRenderOpacity(1.0)
                    end)
                end
            end
            local pc = Conn.GetPlayerController()
            if Conn.IsValid(pc) and active_graph.state ~= "closing" then
                local nowT = os.clock()
                local needRestore = (active_graph.pendingCursorRestoreAt ~= nil and nowT >= active_graph.pendingCursorRestoreAt)
                if not needRestore then
                    for _, kStruct in ipairs(restore_watch_keys) do
                        local okK, jp = pcall(function() return pc:WasInputKeyJustPressed(kStruct) end)
                        if okK and jp == true then
                            active_graph.pendingCursorRestoreAt = nowT + 0.05
                            break
                        end
                    end
                end
                if active_graph.watchMinimizeRestore and (nowT - (active_graph.lastMinRestoreAt or 0)) >= 0.4 then
                    active_graph.lastMinRestoreAt = nowT
                    needRestore = true
                end
                local okCur, curVis = pcall(function() return pc.bShowMouseCursor end)
                local okType, curType = pcall(function() return pc.CurrentMouseCursor end)
                if needRestore or (not okCur or curVis ~= true) or (okType and curType == 0) then
                    active_graph.pendingCursorRestoreAt = nil
                    pcall(function()
                        -- 先 false 再 true 强制刷新 Slate 光标状态，并微调鼠标坐标让 UINav 立刻切回鼠标模式且不产生位置漂移
                        pc.bShowMouseCursor = false
                        pc.bShowMouseCursor = true
                        pc.DefaultMouseCursor = 1
                        pc.CurrentMouseCursor = 1
                        local okPos, mx, my = pcall(function() return pc:GetMousePosition() end)
                        if okPos and type(mx) == "number" and type(my) == "number" then
                            pcall(function()
                                pc:SetMouseLocation(math.floor(mx + 1), math.floor(my))
                                pc:SetMouseLocation(math.floor(mx), math.floor(my))
                            end)
                        end
                    end)
                    local wbl = Conn.StaticFind("/Script/UMG.Default__WidgetBlueprintLibrary")
                    if Conn.IsValid(wbl) then
                        local focusW = (active_graph.state == "choice" and Conn.IsValid(active_graph.fallbackChoiceWidget))
                            and active_graph.fallbackChoiceWidget or active_graph.stageWidget
                        pcall(function() wbl:SetInputMode_UIOnlyEx(pc, focusW, 0, false) end)
                    end
                end
            end

            if active_graph.state == "closing" then
                if os.clock() >= (active_graph.closeAt or 0) then
                    finish_graph()
                end
                return
            elseif active_graph.state == "flash" then
                local elapsed = os.clock() - (active_graph.flashStartedAt or 0)
                local count = active_graph.flashCount or 3
                local dur = active_graph.flashDuration or 0.9
                local maxOp = active_graph.flashOpacity or 0.95
                local total = count * dur
                if elapsed >= total then
                    if Conn.IsValid(active_graph.flashBorder) then
                        pcall(function()
                            active_graph.flashBorder:SetRenderOpacity(0.0)
                            active_graph.flashBorder:SetVisibility(1)
                        end)
                    end
                    local nextId = active_graph.flashNextNodeId
                    active_graph.flashNextNodeId = nil
                    enter_graph_node(nextId)
                else
                    local phase = (elapsed % dur) / dur
                    local alpha = math.sin(phase * math.pi) * maxOp
                    if Conn.IsValid(active_graph.flashBorder) then
                        pcall(function() active_graph.flashBorder:SetRenderOpacity(alpha) end)
                    end
                end
                return
            elseif active_graph.state == "line" then
                -- 等原生台词机 FinishRead == true（整句最后一个字打完）后，才点亮 Image_WaitNext + WaitLoop；打字期间持续保持隐藏
                if not active_graph.waitIconShown then
                    if is_current_line_revealed() then
                        active_graph.waitIconShown = true
                        set_native_wait_icon(true)
                    else
                        set_native_wait_icon(false)
                    end
                end
                if Conn.IsValid(active_graph.clickBtn) then
                    local okP, pressed = pcall(function() return active_graph.clickBtn:IsPressed() end)
                    if okP then
                        if pressed and not active_graph.clickWasPressed then
                            active_graph.clickWasPressed = true
                            Story.AdvanceGraph()
                            return
                        elseif not pressed then
                            active_graph.clickWasPressed = false
                        end
                    end
                end
            elseif active_graph.state == "choice" then
                set_native_wait_icon(false)
                if Conn.IsValid(active_graph.nativeChoiceWidget) then
                    pcall(function()
                        if not active_graph.nativeChoiceWidget:IsInViewport() then
                            active_graph.nativeChoiceWidget:AddToViewport(9500)
                        end
                        active_graph.nativeChoiceWidget:SetVisibility(0)
                    end)
                end
                if #active_graph.nativeChoiceButtons > 0 then
                    for idx, entry in ipairs(active_graph.nativeChoiceButtons) do
                        if Conn.IsValid(entry.btn) then
                            local okP, pressed = pcall(function() return entry.btn:IsPressed() end)
                            if okP then
                                if pressed and not entry.wasPressed then
                                    entry.wasPressed = true
                                    Story.SelectGraphChoice(idx)
                                    return
                                elseif not pressed then
                                    entry.wasPressed = false
                                end
                            end
                        end
                    end
                elseif #active_graph.fallbackChoiceButtons > 0 then
                    for idx, entry in ipairs(active_graph.fallbackChoiceButtons) do
                        if Conn.IsValid(entry.btn) then
                            local okH, hovered = pcall(function() return entry.btn:IsHovered() end)
                            local okP, pressed = pcall(function() return entry.btn:IsPressed() end)
                            if okH and hovered ~= entry.wasHovered then
                                entry.wasHovered = hovered
                                pcall(function()
                                    local tex = hovered and active_graph.outTexH or active_graph.outTexN
                                    if Conn.IsValid(tex) then entry.bg:SetBrushFromTexture(tex) end
                                    local tint = active_graph.usingNativeBtnTex and UI.Colors.White or (hovered and UI.Colors.CardHover or UI.Colors.CardBg)
                                    entry.bg:SetBrushColor(tint)
                                    entry.tb:SetColorAndOpacity({ SpecifiedColor = hovered and UI.Colors.White or UI.Colors.TextLight, ColorUseRule = 0 })
                                end)
                            end
                            if okP then
                                if pressed and not entry.wasPressed then
                                    entry.wasPressed = true
                                    Story.SelectGraphChoice(idx)
                                    return
                                elseif not pressed then
                                    entry.wasPressed = false
                                end
                            end
                        end
                    end
                end
            end
            return
        end

        -- 0b. 监听已武装的「040 后无缝接管」规则：
        -- 一旦原版 Comic 开始淡出（透明度下降 / 内黑遮罩出现 / 退出视口），立刻覆盖启动我们独立对象池中的 Comic（ZOrder=50），
        -- 绝不篡改原版 Comic，既无缝遮盖黑屏淡出，又彻底杜绝跳过/销毁崩溃！
        local anyArmed = false
        if #post_event_rules > 0 then
            for _, r in ipairs(post_event_rules) do
                if r._armed then anyArmed = true break end
            end
            if anyArmed then
                local comic = nil
                local comicActive = false
                local comicFadingOut = false
                -- 遍历全部 BCS_ComicEventWidget，优先锁定当前真正在视口中可见的那个（防止旧实例 Comic1 排在活跃实例 Comic2 前面导致漏检！）
                for _, c in ipairs(Conn.FindAll("BCS_ComicEventWidget")) do
                    if Conn.IsValid(c) and not string.find(c:GetFullName(), "Default__", 1, true) then
                        local okI, inVp = pcall(function() return c:IsInViewport() end)
                        local okV, vis  = pcall(function() return c:IsVisible() end)
                        if (okI and inVp == true) and (okV and vis == true) then
                            comic = c
                            comicActive = true
                            local okOp, op = pcall(function() return c:GetRenderOpacity() end)
                            if okOp and type(op) == "number" and op < 0.95 then
                                comicFadingOut = true
                            end
                            break
                        end
                    end
                end
                local now = os.clock()
                for _, r in ipairs(post_event_rules) do
                    if r._armed then
                        if comicActive and not comicFadingOut then
                            r._sawComicVisible = true
                            r._endedAt = nil
                        elseif r._sawComicVisible and (now - (r._armedAt or 0)) >= 0.8 and (comicFadingOut or not comicActive) then
                            r._endedAt = nil
                            trigger_armed_rules()
                            return
                        elseif (now - (r._armedAt or 0)) >= 1.5 and not r._sawComicVisible then
                            -- 快速跳过时若未正常展示 040，直接解除武装不强行接管
                            r._armed = false
                            r._endedAt = nil
                        end
                    end
                end
            end
        end

        -- 1. 监听原版 Event 画面（ScreenImageWidget 与 ComicEventWidget）进行图片替换与武装
        if #image_replacements == 0 and #post_event_rules == 0 then return end

        -- 仅在武装期间或台词/剧情事件活跃窗口内巡检，正常 3D 游玩期间零 GUObjectArray 遍历、零控件属性读取
        local nowScan = os.clock()
        if not anyArmed and nowScan > (event_scan_until or 0) then
            return
        end
        if not anyArmed and (nowScan - last_idle_scan_at) < 0.20 then
            return
        end
        last_idle_scan_at = nowScan

        local function inspect_image_slot(slotKey, img)
            if not Conn.IsValid(img) then return end
            local okRes, resObj = pcall(function() return img.Brush.ResourceObject end)
            if not okRes or not Conn.IsValid(resObj) then return end
            local okN, resName = pcall(function() return resObj:GetFullName() end)
            if not okN or not resName then return end

            arm_post_rules_for_name(resName)

            local rep = find_replacement_for_name(resName)
            if rep then
                local tex = Assets.LoadTextureFromFile(rep.file, true)
                if Conn.IsValid(tex) then
                    pcall(function() img:SetBrushResourceObject(tex) end)
                    Log.Info("Story", string.format("Replaced event image [%s] '%s' -> %s", slotKey, rep.targetPattern, rep.file))
                end
            end
        end

        if not Conn.IsValid(cached_sub) then
            cached_sub = Conn.FindFirst("BCS_ChobiScreenImageSubsystem")
        end
        if Conn.IsValid(cached_sub) then
            local aw = Values.Get(cached_sub, "ActiveWidget")
            if Conn.IsValid(aw) then
                local okI, inVp = pcall(function() return aw:IsInViewport() end)
                if okI and inVp == true then
                    inspect_image_slot("ScreenImage", Values.Get(aw, "ScreenImage"))
                end
            end
        end

        local comics = Conn.FindAll("BCS_ComicEventWidget")
        for idx, comic in ipairs(comics) do
            if Conn.IsValid(comic) then
                local okN, cName = pcall(function() return comic:GetFullName() end)
                if okN and cName and not string.find(cName, "Default__", 1, true) then
                    local okI, inVp = pcall(function() return comic:IsInViewport() end)
                    local okV, vis  = pcall(function() return comic:IsVisible() end)
                    if (okI and inVp == true) and (okV and vis == true) then
                        for _, propName in ipairs({ "ImageFull", "Image", "CrossFadeImage", "BK" }) do
                            inspect_image_slot("Comic" .. tostring(idx) .. "_" .. propName, Values.Get(comic, propName))
                        end
                    end
                end
            end
        end
    end, function()
        if active_graph.active then return true end
        for _, r in ipairs(post_event_rules) do
            if r._armed then return true end
        end
        if #image_replacements == 0 and #post_event_rules == 0 then return false end
        return (os.clock() - last_idle_scan_at) >= 0.25
    end)
end

--- 设置全局 CG 缩放总开关（"frame" = 强制全部缩进画框；"full" = 强制全部全屏；nil/"auto" = 按 JSON 各自配置）
--- 若当前正在显示 CG，会实时立刻刷新画面，方便调试对比！
function Story.SetGlobalFitOverride(mode)
    if mode == "auto" or mode == "" then
        global_fit_override = nil
    else
        global_fit_override = mode
    end
    if active_graph.active and active_graph.currentNode then
        apply_graph_cg_layout(active_graph.currentNode, active_graph.currentCgTex)
    end
    Log.Info("Story", "Global CG Fit Override = " .. tostring(global_fit_override or "auto (JSON)"))
    return global_fit_override
end

--- 运行期一键循环切换全局 CG 缩放模式：frame -> full -> auto（方便按键实时对比）
function Story.CycleGlobalFitOverride()
    if global_fit_override == nil then
        return Story.SetGlobalFitOverride("frame")
    elseif global_fit_override == "frame" or global_fit_override == true then
        return Story.SetGlobalFitOverride("full")
    else
        return Story.SetGlobalFitOverride(nil)
    end
end

function Story.SetImageReplacements(list)
    image_replacements = list or {}
    ensure_watcher()
end

function Story.SetCutsceneOverrides(list)
    cutscene_overrides = list or {}
    ensure_watcher()
end

function Story.SetPostEventContinuations(list)
    post_event_rules = list or {}
    ensure_watcher()
end

return Story
