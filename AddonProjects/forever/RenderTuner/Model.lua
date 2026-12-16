local addonName, ns = ...

--[[
The model: every decision the addon makes about values, as pure functions. Nothing here
asks the client anything; what it needs comes in as arguments.

A value is a number throughout. The client hands console variables over as text
("0.670000", "3,0"), so they are normalised on the way in and written as short text on
the way out.

    Model.Norm(knob, raw)            -> number or nil
    Model.Text(n)                    -> the text to set a variable to
    Model.Limits(min, max)           -> render scale limits, rounded inward
    Model.Clamp(knob, n)             -> value, or nil and why
    Model.Shown, Model.FromShown     the number a user reads for a slider, and back
    Model.ShownRange(knob)           -> the slider's two ends in those numbers
    Model.Format(knob, n)            -> "67%", "CMAA2", "on"
    Model.Same(a, b)
    Model.Snapshot(knobs, get)       -> { [cvar] = number }
    Model.Fill(into, from)           -> how many missing keys were copied
    Model.Diff(from, to, knobs)      -> { { knob, from, to }, ... } in catalogue order
    Model.Plan(target, live, knobs)  -> { { cvar, value, knob }, ... } in the order to set them
    Model.Restart(changes)           -> "client", "gx", "window" or nil
    Model.Find(knobs, text), Model.Group(groups, text), Model.FindPreset(presets, text)
    Model.Preset(preset, limits, fsr) -> target
    Model.PresetOf(scale, presets, limits) -> preset or nil
    Model.Label(knob), Model.WARNING
    Model.Locked(knob, live, unsupported)  -> why the client will take no other value, or nil
    Model.AsksFirst(knob, value)           -> whether a change to this value is confirmed first
    Model.Line(knob, live, saved), Model.Status(...), Model.Brief(...)
    Model.Matches(knob, text, groupLabel), Model.View(knobs, view, live, saved, groups)
    Model.RangeText(knob)
    Model.LevelOf(level, levels, live)     -> the quality preset the settings are at, or nil
    Model.AlsoHeld(preset, live)           -> whether the extras a preset turns on are on
    Model.PresetLabel(preset, limits)      -> "Crisp 67%", the text of an upscaling button
    Model.ParseTyped(knob, text)           -> the variable's value for what a player typed, or nil
]]

local Util = LibStub("LibKeelUtil-1.0")

local Model = {}
ns.Model = Model

local EPSILON = 0.0001

--------------------------------------------------------------------------------
-- Values
--------------------------------------------------------------------------------

function Model.Norm(knob, raw)
    if raw == nil then return nil end
    if knob.text and type(raw) ~= "number" then
        -- A variable that takes words: the model's number is the word's place, from 0.
        local word = tostring(raw):lower()
        for i, text in ipairs(knob.text) do
            if text == word then return i - 1 end
        end
        return nil
    end
    local n = raw
    if type(n) ~= "number" then
        -- The leading number: "3,0" is multisampling level 3, coverage 0.
        n = tonumber(tostring(raw):match("^%s*(-?%d*%.?%d+)"))
    end
    if not n then return nil end
    if knob.kind == "toggle" then return n ~= 0 and 1 or 0 end
    return n
end

function Model.Text(n)
    local whole = math.floor(n + 0.5)
    if math.abs(n - whole) < EPSILON then return string.format("%d", whole) end
    return (string.format("%.4f", n):gsub("0+$", ""))
end

function Model.Same(a, b)
    return a ~= nil and b ~= nil and math.abs(a - b) < EPSILON
end

-- The client's render scale limits, moved inward to four places: a limit of 0.33333334
-- written back as "0.3333" would be under it.
function Model.Limits(min, max)
    min, max = tonumber(min) or 0.3334, tonumber(max) or 2
    return { min = math.ceil(min * 10000 - EPSILON) / 10000, max = math.floor(max * 10000 + EPSILON) / 10000 }
end

