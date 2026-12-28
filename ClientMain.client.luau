--!strict
--[[
	+1 Speed Tsunami Escape — ClientMain.client.luau
	Place in: StarterPlayerScripts
	Stylized glossy arcade HUD (Desktop/Mobile/Gamepad via PreferredInput + DeviceSafeInsets),
	Live Speedometer + Biome Pill, Combo Streak Meter, Screen-Edge Anime Speed Lines,
	Input Action System Auto-Run + hotkeys, per-player Speed Orb visual cooldowns,
	and modern Roblox Audio API SFX (including Turbo Boost whoosh) with Mute toggle.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

local remoteFolder = ReplicatedStorage:WaitForChild("RemoteEvents") :: Folder
local GameEvent = remoteFolder:WaitForChild("GameEvent") :: RemoteEvent
local RebirthRequest = remoteFolder:WaitForChild("RebirthRequest") :: RemoteEvent

local leaderstats = localPlayer:WaitForChild("leaderstats") :: Folder
local speedStat = leaderstats:WaitForChild("Speed") :: IntValue
local winsStat = leaderstats:WaitForChild("Wins") :: IntValue
local rebirthsStat = leaderstats:WaitForChild("Rebirths") :: IntValue

--------------------------------------------------------------------------------
-- CONSTANTS & STATE
--------------------------------------------------------------------------------
local TRACK_LENGTH = 1200
local SPAWN_SAFE_Z = -5
local BUNKER_Z_POSITIONS = { -180, -360, -540, -720, -900, -1080 }
local BUNKER_HALF_Z = 12.5

local BIOMES = {
	{ startZ = 0, endZ = -250, label = "🌴 MINT BEACH", color = Color3.fromRGB(52, 235, 168) },
	{ startZ = -250, endZ = -500, label = "🌊 CYAN REEF", color = Color3.fromRGB(0, 215, 255) },
	{ startZ = -500, endZ = -750, label = "☀️ GOLD SUNSET", color = Color3.fromRGB(255, 200, 35) },
	{ startZ = -750, endZ = -1000, label = "🌆 MAGENTA NEON", color = Color3.fromRGB(245, 65, 215) },
	{ startZ = -1000, endZ = -1260, label = "🌋 CRIMSON VOLCANO", color = Color3.fromRGB(255, 55, 80) },
}

local autoRunEnabled = false
local isMuted = false
local isWaveWarning = false
local warningEndTime = 0
local warningWaveName = ""
local warningWaveColor = Color3.fromRGB(0, 145, 255)

local isWaveActive = false
local activeWaveName = ""
local activeWaveColor = Color3.fromRGB(0, 145, 255)
local activeWaveZ = -1250

local hitShakeTime = 0
local turboBoostUntil = 0
local comboCount = 0
local comboExpiresAt = 0
local comboDuration = 3.0

local lastKnownSpeed = speedStat.Value
local passivePopupAccum = 0
local expectedOrbGain = 0

local touchSteerLeft = false
local touchSteerRight = false
local touchBrake = false

local hiddenOrbs: { [number]: number } = {}

--------------------------------------------------------------------------------
-- HELPERS
--------------------------------------------------------------------------------
local function getRebirthCost(rebirths: number): number
	return math.floor(100 * (2.5 ^ rebirths))
end

local function formatNumber(n: number): string
	if n >= 1_000_000 then
		return string.format("%.2fM", n / 1_000_000)
	elseif n >= 10_000 then
		return string.format("%.1fK", n / 1_000)
	end
	return tostring(n)
end

local function isPlayerInSafeBunker(pos: Vector3): boolean
	if pos.Z >= SPAWN_SAFE_Z then
		return true
	end
	if math.abs(pos.X) >= 19.5 and math.abs(pos.X) <= 33 then
		for _, bZ in ipairs(BUNKER_Z_POSITIONS) do
			if pos.Z >= (bZ - BUNKER_HALF_Z) and pos.Z <= (bZ + BUNKER_HALF_Z) then
				return true
			end
		end
	end
	return false
end

local function getBiomeForZ(z: number): (string, Color3)
	if z >= SPAWN_SAFE_Z then
		return "🏝️ SAFE ISLAND", Color3.fromRGB(70, 255, 155)
	end
	for _, b in ipairs(BIOMES) do
		if z <= b.startZ and z >= b.endZ then
			return b.label, b.color
		end
	end
	return "🏆 VICTORY ISLAND", Color3.fromRGB(255, 220, 60)
end

local function getPreferredInput(): Enum.PreferredInput
	local ok, pref = pcall(function()
		return UserInputService.PreferredInput
	end)
	if ok and pref then
		return pref
	end
	return Enum.PreferredInput.KeyboardAndMouse
end

local function addCorner(parent: Instance, radius: number): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
	return c
end

local function addStroke(parent: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function addGlossOverlay(parent: GuiObject, radius: number)
	local gloss = Instance.new("Frame")
	gloss.Name = "Gloss"
	gloss.Size = UDim2.new(1, -4, 0.42, 0)
	gloss.Position = UDim2.new(0, 2, 0, 2)
	gloss.BackgroundColor3 = Color3.new(1, 1, 1)
	gloss.BackgroundTransparency = 0.88
	gloss.BorderSizePixel = 0
	gloss.ZIndex = parent.ZIndex
	gloss.Parent = parent
	addCorner(gloss, math.max(4, radius - 2))
end

local function popScale(guiObj: GuiObject)
	local sc = guiObj:FindFirstChild("PopScale") :: UIScale?
	if not sc then
		sc = Instance.new("UIScale")
		sc.Name = "PopScale"
		sc.Scale = 1
		sc.Parent = guiObj
	end
	(sc :: UIScale).Scale = 1.1
	TweenService:Create(sc :: UIScale, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
end

--------------------------------------------------------------------------------
-- MODERN ROBLOX AUDIO API SYSTEM (AudioPlayer -> Wire -> AudioFader -> AudioDeviceOutput)
--------------------------------------------------------------------------------
local AUDIO_ASSETS = {
	OrbCollect = { primary = "rbxassetid://93529351909119", fallback = "rbxassetid://2415965014", volume = 0.55, looping = false },
	TurboBoost = { primary = "rbxassetid://96129949172391", fallback = "rbxassetid://97070717950944", volume = 0.65, looping = false },
	WarningSiren = { primary = "rbxassetid://82484538649781", fallback = "rbxassetid://82844146352901", volume = 0.42, looping = false },
	WaveRoar = { primary = "rbxassetid://124100101089791", fallback = "rbxassetid://132575463084009", volume = 0.0, looping = true },
	WaveHit = { primary = "rbxassetid://132575463084009", fallback = "rbxassetid://124100101089791", volume = 0.72, looping = false },
	WinFanfare = { primary = "rbxassetid://1840076509", fallback = "rbxassetid://9045808549", volume = 0.65, looping = false },
	RebirthPowerup = { primary = "rbxassetid://97070717950944", fallback = "rbxassetid://9045808252", volume = 0.65, looping = false },
}

local audioPlayers: { [string]: AudioPlayer } = {}
local masterFader: AudioFader? = nil

do
	local oldFolder = SoundService:FindFirstChild("TsunamiAudio")
	if oldFolder then
		oldFolder:Destroy()
	end

	local audioFolder = Instance.new("Folder")
	audioFolder.Name = "TsunamiAudio"
	audioFolder.Parent = SoundService

	local fader = Instance.new("AudioFader")
	fader.Name = "MasterSfxFader"
	fader.Volume = 1
	fader.Parent = audioFolder
	masterFader = fader

	local deviceOutput = Instance.new("AudioDeviceOutput")
	deviceOutput.Name = "MasterOutput"
	deviceOutput.Parent = audioFolder

	local outWire = Instance.new("Wire")
	outWire.Name = "MasterToOutput"
	outWire.SourceInstance = fader
	outWire.TargetInstance = deviceOutput
	outWire.Parent = audioFolder

	for key, cfg in pairs(AUDIO_ASSETS) do
		local player = Instance.new("AudioPlayer")
		player.Name = key
		player.Asset = cfg.primary
		player.AutoLoad = true
		player.Looping = cfg.looping
		player.Volume = cfg.volume
		player.Parent = audioFolder

		local wire = Instance.new("Wire")
		wire.Name = key .. "_Wire"
		wire.SourceInstance = player
		wire.TargetInstance = fader
		wire.Parent = audioFolder

		audioPlayers[key] = player

		task.delay(4, function()
			if player.Parent and not player.IsReady and cfg.fallback ~= "" and player.Asset ~= cfg.fallback then
				player.Asset = cfg.fallback
			end
		end)
	end
end

local function playSfx(name: string, playbackSpeed: number?, volumeOverride: number?)
	if isMuted then
		return
	end
	local p = audioPlayers[name]
	if not p then
		return
	end
	if playbackSpeed then
		p.PlaybackSpeed = playbackSpeed
	end
	if volumeOverride then
		p.Volume = volumeOverride
	end
	p.TimePosition = 0
	p:Play()
end

local function stopSfx(name: string)
	local p = audioPlayers[name]
	if p and p.IsPlaying then
		p:Stop()
	end
end

--------------------------------------------------------------------------------
-- PER-PLAYER ORB LOCAL VISIBILITY HELPERS
--------------------------------------------------------------------------------
local orbFolderRef: Folder? = workspace:FindFirstChild("SpeedOrbs") :: Folder?
workspace.ChildAdded:Connect(function(child)
	if child.Name == "SpeedOrbs" and child:IsA("Folder") then
		orbFolderRef = child
	end
end)

local function setLocalOrbVisible(orbId: number, visible: boolean)
	local folder = orbFolderRef or (workspace:FindFirstChild("SpeedOrbs") :: Folder?)
	if not folder then
		return
	end
	orbFolderRef = folder

	local orbPart = folder:FindFirstChild("SpeedOrb_" .. tostring(orbId))
	if orbPart and orbPart:IsA("BasePart") then
		orbPart.LocalTransparencyModifier = if visible then 0 else 1
		local light = orbPart:FindFirstChildOfClass("PointLight")
		if light then
			light.Enabled = visible
		end
		local bb = orbPart:FindFirstChildOfClass("BillboardGui")
		if bb then
			bb.Enabled = visible
		end
		local pe = orbPart:FindFirstChildOfClass("ParticleEmitter")
		if pe then
			pe.Enabled = visible
		end
	end

	local haloPart = folder:FindFirstChild("OrbHalo_" .. tostring(orbId))
	if haloPart and haloPart:IsA("BasePart") then
		haloPart.LocalTransparencyModifier = if visible then 0 else 1
	end
end

--------------------------------------------------------------------------------
-- BUILD STYLIZED GLOSSY ARCADE HUD
--------------------------------------------------------------------------------
local existingGui = playerGui:FindFirstChild("TsunamiEscapeHUD")
if existingGui then
	existingGui:Destroy()
end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "TsunamiEscapeHUD"
screenGui.ResetOnSpawn = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ClipToDeviceSafeArea = true
screenGui.Parent = playerGui

-- Fullscreen impact flash overlay
local flashOverlay = Instance.new("Frame")
flashOverlay.Name = "ImpactFlash"
flashOverlay.Size = UDim2.fromScale(1, 1)
flashOverlay.BackgroundColor3 = Color3.fromRGB(0, 195, 255)
flashOverlay.BackgroundTransparency = 1
flashOverlay.BorderSizePixel = 0
flashOverlay.ZIndex = 20
flashOverlay.Parent = screenGui

-- Subtle screen-edge anime Speed Lines layer (appears at high speed / Turbo Boost!)
local speedLinesLayer = Instance.new("Frame")
speedLinesLayer.Name = "SpeedLinesLayer"
speedLinesLayer.Size = UDim2.fromScale(1, 1)
speedLinesLayer.BackgroundTransparency = 1
speedLinesLayer.ZIndex = 2
speedLinesLayer.Parent = screenGui

local speedLines: { { frame: Frame, side: number, baseY: number, phase: number } } = {}
for i = 1, 10 do
	local side = if i % 2 == 0 then 1 else -1
	local yFrac = 0.08 + ((i - 1) / 10) * 0.84
	local line = Instance.new("Frame")
	line.Name = "SpeedLine_" .. tostring(i)
	line.AnchorPoint = Vector2.new(if side == -1 then 0 else 1, 0.5)
	line.Position = UDim2.fromScale(if side == -1 then 0 else 1, yFrac)
	line.Size = UDim2.new(0.08, 0, 0, 3)
	line.BackgroundColor3 = Color3.fromRGB(165, 245, 255)
	line.BackgroundTransparency = 1
	line.BorderSizePixel = 0
	line.Rotation = side * ((yFrac - 0.5) * 18)
	line.Parent = speedLinesLayer
	addCorner(line, 2)
	local grad = Instance.new("UIGradient")
	grad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, if side == -1 then 0 else 1),
		NumberSequenceKeypoint.new(1, if side == -1 then 1 else 0),
	})
	grad.Parent = line
	table.insert(speedLines, { frame = line, side = side, baseY = yFrac, phase = i * 1.1 })
end

-- Popup container
local popupLayer = Instance.new("Frame")
popupLayer.Name = "PopupLayer"
popupLayer.Size = UDim2.fromScale(1, 1)
popupLayer.BackgroundTransparency = 1
popupLayer.ZIndex = 15
popupLayer.Parent = screenGui

--------------------------------------------------------------------------------
-- 1. TOP LIVE PROGRESS BAR (VIBRANT 5-ZONE GRADIENT + GLOSS)
--------------------------------------------------------------------------------
local progressContainer = Instance.new("Frame")
progressContainer.Name = "ProgressContainer"
progressContainer.AnchorPoint = Vector2.new(0.5, 0)
progressContainer.Position = UDim2.new(0.5, 0, 0, 8)
progressContainer.Size = UDim2.new(0.46, 0, 0, 52)
progressContainer.BackgroundColor3 = Color3.fromRGB(12, 18, 34)
progressContainer.BackgroundTransparency = 0.10
progressContainer.Parent = screenGui
addCorner(progressContainer, 15)
addStroke(progressContainer, Color3.fromRGB(80, 175, 255), 2.2, 0.15)
addGlossOverlay(progressContainer, 15)

local sizeConstraint = Instance.new("UISizeConstraint")
sizeConstraint.MinSize = Vector2.new(230, 44)
sizeConstraint.MaxSize = Vector2.new(560, 56)
sizeConstraint.Parent = progressContainer

local progressHeader = Instance.new("TextLabel")
progressHeader.Name = "ProgressText"
progressHeader.Size = UDim2.new(1, -20, 0, 18)
progressHeader.Position = UDim2.new(0, 10, 0, 4)
progressHeader.BackgroundTransparency = 1
progressHeader.Text = "SPAWN  •  0% (0m / 1200m)  •  FINISH"
progressHeader.TextColor3 = Color3.fromRGB(240, 248, 255)
progressHeader.Font = Enum.Font.FredokaOne
progressHeader.TextScaled = true
progressHeader.ZIndex = 3
progressHeader.Parent = progressContainer

local trackBar = Instance.new("Frame")
trackBar.Name = "TrackBar"
trackBar.AnchorPoint = Vector2.new(0.5, 0)
trackBar.Position = UDim2.new(0.5, 0, 0, 28)
trackBar.Size = UDim2.new(1, -28, 0, 13)
trackBar.BackgroundColor3 = Color3.new(1, 1, 1)
trackBar.BorderSizePixel = 0
trackBar.ZIndex = 3
trackBar.Parent = progressContainer
addCorner(trackBar, 7)
addStroke(trackBar, Color3.fromRGB(16, 22, 38), 1.8, 0.15)

local trackGrad = Instance.new("UIGradient")
trackGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0.0, Color3.fromRGB(52, 235, 168)),
	ColorSequenceKeypoint.new(0.25, Color3.fromRGB(0, 215, 255)),
	ColorSequenceKeypoint.new(0.50, Color3.fromRGB(255, 200, 35)),
	ColorSequenceKeypoint.new(0.75, Color3.fromRGB(245, 65, 215)),
	ColorSequenceKeypoint.new(1.0, Color3.fromRGB(255, 50, 75)),
})
trackGrad.Parent = trackBar

