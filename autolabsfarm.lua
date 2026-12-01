

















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
    Items = true,             
    Capsules = true,          
    SmartDodge = true,
    EmergencyTP = false,      
    SkipIntro = true,
    GoElevator = true,
    PanicTP = true,           
    AllowUnsupported = true,  
    Mode = "Plus",            
    RazzleSprintOnly = true,  
    SafeMode = true,          
    SafeSpeed = 24,           
    Speed = 24,               
    Sink = true,              
    SinkDepth = 14,           
    SinkSpeed = 10,           
    Underground = true,       
    SinkDrop = 30,           
    Safety = 1.0,             
    MaxRisk = 1.2,            
    Debug = false,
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
    skipSent = false,
    speedMul = 1,             
    lastLag = 0,
    cool = {},                
    stats = { gens = 0, items = 0, caps = 0, flees = 0, tps = 0, misses = 0, lagbacks = 0 },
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

function U.hover() return not CFG.SafeMode end

function U.safety()
    local s = CFG.Safety
    if os.clock() < S.alertUntil then s = s * 1.35 end
    return s
end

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
local Network = tryRequire({ "SharedUtils", "Network" })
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

local MG_RANK = { Original = 0, Circle = 1, MovementTreadmill = 2, Barnaby = 8, StealthLock = 8 }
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

