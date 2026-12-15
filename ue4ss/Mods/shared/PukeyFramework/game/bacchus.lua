local Conn   = require("PukeyFramework.core.conn")
local Hooks  = require("PukeyFramework.core.hooks")
local Values = require("PukeyFramework.core.values")
local Log    = require("PukeyFramework.core.log")

local Bacchus = {}

--- 获取主对局子系统 UBCS_MainGameSubsystem
function Bacchus.GetMainSubsystem()
    return Conn.FindFirst("BCS_MainGameSubsystem")
end

--- 获取玩家进度与硬币子系统 UBCS_PlayerProgressSubsystem
function Bacchus.GetProgressSubsystem()
    return Conn.FindFirst("BCS_PlayerProgressSubsystem")
end

--- 硬币（筹码）读写
function Bacchus.GetCoins()
    local prog = Bacchus.GetProgressSubsystem()
    if not Conn.IsValid(prog) then return 0 end
    return Values.Get(prog, "CurrentCoins") or 0
end

function Bacchus.SetCoins(value)
    local prog = Bacchus.GetProgressSubsystem()
    if not Conn.IsValid(prog) then return false, "PlayerProgressSubsystem not found" end
    return Conn.Call(prog, "SetCoin", math.floor(value))
end

function Bacchus.AddCoins(delta)
    local prog = Bacchus.GetProgressSubsystem()
    if not Conn.IsValid(prog) then return false, "PlayerProgressSubsystem not found" end
    return Conn.Call(prog, "AddCoin", math.floor(delta))
end

--- 获取玩家角色 ABCS_Drinker_Player
function Bacchus.GetPlayer()
    local sub = Bacchus.GetMainSubsystem()
    if Conn.IsValid(sub) then
        local p = Values.Get(sub, "Player")
        if Conn.IsValid(p) then return p end
    end
    return Conn.FindFirst("BCS_Drinker_Player")
end

--- 获取酒鬼女神 ABCS_Drinker_Bartender
function Bacchus.GetBartender()
    local sub = Bacchus.GetMainSubsystem()
    if Conn.IsValid(sub) then
        local b = Values.Get(sub, "Bartender")
        if Conn.IsValid(b) then return b end
    end
    return Conn.FindFirst("BCS_Drinker_Bartender")
end

--- 获取状态组件 UBCS_DrinkerStatusComponent
function Bacchus.GetPlayerStatus()
    local p = Bacchus.GetPlayer()
    return Conn.IsValid(p) and Values.Get(p, "DrinkerStatus") or CreateInvalidObject()
end

function Bacchus.GetBartenderStatus()
    local b = Bacchus.GetBartender()
    return Conn.IsValid(b) and Values.Get(b, "DrinkerStatus") or CreateInvalidObject()
end

--- 读取角色状态摘要
function Bacchus.ReadStatus(statusComp)
    if not Conn.IsValid(statusComp) then return nil end
    return {
        alcohol     = Values.Get(statusComp, "AlcoholCurrent") or 0,
        alcoholMax  = Values.Get(statusComp, "AlcoholMax") or 0,
        tp          = Values.Get(statusComp, "TotalTP") or 0,
        level       = Values.Get(statusComp, "Level") or 0,
        busted      = Values.Get(statusComp, "bBusted") == true,
    }
end

--- 设置玩家酒精 / 上限 / TP
function Bacchus.SetPlayerAlcohol(value, showChange)
    local st = Bacchus.GetPlayerStatus()
    if not Conn.IsValid(st) then return false, "Player DrinkerStatus not found" end
    return Conn.Call(st, "SetCurrentAlcohol", math.floor(value), showChange ~= false)
end

function Bacchus.SetPlayerAlcoholMax(value)
    local st = Bacchus.GetPlayerStatus()
    if not Conn.IsValid(st) then return false, "Player DrinkerStatus not found" end
    return Conn.Call(st, "SetAlcoholMax", math.floor(value))
end

function Bacchus.SetPlayerTP(value)
    local st = Bacchus.GetPlayerStatus()
    if not Conn.IsValid(st) then return false, "Player DrinkerStatus not found" end
    return Conn.Call(st, "SetTotalTP", math.floor(value))
end

function Bacchus.AddPlayerTP(delta)
    local st = Bacchus.GetPlayerStatus()
    if not Conn.IsValid(st) then return false, "Player DrinkerStatus not found" end
    local cur = Values.Get(st, "TotalTP") or 0
    return Conn.Call(st, "SetTotalTP", math.floor(cur + delta))