for _, bZ in ipairs(BUNKER_Z_POSITIONS) do
	local pct = math.clamp((-bZ) / TRACK_LENGTH, 0, 1)
	local notch = Instance.new("Frame")
	notch.AnchorPoint = Vector2.new(0.5, 0.5)
	notch.Position = UDim2.new(pct, 0, 0.5, 0)
	notch.Size = UDim2.new(0, 3, 1, 4)
	notch.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	notch.BackgroundTransparency = 0.12
	notch.BorderSizePixel = 0
	notch.ZIndex = 4
	notch.Parent = trackBar
	addCorner(notch, 2)
end

local playerDot = Instance.new("Frame")
playerDot.Name = "PlayerDot"
playerDot.AnchorPoint = Vector2.new(0.5, 0.5)
playerDot.Position = UDim2.new(0, 0, 0.5, 0)
playerDot.Size = UDim2.new(0, 19, 0, 19)
playerDot.BackgroundColor3 = Color3.fromRGB(55, 255, 125)
playerDot.ZIndex = 6
playerDot.Parent = trackBar
addCorner(playerDot, 99)
addStroke(playerDot, Color3.fromRGB(255, 255, 255), 2.5)

local waveIcon = Instance.new("TextLabel")
waveIcon.Name = "TsunamiIcon"
waveIcon.AnchorPoint = Vector2.new(0.5, 0.5)
waveIcon.Position = UDim2.new(1, 0, 0.5, 0)
waveIcon.Size = UDim2.new(0, 26, 0, 26)
waveIcon.BackgroundColor3 = Color3.fromRGB(0, 145, 255)
waveIcon.Text = "🌊"
waveIcon.TextSize = 15
waveIcon.Font = Enum.Font.FredokaOne
waveIcon.TextColor3 = Color3.new(1, 1, 1)
waveIcon.Visible = false
waveIcon.ZIndex = 7
waveIcon.Parent = trackBar
addCorner(waveIcon, 99)
local waveIconStroke = addStroke(waveIcon, Color3.fromRGB(220, 250, 255), 2)