function W.scanItems(room)
    local out = {}
    local f = room and room:FindFirstChild("Items")
    if not f then return out end
    for _, m in ipairs(f:GetChildren()) do
        local pr = m:FindFirstChildWhichIsA("ProximityPrompt", true)
        if pr and pr.Enabled then
            local cap = m.Name == "ResearchCapsule" or pr:GetAttribute("CapsulePrompt") == true
            out[#out + 1] = { model = m, prompt = pr, kind = cap and "capsule" or "item", name = m.Name }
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
    local ht = m:GetAttribute("DessaHuntTarget") or m:GetAttribute("DessaPreferTarget")
    d.hunted = ht ~= nil and (tostring(ht) == LP.Name or tostring(ht) == tostring(LP.UserId) or tostring(ht) == LP.DisplayName)
    local cv = c.chasingValue and c.chasingValue.Value or nil
    d.chaseMe = d.hunted or (d.chasing and (cv == nil or U.isMe(cv)))
    local alarm = m:GetAttribute("DessaAlarmAt")
    if typeof(alarm) == "Vector3" then d.dest = alarm elseif typeof(alarm) == "CFrame" then d.dest = alarm.Position end
    return d
end

local function hasLOS(from, to, ignore)
    losParams.FilterDescendantsInstances = ignore
    return workspace:Raycast(from, to - from, losParams) == nil
end

function T.assess(force)
    local now = os.clock()
    if (not force) and cache and now - cacheT < 0.05 then return cache end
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
        if d then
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
                local lvl = 0
                local near = dist < (d.instant * sf + 4)
                if (d.attacking and dist < 34 * sf) or dist < d.kill + 7 or (d.chaseMe and eta < 1.8 * sf)
                    or (toMe > 7 and dist - d.kill < toMe * 2) then
                    lvl = 3
                elseif (d.chaseMe and eta < 7 * sf) or near or (d.alerted and dist < d.instant + 25)
                    or (toMe > 6 and dist - d.kill < toMe * 4.5) then
                    lvl = 2
                elseif d.chaseMe or dist < d.instant + 30
                    or (dist < d.vision * 0.9 * sf and hasLOS(d.pos + Vector3.new(0, 2, 0), mp, ignore)) then
                    lvl = 1
                end
                d.level = lvl
                if lvl > res.level then res.level = lvl; res.worst = d end
                if d.chaseMe and eta < res.chaseEta then res.chaseEta = eta end
                if dist < res.minDist then res.minDist = dist end
                if lvl >= 2 and dist < d.instant * sf + 10 then res.leaveGen = true end
            end
            res.mons[#res.mons + 1] = d
        end
    end
    if res.level >= 3 or res.chaseEta < 5.5 * sf then res.leaveGen = true end
    if res.level >= 2 then S.lastDanger = now end
    S.threat = res.level
    return res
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


function T.refuge(thr, avoidPos)
    local c, hrp = U.char()
    if not hrp then return nil end
    local me = hrp.Position
    local cands = {}
    local function add(p, bonus) cands[#cands + 1] = { pos = p, bonus = bonus or 0 } end
    local room = W.room()
    if room then
        local wf = room:FindFirstChild("Waypoints")
        if wf then
            for _, w in ipairs(wf:GetChildren()) do
                if w:IsA("BasePart") then add(w.Position + Vector3.new(0, 3, 0)) end
            end
        end
        local gens = W.scanGens(room)
        for _, g in ipairs(gens) do
            local s = g.slots[1]
            local p = s and W.slotStand(g, s)
            if p then add(p) end
        end
    end
    local best, bestScore, bestMin = nil, -1e9, 0
    for _, cd in ipairs(cands) do
        local minD = 1e9
        local seg = 0
        for _, m in ipairs(thr.mons) do
            local d1, d2 = U.flat(cd.pos, m.pos), U.flat(cd.pos, m.pred or m.pos)
            if d1 < minD then minD = d1 end
            if d2 < minD then minD = d2 end
            if U.segDist(me, cd.pos, m.pos) < m.kill + 10 then seg = seg + 60 end
        end
        local travel = (cd.pos - me).Magnitude
        
        
        local dirPen = 0
        local mx, mz = cd.pos.X - me.X, cd.pos.Z - me.Z
        local ml = math.sqrt(mx * mx + mz * mz)
        if ml > 1 then
            for _, m in ipairs(thr.mons) do
                local ax, az = me.X - m.pos.X, me.Z - m.pos.Z
                local al = math.sqrt(ax * ax + az * az)
                local reach = math.max(m.vision, m.instant * 1.7 + 12) + 25
                if al > 0.5 and al < reach then
                    local dot = (mx * ax + mz * az) / (ml * al)   
                    local w = (m.chaseMe and 2.2) or (m.chasing and 1.6) or 1
                    if dot < 0.25 then dirPen = dirPen + (0.25 - dot) * 160 * w end
                    
                    if U.flat(cd.pos, m.pos) < al then dirPen = dirPen + 60 * w end
                end
            end
        end
        local score = minD - travel * 0.4 - seg - dirPen + cd.bonus
        if avoidPos and U.flat(cd.pos, avoidPos) < 50 then score = score - 120 end
        if score > bestScore then best, bestScore, bestMin = cd.pos, score, minD end
    end
    if (not best) or bestScore < -40 then
        
        local w = thr.worst
        if not w then
            for _, m in ipairs(thr.mons) do if not w or (m.dist or 1e9) < (w.dist or 1e9) then w = m end end
        end
        if w then
            local ax, az = me.X - w.pos.X, me.Z - w.pos.Z
            local al = math.sqrt(ax * ax + az * az)
            if al < 0.5 then ax, az, al = 1, 0, 1 end
            best = Vector3.new(me.X + ax / al * 45, me.Y, me.Z + az / al * 45)
            bestMin = al + 45
        end
    end
    return best, bestMin
end




local B = {}   
local M = {}
local noclipOn, ncStore = false, {}

function M.setNoclip(on)
    noclipOn = on
    if not on then
        for p, orig in pairs(ncStore) do
            if p.Parent then p.CanCollide = orig end
        end
        table.clear(ncStore)
    end
end

bind(RunService.Stepped, function()
    if not noclipOn then return end
    local c = LP.Character
    if not c then return end
    for _, p in ipairs(c:GetDescendants()) do
        if p:IsA("BasePart") and p.CanCollide then
            ncStore[p] = true
            p.CanCollide = false
        end
    end
end)






M.sunk = nil
M.g0 = nil

function M.lagback(kind)
    S.stats.lagbacks = S.stats.lagbacks + 1
    S.lastLag = os.clock()
    S.speedMul = math.max(0.4, S.speedMul * 0.75)
    if S.underground and (CFG.SinkDrop or 0) > 0 then
        CFG.SinkDrop = math.floor(CFG.SinkDrop * 0.5)   
    end
    U.log("lag-back detected:", kind, "speedMul", S.speedMul, "drop", CFG.SinkDrop)
end

bind(RunService.Heartbeat, function(dt)
    if S.speedMul < 1 and os.clock() - S.lastLag > 6 then
        S.speedMul = math.min(1, S.speedMul + 0.08 * dt)   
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
    if CFG.SafeMode then
        speed = math.min(speed, CFG.SafeSpeed)
        if mode == "Teleport" then mode = "Plus" end
    end
    if opts.direct and mode == "Walk" then mode = "Dash" end

    if (hrp.Position - dest).Magnitude <= stop then return "arrived" end

    if mode == "Teleport" then
        M.setNoclip(true)
        hrp.CFrame = CFrame.new(dest)
        hrp.AssemblyLinearVelocity = Vector3.zero
        task.wait(0.05)
        M.setNoclip(false)
        return "arrived"
    end

    local off = M.groundOffset(hrp, char)
    local points = nil
    if not opts.direct then
        local wps = M.path(hrp.Position, dest)
        if wps then
            points = {}
            for i = 2, #wps do
                local p = wps[i].Position + Vector3.new(0, off, 0)
                if wps[i].Action == Enum.PathWaypointAction.Jump then p = p + Vector3.new(0, 0.5, 0) end
                points[#points + 1] = p
            end
            points[#points] = dest
        end
    end
    local straight = points == nil
    if straight then points = { dest } end

    
    
    if opts.precheck and CFG.SmartDodge then
        local mons = T.assess().mons
        local prev = hrp.Position
        for _, p in ipairs(points) do
            for _, m in ipairs(mons) do
                local lim = math.max(m.instant * U.safety() * 0.8, m.kill + 14)
                if U.segDist(prev, p, m.pos) < lim or U.segDist(prev, p, m.pred or m.pos) < lim then
                    return "blocked"
                end
            end
            prev = p
        end
    end

    local result = "arrived"
    if mode == "Dash" or mode == "Plus" or straight then M.setNoclip(true) end
    local lastCheck, lastPos, lastPosT = 0, hrp.Position, os.clock()
    local idx = 1
    local expect = nil   

    while idx <= #points and running do
        if not U.alive() then result = "aborted"; break end
        char, hrp, hum = U.char()
        if not hrp then result = "failed"; break end
        local now = os.clock()
        if opts.abort and opts.abort() then result = "aborted"; break end
        local pos = hrp.Position
        if expect and (pos - expect).Magnitude > 7 then
            
            M.lagback("dash")
            task.wait(0.15)
            char, hrp, hum = U.char()
            if not hrp then result = "failed"; break end
            pos = hrp.Position
        end
        expect = nil
        local target = points[idx]
        local finalPoint = idx == #points
        local delta = target - pos
        local dist = delta.Magnitude

        if finalPoint and dist <= stop then break end
        if (not finalPoint) and dist <= 3.5 then
            idx = idx + 1
        else
            if opts.guard and now - lastCheck > 0.2 then
                lastCheck = now
                local ahead = pos + (dist > 0.1 and delta.Unit or Vector3.zero) * math.min(dist, 14)
                if opts.guard(ahead) then result = "blocked"; break end
            end
            if mode == "Walk" and not straight then
                hum:MoveTo(target)
                task.wait(0.1)
            elseif mode == "Plus" then
                
                local sp = math.max(4, speed * S.speedMul)
                local chunk = math.min(dist, sp * 0.3)
                if chunk > 0.05 then
                    local npos = pos + delta.Unit * chunk
                    local flatDir = Vector3.new(delta.X, 0, delta.Z)
                    local ncf = flatDir.Magnitude > 0.05 and CFrame.new(npos, npos + flatDir) or (CFrame.new(npos) * (hrp.CFrame - hrp.CFrame.Position))
                    local dur = chunk / sp
                    expect = npos
                    local tw = TweenService:Create(hrp, TweenInfo.new(dur, Enum.EasingStyle.Linear), { CFrame = ncf })
                    tw:Play()
                    task.wait(dur + 0.02)
                    pcall(function() tw:Cancel() end)
                    hrp.AssemblyLinearVelocity = Vector3.zero
                else
                    task.wait(0.05)
                end
            else
                local dt = RunService.Heartbeat:Wait()
                local step = math.min(dist, speed * S.speedMul * math.min(dt, 0.05))
                if dist > 0.01 then
                    local npos = pos + delta.Unit * step
                    expect = npos
                    local flatDir = Vector3.new(delta.X, 0, delta.Z)
                    if flatDir.Magnitude > 0.05 then
                        hrp.CFrame = CFrame.new(npos, npos + flatDir)
                    else
                        hrp.CFrame = CFrame.new(npos) * (hrp.CFrame - hrp.CFrame.Position)
                    end
                    hrp.AssemblyLinearVelocity = Vector3.zero
                end
            end
            if now - lastPosT > 1.2 then
                if (hrp.Position - lastPos).Magnitude < 1 then
                    if not straight and mode ~= "Dash" then
                        straight = true
                        points = { dest }
                        idx = 1
                        M.setNoclip(true)
                    else
                        result = "failed"
                        break
                    end
                end
                lastPos, lastPosT = hrp.Position, now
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
        r = M.moveTo(stand, { stop = 1.8, abort = abortMove, guard = obj.guard, precheck = careful })
        if r == "blocked" then
            if U.hover() and CFG.Underground and CFG.SmartDodge then
                r = M.tunnel(stand)
            else
                setStatus("Waiting for Twisted to pass the generator")
                task.wait(0.6)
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
        if not U.alive() then return "aborted" end
        local thr = T.assess()
        if CFG.SmartDodge and shouldLeave(thr) then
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

function A.doItem(obj, abortMove)
    local pr = obj.prompt
    local p = U.promptPos(pr)
    if not p then return "failed" end
    setStatus(obj.kind == "capsule" and "Collecting capsule" or ("Collecting " .. obj.name))
    local stop = math.max(2.5, (pr.MaxActivationDistance or 6) - 2.2)
    local r = M.moveTo(p, { stop = stop, abort = abortMove, guard = obj.guard, precheck = true })
    if r == "blocked" then S.cool[obj.key or pr] = os.clock() + 6 end
    if r ~= "arrived" then return r == "aborted" and "aborted" or "failed" end
    for _ = 1, 3 do
        if not pr.Parent then break end
        A.fire(pr)
        task.wait(0.25)
    end
    if obj.kind == "capsule" then S.stats.caps = S.stats.caps + 1 else S.stats.items = S.stats.items + 1 end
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




local function itemBase(o)
    if o.kind == "capsule" then return 55 end
    if o.name == "ExtractionSpeedCandy" then return 40 end
    if o.name == "Tape" then return 28 end
    return 22
end

function B.pickObjective(thr, room)
    local c, hrp = U.char()
    if not hrp then return nil end
    local me = hrp.Position
    local mons = thr.mons
    local sf = CFG.MaxRisk + math.min(1.8, math.max(0, (os.clock() - S.patienceFrom - 12) / 15) * 0.5)
    local cands = {}
    S.pickSkipped = 0

    local function consider(o, pos, base, maxDist, allowUnder)
        local dist = (pos - me).Magnitude
        if maxDist and dist > maxDist then return end
        local ck = o.key or o.prompt or o.gen
        if ck and S.cool[ck] and S.cool[ck] > os.clock() and not allowUnder then return end
        local risk = math.max(T.riskAt(pos, mons), T.riskAt((pos + me) * 0.5, mons) * 0.7)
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
    if CFG.Items or CFG.Capsules then
        for _, it in ipairs(W.scanItems(room)) do
            if (it.kind == "capsule" and CFG.Capsules) or (it.kind == "item" and CFG.Items) then
                local p = U.promptPos(it.prompt)
                if p then
                    it.key = it.model
                    consider(it, p, itemBase(it), it.kind == "capsule" and 130 or 75)
                end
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
    setStatus("Evading Twisted")
    local c, hrp = U.char()
    if not hrp then return end
    local model = A.currentEngagedModel()
    if model then A.leave(model) end
    thr = T.assess(true)

    
    if U.hover() and CFG.Sink and thr.chaseEta < math.huge then
        B.hideUnderground()
        return
    end

    local dest, minD = T.refuge(thr)
    if not dest then task.wait(0.2) return end

    local emergency = not CFG.SafeMode and thr.level >= 3 and CFG.EmergencyTP and CFG.Mode == "Teleport"
        and (thr.chaseEta < 2.2 or thr.minDist < 17)
    if emergency then
        S.stats.tps = S.stats.tps + 1
        M.setNoclip(true)
        hrp.CFrame = CFrame.new(dest)
        hrp.AssemblyLinearVelocity = Vector3.zero
        task.wait(0.15)
        M.setNoclip(false)
    else
        local tFlee = os.clock()
        while running and U.alive() and os.clock() - tFlee < 10 do
            local legStart = os.clock()
            M.moveTo(dest, {
                direct = true,
                speed = math.min(CFG.Speed * 1.3, 75),
                stop = 4,
                abort = function()
                    return (T.assess().level == 0 and os.clock() - S.lastDanger > 1.2) or os.clock() - legStart > 0.6
                end,
            })
            local t2 = T.assess(true)
            if t2.level == 0 and os.clock() - S.lastDanger > 1.2 then break end
            if B.panicOn() then break end
            
            local nd = T.refuge(t2)
            if nd then dest = nd end
            local _, h2 = U.char()
            if h2 and (h2.Position - dest).Magnitude <= 5 and t2.level < 2 then break end
        end
    end

    
    local t0 = os.clock()
    while running and os.clock() - t0 < 12 do
        local t = T.assess(true)
        if t.level == 0 and os.clock() - S.lastDanger > 1.5 then break end
        if t.level >= 3 then return end 
        setStatus("Waiting for it to leave")
        task.wait(0.15)
    end
end

function B.panicOn()
    return CFG.PanicTP and W.val("Panic") == true
end


function B.panicEscape()
    local el = W.elevator()
    local p = el and U.posOf(el)
    local _, hrp = U.char()
    if not p or not hrp then return false end
    local model = A.currentEngagedModel()
    if model then A.leave(model) end
    local dest = p + Vector3.new(0, 3, 0)
    if (hrp.Position - dest).Magnitude > 8 then
        setStatus("PANIC - teleporting to elevator")
        M.setNoclip(true)
        hrp.CFrame = CFrame.new(dest)
        hrp.AssemblyLinearVelocity = Vector3.zero
        task.wait(0.25)
        if (hrp.Position - dest).Magnitude > 25 then
            
            M.lagback("panic")
            M.moveTo(dest, { stop = 4, direct = true, speed = 70 })
        end
        M.setNoclip(false)
        S.stats.tps = S.stats.tps + 1
    end
    setStatus("PANIC - in elevator")
    return true
end

function B.tick()
    if not CFG.Enabled then setStatus("Paused"); return end
    local st = W.state()
    if st ~= "run" then
        S.target = nil
        S.patienceFrom = os.clock()
        if st == "intro" then
            setStatus("Labs intro...")
            if CFG.SkipIntro and Info and Info:GetAttribute("LabsIntroSkippable") == true and not S.skipSent and Network then
                S.skipSent = true
                task.delay(0.6, function() pcall(function() Network:Post("LabsIntroSkip") end) end)
            end
        else
            S.skipSent = false
            setStatus(st == "notlabs" and "Not in Labs" or "Waiting for floor")
        end
        return
    end
    if not U.alive() then setStatus("Down - waiting"); return end

    if B.panicOn() and B.panicEscape() then
        task.wait(0.3)
        return
    end

    local room = W.room()
    local thr = T.assess(true)
    if CFG.SmartDodge and thr.level >= 2 then
        B.evade(thr)
        return
    end

    local obj, gensDone = B.pickObjective(thr, room)
    local abortMove = function()
        return B.panicOn() or (CFG.SmartDodge and T.assess().level >= 2)
    end
    local shouldLeave = function(t) return B.panicOn() or t.leaveGen end

    if obj then
        S.patienceFrom = os.clock()
        S.target = obj.key
        local r
        if obj.kind == "gen" then
            r = A.doGen(obj, abortMove, shouldLeave)
        else
            r = A.doItem(obj, abortMove)
        end
        U.log("objective", obj.kind, r)
        if r == "failed" then task.wait(0.5) end
        return
    end

    S.target = nil
    if gensDone and CFG.GoElevator then
        if not A.doExit(abortMove) then setStatus("Done - idle") end
        task.wait(0.3)
    else
        setStatus(thr.level >= 1 and "Waiting - area unsafe" or ((S.pickSkipped or 0) > 0 and ("Waiting - " .. S.pickSkipped .. " target(s) too risky") or "Searching..."))
        if thr.level >= 1 and thr.minDist and thr.minDist < 60 and CFG.SmartDodge then
            local rp = T.refuge(thr)
            if rp then M.moveTo(rp, { stop = 3, abort = abortMove, direct = true }) end
        end
        task.wait(0.3)
    end
end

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
        f.Size = UDim2.fromOffset(340, 30)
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
            hudLabel.Text = string.format("%s  |  %s  |  G%d I%d C%d F%d LB%d", CFG.Enabled and S.status or "OFF",
                names[S.threat] or "?", s.gens, s.items, s.caps, s.flees, s.lagbacks)
        end
        task.wait(0.25)
    end
end)




local function Destroy()
    running = false
    CFG.Enabled = false
    pcall(M.release)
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
    Farm:Toggle({ Title = "Collect Items", Value = true, Callback = function(v) CFG.Items = v end })
    Farm:Toggle({ Title = "Collect Capsules", Value = true, Callback = function(v) CFG.Capsules = v end })
    Farm:Toggle({ Title = "Go To Elevator When Done", Value = true, Callback = function(v) CFG.GoElevator = v end })
    Farm:Toggle({ Title = "Panic Mode: Teleport To Elevator", Value = true, Callback = function(v) CFG.PanicTP = v end })
    Farm:Toggle({ Title = "Skip Labs Intro", Value = true, Callback = function(v) CFG.SkipIntro = v end })

    local Safe = Window:Tab({ Title = "Safety" })
    Safe:Toggle({ Title = "Anti-Cheat Safe Mode (stops lag-back)", Value = true, Callback = function(v) CFG.SafeMode = v; if v then CFG.Speed = math.min(CFG.Speed, CFG.SafeSpeed) end end })
    Safe:Toggle({ Title = "Razzle & Dazzle Only React To Sprint", Value = true, Callback = function(v) CFG.RazzleSprintOnly = v end })
    Safe:Toggle({ Title = "Smart Dodge", Value = true, Callback = function(v) CFG.SmartDodge = v end })
    Safe:Toggle({ Title = "Emergency Teleport (Teleport mode only)", Value = false, Callback = function(v) CFG.EmergencyTP = v end })
    Safe:Toggle({ Title = "Allow Barnaby / StealthLock Slots", Value = true, Callback = function(v) CFG.AllowUnsupported = v end })
    Safe:Toggle({ Title = "Sink Under Floor When Chased", Value = true, Callback = function(v) CFG.Sink = v end })
    Safe:Slider({ Title = "Sink Depth", Value = { Min = 6, Max = 40, Default = 14 }, Step = 1, Callback = function(v) CFG.SinkDepth = v end })
    Safe:Toggle({ Title = "Underground Approach To Generators", Value = true, Callback = function(v) CFG.Underground = v end })
    Safe:Slider({ Title = "Extra Drop After Sink (0 = off)", Value = { Min = 0, Max = 80, Default = 30 }, Step = 1, Callback = function(v) CFG.SinkDrop = v end })
    Safe:Slider({ Title = "Sink Speed (lower = slower)", Value = { Min = 3, Max = 30, Default = 10 }, Step = 1, Callback = function(v) CFG.SinkSpeed = v end })
    Safe:Slider({ Title = "Danger Distance x", Value = { Min = 0.6, Max = 2, Default = 1 }, Step = 0.1, Callback = function(v) CFG.Safety = v end })
    Safe:Slider({ Title = "Max Target Risk", Value = { Min = 0.4, Max = 3, Default = 1.2 }, Step = 0.1, Callback = function(v) CFG.MaxRisk = v end })

    local Move = Window:Tab({ Title = "Movement" })
    Move:Dropdown({ Title = "Move Mode", Values = { "Plus", "Dash", "Walk", "Teleport" }, Value = "Plus", Callback = function(v) CFG.Mode = v end })
    Move:Slider({ Title = "Move Speed (Plus / Dash)", Value = { Min = 12, Max = 80, Default = 24 }, Step = 1, Callback = function(v) CFG.Speed = v end })

    local Misc = Window:Tab({ Title = "Misc" })
    Misc:Toggle({ Title = "Debug Prints", Value = false, Callback = function(v) CFG.Debug = v end })
    Misc:Button({ Title = "Unload Script", Callback = Destroy })

    pcall(function() WindUI:Notify({ Title = "Labs Farm", Content = "Loaded - enable Labs Auto Farm", Duration = 4 }) end)
end)
