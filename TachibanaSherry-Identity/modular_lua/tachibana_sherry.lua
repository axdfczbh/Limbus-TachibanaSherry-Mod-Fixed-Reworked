local SELF = "Self"
local TARGET = "MainTarget"

local WITCH_FACTOR = "SherryWitchFactor"
local WITCHIZATION = "Witchization-TachibanaSherry"
local MIGHT = "Might"
local MONSTROUS_MIGHT = "MonstrousMight"
local PAIN_INHIBITION = "PainInhibition"
local REBUTTAL = "Rebuttal"
local HANNA_ID = 109972

local NORMAL_S1 = 9760101
local NORMAL_S2 = 9760102
local NORMAL_S3 = 9760103
local NORMAL_COUNTER = 9760104
local WITCH_S1 = 9760111
local WITCH_S2 = 9760112
local WITCH_S3 = 9760113
local WITCH_COUNTER = 9760114
-- 无差别（9760121~123）已废弃：三条技能数据已从 Skills.json 删除（改为「魔女化100层回血」）。
-- 下面三个别名只为兼容 lua 里的旧引用，等价于基础技能，永远不会命中独立 id —— 行为不变、也不会指向不存在的技能。
local WITCH_S1_INDISCRIMINATE = WITCH_S1
local WITCH_S2_INDISCRIMINATE = WITCH_S2
local WITCH_S3_INDISCRIMINATE = WITCH_S3
local NORMAL_COUNTER_S3 = 9760133
local WITCH_COUNTER_S3 = 9760143

-- 觉悟路线（EGO绽放：觉悟）技能 id，数据还没建，语音先接好
local ENLIGHTEN_S1 = 9760151
local ENLIGHTEN_S2 = 9760152
local ENLIGHTEN_S3 = 9760153
local ENLIGHTEN_COUNTER = 9760154
local ENLIGHTEN_COUNTER_S3 = 9760163

local NORMAL_APPEARANCE = "!custom_91020_MiddleFinger_MiddleBroAppearance"
local WITCH_APPEARANCE = "!custom_SherryWitchAppearance"

local D_WITCHIZED = 6103
local D_CONSUMED_CHARGE = 6104
local D_WAS_STAGGERED = 6105
local D_COUNTER_CHANGED = 6106 -- 「changeskill 正在重入」的旗标（同一个守备动作里会重进本函数一次）
local D_FATAL_TRIGGERED = 6107
local D_SKILL_CONSUMED = 6108
local D_COUNTER_SELF_DAMAGE = 6109
local D_S1_NEXT_PARALYSIS = 6110
local D_S2_NEXT_VULNERABLE = 6111
local D_COUNTER_FORCE_FIELD = 6112
local D_SUPPRESS_MP_FACTOR = 6113
local D_S3_EXCISION_USED = 6114
-- [Witchization-TachibanaSherry]的「伤害10%回血」门槛（原版是 100 层）
-- 实测层数每回合结束 +1+因子/10，因子封顶后就是 +16/回合：6→18→34→50→66→82→98
-- 所以 60 层大约第 6 回合吃到；想要第 5 回合就改成 50
local WITCH_HEAL_LAYER = 60
local D_HANNA_COVER_USED = 6115
local D_HANNA_REVENGE_USED = 6116
local D_APPEARANCE = 6117 -- 0=needs sync, 1=witch, 2=normal
local D_FIRST_WITCH_VOICE_PENDING = 6118
local D_BURST_USED = 6119
local D_BURST_PEAK = 6120 -- 本回合她打出的「破裂强度+层数」最高值（队友事后打空也不影响）
local D_GRUDGE = 6121
local D_HEAL_DONE = 6122
local D_FORM = 6123 -- 0=未定 1=魔女化 2=觉悟
local D_INSIGHT_HIT = 6124
local D_SPEED_BONUS = 6125 -- 本技能是否已追加过速度差固伤
local D_HEAL100 = 6126 -- 魔女化 100 层的「伤害 10% 回血」本技能是否已触发
local D_DEATH_VOICE_DONE = 6127 -- 死亡语音是否已播过
local D_VOICE_DONE = 6128 -- 本技能的起手语音是否已播（防重复播成回音）
local D_VOICE_COUNT = 6130 -- 本回合 OnVisualUse 触发次数（诊断用，存 setdata 才能跨调用保留）
local D_VOICE_MASK = 6129 -- 本回合已经播过哪些起手语音（位掩码；同一句一轮只播一次，避免 7 个动作叠成一片）
local D_COUNTER_CALLS = 6133 -- 本回合 counter_when_use 被调用了几次（诊断重入用）

local WITCH_DAMAGE = "WitchDamage"
local GRUDGE = "SherryGrudge"
local ENLIGHTEN = "Enlighten"
local POISE = "Breath" -- 呼吸法：原版 SinBuff，每级强度 +5% 暴击率
local ENLIGHTEN_AURA = "GoldenLeatherEnhance" -- 原版「金色力量」：battle-effect 表里是 FX_Mon_Cp10_GoldenLedder1.prefab，
                                          -- 我们把自己的 buff 定义覆盖成只有 ActivateBuffEffect（数值全清），当觉悟金光用
local ENLIGHTENMENT = "Enlightenment"
local ENLIGHTENMENT_PROC = "EnlightenmentProc"
local RESOLVE = "Resolve"
local HEART = "Heart"
local INSIGHT = "Insight"
local INSIGHT_EFFECT = "InsightEffect"
local MM_DMG = "MonstrousMightDmg"
local WM_DMG = "WitchMightDmg"

local apply_insight_resist = nil -- forward declaration

local function clamp(value, minimum, maximum)
    if value < minimum then return minimum end
    if value > maximum then return maximum end
    return value
end

local function stack(unit, keyword)
    return getbuff(unit, keyword, "stack") or 0
end

local function count(unit, keyword)
    return getbuff(unit, keyword, "turn") or 0
end

local function data(key)
    return getdata(SELF, key) or 0
end

-- 临时诊断日志：MSS 给 lua 暴露了 log()/print()，会进 BepInEx 日志。
-- 排查完把 DEBUG_FORM 改成 false 就不刷屏了。
local DEBUG_FORM = true

local function dlog(text)
    if not DEBUG_FORM then return end
    local msg = "[SherryForm] " .. tostring(text)
    if log ~= nil then
        if pcall(log, msg) then return end
    end
    if print ~= nil then pcall(print, msg) end
end

-- ⚠ lua 的 local 状态不跨调用保留（实测），所有"记忆"都走 setdata
local function reset_voice_counter()
    setdata(SELF, D_VOICE_COUNT, 0)
    setdata(SELF, D_VOICE_MASK, 0)
end

local function skill_id()
    if getskillid == nil then return 0 end
    if pcall == nil then return getskillid() end
    local ok, value = pcall(getskillid)
    if ok and type(value) == "number" then return value end
    return 0
end

local function play_sherry_voice(stat)
    if playcustomsound == nil then return end
    if pcall ~= nil then
        pcall(playcustomsound, stat, 100)
    else
        playcustomsound(stat, 100)
    end
end

local function is_witchized()
    return stack(SELF, WITCHIZATION) > 0
end

local function set_sherry_appearance(witchized, force)
    if appearance == nil then return end
    if gethp(SELF, "normal") <= 0 then return end
    if witchized then
        if not force and data(D_APPEARANCE) == 1 then return end
        appearance(SELF, WITCH_APPEARANCE)
        setdata(SELF, D_APPEARANCE, 1)
    else
        if not force and data(D_APPEARANCE) == 2 then return end
        appearance(SELF, NORMAL_APPEARANCE)
        setdata(SELF, D_APPEARANCE, 2)
    end
end

local function refresh_slot_visuals()
    if refreshallslotvisual ~= nil then
        if pcall ~= nil then pcall(refreshallslotvisual) else refreshallslotvisual() end
    end
end

-- 2026-12-01 定稿：觉悟和魔女化**都走[怪力]**，只有普通形态用[力]。
-- ⚠ 这里不能调 is_awakened()：那个 local 定义在下面，会变成全局 nil（踩过一次）
local function current_might()
    if is_witchized() or stack(SELF, ENLIGHTEN) > 0 or data(D_FORM) == 2 then
        return MONSTROUS_MIGHT
    end
    return MIGHT
end

local function gain_factor(amount)
    if amount > 0 then buff(SELF, WITCH_FACTOR, amount, 0, 0) end
end

local function gain_might(potency, charge_count)
    local keyword = current_might()
    if potency ~= 0 or charge_count ~= 0 then
        buff(SELF, keyword, potency, charge_count, 0)
    end
end

local function record_consumption(amount)
    if amount <= 0 then return end
    setdata(SELF, D_SKILL_CONSUMED, data(D_SKILL_CONSUMED) + amount)
    local accumulated = data(D_CONSUMED_CHARGE) + amount
    local potency_gain = math.floor(accumulated / 10)
    accumulated = accumulated % 10
    setdata(SELF, D_CONSUMED_CHARGE, accumulated)
    if potency_gain > 0 then
        buff(SELF, current_might(), potency_gain, 0, 0)
    end
end

local function consume_might(maximum, require_full)
    local keyword = current_might()
    local available = count(SELF, keyword)
    local spent = math.min(available, maximum)
    if require_full and available < maximum then spent = 0 end
    if spent > 0 then
        buff(SELF, keyword, 0, -spent, 0)
        record_consumption(spent)
    end
    return spent
end

