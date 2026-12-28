--!strict
--[[
	+1 Speed Tsunami Escape — ServerMain.server.luau
	Place in: ServerScriptService
	Rich 5-biome tropical-arcade ocean course powered by verified free Roblox 3D assets
	(ReplicatedStorage.AssetTemplates) + procedural track, foaming multi-layer Tsunami VFX,
	Turbo Boost Pads, Super Star Orbs + Combo Multiplier, 2-phase bunker-aware cyber bots,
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
local ORB_COLLECT_RADIUS = 5.4
local ORB_RESPAWN_TIME = 7
local COMBO_WINDOW = 3.0
local MAX_COMBO = 5

local BOOST_PAD_RADIUS = 6.2
local BOOST_PAD_DURATION = 2.2
local BOOST_PAD_COOLDOWN = 2.5
local BOOST_SPEED_BONUS = 1.42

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

-- Built-in guaranteed-valid Roblox Particle Textures (zero broken asset warnings!)
local TEX_WATER_FOAM = "rbxasset://textures/particles/smoke_main.dds"
local TEX_WATER_SPLASH = "rbxasset://textures/particles/smoke_main.dds"
local TEX_FLARE = "rbxasset://textures/particles/sparkles_main.dds"
local TEX_SHINE = "rbxasset://textures/particles/sparkles_main.dds"
local TEX_STAR = "rbxasset://textures/particles/sparkles_main.dds"

type ZoneDef = {
	name: string,
	badge: string,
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
		name = "MINT BEACH",
		badge = "🌴 MINT BEACH",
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
		name = "CYAN REEF",
		badge = "🌊 CYAN REEF",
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
		name = "GOLD SUNSET",
		badge = "☀️ GOLD SUNSET",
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
		name = "MAGENTA NEON",
		badge = "🌆 MAGENTA NEON",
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
		name = "CRIMSON VOLCANO",
		badge = "🌋 CRIMSON VOLCANO",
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
		innerColor = Color3.fromRGB(70, 215, 255),
		speed = 95,
		height = 28,
	},
	{
		name = "HYPER TSUNAMI",
		color = Color3.fromRGB(0, 240, 255),
		innerColor = Color3.fromRGB(165, 255, 255),
		speed = 145,
		height = 33,
	},
	{
		name = "MEGA TSUNAMI",
		color = Color3.fromRGB(175, 45, 255),
		innerColor = Color3.fromRGB(235, 125, 255),
		speed = 115,
		height = 42,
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
	side: number,
}

local SAFE_BUNKERS: { BunkerBounds } = {}

type OrbData = {
	id: number,
	isSuper: boolean,
	part: BasePart,
	ring: Part,
	light: PointLight,
	billboard: BillboardGui,
	basePos: Vector3,
	baseValue: number,
	color: Color3,
	phase: number,
}

local SPEED_ORBS: { OrbData } = {}

type BoostPadData = {
	id: number,
	pos: Vector3,
	color: Color3,
	zoneOrbValue: number,
}

local BOOST_PADS: { BoostPadData } = {}

type FloatingProp = {
	model: Model,
	baseCF: CFrame,
	phase: number,
	bobAmp: number,
	rollAmp: number,
}

local FLOATING_PROPS: { FloatingProp } = {}
local ROTATING_PROPS: { { model: Model, pivot: CFrame, speed: number } } = {}
local BUNKER_BEACONS: { Part } = {}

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
	padCooldowns: { [number]: number },
	boostUntil: number,
	comboCount: number,
	comboExpiresAt: number,
	dataLoaded: boolean,
	isReady: boolean,
	speedEmitter: ParticleEmitter?,
	burstEmitter: ParticleEmitter?,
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
-- HELPER UTILITIES & ASSET TEMPLATE CLONER
--------------------------------------------------------------------------------
local assetTemplates: Folder? = ReplicatedStorage:FindFirstChild("AssetTemplates") :: Folder?

local function cloneAssetModel(templateName: string, targetCF: CFrame, parent: Instance, scaleMult: number?): Model?
	local templates = assetTemplates or (ReplicatedStorage:FindFirstChild("AssetTemplates") :: Folder?)
	if not templates then
		return nil
	end
	assetTemplates = templates
	local src = templates:FindFirstChild(templateName)
	if not src or not src:IsA("Model") then
		return nil
	end
	local clone = src:Clone()
	if scaleMult and scaleMult ~= 1 then
		clone:ScaleTo(clone:GetScale() * scaleMult)
	end
	clone:PivotTo(targetCF)
	clone.Parent = parent
	return clone
end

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
	castShadow: boolean?,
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
	p.CastShadow = if props.castShadow ~= nil then props.castShadow else true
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

workspace:SetAttribute("TsunamiActive", false)
workspace:SetAttribute("TsunamiZ", TSUNAMI_START_Z)
workspace:SetAttribute("TsunamiName", "")
workspace:SetAttribute("TsunamiColor", Color3.fromRGB(0, 145, 255))

--------------------------------------------------------------------------------
-- PROCEDURAL + ASSET-DRIVEN LIGHTING, SKYBOX & VOLUMETRIC CLOUDS
--------------------------------------------------------------------------------
local function setupLighting()
	Lighting.ClockTime = 14.2
	Lighting.Brightness = 2.35
	Lighting.Ambient = Color3.fromRGB(78, 102, 138)
	Lighting.OutdoorAmbient = Color3.fromRGB(132, 168, 210)
	Lighting.GlobalShadows = true
	Lighting.FogEnd = 2800
	Lighting.FogStart = 1100
	Lighting.FogColor = Color3.fromRGB(135, 205, 255)

	for _, child in ipairs(Lighting:GetChildren()) do
		if child:IsA("BloomEffect") or child:IsA("Atmosphere") or child:IsA("ColorCorrectionEffect") or child:IsA("SunRaysEffect") or child:IsA("Sky") then
			child:Destroy()
		end
	end

	-- Apply Creator Store OceanSky if present in AssetTemplates
	local templates = assetTemplates or (ReplicatedStorage:FindFirstChild("AssetTemplates") :: Folder?)
	local skyTpl = if templates then templates:FindFirstChild("OceanSky") else nil
	if skyTpl and skyTpl:IsA("Sky") then
		local sky = skyTpl:Clone()
		sky.Parent = Lighting
	end

	local atmo = Instance.new("Atmosphere")
	atmo.Density = 0.20
	atmo.Offset = 0.28
	atmo.Color = Color3.fromRGB(165, 222, 255)
	atmo.Decay = Color3.fromRGB(75, 140, 215)
	atmo.Glare = 0.22
	atmo.Haze = 0.55
	atmo.Parent = Lighting

	local bloom = Instance.new("BloomEffect")
	bloom.Intensity = 0.22
	bloom.Size = 20
	bloom.Threshold = 1.38
	bloom.Parent = Lighting

	local sunRays = Instance.new("SunRaysEffect")
	sunRays.Intensity = 0.08
	sunRays.Spread = 0.75
	sunRays.Parent = Lighting

	local cc = Instance.new("ColorCorrectionEffect")
	cc.Saturation = 0.22
	cc.Contrast = 0.10
	cc.TintColor = Color3.fromRGB(255, 252, 245)
	cc.Parent = Lighting

	-- Add crisp volumetric Clouds to Terrain
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if terrain then
		for _, c in ipairs(terrain:GetChildren()) do
			if c:IsA("Clouds") then
				c:Destroy()
			end
		end
		local clouds = Instance.new("Clouds")
		clouds.Cover = 0.52
		clouds.Density = 0.62
		clouds.Color = Color3.fromRGB(250, 253, 255)
		clouds.Parent = terrain
	end
end

--------------------------------------------------------------------------------
-- WORLD GENERATION (TROPICAL START ISLAND, 5-BIOME COURSE, SCENERY & FINISH)
--------------------------------------------------------------------------------
local function buildWorld()
	local defaultBaseplate = workspace:FindFirstChild("Baseplate")
	if defaultBaseplate then
		defaultBaseplate:Destroy()
	end
	for _, child in ipairs(workspace:GetChildren()) do
		if child:IsA("SpawnLocation") or child.Name == "TsunamiMap" or child.Name == "SpeedOrbs" or child.Name == "RivalBots" or child.Name == "ActiveTsunami" then
			child:Destroy()
		end
	end

	table.clear(FLOATING_PROPS)
	table.clear(ROTATING_PROPS)
	table.clear(BUNKER_BEACONS)
	table.clear(BOOST_PADS)

	local mapFolder = Instance.new("Folder")
	mapFolder.Name = "TsunamiMap"
	mapFolder.Parent = workspace

	-- 1. Vast Layered Tropical Ocean at Y = 0
	makePart({
		name = "OceanDeep",
		size = Vector3.new(2048, 4, 2048),
		position = Vector3.new(0, -3.5, -600),
		color = Color3.fromRGB(8, 72, 165),
		material = Enum.Material.SmoothPlastic,
		reflectance = 0.15,
		canCollide = true,
		castShadow = false,
		parent = mapFolder,
	})
	makePart({
		name = "OceanSurface",
		size = Vector3.new(2048, 0.4, 2048),
		position = Vector3.new(0, -0.2, -600),
		color = Color3.fromRGB(16, 155, 225),
		material = Enum.Material.Water,
		transparency = 0.18,
		reflectance = 0.35,
		canCollide = false,
		castShadow = false,
		parent = mapFolder,
	})
	makePart({
		name = "OceanShimmer",
		size = Vector3.new(2048, 0.12, 2048),
		position = Vector3.new(0, 0.12, -600),
		color = Color3.fromRGB(65, 215, 255),
		material = Enum.Material.Glass,
		transparency = 0.52,
		reflectance = 0.45,
		canCollide = false,
		castShadow = false,
		parent = mapFolder,
	})

	-- 2. Tropical Resort Spawn Island (centered at Z = 15, elevated wooden boardwalk + sandy beach surround!)
	local spawnFolder = Instance.new("Folder")
	spawnFolder.Name = "SpawnSafeZone"
	spawnFolder.Parent = mapFolder

	-- Lush sandy beach island skirt rising out of the ocean beneath Spawn
	makePart({
		name = "SpawnBeachBase",
		size = Vector3.new(124, 14, 96),
		position = Vector3.new(0, 6.5, 22),
		color = Color3.fromRGB(240, 212, 150),
		material = Enum.Material.Sand,
		canCollide = false,
		parent = spawnFolder,
	})
	makePart({
		name = "SpawnBeachTerrace",
		size = Vector3.new(96, 8, 74),
		position = Vector3.new(0, 15.5, 19),
		color = Color3.fromRGB(98, 205, 118),
		material = Enum.Material.Grass,
		canCollide = false,
		parent = spawnFolder,
	})
	-- Outer tropical boardwalk deck flanking the central runner pad
	makePart({
		name = "SpawnDeckWood",
		size = Vector3.new(76, 1.8, 54),
		position = Vector3.new(0, TRACK_Y - 0.1, 16),
		color = Color3.fromRGB(158, 108, 66),
		material = Enum.Material.WoodPlanks,
		parent = spawnFolder,
	})
	-- Main sleek central arena pad
	makePart({
		name = "SpawnPlatform",
		size = Vector3.new(48, 2, 40),
		position = Vector3.new(0, TRACK_Y, 15),
		color = Color3.fromRGB(28, 36, 54),
		material = Enum.Material.SmoothPlastic,
		parent = spawnFolder,
	})

	local greenNeon = Color3.fromRGB(45, 225, 130)
	local gateMetal = Color3.fromRGB(24, 34, 52)
	makePart({ name = "BorderBack", size = Vector3.new(48, 0.35, 0.8), position = Vector3.new(0, FLOOR_TOP_Y + 0.1, 34.6), color = greenNeon, material = Enum.Material.Neon, transparency = 0.15, canCollide = false, parent = spawnFolder })
	makePart({ name = "BorderFront", size = Vector3.new(48, 0.35, 0.8), position = Vector3.new(0, FLOOR_TOP_Y + 0.08, -4.6), color = greenNeon, material = Enum.Material.Neon, transparency = 0.15, canCollide = false, parent = spawnFolder })
	makePart({ name = "BorderLeft", size = Vector3.new(0.8, 0.35, 40), position = Vector3.new(-23.6, FLOOR_TOP_Y + 0.1, 15), color = greenNeon, material = Enum.Material.Neon, transparency = 0.15, canCollide = false, parent = spawnFolder })
	makePart({ name = "BorderRight", size = Vector3.new(0.8, 0.35, 40), position = Vector3.new(23.6, FLOOR_TOP_Y + 0.1, 15), color = greenNeon, material = Enum.Material.Neon, transparency = 0.15, canCollide = false, parent = spawnFolder })

	-- Subtle spawn pad ring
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
	makePart({ name = "SpawnPadRimN", size = Vector3.new(13.6, 0.14, 0.45), position = Vector3.new(0, FLOOR_TOP_Y + 0.06, 8.5), color = greenNeon, material = Enum.Material.Neon, transparency = 0.25, canCollide = false, parent = spawnFolder })
	makePart({ name = "SpawnPadRimS", size = Vector3.new(13.6, 0.14, 0.45), position = Vector3.new(0, FLOOR_TOP_Y + 0.06, 21.5), color = greenNeon, material = Enum.Material.Neon, transparency = 0.25, canCollide = false, parent = spawnFolder })
	makePart({ name = "SpawnPadRimW", size = Vector3.new(0.45, 0.14, 13.6), position = Vector3.new(-6.5, FLOOR_TOP_Y + 0.06, 15), color = greenNeon, material = Enum.Material.Neon, transparency = 0.25, canCollide = false, parent = spawnFolder })
	makePart({ name = "SpawnPadRimE", size = Vector3.new(0.45, 0.14, 13.6), position = Vector3.new(6.5, FLOOR_TOP_Y + 0.06, 15), color = greenNeon, material = Enum.Material.Neon, transparency = 0.25, canCollide = false, parent = spawnFolder })

	-- Real 3D Creator Store Tropical Props on Spawn Island!
	cloneAssetModel("PalmTree", CFrame.new(-31, FLOOR_TOP_Y - 0.5, 4) * CFrame.Angles(0, math.rad(25), 0), spawnFolder, 1.05)
	cloneAssetModel("PalmTree", CFrame.new(31, FLOOR_TOP_Y - 0.5, 4) * CFrame.Angles(0, math.rad(-135), 0), spawnFolder, 1.1)
	cloneAssetModel("PalmTree", CFrame.new(-32, FLOOR_TOP_Y - 0.5, 31) * CFrame.Angles(0, math.rad(75), 0), spawnFolder, 0.92)
	cloneAssetModel("PalmTree", CFrame.new(32, FLOOR_TOP_Y - 0.5, 31) * CFrame.Angles(0, math.rad(-45), 0), spawnFolder, 0.96)
	cloneAssetModel("BeachChairKit", CFrame.new(-30, FLOOR_TOP_Y - 0.1, 18) * CFrame.Angles(0, math.rad(90), 0), spawnFolder, 0.95)
	cloneAssetModel("BeachChairKit", CFrame.new(30, FLOOR_TOP_Y - 0.1, 18) * CFrame.Angles(0, math.rad(-90), 0), spawnFolder, 0.95)

	-- SpawnLocation at (0, 22, 15) facing -Z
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

	-- Start Gate Arch at Z = -5 (sleek metallic arch + crisp neon trim + clean centered sign)
	makePart({ name = "StartPostL", size = Vector3.new(2.4, 17, 2.4), position = Vector3.new(-21.2, FLOOR_TOP_Y + 8.5, -5), color = gateMetal, material = Enum.Material.Metal, canCollide = false, parent = spawnFolder })
	makePart({ name = "StartPostR", size = Vector3.new(2.4, 17, 2.4), position = Vector3.new(21.2, FLOOR_TOP_Y + 8.5, -5), color = gateMetal, material = Enum.Material.Metal, canCollide = false, parent = spawnFolder })
	makePart({ name = "StartAccentL", size = Vector3.new(0.45, 16.5, 0.45), position = Vector3.new(-19.9, FLOOR_TOP_Y + 8.5, -4.0), color = greenNeon, material = Enum.Material.Neon, transparency = 0.12, canCollide = false, parent = spawnFolder })
	makePart({ name = "StartAccentR", size = Vector3.new(0.45, 16.5, 0.45), position = Vector3.new(19.9, FLOOR_TOP_Y + 8.5, -4.0), color = greenNeon, material = Enum.Material.Neon, transparency = 0.12, canCollide = false, parent = spawnFolder })
	local startTop = makePart({ name = "StartBeam", size = Vector3.new(44.8, 2.4, 2.4), position = Vector3.new(0, FLOOR_TOP_Y + 17, -5), color = gateMetal, material = Enum.Material.Metal, canCollide = false, parent = spawnFolder })
	makePart({ name = "StartBeamGlow", size = Vector3.new(43.5, 0.4, 0.45), position = Vector3.new(0, FLOOR_TOP_Y + 15.8, -3.7), color = greenNeon, material = Enum.Material.Neon, transparency = 0.12, canCollide = false, parent = spawnFolder })
	-- SurfaceGui right on the beam so it never clips above the viewport!
	local startSignGui = Instance.new("SurfaceGui")
	startSignGui.Face = Enum.NormalId.Back
	startSignGui.LightInfluence = 0
	startSignGui.CanvasSize = Vector2.new(900, 120)
	startSignGui.Parent = startTop
	local startSignLbl = Instance.new("TextLabel")
	startSignLbl.Size = UDim2.fromScale(1, 1)
	startSignLbl.BackgroundTransparency = 1
	startSignLbl.Text = "⚡ +1 SPEED TSUNAMI ESCAPE  •  RUN FORWARD! ⚡"
	startSignLbl.TextColor3 = Color3.fromRGB(140, 255, 190)
	startSignLbl.Font = Enum.Font.FredokaOne
	startSignLbl.TextScaled = true
	startSignLbl.Parent = startSignGui

	-- Invisible Spawn Platform guardrails
	makePart({ name = "SpawnRailBack", size = Vector3.new(49, 24, 1), position = Vector3.new(0, FLOOR_TOP_Y + 12, 35.5), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, castShadow = false, parent = spawnFolder })
	makePart({ name = "SpawnRailLeft", size = Vector3.new(1, 24, 41), position = Vector3.new(-24.5, FLOOR_TOP_Y + 12, 15), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, castShadow = false, parent = spawnFolder })
	makePart({ name = "SpawnRailRight", size = Vector3.new(1, 24, 41), position = Vector3.new(24.5, FLOOR_TOP_Y + 12, 15), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, castShadow = false, parent = spawnFolder })
	makePart({ name = "SpawnShoulderL", size = Vector3.new(4.5, 24, 1), position = Vector3.new(-22.25, FLOOR_TOP_Y + 12, -5.5), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, castShadow = false, parent = spawnFolder })
	makePart({ name = "SpawnShoulderR", size = Vector3.new(4.5, 24, 1), position = Vector3.new(22.25, FLOOR_TOP_Y + 12, -5.5), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, castShadow = false, parent = spawnFolder })

	-- 3. Main Track: Sleek 5-Biome Keyboard Tile Bridge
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
		local richColor = tileColor:Lerp(Color3.fromRGB(22, 26, 40), if isEven then 0.28 else 0.48)

		makePart({
			name = "Tile_" .. tostring(idx),
			size = Vector3.new(TRACK_WIDTH, 2, len),
			position = Vector3.new(0, TRACK_Y, midZ),
			color = richColor,
			material = Enum.Material.SmoothPlastic,
			parent = trackFolder,
		})

		if isEven then
			makePart({
				name = "Fret_" .. tostring(idx),
				size = Vector3.new(TRACK_WIDTH - 2, 0.14, 0.55),
				position = Vector3.new(0, FLOOR_TOP_Y + 0.02, zStart),
				color = zone.accent,
				material = Enum.Material.Neon,
				transparency = 0.25,
				canCollide = false,
				castShadow = false,
				parent = trackFolder,
			})
		end

		makePart({
			name = "Dash_" .. tostring(idx),
			size = Vector3.new(0.95, 0.12, len * 0.45),
			position = Vector3.new(0, FLOOR_TOP_Y + 0.03, midZ),
			color = zone.accent,
			material = Enum.Material.Neon,
			transparency = 0.35,
			canCollide = false,
			castShadow = false,
			parent = trackFolder,
		})
	end

	buildTrackStrip(-5, -10, 0)
	stripIndex = 1
	for z = -10, -1190, -stripLength do
		buildTrackStrip(z, z - stripLength, stripIndex)
		stripIndex += 1
	end

	-- Sleek bridge curbs + glowing zone edge trim + roadside speed pylons & palm outriggers!
	for i, zone in ipairs(ZONES) do
		local zA = math.min(zone.startZ, -5)
		local zB = zone.endZ
		local len = math.abs(zB - zA)
		local midZ = (zA + zB) / 2
		for _, side in ipairs({ -1, 1 }) do
			makePart({
				name = "Curb_" .. i .. "_" .. side,
				size = Vector3.new(1.5, 2.3, len),
				position = Vector3.new(side * (TRACK_HALF_W + 0.5), TRACK_Y + 0.1, midZ),
				color = Color3.fromRGB(24, 32, 48),
				material = Enum.Material.Metal,
				canCollide = false,
				parent = trackFolder,
			})
			makePart({
				name = "NeonTrim_" .. i .. "_" .. side,
				size = Vector3.new(0.65, 0.35, len),
				position = Vector3.new(side * (TRACK_HALF_W - 0.32), FLOOR_TOP_Y + 0.16, midZ),
				color = zone.primary,
				material = Enum.Material.Neon,
				transparency = 0.15,
				canCollide = false,
				castShadow = false,
				parent = trackFolder,
			})
		end
	end

	-- Support pillars + glowing bridge pylons every 90 studs (gives huge speed sensation!)
	for z = -60, -1160, -90 do
		local nearBunker = false
		for _, bZ in ipairs(BUNKER_Z_POSITIONS) do
			if math.abs(z - bZ) < 26 then
				nearBunker = true
				break
			end
		end
		local zone = ZONES[getZoneIndexForZ(z)]
		for _, side in ipairs({ -1, 1 }) do
			makePart({
				name = "Pillar_" .. z .. "_" .. side,
				size = Vector3.new(4.2, TRACK_Y - 1, 4.2),
				position = Vector3.new(side * 16, (TRACK_Y - 1) / 2, z),
				color = Color3.fromRGB(26, 34, 52),
				material = Enum.Material.Concrete,
				canCollide = false,
				parent = trackFolder,
			})
			if not nearBunker then
				-- Stylish angled roadside pylon lamp
				local pylonX = side * (TRACK_HALF_W + 2.2)
				makePart({
					name = "PylonBase_" .. z .. "_" .. side,
					size = Vector3.new(1.2, 9.5, 1.2),
					cframe = CFrame.new(pylonX, FLOOR_TOP_Y + 4.5, z) * CFrame.Angles(0, 0, math.rad(-side * 12)),
					color = Color3.fromRGB(28, 36, 54),
					material = Enum.Material.Metal,
					canCollide = false,
					parent = trackFolder,
				})
				makePart({
					name = "PylonLight_" .. z .. "_" .. side,
					size = Vector3.new(0.55, 6.2, 0.55),
					cframe = CFrame.new(pylonX - side * 0.45, FLOOR_TOP_Y + 5.6, z) * CFrame.Angles(0, 0, math.rad(-side * 12)),
					color = zone.primary,
					material = Enum.Material.Neon,
					transparency = 0.1,
					canCollide = false,
					castShadow = false,
					parent = trackFolder,
				})
				-- Add occasional lush palm tree outrigger on tropical zones (Mint/Cyan/Gold)
				if z > -700 and ((math.abs(z) // 90) % 2 == 0) then
					makePart({
						name = "Planter_" .. z .. "_" .. side,
						size = Vector3.new(7, 2.2, 7),
						position = Vector3.new(side * (TRACK_HALF_W + 6.5), TRACK_Y - 0.4, z),
						color = Color3.fromRGB(228, 198, 138),
						material = Enum.Material.Sand,
						canCollide = false,
						parent = trackFolder,
					})
					cloneAssetModel(
						"PalmTree",
						CFrame.new(side * (TRACK_HALF_W + 6.5), FLOOR_TOP_Y - 0.5, z) * CFrame.Angles(0, math.rad(z * 1.7 + side * 40), 0),
						trackFolder,
						0.82
					)
				end
			end
		end
	end

	-- 4. TURBO SPEED BOOST PADS (>>> Glowing Chevron Boosters!)
	local padFolder = Instance.new("Folder")
	padFolder.Name = "TurboBoostPads"
	padFolder.Parent = mapFolder

	local boostZList = { -95, -215, -335, -455, -575, -695, -815, -935, -1055, -1140 }
	local boostLanes = { -9, 9, 0, -10, 10, 0, -8, 8, 0, 0 }
	for idx, bz in ipairs(boostZList) do
		local bx = boostLanes[idx] or 0
		local zone = ZONES[getZoneIndexForZ(bz)]
		local padPos = Vector3.new(bx, FLOOR_TOP_Y + 0.12, bz)

		local padBase = makePart({
			name = "TurboPad_" .. tostring(idx),
			size = Vector3.new(8.5, 0.25, 13),
			position = padPos,
			color = Color3.fromRGB(20, 28, 46),
			material = Enum.Material.Metal,
			canCollide = false,
			parent = padFolder,
		})
		-- Glowing neon frame + chevron bars
		makePart({ name = "PadRimL", size = Vector3.new(0.45, 0.3, 13.2), position = padPos + Vector3.new(-4.1, 0.05, 0), color = Color3.fromRGB(0, 245, 255), material = Enum.Material.Neon, canCollide = false, castShadow = false, parent = padFolder })
		makePart({ name = "PadRimR", size = Vector3.new(0.45, 0.3, 13.2), position = padPos + Vector3.new(4.1, 0.05, 0), color = Color3.fromRGB(0, 245, 255), material = Enum.Material.Neon, canCollide = false, castShadow = false, parent = padFolder })

		-- SurfaceGui with crisp glowing "▲▲▲ TURBO" chevrons facing up
		local sGui = Instance.new("SurfaceGui")
		sGui.Face = Enum.NormalId.Top
		sGui.LightInfluence = 0
		sGui.CanvasSize = Vector2.new(240, 360)
		sGui.Parent = padBase
		local chev = Instance.new("TextLabel")
		chev.Size = UDim2.fromScale(1, 1)
		chev.BackgroundTransparency = 1
		chev.Text = "▲\n▲\nTURBO"
		chev.TextColor3 = Color3.fromRGB(80, 255, 255)
		chev.Font = Enum.Font.FredokaOne
		chev.TextScaled = true
		chev.Parent = sGui

		-- Upward speed shimmer particles
		local padEmit = Instance.new("ParticleEmitter")
		padEmit.Texture = TEX_FLARE
		padEmit.Color = ColorSequence.new(Color3.fromRGB(0, 245, 255), Color3.fromRGB(255, 235, 80))
		padEmit.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(1, 0) })
		padEmit.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
		padEmit.Lifetime = NumberRange.new(0.45, 0.8)
		padEmit.Rate = 18
		padEmit.Speed = NumberRange.new(6, 12)
		padEmit.EmissionDirection = Enum.NormalId.Top
		padEmit.LightEmission = 1
		padEmit.Parent = padBase

		table.insert(BOOST_PADS, {
			id = idx,
			pos = padPos,
			color = Color3.fromRGB(0, 245, 255),
			zoneOrbValue = zone.orbValue,
		})
	end

	-- 5. Overhead Zone Arches (250m, 500m, 750m, 1000m, FINISH)
	local archFolder = Instance.new("Folder")
	archFolder.Name = "ZoneArches"
	archFolder.Parent = mapFolder

	for i, zone in ipairs(ZONES) do
		local isFinish = (zone.markerText == "FINISH")
		local archColor = if isFinish then Color3.fromRGB(255, 215, 50) else zone.primary
		local archHeight = if isFinish then 24 else 19
		local zPos = zone.markerZ

		makePart({ name = "ArchPostL_" .. i, size = Vector3.new(2.6, archHeight, 2.6), position = Vector3.new(-21.3, FLOOR_TOP_Y + archHeight / 2, zPos), color = gateMetal, material = Enum.Material.Metal, canCollide = false, parent = archFolder })
		makePart({ name = "ArchPostR_" .. i, size = Vector3.new(2.6, archHeight, 2.6), position = Vector3.new(21.3, FLOOR_TOP_Y + archHeight / 2, zPos), color = gateMetal, material = Enum.Material.Metal, canCollide = false, parent = archFolder })
		makePart({ name = "ArchGlowL_" .. i, size = Vector3.new(0.55, archHeight - 1, 0.55), position = Vector3.new(-19.9, FLOOR_TOP_Y + archHeight / 2, zPos + 1.1), color = archColor, material = Enum.Material.Neon, canCollide = false, castShadow = false, parent = archFolder })
		makePart({ name = "ArchGlowR_" .. i, size = Vector3.new(0.55, archHeight - 1, 0.55), position = Vector3.new(19.9, FLOOR_TOP_Y + archHeight / 2, zPos + 1.1), color = archColor, material = Enum.Material.Neon, canCollide = false, castShadow = false, parent = archFolder })
		local beam = makePart({ name = "ArchBeam_" .. i, size = Vector3.new(45.5, 3.2, 2.8), position = Vector3.new(0, FLOOR_TOP_Y + archHeight, zPos), color = gateMetal, material = Enum.Material.Metal, canCollide = false, parent = archFolder })
		makePart({ name = "ArchBeamGlow_" .. i, size = Vector3.new(44.5, 0.45, 0.5), position = Vector3.new(0, FLOOR_TOP_Y + archHeight - 1.5, zPos + 1.4), color = archColor, material = Enum.Material.Neon, canCollide = false, castShadow = false, parent = archFolder })

		local bannerText = if isFinish
			then "🏆 FINISH LINE — VICTORY ISLAND! 🏆"
			else (zone.markerText .. "  •  " .. ZONES[math.min(i + 1, #ZONES)].badge)
		local sGui = Instance.new("SurfaceGui")
		sGui.Face = Enum.NormalId.Back
		sGui.LightInfluence = 0
		sGui.CanvasSize = Vector2.new(900, 140)
		sGui.Parent = beam
		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.fromScale(1, 1)
		lbl.BackgroundTransparency = 1
		lbl.Text = bannerText
		lbl.TextColor3 = archColor:Lerp(Color3.new(1, 1, 1), 0.35)
		lbl.Font = Enum.Font.FredokaOne
		lbl.TextScaled = true
		lbl.Parent = sGui
	end

	-- 6. Epic Golden Victory Island at Finish (Z = -1200 to -1255)
	local finishFolder = Instance.new("Folder")
	finishFolder.Name = "FinishZone"
	finishFolder.Parent = mapFolder

	makePart({
		name = "FinishBeachBase",
		size = Vector3.new(130, 16, 105),
		position = Vector3.new(0, 7, -1230),
		color = Color3.fromRGB(248, 218, 145),
		material = Enum.Material.Sand,
		canCollide = false,
		parent = finishFolder,
	})
	makePart({
		name = "FinishPlatform",
		size = Vector3.new(56, 2, 48),
		position = Vector3.new(0, TRACK_Y, -1224),
		color = Color3.fromRGB(255, 200, 42),
		material = Enum.Material.Marble,
		parent = finishFolder,
	})
	makePart({
		name = "FinishPadNeon",
		size = Vector3.new(40, 0.2, 10),
		position = Vector3.new(0, FLOOR_TOP_Y + 0.06, -1195),
		color = Color3.fromRGB(255, 230, 80),
		material = Enum.Material.Neon,
		transparency = 0.12,
		canCollide = false,
		castShadow = false,
		parent = finishFolder,
	})
	-- Golden Trophy Pedestal + Spinning Creator Store Golden Trophy Statue + Treasure Chests + Victory Fireworks!
	local pedestal = makePart({
		name = "TrophyPedestal",
		size = Vector3.new(14, 3.5, 14),
		position = Vector3.new(0, FLOOR_TOP_Y + 1.75, -1224),
		color = Color3.fromRGB(245, 240, 225),
		material = Enum.Material.Marble,
		parent = finishFolder,
	})
	local trophyPivot = CFrame.new(0, FLOOR_TOP_Y + 3.5, -1224)
	local trophy = cloneAssetModel("GoldenTrophy", trophyPivot, finishFolder, 1.35)
	if trophy then
		table.insert(ROTATING_PROPS, { model = trophy, pivot = trophyPivot, speed = 0.7 })
	end
	-- Victory celebration sparkles rising from trophy pedestal
	local winEmit = Instance.new("ParticleEmitter")
	winEmit.Texture = TEX_STAR
	winEmit.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 235, 80)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(80, 255, 210)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 95, 220)),
	})
	winEmit.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.5), NumberSequenceKeypoint.new(1, 0) })
	winEmit.Lifetime = NumberRange.new(1.5, 2.6)
	winEmit.Rate = 24
	winEmit.Speed = NumberRange.new(12, 22)
	winEmit.SpreadAngle = Vector2.new(35, 35)
	winEmit.LightEmission = 1
	winEmit.Parent = pedestal

	cloneAssetModel("TreasureChest", CFrame.new(-16, FLOOR_TOP_Y, -1222) * CFrame.Angles(0, math.rad(35), 0), finishFolder, 0.9)
	cloneAssetModel("TreasureChest", CFrame.new(16, FLOOR_TOP_Y, -1222) * CFrame.Angles(0, math.rad(-35), 0), finishFolder, 0.9)
	cloneAssetModel("PalmTree", CFrame.new(-32, FLOOR_TOP_Y - 1, -1214) * CFrame.Angles(0, math.rad(20), 0), finishFolder, 1.15)
	cloneAssetModel("PalmTree", CFrame.new(32, FLOOR_TOP_Y - 1, -1214) * CFrame.Angles(0, math.rad(-140), 0), finishFolder, 1.15)
	cloneAssetModel("PalmTree", CFrame.new(-28, FLOOR_TOP_Y - 1, -1242) * CFrame.Angles(0, math.rad(110), 0), finishFolder, 1.05)
	cloneAssetModel("PalmTree", CFrame.new(28, FLOOR_TOP_Y - 1, -1242) * CFrame.Angles(0, math.rad(-70), 0), finishFolder, 1.05)

	makePart({ name = "FinishRailBack", size = Vector3.new(57, 24, 1), position = Vector3.new(0, FLOOR_TOP_Y + 12, -1248.5), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, castShadow = false, parent = finishFolder })
	makePart({ name = "FinishRailL", size = Vector3.new(1, 24, 49), position = Vector3.new(-28.5, FLOOR_TOP_Y + 12, -1224), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, castShadow = false, parent = finishFolder })
	makePart({ name = "FinishRailR", size = Vector3.new(1, 24, 49), position = Vector3.new(28.5, FLOOR_TOP_Y + 12, -1224), color = Color3.new(1, 1, 1), transparency = 1, canCollide = true, castShadow = false, parent = finishFolder })

	-- 7. Scenic Archipelago Backdrop (5 Handcrafted Blender Islands + Lighthouse + Yachts + Erupting Volcano!)
	local sceneryFolder = Instance.new("Folder")
	sceneryFolder.Name = "OceanScenery"
	sceneryFolder.Parent = mapFolder

	local islandPlacements = {
		{ tpl = "Island_1", pos = Vector3.new(-240, -2, -140), yaw = 25, scale = 1.0 },
		{ tpl = "Island_2", pos = Vector3.new(260, -2, -320), yaw = -40, scale = 1.05 },
		{ tpl = "Island_3", pos = Vector3.new(-275, -2, -560), yaw = 70, scale = 1.0 },
		{ tpl = "Island_4", pos = Vector3.new(265, -2, -790), yaw = -110, scale = 1.0 },
		{ tpl = "Island_5", pos = Vector3.new(-255, -2, -1040), yaw = 145, scale = 1.0 },
	}
	for _, item in ipairs(islandPlacements) do
		cloneAssetModel(item.tpl, CFrame.new(item.pos) * CFrame.Angles(0, math.rad(item.yaw), 0), sceneryFolder, item.scale)
	end

	-- Iconic Coastal Lighthouse on rocky pedestal near Cyan Reef
	makePart({
		name = "LighthouseRock",
		size = Vector3.new(44, 14, 44),
		position = Vector3.new(-82, 4, -310),
		color = Color3.fromRGB(92, 98, 110),
		material = Enum.Material.Rock,
		canCollide = false,
		parent = sceneryFolder,
	})
	cloneAssetModel("Lighthouse", CFrame.new(-82, 10, -310) * CFrame.Angles(0, math.rad(35), 0), sceneryFolder, 0.92)

	-- Looming Crimson Volcano near the end of the track with rising smoke & lava sparks!
	-- Looming Stylized Crimson Volcano beside the Finish Zone with glowing lava rivers & erupting smoke!
	local volCenter = Vector3.new(210, 0, -1120)
	local volModel = Instance.new("Model")
	volModel.Name = "CrimsonVolcano"
	volModel.Parent = sceneryFolder
	-- Layered terraced volcanic cone (lightweight, crisp low-poly silhouette)
	local volLayers = {
		{ r = 135, h = 24, y = 10, col = Color3.fromRGB(52, 42, 48) },
		{ r = 108, h = 26, y = 32, col = Color3.fromRGB(46, 36, 42) },
		{ r = 82, h = 28, y = 56, col = Color3.fromRGB(40, 30, 36) },
		{ r = 56, h = 26, y = 80, col = Color3.fromRGB(36, 26, 32) },
		{ r = 36, h = 18, y = 98, col = Color3.fromRGB(48, 28, 30) },
	}
	for li, lay in ipairs(volLayers) do
		makePart({
			name = "VolLayer_" .. tostring(li),
			size = Vector3.new(lay.h, lay.r * 2, lay.r * 2),
			cframe = CFrame.new(volCenter.X, lay.y, volCenter.Z) * CFrame.Angles(0, 0, math.rad(90)),
			color = lay.col,
			material = Enum.Material.Rock,
			shape = Enum.PartType.Cylinder,
			canCollide = false,
			parent = volModel,
		})
	end
	-- Glowing magma fissures hugging each volcanic terrace cleanly
	local magmaRings = {
		{ r = 109, y = 26, h = 2.5 },
		{ r = 83, y = 49, h = 2.5 },
		{ r = 57, y = 73, h = 2.8 },
		{ r = 37, y = 94, h = 3.2 },
	}
	for mi, mr in ipairs(magmaRings) do
		makePart({
			name = "MagmaRing_" .. tostring(mi),
			size = Vector3.new(mr.h, mr.r * 2, mr.r * 2),
			cframe = CFrame.new(volCenter.X, mr.y, volCenter.Z) * CFrame.Angles(0, 0, math.rad(90)),
			color = Color3.fromRGB(255, 78, 22),
			material = Enum.Material.Neon,
			shape = Enum.PartType.Cylinder,
			canCollide = false,
			castShadow = false,
			parent = volModel,
		})
	end
	local volcanoVent = makePart({
		name = "VolcanoVent",
		size = Vector3.new(6, 54, 54),
		cframe = CFrame.new(volCenter.X, 108, volCenter.Z) * CFrame.Angles(0, 0, math.rad(90)),
		color = Color3.fromRGB(255, 85, 25),
		material = Enum.Material.Neon,
		shape = Enum.PartType.Cylinder,
		canCollide = false,
		castShadow = false,
		parent = volModel,
	})
	local lavaEmit = Instance.new("ParticleEmitter")
	lavaEmit.Texture = TEX_WATER_FOAM
	lavaEmit.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 115, 35)),
		ColorSequenceKeypoint.new(0.45, Color3.fromRGB(70, 58, 65)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(35, 35, 42)),
	})
	lavaEmit.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 14), NumberSequenceKeypoint.new(1, 46) })
	lavaEmit.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 1) })
	lavaEmit.Lifetime = NumberRange.new(4, 6.5)
	lavaEmit.Rate = 12
	lavaEmit.Speed = NumberRange.new(22, 34)
	lavaEmit.SpreadAngle = Vector2.new(18, 18)
	lavaEmit.Parent = volcanoVent

	-- Gently bobbing Stylized Sailing Yachts & Sloops flanking the course!
	local boatPlacements = {
		{ tpl = "SailingYacht", pos = Vector3.new(72, -1.2, -90), yaw = -35, scale = 1.05 },
		{ tpl = "StylizedSloop", pos = Vector3.new(-68, -1.2, -210), yaw = 22, scale = 1.0 },
		{ tpl = "SailingYacht", pos = Vector3.new(88, -1.2, -480), yaw = -145, scale = 1.15 },
		{ tpl = "StylizedSloop", pos = Vector3.new(-76, -1.2, -740), yaw = 50, scale = 1.05 },
		{ tpl = "SailingYacht", pos = Vector3.new(78, -1.2, -960), yaw = -65, scale = 1.1 },
	}
	for i, bp in ipairs(boatPlacements) do
		local cf = CFrame.new(bp.pos) * CFrame.Angles(0, math.rad(bp.yaw), 0)
		local m = cloneAssetModel(bp.tpl, cf, sceneryFolder, bp.scale)
		if m then
			table.insert(FLOATING_PROPS, {
				model = m,
				baseCF = cf,
				phase = i * 1.4,
				bobAmp = 0.85,
				rollAmp = math.rad(2.6),
			})
		end
	end

	-- 8. Safe Bunkers every 180 studs (Upgraded Sci-Fi Coastal Shelter with Energy Door & Beacon!)
	local bunkerFolder = Instance.new("Folder")
	bunkerFolder.Name = "SafeBunkers"
	bunkerFolder.Parent = mapFolder
	table.clear(SAFE_BUNKERS)

	local bunkerNeon = Color3.fromRGB(40, 240, 125)
	local bunkerWallColor = Color3.fromRGB(28, 38, 54)
	local bunkerHeight = 14

	for idx, bZ in ipairs(BUNKER_Z_POSITIONS) do
		for _, side in ipairs({ -1, 1 }) do
			local centerX = side * (TRACK_HALF_W + BUNKER_WIDTH / 2)
			local entranceX = side * TRACK_HALF_W
			local outerX = side * (TRACK_HALF_W + BUNKER_WIDTH + 0.5)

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
				material = Enum.Material.DiamondPlate,
				parent = bunkerFolder,
			})
			makePart({
				name = "BunkerGlow_" .. idx .. "_" .. side,
				size = Vector3.new(BUNKER_WIDTH - 2, 0.14, BUNKER_Z_SPAN - 2),
				position = Vector3.new(centerX, FLOOR_TOP_Y + 0.05, bZ),
				color = bunkerNeon,
				material = Enum.Material.Neon,
				transparency = 0.45,
				canCollide = false,
				castShadow = false,
				parent = bunkerFolder,
			})

			-- Reinforced metal walls + glass skylight roof
			makePart({ name = "BunkerOuterWall", size = Vector3.new(1.2, bunkerHeight, BUNKER_Z_SPAN + 1), position = Vector3.new(outerX, FLOOR_TOP_Y + bunkerHeight / 2, bZ), color = bunkerWallColor, material = Enum.Material.Metal, parent = bunkerFolder })
			makePart({ name = "BunkerWallFront", size = Vector3.new(BUNKER_WIDTH, bunkerHeight, 1.2), position = Vector3.new(centerX, FLOOR_TOP_Y + bunkerHeight / 2, bZ + BUNKER_HALF_Z + 0.5), color = bunkerWallColor, material = Enum.Material.Metal, parent = bunkerFolder })
			makePart({ name = "BunkerWallBack", size = Vector3.new(BUNKER_WIDTH, bunkerHeight, 1.2), position = Vector3.new(centerX, FLOOR_TOP_Y + bunkerHeight / 2, bZ - BUNKER_HALF_Z - 0.5), color = bunkerWallColor, material = Enum.Material.Metal, parent = bunkerFolder })
			makePart({ name = "BunkerRoof", size = Vector3.new(BUNKER_WIDTH + 1.8, 1.2, BUNKER_Z_SPAN + 2.2), position = Vector3.new(centerX, FLOOR_TOP_Y + bunkerHeight + 0.6, bZ), color = Color3.fromRGB(22, 34, 52), material = Enum.Material.Glass, transparency = 0.25, parent = bunkerFolder })

			-- Translucent green Forcefield Energy Shield doorway (CanCollide = false!)
			makePart({
				name = "EnergyShield",
				size = Vector3.new(0.25, bunkerHeight - 1, BUNKER_Z_SPAN - 1.6),
				position = Vector3.new(entranceX, FLOOR_TOP_Y + bunkerHeight / 2, bZ),
				color = bunkerNeon,
				material = Enum.Material.ForceField,
				transparency = 0.35,
				canCollide = false,
				castShadow = false,
				parent = bunkerFolder,
			})

			-- Roof safety beacon dome (pulses brighter during tsunami!)
			local beacon = makePart({
				name = "BunkerBeacon",
				size = Vector3.new(2.2, 2.2, 2.2),
				position = Vector3.new(centerX, FLOOR_TOP_Y + bunkerHeight + 2.1, bZ),
				color = bunkerNeon,
				material = Enum.Material.Neon,
				shape = Enum.PartType.Ball,
				canCollide = false,
				castShadow = false,
				parent = bunkerFolder,
			})
			table.insert(BUNKER_BEACONS, beacon)

			-- Sleek doorway frame
			makePart({ name = "ArchPostA", size = Vector3.new(1.2, bunkerHeight, 1.2), position = Vector3.new(entranceX, FLOOR_TOP_Y + bunkerHeight / 2, bZ + BUNKER_HALF_Z - 0.6), color = bunkerNeon, material = Enum.Material.Neon, transparency = 0.15, canCollide = false, parent = bunkerFolder })
			makePart({ name = "ArchPostB", size = Vector3.new(1.2, bunkerHeight, 1.2), position = Vector3.new(entranceX, FLOOR_TOP_Y + bunkerHeight / 2, bZ - BUNKER_HALF_Z + 0.6), color = bunkerNeon, material = Enum.Material.Neon, transparency = 0.15, canCollide = false, parent = bunkerFolder })
			local topBeam = makePart({ name = "ArchTop", size = Vector3.new(1.4, 1.5, BUNKER_Z_SPAN), position = Vector3.new(entranceX, FLOOR_TOP_Y + bunkerHeight, bZ), color = bunkerNeon, material = Enum.Material.Neon, transparency = 0.15, canCollide = false, parent = bunkerFolder })
			makeBillboard(topBeam, "🛡️ SAFE BUNKER", bunkerNeon, Vector2.new(15, 3.6), Vector3.new(0, 3.0, 0), 280)
		end
	end

	-- 9. Invisible Side Guardrails with clean gaps ONLY at Safe Bunkers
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
					castShadow = false,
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
				castShadow = false,
				parent = railFolder,
			})
		end
	end

	buildRailSide(-20.5)
	buildRailSide(20.5)