--------------------------------------------------------------------------------
-- 2. TOP-CENTER TSUNAMI WARNING BANNER
--------------------------------------------------------------------------------
local warningBanner = Instance.new("Frame")
warningBanner.Name = "TsunamiWarningBanner"
warningBanner.AnchorPoint = Vector2.new(0.5, 0)
warningBanner.Position = UDim2.new(0.5, 0, 0, 66)
warningBanner.Size = UDim2.new(0.42, 0, 0, 38)
warningBanner.BackgroundColor3 = Color3.fromRGB(18, 28, 48)
warningBanner.BackgroundTransparency = 0.08
warningBanner.Visible = false
warningBanner.ZIndex = 8
warningBanner.Parent = screenGui
addCorner(warningBanner, 12)
local warningStroke = addStroke(warningBanner, Color3.fromRGB(0, 220, 255), 2.5)
addGlossOverlay(warningBanner, 12)

local warnConstraint = Instance.new("UISizeConstraint")
warnConstraint.MinSize = Vector2.new(210, 30)
warnConstraint.MaxSize = Vector2.new(500, 44)
warnConstraint.Parent = warningBanner

local warningLabel = Instance.new("TextLabel")
warningLabel.Name = "Text"
warningLabel.Size = UDim2.new(1, -16, 1, 0)
warningLabel.Position = UDim2.new(0, 8, 0, 0)
warningLabel.BackgroundTransparency = 1
warningLabel.Text = "TSUNAMI INCOMING!"
warningLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
warningLabel.Font = Enum.Font.FredokaOne
warningLabel.TextScaled = true
warningLabel.ZIndex = 9
warningLabel.Parent = warningBanner

local warnPadding = Instance.new("UIPadding")
warnPadding.PaddingTop = UDim.new(0, 4)
warnPadding.PaddingBottom = UDim.new(0, 4)
warnPadding.Parent = warningLabel

--------------------------------------------------------------------------------
-- 3. STAT PANEL & RESPONSIVE ACTION PANEL (GLOSSY ARCADE CARDS)
--------------------------------------------------------------------------------
local leftPanel = Instance.new("Frame")
leftPanel.Name = "StatPanel"
leftPanel.AnchorPoint = Vector2.new(0, 0.5)
leftPanel.Position = UDim2.new(0, 12, 0.54, 0)
leftPanel.Size = UDim2.new(0, 216, 0, 0)
leftPanel.AutomaticSize = Enum.AutomaticSize.Y
leftPanel.BackgroundColor3 = Color3.fromRGB(12, 18, 34)
leftPanel.BackgroundTransparency = 0.10
leftPanel.Parent = screenGui
addCorner(leftPanel, 16)
addStroke(leftPanel, Color3.fromRGB(80, 165, 255), 2.2, 0.2)

local leftPanelScale = Instance.new("UIScale")
leftPanelScale.Scale = 1
leftPanelScale.Parent = leftPanel

local panelPad = Instance.new("UIPadding")
panelPad.PaddingTop = UDim.new(0, 10)
panelPad.PaddingBottom = UDim.new(0, 10)
panelPad.PaddingLeft = UDim.new(0, 10)
panelPad.PaddingRight = UDim.new(0, 10)
panelPad.Parent = leftPanel

local panelLayout = Instance.new("UIListLayout")
panelLayout.FillDirection = Enum.FillDirection.Vertical
panelLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
panelLayout.SortOrder = Enum.SortOrder.LayoutOrder
panelLayout.Padding = UDim.new(0, 7)
panelLayout.Parent = leftPanel

local mobileActionPanel = Instance.new("Frame")
mobileActionPanel.Name = "MobileActionPanel"
mobileActionPanel.AnchorPoint = Vector2.new(1, 0)
mobileActionPanel.Position = UDim2.new(1, -10, 0, 62)
mobileActionPanel.Size = UDim2.new(0, 182, 0, 0)
mobileActionPanel.AutomaticSize = Enum.AutomaticSize.Y
mobileActionPanel.BackgroundColor3 = Color3.fromRGB(12, 18, 34)
mobileActionPanel.BackgroundTransparency = 0.10
mobileActionPanel.Visible = false
mobileActionPanel.Parent = screenGui
addCorner(mobileActionPanel, 15)
addStroke(mobileActionPanel, Color3.fromRGB(80, 165, 255), 2.2, 0.2)

local mobileActionScale = Instance.new("UIScale")
mobileActionScale.Scale = 0.85
mobileActionScale.Parent = mobileActionPanel

local mobilePad = Instance.new("UIPadding")
mobilePad.PaddingTop = UDim.new(0, 8)
mobilePad.PaddingBottom = UDim.new(0, 8)
mobilePad.PaddingLeft = UDim.new(0, 8)
mobilePad.PaddingRight = UDim.new(0, 8)
mobilePad.Parent = mobileActionPanel

local mobileLayout = Instance.new("UIListLayout")
mobileLayout.FillDirection = Enum.FillDirection.Vertical
mobileLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
mobileLayout.SortOrder = Enum.SortOrder.LayoutOrder
mobileLayout.Padding = UDim.new(0, 6)
mobileLayout.Parent = mobileActionPanel

local function makeStatRow(order: number, labelText: string, accentColor: Color3): (Frame, TextLabel)
	local row = Instance.new("Frame")
	row.LayoutOrder = order
	row.Size = UDim2.new(1, 0, 0, 31)
	row.BackgroundColor3 = Color3.fromRGB(22, 30, 52)
	row.BackgroundTransparency = 0.12
	row.Parent = leftPanel
	addCorner(row, 9)
	addStroke(row, accentColor, 1.5, 0.42)
	addGlossOverlay(row, 9)

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(1, -14, 1, 0)
	lbl.Position = UDim2.new(0, 7, 0, 0)
	lbl.BackgroundTransparency = 1
	lbl.Text = labelText
	lbl.TextColor3 = accentColor
	lbl.Font = Enum.Font.FredokaOne
	lbl.TextSize = 16
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.ZIndex = 2
	lbl.Parent = row
	return row, lbl
end

local speedRow, speedLabel = makeStatRow(1, "⚡ Speed: 0", Color3.fromRGB(85, 255, 195))
local winsRow, winsLabel = makeStatRow(2, "🏆 Wins: 0", Color3.fromRGB(255, 215, 65))
local rebirthsRow, rebirthsLabel = makeStatRow(3, "🔄 Rebirths: 0", Color3.fromRGB(245, 115, 255))
local _multRow, multLabel = makeStatRow(4, "✨ Multiplier: x1", Color3.fromRGB(100, 225, 255))

local rebirthBtn = Instance.new("TextButton")
rebirthBtn.Name = "RebirthButton"
rebirthBtn.LayoutOrder = 5
rebirthBtn.Size = UDim2.new(1, 0, 0, 42)
rebirthBtn.BackgroundColor3 = Color3.fromRGB(34, 42, 64)
rebirthBtn.AutoButtonColor = true
rebirthBtn.Text = ""
rebirthBtn.ClipsDescendants = true
rebirthBtn.Parent = leftPanel
addCorner(rebirthBtn, 10)
local rebirthBtnStroke = addStroke(rebirthBtn, Color3.fromRGB(110, 130, 165), 2)

local rebirthFill = Instance.new("Frame")
rebirthFill.Name = "ProgressFill"
rebirthFill.Size = UDim2.new(0, 0, 1, 0)
rebirthFill.BackgroundColor3 = Color3.fromRGB(35, 210, 110)
rebirthFill.BackgroundTransparency = 0.5
rebirthFill.BorderSizePixel = 0
rebirthFill.ZIndex = 1
rebirthFill.Parent = rebirthBtn
addCorner(rebirthFill, 9)

local rebirthBtnText = Instance.new("TextLabel")
rebirthBtnText.Name = "Label"
rebirthBtnText.Size = UDim2.new(1, -10, 1, 0)
rebirthBtnText.Position = UDim2.new(0, 5, 0, 0)
rebirthBtnText.BackgroundTransparency = 1
rebirthBtnText.Text = "REBIRTH (100 ⚡)"
rebirthBtnText.TextColor3 = Color3.fromRGB(235, 242, 255)
rebirthBtnText.Font = Enum.Font.FredokaOne
rebirthBtnText.TextSize = 15
rebirthBtnText.ZIndex = 2
rebirthBtnText.Parent = rebirthBtn

