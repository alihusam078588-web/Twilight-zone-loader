local genv = (getgenv and getgenv()) or _G
if genv.__LabsFarm and genv.__LabsFarm.Destroy then
    pcall(genv.__LabsFarm.Destroy)
end
if not game:IsLoaded() then game.Loaded:Wait() end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local PathfindingService = game:GetService("PathfindingService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local VIM = nil
pcall(function() VIM = game:GetService("VirtualInputManager") end)
local LP = Players.LocalPlayer




local CFG = {
    Enabled = false,          
    Generators = true,
    AutoSkill = true,         
    Capsules = true,
    HealItems = true,
    Cages = true,
    SwitchMachines = true,
    Lure = false,
    BoostFirst = false,
    AutoBuy = false,
    BuyList = {},
    MachineItems = false,
    Abilities = false,
    DessaDodge = true,
    AutoHeal = true,          
    SmartDodge = true,
    GoElevator = true,
    PanicTP = true,           
    AllowUnsupported = true,  
    Mode = "Dash",            
    RazzleSprintOnly = true,  
    Speed = 20,               
    Sink = false,             
    SinkDepth = 14,           
    SinkSpeed = 10,           
    Underground = false,     
    SinkDrop = 0,             
    Safety = 1.3,            
    MaxRisk = 1.4,            
    Debug = false,
    ThroughWalls = false,
    NoSelfDist = false,
    IgnoreDessa = false,
    SelfDist = 28,
    NoMachineDist = false,
    MachineDist = 25,
}




local running = true
local conns = {}
local S = {
    status = "Idle",
    threat = 0,
    target = nil,
    engagedHint = nil,
    misses = {},
    alertUntil = 0,
    lastDanger = 0,
    patienceFrom = os.clock(),
    lastProgress = os.clock(),
    speedMul = 1,             
    lastLag = 0,
    cool = {},                
    times = { run = 0, work = 0 },
    stats = { gens = 0, caps = 0, flees = 0, tps = 0, misses = 0, lagbacks = 0 },
    panicEscapeRunning = false,
    pickCooling = 0,
}

local function bind(signal, fn)
    local c = signal:Connect(fn)
    conns[#conns + 1] = c
    return c
end

local U = {}

function U.log(...)
    if CFG.Debug then print("[LabsFarm]", ...) end
end

function U.char()
    local c = LP.Character
    if not c then return nil end
    local hrp = c:FindFirstChild("HumanoidRootPart")
    local hum = c:FindFirstChildOfClass("Humanoid")
    if hrp and hum then return c, hrp, hum end
    return nil
end

function U.alive()
    local c, _, hum = U.char()
    return c ~= nil and hum.Health > 0 and LP:GetAttribute("isDead") ~= true
end

function U.posOf(i)
    if not i or not i.Parent then return nil end
    if i:IsA("BasePart") then return i.Position end
    if i:IsA("Attachment") then return i.WorldPosition end
    if i:IsA("Model") then
        local ok, cf = pcall(i.GetPivot, i)
        if ok then return cf.Position end
    end
    local p = i:FindFirstChildWhichIsA("BasePart", true)
    return p and p.Position or nil
end

function U.promptPos(pr)
    if not pr or not pr.Parent then return nil end
    local p = pr.Parent
    if p:IsA("Attachment") then return p.WorldPosition end
    if p:IsA("BasePart") then return p.Position end
    return U.posOf(p)
end

function U.flat(a, b)
    local dx, dz = a.X - b.X, a.Z - b.Z
    return math.sqrt(dx * dx + dz * dz)
end

function U.segDist(a, b, p)
    local abx, abz = b.X - a.X, b.Z - a.Z
    local l2 = abx * abx + abz * abz
    if l2 < 1e-4 then return U.flat(a, p) end
    local t = ((p.X - a.X) * abx + (p.Z - a.Z) * abz) / l2
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local cx, cz = a.X + abx * t, a.Z + abz * t
    local dx, dz = p.X - cx, p.Z - cz
    return math.sqrt(dx * dx + dz * dz)
end

function U.isMe(v)
    if v == nil then return false end
    if v == LP then return true end
    local c = LP.Character
    if c and typeof(v) == "Instance" and (v == c or v:IsDescendantOf(c)) then return true end
    return false
end


function U.sprinting()
    local c = LP.Character
    local st = c and c:FindFirstChild("Stats")
    if not st then return false end
    local a, b = st:FindFirstChild("Sprinting"), st:FindFirstChild("HoldingSprint")
    return (a and a:IsA("BoolValue") and a.Value) or (b and b:IsA("BoolValue") and b.Value) or false
end

function U.hover() return false end

function U.safety()
    local s = CFG.Safety
    if os.clock() < S.alertUntil then s = s * 1.35 end
    return s
end

bind(RunService.Heartbeat, function(dt)
    if not CFG.Enabled then return end
    if string.find(S.status, "Evading", 1, true) then
        S.times.run = S.times.run + dt
    elseif string.find(S.status, "Extracting", 1, true) then
        S.times.work = S.times.work + dt
    end
end)

local function setStatus(t)
    S.status = t
end




local function tryRequire(path)
    local ok, m = pcall(function()
        local o = RS
        for _, n in ipairs(path) do
            o = o:WaitForChild(n, 8)
            if not o then error("missing " .. n) end
        end
        return require(o)
    end)
    if ok then return m end
    return nil
end

local HudPort = tryRequire({ "SharedUtils", "HudPort" })
local GameContext = tryRequire({ "Modules", "Core", "GameContext" })
local SkillPort = HudPort and HudPort.get("Skillchecks") or nil
local StopPort = HudPort and HudPort.get("StopGenerator") or nil
local Events = RS:FindFirstChild("Events")
local Info = workspace:FindFirstChild("Info") or workspace:WaitForChild("Info", 20)




local W = {}

function W.room()
    local cr = workspace:FindFirstChild("CurrentRoom")
    if not cr then return nil end
    local first = nil
    for _, c in ipairs(cr:GetChildren()) do
        if c:IsA("Model") then
            if c:FindFirstChild("Generators") then return c end
            first = first or c
        end
    end
    return first
end

function W.val(name)
    if not Info or not Info.Parent then Info = workspace:FindFirstChild("Info") end
    if not Info then return nil end
    local v = Info:FindFirstChild(name)
    if v and v:IsA("ValueBase") then return v.Value end
    return nil
end

function W.state()
    if not Info or not Info.Parent then Info = workspace:FindFirstChild("Info") end
    if not Info then return "nolobby" end
    if Info:GetAttribute("Labs") ~= true then return "notlabs" end
    if Info:GetAttribute("LabsIntroPlaying") == true then return "intro" end
    local fa = W.val("FloorActive")
    if fa == nil then fa = W.val("GameStarted") end
    if fa ~= true then return "inactive" end
    if W.val("Loading") == true then return "inactive" end
    if not W.room() then return "noroom" end
    return "run"
end

local MG_RANK = { Original = 0, Circle = 1, MovementTreadmill = 2, Barnaby = 3, StealthLock = 8 }
local function suffixFor(i)
    if i == 1 then return "" end
    if i == 2 then return "_Mirror" end
    return "_S" .. tostring(i)
end

function W.slotStand(gen, slot)
    local pp = U.promptPos(slot.prompt)
    local folder = gen.model:FindFirstChild("TeleportPositions" .. suffixFor(slot.index))
    if folder then
        local tp = folder:FindFirstChildWhichIsA("BasePart")
        if tp and pp then
            local maxd = (slot.prompt.MaxActivationDistance or 6) - 0.8
            if (tp.Position - pp).Magnitude <= maxd then return tp.Position + Vector3.new(0, 0.5, 0) end
        end
    end
    return pp
end

function W.scanGens(room)
    local out = {}
    local folder = room and room:FindFirstChild("Generators")
    if not folder then return out, 0 end
    local total = 0
    for _, g in ipairs(folder:GetChildren()) do
        if g:IsA("Model") then
            local st = g:FindFirstChild("Stats")
            local done = st and st:FindFirstChild("Completed")
            if st and done then
                total = total + 1
                if done.Value ~= true then
                    local slots = {}
                    for i = 1, 8 do
                        local part = g:FindFirstChild(i == 1 and "Prompt" or ("Prompt" .. i))
                        if part then
                            local pr = part:FindFirstChildWhichIsA("ProximityPrompt", true)
                            if pr then
                                local mg = g:GetAttribute(i == 1 and "MinigameType" or ("Prompt" .. i .. "MinigameType"))
                                    or g:GetAttribute("MinigameType") or "Original"
                                slots[#slots + 1] = { index = i, part = part, prompt = pr, mg = tostring(mg) }
                            end
                        end
                    end
                    if #slots > 0 then out[#out + 1] = { model = g, stats = st, slots = slots } end
                end
            end
        end
    end
    return out, total
end

function W.slotFree(gen, slot)
    if not slot.prompt.Parent or not slot.prompt.Enabled then return false end
    local ap = gen.stats:FindFirstChild(slot.index == 1 and "ActivePlayer" or ("ActivePlayer" .. slot.index))
    if ap and ap.Value ~= nil and not U.isMe(ap.Value) then return false end
    return true
end

function W.bestSlot(gen)
    local best, bestRank = nil, 99
    for _, s in ipairs(gen.slots) do
        if W.slotFree(gen, s) then
            local rank = MG_RANK[s.mg]
            if rank == nil then rank = 5 end
            if rank >= 8 and not CFG.AllowUnsupported then rank = 99 end
            if rank < bestRank then best, bestRank = s, rank end
        end
    end
    return best, bestRank
end

function W.scanCapsules(room)
    local out = {}
    local f = room and room:FindFirstChild("Items")
    if not f then return out end
    for _, m in ipairs(f:GetChildren()) do
        local pr = m:FindFirstChildWhichIsA("ProximityPrompt", true)
        if pr and pr.Enabled then
            local isCapsule = m.Name == "ResearchCapsule" or pr:GetAttribute("CapsulePrompt") == true
            if isCapsule then
                out[#out + 1] = { model = m, prompt = pr, kind = "capsule", name = m.Name }
            end
        end
    end
    return out
end

local HEAL_ITEMS = { Bandage = true, HealthKit = true, ExtraHeart = true }

function W.slots()
    local c = LP.Character
    local inv = c and c:FindFirstChild("Inventory")
    local out = {}
    if inv then
        for i = 1, 4 do
            local v = inv:FindFirstChild("Slot" .. i)
            if v then out[#out + 1] = v end
        end
    end
    return out
end

function W.hasFreeSlot()
    for _, v in ipairs(W.slots()) do
        if v.Value == "None" then return true end
    end
    return false
end

function W.scanHealItems(room)
    local out = {}
    local f = room and room:FindFirstChild("Items")
    if not f or not W.hasFreeSlot() then return out end
    for _, m in ipairs(f:GetChildren()) do
        local pr = HEAL_ITEMS[m.Name] and m:FindFirstChildWhichIsA("ProximityPrompt", true)
        if pr and pr.Enabled then
            out[#out + 1] = { model = m, prompt = pr, kind = "item", name = m.Name }
        end
    end
    return out
end

function W.requiredDone(room)
    local req, done = W.val("RequiredGenerators"), W.val("GeneratorsCompleted")
    local gens, total = W.scanGens(room)
    if type(req) == "number" and type(done) == "number" and req > 0 and done >= req then return true, gens end
    if total > 0 and #gens == 0 then return true, gens end
    return false, gens
end

function W.elevator()
    local e = workspace:FindFirstChild("Elevators")
    return e and e:FindFirstChild("Elevator") or nil
end

local fakeElevatorCache, fakeElevatorScanAt = nil, 0
function W.fakeElevator()
    if fakeElevatorCache and fakeElevatorCache.Parent then
        return fakeElevatorCache, true
    end

    local now = os.clock()
    if now - fakeElevatorScanAt >= 1 then
        fakeElevatorScanAt = now
        fakeElevatorCache = nil

        local roots = {}
        local elevatorFolder = workspace:FindFirstChild("Elevators")
        local currentRoom = W.room()
        if elevatorFolder then roots[#roots + 1] = elevatorFolder end
        if currentRoom then roots[#roots + 1] = currentRoom end
        roots[#roots + 1] = workspace

        local names = { "FakeElevator", "Fake Elevator", "ElevatorFake" }
        for _, root in ipairs(roots) do
            if root then
                for _, name in ipairs(names) do
                    local found = root:FindFirstChild(name, true)
                    if found then
                        fakeElevatorCache = found
                        break
                    end
                end
            end
            if fakeElevatorCache then break end
        end
    end

    if fakeElevatorCache and fakeElevatorCache.Parent then
        return fakeElevatorCache, true
    end

    -- Some floors do not expose a separately named fake elevator.
    return W.elevator(), false
end




local T = {}
local mcache = setmetatable({}, { __mode = "k" })
local mtrack = setmetatable({}, { __mode = "k" })
local cache, cacheT = nil, 0
local losParams = RaycastParams.new()
losParams.FilterType = Enum.RaycastFilterType.Exclude
losParams.RespectCanCollide = true

function T.listMonsters(room)
    local out, seen = {}, {}
    local function add(m)
        if m:IsA("Model") and not seen[m] and m ~= LP.Character and not Players:GetPlayerFromCharacter(m) then
            seen[m] = true
            out[#out + 1] = m
        end
    end
    if room then
        local mf = room:FindFirstChild("Monsters")
        if mf then for _, m in ipairs(mf:GetChildren()) do add(m) end end
    end
    local wm = workspace:FindFirstChild("Monsters")
    if wm then for _, m in ipairs(wm:GetChildren()) do add(m) end end
    for _, m in ipairs(workspace:GetChildren()) do
        if m:IsA("Model") and m:FindFirstChild("ChasingValue") then add(m) end
    end
    return out
end

local function resolve(m)
    local c = mcache[m]
    if c then return c end
    c = {}
    local function find(n) return m:FindFirstChild(n, true) end
    c.vision, c.instant, c.kill, c.hearing = find("VisionRadius"), find("InstantRadius"), find("KillRadius"), find("HearingRadius")
    c.run, c.patrol = find("RunSpeed"), find("PatrolSpeed")
    c.chasing, c.chasingValue = find("Chasing"), find("ChasingValue")
    c.hum = m:FindFirstChildOfClass("Humanoid")
    mcache[m] = c
    return c
end

local function nv(o, d)
    if o and o.Parent and o.Value ~= nil and type(o.Value) == "number" then return o.Value end
    return d
end

function T.read(m, now)
    local c = resolve(m)
    if c.hum and c.hum.Health <= 0 then return nil end
    local root = m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart
    if not root then
        local hp = m:FindFirstChild("HeadPart")
        root = (hp and hp:IsA("ObjectValue") and hp.Value) or m:FindFirstChildWhichIsA("BasePart", true)
    end
    if not root then return nil end
    local pos = root.Position
    local tr = mtrack[m]
    local vel = root.AssemblyLinearVelocity
    local vx, vz = vel.X, vel.Z
    if tr and now - tr.t > 0.02 and (vx * vx + vz * vz) < 0.25 then
        local dt = now - tr.t
        vx, vz = (pos.X - tr.p.X) / dt, (pos.Z - tr.p.Z) / dt
    end
    if not tr or now - tr.t > 0.1 then mtrack[m] = { p = pos, t = now } end

    local d = { model = m, pos = pos, vx = vx, vz = vz }
    d.vision = nv(c.vision, 70)
    d.instant = nv(c.instant, 30)
    d.kill = nv(c.kill, 4)
    d.hearing = nv(c.hearing, 130)
    d.run = nv(c.run, 19)
    d.walk = nv(c.patrol, 9)
    
    
    local nm = string.lower(m.Name)
    if string.find(nm, "blot", 1, true) then
        d.kill = math.max(d.kill, 16); d.instant = math.max(d.instant, 24); d.vision = math.max(d.vision, 24)
    elseif string.find(nm, "razzle", 1, true) or string.find(nm, "dazzle", 1, true) then
        
        
        if CFG.RazzleSprintOnly and not U.sprinting() then
            d.kill = math.max(d.kill, 10); d.instant = math.max(d.instant, 14); d.vision = math.max(d.vision, 20)
        else
            d.kill = math.max(d.kill, 40); d.instant = math.max(d.instant, 42); d.vision = math.max(d.vision, 60)
        end
    end
    d.speed = math.sqrt(vx * vx + vz * vz)
    d.chasing = (c.chasing and c.chasing.Value == true) or m:GetAttribute("Chasing") == true
    d.attacking = m:GetAttribute("Attacking") == true
    d.alerted = m:GetAttribute("Alerted") == true

    local function targetsLocalPlayer(value)
        if value == nil then return false end
        if U.isMe(value) then return true end
        local targetName = tostring(value)
        return targetName == LP.Name
            or targetName == tostring(LP.UserId)
            or targetName == LP.DisplayName
    end

    d.hunted = targetsLocalPlayer(m:GetAttribute("DessaHuntTarget"))
        or targetsLocalPlayer(m:GetAttribute("DessaPreferTarget"))
    local cv = c.chasingValue and c.chasingValue.Value or nil
    d.chaseMe = d.hunted or (d.chasing and (cv == nil or targetsLocalPlayer(cv)))
    -- Dessa can send a Twisted to a machine: Twisted.DessaAlarmTarget == machine.DessaAlarmId
    local alarmId = m:GetAttribute("DessaAlarmTarget")
    if type(alarmId) == "number" then
        local room = W.room()
        local folder = room and room:FindFirstChild("Generators")
        for _, g in ipairs(folder and folder:GetChildren() or {}) do
            if g:GetAttribute("DessaAlarmId") == alarmId then
                d.dest = U.posOf(g)
                break
            end
        end
    end
    d.coerced = m:GetAttribute("DessaCoerced") == true or m:GetAttribute("DessaBreakOffWarn") == true
    d.controlled = d.coerced or type(alarmId) == "number"
        or (m:GetAttribute("DessaHuntTarget") or "") ~= ""
        or (m:GetAttribute("DessaPreferTarget") or "") ~= ""
    -- actually chasing me, not just ordered by Dessa
    d.realChase = d.chasing and (cv == nil or targetsLocalPlayer(cv))
    return d
end

local function hasLOS(from, to, ignore)
    losParams.FilterDescendantsInstances = ignore
    return workspace:Raycast(from, to - from, losParams) == nil
end

function T.assess(force)
    local now = os.clock()
    if (not force) and cache and now - cacheT < 0.15 then return cache end
    local res = { level = 0, chaseEta = math.huge, minDist = math.huge, mons = {}, leaveGen = false }
    cache, cacheT = res, now
    local c, hrp = U.char()
    if not hrp then return res end
    local mp = hrp.Position
    local sf = U.safety()
    local room = W.room()
    local ignore = { c }
    local mf = room and room:FindFirstChild("Monsters")
    if mf then ignore[#ignore + 1] = mf end

    for _, m in ipairs(T.listMonsters(room)) do
        local d = T.read(m, now)
        -- toggle: leave Dessa-controlled Twisteds out of every check until they chase me
        -- the Twisted being led to a cage is not treated as a threat
        -- Dessa does not hurt by standing near: her attacks are dodged separately
        local isDessa = CFG.DessaDodge and (m:GetAttribute("DessaMode") ~= nil
            or game:GetService("CollectionService"):HasTag(m, "TwistedDessa"))
        if d and not isDessa and m ~= S.lureTarget and not (CFG.IgnoreDessa and d.controlled and not d.realChase) then
            local dx, dz = d.pos.X - mp.X, d.pos.Z - mp.Z
            local dist = math.sqrt(dx * dx + dz * dz)
            d.dist = dist
            d.pred = Vector3.new(d.pos.X + d.vx * 1.5, d.pos.Y, d.pos.Z + d.vz * 1.5)
            if S.underground or math.abs(d.pos.Y - mp.Y) < 45 then
                local sp = d.walk
                if d.chasing or d.hunted then sp = d.run end
                if d.speed > sp then sp = d.speed end
                local eta = math.max(0, dist - d.kill) / math.max(sp, 4)
                d.eta = eta
                local toMe = -(d.vx * dx + d.vz * dz) / math.max(dist, 0.1)
                d.approachSpeed = toMe
                local lvl = 0
                local near = dist < (d.instant * sf + 4)
                local closingFast = toMe > 3.5 and dist < math.max(70, d.instant * sf + 25)
                local activeNearby = d.chasing and dist < math.max(58, d.instant * sf + 15)

                if (d.attacking and dist < 38 * sf)
                    or dist < d.kill + 9
                    or (d.chaseMe and eta < 3.2 * sf)
                    or (toMe > 9 and dist - d.kill < toMe * 2.8) then
                    lvl = 3
                elseif (d.chaseMe and eta < 9 * sf)
                    or near
                    or (d.alerted and dist < d.instant * sf + 30)
                    or closingFast
                    or activeNearby then
                    lvl = 2
                elseif d.chaseMe or dist < d.instant + 30
                    or (dist < d.vision * 0.9 * sf and hasLOS(d.pos + Vector3.new(0, 2, 0), mp, ignore)) then
                    lvl = 1
                end
                d.level = lvl
                d.los = dist < 90 and hasLOS(d.pos + Vector3.new(0, 2, 0), mp, ignore)
                if lvl > res.level then res.level = lvl; res.worst = d end
                if d.chaseMe and eta < res.chaseEta then res.chaseEta = eta end
                if dist < res.minDist then res.minDist = dist end
                if lvl >= 2 and dist < d.instant * sf + 10 then res.leaveGen = true end
            end
            res.mons[#res.mons + 1] = d
        end
    end
    S.dessaOnMe = false
    for _, d in ipairs(res.mons) do
        if d.hunted then S.dessaOnMe = true end
    end
    if res.level >= 3 or res.chaseEta < 7 * sf then res.leaveGen = true end
    if res.level >= 2 then S.lastDanger = now end
    S.threat = res.level
    return res
end

function T.isHot(m)

        local dist = m.dist
        if dist and m.level then -- same floor only
            local idleSmall = m.vision <= 24 -- idle Razzle / Blot
            local range = idleSmall and (m.kill + 6) or CFG.SelfDist
            if dist <= m.kill + 8 then return true end
            -- Dessa sent it at me: leave early, even through walls
            if m.hunted and (dist <= 90 or (m.eta or math.huge) < 8) then return true end
            -- Dessa sent it to a spot next to me
            if m.dest and dist <= 80 then
                local _, root = U.char()
                if root and U.flat(root.Position, m.dest) <= 30 then return true end
            end
            if m.chaseMe and (dist <= 90 or (m.eta or math.huge) < 4) then return true end
            if m.attacking and dist <= 38 then return true end
            if m.los and dist <= range then return true end
            if m.los and not idleSmall and (m.approachSpeed or 0) > 3.5 and dist <= range + 12 then
                return true
            end
        end
    return false
end

-- Twisteds that threatened me recently stay threats after I break line of sight
local recentThreat = setmetatable({}, { __mode = "k" })
local MEMORY_SECONDS = 5

function T.shouldEvade(thr)
    if not thr or CFG.NoSelfDist then return false end
    local now = os.clock()
    local evade = false
    for _, m in ipairs(thr.mons or {}) do
        if T.isHot(m) then
            recentThreat[m.model] = now
            evade = true
        else
            local seen = recentThreat[m.model]
            if seen and m.dist and m.level then
                local close = m.dist <= math.max(45, CFG.SelfDist + 15)
                -- still chasing or right next to me: do not forget it yet
                if close and (m.chasing or m.dist <= m.kill + 20) then
                    recentThreat[m.model] = now
                    evade = true
                elseif close and now - seen < MEMORY_SECONDS then
                    evade = true
                end
            end
        end
    end
    return evade
end

function T.nearMachine(pos, mons)
    if CFG.NoMachineDist then return false end
    for _, m in ipairs(mons) do
        if m.dest and U.flat(pos, m.dest) <= CFG.MachineDist then return true end
        if m.level then -- same floor only
            local r = (m.vision <= 24) and (m.kill + 6) or CFG.MachineDist
            local d = U.flat(pos, m.pos)
            -- behind a wall only counts when very close
            if d <= r and (d <= 15 or hasLOS(m.pos + Vector3.new(0, 2, 0), pos + Vector3.new(0, 1, 0), { LP.Character, m.model })) then
                return true
            end
        end
    end
    return false
end

function T.riskAt(pos, mons)
    local r = 0
    local sf = U.safety()
    for _, m in ipairs(mons) do
        local d = U.flat(pos, m.pos)
        if m.pred then d = math.min(d, U.flat(pos, m.pred)) end
        local reach = math.min(m.vision, m.instant * 1.7 + 12) * sf
        if m.chaseMe then reach = m.vision * sf end
        if d < reach then
            local w = 1 - d / reach
            if m.hunted then w = w * 2.2 elseif m.chasing then w = w * 1.6 end
            if d < m.instant * sf + 6 then w = w + 1.5 end
            r = r + w
        end
        if m.dest then
            local dd = U.flat(pos, m.dest)
            if dd < 38 * sf then r = r + 0.9 * (1 - dd / (38 * sf)) end
        end
    end
    return r
end


function T.nearPoint(pos, mons, extra)
    local sf = U.safety()
    for _, m in ipairs(mons) do
        local r = math.max(m.instant * sf + 18, 40) + (extra or 0)
        if U.flat(pos, m.pos) < r then return true, m end
        if m.dest and U.flat(pos, m.dest) < 30 * sf then return true, m end
    end
    return false
end


function T.escapeRouteRisk(from, to, mons, speed)
    local move = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
    local distance = move.Magnitude
    if distance < 0.1 then return 0, 0, 0 end

    speed = math.max(14, speed or 24)
    local travelTime = math.clamp(distance / speed, 0.2, 3.5)
    local playerVelocity = move.Unit * speed
    local minEndDistance = math.huge
    local minGap = math.huge
    local risk = 0
    local fromFlat = Vector3.new(from.X, 0, from.Z)

    for _, m in ipairs(mons) do
        local monsterPos = Vector3.new(m.pos.X, 0, m.pos.Z)
        local relative = monsterPos - fromFlat
        local monsterVelocity = Vector3.new(m.vx or 0, 0, m.vz or 0)

        -- If the monster is targeting this player but its replicated velocity is
        -- stale, estimate its movement toward the player's current position.
        if m.chaseMe and monsterVelocity.Magnitude < 2 then
            local towardPlayer = fromFlat - monsterPos
            if towardPlayer.Magnitude > 0.1 then
                monsterVelocity = towardPlayer.Unit * math.max(m.run or 18, 18)
            end
        end
        if monsterVelocity.Magnitude > 45 then
            monsterVelocity = monsterVelocity.Unit * 45
        end

        local relativeVelocity = monsterVelocity - playerVelocity
        local rv2 = relativeVelocity:Dot(relativeVelocity)
        local closestTime = 0
        if rv2 > 0.01 then
            closestTime = math.clamp(-relative:Dot(relativeVelocity) / rv2, 0, travelTime)
        end

        local closest = (relative + relativeVelocity * closestTime).Magnitude
        local finish = (relative + relativeVelocity * travelTime).Magnitude
        minGap = math.min(minGap, closest)
        minEndDistance = math.min(minEndDistance, finish)

        local safeRadius = math.max((m.kill or 4) + 12, (m.instant or 30) * 0.85 + 8)
        if m.attacking then safeRadius = math.max(safeRadius, 42) end

        if closest < safeRadius then
            risk = risk + (safeRadius - closest) * 9 + 100
        end
        if finish < safeRadius + 16 then
            risk = risk + (safeRadius + 16 - finish) * 5 + 45
        end
        if m.hunted and finish < safeRadius + 24 then
            risk = risk + 100
        end
        if m.dest then
            local alarmDistance = U.flat(to, m.dest)
            if alarmDistance < 38 then
                risk = risk + (38 - alarmDistance) * 3
            end
        end
    end

    if minEndDistance == math.huge then minEndDistance = 500 end
    if minGap == math.huge then minGap = 500 end
    return risk, minEndDistance, minGap
end

function T.refuge(thr, avoidPos)
    local _, hrp = U.char()
    if not hrp then return nil end

    local me = hrp.Position
    local cands = {}
    local floorParams = RaycastParams.new()
    floorParams.FilterType = Enum.RaycastFilterType.Exclude
    floorParams.RespectCanCollide = true
    floorParams.FilterDescendantsInstances = { LP.Character }
    local function add(pos, bonus)
        -- through walls: never pick a spot with no floor under it (outside the map)
        if CFG.ThroughWalls and typeof(pos) == "Vector3"
            and not workspace:Raycast(pos + Vector3.new(0, 2, 0), Vector3.new(0, -14, 0), floorParams) then
            return
        end
        if typeof(pos) == "Vector3" then
            cands[#cands + 1] = { pos = pos, bonus = bonus or 0 }
        end
    end

    -- Generate wide radial escape directions away from the player's current position.
    local escapeRadii = { 24, 36, 50, 65 }
    for direction = 0, 15 do
        local angle = (math.pi * 2 * direction) / 16
        local dx, dz = math.cos(angle), math.sin(angle)
        for _, radius in ipairs(escapeRadii) do
            add(Vector3.new(me.X + dx * radius, me.Y, me.Z + dz * radius), 0)
        end
    end

    local escapeSpeed = math.clamp((CFG.Speed or 20) * 1.05 * (S.speedMul or 1), 14, 20)
    local best, bestScore = nil, -math.huge

    for _, candidate in ipairs(cands) do
        local distance = U.flat(candidate.pos, me)
        if distance > 6 then
            local routeRisk, endDistance, closestDistance = T.escapeRouteRisk(me, candidate.pos, thr.mons, escapeSpeed)
            
            -- Hard filter: Discard any route where the closest approach to a Twisted is unsafe
            if routeRisk == 0 and closestDistance > 16 then
                local score = math.min(endDistance, 55) * 2.5 + closestDistance * 0.5 - distance * 0.8

                if avoidPos and U.flat(candidate.pos, avoidPos) < 28 then
                    score = -math.huge
                end

                for _, m in ipairs(thr.mons) do
                    if score > bestScore and U.flat(m.pos, candidate.pos) < 70
                        and hasLOS(m.pos + Vector3.new(0, 2, 0), candidate.pos, { LP.Character, m.model }) then
                        score = score - 45
                    end
                end

                if score > bestScore then
                    best = candidate.pos
                    bestScore = score
                end
            end
        end
    end

    -- If every route is risky, choose the least dangerous reachable direction
    -- rather than standing still while a Twisted closes in.
    if not best then
        for _, candidate in ipairs(cands) do
            local routeRisk, endDistance, closestDistance = T.escapeRouteRisk(me, candidate.pos, thr.mons, escapeSpeed)
            local score = endDistance * 1.5 + closestDistance * 0.2 - routeRisk * 50
            if avoidPos and U.flat(candidate.pos, avoidPos) < 28 then
                score = -math.huge
            end
            if score > bestScore then
                best = candidate.pos
                bestScore = score
            end
        end
    end

    return best
end



local B = {}
local M = {}
local noclipOn, ncStore = false, {}
local ncAddedConn

function M.setNoclip(on)
    if noclipOn == on then return end
    noclipOn = on

    if on then
        local char = LP.Character
        if not char then
            noclipOn = false
            return
        end

        local function disablePart(part)
            if part:IsA("BasePart") and ncStore[part] == nil then
                ncStore[part] = part.CanCollide
                if part.CanCollide then
                    part.CanCollide = false
                end
            end
        end

        for _, part in ipairs(char:GetDescendants()) do
            disablePart(part)
        end
        ncAddedConn = char.DescendantAdded:Connect(disablePart)
    else
        if ncAddedConn then
            ncAddedConn:Disconnect()
            ncAddedConn = nil
        end
        for part, original in pairs(ncStore) do
            if part.Parent then
                part.CanCollide = original
            end
        end
        table.clear(ncStore)
    end
end






local wallStore, wallConn = {}, nil

function M.setWalls(on)
    CFG.ThroughWalls = on
    if on and not wallConn then
        wallConn = RunService.Stepped:Connect(function()
            local char = LP.Character
            if not char then return end
            for _, p in ipairs(char:GetDescendants()) do
                if p:IsA("BasePart") and p.CanCollide then
                    wallStore[p] = true
                    p.CanCollide = false
                end
            end
        end)
    elseif not on and wallConn then
        wallConn:Disconnect()
        wallConn = nil
        for p in pairs(wallStore) do
            if p.Parent then p.CanCollide = true end
        end
        table.clear(wallStore)
    end
end

M.sunk = nil
M.g0 = nil

function M.lagback(kind)
    S.stats.lagbacks = S.stats.lagbacks + 1
    S.lastLag = os.clock()
    -- Reduce speed after a server correction and recover gradually.
    S.speedMul = math.max(0.55, S.speedMul * 0.70)
    if S.underground and (CFG.SinkDrop or 0) > 0 then
        CFG.SinkDrop = math.floor(CFG.SinkDrop * 0.5)
    end
    U.log("lag-back detected:", kind, "speedMul", S.speedMul, "drop", CFG.SinkDrop)
end

bind(RunService.Heartbeat, function(dt)
    if S.speedMul < 1 and os.clock() - S.lastLag > 6 then
        S.speedMul = math.min(1, S.speedMul + 0.05 * dt)
    end
    local s = M.sunk
    if not s or not s.hrp.Parent then return end
    local hrp = s.hrp
    hrp.AssemblyLinearVelocity = Vector3.zero
    hrp.AssemblyAngularVelocity = Vector3.zero
    if s.moving then return end
    local d = (hrp.Position - s.pin.Position).Magnitude
    if d > 0.25 then
        if d > 8 then M.lagback("pin") end
        hrp.CFrame = s.pin
    end
end)

function M.tweenTo(cf, dur, style)
    local s = M.sunk
    if not s or not s.hrp.Parent then return end
    s.moving = true
    local tw = TweenService:Create(s.hrp, TweenInfo.new(dur, style or Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
        { CFrame = cf })
    tw:Play()
    task.wait(dur + 0.03)
    s.moving = false
    if s.hrp.Parent then s.pin = cf end
end

function M.release()
    M.sunk = nil
    if M.g0 then
        workspace.Gravity = M.g0
        M.g0 = nil
    end
    S.underground = false
    local _, hrp = U.char()
    if hrp then hrp.AssemblyLinearVelocity = Vector3.zero end
    M.setNoclip(false)
end


function M.sink(depth, speed)
    local _, hrp = U.char()
    if not hrp or M.sunk then return end
    speed = math.max(2, speed)
    local origin = hrp.CFrame
    M.setNoclip(true)
    M.g0 = M.g0 or workspace.Gravity
    workspace.Gravity = 0
    hrp.AssemblyLinearVelocity = Vector3.zero
    local s = { hrp = hrp, origin = origin, pin = origin }
    M.sunk = s
    S.underground = true   
    M.tweenTo(origin - Vector3.new(0, depth, 0), depth / speed)

    
    local drop = CFG.SinkDrop or 0
    if M.sunk == s and drop > 0 and hrp.Parent then
        s.moving = true
        workspace.Gravity = M.g0
        task.wait(0.2)
        workspace.Gravity = 0
        if M.sunk == s and hrp.Parent then
            s.pin = hrp.CFrame - Vector3.new(0, drop, 0)
            hrp.CFrame = s.pin
            hrp.AssemblyLinearVelocity = Vector3.zero
            s.moving = false
            M.tweenTo(s.pin - Vector3.new(0, 0.5, 0), 1)
        end
    end
end

function M.surface(speed)
    local s = M.sunk
    if s and s.hrp and s.hrp.Parent then
        
        local hrp = s.hrp
        local target = s.origin
        if not s.explicit then
            target = CFrame.new(hrp.Position.X, s.origin.Position.Y, hrp.Position.Z)
        end
        local depth = math.abs(target.Position.Y - hrp.Position.Y)
        local dur = math.min(3, math.max(0.2, depth / math.max(2, speed)))
        M.tweenTo(target, dur)
    end
    M.release()
end


function M.tunnel(dest)
    local _, hrp = U.char()
    if not hrp then return "failed" end
    setStatus("Twisted near - going underground")
    M.sink(CFG.SinkDepth, CFG.SinkSpeed)
    local s = M.sunk
    if not s or not hrp.Parent then return "failed" end
    local cur = hrp.Position
    local under = Vector3.new(dest.X, cur.Y, dest.Z)
    local dur = math.max(0.1, (under - cur).Magnitude / math.max(10, CFG.Speed * S.speedMul))
    setStatus("Moving underground")
    M.tweenTo(CFrame.new(under), dur, Enum.EasingStyle.Linear)
    
    local t0 = os.clock()
    while running and U.alive() and os.clock() - t0 < 15 and not B.panicOn() do
        local t = T.assess(true)
        local near = T.nearPoint(dest, t.mons, -12)
        if not near then break end
        setStatus("Waiting underground")
        task.wait(0.2)
    end
    setStatus("Rising to generator")
    if M.sunk == s then
        s.origin = CFrame.new(dest)
        s.explicit = true
    end
    M.surface(CFG.SinkSpeed * 1.5)
    return "arrived"
end

function M.groundOffset(hrp, char)
    local rp = RaycastParams.new()
    rp.FilterType = Enum.RaycastFilterType.Exclude
    rp.FilterDescendantsInstances = { char }
    local r = workspace:Raycast(hrp.Position, Vector3.new(0, -12, 0), rp)
    if r then
        local off = hrp.Position.Y - r.Position.Y
        if off > 1 and off < 8 then return off end
    end
    return 3
end

function M.path(from, to)
    local ok, wps = pcall(function()
        local path = PathfindingService:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 8 })
        path:ComputeAsync(from, to)
        if path.Status ~= Enum.PathStatus.Success then return nil end
        return path:GetWaypoints()
    end)
    if ok and wps and #wps > 1 then return wps end
    return nil
end


function M.moveTo(dest, opts)
    opts = opts or {}
    local char, hrp, hum = U.char()
    if not hrp then return "failed" end

    local stop = opts.stop or 3
    local speed = opts.speed or CFG.Speed
    local mode = opts.mode or CFG.Mode
    -- Cap client movement; the adaptive multiplier lowers it after corrections.
    speed = math.clamp(speed, 12, 20)

    if (hrp.Position - dest).Magnitude <= stop then return "arrived" end

    local off = M.groundOffset(hrp, char)
    local points
    if not (opts.direct or CFG.ThroughWalls) then
        -- Route all normal modes through the navigation mesh, not straight through walls.
        local waypoints = M.path(hrp.Position, dest)
        if not waypoints then return "blocked" end
        points = {}
        for i = 2, #waypoints do
            local point = waypoints[i].Position + Vector3.new(0, off, 0)
            if waypoints[i].Action == Enum.PathWaypointAction.Jump then
                point = point + Vector3.new(0, 0.5, 0)
            end
            points[#points + 1] = point
        end
        if #points == 0 then
            points[1] = dest
        else
            points[#points] = dest
        end
    else
        points = { dest }
    end

    if opts.precheck and CFG.SmartDodge then
        local monsters = T.assess().mons
        local previous = hrp.Position
        for _, point in ipairs(points) do
            for _, monster in ipairs(monsters) do
                local limit = math.max(monster.instant * U.safety() * 0.8, monster.kill + 14)
                if U.segDist(previous, point, monster.pos) < limit
                    or U.segDist(previous, point, monster.pred or monster.pos) < limit then
                    return "blocked"
                end
            end
            previous = point
        end
    end

    local result = "arrived"
    local lastCheck = 0
    local lastPos = hrp.Position
    local lastPosT = os.clock()
    local index = 1
    local expectedPosition

    while index <= #points and running do
        if not U.alive() then result = "aborted"; break end
        char, hrp, hum = U.char()
        if not hrp then result = "failed"; break end

        local now = os.clock()
        if S.dodging then result = "aborted"; break end
        if opts.abort and opts.abort() then result = "aborted"; break end
        local position = hrp.Position

        if expectedPosition and (position - expectedPosition).Magnitude > 4.0 then
            M.lagback("movement correction")
            task.wait(0.22)
            char, hrp, hum = U.char()
            if not hrp then result = "failed"; break end
            position = hrp.Position
        end
        expectedPosition = nil

        local target = points[index]
        local isFinal = index == #points
        local delta = target - position
        local distance = delta.Magnitude

        if isFinal and distance <= stop then
            break
        elseif not isFinal and distance <= 3.5 then
            index = index + 1
        else
            if opts.guard and now - lastCheck > 0.2 then
                lastCheck = now
                local ahead = position + (distance > 0.1 and delta.Unit or Vector3.zero) * math.min(distance, 10)
                if opts.guard(ahead) then result = "blocked"; break end
            end

            if mode == "Walk" then
                hum:MoveTo(target)
                task.wait(0.12)
            elseif mode == "Plus" then
                local moveSpeed = math.max(4, math.min(20, speed * S.speedMul))
                local chunk = math.min(distance, moveSpeed * 0.18)
                if chunk > 0.05 then
                    local nextPosition = position + delta.Unit * chunk
                    local flatDirection = Vector3.new(delta.X, 0, delta.Z)
                    local nextCFrame = flatDirection.Magnitude > 0.05
                        and CFrame.new(nextPosition, nextPosition + flatDirection)
                        or (CFrame.new(nextPosition) * (hrp.CFrame - hrp.CFrame.Position))
                    local duration = chunk / moveSpeed
                    expectedPosition = nextPosition
                    local tween = TweenService:Create(
                        hrp,
                        TweenInfo.new(duration, Enum.EasingStyle.Linear),
                        { CFrame = nextCFrame }
                    )
                    tween:Play()
                    task.wait(duration + 0.02)
                    pcall(function() tween:Cancel() end)
                else
                    task.wait(0.05)
                end
            else
                local dt = RunService.Heartbeat:Wait()
                local step = math.min(distance, math.min(20, speed * S.speedMul) * math.min(dt, 0.1))
                if distance > 0.01 then
                    local nextPosition = position + delta.Unit * step
                    expectedPosition = nextPosition
                    local flatDirection = Vector3.new(delta.X, 0, delta.Z)
                    if flatDirection.Magnitude > 0.05 then
                        hrp.CFrame = CFrame.new(nextPosition, nextPosition + flatDirection)
                    else
                        hrp.CFrame = CFrame.new(nextPosition) * (hrp.CFrame - hrp.CFrame.Position)
                    end
                end
            end

            -- Do not fall back to straight-line noclip when a waypoint is blocked.
            if now - lastPosT > 2 then
                if (hrp.Position - lastPos).Magnitude < 0.5 then
                    result = "blocked"
                    break
                end
                lastPos = hrp.Position
                lastPosT = now
            end
        end
    end

    M.setNoclip(false)
    return result
end





local A = {}

function A.fire(pr)
    if not pr or not pr.Parent then return false end
    if fireproximityprompt then
        local ok = pcall(fireproximityprompt, pr)
        if ok then return true end
    end
    pcall(function()
        pr:InputHoldBegin()
        task.wait((pr.HoldDuration or 0) + 0.05)
        pr:InputHoldEnd()
    end)
    return true
end

function A.engaged(gen)
    if GameContext and GameContext.currentgenerator == gen.model then return true end
    for _, c in ipairs(gen.stats:GetChildren()) do
        if c:IsA("ObjectValue") and c.Name:match("^ActivePlayer%d*$") and U.isMe(c.Value) then return true end
    end
    return false
end

function A.currentEngagedModel()
    if GameContext and typeof(GameContext.currentgenerator) == "Instance" and GameContext.currentgenerator.Parent then
        return GameContext.currentgenerator
    end
    
    local room = W.room()
    local folder = room and room:FindFirstChild("Generators")
    if folder then
        for _, g in ipairs(folder:GetChildren()) do
            local st = g:FindFirstChild("Stats")
            if st then
                for _, c in ipairs(st:GetChildren()) do
                    if c:IsA("ObjectValue") and c.Name:match("^ActivePlayer%d*$") and U.isMe(c.Value) then return g end
                end
            end
        end
    end
    return nil
end

function A.leave(model)
    model = model or A.currentEngagedModel()
    -- Barnaby arcade has its own leave event
    local arcadeId = model and model:GetAttribute("BarnabyId")
    local leaveEvent = Events and Events:FindFirstChild("BarnabyLeaveEvent")
    if arcadeId and leaveEvent then pcall(function() leaveEvent:FireServer(arcadeId) end) end
    if StopPort then pcall(function() StopPort:fire("activated") end) end
    task.wait(0.15)
    if model and model.Parent then
        local st = model:FindFirstChild("Stats")
        if st then
            local still = (GameContext and GameContext.currentgenerator == model)
            if not still then
                for _, c in ipairs(st:GetChildren()) do
                    if c:IsA("ObjectValue") and c.Name:match("^ActivePlayer%d*$") and U.isMe(c.Value) then still = true end
                end
            end
            if still then
                local r = st:FindFirstChild("StopInteracting")
                if r then pcall(function() r:FireServer("Stop") end) end
            end
        end
    end
end


function A.doGen(obj, abortMove, shouldLeave)
    local gen = obj.gen
    local slot = obj.slot
    local stand = W.slotStand(gen, slot)
    if not stand then return "failed" end
    local r
    local thr0 = T.assess(true)
    if U.hover() and CFG.Underground and CFG.SmartDodge and (obj.under or T.nearPoint(stand, thr0.mons)) then
        r = M.tunnel(stand)
    else
        setStatus("Going to generator")
        local careful = os.clock() - S.patienceFrom < 15
        local checkRoute = not (CFG.NoSelfDist or CFG.NoMachineDist)
        r = M.moveTo(stand, { stop = 1.8, abort = abortMove, guard = checkRoute and obj.guard or nil, precheck = checkRoute and careful })
        if r == "blocked" then
            if U.hover() and CFG.Underground and CFG.SmartDodge then
                r = M.tunnel(stand)
            else
                -- Back off this generator instead of recomputing its route every tick.
                S.cool[gen.model] = os.clock() + 4.0
                setStatus("Waiting for Twisted to move")
                return "failed"
            end
        end
    end
    if r ~= "arrived" then return r == "aborted" and "aborted" or "failed" end

    local st = gen.stats
    local done = st:FindFirstChild("Completed")
    local cur = st:FindFirstChild("CurrentAmount")
    local lastVal = cur and cur.Value or 0
    local attempts = 0
    S.lastProgress = os.clock()
    while running do
        if not gen.model.Parent or (done and done.Value == true) then
            S.stats.gens = S.stats.gens + 1
            return "done"
        end
        if not U.alive() or S.dodging then return "aborted" end
        local thr = T.assess()
        if CFG.SmartDodge and (shouldLeave(thr) or T.nearMachine(stand, thr.mons)) then
            if A.engaged(gen) then A.leave(gen.model) end
            return "aborted"
        end
        if not A.engaged(gen) then
            attempts = attempts + 1
            if attempts > 6 then return "failed" end
            if not W.slotFree(gen, slot) then
                local s2 = W.bestSlot(gen)
                if not s2 then return "failed" end
                slot = s2
                stand = W.slotStand(gen, slot)
                M.moveTo(stand, { stop = 1.8, abort = abortMove })
            end
            setStatus("Starting generator")
            A.fire(slot.prompt)
            local t0 = os.clock()
            while os.clock() - t0 < 1.4 and not A.engaged(gen) and running do task.wait(0.08) end
            S.lastProgress = os.clock()
        else
            setStatus(string.format("Extracting (%s)", slot.mg))
            if cur and cur.Value ~= lastVal then
                lastVal = cur.Value
                S.lastProgress = os.clock()
            end
            if os.clock() - S.lastProgress > 25 then
                S.lastProgress = os.clock()
                A.leave(gen.model)
                attempts = attempts + 1
            end
            task.wait(0.1)
        end
    end
    return "aborted"
end

function A.doCapsule(obj, abortMove)
    local pr = obj.prompt
    local p = U.promptPos(pr)
    if not p then return "failed" end
    setStatus(obj.kind == "item" and ("Collecting " .. obj.name) or "Collecting capsule")
    local stop = math.max(2.5, (pr.MaxActivationDistance or 6) - 2.2)
    local r = M.moveTo(p, { stop = stop, abort = abortMove, guard = (not CFG.NoSelfDist) and obj.guard or nil, precheck = not CFG.NoSelfDist })
    if r == "blocked" then S.cool[obj.key or pr] = os.clock() + 6 end
    if r ~= "arrived" then return r == "aborted" and "aborted" or "failed" end
    if CFG.SmartDodge and T.shouldEvade(T.assess(true)) then
        return "aborted"
    end
    for _ = 1, 3 do
        if not pr.Parent then break end
        if CFG.SmartDodge and T.shouldEvade(T.assess()) then
            return "aborted"
        end
        A.fire(pr)
        task.wait(0.2)
    end
    if obj.kind == "item" then
        -- if the pickup did not go through, leave it alone for a while
        if pr.Parent then S.cool[obj.key or pr] = os.clock() + 20 end
    else
        S.stats.caps = S.stats.caps + 1
    end
    return "done"
end

function A.doExit(abortMove)
    local el = W.elevator()
    local p = el and U.posOf(el)
    if not p then return false end
    setStatus("Heading to elevator")
    M.moveTo(p + Vector3.new(0, 3, 0), { stop = 4, abort = abortMove })
    return true
end




local K = { fired = setmetatable({}, { __mode = "k" }), lastCircle = 0, lastTap = 0 }

function K.tap()
    if SkillPort then
        pcall(function() SkillPort:fire("tap") end)
    elseif VIM then
        pcall(function()
            VIM:SendKeyEvent(true, Enum.KeyCode.Space, false, game)
            VIM:SendKeyEvent(false, Enum.KeyCode.Space, false, game)
        end)
    end
end

bind(RunService.Heartbeat, function()
    if not CFG.AutoSkill or not running then return end
    local now = os.clock()

    
    if SkillPort then
        local h = SkillPort:get("horizontal")
        if type(h) == "table" and h.sweepAt and h.goldStart and not K.fired[h] then
            local judge = SkillPort:get("horizontalJudge")
            local hit = false
            if type(judge) == "function" then
                local ok, a, b = pcall(judge)
                hit = ok and b == true
            else
                local p = (now - h.sweepAt) / (h.sweepDuration or 2)
                hit = p >= h.goldStart + (h.goldSize or 0.1) * 0.25 and p <= h.goldStart + (h.goldSize or 0.1)
            end
            if hit then
                K.fired[h] = true
                K.tap()
            end
        end
    end

    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return end
    local tapReady = (not SkillPort) or SkillPort:get("tapButton") == true

    
    local cg = pg:FindFirstChild("CircleSkillCheckGui")
    local frame = cg and cg:FindFirstChild("SkillCheckFrame")
    if frame and frame.Visible and tapReady and now - K.lastCircle > 0.6 then
        local cont = frame:FindFirstChild("Container")
        local sc = cont and cont:FindFirstChild("ShrinkingCircle")
        local yc = cont and cont:FindFirstChild("YellowCircle")
        local hole = cont and cont:FindFirstChild("CenterHole")
        if sc and yc and hole then
            local r, yo, ho = sc.Size.X.Offset, yc.Size.X.Offset, hole.Size.X.Offset
            if yo > ho and r <= yo - (yo - ho) * 0.4 and r >= ho - 2 then
                K.lastCircle = now
                K.tap()
            end
        end
    end

    
    local tg = pg:FindFirstChild("TreadmillTapSkillCheckGui")
    local tf = tg and tg:FindFirstChild("TapSkillCheckFrame")
    if tf and tf.Visible and tapReady and now - K.lastTap > (0.08 + math.random() * 0.03) then
        K.lastTap = now
        K.tap()
    end
end)

-- Barnaby arcade: plays the minigame by flapping through the gaps -----------
do
    local world, fish, obj, lastScan, lastFlap, lastY, vel = nil, nil, nil, 0, 0, nil, 0

    local function findGame()
        local pg = LP:FindFirstChild("PlayerGui")
        if not pg then return nil end
        for _, d in ipairs(pg:GetDescendants()) do
            if d:IsA("WorldModel") and not d:FindFirstAncestor("BarnabyLiveMirror") then
                for _, c in ipairs(d:GetChildren()) do
                    -- the fish is the invisible 1x1x1 part on the left side
                    if c:IsA("BasePart") and c.Transparency == 1 and c.Position.X < -1
                        and (c.Size - Vector3.new(1, 1, 1)).Magnitude < 0.05 then
                        return d, c
                    end
                end
            end
        end
        return nil
    end

    -- executor API (getgc): the game's own fish object, if available
    local function findObject(part)
        if not getgc then return nil end
        local ok, found = pcall(function()
            for _, t in ipairs(getgc(true)) do
                if type(t) == "table" and rawget(t, "Part") == part and rawget(t, "Velocity_Y") ~= nil then
                    return t
                end
            end
        end)
        return ok and found or nil
    end

    -- gap of the next pipe that has not passed the fish yet
    local function nextGap()
        local best, bestX, low, high = nil, math.huge, nil, nil
        for _, m in ipairs(world:GetChildren()) do
            if m.Name == "ObstacleSet" and m:IsA("Model") then
                local parts = {}
                for _, c in ipairs(m:GetChildren()) do
                    if c:IsA("BasePart") and c ~= m.PrimaryPart and c.Name ~= "BarnabyCoin" then
                        parts[#parts + 1] = c
                    end
                end
                if #parts >= 2 then
                    table.sort(parts, function(a, b) return a.Position.Y < b.Position.Y end)
                    local lower, upper = parts[1], parts[#parts]
                    local x = lower.Position.X
                    if x + lower.Size.X / 2 > fish.Position.X - 0.7 and x < bestX then
                        best, bestX = m, x
                        low = lower.Position.Y + lower.Size.Y / 2
                        high = upper.Position.Y - upper.Size.Y / 2
                    end
                end
            end
        end
        if best then return low, high end
        return nil
    end

    local function flap()
        if obj then
            pcall(function() obj:Jump() end)
        elseif VIM then
            pcall(function()
                VIM:SendKeyEvent(true, Enum.KeyCode.Space, false, game)
                VIM:SendKeyEvent(false, Enum.KeyCode.Space, false, game)
            end)
        end
    end

    bind(RunService.Heartbeat, function(dt)
        if not CFG.AutoSkill or not running then return end
        local now = os.clock()
        if not fish or not fish.Parent or fish.Parent ~= world then
            fish, obj, lastY = nil, nil, nil
            if now - lastScan < 0.5 then return end
            lastScan = now
            if not A.currentEngagedModel() then return end
            world, fish = findGame()
            if not fish then return end
            obj = findObject(fish)
        end

        local y = fish.Position.Y
        if obj then
            vel = obj.Velocity_Y * 60
        elseif lastY and dt > 0 then
            vel = (y - lastY) / dt
        end
        lastY = y

        local low, high = nextGap()
        local floorY = low and (low + math.min(2, (high - low) * 0.15)) or -3
        -- flap only while falling: stacked flaps overshoot the gap
        if y + vel * 0.02 <= floorY and vel <= 5 and now - lastFlap > 0.12 then
            lastFlap = now
            flap()
        end
    end)
end

local function onMiss()
    local now = os.clock()
    if S.lastMissAt and now - S.lastMissAt < 0.5 then return end
    S.lastMissAt = now
    S.stats.misses = S.stats.misses + 1
    S.misses[#S.misses + 1] = now
    S.alertUntil = now + 9
end

if SkillPort then
    local c = SkillPort:on("result", function(kind)
        if kind == "miss" then onMiss() end
    end)
    conns[#conns + 1] = c
end
if Events and Events:FindFirstChild("GeneratorUpdate") then
    bind(Events.GeneratorUpdate.OnClientEvent, function(gen, act)
        if act == "Fail" then onMiss() end
    end)
end




function B.pickObjective(thr, room)
    local c, hrp = U.char()
    if not hrp then return nil end
    local me = hrp.Position
    local mons = thr.mons
    local sf = CFG.MaxRisk + math.min(1.8, math.max(0, (os.clock() - S.patienceFrom - 12) / 15) * 0.5)
    local cands = {}
    S.pickSkipped = 0
    S.pickCooling = 0
    local now = os.clock()

    local function consider(o, pos, base, maxDist, allowUnder)
        local dist = (pos - me).Magnitude
        if maxDist and dist > maxDist then return end
        local ck = o.key or o.prompt or o.gen
        if ck and S.cool[ck] and S.cool[ck] > now then
            local canUseUnderground = allowUnder and U.hover() and CFG.Underground and CFG.SmartDodge
            if not canUseUnderground then
                S.pickCooling = S.pickCooling + 1
                return
            end
        end
        local risk = math.max(T.riskAt(pos, mons), T.riskAt((pos + me) * 0.5, mons) * 0.7)
        if o.kind == "gen" then
            if CFG.NoMachineDist then
                risk = 0
            elseif CFG.SmartDodge and T.nearMachine(pos, mons) then
                S.pickSkipped = S.pickSkipped + 1
                return
            end
        end
        if risk > sf then
            
            if allowUnder and U.hover() and CFG.Underground and CFG.SmartDodge then
                o.under = true
            elseif allowUnder and not U.hover() and risk <= sf * 2.2 + 0.6 then
                o.cautious = true   
            else
                S.pickSkipped = (S.pickSkipped or 0) + 1
                return
            end
        end
        local score = base - dist * 0.35 - risk * 90
        if S.target == o.key then score = score + 25 end
        o.score, o.risk = score, risk
        o.guard = function(ahead)
            return CFG.SmartDodge and T.riskAt(ahead, T.assess().mons) > sf * 1.6
        end
        cands[#cands + 1] = o
    end

    local done, gens = W.requiredDone(room)
    if CFG.Generators and not done then
        for _, g in ipairs(gens) do
            local slot, rank = W.bestSlot(g)
            if slot then
                local p = W.slotStand(g, slot)
                if p then
                    consider({ kind = "gen", gen = g, slot = slot, key = g.model }, p, 100 - rank * 6, nil, true)
                end
            end
        end
    end
    if CFG.Capsules then
        for _, capsule in ipairs(W.scanCapsules(room)) do
            local p = U.promptPos(capsule.prompt)
            if p then
                capsule.key = capsule.model
                consider(capsule, p, 130, 130)
            end
        end
    end
    if CFG.HealItems then
        for _, item in ipairs(W.scanHealItems(room)) do
            local p = U.promptPos(item.prompt)
            if p then
                item.key = item.model
                consider(item, p, item.name == "ExtraHeart" and 140 or 120, 130)
            end
        end
    end
    local best = nil
    for _, o in ipairs(cands) do
        if not best or o.score > best.score then best = o end
    end
    return best, done
end



function B.hideUnderground()
    setStatus("Hiding underground")
    M.sink(CFG.SinkDepth, CFG.SinkSpeed)
    local s = M.sunk
    local _, hrp = U.char()
    if not s or not hrp then return end

    local dest = nil
    local calmSince = nil
    local seenAt = s.origin.Position      
    local t0 = os.clock()
    while running and U.alive() and hrp.Parent and os.clock() - t0 < 35 and not B.panicOn() do
        local t = T.assess(true)

        
        if dest == nil or T.nearPoint(dest, t.mons, 4) then
            local d = T.refuge(t, seenAt)
            if d == nil and dest == nil then
                
                local w = t.worst
                local cur = hrp.Position
                local away = w and Vector3.new(cur.X - w.pos.X, 0, cur.Z - w.pos.Z) or Vector3.new(1, 0, 0)
                if away.Magnitude < 1 then away = Vector3.new(1, 0, 0) end
                d = Vector3.new(cur.X, s.origin.Position.Y, cur.Z) + away.Unit * 55
            end
            if d and (dest == nil or (d - dest).Magnitude > 6) then
                dest = d
                calmSince = nil
                setStatus("Moving underground (new spot)")
                local cur = hrp.Position
                local under = Vector3.new(dest.X, cur.Y, dest.Z)
                local dur = math.max(0.1, (under - cur).Magnitude / math.max(10, CFG.Speed * S.speedMul))
                M.tweenTo(CFrame.new(under), dur, Enum.EasingStyle.Linear)
            end
        end

        
        local here = dest or hrp.Position
        local calm = t.chaseEta == math.huge and not T.nearPoint(here, t.mons, 0)
        if calm then
            calmSince = calmSince or os.clock()
            if os.clock() - calmSince >= 1.5 then break end
            setStatus("Checking area...")
        else
            calmSince = nil
            setStatus("Waiting underground (Twisted near)")
        end
        task.wait(0.15)
    end

    setStatus("Coming back up")
    if dest and M.sunk then
        M.sunk.origin = CFrame.new(dest)
        M.sunk.explicit = true
    end
    M.surface(CFG.SinkSpeed * 1.5)
end

function B.evade(thr)
    S.stats.flees = S.stats.flees + 1
    setStatus("Evading Twisted - calculating safest route")

    local _, hrp = U.char()
    if not hrp then return end

    local engaged = A.currentEngagedModel()
    if engaged then A.leave(engaged) end

    local clearSince = nil
    local lastDestination = nil
    local rejectedDestination = nil
    local escapeSpeed = math.clamp((CFG.Speed or 20) * 1.05 * (S.speedMul or 1), 14, 20)

    -- Escape uses normal collision and navigation; it does not depend on floor traps.
    M.setNoclip(false)

    local ok, err = pcall(function()
        while running and U.alive() and not B.panicOn() do
            local liveThreat = T.assess(true)
            local now = os.clock()
            local threatActive = T.shouldEvade(liveThreat)

            if not threatActive then
                clearSince = clearSince or now
                if now - clearSince >= 0.6 then
                    break
                end
            else
                clearSince = nil
            end

            local destination = lastDestination
            if not destination
                or T.nearPoint(destination, liveThreat.mons, 4)
                or T.riskAt(destination, liveThreat.mons) > math.max(2.5, CFG.MaxRisk * 1.8) then
                destination = T.refuge(liveThreat, rejectedDestination)
                lastDestination = destination
            end

            if destination then
                setStatus("Evading Twisted - following safe route")
                local moveResult = M.moveTo(destination, {
                    mode = "Dash",
                    speed = escapeSpeed,
                    stop = 4,
                    guard = function(ahead)
                        local t = T.assess()
                        local _, root = U.char()
                        if not root then return true end
                        local there = T.riskAt(ahead, t.mons)
                        return there > math.max(3.5, CFG.MaxRisk * 2)
                            and there > T.riskAt(root.Position, t.mons) + 0.5
                    end,
                    abort = function()
                        if not running or not U.alive() or B.panicOn() then return true end
                        -- stop running as soon as it is safe again
                        if T.shouldEvade(T.assess()) then
                            clearSince = nil
                            return false
                        end
                        clearSince = clearSince or os.clock()
                        return os.clock() - clearSince >= 0.6
                    end,
                })

                if moveResult == "blocked" or moveResult == "failed" then
                    -- Remember this failed direction so the next plan chooses another one.
                    rejectedDestination = destination
                    lastDestination = nil
                    -- Path failed: walk directly away from the nearest Twisted.
                    local _, root, hum = U.char()
                    local nearest
                    for _, m in ipairs(liveThreat.mons) do
                        if m.dist and (not nearest or m.dist < nearest.dist) then nearest = m end
                    end
                    if root and nearest then
                        local away = Vector3.new(root.Position.X - nearest.pos.X, 0, root.Position.Z - nearest.pos.Z)
                        if away.Magnitude > 0.1 then
                            hum:MoveTo(root.Position + away.Unit * 20)
                        end
                    end
                    task.wait(0.3)
                elseif moveResult == "arrived" then
                    rejectedDestination = nil
                    lastDestination = nil
                    task.wait(0.08)
                elseif moveResult == "aborted" then
                    lastDestination = nil
                    task.wait(0.06)
                else
                    lastDestination = nil
                    task.wait(0.12)
                end
            else
                setStatus("Evading Twisted - searching for an opening")
                task.wait(0.12)
            end
        end
    end)

    M.setNoclip(false)
    if not ok then U.log("escape error", err) end
end

function B.panicOn()
    return CFG.PanicTP and W.val("Panic") == true
end


function B.panicEscape()
    if S.panicEscapeRunning then return true end

    local _, hrp = U.char()
    if not hrp then return false end

    local model = A.currentEngagedModel()
    if model then A.leave(model) end

    S.panicEscapeRunning = true
    task.spawn(function()
        local ok, err = pcall(function()
            while running and U.alive() and B.panicOn() do
                local elevator, isFake = W.fakeElevator()
                local position = elevator and U.posOf(elevator)
                local _, currentRoot = U.char()
                if not currentRoot then break end

                if not position then
                    setStatus("PANIC - elevator not found")
                    task.wait(0.35)
                elseif (currentRoot.Position - position).Magnitude > 5 then
                    setStatus(isFake and "PANIC - teleporting to fake elevator" or "PANIC - teleporting to elevator")
                    local char = LP.Character
                    if char then
                        currentRoot.AssemblyLinearVelocity = Vector3.zero
                        char:PivotTo(CFrame.new(position + Vector3.new(0, 3, 0)))
                        S.stats.tps = S.stats.tps + 1
                    end
                    task.wait(0.35)
                else
                    setStatus(isFake and "PANIC - at fake elevator" or "PANIC - at elevator")
                    task.wait(0.35)
                end
            end
        end)

        S.panicEscapeRunning = false
        if not ok then U.log("panic escape error", err) end
    end)

    return true
end


-- Dessa / Dioda attack dodge ---------------------------------------------
local Dodge = (function()
local CFG = {
	Enabled          = true,
	Margin           = 4,
	VerticalReach    = 14,
	KeepDistance     = true,
	PersonalSpace    = 12,
	OnlySubjectMe    = true,

	DessaImpactRadius = 6.5,
	DessaLandRadius   = 7,
	DiodaStrikeRadius = 6,
	DiodaBeamRadius   = 7,

	LockLife   = 2.5,
	HitLife    = 0.9,

	AwayBias   = 4,
	Steps      = { 4, 7, 10, 14, 19, 26 },
	Directions = 24,
	MaxDodgeSeconds = 3,

	LaneName  = "DessaLungeLaneFill",
	LaneExtra = 1.5,
	LaneLife  = 3,
	LanePoll  = 0.08,

	TweenSpeed     = 60,
	TweenStyle     = Enum.EasingStyle.Linear,
	TweenDirection = Enum.EasingDirection.Out,

	UI    = false,
	Debug = false,
}

local env = (getgenv and getgenv()) or _G
if env.__DessaDodge and env.__DessaDodge.destroy then
	pcall(env.__DessaDodge.destroy)
end

local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local Workspace         = game:GetService("Workspace")

local LP = Players.LocalPlayer
local BIND_NAME = "DessaDodgeMove"

local conns   = {}
local alive   = true
local function track(c) conns[#conns + 1] = c return c end

local enabled   = CFG.Enabled
local monsters  = {}
local hazards   = {}
local dodgeCount = 0

local dodging   = false
local target    = nil
local dodgeEnds = 0
local lastPlan  = 0

local debugParts = {}
local gui, button
local refreshButton = function() end

pcall(function() RunService:UnbindFromRenderStep(BIND_NAME) end)

local function clock() return os.clock() end

local function num(v, fallback)
	if type(v) == "number" then return v end
	return fallback
end

local function getChar()
	local c = LP.Character
	if not c then return end
	local hum  = c:FindFirstChildOfClass("Humanoid")
	local root = c:FindFirstChild("HumanoidRootPart")
	if hum and root and hum.Health > 0 then return c, hum, root end
end

local function monsterRoot(m)
	return m:FindFirstChild("HumanoidRootPart") or m:FindFirstChild("RootPart") or m.PrimaryPart
end

local function flat(v) return Vector3.new(v.X, 0, v.Z) end

local function addPoint(pos, radius, life, label)
	hazards[#hazards + 1] = {
		kind = "point", a = pos, r = radius, label = label,
		expires = clock() + life,
	}
end

local function addBeam(a, b, radius, life, label)
	hazards[#hazards + 1] = {
		kind = "beam", a = a, b = b, r = radius, label = label,
		expires = clock() + life,
	}
end

local function segDistance(p, a, b)
	local ab = b - a
	local len2 = ab:Dot(ab)
	if len2 < 1e-6 then return (p - a).Magnitude end
	local t = math.clamp((p - a):Dot(ab) / len2, 0, 1)
	return (p - (a + ab * t)).Magnitude
end

local function clearanceAt(p, t)
	local worst = math.huge
	local margin = CFG.Margin

	for i = 1, #hazards do
		local h = hazards[i]
		if h.expires > t then
			local d
			if h.kind == "point" then
				if math.abs(p.Y - h.a.Y) <= CFG.VerticalReach then
					d = (flat(p) - flat(h.a)).Magnitude
				end
			elseif h.kind == "lane" then
				local ok, cf, size = pcall(function() return h.part.CFrame, h.part.Size end)
				if ok then
					local rel = cf:PointToObjectSpace(p)
					if math.abs(rel.Y) <= size.Y / 2 + CFG.VerticalReach then
						local dx = math.abs(rel.X) - size.X / 2
						local dz = math.abs(rel.Z) - size.Z / 2
						if dx <= 0 and dz <= 0 then
							d = math.max(dx, dz)
						else
							d = math.sqrt(math.max(dx, 0) ^ 2 + math.max(dz, 0) ^ 2)
						end
					end
				end
			else
				d = segDistance(p, h.a, h.b)
			end
			if d then
				local c = d - (h.r + margin)
				if c < worst then worst = c end
			end
		end
	end

	if CFG.KeepDistance then
		local myName = LP.Character and LP.Character.Name
		for m, info in pairs(monsters) do
			if m.Parent then
				local mode = m:GetAttribute(info.prefix .. "Mode")
				local subject = m:GetAttribute(info.prefix .. "Subject")
				local aggro = info.aggro[mode] == true
				if aggro and (not CFG.OnlySubjectMe or subject == myName) then
					local r = monsterRoot(m)
					if r then
						local d = (flat(p) - flat(r.Position)).Magnitude
						local c = d - CFG.PersonalSpace
						if c < worst then worst = c end
					end
				end
			end
		end
	end

	return worst
end

local function nearestThreatCenter(p, t)
	local best, bestD
	for i = 1, #hazards do
		local h = hazards[i]
		if h.expires > t then
			local c = h.a
			if h.kind == "lane" then
				local ok, pos = pcall(function() return h.part.Position end)
				if ok then c = pos end
			elseif h.kind == "beam" then
				c = (h.a + h.b) * 0.5
			end
			local d = (flat(p) - flat(c)).Magnitude
			if not bestD or d < bestD then best, bestD = c, d end
		end
	end
	if CFG.KeepDistance then
		local myName = LP.Character and LP.Character.Name
		for m, info in pairs(monsters) do
			if m.Parent and info.aggro[m:GetAttribute(info.prefix .. "Mode")]
				and (not CFG.OnlySubjectMe or m:GetAttribute(info.prefix .. "Subject") == myName) then
				local r = monsterRoot(m)
				if r then
					local d = (flat(p) - flat(r.Position)).Magnitude
					if not bestD or d < bestD then best, bestD = r.Position, d end
				end
			end
		end
	end
	return best
end

local SPECS = {
	Dessa = {
		aggro = { Hunting = true, Diving = true, Crouching = true, Lunging = true,
		          Throwing = true, Approaching = true, Shrieking = true },
		events = {
			{ seq = "LockSeq",   at = "LockAt",   life = function(m) return CFG.LockLife end },
			{ seq = "DashSeq",   at = "DashAt",   life = function(m) return num(m:GetAttribute("DessaDashSeconds"), 0.4) + 0.6 end },
			{ seq = "LandSeq",   at = "LandAt",   life = function() return CFG.HitLife end, radius = function() return CFG.DessaLandRadius end },
			{ seq = "ImpactSeq", at = "ImpactAt", life = function() return CFG.HitLife end },
			{ seq = "SmashSeq",  at = "SmashAt",  life = function() return CFG.HitLife end },
			{ seq = "BoltSeq",   at = "BoltAt",   life = function() return CFG.HitLife end },
		},
		radius = function(m) return num(m:GetAttribute("DessaImpactRadius"), CFG.DessaImpactRadius) end,
	},
	Dioda = {
		aggro = { Charging = true, Breaching = true, Dropping = true, Beaming = true, Striking = true },
		events = {
			{ seq = "LockSeq",      at = "LockAt",      life = function(m) return num(m:GetAttribute("DiodaLockSeconds"), 1.5) + 0.5 end },
			{ seq = "LaunchSeq",    at = "LaunchAt",    life = function(m) return num(m:GetAttribute("DiodaLaunchSeconds"), 1) + 0.6 end },
			{ seq = "BoltSeq",      at = "BoltAt",      life = function() return 1.0 end,
			  radius = function(m) return num(m:GetAttribute("DiodaStrikeRadius"), CFG.DiodaStrikeRadius)
			                         + num(m:GetAttribute("DiodaBoltSpread"), 0) end },
			{ seq = "RodStrikeSeq", at = "RodStrikeAt", life = function() return 1.0 end },
			{ seq = "ImpactSeq",    at = "ImpactAt",    life = function() return CFG.HitLife end },
			{ seq = "SmashSeq",     at = "SmashAt",     life = function() return CFG.HitLife end },
		},
		radius = function(m) return num(m:GetAttribute("DiodaStrikeRadius"), CFG.DiodaStrikeRadius) end,
	},
}

local function hookMonster(model, prefix)
	if monsters[model] then return end
	local spec = SPECS[prefix]
	local info = { prefix = prefix, aggro = spec.aggro, cons = {} }
	monsters[model] = info

	for _, ev in ipairs(spec.events) do
		local attrSeq = prefix .. ev.seq
		local attrAt  = prefix .. ev.at
		local c = model:GetAttributeChangedSignal(attrSeq):Connect(function()
			if not alive then return end
			local pos = model:GetAttribute(attrAt)
			if typeof(pos) ~= "Vector3" then return end
			local r = (ev.radius and ev.radius(model)) or spec.radius(model)
			addPoint(pos, r, ev.life(model), prefix .. ev.seq)
		end)
		info.cons[#info.cons + 1] = c
	end

	if prefix == "Dioda" then
		local c = model:GetAttributeChangedSignal("DiodaBeamSeq"):Connect(function()
			if not alive then return end
			local a = model:GetAttribute("DiodaBeamFrom")
			local b = model:GetAttribute("DiodaBeamTo")
			local secs = num(model:GetAttribute("DiodaBeamSeconds"), 0)
			if typeof(a) == "Vector3" and typeof(b) == "Vector3" and secs > 0 then
				addBeam(a, b, num(model:GetAttribute("DiodaStrikeRadius"), CFG.DiodaBeamRadius),
					secs + 0.3, "DiodaBeam")
			end
		end)
		info.cons[#info.cons + 1] = c
	end

	info.cons[#info.cons + 1] = model.Destroying:Connect(function()
		for _, c in ipairs(info.cons) do c:Disconnect() end
		monsters[model] = nil
	end)
end

local function classify(inst)
	if not inst:IsA("Model") then return nil end
	if CollectionService:HasTag(inst, "TwistedDioda") then return "Dioda" end
	if CollectionService:HasTag(inst, "TwistedDessa") then return "Dessa" end
	if inst:GetAttribute("DiodaMode") ~= nil then return "Dioda" end
	if inst:GetAttribute("DessaMode") ~= nil then return "Dessa" end
	return nil
end

local function tryHook(inst)
	local p = classify(inst)
	if p then hookMonster(inst, p) end
end

for _, tag in ipairs({ "TwistedDessa", "TwistedDioda" }) do
	for _, inst in ipairs(CollectionService:GetTagged(tag)) do tryHook(inst) end
	track(CollectionService:GetInstanceAddedSignal(tag):Connect(tryHook))
end

local function sweepRooms()
	local room = Workspace:FindFirstChild("CurrentRoom")
	if not room then return end
	for _, r in ipairs(room:GetChildren()) do
		local mons = r:FindFirstChild("Monsters")
		if mons then
			for _, m in ipairs(mons:GetChildren()) do tryHook(m) end
		end
	end
end
sweepRooms()
task.spawn(function()
	while alive do
		task.wait(2)
		pcall(sweepRooms)
	end
end)

local laneSeen = setmetatable({}, { __mode = "k" })

local function isLane(i)
	return i.Name == CFG.LaneName and i:IsA("BasePart")
end

local function addLane(part)
	local ok, cf = pcall(function() return part.CFrame end)
	if not ok then return end
	local t = clock()
	local last = laneSeen[part]

	if last and (last.cf.Position - cf.Position).Magnitude < 1 and t - last.t < CFG.LaneLife then
		return
	end
	laneSeen[part] = { cf = cf, t = t }
	hazards[#hazards + 1] = {
		kind = "lane", part = part, a = cf.Position, r = CFG.LaneExtra,
		label = "DessaLungeLane", expires = t + CFG.LaneLife,
	}
end

track(Workspace.DescendantAdded:Connect(function(i)
	if alive and isLane(i) then addLane(i) end
end))

if getnilinstances then
	task.spawn(function()
		while alive do
			pcall(function()
				for _, i in ipairs(getnilinstances()) do
					if isLane(i) then addLane(i) end
				end
			end)
			task.wait(CFG.LanePoll)
		end
	end)
end

local function castParams()
	local p = RaycastParams.new()
	p.FilterType = Enum.RaycastFilterType.Exclude
	p.RespectCanCollide = true
	local ex = {}
	for _, pl in ipairs(Players:GetPlayers()) do
		if pl.Character then ex[#ex + 1] = pl.Character end
	end
	for m in pairs(monsters) do ex[#ex + 1] = m end
	for _, d in ipairs(debugParts) do ex[#ex + 1] = d end
	p.FilterDescendantsInstances = ex
	return p
end

local function pathClear(params, from, to)
	local o = from + Vector3.new(0, 1.5, 0)
	local d = (to - from)
	local hit = Workspace:Raycast(o, d + d.Unit * 1.5, params)
	return hit == nil
end

local function groundOk(params, q, origin)
	local hit = Workspace:Raycast(q + Vector3.new(0, 3, 0), Vector3.new(0, -16, 0), params)
	return hit ~= nil and hit.Position.Y > origin.Y - 8
end

local function planEscape(P, t)
	local params = castParams()
	local c0 = clearanceAt(P, t)
	local center = nearestThreatCenter(P, t)
	local away
	if center and (flat(P) - flat(center)).Magnitude > 0.1 then
		away = flat(P - center).Unit
	else
		away = Vector3.new(0, 0, 1)
	end

	local best, bestScore
	local N = CFG.Directions
	for i = 0, N - 1 do
		local ang = (i / N) * math.pi * 2
		local dir = Vector3.new(math.cos(ang), 0, math.sin(ang))
		for _, d in ipairs(CFG.Steps) do
			local q = P + dir * d
			if clearanceAt(q, t) >= 0.5 then
				local mid = P + dir * (d * 0.5)

				if clearanceAt(mid, t) >= c0 - 0.5
					and pathClear(params, P, q)
					and groundOk(params, q, P) then
					local score = d + (1 - dir:Dot(away)) * CFG.AwayBias
					if not bestScore or score < bestScore then
						best, bestScore = q, score
					end
				end
				break
			end
		end
	end

	if best then return best end

	if center then
		local q = P + away * 12
		if pathClear(params, P, q) then return q end
		return P + away * 4
	end
	return nil
end

local TweenService = game:GetService("TweenService")
local activeTween

local function stopDodge()
	if activeTween then
		pcall(function() activeTween:Cancel() end)
		activeTween = nil
	end
	dodging = false
	target = nil
	S.dodging = false
end

local function startDodge(q)
	local _, hum, root = getChar()
	if not hum then return end

	if dodging and target and (q - target).Magnitude < 3 then return end

	if activeTween then
		pcall(function() activeTween:Cancel() end)
		activeTween = nil
	end

	if not dodging then
		dodgeCount = dodgeCount + 1
		refreshButton()
		-- step off the machine first so the dodge can move me
		local engaged = A.currentEngagedModel()
		if engaged then task.spawn(A.leave, engaged) end
	end
	dodging = true
	S.dodging = true
	target = q
	dodgeEnds = clock() + CFG.MaxDodgeSeconds

	local from = root.Position

	local goal = Vector3.new(q.X, from.Y, q.Z)
	local dist = (goal - from).Magnitude
	local time = math.max(dist / CFG.TweenSpeed, 0.06)

	pcall(function() root.AssemblyLinearVelocity = Vector3.zero end)
	local tw = TweenService:Create(
		root,
		TweenInfo.new(time, CFG.TweenStyle, CFG.TweenDirection),
		{ CFrame = CFrame.new(goal) * root.CFrame.Rotation }
	)
	activeTween = tw
	tw.Completed:Connect(function()
		if activeTween == tw then
			activeTween = nil
			dodging = false
			target = nil
			S.dodging = false
		end
	end)
	tw:Play()
end

local function clearDebug()
	for _, p in ipairs(debugParts) do p:Destroy() end
	table.clear(debugParts)
end

local function drawDebug(t)
	clearDebug()
	for _, h in ipairs(hazards) do
		if h.expires > t then
			local p = Instance.new("Part")
			p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch = true, false, false, false
			p.Material, p.Color, p.Transparency = Enum.Material.Neon, Color3.fromRGB(255, 60, 60), 0.7
			if h.kind == "point" then
				p.Shape = Enum.PartType.Cylinder
				p.Size = Vector3.new(0.2, (h.r + CFG.Margin) * 2, (h.r + CFG.Margin) * 2)
				p.CFrame = CFrame.new(h.a) * CFrame.Angles(0, 0, math.pi / 2)
			elseif h.kind == "lane" then
				local ok, cf, size = pcall(function() return h.part.CFrame, h.part.Size end)
				if ok then
					local e = (CFG.LaneExtra + CFG.Margin) * 2
					p.Size = Vector3.new(size.X + e, 0.2, size.Z + e)
					p.CFrame = cf
				end
			else
				local len = (h.b - h.a).Magnitude
				p.Size = Vector3.new(h.r * 2, h.r * 2, math.max(len, 0.1))
				p.CFrame = CFrame.lookAt((h.a + h.b) / 2, h.b)
			end
			p.Parent = Workspace
			debugParts[#debugParts + 1] = p
		end
	end
end

track(RunService.Heartbeat:Connect(function()
	if not alive then return end
	local t = clock()

	for i = #hazards, 1, -1 do
		if hazards[i].expires <= t then table.remove(hazards, i) end
	end

	if CFG.Debug then drawDebug(t) elseif #debugParts > 0 then clearDebug() end

	if not enabled then
		if dodging then stopDodge() end
		return
	end

	local _, hum, root = getChar()
	if not hum then
		if dodging then stopDodge() end
		return
	end

	local P = root.Position
	local c = clearanceAt(P, t)

	if c >= 0.5 then
		if dodging then stopDodge() end
		return
	end

	if dodging and t > dodgeEnds then
		stopDodge()
		return
	end

	if t - lastPlan >= 0.1 then
		lastPlan = t
		local q = planEscape(P, t)
		if q then startDodge(q) end
	end
end))

refreshButton = function()
	if not button then return end
	button.Text = (enabled and "Dodge: ON" or "Dodge: OFF") .. " | " .. dodgeCount
	button.BackgroundColor3 = enabled and Color3.fromRGB(46, 160, 90) or Color3.fromRGB(160, 55, 55)
end

if CFG.UI then
	pcall(function()
		gui = Instance.new("ScreenGui")
		gui.Name = "DessaDodgeUI"
		gui.ResetOnSpawn = false
		gui.DisplayOrder = 50
		local ok = pcall(function() gui.Parent = (gethui and gethui()) or game:GetService("CoreGui") end)
		if not ok or not gui.Parent then gui.Parent = LP:WaitForChild("PlayerGui") end

		button = Instance.new("TextButton")
		button.Size = UDim2.fromOffset(150, 38)
		button.Position = UDim2.new(1, -162, 0, 70)
		button.BorderSizePixel = 0
		button.TextColor3 = Color3.new(1, 1, 1)
		button.Font = Enum.Font.GothamBold
		button.TextSize = 14
		button.AutoButtonColor = true
		button.Parent = gui
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 10)
		corner.Parent = button

		button.Activated:Connect(function()
			enabled = not enabled
			if not enabled then stopDodge() end
			refreshButton()
		end)
		refreshButton()
	end)
end

local api = {}
function api.toggle(v)
	if v == nil then enabled = not enabled else enabled = v and true or false end
	if not enabled then stopDodge() end
	refreshButton()
	return enabled
end
api.config = CFG
function api.destroy()
	alive = false
	stopDodge()
	for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
	for _, info in pairs(monsters) do
		for _, c in ipairs(info.cons) do pcall(function() c:Disconnect() end) end
	end
	clearDebug()
	if gui then gui:Destroy() end
	if env.__DessaDodge == api then env.__DessaDodge = nil end
end
env.__DessaDodge = api

return api
end)()

-- Extras: lure, boost first, shop, machine items, abilities -----------------
local X = { boosted = setmetatable({}, { __mode = "k" }), bought = setmetatable({}, { __mode = "k" }), lastLure = 0 }

function X.toon()
    local c = LP.Character
    local cfg = c and c:FindFirstChild("Config")
    local v = cfg and cfg:FindFirstChild("CharacterName")
    return v and v.Value or ""
end

function X.abilityReady()
    local c = LP.Character
    local a = c and c:FindFirstChild("Abilities")
    local one = a and a:FindFirstChild("Ability1")
    local cd = one and one:FindFirstChild("CurrentCooldown")
    return cd ~= nil and cd.Value <= 0
end

function X.useAbility(target)
    local char, hrp = U.char()
    local event = Events and Events:FindFirstChild("AbilityEvent")
    if not (char and hrp and event) or not X.abilityReady() then return false end
    return (pcall(function() event:InvokeServer(char, hrp.CFrame, target, nil) end))
end

-- Eggson: tap each machine once for free progress. Brusha: paint each machine.
function X.boost(room, abortMove)
    local toon = X.toon()
    if toon ~= "Eggson" and toon ~= "Brusha" then return false end
    local done, gens = W.requiredDone(room)
    if done then return false end
    local _, hrp = U.char()
    local pick, stand, slot, best = nil, nil, nil, math.huge
    for _, g in ipairs(gens) do
        local s = not X.boosted[g.model] and W.bestSlot(g)
        local p = s and W.slotStand(g, s)
        if p and not T.nearMachine(p, T.assess().mons) then
            local d = (p - hrp.Position).Magnitude
            if d < best then pick, stand, slot, best = g, p, s, d end
        end
    end
    if not pick then return false end
    if toon == "Brusha" and not X.abilityReady() then return false end

    setStatus("Boosting machines first")
    if M.moveTo(stand, { stop = 1.8, abort = abortMove, mode = "Dash" }) ~= "arrived" then
        task.wait(0.3)
        return true
    end
    X.boosted[pick.model] = true
    if toon == "Eggson" then
        A.fire(slot.prompt)
        local t0 = os.clock()
        while running and os.clock() - t0 < 1.4 and not A.engaged(pick) do task.wait(0.08) end
        if A.engaged(pick) then
            task.wait(1.5)
            A.leave(pick.model)
        end
    else
        X.useAbility(pick.model)
        setStatus("Paint the picture if a minigame opens")
        task.wait(4)
    end
    return true
end

-- every machine is blocked: pull the Twisted away from one of them
function X.lure(room, thr, abortMove)
    if os.clock() - X.lastLure < 12 then return false end
    local done, gens = W.requiredDone(room)
    local _, hrp = U.char()
    if done or not hrp then return false end

    local mon, spot
    for _, g in ipairs(gens) do
        local s = W.bestSlot(g)
        local p = s and W.slotStand(g, s)
        if p then
            for _, m in ipairs(thr.mons) do
                if m.level and U.flat(m.pos, p) <= math.max(CFG.MachineDist, 30) then
                    mon, spot = m, p
                    break
                end
            end
        end
        if mon then break end
    end
    if not mon then return false end
    X.lastLure = os.clock()

    S.lureTarget = mon.model
    local away = Vector3.new(mon.pos.X - spot.X, 0, mon.pos.Z - spot.Z)
    away = away.Magnitude > 1 and away.Unit or Vector3.new(1, 0, 0)
    local t0 = os.clock()
    while running and U.alive() and mon.model.Parent and os.clock() - t0 < 10 do
        local root = mon.model:FindFirstChild("HumanoidRootPart") or mon.model.PrimaryPart
        local _, me = U.char()
        if not root or not me or abortMove() or S.dodging then break end
        local gap = U.flat(me.Position, root.Position)
        if gap < mon.kill + 7 then break end -- too close: let the normal escape take over
        if U.flat(root.Position, spot) > 60 then break end -- far enough from the machine
        local info = T.read(mon.model, os.clock())
        local goal
        if info and info.realChase then
            setStatus("Luring Twisted away")
            goal = spot + away * 75
        else
            setStatus("Getting Twisted's attention")
            goal = root.Position + away * (mon.kill + 14)
        end
        local step0 = os.clock()
        local r = M.moveTo(Vector3.new(goal.X, me.Position.Y, goal.Z), {
            mode = "Dash", stop = 3,
            abort = function() return abortMove() or os.clock() - step0 > 0.5 or (gap > 35 and info.realChase) end,
        })
        if r == "blocked" or r == "failed" then break end
        task.wait(0.1)
    end
    S.lureTarget = nil
    return true
end

-- Dandy's elevator shop
function X.buy()
    local info = workspace:FindFirstChild("Info")
    local elevators = workspace:FindFirstChild("Elevators")
    if not (info and info:GetAttribute("DandyStoreOpen") ~= false and elevators) then return end
    local open = info:FindFirstChild("DandyStoreOpen")
    if open and not open.Value then return end
    for _, d in ipairs(elevators:GetDescendants()) do
        if d.Name == "Shop" then
            for _, slot in ipairs(d:GetChildren()) do
                for _, item in ipairs(slot:GetChildren()) do
                    local prompt = item:IsA("Model") and CFG.BuyList[item.Name]
                        and item:FindFirstChildWhichIsA("ProximityPrompt", true)
                    if prompt and prompt.Enabled and not X.bought[item] and W.hasFreeSlot() then
                        X.bought[item] = true
                        A.fire(prompt)
                        task.wait(0.8)
                    end
                end
            end
        end
    end
end

-- speed up the machine I am working on
function X.machineItem()
    local char = U.char()
    local event = Events and Events:FindFirstChild("ItemEvent")
    local model = A.currentEngagedModel()
    if not (char and event and model) then return end
    local stats = model:FindFirstChild("Stats")
    local cur = stats and stats:FindFirstChild("CurrentAmount")
    local req = stats and stats:FindFirstChild("RequiredAmount")
    local left = (cur and req and req.Value > 0) and 1 - cur.Value / req.Value or 0
    if left < 0.25 then return end
    local order = { "Instructions", "ExtractionSpeedCandy", "BonBon", "JumperCable" }
    if left > 0.5 then table.insert(order, 1, "Valve") end
    for _, name in ipairs(order) do
        for _, v in ipairs(W.slots()) do
            if v.Value == name then
                pcall(function() event:InvokeServer(char, v) end)
                task.wait(10) -- do not stack several at once
                return
            end
        end
    end
end

function X.autoAbility()
    local toon = X.toon()
    local char, hrp = U.char()
    if not char or not U.alive() or not X.abilityReady() then return end
    if toon == "Connie" then
        if T.shouldEvade(T.assess()) then X.useAbility(nil) end
    elseif toon == "Vee" then
        X.useAbility(nil)
    elseif toon == "Shelly" then
        local best, dist = nil, 40
        local folder = workspace:FindFirstChild("InGamePlayers")
        for _, other in ipairs(folder and folder:GetChildren() or {}) do
            local r = other ~= char and other:FindFirstChild("HumanoidRootPart")
            if r and (r.Position - hrp.Position).Magnitude < dist then
                best, dist = other, (r.Position - hrp.Position).Magnitude
            end
        end
        if best then X.useAbility(best) end
    end
end

for _, job in ipairs({
    { "AutoBuy", X.buy, false },
    { "MachineItems", X.machineItem, true },
    { "Abilities", X.autoAbility, true },
}) do
    task.spawn(function()
        while running do
            if CFG.Enabled and CFG[job[1]] and (not job[3] or W.state() == "run") then
                local ok, err = pcall(job[2])
                if not ok then U.log(job[1], err) end
            end
            task.wait(1)
        end
    end)
end

-- Containment Cage floors ------------------------------------------------
local C = { usedSites = setmetatable({}, { __mode = "k" }) }

function C.sites(room)
    local f = room and room:FindFirstChild("CageCaptureSites")
    return f and f:GetChildren() or {}
end

-- the Twisted has to cross the Pad, which may not be the model's pivot
function C.sitePos(site)
    local pad = site:FindFirstChild("Pad")
    return (pad or site):GetPivot().Position
end

function C.done()
    return Info ~= nil and Info:GetAttribute("ObjectiveComplete") == true
end

function C.active(room)
    if #C.sites(room) == 0 then return false end
    local _, total = W.scanGens(room)
    return total == 0
end

-- the game marks the target with a white outline that shows through walls
function C.isMarked(model)
    for _, h in ipairs(model:GetDescendants()) do
        if h:IsA("Highlight") and h.Enabled and h.DepthMode == Enum.HighlightDepthMode.AlwaysOnTop
            and h.OutlineTransparency < 0.9 then
            local c = h.OutlineColor
            if c.R > 0.85 and c.G > 0.85 and c.B > 0.85 then return true end
        end
    end
    return false
end

function C.root(model)
    return model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
end

function C.caged(model, room)
    local r = C.root(model)
    if not r then return true end
    for _, site in ipairs(C.sites(room)) do
        if U.flat(r.Position, C.sitePos(site)) < 6 and r.AssemblyLinearVelocity.Magnitude < 1 then
            C.usedSites[site] = true
            return true
        end
    end
    return false
end

-- marked Twisted first; with no mark, keep the current one or take the nearest
function C.pickTarget(room, me)
    local current, nearest, best = nil, nil, math.huge
    for _, m in ipairs(T.listMonsters(room)) do
        local r = C.root(m)
        if r and not C.caged(m, room) then
            if C.isMarked(m) then return m, true end
            if m == S.lureTarget then current = m end
            local d = U.flat(r.Position, me)
            if d < best then nearest, best = m, d end
        end
    end
    return current or nearest, false
end

function C.pickSite(room, from)
    local best, bestDist = nil, math.huge
    for _, site in ipairs(C.sites(room)) do
        if not C.usedSites[site] then
            local d = U.flat(C.sitePos(site), from)
            if d < bestDist then best, bestDist = site, d end
        end
    end
    return best
end

function C.step(room)
    local _, hrp, hum = U.char()
    if not hrp then return end
    local target, marked = C.pickTarget(room, hrp.Position)
    S.lureTarget = target
    local root = target and C.root(target)
    if not root then
        setStatus("Cage floor - no Twisted to lead")
        task.wait(0.4)
        return
    end

    local site = C.pickSite(room, root.Position)
    if not site then
        table.clear(C.usedSites)
        task.wait(0.4)
        return
    end

    local info = T.read(target, os.clock())
    if not info then task.wait(0.2); return end
    local cage = C.sitePos(site)
    local gap = U.flat(hrp.Position, root.Position)
    local goal, stop

    if not info.realChase then
        -- get its attention without walking into it
        setStatus(marked and "Cage - getting target's attention" or "Cage - getting a Twisted's attention")
        goal, stop = root.Position, math.max(info.kill + 14, 18)
        if gap <= stop then task.wait(0.2); return end
    else
        -- stand on the far side of the cage so it has to cross the pad
        local away = Vector3.new(cage.X - root.Position.X, 0, cage.Z - root.Position.Z)
        away = away.Magnitude > 1 and away.Unit or Vector3.new(1, 0, 0)
        goal, stop = Vector3.new(cage.X, hrp.Position.Y, cage.Z) + away * 10, 2.5
        if gap > 40 and U.flat(hrp.Position, cage) < U.flat(root.Position, cage) then
            setStatus("Cage - waiting for Twisted to catch up")
            task.wait(0.2)
            return
        end
        setStatus("Cage - leading Twisted into cage")
    end

    local t0 = os.clock()
    local result = M.moveTo(goal, {
        mode = "Dash",
        stop = stop,
        abort = function()
            return not running or B.panicOn() or os.clock() - t0 > 0.5
                or (CFG.SmartDodge and T.shouldEvade(T.assess()))
        end,
    })
    if result == "blocked" or result == "failed" then
        hum:MoveTo(goal)
        task.wait(0.3)
    end
end

function B.tick()
    if not CFG.Enabled then setStatus("Paused"); return end
    local st = W.state()
    if st ~= "run" then
        S.target = nil
        S.patienceFrom = os.clock()
        if st == "intro" then
            setStatus("Labs intro...")
        else
            setStatus(st == "notlabs" and "Not in Labs" or "Waiting for floor")
        end
        return
    end
    if not U.alive() then setStatus("Down - waiting"); return end

    if B.panicOn() and B.panicEscape() then
        task.wait(0.3)
        return
    end

    if S.dodging then setStatus("Dodging attack"); task.wait(0.1); return end

    local room = W.room()
    local thr = T.assess()
    if CFG.SmartDodge and T.shouldEvade(thr) then
        B.evade(thr)
        return
    end

    local cageDone = false
    if CFG.Cages and C.active(room) then
        if not C.done() then
            C.step(room)
            return
        end
        cageDone = true
    end
    S.lureTarget = nil

    if CFG.BoostFirst and not cageDone then
        local abort = function() return B.panicOn() or (CFG.SmartDodge and T.shouldEvade(T.assess())) end
        if X.boost(room, abort) then return end
    end

    local obj, gensDone = B.pickObjective(thr, room)
    gensDone = gensDone or cageDone
    local abortMove = function()
        return B.panicOn() or (CFG.SmartDodge and T.shouldEvade(T.assess()))
    end
    local shouldLeave = function(t) return B.panicOn() or T.shouldEvade(t) end

    if obj then
        S.patienceFrom = os.clock()
        S.target = obj.key
        local r
        if obj.kind == "gen" then
            r = A.doGen(obj, abortMove, shouldLeave)
        else
            r = A.doCapsule(obj, abortMove)
        end
        U.log("objective", obj.kind, r)
        -- left a machine because of a Twisted: work on a different one meanwhile
        if CFG.SwitchMachines and obj.kind == "gen" and r == "aborted" and not S.dodging then
            S.cool[obj.key] = os.clock() + 8
            S.target = nil
        end
        if r == "failed" then task.wait(0.5) end
        return
    end

    S.target = nil
    if gensDone and CFG.GoElevator then
        if not A.doExit(abortMove) then setStatus("Done - idle") end
        task.wait(0.3)
    else
        if CFG.Lure and (S.pickSkipped or 0) > 0 and X.lure(room, thr, abortMove) then return end
        if (S.pickCooling or 0) > 0 then
            setStatus("Waiting for Twisted to move")
        else
            setStatus(thr.level >= 1 and "Waiting - area unsafe" or ((S.pickSkipped or 0) > 0 and ("Waiting - " .. S.pickSkipped .. " target(s) too risky") or "Searching..."))
        end
        if thr.level >= 1 and thr.minDist and thr.minDist < CFG.SelfDist and CFG.SmartDodge and not CFG.NoSelfDist then
            local rp = T.refuge(thr)
            if rp then M.moveTo(rp, { stop = 4, abort = abortMove, mode = "Dash", precheck = true }) end
        end
        -- When all generators are on cooldown, slow the decision loop to prevent repeated scans.
        task.wait((S.pickCooling or 0) > 0 and 0.85 or 0.3)
    end
end

-- use ExtraHeart right away; Bandage / HealthKit only when injured
function A.useItems()
    local char, _, hum = U.char()
    local event = Events and Events:FindFirstChild("ItemEvent")
    if not char or not event or not U.alive() then return end

    local found = {}
    for _, v in ipairs(W.slots()) do
        if (v.Value == "ExtraHeart" or v.Value == "Bandage" or v.Value == "HealthKit") then found[v.Value] = found[v.Value] or v end
    end

    local slot = found.ExtraHeart
    if not slot then
        local missing = hum.MaxHealth - hum.Health
        if missing >= 2 then
            slot = found.HealthKit or found.Bandage
        elseif missing >= 1 then
            slot = found.Bandage or found.HealthKit
        end
    end
    if slot then
        pcall(function() event:InvokeServer(char, slot) end)
        task.wait(1.5)
    end
end

task.spawn(function()
    while running do
        if CFG.AutoHeal and W.state() == "run" then pcall(A.useItems) end
        task.wait(0.4)
    end
end)

task.spawn(function()
    while running do
        local ok, err = pcall(B.tick)
        if not ok then
            pcall(M.surface, 30)
            M.setNoclip(false)
            U.log("tick error", err)
            task.wait(0.5)
        end
        task.wait(0.08)
    end
end)


local function resetRun()
    S.target = nil
    S.misses = {}
    S.lureTarget = nil
    S.alertUntil = 0
    S.patienceFrom = os.clock()
    cache = nil
end
local cr = workspace:FindFirstChild("CurrentRoom")
if cr then bind(cr.ChildAdded, resetRun) end
bind(LP.CharacterAdded, function()
    pcall(M.release)
    resetRun()
end)




local hud, hudLabel
do
    local parent = (gethui and gethui()) or game:GetService("CoreGui")
    local ok = pcall(function()
        hud = Instance.new("ScreenGui")
        hud.Name = "LabsFarmHUD"
        hud.ResetOnSpawn = false
        hud.IgnoreGuiInset = true
        hud.DisplayOrder = 50
        hud.Parent = parent
        local f = Instance.new("Frame")
        f.AnchorPoint = Vector2.new(0.5, 0)
        f.Position = UDim2.new(0.5, 0, 0, 8)
        f.Size = UDim2.fromOffset(440, 30)
        f.BackgroundColor3 = Color3.fromRGB(15, 15, 15)
        f.BackgroundTransparency = 0.1
        f.Parent = hud
        local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, 12); c.Parent = f
        local s = Instance.new("UIStroke"); s.Color = Color3.fromRGB(99, 102, 241); s.Thickness = 1.5; s.Parent = f
        hudLabel = Instance.new("TextLabel")
        hudLabel.BackgroundTransparency = 1
        hudLabel.Size = UDim2.fromScale(1, 1)
        hudLabel.Font = Enum.Font.GothamBold
        hudLabel.TextSize = 13
        hudLabel.TextColor3 = Color3.fromRGB(235, 235, 245)
        hudLabel.Text = "Labs Farm"
        hudLabel.Parent = f
    end)
    if not ok then hud = nil end
end

task.spawn(function()
    local names = { [0] = "clear", "watch", "danger", "CRITICAL" }
    while running do
        if hudLabel then
            local s = S.stats
            hudLabel.Text = string.format("%s%s  |  %s  |  G%d C%d F%d LB%d  |  run %ds work %ds", CFG.Enabled and S.status or "OFF", S.dessaOnMe and " (DESSA ON YOU)" or "",
                names[S.threat] or "?", s.gens, s.caps, s.flees, s.lagbacks, math.floor(S.times.run), math.floor(S.times.work))
        end
        task.wait(0.25)
    end
end)




local function Destroy()
    running = false
    CFG.Enabled = false
    pcall(M.release)
    pcall(M.setWalls, false)
    if Dodge then pcall(Dodge.destroy) end
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    if hud then pcall(function() hud:Destroy() end) end
    if genv.__LabsFarmWindow then pcall(function() genv.__LabsFarmWindow:Destroy() end) end
    genv.__LabsFarm = nil
end

genv.__LabsFarm = { Destroy = Destroy, CFG = CFG, State = S }

task.spawn(function()
    local ok, WindUI = pcall(function()
        return loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
    end)
    if not ok or not WindUI then
        warn("[LabsFarm] WindUI failed to load - farm auto-enabled (getgenv().__LabsFarm.CFG.Enabled = false to stop)")
        CFG.Enabled = true
        return
    end
    local Window
    local okw = pcall(function()
        Window = WindUI:CreateWindow({ Title = "Labs Farm", Folder = "LabsFarm", Size = UDim2.fromOffset(480, 340), Theme = "Crimson" })
    end)
    if not okw or not Window then
        pcall(function() Window = WindUI:CreateWindow({ Title = "Labs Farm", Folder = "LabsFarm" }) end)
    end
    if not Window then return end
    genv.__LabsFarmWindow = Window

    local Farm = Window:Tab({ Title = "Farm" })
    Farm:Toggle({ Title = "Labs Auto Farm", Value = false, Callback = function(v) CFG.Enabled = v end })
    Farm:Toggle({ Title = "Auto Skillcheck", Value = true, Callback = function(v) CFG.AutoSkill = v end })
    Farm:Toggle({ Title = "Generators", Value = true, Callback = function(v) CFG.Generators = v end })
    Farm:Toggle({ Title = "Collect Research Capsules", Value = true, Callback = function(v) CFG.Capsules = v end })
    Farm:Toggle({ Title = "Go To Elevator When Done", Value = true, Callback = function(v) CFG.GoElevator = v end })
    Farm:Toggle({ Title = "Panic Escape: Teleport To Elevator", Value = true, Callback = function(v) CFG.PanicTP = v end })

    Farm:Toggle({ Title = "Collect Healing Items", Desc = "ExtraHeart, Medkit, Bandage", Value = true, Callback = function(v) CFG.HealItems = v end })
    Farm:Toggle({ Title = "Auto Use Healing Items", Desc = "Medkit / Bandage only when injured", Value = true, Callback = function(v) CFG.AutoHeal = v end })

    Farm:Toggle({ Title = "Cage Floors: Lead Twisted", Desc = "Leads the outlined Twisted (or nearest) into a Containment Cage", Value = true, Callback = function(v) CFG.Cages = v; if not v then S.lureTarget = nil end end })
    Farm:Button({ Title = "Print Cage Info", Desc = "Prints Twisted outlines to the console", Callback = function()
        for _, m in ipairs(T.listMonsters(W.room())) do
            print("[Cage]", m.Name, "marked:", C.isMarked(m))
            for _, h in ipairs(m:GetDescendants()) do
                if h:IsA("Highlight") then
                    print("[Cage]    ", h.Name, h.Enabled, h.DepthMode.Name, tostring(h.OutlineColor), h.OutlineTransparency)
                end
            end
        end
        print("[Cage] ObjectiveComplete:", Info and Info:GetAttribute("ObjectiveComplete"))
    end })

    Farm:Toggle({ Title = "Switch Machines", Desc = "Do another machine while one is unsafe", Value = true, Callback = function(v) CFG.SwitchMachines = v end })
    Farm:Toggle({ Title = "Lure Twisteds Away", Desc = "When machines are blocked, pull the Twisted away", Value = false, Callback = function(v) CFG.Lure = v; if not v then S.lureTarget = nil end end })
    Farm:Toggle({ Title = "Boost Machines First", Desc = "Eggson: taps all machines. Brusha: paints (you do the painting)", Value = false, Callback = function(v) CFG.BoostFirst = v end })
    Farm:Dropdown({ Title = "Items To Buy", Multi = true, AllowNone = true, Value = {},
        Values = { "Valve", "JumperCable", "Instructions", "ExtractionSpeedCandy", "BonBon", "SkillCheckCandy", "Stopwatch",
            "HealthKit", "Bandage", "SmokeBomb", "EjectButton", "SpeedCandy", "StealthCandy", "Pop", "PopBottle" },
        Callback = function(list)
            table.clear(CFG.BuyList)
            for _, name in ipairs(list) do CFG.BuyList[name] = true end
        end })
    Farm:Toggle({ Title = "Auto Buy Selected Items", Value = false, Callback = function(v) CFG.AutoBuy = v end })
    Farm:Toggle({ Title = "Use Machine Items", Desc = "Valve, JumperCable, Instructions, speed candy, BonBon", Value = false, Callback = function(v) CFG.MachineItems = v end })
    Farm:Toggle({ Title = "Use Abilities", Desc = "Connie, Vee and Shelly only", Value = false, Callback = function(v) CFG.Abilities = v end })

    local Safe = Window:Tab({ Title = "Safety" })
    Safe:Toggle({ Title = "Razzle & Dazzle Only React To Sprint", Value = true, Callback = function(v) CFG.RazzleSprintOnly = v end })
    Safe:Toggle({ Title = "Smart Dodge", Value = true, Callback = function(v) CFG.SmartDodge = v end })
    Safe:Toggle({ Title = "Allow StealthLock Slots", Value = true, Callback = function(v) CFG.AllowUnsupported = v end })
    Safe:Slider({ Title = "Danger Distance x", Value = { Min = 0.6, Max = 2, Default = 1.3 }, Step = 0.1, Callback = function(v) CFG.Safety = v end })
    Safe:Slider({ Title = "Max Target Risk", Value = { Min = 0.4, Max = 3, Default = 1.4 }, Step = 0.1, Callback = function(v) CFG.MaxRisk = v end })

    Safe:Toggle({ Title = "Dodge Dessa Attacks", Desc = "Ignores her being near and dodges her attacks (also Dioda's)", Value = true, Callback = function(v) CFG.DessaDodge = v; Dodge.toggle(v) end })
    Safe:Toggle({ Title = "Ignore Dessa's Control", Desc = "Keep farming near Twisteds Dessa controls; escape only when one chases you", Value = false, Callback = function(v) CFG.IgnoreDessa = v end })
    Safe:Toggle({ Title = "Disable Self Distance", Desc = "Auto farm won't check if Twisteds are near you", Value = false, Callback = function(v) CFG.NoSelfDist = v end })
    Safe:Slider({ Title = "Self Distance (studs)", Value = { Min = 10, Max = 80, Default = 28 }, Step = 1, Callback = function(v) CFG.SelfDist = v end })
    Safe:Toggle({ Title = "Disable Machine Distance", Desc = "Auto farm won't check if Twisteds are near the machine", Value = false, Callback = function(v) CFG.NoMachineDist = v end })
    Safe:Slider({ Title = "Machine Distance (studs)", Value = { Min = 10, Max = 80, Default = 25 }, Step = 1, Callback = function(v) CFG.MachineDist = v end })

    local Move = Window:Tab({ Title = "Movement" })
    Move:Dropdown({ Title = "Move Mode", Values = { "Dash", "Plus", "Walk" }, Value = "Dash", Callback = function(v) CFG.Mode = v end })
    Move:Slider({ Title = "Move Speed (Plus / Dash)", Value = { Min = 12, Max = 20, Default = 20 }, Step = 1, Callback = function(v) CFG.Speed = v end })
    Move:Toggle({ Title = "Move Through Walls", Value = false, Callback = function(v) M.setWalls(v) end })
    Move:Paragraph({ Title = "Stability", Desc = "Speed is capped at 20 to reduce lagback and server corrections.", Color = "Red" })

    local Misc = Window:Tab({ Title = "Misc" })
    Misc:Toggle({ Title = "Debug Prints", Value = false, Callback = function(v) CFG.Debug = v end })
    Misc:Button({ Title = "Unload Script", Callback = Destroy })

    pcall(function() WindUI:Notify({ Title = "Labs Farm", Content = "Loaded - enable Labs Auto Farm", Duration = 4 }) end)
end)
