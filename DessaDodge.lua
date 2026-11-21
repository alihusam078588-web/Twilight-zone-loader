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

	UI    = true,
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
	end
	dodging = true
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

print("Loaded")