end

--------------------------------------------------------------------------------
-- COLLECTIBLE SPEED ORBS + 3D SUPER STAR ORBS (PER-PLAYER COOLDOWN)
--------------------------------------------------------------------------------
local function buildSpeedOrbs()
	local orbFolder = Instance.new("Folder")
	orbFolder.Name = "SpeedOrbs"
	orbFolder.Parent = workspace
	table.clear(SPEED_ORBS)

	local laneOffsets = { 0, -7, 7, 0, -10, 10, 0 }
	local orbIdx = 0

	-- Look up StarMesh BasePart inside AssetTemplates for Super Star Orbs
	local templates = assetTemplates or (ReplicatedStorage:FindFirstChild("AssetTemplates") :: Folder?)
	local starTemplateModel = if templates then templates:FindFirstChild("StarMesh") else nil
	local starTemplatePart: BasePart? = nil
	if starTemplateModel then
		starTemplatePart = starTemplateModel:FindFirstChildWhichIsA("BasePart", true)
	end

	for z = -35, -1165, -28 do
		orbIdx += 1
		local zone = ZONES[getZoneIndexForZ(z)]
		local isSuper = (orbIdx % 5 == 0)
		local xOffset = laneOffsets[((orbIdx - 1) % #laneOffsets) + 1]
		local basePos = Vector3.new(xOffset, FLOOR_TOP_Y + (if isSuper then 3.8 else 3.2), z)

		local orbValue = if isSuper then (zone.orbValue * 3) else zone.orbValue
		local orbSize = if isSuper then 4.2 elseif zone.orbValue >= 40 then 3.5 elseif zone.orbValue >= 15 then 3.0 else 2.6
		local orbColor = if isSuper
			then Color3.fromRGB(255, 225, 45)
			elseif zone.orbValue >= 40 then Color3.fromRGB(255, 85, 225)
			elseif zone.orbValue >= 15 then Color3.fromRGB(255, 215, 50)
			else Color3.fromRGB(65, 255, 195)

		local orbPart: BasePart
		if isSuper and starTemplatePart then
			local clonedStar = starTemplatePart:Clone()
			clonedStar.Name = "SpeedOrb_" .. tostring(orbIdx)
			clonedStar.Color = orbColor
			clonedStar.Material = Enum.Material.Neon
			clonedStar.Anchored = true
			clonedStar.CanCollide = false
			clonedStar.CastShadow = false
			clonedStar.CFrame = CFrame.new(basePos)
			clonedStar.Parent = orbFolder
			orbPart = clonedStar
		else
			orbPart = makePart({
				name = "SpeedOrb_" .. tostring(orbIdx),
				size = Vector3.new(orbSize, orbSize, orbSize),
				position = basePos,
				color = orbColor,
				material = Enum.Material.Neon,
				shape = Enum.PartType.Ball,
				canCollide = false,
				castShadow = false,
				parent = orbFolder,
			})
		end
		orbPart:SetAttribute("OrbId", orbIdx)

		local ringPart = makePart({
			name = "OrbHalo_" .. tostring(orbIdx),
			size = Vector3.new(0.22, orbSize * 1.48, orbSize * 1.48),
			position = basePos,
			color = if isSuper then Color3.fromRGB(255, 245, 165) else Color3.fromRGB(255, 255, 255),
			material = Enum.Material.Neon,
			transparency = 0.3,
			shape = Enum.PartType.Cylinder,
			canCollide = false,
			castShadow = false,
			parent = orbFolder,
		})
		ringPart:SetAttribute("OrbId", orbIdx)

		local light = Instance.new("PointLight")
		light.Color = orbColor
		light.Range = if isSuper then 22 else 14
		light.Brightness = if isSuper then 2.4 else 1.6
		light.Parent = orbPart

		-- Sparkle particles on orbs (extra dense golden stars on Super Orbs!)
		local spark = Instance.new("ParticleEmitter")
		spark.Texture = if isSuper then TEX_STAR else TEX_SHINE
		spark.Color = ColorSequence.new(orbColor, Color3.new(1, 1, 1))
		spark.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, if isSuper then 1.0 else 0.55), NumberSequenceKeypoint.new(1, 0) })
		spark.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
		spark.Lifetime = NumberRange.new(0.45, 0.85)
		spark.Rate = if isSuper then 16 else 5
		spark.Speed = NumberRange.new(1.5, 4.5)
		spark.SpreadAngle = Vector2.new(180, 180)
		spark.LightEmission = 1
		spark.Parent = orbPart

		local labelText = if isSuper then ("★ +" .. tostring(orbValue)) else ("+" .. tostring(orbValue))
		local bb = makeBillboard(orbPart, labelText, orbColor, if isSuper then Vector2.new(7.2, 3.2) else Vector2.new(5.5, 2.6), Vector3.new(0, if isSuper then 3.2 else 2.7, 0), 160)

		table.insert(SPEED_ORBS, {
			id = orbIdx,
			isSuper = isSuper,
			part = orbPart,
			ring = ringPart,
			light = light,
			billboard = bb,
			basePos = basePos,
			baseValue = orbValue,
			color = orbColor,
			phase = orbIdx * 0.65,
		})
	end