end

--- 设置女神酒精 / 一键灌醉女神
function Bacchus.SetBartenderAlcohol(value, showChange)
    local st = Bacchus.GetBartenderStatus()
    if not Conn.IsValid(st) then return false, "Bartender DrinkerStatus not found" end
    return Conn.Call(st, "SetCurrentAlcohol", math.floor(value), showChange ~= false)
end

function Bacchus.BustBartender()
    local st = Bacchus.GetBartenderStatus()
    if not Conn.IsValid(st) then return false, "Bartender DrinkerStatus not found" end
    local maxVal = Values.Get(st, "AlcoholMax") or 100
    Conn.Call(st, "SetCurrentAlcohol", maxVal + 10, true)
    return Conn.Call(st, "Bust")
end

--- 一键灌醉玩家自己（拉满酒精并触发 Bust）
function Bacchus.BustPlayer()
    local st = Bacchus.GetPlayerStatus()
    if not Conn.IsValid(st) then return false, "Player DrinkerStatus not found" end
    local maxVal = Values.Get(st, "AlcoholMax") or 100
    Conn.Call(st, "SetCurrentAlcohol", maxVal + 10, true)
    return Conn.Call(st, "Bust")
end

--- 获取桌面所有有效酒杯 ABCS_Glass（按桌面从左到右显示顺序排列）
function Bacchus.GetGlasses()
    local list = {}
    local sub = Bacchus.GetMainSubsystem()
    local handler = Conn.IsValid(sub) and Values.Get(sub, "GlassPlacementHandler") or Conn.FindFirst("BCS_GlassPlacementHandler")

    if Conn.IsValid(handler) then
        local arr = Values.Get(handler, "GlassesOnBoard")
        if arr then
            -- 优先使用 TArray:GetArrayNum + 索引访问
            local okNum, num = pcall(function() return arr:GetArrayNum() end)
            if okNum and type(num) == "number" and num > 0 then
                for i = 1, num do
                    local okEl, g = pcall(function() return arr[i] end)
                    if okEl then
                        g = Conn.Unwrap(g)
                        if Conn.IsValid(g) then
                            table.insert(list, g)
                        end
                    end
                end
            elseif arr.ForEach then
                pcall(function()
                    arr:ForEach(function(_, elem)
                        local g = Conn.Unwrap(elem)
                        if Conn.IsValid(g) then
                            table.insert(list, g)
                        end
                    end)
                end)
            end
        end
    end

    -- 按当前摄像机视角严格从左到右 (1, 2, 3...) 排序
    if #list > 1 then
        local camLoc, rightX, rightY = nil, 0, 1
        local pc = Conn.GetPlayerController()
        if Conn.IsValid(pc) then
            local camMgr = Values.Get(pc, "PlayerCameraManager")
            if Conn.IsValid(camMgr) then
                local okL, loc = pcall(function() return camMgr:GetCameraLocation() end)
                local okR, rot = pcall(function() return camMgr:GetCameraRotation() end)
                if okL and okR and loc and rot then
                    camLoc = loc
                    local rad = math.rad(rot.Yaw or 0)
                    rightX = -math.sin(rad)
                    rightY = math.cos(rad)
                end
            end
        end

        local scores = {}
        for _, g in ipairs(list) do
            local score = 0
            local okLoc, gLoc = pcall(function() return g:K2_GetActorLocation() end)
            if okLoc and gLoc then
                if camLoc then
                    score = (gLoc.X - camLoc.X) * rightX + (gLoc.Y - camLoc.Y) * rightY
                else
                    score = gLoc.Y
                end
            end
            scores[g] = score
        end

        table.sort(list, function(a, b)
            return (scores[a] or 0) < (scores[b] or 0)
        end)
    end

    return list, handler
end

