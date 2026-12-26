--!strict
--[[
	+1 Speed Tsunami Escape — ClientMain.client.luau
	Place in: StarterPlayerScripts
	Responsive cross-platform HUD (Desktop/Mobile/Gamepad via PreferredInput + DeviceSafeInsets),
	Input Action System Auto-Run + hotkeys, per-player Speed Orb visual cooldowns,
	modern Roblox Audio API SFX with Mute toggle, dynamic FOV, camera shake, and smooth banners.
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
local lastKnownSpeed = speedStat.Value
local passivePopupAccum = 0
local expectedOrbGain = 0

-- Touch Auto-Run steer state (active when Touch player taps on-screen steer/brake pills)
local touchSteerLeft = false
local touchSteerRight = false
local touchBrake = false

-- Per-player orb visual cooldown tracker (orbId -> restoreClockTime)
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

--------------------------------------------------------------------------------
-- MODERN ROBLOX AUDIO API SYSTEM (AudioPlayer -> Wire -> AudioFader -> AudioDeviceOutput)
--------------------------------------------------------------------------------
local AUDIO_ASSETS = {
	OrbCollect = { primary = "rbxassetid://93529351909119", fallback = "rbxassetid://2415965014", volume = 0.55, looping = false },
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

		-- Automatic fallback if primary asset fails to become ready within 4 seconds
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
	end

	local haloPart = folder:FindFirstChild("OrbHalo_" .. tostring(orbId))
	if haloPart and haloPart:IsA("BasePart") then
		haloPart.LocalTransparencyModifier = if visible then 0 else 1
	end
end

--------------------------------------------------------------------------------
-- BUILD RESPONSIVE PROCEDURAL HUD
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

-- Fullscreen impact flash overlay (for tsunami hits)
local flashOverlay = Instance.new("Frame")
flashOverlay.Name = "ImpactFlash"
flashOverlay.Size = UDim2.fromScale(1, 1)
flashOverlay.BackgroundColor3 = Color3.fromRGB(0, 195, 255)
flashOverlay.BackgroundTransparency = 1
flashOverlay.BorderSizePixel = 0
flashOverlay.ZIndex = 20
flashOverlay.Parent = screenGui

-- Popup container
local popupLayer = Instance.new("Frame")
popupLayer.Name = "PopupLayer"
popupLayer.Size = UDim2.fromScale(1, 1)
popupLayer.BackgroundTransparency = 1
popupLayer.ZIndex = 15
popupLayer.Parent = screenGui

--------------------------------------------------------------------------------
-- 1. TOP LIVE PROGRESS BAR (VIBRANT 5-ZONE GRADIENT)
--------------------------------------------------------------------------------
local progressContainer = Instance.new("Frame")
progressContainer.Name = "ProgressContainer"
progressContainer.AnchorPoint = Vector2.new(0.5, 0)
progressContainer.Position = UDim2.new(0.5, 0, 0, 8)
progressContainer.Size = UDim2.new(0.46, 0, 0, 50)
progressContainer.BackgroundColor3 = Color3.fromRGB(14, 18, 30)
progressContainer.BackgroundTransparency = 0.14
progressContainer.Parent = screenGui
addCorner(progressContainer, 14)
addStroke(progressContainer, Color3.fromRGB(70, 140, 225), 2, 0.25)

local sizeConstraint = Instance.new("UISizeConstraint")
sizeConstraint.MinSize = Vector2.new(230, 44)
sizeConstraint.MaxSize = Vector2.new(560, 54)
sizeConstraint.Parent = progressContainer

local progressHeader = Instance.new("TextLabel")
progressHeader.Name = "ProgressText"
progressHeader.Size = UDim2.new(1, -20, 0, 18)
progressHeader.Position = UDim2.new(0, 10, 0, 4)
progressHeader.BackgroundTransparency = 1
progressHeader.Text = "SPAWN  •  0% (0m / 1200m)  •  FINISH"
progressHeader.TextColor3 = Color3.fromRGB(235, 245, 255)
progressHeader.Font = Enum.Font.FredokaOne
progressHeader.TextScaled = true
progressHeader.Parent = progressContainer

local trackBar = Instance.new("Frame")
trackBar.Name = "TrackBar"
trackBar.AnchorPoint = Vector2.new(0.5, 0)
trackBar.Position = UDim2.new(0.5, 0, 0, 27)
trackBar.Size = UDim2.new(1, -28, 0, 12)
-- Pure white base so UIGradient displays true vibrant 5-zone colors without dark multiplication
trackBar.BackgroundColor3 = Color3.new(1, 1, 1)
trackBar.BorderSizePixel = 0
trackBar.Parent = progressContainer
addCorner(trackBar, 6)
addStroke(trackBar, Color3.fromRGB(18, 24, 40), 1.5, 0.2)

local trackGrad = Instance.new("UIGradient")
trackGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0.0, Color3.fromRGB(52, 235, 168)),
	ColorSequenceKeypoint.new(0.25, Color3.fromRGB(0, 215, 255)),
	ColorSequenceKeypoint.new(0.50, Color3.fromRGB(255, 200, 35)),
	ColorSequenceKeypoint.new(0.75, Color3.fromRGB(245, 65, 215)),
	ColorSequenceKeypoint.new(1.0, Color3.fromRGB(255, 50, 75)),
})
trackGrad.Parent = trackBar