end

--------------------------------------------------------------------------------
-- CHARACTER VFX (SPEED SPARKS, COLLECT BURST & REBIRTH GLOWING TRAIL)
--------------------------------------------------------------------------------
local function attachCharacterVFX(character: Model, state: PlayerState)
	local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end

	for _, name in ipairs({ "SpeedSparks", "CollectBurst" }) do
		local old = hrp:FindFirstChild(name)
		if old then
			old:Destroy()
		end
	end

	local speedEmit = Instance.new("ParticleEmitter")
	speedEmit.Name = "SpeedSparks"
	speedEmit.Texture = TEX_FLARE
	speedEmit.Color = ColorSequence.new(Color3.fromRGB(90, 255, 220), Color3.fromRGB(0, 210, 255))
	speedEmit.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.65), NumberSequenceKeypoint.new(1, 0) })
	speedEmit.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) })
	speedEmit.Lifetime = NumberRange.new(0.25, 0.45)
	speedEmit.Rate = 0
	speedEmit.Speed = NumberRange.new(3, 8)
	speedEmit.SpreadAngle = Vector2.new(45, 45)
	speedEmit.LightEmission = 1
	speedEmit.Parent = hrp

	local burstEmit = Instance.new("ParticleEmitter")
	burstEmit.Name = "CollectBurst"
	burstEmit.Texture = TEX_STAR
	burstEmit.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.15), NumberSequenceKeypoint.new(1, 0) })
	burstEmit.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
	burstEmit.Lifetime = NumberRange.new(0.35, 0.7)
	burstEmit.Rate = 0
	burstEmit.Speed = NumberRange.new(10, 20)
	burstEmit.SpreadAngle = Vector2.new(180, 180)
	burstEmit.LightEmission = 1
	burstEmit.Parent = hrp

	state.speedEmitter = speedEmit
	state.burstEmitter = burstEmit
