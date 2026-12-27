-- Run from the addon root with Lua 5.1. Toggle.lua's secure code (the
-- triggers, their double tap, its clock) in a small stand-in for the game:
-- frames and their attributes, snippets with the secure environment's
-- functions only, the combat lockdown, override bindings, the state driver
-- manager's passes (SecureStateDriver.lua). Not the game itself.
local function equal(actual, expected, message)
    assert(actual == expected, (message or "unexpected value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local BAR = { a = 6, b = 7, x = 5, y = 8, left = 1, up = 2, right = 3, down = 4 }
local PAD = { a = "PAD1", b = "PAD2", x = "PAD3", y = "PAD4", left = "PADDLEFT", up = "PADDUP", right = "PADDRIGHT", down = "PADDDOWN" }

-- features: the options; mods: the triggers' modifiers ({ PADLTRIGGER = "SHIFT" })
local function fixture(features, mods)
    local w = { combat = false, secure = 0, pad = {}, bindings = {}, cast = {}, clicked = {}, throttle = 0.2, timer = 0, now = 0 }
    local drivers = {}
    local Frame = {}
    -- (anything a look asks of a region: nothing)
    Frame.__index = function(_, k)
        return Frame[k] or (type(k) == "string" and k:find("^%u") and function() end) or nil
    end
    local function locked() return w.combat and w.secure == 0 end

    local ENV = { tonumber = tonumber, tostring = tostring, type = type, max = math.max, min = math.min, ceil = math.ceil,
        floor = math.floor, format = string.format, strsub = string.sub, select = select, ipairs = ipairs,
        GetGamePadState = function() return { buttons = w.pad } end }
    local function run(code, args, ...)
        assert(not code:find("function") and not code:find("[{}]"), "refused by the game's secure code")
        local names = args == "" and "..." or args .. ", ..."
        local chunk = assert(loadstring("return function(" .. names .. ") " .. code .. " end"))()
        setfenv(chunk, setmetatable({}, { __index = function(_, k)
            return ENV[k] or error("not in the secure environment: " .. tostring(k), 2)
        end, __newindex = function(_, k) error("global set: " .. tostring(k), 2) end }))
        w.secure = w.secure + 1
        local a, b, c = chunk(...)
        w.secure = w.secure - 1
        return a, b, c
    end

    function Frame:GetName() return self.name end
    function Frame:GetAttribute(k) return self.attributes[k] end
    function Frame:SetAttribute(k, v)
        assert(not locked(), "attribute set in combat: " .. k)
        self.attributes[k] = v
        if self == SecureStateDriverManager and k == "updatetime" and v then w.throttle = v end
        local code = self.attributes._onattributechanged
        if code and k:sub(1, 1) ~= "_" then run(code, "self, name, value", self, k, v) end
    end
    function Frame:GetFrameRef(k) return self.attributes["frameref-" .. k] end
    function Frame:RunAttribute(k, ...) return run(assert(self.attributes[k], k), "self", self, ...) end
    function Frame:IsProtected() return true end
    function Frame:IsShown() return self.shown end
    function Frame:Show() self.shown = true end
    function Frame:Hide() self.shown = false end
    function Frame:SetShown(v) self.shown = v and true or false end
    function Frame:IsVisible() return self.shown end
    function Frame:SetScript(k, f) self.scripts[k] = f end
    function Frame:SetTexture(t) self.texture = t end
    function Frame:GetEffectiveScale() return 1 end
    function Frame:GetFrameLevel() return self.level or 1 end
    function Frame:ClearBinding(key) w.bindings[key] = nil end
    function Frame:SetBindingClick(_, key, name) w.bindings[key] = name end
    function Frame:SetBinding(_, key, command) w.bindings[key] = "cmd:" .. command end
    local function new(name)
        local f = setmetatable({ name = name, attributes = {}, scripts = {}, shown = true }, Frame)
        if name then _G[name] = f end
        return f
    end
    function Frame:CreateTexture() return new() end
    Frame.CreateMaskTexture, Frame.CreateFontString, Frame.CreateAnimationGroup, Frame.CreateAnimation =
        Frame.CreateTexture, Frame.CreateTexture, Frame.CreateTexture, Frame.CreateTexture

    function InCombatLockdown() return w.combat end
    function GetTime() return w.now end
    function wipe(t) for k in pairs(t) do t[k] = nil end end
    UIParent = new("UIParent")
    SecureStateDriverManager = new("SecureStateDriverManager")
    function SecureHandlerSetFrameRef(f, k, ref) f:SetAttribute("frameref-" .. k, ref) end
    function SecureHandlerWrapScript(f, _, owner, code) f.wrap, f.owner = code, owner end
    function SecureHandlerExecute(f, code)
        assert(not locked(), "executed in combat")
        run(code, "self", f)
    end
    function RegisterAttributeDriver(f, k, v)
        assert(not locked(), "driver in combat")
        drivers[k] = { f, tonumber(v) }
        if f:GetAttribute(k) ~= tonumber(v) then f:SetAttribute(k, tonumber(v)) end
    end
    function UnregisterAttributeDriver(_, k) drivers[k] = nil end
    function ClearOverrideBindings() assert(not locked()) wipe(w.bindings) end
    function SetOverrideBindingClick(_, _, key, name) assert(not locked()) w.bindings[key] = name end

    -- The game's bar: 32 places a page, 4 of them its own
    GamepadActionBarBindingUtil = { GetGamepadStorageSlotIndexFromPageAndPageUnitSlotID = function(page, id)
        return 1000 + (page - 1) * 28 + id
    end }
    local bars, native = {}, {}
    for i, bar in ipairs({ "left", "right", "bottom" }) do
        bars[bar .. "Bar"] = new()
        for key, n in pairs(BAR) do
            local b = new("Game_" .. bar .. "_" .. key)
            b.id = 4 + (i - 1) * 8 + n
            function b:GetGamepadPageUnitSlotID() return self.id end
            native["bar:" .. bar .. ":" .. key] = b
        end
    end
    for key in pairs(BAR) do
        local b = new("Game_top_" .. key)
        b.collapsed = false
        native["bar:top:" .. key] = b
    end
    GamepadMainActionBarFrame = new()
    bars.topBar, bars.stanceBar = new(), new()
    bars.topBar.BackgroundFocus = false
    -- The game's active bar: chosen by the keys really down, whenever it
    -- looks (a slot changed, a page turned...), told by its frame level
    w.page = 1
    function w:look()
        local lt, rt = self.pad.PADLTRIGGER, self.pad.PADRTRIGGER
        self.active = lt and rt and "bottom" or lt and "left" or rt and "right" or "top"
        for name, bar in pairs(bars) do bar.level = name == self.active .. "Bar" and 5 or 4 end
        for key in pairs(BAR) do native["bar:top:" .. key].collapsed = self.active ~= "top" end
    end
    w:look()
    local turn = new()
    function turn:Click(button)
        assert(w.secure > 0 or not w.combat, "the page turned by insecure code in combat")
        w.page = (w.page - 1 + (button == "RightButton" and -1 or 1)) % 3 + 1
        w.turns = (w.turns or 0) + 1
        w:look()
    end
    GamepadMainActionBarFrame.PageUnit = { actionBars = bars, PageTracker = { ChangePageButton = turn } }

    local INPUTS = {}
    for key, pad in pairs(PAD) do INPUTS[#INPUTS + 1] = { id = key:upper(), key = pad, bar = key } end
    INPUTS[#INPUTS + 1] = { id = "R3", key = "PADRSTICK" }
    local BY_ID = {}
    for _, i in ipairs(INPUTS) do BY_ID[i.id] = i end
    local CK = { NewFrame = function(_, name) return new(name) end, Plain = function(v) return v end,
        db = { settings = { features = features, modules = { mapping = true } } },
        SetGlyph = function(_, tex, id) tex.glyph = id end, GlyphStyle = function() end,
        Range = { ActionOutOfRange = function() return false end, UsableColor = function() return 1, 1, 1 end },
        Paddles = { NativeButton = function(_, a) return native[a] end, LiveButton = function(_, a) return native[a] end,
            CompactBar = function() return w.compact end, SlotTexture = function(slot) return slot ~= w.empty and slot end, ApplyCooldown = function() end, SetIcon = function() end } }
    CK.Mapping = { INPUTS = INPUTS, BY_ID = BY_ID, LAYER_BAR = { [""] = "top", LT = "left", RT = "right", LTRT = "bottom" },
        taken = {}, relayBars = {}, routers = {},
        TriggerModifier = function(_, key) return mods[key] end,
        GameWindow = function() return false end, WheelOpen = function() return false end, CoreActive = function() return true end,
        Combo = function(_, input, layer) return layer .. "+" .. input.key end,
        BindingOf = function() end, IsRouter = function() return false end, GetReplaced = function() end,
        NativeBarButton = function(_, input, layer) return native["bar:" .. CK.Mapping.LAYER_BAR[layer] .. ":" .. input.bar] end,
        BarAction = function(_, input, layer) return "bar:" .. CK.Mapping.LAYER_BAR[layer] .. ":" .. input.bar end,
        BarRelay = function(id) return "relay of " .. id end,
        padIndex = function(b) return b end, ActionIcon = function(_, a) return a ~= w.none and a or nil end,
        ActionName = function(_, a) return "name of " .. a end }
    function CK.Paddles:NativeSlot(action)
        local bar, key, page = action:match("^bar:(%a+):(%a+):(%d+)$")
        return page and CK.Toggle:PagedSlot(bar, key, tonumber(page)) or nil
    end
    assert(loadfile("Toggle.lua"))("EasyController", CK)
    local T = CK.Toggle
    w.T, w.CK = T, CK

    local function pass()
        w.timer = w.throttle
        for k, d in pairs(drivers) do
            if d[1]:GetAttribute(k) ~= d[2] then
                w.secure = w.secure + 1
                d[1]:SetAttribute(k, d[2])
                w.secure = w.secure - 1
            end
        end
    end
    function w:wait(seconds)
        for _ = 1, math.floor(seconds * 100 + 0.5) do
            w.now, w.timer = w.now + 0.01, w.timer - 0.01
            if w.timer <= 1e-9 then pass() end
        end
    end
    function w:key(key, down)
        w.pad[key] = down or nil
        local name = w.bindings[key]
        local b = name and _G[name]
        if b then
            if b.scripts.PreClick then b.scripts.PreClick(b, "LeftButton", down) end
            local go = b.wrap and run(b.wrap, "self, button, down, owner", b, "LeftButton", down, b.owner)
            if type(go) == "string" then
                -- Another click of it: on the press or the release asked, a
                -- macro of "/click"s on buttons that click the game's
                assert(b:GetAttribute("useOnKeyDown") == (down and true or false), "never run")
                assert(b:GetAttribute("*type-" .. go) == "macro")
                w.secure = w.secure + 1
                for target, with in b:GetAttribute("*macrotext-" .. go):gmatch("/click (%S+) (%S+) true") do
                    assert(_G[target]:GetAttribute("type") == "click" and _G[target]:GetAttribute("useOnKeyDown"))
                    _G[target]:GetAttribute("clickbutton"):Click(with)
                end
                w.secure = w.secure - 1
            elseif go ~= false and down then
                w.cast[#w.cast + 1] = b:GetAttribute("type") == "action" and b:GetAttribute("action") or b:GetAttribute("clickbutton")
            end
        end
        -- A modifier changed: the manager's next pass now
        if mods[key] then w.timer = 0 end
        w:wait(0.01)
    end
    function w:tap(key, held) w:key(key, true) w:wait(held or 0.05) w:key(key, false) end
    function w:press(key) w:key(key, true) w:key(key, false) return w.cast[#w.cast] end
    function w:layer() return T:Layer() .. (T:Doubled() and "2" or "") end
    w.locked = locked
    T:Apply()
    return w
end

local LT, RT = "PADLTRIGGER", "PADRTRIGGER"
local SETUPS = { {}, { [LT] = "SHIFT", [RT] = "ALT" } }
-- Left bar, A: place 4 + 6 = 10; right bar: 18
local LEFT_A, RIGHT_A = 1000 + 28 + 10, 1000 + 28 + 18

for _, mods in ipairs(SETUPS) do
    for _, combat in ipairs({ false, true }) do
        local name = (mods[LT] and "modifiers" or "plain") .. (combat and ", combat" or "")

        -- Double tap only: held as the game does, twice for the other page
        local w = fixture({ doubleTap = true }, mods)
        w.combat = combat
        w:key(LT, true)
        equal(w:layer(), "LT", name)
        equal(w:press("PAD1"), "relay of bar:left:a", name)
        w:key(LT, false)
        equal(w:layer(), "", name .. " let go")
        equal(w.bindings.PAD1, nil, name .. " the game's key back")
        w:key(LT, true)
        equal(w:layer(), "LT", name .. ": used with a button is no tap")
        w:key(LT, false)
        w:wait(1)
        equal(w.throttle, 0.2, name .. ": the manager's pace back")

        for _, side in ipairs({ { LT, "LT2", LEFT_A }, { RT, "RT2", RIGHT_A } }) do
            w:tap(side[1])
            equal(w:layer(), "", name)
            w:wait(0.08)
            w:key(side[1], true)
            equal(w:layer(), side[2], name)
            equal(w:press("PAD1"), side[3], name)
            w:wait(1)
            equal(w:layer(), side[2], name .. ": as long as it is held")
            equal(w:press("PAD1"), side[3], name)
            w:key(side[1], false)
            equal(w:layer(), "", name)
            w:wait(1)
        end

        -- Too slow
        w:tap(LT)
        w:wait(0.55)
        w:key(LT, true)
        equal(w:layer(), "LT", name .. ": too slow")
        w:key(LT, false)
        w:wait(1)
        -- LT then RT: no double tap
        w:tap(LT)
        w:key(RT, true)
        equal(w:layer(), "RT", name)
        w:key(RT, false)
        w:wait(1)
        -- The other trigger during it: the bottom bar, then nothing left on
        w:tap(LT)
        w:key(LT, true)
        w:key(RT, true)
        equal(w:layer(), "LTRT", name)
        w:key(LT, false)
        w:key(RT, false)
        equal(w:layer(), "", name)
        w:wait(1)
        -- Held only: the bar of the triggers still held, either let go first
        for _, o in ipairs({ { LT, RT, "LT", "RT" }, { RT, LT, "RT", "LT" } }) do
            for _, use in ipairs({ false, true }) do
                w:key(o[1], true)
                w:key(o[2], true)
                equal(w:layer(), "LTRT", name)
                if use then equal(w:press("PAD1"), "relay of bar:bottom:a", name) end
                w:key(o[2], false)
                equal(w:layer(), o[3], name .. ": the second let go")
                equal(w:press("PAD1"), "relay of bar:" .. w.CK.Mapping.LAYER_BAR[o[3]] .. ":a", name)
                w:key(o[2], true)
                equal(w:layer(), "LTRT", name .. ": pressed again")
                w:key(o[1], false)
                equal(w:layer(), o[4], name .. ": the first let go")
                w:key(o[2], false)
                equal(w:layer(), "", name)
                w:wait(1)
            end
            -- From the double tap's page, and back to it
            w:tap(o[1])
            w:key(o[1], true)
            w:key(o[2], true)
            equal(w:layer(), "LTRT", name)
            w:key(o[2], false)
            equal(w:layer(), o[3] .. "2", name .. ": its page again")
            w:key(o[1], false)
            equal(w:layer(), "", name)
            w:wait(1)
        end
        -- A spell used with triggers held changes a slot: the game looks at
        -- the keys down and puts its own bar on. Let go, it is back too
        equal(w.turns, nil, name .. ": nothing asked of the game without it")
        for _, page in ipairs({ 1, 3 }) do
            w.page = page
            for _, o in ipairs({ { LT, RT, "left" }, { RT, LT, "right" } }) do
                w:key(o[1], true)
                w:key(o[2], true)
                w:press("PADDDOWN")
                w:look()
                equal(w.active, "bottom", name)
                w:key(o[2], false)
                equal(w.active, o[3], name .. ": the game's bar, one trigger let go")
                w:key(o[2], true)
                equal(w.active, "bottom", name .. ": the game's bar, pressed again")
                w:key(o[2], false)
                w:key(o[1], false)
                equal(w.active, "top", name .. ": the game's bar, both let go")
                equal(w:layer(), "", name)
                equal(w.page, page, name .. ": the game's page as it was")
                w:wait(1)
            end
        end
        -- A window of the game took the pad with them held: none left on
        w:key(LT, true)
        w:key(RT, true)
        w.secure = 1
        w.T.header:SetAttribute("ck-off", true)
        w.secure = 0
        w:key(RT, false)
        equal(w:layer(), "", name .. ": let go over a window")
        w:key(LT, false)
        w.secure = 1
        w.T.header:SetAttribute("ck-off", nil)
        w.secure = 0
        -- The first attack: the keys are all set again as the fight starts,
        -- the triggers held still are, whichever they are
        local function fight()
            w.combat = false
            w.T:Apply()
            w.combat = combat
        end
        for _, o in ipairs({ { LT, RT, "LT", "RT" }, { RT, LT, "RT", "LT" } }) do
            for _, double in ipairs({ "", "2" }) do
                if double ~= "" then w:tap(o[1]) end
                w:key(o[1], true)
                w:press("PAD1")
                fight()
                equal(w:layer(), o[3] .. double, name .. ": held as a fight starts")
                w:key(o[2], true)
                equal(w:layer(), "LTRT", name .. ": the other one then")
                fight()
                equal(w:layer(), "LTRT", name .. ": both held as a fight starts")
                w:key(o[2], false)
                equal(w:layer(), o[3] .. double, name)
                w:key(o[1], false)
                equal(w:layer(), "", name)
                w:wait(1)
            end
            -- Let go while something else had the keys: none left held
            w:key(o[1], true)
            w.pad[o[1]] = nil
            fight()
            equal(w:layer(), "", name .. ": let go meanwhile")
            w:key(o[1], true)
            w.pad[o[1]] = nil
            w:key(o[2], true)
            equal(w:layer(), o[4], name .. ": a release never told")
            w:key(o[2], false)
            equal(w:layer(), "", name)
            w:wait(1)
        end
        -- With a shoulder (the game's class actions): no tap
        w.pad.PADLSHOULDER = true
        w:tap(LT)
        w.pad.PADLSHOULDER = nil
        w:key(LT, true)
        equal(w:layer(), "LT", name .. ": shoulder")
        w:key(LT, false)
        w:wait(1)
        equal(w.throttle, 0.2, name)

        -- With the toggle: the page stays on, one press puts it off
        w = fixture({ doubleTap = true, triggerToggle = true, doubleTapPage = 3 }, mods)
        w.combat = combat
        w:tap(LT)
        equal(w:layer(), "LT", name .. " toggle")
        w:tap(LT)
        equal(w:layer(), "LT2", name .. " toggle")
        equal(w:press("PAD1"), LEFT_A + 28, name .. " page 3")
        w:wait(1)
        w:key(RT, true)
        equal(w:layer(), "RT", name .. " toggle, RT held")
        w:press("PAD1")
        w:key(RT, false)
        equal(w:layer(), "LT2", name .. " toggle, RT used")
        w:wait(1)
        w:tap(LT)
        equal(w:layer(), "", name .. " toggle off")
        w:wait(1)
        w:tap(LT)
        w:tap(LT)
        w.combat = false
        w.T:Release()
        equal(w:layer(), "", name .. " toggle, combat over")

        -- With the toggle, a fight starting with one held
        w = fixture({ triggerToggle = true }, mods)
        w:key(LT, true)
        w:press("PAD1")
        w.T:Apply()
        w.combat = combat
        equal(w:layer(), "LT", name .. " toggle, a fight starts")
        w:key(RT, true)
        equal(w:layer(), "LTRT", name .. " toggle, a fight starts")
        w:press("PAD1")
        w:key(RT, false)
        w:key(LT, false)
        equal(w:layer(), "", name .. " toggle, held then: nothing left on")

        -- The toggle alone, as before
        w = fixture({ triggerToggle = true }, mods)
        w.combat = combat
        w:tap(LT)
        equal(w:layer(), "LT", name .. " toggle alone")
        w:tap(LT)
        equal(w:layer(), "", name .. " toggle alone")
        w:tap(LT)
        w:tap(RT)
        equal(w:layer(), "LTRT", name .. " toggle alone")
        w:tap(RT)
        w:tap(LT)
        w:key(LT, true)
        w:key(RT, true)
        w:key(RT, false)
        equal(w:layer(), "LTRT", name .. " toggle alone: until both are let go")
        w:key(LT, false)
        equal(w:layer(), "LTRT", name .. " toggle alone: left on")
        equal(w.throttle, 0.2, name .. " toggle alone: no clock")
    end
end

-- How long it has, whenever the first press falls between two passes
for i, mods in ipairs(SETUPS) do
    for _, window in ipairs({ 200, 300, 500 }) do
        local low, high = math.huge, 0
        for phase = 0, 19 do
            local gap = 0.06
            while true do
                local w = fixture({ doubleTap = true, doubleTapWindow = window }, mods)
                w:wait(phase / 100)
                w:key(LT, true)
                w:wait(0.04)
                w:key(LT, false)
                w:wait(gap - 0.06)
                w:key(LT, true)
                if w:layer() ~= "LT2" then break end
                gap = gap + 0.01
            end
            low, high = math.min(low, gap), math.max(high, gap)
        end
        print(string.format("%s, %d ms: the second press counts up to %d-%d ms", i == 1 and "plain" or "modifiers", window, low * 1000 - 10, high * 1000 - 10))
        assert(low * 1000 >= window - 75 and high * 1000 <= window + 190, "window")
    end
end

-- What shows: the page's own icons, on both layouts
for _, compact in ipairs({ true, false }) do
    local w = fixture({ doubleTap = true }, SETUPS[1])
    w.compact = compact
    w.CK.db.settings.gameGlyphs = false
    local slots = w.T.view.slots
    w:key(RT, true)
    w.T:Draw()
    equal(slots.a.icon.texture, "bar:right:a")
    w:key(RT, false)
    w:key(RT, true)
    w.T:Draw()
    equal(slots.a.icon.texture, "bar:right:a:2")
    -- The game's own bar on meanwhile (its page 1): ours still over it
    w:look()
    for key in pairs(BAR) do _G["Game_top_" .. key].shown = not compact end
    slots.a:Hide()
    w.T:Draw()
    -- The mouse over it: that page's slot; emptied: nothing
    local shown
    GameTooltip = { SetOwner = function() shown = nil end, Show = function() end, Hide = function() shown = nil end,
        SetAction = function(_, slot) shown = slot end, SetSpellByID = function(_, id) shown = "spell " .. id end,
        SetText = function(_, text) shown = text end }
    slots.a.scripts.OnEnter(slots.a)
    equal(shown, RIGHT_A, "the tooltip of the page")
    w.empty, w.none = RIGHT_A, "bar:right:a:2"
    slots.a:UpdateTooltip()
    equal(shown, nil, "no tooltip of an empty slot")
    w.empty, w.none = nil, nil
    slots.a.action = "spell:12"
    slots.a:UpdateTooltip()
    equal(shown, "spell 12", "the tooltip of a spell put there")
    slots.a.scripts.OnLeave(slots.a)
    equal(shown, nil)
    equal(slots.a:IsShown(), true, "the page over the game's bar")
    equal(slots.a.icon.texture, "bar:right:a:2")
    w:key(RT, false)
    for key in pairs(BAR) do _G["Game_top_" .. key].shown = true end
    w.T:Draw()
    equal(slots.a:IsShown(), false)
end
print("test_toggle: ok")