local autoRunBtn = Instance.new("TextButton")
autoRunBtn.Name = "AutoRunButton"
autoRunBtn.LayoutOrder = 6
autoRunBtn.Size = UDim2.new(1, 0, 0, 38)
autoRunBtn.BackgroundColor3 = Color3.fromRGB(36, 44, 66)
autoRunBtn.Text = "🏃 AUTO-RUN: OFF [R]"
autoRunBtn.TextColor3 = Color3.fromRGB(220, 232, 250)
autoRunBtn.Font = Enum.Font.FredokaOne
autoRunBtn.TextSize = 15
autoRunBtn.Parent = leftPanel
addCorner(autoRunBtn, 10)
local autoRunStroke = addStroke(autoRunBtn, Color3.fromRGB(90, 120, 170), 2)

local muteBtn = Instance.new("TextButton")
muteBtn.Name = "MuteButton"
muteBtn.LayoutOrder = 7
muteBtn.Size = UDim2.new(1, 0, 0, 34)
muteBtn.BackgroundColor3 = Color3.fromRGB(28, 38, 58)
muteBtn.Text = "🔊 SFX: ON [M]"
muteBtn.TextColor3 = Color3.fromRGB(210, 235, 255)
muteBtn.Font = Enum.Font.FredokaOne
muteBtn.TextSize = 14
muteBtn.Parent = leftPanel
addCorner(muteBtn, 10)
local muteStroke = addStroke(muteBtn, Color3.fromRGB(80, 130, 190), 1.8)

--------------------------------------------------------------------------------
-- 3B. BOTTOM-CENTER SPEEDOMETER & BIOME BADGE + COMBO STREAK METER
--------------------------------------------------------------------------------
local speedoPill = Instance.new("Frame")
speedoPill.Name = "SpeedometerPill"
speedoPill.AnchorPoint = Vector2.new(0.5, 1)
speedoPill.Position = UDim2.new(0.5, 0, 1, -12)
speedoPill.Size = UDim2.new(0, 248, 0, 44)
speedoPill.BackgroundColor3 = Color3.fromRGB(12, 18, 34)
speedoPill.BackgroundTransparency = 0.14
speedoPill.ZIndex = 7
speedoPill.Parent = screenGui
addCorner(speedoPill, 14)
local speedoStroke = addStroke(speedoPill, Color3.fromRGB(65, 230, 175), 2, 0.25)
addGlossOverlay(speedoPill, 14)

local speedoScale = Instance.new("UIScale")
speedoScale.Scale = 1
speedoScale.Parent = speedoPill

local speedoTopRow = Instance.new("Frame")
speedoTopRow.Size = UDim2.new(1, -20, 0, 20)
speedoTopRow.Position = UDim2.new(0, 10, 0, 4)
speedoTopRow.BackgroundTransparency = 1
speedoTopRow.ZIndex = 8
speedoTopRow.Parent = speedoPill

local biomeLabel = Instance.new("TextLabel")
biomeLabel.Size = UDim2.new(0.55, 0, 1, 0)
biomeLabel.BackgroundTransparency = 1
biomeLabel.Text = "🏝️ SAFE ISLAND"
biomeLabel.TextColor3 = Color3.fromRGB(95, 255, 175)
biomeLabel.Font = Enum.Font.FredokaOne
biomeLabel.TextScaled = true
biomeLabel.TextXAlignment = Enum.TextXAlignment.Left
biomeLabel.ZIndex = 8
biomeLabel.Parent = speedoTopRow

local velocityLabel = Instance.new("TextLabel")
velocityLabel.Size = UDim2.new(0.45, 0, 1, 0)
velocityLabel.Position = UDim2.new(0.55, 0, 0, 0)
velocityLabel.BackgroundTransparency = 1
velocityLabel.Text = "⚡ 16 SPD"
velocityLabel.TextColor3 = Color3.fromRGB(240, 250, 255)
velocityLabel.Font = Enum.Font.FredokaOne
velocityLabel.TextScaled = true
velocityLabel.TextXAlignment = Enum.TextXAlignment.Right
velocityLabel.ZIndex = 8
velocityLabel.Parent = speedoTopRow

local speedBarBg = Instance.new("Frame")
speedBarBg.Size = UDim2.new(1, -20, 0, 8)
speedBarBg.Position = UDim2.new(0, 10, 0, 28)
speedBarBg.BackgroundColor3 = Color3.fromRGB(26, 34, 54)
speedBarBg.BorderSizePixel = 0
speedBarBg.ZIndex = 8
speedBarBg.Parent = speedoPill
addCorner(speedBarBg, 4)

local speedBarFill = Instance.new("Frame")
speedBarFill.Size = UDim2.new(0.1, 0, 1, 0)
speedBarFill.BackgroundColor3 = Color3.fromRGB(65, 255, 195)
speedBarFill.BorderSizePixel = 0
speedBarFill.ZIndex = 9
speedBarFill.Parent = speedBarBg
addCorner(speedBarFill, 4)

-- Live Combo Streak Pill (pops above Speedometer when chaining orbs!)
local comboPill = Instance.new("Frame")
comboPill.Name = "ComboPill"
comboPill.AnchorPoint = Vector2.new(0.5, 1)
comboPill.Position = UDim2.new(0.5, 0, 1, -62)
comboPill.Size = UDim2.new(0, 186, 0, 32)
comboPill.BackgroundColor3 = Color3.fromRGB(255, 155, 20)
comboPill.Visible = false
comboPill.ZIndex = 10
comboPill.Parent = screenGui
addCorner(comboPill, 12)
addStroke(comboPill, Color3.fromRGB(255, 245, 180), 2)

local comboLabel = Instance.new("TextLabel")
comboLabel.Size = UDim2.new(1, -12, 1, -6)
comboLabel.Position = UDim2.new(0, 6, 0, 2)
comboLabel.BackgroundTransparency = 1
comboLabel.Text = "🔥 COMBO x2 (+20%)"
comboLabel.TextColor3 = Color3.fromRGB(28, 16, 4)
comboLabel.Font = Enum.Font.FredokaOne
comboLabel.TextScaled = true
comboLabel.ZIndex = 11
comboLabel.Parent = comboPill

local comboTimerBar = Instance.new("Frame")
comboTimerBar.Size = UDim2.new(1, 0, 0, 4)
comboTimerBar.Position = UDim2.new(0, 0, 1, -4)
comboTimerBar.BackgroundColor3 = Color3.new(1, 1, 1)
comboTimerBar.BorderSizePixel = 0
comboTimerBar.ZIndex = 11
comboTimerBar.Parent = comboPill
addCorner(comboTimerBar, 2)

-- Touch Auto-Run Steer Bar (only visible on Touch when Auto-Run is ON)
local touchSteerBar = Instance.new("Frame")
touchSteerBar.Name = "TouchAutoRunSteer"
touchSteerBar.AnchorPoint = Vector2.new(0.5, 1)
touchSteerBar.Position = UDim2.new(0.5, 0, 1, -64)
touchSteerBar.Size = UDim2.new(0, 236, 0, 46)
touchSteerBar.BackgroundColor3 = Color3.fromRGB(14, 18, 30)
touchSteerBar.BackgroundTransparency = 0.2
touchSteerBar.Visible = false
touchSteerBar.ZIndex = 12
touchSteerBar.Parent = screenGui
addCorner(touchSteerBar, 14)
addStroke(touchSteerBar, Color3.fromRGB(0, 210, 255), 2, 0.25)

local touchSteerLayout = Instance.new("UIListLayout")
touchSteerLayout.FillDirection = Enum.FillDirection.Horizontal
touchSteerLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
touchSteerLayout.VerticalAlignment = Enum.VerticalAlignment.Center
touchSteerLayout.Padding = UDim.new(0, 8)
touchSteerLayout.Parent = touchSteerBar

local function makeSteerPill(name: string, label: string, color: Color3, onState: (boolean) -> ()): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.Size = UDim2.new(0, 68, 0, 34)
	b.BackgroundColor3 = color
	b.Text = label
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Font = Enum.Font.FredokaOne
	b.TextSize = 15
	b.AutoButtonColor = true
	b.Parent = touchSteerBar
	addCorner(b, 10)
	addStroke(b, Color3.fromRGB(255, 255, 255), 1.5, 0.4)

	b.MouseButton1Down:Connect(function() onState(true) end)
	b.MouseButton1Up:Connect(function() onState(false) end)
	b.MouseLeave:Connect(function() onState(false) end)
	return b
end

makeSteerPill("SteerLeft", "◀ LEFT", Color3.fromRGB(0, 155, 225), function(down) touchSteerLeft = down end)
makeSteerPill("Brake", "🛑 STOP", Color3.fromRGB(210, 65, 85), function(down) touchBrake = down end)
makeSteerPill("SteerRight", "RIGHT ▶", Color3.fromRGB(0, 155, 225), function(down) touchSteerRight = down end)

