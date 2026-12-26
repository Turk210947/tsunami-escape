--!strict
--[[
	+1 Speed Tsunami Escape — ServerMain.server.luau
	Place in: ServerScriptService
	100% procedural map, per-player speed orbs, anti-tunneling swept tsunami collision,
	authoritative single-source respawn, 2-phase bunker-aware rival bots,
	Player.Presence readiness, and RTBF-compliant DataStore persistence.
]]

local DataStoreService = game:GetService("DataStoreService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

--------------------------------------------------------------------------------
-- CONSTANTS & CONFIGURATION
--------------------------------------------------------------------------------
local TRACK_Y = 20
local FLOOR_TOP_Y = TRACK_Y + 1 -- 21
local TRACK_WIDTH = 40
local TRACK_HALF_W = TRACK_WIDTH / 2 -- 20
local TRACK_LENGTH = 1200
local SPAWN_SAFE_Z = -5
local FINISH_Z = -1190
local SPAWN_POS = Vector3.new(0, 25, 15)

local STUDS_PER_SPEED = 3.5
local ORB_COLLECT_RADIUS = 5
local ORB_RESPAWN_TIME = 7

local TSUNAMI_INTERVAL = 15
local TSUNAMI_FIRST_DELAY = 9
local TSUNAMI_WARNING_TIME = 4
local TSUNAMI_START_Z = -1250
local TSUNAMI_END_Z = 20
local TSUNAMI_HALF_THICKNESS = 10
local SWEEP_RECOVERY_TIME = 1.2

local BUNKER_Z_POSITIONS = { -180, -360, -540, -720, -900, -1080 }
local BUNKER_Z_SPAN = 24
local BUNKER_HALF_Z = BUNKER_Z_SPAN / 2 -- 12
local BUNKER_WIDTH = 12

local DATASTORE_NAME = "TsunamiEscape_PlayerData_v1"
local AUTOSAVE_INTERVAL = 90

type ZoneDef = {
	name: string,
	startZ: number,
	endZ: number,
	markerText: string,
	markerZ: number,
	primary: Color3,
	secondary: Color3,
	accent: Color3,
	orbValue: number,
}

local ZONES: { ZoneDef } = {
	{
		name = "MINT ZONE",
		startZ = 0,
		endZ = -250,
		markerText = "250m",
		markerZ = -250,
		primary = Color3.fromRGB(52, 235, 168),
		secondary = Color3.fromRGB(28, 185, 130),
		accent = Color3.fromRGB(145, 255, 215),
		orbValue = 5,
	},
	{
		name = "CYAN ZONE",
		startZ = -250,
		endZ = -500,
		markerText = "500m",
		markerZ = -500,
		primary = Color3.fromRGB(0, 215, 255),
		secondary = Color3.fromRGB(16, 150, 220),
		accent = Color3.fromRGB(145, 245, 255),
		orbValue = 15,
	},
	{
		name = "GOLD ZONE",
		startZ = -500,
		endZ = -750,
		markerText = "750m",
		markerZ = -750,
		primary = Color3.fromRGB(255, 200, 35),
		secondary = Color3.fromRGB(220, 145, 15),
		accent = Color3.fromRGB(255, 240, 140),
		orbValue = 15,
	},
	{
		name = "MAGENTA ZONE",
		startZ = -750,
		endZ = -1000,
		markerText = "1000m",
		markerZ = -1000,
		primary = Color3.fromRGB(245, 65, 215),
		secondary = Color3.fromRGB(185, 30, 170),
		accent = Color3.fromRGB(255, 160, 245),
		orbValue = 40,
	},
	{
		name = "CRIMSON ZONE",
		startZ = -1000,
		endZ = -1200,
		markerText = "FINISH",
		markerZ = -1195,
		primary = Color3.fromRGB(255, 50, 75),
		secondary = Color3.fromRGB(190, 22, 48),
		accent = Color3.fromRGB(255, 215, 70),
		orbValue = 40,
	},
}

type WaveType = {
	name: string,
	color: Color3,
	innerColor: Color3,
	speed: number,
	height: number,
}

local WAVE_TYPES: { WaveType } = {
	{
		name = "NORMAL TSUNAMI",
		color = Color3.fromRGB(0, 145, 255),
		innerColor = Color3.fromRGB(70, 200, 255),
		speed = 95,
		height = 26,
	},
	{
		name = "HYPER TSUNAMI",
		color = Color3.fromRGB(0, 245, 255),
		innerColor = Color3.fromRGB(165, 255, 255),
		speed = 145,
		height = 30,
	},
	{
		name = "MEGA TSUNAMI",
		color = Color3.fromRGB(175, 45, 255),
		innerColor = Color3.fromRGB(235, 125, 255),
		speed = 115,
		height = 38,
	},
}

local REBIRTH_TRAIL_COLORS: { Color3 } = {
	Color3.fromRGB(52, 255, 175),  -- R1: Neon Mint
	Color3.fromRGB(0, 235, 255),   -- R2: Electric Cyan
	Color3.fromRGB(255, 215, 40),  -- R3: Solar Gold
	Color3.fromRGB(255, 70, 225),  -- R4: Hyper Magenta
	Color3.fromRGB(255, 45, 75),   -- R5: Crimson Plasma
	Color3.fromRGB(255, 255, 255), -- R6+: Prismatic White-Gold
}

type BunkerBounds = {
	minX: number,
	maxX: number,
	minZ: number,
	maxZ: number,
	centerX: number,
	centerZ: number,
	side: number, -- -1 left, +1 right
}

local SAFE_BUNKERS: { BunkerBounds } = {}

type OrbData = {
	id: number,
	part: Part,
	ring: Part,
	light: PointLight,
	billboard: BillboardGui,
	basePos: Vector3,
	baseValue: number,
	color: Color3,
	phase: number,
}

local SPEED_ORBS: { OrbData } = {}

type PlayerState = {
	speed: IntValue,
	wins: IntValue,
	rebirths: IntValue,
	lastPos: Vector3?,
	distAccum: number,
	isSwept: boolean,
	sweepToken: number,
	finishCooldown: boolean,
	currentZoneIndex: number,
	orbCooldowns: { [number]: number },
	dataLoaded: boolean,
	isReady: boolean,
}

local playerStates: { [Player]: PlayerState } = {}

--------------------------------------------------------------------------------
-- RTBF-COMPLIANT DATASTORE PERSISTENCE (WITH GRACEFUL STUDIO FALLBACK)
--------------------------------------------------------------------------------
local playerDataStore: GlobalDataStore? = nil
local dataStoreAvailable = true
local dataStoreWarned = false

do
	local ok, storeOrErr = pcall(function()
		return DataStoreService:GetDataStore(DATASTORE_NAME)
	end)
	if ok and storeOrErr then
		playerDataStore = storeOrErr :: GlobalDataStore
	else
		dataStoreAvailable = false
	end
end

local function markDataStoreUnavailable(reason: string)
	dataStoreAvailable = false
	if not dataStoreWarned then
		dataStoreWarned = true
		print("[TsunamiEscape] DataStore unavailable in this environment (using session-only fallback): " .. reason)
	end
end

local function getDataKey(userId: number): string
	return "User_" .. tostring(userId)
end

local function loadPlayerData(player: Player, state: PlayerState)
	if not dataStoreAvailable or not playerDataStore then
		state.dataLoaded = true
		return
	end

	local key = getDataKey(player.UserId)
	local ok, result = pcall(function()
		return (playerDataStore :: GlobalDataStore):GetAsync(key)
	end)

	if not ok then
		markDataStoreUnavailable(tostring(result))
		state.dataLoaded = true
		return
	end

	if playerStates[player] ~= state or not player.Parent then
		return
	end

	if typeof(result) == "table" then
		local savedSpeed = tonumber(result.Speed)
		local savedWins = tonumber(result.Wins)
		local savedRebirths = tonumber(result.Rebirths)
		if savedSpeed and savedSpeed > state.speed.Value then
			state.speed.Value = math.floor(math.max(0, savedSpeed))
		end
		if savedWins and savedWins > state.wins.Value then
			state.wins.Value = math.floor(math.max(0, savedWins))
		end
		if savedRebirths and savedRebirths > state.rebirths.Value then
			state.rebirths.Value = math.floor(math.max(0, savedRebirths))
		end
	end

	state.dataLoaded = true
end

local function savePlayerData(player: Player, state: PlayerState)
	if not dataStoreAvailable or not playerDataStore or not state.dataLoaded then
		return
	end

	local userId = player.UserId
	if userId <= 0 then
		return
	end

	local snapshot = {
		Speed = state.speed.Value,
		Wins = state.wins.Value,
		Rebirths = state.rebirths.Value,
	}
	local key = getDataKey(userId)

	local ok, err = pcall(function()
		(playerDataStore :: GlobalDataStore):UpdateAsync(key, function(_oldData: any)
			return snapshot, { userId }
		end)
	end)

	if not ok then
		markDataStoreUnavailable(tostring(err))
	end
end

--------------------------------------------------------------------------------
-- HELPER UTILITIES
--------------------------------------------------------------------------------
local function makePart(props: {
	name: string?,
	size: Vector3,
	cframe: CFrame?,
	position: Vector3?,
	color: Color3,
	material: Enum.Material?,
	transparency: number?,
	reflectance: number?,
	canCollide: boolean?,
	shape: Enum.PartType?,
	parent: Instance,
}): Part
	local p = Instance.new("Part")
	p.Name = props.name or "Part"
	p.Size = props.size
	if props.cframe then
		p.CFrame = props.cframe
	elseif props.position then
		p.Position = props.position
	end
	p.Color = props.color
	p.Material = props.material or Enum.Material.SmoothPlastic
	p.Transparency = props.transparency or 0
	p.Reflectance = props.reflectance or 0
	p.Anchored = true
	p.CanCollide = if props.canCollide ~= nil then props.canCollide else true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if props.shape then
		p.Shape = props.shape
	end
	p.Parent = props.parent
	return p
end

local function makeBillboard(parent: Instance, text: string, textColor: Color3, sizeStuds: Vector2, offset: Vector3, maxDist: number): BillboardGui
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.new(sizeStuds.X, 0, sizeStuds.Y, 0)
	bb.StudsOffset = offset
	bb.MaxDistance = maxDist
	bb.AlwaysOnTop = false
	bb.LightInfluence = 0
	bb.Parent = parent

	local label = Instance.new("TextLabel")
	label.Name = "Title"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = textColor
	label.TextScaled = true
	label.Font = Enum.Font.FredokaOne
	label.Parent = bb

	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2.5
	stroke.Color = Color3.fromRGB(10, 14, 24)
	stroke.Parent = label

	return bb
end

local function getRebirthCost(rebirths: number): number
	return math.floor(100 * (2.5 ^ rebirths))
end

local function getWalkSpeedForScore(speedScore: number): number
	return math.clamp(16 + math.sqrt(math.max(0, speedScore)) * 6.5, 16, 165)
end

local function isInsideSafeBunker(pos: Vector3): boolean
	for _, b in ipairs(SAFE_BUNKERS) do
		if pos.X >= b.minX and pos.X <= b.maxX and pos.Z >= b.minZ and pos.Z <= b.maxZ then
			return true
		end
	end
	return false
end

local function getZoneIndexForZ(z: number): number
	for i, zDef in ipairs(ZONES) do
		if z <= zDef.startZ and z >= zDef.endZ then
			return i
		end
	end
	if z < -1200 then
		return #ZONES
	end
	return 1
end

local function isPlayerConnected(player: Player): boolean
	local ok, connected = pcall(function()
		local presence = (player :: any).Presence
		if presence == nil then
			return true
		end
		return presence == Enum.PlayerPresence.Connected
	end)
	return if ok then connected else true
end

--------------------------------------------------------------------------------
-- NETWORKING SETUP
--------------------------------------------------------------------------------
local remoteFolder = ReplicatedStorage:FindFirstChild("RemoteEvents") :: Folder?
if not remoteFolder then
	remoteFolder = Instance.new("Folder")
	remoteFolder.Name = "RemoteEvents"
	remoteFolder.Parent = ReplicatedStorage
end

local function ensureRemote(name: string): RemoteEvent
	local existing = (remoteFolder :: Folder):FindFirstChild(name)
	if existing and existing:IsA("RemoteEvent") then
		return existing
	end
	local re = Instance.new("RemoteEvent")
	re.Name = name
	re.Parent = remoteFolder
	return re
end

local GameEvent = ensureRemote("GameEvent")
local RebirthRequest = ensureRemote("RebirthRequest")

-- Live shared tsunami state via workspace attributes (smooth client sync, zero extra remotes)
workspace:SetAttribute("TsunamiActive", false)
workspace:SetAttribute("TsunamiZ", TSUNAMI_START_Z)
workspace:SetAttribute("TsunamiName", "")
workspace:SetAttribute("TsunamiColor", Color3.fromRGB(0, 145, 255))

--------------------------------------------------------------------------------
-- PROCEDURAL LIGHTING & WORLD GENERATION
--------------------------------------------------------------------------------
local function setupLighting()
	Lighting.ClockTime = 13.5
	Lighting.Brightness = 2.15
	Lighting.Ambient = Color3.fromRGB(70, 90, 125)
	Lighting.OutdoorAmbient = Color3.fromRGB(125, 155, 195)
	Lighting.GlobalShadows = true
	Lighting.FogEnd = 2400
	Lighting.FogStart = 900
	Lighting.FogColor = Color3.fromRGB(130, 195, 255)

	for _, child in ipairs(Lighting:GetChildren()) do
		if child:IsA("BloomEffect") or child:IsA("Atmosphere") or child:IsA("ColorCorrectionEffect") then
			child:Destroy()
		end
	end

	local atmo = Instance.new("Atmosphere")
	atmo.Density = 0.22
	atmo.Offset = 0.25
	atmo.Color = Color3.fromRGB(150, 210, 255)
	atmo.Decay = Color3.fromRGB(70, 125, 200)
	atmo.Glare = 0.15
	atmo.Haze = 0.55
	atmo.Parent = Lighting

	-- Toned-down Bloom so neon accents look crisp without washing out the track ahead
	local bloom = Instance.new("BloomEffect")
	bloom.Intensity = 0.20
	bloom.Size = 18
	bloom.Threshold = 1.45
	bloom.Parent = Lighting

	local cc = Instance.new("ColorCorrectionEffect")
	cc.Saturation = 0.16
	cc.Contrast = 0.08
	cc.Parent = Lighting
end

local function buildWorld()
	-- Remove default Baseplate and any misplaced default SpawnLocation
	local defaultBaseplate = workspace:FindFirstChild("Baseplate")
	if defaultBaseplate then
		defaultBaseplate:Destroy()
	end
	for _, child in ipairs(workspace:GetChildren()) do
		if child:IsA("SpawnLocation") or child.Name == "TsunamiMap" or child.Name == "SpeedOrbs" or child.Name == "RivalBots" or child.Name == "ActiveTsunami" then
			child:Destroy()
		end
	end

	local mapFolder = Instance.new("Folder")
	mapFolder.Name = "TsunamiMap"
	mapFolder.Parent = workspace

	-- 1. Vast Shimmering Blue Ocean Floor at Y = 0
	makePart({
		name = "OceanBase",
		size = Vector3.new(2048, 4, 2048),
		position = Vector3.new(0, -2, -600),
		color = Color3.fromRGB(12, 95, 195),
		material = Enum.Material.SmoothPlastic,
		reflectance = 0.25,
		canCollide = true,
		parent = mapFolder,
	})
	makePart({
		name = "OceanShimmer",
		size = Vector3.new(2048, 0.2, 2048),
		position = Vector3.new(0, 0.1, -600),
		color = Color3.fromRGB(45, 190, 255),
		material = Enum.Material.Glass,
		transparency = 0.45,
		reflectance = 0.45,
		canCollide = false,
		parent = mapFolder,
	})

	-- 2. Spawn Safe Platform centered at (0, 20, 15), size (48, 2, 40) -> Z from -5 to +35
	local spawnFolder = Instance.new("Folder")
	spawnFolder.Name = "SpawnSafeZone"
	spawnFolder.Parent = mapFolder

	makePart({
		name = "SpawnPlatform",
		size = Vector3.new(48, 2, 40),
		position = Vector3.new(0, TRACK_Y, 15),
		color = Color3.fromRGB(26, 34, 52),
		material = Enum.Material.SmoothPlastic,
		parent = spawnFolder,
	})

	-- Crisp glowing green border around Spawn Safe Platform (balanced brightness)
	local greenNeon = Color3.fromRGB(45, 225, 130)
	local gateMetal = Color3.fromRGB(28, 38, 58)
	makePart({ name = "BorderBack", size = Vector3.new(48, 0.4, 0.9), position = Vector3.new(0, FLOOR_TOP_Y + 0.12, 34.5), color = greenNeon, material = Enum.Material.Neon, transparency = 0.15, canCollide = false, parent = spawnFolder })
	makePart({ name = "BorderFront", size = Vector3.new(48, 0.35, 0.9), position = Vector3.new(0, FLOOR_TOP_Y + 0.08, -4.5), color = greenNeon, material = Enum.Material.Neon, transparency = 0.15, canCollide = false, parent = spawnFolder })
	makePart({ name = "BorderLeft", size = Vector3.new(0.9, 0.4, 40), position = Vector3.new(-23.5, FLOOR_TOP_Y + 0.12, 15), color = greenNeon, material = Enum.Material.Neon, transparency = 0.15, canCollide = false, parent = spawnFolder })
	makePart({ name = "BorderRight", size = Vector3.new(0.9, 0.4, 40), position = Vector3.new(23.5, FLOOR_TOP_Y + 0.12, 15), color = greenNeon, material = Enum.Material.Neon, transparency = 0.15, canCollide = false, parent = spawnFolder })

	-- Subtle spawn pad ring (no bloom blowout on the floor)
	makePart({
		name = "SpawnPadGlow",
		size = Vector3.new(13, 0.12, 13),
		position = Vector3.new(0, FLOOR_TOP_Y + 0.04, 15),
		color = Color3.fromRGB(36, 195, 120),
		material = Enum.Material.SmoothPlastic,
		transparency = 0.35,
		canCollide = false,
		parent = spawnFolder,
	})
	makePart({
		name = "SpawnPadRimN",
		size = Vector3.new(13.6, 0.14, 0.45),
		position = Vector3.new(0, FLOOR_TOP_Y + 0.06, 8.5),
		color = greenNeon,
		material = Enum.Material.Neon,
		transparency = 0.25,
		canCollide = false,
		parent = spawnFolder,
	})
	makePart({
		name = "SpawnPadRimS",
		size = Vector3.new(13.6, 0.14, 0.45),
		position = Vector3.new(0, FLOOR_TOP_Y + 0.06, 21.5),
		color = greenNeon,
		material = Enum.Material.Neon,
		transparency = 0.25,
		canCollide = false,
		parent = spawnFolder,
	})
	makePart({
		name = "SpawnPadRimW",
		size = Vector3.new(0.45, 0.14, 13.6),
		position = Vector3.new(-6.5, FLOOR_TOP_Y + 0.06, 15),
		color = greenNeon,
		material = Enum.Material.Neon,
		transparency = 0.25,
		canCollide = false,
		parent = spawnFolder,
	})
	makePart({
		name = "SpawnPadRimE",
		size = Vector3.new(0.45, 0.14, 13.6),
		position = Vector3.new(6.5, FLOOR_TOP_Y + 0.06, 15),
		color = greenNeon,
		material = Enum.Material.Neon,
		transparency = 0.25,
		canCollide = false,
		parent = spawnFolder,
	})

	-- SpawnLocation at (0, 22, 15) facing -Z (identity CFrame LookVector is (0, 0, -1))
	local spawnLoc = Instance.new("SpawnLocation")
	spawnLoc.Name = "MainSpawn"
	spawnLoc.Size = Vector3.new(12, 1, 12)
	spawnLoc.CFrame = CFrame.new(0, 22, 15)
	spawnLoc.Anchored = true
	spawnLoc.CanCollide = false
	spawnLoc.Transparency = 1
	spawnLoc.Neutral = true
	spawnLoc.AllowTeamChangeOnTouch = false
	spawnLoc.Duration = 0
	spawnLoc.Parent = spawnFolder

	-- Start Gate Arch at Z = -5 (dark metallic pillars + clean neon accent strips)
	makePart({ name = "StartPostL", size = Vector3.new(2.2, 18, 2.2), position = Vector3.new(-21.2, FLOOR_TOP_Y + 9, -5), color = gateMetal, material = Enum.Material.Metal, canCollide = false, parent = spawnFolder })
	makePart({ name = "StartPostR", size = Vector3.new(2.2, 18, 2.2), position = Vector3.new(21.2, FLOOR_TOP_Y + 9, -5), color = gateMetal, material = Enum.Material.Metal, canCollide = false, parent = spawnFolder })
	makePart({ name = "StartAccentL", size = Vector3.new(0.45, 17.6, 0.45), position = Vector3.new(-20.0, FLOOR_TOP_Y + 9, -4.1), color = greenNeon, material = Enum.Material.Neon, transparency = 0.12, canCollide = false, parent = spawnFolder })
	makePart({ name = "StartAccentR", size = Vector3.new(0.45, 17.6, 0.45), position = Vector3.new(20.0, FLOOR_TOP_Y + 9, -4.1), color = greenNeon, material = Enum.Material.Neon, transparency = 0.12, canCollide = false, parent = spawnFolder })
	local startTop = makePart({ name = "StartBeam", size = Vector3.new(44.5, 2.4, 2.4), position = Vector3.new(0, FLOOR_TOP_Y + 18, -5), color = gateMetal, material = Enum.Material.Metal, canCollide = false, parent = spawnFolder })
	makePart({ name = "StartBeamGlow", size = Vector3.new(43.5, 0.45, 0.5), position = Vector3.new(0, FLOOR_TOP_Y + 16.9, -3.7), color = greenNeon, material = Enum.Material.Neon, transparency = 0.12, canCollide = false, parent = spawnFolder })
	makeBillboard(startTop, "SAFE ZONE  |  RUN FORWARD!", Color3.fromRGB(160, 255, 195), Vector2.new(26, 4.4), Vector3.new(0, 3.8, 0), 320)

	-- Invisible Spawn Platform guardrails (keeps players on platform cleanly)
	makePart({ name = "SpawnRailBack", size = Vector3.new(49, 24, 1), position = Vector3.new(0, FLOOR_TOP_Y + 12, 35.5), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, parent = spawnFolder })
	makePart({ name = "SpawnRailLeft", size = Vector3.new(1, 24, 41), position = Vector3.new(-24.5, FLOOR_TOP_Y + 12, 15), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, parent = spawnFolder })
	makePart({ name = "SpawnRailRight", size = Vector3.new(1, 24, 41), position = Vector3.new(24.5, FLOOR_TOP_Y + 12, 15), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, parent = spawnFolder })
	makePart({ name = "SpawnShoulderL", size = Vector3.new(4.5, 24, 1), position = Vector3.new(-22.25, FLOOR_TOP_Y + 12, -5.5), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, parent = spawnFolder })
	makePart({ name = "SpawnShoulderR", size = Vector3.new(4.5, 24, 1), position = Vector3.new(22.25, FLOOR_TOP_Y + 12, -5.5), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, parent = spawnFolder })

	-- 3. Main Track: Colorful Keyboard / Tile Strips from Z = -5 to Z = -1200
	local trackFolder = Instance.new("Folder")
	trackFolder.Name = "MainTrack"
	trackFolder.Parent = mapFolder

	local stripLength = 10
	local stripIndex = 0

	local function buildTrackStrip(zStart: number, zEnd: number, idx: number)
		local len = math.abs(zEnd - zStart)
		local midZ = (zStart + zEnd) / 2
		local zoneIdx = getZoneIndexForZ(midZ)
		local zone = ZONES[zoneIdx]

		local isEven = (idx % 2 == 0)
		local tileColor = if isEven then zone.primary else zone.secondary
		local richColor = tileColor:Lerp(Color3.fromRGB(22, 26, 40), if isEven then 0.25 else 0.45)

		makePart({
			name = "Tile_" .. tostring(idx),
			size = Vector3.new(TRACK_WIDTH, 2, len),
			position = Vector3.new(0, TRACK_Y, midZ),
			color = richColor,
			material = Enum.Material.SmoothPlastic,
			parent = trackFolder,
		})

		-- Bright keyboard fret neon strip every 2nd tile
		if isEven then
			makePart({
				name = "Fret_" .. tostring(idx),
				size = Vector3.new(TRACK_WIDTH - 2, 0.14, 0.6),
				position = Vector3.new(0, FLOOR_TOP_Y + 0.02, zStart),
				color = zone.accent,
				material = Enum.Material.Neon,
				transparency = 0.2,
				canCollide = false,
				parent = trackFolder,
			})
		end

		-- Center speed dash marker
		makePart({
			name = "Dash_" .. tostring(idx),
			size = Vector3.new(1.0, 0.12, len * 0.45),
			position = Vector3.new(0, FLOOR_TOP_Y + 0.03, midZ),
			color = zone.accent,
			material = Enum.Material.Neon,
			transparency = 0.3,
			canCollide = false,
			parent = trackFolder,
		})
	end

	buildTrackStrip(-5, -10, 0)
	stripIndex = 1
	for z = -10, -1190, -stripLength do
		buildTrackStrip(z, z - stripLength, stripIndex)
		stripIndex += 1
	end

	-- Continuous Neon Side Edge Rails (visual glowing strips flush on track edge, per zone)
	for i, zone in ipairs(ZONES) do
		local zA = math.min(zone.startZ, -5)
		local zB = zone.endZ
		local len = math.abs(zB - zA)
		local midZ = (zA + zB) / 2
		for _, side in ipairs({ -1, 1 }) do
			makePart({
				name = "NeonTrim_" .. i .. "_" .. side,
				size = Vector3.new(0.75, 0.4, len),
				position = Vector3.new(side * (TRACK_HALF_W - 0.38), FLOOR_TOP_Y + 0.14, midZ),
				color = zone.primary,
				material = Enum.Material.Neon,
				transparency = 0.15,
				canCollide = false,
				parent = trackFolder,
			})
		end
	end

	-- Support pillars anchoring the elevated track into the ocean
	for z = 0, -1200, -120 do
		for _, side in ipairs({ -1, 1 }) do
			makePart({
				name = "Pillar_" .. z .. "_" .. side,
				size = Vector3.new(4, TRACK_Y - 1, 4),
				position = Vector3.new(side * 16, (TRACK_Y - 1) / 2, z),
				color = Color3.fromRGB(26, 34, 52),
				material = Enum.Material.Concrete,
				canCollide = false,
				parent = trackFolder,
			})
		end
	end

	-- 4. Overhead Zone Arches (250m, 500m, 750m, 1000m, FINISH)
	local archFolder = Instance.new("Folder")
	archFolder.Name = "ZoneArches"
	archFolder.Parent = mapFolder

	for i, zone in ipairs(ZONES) do
		local isFinish = (zone.markerText == "FINISH")
		local archColor = if isFinish then Color3.fromRGB(255, 215, 50) else zone.primary
		local archHeight = if isFinish then 24 else 19
		local zPos = zone.markerZ

		makePart({
			name = "ArchPostL_" .. i,
			size = Vector3.new(2.4, archHeight, 2.4),
			position = Vector3.new(-21.2, FLOOR_TOP_Y + archHeight / 2, zPos),
			color = archColor,
			material = Enum.Material.Neon,
			transparency = 0.1,
			canCollide = false,
			parent = archFolder,
		})
		makePart({
			name = "ArchPostR_" .. i,
			size = Vector3.new(2.4, archHeight, 2.4),
			position = Vector3.new(21.2, FLOOR_TOP_Y + archHeight / 2, zPos),
			color = archColor,
			material = Enum.Material.Neon,
			transparency = 0.1,
			canCollide = false,
			parent = archFolder,
		})
		local beam = makePart({
			name = "ArchBeam_" .. i,
			size = Vector3.new(45, 3, 2.8),
			position = Vector3.new(0, FLOOR_TOP_Y + archHeight, zPos),
			color = archColor,
			material = Enum.Material.Neon,
			transparency = 0.1,
			canCollide = false,
			parent = archFolder,
		})

		local bannerText = if isFinish
			then "FINISH LINE!"
			else (zone.markerText .. "  —  " .. ZONES[math.min(i + 1, #ZONES)].name)
		makeBillboard(beam, bannerText, Color3.fromRGB(255, 255, 255), Vector2.new(30, 6), Vector3.new(0, 5, 0), 500)
	end

	-- 5. Golden Finish Platform (Z = -1200 to -1240)
	local finishFolder = Instance.new("Folder")
	finishFolder.Name = "FinishZone"
	finishFolder.Parent = mapFolder

	makePart({
		name = "FinishPlatform",
		size = Vector3.new(48, 2, 40),
		position = Vector3.new(0, TRACK_Y, -1220),
		color = Color3.fromRGB(255, 200, 40),
		material = Enum.Material.SmoothPlastic,
		parent = finishFolder,
	})
	makePart({
		name = "FinishPadNeon",
		size = Vector3.new(40, 0.2, 10),
		position = Vector3.new(0, FLOOR_TOP_Y + 0.06, -1195),
		color = Color3.fromRGB(255, 230, 80),
		material = Enum.Material.Neon,
		transparency = 0.15,
		canCollide = false,
		parent = finishFolder,
	})
	-- Invisible walls around finish platform
	makePart({ name = "FinishRailBack", size = Vector3.new(49, 24, 1), position = Vector3.new(0, FLOOR_TOP_Y + 12, -1240.5), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, parent = finishFolder })
	makePart({ name = "FinishRailL", size = Vector3.new(1, 24, 41), position = Vector3.new(-24.5, FLOOR_TOP_Y + 12, -1220), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, parent = finishFolder })
	makePart({ name = "FinishRailR", size = Vector3.new(1, 24, 41), position = Vector3.new(24.5, FLOOR_TOP_Y + 12, -1220), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, parent = finishFolder })

	-- 6. Safe Bunkers every 180 studs on BOTH sides (X = -32..-20 and X = +20..+32, Z span 24)
	local bunkerFolder = Instance.new("Folder")
	bunkerFolder.Name = "SafeBunkers"
	bunkerFolder.Parent = mapFolder
	table.clear(SAFE_BUNKERS)

	local bunkerNeon = Color3.fromRGB(40, 235, 115)
	local bunkerWallColor = Color3.fromRGB(28, 38, 52)
	local bunkerHeight = 14

	for idx, bZ in ipairs(BUNKER_Z_POSITIONS) do
		for _, side in ipairs({ -1, 1 }) do
			local centerX = side * (TRACK_HALF_W + BUNKER_WIDTH / 2) -- -26 or +26
			local entranceX = side * TRACK_HALF_W -- -20 or +20
			local outerX = side * (TRACK_HALF_W + BUNKER_WIDTH + 0.5) -- -32.5 or +32.5

			local bounds: BunkerBounds = {
				minX = if side == -1 then -33 else 19.5,
				maxX = if side == -1 then -19.5 else 33,
				minZ = bZ - BUNKER_HALF_Z - 0.5,
				maxZ = bZ + BUNKER_HALF_Z + 0.5,
				centerX = centerX,
				centerZ = bZ,
				side = side,
			}
			table.insert(SAFE_BUNKERS, bounds)

			makePart({
				name = "BunkerFloor_" .. idx .. "_" .. side,
				size = Vector3.new(BUNKER_WIDTH, 2, BUNKER_Z_SPAN),
				position = Vector3.new(centerX, TRACK_Y, bZ),
				color = Color3.fromRGB(22, 48, 38),
				material = Enum.Material.SmoothPlastic,
				parent = bunkerFolder,
			})

			makePart({
				name = "BunkerGlow_" .. idx .. "_" .. side,
				size = Vector3.new(BUNKER_WIDTH - 1.5, 0.14, BUNKER_Z_SPAN - 1.5),
				position = Vector3.new(centerX, FLOOR_TOP_Y + 0.05, bZ),
				color = bunkerNeon,
				material = Enum.Material.Neon,
				transparency = 0.4,
				canCollide = false,
				parent = bunkerFolder,
			})

			makePart({
				name = "BunkerOuterWall",
				size = Vector3.new(1, bunkerHeight, BUNKER_Z_SPAN + 1),
				position = Vector3.new(outerX, FLOOR_TOP_Y + bunkerHeight / 2, bZ),
				color = bunkerWallColor,
				material = Enum.Material.Metal,
				parent = bunkerFolder,
			})
			makePart({
				name = "BunkerWallFront",
				size = Vector3.new(BUNKER_WIDTH, bunkerHeight, 1),
				position = Vector3.new(centerX, FLOOR_TOP_Y + bunkerHeight / 2, bZ + BUNKER_HALF_Z + 0.5),
				color = bunkerWallColor,
				material = Enum.Material.Metal,
				parent = bunkerFolder,
			})
			makePart({
				name = "BunkerWallBack",
				size = Vector3.new(BUNKER_WIDTH, bunkerHeight, 1),
				position = Vector3.new(centerX, FLOOR_TOP_Y + bunkerHeight / 2, bZ - BUNKER_HALF_Z - 0.5),
				color = bunkerWallColor,
				material = Enum.Material.Metal,
				parent = bunkerFolder,
			})
			makePart({
				name = "BunkerRoof",
				size = Vector3.new(BUNKER_WIDTH + 1.5, 1.2, BUNKER_Z_SPAN + 2),
				position = Vector3.new(centerX, FLOOR_TOP_Y + bunkerHeight + 0.6, bZ),
				color = Color3.fromRGB(20, 30, 46),
				material = Enum.Material.Glass,
				transparency = 0.2,
				parent = bunkerFolder,
			})

			makePart({
				name = "ArchPostA",
				size = Vector3.new(1.2, bunkerHeight, 1.2),
				position = Vector3.new(entranceX, FLOOR_TOP_Y + bunkerHeight / 2, bZ + BUNKER_HALF_Z - 0.6),
				color = bunkerNeon,
				material = Enum.Material.Neon,
				transparency = 0.15,
				canCollide = false,
				parent = bunkerFolder,
			})
			makePart({
				name = "ArchPostB",
				size = Vector3.new(1.2, bunkerHeight, 1.2),
				position = Vector3.new(entranceX, FLOOR_TOP_Y + bunkerHeight / 2, bZ - BUNKER_HALF_Z + 0.6),
				color = bunkerNeon,
				material = Enum.Material.Neon,
				transparency = 0.15,
				canCollide = false,
				parent = bunkerFolder,
			})
			local topBeam = makePart({
				name = "ArchTop",
				size = Vector3.new(1.4, 1.5, BUNKER_Z_SPAN),
				position = Vector3.new(entranceX, FLOOR_TOP_Y + bunkerHeight, bZ),
				color = bunkerNeon,
				material = Enum.Material.Neon,
				transparency = 0.15,
				canCollide = false,
				parent = bunkerFolder,
			})

			makeBillboard(topBeam, "SAFE BUNKER", bunkerNeon, Vector2.new(16, 4), Vector3.new(0, 3.2, 0), 280)
		end
	end

	-- 7. Invisible Side Guardrails along X = -20.5 and X = +20.5 with clean gaps ONLY at Safe Bunkers
	local railFolder = Instance.new("Folder")
	railFolder.Name = "InvisibleGuardrails"
	railFolder.Parent = mapFolder

	local function buildRailSide(xPos: number)
		local cursorZ = -5
		for _, bZ in ipairs(BUNKER_Z_POSITIONS) do
			local gapStartZ = bZ + BUNKER_HALF_Z
			local gapEndZ = bZ - BUNKER_HALF_Z
			local segLen = cursorZ - gapStartZ
			if segLen > 0.5 then
				makePart({
					name = "Guardrail_" .. tostring(xPos) .. "_" .. tostring(cursorZ),
					size = Vector3.new(1, 24, segLen),
					position = Vector3.new(xPos, FLOOR_TOP_Y + 12, (cursorZ + gapStartZ) / 2),
					color = Color3.new(1, 1, 1),
					transparency = 1,
					canCollide = true,
					parent = railFolder,
				})
			end
			cursorZ = gapEndZ
		end
		local finalLen = cursorZ - (-TRACK_LENGTH)
		if finalLen > 0.5 then
			makePart({
				name = "GuardrailFinal_" .. tostring(xPos),
				size = Vector3.new(1, 24, finalLen),
				position = Vector3.new(xPos, FLOOR_TOP_Y + 12, (cursorZ - TRACK_LENGTH) / 2),
				color = Color3.new(1, 1, 1),
				transparency = 1,
				canCollide = true,
				parent = railFolder,
			})
		end
	end

	buildRailSide(-20.5)
	buildRailSide(20.5)
end

--------------------------------------------------------------------------------
-- COLLECTIBLE SPEED ORBS (PER-PLAYER COOLDOWN)
--------------------------------------------------------------------------------
local function buildSpeedOrbs()
	local orbFolder = Instance.new("Folder")
	orbFolder.Name = "SpeedOrbs"
	orbFolder.Parent = workspace
	table.clear(SPEED_ORBS)

	local laneOffsets = { 0, -7, 7, 0, -10, 10, 0 }
	local orbIdx = 0

	for z = -35, -1165, -28 do
		orbIdx += 1
		local zone = ZONES[getZoneIndexForZ(z)]
		local xOffset = laneOffsets[((orbIdx - 1) % #laneOffsets) + 1]
		local basePos = Vector3.new(xOffset, FLOOR_TOP_Y + 3.2, z)

		local orbSize = if zone.orbValue >= 40 then 3.5 elseif zone.orbValue >= 15 then 3.0 else 2.6
		local orbColor = if zone.orbValue >= 40
			then Color3.fromRGB(255, 85, 225)
			elseif zone.orbValue >= 15 then Color3.fromRGB(255, 215, 50)
			else Color3.fromRGB(65, 255, 195)

		local orbPart = makePart({
			name = "SpeedOrb_" .. tostring(orbIdx),
			size = Vector3.new(orbSize, orbSize, orbSize),
			position = basePos,
			color = orbColor,
			material = Enum.Material.Neon,
			shape = Enum.PartType.Ball,
			canCollide = false,
			parent = orbFolder,
		})
		orbPart:SetAttribute("OrbId", orbIdx)

		local ringPart = makePart({
			name = "OrbHalo_" .. tostring(orbIdx),
			size = Vector3.new(0.22, orbSize * 1.45, orbSize * 1.45),
			position = basePos,
			color = Color3.fromRGB(255, 255, 255),
			material = Enum.Material.Neon,
			transparency = 0.35,
			shape = Enum.PartType.Cylinder,
			canCollide = false,
			parent = orbFolder,
		})
		ringPart:SetAttribute("OrbId", orbIdx)

		local light = Instance.new("PointLight")
		light.Color = orbColor
		light.Range = 14
		light.Brightness = 1.6
		light.Parent = orbPart

		local bb = makeBillboard(orbPart, "+" .. tostring(zone.orbValue), orbColor, Vector2.new(5.5, 2.6), Vector3.new(0, 2.7, 0), 140)

		table.insert(SPEED_ORBS, {
			id = orbIdx,
			part = orbPart,
			ring = ringPart,
			light = light,
			billboard = bb,
			basePos = basePos,
			baseValue = zone.orbValue,
			color = orbColor,
			phase = orbIdx * 0.65,
		})
	end
end

--------------------------------------------------------------------------------
-- REBIRTH GLOWING TRAIL
--------------------------------------------------------------------------------
local function applyRebirthTrail(character: Model, rebirthCount: number)
	if rebirthCount <= 0 then
		return
	end
	local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end

	for _, name in ipairs({ "RebirthTrail", "RebirthTrailTop", "RebirthTrailBottom" }) do
		local old = hrp:FindFirstChild(name)
		if old then
			old:Destroy()
		end
	end

	local attTop = Instance.new("Attachment")
	attTop.Name = "RebirthTrailTop"
	attTop.Position = Vector3.new(0, 1.35, 0)
	attTop.Parent = hrp

	local attBot = Instance.new("Attachment")
	attBot.Name = "RebirthTrailBottom"
	attBot.Position = Vector3.new(0, -1.35, 0)
	attBot.Parent = hrp

	local trail = Instance.new("Trail")
	trail.Name = "RebirthTrail"
	trail.Attachment0 = attTop
	trail.Attachment1 = attBot
	trail.FaceCamera = true
	trail.LightEmission = 1
	trail.Lifetime = math.clamp(0.45 + rebirthCount * 0.08, 0.5, 1.1)
	trail.MinLength = 0.1
	trail.WidthScale = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(1, 0),
	})
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.08),
		NumberSequenceKeypoint.new(0.7, 0.45),
		NumberSequenceKeypoint.new(1, 1),
	})

	if rebirthCount >= 6 then
		trail.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(0, 255, 220)),
			ColorSequenceKeypoint.new(0.33, Color3.fromRGB(255, 215, 45)),
			ColorSequenceKeypoint.new(0.66, Color3.fromRGB(255, 65, 220)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 50, 75)),
		})
	else
		local c = REBIRTH_TRAIL_COLORS[math.clamp(rebirthCount, 1, #REBIRTH_TRAIL_COLORS)]
		trail.Color = ColorSequence.new(c, c:Lerp(Color3.new(1, 1, 1), 0.45))
	end

	trail.Parent = hrp
end

--------------------------------------------------------------------------------
-- PLAYER LIFECYCLE, PRESENCE READINESS & REBIRTH HANDLER
--------------------------------------------------------------------------------
local function setupCharacter(player: Player, character: Model)
	local state = playerStates[player]
	if not state then
		return
	end

	local hrp = character:WaitForChild("HumanoidRootPart", 5) :: BasePart?
	local humanoid = character:WaitForChild("Humanoid", 5) :: Humanoid?
	if not hrp or not humanoid then
		return
	end

	state.sweepToken += 1
	state.isSwept = false
	state.finishCooldown = false
	state.distAccum = 0
	state.currentZoneIndex = 1
	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.AssemblyAngularVelocity = Vector3.zero
	hrp.CFrame = CFrame.new(SPAWN_POS)
	state.lastPos = SPAWN_POS
	humanoid.WalkSpeed = getWalkSpeedForScore(state.speed.Value)

	if state.rebirths.Value > 0 then
		applyRebirthTrail(character, state.rebirths.Value)
	end
end

local function onPlayerAdded(player: Player)
	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats"
	leaderstats.Parent = player

	local speedVal = Instance.new("IntValue")
	speedVal.Name = "Speed"
	speedVal.Value = 0
	speedVal.Parent = leaderstats

	local winsVal = Instance.new("IntValue")
	winsVal.Name = "Wins"
	winsVal.Value = 0
	winsVal.Parent = leaderstats

	local rebirthsVal = Instance.new("IntValue")
	rebirthsVal.Name = "Rebirths"
	rebirthsVal.Value = 0
	rebirthsVal.Parent = leaderstats

	local state: PlayerState = {
		speed = speedVal,
		wins = winsVal,
		rebirths = rebirthsVal,
		lastPos = nil,
		distAccum = 0,
		isSwept = false,
		sweepToken = 0,
		finishCooldown = false,
		currentZoneIndex = 1,
		orbCooldowns = {},
		dataLoaded = false,
		isReady = isPlayerConnected(player),
	}
	playerStates[player] = state

	-- Respect Player.Presence (pre-roll ads / loading) before enabling active gameplay tracking
	if not state.isReady then
		task.spawn(function()
			local ok, signal = pcall(function()
				return player:GetPropertyChangedSignal("Presence")
			end)
			if ok and signal then
				while player.Parent and playerStates[player] == state and not isPlayerConnected(player) do
					signal:Wait()
				end
			end
			if player.Parent and playerStates[player] == state then
				state.isReady = true
				if player.Character then
					setupCharacter(player, player.Character)
				end
			end
		end)
	end

	-- Load persisted stats asynchronously
	task.spawn(function()
		loadPlayerData(player, state)
		if player.Parent and playerStates[player] == state and player.Character then
			if state.rebirths.Value > 0 then
				applyRebirthTrail(player.Character, state.rebirths.Value)
			end
		end
	end)

	player.CharacterAdded:Connect(function(char)
		task.defer(function()
			setupCharacter(player, char)
		end)
	end)

	if player.Character then
		task.spawn(setupCharacter, player, player.Character)
	end
end

local function onPlayerRemoving(player: Player)
	local state = playerStates[player]
	if state then
		savePlayerData(player, state)
		playerStates[player] = nil
	end
end

RebirthRequest.OnServerEvent:Connect(function(player: Player)
	local state = playerStates[player]
	if not state or not state.isReady then
		return
	end

	local cost = getRebirthCost(state.rebirths.Value)
	if state.speed.Value < cost then
		return
	end

	state.speed.Value = 0
	state.rebirths.Value += 1
	state.distAccum = 0

	local char = player.Character
	if char then
		applyRebirthTrail(char, state.rebirths.Value)
	end

	local colorIdx = math.clamp(state.rebirths.Value, 1, #REBIRTH_TRAIL_COLORS)
	GameEvent:FireClient(player, "Rebirth", {
		newRebirths = state.rebirths.Value,
		multiplier = 1 + state.rebirths.Value,
		trailColor = REBIRTH_TRAIL_COLORS[colorIdx],
	})

	task.spawn(savePlayerData, player, state)
end)

--------------------------------------------------------------------------------
-- TSUNAMI WAVE SYSTEM
--------------------------------------------------------------------------------
type ActiveWave = {
	waveType: WaveType,
	model: Model,
	mainWall: Part,
	innerWall: Part,
	foamCrest: Part,
	baseFoam: Part,
	prevZ: number,
	currentZ: number,
}

local activeWave: ActiveWave? = nil

local function spawnTsunamiVisual(waveType: WaveType): ActiveWave
	local model = Instance.new("Model")
	model.Name = "ActiveTsunami"
	model.Parent = workspace

	local h = waveType.height
	local baseY = FLOOR_TOP_Y

	local mainWall = makePart({
		name = "WaterWall",
		size = Vector3.new(44, h, 18),
		position = Vector3.new(0, baseY + h / 2 - 1, TSUNAMI_START_Z),
		color = waveType.color,
		material = Enum.Material.Neon,
		transparency = 0.28,
		canCollide = false,
		parent = model,
	})

	local innerWall = makePart({
		name = "WaterCore",
		size = Vector3.new(42, h * 0.82, 10),
		position = Vector3.new(0, baseY + h * 0.41, TSUNAMI_START_Z),
		color = waveType.innerColor,
		material = Enum.Material.Neon,
		transparency = 0.45,
		canCollide = false,
		parent = model,
	})

	local foamCrest = makePart({
		name = "FoamCrest",
		size = Vector3.new(45.5, 5.2, 11.5),
		cframe = CFrame.new(0, baseY + h - 0.5, TSUNAMI_START_Z + 7.5) * CFrame.Angles(math.rad(-28), 0, 0),
		color = Color3.fromRGB(245, 253, 255),
		material = Enum.Material.Neon,
		transparency = 0.08,
		canCollide = false,
		parent = model,
	})

	local baseFoam = makePart({
		name = "BaseSpray",
		size = Vector3.new(45, 3.2, 7.5),
		position = Vector3.new(0, baseY + 1.4, TSUNAMI_START_Z + 9.5),
		color = Color3.fromRGB(230, 248, 255),
		material = Enum.Material.Neon,
		transparency = 0.18,
		canCollide = false,
		parent = model,
	})

	local light = Instance.new("PointLight")
	light.Color = waveType.color
	light.Range = 60
	light.Brightness = 2.6
	light.Parent = mainWall

	return {
		waveType = waveType,
		model = model,
		mainWall = mainWall,
		innerWall = innerWall,
		foamCrest = foamCrest,
		baseFoam = baseFoam,
		prevZ = TSUNAMI_START_Z,
		currentZ = TSUNAMI_START_Z,
	}
end

local function updateTsunamiVisual(wave: ActiveWave, elapsedClock: number)
	local z = wave.currentZ
	local h = wave.waveType.height
	local baseY = FLOOR_TOP_Y
	local bob = math.sin(elapsedClock * 7) * 0.6

	wave.mainWall.CFrame = CFrame.new(0, baseY + h / 2 - 1, z)
	wave.innerWall.CFrame = CFrame.new(0, baseY + h * 0.41 + bob * 0.5, z)
	wave.foamCrest.CFrame = CFrame.new(0, baseY + h - 0.5 + bob, z + 7.5) * CFrame.Angles(math.rad(-28 + math.sin(elapsedClock * 5) * 4), 0, 0)
	wave.baseFoam.CFrame = CFrame.new(0, baseY + 1.4 + math.abs(bob) * 0.4, z + 9.5)
end

local function sweepPlayer(player: Player, state: PlayerState, _hrp: BasePart, humanoid: Humanoid, waveType: WaveType)
	state.isSwept = true
	state.sweepToken += 1
	local myToken = state.sweepToken
	humanoid.PlatformStand = true

	-- Client owns character physics: delegate knockback impulse to client (single source, zero double-launch)
	GameEvent:FireClient(player, "TsunamiHit", {
		waveName = waveType.name,
		waveColor = waveType.color,
		recoveryTime = SWEEP_RECOVERY_TIME,
	})

	-- Authoritative server teleport back to Spawn after recoveryTime — player keeps 100% of Speed and Wins
	task.delay(SWEEP_RECOVERY_TIME, function()
		if not player.Parent or playerStates[player] ~= state or state.sweepToken ~= myToken then
			return
		end
		local char = player.Character
		if char then
			local root = char:FindFirstChild("HumanoidRootPart") :: BasePart?
			local hum = char:FindFirstChildOfClass("Humanoid")
			if root and hum then
				root.AssemblyLinearVelocity = Vector3.zero
				root.AssemblyAngularVelocity = Vector3.zero
				hum.PlatformStand = false
				root.CFrame = CFrame.new(SPAWN_POS)
			end
		end
		state.lastPos = SPAWN_POS
		state.isSwept = false
	end)
end

local function startTsunamiLoop()
	task.spawn(function()
		task.wait(TSUNAMI_FIRST_DELAY)
		while true do
			local waveType = WAVE_TYPES[math.random(1, #WAVE_TYPES)]

			workspace:SetAttribute("TsunamiName", waveType.name)
			workspace:SetAttribute("TsunamiColor", waveType.color)
			workspace:SetAttribute("TsunamiZ", TSUNAMI_START_Z)

			GameEvent:FireAllClients("TsunamiWarning", {
				waveName = waveType.name,
				waveColor = waveType.color,
				countdown = TSUNAMI_WARNING_TIME,
				speed = waveType.speed,
				height = waveType.height,
			})

			task.wait(TSUNAMI_WARNING_TIME)

			local wave = spawnTsunamiVisual(waveType)
			activeWave = wave
			workspace:SetAttribute("TsunamiActive", true)

			GameEvent:FireAllClients("TsunamiStart", {
				waveName = waveType.name,
				waveColor = waveType.color,
				startZ = TSUNAMI_START_Z,
				endZ = TSUNAMI_END_Z,
				speed = waveType.speed,
				height = waveType.height,
			})

			while activeWave ~= nil do
				task.wait(0.1)
			end

			workspace:SetAttribute("TsunamiActive", false)
			GameEvent:FireAllClients("TsunamiEnd", {})

			task.wait(TSUNAMI_INTERVAL)
		end
	end)
end

--------------------------------------------------------------------------------
-- LIGHTWEIGHT PROCEDURAL NPC RIVAL BOTS (2-PHASE DOORWAY-ALIGNED BUNKER PATHING)
--------------------------------------------------------------------------------
type RivalBot = {
	name: string,
	model: Model,
	head: Part,
	torso: Part,
	leftArm: Part,
	rightArm: Part,
	leftLeg: Part,
	rightLeg: Part,
	x: number,
	y: number,
	z: number,
	targetX: number,
	baseSpeed: number,
	runPhase: number,
	mode: string, -- "run" | "bunker" | "swept"
	bunkerPhase: string, -- "none" | "alignZ" | "enter" | "wait" | "exit"
	targetBunker: BunkerBounds?,
	sweptVel: Vector3,
	sweptSpin: Vector3,
	sweptTimer: number,
	smartChance: number,
	decidedForWave: boolean,
}

local RIVAL_BOTS: { RivalBot } = {}

local function createRivalBots()
	local botFolder = Instance.new("Folder")
	botFolder.Name = "RivalBots"
	botFolder.Parent = workspace
	table.clear(RIVAL_BOTS)

	local specs = {
		{ name = "Bot_Zoom", torso = Color3.fromRGB(0, 235, 175), limb = Color3.fromRGB(25, 40, 58), startX = -10, speed = 34, smart = 0.72 },
		{ name = "Bot_Turbo", torso = Color3.fromRGB(0, 195, 255), limb = Color3.fromRGB(28, 36, 62), startX = -3.5, speed = 42, smart = 0.65 },
		{ name = "Bot_Wave", torso = Color3.fromRGB(255, 195, 35), limb = Color3.fromRGB(50, 38, 25), startX = 4.5, speed = 38, smart = 0.58 },
		{ name = "Bot_Dash", torso = Color3.fromRGB(245, 70, 215), limb = Color3.fromRGB(48, 26, 56), startX = 11, speed = 48, smart = 0.78 },
	}

	for i, spec in ipairs(specs) do
		local m = Instance.new("Model")
		m.Name = spec.name
		m.Parent = botFolder

		local head = makePart({ name = "Head", size = Vector3.new(1.5, 1.5, 1.5), color = Color3.fromRGB(255, 225, 185), material = Enum.Material.SmoothPlastic, canCollide = false, parent = m })
		local torso = makePart({ name = "Torso", size = Vector3.new(2.0, 2.2, 1.1), color = spec.torso, material = Enum.Material.Neon, canCollide = false, parent = m })
		local lArm = makePart({ name = "LeftArm", size = Vector3.new(0.85, 2.0, 0.85), color = spec.limb, material = Enum.Material.SmoothPlastic, canCollide = false, parent = m })
		local rArm = makePart({ name = "RightArm", size = Vector3.new(0.85, 2.0, 0.85), color = spec.limb, material = Enum.Material.SmoothPlastic, canCollide = false, parent = m })
		local lLeg = makePart({ name = "LeftLeg", size = Vector3.new(0.9, 2.1, 0.9), color = spec.limb, material = Enum.Material.SmoothPlastic, canCollide = false, parent = m })
		local rLeg = makePart({ name = "RightLeg", size = Vector3.new(0.9, 2.1, 0.9), color = spec.limb, material = Enum.Material.SmoothPlastic, canCollide = false, parent = m })

		makeBillboard(head, spec.name, spec.torso, Vector2.new(8, 2.2), Vector3.new(0, 2.2, 0), 180)

		table.insert(RIVAL_BOTS, {
			name = spec.name,
			model = m,
			head = head,
			torso = torso,
			leftArm = lArm,
			rightArm = rArm,
			leftLeg = lLeg,
			rightLeg = rLeg,
			x = spec.startX,
			y = FLOOR_TOP_Y,
			z = -15 - i * 18,
			targetX = spec.startX,
			baseSpeed = spec.speed,
			runPhase = i * 1.3,
			mode = "run",
			bunkerPhase = "none",
			targetBunker = nil,
			sweptVel = Vector3.zero,
			sweptSpin = Vector3.zero,
			sweptTimer = 0,
			smartChance = spec.smart,
			decidedForWave = false,
		})
	end
end

local function poseBot(bot: RivalBot, yaw: number, tumbleAngles: Vector3?)
	local rootCF: CFrame
	if tumbleAngles then
		rootCF = CFrame.new(bot.x, bot.y + 3.1, bot.z) * CFrame.Angles(tumbleAngles.X, tumbleAngles.Y, tumbleAngles.Z)
	else
		local bounce = math.abs(math.sin(bot.runPhase)) * 0.35
		rootCF = CFrame.new(bot.x, bot.y + 3.1 + bounce, bot.z) * CFrame.Angles(0, yaw, 0)
	end

	local swing = math.sin(bot.runPhase) * 0.85
	bot.torso.CFrame = rootCF
	bot.head.CFrame = rootCF * CFrame.new(0, 1.9, 0)
	bot.leftArm.CFrame = rootCF * CFrame.new(-1.45, 0.7, 0) * CFrame.Angles(-swing, 0, 0) * CFrame.new(0, -0.7, 0)
	bot.rightArm.CFrame = rootCF * CFrame.new(1.45, 0.7, 0) * CFrame.Angles(swing, 0, 0) * CFrame.new(0, -0.7, 0)
	bot.leftLeg.CFrame = rootCF * CFrame.new(-0.5, -1.0, 0) * CFrame.Angles(swing, 0, 0) * CFrame.new(0, -1.0, 0)
	bot.rightLeg.CFrame = rootCF * CFrame.new(0.5, -1.0, 0) * CFrame.Angles(-swing, 0, 0) * CFrame.new(0, -1.0, 0)
end

local function findNearestBunkerForBot(bot: RivalBot): BunkerBounds?
	local best: BunkerBounds? = nil
	local bestDist = math.huge
	for _, b in ipairs(SAFE_BUNKERS) do
		local dz = math.abs(b.centerZ - bot.z)
		local dx = math.abs(b.centerX - bot.x)
		local score = dz + dx * 0.6
		if dz < 140 and score < bestDist then
			bestDist = score
			best = b
		end
	end
	return best
end

local function updateRivalBots(dt: number, wave: ActiveWave?)
	for _, bot in ipairs(RIVAL_BOTS) do
		if not wave then
			bot.decidedForWave = false
			if bot.mode == "bunker" then
				if bot.bunkerPhase == "alignZ" then
					bot.mode = "run"
					bot.bunkerPhase = "none"
					bot.targetBunker = nil
					bot.targetX = math.random(-14, 14)
				elseif bot.bunkerPhase == "enter" or bot.bunkerPhase == "wait" then
					-- Exit cleanly through the doorway instead of clipping through bunker side walls
					bot.bunkerPhase = "exit"
				end
			end
		end

		if bot.mode == "swept" then
			bot.sweptTimer -= dt
			bot.sweptVel += Vector3.new(0, -110 * dt, 0)
			bot.x += bot.sweptVel.X * dt
			bot.y = math.max(FLOOR_TOP_Y - 1, bot.y + bot.sweptVel.Y * dt)
			bot.z += bot.sweptVel.Z * dt
			bot.runPhase += dt * 18

			local t = (1.5 - bot.sweptTimer)
			poseBot(bot, 0, bot.sweptSpin * t)

			if bot.sweptTimer <= 0 then
				bot.mode = "run"
				bot.bunkerPhase = "none"
				bot.x = math.random(-14, 14)
				bot.y = FLOOR_TOP_Y
				bot.z = 12
				bot.targetX = math.random(-14, 14)
				bot.targetBunker = nil
			end
			continue
		end

		-- Check tsunami hit on bot
		if wave and bot.z < SPAWN_SAFE_Z then
			local botPos = Vector3.new(bot.x, bot.y + 2, bot.z)
			if math.abs(bot.z - wave.currentZ) <= TSUNAMI_HALF_THICKNESS and not isInsideSafeBunker(botPos) then
				bot.mode = "swept"
				bot.bunkerPhase = "none"
				bot.targetBunker = nil
				bot.sweptTimer = 1.45
				bot.sweptVel = Vector3.new(math.random(-18, 18), 52, wave.waveType.speed * 0.95)
				bot.sweptSpin = Vector3.new(math.random(5, 10), math.random(-6, 6), math.random(4, 9))
				continue
			end
		end

		-- Decide whether to duck into a bunker when wave is approaching
		if wave and not bot.decidedForWave and bot.z < -40 and wave.currentZ < bot.z and (bot.z - wave.currentZ) < 280 then
			bot.decidedForWave = true
			if math.random() < bot.smartChance then
				local b = findNearestBunkerForBot(bot)
				if b then
					bot.mode = "bunker"
					bot.targetBunker = b
					bot.bunkerPhase = "alignZ"
				end
			end
		end

		if bot.mode == "bunker" and bot.targetBunker then
			local b = bot.targetBunker
			local moveSpeed = bot.baseSpeed * 1.25

			if bot.bunkerPhase == "alignZ" then
				-- Phase 1: Move along the open track toward the doorway's Z coordinate (never clip guardrails/walls)
				local approachX = b.side * 15.5
				local dx = approachX - bot.x
				local dz = b.centerZ - bot.z
				local dist = math.sqrt(dx * dx + dz * dz)
				if math.abs(dz) > (BUNKER_HALF_Z - 4.0) or dist > 4.0 then
					local step = math.min(dist, moveSpeed * dt)
					if dist > 0.01 then
						bot.x = math.clamp(bot.x + (dx / dist) * step, -17.5, 17.5)
						bot.z += (dz / dist) * step
						bot.runPhase += dt * (moveSpeed * 0.35)
						local yaw = math.atan2(-dx, -dz)
						poseBot(bot, yaw, nil)
					end
				else
					bot.bunkerPhase = "enter"
				end
			elseif bot.bunkerPhase == "enter" then
				-- Phase 2: Step cleanly through the open bunker doorway into shelter
				local dx = b.centerX - bot.x
				local dz = b.centerZ - bot.z
				local dist = math.sqrt(dx * dx + dz * dz)
				if dist > 2.2 then
					local step = math.min(dist, moveSpeed * dt)
					bot.x += (dx / dist) * step
					bot.z += (dz / dist) * step
					bot.runPhase += dt * (moveSpeed * 0.35)
					local yaw = math.atan2(-dx, -dz)
					poseBot(bot, yaw, nil)
				else
					bot.bunkerPhase = "wait"
				end
			elseif bot.bunkerPhase == "wait" then
				-- Phase 3: Wait safely inside bunker until tsunami passes
				bot.runPhase = 0
				poseBot(bot, if b.side == -1 then -math.pi / 2 else math.pi / 2, nil)
				if not wave or wave.currentZ > bot.z + 24 then
					bot.bunkerPhase = "exit"
				end
			elseif bot.bunkerPhase == "exit" then
				-- Phase 4: Exit straight out of the doorway back onto the main track
				local exitX = b.side * 14.5
				local dx = exitX - bot.x
				local dz = b.centerZ - bot.z
				local dist = math.sqrt(dx * dx + dz * dz)
				if math.abs(bot.x) > 16.5 and dist > 1.5 then
					local step = math.min(dist, moveSpeed * dt)
					bot.x += (dx / dist) * step
					bot.z += (dz / dist) * step
					bot.runPhase += dt * (moveSpeed * 0.35)
					local yaw = math.atan2(-dx, -dz)
					poseBot(bot, yaw, nil)
				else
					bot.mode = "run"
					bot.bunkerPhase = "none"
					bot.targetBunker = nil
					bot.targetX = math.random(-13, 13)
				end
			end
		else
			-- Running down the track toward -Z
			local curSpeed = bot.baseSpeed + math.clamp((-bot.z) * 0.035, 0, 38)
			bot.z -= curSpeed * dt
			local dx = bot.targetX - bot.x
			if math.abs(dx) > 0.5 then
				bot.x += math.clamp(dx, -1, 1) * math.min(math.abs(dx), 14 * dt)
			elseif math.random() < 0.015 then
				bot.targetX = math.random(-15, 15)
			end
			bot.x = math.clamp(bot.x, -17.5, 17.5)
			bot.runPhase += dt * (curSpeed * 0.32)
			poseBot(bot, 0, nil)

			if bot.z <= FINISH_Z then
				bot.z = 12
				bot.x = math.random(-14, 14)
				bot.targetX = math.random(-14, 14)
				bot.baseSpeed = math.min(bot.baseSpeed + 2, 72)
			end
		end
	end
end

--------------------------------------------------------------------------------
-- MAIN HEARTBEAT SIMULATION LOOP
--------------------------------------------------------------------------------
local elapsedTime = 0

RunService.Heartbeat:Connect(function(dt: number)
	elapsedTime += dt
	local now = os.clock()

	-- 1. Update active Tsunami Wave (tracking prevZ for swept anti-tunneling collision)
	local wave = activeWave
	if wave then
		wave.prevZ = wave.currentZ
		wave.currentZ += wave.waveType.speed * dt
		updateTsunamiVisual(wave, elapsedTime)
		workspace:SetAttribute("TsunamiZ", wave.currentZ)

		if wave.currentZ >= TSUNAMI_END_Z then
			wave.model:Destroy()
			activeWave = nil
			wave = nil
		end
	end

	-- 2. Animate Speed Orbs (globally visible; per-player visibility handled client-side)
	for _, orb in ipairs(SPEED_ORBS) do
		local bobY = math.sin(elapsedTime * 3.2 + orb.phase) * 0.85
		local pos = orb.basePos + Vector3.new(0, bobY, 0)
		orb.part.Position = pos
		orb.ring.CFrame = CFrame.new(pos) * CFrame.Angles(math.rad(65), elapsedTime * 2.5 + orb.phase, math.rad(90))
	end

	-- 3. Update Players: +1 Speed, WalkSpeed Scaling, Per-Player Orbs, Swept Tsunami Collision, Finish Line
	for player, state in pairs(playerStates) do
		if not state.isReady then
			continue
		end
		local char = player.Character
		if not char then
			continue
		end
		local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
		local humanoid = char:FindFirstChildOfClass("Humanoid")
		if not hrp or not humanoid or humanoid.Health <= 0 then
			continue
		end

		local pos = hrp.Position
		local prevPos = state.lastPos or pos

		-- Smoothly scale WalkSpeed
		if not state.isSwept then
			local targetWS = getWalkSpeedForScore(state.speed.Value)
			humanoid.WalkSpeed = humanoid.WalkSpeed + (targetWS - humanoid.WalkSpeed) * math.min(1, dt * 10)
		end

		-- Track horizontal distance moved on the track (Z < -5)
		if state.lastPos and not state.isSwept then
			local dx = pos.X - prevPos.X
			local dz = pos.Z - prevPos.Z
			local horizDist = math.sqrt(dx * dx + dz * dz)
			if pos.Z < SPAWN_SAFE_Z and horizDist < 28 then
				state.distAccum += horizDist
				if state.distAccum >= STUDS_PER_SPEED then
					local steps = math.floor(state.distAccum / STUDS_PER_SPEED)
					state.distAccum -= steps * STUDS_PER_SPEED
					local gain = steps * (1 + state.rebirths.Value)
					state.speed.Value += gain
				end
			end
		end

		-- Zone entry notification
		if pos.Z < SPAWN_SAFE_Z and not state.isSwept then
			local zIdx = getZoneIndexForZ(pos.Z)
			if zIdx > state.currentZoneIndex then
				state.currentZoneIndex = zIdx
				local zDef = ZONES[zIdx]
				GameEvent:FireClient(player, "ZoneEntered", {
					zoneName = zDef.name,
					zoneColor = zDef.primary,
				})
			end
		elseif pos.Z >= SPAWN_SAFE_Z then
			state.currentZoneIndex = 1
		end

		-- Per-Player Speed Orb proximity check (distance < 5)
		if not state.isSwept then
			for _, orb in ipairs(SPEED_ORBS) do
				local readyAt = state.orbCooldowns[orb.id]
				if not readyAt or now >= readyAt then
					local dist = (pos - orb.basePos).Magnitude
					if dist < ORB_COLLECT_RADIUS then
						state.orbCooldowns[orb.id] = now + ORB_RESPAWN_TIME

						local gain = orb.baseValue * (1 + state.rebirths.Value)
						state.speed.Value += gain
						GameEvent:FireClient(player, "OrbCollected", {
							orbId = orb.id,
							respawnTime = ORB_RESPAWN_TIME,
							baseValue = orb.baseValue,
							amount = gain,
							color = orb.color,
						})
					end
				end
			end
		end

		-- Swept Anti-Tunneling Tsunami Wave collision check
		if wave and not state.isSwept then
			if pos.Z < SPAWN_SAFE_Z and pos.Z > FINISH_Z then
				local prevRel = prevPos.Z - wave.prevZ
				local currRel = pos.Z - wave.currentZ
				local crossedWave = (prevRel > 0 and currRel < 0) or (prevRel < 0 and currRel > 0)
				local inThickness = math.abs(currRel) <= TSUNAMI_HALF_THICKNESS or math.abs(prevRel) <= TSUNAMI_HALF_THICKNESS

				if (inThickness or crossedWave) then
					local midPos = (prevPos + pos) * 0.5
					if not isInsideSafeBunker(pos) and not isInsideSafeBunker(midPos) then
						sweepPlayer(player, state, hrp, humanoid, wave.waveType)
					end
				end
			end
		end

		-- Finish Line check (Z <= -1190)
		if not state.isSwept and not state.finishCooldown and pos.Z <= FINISH_Z then
			state.finishCooldown = true
			local winsGained = 1 + state.rebirths.Value
			state.wins.Value += winsGained

			GameEvent:FireClient(player, "Win", {
				winsGained = winsGained,
				totalWins = state.wins.Value,
			})

			task.spawn(savePlayerData, player, state)

			task.delay(0.35, function()
				if player.Parent and player.Character then
					local root = player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
					if root then
						root.AssemblyLinearVelocity = Vector3.zero
						root.AssemblyAngularVelocity = Vector3.zero
						root.CFrame = CFrame.new(SPAWN_POS)
					end
				end
				state.lastPos = SPAWN_POS
				state.currentZoneIndex = 1
				task.delay(1.0, function()
					state.finishCooldown = false
				end)
			end)
		end

		-- Emergency anti-void safety net
		if pos.Y < 2 and not state.isSwept then
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.CFrame = CFrame.new(SPAWN_POS)
			state.lastPos = SPAWN_POS
		else
			state.lastPos = pos
		end
	end

	-- 4. Update NPC Rival Bots
	updateRivalBots(dt, wave)
end)

--------------------------------------------------------------------------------
-- PERIODIC AUTO-SAVE & SHUTDOWN SAVE
--------------------------------------------------------------------------------
task.spawn(function()
	while true do
		task.wait(AUTOSAVE_INTERVAL)
		if dataStoreAvailable then
			for player, state in pairs(playerStates) do
				if player.Parent then
					task.spawn(savePlayerData, player, state)
				end
			end
		end
	end
end)

game:BindToClose(function()
	if not dataStoreAvailable then
		return
	end
	for player, state in pairs(playerStates) do
		savePlayerData(player, state)
	end
end)

--------------------------------------------------------------------------------
-- INITIALIZATION
--------------------------------------------------------------------------------
setupLighting()
buildWorld()
buildSpeedOrbs()
createRivalBots()

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, existingPlayer in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, existingPlayer)
end

startTsunamiLoop()