end

local function emitCharacterBurst(state: PlayerState, color: Color3, count: number)
	local b = state.burstEmitter
	if b and b.Parent then
		b.Color = ColorSequence.new(color, Color3.new(1, 1, 1))
		b:Emit(count)
	end
end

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
	trail.Lifetime = math.clamp(0.48 + rebirthCount * 0.08, 0.52, 1.15)
	trail.MinLength = 0.1
	trail.WidthScale = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.1),
		NumberSequenceKeypoint.new(1, 0),
	})
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.06),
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
	state.boostUntil = 0
	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.AssemblyAngularVelocity = Vector3.zero
	hrp.CFrame = CFrame.new(SPAWN_POS)
	state.lastPos = SPAWN_POS
	humanoid.WalkSpeed = getWalkSpeedForScore(state.speed.Value)

	attachCharacterVFX(character, state)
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
		padCooldowns = {},
		boostUntil = 0,
		comboCount = 0,
		comboExpiresAt = 0,
		dataLoaded = false,
		isReady = isPlayerConnected(player),
		speedEmitter = nil,
		burstEmitter = nil,
	}
	playerStates[player] = state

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
	state.comboCount = 0

	local char = player.Character
	local colorIdx = math.clamp(state.rebirths.Value, 1, #REBIRTH_TRAIL_COLORS)
	local trailColor = REBIRTH_TRAIL_COLORS[colorIdx]
	if char then
		applyRebirthTrail(char, state.rebirths.Value)
		emitCharacterBurst(state, trailColor, 36)
	end

	GameEvent:FireClient(player, "Rebirth", {
		newRebirths = state.rebirths.Value,
		multiplier = 1 + state.rebirths.Value,
		trailColor = trailColor,
	})

	task.spawn(savePlayerData, player, state)
end)