-- 觉悟套的「消耗」吃的是强度（stack），层数只用来判定
local function consume_might_potency(maximum, require_full)
    local keyword = current_might()
    local available = stack(SELF, keyword)
    local spent = math.min(available, maximum)
    if require_full and available < maximum then spent = 0 end
    if spent > 0 then
        buff(SELF, keyword, -spent, 0, 0)
        setdata(SELF, D_SKILL_CONSUMED, data(D_SKILL_CONSUMED) + spent)
    end
    return spent
end

local function preview_might_potency_spend(keyword, maximum, require_full)
    local available = math.max(stack(SELF, keyword), 0)
    local spent = math.min(available, maximum)
    if require_full and available < maximum then return 0 end
    return spent
end

local function preview_might_spend(keyword, require_full)
    local available = math.max(count(SELF, keyword), 0)
    if require_full and available < 10 and stack(SELF, keyword) < 5
        and data(D_COUNTER_SELF_DAMAGE) == 0 then
        available = 10
    end
    if require_full then return available >= 10 and 10 or 0 end
    return math.min(available, 10)
end

local function preview_might_potency(keyword, spent)
    local potency = math.max(stack(SELF, keyword), 0)
    local remainder = math.max(data(D_CONSUMED_CHARGE), 0)
    return potency + math.floor((remainder + math.max(spent, 0)) / 10)
end

local function excision_ready()
    return data(D_S3_EXCISION_USED) == 0
        and is_witchized()
        and count(SELF, MONSTROUS_MIGHT) >= 15
end

local function enlighten_excision_ready()
    -- 这里不能用 is_awakened()：那个 local 定义在下面，会变成全局 nil
    return data(D_S3_EXCISION_USED) == 0
        and stack(SELF, ENLIGHTEN) > 0
        and count(SELF, MONSTROUS_MIGHT) >= 15
end

-- 进觉悟时把身上的[力]整体换成[怪力]（和 first_witchization 里那段一样的换算）
local function convert_might_to_monstrous()
    local might_potency = stack(SELF, MIGHT)
    local might_count = count(SELF, MIGHT)
    if might_potency ~= 0 or might_count ~= 0 then
        buff(SELF, MIGHT, -might_potency, -might_count, 0)
        buff(SELF, MONSTROUS_MIGHT, might_potency, might_count, 0)
        dlog("觉悟转化：力 " .. tostring(might_potency) .. "/" .. tostring(might_count) .. " -> 怪力")
    end
end

local function clear_stagger()
    deactivebreak(SELF, -1, true)
    breakrecover(SELF)
end

local function first_witchization()
    if data(D_WITCHIZED) == 1 then return end
    setdata(SELF, D_WITCHIZED, 1)

    clear_stagger()

    if stack(SELF, WITCH_DAMAGE) <= 0 then buff(SELF, WITCH_DAMAGE, 1, 0, 0) end

    local might_potency = stack(SELF, MIGHT)
    local might_count = count(SELF, MIGHT)
    if might_potency ~= 0 or might_count ~= 0 then
        buff(SELF, MIGHT, -might_potency, -might_count, 0)
        buff(SELF, MONSTROUS_MIGHT, might_potency, might_count, 0)
    end

    setdata(SELF, D_FIRST_WITCH_VOICE_PENDING, 1)
end

local function enter_witchization()
    if data(D_WITCHIZED) == 1 then return end
    if data(D_FORM) == 2 then return end   -- 已经进入觉悟，本场不再魔女化
    dlog("enter_witchization: 进入魔女化 (sp=" .. tostring(getsp(SELF)) .. ")")
    setdata(SELF, D_FORM, 1)
    buff(SELF, WITCHIZATION, 1, 0, 0)
    first_witchization()
    set_sherry_appearance(true, true)
end

local function is_awakened()
    -- 形态每场只判一次，D_FORM=2 就是觉悟；[Enlighten] 万一被清掉也不该退回普通形态
    return stack(SELF, ENLIGHTEN) > 0 or data(D_FORM) == 2
end

local function enter_awakening()
    if data(D_FORM) ~= 0 then return end
    if data(D_WITCHIZED) == 1 then return end   -- 已经魔女化，本场不再觉悟
    dlog("enter_awakening: 进入觉悟 (sp=" .. tostring(getsp(SELF)) .. ")")
    setdata(SELF, D_FORM, 2)
    buff(SELF, ENLIGHTEN, 1, 0, 0)
    -- 觉悟的视觉光环：直接借原版纯特效 buff（ComboWedgeDawn 的 ability 只有 ActivateBuffEffect，
    -- 不加减任何数值），自建 battle-effect 表 Lethe 那边没生效
    if stack(SELF, ENLIGHTEN_AURA) <= 0 then
        buff(SELF, ENLIGHTEN_AURA, 1, 0, 0)
    end
    clear_stagger()
    -- 觉悟也走[怪力]：把身上的[力]整体转过去（否则技能栏换成觉悟套后她身上没有[怪力]，威力全打不出来）
    convert_might_to_monstrous()
    set_sherry_appearance(false, true)
end

-- 混乱判定：OnBreak 对玩家单位有时不触发，D_WAS_STAGGERED 会一直是 0，
-- 所以除了看标记，再直接读单位状态兜底（getunitstate：1=正常 2=混乱）。
local function is_staggered_now()
    if data(D_WAS_STAGGERED) == 1 then return true end
    if getunitstate ~= nil then
        local ok, state = pcall(getunitstate, SELF)
        if ok and state == 2 then return true end
    end
    return false
end

local function decide_form()
    if data(D_FORM) ~= 0 then
        dlog("decide_form: 已定形态 D_FORM=" .. tostring(data(D_FORM)) .. "，跳过")
        return
    end
    local staggered = is_staggered_now()
    local factor_full = stack(SELF, WITCH_FACTOR) >= 100
    local sp = getsp(SELF)
    local state = "?"
    if getunitstate ~= nil then
        local ok, v = pcall(getunitstate, SELF)
        if ok then state = tostring(v) end
    end
    dlog(string.format(
        "decide_form: sp=%s staggered=%s(标记=%s 状态=%s) factor=%s(>=100? %s) sp>=10? %s",
        tostring(sp), tostring(staggered), tostring(data(D_WAS_STAGGERED)), state,
        tostring(stack(SELF, WITCH_FACTOR)), tostring(factor_full), tostring(sp >= 10)))
    if (staggered or factor_full) and sp >= 10 then
        dlog("decide_form -> 觉悟分支")
        enter_awakening()
    elseif sp <= -1 or staggered or factor_full then
        dlog("decide_form -> 魔女化分支")
        enter_witchization()
    else
        dlog("decide_form -> 两种都不满足，保持原样")
    end
end

-- 混乱当场就判形态：不等回合开始。
-- 之前只在 RoundStart 判，而混乱一般在回合内触发、回合结束就恢复了，
-- 到了回合开始 getunitstate 已经不是 2、OnBreak 又没记上标记，就会漏判/错判成魔女化。
local function decide_form_on_stagger()
    if data(D_FORM) ~= 0 then
        dlog("混乱判定：形态已定(" .. tostring(data(D_FORM)) .. ")，跳过")
        return
    end
    local sp = getsp(SELF)
    dlog("混乱判定：sp=" .. tostring(sp) .. "  >=10? " .. tostring(sp >= 10))
    if sp >= 10 then
        dlog("混乱判定 -> 觉悟")
        enter_awakening()
    else
        dlog("混乱判定 -> 魔女化（理智不足 10）")
        enter_witchization()
    end
end

-- 失去理智：参数是**玩家实际会掉多少点**。
-- ⚠ 「残缺的感知」(97601003) 在 dll 的 MpDamageFloorPatch 里把**非魔女化**的理智损失减半
--   （`__result / 2`，整数除法；魔女化分支 brtrue 跳过，不减半）。
--   实测：请求 5 只掉 2、请求 6 只掉 3、魔女化请求 12 掉 12 —— 就是这么来的。
--   所以这里在非魔女化时先把请求翻倍，调用方写多少就真的掉多少。
local function lose_sp(amount)
    if amount <= 0 then return end
    local request = amount
    if not is_witchized() then request = request * 2 end
    local actual = request
    local current_sp = getsp(SELF)
    if current_sp - actual < -40 then actual = current_sp + 40 end
    if actual > 0 then healsp(SELF, -actual) end
end

-- 魔女化 [拼点胜利后] 使自身失去 12 点理智
-- ⚠ 时机必须是**拼点胜利之后**，不能挂在 [使用时]：
--   [使用时]先扣 → 贴着 -40 下限时会被截断（-30 扣 12 实际只扣到 -40，等于只扣了 10）
--   → 紧接着赢拼点回 10 → 又弹回 -30，净 0，甚至 -35 时还会净 +5
--   先回后扣就没这问题：-30 +10 = -20 → -12 = -32，净 -2 真正落下来
function sherry_witch_drain_on_win()
    if not is_witchized() then return end
    local before = getsp(SELF)
    lose_sp(12)
    dlog("魔女化 [拼点胜利后] -12 理智: " .. tostring(before) .. " -> " .. tostring(getsp(SELF)))
end

local function fixed_damage(target, amount)
    if amount > 0 then sherryfixeddmg(target, math.floor(amount)) end
end

local function fixed_damage_not_below_one(target, amount)
    local maximum = math.max(gethp(target, "normal") - 1, 0)
    fixed_damage(target, math.min(amount, maximum))
end

local function is_normal_s3_attack(id)
    return id == NORMAL_S3
end

local function is_normal_s3(id)
    return is_normal_s3_attack(id) or id == NORMAL_COUNTER_S3
end

local function is_witch_s1(id)
    return id == WITCH_S1 or id == WITCH_S1_INDISCRIMINATE
end

