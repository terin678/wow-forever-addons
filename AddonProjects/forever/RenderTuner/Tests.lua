local addonName, ns = ...

-- The cases: headless with scripts/run-tests.ps1 -Flavor forever -Addon RenderTuner, and
-- in game with /tuner test. None asks the client anything or touches the saved tables.

local T = ns.Tests
local Probe = ns.Probe

local CVAR, COMMAND = 0, 1

--------------------------------------------------------------------------------
-- Probe
--------------------------------------------------------------------------------

T.Case("Probe.Rows: console variables only, sorted, with what could be read of each", function()
    local commands = {
        { command = "renderscale", help = "Render scale", category = 1, commandType = CVAR },
        { command = "gxRestart", help = "Restart graphics", category = 1, commandType = COMMAND },
        { command = "Gamma", help = "", category = 1, commandType = CVAR },
        { command = "agentUID", help = "The launcher's id", category = 5, commandType = CVAR },
        { command = "hidden", help = "Not for addons", category = 0, commandType = CVAR },
    }
    local known = {
        renderscale = { value = "0.67", default = "1" },
        Gamma = { value = "1", default = "1", locked = false, secure = false, readOnly = false },
        agentUID = { value = "wow", default = "", readOnly = true, secure = true, locked = true },
    }
    local rows = Probe.Rows(commands, function(name) return known[name] end)

    T.Eq(#rows, 4, "the command is left out")
    T.Eq(rows[1].name .. rows[2].name .. rows[3].name .. rows[4].name, "agentUIDGammahiddenrenderscale",
        "sorted without regard to case")

    T.Eq(rows[4].value, "0.67", "the value")
    T.Eq(rows[4].default, "1", "and the default")
    T.Eq(rows[4].help, "Render scale", "the help text")
    T.Eq(rows[4].category, 1, "the category")
    T.Eq(rows[4].locked, nil, "a flag that is not set is not stored")

    T.Eq(rows[2].help, nil, "empty help is not stored")
    T.Eq(rows[2].secure, nil, "nor a flag that is false")
    T.True(rows[1].readOnly and rows[1].secure and rows[1].locked, "set flags are kept")
    T.Eq(rows[3].unreadable, true, "a variable with no answer is marked")
    T.Eq(rows[3].value, nil, "and holds no value")

    T.Eq(#Probe.Rows(nil, nil), 0, "no list, no rows")
end)

T.Case("Probe.Rows: names that differ only in case keep a fixed order", function()
    local commands = {
        { command = "gamma", category = 1, commandType = CVAR },
        { command = "Gamma", category = 1, commandType = CVAR },
    }
    local rows = Probe.Rows(commands, nil)
    T.Eq(rows[1].name, "Gamma", "capital first")
    T.Eq(rows[2].name, "gamma", "then lower")
end)

T.Case("Probe.Summary: counts by category, what is closed to addons, what is missing", function()
    local lines = Probe.Summary({
        build = { version = "1.60.1", build = "70124", interface = 16001 },
        cvars = {
            { name = "a", category = 1, value = "1", default = "1" },
            { name = "b", category = 1, value = "2", default = "1" },
            { name = "c", category = 5, value = "x", default = "x", readOnly = true },
            { name = "d", category = 42, unreadable = true },
        },
        has = { ["C_CVar.SetCVar"] = "function", RestartGx = false },
        templates = { MinimalSliderTemplate = true, OffScreenFrame = "Unknown frame type" },
        values = { GetMinRenderScale = "0.33", GetMaxRenderScale = "2" },
    })
    local text = table.concat(lines, "\n")
    T.True(text:find("1.60.1 (70124), interface 16001", 1, true), "the build")
    T.True(text:find("4 console variables: 2 in Graphics, 2 an addon may not set, 1 off their default", 1, true),
        "the counts")
    T.True(text:find("42 1, Default 1, Graphics 2", 1, true), "a category with no name shows its number")
    T.True(text:find("1 of 2 functions present", 1, true), "what is there")
    T.True(text:find("missing:|r RestartGx", 1, true), "what is not")
    T.True(text:find("frames refused:|r OffScreenFrame", 1, true), "a frame the client would not build")
    T.True(text:find("render scale runs from 0.33 to 2", 1, true), "the render scale's range")
end)

T.Case("Probe.Summary: a list that could not be read says so", function()
    local lines = Probe.Summary({ listError = "not a function", has = {}, templates = {}, values = {} })
    T.True(table.concat(lines, "\n"):find("could not be read:|r not a function", 1, true), "the reason is shown")
end)

T.Case("Probe.CaptureLines: one line for each way tried, saying how far it got", function()
    local lines = Probe.CaptureLines({
        photo = { forbidden = "TakePhoto()" },
        report = { ready = true, seconds = 0.25 },
    })
    T.Eq(#lines, 2, "two ways tried")
    T.True(lines[1]:find("the photo way: the client refused the call to addons (TakePhoto())", 1, true), "refused")
    T.True(lines[2]:find("the report way: a picture came back in 0.25s", 1, true), "worked")

    T.True(Probe.CaptureLines({ report = { callError = "boom" } })[1]:find("the call failed: boom", 1, true), "failed")
    T.True(Probe.CaptureLines({ report = {} })[1]:find("no picture came back", 1, true), "silence")
    T.True(Probe.CaptureLines({ report = { ready = true, applyError = "nope" } })[1]
        :find("could not be put on a texture: nope", 1, true), "taken but not shown")
    T.Eq(#Probe.CaptureLines(nil), 0, "nothing tried, nothing said")
end)

-- A client that clamps: `floor` and `top` per variable, and a refusal of anything not a number.
local function Clamping(cvars, limits)
    local function get(name) return cvars[name] end
    local function set(name, value)
        if cvars[name] == nil then return false end
        local n, limit = tonumber(value), limits[name]
        if limit and not n then return false end
        if limit then n = math.max(limit[1], math.min(limit[2], n)) end
        cvars[name] = tostring(limit and n or value)
        if limits.onSet then limits.onSet(name, cvars) end
        return true
    end
    return get, set
end

T.Case("Probe.Ladder: what each value became, what was refused, and everything put back", function()
    local cvars = { SkyCloudLOD = "0", vrsWorldGeo = "1x1" }
    local get, set = Clamping(cvars, { SkyCloudLOD = { 0, 3 } })
    local found = Probe.Ladder({ SkyCloudLOD = { -1, 2, 8, "junk" }, vrsWorldGeo = { "2x2" }, missing = { 1 } }, get, set)
    local steps = found.SkyCloudLOD.steps
    T.Eq(steps[1].read, "0", "under the floor is clamped up")
    T.Eq(steps[2].read, "2", "inside the range is taken")
    T.Eq(steps[3].read, "3", "over the top is clamped down")
    T.True(steps[4].refused, "text is refused")
    T.Eq(found.vrsWorldGeo.steps[1].read, "2x2", "a text variable takes text")
    T.Eq(found.missing, nil, "a variable the client lacks is skipped")
    T.Eq(cvars.SkyCloudLOD, "0", "put back")
    T.Eq(cvars.vrsWorldGeo, "1x1", "put back")
    T.Eq(found.SkyCloudLOD.left, nil, "nothing left changed")

    local lines = table.concat(Probe.RangeLines({ ladder = found }), "\n")
    T.True(lines:find("SkyCloudLOD: -1>0, 2, 8>3, junk refused", 1, true), "one line per variable: " .. lines)
end)

T.Case("Probe.Levels: which variables a level moves, one past its top, and all put back", function()
    local cvars = { raidGraphicsLightMode = "1", RAIDgiQuality = "2", RAIDfarclip = "7000" }
    local limits = { raidGraphicsLightMode = { 0, 3 } }
    -- The level drives one variable: one more than itself.
    limits.onSet = function(name, all)
        if name == "raidGraphicsLightMode" then all.RAIDgiQuality = tostring(tonumber(all[name]) + 1) end
    end
    local get, set = Clamping(cvars, limits)
    local found = Probe.Levels({ { cvar = "raidGraphicsLightMode", max = 2 }, { cvar = "raidGraphicsGone", max = 1 } },
        { "RAIDfarclip", "RAIDgiQuality" }, get, set)
    local row = found.raidGraphicsLightMode
    T.Eq(table.concat(row.takes, " "), "0 1 2 3 3", "the level takes one more than the catalogue thought, and no more")
    T.Eq(table.concat(row.drives.RAIDgiQuality, " "), "1 2 3 4 4", "what it drives, at each step")
    T.Eq(row.drives.RAIDfarclip, nil, "what did not move is not listed")
    T.Eq(found.raidGraphicsGone, nil, "a level the client lacks is skipped")
    T.Eq(cvars.raidGraphicsLightMode, "1", "the level is put back")
    T.Eq(cvars.RAIDgiQuality, "2", "and so is what it moved")

    local lines = table.concat(Probe.RangeLines({ levels = found }), "\n")
    T.True(lines:find("raidGraphicsLightMode reads 0 1 2 3 3", 1, true), "the level's own line")
    T.True(lines:find("RAIDgiQuality: 1 2 3 4 4", 1, true), "and what it drives")
end)

--------------------------------------------------------------------------------
-- Catalog
--------------------------------------------------------------------------------

local Catalog = ns.Catalog
local Model = ns.Model

T.Case("Catalog: every knob is whole, and no variable is offered twice", function()
    local groups = {}
    for _, group in ipairs(Catalog.GROUPS) do groups[group.key] = true end
    local KINDS = { slider = true, toggle = true, choice = true }
    local FORMATS = { percent = true, percent100 = true, fps = true, nits = true, level = true }
    local RESTARTS = { gx = true, window = true, client = true }

    local seen = {}
    for _, knob in ipairs(Catalog.KNOBS) do
        local name = tostring(knob.cvar)
        T.True(type(knob.cvar) == "string" and knob.cvar ~= "", "a variable name")
        T.Eq(seen[name:lower()], nil, name .. " appears once")
        seen[name:lower()] = true
        T.True(type(knob.label) == "string" and knob.label ~= "", name .. " has a label")
        T.True(type(knob.help) == "string" and knob.help ~= "", name .. " has help")
        T.True(groups[knob.group], name .. " is in a group that exists")
        T.True(KINDS[knob.kind], name .. " has a kind")
        T.True(knob.format == nil or FORMATS[knob.format], name .. " has a known format")
        T.True(knob.restart == nil or RESTARTS[knob.restart], name .. " has a known restart")
        T.True(knob.experimental == nil or knob.experimental == true, name .. " is experimental or says nothing")
        T.True(knob.validated == nil or (knob.validated == true and knob.kind ~= "slider"),
            name .. " is validated only as a toggle or a choice")
        if knob.kind == "slider" then
            T.True(type(knob.min) == "number" and type(knob.max) == "number" and knob.min < knob.max,
                name .. " has a range")
            T.True(type(knob.step) == "number" and knob.step > 0, name .. " has a step")
        elseif knob.kind == "choice" then
            T.True(type(knob.choices) == "table" and #knob.choices >= 2, name .. " has choices")
            for _, choice in ipairs(knob.choices) do
                T.True(type(choice[1]) == "number" and type(choice[2]) == "string", name .. " choices are value, label")
            end
        end
    end
    T.True(#Catalog.KNOBS > 120, "the catalogue is there")

    local used = {}
    for _, knob in ipairs(Catalog.KNOBS) do used[knob.group] = true end
    for _, group in ipairs(Catalog.GROUPS) do
        T.True(used[group.key], group.key .. " has at least one knob")
        T.True(type(group.note) == "string" and group.note ~= "", group.key .. " says what it is for")
    end
end)

T.Case("Catalog: the quality levels come twice, for the world and for raids, each under a master", function()
    local world, raid, masters = 0, 0, {}
    for _, knob in ipairs(Catalog.KNOBS) do
        if knob.rank == 2 then
            if knob.raid then raid = raid + 1 else world = world + 1 end
            T.Eq(knob.format, "level", knob.cvar .. " reads as a level")
        elseif knob.rank == 1 then
            masters[#masters + 1] = knob.cvar .. (knob.raid and " raid" or "")
        end
    end
    T.Eq(world, raid, "as many raid levels as world levels")
    T.True(world >= 15, "all of them")
    T.Eq(table.concat(masters, ", "), "graphicsQuality, RAIDgraphicsQuality raid", "one master for each set")

    T.Eq(Catalog.LEVELS[1].level, 0, "the lowest quality preset is the game's level 1")
    T.Eq(Catalog.LEVELS[#Catalog.LEVELS].level, 9, "the highest is its level 10")
    for i = 2, #Catalog.LEVELS do
        T.True(Catalog.LEVELS[i].level >= Catalog.LEVELS[i - 1].level, "each as high as the last")
    end
    -- Extreme is Ultra and then some: the same level, with experimental extras.
    local extreme = Catalog.LEVELS[#Catalog.LEVELS]
    T.Eq(extreme.key, "extreme", "the top of the strip")
    T.Eq(extreme.level, Catalog.LEVELS[#Catalog.LEVELS - 1].level, "at Ultra's level")
    T.True(extreme.experimental == true, "marked experimental")
    T.Eq(extreme.also.HDROutput, 1, "HDR output")
    T.Eq(extreme.also.RenderFormat, 3, "a 32-bit float render format, not the 16-bit the client starts at")
end)

T.Case("Catalog: Extreme turns real knobs to the heavy end of their own range", function()
    local extreme = Catalog.LEVELS[#Catalog.LEVELS]
    local byCvar = {}
    for _, knob in ipairs(Catalog.KNOBS) do byCvar[knob.cvar] = knob end
    -- Where more is lighter: these run toward their minimum, or off, as they get heavier.
    local lighter = { lodObjectCullSize = true, lodObjectMinSize = true, reflectionDownscale = true,
        worldBaseMip = true, terrainMipLevel = true, componentTextureLevel = true, unitClutter = true,
        vrsValar = true, vrsValarAlwaysOn = true, vrsWorldGeo = true, vrsParticles = true, animFrameSkipLOD = true }
    local count = 0
    for cvar, value in pairs(extreme.also) do
        count = count + 1
        local knob = byCvar[cvar]
        T.True(knob ~= nil, cvar .. " is a knob of the catalogue")
        T.True(knob.group ~= "upscale" and not knob.raid, cvar .. " is neither the render scale's nor the raid set's")
        T.True(knob.rank == nil, cvar .. " is not one of the levels, which Extreme leaves to Ultra")
        if knob.kind == "slider" then
            T.Eq(value, lighter[cvar] and knob.min or knob.max, cvar .. " at its heavy end")
        elseif knob.kind == "toggle" then
            T.Eq(value, lighter[cvar] and 0 or 1, cvar .. " at its heavy end")
        else
            local top = knob.choices[1][1]
            for _, choice in ipairs(knob.choices) do
                if lighter[cvar] then top = math.min(top, choice[1]) else top = math.max(top, choice[1]) end
            end
            T.Eq(value, top, cvar .. " at its heavy end")
        end
    end
    T.True(count >= 40, "it reaches well beyond the two it began with")
end)

T.Case("Catalog: every pair of goggles sets real knobs, inside their own range", function()
    local keys = {}
    for _, mode in ipairs(Catalog.GOGGLES) do
        T.Eq(keys[mode.key], nil, mode.key .. " is offered once")
        keys[mode.key] = true
        T.Eq(type(mode.label) == "string" and type(mode.note) == "string" and type(mode.icon) == "string", true,
            mode.key .. " has a label, a note and an icon")
        T.Eq(next(mode.set or {}) ~= nil or next(mode.shift or {}) ~= nil or next(mode.cap or {}) ~= nil, true, mode.key .. " changes something")
        for cvar, value in pairs(mode.set or {}) do
            local knob = Model.Find(Catalog.KNOBS, cvar)
            T.Eq(knob ~= nil, true, cvar .. " is in the catalogue")
            if knob then T.Eq(Model.Clamp(knob, value), value, cvar .. " is given a value it can hold") end
        end
        for cvar, by in pairs(mode.shift or {}) do
            local knob = Model.Find(Catalog.KNOBS, cvar)
            T.Eq(knob ~= nil and knob.kind == "slider", true, cvar .. " is a slider in the catalogue")
            T.Eq((mode.set or {})[cvar], nil, cvar .. " is shifted or set, not both")
            T.Eq(by ~= 0, true, cvar .. " moves")
        end
        for cvar, most in pairs(mode.cap or {}) do
            local knob = Model.Find(Catalog.KNOBS, cvar)
            T.Eq(knob ~= nil and knob.kind == "slider", true, cvar .. " is a slider in the catalogue")
            if knob then T.Eq(Model.Clamp(knob, most), most, cvar .. " is capped at a value it can hold") end
            T.Eq((mode.set or {})[cvar] == nil and (mode.shift or {})[cvar] == nil, true, cvar .. " is capped only")
        end
    end
end)

T.Case("Model.GogglesOn and GogglesOff: note what was, put back only what is still the pair's", function()
    local knobs = {
        { cvar = "A", kind = "slider", min = 0, max = 100, step = 1 },
        { cvar = "S", kind = "slider", min = 0, max = 100, step = 1 },
    }
    local mode = { set = { A = 40, B = 0, Missing = 1 }, shift = { S = -10, Gone = 5 }, cap = { C = 1, D = 1 } }
    local target, before = Model.GogglesOn(mode, { A = 50, B = 1, S = 35, C = 3, D = 0 }, knobs)
    T.Eq(target.C, 1, "a cap brings a higher value down")
    T.Eq(before.C, 3, "and notes it")
    T.Eq(target.D, nil, "one already under the cap is not touched")
    T.Eq(before.D, nil, "so there is nothing of it to put back")
    T.Eq(target.A, 40, "what to set")
    T.Eq(before.A, 50, "and what it was")
    T.Eq(target.S, 25, "a shift moves from where the player had it")
    T.Eq(before.S, 35, "and notes that")
    T.Eq(target.Missing, nil, "a variable this client lacks is not set")
    T.Eq(before.Gone, nil, "or noted")
    T.Eq(Model.GogglesOn(mode, { S = 4 }, knobs).S, 0, "a shift stops at the end of the slider")

    local back = Model.GogglesOff(target, before, { A = 40, B = 2, S = 25 })
    T.Eq(back.A, 50, "a value still where the pair left it goes back")
    T.Eq(back.S, 35, "a shifted one too")
    T.Eq(back.B, nil, "one the player moved since is left alone")
    back = Model.GogglesOff(nil, before, { A = 40, B = 2 })
    T.Eq(back.B, 1, "a note with no record of what was set hands everything back")
end)

T.Case("Model.RingSpot: options spiral out of the icon and fan toward where it faces", function()
    local x, y, scale, alpha = Model.RingSpot(1, 1, 1, 0)
    T.Eq(math.floor(x + 0.5), 52, "one option at rest sits straight out the way the ring faces")
    T.Eq(math.floor(y + 0.5), 0, "and not to either side")
    T.Eq(scale, 1, "at full size")
    T.Eq(alpha, 1, "and solid")

    local x0, y0, scale0, alpha0 = Model.RingSpot(1, 1, 0, 0)
    T.Eq(math.floor(math.sqrt(x0 * x0 + y0 * y0) + 0.5), 6, "it starts at the icon")
    T.Eq(scale0, 0.5, "small")
    T.Eq(alpha0, 0, "and unseen")
    T.Eq(y0 > 0, true, "and round the side, so the way out is a curve")

    local ux = Model.RingSpot(1, 1, 1, math.pi / 2)
    T.Eq(math.floor(ux + 0.5), 0, "facing up, it goes up")

    local _, ya = Model.RingSpot(1, 3, 1, 0)
    local _, yb = Model.RingSpot(2, 3, 1, 0)
    local _, yc = Model.RingSpot(3, 3, 1, 0)
    T.Eq(math.floor(yb + 0.5), 0, "of three, the middle one is on the facing line")
    T.Eq(ya > 0 and yc < 0 and math.floor(ya + yc + 0.5) == 0, true, "with one either side, evenly")

    T.Eq(Model.RingProgress(1, 3, 0.25), Model.RingProgress(1, 1, 0.25), "the first option leaves at once")
    T.Eq(Model.RingProgress(3, 3, 0.25), 0, "the last waits its turn")
    T.Eq(Model.RingProgress(3, 3, 1), 1, "and all are out when the ring is open")
end)

T.Case("Catalog: every group is in a cluster, and the presets run from least to most", function()
    local clusters = {}
    for _, cluster in ipairs(Catalog.CLUSTERS) do clusters[cluster.key] = true end
    for _, group in ipairs(Catalog.GROUPS) do
        T.True(clusters[group.cluster], group.key .. " is in a cluster that exists")
    end
    T.True(Catalog.CLUSTERS[#Catalog.CLUSTERS].folded == true, "the last cluster is folded away")
    T.True(Catalog.CLUSTERS[1].folded ~= true, "the first is not")
end)

T.Case("Catalog: the presets run from potato up, and the model can read each", function()
    local limits = Model.Limits(0.33333334, 2)
    T.Eq(Catalog.PRESETS[#Catalog.PRESETS].key, "native", "native last")
    T.Eq(Catalog.PRESETS[#Catalog.PRESETS].scale, 1, "at full scale")
    for i = 2, #Catalog.PRESETS do
        T.True(Catalog.PRESETS[i].scale > Catalog.PRESETS[i - 1].scale, "each larger than the last")
    end
    for _, preset in ipairs(Catalog.PRESETS) do
        local target = Model.Preset(preset, limits, Catalog.FSR)
        T.Eq(Model.PresetOf(target.RenderScale, Catalog.PRESETS, limits), preset, preset.key .. " is recognised again")
    end
end)

--------------------------------------------------------------------------------
-- Model
--------------------------------------------------------------------------------

local SLIDER = { cvar = "S", label = "Slide", kind = "slider", min = 0.3334, max = 2, step = 0.01, format = "percent" }
local SHARP = { cvar = "R", label = "Sharp", kind = "slider", min = 0, max = 2, step = 0.1, reversed = true }
local TOGGLE = { cvar = "T", label = "Tog", kind = "toggle", restart = "gx" }
local CHOICE = { cvar = "C", label = "Pick", kind = "choice", choices = { { 0, "None" }, { 2, "Two" }, { 3, "Three" } } }
local LEVEL = { cvar = "L", label = "Level", kind = "slider", min = 0, max = 9, step = 1, rank = 2, format = "level" }
local MASTER = { cvar = "M", label = "Master", kind = "slider", min = 0, max = 9, step = 1, rank = 1,
    restart = "client" }

T.Case("Model: a variable that takes words is a number inside and a word at the client", function()
    local FORMAT = { cvar = "screenshotFormat", kind = "choice", text = { "jpeg", "png", "tga" },
        choices = { { 0, "JPEG" }, { 1, "PNG" }, { 2, "TGA" } } }
    T.Eq(Model.Norm(FORMAT, "jpeg"), 0, "the first word is 0")
    T.Eq(Model.Norm(FORMAT, "TGA"), 2, "whatever its case")
    T.Eq(Model.Norm(FORMAT, "bmp"), nil, "a word that is not offered is not a value")
    T.Eq(Model.Norm(FORMAT, 1), 1, "a number is already one")
    T.Eq(Model.Format(FORMAT, 1), "PNG", "read by its label")
    local plan = Model.Plan({ screenshotFormat = 1 }, { screenshotFormat = 0 }, { FORMAT })
    T.Eq(plan[1].value, "png", "and set as the word")
    for _, knob in ipairs(Catalog.KNOBS) do
        if knob.text then
            T.Eq(#knob.text, #knob.choices, knob.cvar .. " has a choice for each word")
            for i, choice in ipairs(knob.choices) do T.Eq(choice[1], i - 1, knob.cvar .. " counts its words from 0") end
        end
    end
end)

T.Case("Model.Norm: the client's text becomes a number", function()
    T.Near(Model.Norm(SLIDER, "0.670000"), 0.67, "a decimal")
    T.Eq(Model.Norm(CHOICE, "3,0"), 3, "the leading number of a pair")
    T.Eq(Model.Norm(SLIDER, ".45"), 0.45, "no leading zero")
    T.Eq(Model.Norm(SLIDER, "-1"), -1, "a negative")
    T.Eq(Model.Norm(SLIDER, 1.5), 1.5, "a number passes through")
    T.Eq(Model.Norm(TOGGLE, "1"), 1, "a toggle on")
    T.Eq(Model.Norm(TOGGLE, "0"), 0, "a toggle off")
    T.Eq(Model.Norm(TOGGLE, "2"), 1, "anything but zero is on")
    T.Eq(Model.Norm(SLIDER, "auto"), nil, "text with no number")
    T.Eq(Model.Norm(SLIDER, nil), nil, "no answer")
end)

T.Case("Model.Text: short text, whole numbers without a point", function()
    T.Eq(Model.Text(3), "3", "whole")
    T.Eq(Model.Text(1.0000001), "1", "whole within tolerance")
    T.Eq(Model.Text(0.67), "0.67", "trailing zeros dropped")
    T.Eq(Model.Text(0.3334), "0.3334", "four places kept")
    T.Eq(Model.Text(-1), "-1", "negative")
end)

T.Case("Model.Limits: the client's limits move inward to what can be written back", function()
    local limits = Model.Limits(0.33333334326744, 2)
    T.Eq(limits.min, 0.3334, "the floor rounds up")
    T.Eq(limits.max, 2, "a round ceiling stays")
    T.Eq(Model.Limits(0.5, 1.99999).max, 1.9999, "the ceiling rounds down")
    T.Eq(Model.Limits(0.5, 2).min, 0.5, "a round floor stays")
    T.Eq(Model.Limits(nil, nil).min, 0.3334, "no answer falls back")
end)

T.Case("Model.Clamp: sliders snap and stay in range, choices must be offered", function()
    T.Near(Model.Clamp(SLIDER, 0.674), 0.67, "snapped to the step")
    T.Eq(Model.Clamp(SLIDER, 0.1), 0.3334, "the floor is reachable though it is off the step")
    T.Eq(Model.Clamp(SLIDER, 5), 2, "the ceiling")
    T.Eq(Model.Clamp(TOGGLE, 7), 1, "a toggle is on or off")
    T.Eq(Model.Clamp(CHOICE, 2), 2, "an offered choice")
    local value, why = Model.Clamp(CHOICE, 1)
    T.Eq(value, nil, "a choice not offered is refused")
    T.True(why:find("0 (None), 2 (Two), 3 (Three)", 1, true), "and the reason lists what is")
    local none, reason = Model.Clamp(SLIDER, "fast")
    T.Eq(none, nil, "text is refused")
    T.Eq(reason, "that is not a number", "with a reason")
end)

T.Case("Model.Format: what the user reads", function()
    T.Eq(Model.Format(SLIDER, 0.67), "67%", "a share")
    T.Eq(Model.Format(SLIDER, 0.3334), "33%", "rounded")
    T.Eq(Model.Format(SHARP, 0.2), "1.8", "a reversed slider reads from the other end")
    T.Near(Model.FromShown(SHARP, 1.8), 0.2, "and is set from the other end")
    T.Eq(Model.Format(TOGGLE, 1), "on", "a toggle")
    T.Eq(Model.Format(TOGGLE, 0), "off", "off")
    T.Eq(Model.Format(CHOICE, 2), "Two", "a choice by its label")
    T.Eq(Model.Format(CHOICE, 7), "7", "a value with no label shows itself")
    T.Eq(Model.Format({ kind = "slider", min = 8, max = 200, format = "fps" }, 120), "120 fps", "frames")
    T.Eq(Model.Format({ kind = "slider", min = 80, max = 1000, format = "nits" }, 203), "203 nits", "nits")
    T.Eq(Model.Format({ kind = "slider", min = 10, max = 100, format = "percent100" }, 80), "80%", "a whole percent")
    T.Eq(Model.Format(SLIDER, nil), "?", "no value")
end)

T.Case("Model.Shown, FromShown, ShownRange: the numbers a player reads", function()
    T.Near(Model.Shown(SHARP, 0.2), 1.8, "a reversed slider reads from the other end")
    T.Near(Model.FromShown(SHARP, 1.8), 0.2, "and back")
    T.Eq(Model.Shown(LEVEL, 9), 10, "a quality level counts from 1")
    T.Eq(Model.FromShown(LEVEL, 10), 9, "and back to the variable's count from 0")
    T.Eq(Model.Shown(SLIDER, 0.67), 0.67, "a plain slider is itself")
    local low, high = Model.ShownRange(LEVEL)
    T.Eq(low .. " to " .. high, "1 to 10", "a level's range as shown")
    low, high = Model.ShownRange(SHARP)
    T.Eq(low .. " to " .. high, "0 to 2", "a reversed range keeps its ends in order")
    T.Eq(Model.Format(LEVEL, 0), "1", "a level is written as the game writes it")
    T.Eq(Model.RangeText(LEVEL), "1 to 10", "in its range too")
    T.Eq(Model.RangeText(SHARP), "0 to 2", "a reversed range reads low to high")
    T.Eq(Model.RangeText(CHOICE), "None, Two, Three", "a choice lists its names")
    T.Eq(Model.RangeText(TOGGLE), "on or off", "a toggle")
end)

T.Case("Model.Matches, View: which knobs are in view", function()
    local a = { cvar = "shadowMode", label = "Shadow mode", group = "shadow", kind = "slider", help = "The technique." }
    local b = { cvar = "SSAO", label = "Ambient occlusion", group = "light", kind = "choice",
        help = "Contact shadows in corners." }
    local c = { cvar = "Gamma", label = "Gamma", group = "colour", kind = "slider", help = "Gamma correction." }
    local knobs = { a, b, c }
    local groups = { { key = "shadow", label = "Shadows" }, { key = "light", label = "Lighting and fog" },
        { key = "colour", label = "Colour" } }

    T.True(Model.Matches(a, "SHADOW", "Shadows"), "by name, whatever the case")
    T.True(Model.Matches(b, "ssao", nil), "by console variable")
    T.True(Model.Matches(b, "contact", nil), "by its help")
    T.True(Model.Matches(c, "colour", "Colour"), "by its group")
    T.True(Model.Matches(b, "ambient corner", nil), "every word must be there, in any order")
    T.Eq(Model.Matches(b, "ambient potato", nil), false, "one missing word is no match")
    T.True(Model.Matches(a, "", nil), "nothing typed matches everything")

    local live, saved = { shadowMode = 2, SSAO = 0, Gamma = 1 }, { shadowMode = 4, SSAO = 0, Gamma = 1 }
    local function Names(list)
        local out = {}
        for i, knob in ipairs(list) do out[i] = knob.cvar end
        return table.concat(out, " ")
    end
    T.Eq(Names(Model.View(knobs, { group = "light" }, live, saved, groups)), "SSAO", "a group")
    T.Eq(Names(Model.View(knobs, { changed = true }, live, saved, groups)), "shadowMode", "what differs from saved")
    T.Eq(Names(Model.View(knobs, { search = "shadow" }, live, saved, groups)), "shadowMode SSAO",
        "a search crosses groups, in catalogue order")
    T.Eq(Names(Model.View(knobs, { search = "shadow", group = "colour" }, live, saved, groups)), "shadowMode SSAO",
        "and beats the group picked")
    T.Eq(Names(Model.View(knobs, { search = "  ", group = "colour" }, live, saved, groups)), "Gamma",
        "a blank search is no search")
    T.Eq(#Model.View(knobs, { search = "zzz" }, live, saved, groups), 0, "nothing found")

    T.Eq(Model.LevelOf(4, Catalog.LEVELS).key, "good", "a quality preset by its level")
    T.Eq(Model.LevelOf(5, Catalog.LEVELS), nil, "a level in between is no preset")
    T.Eq(Model.LevelOf(nil, Catalog.LEVELS), nil, "nor is no level")
end)

T.Case("Model.Median, CheckDue, Advise: when the check runs, and what a frame rate says", function()
    T.Eq(Model.Median({}), nil, "no readings, no median")
    T.Eq(Model.Median({ 50, 10, 30 }), 30, "the middle of an odd list")
    T.Eq(Model.Median({ 10, 20, 30, 40 }), 25, "between the two middle ones of an even list")

    local due, kept = Model.CheckDue({}, false)
    T.True(due and not kept, "the first time, anywhere")
    due, kept = Model.CheckDue({ checked = true }, false)
    T.True(not due and not kept, "later, away from the defaults, never")
    due, kept = Model.CheckDue({ checked = true }, true)
    T.True(due and kept, "arriving at the defaults")
    due, kept = Model.CheckDue({ checked = true, checkedAtDefaults = true }, true)
    T.True(not due and kept, "but not on every login there")
    due, kept = Model.CheckDue({ checked = true, checkedAtDefaults = true }, false)
    T.True(not due and not kept, "and leaving them lets it run on the next arrival")
    due = Model.CheckDue({ check = "off" }, true)
    T.True(not due, "never, when the player said so")

    local behind = { useMaxFPSBk = 1, maxFPSBk = 30 }
    T.True(Model.BackgroundCapped(33, behind), "a reading just over the background limit was not measured")
    T.True(not Model.BackgroundCapped(45, behind), "a clear reading above it was")
    T.True(not Model.BackgroundCapped(30, { useMaxFPSBk = 0, maxFPSBk = 30 }), "and with the limit off, anything is")
    T.True(not Model.BackgroundCapped(30, nil), "or with no settings to ask")

    local presets, levels = Catalog.PRESETS, Catalog.LEVELS
    local limits = { min = 0.3334, max = 2 }
    local good, ultra = Model.FindPreset(levels, "good"), Model.FindPreset(levels, "ultra")
    local advice = Model.Advise(25, 1, good, presets, levels, limits)
    T.Eq(advice.kind, "low", "a low frame rate")
    T.Eq(advice.axis .. ":" .. advice.preset.key, "scale:crisp", "from native, one upscaling step down")
    advice = Model.Advise(25, 0.58, good, presets, levels, limits)
    T.Eq(advice.preset.key, "performance", "from Balanced, the next below")
    advice = Model.Advise(25, 0.3334, good, presets, levels, limits)
    T.Eq(advice.axis .. ":" .. advice.preset.key, "level:fair", "at the lowest upscale, one quality step down")
    advice = Model.Advise(25, 0.3334, Model.FindPreset(levels, "low"), presets, levels, limits)
    T.Eq(advice.preset, nil, "nowhere left to go")
    advice = Model.Advise(60, 1, good, presets, levels, limits)
    T.Eq(advice.kind, "fine", "a comfortable one")
    advice = Model.Advise(140, 0.5, good, presets, levels, limits)
    T.Eq(advice.axis .. ":" .. advice.preset.key, "scale:balanced", "room: one step toward native")
    advice = Model.Advise(140, 1, good, presets, levels, limits)
    T.Eq(advice.axis .. ":" .. advice.preset.key, "level:high", "at native, one quality step up")
    advice = Model.Advise(140, 1, ultra, presets, levels, limits)
    T.Eq(advice.preset, nil, "never up to Extreme, which is asked for")
    T.Eq(Model.Advise(140, 1, nil, presets, levels, limits).preset, nil, "nor from a level in between")
    advice = Model.Advise(144, 1, good, presets, levels, limits, true)
    T.True(advice.kind == "held" and advice.preset == nil, "with vertical sync on, a good rate says nothing about room")
    T.Eq(Model.Advise(25, 1, good, presets, levels, limits, true).kind, "low", "but a low one still does")
    T.True(select(2, Model.AdviseText(advice, limits)):find("Vertical sync", 1, true), "and the window says why")

    local head, body, button = Model.AdviseText(Model.Advise(25, 1, good, presets, levels, limits), limits)
    T.True(head:find("25 fps", 1, true) and body:find("Crisp 67%", 1, true) and button == "Use Crisp 67%", "the words")
    T.Eq(select(3, Model.AdviseText(Model.Advise(60, 1, good, presets, levels, limits), limits)), nil, "fine has no button")

    T.Eq(Model.AutoLine(Model.Advise(25, 1, good, presets, levels, limits), "Native", limits),
        "Auto-set: Upscaling Crisp 67%, was Native", "Auto-set names the axis, the step and what it replaced")
    T.Eq(Model.AutoLine(Model.Advise(140, 1, good, presets, levels, limits), "Good", limits),
        "Auto-set: Quality High, was Good", "a quality step says Quality")
    T.Eq(Model.AutoLine(Model.Advise(140, 1, good, presets, levels, limits), nil, limits),
        "Auto-set: Quality High", "with nothing named to go back to, it leaves that out")
    T.Eq(Model.AutoLine(Model.Advise(60, 1, good, presets, levels, limits), "Good", limits), nil, "no step, no line")
end)

T.Case("Model.Recommended, Hint, ExtremeNote: the client's pick, and a word before Extreme", function()
    local levels = Catalog.LEVELS
    local rec, exact = Model.Recommended(6, levels)
    T.Eq(rec.key, "high", "the client's own level 7 of 10 is High")
    T.True(exact, "exactly")
    rec, exact = Model.Recommended(5, levels)
    T.Eq(rec.key, "good", "a level between presets takes the one below")
    T.True(not exact, "and is the closest")
    T.Eq(Model.Recommended(9, levels).key, "ultra", "never Extreme, which has extras")
    T.Eq(Model.Recommended(nil, levels), nil, "no level, no recommendation")

    local high, ultra = Model.FindPreset(levels, "high"), Model.FindPreset(levels, "ultra")
    T.Eq(Model.Hint("base", high, true, high, 6), "base", "no hint at the recommended preset")
    T.Eq(Model.Hint("base", nil, nil, ultra, nil), "base", "nor without a recommendation")
    local hint = Model.Hint("base", high, true, ultra, 6)
    T.True(hint:find("level 7 of 10", 1, true) and hint:find("High (the bar under it) uses it", 1, true), "it names the level and the button")
    T.True(Model.Hint("base", rec, false, ultra, 5):find("Good (the bar under it) is the closest", 1, true), "or the closest")
    T.True(hint:sub(-4) == "base", "and ends with the usual hint")

    T.Eq(Model.ExtremeNote(90, 40), nil, "a healthy frame rate gets no note")
    T.Eq(Model.ExtremeNote(0, 40), nil, "no reading, no note")
    T.True(Model.ExtremeNote(31.4, 40):find("31 fps", 1, true), "a low one is said")
end)

T.Case("Model.LevelOf, AlsoHeld: Extreme is Ultra with its extras held, and only then", function()
    local extreme = Catalog.LEVELS[#Catalog.LEVELS]
    local function Held() local t = {} for k, v in pairs(extreme.also) do t[k] = v end return t end
    local held = Held()
    T.Eq(Model.LevelOf(9, Catalog.LEVELS).key, "ultra", "without the settings to ask, Ultra")
    T.Eq(Model.LevelOf(9, Catalog.LEVELS, {}).key, "ultra", "and with none of the extras to be seen")
    T.Eq(Model.LevelOf(9, Catalog.LEVELS, held), extreme, "level 10 with the extras on is Extreme")
    local off = Held()
    off.farclip = 7000
    T.Eq(Model.LevelOf(9, Catalog.LEVELS, off).key, "ultra", "one extra off, Ultra")
    T.Eq(Model.LevelOf(6, Catalog.LEVELS, held).key, "high", "the extras alone make no level Extreme")
    T.True(Model.AlsoHeld(extreme, held), "held")
    T.Eq(Model.AlsoHeld(extreme, { HDROutput = 1 }), true, "a setting this client lacks is not held against it")
    T.Eq(Model.AlsoHeld(extreme, {}), false, "none to see is nothing held")
    T.Eq(Model.AlsoHeld(Catalog.LEVELS[1], held), false, "a preset with no extras holds none")

    -- A machine that cannot do ray traced shadows is not held to them.
    local noRt = function(cvar) return cvar == "shadowRt" and "needs ray tracing" or nil end
    local without = Held()
    without.shadowRt = 0
    T.Eq(Model.AlsoHeld(extreme, without), false, "off, where the card could have them: not Extreme")
    T.Eq(Model.AlsoHeld(extreme, without, noRt), true, "off, where it cannot: as far as it goes")
    T.Eq(Model.LevelOf(9, Catalog.LEVELS, without, noRt), extreme, "and Extreme lights")

    local wanted, left = Model.AlsoWanted(extreme, noRt)
    T.Eq(wanted.shadowRt, nil, "the refused one is not asked for")
    T.Eq(wanted.farclip, 10000, "the rest are")
    T.Eq(table.concat(left, ","), "shadowRt", "and it is named")
    T.Eq(next(select(2, Model.AlsoWanted(extreme))), nil, "with nothing refused, nothing is left out")
end)

T.Case("Model.PresetLabel, ParseTyped: the words on a button and the number a player types", function()
    local limits = Model.Limits(0.33333334, 2)
    T.Eq(Model.PresetLabel(Catalog.PRESETS[#Catalog.PRESETS], limits), "Native 100%", "name and share")
    T.Eq(Model.PresetLabel(Catalog.PRESETS[1], limits), "Potato 33%", "clamped and rounded")
    T.Eq(Model.PresetLabel(Catalog.PRESETS[1], Model.Limits(0.5, 2)), "Potato 50%", "to what the client allows")

    T.Near(Model.ParseTyped(SLIDER, "67"), 0.67, "a percentage as it reads")
    T.Near(Model.ParseTyped(SLIDER, " 67% "), 0.67, "with its sign and spaces")
    T.Near(Model.ParseTyped(SLIDER, "0.8"), 0.8, "a fraction as it is")
    T.Near(Model.ParseTyped(SHARP, "1.5"), 0.5, "a reversed knob, from the other end")
    T.Eq(Model.ParseTyped(SLIDER, "fast"), nil, "words are no number")
    T.Eq(Model.ParseTyped(SLIDER, ""), nil, "nor is nothing")
end)

T.Case("Model.Snapshot, Fill, Diff: sets of values", function()
    local knobs = { SLIDER, TOGGLE, CHOICE }
    local client = { S = "0.670000", T = "1", C = "3,0" }
    local live = Model.Snapshot(knobs, function(cvar) return client[cvar] end)
    T.Near(live.S, 0.67, "the slider")
    T.Eq(live.T, 1, "the toggle")
    T.Eq(live.C, 3, "the choice")

    local saved = { S = 1 }
    T.Eq(Model.Fill(saved, live), 2, "two knobs the saved set had not seen")
    T.Eq(saved.S, 1, "what it had is kept")
    T.Eq(saved.C, 3, "what it lacked is taken")

    local changes = Model.Diff(saved, live, knobs)
    T.Eq(#changes, 1, "one differs")
    T.Eq(changes[1].knob, SLIDER, "the slider")
    T.Eq(changes[1].from, 1, "from saved")
    T.Near(changes[1].to, 0.67, "to live")
    T.Eq(#Model.Diff({ S = 0.67000001 }, { S = 0.67 }, knobs), 0, "a rounding difference is no change")
    T.Eq(#Model.Diff({}, live, knobs), 0, "a knob only one side knows is no change")
end)

T.Case("Model.Plan: only what differs, quality levels before the variables beneath them", function()
    local knobs = { SLIDER, TOGGLE, LEVEL, CHOICE, MASTER }
    local live = { S = 1, T = 0, L = 3, C = 0, M = 5 }
    local plan = Model.Plan({ S = 0.67, T = 0, L = 5, C = 3, M = 9 }, live, knobs)
    local order = {}
    for i, step in ipairs(plan) do order[i] = step.cvar .. "=" .. step.value end
    T.Eq(table.concat(order, " "), "M=9 L=5 S=0.67 C=3", "master, then levels, then the rest in catalogue order")

    T.Eq(#Model.Plan({ S = 1 }, live, knobs), 0, "nothing to do when it is already so")
    T.Eq(#Model.Plan({ X = 1 }, live, knobs), 0, "a variable not in the catalogue is ignored")
    T.Eq(#Model.Plan({ S = 0.5 }, {}, knobs), 0, "a variable the client did not answer for is left alone")

    T.Eq(Model.Restart(plan), "client", "the heaviest restart among the changes")
    T.Eq(Model.Restart(Model.Plan({ T = 1 }, live, knobs)), "gx", "a graphics restart")
    T.Eq(Model.Restart(Model.Plan({ S = 0.5 }, live, knobs)), nil, "none")
end)

T.Case("Model.Find, Group, FindPreset: what the user typed", function()
    local knobs = { SLIDER, TOGGLE }
    T.Eq(Model.Find(knobs, " s "), SLIDER, "a variable, whatever the case")
    T.Eq(Model.Find(knobs, "nope"), nil, "not in the catalogue")
    T.Eq(Model.Find(knobs, ""), nil, "nothing typed")

    T.Eq(Model.Group(Catalog.GROUPS, "aa").key, "aa", "a group by key")
    T.Eq(Model.Group(Catalog.GROUPS, "Anti").key, "aa", "by the start of its label")
    T.Eq(Model.Group({ { key = "shadow", label = "Shadows" }, { key = "sharp", label = "Sharpening" } }, "sha"), nil,
        "an ambiguous start finds nothing")

    T.Eq(Model.FindPreset(Catalog.PRESETS, "perf").key, "performance", "a preset by the start of its key")
    T.Eq(Model.FindPreset(Catalog.PRESETS, "POTATO").key, "potato", "whatever the case")
    T.Eq(Model.FindPreset(Catalog.PRESETS, "dlss"), nil, "there is no such thing")
end)

T.Case("Model.Preset: upscaling presets set FSR, native leaves the filter alone", function()
    local limits = Model.Limits(0.33333334, 2)
    local quality = Model.Preset({ key = "quality", scale = 0.67 }, limits, 3)
    T.Eq(quality.RenderScale, 0.67, "the scale")
    T.Eq(quality.ResampleQuality, 3, "with the FSR filter")

    local native = Model.Preset({ key = "native", scale = 1 }, limits, 3)
    T.Eq(native.RenderScale, 1, "full scale")
    T.Eq(native.ResampleQuality, nil, "and the filter untouched")

    T.Eq(Model.Preset({ key = "potato", scale = 0.3334 }, Model.Limits(0.5, 2), 3).RenderScale, 0.5,
        "a preset under the client's floor sits on the floor")
    T.Eq(Model.PresetOf(0.8, Catalog.PRESETS, limits), nil, "a scale set by hand is no preset")
    T.Eq(Model.PresetOf(nil, Catalog.PRESETS, limits), nil, "nor is no scale")
end)

T.Case("Model.Label, WARNING: an experimental knob says so wherever it is named", function()
    local risky = { cvar = "X", label = "Ray traced shadows", kind = "toggle", experimental = true }
    T.Eq(Model.Label(risky), "Ray traced shadows |cffff8040experimental|r", "the mark follows the name")
    T.Eq(Model.Label(risky, "|cff112233"), "Ray traced shadows |cff112233experimental|r", "in the theme's warning colour when given")
    T.Eq(Model.Label(TOGGLE), "Tog", "a plain knob is only its name")
    T.True(Model.Line(risky, 1, 1):find("experimental", 1, true), "in a listing too")
    T.True(Model.WARNING.body:find("experimental", 1, true), "the warning names the mark")
    T.True(Model.WARNING.body:find("WTF\\Config.wtf", 1, true), "and the way back when the game will not start")

    local marked = 0
    for _, knob in ipairs(Catalog.KNOBS) do
        if knob.experimental then marked = marked + 1 end
    end
    T.True(marked >= 1, "the catalogue marks at least the client's own beta feature")
end)

T.Case("Model.Locked: a knob is locked when the client refuses every value but the live one", function()
    local function Refuse(values)
        return function(_, value) return values[value] end
    end
    T.Eq(Model.Locked(CHOICE, 0, Refuse({ [2] = "needs ray tracing", [3] = "needs more" })), "needs ray tracing",
        "every other choice refused: locked, with the first reason")
    T.Eq(Model.Locked(CHOICE, 0, Refuse({ [3] = "needs more" })), nil, "one other choice allowed: not locked")
    T.Eq(Model.Locked(CHOICE, 2, Refuse({ [2] = "odd" })), nil, "a refusal of the live value locks nothing")
    T.Eq(Model.Locked(TOGGLE, 0, Refuse({ [1] = "no" })), "no", "a toggle that cannot be turned on")
    T.Eq(Model.Locked(TOGGLE, 1, Refuse({ [1] = "no" })), nil, "it can still be turned off")
    T.Eq(Model.Locked(SLIDER, 1, Refuse({ [0] = "no", [1] = "no" })), nil, "a slider is never asked about")
end)

T.Case("Model.AsksFirst: turning an experimental knob on is confirmed, turning it off is not", function()
    local risky = { cvar = "X", label = "Risky", kind = "toggle", experimental = true }
    T.Eq(Model.AsksFirst(risky, 1), true, "on")
    T.Eq(Model.AsksFirst(risky, 0), false, "off")
    T.Eq(Model.AsksFirst(risky, nil), false, "no value")
    T.Eq(Model.AsksFirst(TOGGLE, 1), false, "a plain knob never asks")
end)

T.Case("Model.Line, Status: lines of text", function()
    T.True(Model.Line(SLIDER, 0.67, 0.67):find("Slide |cff888888S|r: 67%", 1, true), "label, variable, value")
    T.Eq(Model.Line(SLIDER, 0.67, 0.67):find("kept", 1, true), nil, "nothing more when it is as kept")
    T.True(Model.Line(SLIDER, 0.67, 1):find("kept: 100%", 1, true), "the kept value when it differs")

    T.Eq(Model.Status("67%", { label = "Crisp" }, 0), "render scale 67% (Crisp), everything as kept.", "settled")
    T.Eq(Model.Status("80%", nil, 1), "render scale 80%, 1 setting differs from the kept set.", "one change")
    T.Eq(Model.Status("80%", nil, 3), "render scale 80%, 3 settings differ from the kept set.", "several")
    T.Eq(Model.Brief("67%", { label = "Crisp" }, 0), "Upscaling 67% Crisp", "short, for a title bar, and about the Upscaling row")
    T.Eq(Model.Brief("80%", nil, 2), "Upscaling 80%, 2 changed", "with what has changed")
    T.Eq(Model.Brief("80%", nil, 2, "Snow goggles"), "Upscaling 80%, 2 changed, Snow goggles on", "and the goggles that explain it")
    T.Eq(Model.Status("80%", nil, 0, "Snow goggles"), "render scale 80%, everything as kept. Snow goggles are on.",
        "the longer line says so too")
    T.True(Model.RestartHint("gx"):find("/tuner restart", 1, true), "a restart hint names the command")
    T.Eq(Model.RestartHint(nil), nil, "no need, no hint")
end)

--------------------------------------------------------------------------------
-- Core
--------------------------------------------------------------------------------

T.Case("OlderLibs and LoadLines: a Keel older than needed is said at login, and only then", function()
    local have = { A = 5, B = 1 }
    local older = Model.OlderLibs({ A = 5, B = 2, C = 1 }, function(name) return have[name] end)
    T.Eq(table.concat(older, " "), "B C", "the older and the missing, sorted; one that is new enough is not named")
    T.Eq(#Model.OlderLibs({ A = 4 }, function(name) return have[name] end), 0, "a newer library is fine")

    local lines = ns.LoadLines("0.1.0", "status.", older)
    T.Eq(#lines, 2, "one more line")
    T.Eq(lines[2]:find("Keel is older than this RenderTuner needs (B, C)", 1, true) ~= nil, true, "naming them")
    T.Eq(#ns.LoadLines("0.1.0", "status.", {}), 1, "nothing older, nothing said")
end)

T.Case("LoadLines: the version and where things stand", function()
    T.Eq(ns.LoadLines("0.1.0", "render scale 67% (Crisp), everything as kept.")[1],
        "v0.1.0 loaded: render scale 67% (Crisp), everything as kept. /tuner opens the panel.", "one line")
end)

--------------------------------------------------------------------------------
-- The commands and the panel against a made-up client
--------------------------------------------------------------------------------

-- In game these would change the player's real settings, so they run only under the
-- harness. The client here is a table of console variables that answers the four calls
-- Apply.lua makes.
if KEEL_HEADLESS then
    local function WithClient(body)
        local cvars, sets = {}, {}
        for _, knob in ipairs(Catalog.KNOBS) do cvars[knob.cvar] = knob.text and knob.text[2] or "1" end
        cvars.RenderScale, cvars.ResampleQuality, cvars.ResampleSharpness = "1", "2", "0.2"
        cvars.MSAAQuality = "3,0"

        local real = { C_CVar = C_CVar, min = GetMinRenderScale, max = GetMaxRenderScale, db = ns.db, cdb = ns.cdb,
            supported = IsGraphicsCVarValueSupported, reason = VRN_NEEDS_RT,
            level = GetGraphicsCVarValueForQualityLevel,
            dialogs = StaticPopupDialogs, show = StaticPopup_Show }
        -- This machine has no ray tracing: reason 11 in the client's list, for any value but off.
        IsGraphicsCVarValueSupported = function(name, value)
            return (name == "shadowRt" and value ~= 0) and 11 or 0
        end
        VRN_NEEDS_RT = "Needs ray tracing"
        -- What each level beneath the overall one should be: here, never more than 2.
        GetGraphicsCVarValueForQualityLevel = function(_, level) return math.min(level, 2) end
        GetFramerate = function() return 141.6 end
        -- A confirm dialog that remembers what it was asked and can be answered.
        local asked = {}
        StaticPopupDialogs = {}
        StaticPopup_Show = function(which, text, _, data)
            asked[#asked + 1] = { text = text, yes = function() StaticPopupDialogs[which].OnAccept(nil, data) end }
        end
        RestartGx = function() sets[#sets + 1] = "RestartGx" end
        ns.Apply.ForgetSupport()
        C_CVar = {
            GetCVar = function(name) return cvars[name] end,
            GetCVarDefault = function(name) return cvars[name] and "0" or nil end,
            GetCVarInfo = function(name)
                if cvars[name] == nil then return nil end
                -- One variable the client keeps to itself, to see it dropped.
                return cvars[name], "0", false, false, false, name == "ffxNether", false
            end,
            SetCVar = function(name, value)
                cvars[name] = value
                sets[#sets + 1] = name .. "=" .. value
                return true
            end,
        }
        GetMinRenderScale = function() return 0.33333334326744 end
        GetMaxRenderScale = function() return 2 end
        -- The warning has been dismissed for good, except in the case that is about it.
        ns.db = { settings = { debug = false, upscale = { last = "quality" }, skipWarning = true } }
        ns.cdb = { panel = { group = "upscale" } }
        ns.undo = nil

        local ok, err = pcall(body, cvars, sets, SlashCmdList.RENDERTUNER, asked)

        if ns.Panel.IsShown() then ns.Panel.Toggle() end
        ns.Panel.ResetWarning()
        C_CVar, GetMinRenderScale, GetMaxRenderScale = real.C_CVar, real.min, real.max
        IsGraphicsCVarValueSupported, VRN_NEEDS_RT = real.supported, real.reason
        GetGraphicsCVarValueForQualityLevel = real.level
        GetFramerate = nil
        StaticPopupDialogs, StaticPopup_Show = real.dialogs, real.show
        ns.Apply.ForgetSupport()
        ns.db, ns.cdb = real.db, real.cdb
        ns.pendingRestart, ns.pendingEngine = nil, nil
        if not ok then error(err, 0) end
    end

    T.Case("Commands: goggles go on, come off, and leave alone what the player moved since", function()
        WithClient(function(cvars, sets, run)
            cvars.Brightness, cvars.weatherDensity = "50", "3"
            ns.Baseline()
            run("goggles snow")
            T.Eq(cvars.Brightness, "40", "brightness comes down from where the player had it")
            T.Eq(cvars.bloomEnable, "0", "and the fixed values are set")
            T.Eq(ns.Goggles(), Catalog.GOGGLES[1], "and it is the pair that is on")
            T.Eq(ns.db.settings.goggles.before.Brightness, 50, "with what each was noted in the saved table")
            run("set weatherDensity 2")
            run("goggles snow")
            T.Eq(ns.Goggles(), nil, "the same name again takes it off")
            T.Eq(cvars.Brightness, "50", "what it changed goes back")
            T.Eq(cvars.weatherDensity, "2", "what the player moved meanwhile stays theirs")
            T.Eq(ns.db.settings.goggles, nil, "and the note is gone")
            run("goggles snow")
            run("keep")
            T.Eq(ns.db.saved.Brightness, 50, "Keep records the settings without the goggles")
            T.Eq(cvars.Brightness, "40", "and leaves them on")
            T.Eq(ns.Goggles(), Catalog.GOGGLES[1], "as the pair they were")
            run("goggles off")
            T.Eq(cvars.Brightness, "50", "off takes off whatever is on")
            cvars.weatherDensity = "0"
            run("goggles snow")
            T.Eq(cvars.weatherDensity, "0", "snowfall already lighter than the cap is left alone")
            run("goggles off")
        end)
    end)

    T.Case("Commands: goggles of the player's own are made from the changes, worn, remade and deleted", function()
        WithClient(function(cvars, sets, run)
            cvars.Brightness, cvars.bloomEnable = "50", "1"
            ns.Baseline()
            run("goggles save Dusk")
            T.Eq(ns.db.ownGoggles, nil, "nothing changed, nothing made")
            run("set Brightness 30")
            run("set bloomEnable 0")
            run("goggles save snow goggles")
            T.Eq(ns.db.ownGoggles, nil, "a name that comes with the addon is refused")
            run("goggles save off")
            T.Eq(ns.db.ownGoggles, nil, "and so is a command's")
            local count = #sets
            run("goggles save Dusk Ride")
            local pair = ns.db.ownGoggles[1]
            T.Eq(pair.key, "dusk-ride", "the key is the name, lower case, joined")
            T.Eq(pair.set.Brightness, 30, "it holds what was changed")
            T.Eq(#sets, count, "making it sets nothing")
            T.Eq(ns.Goggles(), pair, "it is on")
            T.Eq(#ns.AllGoggles(), #Catalog.GOGGLES + 1, "and offered after the ones that come with the addon")
            run("goggles dusk ride")
            T.Eq(cvars.Brightness, "50", "off, the kept value is back")
            T.Eq(cvars.bloomEnable, "1", "for each")
            run("goggles dusk")
            T.Eq(cvars.Brightness, "30", "on again by the start of its name")
            run("set Brightness 20")
            run("goggles save dusk ride")
            T.Eq(#ns.db.ownGoggles, 1, "the same name remakes the pair")
            T.Eq(ns.db.ownGoggles[1].set.Brightness, 20, "with the new values")
            T.Eq(ns.db.ownGoggles[1].icon, pair.icon, "and the icon it had")
            run("goggles delete dusk")
            T.Eq(#ns.db.ownGoggles, 0, "delete removes it")
            T.Eq(ns.Goggles(), nil, "takes it off")
            T.Eq(cvars.Brightness, "50", "and puts back what it changed")
        end)
    end)

    T.Case("Commands: presets, set, save, revert and restore against a made-up client", function()
        WithClient(function(cvars, sets, run)
            local knobs = ns.Apply.Knobs()
            T.Eq(#knobs, #Catalog.KNOBS - 1, "the secure variable is not offered")
            T.Eq(Model.Find(knobs, "ffxNether"), nil, "by name")
            T.Eq(Model.Find(knobs, "RenderScale").min, 0.3334, "the render scale takes the client's floor")

            ns.Baseline()
            T.Eq(ns.db.original.RenderScale, 1, "the first run records what was live")
            T.Eq(ns.db.saved.MSAAQuality, 3, "in both sets, as numbers")
            T.Eq(#ns.Changes(), 0, "and nothing differs from saved yet")

            run("preset quality")
            T.Eq(cvars.RenderScale, "0.67", "the preset sets the scale")
            T.Eq(cvars.ResampleQuality, "3", "and the FSR filter")
            T.Eq(#sets, 2, "and nothing else")
            T.Eq(#ns.Changes(), 2, "two settings now differ from saved")

            run("off")
            T.Eq(cvars.RenderScale, "1", "off is native")
            T.Eq(cvars.ResampleQuality, "3", "the filter stays where the preset left it")
            run("preset perf")
            T.Eq(ns.db.settings.upscale.last, "performance", "the last upscaling preset is remembered")
            run("off")
            run("on")
            T.Eq(cvars.RenderScale, "0.5", "on returns to it")

            run("set ResampleSharpness 1.5")
            T.Eq(cvars.ResampleSharpness, "0.5", "a reversed slider is set from the end the user reads")
            run("set vsync off")
            T.Eq(cvars.vsync, "0", "a toggle takes on and off")
            T.Eq(ns.pendingRestart, "window", "and a change that needs a refresh is remembered")
            local before = #sets
            run("set ffxAntiAliasingMode 9")
            run("set NoSuchVariable 1")
            run("set RenderScale fast")
            T.Eq(#sets, before, "a value not offered, an unknown variable and a word set nothing")

            run("revert")
            T.Eq(cvars.RenderScale, "1", "revert returns to the kept set")
            T.Eq(cvars.ResampleSharpness, "0.2", "all of it")
            T.Eq(#ns.Changes(), 0, "nothing differs again")

            run("preset balanced")
            run("keep")
            T.Eq(ns.db.saved.RenderScale, 0.58, "keep records what is live")
            run("preset native")
            run("save")
            T.Eq(ns.db.saved.RenderScale, 1, "and save, its old name, still does")
            run("preset balanced")
            run("keep")
            T.Eq(ns.db.original.RenderScale, 1, "and leaves the original alone")
            run("restore")
            T.Eq(cvars.RenderScale, "1", "restore goes back to before the addon")

            -- The commands that only print, for a script error in them.
            run("list")
            run("list upscale")
            run("list changed")
            run("preset")
            run("status")

            run("defaults")
            T.Eq(cvars.Gamma, "0", "defaults come from the client")
        end)
    end)

    T.Case("Check: the window says what the frame rate suggests, and its button does it", function()
        WithClient(function(cvars, sets)
            cvars.graphicsQuality = "4"
            cvars.vsync = "0"
            ns.Baseline()
            local advice = ns.Check.Show(141.6)
            T.Eq(advice.axis .. ":" .. advice.preset.key, "level:high", "a high frame rate at native steps quality up")
            local popup = ns.Check.Popup()
            T.True(ns.Check.IsShown(), "in a window")
            T.True(popup.title:GetText():find("142 fps", 1, true), "naming the frame rate")
            popup.use:GetScript("OnClick")(popup.use)
            T.True(not ns.Check.IsShown(), "the button closes it")
            T.Eq(cvars.graphicsQuality, "6", "and uses the suggestion")

            ns.Check.Show(60)
            T.True(not popup.use:IsShown(), "a comfortable rate offers nothing to use")
            popup.skip:SetChecked(true)
            popup.close:GetScript("OnClick")(popup.close)
            T.Eq(ns.db.settings.check, "off", "the box turns the automatic check off")

            local registered
            for _, name in ipairs(UISpecialFrames) do registered = registered or name == "RenderTunerCheck" end
            T.True(registered, "Escape closes the window")
            -- Escape hides the frame without the Close button: the box is read all the same.
            ns.Check.Show(60)
            popup.skip:SetChecked(false)
            popup:GetScript("OnHide")(popup)
            T.Eq(ns.db.settings.check, nil, "whichever way it closes, the box is read")
            popup:Hide()

            -- Auto-set takes the step without the window.
            cvars.graphicsQuality = "4"
            ns.Check.Show(141.6, true)
            T.Eq(cvars.graphicsQuality, "6", "auto-set uses the suggestion at once")
            T.True(not ns.Check.IsShown(), "and shows no window")
            ns.Check.Show(60, true)
            T.True(ns.Check.IsShown(), "with nothing to take, the window says so")
        end)
    end)

    T.Case("Undo: one step back after Auto-set or Extreme, gone once anything else changes", function()
        WithClient(function(cvars, sets, run)
            cvars.graphicsQuality = "4"
            cvars.vsync = "0"
            ns.Baseline()
            run("")
            local frame = ns.Panel.Frame()
            T.Eq(frame.undo:IsShown(), false, "nothing to undo at first")
            ns.Check.Show(141.6, true)
            T.Eq(cvars.graphicsQuality, "6", "Auto-set stepped quality up")
            T.Eq(frame.undo:IsShown(), true, "and offers the way back")
            run("undo")
            T.Eq(cvars.graphicsQuality, "4", "undo puts it back")
            T.Eq(frame.undo:IsShown(), false, "and the button goes")

            ns.Check.Show(141.6, true)
            run("set Gamma 1.4")
            T.Eq(ns.undo, nil, "any other change drops it, so it cannot undo more than it offered")

            run("quality extreme")
            T.Eq(ns.undo and ns.undo.label, "Extreme", "Extreme offers it too")
            run("undo")
            T.Eq(cvars.graphicsQuality, "6", "and undo puts back every setting it moved")

            T.Eq(Model.FindPreset(Catalog.PRESETS, "quality").key, "crisp", "the old name for Crisp still finds it")
            run("preset quality")
            T.Eq(cvars.RenderScale, "0.67", "so /tuner preset quality still works")
        end)
    end)

    T.Case("Panel: the recommended quality level keeps its mark, picked or not", function()
        WithClient(function(cvars, sets, run)
            ns.Baseline()
            ns.db.settings.picked = nil
            run("")
            local function Marked()
                local keys = {}
                for _, preset in ipairs(Catalog.LEVELS) do
                    if ns.Panel.LevelButton(preset.key).rec:IsShown() then keys[#keys + 1] = preset.key end
                end
                return table.concat(keys, ",")
            end
            local before = Marked()
            T.True(before ~= "" and not before:find(","), "one button carries the mark")
            run("quality high")
            T.True(ns.db.settings.picked, "choosing a level is what used to hide the hint")
            T.Eq(Marked(), before, "and the mark stays")
            run("quality low")
            T.Eq(Marked(), before, "wherever the level goes")

            -- Keep says what waits to be kept in words; gold fill is for the one in use.
            local keep = ns.Panel.Frame().keep
            T.Eq(keep.label:GetText(), "Keep (" .. #ns.Changes() .. ")", "Keep counts the changes")
            run("keep")
            T.Eq(keep.label:GetText(), "Keep", "and has nothing to count once kept")
        end)
    end)

    T.Case("Panel: the Auto-set button starts the measurement", function()
        WithClient(function(cvars, sets, run)
            ns.Baseline()
            run("")
            local auto = ns.Panel.Frame().auto
            T.True(auto ~= nil, "the button is there")
            local started
            local start = ns.Check.Start
            ns.Check.Start = function(manual, _, isAuto) started = manual and isAuto end
            auto:GetScript("OnClick")(auto)
            ns.Check.Start = start
            T.True(started, "a click measures, and asks for the step to be taken")
        end)
    end)

    T.Case("Check: Auto-set counts down while it measures, then says what it did", function()
        WithClient(function(cvars, sets, run)
            cvars.graphicsQuality = "4"
            cvars.vsync = "0"
            ns.Baseline()
            run("")
            local frame = ns.Panel.Frame()
            local tick, timers = nil, C_Timer
            C_Timer = { After = function() end, NewTicker = function(_, fn) tick = fn return {} end }
            run("auto")
            T.True(ns.Check.IsRunning(), "the command starts the measurement")
            T.Eq(frame.auto.label:GetText(), "Measuring... 6", "the button says so, with the seconds left")
            tick()
            tick()
            T.Eq(frame.auto.label:GetText(), "Measuring... 5", "and counts down")
            for _ = 3, 12 do tick() end
            C_Timer = timers
            T.True(not ns.Check.IsRunning(), "twelve readings end it")
            T.Eq(frame.auto.label:GetText(), "Auto-set", "the button is itself again")
            T.True(frame.status:GetText():find("^Auto%-set: Quality High, was "), "the title bar says what it did")
            T.Eq(cvars.graphicsQuality, "6", "and the step is taken")
        end)
    end)

    T.Case("Panel: a row for each knob of the group in view, and a control sets its variable", function()
        WithClient(function(cvars, sets, run)
            ns.Baseline()
            run("")
            T.True(ns.Panel.IsShown(), "the bare command opens the panel")
            local made, showing = ns.Panel.Counts()
            T.Eq(showing, 6, "the upscaling group's six knobs")
            T.Eq(made, 6, "and no row for a group not yet looked at")

            -- A slider row: the control reports what the player reads, the variable gets its own.
            local sharp = ns.Panel.Row("ResampleSharpness")
            T.Near(sharp.control:GetValue(), 1.8, "a reversed knob shows from the other end")
            sharp.control.inner:GetScript("OnValueChanged")(sharp.control.inner, 1.5)
            T.Eq(cvars.ResampleSharpness, "0.5", "and sets the variable the right way round")
            T.Eq(sharp.name.keelTextRole, "accent", "a row that differs from saved is marked")

            -- The render scale waits for the thumb to be let go.
            local scale = ns.Panel.Row("RenderScale")
            local before = #sets
            scale.control.inner:GetScript("OnMouseDown")(scale.control.inner)
            scale.control.inner:GetScript("OnValueChanged")(scale.control.inner, 0.8)
            T.Eq(#sets, before, "nothing is set while it is held")
            scale.control.inner:GetScript("OnMouseUp")(scale.control.inner)
            T.Eq(cvars.RenderScale, "0.8", "it is set on release")

            -- A toggle and a choice, in groups that are made when first shown.
            ns.Panel.ShowGroup("frame")
            T.Eq(ns.cdb.panel.group, "frame", "the group in view is remembered")
            local vsync = ns.Panel.Row("vsync")
            T.Eq(vsync.control:GetChecked(), true, "a toggle shows what is live")
            vsync.control:GetScript("OnClick")(vsync.control)
            T.Eq(cvars.vsync, "0", "a click sets it")
            T.Eq(ns.pendingRestart, "window", "and what it needs is remembered")

            ns.Panel.ShowGroup("aa")
            local msaa = ns.Panel.Row("MSAAQuality")
            T.Eq(msaa.control:GetValue(), 3, "a choice shows what is live, read as a number")
            T.Eq(msaa.control.label:GetText(), "8x", "by its label")

            -- Every group builds.
            for _, group in ipairs(Catalog.GROUPS) do ns.Panel.ShowGroup(group.key) end
            made = ns.Panel.Counts()
            T.Eq(made, #ns.Apply.Knobs(), "a row for every knob once every group has been seen")

            -- The overall quality level carries the levels beneath it.
            ns.Panel.ShowGroup("quality")
            local overall = ns.Panel.Row("graphicsQuality")
            overall.control.inner:GetScript("OnValueChanged")(overall.control.inner, 7)
            T.Eq(cvars.graphicsQuality, "6", "level 7 as the game counts is 6 in the variable")
            T.Eq(cvars.graphicsShadowQuality, "2", "and each level beneath it is set to what the client says")
            T.Eq(ns.Panel.Row("graphicsShadowQuality").control:GetValue(), 3, "which the rows show, counted from 1")
            T.Eq(cvars.raidGraphicsShadowQuality, "1", "the raid levels are a separate set, and untouched")

            -- A preset brings the settings it changes into view.
            ns.Panel.Preset("performance"):GetScript("OnClick")(ns.Panel.Preset("performance"))
            T.Eq(ns.cdb.panel.group, "upscale", "a preset shows the upscaling group")
            T.Eq(cvars.RenderScale, "0.5", "sets the scale")
            T.Near(ns.Panel.Row("RenderScale").control:GetValue(), 0.5, "and the row shows it")
            T.Eq(ns.Panel.Row("graphicsQuality"):IsShown(), false, "the quality levels are out of view, and untouched")
            T.Eq(cvars.graphicsQuality, "6", "as the variable says")

            run("revert")
            T.Eq(cvars.ResampleSharpness, "0.2", "revert from the command line reaches the same settings")
            ns.Panel.ShowGroup("upscale")
            T.Eq(ns.Panel.Row("ResampleSharpness").name.keelTextRole, "text", "and the panel shows it")

            run("")
            T.Eq(ns.Panel.IsShown(), false, "the bare command closes it again")
        end)
    end)

    T.Case("Panel: quality presets, the search box, the Changed view and the ways back", function()
        WithClient(function(cvars, sets, run)
            ns.Baseline()
            run("")
            local frame = ns.Panel.Frame()

            -- A quality preset sets the master level and the levels beneath it, and shows them.
            ns.Panel.Level("high"):GetScript("OnClick")(ns.Panel.Level("high"))
            T.Eq(cvars.graphicsQuality, "6", "High is level 7 of 10")
            T.Eq(cvars.graphicsViewDistance, "2", "with the levels beneath it")
            T.Eq(ns.cdb.panel.group, "quality", "and the quality levels come into view")
            T.Eq(cvars.RenderScale, "1", "upscaling is left alone")
            T.Eq(ns.Panel.Level("high").keelKind, "accent", "the preset in use is highlighted")
            T.Eq(frame.head:GetText(), "Quality levels", "the heading names the group")

            run("quality low")
            T.Eq(cvars.graphicsQuality, "0", "the command does the same")
            T.Eq(ns.Panel.Level("low").keelKind, "accent", "and the panel follows")
            T.Eq(ns.Panel.Level("high").keelKind, "normal", "the other is let go")

            -- The raid master carries the raid levels, not the world's.
            ns.Panel.ShowGroup("raid")
            local raid = ns.Panel.Row("RAIDgraphicsQuality")
            raid.control.inner:GetScript("OnValueChanged")(raid.control.inner, 10)
            T.Eq(cvars.RAIDgraphicsQuality, "9", "the raid master")
            T.Eq(cvars.raidGraphicsViewDistance, "2", "moves the raid levels")
            T.Eq(cvars.graphicsViewDistance, "0", "and not the world's")

            -- Search crosses groups and beats the group picked.
            ns.Panel.Search("sharp")
            local _, showing = ns.Panel.Counts()
            T.True(showing >= 3, "a search finds knobs in more than one group")
            T.True(ns.Panel.Row("ResampleSharpness"):IsShown(), "from upscaling")
            T.True(ns.Panel.Row("CMAA2ExtraSharpness"):IsShown(), "and from anti-aliasing")
            T.Eq(ns.Panel.Row("RAIDgraphicsQuality"):IsShown(), false, "the group that was in view gives way")
            T.Eq(frame.head:GetText(), 'Search: "sharp"', "the heading says what was searched for")
            ns.Panel.Search("no such setting")
            T.Eq(frame.empty:GetText(), "No setting matches.", "nothing found says so")
            ns.Panel.Search("")
            T.True(ns.Panel.Row("RAIDgraphicsQuality"):IsShown(), "clearing the search brings the group back")

            -- A changed row gains a revert, and the heading a way back for all in view.
            ns.Panel.ShowGroup("colour")
            local gamma = ns.Panel.Row("Gamma")
            T.Eq(gamma.revert:IsShown(), false, "no revert on a row that is as kept")
            T.Eq(frame.revertView:IsShown(), false, "and nothing to revert in view")
            gamma.control.inner:GetScript("OnValueChanged")(gamma.control.inner, 1.4)
            T.Eq(cvars.Gamma, "1.4", "changed")
            T.True(gamma.revert:IsShown(), "the revert appears")
            T.True(frame.revertView:IsShown(), "and the way back for the view")
            gamma.revert:GetScript("OnClick")(gamma.revert)
            T.Eq(cvars.Gamma, "1", "revert puts the one setting back")
            T.Eq(gamma.revert:IsShown(), false, "and goes away again")

            -- The Changed view lists what differs, and keeps a row that has been put back.
            ns.Panel.ShowGroup("changed")
            local changedRows = select(2, ns.Panel.Counts())
            T.Eq(changedRows, #ns.Changes(), "one row for each setting that differs from saved")
            T.True(ns.Panel.Row("graphicsQuality"):IsShown(), "the quality level is among them")
            local level = ns.Panel.Row("graphicsQuality")
            level.revert:GetScript("OnClick")(level.revert)
            T.True(level:IsShown(), "put back, it stays in the list while the view is open")
            T.Eq(select(2, ns.Panel.Counts()), changedRows, "so nothing jumps under the pointer")
            frame.revertView:GetScript("OnClick")(frame.revertView)
            T.Eq(#ns.Changes(), 0, "Revert these puts back everything in view")
            ns.Panel.ShowGroup("changed")
            T.Eq(select(2, ns.Panel.Counts()), 0, "and opened afresh, the view is empty")
            T.Eq(frame.empty:GetText(), "Nothing differs from the kept set.", "and says so")

            -- A long group scrolls. The folded cluster open is the roomiest the view gets.
            ns.Panel.SetAdvanced(true)
            ns.Panel.ShowGroup("water")
            frame.scroll:ScrollTo(48)
            T.Eq(frame.scroll:GetOffset(), 0, "a group that fits does not scroll")
            ns.Panel.ShowGroup("quality")
            frame.scroll:ScrollTo(24)
            T.Eq(frame.scroll:GetOffset(), 24, "a long one does")
            ns.Panel.ShowGroup("colour")
            T.Eq(frame.scroll:GetOffset(), 0, "and a new view starts at the top")
        end)
    end)

    T.Case("Panel: the warning comes first, once a session, until its box is ticked", function()
        WithClient(function(cvars, sets, run)
            ns.Baseline()
            ns.db.settings.skipWarning = false
            ns.Panel.ResetWarning()

            run("")
            local notice = ns.Panel.Notice()
            T.True(notice ~= nil and notice:IsShown(), "the first open shows the warning")
            T.Eq(ns.Panel.IsShown(), false, "and not the panel")

            notice.go:GetScript("OnClick")(notice.go)
            T.Eq(notice:IsShown(), false, "understood: the warning goes")
            T.True(ns.Panel.IsShown(), "and the panel opens")
            T.Eq(ns.db.settings.skipWarning, false, "with the box unticked, nothing is remembered for next time")

            run("")
            run("")
            T.True(ns.Panel.IsShown(), "it is not shown twice in a session")
            run("")

            -- A new session: it comes back, and this time the box is ticked.
            ns.Panel.ResetWarning()
            run("")
            T.True(notice:IsShown(), "the next session warns again")
            notice.skip:SetChecked(true)
            notice.go:GetScript("OnClick")(notice.go)
            T.Eq(ns.db.settings.skipWarning, true, "ticked: never again")

            run("")
            ns.Panel.ResetWarning()
            run("")
            T.Eq(notice:IsShown(), false, "not even in a new session")
            T.True(ns.Panel.IsShown(), "the panel opens straight away")
        end)
    end)

    T.Case("Panel: Extreme asks first, sets its extras, and a lower level takes them back", function()
        WithClient(function(cvars, sets, run, asked)
            ns.Baseline()
            run("")
            local button = ns.Panel.Level("extreme")
            -- Where the client's first run left things: well short of the ceilings.
            cvars.HDROutput, cvars.RenderFormat, cvars.farclip, cvars.shadowNumCascades = "0", "2", "7000", "3"
            cvars.MSAAQuality = "0"
            button:GetScript("OnClick")(button)
            T.Eq(#asked, 1, "Extreme is asked about")
            T.Eq(cvars.HDROutput, "0", "and nothing is set until the answer")
            asked[1].yes()
            T.Eq(cvars.HDROutput, "1", "yes: HDR output on")
            T.Eq(cvars.RenderFormat, "3", "the 32-bit float format, past the 16-bit it began at")
            T.Eq(cvars.farclip, "10000", "the draw distance at its ceiling")
            T.Eq(cvars.shadowNumCascades, "4", "the fourth shadow cascade")
            T.Eq(cvars.MSAAQuality, "3", "8x multisampling")
            T.Eq(cvars.shadowRt, "1", "ray traced shadows, which this machine cannot do, left alone")
            T.Eq(cvars.graphicsQuality, "9", "on top of level 10")
            T.Eq(ns.Panel.Level("extreme").keelKind, "accent", "Extreme is the one lit")
            T.Eq(ns.Panel.Level("ultra").keelKind, "normal", "and Ultra is not")
            T.Eq(#asked, 2, "then it asks to restart the graphics, for the multisampling and HDR")
            T.True(asked[2].text:find("restart", 1, true), "and says so")
            asked[2].yes()
            T.Eq(sets[#sets], "RestartGx", "yes: the graphics engine is restarted")
            T.Eq(ns.pendingEngine, nil, "and no longer owed")
            T.Eq(ns.pendingRestart, "client", "and the physics level, which needs the game restarted, is still owed")

            -- Once on, pressing it again asks nothing.
            button:GetScript("OnClick")(button)
            T.Eq(#asked, 2, "no second question for what is already on")

            local ultra = ns.Panel.Level("ultra")
            ultra:GetScript("OnClick")(ultra)
            T.Eq(cvars.HDROutput, "0", "Ultra puts HDR back as it was")
            T.Eq(cvars.RenderFormat, "2", "and the render format")
            T.Eq(cvars.farclip, "7000", "and the draw distance")
            T.Eq(cvars.shadowNumCascades, "3", "and the cascades")
            T.Eq(cvars.MSAAQuality, "0", "and the multisampling")
            T.Eq(ns.db.settings.beforeExtras, nil, "the note of what they were is spent")
            T.Eq(ns.Panel.Level("ultra").keelKind, "accent", "Ultra is lit again")

            -- A player's own change to one of them means Extreme is no longer in force, so
            -- a lower level leaves the extras to the player.
            button:GetScript("OnClick")(button)
            asked[#asked].yes()
            cvars.farclip = "8000"
            -- Extreme again, from there: what the note holds is from before the first one,
            -- and stays. The same serves a player whose Extreme is from a version with a
            -- shorter list.
            button:GetScript("OnClick")(button)
            if #asked > 0 then asked[#asked].yes() end
            T.Eq(ns.db.settings.beforeExtras.farclip, 7000, "the note keeps what was there before Extreme, not 8000")
            cvars.farclip = "8000"
            local high = ns.Panel.Level("high")
            high:GetScript("OnClick")(high)
            T.Eq(cvars.MSAAQuality, "3", "tuned by hand, the extras stay")
            T.Eq(ns.db.settings.beforeExtras, nil, "and the note, of no more use, is dropped")
        end)
    end)

    T.Case("Panel: the strips run low to high and the upscaling buttons carry their share", function()
        WithClient(function(cvars, sets, run)
            ns.Baseline()
            run("")
            T.Eq(ns.Panel.Preset("native").label:GetText(), "Native 100%", "native, on the right")
            T.Eq(ns.Panel.Preset("potato").label:GetText(), "Potato 33%", "potato, on the left")
            T.Eq(ns.Panel.Preset("native").keelKind, "accent", "the preset the scale is at is lit")
        end)
    end)

    T.Case("Panel: the folded cluster opens and folds, and never hides the group in view", function()
        WithClient(function(cvars, sets, run)
            ns.Baseline()
            run("")
            local frame = ns.Panel.Frame()
            ns.Panel.SetAdvanced(false)
            T.Eq(ns.Panel.Group("ssao"):IsShown(), false, "folded: its groups are out of the nav")
            T.Eq(ns.Panel.Group("shadow"):IsShown(), true, "the others are not")
            local folded = frame:GetHeight()

            ns.Panel.ShowGroup("raid")
            T.Eq(ns.Panel.Group("raid"):IsShown(), true, "a group in it, picked, opens the cluster")
            T.True(frame:GetHeight() > folded, "and the panel grows to fit")
            ns.Panel.SetAdvanced(false)
            T.Eq(ns.cdb.panel.group, "upscale", "folding it with one of its groups in view moves to the first group")
            T.Eq(ns.Panel.Group("raid"):IsShown(), false, "and hides them again")
            T.Eq(frame:GetHeight(), folded, "at the height it had")
        end)
    end)

    T.Case("Panel: compact folds the body away, peek clears the panel, a held slider half clears it", function()
        WithClient(function(cvars, sets, run)
            ns.Baseline()
            run("")
            local frame = ns.Panel.Frame()
            local full = frame:GetHeight()

            ns.Panel.SetCompact(true)
            T.True(ns.Panel.IsCompact(), "compact")
            T.Eq(frame.body:IsShown(), false, "the body is folded")
            T.Eq(frame.search:IsShown(), false, "and the search with it")
            T.True(frame:GetHeight() < full / 2, "the panel is a fraction of its height")
            T.Eq(ns.cdb.panel.compact, true, "remembered")
            ns.Panel.SetCompact(false)
            T.Eq(frame.body:IsShown(), true, "expanded again")
            T.Eq(frame:GetHeight(), full, "to the same height")

            ns.Panel.Peek(true)
            T.True(frame:GetAlpha() < 0.2, "peek: nearly clear")
            ns.Panel.Peek(false)
            T.Eq(frame:GetAlpha(), 1, "let go: back")

            local scale = ns.Panel.Row("RenderScale")
            scale.control.inner:GetScript("OnMouseDown")(scale.control.inner)
            T.True(frame:GetAlpha() < 1 and frame:GetAlpha() > 0.2, "a held slider half clears it")
            ns.Panel.Peek(true)
            T.True(frame:GetAlpha() < 0.2, "peek wins over it")
            ns.Panel.Peek(false)
            scale.control.inner:GetScript("OnMouseUp")(scale.control.inner)
            T.Eq(frame:GetAlpha(), 1, "let go of the thumb: clear of it")

            frame:Hide()
            ns.Panel.Peek(true)
            T.Eq(frame:GetAlpha(), 1, "peek with the panel shut does nothing")
        end)
    end)

    T.Case("Panel: a number typed into a slider sets the variable", function()
        WithClient(function(cvars, sets, run)
            ns.Baseline()
            run("")
            local scale = ns.Panel.Row("RenderScale")
            local entry = scale.control.entry
            T.True(entry ~= nil, "the render scale can be typed over")
            entry:SetText("75")
            entry:GetScript("OnEnterPressed")(entry)
            T.Eq(cvars.RenderScale, "0.75", "75 is 75 percent")
            entry:SetText("nonsense")
            entry:GetScript("OnEnterPressed")(entry)
            T.Eq(cvars.RenderScale, "0.75", "words change nothing")
        end)
    end)

    T.Case("Panel: a value the client refuses is not set, and an experimental knob asks first", function()
        WithClient(function(cvars, sets, run, asked)
            cvars.shadowRt, cvars.DynamicRenderScale = "0", "0"
            ns.Baseline()
            run("")

            -- Ray traced shadows on a machine without ray tracing.
            ns.Panel.ShowGroup("shadow")
            local rt = ns.Panel.Row("shadowRt")
            T.Eq(rt.locked, "Needs ray tracing", "the row is locked, with the client's reason")
            T.Eq(rt.name.keelTextRole, "textDisabled", "and greyed out")
            T.Eq(ns.Panel.Row("shadowSoft").locked, false, "a knob the client is not asked about is left alone")
            local before = #sets
            run("set shadowRt 2")
            T.Eq(#sets, before, "the command refuses it too")
            T.Eq(cvars.shadowRt, "0", "and the variable is untouched")

            -- Dynamic render scale: experimental, so turning it on is asked about.
            ns.Panel.ShowGroup("upscale")
            local dynamic = ns.Panel.Row("DynamicRenderScale")
            dynamic.control:GetScript("OnClick")(dynamic.control)
            T.Eq(cvars.DynamicRenderScale, "0", "a click does not turn it on")
            T.Eq(dynamic.control:GetChecked(), false, "and the box goes back to what is live")
            T.Eq(#asked, 1, "it asks")
            T.True(asked[1].text:find("Dynamic render scale is experimental", 1, true), "naming the knob")
            asked[1].yes()
            T.Eq(cvars.DynamicRenderScale, "1", "yes turns it on")
            T.Eq(dynamic.control:GetChecked(), true, "and the box shows it")

            dynamic.control:GetScript("OnClick")(dynamic.control)
            T.Eq(cvars.DynamicRenderScale, "0", "turning it off is not asked about")
            T.Eq(#asked, 1, "no second question")
        end)
    end)
end
