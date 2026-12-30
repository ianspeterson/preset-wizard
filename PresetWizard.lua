-- PresetWizard.lua
-- Created by Ian Peterson
-- v1.3  2026-12-06
--   1.3: appearance clean-up. Gobo image appearances carry the Note
--        "PresetWizard gobo image" (older ones are recognised by a Gobos-pool
--        image at or above the appearance start). After Build and after
--        Remove fixture gobos, every such appearance that no object in any
--        data pool uses is deleted. A preset only reuses the plugin's own
--        appearances by name, never one of yours.
-- v1.2  2026-12-06
--   1.2: leans on the sMArt window: named channel sets first ("Heavy Frost",
--        "close", "narrow", "CW min"), then the single-point set at that end
--        of the range, physical values only where the profile has no set
--        (mid values, Diablo slowest rotation). Fixture gobos stacked with no
--        gaps, fixture types in group number order. "Remove fixture gobos"
--        clears the per-fixture gobo presets and their image appearances for
--        a new rig. Focus pool: Near / Far from the Focus1 parameter.
-- v1.1  2026-12-06
--   1.1: works from the group pool of the current data pool. Pick which
--        groups to build for (type groups are on by default, overlapping
--        groups off) and, per group, which presets: gobos, gobo opens, gobo
--        rotate, animation wheel, strobe, prism (and which prisms), prism
--        rotate, iris, frost, zoom. A fixture in two chosen groups gets both
--        groups' choices. New per-fixture gobos start at the next free slot
--        of the gobo pool unless a start number is typed in.
-- v1.0  2026-12-06
--   Replaces GoboFamilies. Reads the fixture types' channel functions and
--   channel sets (what the sMArt window shows) and builds starting-point
--   presets, stored Global (one value per fixture type):
--   Gobo pool (3)
--     top:  G1 / G2 / G1 + G2 Open, G<n> Stop / >> / >>> / << / <<< (rotation
--           only, every fixture type merged in), Animation Off / On / spins
--     then: one preset per gobo per fixture type ("Rivale Dot Line 11",
--           "Diablo G1-3" when the gobo has no real name), each wheel on a
--           new row, with the gobo's image as the preset appearance
--   Beam pool (5)
--     No Strobe / Slow / Mid / MAX / RND / Pulse Strobe / Shutter Closed,
--     Prism Off / Prism1 / Prism2 / Prism 1 + 2, Prism Stop / >> / >>> / << /
--     <<< (rotation only, every chosen prism that rotates), extra prism
--     inserts per fixture type, Iris Open / Mid / Narrow, Min / Mid / Max
--     Frost, Frost<n> Max
--   Focus pool (6)
--     Zoom only: Narrow, Narrow-Mid, Medium, Mid-Wide, Wide
--   Top presets merge into presets with the same name (below 1000, so the
--   Group A-H template blocks are left alone); missing ones are added at the
--   first free number. Values are physical where MA takes them (exact
--   rotation speeds, zoom degrees), with the sMArt channel set as fallback.

local pluginName, componentName, signalTable, myHandle = select(1, ...)

local VERSION = "1.3"
local AUTHOR  = "Ian Peterson"

-- =====================================================================
-- Settings
-- =====================================================================
local GOBO_POOL, BEAM_POOL, FOCUS_POOL = 3, 5, 6
local DEFAULT_APP_START  = 3101    -- first appearance for gobo images
local MERGE_LIMIT        = 1000    -- top presets are matched by name below this
local MAX_WHEEL          = 3       -- Gobo1..Gobo3
local MAX_PRISM          = 4
local LOG_FILE           = "PresetWizard_log.txt"   -- gma3_library, rewritten each run