local function is_witch_s2(id)
    return id == WITCH_S2 or id == WITCH_S2_INDISCRIMINATE
end

local function is_witch_s3_attack(id)
    return id == WITCH_S3
        or id == WITCH_S3_INDISCRIMINATE
end

local function witch_s3_target(witchization)
    if witchization >= 120 then
        return WITCH_S3_INDISCRIMINATE
    end
    return WITCH_S3
end

local function is_witch_s3(id)
    return is_witch_s3_attack(id)
        or id == WITCH_COUNTER_S3
end

local function is_enlighten_s1(id)
    return id == ENLIGHTEN_S1
end

local function is_enlighten_s2(id)
    return id == ENLIGHTEN_S2
end

local function is_enlighten_s3_attack(id)
    return id == ENLIGHTEN_S3
end

local function is_enlighten_s3(id)
    return is_enlighten_s3_attack(id) or id == ENLIGHTEN_COUNTER_S3
end

-- 六个守备/反击技能：普通(9760104/9760133)、魔女化(9760114/9760143)、觉悟(9760154/9760163)。
-- 守备槽可能落在其中任意一个上，所以判断必须统一，不能只认当前形态的两个。
local function is_counter_skill(id)
    return id == NORMAL_COUNTER or id == WITCH_COUNTER or id == ENLIGHTEN_COUNTER
        or id == NORMAL_COUNTER_S3 or id == WITCH_COUNTER_S3 or id == ENLIGHTEN_COUNTER_S3
end

function sherry_encounter_start()
    setdata(SELF, D_WITCHIZED, 0)
    setdata(SELF, D_APPEARANCE, 0)
    setdata(SELF, D_FIRST_WITCH_VOICE_PENDING, 0)
    setdata(SELF, D_CONSUMED_CHARGE, 0)
    setdata(SELF, D_WAS_STAGGERED, 0)
    setdata(SELF, D_COUNTER_CHANGED, 0)
    setdata(SELF, D_FATAL_TRIGGERED, 0)
    setdata(SELF, D_BURST_PEAK, 0)
    setdata(SELF, D_GRUDGE, 0)
    setdata(SELF, D_HEAL_DONE, 0)
    setdata(SELF, D_FORM, 0)
    setdata(SELF, D_SKILL_CONSUMED, 0)
    setdata(SELF, D_COUNTER_SELF_DAMAGE, 0)
    setdata(SELF, D_S1_NEXT_PARALYSIS, 0)
    setdata(SELF, D_S2_NEXT_VULNERABLE, 0)
    setdata(SELF, D_COUNTER_FORCE_FIELD, 0)
    setdata(SELF, D_SUPPRESS_MP_FACTOR, 0)
    setdata(SELF, D_S3_EXCISION_USED, 0)
    setdata(SELF, D_HANNA_COVER_USED, 0)
    setdata(SELF, D_HANNA_REVENGE_USED, 0)
    setdata(SELF, D_SPEED_BONUS, 0)
    setdata(SELF, D_HEAL100, 0)
    setdata(SELF, D_DEATH_VOICE_DONE, 0)
    reset_voice_counter()
    if destroybuff ~= nil then
        local ok = pcall(destroybuff, SELF, ENLIGHTEN_AURA, 99, 99, 1)
        if not ok then destroybuff(SELF, ENLIGHTEN_AURA, 99, 99, 1) end
    end
    -- 大魔女的诅咒：战斗开始时获得 10 层[魔女因子]
    -- （文本一直写着这句，代码漏了；实测第 1 回合 factor=0 就是因为它不存在）
    gain_factor(10)
    dlog("EncounterStart: 给予 10 层魔女因子 -> " .. tostring(stack(SELF, WITCH_FACTOR)))
    setimmortal(1)
end

function sherry_on_hit()
    -- 大魔女的诅咒：[命中时]获得 5 层[魔女因子]（文档口径 5；旧实现是 3）
    gain_factor(5)

    if is_witchized() and data(D_HEAL_DONE) == 0 then
        setdata(SELF, D_HEAL_DONE, 1)
        local hp_before = gethp(SELF, "normal")
        healhp(SELF, 16)
        dlog("魔女化命中回血 +16: HP " .. tostring(hp_before) .. "/" .. tostring(gethp(SELF, "max"))
            .. " -> " .. tostring(gethp(SELF, "normal")))
    end

    -- 魔女化叠到 100 层：本技能额外回复「本次伤害 10%」的体力（最多 20 点，每技能一次）
    if is_witchized() and stack(SELF, WITCHIZATION) >= WITCH_HEAL_LAYER
        and data(D_HEAL100) == 0 and getdmg ~= nil then
        local okh, vh = pcall(getdmg)
        if okh and type(vh) == "number" and vh > 0 then
            setdata(SELF, D_HEAL100, 1)
            local heal100 = math.min(math.floor(vh * 0.1), 10)
            if heal100 > 0 then
                local hp_before = gethp(SELF, "normal")
                healhp(SELF, heal100)
                dlog("100层回血 +" .. tostring(heal100) .. "（本次伤害 " .. tostring(vh)
                    .. "）HP " .. tostring(hp_before) .. "/" .. tostring(gethp(SELF, "max"))
                    .. " -> " .. tostring(gethp(SELF, "normal")))
            end
        end
    end

    -- 怪力：命中时追加本次伤害 50% 的固定伤害
    -- （[怪力]自带的追伤：觉悟和魔女化都持有[怪力]，所以**两个形态都有**，别加 is_witchized() 闸门）
    if stack(SELF, MONSTROUS_MIGHT) > 0 then
        local dmg2 = 0
        if getdmg ~= nil then
            local ok2, v2 = pcall(getdmg)
            if ok2 and type(v2) == "number" then dmg2 = v2 end
        end
        if dmg2 > 0 then fixed_damage(TARGET, math.floor(dmg2 * 0.5)) end
    end

    -- 看破：命中时再施加 1 层（每回合最多 +1）
    if data(D_INSIGHT_HIT) < 1 then
        setdata(SELF, D_INSIGHT_HIT, 1)
        buff(TARGET, INSIGHT, 1, 0, 0)
        buff(TARGET, INSIGHT_EFFECT, 1, 0, 0)
    end

    -- 心-橘雪梨：速度差追伤（每个技能只追加一次）
    if stack(SELF, HEART) > 0 and data(D_SPEED_BONUS) == 0 then
        local diff = (getspeed(SELF) or 0) - (getspeed(TARGET) or 0)
        if diff > 0 then
            setdata(SELF, D_SPEED_BONUS, 1)
            fixed_damage(TARGET, diff * 10)
        end
    end

    -- 记录目标的「破裂强度 + 层数」最高值：
    -- 她比队友先动，这里先把它记下来，后面队友把破裂打空也不影响回合开始结算。
    local s = getbuff(TARGET, "Burst", "stack") or 0
    local t = getbuff(TARGET, "Burst", "turn") or 0
    if s + t > (data(D_BURST_PEAK) or 0) then
        setdata(SELF, D_BURST_PEAK, s + t)
    end
end

function sherry_on_kill()
    gain_factor(5)
end

function sherry_on_break()
    dlog("OnBreak 触发：sp=" .. tostring(getsp(SELF)) .. " D_FORM=" .. tostring(data(D_FORM)))
    setdata(SELF, D_WAS_STAGGERED, 1)
    -- 混乱语音不在这里播：DLL 的 SherryStaggerVoicePatch 已经在「视图层」播了（正确的时机）。
    -- 在这里播会在回合结算（点确定）时就响，和动画对不上。
    decide_form_on_stagger()
end

function sherry_on_die()
    setdata(SELF, D_DEATH_VOICE_DONE, 1)
    -- 死亡语音同理：DLL 的 SherryDeathVoicePatch 在视图层播，这里不再重复
end