--------------------------------------------------------------------------------
-- 4. CELEBRATION GOLDEN BANNER (SMOOTH BACKGROUND + TEXT + STROKE FADE)
--------------------------------------------------------------------------------
local celebrationBanner = Instance.new("Frame")
celebrationBanner.Name = "CelebrationBanner"
celebrationBanner.AnchorPoint = Vector2.new(0.5, 0.5)
celebrationBanner.Position = UDim2.new(0.5, 0, 0.25, 0)
celebrationBanner.Size = UDim2.new(0, 420, 0, 64)
celebrationBanner.BackgroundColor3 = Color3.fromRGB(255, 195, 25)
celebrationBanner.Visible = false
celebrationBanner.ZIndex = 18
celebrationBanner.Parent = screenGui
addCorner(celebrationBanner, 16)
local celebStroke = addStroke(celebrationBanner, Color3.fromRGB(255, 250, 210), 3)

local celebConstraint = Instance.new("UISizeConstraint")
celebConstraint.MinSize = Vector2.new(220, 40)
celebConstraint.MaxSize = Vector2.new(440, 68)
celebConstraint.Parent = celebrationBanner

local celebGrad = Instance.new("UIGradient")
celebGrad.Color = ColorSequence.new(Color3.fromRGB(255, 230, 85), Color3.fromRGB(245, 150, 15))
celebGrad.Rotation = 90
celebGrad.Parent = celebrationBanner

local celebLabel = Instance.new("TextLabel")
celebLabel.Size = UDim2.new(1, -24, 1, -12)
celebLabel.Position = UDim2.new(0, 12, 0, 6)
celebLabel.BackgroundTransparency = 1
celebLabel.Text = "FINISH REACHED!"
celebLabel.TextColor3 = Color3.fromRGB(28, 18, 6)
celebLabel.Font = Enum.Font.FredokaOne
celebLabel.TextScaled = true
celebLabel.ZIndex = 19
celebLabel.Parent = celebrationBanner

local bannerVersion = 0

local function showBanner(text: string, bgTop: Color3, bgBot: Color3, textColor: Color3, duration: number)
	bannerVersion += 1
	local myVersion = bannerVersion

	celebLabel.Text = text
	celebLabel.TextColor3 = textColor
	celebLabel.TextTransparency = 0
	celebGrad.Color = ColorSequence.new(bgTop, bgBot)
	celebStroke.Color = bgTop:Lerp(Color3.new(1, 1, 1), 0.5)
	celebStroke.Transparency = 0

	celebrationBanner.Visible = true
	celebrationBanner.Size = UDim2.new(0.68, 0, 0, 44)
	celebrationBanner.Position = UDim2.new(0.5, 0, 0.20, 0)
	celebrationBanner.BackgroundTransparency = 0.2

	TweenService:Create(
		celebrationBanner,
		TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{
			Size = UDim2.new(0.76, 0, 0, 64),
			Position = UDim2.new(0.5, 0, 0.25, 0),
			BackgroundTransparency = 0,
		}
	):Play()

	task.delay(duration, function()
		if bannerVersion ~= myVersion then
			return
		end
		local info = TweenInfo.new(0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		local fadeOut = TweenService:Create(celebrationBanner, info, {
			Position = UDim2.new(0.5, 0, 0.18, 0),
			BackgroundTransparency = 1,
		})
		TweenService:Create(celebLabel, info, { TextTransparency = 1 }):Play()
		TweenService:Create(celebStroke, info, { Transparency = 1 }):Play()
		fadeOut:Play()
		fadeOut.Completed:Connect(function()
			if bannerVersion == myVersion then
				celebrationBanner.Visible = false
			end
		end)
	end)
end

--------------------------------------------------------------------------------
-- 5. FLOATING DOPAMINE POPUPS & SCREEN FLASH
--------------------------------------------------------------------------------
local function spawnTextPopup(text: string, color: Color3, big: boolean)
	local lbl = Instance.new("TextLabel")
	lbl.AnchorPoint = Vector2.new(0.5, 0.5)
	local randX = 0.5 + (math.random(-12, 12) / 100)
	local randY = 0.56 + (math.random(-6, 6) / 100)
	lbl.Position = UDim2.fromScale(randX, randY)
	lbl.Size = if big then UDim2.new(0, 210, 0, 46) else UDim2.new(0, 126, 0, 32)
	lbl.BackgroundTransparency = 1
	lbl.Text = text
	lbl.TextColor3 = color
	lbl.Font = Enum.Font.FredokaOne
	lbl.TextScaled = true
	lbl.TextTransparency = 0
	lbl.Parent = popupLayer

	local stroke = Instance.new("UIStroke")
	stroke.Thickness = if big then 3 else 2
	stroke.Color = Color3.fromRGB(10, 14, 24)
	stroke.Parent = lbl

	local targetY = randY - (if big then 0.17 else 0.11)
	local duration = if big then 0.92 else 0.68

	local tween = TweenService:Create(
		lbl,
		TweenInfo.new(duration, Enum.EasingStyle.Cubic, Enum.EasingDirection.Out),
		{
			Position = UDim2.fromScale(randX, targetY),
			TextTransparency = 1,
		}
	)
	local strokeTween = TweenService:Create(
		stroke,
		TweenInfo.new(duration, Enum.EasingStyle.Cubic, Enum.EasingDirection.Out),
		{ Transparency = 1 }
	)

	tween:Play()
	strokeTween:Play()
	tween.Completed:Connect(function()
		lbl:Destroy()
	end)
end

local function triggerScreenFlash(color: Color3)
	flashOverlay.BackgroundColor3 = color
	flashOverlay.BackgroundTransparency = 0.35
	TweenService:Create(
		flashOverlay,
		TweenInfo.new(0.75, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ BackgroundTransparency = 1 }
	):Play()
end

--------------------------------------------------------------------------------
-- RESPONSIVE LAYOUT & INPUT PROMPT UPDATER
--------------------------------------------------------------------------------
local function updateActionButtonLabels()
	local pref = getPreferredInput()
	local isKeyboard = (pref == Enum.PreferredInput.KeyboardAndMouse)
	local isGamepad = (pref == Enum.PreferredInput.Gamepad)

	local autoHint = if isKeyboard then " [R]" elseif isGamepad then " [X]" else ""
	local muteHint = if isKeyboard then " [M]" else ""

	if autoRunEnabled then
		autoRunBtn.Text = "🏃 AUTO-RUN: ON" .. autoHint
		autoRunBtn.BackgroundColor3 = Color3.fromRGB(0, 185, 235)
		autoRunBtn.TextColor3 = Color3.fromRGB(10, 20, 34)
		autoRunStroke.Color = Color3.fromRGB(150, 245, 255)
	else
		autoRunBtn.Text = "🏃 AUTO-RUN: OFF" .. autoHint
		autoRunBtn.BackgroundColor3 = Color3.fromRGB(36, 44, 66)
		autoRunBtn.TextColor3 = Color3.fromRGB(220, 232, 250)
		autoRunStroke.Color = Color3.fromRGB(90, 120, 170)
	end

	if isMuted then
		muteBtn.Text = "🔇 SFX: OFF" .. muteHint
		muteBtn.BackgroundColor3 = Color3.fromRGB(65, 30, 42)
		muteBtn.TextColor3 = Color3.fromRGB(255, 175, 190)
		muteStroke.Color = Color3.fromRGB(220, 85, 110)
	else
		muteBtn.Text = "🔊 SFX: ON" .. muteHint
		muteBtn.BackgroundColor3 = Color3.fromRGB(28, 38, 58)
		muteBtn.TextColor3 = Color3.fromRGB(210, 235, 255)
		muteStroke.Color = Color3.fromRGB(80, 130, 190)
	end

	touchSteerBar.Visible = autoRunEnabled and (pref == Enum.PreferredInput.Touch)
	if not touchSteerBar.Visible then
		touchSteerLeft = false
		touchSteerRight = false
		touchBrake = false
	end
end

local function applyResponsiveLayout()
	local camera = workspace.CurrentCamera
	local vp = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local pref = getPreferredInput()
	local isTouch = (pref == Enum.PreferredInput.Touch)
	local isPortrait = vp.Y > vp.X
	local isCompact = isTouch or vp.X < 820 or vp.Y < 500

	if isCompact then
		rebirthBtn.Parent = mobileActionPanel
		autoRunBtn.Parent = mobileActionPanel
		muteBtn.Parent = mobileActionPanel
		mobileActionPanel.Visible = true

		if isPortrait then
			progressContainer.Size = UDim2.new(0.92, 0, 0, 46)
			progressContainer.Position = UDim2.new(0.5, 0, 0, 6)
			warningBanner.Size = UDim2.new(0.90, 0, 0, 32)
			warningBanner.Position = UDim2.new(0.5, 0, 0, 56)

			local sideScale = math.clamp(vp.X / 480, 0.68, 0.86)
			leftPanel.AnchorPoint = Vector2.new(0, 0)
			leftPanel.Position = UDim2.new(0, 8, 0, 96)
			leftPanel.Size = UDim2.new(0, 185, 0, 0)
			leftPanelScale.Scale = sideScale

			mobileActionPanel.AnchorPoint = Vector2.new(1, 0)
			mobileActionPanel.Position = UDim2.new(1, -8, 0, 96)
			mobileActionPanel.Size = UDim2.new(0, 178, 0, 0)
			mobileActionScale.Scale = sideScale

			-- Keep Speedometer cleanly centered above bottom thumbstick/jump area in Portrait
			speedoPill.Position = UDim2.new(0.5, 0, 1, -14)
			speedoScale.Scale = 0.78
		else
			progressContainer.Size = UDim2.new(0.44, 0, 0, 44)
			progressContainer.Position = UDim2.new(0.5, 0, 0, 6)
			warningBanner.Size = UDim2.new(0.42, 0, 0, 30)
			warningBanner.Position = UDim2.new(0.5, 0, 0, 54)

			local sideScale = math.clamp(math.min(vp.X / 960, vp.Y / 520), 0.64, 0.85)
			leftPanel.AnchorPoint = Vector2.new(0, 0)
			leftPanel.Position = UDim2.new(0, 10, 0, 8)
			leftPanel.Size = UDim2.new(0, 195, 0, 0)
			leftPanelScale.Scale = sideScale

			mobileActionPanel.AnchorPoint = Vector2.new(1, 0)
			mobileActionPanel.Position = UDim2.new(1, -10, 0, 8)
			mobileActionPanel.Size = UDim2.new(0, 184, 0, 0)
			mobileActionScale.Scale = sideScale

			speedoPill.Position = UDim2.new(0.5, 0, 1, -10)
			speedoScale.Scale = 0.84
		end
	else
		rebirthBtn.Parent = leftPanel
		autoRunBtn.Parent = leftPanel
		muteBtn.Parent = leftPanel
		mobileActionPanel.Visible = false

		progressContainer.Size = UDim2.new(0.46, 0, 0, 52)
		progressContainer.Position = UDim2.new(0.5, 0, 0, 8)
		warningBanner.Size = UDim2.new(0.42, 0, 0, 38)
		warningBanner.Position = UDim2.new(0.5, 0, 0, 66)

		local scale = math.clamp(math.min(vp.X / 1150, vp.Y / 680), 0.74, 1.0)
		leftPanel.AnchorPoint = Vector2.new(0, 0.5)
		leftPanel.Position = UDim2.new(0, 14, 0.55, 0)
		leftPanel.Size = UDim2.new(0, 216, 0, 0)
		leftPanelScale.Scale = scale

		speedoPill.Position = UDim2.new(0.5, 0, 1, -14)
		speedoScale.Scale = 1.0
	end

	updateActionButtonLabels()
end

--------------------------------------------------------------------------------
-- STAT DISPLAY UPDATES & ACTION HANDLERS
--------------------------------------------------------------------------------
local function refreshStatsUI()
	local speed = speedStat.Value
	local wins = winsStat.Value
	local rebirths = rebirthsStat.Value
	local mult = 1 + rebirths
	local cost = getRebirthCost(rebirths)

	local pref = getPreferredInput()
	local rebirthHint = if pref == Enum.PreferredInput.KeyboardAndMouse
		then " [E]"
		elseif pref == Enum.PreferredInput.Gamepad then " [Y]"
		else ""

	speedLabel.Text = "⚡ Speed: " .. formatNumber(speed)
	winsLabel.Text = "🏆 Wins: " .. formatNumber(wins)
	rebirthsLabel.Text = "🔄 Rebirths: " .. formatNumber(rebirths)
	multLabel.Text = "✨ Multiplier: x" .. tostring(mult)

	local progress = math.clamp(speed / math.max(1, cost), 0, 1)
	rebirthFill.Size = UDim2.new(progress, 0, 1, 0)
	rebirthBtnText.Text = "REBIRTH (" .. formatNumber(cost) .. " ⚡)" .. rebirthHint

	if speed >= cost then
		rebirthBtn.BackgroundColor3 = Color3.fromRGB(28, 195, 95)
		rebirthBtnStroke.Color = Color3.fromRGB(140, 255, 180)
		rebirthBtnText.TextColor3 = Color3.fromRGB(255, 255, 255)
		rebirthFill.BackgroundTransparency = 0.8
	else
		rebirthBtn.BackgroundColor3 = Color3.fromRGB(34, 42, 64)
		rebirthBtnStroke.Color = Color3.fromRGB(95, 115, 150)
		rebirthBtnText.TextColor3 = Color3.fromRGB(205, 218, 240)
		rebirthFill.BackgroundTransparency = 0.45
	end
end

local function toggleAutoRun()
	autoRunEnabled = not autoRunEnabled
	updateActionButtonLabels()
end

local function toggleMute()
	isMuted = not isMuted
	if masterFader then
		masterFader.Volume = if isMuted then 0 else 1
	end
	if isMuted then
		stopSfx("WaveRoar")
		stopSfx("WarningSiren")
	end
	updateActionButtonLabels()
end

local function tryRebirth()
	local cost = getRebirthCost(rebirthsStat.Value)
	if speedStat.Value >= cost then
		RebirthRequest:FireServer()
	end
end

speedStat.Changed:Connect(function(newVal: number)
	local delta = newVal - lastKnownSpeed
	lastKnownSpeed = newVal
	refreshStatsUI()

	if delta > 0 then
		popScale(speedRow)
		if expectedOrbGain > 0 then
			local consumed = math.min(delta, expectedOrbGain)
			expectedOrbGain -= consumed
			delta -= consumed
		end
		if delta > 0 then
			passivePopupAccum += delta
			local threshold = math.max(3, 3 * (1 + rebirthsStat.Value))
			if passivePopupAccum >= threshold then
				spawnTextPopup("+" .. formatNumber(passivePopupAccum) .. " ⚡", Color3.fromRGB(115, 255, 200), false)
				passivePopupAccum = 0
			end
		end
	end
end)

winsStat.Changed:Connect(function()
	refreshStatsUI()
	popScale(winsRow)
end)

rebirthsStat.Changed:Connect(function()
	refreshStatsUI()
	popScale(rebirthsRow)
end)

rebirthBtn.MouseButton1Click:Connect(tryRebirth)
autoRunBtn.MouseButton1Click:Connect(toggleAutoRun)
muteBtn.MouseButton1Click:Connect(toggleMute)

local function bindCameraViewport(cam: Camera?)
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(applyResponsiveLayout)
	end
end
bindCameraViewport(workspace.CurrentCamera)
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	bindCameraViewport(workspace.CurrentCamera)
	applyResponsiveLayout()
end)
pcall(function()
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(function()
		applyResponsiveLayout()
		refreshStatsUI()
	end)
end)