local PREFIX = "[PresetWizard] "
local logLines = {}
local function log(msg)
    Printf("%s", PREFIX .. tostring(msg))
    logLines[#logLines + 1] = tostring(msg)
end
local function err(msg)
    ErrPrintf("%s", PREFIX .. tostring(msg))
    logLines[#logLines + 1] = "!! " .. tostring(msg)
end
local function cmd_ok(res)
    return res ~= nil and string.find(string.upper(tostring(res)), "OK") ~= nil
end
local failures = 0
-- quiet = a failure is expected to be retried another way
local function run(c, quiet)
    local r = Cmd(c)
    local ok = cmd_ok(r)
    logLines[#logLines + 1] = "   > " .. c .. "   [" .. tostring(r) .. "]"
    if not ok and not quiet then
        failures = failures + 1
        err("FAILED: " .. c .. "  (" .. tostring(r) .. ")")
    end
    return ok
end

-- ---------------------------------------------------------------------
-- Safe object access
-- ---------------------------------------------------------------------
local function get(o, f)
    if o == nil then return nil end
    local ok, v = pcall(function() return o[f] end)
    if ok then return v end
    return nil
end
local function count(o)
    if o == nil then return 0 end
    local ok, n = pcall(function() return o:Count() end)
    return (ok and tonumber(n)) or 0
end
local function child(o, i)
    if o == nil then return nil end
    local ok, c = pcall(function() return o[i] end)
    return ok and c or nil
end
local function str(v) if v == nil then return "" end return tostring(v) end
local function num(v) return tonumber(str(v)) end
local function trim(s) s = str(s):gsub("^%s+", ""):gsub("%s+$", "") return s end
local function key(s) return trim(s):lower() end
local function has(s, w) return str(s):find(w, 1, true) ~= nil end
local function truthy(v)
    local s = str(v):lower()
    return v == true or s == "true" or s == "yes" or s == "1"
end
local function clean(s)  -- safe inside "..." on the command line
    s = trim(str(s):gsub('"', "'"):gsub("%s+", " "))
    return s
end
local function addr(o)
    if o == nil or type(o) ~= "userdata" then return nil end
    local ok, a = pcall(function() return o:ToAddr() end)
    if ok and a and a ~= "" then return a end
    return nil
end

local function lib_file(name)
    local ok, lib = pcall(function() return GetPath(Enums.PathType.Library) end)
    if not ok or not lib then return nil end
    local sep = (GetPathSeparator and GetPathSeparator()) or "/"
    return lib .. sep .. name
end
local function write_log()
    local p = lib_file(LOG_FILE)
    if not p then return end
    local f = io.open(p, "w")
    if not f then return end
    f:write(table.concat(logLines, "\n"), "\n")
    f:close()
    Printf("%s", PREFIX .. "log written to " .. p)
end

-- =====================================================================
-- Patch walk: fixtures grouped by fixture type + DMX mode
-- =====================================================================
local function collect_groups()
    local groups, order, seenFid = {}, {}, {}
    local function add(fx)
        local fid = num(get(fx, "FID"))
        if not fid or fid <= 0 or seenFid[fid] then return end
        local ft, mode = get(fx, "FIXTURETYPE"), get(fx, "MODEDIRECT")
        if ft == nil or mode == nil or type(ft) == "string" then return end
        local ftName = str(get(ft, "Name"))
        local k = str(get(ft, "No")) .. "|" .. ftName .. "|" .. str(get(mode, "Name"))
        local g = groups[k]
        if not g then
            g = { key = k, ft = ft, ftNo = str(get(ft, "No")), ftName = ftName, mode = mode,
                  modeName = str(get(mode, "Name")), fids = {} }
            groups[k] = g
            order[#order + 1] = g
        end
        seenFid[fid] = true
        g.fids[#g.fids + 1] = fid
    end
    local function visit(fx, depth)
        local ft = get(fx, "FIXTURETYPE")
        if ft == nil or type(ft) == "string" then return end
        local name = str(get(ft, "Name")):lower()
        -- "Grouping" = hand-built parent rows; "GroupObject" = rows from an MVR merge
        if name == "grouping" or name == "groupobject" then
            if depth < 8 then for i = 1, count(fx) do visit(child(fx, i), depth + 1) end end
            return
        end
        if name == "universal" then return end
        add(fx)
    end
    local stages = get(Patch(), "Stages")
    for s = 1, count(stages) do
        local fixtures = get(child(stages, s), "Fixtures")
        for i = 1, count(fixtures) do visit(child(fixtures, i), 0) end
    end
    for _, g in ipairs(order) do table.sort(g.fids) end
    return order
end

local function fid_list(fids)
    local parts, i = {}, 1
    while i <= #fids do
        local a, j = fids[i], i
        while j < #fids and fids[j + 1] == fids[j] + 1 do j = j + 1 end
        if j > i then parts[#parts + 1] = string.format("%d Thru %d", a, fids[j])
        else parts[#parts + 1] = tostring(a) end
        i = j + 1
    end
    return "Fixture " .. table.concat(parts, " + ")
end

-- "Vortex 4 IAN" -> "Vortex 4", "Robin MegaPointe" -> "MegaPointe"
local function short_name(ftName)
    local s = trim(ftName)
    s = s:gsub("[%s_%-]+[Ii][Aa][Nn]$", ""):gsub("^Robin ", ""):gsub("^Elation ", ""):gsub("^Martin ", "")
    s = s:gsub(" Profile$", "")
    return trim(s)
end

-- =====================================================================
-- Fixture type analysis
-- =====================================================================
-- Channel sets MA lists in the sMArt window: named and not "No Feature"
local function listed(cs)
    local k = key(get(cs, "Name"))
    return k ~= "" and k ~= "no feature"
end

-- Every channel function of the mode, with:
--   attr      the function's attribute ("Gobo1PosRotate")
--   chanAttr  the encoder's attribute ("Gobo1Pos")
--   sets      listed channel sets with their sMArt number on the DMX channel
--   lo / hi   physical range of the function
local function read_functions(mode)
    local out = {}
    local chans = child(mode, 1)  -- DMXChannels
    for c = 1, count(chans) do
        local ch = child(chans, c)
        local funcs = {}
        for l = 1, count(ch) do
            local lc = child(ch, l)
            for f = 1, count(lc) do funcs[#funcs + 1] = child(lc, f) end
        end
        local chanAttr = str(get(ch, "Name")):match("_([^_]+)$") or ""
        if chanAttr == "" then chanAttr = str(get(child(ch, 1), "ATTRIBUTE")) end
        local chanNames = {}
        for _, cf in ipairs(funcs) do
            for s = 1, count(cf) do
                local cs = child(cf, s)
                if listed(cs) then
                    local k = key(get(cs, "Name"))
                    chanNames[k] = (chanNames[k] or 0) + 1
                end
            end
        end
        local offset = 0
        for _, cf in ipairs(funcs) do
            local pf, pt = num(get(cf, "PHYSICALFROM")), num(get(cf, "PHYSICALTO"))
            local fe = { cf = cf, attr = str(get(cf, "ATTRIBUTE")), chanAttr = chanAttr,
                         chanNames = chanNames, sets = {} }
            if pf and pt then fe.lo, fe.hi, fe.pf, fe.pt = math.min(pf, pt), math.max(pf, pt), pf, pt end
            for s = 1, count(cf) do
                local cs = child(cf, s)
                if listed(cs) then
                    offset = offset + 1
                    local st = { cs = cs, name = trim(get(cs, "Name")), index = offset,
                                 dmxFrom = num(get(cs, "DMXFROM")), dmxTo = num(get(cs, "DMXTO")) }
                    if truthy(get(cs, "HASPHYSICAL")) then
                        st.pf, st.pt = num(get(cs, "PHYSICALFROM")), num(get(cs, "PHYSICALTO"))
                    end
                    fe.sets[#fe.sets + 1] = st
                end
            end
            out[#out + 1] = fe
        end
    end
    return out
end

-- A channel set reference on the encoder attribute: its name when unique on
-- the DMX channel, else the number the sMArt window shows for it
local function set_try(fe, st)
    local ref
    if (fe.chanNames[key(st.name)] or 0) == 1 and not has(st.name, '"') then
        ref = 'ChannelSet "' .. st.name .. '"'
    else
        ref = "ChannelSet " .. tostring(st.index)
    end
    return { attr = fe.chanAttr, val = ref }
end

-- A physical value on the function's own attribute. MA refuses a value right
-- on the range end (StrobeRandom At 0.5 failed, At 10 worked), so pull it 0.2%
-- inside.
local function fmt(v)
    local s = string.format("%.5f", v):gsub("0+$", ""):gsub("%.$", "")
    if s == "-0" then s = "0" end
    return s
end
local function phys_try(fe, v)
    if not fe.lo or not v then return nil end
    local span = fe.hi - fe.lo
    if span <= 0 then return nil end
    local eps = span * 0.002
    if v < fe.lo + eps then v = fe.lo + eps end
    if v > fe.hi - eps then v = fe.hi - eps end
    return { attr = fe.attr, val = fmt(v) }
end

local function tries(...)
    -- not ipairs: it stops at the first nil, and a missing channel set
    -- comes first now
    local t, args = {}, table.pack(...)
    for i = 1, args.n do if args[i] then t[#t + 1] = args[i] end end
    if #t == 0 then return nil end
    return t
end

local function funcs_with(g, attr)
    local out = {}
    for _, fe in ipairs(g.funcs) do if fe.attr == attr then out[#out + 1] = fe end end
    return out
end
local function funcs_matching(g, pattern)
    local out = {}
    for _, fe in ipairs(g.funcs) do if fe.attr:match(pattern) then out[#out + 1] = fe end end
    return out
end
-- first set whose name contains one of the words
local function find_set(fe, words)
    for _, st in ipairs(fe.sets) do
        local k = key(st.name)
        for _, w in ipairs(words) do if has(k, w) then return st end end
    end
    return nil
end
local function is_open_name(s)
    local k = key(s)
    return k == "open" or k == "off" or k == "out" or has(k, "open") or k == "no prism" or k == "empty"
end

-- The sMArt window's set at one end of a function ("low" / "high" DMX), but
-- only a single-point set sitting at that end ("max Frost", "Heavy Frost",
-- "near"), never a range set that happens to come first or last.
local POINT = 65793 * 2   -- two 8-bit steps in MA's 24-bit DMX
local function dmx_end_set(fe, which)
    local best
    for _, st in ipairs(fe.sets) do
        if st.dmxFrom and st.dmxTo and (st.dmxTo - st.dmxFrom) <= POINT then
            if not best then best = st
            elseif which == "low" and st.dmxFrom < best.dmxFrom then best = st
            elseif which == "high" and st.dmxTo > best.dmxTo then best = st end
        end
    end
    if not best then return nil end
    -- it must really be the end: no other listed set beyond it
    for _, st in ipairs(fe.sets) do
        if st ~= best and st.dmxFrom then
            if which == "low" and st.dmxFrom < best.dmxFrom then return nil end
            if which == "high" and st.dmxTo and st.dmxTo > best.dmxTo then return nil end
        end
    end
    return best
end
-- which DMX end holds the physical low / high of the function
local function phys_end(fe, toward)
    if not fe.pf then return nil end
    local lowIsLo = fe.pf <= fe.pt
    if toward == "lo" then return lowIsLo and "low" or "high" end
    return lowIsLo and "high" or "low"
end

-- ---------------------------------------------------------------------
-- Rotation: Stop / >> slowest / >>> fastest / << / <<<
-- Physical speeds on the rotate function's attribute (Gobo1PosRotate At
-- -0.1047 landed exactly on the Rivale's "CW min"); channel sets by name as
-- the fallback (Rivale AnimationWheelSpin is refused by name).
-- Direction comes from set names where they say it (Rivale gobo CW is
-- negative, Rivale prism CW is positive), else positive = CW (Diablo ">>>").
-- ---------------------------------------------------------------------
local function rotation(fes)
    if #fes == 0 then return nil end
    local cwSign
    for _, fe in ipairs(fes) do
        for _, st in ipairs(fe.sets) do
            local v = st.pf or st.pt
            if v and v ~= 0 and not cwSign then
                local k = key(st.name)
                if has(k, "ccw") or has(k, "<") then cwSign = (v > 0) and -1 or 1
                elseif has(k, "cw") or has(k, ">") then cwSign = (v > 0) and 1 or -1 end
            end
        end
    end
    cwSign = cwSign or 1

    local r = {}
    for _, dir in ipairs({ "cw", "ccw" }) do
        local s = (dir == "cw") and cwSign or -cwSign
        local fast, fastFe, slow, slowFe
        for _, fe in ipairs(fes) do
            if fe.lo then
                for _, v in ipairs({ fe.lo, fe.hi }) do
                    local a = v * s
                    if a > 0 then
                        if not fast or a > fast then fast, fastFe = a, fe end
                        if not slow or a < slow then slow, slowFe = a, fe end
                    end
                end
                for _, st in ipairs(fe.sets) do
                    for _, v in ipairs({ st.pf or 0, st.pt or 0 }) do
                        local a = v * s
                        if a > 0 and (not slow or a < slow) then slow, slowFe = a, fe end
                    end
                end
            end
        end
        -- channel set fallbacks by name
        local fbFast, fbSlow
        for _, fe in ipairs(fes) do
            for _, st in ipairs(fe.sets) do
                local k = key(st.name)
                local isCcw = has(k, "ccw") or k:match("^<+$")
                local isCw = (not isCcw) and (has(k, "cw") or k:match("^>+$"))
                if (dir == "cw" and isCw) or (dir == "ccw" and isCcw) then
                    if has(k, "max") or has(k, "fast") or k:match("^[<>][<>][<>]$") then fbFast = fbFast or set_try(fe, st) end
                    if has(k, "min") or has(k, "slow") then fbSlow = fbSlow or set_try(fe, st) end
                end
            end
        end
        -- the fixture's own sMArt sets first ("CW min", ">>>"); a physical
        -- speed only where the profile has no set for it (Diablo slowest)
        if fast then
            if not slow or slow >= fast then slow, slowFe = fast * 0.05, fastFe end
            r[dir .. "_fast"] = tries(fbFast, phys_try(fastFe, fast * s))
            r[dir .. "_slow"] = tries(fbSlow, phys_try(slowFe, slow * s))
        else
            r[dir .. "_fast"] = tries(fbFast)
            r[dir .. "_slow"] = tries(fbSlow or fbFast)
        end
    end
    -- stop: a set named stop, else physical 0 inside a range that holds it
    local stopSet, zeroFe
    for _, fe in ipairs(fes) do
        local st = find_set(fe, { "stop", "pause" })
        if st and not stopSet then stopSet = set_try(fe, st) end
        if fe.lo and fe.lo < 0 and fe.hi > 0 and not zeroFe then zeroFe = fe end
    end
    r.stop = tries(stopSet, zeroFe and { attr = zeroFe.attr, val = "0" } or nil)
    r.uiAttr = fes[1].chanAttr
    if not (r.stop or r.cw_fast or r.ccw_fast) then return nil end
    return r
end

local function analyse_group(g)
    g.funcs = read_functions(g.mode)
    g.gobo, g.prism, g.rot = {}, {}, {}

    -- gobo wheels: the GoboN select function, one entry per wheel slot
    for n = 1, MAX_WHEEL do
        local fe = funcs_with(g, "Gobo" .. n)[1]
        if fe then
            local wheel = get(fe.cf, "WHEEL")
            local entry = { fe = fe, open = nil, gobos = {} }
            local seenSlot, seenName = {}, {}
            for _, st in ipairs(fe.sets) do
                local slotNo = num(get(st.cs, "WHEELSLOTINDEX"))
                local slot = (slotNo and wheel and type(wheel) ~= "string") and child(wheel, slotNo) or nil
                local media = str(get(slot, "MEDIAFILENAME"))
                local slotName = trim(get(slot, "Name"))
                local dupe = (slotNo and seenSlot[slotNo]) or (not slotNo and seenName[key(st.name)])
                if slotNo then seenSlot[slotNo] = true end
                seenName[key(st.name)] = true
                if not dupe then
                    if media == "" and (is_open_name(st.name) or is_open_name(slotName)) then
                        entry.open = entry.open or st
                    else
                        local img = get(slot, "IMAGE")
                        entry.gobos[#entry.gobos + 1] = { st = st, slotNo = slotNo, slotName = slotName,
                            image = (type(img) == "userdata") and addr(img) or nil }
                    end
                end
            end
            g.gobo[n] = entry
        end
        local rot = rotation(funcs_with(g, "Gobo" .. n .. "PosRotate"))
        if rot then g.rot["Gobo" .. n] = rot end
    end

    -- prisms
    for n = 1, MAX_PRISM do
        local fe = funcs_with(g, "Prism" .. n)[1]
        if fe then
            local entry = { fe = fe, open = nil, ins = {} }
            for _, st in ipairs(fe.sets) do
                if is_open_name(st.name) then entry.open = entry.open or st
                else entry.ins[#entry.ins + 1] = st end
            end
            -- Diablo: "open" is a slot of the effect wheel's select function on
            -- the same DMX channel, not of the Prism1 function
            if not entry.open then
                for _, other in ipairs(g.funcs) do
                    if other.chanAttr == fe.chanAttr and other ~= fe then
                        for _, st in ipairs(other.sets) do
                            if is_open_name(st.name) and not entry.open then
                                entry.open, entry.openFe = st, other
                            end
                        end
                    end
                end
            end
            g.prism[n] = entry
        end
        local rot = rotation(funcs_with(g, "Prism" .. n .. "PosRotate"))
        if rot then g.rot["Prism" .. n] = rot end
    end

    -- animation wheel: select function(s) and spin function(s)
    local sel = {}
    for _, fe in ipairs(g.funcs) do
        local a = fe.attr:lower()
        if (a:match("^animationwheel%d*$") or a == "animationwheelselect") then sel[#sel + 1] = fe end
    end
    g.animSel = sel
    local spin = funcs_matching(g, "^AnimationWheel%d*PosRotate$")
    for _, fe in ipairs(funcs_matching(g, "^Animation.*Spin$")) do spin[#spin + 1] = fe end
    local rot = rotation(spin)
    if rot then g.rot.Anim = rot end
end

-- =====================================================================
-- Groups: which fixtures, and which presets for them
-- =====================================================================
-- Preset categories a group can opt into
local CATS = {
    { k = "gobos",     name = "Gobos (one per gobo)" },
    { k = "opens",     name = "Gobo opens" },
    { k = "gobospin",  name = "Gobo rotate" },
    { k = "anim",      name = "Animation wheel" },
    { k = "strobe",    name = "Strobe / shutter" },
    { k = "prism",     name = "Prism" },
    { k = "prismspin", name = "Prism rotate" },
    { k = "iris",      name = "Iris" },
    { k = "frost",     name = "Frost" },
    { k = "zoom",      name = "Zoom" },
    { k = "focus",     name = "Focus near / far" },
}

-- what a fixture type / mode can do, by category
local function unit_has(g)
    local h = {}
    for n = 1, MAX_WHEEL do
        local e = g.gobo[n]
        if e and #e.gobos > 0 then h.gobos = true end
        if e and e.open then h.opens = true end
        if g.rot["Gobo" .. n] then h.gobospin = true end
    end
    if #g.animSel > 0 or g.rot.Anim then h.anim = true end
    if #funcs_with(g, "Shutter1") > 0 or #funcs_with(g, "Shutter1Strobe") > 0 then h.strobe = true end
    for n = 1, MAX_PRISM do
        if g.prism[n] then h.prism = true end
        if g.rot["Prism" .. n] then h.prismspin = true end
    end
    if #funcs_with(g, "Iris") > 0 then h.iris = true end
    for n = 1, 3 do if #funcs_with(g, "Frost" .. n) > 0 then h.frost = true end end
    if #funcs_with(g, "Zoom") > 0 then h.zoom = true end
    if #funcs_with(g, "Focus1") > 0 then h.focus = true end
    return h
end

-- Every group in the current data pool whose fixtures can take a preset.
-- Members are read by selecting the group (the group object only stores a
-- selection); subfixtures are traced up to the fixture that has the FID.
local function scan_groups(unitOfFid)
    local out = {}
    local ok, gp = pcall(function() return DataPool().Groups end)
    if not ok or not gp then return out end
    local list = {}
    local okc, ch = pcall(function() return gp:Children() end)
    if okc and type(ch) == "table" then list = ch end
    for _, grp in ipairs(list) do
        local no = num(get(grp, "No"))
        Cmd("ClearSelection")
        Cmd("Group " .. tostring(no))
        local fids, seen, typeNames, typeSeen = {}, {}, {}, {}
        local idx = SelectionFirst()
        local guard = 0
        while idx and guard < 20000 do
            guard = guard + 1
            local fx = GetSubfixture(idx)
            local d = 0
            while fx and num(get(fx, "FID")) == nil and d < 6 do
                local okp, par = pcall(function() return fx:Parent() end)
                fx = okp and par or nil
                d = d + 1
            end
            local fid = fx and num(get(fx, "FID"))
            if fid and unitOfFid[fid] and not seen[fid] then
                seen[fid] = true
                fids[#fids + 1] = fid
                local u = unitOfFid[fid]
                if not typeSeen[u.ftName] then typeSeen[u.ftName] = true; typeNames[#typeNames + 1] = short_name(u.ftName) end
            end
            idx = SelectionNext(idx)
        end
        if #fids > 0 then
            table.sort(fids)
            local has, prismMax = {}, 0
            for _, fid in ipairs(fids) do
                local u = unitOfFid[fid]
                for k in pairs(u.has) do has[k] = true end
                for n = 1, MAX_PRISM do if u.prism[n] and n > prismMax then prismMax = n end end
            end
            if next(has) then
                local G = { no = no, name = trim(get(grp, "Name")), fids = fids, types = typeNames,
                            has = has, prismMax = prismMax, on = false, cats = {}, prisms = {} }
                for _, c in ipairs(CATS) do G.cats[c.k] = has[c.k] == true end
                for n = 1, prismMax do G.prisms[n] = (n <= 2) end
                out[#out + 1] = G
            end
        end
    end
    Cmd("ClearSelection")
    -- default: a group is on when it adds fixtures no earlier group covered
    -- and holds one fixture type (the type groups), so overlapping groups
    -- like "all rivales" or template blocks start off
    local covered = {}
    for _, G in ipairs(out) do
        local new = false
        for _, fid in ipairs(G.fids) do if not covered[fid] then new = true end end
        G.on = new and #G.types == 1
        if G.on then for _, fid in ipairs(G.fids) do covered[fid] = true end end
    end
    return out
end

local function group_line(G)
    return string.format("%s %d %s  (%d fx: %s)", G.on and "[x]" or "[  ]", G.no, G.name, #G.fids,
        table.concat(G.types, ", "))
end

local function cat_summary(G)
    local t = {}
    for _, c in ipairs(CATS) do if G.has[c.k] and G.cats[c.k] then t[#t + 1] = c.name:gsub(" %(.*%)", "") end end
    if G.has.prism and G.cats.prism then
        local ps = {}
        for n = 1, G.prismMax do if G.prisms[n] then ps[#ps + 1] = tostring(n) end end
        t[#t + 1] = "prisms " .. (#ps > 0 and table.concat(ps, "+") or "none")
    end
    return table.concat(t, ", ")
end

-- PopupInput toggle list: pick it again to flip it; Done closes
local function pick_groups(display_handle, list)
    while true do
        local items, action = {}, {}
        local function add(label, act)
            while action[label] ~= nil do label = label .. " " end
            items[#items + 1] = label
            action[label] = act
        end
        add("-- Done --", { done = true })
        add("-- All on --", { all = true })
        add("-- All off --", { none = true })
        for _, G in ipairs(list) do add(group_line(G), { g = G }) end
        local ok, idx, value = pcall(PopupInput, { title = "Preset Wizard: groups (pick to toggle)", caller = display_handle, items = items })
        if not ok then err("PopupInput failed: " .. tostring(idx)) return end
        local act = value and action[value] or (idx and items[idx] and action[items[idx]])
        if act == nil or act.done then return end
        if act.all then for _, G in ipairs(list) do G.on = true end end
        if act.none then for _, G in ipairs(list) do G.on = false end end
        if act.g then act.g.on = not act.g.on end
    end
end

-- per-group preset choices; "Apply to all groups" copies them to every
-- chosen group (only the categories those groups' fixtures can do)
local function edit_group(G, list)
    local states = {}
    for _, c in ipairs(CATS) do
        if G.has[c.k] then states[#states + 1] = { name = c.name, state = G.cats[c.k] } end
    end
    for n = 1, G.prismMax do states[#states + 1] = { name = "Use prism " .. n, state = G.prisms[n] } end
    local res = MessageBox({
        title = string.format("Group %d %s", G.no, G.name),
        message = string.format("%d fixtures: %s\n\nPresets to build for this group:", #G.fids, table.concat(G.types, ", ")),
        message_align_h = Enums.AlignmentH.Left,
        commands = {
            { value = 1, name = "OK" },
            { value = 2, name = "OK + apply to all groups" },
            { value = 0, name = "Cancel" },
        },
        states = states,
    })
    if not res or res.result == 0 or not res.states then return end
    for _, c in ipairs(CATS) do
        local v = res.states[c.name]
        if v ~= nil then G.cats[c.k] = truthy(v) end
    end
    for n = 1, G.prismMax do
        local v = res.states["Use prism " .. n]
        if v ~= nil then G.prisms[n] = truthy(v) end
    end
    if res.result == 2 then
        for _, o in ipairs(list) do
            if o ~= G and o.on then
                for _, c in ipairs(CATS) do if o.has[c.k] then o.cats[c.k] = G.cats[c.k] end end
                for n = 1, o.prismMax do o.prisms[n] = G.prisms[n] or (n > G.prismMax and n <= 2) end
            end
        end
    end
end

local function pick_group_to_edit(display_handle, list)
    local items, action = {}, {}
    local function add(label, act)
        while action[label] ~= nil do label = label .. " " end
        items[#items + 1] = label
        action[label] = act
    end
    add("-- Back --", { back = true })
    for _, G in ipairs(list) do
        if G.on then add(string.format("%d %s: %s", G.no, G.name, cat_summary(G)), { g = G }) end
    end
    local ok, idx, value = pcall(PopupInput, { title = "Preset Wizard: presets per group", caller = display_handle, items = items })
    if not ok then err("PopupInput failed: " .. tostring(idx)) return nil end
    local act = value and action[value] or (idx and items[idx] and action[items[idx]])
    return act and act.g or nil
end

-- Spread the chosen groups' choices onto the fixture types: each unit gets,
-- per category, the fixtures whose group asked for it (a fixture in two
-- groups gets the union).
local function apply_choices(units, list)
    for _, u in ipairs(units) do u.cats, u.prismFids = {}, {} end
    local fidCats, fidPrism, fidOrder = {}, {}, {}
    for _, G in ipairs(list) do
        if G.on then
            for _, fid in ipairs(G.fids) do
                if G.cats.gobos and (not fidOrder[fid] or G.no < fidOrder[fid]) then fidOrder[fid] = G.no end
                fidCats[fid] = fidCats[fid] or {}
                fidPrism[fid] = fidPrism[fid] or {}
                for _, c in ipairs(CATS) do if G.cats[c.k] then fidCats[fid][c.k] = true end end
                for n = 1, G.prismMax do if G.prisms[n] then fidPrism[fid][n] = true end end
            end
        end
    end
    for _, u in ipairs(units) do
        u.gOrder = math.huge   -- lowest chosen group asking for its gobos
        for _, fid in ipairs(u.fids) do
            if fidOrder[fid] and fidOrder[fid] < u.gOrder then u.gOrder = fidOrder[fid] end
            local fc = fidCats[fid]
            if fc then
                for k in pairs(fc) do
                    u.cats[k] = u.cats[k] or {}
                    table.insert(u.cats[k], fid)
                end
                for n in pairs(fidPrism[fid]) do
                    u.prismFids[n] = u.prismFids[n] or {}
                    table.insert(u.prismFids[n], fid)
                end
            end
        end
    end
end

-- =====================================================================
-- Planning
-- =====================================================================
-- preset = { pool, name, aliases, note, kind = "top"|"fixture"|"extra", items,
--            image }
-- item   = { g, fids, tries = { {attr, val}, ... }, label }
local function new_plan()
    local P = { list = {}, byKey = {} }
    function P.preset(k, pool, name, note, opts)
        local p = P.byKey[k]
        if not p then
            opts = opts or {}
            p = { key = k, pool = pool, name = name, note = note or name, aliases = opts.aliases or {},
                  kind = opts.kind or "top", image = opts.image, items = {}, used = {} }
            P.byKey[k] = p
            P.list[#P.list + 1] = p
        end
        return p
    end
    -- one value per fixture type and attribute in a preset
    function P.add(p, g, fids, t, label, slot)
        if not p or not t or not fids or #fids == 0 then return false end
        local uk = g.key .. "|" .. (slot or t[1].attr)
        if p.used[uk] then return false end
        p.used[uk] = true
        p.items[#p.items + 1] = { g = g, fids = fids, tries = t, label = label or "" }
        return true
    end
    return P
end

local SPINS = {
    { suffix = "Stop", which = "stop",     note = "rotation stop" },
    { suffix = ">>",   which = "cw_slow",  note = "rotation CW slowest" },
    { suffix = ">>>",  which = "cw_fast",  note = "rotation CW fastest" },
    { suffix = "<<",   which = "ccw_slow", note = "rotation CCW slowest" },
    { suffix = "<<<",  which = "ccw_fast", note = "rotation CCW fastest" },
}
-- spellings already in Ian's beam pool
local function prism_aliases(nm)
    return { (nm:gsub("^Prism", "Prisim")) }
end

local GENERIC = { "^gobo[%s%d%-%._]*$", "^slot[%s%d]*$", "^wheel slot[%s%d]*$", "^g%d[%s%-%d]*$", "^pos[%s%d]*$", "^%d+$" }
local function generic_name(s)
    local k = key(s)
    if k == "" then return true end
    for _, p in ipairs(GENERIC) do if k:match(p) then return true end end
    return false
end
-- "Rivale Dot Line 11", or wheel + slot when the gobo has no real name
local function gobo_label(g, n, i, gb)
    local nm = gb.st.name
    if generic_name(nm) then nm = gb.slotName end
    if generic_name(nm) then nm = string.format("G%d-%d", n, i) end
    return clean(short_name(g.ftName) .. " " .. nm)
end

local ZOOMS = {
    { k = "narrow", name = "Narrow",     f = 0.0 },
    { k = "nm",     name = "Narrow-Mid", f = 0.25 },
    { k = "mid",    name = "Medium",     f = 0.5 },
    { k = "mw",     name = "Mid-Wide",   f = 0.75 },
    { k = "wide",   name = "Wide",       f = 1.0 },
}

local function build_plan(units, opts)
    local P = new_plan()
    local preset, add = P.preset, P.add

    -- ---------------- top presets, in pool order ----------------
    local maxWheel, maxRotWheel, maxPrism = 0, 0, 0
    for _, g in ipairs(units) do
        for n = 1, MAX_WHEEL do
            if g.gobo[n] and g.cats.opens and n > maxWheel then maxWheel = n end
            if g.rot["Gobo" .. n] and g.cats.gobospin and n > maxRotWheel then maxRotWheel = n end
        end
        for n in pairs(g.prismFids) do if n > maxPrism then maxPrism = n end end
    end
    for n = 1, math.max(2, maxWheel) do
        preset("open" .. n, GOBO_POOL, "G" .. n .. " Open", "Gobo " .. n .. " open")
    end
    preset("open12", GOBO_POOL, "G1 + G2 Open", "Gobo 1 and 2 open")
    for n = 1, math.max(2, maxRotWheel) do
        for _, sp in ipairs(SPINS) do
            preset("spin|Gobo" .. n .. "|" .. sp.which, GOBO_POOL, "G" .. n .. " " .. sp.suffix,
                "Gobo " .. n .. " " .. sp.note .. " (rotation only)")
        end
    end
    preset("anim|off", GOBO_POOL, "Animation Off", "Animation wheel out")
    preset("anim|on", GOBO_POOL, "Animation On", "Animation wheel in")
    for _, sp in ipairs(SPINS) do
        preset("spin|Anim|" .. sp.which, GOBO_POOL, "Animation " .. sp.suffix, "Animation wheel " .. sp.note)
    end

    local BEAM = {
        { k = "nostrobe", name = "No Strobe",      note = "Shutter open, no strobe" },
        { k = "slow",     name = "Slow Strobe",    note = "Strobe slowest" },
        { k = "mid",      name = "Mid Strobe",     note = "Strobe half speed" },
        { k = "max",      name = "MAX Strobe",     note = "Strobe fastest" },
        { k = "rnd",      name = "RND Strobe",     note = "Random strobe fastest" },
        { k = "pulse",    name = "Pulse Strobe",   note = "Pulse strobe half speed" },
        { k = "closed",   name = "Shutter Closed", note = "Shutter closed" },
    }
    for _, b in ipairs(BEAM) do preset("beam|" .. b.k, BEAM_POOL, b.name, b.note) end
    preset("prism|off", BEAM_POOL, "Prism Off", "Chosen prisms out", { aliases = { "Prisim Off" } })
    for n = 1, math.max(2, maxPrism) do
        preset("prism|" .. n, BEAM_POOL, "Prism" .. n, "Prism " .. n .. " in",
            { aliases = { "Prism " .. n, "Prisim " .. n, "Prisim" .. n } })
    end
    preset("prism|12", BEAM_POOL, "Prism 1 + 2", "Prism 1 and 2 in", { aliases = { "Prism1 + Prism2" } })
    for _, sp in ipairs(SPINS) do
        local nm = "Prism " .. sp.suffix
        preset("spin|Prism|" .. sp.which, BEAM_POOL, nm, "Prism " .. sp.note .. " (rotation only, all chosen prisms)",
            { aliases = prism_aliases(nm) })
    end
    preset("iris|open", BEAM_POOL, "Iris Open", "Iris fully open")
    preset("iris|mid", BEAM_POOL, "Iris Mid", "Iris half")
    preset("iris|narrow", BEAM_POOL, "Iris Narrow", "Iris closed down")
    preset("frost|min", BEAM_POOL, "Min Frost", "All frost out")
    preset("frost|mid", BEAM_POOL, "Mid Frost", "All frost half")
    preset("frost|max", BEAM_POOL, "Max Frost", "All frost full")
    for n = 1, 3 do preset("frost|" .. n, BEAM_POOL, "Frost" .. n .. " Max", "Frost " .. n .. " full, others untouched") end
    for _, z in ipairs(ZOOMS) do
        preset("zoom|" .. z.k, FOCUS_POOL, z.name, "Zoom " .. z.name:lower() .. " (" .. math.floor(z.f * 100) .. "% of each fixture's range)")
    end
    preset("focus|near", FOCUS_POOL, "Near", "Focus near")
    preset("focus|far", FOCUS_POOL, "Far", "Focus far")

    -- ---------------- fill per fixture type ----------------
    local function fill_spins(g, fids, base, presetBase, labelPrefix)
        local r = g.rot[base]
        if not r then return end
        for _, sp in ipairs(SPINS) do
            add(P.byKey["spin|" .. presetBase .. "|" .. sp.which], g, fids, r[sp.which], (labelPrefix or "") .. sp.suffix)
        end
    end
    -- A point in a function's physical range (0 = low, 1 = high), sMArt
    -- window first: a set named for it ("Heavy Frost", "close", "narrow"),
    -- then for 0 / 1 the single-point set at that end of the range; the
    -- physical value only when the profile has no set there (mid values).
    local function frac(fe, f, words)
        local st = words and find_set(fe, words) or nil
        if not st and (f == 0 or f == 1) then
            local e = phys_end(fe, f == 0 and "lo" or "hi")
            if e then st = dmx_end_set(fe, e) end
        end
        local v = fe.lo and (fe.lo + (fe.hi - fe.lo) * f) or nil
        return tries(st and set_try(fe, st) or nil, phys_try(fe, v))
    end
    -- a DMX end ("low" / "high"): named set, end set, then physical
    local function dmx_end(fe, which, words)
        local st = (words and find_set(fe, words)) or dmx_end_set(fe, which)
        local v
        if fe.pf then v = (which == "low") and fe.pf or fe.pt end
        return tries(st and set_try(fe, st) or nil, phys_try(fe, v))
    end

    -- one preset per gobo per fixture type, all stacked, fixture types in
    -- the order of their lowest chosen group
    local byGroup = {}
    for _, g in ipairs(units) do if g.cats.gobos then byGroup[#byGroup + 1] = g end end
    table.sort(byGroup, function(a, b)
        if a.gOrder ~= b.gOrder then return a.gOrder < b.gOrder end
        return (tonumber(a.ftNo) or 0) < (tonumber(b.ftNo) or 0)
    end)
    for _, g in ipairs(byGroup) do
        for n = 1, MAX_WHEEL do
            local e = g.gobo[n]
            if e then
                for i, gb in ipairs(e.gobos) do
                    local label = gobo_label(g, n, i, gb)
                    local p = preset("gobo|" .. g.ftNo .. "|" .. n .. "|" .. tostring(gb.slotNo or gb.st.name),
                        GOBO_POOL, label,
                        string.format("%s Gobo%d slot %s: %s", g.ftName, n, str(gb.slotNo), gb.st.name),
                        { kind = "fixture", image = opts.images and gb.image or nil })
                    add(p, g, g.cats.gobos, { set_try(e.fe, gb.st) }, gb.st.name)
                end
            end
        end
    end

    for _, g in ipairs(units) do
        local C = g.cats

        if C.opens then
            for n = 1, MAX_WHEEL do
                local e = g.gobo[n]
                if e and e.open then
                    local t = { set_try(e.fe, e.open) }
                    add(P.byKey["open" .. n], g, C.opens, t, e.open.name)
                    if n <= 2 then add(P.byKey["open12"], g, C.opens, t, e.open.name) end
                end
            end
        end
        if C.gobospin then
            for n = 1, MAX_WHEEL do fill_spins(g, C.gobospin, "Gobo" .. n, "Gobo" .. n) end
        end

        if C.anim then
            local offSt, offFe, onSt, onFe
            for _, fe in ipairs(g.animSel) do
                for _, st in ipairs(fe.sets) do
                    if is_open_name(st.name) then offSt, offFe = offSt or st, offFe or fe
                    elseif not onSt then onSt, onFe = st, fe end
                end
            end
            if offSt then add(P.byKey["anim|off"], g, C.anim, { set_try(offFe, offSt) }, offSt.name, "anim") end
            if onSt then
                add(P.byKey["anim|on"], g, C.anim, { set_try(onFe, onSt) }, onSt.name, "anim")
            elseif g.rot.Anim and g.rot.Anim.stop and offFe and g.rot.Anim.uiAttr == offFe.chanAttr then
                -- Rivale: the wheel goes in through its spin range; "on" = stopped
                add(P.byKey["anim|on"], g, C.anim, g.rot.Anim.stop, "stop (wheel in)", "anim")
            end
            fill_spins(g, C.anim, "Anim", "Anim")
        end

        if C.strobe then
            for _, fe in ipairs(funcs_with(g, "Shutter1")) do
                local st = find_set(fe, { "open" })
                if st then add(P.byKey["beam|nostrobe"], g, C.strobe, { set_try(fe, st) }, st.name) end
                local cl = find_set(fe, { "closed", "close" })
                if cl then add(P.byKey["beam|closed"], g, C.strobe, { set_try(fe, cl) }, cl.name) end
            end
            local strobe = funcs_with(g, "Shutter1Strobe")[1]
            if strobe then
                add(P.byKey["beam|slow"], g, C.strobe, frac(strobe, 0, { "min", "slow" }), "slowest")
                add(P.byKey["beam|mid"], g, C.strobe, frac(strobe, 0.5, { "medium", "mid" }), "half")
                add(P.byKey["beam|max"], g, C.strobe, frac(strobe, 1, { "max", "fast" }), "fastest")
            end
            local rnd = funcs_with(g, "Shutter1StrobeRandom")[1]
            if rnd then add(P.byKey["beam|rnd"], g, C.strobe, frac(rnd, 1, { "max", "fast" }), "fastest") end
            local pulse = funcs_with(g, "Shutter1StrobePulse")[1]
            if pulse then add(P.byKey["beam|pulse"], g, C.strobe, frac(pulse, 0.5, nil), "half") end
        end

        -- prisms: only the prisms each group chose; rotation of every chosen
        -- prism goes into the same Prism spin presets
        for n = 1, MAX_PRISM do
            local e = g.prism[n]
            local pf = g.prismFids[n]
            if e and pf then
                local inFids = {}
                if C.prism then
                    local set = {}
                    for _, fid in ipairs(C.prism) do set[fid] = true end
                    for _, fid in ipairs(pf) do if set[fid] then inFids[#inFids + 1] = fid end end
                end
                if #inFids > 0 then
                    if e.open then add(P.byKey["prism|off"], g, inFids, { set_try(e.openFe or e.fe, e.open) }, e.open.name) end
                    local first = e.ins[1]
                    if first then
                        add(P.byKey["prism|" .. n], g, inFids, { set_try(e.fe, first) }, first.name)
                        if (n == 1 or n == 2) and g.prism[1] and g.prism[1].ins[1] and g.prism[2] and g.prism[2].ins[1]
                            and g.prismFids[1] and g.prismFids[2] then
                            add(P.byKey["prism|12"], g, inFids, { set_try(e.fe, first) }, first.name)
                        end
                    end
                    for i = 2, #e.ins do
                        local st = e.ins[i]
                        local p = preset("prismx|" .. g.ftNo .. "|" .. n .. "|" .. st.index, BEAM_POOL,
                            clean(short_name(g.ftName) .. " P" .. n .. " " .. st.name),
                            g.ftName .. " Prism" .. n .. ": " .. st.name, { kind = "extra" })
                        add(p, g, inFids, { set_try(e.fe, st) }, st.name)
                    end
                end
                if C.prismspin then
                    local set, spinFids = {}, {}
                    for _, fid in ipairs(C.prismspin) do set[fid] = true end
                    for _, fid in ipairs(pf) do if set[fid] then spinFids[#spinFids + 1] = fid end end
                    fill_spins(g, spinFids, "Prism" .. n, "Prism", "P" .. n .. " ")
                end
            end
        end

        if C.iris then
            local iris = funcs_with(g, "Iris")[1]
            if iris then
                add(P.byKey["iris|open"], g, C.iris, frac(iris, 1, { "open" }), "open")
                add(P.byKey["iris|mid"], g, C.iris, frac(iris, 0.5, nil), "half")
                add(P.byKey["iris|narrow"], g, C.iris, frac(iris, 0, { "close", "narrow" }), "closed")
            end
        end
        if C.frost then
            for n = 1, 3 do
                local fe = funcs_with(g, "Frost" .. n)[1]
                if fe then
                    add(P.byKey["frost|min"], g, C.frost, frac(fe, 0, { "open", "off" }), "out")
                    add(P.byKey["frost|mid"], g, C.frost, frac(fe, 0.5, nil), "half")
                    add(P.byKey["frost|max"], g, C.frost, frac(fe, 1, nil), "full")
                    add(P.byKey["frost|" .. n], g, C.frost, frac(fe, 1, nil), "full")
                end
            end
        end
        if C.zoom then
            local fe = funcs_with(g, "Zoom")[1]
            if fe then
                for _, z in ipairs(ZOOMS) do
                    local words = ({ narrow = { "narrow" }, mid = { "mid", "medium", "normal" }, wide = { "wide" } })[z.k]
                    add(P.byKey["zoom|" .. z.k], g, C.zoom, frac(fe, z.f, words), z.name)
                end
            end
        end
        -- focus: the profile's "near" / "far" sets, else the low / high DMX
        -- end (near at DMX 0 on the Rivale and the Diablo)
        if C.focus then
            local fe = funcs_with(g, "Focus1")[1]
            if fe then
                add(P.byKey["focus|near"], g, C.focus, dmx_end(fe, "low", { "near" }), "near")
                add(P.byKey["focus|far"], g, C.focus, dmx_end(fe, "high", { "far", "infinity" }), "far")
            end
        end
    end

    -- Frost<n> Max only when some chosen fixture has more than one frost
    local multiFrost = false
    for _, g in ipairs(units) do
        if g.cats.frost and #funcs_with(g, "Frost2") > 0 then multiFrost = true end
    end

    local kept, skipped = {}, {}
    for _, p in ipairs(P.list) do
        local drop = #p.items == 0 or (not multiFrost and p.key:match("^frost|%d$"))
        if drop then skipped[#skipped + 1] = p else kept[#kept + 1] = p end
    end
    return kept, skipped
end

-- =====================================================================
-- Existing presets / appearances
-- =====================================================================
local function children(o)
    local ok, list = pcall(function() return o:Children() end)
    if ok and type(list) == "table" then return list end
    local out = {}
    for i = 1, count(o) do local c = child(o, i); if c then out[#out + 1] = c end end
    return out
end

-- name (lowercase) -> lowest number, used numbers
local function pool_index(pool)
    local byName, used = {}, {}
    local ok, pp = pcall(function() return DataPool().PresetPools[pool] end)
    if ok and pp then
        for _, o in ipairs(children(pp)) do
            local no = num(get(o, "No"))
            if no then
                used[no] = str(get(o, "Name"))
                local k = key(get(o, "Name"))
                if k ~= "" and (not byName[k] or no < byName[k]) then byName[k] = no end
            end
        end
    end
    return byName, used
end

-- Appearances this plugin made for gobo images carry this Note. v1.1 / v1.2
-- builds didn't set it, so an appearance at or above the appearance start
-- whose image comes from the Gobos media pool ("Image 1.n") counts too.
local WIZ_NOTE = "PresetWizard gobo image"
local function is_wizard_app(o, appStart)
    if str(get(o, "Note")) == WIZ_NOTE then return true end
    local no = num(get(o, "No"))
    if not no or no < appStart then return false end
    local img = get(o, "Image")
    local a = (type(img) == "userdata") and addr(img) or nil
    return a ~= nil and a:match("^Image 1%.") ~= nil
end

-- used numbers of the whole pool; names only of the plugin's own
-- appearances, so a preset never takes over one of yours by name
local function appearance_index(appStart)
    local byName, used = {}, {}
    local ok, ap = pcall(function() return ShowData().Appearances end)
    if ok and ap then
        for _, o in ipairs(children(ap)) do
            local no = num(get(o, "No"))
            if no then
                used[no] = true
                local k = key(get(o, "Name"))
                if k ~= "" and not byName[k] and is_wizard_app(o, appStart) then byName[k] = no end
            end
        end
    end
    return byName, used
end

-- Appearance numbers still in use by objects in any data pool (presets in
-- every preset pool, groups, sequences, macros, plugins ...). skip(o) leaves
-- out objects about to be deleted.
local function appearances_in_use(skip)
    local inUse = {}
    local function note(o)
        if skip and skip(o) then return end
        local a = get(o, "Appearance")
        if type(a) == "userdata" then
            local no = num(get(a, "No"))
            if no then inUse[no] = true end
        end
    end
    local okd, dps = pcall(function() return ShowData().DataPools end)
    if not okd or not dps then return inUse end
    for _, dp in ipairs(children(dps)) do
        for _, coll in ipairs(children(dp)) do
            local cname = str(get(coll, "Name")):lower()
            if cname == "presetpools" then
                for _, pool in ipairs(children(coll)) do
                    for _, o in ipairs(children(pool)) do note(o) end
                end
            else
                for _, o in ipairs(children(coll)) do note(o) end
            end
        end
    end
    return inUse
end

-- The plugin's appearances nothing uses any more
local function unused_wizard_apps(appStart, skip)
    local inUse = appearances_in_use(skip)
    local out = {}
    local ok, ap = pcall(function() return ShowData().Appearances end)
    if ok and ap then
        for _, o in ipairs(children(ap)) do
            local no = num(get(o, "No"))
            if no and not inUse[no] and is_wizard_app(o, appStart) then
                out[#out + 1] = { no = no, name = trim(get(o, "Name")) }
            end
        end
    end
    table.sort(out, function(a, b) return a.no < b.no end)
    return out
end

local function delete_apps(list)
    for _, a in ipairs(list) do run(string.format("Delete Appearance %d /NoConfirmation", a.no)) end
    if #list > 0 then log(string.format("cleaned up %d unused gobo image appearances", #list)) end
end

-- =====================================================================
-- Numbering
--   1. a preset with the same name below MERGE_LIMIT is reused: top presets
--      merge, per-fixture gobos and prism inserts are overwritten
--   2. missing top presets take the first free number, before the first
--      per-fixture gobo of an earlier run
--   3. new per-fixture gobos start at starts.gobo (nil = next free slot
--      after everything below MERGE_LIMIT), stacked with no gaps
-- Returns the automatic gobo start.
-- =====================================================================
local function assign_numbers(plan, starts)
    local idx, taken = {}, {}
    for _, pool in ipairs({ GOBO_POOL, BEAM_POOL, FOCUS_POOL }) do
        local byName, used = pool_index(pool)
        idx[pool] = byName
        taken[pool] = {}
        for no in pairs(used) do taken[pool][no] = true end
    end
    local function lookup(p)
        for _, nm in ipairs({ p.name, table.unpack(p.aliases) }) do
            local no = idx[p.pool][key(nm)]
            if no and no < MERGE_LIMIT then return no end
        end
        return nil
    end
    local function free_from(pool, no, below)
        while taken[pool][no] do no = no + 1 end
        if below and no >= below then return nil end
        taken[pool][no] = true
        return no
    end
    local function highest(pool)
        local m = 0
        for no in pairs(taken[pool]) do if no < MERGE_LIMIT and no > m then m = no end end
        return m
    end

    for _, p in ipairs(plan) do p.no, p.how, p.warn = nil, nil, nil end
    -- 1. same name
    local fxLow = {}
    for _, p in ipairs(plan) do
        local no = lookup(p)
        if no then
            p.no = no
            p.how = (p.kind == "top") and "merge" or "overwrite"
            if p.kind == "fixture" then fxLow[p.pool] = math.min(fxLow[p.pool] or no, no) end
        end
    end
    -- 2. missing top presets / prism inserts
    for _, p in ipairs(plan) do
        if not p.no and p.kind ~= "fixture" then
            local no = free_from(p.pool, 1, fxLow[p.pool])
            if not no then no = free_from(p.pool, highest(p.pool) + 1) end
            p.no, p.how = no, "new"
        end
    end
    -- 3. new per-fixture gobos, stacked
    local auto = highest(GOBO_POOL) + 1
    local cursor = starts.gobo or auto
    for _, p in ipairs(plan) do
        if not p.no and p.kind == "fixture" then
            p.no, p.how = free_from(p.pool, cursor), "new"
            cursor = p.no + 1
        end
    end
    for _, p in ipairs(plan) do
        if p.no and p.no >= MERGE_LIMIT and p.kind ~= "fixture" then p.warn = "is past " .. MERGE_LIMIT end
    end
    return auto
end

-- =====================================================================
-- Storing
-- =====================================================================
local function apply_item(it)
    run(fid_list(it.fids))
    for i, t in ipairs(it.tries) do
        local last = (i == #it.tries)
        if run(string.format('Attribute "%s" At %s', t.attr, t.val), not last) then
            if i > 1 then logLines[#logLines + 1] = "      (fallback used)" end
            return true, t
        end
    end
    return false
end

local function store_one(p, opts, apps)
    log(string.format("%d.%d  %s  [%s]", p.pool, p.no, p.name, p.how))
    run("ClearAll")
    local okAny = false
    for _, it in ipairs(p.items) do
        local ok, t = apply_item(it)
        okAny = okAny or ok
        log(string.format("      %-24s %-12s %s", it.g.ftName, fid_list(it.fids):gsub("^Fixture ", ""),
            ok and (t.attr .. " = " .. t.val .. "  (" .. it.label .. ")") or "NOT SET"))
    end
    if not okAny then
        err(string.format("%d.%d %s: no value could be set, not stored", p.pool, p.no, p.name))
        run("ClearAll")
        return
    end
    local g = opts.global and " /ForceGlobal" or ""
    if p.how == "merge" then
        run(string.format("Store Preset %d.%d /Merge%s /NoConfirmation", p.pool, p.no, g))
    else
        run(string.format("Store Preset %d.%d /Overwrite%s /NoConfirmation", p.pool, p.no, g))
        run(string.format('Label Preset %d.%d "%s"', p.pool, p.no, clean(p.name)))
    end
    run(string.format('Set Preset %d.%d Property "Note" "%s"', p.pool, p.no, clean(p.note)))
    run("ClearAll")

    -- gobo image -> appearance (named like the preset) -> preset
    if p.image and apps then
        local k = key(clean(p.name))
        local an = apps.byName[k]
        if not an then
            an = apps.next
            while apps.used[an] do an = an + 1 end
            apps.used[an] = true
            apps.next = an + 1
            if run(string.format('Store Appearance %d "%s" /NoConfirmation', an, clean(p.name))) then
                apps.byName[k] = an
            else
                return
            end
        end
        -- (re)tag it, so clean-up can tell it from your own appearances
        run(string.format('Set Appearance %d Property "Note" "%s"', an, WIZ_NOTE))
        if run(string.format("Assign %s At Appearance %d", p.image, an)) then
            run(string.format("Assign Appearance %d At Preset %d.%d", an, p.pool, p.no))
            logLines[#logLines + 1] = string.format("      image %s -> Appearance %d", p.image, an)
        end
    end
end

-- =====================================================================
-- Dialog
-- =====================================================================
local function read_input(res, name)
    local inputs = res.inputs or {}
    local v = inputs[name]
    if v == nil then
        for _, it in pairs(inputs) do if type(it) == "table" and it.name == name then v = it.value end end
    end
    return v
end

local function log_unit(g)
    local bits = {}
    for n = 1, MAX_WHEEL do
        if g.gobo[n] then bits[#bits + 1] = string.format("G%d:%d gobos%s", n, #g.gobo[n].gobos, g.gobo[n].open and "+open" or "") end
    end
    for n = 1, MAX_PRISM do
        if g.prism[n] then bits[#bits + 1] = string.format("P%d:%d", n, #g.prism[n].ins) end
    end
    local rots = {}
    for b in pairs(g.rot) do rots[#rots + 1] = b end
    table.sort(rots)
    if #rots > 0 then bits[#bits + 1] = "rot " .. table.concat(rots, "/") end
    for _, a in ipairs({ "Zoom", "Iris", "Frost1", "Frost2", "Shutter1Strobe" }) do
        if #funcs_with(g, a) > 0 then bits[#bits + 1] = a end
    end
    log(string.format("%s [%s] %d fx: %s", g.ftName, g.modeName, #g.fids, table.concat(bits, "  ")))
end

local function summary(list, plan, starts, auto)
    local c = { [GOBO_POOL] = { top = 0, fx = 0 }, [BEAM_POOL] = { top = 0, fx = 0 }, [FOCUS_POOL] = { top = 0, fx = 0 } }
    local images, newFx, merged, over, created = 0, 0, 0, 0, 0
    for _, p in ipairs(plan) do
        if p.kind == "fixture" then c[p.pool].fx = c[p.pool].fx + 1 else c[p.pool].top = c[p.pool].top + 1 end
        if p.image then images = images + 1 end
        if p.how == "merge" then merged = merged + 1 elseif p.how == "overwrite" then over = over + 1 else created = created + 1 end
    end
    local lines = { "Groups:" }
    local any = false
    for _, G in ipairs(list) do
        if G.on then
            any = true
            lines[#lines + 1] = string.format("  %d %s (%d fx): %s", G.no, G.name, #G.fids, cat_summary(G))
        end
    end
    if not any then lines[#lines + 1] = "  none chosen - use Groups" end
    lines[#lines + 1] = ""
    lines[#lines + 1] = string.format("Gobo pool %d: %d top presets + %d gobo presets (%d with images)",
        GOBO_POOL, c[GOBO_POOL].top, c[GOBO_POOL].fx, images)
    lines[#lines + 1] = string.format("   new gobos stacked from %d%s, in group order",
        starts.gobo or auto, starts.gobo and "" or " (next free)")
    lines[#lines + 1] = string.format("Beam pool %d: %d presets    Focus pool %d: %d zoom presets",
        BEAM_POOL, c[BEAM_POOL].top, FOCUS_POOL, c[FOCUS_POOL].top)
    lines[#lines + 1] = string.format("%d merge (same name), %d overwrite (earlier run), %d new", merged, over, created)
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Rotation presets hold only the rotation. Unused gobo image"
    lines[#lines + 1] = "appearances are cleaned up after. Built in Blind;"
    lines[#lines + 1] = "the programmer and selection are cleared."
    return table.concat(lines, "\n")
end

-- =====================================================================
-- Main
-- =====================================================================
-- =====================================================================
-- Remove fixture type gobos (new show, new fixtures)
-- Finds the per-fixture gobo presets this plugin made (Note "<type> GoboN
-- slot S: <name>") and GoboFamilies' own ("<type> GoboN: <name>"), plus the
-- image appearances made for them (same name, numbered from the appearance
-- start). The top presets (opens, rotation, animation) are kept.
-- =====================================================================
local function find_fixture_gobos(appStart)
    local presets, names = {}, {}
    local ok, pp = pcall(function() return DataPool().PresetPools[GOBO_POOL] end)
    if ok and pp then
        for _, o in ipairs(children(pp)) do
            local note = str(get(o, "Note"))
            local no = num(get(o, "No"))
            if no and (note:match("^.+ Gobo%d slot [^:]*: ") or note:match("^.+ Gobo%d: ")) then
                presets[#presets + 1] = { no = no, name = trim(get(o, "Name")) }
                names[key(get(o, "Name"))] = true
            end
        end
    end
    table.sort(presets, function(a, b) return a.no < b.no end)
    -- the plugin's appearances nothing uses once these presets are gone
    -- (their own images, plus any left over from earlier runs)
    local gone = {}
    for _, p in ipairs(presets) do gone[p.no] = true end
    local okpp, pp = pcall(function() return DataPool().PresetPools[GOBO_POOL] end)
    local goboPool = okpp and addr(pp) or nil
    local apps = unused_wizard_apps(appStart, function(o)
        if not gone[num(get(o, "No"))] then return false end
        local okp, par = pcall(function() return o:Parent() end)
        return okp and goboPool ~= nil and addr(par) == goboPool
    end)
    return presets, apps
end

local function remove_fixture_gobos(appStart)
    local presets, apps = find_fixture_gobos(appStart)
    if #presets == 0 then
        if #apps > 0 and Confirm("Remove fixture gobos?",
            string.format("No per-fixture gobo presets found, but %d gobo image appearances are unused.\nDelete them?", #apps), nil, true) then
            delete_apps(apps)
        elseif #apps == 0 then
            Confirm("Remove fixture gobos", "No per-fixture gobo presets or unused gobo appearances found.", nil, false)
        end
        return
    end
    local shown = {}
    for i = 1, math.min(#presets, 18) do shown[i] = string.format("%d.%d  %s", GOBO_POOL, presets[i].no, presets[i].name) end
    if #presets > 18 then shown[#shown + 1] = string.format("... and %d more", #presets - 18) end
    local msg = string.format("Delete %d fixture gobo presets and %d gobo image appearances\n" ..
        "nothing else uses? Opens, rotation and animation presets stay.\n\n%s", #presets, #apps, table.concat(shown, "\n"))
    if not Confirm("Remove fixture gobos?", msg, nil, true) then log("remove cancelled") return end
    for _, p in ipairs(presets) do run(string.format("Delete Preset %d.%d /NoConfirmation", GOBO_POOL, p.no)) end
    log(string.format("removed %d fixture gobo presets", #presets))
    delete_apps(apps)
end

local function run_main(display_handle)
    failures = 0
    log("v" .. VERSION .. " starting")

    local units, unitOfFid = {}, {}
    for _, g in ipairs(collect_groups()) do
        analyse_group(g)
        g.has = unit_has(g)
        if next(g.has) then
            units[#units + 1] = g
            for _, fid in ipairs(g.fids) do unitOfFid[fid] = g end
            log_unit(g)
        end
    end
    if #units == 0 then err("no patched fixtures with gobo, prism, strobe, iris, frost or zoom") return end

    local list = scan_groups(unitOfFid)
    if #list == 0 then err("no group in this data pool holds those fixtures - make type groups first") return end
    log(string.format("%d groups hold fixtures that can take presets", #list))

    local opts = { images = true, global = true }
    local starts = { gobo = nil, app = DEFAULT_APP_START }
    local IN_GOBO = "New gobos start at " .. GOBO_POOL .. "."
    local IN_APP  = "Gobo image appearances from"
    local ST = {
        { name = "Gobo images on presets", k = "images" },
        { name = "Store as Global", k = "global" },
    }

    local plan, auto
    while true do
        apply_choices(units, list)
        plan = build_plan(units, opts)
        auto = assign_numbers(plan, starts)
        local states = {}
        for _, s in ipairs(ST) do states[#states + 1] = { name = s.name, state = opts[s.k] } end
        local shownStart = starts.gobo or auto
        local res = MessageBox({
            title = "Preset Wizard v" .. VERSION,
            message = summary(list, plan, starts, auto),
            message_align_h = Enums.AlignmentH.Left,
            commands = {
                { value = 1, name = "Build" },
                { value = 2, name = "Groups" },
                { value = 3, name = "Presets per group" },
                { value = 4, name = "Update" },
                { value = 5, name = "Remove fixture gobos" },
                { value = 0, name = "Cancel" },
            },
            inputs = {
                { name = IN_GOBO, value = tostring(shownStart), whiteFilter = "0123456789" },
                { name = IN_APP, value = tostring(starts.app), whiteFilter = "0123456789" },
            },
            states = states,
        })
        if not res or res.success == false or res.result == 0 then log("cancelled") return end
        -- the start stays automatic until it is typed over
        local typed = tonumber(str(read_input(res, IN_GOBO)))
        if typed and typed ~= shownStart then starts.gobo = typed end
        if typed == 0 then starts.gobo = nil end
        starts.app = tonumber(str(read_input(res, IN_APP))) or starts.app
        if res.states then
            for _, s in ipairs(ST) do
                if res.states[s.name] ~= nil then opts[s.k] = truthy(res.states[s.name]) end
            end
        end
        if res.result == 1 then break
        elseif res.result == 2 then pick_groups(display_handle, list)
        elseif res.result == 3 then
            while true do
                local G = pick_group_to_edit(display_handle, list)
                if not G then break end
                edit_group(G, list)
            end
        elseif res.result == 5 then
            remove_fixture_gobos(starts.app)
            if starts.gobo == shownStart then starts.gobo = nil end
        end
    end
    if starts.app < 1 or (starts.gobo and starts.gobo < 1) then err("bad start number") return end

    apply_choices(units, list)
    local skipped
    plan, skipped = build_plan(units, opts)
    for _, p in ipairs(skipped) do logLines[#logLines + 1] = "nothing chosen for '" .. p.name .. "' - skipped" end
    if #plan == 0 then err("nothing to store - choose groups and presets") return end
    assign_numbers(plan, starts)

    -- confirm: what is new, what merges, what gets overwritten
    local merged, created, over, lines = 0, 0, 0, {}
    local fxFirst, fxLast
    for _, p in ipairs(plan) do
        if p.how == "merge" then merged = merged + 1
        elseif p.how == "overwrite" then over = over + 1
        else
            created = created + 1
            if p.kind ~= "fixture" then lines[#lines + 1] = string.format("new %d.%d  %s", p.pool, p.no, p.name) end
        end
        if p.kind == "fixture" and p.how == "new" then
            fxFirst = fxFirst and math.min(fxFirst, p.no) or p.no
            fxLast = fxLast and math.max(fxLast, p.no) or p.no
        end
        if p.warn then lines[#lines + 1] = string.format("note: %d.%d %s %s", p.pool, p.no, p.name, p.warn) end
    end
    if fxFirst then lines[#lines + 1] = string.format("new gobo presets in %d.%d - %d.%d", GOBO_POOL, fxFirst, GOBO_POOL, fxLast) end
    local msg = string.format("Merge into %d existing presets (same name).\nOverwrite %d presets from an earlier run (same name).\nCreate %d new presets.\n\n%s",
        merged, over, created, table.concat(lines, "\n", 1, math.min(#lines, 24)))
    if #lines > 24 then msg = msg .. string.format("\n... and %d more", #lines - 24) end
    -- test hook: Lua "PRESETWIZARD_DRY = true" logs the plan and stores nothing
    if rawget(_G, "PRESETWIZARD_DRY") then
        local fx, fxApps = find_fixture_gobos(starts.app)
        local un = unused_wizard_apps(starts.app)
        local byName = appearance_index(starts.app)
        local nWiz = 0
        for _ in pairs(byName) do nWiz = nWiz + 1 end
        log(string.format("DRYAPP wizard appearances=%d  unused now=%d  fixture gobo presets=%d  unused after remove=%d",
            nWiz, #un, #fx, #fxApps))
        for _, p in ipairs(plan) do
            log(string.format("DRY %d.%d %s [%s]", p.pool, p.no, p.name, p.how))
            for _, it in ipairs(p.items) do
                local t = {}
                for _, x in ipairs(it.tries) do t[#t + 1] = x.attr .. "=" .. x.val end
                log(string.format("      %-22s %s", it.g.ftName, table.concat(t, "  |  ")))
            end
        end
        return
    end
    if not Confirm("Build presets?", msg, nil, true) then log("cancelled at confirm") return end

    local apps
    if opts.images then
        local byName, appUsed = appearance_index(starts.app)
        apps = { byName = byName, used = appUsed, next = starts.app }
    end

    for _, G in ipairs(list) do
        if G.on then log(string.format("group %d %s: %s", G.no, G.name, cat_summary(G))) end
    end
    log(string.format("building %d presets", #plan))
    run("Blind On")
    run("ClearAll")
    for _, p in ipairs(plan) do store_one(p, opts, apps) end
    run("ClearAll")
    run("Blind Off")
    -- appearances of gobo presets that were renamed, deleted by hand or
    -- rebuilt without an image
    delete_apps(unused_wizard_apps(starts.app))

    if failures > 0 then
        err(string.format("done with %d failed commands - see red lines above and %s", failures, LOG_FILE))
    else
        log(string.format("done: %d presets (%d merged, %d overwritten, %d new)", #plan, merged, over, created))
    end
end

function Main(display_handle, args)
    logLines = {}
    local ok, e = pcall(run_main, display_handle)
    if not ok then
        err("plugin error: " .. tostring(e))
        pcall(Cmd, "ClearAll")
        pcall(Cmd, "Blind Off")
    end
    write_log()
end

return Main
