local Conn  = require("PukeyFramework.core.conn")
local Hooks = require("PukeyFramework.core.hooks")
local Log   = require("PukeyFramework.core.log")
local Pak   = require("PukeyFramework.core.pak")

local Assets = {}
local texture_cache = {}
local pin_state = {
    worldAddr = 0,
    widget = nil,
    tree = nil,
    canvas = nil,
    pins = {},
    pinnedKeys = {},
}

local function reset_asset_cache()
    texture_cache = {}
    pin_state.worldAddr = 0
    pin_state.widget = nil
    pin_state.tree = nil
    pin_state.canvas = nil
    pin_state.pins = {}
    pin_state.pinnedKeys = {}
end

Hooks.OnMapLoaded(function()
    -- 切图时仅清空 Lua 缓存引用（旧 World 控件已由引擎自动销毁），防止跨图或 60s GC 悬空贴图崩溃
    reset_asset_cache()
end)

local function pin_cached_texture(tex, key)
    if not Conn.IsValid(tex) then return end
    local world = Conn.GetWorld()
    local pc = Conn.GetPlayerController()
    if not Conn.IsValid(world) or not Conn.IsValid(pc) then return end
    local okA, addr = pcall(function() return world:GetAddress() end)
    if not okA or addr == 0 then return end
    if pin_state.worldAddr ~= addr then
        pin_state.worldAddr = addr
        pin_state.widget = nil
        pin_state.tree = nil
        pin_state.canvas = nil
        pin_state.pins = {}
        pin_state.pinnedKeys = {}
    end
    if key and pin_state.pinnedKeys[key] then return end

    if not Conn.IsValid(pin_state.widget) or not Conn.IsValid(pin_state.canvas) then
        local wbl = Conn.StaticFind("/Script/UMG.Default__WidgetBlueprintLibrary")
        local uwCls = Conn.StaticFind("/Script/UMG.UserWidget")
        local treeCls = Conn.StaticFind("/Script/UMG.WidgetTree")
        local canvasCls = Conn.StaticFind("/Script/UMG.CanvasPanel")
        if not Conn.IsValid(wbl) or not Conn.IsValid(uwCls) or not Conn.IsValid(canvasCls) then return end
        pcall(function()
            local uid = tostring(math.floor(os.clock() * 1000)) .. "_" .. tostring(math.random(1000, 9999))
            local w = wbl:Create(world, uwCls, pc)
            if not Conn.IsValid(w.WidgetTree) and Conn.IsValid(treeCls) then
                w.WidgetTree = StaticConstructObject(treeCls, w, FName("PF_AssetPinTree_" .. uid))
            end
            local canvas = StaticConstructObject(canvasCls, w.WidgetTree, FName("PF_AssetPinCanvas_" .. uid))
            canvas:SetVisibility(1) -- Collapsed
            w.WidgetTree.RootWidget = canvas
            w:AddToViewport(0)
            w:SetVisibility(1) -- Collapsed
            pin_state.widget = w
            pin_state.tree = w.WidgetTree
            pin_state.canvas = canvas
        end)
    end

    if Conn.IsValid(pin_state.tree) and Conn.IsValid(pin_state.canvas) then
        local imgCls = Conn.StaticFind("/Script/UMG.Image")
        if Conn.IsValid(imgCls) then
            pcall(function()
                local img = StaticConstructObject(imgCls, pin_state.tree, FName("PF_TexPin_" .. tostring(#pin_state.pins + 1)))
                img:SetBrushFromTexture(tex, false)
                img:SetVisibility(1)
                pin_state.canvas:AddChildToCanvas(img)
                table.insert(pin_state.pins, img)
                if key then pin_state.pinnedKeys[key] = true end
            end)
        end
    end
end

local function get_kismet_rendering()
    return Conn.StaticFind("/Script/Engine.Default__KismetRenderingLibrary")
end

--- 从本地磁盘路径或 pak:// 加密容器动态加载 .png/.jpg/.bmp 为 UTexture2D（无需 UE 烘焙）
function Assets.LoadTextureFromFile(filePath, useCache)
    if useCache == nil then useCache = true end
    if useCache and texture_cache[filePath] and Conn.IsValid(texture_cache[filePath]) then
        return texture_cache[filePath]
    end

    local world = Conn.GetWorld()
    local krl = get_kismet_rendering()
    if not Conn.IsValid(world) or not Conn.IsValid(krl) then
        Log.Warn("Assets", "World or KismetRenderingLibrary not ready for texture load.")
        return CreateInvalidObject()
    end

    local function import_disk(diskPath)
        local ok, tex = pcall(function()
            return krl:ImportFileAsTexture2D(world, diskPath)
        end)
        if ok and Conn.IsValid(tex) then
            return tex
        end
        return nil, tex
    end

    local tex, errMsg
    if Pak.IsPakPath(filePath) then
        tex = Pak.WithTempFile(filePath, function(tmpPath)
            local t, e = import_disk(tmpPath)
            if not t then errMsg = e end
            return t
        end)
    else
        tex, errMsg = import_disk(filePath)
    end

    if tex and Conn.IsValid(tex) then
        if useCache then
            texture_cache[filePath] = tex
            pin_cached_texture(tex, filePath)
        end
        Log.Info("Assets", "Loaded texture: " .. filePath)
        return tex
    end

    Log.Error("Assets", "Failed to load texture: " .. tostring(filePath) .. " -> " .. tostring(errMsg))
    return CreateInvalidObject()
end

--- 替换 UMG Image 控件的贴图（用于立绘、UI 图标、背景等替换）
function Assets.ReplaceImageWidget(imageWidget, filePath, matchSize)
    if not Conn.IsValid(imageWidget) then return false end
    local tex = Assets.LoadTextureFromFile(filePath)
    if not Conn.IsValid(tex) then return false end

    local ok, err = pcall(function()
        imageWidget:SetBrushFromTexture(tex, matchSize == true)
    end)
    if not ok then
        Log.Error("Assets", "SetBrushFromTexture failed: " .. tostring(err))
        return false
    end
    return true
end

--- 按控件名称关键字批量替换所有匹配的 UMG Image 控件
function Assets.ReplaceImageByName(namePattern, filePath, matchSize)
    local images = Conn.FindAll("Image")
    local count = 0
    for _, img in ipairs(images) do
        if Conn.IsValid(img) then
            local fullName = img:GetFullName()
            if string.find(fullName, namePattern, 1, true) then
                if Assets.ReplaceImageWidget(img, filePath, matchSize) then
                    count = count + 1
                end
            end
        end
    end
    if count > 0 then
        Log.Info("Assets", string.format("Replaced %d Image(s) matching '%s'", count, namePattern))
    end
    return count
end

--- 替换动态材质实例的贴图参数（用于 3D 模型、立绘面板材质等）
function Assets.ReplaceMaterialTexture(matInstance, paramName, filePath)
    if not Conn.IsValid(matInstance) then return false end
    local tex = Assets.LoadTextureFromFile(filePath)
    if not Conn.IsValid(tex) then return false end

    local ok, err = pcall(function()
        matInstance:SetTextureParameterValue(FName(paramName), tex)
    end)
    if not ok then
        Log.Error("Assets", "SetTextureParameterValue failed: " .. tostring(err))
        return false
    end
    return true
end

--- 应用立绘/贴图替换规则表
--- rules 示例: { { type="image", pattern="WBP_Portrait", file="D:/.../custom.png", matchSize=false } }
function Assets.ApplyRules(rules)
    if type(rules) ~= "table" then return 0 end
    local total = 0
    for _, rule in ipairs(rules) do
        if rule.enabled ~= false and rule.file then
            if rule.type == "image" and rule.pattern then
                total = total + Assets.ReplaceImageByName(rule.pattern, rule.file, rule.matchSize)
            elseif rule.type == "material" and rule.pattern and rule.param then
                local mats = Conn.FindAll("MaterialInstanceDynamic")
                for _, mat in ipairs(mats) do
                    if Conn.IsValid(mat) and string.find(mat:GetFullName(), rule.pattern, 1, true) then
                        if Assets.ReplaceMaterialTexture(mat, rule.param, rule.file) then
                            total = total + 1
                        end
                    end
                end
            end
        end
    end
    return total
end

function Assets.ClearCache()
    texture_cache = {}
end

return Assets
