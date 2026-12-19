local Assets = require("PukeyFramework.core.assets")
local Conn   = require("PukeyFramework.core.conn")
local Hooks  = require("PukeyFramework.core.hooks")
local Log    = require("PukeyFramework.core.log")
local Values = require("PukeyFramework.core.values")

local UI = {}

-- 原创哥特暗黑 + 霓虹玫红配色（程序化生成，未使用任何官方素材）
UI.Colors = {
    White       = { R = 1.0,  G = 1.0,  B = 1.0,  A = 1.0 },
    Transparent = { R = 0.0,  G = 0.0,  B = 0.0,  A = 0.0 },
    NeonRose    = { R = 0.94, G = 0.08, B = 0.35, A = 1.0 },
    RoseText    = { R = 0.92, G = 0.14, B = 0.38, A = 1.0 },
    VelvetBg    = { R = 0.04, G = 0.015, B = 0.035, A = 0.90 },
    CardBg      = { R = 0.07, G = 0.025, B = 0.055, A = 0.88 },
    CardHover   = { R = 0.94, G = 0.07, B = 0.35,  A = 0.98 },
    HeaderBg    = { R = 0.14, G = 0.02, B = 0.07,  A = 0.92 },
    Gold        = { R = 0.96, G = 0.78, B = 0.32, A = 1.0 },
    Mint        = { R = 0.18, G = 0.90, B = 0.62, A = 1.0 },
    MintBg      = { R = 0.06, G = 0.24, B = 0.17, A = 0.95 },
    Violet      = { R = 0.74, G = 0.22, B = 0.90, A = 1.0 },
    Danger      = { R = 1.00, G = 0.20, B = 0.34, A = 1.0 },
    TextLight   = { R = 0.96, G = 0.92, B = 0.95, A = 1.0 },
    TextMuted   = { R = 0.75, G = 0.60, B = 0.70, A = 1.0 },
}

local function slate_color(c)
    return { SpecifiedColor = c, ColorUseRule = 0 }
end

--- 以 1080p 为设计基准，按实际游戏视口等比缩放；同时限制宽度，兼容 720p 与超宽屏。
--- 这里读取的是游戏视口而不是 Windows 桌面分辨率，因此窗口模式和显示器 DPI 缩放也能工作。
function UI.GetViewportMetrics(world)
    world = world or Conn.GetWorld()
    local wll = Conn.StaticFind("/Script/UMG.Default__WidgetLayoutLibrary")
    if Conn.IsValid(wll) and Conn.IsValid(world) then
        local ok, size = pcall(function() return wll:GetViewportSize(world) end)
        local okDpi, dpi = pcall(function() return wll:GetViewportScale(world) end)
        dpi = (okDpi and tonumber(dpi) and dpi > 0) and dpi or 1.0
        if ok and size and tonumber(size.X) and tonumber(size.Y) and size.X > 0 and size.Y > 0 then
            -- GetViewportSize 返回物理像素，而 UMG DesiredSize/RenderScale 使用 Slate 逻辑单位。
            -- 在 4K + 150% DPI 下必须先除以 GetViewportScale，避免引擎与我们重复放大。
            local logicalWidth = size.X / dpi
            local logicalHeight = size.Y / dpi
            local scale = math.min(logicalHeight / 1080.0, logicalWidth / 1600.0)
            scale = math.max(0.5, math.min(3.0, scale))
            return {
                width = logicalWidth,
                height = logicalHeight,
                physicalWidth = size.X,
                physicalHeight = size.Y,
                dpiScale = dpi,
                scale = scale,
            }
        end
    end
    return { width = 1920, height = 1080, physicalWidth = 1920, physicalHeight = 1080, dpiScale = 1.0, scale = 1.0 }
end

function UI.GetViewportScale(world)
    return UI.GetViewportMetrics(world).scale
end

--- 自动解析本模组自带的哥特 UI 贴图目录
local function get_ui_assets_dir()
    local info = debug.getinfo(1, "S")
    local src = info and info.source or ""
    src = src:gsub("^@", ""):gsub("\\", "/")
    local modsRoot = src:match("^(.*)/Mods/shared/")
    if modsRoot then
        return modsRoot .. "/Mods/PukeyModFramework/assets/ui/"
    end
    return "ue4ss/Mods/PukeyModFramework/assets/ui/"
end

local function load_theme_textures()
    local dir = get_ui_assets_dir()
    return {
        frame        = Assets.LoadTextureFromFile(dir .. "gothic_frame.png", true),
        btnNormal    = Assets.LoadTextureFromFile(dir .. "btn_normal.png", true),
        btnHover     = Assets.LoadTextureFromFile(dir .. "btn_hover.png", true),
        btnActive    = Assets.LoadTextureFromFile(dir .. "btn_active.png", true),
        btnOutline   = Assets.LoadTextureFromFile(dir .. "btn_outline.png", true),
        btnOutHover  = Assets.LoadTextureFromFile(dir .. "btn_outline_hover.png", true),
    }
end

local function find_game_font_object()
    local fonts = Conn.FindAll("Font")
    local fallback = nil
    for _, f in ipairs(fonts) do
        if Conn.IsValid(f) then
            local name = f:GetFullName()
            if not string.find(name, "Default__", 1, true) then
                if string.find(name, "/Game/", 1, true) then
                    return f
                end
                if not fallback then fallback = f end
            end
        end
    end
    return fallback
end

local function apply_text_style(tb, text, size, color, fontObj)
    if fontObj and Conn.IsValid(fontObj) then
        pcall(function() tb.Font.FontObject = fontObj end)
    end
    if size then
        pcall(function() tb.Font.Size = size end)
    end
    if color then
        pcall(function() tb:SetColorAndOpacity(slate_color(color)) end)
    end
    if text ~= nil then
        pcall(function() tb:SetText(FText(tostring(text))) end)
    end
end

local function apply_border_tex(border, tex, fallbackColor)
    if Conn.IsValid(tex) then
        pcall(function()
            border:SetBrushFromTexture(tex)
            border:SetBrushColor(UI.Colors.White)
        end)
    elseif fallbackColor then
        pcall(function() border:SetBrushColor(fallbackColor) end)
    end
end