-- Subtle Safe Bunker notch markers along the bar
for _, bZ in ipairs(BUNKER_Z_POSITIONS) do
	local pct = math.clamp((-bZ) / TRACK_LENGTH, 0, 1)
	local notch = Instance.new("Frame")
	notch.AnchorPoint = Vector2.new(0.5, 0.5)
	notch.Position = UDim2.new(pct, 0, 0.5, 0)
	notch.Size = UDim2.new(0, 3, 1, 4)
	notch.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	notch.BackgroundTransparency = 0.15
	notch.BorderSizePixel = 0
	notch.ZIndex = 2
	notch.Parent = trackBar
	addCorner(notch, 2)
end

local playerDot = Instance.new("Frame")
playerDot.Name = "PlayerDot"
playerDot.AnchorPoint = Vector2.new(0.5, 0.5)
playerDot.Position = UDim2.new(0, 0, 0.5, 0)
playerDot.Size = UDim2.new(0, 18, 0, 18)
playerDot.BackgroundColor3 = Color3.fromRGB(55, 255, 120)
playerDot.ZIndex = 5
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
waveIcon.ZIndex = 6
waveIcon.Parent = trackBar
addCorner(waveIcon, 99)
local waveIconStroke = addStroke(waveIcon, Color3.fromRGB(220, 250, 255), 2)

--------------------------------------------------------------------------------
-- 2. TOP-CENTER TSUNAMI WARNING BANNER
--------------------------------------------------------------------------------
local warningBanner = Instance.new("Frame")
warningBanner.Name = "TsunamiWarningBanner"
warningBanner.AnchorPoint = Vector2.new(0.5, 0)
warningBanner.Position = UDim2.new(0.5, 0, 0, 64)
warningBanner.Size = UDim2.new(0.42, 0, 0, 38)
warningBanner.BackgroundColor3 = Color3.fromRGB(18, 28, 48)
warningBanner.BackgroundTransparency = 0.1
warningBanner.Visible = false
warningBanner.ZIndex = 8
warningBanner.Parent = screenGui
addCorner(warningBanner, 12)
local warningStroke = addStroke(warningBanner, Color3.fromRGB(0, 220, 255), 2.5)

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
warningLabel.Parent = warningBanner

local warnPadding = Instance.new("UIPadding")
warnPadding.PaddingTop = UDim.new(0, 4)
warnPadding.PaddingBottom = UDim.new(0, 4)
warnPadding.Parent = warningLabel

--------------------------------------------------------------------------------
-- 3. STAT PANEL & RESPONSIVE ACTION PANEL (DESKTOP UNIFIED / MOBILE SPLIT)
--------------------------------------------------------------------------------
local leftPanel = Instance.new("Frame")
leftPanel.Name = "StatPanel"
leftPanel.AnchorPoint = Vector2.new(0, 0.5)
leftPanel.Position = UDim2.new(0, 12, 0.54, 0)
leftPanel.Size = UDim2.new(0, 214, 0, 0)
leftPanel.AutomaticSize = Enum.AutomaticSize.Y
leftPanel.BackgroundColor3 = Color3.fromRGB(14, 18, 30)
leftPanel.BackgroundTransparency = 0.12
leftPanel.Parent = screenGui
addCorner(leftPanel, 15)
addStroke(leftPanel, Color3.fromRGB(70, 130, 220), 2, 0.25)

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