--------------------------------------------------------------------------------
-- DRAMATIC FOAMING MULTI-LAYER TSUNAMI WAVE SYSTEM
--------------------------------------------------------------------------------
type ActiveWave = {
	waveType: WaveType,
	model: Model,
	mainWall: Part,
	innerWall: Part,
	curlLip: Part,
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
		size = Vector3.new(46, h, 18),
		position = Vector3.new(0, baseY + h / 2 - 1, TSUNAMI_START_Z),
		color = waveType.color,
		material = Enum.Material.Glass,
		transparency = 0.24,
		reflectance = 0.25,
		canCollide = false,
		castShadow = false,
		parent = model,
	})

	local innerWall = makePart({
		name = "WaterCore",
		size = Vector3.new(43, h * 0.84, 11),
		position = Vector3.new(0, baseY + h * 0.42, TSUNAMI_START_Z),
		color = waveType.innerColor,
		material = Enum.Material.Neon,
		transparency = 0.42,
		canCollide = false,
		castShadow = false,
		parent = model,
	})

	-- Dramatic forward-curling wave lip
	local curlLip = makePart({
		name = "CurlLip",
		size = Vector3.new(46.5, h * 0.34, 13),
		cframe = CFrame.new(0, baseY + h * 0.88, TSUNAMI_START_Z + 8.5) * CFrame.Angles(math.rad(-38), 0, 0),
		color = waveType.innerColor,
		material = Enum.Material.Glass,
		transparency = 0.2,
		canCollide = false,
		castShadow = false,
		parent = model,
	})

	local foamCrest = makePart({
		name = "FoamCrest",
		size = Vector3.new(47.5, 5.8, 12.5),
		cframe = CFrame.new(0, baseY + h - 0.3, TSUNAMI_START_Z + 9.2) * CFrame.Angles(math.rad(-32), 0, 0),
		color = Color3.fromRGB(245, 253, 255),
		material = Enum.Material.Neon,
		transparency = 0.08,
		canCollide = false,
		castShadow = false,
		parent = model,
	})

	local baseFoam = makePart({
		name = "BaseSpray",
		size = Vector3.new(47, 3.8, 9),
		position = Vector3.new(0, baseY + 1.6, TSUNAMI_START_Z + 10.5),
		color = Color3.fromRGB(235, 250, 255),
		material = Enum.Material.Neon,
		transparency = 0.14,
		canCollide = false,
		castShadow = false,
		parent = model,
	})

	-- Multi-layer dense Tsunami ParticleEmitters (Crest Foam, Base Splash Mist, Energy Droplets)
	local crestFoamEmit = Instance.new("ParticleEmitter")
	crestFoamEmit.Texture = TEX_WATER_FOAM
	crestFoamEmit.Color = ColorSequence.new(Color3.fromRGB(245, 253, 255), waveType.innerColor)
	crestFoamEmit.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 4.5), NumberSequenceKeypoint.new(0.6, 8.5), NumberSequenceKeypoint.new(1, 2) })
	crestFoamEmit.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) })
	crestFoamEmit.Lifetime = NumberRange.new(0.55, 1.05)
	crestFoamEmit.Rate = 85
	crestFoamEmit.Speed = NumberRange.new(14, 28)
	crestFoamEmit.SpreadAngle = Vector2.new(40, 25)
	crestFoamEmit.EmissionDirection = Enum.NormalId.Top
	crestFoamEmit.Parent = foamCrest

	local baseSplashEmit = Instance.new("ParticleEmitter")
	baseSplashEmit.Texture = TEX_WATER_SPLASH
	baseSplashEmit.Color = ColorSequence.new(Color3.new(1, 1, 1), waveType.color)
	baseSplashEmit.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 3.5), NumberSequenceKeypoint.new(0.5, 7.5), NumberSequenceKeypoint.new(1, 1.5) })
	baseSplashEmit.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	baseSplashEmit.Lifetime = NumberRange.new(0.4, 0.85)
	baseSplashEmit.Rate = 75
	baseSplashEmit.Speed = NumberRange.new(12, 26)
	baseSplashEmit.SpreadAngle = Vector2.new(55, 35)
	baseSplashEmit.EmissionDirection = Enum.NormalId.Back
	baseSplashEmit.Parent = baseFoam

	local sparkEmit = Instance.new("ParticleEmitter")
	sparkEmit.Texture = TEX_FLARE
	sparkEmit.Color = ColorSequence.new(waveType.innerColor, Color3.new(1, 1, 1))
	sparkEmit.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.6), NumberSequenceKeypoint.new(1, 0) })
	sparkEmit.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	sparkEmit.Lifetime = NumberRange.new(0.4, 0.75)
	sparkEmit.Rate = 45
	sparkEmit.Speed = NumberRange.new(8, 22)
	sparkEmit.SpreadAngle = Vector2.new(60, 60)
	sparkEmit.LightEmission = 1
	sparkEmit.Parent = mainWall

	local light = Instance.new("PointLight")
	light.Color = waveType.color
	light.Range = 60
	light.Brightness = 2.8
	light.Parent = mainWall

	return {
		waveType = waveType,
		model = model,
		mainWall = mainWall,
		innerWall = innerWall,
		curlLip = curlLip,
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
	local bob = math.sin(elapsedClock * 7.5) * 0.7

	wave.mainWall.CFrame = CFrame.new(0, baseY + h / 2 - 1, z)
	wave.innerWall.CFrame = CFrame.new(0, baseY + h * 0.42 + bob * 0.5, z)
	wave.curlLip.CFrame = CFrame.new(0, baseY + h * 0.88 + bob * 0.8, z + 8.5) * CFrame.Angles(math.rad(-38 + math.sin(elapsedClock * 5) * 4), 0, 0)
	wave.foamCrest.CFrame = CFrame.new(0, baseY + h - 0.3 + bob, z + 9.2) * CFrame.Angles(math.rad(-32 + math.sin(elapsedClock * 6) * 5), 0, 0)
	wave.baseFoam.CFrame = CFrame.new(0, baseY + 1.6 + math.abs(bob) * 0.45, z + 10.5)
end

local function sweepPlayer(player: Player, state: PlayerState, _hrp: BasePart, humanoid: Humanoid, waveType: WaveType)
	state.isSwept = true
	state.sweepToken += 1
	state.comboCount = 0
	state.boostUntil = 0
	local myToken = state.sweepToken
	humanoid.PlatformStand = true

	emitCharacterBurst(state, waveType.innerColor, 26)

	GameEvent:FireClient(player, "TsunamiHit", {
		waveName = waveType.name,
		waveColor = waveType.color,
		recoveryTime = SWEEP_RECOVERY_TIME,
	})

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
-- STYLIZED CYBER-RUNNER RIVAL BOTS (VISOR, JETPACK, SPEED TRAIL & 2-PHASE BUNKER AI)
--------------------------------------------------------------------------------
type RivalBot = {
	name: string,
	model: Model,
	head: Part,
	visor: Part,
	torso: Part,
	pack: Part,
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
	mode: string,
	bunkerPhase: string,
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
		{ name = "⚡ Zoom", torso = Color3.fromRGB(0, 235, 175), limb = Color3.fromRGB(24, 38, 56), startX = -10, speed = 34, smart = 0.72 },
		{ name = "🌊 Turbo", torso = Color3.fromRGB(0, 195, 255), limb = Color3.fromRGB(26, 34, 60), startX = -3.5, speed = 42, smart = 0.65 },
		{ name = "☀️ Blaze", torso = Color3.fromRGB(255, 195, 35), limb = Color3.fromRGB(48, 36, 24), startX = 4.5, speed = 38, smart = 0.58 },
		{ name = "🚀 Nova", torso = Color3.fromRGB(245, 70, 215), limb = Color3.fromRGB(46, 24, 54), startX = 11, speed = 48, smart = 0.78 },
	}

	for i, spec in ipairs(specs) do
		local m = Instance.new("Model")
		m.Name = spec.name
		m.Parent = botFolder

		local head = makePart({ name = "Head", size = Vector3.new(1.5, 1.5, 1.5), color = Color3.fromRGB(255, 225, 185), material = Enum.Material.SmoothPlastic, canCollide = false, parent = m })
		local visor = makePart({ name = "Visor", size = Vector3.new(1.55, 0.45, 0.65), color = spec.torso, material = Enum.Material.Neon, canCollide = false, castShadow = false, parent = m })
		local torso = makePart({ name = "Torso", size = Vector3.new(2.0, 2.2, 1.1), color = spec.limb, material = Enum.Material.SmoothPlastic, canCollide = false, parent = m })
		local pack = makePart({ name = "Jetpack", size = Vector3.new(1.3, 1.5, 0.65), color = spec.torso, material = Enum.Material.Neon, canCollide = false, castShadow = false, parent = m })
		local lArm = makePart({ name = "LeftArm", size = Vector3.new(0.85, 2.0, 0.85), color = spec.limb, material = Enum.Material.SmoothPlastic, canCollide = false, parent = m })
		local rArm = makePart({ name = "RightArm", size = Vector3.new(0.85, 2.0, 0.85), color = spec.limb, material = Enum.Material.SmoothPlastic, canCollide = false, parent = m })
		local lLeg = makePart({ name = "LeftLeg", size = Vector3.new(0.9, 2.1, 0.9), color = spec.limb, material = Enum.Material.SmoothPlastic, canCollide = false, parent = m })
		local rLeg = makePart({ name = "RightLeg", size = Vector3.new(0.9, 2.1, 0.9), color = spec.limb, material = Enum.Material.SmoothPlastic, canCollide = false, parent = m })

		-- Glowing speed trail behind every rival bot!
		local a0 = Instance.new("Attachment")
		a0.Position = Vector3.new(0, 0.8, 0.4)
		a0.Parent = pack
		local a1 = Instance.new("Attachment")
		a1.Position = Vector3.new(0, -0.8, 0.4)
		a1.Parent = pack
		local tr = Instance.new("Trail")
		tr.Attachment0 = a0
		tr.Attachment1 = a1
		tr.Color = ColorSequence.new(spec.torso, Color3.new(1, 1, 1))
		tr.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 1) })
		tr.Lifetime = 0.42
		tr.LightEmission = 1
		tr.Parent = pack

		makeBillboard(head, spec.name, spec.torso, Vector2.new(8.5, 2.2), Vector3.new(0, 2.3, 0), 180)

		table.insert(RIVAL_BOTS, {
			name = spec.name,
			model = m,
			head = head,
			visor = visor,
			torso = torso,
			pack = pack,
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
	bot.pack.CFrame = rootCF * CFrame.new(0, 0.1, 0.78)
	bot.head.CFrame = rootCF * CFrame.new(0, 1.9, 0)
	bot.visor.CFrame = rootCF * CFrame.new(0, 2.0, -0.58)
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
						poseBot(bot, math.atan2(-dx, -dz), nil)
					end
				else
					bot.bunkerPhase = "enter"
				end
			elseif bot.bunkerPhase == "enter" then
				local dx = b.centerX - bot.x
				local dz = b.centerZ - bot.z
				local dist = math.sqrt(dx * dx + dz * dz)
				if dist > 2.2 then
					local step = math.min(dist, moveSpeed * dt)
					bot.x += (dx / dist) * step
					bot.z += (dz / dist) * step
					bot.runPhase += dt * (moveSpeed * 0.35)
					poseBot(bot, math.atan2(-dx, -dz), nil)
				else
					bot.bunkerPhase = "wait"
				end
			elseif bot.bunkerPhase == "wait" then
				bot.runPhase = 0
				poseBot(bot, if b.side == -1 then -math.pi / 2 else math.pi / 2, nil)
				if not wave or wave.currentZ > bot.z + 24 then
					bot.bunkerPhase = "exit"
				end
			elseif bot.bunkerPhase == "exit" then
				local exitX = b.side * 14.5
				local dx = exitX - bot.x
				local dz = b.centerZ - bot.z
				local dist = math.sqrt(dx * dx + dz * dz)
				if math.abs(bot.x) > 16.5 and dist > 1.5 then
					local step = math.min(dist, moveSpeed * dt)
					bot.x += (dx / dist) * step
					bot.z += (dz / dist) * step
					bot.runPhase += dt * (moveSpeed * 0.35)
					poseBot(bot, math.atan2(-dx, -dz), nil)
				else
					bot.mode = "run"
					bot.bunkerPhase = "none"
					bot.targetBunker = nil
					bot.targetX = math.random(-13, 13)
				end
			end
		else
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

	-- 2. Animate Speed Orbs, Floating Boats, Rotating Trophy & Bunker Beacons
	for _, orb in ipairs(SPEED_ORBS) do
		local bobY = math.sin(elapsedTime * 3.2 + orb.phase) * 0.85
		local pos = orb.basePos + Vector3.new(0, bobY, 0)
		if orb.isSuper then
			orb.part.CFrame = CFrame.new(pos) * CFrame.Angles(0, elapsedTime * 2.2 + orb.phase, 0)
		else
			orb.part.Position = pos
		end
		orb.ring.CFrame = CFrame.new(pos) * CFrame.Angles(math.rad(65), elapsedTime * 2.5 + orb.phase, math.rad(90))
	end

	for _, fp in ipairs(FLOATING_PROPS) do
		local bob = math.sin(elapsedTime * 1.4 + fp.phase) * fp.bobAmp
		local roll = math.cos(elapsedTime * 1.1 + fp.phase) * fp.rollAmp
		fp.model:PivotTo(fp.baseCF * CFrame.new(0, bob, 0) * CFrame.Angles(0, 0, roll))
	end

	for _, rp in ipairs(ROTATING_PROPS) do
		rp.model:PivotTo(rp.pivot * CFrame.Angles(0, elapsedTime * rp.speed, 0))
	end

	local beaconPulse = 0.5 + 0.5 * math.sin(elapsedTime * (if wave then 10 else 3))
	local beaconColor = if wave
		then Color3.fromRGB(40, 255, 130):Lerp(Color3.new(1, 1, 1), beaconPulse * 0.55)
		else Color3.fromRGB(30, 200, 110):Lerp(Color3.fromRGB(80, 255, 165), beaconPulse * 0.4)
	for _, b in ipairs(BUNKER_BEACONS) do
		b.Color = beaconColor
	end

	-- 3. Update Players: +1 Speed, WalkSpeed Scaling + Turbo Surge, Orbs + Combo, Boost Pads, Swept Tsunami, Finish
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

		-- Expire combo if window elapsed
		if state.comboCount > 0 and now > state.comboExpiresAt then
			state.comboCount = 0
		end

		-- Smoothly scale WalkSpeed (including active Turbo Boost Surge!)
		local isBoosted = now < state.boostUntil
		if not state.isSwept then
			local baseWS = getWalkSpeedForScore(state.speed.Value)
			local targetWS = if isBoosted then math.min(220, baseWS * BOOST_SPEED_BONUS) else baseWS
			humanoid.WalkSpeed = humanoid.WalkSpeed + (targetWS - humanoid.WalkSpeed) * math.min(1, dt * 10)
		end

		-- Dynamic speed sparks behind fast runners
		if state.speedEmitter and state.speedEmitter.Parent then
			local ws = humanoid.WalkSpeed
			if isBoosted then
				state.speedEmitter.Rate = 48
			elseif ws > 45 and not state.isSwept and pos.Z < SPAWN_SAFE_Z then
				state.speedEmitter.Rate = math.clamp((ws - 40) * 0.35, 6, 36)
			else
				state.speedEmitter.Rate = 0
			end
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
					zoneName = zDef.badge,
					zoneColor = zDef.primary,
				})
			end
		elseif pos.Z >= SPAWN_SAFE_Z then
			state.currentZoneIndex = 1
		end

		-- Turbo Speed Boost Pads proximity check
		if not state.isSwept then
			for _, pad in ipairs(BOOST_PADS) do
				local padReady = state.padCooldowns[pad.id]
				if not padReady or now >= padReady then
					local dx = math.abs(pos.X - pad.pos.X)
					local dz = math.abs(pos.Z - pad.pos.Z)
					if dx <= 4.8 and dz <= BOOST_PAD_RADIUS then
						state.padCooldowns[pad.id] = now + BOOST_PAD_COOLDOWN
						state.boostUntil = now + BOOST_PAD_DURATION
						local boostGain = pad.zoneOrbValue * (1 + state.rebirths.Value)
						state.speed.Value += boostGain
						emitCharacterBurst(state, pad.color, 22)
						GameEvent:FireClient(player, "TurboBoost", {
							duration = BOOST_PAD_DURATION,
							amount = boostGain,
							color = pad.color,
						})
					end
				end
			end
		end

		-- Per-Player Speed Orb & Super Star Orb proximity check + Combo Streak!
		if not state.isSwept then
			for _, orb in ipairs(SPEED_ORBS) do
				local readyAt = state.orbCooldowns[orb.id]
				if not readyAt or now >= readyAt then
					local dist = (pos - orb.basePos).Magnitude
					if dist < ORB_COLLECT_RADIUS then
						state.orbCooldowns[orb.id] = now + ORB_RESPAWN_TIME

						if now <= state.comboExpiresAt then
							state.comboCount = math.min(MAX_COMBO, state.comboCount + 1)
						else
							state.comboCount = 1
						end
						state.comboExpiresAt = now + COMBO_WINDOW

						local comboBonusMult = 1 + (state.comboCount - 1) * 0.2
						local gain = math.floor(orb.baseValue * (1 + state.rebirths.Value) * comboBonusMult + 0.5)
						state.speed.Value += gain
						emitCharacterBurst(state, orb.color, if orb.isSuper then 24 else 10)

						GameEvent:FireClient(player, "OrbCollected", {
							orbId = orb.id,
							respawnTime = ORB_RESPAWN_TIME,
							baseValue = orb.baseValue,
							isSuper = orb.isSuper,
							combo = state.comboCount,
							comboWindow = COMBO_WINDOW,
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

				if inThickness or crossedWave then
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
			emitCharacterBurst(state, Color3.fromRGB(255, 225, 65), 40)

			GameEvent:FireClient(player, "Win", {
				winsGained = winsGained,
				totalWins = state.wins.Value,
			})

			task.spawn(savePlayerData, player, state)

			task.delay(0.45, function()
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