--- 创建原生游戏内哥特画框风格 UMG 面板（带倾斜角、起始页同款按钮风格、跨地图防崩溃）
--- @param name string 面板唯一标识
--- @param buildCallback function(panel) 控件构建回调
--- @param opts table|string|nil 可选配置：{ title, x, y, width, height, angle } 或直接传标题字符串
function UI.CreateInGamePanel(name, buildCallback, opts)
    local cfg = type(opts) == "table" and opts or {}
    local panelTitle = (type(opts) == "string" and opts)
        or cfg.title
        or ((name or "PukeyMod") .. " (非官方 / Unofficial)")

    local panel = {
        name = name or "PukeyInGameMenu",
        title = panelTitle,
        headerButton = cfg.headerButton, -- 可选右上角按钮: { label = "设置", onClick = fn }
        posX = cfg.x ~= nil and cfg.x or (cfg.center and 0 or 42),
        posY = cfg.y ~= nil and cfg.y or (cfg.center and 0 or 36),
        center = cfg.center == true,
        width = cfg.width or 430,
        height = cfg.height or 590,
        angle = cfg.angle ~= nil and cfg.angle or -2.2,
        worldAddr = 0,
        widget = nil,
        tree = nil,
        contentBox = nil,
        titleText = nil,
        headerBtnText = nil,
        visible = false,
        buttons = {},
        fontObj = nil,
        textures = {},
        buildCallback = buildCallback,
        onTick = nil,
        loopStarted = false,
        tickCount = 0,
        clickCooldownUntil = 0,
        inputCaptured = false,
        prevShowMouseCursor = nil,
        prevCursorShape = nil,
        prevCaptureMode = nil,
        prevAutoHideMouse = nil,
        cursorWidget = nil,
        cursorSlot = nil,
        rawLmbPending = false,
        rawLmbBound = false,
        viewportScale = 1.0,
        requestedScale = 1.0,
        viewportWidth = 1920,
        viewportHeight = 1080,
        physicalWidth = 1920,
        physicalHeight = 1080,
        dpiScale = 1.0,
        needsContentFit = false,
        frameSlot = nil,
    }

    function panel:GetViewportMetrics()
        return UI.GetViewportMetrics(Conn.GetWorld())
    end

    local function reset_refs()
        panel.visible = false
        panel.worldAddr = 0
        panel.widget = nil
        panel.tree = nil
        panel.frame, panel.rects = nil, nil
        panel.frameSlot = nil
        panel.needsContentFit = false
        panel.contentBox = nil
        panel.titleText = nil
        panel.headerBtnText = nil
        panel.cursorWidget = nil
        panel.cursorSlot = nil
        panel.buttons = {}
        panel.fontObj = nil
        panel.textures = {}
        Assets.ClearCache()
    end

    Hooks.OnMapLoaded(function() panel:SetVisible(false) end)
    Hooks.OnGameStateReady(function() panel:SetVisible(false) end)

    local function current_world_addr()
        local w = Conn.GetWorld()
        if not Conn.IsValid(w) then return 0 end
        local ok, addr = pcall(function() return w:GetAddress() end)
        return ok and addr or 0
    end

    function panel:IsAlive()
        local addr = current_world_addr()
        if addr == 0 or addr ~= self.worldAddr then
            return false
        end
        return Conn.IsValid(self.widget) and Conn.IsValid(self.tree) and Conn.IsValid(self.contentBox)
    end

    local function new_widget(classPath, objName)
        local cls = Conn.StaticFind(classPath)
        if not Conn.IsValid(cls) then return nil end
        return StaticConstructObject(cls, panel.tree, FName(objName))
    end

    function panel:AddText(text, size, color, padTop, padBottom)
        local tb = new_widget("/Script/UMG.TextBlock", self.name .. "_Txt_" .. tostring(math.random(100000, 999999)))
        if not tb then return nil end
        apply_text_style(tb, text, size or 12, color or UI.Colors.TextLight, self.fontObj)
        local slot = self.contentBox:AddChildToVerticalBox(tb)
        if Conn.IsValid(slot) then
            pcall(function() slot:SetPadding({ Left = 4, Top = padTop or 2, Right = 4, Bottom = padBottom or 2 }) end)
        end
        return {
            set = function(newText, newColor)
                if not panel:IsAlive() or not Conn.IsValid(tb) then return end
                if newText ~= nil then pcall(function() tb:SetText(FText(tostring(newText))) end) end
                if newColor then pcall(function() tb:SetColorAndOpacity(slate_color(newColor)) end) end
            end
        }
    end

    function panel:AddSection(title)
        return self:AddText(title, 10, UI.Colors.Gold, 7, 3)
    end

    function panel:AddProgressBar(initialLabel, fillColor)
        local lbl = self:AddText(initialLabel, 10, UI.Colors.TextLight, 2, 2)
        local pb = new_widget("/Script/UMG.ProgressBar", self.name .. "_Bar_" .. tostring(math.random(100000, 999999)))
        if pb then
            pcall(function()
                pb:SetFillColorAndOpacity(fillColor or UI.Colors.Mint)
                pb:SetPercent(0.0)
            end)
            local slot = self.contentBox:AddChildToVerticalBox(pb)
            if Conn.IsValid(slot) then
                pcall(function() slot:SetPadding({ Left = 4, Top = 0, Right = 4, Bottom = 5 }) end)
            end
        end
        return {
            set = function(text, percent, color)
                if not panel:IsAlive() then return end
                if lbl then lbl.set(text) end
                if Conn.IsValid(pb) then
                    local p = math.max(0.0, math.min(1.0, tonumber(percent) or 0.0))
                    pcall(function() pb:SetPercent(p) end)
                    if color then pcall(function() pb:SetFillColorAndOpacity(color) end) end
                end
            end
        }
    end

    function panel:AddCardBox()
        local border = new_widget("/Script/UMG.Border", self.name .. "_Card_" .. tostring(math.random(100000, 999999)))
        local vbox   = new_widget("/Script/UMG.VerticalBox", self.name .. "_CardVB_" .. tostring(math.random(100000, 999999)))
        if not border or not vbox then return nil end
        pcall(function()
            border:SetBrushColor(UI.Colors.CardBg)
            border:SetPadding({ Left = 10, Top = 6, Right = 10, Bottom = 6 })
            border:AddChild(vbox)
        end)
        local slot = self.contentBox:AddChildToVerticalBox(border)
        if Conn.IsValid(slot) then
            pcall(function() slot:SetPadding({ Left = 2, Top = 2, Right = 2, Bottom = 4 }) end)
        end
        local tb = new_widget("/Script/UMG.TextBlock", self.name .. "_CardTxt_" .. tostring(math.random(100000, 999999)))
        if tb then
            apply_text_style(tb, "...", 10, UI.Colors.TextMuted, self.fontObj)
            vbox:AddChildToVerticalBox(tb)
        end
        return {
            set = function(text, color)
                if not panel:IsAlive() or not Conn.IsValid(tb) then return end
                pcall(function() tb:SetText(FText(tostring(text))) end)
                if color then pcall(function() tb:SetColorAndOpacity(slate_color(color)) end) end
            end
        }
    end

    --- 游戏起始页主按钮风格（黑底切角牌匾 + 玫红字；悬停亮玫红底 + 白字）
    function panel:AddButton(label, hotkey, onClick)
        local btn   = new_widget("/Script/UMG.Button", self.name .. "_Btn_" .. tostring(math.random(100000, 999999)))
        local bg    = new_widget("/Script/UMG.Border", self.name .. "_BtnBg_" .. tostring(math.random(100000, 999999)))
        local tb    = new_widget("/Script/UMG.TextBlock", self.name .. "_BtnTxt_" .. tostring(math.random(100000, 999999)))
        if not btn or not bg or not tb then return nil end

        local displayText = hotkey and string.format("%s  %s", label, hotkey) or label
        apply_text_style(tb, displayText, 11, UI.Colors.RoseText, self.fontObj)
        pcall(function()
            btn.IsFocusable = false
            btn:SetBackgroundColor(UI.Colors.Transparent)
            bg:SetPadding({ Left = 14, Top = 8, Right = 14, Bottom = 8 })
            bg:SetHorizontalAlignment(2) -- HAlign_Center
            bg:SetVerticalAlignment(2)   -- VAlign_Center
            bg:SetVisibility(3) -- HitTestInvisible: 让外层 UButton 直接接收悬停与点击
            tb:SetVisibility(3) -- HitTestInvisible
            apply_border_tex(bg, self.textures.btnNormal, UI.Colors.CardBg)
            bg:AddChild(tb)
            btn:AddChild(bg)
        end)

        local slot = self.contentBox:AddChildToVerticalBox(btn)
        if Conn.IsValid(slot) then
            pcall(function() slot:SetPadding({ Left = 2, Top = 2, Right = 2, Bottom = 2 }) end)
        end

        local entry = {
            btn = btn,
            bg = bg,
            tb = tb,
            onClick = onClick,
            wasPressed = false,
            wasHovered = false,
            active = false,
            style = "main",
        }
        table.insert(self.buttons, entry)

        return {
            setLabel = function(newLabel, newHotkey)
                if not panel:IsAlive() or not Conn.IsValid(tb) then return end
                local txt = newHotkey and string.format("%s  %s", newLabel, newHotkey) or newLabel
                pcall(function() tb:SetText(FText(txt)) end)
            end,
            setActive = function(isActive)
                entry.active = isActive == true
                if panel:IsAlive() and Conn.IsValid(bg) then
                    local tex = entry.active and panel.textures.btnActive or panel.textures.btnNormal
                    local col = entry.active and UI.Colors.Mint or UI.Colors.RoseText
                    apply_border_tex(bg, tex, entry.active and UI.Colors.MintBg or UI.Colors.CardBg)
                    pcall(function() tb:SetColorAndOpacity(slate_color(col)) end)
                end
            end
        }
    end

    --- 双列哥特主按钮排（紧凑对称排版，避免纵向溢出画框）
    function panel:AddButtonRow(items)
        local hbox = new_widget("/Script/UMG.HorizontalBox", self.name .. "_BtnRow_" .. tostring(math.random(100000, 999999)))
        if not hbox then return {} end
        local rowSlot = self.contentBox:AddChildToVerticalBox(hbox)
        if Conn.IsValid(rowSlot) then
            pcall(function() rowSlot:SetPadding({ Left = 2, Top = 2, Right = 2, Bottom = 2 }) end)
        end

        local handles = {}
        for _, item in ipairs(items) do
            local btn = new_widget("/Script/UMG.Button", self.name .. "_RBtn_" .. tostring(math.random(100000, 999999)))
            local bg  = new_widget("/Script/UMG.Border", self.name .. "_RBg_" .. tostring(math.random(100000, 999999)))
            local tb  = new_widget("/Script/UMG.TextBlock", self.name .. "_RTxt_" .. tostring(math.random(100000, 999999)))
            if btn and bg and tb then
                local displayText = item.hotkey and string.format("%s %s", item.label, item.hotkey) or item.label
                apply_text_style(tb, displayText, 10, UI.Colors.RoseText, self.fontObj)
                pcall(function()
                    btn.IsFocusable = false
                    btn:SetBackgroundColor(UI.Colors.Transparent)
                    bg:SetPadding({ Left = 8, Top = 7, Right = 8, Bottom = 7 })
                    bg:SetHorizontalAlignment(2)
                    bg:SetVerticalAlignment(2)
                    bg:SetVisibility(3) -- HitTestInvisible
                    tb:SetVisibility(3) -- HitTestInvisible
                    apply_border_tex(bg, self.textures.btnNormal, UI.Colors.CardBg)
                    bg:AddChild(tb)
                    btn:AddChild(bg)
                end)
                local hSlot = hbox:AddChildToHorizontalBox(btn)
                if Conn.IsValid(hSlot) then
                    pcall(function()
                        hSlot:SetPadding({ Left = 2, Top = 0, Right = 2, Bottom = 0 })
                        hSlot:SetSize({ Value = 1.0, SizeRule = 1 }) -- Fill 等宽
                    end)
                end
                local entry = {
                    btn = btn,
                    bg = bg,
                    tb = tb,
                    onClick = item.onClick,
                    wasPressed = false,
                    wasHovered = false,
                    active = false,
                    style = "main",
                }
                table.insert(self.buttons, entry)
                table.insert(handles, {
                    setLabel = function(newLabel, newHotkey)
                        if not panel:IsAlive() or not Conn.IsValid(tb) then return end
                        local txt = newHotkey and string.format("%s %s", newLabel, newHotkey) or newLabel
                        pcall(function() tb:SetText(FText(txt)) end)
                    end,
                    setActive = function(isActive)
                        entry.active = isActive == true
                        if panel:IsAlive() and Conn.IsValid(bg) then
                            local tex = entry.active and panel.textures.btnActive or panel.textures.btnNormal
                            local col = entry.active and UI.Colors.Mint or UI.Colors.RoseText
                            apply_border_tex(bg, tex, entry.active and UI.Colors.MintBg or UI.Colors.CardBg)
                            pcall(function() tb:SetColorAndOpacity(slate_color(col)) end)
                        end
                    end
                })
            end
        end
        return handles
    end

    --- 游戏起始页左侧细银边透底按钮风格（匹配 Discord / 问题反馈按钮）
    function panel:AddQuickRow(items)
        local hbox = new_widget("/Script/UMG.HorizontalBox", self.name .. "_HBox_" .. tostring(math.random(100000, 999999)))
        if not hbox then return end
        local slot = self.contentBox:AddChildToVerticalBox(hbox)
        if Conn.IsValid(slot) then
            pcall(function() slot:SetPadding({ Left = 2, Top = 4, Right = 2, Bottom = 2 }) end)
        end
        for _, item in ipairs(items) do
            local btn = new_widget("/Script/UMG.Button", self.name .. "_QBtn_" .. tostring(math.random(100000, 999999)))
            local bg  = new_widget("/Script/UMG.Border", self.name .. "_QBg_" .. tostring(math.random(100000, 999999)))
            local tb  = new_widget("/Script/UMG.TextBlock", self.name .. "_QTxt_" .. tostring(math.random(100000, 999999)))
            if btn and bg and tb then
                apply_text_style(tb, item.label, 10, UI.Colors.TextLight, self.fontObj)
                pcall(function()
                    btn:SetBackgroundColor(UI.Colors.Transparent)
                    bg:SetPadding({ Left = 8, Top = 6, Right = 8, Bottom = 6 })
                    bg:SetHorizontalAlignment(2)
                    bg:SetVerticalAlignment(2)
                    apply_border_tex(bg, self.textures.btnOutline, UI.Colors.CardBg)
                    bg:AddChild(tb)
                    btn:AddChild(bg)
                end)
                local hSlot = hbox:AddChildToHorizontalBox(btn)
                if Conn.IsValid(hSlot) then
                    pcall(function() hSlot:SetPadding({ Left = 2, Top = 0, Right = 2, Bottom = 0 }) end)
                end
                table.insert(self.buttons, {
                    btn = btn,
                    bg = bg,
                    tb = tb,
                    onClick = item.onClick,
                    wasPressed = false,
                    wasHovered = false,
                    active = false,
                    style = "outline",
                })
            end
        end
    end

    function panel:EnsureBuilt()
        if self:IsAlive() then return true end
        if self._building then return false end
        self._building = true
        reset_refs()

        local world = Conn.GetWorld()
        local pc = Conn.GetPlayerController()
        local wbl = Conn.StaticFind("/Script/UMG.Default__WidgetBlueprintLibrary")
        local userWidgetCls = Conn.StaticFind("/Script/UMG.UserWidget")
        local treeCls = Conn.StaticFind("/Script/UMG.WidgetTree")

        if not Conn.IsValid(world) or not Conn.IsValid(pc) or not Conn.IsValid(wbl) or not Conn.IsValid(userWidgetCls) then
            Log.Warn("UI", "World/PlayerController/WidgetBlueprintLibrary not ready yet.")
            self._building = false
            return false
        end

        local ok, err = pcall(function()
            local w = wbl:Create(world, userWidgetCls, pc)
            if not Conn.IsValid(w) then
                error("WidgetBlueprintLibrary:Create returned invalid widget")
            end
            if not Conn.IsValid(w.WidgetTree) and Conn.IsValid(treeCls) then
                w.WidgetTree = StaticConstructObject(treeCls, w, FName("WidgetTree"))
            end

            self.widget = w
            self.tree = w.WidgetTree
            self.worldAddr = current_world_addr()
            local viewport = self:GetViewportMetrics()
            self.viewportScale = viewport.scale
            self.requestedScale = viewport.scale
            self.viewportWidth = viewport.width
            self.viewportHeight = viewport.height
            self.physicalWidth = viewport.physicalWidth
            self.physicalHeight = viewport.physicalHeight
            self.dpiScale = viewport.dpiScale
            self.fontObj = find_game_font_object()
            self.textures = load_theme_textures()

            local canvas = new_widget("/Script/UMG.CanvasPanel", self.name .. "_Canvas")
            pcall(function() canvas:SetVisibility(4) end) -- SelfHitTestInvisible
            self.tree.RootWidget = canvas

            -- 关键防 GC 崩溃保护：将运行时动态加载的 UTexture2D 绑定到隐藏 UImage 挂在 Canvas 下，
            -- 让 UE5 垃圾回收器 (GC) 持有强引用，彻底防止 60 秒后悬停切换贴图时读到已回收指针而闪退！
            for texKey, texObj in pairs(self.textures) do
                if Conn.IsValid(texObj) then
                    local holder = new_widget("/Script/UMG.Image", self.name .. "_TexPin_" .. texKey)
                    if holder then
                        pcall(function()
                            holder:SetBrushFromTexture(texObj, false)
                            holder:SetVisibility(1) -- Collapsed (不可见但保持强引用)
                            canvas:AddChildToCanvas(holder)
                        end)
                    end
                end
            end

            -- 起始页面同款暗银雕花哥特画框 + 优雅倾斜角
            local frameBorder = new_widget("/Script/UMG.Border", self.name .. "_GothicFrame")
            pcall(function() frameBorder:SetVisibility(4) end) -- SelfHitTestInvisible
            apply_border_tex(frameBorder, self.textures.frame, UI.Colors.VelvetBg)
            frameBorder:SetPadding({ Left = 34, Top = 36, Right = 34, Bottom = 34 })
            self.frame = frameBorder
            frameBorder:SetRenderTransformAngle(self.angle)
            pcall(function()
                local pivot = self.center and 0.5 or 0.0
                frameBorder:SetRenderTransformPivot({ X = pivot, Y = pivot })
                frameBorder:SetRenderScale({ X = self.viewportScale, Y = self.viewportScale })
            end)

            local cSlot = canvas:AddChildToCanvas(frameBorder)
            if Conn.IsValid(cSlot) then
                if self.center then
                    pcall(function()
                        cSlot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
                        cSlot:SetAlignment({ X = 0.5, Y = 0.5 })
                    end)
                end
                local positionScale = self.center and 1.0 or self.viewportScale
                cSlot:SetPosition({ X = self.posX * positionScale, Y = self.posY * positionScale })
                cSlot:SetSize({ X = self.width, Y = self.height })
                cSlot:SetAutoSize(true)
            end

            local rootVBox = new_widget("/Script/UMG.VerticalBox", self.name .. "_RootVBox")
            frameBorder:AddChild(rootVBox)
            self.contentBox = rootVBox

            -- 顶部标题栏（标题 + 可选右上角按钮）
            local hdrRow = new_widget("/Script/UMG.HorizontalBox", self.name .. "_HdrRow")
            local hdrTxt = new_widget("/Script/UMG.TextBlock", self.name .. "_HdrTxt")
            apply_text_style(hdrTxt, self.title, 13, UI.Colors.NeonRose, self.fontObj)
            self.titleText = hdrTxt

            if hdrRow then
                local tSlot = hdrRow:AddChildToHorizontalBox(hdrTxt)
                if Conn.IsValid(tSlot) then
                    pcall(function()
                        tSlot:SetSize({ Value = 1.0, SizeRule = 1 }) -- Fill
                        tSlot:SetVerticalAlignment(2) -- Center
                        tSlot:SetPadding({ Left = 4, Top = 0, Right = 6, Bottom = 0 })
                    end)
                end

                if self.headerButton and type(self.headerButton) == "table" then
                    local hBtn = new_widget("/Script/UMG.Button", self.name .. "_HdrBtn")
                    local hBg  = new_widget("/Script/UMG.Border", self.name .. "_HdrBtnBg")
                    local hTb  = new_widget("/Script/UMG.TextBlock", self.name .. "_HdrBtnTxt")
                    if hBtn and hBg and hTb then
                        local btnLabel = type(self.headerButton.label) == "function"
                            and self.headerButton.label()
                            or (self.headerButton.label or "设置")
                        apply_text_style(hTb, btnLabel, 10, UI.Colors.TextLight, self.fontObj)
                        self.headerBtnText = hTb
                        pcall(function()
                            hBtn.IsFocusable = false
                            hBtn:SetBackgroundColor(UI.Colors.Transparent)
                            hBg:SetPadding({ Left = 10, Top = 4, Right = 10, Bottom = 4 })
                            hBg:SetHorizontalAlignment(2)
                            hBg:SetVerticalAlignment(2)
                            hBg:SetVisibility(3) -- HitTestInvisible
                            hTb:SetVisibility(3) -- HitTestInvisible
                            apply_border_tex(hBg, self.textures.btnOutline, UI.Colors.CardBg)
                            hBg:AddChild(hTb)
                            hBtn:AddChild(hBg)
                        end)
                        local bSlot = hdrRow:AddChildToHorizontalBox(hBtn)
                        if Conn.IsValid(bSlot) then
                            pcall(function() bSlot:SetVerticalAlignment(2) end)
                        end
                        table.insert(self.buttons, {
                            btn = hBtn,
                            bg = hBg,
                            tb = hTb,
                            onClick = self.headerButton.onClick,
                            wasPressed = false,
                            wasHovered = false,
                            active = false,
                            style = "outline",
                        })
                    end
                end

                local hdrSlot = rootVBox:AddChildToVerticalBox(hdrRow)
                if Conn.IsValid(hdrSlot) then
                    pcall(function()
                        hdrSlot:SetPadding({ Left = 0, Top = 2, Right = 0, Bottom = 8 })
                    end)
                end
            end

            if self.buildCallback then
                self.buildCallback(self)
            end

            -- AddToViewport 后首个布局帧再读取 DesiredSize；构建时尚未排版，尺寸可能为零。
            self.frameSlot = cSlot
            self.needsContentFit = true

            -- 3D 场景专用游戏内虚拟光标（置顶 + HitTestInvisible 不挡点击）
            local curOuter = new_widget("/Script/UMG.Border", self.name .. "_VirtCursorOuter")
            local curInner = new_widget("/Script/UMG.Border", self.name .. "_VirtCursorInner")
            if curOuter and curInner then
                pcall(function()
                    curOuter:SetBrushColor(UI.Colors.NeonRose)
                    curOuter:SetPadding({ Left = 3, Top = 3, Right = 3, Bottom = 3 })
                    curOuter:SetRenderTransformAngle(45.0)
                    curOuter:SetVisibility(1) -- 默认隐藏，仅 3D 无硬件光标模式下自动显形
                    curInner:SetBrushColor(UI.Colors.White)
                    curInner:SetVisibility(3) -- 子控件也强制 HitTestInvisible，绝不拦截鼠标点击
                    curOuter:AddChild(curInner)
                    local curSlot = canvas:AddChildToCanvas(curOuter)
                    if Conn.IsValid(curSlot) then
                        curSlot:SetSize({ X = 12, Y = 12 })
                        curSlot:SetPosition({ X = 240, Y = 260 })
                        curSlot:SetZOrder(100)
                        self.cursorSlot = curSlot
                    end
                    self.cursorWidget = curOuter
                end)
            end

            w:AddToViewport(9999)
            self.visible = true
        end)

        if not ok then
            Log.Error("UI", "Build in-game UMG failed: " .. tostring(err))
            reset_refs()
            self._building = false
            return false
        end

        self._building = false
        self:_startSingleLoop()
        Log.Info("UI", string.format("Built %s at physical %.0fx%.0f, logical %.0fx%.0f, DPI %.3f, scale %.3f",
            self.name, self.physicalWidth, self.physicalHeight, self.viewportWidth, self.viewportHeight,
            self.dpiScale, self.viewportScale))
        return true
    end

    local function update_button_visual(entry, hovered)
        if not Conn.IsValid(entry.bg) or not Conn.IsValid(entry.tb) then return end
        if entry.style == "outline" then
            if hovered then
                apply_border_tex(entry.bg, panel.textures.btnOutHover, UI.Colors.CardHover)
                pcall(function() entry.tb:SetColorAndOpacity(slate_color(UI.Colors.White)) end)
            else
                apply_border_tex(entry.bg, panel.textures.btnOutline, UI.Colors.CardBg)
                pcall(function() entry.tb:SetColorAndOpacity(slate_color(UI.Colors.TextLight)) end)
            end
        else
            if hovered then
                apply_border_tex(entry.bg, panel.textures.btnHover, UI.Colors.CardHover)
                pcall(function() entry.tb:SetColorAndOpacity(slate_color(UI.Colors.White)) end)
            elseif entry.active then
                apply_border_tex(entry.bg, panel.textures.btnActive, UI.Colors.MintBg)
                pcall(function() entry.tb:SetColorAndOpacity(slate_color(UI.Colors.Mint)) end)
            else
                apply_border_tex(entry.bg, panel.textures.btnNormal, UI.Colors.CardBg)
                pcall(function() entry.tb:SetColorAndOpacity(slate_color(UI.Colors.RoseText)) end)
            end
        end
    end

    local function fitContentToViewport(self)
        if not self.needsContentFit or not Conn.IsValid(self.frame) then return end
        local ok, desired = pcall(function() return self.frame:GetDesiredSize() end)
        if not ok or not desired or desired.X <= 0 or desired.Y <= 0 then return end
        self.needsContentFit = false

        local fitScale = math.min(self.requestedScale,
            (self.viewportWidth * 0.90) / desired.X,
            (self.viewportHeight * 0.90) / desired.Y)
        fitScale = math.max(0.35, fitScale)
        self.viewportScale = fitScale
        pcall(function()
            self.frame:SetRenderScale({ X = fitScale, Y = fitScale })
            if not self.center and Conn.IsValid(self.frameSlot) then
                self.frameSlot:SetPosition({ X = self.posX * fitScale, Y = self.posY * fitScale })
            end
        end)
        Log.Info("UI", string.format("Content fit set %s scale to %.3f (desired %.0fx%.0f, viewport %.0fx%.0f)",
            self.name, fitScale, desired.X, desired.Y, self.viewportWidth, self.viewportHeight))
    end

    -- Reconstruct this menu's auto-sized boxes without marshaling FGeometry.
    local function layoutHit(self, x, y)
        local size = self.frame:GetDesiredSize()
        local w,h = size.X,size.Y
        if w <= 68 or h <= 70 then return nil end
        local r = self.rects
        if not r or r.w ~= w or r.h ~= h or os.clock() > r.expiry then
            r = {w=w,h=h,expiry=os.clock()+0.5}
            local map,parents = {},{}
            for _,e in ipairs(self.buttons) do
                map[e.btn:GetAddress()] = e
                parents[e.btn:GetParent():GetAddress()] = true
            end
            local function add(child,left,top,width,height)
                local e = map[child:GetAddress()]
                if e then r[#r+1]={e,left,top,width,height} end
            end
            local top = 36
            for i=0,self.contentBox:GetChildrenCount()-1 do
                local row = self.contentBox:GetChildAt(i)
                local pad = row.Slot.Padding
                local rh = row:GetDesiredSize().Y
                top = top + pad.Top
                local left = 34 + pad.Left
                local width = w - 68 - pad.Left - pad.Right
                if map[row:GetAddress()] then
                    add(row,left,top,width,rh)
                elseif parents[row:GetAddress()] then
                    local n = row:GetChildrenCount()
                    for j=0,n-1 do
                        local child = row:GetChildAt(j)
                        local cw = child:GetDesiredSize().X
                        if i == 0 then
                            add(child,left+width-cw,top,cw,rh)
                        else
                            local cp = child.Slot.Padding
                            local span = child.Slot.Size.SizeRule == 1 and width/n or cw+cp.Left+cp.Right
                            add(child,left+cp.Left,top,span-cp.Left-cp.Right,rh)
                            left = left + span
                        end
                    end
                end
                top = top + rh + pad.Bottom
            end
            self.rects = r
        end
        local a = math.rad(-self.angle)
        local scale = self.viewportScale or 1.0
        local px = self.center and self.viewportWidth / 2 or self.posX * scale
        local py = self.center and self.viewportHeight / 2 or self.posY * scale
        local dx,dy
        if self.center then
            dx,dy = (x-px)/scale,(y-py)/scale
        else
            dx,dy = (x-px)/scale-w/2,(y-py)/scale-h/2
        end
        local lx = w/2+dx*math.cos(a)-dy*math.sin(a)
        local ly = h/2+dx*math.sin(a)+dy*math.cos(a)
        for _,b in ipairs(r) do
            if lx>=b[2] and ly>=b[3] and lx<b[2]+b[4] and ly<b[3]+b[5] then return b[1] end
        end
    end

    function panel:_startSingleLoop()
        if self.loopStarted then return end
        self.loopStarted = true

        -- Only queue input here; dispatch on the game thread after hit testing.
        if RegisterKeyBind and Key and Key.LEFT_MOUSE_BUTTON then
            local ok, err = pcall(function()
                RegisterKeyBind(Key.LEFT_MOUSE_BUTTON, function()
                    if self.visible then self.rawLmbPending = true end
                end)
            end)
            self.rawLmbBound = ok
            if not ok then Log.Warn("UI", "LMB bind: " .. tostring(err)) end
        else
            Log.Warn("UI", "LMB binding unavailable")
        end

        Values.RegisterTick("UI:" .. self.name, function()
            if not self.visible or not self:IsAlive() then return end

            local viewport = self:GetViewportMetrics()
            if math.abs(viewport.scale - self.requestedScale) > 0.001
                or viewport.width ~= self.viewportWidth or viewport.height ~= self.viewportHeight then
                Log.Info("UI", string.format("Viewport changed to %dx%d; rebuilding %s at scale %.3f",
                    viewport.width, viewport.height, self.name, viewport.scale))
                self:Rebuild()
                return
            end

            fitContentToViewport(self)

            local is3DVirtual = (self.inputCaptured and self.prevShowMouseCursor == false)
            local vx,vy,target
            local absPos = nil
            local world = Conn.GetWorld()
            local sbl = Conn.StaticFind("/Script/UMG.Default__SlateBlueprintLibrary")
            local mouseLayout = Conn.StaticFind("/Script/UMG.Default__WidgetLayoutLibrary")
            if Conn.IsValid(mouseLayout) then
                local okAbs, ap = pcall(function() return mouseLayout:GetMousePositionOnPlatform() end)
                if okAbs and ap then absPos = ap end
            end
            -- Platform mouse coordinates are physical pixels; Slate geometry uses logical units.
            -- Normalize once here so hit testing works at 1080p, 1440p, 4K and fractional DPI.
            local slateAbsPos = nil
            if absPos and viewport.dpiScale and viewport.dpiScale > 0 then
                slateAbsPos = {
                    X = absPos.X / viewport.dpiScale,
                    Y = absPos.Y / viewport.dpiScale,
                }
            end

            -- Viewport coordinates drive the layout fallback in both 2D and 3D. This avoids
            -- UE4SS returning an empty FGeometry for dynamically-created buttons.
            if is3DVirtual then
                local wll = Conn.StaticFind("/Script/UMG.Default__WidgetLayoutLibrary")
                if Conn.IsValid(world) and Conn.IsValid(wll) then
                    local okAbs, ap = pcall(function() return wll:GetMousePositionOnPlatform() end)
                    if okAbs and ap then absPos = ap end
                end
            end
            if Conn.IsValid(world) and Conn.IsValid(mouseLayout) then
                local okPos, pos = pcall(function() return mouseLayout:GetMousePositionOnViewport(world) end)
                if okPos and pos and pos.X and pos.Y then
                    vx,vy = pos.X,pos.Y
                    if is3DVirtual and Conn.IsValid(self.cursorWidget) and Conn.IsValid(self.cursorSlot) then
                        pcall(function()
                            self.cursorWidget:SetVisibility(3) -- HitTestInvisible
                            self.cursorSlot:SetPosition({ X = pos.X - 6, Y = pos.Y - 6 })
                        end)
                    end
                end
            end
            if not is3DVirtual and Conn.IsValid(self.cursorWidget) then
                pcall(function() self.cursorWidget:SetVisibility(1) end)
            end

            local now = os.clock()
            local canClick = now >= (self.clickCooldownUntil or 0)
            local rawClick = self.rawLmbPending
            self.rawLmbPending = false

            local lmbDown = rawClick
            if not lmbDown then
                local pcForClick = Conn.GetPlayerController()
                if Conn.IsValid(pcForClick) then
                    local okLmb, down = pcall(function()
                        return pcForClick:IsInputKeyDown({ KeyName = FName("LeftMouseButton") })
                    end)
                    lmbDown = okLmb and (down == true) or false
                end
            end

            local edge = rawClick or (lmbDown and not self.lastLmb)
            self.lastLmb = lmbDown
            local hit, geoError = false, nil
            -- Use the rendered cursor and button from the same Slate layout pass.
            local tip
            if is3DVirtual and Conn.IsValid(sbl) and Conn.IsValid(self.cursorWidget) then
                local ok, point = pcall(function()
                    local g = self.cursorWidget:GetCachedGeometry()
                    local size = sbl:GetLocalSize(g)
                    if size.X <= 0 or size.Y <= 0 then return nil end
                    local v = sbl:LocalToAbsolute(g, { X = size.X / 2, Y = size.Y / 2 })
                    return { X = v.X, Y = v.Y }
                end)
                if ok then tip = point else geoError = tostring(point) end
            end
            if vx and (self.center or (is3DVirtual and self.name == "PukeyCheatMenuUMG")) then
                local ok, result = pcall(layoutHit,self,vx,vy)
                if ok then target=result else geoError=tostring(result) end
                if edge then Log.Info("UI", "Layout hit viewport="..vx..","..vy.." target="..tostring(target ~= nil).." rects="..tostring(self.rects and #self.rects).." err="..tostring(geoError)) end
            end
            for _, entry in ipairs(self.buttons or {}) do
                if Conn.IsValid(entry.btn) then
                    local okH, hovered = pcall(function() return entry.btn:IsHovered() end)
                    local okP, pressed = pcall(function() return entry.btn:IsPressed() end)
                    local isHovered = (okH and hovered == true) or false

                    if target then
                        isHovered = entry == target
                    elseif tip then
                        local ok, inside = pcall(function()
                            local g = entry.btn:GetCachedGeometry()
                            local sz = sbl:GetLocalSize(g)
                            local pt = sbl:AbsoluteToLocal(g, tip)
                            if sz.X <= 0 or sz.Y <= 0 then return nil end
                            return pt.X >= 0 and pt.Y >= 0 and pt.X < sz.X and pt.Y < sz.Y
                        end)
                        if ok and inside ~= nil then
                            isHovered = inside
                        elseif not ok then
                            geoError = tostring(inside)
                        end
                    elseif not isHovered and slateAbsPos and Conn.IsValid(sbl) then
                        local positions = { slateAbsPos }
                        if viewport.dpiScale ~= 1.0 then table.insert(positions, absPos) end
                        for _, position in ipairs(positions) do
                            local ok, inside = pcall(function()
                                return sbl:IsUnderLocation(entry.btn:GetCachedGeometry(), position)
                            end)
                            -- Geometry fallback for non-centered legacy panels.
                            if not ok then
                                geoError = tostring(inside)
                            elseif inside == true then
                                isHovered = true
                                break
                            end
                        end
                    end

                    if isHovered ~= entry.wasHovered then
                        entry.wasHovered = isHovered
                        update_button_visual(entry, isHovered)
                    end

                    hit = hit or isHovered
                    local isActivelyPressed = (not target and okP and pressed == true) or (isHovered and lmbDown)
                    if isActivelyPressed and not entry.wasPressed then
                        entry.wasPressed = true
                        if canClick and entry.onClick then
                            self.clickCooldownUntil = now + 0.25
                            Log.Info("UI", "Dispatch raw=" .. tostring(rawClick) .. " hover=" .. tostring(isHovered))
                            local success, err = pcall(entry.onClick)
                            if not success then Log.Warn("UI", "Click: " .. tostring(err)) end
                            return -- 若回调触发 Rebuild，立即中止本帧剩余按钮遍历
                        end
                    elseif not isActivelyPressed then
                        entry.wasPressed = false
                    end
                end
            end
            if edge or self.probeInput then
                self.probeInput = false
                Log.Info("UI", string.format("Input bind=%s raw=%s down=%s hit=%s abs=%s geoError=%s",
                    tostring(self.rawLmbBound), tostring(rawClick), tostring(lmbDown),
                    tostring(hit), tostring(absPos ~= nil), tostring(geoError)))
            end
            self.tickCount = self.tickCount + 1
            if self.onTick and (self.tickCount % 12 == 0) then
                pcall(self.onTick)
            end
        end)
    end

    function panel:SetOnTick(fn)
        self.onTick = fn
    end

    local function center_mouse_cursor()
        local pc = Conn.GetPlayerController()
        if not Conn.IsValid(pc) then return end
        local viewport = panel:GetViewportMetrics()
        pcall(function()
            pc:SetMouseLocation(
                math.floor(viewport.physicalWidth * 0.5 + 0.5),
                math.floor(viewport.physicalHeight * 0.5 + 0.5))
        end)
    end

    local function enter_ui_input_mode()
        local world = Conn.GetWorld()
        local pc = Conn.GetPlayerController()
        local wbl = Conn.StaticFind("/Script/UMG.Default__WidgetBlueprintLibrary")
        local gps = Conn.StaticFind("/Script/Engine.Default__GameplayStatics")
        local uinav = Conn.FindFirst("UINavPCComponent")
        if not Conn.IsValid(pc) then return end

        if not panel.inputCaptured then
            local okPrev, prevCursor = pcall(function() return pc.bShowMouseCursor end)
            local okShape, prevShape = pcall(function() return pc.CurrentMouseCursor end)
            local okCap, prevCap = false, nil
            if Conn.IsValid(gps) and Conn.IsValid(world) then
                okCap, prevCap = pcall(function() return gps:GetViewportMouseCaptureMode(world) end)
            end
            if Conn.IsValid(uinav) then
                local okAh, ah = pcall(function() return uinav.AutoHideMouse end)
                if okAh then panel.prevAutoHideMouse = ah end
            end
            panel.prevShowMouseCursor = okPrev and (prevCursor == true or prevCursor == 1) or false
            panel.prevCursorShape = okShape and prevShape or 1
            panel.prevCaptureMode = okCap and prevCap or 1
            panel.inputCaptured = true
            Log.Info("UI", string.format("Enter UI mode (prevCursor=%s, prevShape=%s, prevCapture=%s, uinav=%s, autoHide=%s)",
                tostring(panel.prevShowMouseCursor), tostring(panel.prevCursorShape), tostring(panel.prevCaptureMode),
                tostring(Conn.IsValid(uinav)), tostring(panel.prevAutoHideMouse)))
        end

        -- 标题页等原生 2D UI 已有自己的输入模式。不要把焦点转给临时面板，
        -- 否则关闭面板后第一次点击只会被 Slate 用来恢复焦点，而不会触发原生按钮。
        -- 此模式下面板按钮由现有 UButton/原始鼠标命中逻辑处理，不需要抢占焦点。
        if panel.prevShowMouseCursor then
            center_mouse_cursor()
            Log.Info("UI", "Preserve native 2D input mode (no focus transfer)")
            return
        end

        pcall(function()
            if Conn.IsValid(panel.widget) then
                panel.widget.bIsFocusable = true
                panel.widget:SetCursor(1) -- EMouseCursor::Default
            end
        end)

        -- 1. 解除 UINavigation 自动隐藏鼠标，并显式开启光标
        if Conn.IsValid(uinav) then
            pcall(function() uinav.AutoHideMouse = 0 end) -- EAutoHideMouse::Never
            pcall(function() uinav:SetShowMouseCursor(true) end)
        end

        -- 2. 解除 3D 视口永久鼠标捕获
        if Conn.IsValid(gps) and Conn.IsValid(world) then
            pcall(function() gps:SetViewportMouseCaptureMode(world, 0) end) -- NoCapture
        end

        -- 3. 先置 bShowMouseCursor = true 再调用带 bFlushInput = true 的 SetInputMode + SetKeyboardFocus 触发 Slate 释放 ClipCursor
        pcall(function()
            pc.bShowMouseCursor = true
            pc.bEnableClickEvents = true
            pc.bEnableMouseOverEvents = true
            pc.CurrentMouseCursor = 1 -- EMouseCursor::Default
            pc.DefaultMouseCursor = 1
        end)

        if not panel.prevShowMouseCursor then
            pcall(function() pc:SetIgnoreLookInput(true) end)
            pcall(function() pc:SetIgnoreMoveInput(true) end)
            -- 延迟 1 帧 (50ms) 等 AddToViewport 完成 Slate 构造后再抢占焦点，强制打断 3D 视口的 CapturePermanently(2) 与 ClipCursor
            ExecuteWithDelay(50, function()
                ExecuteInGameThread(function()
                    if not panel.visible or not panel:IsAlive() then return end
                    local pc2  = Conn.GetPlayerController()
                    local wbl2 = Conn.StaticFind("/Script/UMG.Default__WidgetBlueprintLibrary")
                    local uin2 = Conn.FindFirst("UINavPCComponent")
                    if Conn.IsValid(pc2) then
                        pcall(function()
                            pc2.bShowMouseCursor = true
                            pc2.bEnableClickEvents = true
                            pc2.bEnableMouseOverEvents = true
                            pc2.CurrentMouseCursor = 1
                            pc2.DefaultMouseCursor = 1
                        end)
                        if Conn.IsValid(uin2) then
                            pcall(function() uin2:SetShowMouseCursor(true) end)
                        end
                        if Conn.IsValid(wbl2) then
                            local switched, reason = pcall(function()
                                wbl2:SetInputMode_GameAndUIEx(pc2, panel.widget, 0, false, true)
                            end)
                            Log.Info("UI", "GameAndUI call=" .. tostring(switched) .. " " .. tostring(reason))
                        else
                            Log.Warn("UI", "WidgetBlueprintLibrary unavailable")
                        end
                        pcall(function() panel.widget:SetKeyboardFocus() end)
                        center_mouse_cursor()
                    end
                end)
            end)
        elseif Conn.IsValid(wbl) then
            pcall(function()
                wbl:SetInputMode_GameAndUIEx(pc, panel.widget, 0, false, false)
            end)
        end
    end

    local function restore_game_input_mode()
        if not panel.inputCaptured then return end
        local was3DMode = (panel.prevShowMouseCursor == false)
        local prevShape = panel.prevCursorShape
        local prevCap   = panel.prevCaptureMode
        local prevAh    = panel.prevAutoHideMouse
        panel.inputCaptured = false
        panel.prevShowMouseCursor = nil
        panel.prevCursorShape = nil
        panel.prevCaptureMode = nil
        panel.prevAutoHideMouse = nil

        local world = Conn.GetWorld()
        local pc = Conn.GetPlayerController()
        local wbl = Conn.StaticFind("/Script/UMG.Default__WidgetBlueprintLibrary")
        local gps = Conn.StaticFind("/Script/Engine.Default__GameplayStatics")
        local uinav = Conn.FindFirst("UINavPCComponent")
        if not Conn.IsValid(pc) then return end

        if was3DMode then
            pcall(function() pc:SetIgnoreLookInput(false) end)
            pcall(function() pc:SetIgnoreMoveInput(false) end)
            if Conn.IsValid(uinav) then
                if prevAh ~= nil then pcall(function() uinav.AutoHideMouse = prevAh end) end
                pcall(function() uinav:SetShowMouseCursor(false) end)
            end
            pcall(function()
                pc.bShowMouseCursor = false
                if prevShape ~= nil then pc.CurrentMouseCursor = prevShape end
            end)
            if Conn.IsValid(gps) and Conn.IsValid(world) and prevCap ~= nil then
                pcall(function() gps:SetViewportMouseCaptureMode(world, prevCap) end)
            end
            if Conn.IsValid(wbl) then
                pcall(function() wbl:SetInputMode_GameOnly(pc, true) end)
                pcall(function() wbl:SetFocusToGameViewport() end)
            end
        else
            -- 打开时没有改变 2D 输入模式，因此关闭时也不能调用 GameOnly/GameAndUI
            -- 或 SetFocusToGameViewport 覆盖游戏原生 UINav 的焦点与鼠标状态。
            pcall(function()
                pc.bShowMouseCursor = true
                if prevShape ~= nil then
                    pc.CurrentMouseCursor = prevShape
                    pc.DefaultMouseCursor = prevShape
                end
            end)
            Log.Info("UI", "Native 2D input mode preserved on close")
        end
    end

    function panel:SetVisible(flag)
        self.rawLmbPending, self.lastLmb, self.probeInput = false, false, flag
        if flag then
            if not self:EnsureBuilt() then return false end
            self.visible = true
            pcall(function() self.widget:SetVisibility(0) end)
            enter_ui_input_mode()
        else
            self.visible = false
            if Conn.IsValid(self.widget) then
                pcall(function() self.widget:SetVisibility(1) end)
                pcall(function() self.widget:RemoveFromParent() end)
            end
            reset_refs()
            restore_game_input_mode()
        end
        return true
    end

    function panel:SetTitle(newTitle)
        self.title = tostring(newTitle or self.title)
        if self:IsAlive() and Conn.IsValid(self.titleText) then
            pcall(function() self.titleText:SetText(FText(self.title)) end)
        end
    end

    function panel:SetHeaderButtonLabel(newLabel)
        if self:IsAlive() and Conn.IsValid(self.headerBtnText) then
            pcall(function() self.headerBtnText:SetText(FText(tostring(newLabel))) end)
        end
    end

    --- 销毁并立即重建当前界面（用于切换页面、实时切换中英文等场景）
    function panel:Rebuild()
        local wasVisible = self.visible
        self.clickCooldownUntil = os.clock() + 0.30
        if Conn.IsValid(self.widget) then
            pcall(function() self.widget:SetVisibility(1) end)
            pcall(function() self.widget:RemoveFromParent() end)
        end
        reset_refs()
        if wasVisible then
            return self:SetVisible(true)
        end
        return true
    end

    function panel:Toggle()
        return self:SetVisible(not self.visible)
    end

    panel:_startSingleLoop()
    return panel
end

return UI