--- 计算单杯酒的真实酒精度（修复 Lua 中 0 为真导致 FinalAlcohol=0 覆盖 Alcohol 的问题）
local function resolve_glass_alcohol(sub, glass, drink)
    local alc      = Values.Get(drink, "Alcohol") or 0
    local finalAlc = Values.Get(drink, "FinalAlcohol") or 0
    local resAlc   = Values.Get(drink, "ResultAlcohol") or 0
    local defAlc   = Values.Get(drink, "DefaultAlcohol") or 0

    -- 如果存在祝福/加成，优先调用游戏内置 GetBlessedAlcohol
    local blessedAlc = nil
    if Conn.IsValid(sub) then
        local okB, bVal = pcall(function() return sub:GetBlessedAlcohol(drink) end)
        if okB and type(bVal) == "number" and bVal > 0 then
            blessedAlc = bVal
        end
    end

    local effective = 0
    if blessedAlc and blessedAlc > 0 then
        effective = blessedAlc
    elseif finalAlc ~= 0 then
        effective = finalAlc
    elseif alc ~= 0 then
        effective = alc
    elseif resAlc ~= 0 then
        effective = resAlc
    elseif defAlc ~= 0 then
        effective = defAlc
    end

    -- 乘以酒杯倍率 (FBCS_GlassEffectToDrink.Multiplier)
    local mult = 1.0
    local okM, mVal = pcall(function() return glass.EffectToDrink.Multiplier end)
    if okM and type(mVal) == "number" and mVal > 0 then
        mult = mVal
        effective = math.floor(effective * mult + 0.5)
    end

    -- 特殊酒：酒精度跟随酒鬼女神当前酒精
    if Values.Get(drink, "bAlcoholFollowsBartender") == true then
        local bStat = Bacchus.ReadStatus(Bacchus.GetBartenderStatus())
        if bStat then
            effective = bStat.alcohol
        end
    end

    return effective, alc, finalAlc, defAlc, mult
end

--- 透视/翻开桌面所有酒杯并返回详细信息
function Bacchus.RevealAllGlasses(openVisual)
    local sub = Bacchus.GetMainSubsystem()
    local glasses = Bacchus.GetGlasses()
    local report = {}
    for idx, glass in ipairs(glasses) do
        local drink = Values.Get(glass, "DrinkData")
        local info = {
            index = idx,
            name = "<空杯/未发杯>",
            alcohol = 0,
            finalAlcohol = 0,
            tp = 0,
            mult = 1.0,
            isSpecial = false,
            known = Values.Get(glass, "bIsKnownToPlayer") == true,
        }
        if Conn.IsValid(drink) then
            local okName, dn = pcall(function() return drink.DrinkName:ToString() end)
            info.name = (okName and dn and dn ~= "") and dn or drink:GetFName():ToString()
            local eff, alc, finalAlc, defAlc, mult = resolve_glass_alcohol(sub, glass, drink)
            info.alcohol = alc
            info.finalAlcohol = eff
            info.tp = Values.Get(drink, "TP") or 0
            info.mult = mult
            info.isSpecial = Values.Get(drink, "bIsSpecial") == true
        end
        if openVisual ~= false then
            Values.Set(glass, "bIsKnownToPlayer", true)
            Values.Set(glass, "bIsOpenedToPlayer", true)
            pcall(function()
                glass:OpenToPlayer(false, nil)
            end)
        end
        table.insert(report, info)
    end
    return report
end

--- 解除所有把戏/技能封印与盖牌状态
function Bacchus.ClearTrickRestrictions()
    local sub = Bacchus.GetMainSubsystem()
    if not Conn.IsValid(sub) then return false, "MainGameSubsystem not found" end
    Conn.Call(sub, "ClearAllSkillItemSeals")
    Conn.Call(sub, "ClearAllSkillItemFaceDown")
    return true
end

-- 缓存原始把戏醉酒要求与手牌上限，支持开关还原
local saved_trick_alcohol = {}
local saved_base_hand_limit = nil