applyResponsiveLayout()
refreshStatsUI()

--------------------------------------------------------------------------------
-- CROSS-PLATFORM INPUT ACTION SYSTEM
--------------------------------------------------------------------------------
local steerInputAction: InputAction? = nil

do
	local ok = pcall(function()
		local playerScripts = localPlayer:WaitForChild("PlayerScripts")
		local oldCtx = playerScripts:FindFirstChild("TsunamiInputContext")
		if oldCtx then
			oldCtx:Destroy()
		end

		local inputContext = Instance.new("InputContext")
		inputContext.Name = "TsunamiInputContext"
		inputContext.Enabled = true
		inputContext.Priority = 100
		inputContext.Sink = false
		inputContext.Parent = playerScripts

		local steerAction = Instance.new("InputAction")
		steerAction.Name = "AutoRunSteer"
		steerAction.Type = Enum.InputActionType.Direction2D
		steerAction.Parent = inputContext

		local kbWasd = Instance.new("InputBinding")
		kbWasd.Name = "KeyboardWASD"
		kbWasd.Left = Enum.KeyCode.A
		kbWasd.Right = Enum.KeyCode.D
		kbWasd.Up = Enum.KeyCode.W
		kbWasd.Down = Enum.KeyCode.S
		kbWasd.Parent = steerAction

		local kbArrows = Instance.new("InputBinding")
		kbArrows.Name = "KeyboardArrows"
		kbArrows.Left = Enum.KeyCode.Left
		kbArrows.Right = Enum.KeyCode.Right
		kbArrows.Up = Enum.KeyCode.Up
		kbArrows.Down = Enum.KeyCode.Down
		kbArrows.Parent = steerAction

		local gpStick = Instance.new("InputBinding")
		gpStick.Name = "GamepadThumbstick"
		gpStick.KeyCode = Enum.KeyCode.Thumbstick1
		gpStick.Parent = steerAction

		steerInputAction = steerAction

		local autoRunAction = Instance.new("InputAction")
		autoRunAction.Name = "ToggleAutoRun"
		autoRunAction.Type = Enum.InputActionType.Bool
		autoRunAction.Parent = inputContext
		local arKb = Instance.new("InputBinding")
		arKb.KeyCode = Enum.KeyCode.R
		arKb.Parent = autoRunAction
		local arGp = Instance.new("InputBinding")
		arGp.KeyCode = Enum.KeyCode.ButtonX
		arGp.Parent = autoRunAction
		autoRunAction.Pressed:Connect(toggleAutoRun)

		local rebirthAction = Instance.new("InputAction")
		rebirthAction.Name = "TriggerRebirth"
		rebirthAction.Type = Enum.InputActionType.Bool
		rebirthAction.Parent = inputContext
		local rbKb = Instance.new("InputBinding")
		rbKb.KeyCode = Enum.KeyCode.E
		rbKb.Parent = rebirthAction
		local rbGp = Instance.new("InputBinding")
		rbGp.KeyCode = Enum.KeyCode.ButtonY
		rbGp.Parent = rebirthAction
		rebirthAction.Pressed:Connect(tryRebirth)

		local muteAction = Instance.new("InputAction")
		muteAction.Name = "ToggleMute"
		muteAction.Type = Enum.InputActionType.Bool
		muteAction.Parent = inputContext
		local mtKb = Instance.new("InputBinding")
		mtKb.KeyCode = Enum.KeyCode.M
		mtKb.Parent = muteAction
		muteAction.Pressed:Connect(toggleMute)
	end)

	if not ok then
		steerInputAction = nil
	end