function sherry_round_start()
    -- 每回合重置起手语音的去重表（但不清闸门——RoundStart 早于本回合所有行动）
    reset_voice_counter()
    setdata(SELF, D_COUNTER_CHANGED, 0)
    setdata(SELF, D_COUNTER_CALLS, 0)
    setdata(SELF, D_COUNTER_SELF_DAMAGE, 0)
    setdata(SELF, D_INSIGHT_HIT, 0)
    setdata(SELF, D_S1_NEXT_PARALYSIS, 0)
    setdata(SELF, D_S2_NEXT_VULNERABLE, 0)
    setdata(SELF, D_COUNTER_FORCE_FIELD, 0)

    local entering_from_first_stagger = data(D_WITCHIZED) == 0
        and data(D_WAS_STAGGERED) == 1
    -- 觉悟形态自愈：D_FORM=2 但 [Enlighten] 不在了（被清/过期）就补回来，
    -- 否则 is_awakened 失效、技能栏会退回普通形态
    if data(D_FORM) == 2 and stack(SELF, ENLIGHTEN) <= 0 then
        dlog("自愈：觉悟形态在但 [Enlighten] 掉了，补回")
        buff(SELF, ENLIGHTEN, 1, 0, 0)
    end
    dlog("RoundStart: sp=" .. tostring(getsp(SELF))
        .. " 混乱标记=" .. tostring(data(D_WAS_STAGGERED))
        .. " 形态=" .. tostring(data(D_FORM))
        .. " 魔女化层=" .. tostring(stack(SELF, WITCHIZATION)))
    decide_form()
    apply_insight_resist()
    set_sherry_appearance(is_witchized(), false)

    if entering_from_first_stagger
        or (data(D_WAS_STAGGERED) == 1 and getunitstate(SELF) ~= 2) then
        gain_factor(10)
        setdata(SELF, D_WAS_STAGGERED, 0)
    end

    -- 守备三技能（9760104 / 9760114 / 9760154）共用：
    -- [回合开始时]使自身获得（因子层数/15）层[ChargeForceField]（最多5层，每回合最多1次）
    -- 原来挂在技能脚本的 TIMING:StartBattle 上，战斗开始时因子≈0 → 一层都拿不到，等于整条失效；
    -- 改到这里每回合结算一次（D_COUNTER_FORCE_FIELD 在函数开头每回合清 0，正好当「每回合1次」的闸门）
    if data(D_COUNTER_FORCE_FIELD) == 0 then
        local barrier = clamp(math.floor(stack(SELF, WITCH_FACTOR) / 15), 0, 5)
        if barrier > 0 then
            setdata(SELF, D_COUNTER_FORCE_FIELD, 1)
            buff(SELF, "ChargeForceField", barrier, 0, 0)
            dlog("回合开始：充能力场 +" .. tostring(barrier)
                .. "（因子=" .. tostring(stack(SELF, WITCH_FACTOR)) .. "）")
        end
    end

    -- 怪力魔法：回合开始获得 1 层（持有怪力时优先怪力）
    if stack(SELF, MONSTROUS_MIGHT) > 0 or count(SELF, MONSTROUS_MIGHT) > 0 then
        buff(SELF, MONSTROUS_MIGHT, 0, 1, 0)
    else
        buff(SELF, MIGHT, 0, 1, 0)
    end

    -- 怪力增伤：本体最多 +10%（5 层），魔女化状态下另有最多 +40%（20 层）
    local mm_layers = count(SELF, MONSTROUS_MIGHT)
    local want_body = math.min(mm_layers, 5)
    local cur_body = stack(SELF, MM_DMG)
    if want_body ~= cur_body then buff(SELF, MM_DMG, want_body - cur_body, 0, 0) end
    local want_witch = 0
    if is_witchized() and mm_layers > 0 then want_witch = math.min(mm_layers, 20) end
    local cur_witch = stack(SELF, WM_DMG)
    if want_witch ~= cur_witch then buff(SELF, WM_DMG, want_witch - cur_witch, 0, 0) end

    -- 怪力魔法：层数不少于 4 层时，获得 2 层拼点威力提升与 4 层伤害强化
    local might_layers = stack(SELF, MIGHT) + count(SELF, MIGHT)
        + stack(SELF, MONSTROUS_MIGHT) + count(SELF, MONSTROUS_MIGHT)
    if might_layers >= 4 then
        buff(SELF, "ParryingResultUp", 2, 0, 0)
        buff(SELF, "AttackDmgUp", 4, 0, 0)
    end

    if is_witchized() then
        local witchization = stack(SELF, WITCHIZATION)
        local drain = clamp(math.floor(witchization / 5), 0, 10)
        if drain > 0 then
            local before = getsp(SELF)
            lose_sp(drain)
            dlog("回合开始：魔女化 -" .. tostring(drain) .. " 理智: "
                .. tostring(before) .. " -> " .. tostring(getsp(SELF))
                .. "（层=" .. tostring(witchization) .. "）")
        end
        local power = clamp(math.floor(witchization / 10), 0, 3)
        if power > 0 then
            buff(SELF, "Enhancement", power, 0, 0)
            buff(SELF, "Endurance", power, 0, 0)
        end

        local offense = clamp(math.floor(stack(SELF, WITCH_FACTOR) / 15), 0, 4)
        if offense > 0 then buff(SELF, "AttackUp", offense, 0, 0) end
    end

    if data(D_FATAL_TRIGGERED) == 0 or stack(SELF, PAIN_INHIBITION) > 0 then
        setimmortal(1)
    else
        setimmortal(0)
    end

    -- 魔女化路线：持续的 +50% 伤害；怨恨（理智首次低于 -20 获得）
    if is_witchized() then
        if stack(SELF, WITCH_DAMAGE) <= 0 then buff(SELF, WITCH_DAMAGE, 1, 0, 0) end
        if data(D_GRUDGE) == 0 and getsp(SELF) < -20 then
            setdata(SELF, D_GRUDGE, 1)
            buff(SELF, GRUDGE, 1, 0, 0)
            dlog("获得怨念：sp=" .. tostring(getsp(SELF)))
        end
        if stack(SELF, GRUDGE) > 0 then
            lose_sp(5)
            buff(SELF, "AttackDmgUp", 5, 0, 0)
            -- 怨恨：理智上限锁在 -20（只会更低）
            local grudge_sp = getsp(SELF)
            if grudge_sp > -20 then lose_sp(grudge_sp + 20) end
        end
    end

    -- 觉悟路线
    if is_awakened() then
        local sp = getsp(SELF)
        if stack(SELF, ENLIGHTENMENT) <= 0 and sp >= 10 then buff(SELF, ENLIGHTENMENT, 1, 0, 0) end
        if stack(SELF, RESOLVE) <= 0 and stack(SELF, ENLIGHTENMENT_PROC) <= 0 and sp >= 20 then
            buff(SELF, ENLIGHTENMENT_PROC, 1, 0, 0)
        end
        if stack(SELF, RESOLVE) <= 0 and sp >= 40 then
            buff(SELF, ENLIGHTENMENT_PROC, -1, 0, 0)
            buff(SELF, RESOLVE, 1, 0, 0)
            buff(SELF, HEART, 1, 0, 0)
            -- 清负面：类别清一次 + 五种持续伤害关键字逐个清一次
            -- （只清类别有时候漏掉已经在身上的，逐个清更稳；清不掉也不影响后续计算）
            local ok_neg = pcall(destroybuff, SELF, "Negative", 99, 99, 1)
            local cleared = {}
            for _, kw in ipairs({"Laceration", "Combustion", "Vibration", "Burst", "Sinking"}) do
                local ok_kw = pcall(destroybuff, SELF, kw, 99, 99, 1)
                cleared[#cleared + 1] = kw .. (ok_kw and ":ok" or ":fail")
            end
            dlog("获得心：清负面 category=" .. tostring(ok_neg) .. " " .. table.concat(cleared, " "))
            clear_stagger()
            local missing = gethp(SELF, "max") - gethp(SELF, "normal")
            if missing > 0 then healhp(SELF, missing) end
        end

        if stack(SELF, ENLIGHTENMENT) > 0 then
            buff(SELF, "Protection", 2, 0, 0)
            buff(SELF, "Enhancement", 1, 0, 0)
        end
        if stack(SELF, ENLIGHTENMENT_PROC) > 0 then
            buff(SELF, "Protection", 4, 0, 0)
            buff(SELF, "Enhancement", 5, 0, 0)
            buff(SELF, "AttackDmgUp", 5, 0, 0)
        end
        if stack(SELF, RESOLVE) > 0 then
            buff(SELF, "Protection", 4, 0, 0)
            buff(SELF, "Enhancement", 2, 0, 0)
            buff(SELF, "AttackDmgUp", 5, 0, 0)
            buff(SELF, "AttackUp", 6, 0, 0)
        end
        if stack(SELF, ENLIGHTEN) > 0 then
            buff(SELF, "Enhancement", 2, 0, 0)
            buff(SELF, "Endurance", 2, 0, 0)
        end

        local floor = 0
        if stack(SELF, RESOLVE) > 0 then floor = 40
        elseif stack(SELF, ENLIGHTENMENT_PROC) > 0 then floor = 20
        elseif stack(SELF, ENLIGHTENMENT) > 0 then floor = 10 end
        if floor > 0 and getsp(SELF) < floor then healsp(SELF, floor - getsp(SELF)) end
    end
end

function sherry_sanity_floor()
    -- 受击时补记一次「混乱」（OnBreak 对玩家单位有时抓不到），并在当场就把形态判掉
    if data(D_WAS_STAGGERED) == 0 and getunitstate ~= nil then
        local ok, state = pcall(getunitstate, SELF)
        if ok and state == 2 then
            setdata(SELF, D_WAS_STAGGERED, 1)
            dlog("受击时发现混乱状态，补判形态")
            decide_form_on_stagger()
        end
    end
    -- 怨恨-橘雪梨：理智上限锁在 -20（只会更低，不会更高；下限 -40）
    if stack(SELF, GRUDGE) > 0 then
        local grudge_sp = getsp(SELF)
        if grudge_sp > -20 then
            lose_sp(grudge_sp + 20)
        end
    end
    if not is_awakened() then return end
    local floor = 0
    if stack(SELF, RESOLVE) > 0 then floor = 40
    elseif stack(SELF, ENLIGHTENMENT_PROC) > 0 then floor = 20
    elseif stack(SELF, ENLIGHTENMENT) > 0 then floor = 10 end
    if floor > 0 and getsp(SELF) < floor then healsp(SELF, floor - getsp(SELF)) end
end

function sherry_after_slots()
    local witchization = stack(SELF, WITCHIZATION)
    local awakened = is_awakened()
    set_sherry_appearance(witchization > 0, false)
    if witchization > 0 then
        local s1 = WITCH_S1
        local s2 = WITCH_S2
        local s3 = witch_s3_target(witchization)
        if witchization >= 120 then
            s1 = WITCH_S1_INDISCRIMINATE
            s2 = WITCH_S2_INDISCRIMINATE
        end
        skillslotreplace("All", NORMAL_S1, s1)
        skillslotreplace("All", ENLIGHTEN_S1, s1)
        skillslotreplace("All", WITCH_S1, s1)
        skillslotreplace("All", WITCH_S1_INDISCRIMINATE, s1)
        skillslotreplace("All", NORMAL_S2, s2)
        skillslotreplace("All", ENLIGHTEN_S2, s2)
        skillslotreplace("All", WITCH_S2, s2)
        skillslotreplace("All", WITCH_S2_INDISCRIMINATE, s2)
        skillslotreplace("All", NORMAL_S3, s3)
        skillslotreplace("All", ENLIGHTEN_S3, s3)
        skillslotreplace("All", WITCH_S3, s3)
        skillslotreplace("All", WITCH_S3_INDISCRIMINATE, s3)
        skillslotreplace("All", ENLIGHTEN_COUNTER, WITCH_COUNTER)
        skillslotreplace("All", ENLIGHTEN_COUNTER_S3, WITCH_COUNTER)
    elseif awakened then
        skillslotreplace("All", NORMAL_S1, ENLIGHTEN_S1)
        skillslotreplace("All", WITCH_S1, ENLIGHTEN_S1)
        skillslotreplace("All", WITCH_S1_INDISCRIMINATE, ENLIGHTEN_S1)
        skillslotreplace("All", NORMAL_S2, ENLIGHTEN_S2)
        skillslotreplace("All", WITCH_S2, ENLIGHTEN_S2)
        skillslotreplace("All", WITCH_S2_INDISCRIMINATE, ENLIGHTEN_S2)
        skillslotreplace("All", NORMAL_S3, ENLIGHTEN_S3)
        skillslotreplace("All", WITCH_S3, ENLIGHTEN_S3)
        skillslotreplace("All", WITCH_S3_INDISCRIMINATE, ENLIGHTEN_S3)
        skillslotreplace("All", NORMAL_COUNTER, ENLIGHTEN_COUNTER)
        skillslotreplace("All", WITCH_COUNTER, ENLIGHTEN_COUNTER)
        skillslotreplace("All", NORMAL_COUNTER_S3, ENLIGHTEN_COUNTER)
        skillslotreplace("All", WITCH_COUNTER_S3, ENLIGHTEN_COUNTER)
    else
        skillslotreplace("All", WITCH_S1, NORMAL_S1)
        skillslotreplace("All", WITCH_S1_INDISCRIMINATE, NORMAL_S1)
        skillslotreplace("All", ENLIGHTEN_S1, NORMAL_S1)
        skillslotreplace("All", WITCH_S2, NORMAL_S2)
        skillslotreplace("All", WITCH_S2_INDISCRIMINATE, NORMAL_S2)
        skillslotreplace("All", ENLIGHTEN_S2, NORMAL_S2)
        skillslotreplace("All", WITCH_S3, NORMAL_S3)
        skillslotreplace("All", WITCH_S3_INDISCRIMINATE, NORMAL_S3)
        skillslotreplace("All", ENLIGHTEN_S3, NORMAL_S3)
        skillslotreplace("All", ENLIGHTEN_COUNTER, NORMAL_COUNTER)
        skillslotreplace("All", ENLIGHTEN_COUNTER_S3, NORMAL_COUNTER)
    end
    refresh_slot_visuals()
    if data(D_FIRST_WITCH_VOICE_PENDING) == 1 then
        setdata(SELF, D_FIRST_WITCH_VOICE_PENDING, 0)
        play_sherry_voice("SherryPlayVoiceFirstWitch")
    end
end

function sherry_end_round()
    if is_witchized() then
        local gain = 1 + math.floor(stack(SELF, WITCH_FACTOR) / 10)
        buff(SELF, WITCHIZATION, gain, 0, 0)
    end

    local pain = stack(SELF, PAIN_INHIBITION)
    if pain > 0 then
        buff(SELF, PAIN_INHIBITION, -1, 0, 0)
        if pain <= 1 then setimmortal(0) end
    end
end

function sherry_immortal()
    if data(D_FATAL_TRIGGERED) == 0 then
        setdata(SELF, D_FATAL_TRIGGERED, 1)
        buff(SELF, PAIN_INHIBITION, 2, 0, 0)
        local heal = math.floor(gethp(SELF, "max") * 0.2)
        if heal > 0 then healhp(SELF, heal) end
        setimmortal(1)
    elseif stack(SELF, PAIN_INHIBITION) > 0 then
        setimmortal(1)
    else
        setimmortal(0)
    end
end

function sherry_before_use()
    setdata(SELF, D_SKILL_CONSUMED, 0)
    setdata(SELF, D_HEAL_DONE, 0)
    setdata(SELF, D_SPEED_BONUS, 0)
    setdata(SELF, D_HEAL100, 0)

    local id = skill_id()
    local witchization = stack(SELF, WITCHIZATION)
    dlog("BeforeUse: id=" .. tostring(id)
        .. " 形态=" .. tostring(data(D_FORM))
        .. " 觉悟buff=" .. tostring(is_awakened())
        .. " 魔女化层=" .. tostring(witchization)
        .. " 力=" .. tostring(stack(SELF, MIGHT)) .. "/" .. tostring(count(SELF, MIGHT))
        .. " 怪力=" .. tostring(stack(SELF, MONSTROUS_MIGHT)) .. "/" .. tostring(count(SELF, MONSTROUS_MIGHT)))
    if witchization <= 0 then
        if is_awakened() then
            -- 觉悟：普通/魔女化的技能全部换成觉悟套
            if id == NORMAL_S1 or is_witch_s1(id) then
                if id ~= ENLIGHTEN_S1 then changeskill(ENLIGHTEN_S1) end
            elseif id == NORMAL_S2 or is_witch_s2(id) then
                if id ~= ENLIGHTEN_S2 then changeskill(ENLIGHTEN_S2) end
            elseif is_normal_s3_attack(id) or is_witch_s3_attack(id) then
                if id ~= ENLIGHTEN_S3 then changeskill(ENLIGHTEN_S3) end
            elseif is_counter_skill(id) then
                -- 觉悟守备：任何守备技能（含反击替代）都换觉悟版；
                -- [怪力] 层数 ≥15 直接换成「我终于证明给大家看了吧？」的反击替代 9760163
                if count(SELF, MONSTROUS_MIGHT) >= 15 then
                    if id ~= ENLIGHTEN_COUNTER_S3 then
                        dlog("守备(觉悟) " .. tostring(id) .. " -> 9760163")
                        changeskill(ENLIGHTEN_COUNTER_S3)
                    end
                elseif id ~= ENLIGHTEN_COUNTER then
                    dlog("守备(觉悟) " .. tostring(id) .. " -> 9760154")
                    changeskill(ENLIGHTEN_COUNTER)
                end
            end
            return
        end
        if is_witch_s1(id) then changeskill(NORMAL_S1)
        elseif is_witch_s2(id) then changeskill(NORMAL_S2)
        elseif is_witch_s3_attack(id) then
            changeskill(NORMAL_S3)
        elseif is_enlighten_s1(id) then changeskill(NORMAL_S1)
        elseif is_enlighten_s2(id) then changeskill(NORMAL_S2)
        elseif is_enlighten_s3_attack(id) then changeskill(NORMAL_S3)
        elseif is_counter_skill(id) then
            -- 非觉悟形态下守备一律退回普通版（反击替代 9760133 保留，使用时再判断升级）
            if id ~= NORMAL_COUNTER and id ~= NORMAL_COUNTER_S3 then
                changeskill(NORMAL_COUNTER)
            end
        end
        return
    end

    local s1 = witchization >= 120 and WITCH_S1_INDISCRIMINATE or WITCH_S1
    local s2 = witchization >= 120 and WITCH_S2_INDISCRIMINATE or WITCH_S2
    local s3 = witch_s3_target(witchization)
    if id == NORMAL_S1 or is_witch_s1(id) then
        if id ~= s1 then changeskill(s1) end
    elseif id == NORMAL_S2 or is_witch_s2(id) then
        if id ~= s2 then changeskill(s2) end
    elseif is_normal_s3_attack(id) or is_witch_s3_attack(id) then
        if id ~= s3 then changeskill(s3) end
    elseif is_counter_skill(id) then
        -- 魔女化形态下守备换成魔女化版（反击替代 9760143 保留）
        if id ~= WITCH_COUNTER and id ~= WITCH_COUNTER_S3 then
            changeskill(WITCH_COUNTER)
        end
    end
end

-- 起手语音：挂在 WhenUse（真正出手）而不是 OnVisualUse。
-- OnVisualUse 在「选好目标点确认」时就会响一次，真正出手再响一次，叠成回音。
local function voice_for_skill(id)
    if id == NORMAL_S1 then return "SherryPlayVoiceNormalS1"
    elseif id == NORMAL_S2 then return "SherryPlayVoiceNormalS2"
    elseif id == NORMAL_S3 or id == NORMAL_COUNTER_S3 then return "SherryPlayVoiceNormalS3"
    elseif id == NORMAL_COUNTER then return "SherryPlayVoiceNormalCounter"
    elseif id == WITCH_S1 or id == WITCH_S1_INDISCRIMINATE then return "SherryPlayVoiceWitchS1"
    elseif id == WITCH_S2 or id == WITCH_S2_INDISCRIMINATE then return "SherryPlayVoiceWitchS2"
    elseif id == WITCH_S3 or id == WITCH_S3_INDISCRIMINATE or id == WITCH_COUNTER_S3 then return "SherryPlayVoiceWitchS3"
    elseif id == WITCH_COUNTER then return "SherryPlayVoiceWitchCounter"
    elseif id == ENLIGHTEN_S1 then return "SherryPlayVoiceEnlightenS1"
    elseif id == ENLIGHTEN_S2 then return "SherryPlayVoiceEnlightenS2"
    elseif id == ENLIGHTEN_S3 or id == ENLIGHTEN_COUNTER_S3 then return "SherryPlayVoiceEnlightenS3"
    elseif id == ENLIGHTEN_COUNTER then return "SherryPlayVoiceEnlightenCounter"
    end
    return nil
end

-- 时机探针（只打日志、不发声）：用来确定 MSS 的各个 TIMING 到底对应「确认目标」还是「真正出手」。
-- 判定方法：日志里「命中」的 coin 语音一定在真正出手时；出现在它之前的探针＝确认时就触发。
function sherry_probe_on_visual()
    dlog("probe TIMING=OnVisualUse id=" .. tostring(skill_id()))
end

function sherry_probe_start_visual()
    dlog("probe TIMING=StartVisualSkillUse id=" .. tostring(skill_id()))
end

function sherry_probe_give_damage()
    dlog("probe TIMING=StartVisualGiveDamage id=" .. tostring(skill_id()))
end

function sherry_probe_when_use()
    dlog("probe TIMING=WhenUse id=" .. tostring(skill_id()))
end

function sherry_skill_use()
    local id = skill_id()

    -- [使用时]使自身获得 6 级呼吸法强度 + 6 层呼吸法（呼吸法每级强度 +5% 暴击率）
    -- 18 个技能都挂着 sherry_skill_use(WhenUse)，所以改这里等于每个技能都加上了
    buff(SELF, POISE, 2, 4, 0)

    if id == NORMAL_S1 then
        base(clamp(math.floor(stack(SELF, WITCH_FACTOR) / 20), 0, 3))
        scale(clamp(count(SELF, MIGHT), 0, 3))
        gain_might(8, 2)
    elseif id == NORMAL_S2 then
        base(clamp(math.floor(stack(SELF, WITCH_FACTOR) / 20), 0, 3))
        scale(clamp(count(SELF, MIGHT), 0, 3))
        gain_might(8, 2)
    elseif id == NORMAL_COUNTER_S3 then
        -- 9760133 是另一套数值：因子/15 上限 +3，每层[力] +1 硬币威力（上限 +4）
        local spent = consume_might_potency(9, false)
        local factor_power = clamp(math.floor(stack(SELF, WITCH_FACTOR) / 15), 0, 3)
        local spend_power = clamp(math.floor(spent / 3), 0, 3)
        base(factor_power + spend_power)
        scale(clamp(count(SELF, MIGHT), 0, 4))
    elseif is_normal_s3(id) then
        local spent = consume_might_potency(9, false)
        local factor_power = clamp(math.floor(stack(SELF, WITCH_FACTOR) / 15), 0, 4)
        local spend_power = clamp(math.floor(spent / 3), 0, 3)
        base(factor_power + spend_power)
        scale(clamp(math.floor(count(SELF, MIGHT) / 2), 0, 3))
    elseif id == NORMAL_COUNTER then
        local available = count(SELF, MIGHT)
        if available < 15 and data(D_COUNTER_SELF_DAMAGE) == 0 then
            setdata(SELF, D_COUNTER_SELF_DAMAGE, 1)
            fixed_damage(SELF, gethp(SELF, "max") * 0.01 * (15 - available))
            gain_might(0, 15 - available)
        end
        local spent = consume_might_potency(10, true)
        if spent == 10 then scale(2) end
        base(clamp(count(SELF, MIGHT), 0, 4))
    elseif id == ENLIGHTEN_S1 then
        final(clamp(math.floor(stack(SELF, WITCH_FACTOR) / 20), 0, 4))
        base(clamp(count(SELF, MONSTROUS_MIGHT), 0, 5))
        gain_might(8, 2)
        buff(TARGET, "Paralysis", 1, 0, 0)
    elseif id == ENLIGHTEN_S2 then
        final(clamp(math.floor(stack(SELF, WITCH_FACTOR) / 20), 0, 3))
        base(clamp(count(SELF, MONSTROUS_MIGHT), 0, 6))
        gain_might(8, 2)
        healsp(SELF, 5)
    elseif id == ENLIGHTEN_S3 or id == ENLIGHTEN_COUNTER_S3 then
        if enlighten_excision_ready() then
            -- pcall 保护：转换失败也不能把后面的威力计算整段中断
            local ok, err = pcall(makeextractcoin)
            if not ok then dlog("抽取硬币失败：" .. tostring(err)) end
            setdata(SELF, D_S3_EXCISION_USED, 1)
        end
        final(clamp(math.floor(stack(SELF, WITCH_FACTOR) / 20), 0, 4))
        local spent = consume_might_potency(9, false)
        local might_power = clamp(count(SELF, MONSTROUS_MIGHT), 0, 10)
        base(clamp(math.floor(spent / 3), 0, 3) + might_power)
        healsp(SELF, 7)
    elseif id == ENLIGHTEN_COUNTER then
        local available = count(SELF, MONSTROUS_MIGHT)
        if available < 15 and data(D_COUNTER_SELF_DAMAGE) == 0 then
            setdata(SELF, D_COUNTER_SELF_DAMAGE, 1)
            fixed_damage_not_below_one(SELF, gethp(SELF, "max") * 0.01 * (15 - available))
            gain_might(0, 15 - available)
        end
        local spent = consume_might_potency(10, true)
        local spend_power = spent == 10 and 3 or 0
        base(spend_power + clamp(count(SELF, MONSTROUS_MIGHT), 0, 5))
        healsp(SELF, 7)
    elseif is_witch_s1(id) then
        final(clamp(math.floor(stack(SELF, WITCH_FACTOR) / 20), 0, 4))
        base(clamp(count(SELF, MONSTROUS_MIGHT), 0, 5))
        gain_might(8, 2)
        buff(TARGET, "Paralysis", 1, 0, 0)
    elseif is_witch_s2(id) then
        final(clamp(math.floor(stack(SELF, WITCH_FACTOR) / 20), 0, 3))
        base(clamp(count(SELF, MONSTROUS_MIGHT), 0, 6))
        gain_might(8, 2)
    elseif is_witch_s3(id) then
        if excision_ready() then
            local ok, err = pcall(makeextractcoin)
            if not ok then dlog("抽取硬币失败：" .. tostring(err)) end
            setdata(SELF, D_S3_EXCISION_USED, 1)
        end
        final(clamp(math.floor(stack(SELF, WITCH_FACTOR) / 20), 0, 4))
        local spent = consume_might_potency(9, false)
        local spend_power = clamp(math.floor(spent / 3), 0, 3)
        local might_power = clamp(count(SELF, MONSTROUS_MIGHT), 0, 10)
        base(spend_power + might_power)
    elseif id == WITCH_COUNTER then
        local available = count(SELF, MONSTROUS_MIGHT)
        if available < 15 and data(D_COUNTER_SELF_DAMAGE) == 0 then
            setdata(SELF, D_COUNTER_SELF_DAMAGE, 1)
            fixed_damage_not_below_one(SELF, gethp(SELF, "max") * 0.01 * (15 - available))
            gain_might(0, 15 - available)
        end
        local spent = consume_might_potency(10, true)
        local spend_power = spent == 10 and 3 or 0
        local might_power = clamp(count(SELF, MONSTROUS_MIGHT), 0, 5)
        base(spend_power + might_power)
    end
end

-- 「目标的[流血]强度与[震颤]强度之和每有5级，使本技能造成的伤害+20%（最多+80%）」
-- 原来是原版脚本 AttackDmgUpOnUseLacerationAndBurstCheckTargetBuff（写死流血+破裂），换震颤后自己算
function sherry_dmg_by_debuff()
    local laceration = stack(TARGET, "Laceration")
    local vibration = stack(TARGET, "Vibration")
    local steps = math.min(math.floor((laceration + vibration) / 5), 4)
    if steps > 0 then
        buff(SELF, "AttackDmgUp", steps * 2, 0, 0)
    end
end

function sherry_fake_power()
    local id = skill_id()
    local factor = math.max(stack(SELF, WITCH_FACTOR), 0)
    base(0)
    scale(0)
    final(0)

    if id == NORMAL_S1 or id == NORMAL_S2 then
        base(clamp(math.floor(factor / 20), 0, 3))
        scale(clamp(count(SELF, MIGHT), 0, 3))
    elseif id == NORMAL_COUNTER_S3 then
        local spent = preview_might_potency_spend(MIGHT, 9, false)
        local factor_power = clamp(math.floor(factor / 15), 0, 3)
        local spend_power = clamp(math.floor(spent / 3), 0, 3)
        base(factor_power + spend_power)
        scale(clamp(count(SELF, MIGHT), 0, 4))
    elseif is_normal_s3(id) then
        local spent = preview_might_potency_spend(MIGHT, 9, false)
        local factor_power = clamp(math.floor(factor / 15), 0, 4)
        local spend_power = clamp(math.floor(spent / 3), 0, 3)
        base(factor_power + spend_power)
        scale(clamp(math.floor(count(SELF, MIGHT) / 2), 0, 3))
    elseif id == NORMAL_COUNTER then
        local spent = preview_might_potency_spend(MIGHT, 10, true)
        base(clamp(count(SELF, MIGHT), 0, 4))
        if spent == 10 then scale(2) end
    elseif id == ENLIGHTEN_S1 then
        final(clamp(math.floor(factor / 20), 0, 4))
        base(clamp(count(SELF, MONSTROUS_MIGHT), 0, 5))
    elseif id == ENLIGHTEN_S2 then
        final(clamp(math.floor(factor / 20), 0, 3))
        base(clamp(count(SELF, MONSTROUS_MIGHT), 0, 6))
    elseif id == ENLIGHTEN_S3 or id == ENLIGHTEN_COUNTER_S3 then
        local spent = preview_might_potency_spend(MONSTROUS_MIGHT, 9, false)
        local might_power = clamp(count(SELF, MONSTROUS_MIGHT), 0, 10)
        base(clamp(math.floor(spent / 3), 0, 3) + might_power)
        final(clamp(math.floor(factor / 20), 0, 4))
    elseif id == ENLIGHTEN_COUNTER then
        local available = count(SELF, MONSTROUS_MIGHT)
        local spend_power = stack(SELF, MONSTROUS_MIGHT) >= 10 and 3 or 0
        base(spend_power + clamp(available, 0, 5))
    elseif id == WITCH_S1 or id == WITCH_S1_INDISCRIMINATE then
        base(clamp(count(SELF, MONSTROUS_MIGHT), 0, 5))
        final(clamp(math.floor(factor / 20), 0, 4))
    elseif id == WITCH_S2 or id == WITCH_S2_INDISCRIMINATE then
        base(clamp(count(SELF, MONSTROUS_MIGHT), 0, 6))
        final(clamp(math.floor(factor / 20), 0, 3))
    elseif id == WITCH_S3
        or id == WITCH_S3_INDISCRIMINATE
        or id == WITCH_COUNTER_S3 then
        local spent = preview_might_potency_spend(MONSTROUS_MIGHT, 9, false)
        local spend_power = clamp(math.floor(spent / 3), 0, 3)
        local might_power = clamp(count(SELF, MONSTROUS_MIGHT), 0, 10)
        base(spend_power + might_power)
        final(clamp(math.floor(factor / 20), 0, 4))
    elseif id == WITCH_COUNTER then
        local spent = preview_might_potency_spend(MONSTROUS_MIGHT, 10, true)
        local spend_power = spent == 10 and 3 or 0
        local might_power = clamp(count(SELF, MONSTROUS_MIGHT), 0, 5)
        base(spend_power + might_power)
    end
end

function sherry_end_skill() end

-- 起手语音：挂在 OnVisualUse —— 实测这才是「真正播动画」的时机
-- （日志实证：WhenUse 和 StartVisualGiveDamage 都在回合结算时就触发，
--   而 OnVisualUse 排在 coin 命中之后，也就是动画阶段）。
-- ⚠ 重要：lua 里的 local 变量**不会跨调用保留**（MSS 每次调用都重新执行脚本块，
-- 实测：OnVisualUse#N 永远等于 1、去重表永远是空的）。
-- 所以任何"记得上一次"的状态都必须走 setdata/getdata。
-- 起手语音：同一个技能一回合只播一次（位掩码存 setdata，因为 local 不跨调用）
-- 原因：魔女化一轮能打 7 个动作，S1「痛苦是没有意义的」就有 4.5 秒，7 条叠在一起必然糊成一片
local VOICE_BITS = {
    SherryPlayVoiceNormalS1 = 1, SherryPlayVoiceNormalS2 = 2,
    SherryPlayVoiceNormalS3 = 4, SherryPlayVoiceNormalCounter = 8,
    SherryPlayVoiceWitchS1 = 16, SherryPlayVoiceWitchS2 = 32,
    SherryPlayVoiceWitchS3 = 64, SherryPlayVoiceWitchCounter = 128,
    SherryPlayVoiceEnlightenS1 = 256, SherryPlayVoiceEnlightenS2 = 512,
    SherryPlayVoiceEnlightenS3 = 1024, SherryPlayVoiceEnlightenCounter = 2048,
}

local function play_start_voice_once(id)
    local n = (getdata(SELF, D_VOICE_COUNT) or 0) + 1
    setdata(SELF, D_VOICE_COUNT, n)
    local voice = voice_for_skill(id)
    if not voice then
        dlog("OnVisualUse 第" .. tostring(n) .. "次 id=" .. tostring(id) .. " 没有对应语音")
        return
    end
    local bit = VOICE_BITS[voice] or 0
    local mask = getdata(SELF, D_VOICE_MASK) or 0
    if bit > 0 and math.floor(mask / bit) % 2 == 1 then
        dlog("OnVisualUse 第" .. tostring(n) .. "次 id=" .. tostring(id)
            .. " 语音=" .. tostring(voice) .. "（本回合已播过，跳过）")
        return
    end
    setdata(SELF, D_VOICE_MASK, mask + bit)
    dlog("OnVisualUse 第" .. tostring(n) .. "次 id=" .. tostring(id)
        .. " 语音=" .. tostring(voice))
    play_sherry_voice(voice)
end

function sherry_voice_skill_start()
    play_start_voice_once(skill_id())
end

function sherry_voice_final_coin()
    local id = skill_id()
    if id == WITCH_S3 or id == WITCH_S3_INDISCRIMINATE or id == WITCH_COUNTER_S3 then
        play_sherry_voice("SherryPlayVoiceWitchS3Final")
    elseif id == WITCH_COUNTER then
        play_sherry_voice("SherryPlayVoiceWitchCounterFinal")
    end
end

-- 普通 A!A!O! 的三枚硬币语音（之前挂在 sherrycoinvoice(coin) 上，是空函数）
-- 这三条是 OnSucceedAttack = 命中时，日志里当「真正出手」的锚点
function sherry_coin_voice_1()
    dlog("coin1 语音（命中锚点）")
    play_sherry_voice("SherryPlayVoiceNormalS3Coin1")
end

function sherry_coin_voice_2()
    dlog("coin2 语音（命中锚点）")
    play_sherry_voice("SherryPlayVoiceNormalS3Coin2")
end

function sherry_coin_voice_3()
    dlog("coin3 语音（命中锚点）")
    play_sherry_voice("SherryPlayVoiceNormalS3Coin3")
end

function sherry_counter_when_use()
    -- 守备技能不触发 BeforeUse（日志实证），所以「每技能一次」的回血闸门在这里重置。
    -- 不重置的话，一轮里前一个攻击技能把 D_HEAL_DONE 置 1 之后，反击就永远回不到血了。
    setdata(SELF, D_HEAL_DONE, 0)
    setdata(SELF, D_HEAL100, 0)

    -- 诊断：一个回合里本函数被调了几次（changeskill 重入也会 +1，正好能看出来）
    local calls = (getdata(SELF, D_COUNTER_CALLS) or 0) + 1
    setdata(SELF, D_COUNTER_CALLS, calls)
    dlog("CounterWhenUse 第" .. tostring(calls) .. "次: id=" .. tostring(skill_id())
        .. " 觉悟=" .. tostring(is_awakened()) .. " 魔女=" .. tostring(is_witchized())
        .. " sp=" .. tostring(getsp(SELF))
        .. " 力=" .. tostring(stack(SELF, MIGHT)) .. "/" .. tostring(count(SELF, MIGHT))
        .. " 怪力=" .. tostring(stack(SELF, MONSTROUS_MIGHT)) .. "/" .. tostring(count(SELF, MONSTROUS_MIGHT)))

    -- ⚠ changeskill 会在同一个守备动作里重入本函数一次（第二次进来 id 已经是替代技能）。
    -- 只在**重入**时跳过，这样同一回合里每一颗守备都会各扣一次（以前是按回合去重，导致只有第一颗扣）
    if data(D_COUNTER_CHANGED) == 1 then
        dlog("CounterWhenUse: changeskill 重入，跳过本次结算")
        return
    end

    -- 普通形态守备（9760104 / 升级后的 9760133）：[使用时]使自身失去 5 点理智值（每个守备动作各扣一次）
    -- ⚠ 守备 canDuel=false（实测查过），不会拼点，所以这里没有「拼点胜利回理智」去抵消，扣多少就是多少
    if not is_awakened() and not is_witchized() then
        local sp_before = getsp(SELF)
        lose_sp(5)
        dlog("普通反击：[使用时]失去5点理智 " .. tostring(sp_before) .. " -> " .. tostring(getsp(SELF)))
    end

    local function swap(target)
        setdata(SELF, D_COUNTER_CHANGED, 1)
        changeskill(target)
        setdata(SELF, D_COUNTER_CHANGED, 0)
    end

    -- 觉悟：不管当前守备技能是哪一个（含 9760133/9760143/9760163 这些反击替代），
    -- 都按 [怪力] 层数纠正成觉悟版。层数 ≥15 → 9760163，否则退回 9760154。
    if is_awakened() then
        if count(SELF, MONSTROUS_MIGHT) >= 15 then
            if skill_id() ~= ENLIGHTEN_COUNTER_S3 then
                dlog("CounterWhenUse(觉悟) -> 9760163")
                swap(ENLIGHTEN_COUNTER_S3)
            end
        elseif skill_id() ~= ENLIGHTEN_COUNTER then
            dlog("CounterWhenUse(觉悟) -> 9760154（层数不足15）")
            swap(ENLIGHTEN_COUNTER)
        end
        return
    end
    local id = skill_id()
    if id == ENLIGHTEN_COUNTER then
        if count(SELF, MONSTROUS_MIGHT) < 15 then return end
        swap(ENLIGHTEN_COUNTER_S3)
        return
    end
    local keyword = current_might()
    if count(SELF, keyword) < 15 then return end

    if is_witchized() then
        swap(WITCH_COUNTER_S3)
    else
        swap(NORMAL_COUNTER_S3)
    end
end

-- 混乱阈值前移：只对目标生效（文档口径）
-- 旧实现在 9760104（普通反击）上给自己扣 4% 生命上限的混乱值，文档里没有这条，已去掉
function sherry_stagger_threshold()
    local id = skill_id()
    if is_normal_s3(id) then
        breakdmg(TARGET, 10, 1)
    elseif id == WITCH_S3
        or id == WITCH_S3_INDISCRIMINATE
        or id == WITCH_COUNTER_S3
        or id == ENLIGHTEN_S3
        or id == ENLIGHTEN_COUNTER_S3 then
        breakdmg(TARGET, 20, 1)
    end
end

function sherry_skill3_coin_start()
    local id = skill_id()
    if id == ENLIGHTEN_S3 or id == ENLIGHTEN_COUNTER_S3 then
        -- 觉悟套：吃强度，最终威力+消耗值
        final(consume_might_potency(10, false))
        return
    end
    local spent = consume_might_potency(10, false)
    if is_witchized() then
        final(spent)
    else
        final(math.floor(spent / 2))
    end
end

function sherry_skill3_fixed_damage()
    local consumed = data(D_SKILL_CONSUMED)
    if is_witch_s3(skill_id()) then
        fixed_damage(TARGET, clamp(5 + consumed, 0, 25))
    else
        fixed_damage(TARGET, clamp(5 + consumed, 0, 25))
    end
end

-- 挂在若干硬币1上的「获得力/怪力」
-- 文档口径（雪梨技能.docx）：
--   S2 硬币1（9760102 / 9760112 / 9760152）→ 2级强度 + 2层
--   反击硬币1（9760114 / 9760154）        → 8级强度 + 2层
-- 旧实现一律给 0级 + 5层，与文档不符
function sherry_gain_five_might()
    local id = skill_id()
    if id == WITCH_COUNTER or id == ENLIGHTEN_COUNTER then
        gain_might(8, 2)
        return
    end
    gain_might(2, 2)
end

function sherry_witch_s2_coin3()
    local sinking_potency = stack(SELF, "Sinking")
    if sinking_potency < 10 then
        buff(SELF, "Sinking", 10, 0, 0)
    else
        buff(SELF, "Sinking", 0, 1, 0)
    end
end

function sherry_s1_next_paralysis()
    if data(D_S1_NEXT_PARALYSIS) == 1 then return end
    setdata(SELF, D_S1_NEXT_PARALYSIS, 1)
    buff(TARGET, "Paralysis", 1, 0, 1)
end

function sherry_s2_next_vulnerable()
    if data(D_S2_NEXT_VULNERABLE) == 1 then return end
    setdata(SELF, D_S2_NEXT_VULNERABLE, 1)
    buff(TARGET, "Vulnerable", 1, 0, 1)
end

local ATK_TYPES = { "SLASH", "PENETRATE", "HIT" }

-- 看破：把敌人抗性改写为「低于100→100、等于100→120、高于100不变」；
-- 并把原始值记在 ldata 里，[Insight] 层数归零时写回。
-- 这是看破的**正式实现**（+20% 受伤的近似做法已从 InsightEffect 数据里删掉，别再叠回去）
function apply_insight_resist()
    if getatkres == nil or ovwatkres == nil then
        dlog("看破抗性：MSS 没有 getatkres/ovwatkres，跳过（这时看破等于没效果）")
        return
    end
    local enemies = selecttargets("Enemy99")
    if enemies == nil then
        dlog("看破抗性：没有可作用的目标")
        return
    end
    for _, e in ipairs(enemies) do
        local stacks = getbuff(e, INSIGHT, "stack") or 0
        local eid = getid(e)
        local peek = {}
        local changed = false
        for _, t in ipairs(ATK_TYPES) do
            local key = "insight_" .. t
            local r = getatkres(e, t)
            peek[#peek + 1] = t .. "=" .. tostring(r)
            if r < 0 then changed = true end   -- 读到无效值时也要打出来
            if r >= 0 then
                if stacks > 0 then
                    -- ⚠ 未记录过时 MSS 可能返回 0 而不是 nil，用 <=0 当「没记过」
                    local orig = getldata(e, key)
                    if orig == nil or orig <= 0 then
                        setldata(e, key, r)
                        orig = r
                    end
                    if r < 100 then
                        ovwatkres(e, t, 100)
                        changed = true
                        dlog("看破抗性: 敌" .. tostring(eid) .. " " .. t .. " " .. tostring(r) .. " -> 100")
                    elseif r == 100 and orig == 100 then
                        ovwatkres(e, t, 120)
                        changed = true
                        dlog("看破抗性: 敌" .. tostring(eid) .. " " .. t .. " 100 -> 120")
                    end
                else
                    local orig = getldata(e, key)
                    if orig ~= nil and orig > 0 and r ~= orig then
                        ovwatkres(e, t, orig)
                        setldata(e, key, -1)
                        changed = true
                        dlog("看破抗性还原: 敌" .. tostring(eid) .. " " .. t .. " " .. tostring(r) .. " -> " .. tostring(orig))
                    end
                end
            end
        end
        -- 稳态就别每回合刷屏了，只有真改了/读到无效值才打
        if changed then
            dlog("看破抗性: 敌" .. tostring(eid) .. " 层=" .. tostring(stacks) .. "  " .. table.concat(peek, " "))
        end
    end
end

function sherry_detective_intuition()
    local enemies = selecttargets("Enemy99")
    if enemies == nil then return end
    local fastest = nil
    local fastest_speed = -1
    for _, enemy in ipairs(enemies) do
        local speed = getspeed(enemy)
        if speed > fastest_speed then
            fastest = enemy
            fastest_speed = speed
        end
    end
    for _, enemy in ipairs(enemies) do
        buff(enemy, REBUTTAL, 1, 0, 0)
        buff(enemy, INSIGHT, 1, 0, 0)
        buff(enemy, INSIGHT_EFFECT, 1, 0, 0)
    end
    apply_insight_resist()
end

function sherry_hanna_round_start()
    setdata(SELF, D_HANNA_COVER_USED, 0)
    local allies = selecttargets("Ally99")
    if allies == nil then return end
    for _, ally in ipairs(allies) do
        if getid(ally) == HANNA_ID then
            aggro(ally, 500, "this", 0)
            return
        end
    end
end

function sherry_hanna_battle_start()
    linkhannarevenge()
end

function sherry_support_noop() end

function sherry_support_battle_start()
    local allies = selecttargets("Ally99")
    if allies == nil then return end
    for _, ally in ipairs(allies) do
        buff(ally, "AttackDmgUp", 1, 0, 0)
        buff(ally, "ChargeForceField", 3, 0, 0)
    end
end

function sherry_fixed_10()
    fixed_damage(TARGET, 10)
end

function sherry_fixed_20()
    fixed_damage(TARGET, 20)
end

function sherry_fixed_30()
    fixed_damage(TARGET, 30)
end

------------------------------------------------------------------
-- 破裂：技能结束后按「本次消耗的破裂」结算
--   1) 每 2 点被消耗的破裂 → 1 层 [ParryingResultDown]（拼点威力降低）
--   2) 每 1 点被消耗的破裂 → 2 点追加固定伤害
-- 消耗量用 MSS 的 getbuff(..., "stackConsumed") 读取，自己存一个累计值做差。
------------------------------------------------------------------