--- 无视把戏卡牌醉酒度要求（支持开启/还原）
function Bacchus.SetIgnoreTrickAlcohol(enabled)
    local items = Conn.FindAll("BCS_SkillItemDataAsset")
    local count = 0
    for _, item in ipairs(items) do
        if Conn.IsValid(item) and not string.find(item:GetFullName(), "Default__", 1, true) then
            local key = item:GetFullName()
            if enabled then
                if not saved_trick_alcohol[key] then
                    local origRanks = {}
                    local rankArr = Values.Get(item, "RankRequiredAlcohol")
                    if rankArr then
                        local okN, n = pcall(function() return rankArr:GetArrayNum() end)
                        if okN and type(n) == "number" then
                            for i = 1, n do
                                local okV, v = pcall(function() return rankArr[i] end)
                                origRanks[i] = okV and v or 0
                            end
                        end
                    end
                    saved_trick_alcohol[key] = {
                        req = Values.Get(item, "RequiredAlcohol") or 0,
                        ranks = origRanks,
                    }
                end
                Values.Set(item, "RequiredAlcohol", 0)
                local rankArr = Values.Get(item, "RankRequiredAlcohol")
                if rankArr then
                    local okN, n = pcall(function() return rankArr:GetArrayNum() end)
                    if okN and type(n) == "number" then
                        for i = 1, n do
                            pcall(function() rankArr[i] = 0 end)
                        end
                    end
                end
                count = count + 1
            else
                local orig = saved_trick_alcohol[key]
                if orig then
                    Values.Set(item, "RequiredAlcohol", orig.req)
                    local rankArr = Values.Get(item, "RankRequiredAlcohol")
                    if rankArr and orig.ranks then
                        for i, v in ipairs(orig.ranks) do
                            pcall(function() rankArr[i] = v end)
                        end
                    end
                    count = count + 1
                end
            end
        end
    end

    -- 同步处理主子系统上的全局把戏限制倍率
    local sub = Bacchus.GetMainSubsystem()
    if Conn.IsValid(sub) then
        pcall(function()
            local r = sub.TrickUseRestriction
            if r then
                if enabled then
                    r.RequiredAlcoholMultiplier = 0.0
                    r.RequiredAlcoholAddition = 0
                    r.bRequirePlayerAlcoholAtLeastBartender = false
                else
                    r.RequiredAlcoholMultiplier = 1.0
                end
            end
        end)
    end
    return count
end

--- 获取当前手牌上限
function Bacchus.GetHandLimit()
    local prog = Bacchus.GetProgressSubsystem()
    if not Conn.IsValid(prog) then return 0 end
    local ok, lim = pcall(function() return prog:GetHandLimit() end)
    if ok and type(lim) == "number" then return lim end
    return Values.Get(prog, "BaseHandLimit") or 0
end

--- 设置手牌无上限（BaseHandLimit = 99，支持关闭还原）
function Bacchus.SetUnlimitedHandLimit(enabled)
    local prog = Bacchus.GetProgressSubsystem()
    if not Conn.IsValid(prog) then return false, "PlayerProgressSubsystem not found" end
    if enabled then
        local cur = Values.Get(prog, "BaseHandLimit") or 3
        if saved_base_hand_limit == nil and cur < 50 then
            saved_base_hand_limit = cur
        end
        return Values.Set(prog, "BaseHandLimit", 99)
    else
        local restore = saved_base_hand_limit or 3
        saved_base_hand_limit = nil
        return Values.Set(prog, "BaseHandLimit", restore)
    end
end

--- 获取灵魂与钥匙子系统 UBCS_SoulSubsystem
function Bacchus.GetSoulSubsystem()
    return Conn.FindFirst("BCS_SoulSubsystem")
end

--- 获取探索模式子系统 UBCS_SearchModeSubsystem
function Bacchus.GetSearchSubsystem()
    return Conn.FindFirst("BCS_SearchModeSubsystem")
end

--- 获取 ChobiScript 剧情脚本子系统 UCBS_ScriptSubsystem
function Bacchus.GetScriptSubsystem()
    return Conn.FindFirst("CBS_ScriptSubsystem")
end

--- 一键获取全部关键道具/钥匙（银钥匙、金钥匙、女神碎片等）并解锁探索门
function Bacchus.GrantAllKeyItemsAndUnlockDoor()
    local soul = Bacchus.GetSoulSubsystem()
    local granted = 0
    if Conn.IsValid(soul) then
        -- 优先从已加载的 UBCS_KeyItemDataAsset 资产提取精确 KeyItemID
        local seen = {}
        local assets = Conn.FindAll("BCS_KeyItemDataAsset")
        for _, item in ipairs(assets) do
            if Conn.IsValid(item) and not string.find(item:GetFullName(), "Default__", 1, true) then
                local okId, kid = pcall(function() return item.KeyItemID end)
                if okId and kid then
                    local okStr, kStr = pcall(function() return kid:ToString() end)
                    if okStr and kStr and kStr ~= "" and kStr ~= "None" and not seen[kStr] then
                        seen[kStr] = true
                        local okG = Conn.Call(soul, "GrantKeyItem", kid)
                        if okG then granted = granted + 1 end
                    end
                end
            end
        end

        -- 兜底：若部分 KeyItemDataAsset 尚未加载，尝试调用 GetAllKeyItems()
        if granted == 0 then
            local okAll, list = pcall(function() return soul:GetAllKeyItems() end)
            if okAll and list then
                local okN, n = pcall(function() return list:GetArrayNum() end)
                if okN and type(n) == "number" then
                    for i = 1, n do
                        local okEl, item = pcall(function() return list[i] end)
                        item = okEl and Conn.Unwrap(item) or nil
                        if Conn.IsValid(item) then
                            local okId, kid = pcall(function() return item.KeyItemID end)
                            if okId and kid then
                                if Conn.Call(soul, "GrantKeyItem", kid) then
                                    granted = granted + 1
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 刷新探索模式显示并将后屋门 (BackRoomDoor = 2) 设为可交互
    local search = Bacchus.GetSearchSubsystem()
    local doorUnlocked = false
    if Conn.IsValid(search) then
        pcall(function() search:HandleKeyItemsChanged() end)
        pcall(function() search:RefreshKeyItemDisplays() end)
        local okDoor, door = pcall(function() return search:FindInteractObject(2) end) -- BackRoomDoor = 2
        door = okDoor and Conn.Unwrap(door) or nil
        if Conn.IsValid(door) then
            pcall(function() door:SetCanInteract(true) end)
            doorUnlocked = true
        end
    end

    Log.Info("Bacchus", string.format("GrantAllKeyItemsAndUnlockDoor -> granted=%d, doorUnlocked=%s", granted, tostring(doorUnlocked)))
    return granted, doorUnlocked