end

--------------------------------------------------------------------------------
-- SERVER GAME EVENTS HANDLER
--------------------------------------------------------------------------------
GameEvent.OnClientEvent:Connect(function(eventType: string, payload: { [string]: any }?)
	local data = payload or {}

	if eventType == "OrbCollected" then
		local amount = (data.amount :: number?) or 5
		local baseValue = (data.baseValue :: number?) or 5
		local isSuper = (data.isSuper :: boolean?) == true
		local combo = (data.combo :: number?) or 1
		local window = (data.comboWindow :: number?) or 3.0
		local color = (data.color :: Color3?) or Color3.fromRGB(85, 255, 195)
		local orbId = data.orbId :: number?
		local respawnTime = (data.respawnTime :: number?) or 7

		expectedOrbGain += amount
		comboCount = combo
		comboDuration = window
		comboExpiresAt = os.clock() + window

		local prefix = if isSuper then "★ SUPER +" else "+"
		spawnTextPopup(prefix .. formatNumber(amount) .. " ⚡", color, true)

		if combo >= 2 then
			local bonusPct = (combo - 1) * 20
			comboLabel.Text = string.format("🔥 COMBO x%d (+%d%%)", combo, bonusPct)
			comboPill.Visible = true
			popScale(comboPill)
		end

		local pitch = (if isSuper then 1.25 elseif baseValue >= 40 then 1.18 elseif baseValue >= 15 then 1.06 else 0.94) + (combo - 1) * 0.06
		playSfx("OrbCollect", math.min(pitch, 1.55))

		if orbId then
			hiddenOrbs[orbId] = os.clock() + respawnTime
			setLocalOrbVisible(orbId, false)
		end

	elseif eventType == "TurboBoost" then
		local dur = (data.duration :: number?) or 2.2
		local amount = (data.amount :: number?) or 10
		local color = (data.color :: Color3?) or Color3.fromRGB(0, 245, 255)
		expectedOrbGain += amount
		turboBoostUntil = os.clock() + dur
		triggerScreenFlash(Color3.fromRGB(60, 240, 255))
		playSfx("TurboBoost", 1.05)
		spawnTextPopup("🚀 TURBO! +" .. formatNumber(amount) .. " ⚡", color, true)

	elseif eventType == "TsunamiWarning" then
		isWaveWarning = true
		isWaveActive = false
		warningWaveName = (data.waveName :: string?) or "TSUNAMI"
		warningWaveColor = (data.waveColor :: Color3?) or Color3.fromRGB(0, 145, 255)
		warningEndTime = os.clock() + ((data.countdown :: number?) or 4)
		activeWaveZ = -1250
		waveIcon.BackgroundColor3 = warningWaveColor
		waveIcon.Visible = true
		warningBanner.Visible = true
		playSfx("WarningSiren", 1.0)

	elseif eventType == "TsunamiStart" then
		isWaveWarning = false
		isWaveActive = true
		activeWaveName = (data.waveName :: string?) or "TSUNAMI"
		activeWaveColor = (data.waveColor :: Color3?) or Color3.fromRGB(0, 145, 255)
		activeWaveZ = (data.startZ :: number?) or -1250
		waveIcon.BackgroundColor3 = activeWaveColor
		waveIcon.Visible = true
		warningBanner.Visible = true
		stopSfx("WarningSiren")

	elseif eventType == "TsunamiEnd" then
		isWaveWarning = false
		isWaveActive = false
		waveIcon.Visible = false
		warningBanner.Visible = false
		stopSfx("WaveRoar")

	elseif eventType == "TsunamiHit" then
		local waveColor = (data.waveColor :: Color3?) or Color3.fromRGB(0, 175, 255)
		local recoveryTime = (data.recoveryTime :: number?) or 1.2
		comboCount = 0
		comboPill.Visible = false
		turboBoostUntil = 0
		triggerScreenFlash(waveColor)
		hitShakeTime = 0.75
		playSfx("WaveHit", 1.0)

		local char = localPlayer.Character
		if char then
			local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
			local hum = char:FindFirstChildOfClass("Humanoid")
			if hrp and hum then
				hum.PlatformStand = true
				local mass = hrp.AssemblyMass
				hrp:ApplyImpulse(Vector3.new(math.random(-14, 14) * mass, 58 * mass, 135 * mass))
				hrp:ApplyAngularImpulse(Vector3.new(math.random(-16, 16) * mass, math.random(-16, 16) * mass, math.random(-16, 16) * mass))
				task.delay(recoveryTime + 0.05, function()
					if hum and hum.Parent then
						hum.PlatformStand = false
					end
				end)
			end
		end

	elseif eventType == "Win" then
		local winsGained = (data.winsGained :: number?) or 1
		triggerScreenFlash(Color3.fromRGB(255, 225, 70))
		playSfx("WinFanfare", 1.0)
		showBanner(
			"🏆 VICTORY! +" .. tostring(winsGained) .. (if winsGained == 1 then " WIN!" else " WINS!"),
			Color3.fromRGB(255, 235, 95),
			Color3.fromRGB(245, 160, 15),
			Color3.fromRGB(30, 18, 4),
			2.4
		)

	elseif eventType == "Rebirth" then
		local newRebirths = (data.newRebirths :: number?) or 1
		local mult = (data.multiplier :: number?) or 2
		local trailColor = (data.trailColor :: Color3?) or Color3.fromRGB(255, 215, 50)
		triggerScreenFlash(trailColor)
		playSfx("RebirthPowerup", 1.0)
		showBanner(
			"✨ REBIRTH " .. tostring(newRebirths) .. "! SPEED x" .. tostring(mult) .. " ✨",
			Color3.fromRGB(255, 235, 95),
			Color3.fromRGB(255, 145, 35),
			Color3.fromRGB(28, 16, 6),
			2.6
		)

	elseif eventType == "ZoneEntered" then
		local zoneName = (data.zoneName :: string?) or ""
		local zoneColor = (data.zoneColor :: Color3?) or Color3.fromRGB(0, 215, 255)
		if zoneName ~= "" then
			showBanner(
				zoneName .. "!",
				zoneColor:Lerp(Color3.new(1, 1, 1), 0.2),
				zoneColor:Lerp(Color3.new(0, 0, 0), 0.15),
				Color3.fromRGB(14, 18, 30),
				1.35
			)
		end
	end
end)