-- Separate action container used on Touch / narrow screens so bottom-left thumbstick stays 100% clear
local mobileActionPanel = Instance.new("Frame")
mobileActionPanel.Name = "MobileActionPanel"
mobileActionPanel.AnchorPoint = Vector2.new(1, 0)
mobileActionPanel.Position = UDim2.new(1, -10, 0, 62)
mobileActionPanel.Size = UDim2.new(0, 178, 0, 0)
mobileActionPanel.AutomaticSize = Enum.AutomaticSize.Y
mobileActionPanel.BackgroundColor3 = Color3.fromRGB(14, 18, 30)
mobileActionPanel.BackgroundTransparency = 0.14
mobileActionPanel.Visible = false
mobileActionPanel.Parent = screenGui
addCorner(mobileActionPanel, 14)
addStroke(mobileActionPanel, Color3.fromRGB(70, 130, 220), 2, 0.25)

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

local function makeStatRow(order: number, labelText: string, accentColor: Color3): TextLabel
	local row = Instance.new("Frame")
	row.LayoutOrder = order
	row.Size = UDim2.new(1, 0, 0, 30)
	row.BackgroundColor3 = Color3.fromRGB(22, 28, 46)
	row.BackgroundTransparency = 0.15
	row.Parent = leftPanel
	addCorner(row, 8)
	addStroke(row, accentColor, 1.4, 0.5)

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(1, -14, 1, 0)
	lbl.Position = UDim2.new(0, 7, 0, 0)
	lbl.BackgroundTransparency = 1
	lbl.Text = labelText
	lbl.TextColor3 = accentColor
	lbl.Font = Enum.Font.FredokaOne
	lbl.TextSize = 16
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.Parent = row
	return lbl
end

local speedLabel = makeStatRow(1, "⚡ Speed: 0", Color3.fromRGB(85, 255, 195))
local winsLabel = makeStatRow(2, "🏆 Wins: 0", Color3.fromRGB(255, 215, 65))
local rebirthsLabel = makeStatRow(3, "🔄 Rebirths: 0", Color3.fromRGB(245, 115, 255))
local multLabel = makeStatRow(4, "✨ Multiplier: x1", Color3.fromRGB(100, 225, 255))

-- Rebirth Button with built-in progress bar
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
rebirthFill.BackgroundTransparency = 0.55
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

-- Auto-Run Toggle Button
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

-- Audio Mute Toggle Button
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
-- 3B. TOUCH AUTO-RUN STEER BAR (ONLY VISIBLE ON TOUCH WHEN AUTO-RUN IS ON)
--------------------------------------------------------------------------------
local touchSteerBar = Instance.new("Frame")
touchSteerBar.Name = "TouchAutoRunSteer"
touchSteerBar.AnchorPoint = Vector2.new(0.5, 1)
touchSteerBar.Position = UDim2.new(0.5, 0, 1, -18)
touchSteerBar.Size = UDim2.new(0, 240, 0, 50)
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
	b.Size = UDim2.new(0, 70, 0, 38)
	b.BackgroundColor3 = color
	b.Text = label
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Font = Enum.Font.FredokaOne
	b.TextSize = 16
	b.AutoButtonColor = true
	b.Parent = touchSteerBar
	addCorner(b, 10)
	addStroke(b, Color3.fromRGB(255, 255, 255), 1.5, 0.4)

	b.MouseButton1Down:Connect(function()
		onState(true)
	end)
	b.MouseButton1Up:Connect(function()
		onState(false)
	end)
	b.MouseLeave:Connect(function()
		onState(false)
	end)
	return b
end