function sherry_burst_aftermath()
    local now = getbuff(TARGET, "Burst", "stackConsumed") or 0
    local last = data(D_BURST_USED) or 0
    local used = now - last
    if used < 0 then used = now end
    setdata(SELF, D_BURST_USED, now)
    if used <= 0 then return end

    -- 拼点威力降低：每 2 点消耗 1 层，最多 3 层
    local pr = math.floor(used / 2)
    if pr > 3 then pr = 3 end
    if pr > 0 then buff(TARGET, "ParryingResultDown", pr, 0, 0) end

    -- 追加固定伤害：每 1 点消耗 2 点伤害，最多 30 点
    local dmg = used * 2
    if dmg > 30 then dmg = 30 end
    if dmg > 0 then bonusdmg(TARGET, dmg, -1, -1) end
end

------------------------------------------------------------------
-- 回合开始：按敌方「破裂强度+层数」给自己和友方上「伤害强化」
--   取「强度+层数」之和最高的敌人，每 2 点 → 自身 +1 层（上限 10）
--   友方（不含自己）获得自身获得量的 1/3（向上取整，上限 10）
-- MSS 没有“回合结束”时机，改在回合开始发放，效果等同（本回合带着它打）。
------------------------------------------------------------------

function sherry_burst_round_buff()
    local enemies = selecttargets("Enemy99")
    if enemies == nil then return end

    -- 取「强度+层数」之和的最高值：现值若被队友打空，就用 sherry_on_hit 记下的峰值
    local best = 0
    for _, e in ipairs(enemies) do
        local s = getbuff(e, "Burst", "stack") or 0
        local t = getbuff(e, "Burst", "turn") or 0
        if s + t > best then best = s + t end
    end

    local peak = data(D_BURST_PEAK) or 0
    if peak > best then best = peak end
    setdata(SELF, D_BURST_PEAK, 0)

    -- 除数：单人 ÷2.5，多人 ÷1（多人时破裂几乎留不住，1 点 1 层是底线）
    local ally_count = 0
    local allies_now = selecttargets("Ally99")
    if allies_now ~= nil then
        for _ in ipairs(allies_now) do ally_count = ally_count + 1 end
    end
    local divisor = 2.5
    if ally_count > 1 then divisor = 1 end

    local self_gain = math.floor(best / divisor)
    if self_gain > 10 then self_gain = 10 end
    if self_gain <= 0 then return end
    buff(SELF, "AttackDmgUp", self_gain, 0, 0)

    local ally_gain = math.floor((self_gain + 2) / 3)
    if ally_gain > 10 then ally_gain = 10 end
    if ally_gain <= 0 then return end

    local allies = selecttargets("Ally99ExceptSelf")
    if allies == nil then return end
    for _, a in ipairs(allies) do
        buff(a, "AttackDmgUp", ally_gain, 0, 0)
    end
end