--------------------------------------------------------------------------------
-- MAIN CLIENT RENDER LOOP
--------------------------------------------------------------------------------
RunService.Heartbeat:Connect(function(dt: number)
	local now = os.clock()
	local char = localPlayer.Character
	local hrp = if char then (char:FindFirstChild("HumanoidRootPart") :: BasePart?) else nil
	local humanoid = if char then char:FindFirstChildOfClass("Humanoid") else nil
	local camera = workspace.CurrentCamera

	-- Restore locally hidden per-player orbs
	for orbId, restoreAt in pairs(hiddenOrbs) do
		if now >= restoreAt then
			hiddenOrbs[orbId] = nil
			setLocalOrbVisible(orbId, true)
		end
	end

	-- Sync live tsunami state
	local attrActive = workspace:GetAttribute("TsunamiActive") == true
	local attrZ = workspace:GetAttribute("TsunamiZ")
	if attrActive and typeof(attrZ) == "number" then
		isWaveActive = true
		activeWaveZ = attrZ
		local attrName = workspace:GetAttribute("TsunamiName")
		if typeof(attrName) == "string" and attrName ~= "" then
			activeWaveName = attrName
		end
		local attrColor = workspace:GetAttribute("TsunamiColor")
		if typeof(attrColor) == "Color3" then
			activeWaveColor = attrColor
		end
		waveIcon.BackgroundColor3 = activeWaveColor
		waveIcon.Visible = true
		warningBanner.Visible = true
	elseif not attrActive and not isWaveWarning and isWaveActive then
		isWaveActive = false
		waveIcon.Visible = false
		warningBanner.Visible = false
		stopSfx("WaveRoar")
	end

	-- 1. Update Progress Bar, Biome Pill & Live Speedometer
	local playerPos = if hrp then hrp.Position else Vector3.new(0, 22, 15)
	local distMeters = math.clamp(math.floor(-playerPos.Z), 0, TRACK_LENGTH)
	local progressPct = math.clamp((-playerPos.Z) / TRACK_LENGTH, 0, 1)

	playerDot.Position = UDim2.new(progressPct, 0, 0.5, 0)
	progressHeader.Text = string.format("SPAWN  •  %d%% (%dm / %dm)  •  FINISH", math.floor(progressPct * 100), distMeters, TRACK_LENGTH)

	local bLabel, bColor = getBiomeForZ(playerPos.Z)
	biomeLabel.Text = bLabel
	biomeLabel.TextColor3 = bColor

	local ws = if humanoid then humanoid.WalkSpeed else 16
	local isTurbo = now < turboBoostUntil
	velocityLabel.Text = (if isTurbo then "🚀 " else "⚡ ") .. tostring(math.floor(ws + 0.5)) .. " SPD"
	velocityLabel.TextColor3 = if isTurbo then Color3.fromRGB(90, 250, 255) else Color3.fromRGB(240, 250, 255)
	local speedPct = math.clamp((ws - 16) / (190 - 16), 0.06, 1)
	speedBarFill.Size = UDim2.new(speedPct, 0, 1, 0)
	local barColor = if isTurbo
		then Color3.fromRGB(0, 250, 255)
		elseif speedPct > 0.75 then Color3.fromRGB(255, 65, 115)
		elseif speedPct > 0.45 then Color3.fromRGB(255, 205, 45)
		else bColor
	speedBarFill.BackgroundColor3 = barColor
	speedoStroke.Color = barColor

	-- Update Combo Streak countdown bar
	if comboCount >= 2 then
		local remain = comboExpiresAt - now
		if remain <= 0 then
			comboCount = 0
			comboPill.Visible = false
		else
			comboTimerBar.Size = UDim2.new(math.clamp(remain / math.max(0.1, comboDuration), 0, 1), 0, 0, 4)
		end
	end

	-- 2. Update Tsunami Icon, Warning Banner & Proximity Wave Roar Audio
	local roarPlayer = audioPlayers["WaveRoar"]
	if isWaveWarning then
		local remain = math.max(0, warningEndTime - now)
		local pulse = 0.5 + 0.5 * math.sin(now * 16)
		warningBanner.BackgroundColor3 = warningWaveColor:Lerp(Color3.fromRGB(16, 20, 34), 0.55 + pulse * 0.25)
		warningStroke.Color = warningWaveColor:Lerp(Color3.new(1, 1, 1), pulse * 0.6)
		warningLabel.Text = string.format("⚠️ %s IN %.1fs — FIND A BUNKER! ⚠️", warningWaveName, remain)
		waveIcon.Position = UDim2.new(1, 0, 0.5, 0)
		waveIconStroke.Color = Color3.new(1, 1, 1)
	elseif isWaveActive then
		local wavePct = math.clamp((-activeWaveZ) / TRACK_LENGTH, 0, 1)
		waveIcon.Position = UDim2.new(wavePct, 0, 0.5, 0)

		local pulse = 0.5 + 0.5 * math.sin(now * 14)
		local safeNow = isPlayerInSafeBunker(playerPos)
		local distToWave = math.max(0, math.abs(playerPos.Z - activeWaveZ))
		if safeNow then
			warningBanner.BackgroundColor3 = Color3.fromRGB(18, 62, 38)
			warningStroke.Color = Color3.fromRGB(70, 255, 145)
			warningLabel.Text = "🛡️ SAFE! WAIT FOR " .. activeWaveName .. " TO PASS"
		else
			warningBanner.BackgroundColor3 = activeWaveColor:Lerp(Color3.fromRGB(18, 18, 34), 0.55 + pulse * 0.2)
			warningStroke.Color = activeWaveColor:Lerp(Color3.new(1, 1, 1), pulse * 0.5)
			warningLabel.Text = string.format("🌊 %s APPROACHING! (%dm)", activeWaveName, math.floor(distToWave))
		end

		if roarPlayer and not isMuted then
			local proximity = math.clamp(1 - (distToWave / 240), 0, 1)
			local targetVol = (proximity ^ 1.4) * 0.62
			if targetVol > 0.02 then
				roarPlayer.Volume = targetVol
				if not roarPlayer.IsPlaying and roarPlayer.IsReady then
					roarPlayer:Play()
				end
			elseif roarPlayer.IsPlaying then
				roarPlayer:Stop()
			end
		end
	elseif roarPlayer and roarPlayer.IsPlaying then
		roarPlayer:Stop()
	end

	-- Pulse Rebirth button softly when affordable
	if speedStat.Value >= getRebirthCost(rebirthsStat.Value) then
		local p = 0.5 + 0.5 * math.sin(now * 7)
		rebirthBtnStroke.Color = Color3.fromRGB(90, 255, 155):Lerp(Color3.new(1, 1, 1), p * 0.6)
	end

	-- 3. Cross-Platform Auto-Run
	if autoRunEnabled and humanoid and humanoid.Health > 0 and not humanoid.PlatformStand then
		local steerX = 0
		local brakeActive = touchBrake

		if steerInputAction then
			local ok, stateVec = pcall(function()
				return (steerInputAction :: InputAction):GetState()
			end)
			if ok and typeof(stateVec) == "Vector2" then
				if math.abs(stateVec.X) > 0.12 then
					steerX = math.clamp(stateVec.X, -1, 1)
				end
				if stateVec.Y < -0.25 then
					brakeActive = true
				end
			end
		end

		if touchSteerLeft then
			steerX = -1
		elseif touchSteerRight then
			steerX = 1
		end

		local forwardZ = if brakeActive then 0 else -1
		if steerX ~= 0 or forwardZ ~= 0 then
			humanoid:Move(Vector3.new(steerX * 0.95, 0, forwardZ), false)
		end
	end

	-- 4. Dynamic Camera FOV (70 to 100 during Turbo!) + Screen-Edge Speed Lines
	if camera and humanoid then
		local fovAlpha = math.clamp((ws - 16) / (165 - 16), 0, 1)
		local targetFov = 70 + fovAlpha * 24 + (if isTurbo then 8 else 0)
		camera.FieldOfView = camera.FieldOfView + (targetFov - camera.FieldOfView) * math.min(1, dt * 8)

		local lineIntensity = if isTurbo then 0.85 else math.clamp((ws - 65) / 95, 0, 0.65)
		local moving = if hrp then (hrp.AssemblyLinearVelocity.Magnitude > 18) else false
		if not moving then
			lineIntensity = 0
		end
		for _, sl in ipairs(speedLines) do
			if lineIntensity > 0.02 then
				local flicker = 0.6 + 0.4 * math.sin(now * 28 + sl.phase)
				sl.frame.BackgroundTransparency = 1 - (lineIntensity * flicker * 0.65)
				sl.frame.Size = UDim2.new(0.05 + lineIntensity * 0.08 * flicker, 0, 0, 3)
				sl.frame.BackgroundColor3 = if isTurbo then Color3.fromRGB(90, 250, 255) else Color3.fromRGB(220, 248, 255)
			else
				sl.frame.BackgroundTransparency = 1
			end
		end
	end

	-- 5. Subtle Camera Shake intensifying within 140 studs of Tsunami (+ hit punch)
	if humanoid then
		local shakeStrength = 0
		if isWaveActive and hrp then
			local dist = math.abs(playerPos.Z - activeWaveZ)
			if dist < 140 then
				shakeStrength = (((140 - dist) / 140) ^ 1.55) * 0.9
			end
		end
		if hitShakeTime > 0 then
			hitShakeTime = math.max(0, hitShakeTime - dt)
			shakeStrength = math.max(shakeStrength, (hitShakeTime / 0.75) * 1.8)
		end

		if shakeStrength > 0.01 then
			local offset = Vector3.new(
				(math.random() * 2 - 1) * shakeStrength,
				(math.random() * 2 - 1) * shakeStrength,
				0
			)
			humanoid.CameraOffset = humanoid.CameraOffset:Lerp(offset, math.min(1, dt * 28))
		else
			humanoid.CameraOffset = humanoid.CameraOffset:Lerp(Vector3.zero, math.min(1, dt * 14))
		end
	end
end)