makeSteerPill("SteerLeft", "◀ LEFT", Color3.fromRGB(0, 155, 225), function(down)
	touchSteerLeft = down
end)
makeSteerPill("Brake", "🛑 STOP", Color3.fromRGB(210, 65, 85), function(down)
	touchBrake = down
end)
makeSteerPill("SteerRight", "RIGHT ▶", Color3.fromRGB(0, 155, 225), function(down)
	touchSteerRight = down
end)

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
-- 5. FLOATING "+X ⚡" POPUPS & SCREEN FLASH
--------------------------------------------------------------------------------
local function spawnSpeedPopup(amount: number, color: Color3, big: boolean)
	local lbl = Instance.new("TextLabel")
	lbl.AnchorPoint = Vector2.new(0.5, 0.5)
	local randX = 0.5 + (math.random(-12, 12) / 100)
	local randY = 0.58 + (math.random(-6, 6) / 100)
	lbl.Position = UDim2.fromScale(randX, randY)
	lbl.Size = if big then UDim2.new(0, 165, 0, 44) else UDim2.new(0, 118, 0, 32)
	lbl.BackgroundTransparency = 1
	lbl.Text = "+" .. formatNumber(amount) .. " ⚡"
	lbl.TextColor3 = color
	lbl.Font = Enum.Font.FredokaOne
	lbl.TextScaled = true
	lbl.TextTransparency = 0
	lbl.Parent = popupLayer

	local stroke = Instance.new("UIStroke")
	stroke.Thickness = if big then 3 else 2
	stroke.Color = Color3.fromRGB(10, 14, 24)
	stroke.Parent = lbl

	local targetY = randY - (if big then 0.16 else 0.11)
	local duration = if big then 0.9 else 0.68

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
-- RESPONSIVE LAYOUT & INPUT PROMPT UPDATER (DESKTOP / MOBILE / GAMEPAD)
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
		-- Split StatPanel (top-left) and MobileActionPanel (top-right) so bottom-left Thumbstick,
		-- bottom-right Jump button, and center lane stay completely unobstructed
		rebirthBtn.Parent = mobileActionPanel
		autoRunBtn.Parent = mobileActionPanel
		muteBtn.Parent = mobileActionPanel
		mobileActionPanel.Visible = true

		if isPortrait then
			-- Portrait phone: full-width Progress + Warning at top; compact stats & actions below them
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
		else
			-- Landscape phone / compact window: top-center Progress & Warning, top-left Stats, top-right Actions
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
		end
	else
		-- Desktop / Large Tablet: clean unified left panel scaled safely below top banners
		rebirthBtn.Parent = leftPanel
		autoRunBtn.Parent = leftPanel
		muteBtn.Parent = leftPanel
		mobileActionPanel.Visible = false

		progressContainer.Size = UDim2.new(0.46, 0, 0, 50)
		progressContainer.Position = UDim2.new(0.5, 0, 0, 8)
		warningBanner.Size = UDim2.new(0.42, 0, 0, 38)
		warningBanner.Position = UDim2.new(0.5, 0, 0, 64)

		local scale = math.clamp(math.min(vp.X / 1150, vp.Y / 680), 0.72, 1.0)
		leftPanel.AnchorPoint = Vector2.new(0, 0.5)
		leftPanel.Position = UDim2.new(0, 14, 0.55, 0)
		leftPanel.Size = UDim2.new(0, 214, 0, 0)
		leftPanelScale.Scale = scale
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
		-- Subtract known orb pickup amounts so passive speed popups stay accurate even under lag
		if expectedOrbGain > 0 then
			local consumed = math.min(delta, expectedOrbGain)
			expectedOrbGain -= consumed
			delta -= consumed
		end
		if delta > 0 then
			passivePopupAccum += delta
			local threshold = math.max(3, 3 * (1 + rebirthsStat.Value))
			if passivePopupAccum >= threshold then
				spawnSpeedPopup(passivePopupAccum, Color3.fromRGB(115, 255, 200), false)
				passivePopupAccum = 0
			end
		end
	end
end)

winsStat.Changed:Connect(refreshStatsUI)
rebirthsStat.Changed:Connect(refreshStatsUI)