end

--- 加载并运行指定 ChobiScript 剧情脚本资产（如 EVENT_090）
function Bacchus.RunChobiScript(assetPath, fallbackKeyword)
    local world = Conn.GetWorld()
    local scriptSub = Bacchus.GetScriptSubsystem()
    if not Conn.IsValid(world) or not Conn.IsValid(scriptSub) then
        return false, "World or CBS_ScriptSubsystem not ready"
    end

    local asset = CreateInvalidObject()
    if assetPath and assetPath ~= "" then
        -- 1. 先尝试已加载对象
        asset = Conn.StaticFind(assetPath)
        -- 2. 未加载则通过 UE4SS LoadAsset 同步加载
        if not Conn.IsValid(asset) and LoadAsset then
            local okLoad, loaded = pcall(LoadAsset, assetPath)
            if okLoad and Conn.IsValid(loaded) then
                asset = loaded
            end
        end
    end

    -- 3. 按关键词兜底查找已加载的 CBS_ScriptAsset
    if not Conn.IsValid(asset) and fallbackKeyword then
        local kw = string.lower(fallbackKeyword)
        local allScripts = Conn.FindAll("CBS_ScriptAsset")
        for _, s in ipairs(allScripts) do
            if Conn.IsValid(s) and string.find(string.lower(s:GetFullName()), kw, 1, true) then
                asset = s
                break
            end
        end
    end

    if not Conn.IsValid(asset) then
        return false, "Script asset not found: " .. tostring(assetPath or fallbackKeyword)
    end

    local ok, err = pcall(function()
        scriptSub:RunScript(world, asset, nil, nil, { Tags = {}, Ints = {}, Bools = {} })
    end)
    if not ok then
        Log.Error("Bacchus", "RunScript failed: " .. tostring(err))
        return false, err
    end
    Log.Info("Bacchus", "Triggered ChobiScript: " .. asset:GetFullName())
    return true, asset:GetFName():ToString()
end

--- 直接触发 Event\EVENT_090 剧情（先尝试 CS_EVENT_090_00，再尝试 CS_EVENT_090_01）
function Bacchus.TriggerEvent090()
    local candidates = {
        "/Game/Bacchus/EventScript/Event/EVENT_090/CS_EVENT_090_00.CS_EVENT_090_00",
        "/Game/Bacchus/EventScript/Event/EVENT_090/CS_EVENT_090_01.CS_EVENT_090_01",
    }
    for _, path in ipairs(candidates) do
        local ok, info = Bacchus.RunChobiScript(path, "CS_EVENT_090")
        if ok then
            return true, info
        end
    end
    return false, "未能加载 CS_EVENT_090_00 / 01"
end

--- Hook 喝酒事件
function Bacchus.OnDrink(name, preFn, postFn)
    return Hooks.Register(
        "Bacchus:Drink:" .. tostring(name),
        "/Script/Bacchus.BCS_DrinkerStatusComponent:Drink",
        preFn,
        postFn
    )
end

--- Hook 选杯事件
function Bacchus.OnGlassSelected(name, preFn, postFn)
    return Hooks.Register(
        "Bacchus:GlassSelect:" .. tostring(name),
        "/Script/Bacchus.BCS_Glass:Select",
        preFn,
        postFn
    )
end

return Bacchus