function Model.Clamp(knob, n)
    n = tonumber(n)
    if not n then return nil, "that is not a number" end
    if knob.kind == "toggle" then return n ~= 0 and 1 or 0 end
    if knob.kind == "choice" then
        local offered = {}
        for _, choice in ipairs(knob.choices) do
            if Model.Same(choice[1], n) then return choice[1] end
            offered[#offered + 1] = string.format("%s (%s)", Model.Text(choice[1]), choice[2])
        end
        return nil, "it takes " .. table.concat(offered, ", ")
    end
    -- A slider snaps to whole steps, and its two ends stay reachable whatever the step.
    local snapped = math.floor(n / knob.step + 0.5) * knob.step
    return Util.Clamp(snapped, knob.min, knob.max)
end

-- The number a player reads is not always the variable's own. A reversed slider reads
-- backwards: the variable's 0 is the strongest setting. A quality level counts from 1,
-- as the game's graphics page shows it, while the variable counts from 0.
function Model.Shown(knob, n)
    if knob.reversed then return knob.max + knob.min - n end
    if knob.format == "level" then return n + 1 end
    return n
end

function Model.FromShown(knob, shown)
    if knob.reversed then return knob.max + knob.min - shown end
    if knob.format == "level" then return shown - 1 end
    return shown
end

-- The two ends of a slider, in the numbers the player reads.
function Model.ShownRange(knob)
    local a, b = Model.Shown(knob, knob.min), Model.Shown(knob, knob.max)
    return math.min(a, b), math.max(a, b)
end

function Model.Format(knob, n)
    if n == nil then return "?" end
    if knob.kind == "toggle" then return n ~= 0 and "on" or "off" end
    if knob.kind == "choice" then
        for _, choice in ipairs(knob.choices) do
            if Model.Same(choice[1], n) then return choice[2] end
        end
        return Model.Text(n)
    end
    local shown = Model.Shown(knob, n)
    if knob.format == "percent" then return string.format("%d%%", math.floor(shown * 100 + 0.5)) end
    if knob.format == "percent100" then return string.format("%d%%", math.floor(shown + 0.5)) end
    if knob.format == "fps" then return string.format("%d fps", math.floor(shown + 0.5)) end
    if knob.format == "nits" then return string.format("%d nits", math.floor(shown + 0.5)) end
    if knob.format == "level" then return string.format("%d", math.floor(shown + 0.5)) end
    return Model.Text(shown)
end

--------------------------------------------------------------------------------
-- Sets of values
--------------------------------------------------------------------------------

function Model.Snapshot(knobs, get)
    local out = {}
    for _, knob in ipairs(knobs) do
        out[knob.cvar] = Model.Norm(knob, get(knob.cvar))
    end
    return out
end

-- Copies what `into` lacks. A knob added in a later version joins the saved sets with
-- the value it has when first seen.
function Model.Fill(into, from)
    local added = 0
    for cvar, value in pairs(from) do
        if into[cvar] == nil then
            into[cvar] = value
            added = added + 1
        end
    end
    return added
end

function Model.Diff(from, to, knobs)
    local changes = {}
    for _, knob in ipairs(knobs) do
        local a, b = from[knob.cvar], to[knob.cvar]
        if a ~= nil and b ~= nil and not Model.Same(a, b) then
            changes[#changes + 1] = { knob = knob, from = a, to = b }
        end
    end
    return changes
end

-- What to set, and in what order, to turn `live` into `target`. Blizzard's quality levels
-- go first: the client moves the variables beneath a level when the level changes, so
-- those variables have to be set after it or they are overwritten.
function Model.Plan(target, live, knobs)
    local plan = {}
    for index, knob in ipairs(knobs) do
        local want, have = target[knob.cvar], live[knob.cvar]
        if want ~= nil and have ~= nil and not Model.Same(want, have) then
            local value = knob.text and knob.text[math.floor(want + 0.5) + 1] or Model.Text(want)
            plan[#plan + 1] = { cvar = knob.cvar, value = value, knob = knob, index = index }
        end
    end
    table.sort(plan, function(a, b)
        local ra, rb = a.knob.rank or 3, b.knob.rank or 3
        if ra ~= rb then return ra < rb end
        return a.index < b.index
    end)
    return plan
end

local WEIGHT = { window = 1, gx = 2, client = 3 }

-- The heaviest restart any of these changes needs. Takes a plan or a diff.
function Model.Restart(changes)
    local worst
    for _, change in ipairs(changes) do
        local need = change.knob.restart
        if need and (worst == nil or WEIGHT[need] > WEIGHT[worst]) then worst = need end
    end
    return worst
end

--------------------------------------------------------------------------------
-- Goggles
--------------------------------------------------------------------------------

-- Putting a pair on: what to set, and what each of those was before. `set` values are
-- taken as they are; `shift` moves a slider by an amount from where it is, held inside the
-- slider's own range; `cap` brings a value down and leaves one already at or under it
-- alone. A variable this client does not have is left out of both.
function Model.GogglesOn(mode, live, knobs)
    local target, before = {}, {}
    for cvar, value in pairs(mode.set or {}) do
        if live[cvar] ~= nil then
            target[cvar], before[cvar] = value, live[cvar]
        end
    end
    for cvar, by in pairs(mode.shift or {}) do
        local knob = Model.Find(knobs, cvar)
        if knob and live[cvar] ~= nil then
            target[cvar], before[cvar] = Model.Clamp(knob, live[cvar] + by), live[cvar]
        end
    end
    for cvar, most in pairs(mode.cap or {}) do
        if live[cvar] ~= nil and live[cvar] > most then
            target[cvar], before[cvar] = most, live[cvar]
        end
    end
    return target, before
end

-- Taking a pair off: what to put back. `set` is what putting it on set (the target above),
-- `before` what each was. A setting the player moved while the pair was on is theirs now
-- and stays.
function Model.GogglesOff(set, before, live)
    local target = {}
    for cvar, was in pairs(before) do
        local put = set and set[cvar]
        if put == nil or live[cvar] == nil or Model.Same(live[cvar], put) then target[cvar] = was end
    end
    return target
end

-- Words `/tuner goggles` takes as something to do, so no pair can be called them.
local GOGGLES_WORDS = { off = true, save = true, delete = true }
Model.OWN_GOGGLES_MOST = 6

-- A pair of the player's own: `changes` (a Model.Diff since the last Keep) under a name.
-- `builtin` are the pairs that come with the addon, whose names are taken. Returns the
-- pair, or nil and why not.
function Model.OwnGoggles(name, changes, builtin)
    local label = Util.Trim((name or ""):gsub("|", "")):gsub("%s+", " ")
    if label == "" then return nil, "the goggles need a name." end
    if #label > 24 then return nil, "that name is too long: 24 letters at most." end
    local key = label:lower():gsub(" ", "-")
    if GOGGLES_WORDS[key] then return nil, string.format("%s is a command here, not a name.", label) end
    for _, mode in ipairs(builtin) do
        if mode.key == key or mode.label:lower() == label:lower() then
            return nil, string.format("%s come with RenderTuner. Pick another name.", mode.label)
        end
    end
    if #changes == 0 then return nil, "nothing differs from the kept set, so there is nothing to make goggles of." end
    local set, names = {}, {}
    for index, change in ipairs(changes) do
        set[change.knob.cvar] = change.to
        if index <= 4 then names[index] = change.knob.label end
    end
    if #changes > 4 then names[5] = string.format("%d more", #changes - 4) end
    return { key = key, label = label, own = true, set = set, note = "your own: " .. table.concat(names, ", ") }
end

--------------------------------------------------------------------------------
-- The ring of options around the icon on the screen
--------------------------------------------------------------------------------

-- Pixels from the icon's centre to an option's, at rest and at the start of the way out;
-- radians between two options, and how far round each swings on its way out.
local RING = { radius = 52, start = 6, spacing = 0.72, turn = 2.2, stagger = 0.25 }

-- How far out option `index` of `count` is when the ring as a whole is `t` of the way
-- open (0 to 1). The options leave one after another, the first first.
function Model.RingProgress(index, count, t)
    local delay = count > 1 and RING.stagger * (index - 1) / (count - 1) or 0
    return Util.Clamp((t - delay) / (1 - RING.stagger), 0, 1)
end

-- Where option `index` of `count` is when it is `p` of the way out: x and y from the
-- icon's centre, its scale and its alpha. It spirals: the angle unwinds as the radius
-- grows, fast at first and settling. At rest the options fan out either side of `facing`
-- (radians, 0 to the right, anticlockwise), which the caller points at the middle of the
-- screen so an icon at an edge opens inward.
function Model.RingSpot(index, count, p, facing)
    p = Util.Clamp(p, 0, 1)
    local ease = 1 - (1 - p) ^ 3
    local spacing = math.min(RING.spacing, 2 * math.pi / count)
    local angle = facing + ((count + 1) / 2 - index) * spacing + RING.turn * (1 - ease)
    local radius = RING.start + (RING.radius - RING.start) * ease
    return math.cos(angle) * radius, math.sin(angle) * radius, 0.5 + 0.5 * ease, Util.Clamp(p * 3, 0, 1)
end

--------------------------------------------------------------------------------
-- The libraries it stands on
--------------------------------------------------------------------------------

-- The names in `needs` (library name -> the MINOR needed) whose library is older, sorted.
-- `minorOf(name)` is the MINOR that is loaded, or nil for a library that is not there.
function Model.OlderLibs(needs, minorOf)
    local older = {}
    for name, minor in pairs(needs) do
        if (tonumber(minorOf(name)) or 0) < minor then older[#older + 1] = name end
    end
    table.sort(older)
    return older
end

--------------------------------------------------------------------------------
-- Finding things by what the user typed
--------------------------------------------------------------------------------

function Model.Find(knobs, text)
    local want = Util.Trim(text or ""):lower()
    if want == "" then return nil end
    for _, knob in ipairs(knobs) do
        if knob.cvar:lower() == want then return knob end
    end
    return nil
end

-- A row of `rows` whose key, label or alias is `text`, or the only one a key or label starts with.
local function Pick(rows, text)
    local want = Util.Trim(text or ""):lower()
    if want == "" then return nil end
    local found, count = nil, 0
    for _, row in ipairs(rows) do
        local key, label = row.key:lower(), row.label:lower()
        if key == want or label == want or (row.alias and row.alias:lower() == want) then return row end
        if key:sub(1, #want) == want or label:sub(1, #want) == want then
            found, count = row, count + 1
        end
    end
    return count == 1 and found or nil
end

Model.Group = Pick
Model.FindPreset = Pick

--------------------------------------------------------------------------------
-- Presets
--------------------------------------------------------------------------------

-- What a preset sets. Below 100% the resample filter becomes FSR; at 100% the filter is
-- left alone, since nothing is being upscaled.
function Model.Preset(preset, limits, fsr)
    local scale = Util.Clamp(preset.scale, limits.min, limits.max)
    local target = { RenderScale = scale }
    if scale < 1 - EPSILON then target.ResampleQuality = fsr end
    return target
end

-- The preset a render scale belongs to, or nil for a scale set by hand.
function Model.PresetOf(scale, presets, limits)
    if scale == nil then return nil end
    for _, preset in ipairs(presets) do
        if math.abs(Util.Clamp(preset.scale, limits.min, limits.max) - scale) < 0.005 then return preset end
    end
    return nil
end

--------------------------------------------------------------------------------
-- Lines of text
--------------------------------------------------------------------------------

-- A knob's name as it is shown, with the mark an experimental one carries.
-- `warn` is the colour code to put it in: the theme's, which reads on any ground.
function Model.Label(knob, warn)
    if knob.experimental then return knob.label .. " " .. (warn or "|cffff8040") .. "experimental|r" end
    return knob.label
end

Model.WARNING = {
    title = "Before you tune",
    body = "Some of these settings can crash the game.\n\n"
        .. "Anything marked |cffff8040experimental|r can crash your game, or leave it unable to draw the world. "
        .. "They depend on your graphics card and its driver, and the client itself calls some of them beta features.\n\n"
        .. "Keep a set that works before you try one: Revert returns to it. "
        .. "If the game will not start afterwards, delete WTF\\Config.wtf in the game folder and it starts with default settings.",
    skip = "Do not show this again",
    go = "I understand",
}

function Model.Line(knob, live, saved)
    local text = string.format("  %s |cff888888%s|r: %s", Model.Label(knob), knob.cvar, Model.Format(knob, live))
    if saved ~= nil and live ~= nil and not Model.Same(live, saved) then
        text = text .. string.format("  |cffffcc00kept: %s|r", Model.Format(knob, saved))
    end
    return text
end

local RESTART_HINT = {
    window = "A change here needs the window refreshed: /tuner restart.",
    gx = "A change here needs the graphics engine restarted: /tuner restart (the screen blinks).",
    client = "A change here needs the game restarted.",
}

function Model.RestartHint(need)
    return RESTART_HINT[need]
end

-- "render scale 67% (Crisp), 2 settings differ from the kept set."
function Model.Status(scaleText, preset, changed, goggles)
    local text = "render scale " .. scaleText
    if preset then text = text .. " (" .. preset.label .. ")" end
    local worn = goggles and (" " .. goggles .. " are on.") or ""
    if changed == 0 then
        return text .. ", everything as kept." .. worn
    end
    return string.format("%s, %d %s from the kept set.", text, changed,
        changed == 1 and "setting differs" or "settings differ") .. worn
end

-- The same, short enough for a title bar: "Upscaling 67% Crisp, 2 changed". It says which
-- row it is about: the Quality row has a word of its own for every level.
function Model.Brief(scaleText, preset, changed, goggles)
    local text = "Upscaling " .. scaleText
    if preset then text = text .. " " .. preset.label end
    if changed > 0 then text = text .. string.format(", %d changed", changed) end
    if goggles then text = text .. ", " .. goggles .. " on" end
    return text
end

--------------------------------------------------------------------------------
-- What the client will not take, and what is asked about first
--------------------------------------------------------------------------------

-- `unsupported(cvar, value)` is the client's own answer: a reason, or nil when the value
-- is fine. A choice or a toggle is locked when every value but the live one is refused;
-- the reason for the first of them is returned. A slider is never locked here: its
-- values are too many to ask about.
function Model.Locked(knob, live, unsupported)
    local values
    if knob.kind == "toggle" then
        values = { 0, 1 }
    elseif knob.kind == "choice" then
        values = {}
        for _, choice in ipairs(knob.choices) do values[#values + 1] = choice[1] end
    else
        return nil
    end
    local first
    for _, value in ipairs(values) do
        if not Model.Same(value, live) then
            local why = unsupported(knob.cvar, value)
            if not why then return nil end
            first = first or why
        end
    end
    return first
end

-- Turning an experimental knob on is confirmed first. Turning one off never is.
function Model.AsksFirst(knob, value)
    return knob.experimental == true and value ~= nil and not Model.Same(value, 0)
end

--------------------------------------------------------------------------------
-- Which knobs are in view
--------------------------------------------------------------------------------

-- Whether every word of `text` is somewhere in the knob's name, variable, help or group.
function Model.Matches(knob, text, groupLabel)
    local hay = (knob.label .. " " .. knob.cvar .. " " .. (knob.help or "") .. " " .. (groupLabel or "")):lower()
    for word in tostring(text or ""):lower():gmatch("%S+") do
        if not hay:find(word, 1, true) then return false end
    end
    return true
end

-- The knobs a view shows, in catalogue order. A view is one of
--     { search = "text" }      every knob matching the text, whatever its group
--     { changed = true }       every knob that differs from the saved set
--     { group = "key" }        the knobs of one group
-- and is tried in that order, so typing in the search box overrides the group picked.
function Model.View(knobs, view, live, saved, groups)
    local labels = {}
    for _, group in ipairs(groups or {}) do labels[group.key] = group.label end
    local search = Util.Trim(view.search or "")
    local out = {}
    for _, knob in ipairs(knobs) do
        local keep
        if search ~= "" then
            keep = Model.Matches(knob, search, labels[knob.group])
        elseif view.changed then
            keep = live[knob.cvar] ~= nil and saved[knob.cvar] ~= nil and not Model.Same(live[knob.cvar], saved[knob.cvar])
        else
            keep = knob.group == view.group
        end
        if keep then out[#out + 1] = knob end
    end
    return out
end

-- What a knob's tooltip says of its range: "33% to 200%", or the choices by name.
function Model.RangeText(knob)
    if knob.kind == "slider" then
        return Model.Format(knob, knob.reversed and knob.max or knob.min) .. " to "
            .. Model.Format(knob, knob.reversed and knob.min or knob.max)
    elseif knob.kind == "choice" then
        local names = {}
        for _, choice in ipairs(knob.choices) do names[#names + 1] = choice[2] end
        return table.concat(names, ", ")
    end
    return "on or off"
end

-- What a quality preset's extras (`also`) come to on this machine: { cvar = value } for
-- those the client will take, and the list of cvars it will not. `refused(cvar, value)`
-- says why not, or nothing; a machine without ray tracing is refused ray traced shadows.
function Model.AlsoWanted(preset, refused)
    local wanted, left = {}, {}
    for cvar, value in pairs(preset.also or {}) do
        if refused and refused(cvar, value) then
            left[#left + 1] = cvar
        else
            wanted[cvar] = value
        end
    end
    table.sort(left)
    return wanted, left
end

-- Whether every extra setting a quality preset turns on (`also`) is what it asks for in
-- `live`. A setting the client does not have, or will not take (`refused`, as above), is
-- not held against it, but a preset none of whose settings can be seen is not in force.
function Model.AlsoHeld(preset, live, refused)
    if not preset.also or not live then return false end
    local seen = 0
    for cvar, want in pairs(preset.also) do
        local have = live[cvar]
        if have ~= nil and not (refused and refused(cvar, want)) then
            if not Model.Same(want, have) then return false end
            seen = seen + 1
        end
    end
    return seen > 0
end

-- The overall quality preset the settings are at, or nil for a level in between. Presets
-- that turn extra settings on share the level they build on, so they are tried first and
-- count only while `live` holds those settings; without `live` they are skipped.
function Model.LevelOf(level, levels, live, refused)
    for index = #levels, 1, -1 do
        local preset = levels[index]
        if Model.Same(preset.level, level) and (not preset.also or Model.AlsoHeld(preset, live, refused)) then
            return preset
        end
    end
    return nil
end

-- The quality preset the client recommends for this machine: its default overall level
-- (`defaultLevel`), taken to the highest preset without extras at or below it. Returns the
-- preset, and whether its level is exactly the recommended one; nothing for no level.
function Model.Recommended(defaultLevel, levels)
    local level = tonumber(defaultLevel)
    if not level then return nil end
    local best
    for _, preset in ipairs(levels) do
        if not preset.also and preset.level <= level + 1e-9 and (not best or preset.level > best.level) then
            best = preset
        end
    end
    return best, best ~= nil and Model.Same(best.level, level)
end

-- The line under the rows when nothing is under the pointer: the usual hint, led by the
-- client's recommendation while the settings are at some other quality preset.
function Model.Hint(base, recommended, exact, current, defaultLevel)
    if not recommended or recommended == current then return base end
    local text = string.format("The game recommends quality level %d of 10 for this machine; %s (the bar under it) %s. ",
        math.floor(defaultLevel + 1.5), recommended.label, exact and "uses it" or "is the closest")
    return text .. base
end

-- What to say before Extreme when the frame rate is already low, or nil. `fps` of 0 is a
-- client that gave no reading.
function Model.ExtremeNote(fps, floor)
    if not fps or fps <= 0 or fps >= floor then return nil end
    return string.format("You are at %d fps now, and Extreme costs more.", math.floor(fps + 0.5))
end

--------------------------------------------------------------------------------
-- The frame rate check
--------------------------------------------------------------------------------

Model.CHECK = { low = 40, high = 100 }   -- fps under which to step down, and from which to step up

-- The middle reading of a list of numbers, or nil for none.
function Model.Median(list)
    if #list == 0 then return nil end
    local sorted = { unpack(list) }
    table.sort(sorted)
    local mid = math.floor((#sorted + 1) / 2)
    if #sorted % 2 == 1 then return sorted[mid] end
    return (sorted[mid] + sorted[mid + 1]) / 2
end

-- Whether a reading is the client's limit on the frame rate while the game is not in front
-- (useMaxFPSBk, maxFPSBk), not what the machine can do. The client gives an addon no way to
-- ask whether the window has focus, so a reading at or just over that limit is taken as not
-- measured: the limit is not always held to the frame.
function Model.BackgroundCapped(fps, live)
    local limit = live and tonumber(live.maxFPSBk)
    return live ~= nil and live.useMaxFPSBk == 1 and limit ~= nil and limit > 0 and fps <= limit * 1.2
end

-- Whether to run the check at login. It runs the first time RenderTuner is used and then
-- each time the player arrives at the client's defaults (as after "Client defaults"), not
-- on every login at defaults. `settings` holds check = "off" to say never, checked, and
-- checkedAtDefaults; `atDefaults` is whether the render scale and overall level are the
-- client's. Returns whether it is due, and the new checkedAtDefaults to keep.
function Model.CheckDue(settings, atDefaults)
    local due = settings.check ~= "off" and (settings.checked == nil
        or (atDefaults and settings.checkedAtDefaults ~= true))
    return due, atDefaults and (settings.checkedAtDefaults == true or due) or false
end

-- What a frame rate says to do. `scale` is the live render scale and `level` the quality
-- preset in force (nil for Extreme or a level in between). The step is one preset: down in
-- upscaling, or down in quality when upscaling is at its lowest, when the frame rate is
-- low; and up toward native, or up in quality, when there is room. Returns
-- { kind = "low" | "fine" | "high" | "held", fps, axis = "scale" | "level", preset } with no
-- axis or preset when there is nowhere to step. With vertical sync on (`vsync`) the game is
-- held to the screen's refresh rate, so a frame rate that is not low says nothing about
-- room: that is "held", with nothing to suggest.
function Model.Advise(fps, scale, level, presets, levels, limits, vsync)
    local function size(p) return Util.Clamp(p.scale, limits.min, limits.max) end
    local plain = {}
    for _, preset in ipairs(levels) do
        if not preset.also then plain[#plain + 1] = preset end
    end
    local function levelStep(by)
        for i, preset in ipairs(plain) do
            if preset == level then return plain[i + by] end
        end
    end
    local advice = { fps = fps, kind = "fine" }
    if vsync and fps >= Model.CHECK.low then
        advice.kind = "held"
    elseif fps < Model.CHECK.low then
        advice.kind = "low"
        local best
        for _, p in ipairs(presets) do
            if size(p) < scale - 0.005 and (not best or size(p) > size(best)) then best = p end
        end
        if best then advice.axis, advice.preset = "scale", best
        elseif levelStep(-1) then advice.axis, advice.preset = "level", levelStep(-1) end
    elseif fps >= Model.CHECK.high then
        advice.kind = "high"
        local best
        if scale < 1 - 0.005 then
            for _, p in ipairs(presets) do
                if size(p) > scale + 0.005 and (not best or size(p) < size(best)) then best = p end
            end
        end
        if best then advice.axis, advice.preset = "scale", best
        elseif levelStep(1) then advice.axis, advice.preset = "level", levelStep(1) end
    end
    return advice
end

-- The words for advice: a headline, the explanation, and the label of the button that
-- takes it (nil when there is nothing to take).
function Model.AdviseText(advice, limits)
    local head = string.format("Your frame rate is %d fps.", math.floor(advice.fps + 0.5))
    if advice.kind == "fine" then
        return head, "That is comfortable at these settings. Nothing needs changing.", nil
    end
    if advice.kind == "held" then
        return head, "Vertical sync is on, which holds the game to your screen's refresh rate, so this says "
            .. "little about what your machine can do. Turn it off (Latency and frame rate, in the panel) and "
            .. "check again to see how much room there is.", nil
    end
    local label = advice.preset and (advice.axis == "scale" and Model.PresetLabel(advice.preset, limits)
        or advice.preset.label)
    if advice.kind == "low" then
        if not label then
            return head, "That is low, and there is no lower preset to step down to. The panel has every "
                .. "setting if you want to go further.", nil
        end
        local why = advice.axis == "scale"
            and ("Drawing fewer pixels helps most: " .. label .. " upscaling is the next step down.")
            or ("Quality " .. label .. " is one step down.")
        return head, "That is low. " .. why, "Use " .. label
    end
    if not label then return head, "That leaves room, and the settings are at the top already.", nil end
    local why = advice.axis == "scale"
        and (label .. " draws more of the screen's pixels, for a sharper picture.")
        or ("Quality " .. label .. " is one step up.")
    return head, "That leaves room. " .. why, "Use " .. label
end

-- What Auto-set did, for the title bar and the chat: "Auto-set: Upscaling Balanced 58%, was
-- Native". `was` is the name of what it replaced, or nil when that had none (a custom level).
-- Nil when the advice took no step.
function Model.AutoLine(advice, was, limits)
    if not advice or not advice.preset then return nil end
    local scale = advice.axis == "scale"
    return string.format("Auto-set: %s %s%s", scale and "Upscaling" or "Quality",
        scale and Model.PresetLabel(advice.preset, limits) or advice.preset.label,
        was and (", was " .. was) or "")
end

-- The text on a preset's button in the upscaling row: its name and the share of the
-- screen's pixels it draws, as the client will take it.
function Model.PresetLabel(preset, limits)
    local scale = math.max(limits.min, math.min(limits.max, preset.scale))
    return string.format("%s %d%%", preset.label, math.floor(scale * 100 + 0.5))
end

-- What a player typed into a slider's value, as the variable's own number, or nil when
-- there is no number in it. The player writes what they read: "67" for a percentage
-- (as does "67%"; a bare fraction such as 0.67 is taken as it is), a level from 1 for a
-- quality level, and nits or frames for a unit.
function Model.ParseTyped(knob, text)
    local n = tonumber(tostring(text or ""):match("^%s*(-?%d*%.?%d+)"))
    if not n then return nil end
    local shown = n
    if knob.format == "percent" and (n > 1 or tostring(text):find("%%")) then shown = n / 100 end
    return Model.FromShown(knob, shown)
end