rebirthBtn.MouseButton1Click:Connect(tryRebirth)
autoRunBtn.MouseButton1Click:Connect(toggleAutoRun)
muteBtn.MouseButton1Click:Connect(toggleMute)

-- Hook ViewportSize & PreferredInput changes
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
-- CROSS-PLATFORM INPUT ACTION SYSTEM (InputContext + InputAction + InputBinding)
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

		-- 1. Direction2D Auto-Run Steering & Braking (Keyboard WASD, Arrows, Gamepad Thumbstick1)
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

		-- 2. Toggle Auto-Run (R on Keyboard, ButtonX on Gamepad)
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

		-- 3. Trigger Rebirth (E on Keyboard, ButtonY on Gamepad)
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

		-- 4. Toggle Mute (M on Keyboard)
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
		local color = (data.color :: Color3?) or Color3.fromRGB(85, 255, 195)
		local orbId = data.orbId :: number?
		local respawnTime = (data.respawnTime :: number?) or 7

		expectedOrbGain += amount
		spawnSpeedPopup(amount, color, true)

		local pitch = if baseValue >= 40 then 1.22 elseif baseValue >= 15 then 1.08 else 0.96
		playSfx("OrbCollect", pitch)

		if orbId then
			hiddenOrbs[orbId] = os.clock() + respawnTime
			setLocalOrbVisible(orbId, false)
		end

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
		triggerScreenFlash(waveColor)
		hitShakeTime = 0.75
		playSfx("WaveHit", 1.0)

		-- Single-source client-side knockback impulse (zero latency, no server double-impulse)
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
			"🏆 FINISH! +" .. tostring(winsGained) .. (if winsGained == 1 then " WIN!" else " WINS!"),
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
				"⚡ ENTERING " .. zoneName .. "!",
				zoneColor:Lerp(Color3.new(1, 1, 1), 0.2),
				zoneColor:Lerp(Color3.new(0, 0, 0), 0.15),
				Color3.fromRGB(14, 18, 30),
				1.35
			)
		end
	end
end)

--------------------------------------------------------------------------------
-- MAIN CLIENT RENDER LOOP (HUD, ORB COOLDOWNS, AUTO-RUN, AUDIO ROAR, FOV, SHAKE)
--------------------------------------------------------------------------------
RunService.Heartbeat:Connect(function(dt: number)
	local now = os.clock()
	local char = localPlayer.Character
	local hrp = if char then (char:FindFirstChild("HumanoidRootPart") :: BasePart?) else nil
	local humanoid = if char then char:FindFirstChildOfClass("Humanoid") else nil
	local camera = workspace.CurrentCamera

	-- Restore locally hidden per-player orbs when their cooldown finishes
	for orbId, restoreAt in pairs(hiddenOrbs) do
		if now >= restoreAt then
			hiddenOrbs[orbId] = nil
			setLocalOrbVisible(orbId, true)
		end
	end

	-- Sync live tsunami state from workspace attributes (covers join-mid-wave cleanly)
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

	-- 1. Update Progress Bar & Player Dot
	local playerPos = if hrp then hrp.Position else Vector3.new(0, 22, 15)
	local distMeters = math.clamp(math.floor(-playerPos.Z), 0, TRACK_LENGTH)
	local progressPct = math.clamp((-playerPos.Z) / TRACK_LENGTH, 0, 1)

	playerDot.Position = UDim2.new(progressPct, 0, 0.5, 0)
	progressHeader.Text = string.format("SPAWN  •  %d%% (%dm / %dm)  •  FINISH", math.floor(progressPct * 100), distMeters, TRACK_LENGTH)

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

		-- Smooth proximity ocean wave roar via Audio API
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

	-- 3. Cross-Platform Auto-Run via Input Action System (+ Touch steer pills)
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

	-- 4. Dynamic Camera FOV (70 to 94 based on WalkSpeed)
	if camera and humanoid then
		local ws = humanoid.WalkSpeed
		local fovAlpha = math.clamp((ws - 16) / (165 - 16), 0, 1)
		local targetFov = 70 + fovAlpha * 24
		camera.FieldOfView = camera.FieldOfView + (targetFov - camera.FieldOfView) * math.min(1, dt * 8)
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
