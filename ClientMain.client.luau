--!strict
--[[
	+1 Speed Tsunami Escape — ClientMain.client.luau
	Place in: StarterPlayerScripts
	100% procedural HUD, progress tracker, warning banners, auto-run, dynamic FOV,
	camera shake, and floating dopamine popups. Zero external Asset IDs. Modern Luau only.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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
-- BUILD PROCEDURAL HUD
--------------------------------------------------------------------------------
local existingGui = playerGui:FindFirstChild("TsunamiEscapeHUD")
if existingGui then
	existingGui:Destroy()
end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "TsunamiEscapeHUD"
screenGui.ResetOnSpawn = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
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
-- 1. TOP LIVE PROGRESS BAR (0% TO 100%)
--------------------------------------------------------------------------------
local progressContainer = Instance.new("Frame")
progressContainer.Name = "ProgressContainer"
progressContainer.AnchorPoint = Vector2.new(0.5, 0)
progressContainer.Position = UDim2.new(0.5, 0, 0, 10)
progressContainer.Size = UDim2.new(0.46, 0, 0, 52)
progressContainer.BackgroundColor3 = Color3.fromRGB(14, 18, 30)
progressContainer.BackgroundTransparency = 0.14
progressContainer.Parent = screenGui
addCorner(progressContainer, 14)
addStroke(progressContainer, Color3.fromRGB(70, 140, 225), 2, 0.25)

local sizeConstraint = Instance.new("UISizeConstraint")
sizeConstraint.MinSize = Vector2.new(300, 50)
sizeConstraint.MaxSize = Vector2.new(580, 56)
sizeConstraint.Parent = progressContainer

local progressHeader = Instance.new("TextLabel")
progressHeader.Name = "ProgressText"
progressHeader.Size = UDim2.new(1, -24, 0, 20)
progressHeader.Position = UDim2.new(0, 12, 0, 4)
progressHeader.BackgroundTransparency = 1
progressHeader.Text = "SPAWN  •  0% (0m / 1200m)  •  FINISH"
progressHeader.TextColor3 = Color3.fromRGB(235, 245, 255)
progressHeader.Font = Enum.Font.FredokaOne
progressHeader.TextSize = 14
progressHeader.Parent = progressContainer

local trackBar = Instance.new("Frame")
trackBar.Name = "TrackBar"
trackBar.AnchorPoint = Vector2.new(0.5, 0)
trackBar.Position = UDim2.new(0.5, 0, 0, 28)
trackBar.Size = UDim2.new(1, -28, 0, 12)
trackBar.BackgroundColor3 = Color3.fromRGB(28, 34, 52)
trackBar.BorderSizePixel = 0
trackBar.Parent = progressContainer
addCorner(trackBar, 6)

-- 5-zone color gradient inside the track bar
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
	notch.BackgroundColor3 = Color3.fromRGB(70, 255, 145)
	notch.BackgroundTransparency = 0.25
	notch.BorderSizePixel = 0
	notch.ZIndex = 2
	notch.Parent = trackBar
	addCorner(notch, 2)
end

-- Live green Player dot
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

-- Live moving Tsunami wave icon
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
warningBanner.Position = UDim2.new(0.5, 0, 0, 70)
warningBanner.Size = UDim2.new(0.42, 0, 0, 42)
warningBanner.BackgroundColor3 = Color3.fromRGB(18, 28, 48)
warningBanner.BackgroundTransparency = 0.1
warningBanner.Visible = false
warningBanner.ZIndex = 8
warningBanner.Parent = screenGui
addCorner(warningBanner, 12)
local warningStroke = addStroke(warningBanner, Color3.fromRGB(0, 220, 255), 2.5)

local warnConstraint = Instance.new("UISizeConstraint")
warnConstraint.MinSize = Vector2.new(280, 38)
warnConstraint.MaxSize = Vector2.new(520, 46)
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
warnPadding.PaddingTop = UDim.new(0, 5)
warnPadding.PaddingBottom = UDim.new(0, 5)
warnPadding.Parent = warningLabel

--------------------------------------------------------------------------------
-- 3. LEFT STAT PANEL (SPEED, WINS, REBIRTHS, MULTIPLIER, REBIRTH & AUTO-RUN)
--------------------------------------------------------------------------------
local leftPanel = Instance.new("Frame")
leftPanel.Name = "StatPanel"
leftPanel.AnchorPoint = Vector2.new(0, 0.5)
leftPanel.Position = UDim2.new(0, 14, 0.5, 10)
leftPanel.Size = UDim2.new(0, 224, 0, 286)
leftPanel.BackgroundColor3 = Color3.fromRGB(14, 18, 30)
leftPanel.BackgroundTransparency = 0.12
leftPanel.Parent = screenGui
addCorner(leftPanel, 16)
addStroke(leftPanel, Color3.fromRGB(70, 130, 220), 2, 0.25)

local panelPad = Instance.new("UIPadding")
panelPad.PaddingTop = UDim.new(0, 12)
panelPad.PaddingBottom = UDim.new(0, 12)
panelPad.PaddingLeft = UDim.new(0, 12)
panelPad.PaddingRight = UDim.new(0, 12)
panelPad.Parent = leftPanel

local panelLayout = Instance.new("UIListLayout")
panelLayout.FillDirection = Enum.FillDirection.Vertical
panelLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
panelLayout.SortOrder = Enum.SortOrder.LayoutOrder
panelLayout.Padding = UDim.new(0, 8)
panelLayout.Parent = leftPanel

local function makeStatRow(order: number, labelText: string, accentColor: Color3): TextLabel
	local row = Instance.new("Frame")
	row.LayoutOrder = order
	row.Size = UDim2.new(1, 0, 0, 32)
	row.BackgroundColor3 = Color3.fromRGB(22, 28, 46)
	row.BackgroundTransparency = 0.15
	row.Parent = leftPanel
	addCorner(row, 9)
	addStroke(row, accentColor, 1.4, 0.5)

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(1, -16, 1, 0)
	lbl.Position = UDim2.new(0, 8, 0, 0)
	lbl.BackgroundTransparency = 1
	lbl.Text = labelText
	lbl.TextColor3 = accentColor
	lbl.Font = Enum.Font.FredokaOne
	lbl.TextSize = 17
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
rebirthBtn.Size = UDim2.new(1, 0, 0, 46)
rebirthBtn.BackgroundColor3 = Color3.fromRGB(34, 42, 64)
rebirthBtn.AutoButtonColor = true
rebirthBtn.Text = ""
rebirthBtn.ClipsDescendants = true
rebirthBtn.Parent = leftPanel
addCorner(rebirthBtn, 11)
local rebirthBtnStroke = addStroke(rebirthBtn, Color3.fromRGB(110, 130, 165), 2)

local rebirthFill = Instance.new("Frame")
rebirthFill.Name = "ProgressFill"
rebirthFill.Size = UDim2.new(0, 0, 1, 0)
rebirthFill.BackgroundColor3 = Color3.fromRGB(35, 210, 110)
rebirthFill.BackgroundTransparency = 0.55
rebirthFill.BorderSizePixel = 0
rebirthFill.ZIndex = 1
rebirthFill.Parent = rebirthBtn
addCorner(rebirthFill, 10)

local rebirthBtnText = Instance.new("TextLabel")
rebirthBtnText.Name = "Label"
rebirthBtnText.Size = UDim2.fromScale(1, 1)
rebirthBtnText.BackgroundTransparency = 1
rebirthBtnText.Text = "REBIRTH (100 ⚡)"
rebirthBtnText.TextColor3 = Color3.fromRGB(235, 242, 255)
rebirthBtnText.Font = Enum.Font.FredokaOne
rebirthBtnText.TextSize = 16
rebirthBtnText.ZIndex = 2
rebirthBtnText.Parent = rebirthBtn

-- Auto-Run Toggle Button
local autoRunBtn = Instance.new("TextButton")
autoRunBtn.Name = "AutoRunButton"
autoRunBtn.LayoutOrder = 6
autoRunBtn.Size = UDim2.new(1, 0, 0, 40)
autoRunBtn.BackgroundColor3 = Color3.fromRGB(36, 44, 66)
autoRunBtn.Text = "🏃 AUTO-RUN: OFF"
autoRunBtn.TextColor3 = Color3.fromRGB(220, 232, 250)
autoRunBtn.Font = Enum.Font.FredokaOne
autoRunBtn.TextSize = 16
autoRunBtn.Parent = leftPanel
addCorner(autoRunBtn, 11)
local autoRunStroke = addStroke(autoRunBtn, Color3.fromRGB(90, 120, 170), 2)

--------------------------------------------------------------------------------
-- 4. CELEBRATION GOLDEN BANNER (WINS / REBIRTHS / ZONES)
--------------------------------------------------------------------------------
local celebrationBanner = Instance.new("Frame")
celebrationBanner.Name = "CelebrationBanner"
celebrationBanner.AnchorPoint = Vector2.new(0.5, 0.5)
celebrationBanner.Position = UDim2.new(0.5, 0, 0.24, 0)
celebrationBanner.Size = UDim2.new(0, 440, 0, 68)
celebrationBanner.BackgroundColor3 = Color3.fromRGB(255, 195, 25)
celebrationBanner.Visible = false
celebrationBanner.ZIndex = 18
celebrationBanner.Parent = screenGui
addCorner(celebrationBanner, 16)
local celebStroke = addStroke(celebrationBanner, Color3.fromRGB(255, 250, 210), 3)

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
	celebGrad.Color = ColorSequence.new(bgTop, bgBot)
	celebStroke.Color = bgTop:Lerp(Color3.new(1, 1, 1), 0.5)

	celebrationBanner.Visible = true
	celebrationBanner.Size = UDim2.new(0, 320, 0, 44)
	celebrationBanner.Position = UDim2.new(0.5, 0, 0.19, 0)
	celebrationBanner.BackgroundTransparency = 0.2

	TweenService:Create(
		celebrationBanner,
		TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{
			Size = UDim2.new(0, 440, 0, 68),
			Position = UDim2.new(0.5, 0, 0.24, 0),
			BackgroundTransparency = 0,
		}
	):Play()

	task.delay(duration, function()
		if bannerVersion ~= myVersion then
			return
		end
		local fadeOut = TweenService:Create(
			celebrationBanner,
			TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{
				Position = UDim2.new(0.5, 0, 0.17, 0),
				BackgroundTransparency = 1,
			}
		)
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
	local randX = 0.5 + (math.random(-14, 14) / 100)
	local randY = 0.58 + (math.random(-8, 6) / 100)
	lbl.Position = UDim2.fromScale(randX, randY)
	lbl.Size = if big then UDim2.new(0, 170, 0, 48) else UDim2.new(0, 120, 0, 34)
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

	local targetY = randY - (if big then 0.17 else 0.12)
	local duration = if big then 0.95 else 0.7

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
-- STAT DISPLAY UPDATES & BUTTON HANDLERS
--------------------------------------------------------------------------------
local function refreshStatsUI()
	local speed = speedStat.Value
	local wins = winsStat.Value
	local rebirths = rebirthsStat.Value
	local mult = 1 + rebirths
	local cost = getRebirthCost(rebirths)

	speedLabel.Text = "⚡ Speed: " .. formatNumber(speed)
	winsLabel.Text = "🏆 Wins: " .. formatNumber(wins)
	rebirthsLabel.Text = "🔄 Rebirths: " .. formatNumber(rebirths)
	multLabel.Text = "✨ Multiplier: x" .. tostring(mult)

	local progress = math.clamp(speed / math.max(1, cost), 0, 1)
	rebirthFill.Size = UDim2.new(progress, 0, 1, 0)
	rebirthBtnText.Text = "REBIRTH (" .. formatNumber(cost) .. " ⚡)"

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

speedStat.Changed:Connect(function(newVal: number)
	local delta = newVal - lastKnownSpeed
	lastKnownSpeed = newVal
	refreshStatsUI()

	-- Show subtle floating popup on passive speed bursts without cluttering every tick
	if delta > 0 and delta < 5 * (1 + rebirthsStat.Value) then
		passivePopupAccum += delta
		local threshold = math.max(3, 3 * (1 + rebirthsStat.Value))
		if passivePopupAccum >= threshold then
			spawnSpeedPopup(passivePopupAccum, Color3.fromRGB(115, 255, 200), false)
			passivePopupAccum = 0
		end
	end
end)

winsStat.Changed:Connect(refreshStatsUI)
rebirthsStat.Changed:Connect(refreshStatsUI)
refreshStatsUI()

rebirthBtn.MouseButton1Click:Connect(function()
	local cost = getRebirthCost(rebirthsStat.Value)
	if speedStat.Value >= cost then
		RebirthRequest:FireServer()
	end
end)

autoRunBtn.MouseButton1Click:Connect(function()
	autoRunEnabled = not autoRunEnabled
	if autoRunEnabled then
		autoRunBtn.Text = "🏃 AUTO-RUN: ON"
		autoRunBtn.BackgroundColor3 = Color3.fromRGB(0, 185, 235)
		autoRunBtn.TextColor3 = Color3.fromRGB(10, 20, 34)
		autoRunStroke.Color = Color3.fromRGB(150, 245, 255)
	else
		autoRunBtn.Text = "🏃 AUTO-RUN: OFF"
		autoRunBtn.BackgroundColor3 = Color3.fromRGB(36, 44, 66)
		autoRunBtn.TextColor3 = Color3.fromRGB(220, 232, 250)
		autoRunStroke.Color = Color3.fromRGB(90, 120, 170)
	end
end)

--------------------------------------------------------------------------------
-- SERVER GAME EVENTS HANDLER
--------------------------------------------------------------------------------
GameEvent.OnClientEvent:Connect(function(eventType: string, payload: { [string]: any }?)
	local data = payload or {}

	if eventType == "OrbCollected" then
		local amount = (data.amount :: number?) or 5
		local color = (data.color :: Color3?) or Color3.fromRGB(85, 255, 195)
		spawnSpeedPopup(amount, color, true)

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

	elseif eventType == "TsunamiStart" then
		isWaveWarning = false
		isWaveActive = true
		activeWaveName = (data.waveName :: string?) or "TSUNAMI"
		activeWaveColor = (data.waveColor :: Color3?) or Color3.fromRGB(0, 145, 255)
		activeWaveZ = (data.startZ :: number?) or -1250
		waveIcon.BackgroundColor3 = activeWaveColor
		waveIcon.Visible = true
		warningBanner.Visible = true

	elseif eventType == "TsunamiEnd" then
		isWaveWarning = false
		isWaveActive = false
		waveIcon.Visible = false
		warningBanner.Visible = false

	elseif eventType == "TsunamiHit" then
		local waveColor = (data.waveColor :: Color3?) or Color3.fromRGB(0, 175, 255)
		triggerScreenFlash(waveColor)
		hitShakeTime = 0.75

		-- Apply matching client-side knockback for instant zero-latency impact feel
		local char = localPlayer.Character
		if char then
			local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
			local hum = char:FindFirstChildOfClass("Humanoid")
			if hrp and hum then
				hum.PlatformStand = true
				local mass = hrp.AssemblyMass
				hrp:ApplyImpulse(Vector3.new(math.random(-14, 14) * mass, 58 * mass, 135 * mass))
				hrp:ApplyAngularImpulse(Vector3.new(math.random(-16, 16) * mass, math.random(-16, 16) * mass, math.random(-16, 16) * mass))
				task.delay(1.22, function()
					if hum and hum.Parent then
						hum.PlatformStand = false
					end
				end)
			end
		end

	elseif eventType == "Win" then
		local winsGained = (data.winsGained :: number?) or 1
		triggerScreenFlash(Color3.fromRGB(255, 225, 70))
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
-- MAIN CLIENT RENDER LOOP (HUD, AUTO-RUN, DYNAMIC FOV, CAMERA SHAKE)
--------------------------------------------------------------------------------
RunService.Heartbeat:Connect(function(dt: number)
	local now = os.clock()
	local char = localPlayer.Character
	local hrp = if char then (char:FindFirstChild("HumanoidRootPart") :: BasePart?) else nil
	local humanoid = if char then char:FindFirstChildOfClass("Humanoid") else nil
	local camera = workspace.CurrentCamera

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
	end

	-- 1. Update Progress Bar & Player Dot
	local playerPos = if hrp then hrp.Position else Vector3.new(0, 22, 15)
	local distMeters = math.clamp(math.floor(-playerPos.Z), 0, TRACK_LENGTH)
	local progressPct = math.clamp((-playerPos.Z) / TRACK_LENGTH, 0, 1)

	playerDot.Position = UDim2.new(progressPct, 0, 0.5, 0)
	progressHeader.Text = string.format("SPAWN  •  %d%% (%dm / %dm)  •  FINISH", math.floor(progressPct * 100), distMeters, TRACK_LENGTH)

	-- 2. Update Tsunami Icon & Warning Banner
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
		if safeNow then
			warningBanner.BackgroundColor3 = Color3.fromRGB(18, 62, 38)
			warningStroke.Color = Color3.fromRGB(70, 255, 145)
			warningLabel.Text = "🛡️ SAFE! WAIT FOR " .. activeWaveName .. " TO PASS"
		else
			local distToWave = math.max(0, math.floor(math.abs(playerPos.Z - activeWaveZ)))
			warningBanner.BackgroundColor3 = activeWaveColor:Lerp(Color3.fromRGB(18, 18, 34), 0.55 + pulse * 0.2)
			warningStroke.Color = activeWaveColor:Lerp(Color3.new(1, 1, 1), pulse * 0.5)
			warningLabel.Text = string.format("🌊 %s APPROACHING! (%dm)", activeWaveName, distToWave)
		end
	end

	-- Pulse Rebirth button softly when affordable
	if speedStat.Value >= getRebirthCost(rebirthsStat.Value) then
		local p = 0.5 + 0.5 * math.sin(now * 7)
		rebirthBtnStroke.Color = Color3.fromRGB(90, 255, 155):Lerp(Color3.new(1, 1, 1), p * 0.6)
	end

	-- 3. Auto-Run forward along -Z with full left/right steering into bunkers
	if autoRunEnabled and humanoid and humanoid.Health > 0 and not humanoid.PlatformStand then
		local steerX = 0
		if UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left) then
			steerX -= 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right) then
			steerX += 1
		end
		-- Allow S / Down to brake inside a bunker without toggling Auto-Run off
		local forwardZ = if (UserInputService:IsKeyDown(Enum.KeyCode.S) or UserInputService:IsKeyDown(Enum.KeyCode.Down)) then 0 else -1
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
