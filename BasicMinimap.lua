
local name, addonTable = ...
addonTable.gameVersion = 3 -- WotLK 3.3.5a client
local media = LibStub("LibSharedMedia-3.0")
local ldbi = LibStub("LibDBIcon-1.0")

local frame = CreateFrame("Frame", name)
frame.gameVersion = addonTable.gameVersion
local bmTooltip = CreateFrame("GameTooltip", "BasicMinimapTooltip", UIParent, "GameTooltipTemplate")
frame:Hide()

local blizzButtonNicknames = {
	zoomIn = MinimapZoomIn,
	zoomOut = MinimapZoomOut,
	difficulty = MiniMapInstanceDifficulty or nil, -- If it exists...
	calendar = GameTimeFrame,
	mail = MiniMapMailFrame,
	pvp = MiniMapBattlefieldFrame,
	lfg = MiniMapLFGFrame,
}
frame.blizzButtonNicknames = blizzButtonNicknames

do
	local function openOpts()
		local EnableAddOn = C_AddOns and C_AddOns.EnableAddOn or EnableAddOn
		local LoadAddOn = C_AddOns and C_AddOns.LoadAddOn or LoadAddOn
		EnableAddOn("BasicMinimap_Options") -- Make sure it wasn't left disabled for whatever reason
		LoadAddOn("BasicMinimap_Options")
		LibStub("AceConfigDialog-3.0"):Open(name)
	end
	SlashCmdList.BASICMINIMAP = openOpts
	SLASH_BASICMINIMAP1 = "/bmm"
	SLASH_BASICMINIMAP2 = "/basicminimap"
end

local Minimap = Minimap
frame.SetParent(Minimap, UIParent)
if frame.GetFrameStrata(Minimap) ~= "LOW" then
	frame.SetFrameStrata(Minimap, "LOW")
end
if frame.GetFrameLevel(Minimap) ~= 2 then
	frame.SetFrameLevel(Minimap, 2)
end

local backdropFrame = CreateFrame("Frame")
backdropFrame:SetParent(Minimap)
-- Keep our backdrop below Blizzard's own minimap background layer
backdropFrame:SetFrameStrata("BACKGROUND")
backdropFrame:SetFrameLevel(1)
backdropFrame:Show()
local backdrop = backdropFrame:CreateTexture(nil, "BACKGROUND")
backdrop:SetPoint("CENTER", Minimap, "CENTER")
-- Always-on opaque black underlay exactly under the map render area. 3.3.5's
-- engine has no minimap-tile-prefetch API: at large sizes + max zoom-out the
-- outer visible area's tile chunks haven't streamed in yet and render
-- transparent. "BORDER" draws above backdrop's "BACKGROUND" layer on this
-- same sub-LOW-strata frame, so unloaded chunks read as clean black instead
-- of showing the border color or whatever is behind the frame. Invisible
-- whenever tiles are loaded.
local underlay = backdropFrame:CreateTexture(nil, "BORDER")
underlay:SetPoint("CENTER", Minimap, "CENTER")

-- Timer: C_Timer if the client provides it (Ascension), else OnUpdate scheduler
local After
do
	if C_Timer and C_Timer.After then
		After = C_Timer.After
	else
		local timers = {}
		local timerFrame = CreateFrame("Frame")
		timerFrame:Hide()
		timerFrame:SetScript("OnUpdate", function(self)
			local now = GetTime()
			for i = #timers, 1, -1 do
				local t = timers[i]
				if now >= t[1] then
					table.remove(timers, i)
					t[2]()
				end
			end
			if #timers == 0 then
				self:Hide()
			end
		end)
		After = function(sec, fn)
			timers[#timers+1] = {GetTime() + sec, fn}
			timerFrame:Show()
		end
	end
end

-- Class colors: never hardcoded, safe for Ascension CoA custom classes
function frame.GetClassColor(classToken)
	local c = (CUSTOM_CLASS_COLORS and CUSTOM_CLASS_COLORS[classToken])
		or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[classToken])
	return c or { r = 1, g = 1, b = 1 }
end

-- Shape & border (3.3.5 has no mask-texture API beyond Minimap:SetMaskTexture)
local SQUARE_MASK = "Interface\\ChatFrame\\ChatFrameBackground"
local SQUARE_BORDER = "Interface\\BUTTONS\\WHITE8X8"
local ROUND_TEXTURE = "Interface\\AddOns\\BasicMinimap\\circle"
function frame:SetBorderColor(r, g, b, a)
	backdrop:SetVertexColor(r, g, b, a)
end
function frame:ApplyShape(shape)
	if shape == "SQUARE" then
		Minimap:SetMaskTexture(SQUARE_MASK)
		backdrop:SetTexture(SQUARE_BORDER)
		underlay:SetTexture(SQUARE_BORDER)
		function GetMinimapShape() return "SQUARE" end
	else
		Minimap:SetMaskTexture(ROUND_TEXTURE)
		backdrop:SetTexture(ROUND_TEXTURE)
		underlay:SetTexture(ROUND_TEXTURE)
		function GetMinimapShape() return "ROUND" end
	end
	self:SetBorderColor(unpack(self.db.profile.colorBorder))
	-- Always opaque black, regardless of the border's color (custom/classcolor).
	underlay:SetVertexColor(0, 0, 0, 1)
end
function frame:RaiseOverlays()
	for _, f in next, { self.clock, self.zonetext, self.coordsFrame } do
		if f then
			f:SetFrameStrata("LOW")
			f:SetFrameLevel(100)
		end
	end
end

-- Blizzard minimap-button positioning.
-- Prefer the bundled LibDBIcon's own SetButtonToPosition, but some clients
-- (e.g. Project Ascension) freeze an OLD LibDBIcon fork into LibStub at
-- minor=math.huge, so our vendored v56 never wins the upgrade and that fork
-- lacks SetButtonToPosition. Fall back to a local, shape-aware copy of the trig
-- math lifted from Libs/LibDBIcon-1.0/LibDBIcon-1.0.lua (its updatePosition),
-- honoring the global GetMinimapShape() exactly as the library does.
local SetButtonToPosition -- (button, position in degrees)
do
	local minimapShapes = {
		["ROUND"] = {true, true, true, true},
		["SQUARE"] = {false, false, false, false},
		["CORNER-TOPLEFT"] = {false, false, false, true},
		["CORNER-TOPRIGHT"] = {false, false, true, false},
		["CORNER-BOTTOMLEFT"] = {false, true, false, false},
		["CORNER-BOTTOMRIGHT"] = {true, false, false, false},
		["SIDE-LEFT"] = {false, true, false, true},
		["SIDE-RIGHT"] = {true, false, true, false},
		["SIDE-TOP"] = {false, false, true, true},
		["SIDE-BOTTOM"] = {true, true, false, false},
		["TRICORNER-TOPLEFT"] = {false, true, true, true},
		["TRICORNER-TOPRIGHT"] = {true, false, true, true},
		["TRICORNER-BOTTOMLEFT"] = {true, true, false, true},
		["TRICORNER-BOTTOMRIGHT"] = {true, true, true, false},
	}
	local rad, cos, sin, sqrt, max, min = math.rad, math.cos, math.sin, math.sqrt, math.max, math.min
	local function localSetButtonToPosition(button, position)
		local angle = rad(position or 225)
		local x, y, q = cos(angle), sin(angle), 1
		if x < 0 then q = q + 1 end
		if y > 0 then q = q + 2 end
		local minimapShape = GetMinimapShape and GetMinimapShape() or "ROUND"
		local quadTable = minimapShapes[minimapShape] or minimapShapes["ROUND"]
		local w = (Minimap:GetWidth() / 2) + (ldbi.radius or 5)
		local h = (Minimap:GetHeight() / 2) + (ldbi.radius or 5)
		if quadTable[q] then
			x, y = x*w, y*h
		else
			local diagRadiusW = sqrt(2*(w)^2)-10
			local diagRadiusH = sqrt(2*(h)^2)-10
			x = max(-w, min(x*diagRadiusW, w))
			y = max(-h, min(y*diagRadiusH, h))
		end
		button:SetPoint("CENTER", Minimap, "CENTER", x, y)
	end
	function SetButtonToPosition(button, position)
		if ldbi.SetButtonToPosition then
			ldbi:SetButtonToPosition(button, position)
		else
			localSetButtonToPosition(button, position)
		end
	end
end
-- Exposed for the options addon so its slider/setters share one positioner.
frame.SetBlizzButtonPosition = function(button, position)
	SetButtonToPosition(button, position)
end

-- Init
local function Init(self)
	local defaults = {
		profile = {
			lock = false,
			classcolor = false,
			shape = "SQUARE",
			clock = true,
			zoneText = true,
			coords = true,
			missions = true,
			raidDiffIcon = true,
			zoomBtn = false,
			lfg = true,
			mail = true,
			autoZoom = true,
			hideAddons = true,
			position = {"CENTER", "CENTER", 0, 0},
			borderSize = 5,
			size = 140,
			scale = 1,
			radius = 5,
			colorBorder = {0,0,0,1},
			calendarBtn = "RightButton",
			trackingBtn = "MiddleButton",
			missionsBtn = "None",
			mapBtn = "RightButton",
			lfgBtn = "None",
			coordPrecision = "%d,%d",
			coordTime = 1,
			zoneTextConfig = {
				x = 0,
				y = 3,
				align = "CENTER",
				font = media:GetDefault("font"),
				fontSize = 12,
				monochrome = false,
				outline = "OUTLINE",
				colorNormal = {1, 0.82, 0, 1},
				colorSanctuary = {0.41, 0.8, 0.94, 1},
				colorArena = {1.0, 0.1, 0.1, 1},
				colorFriendly = {0.1, 1.0, 0.1, 1},
				colorHostile = {1.0, 0.1, 0.1, 1},
				colorContested = {1.0, 0.7, 0.0, 1},
				classcolor = false,
			},
			coordsConfig = {
				x = 0,
				y = -4,
				align = "RIGHT",
				font = media:GetDefault("font"),
				fontSize = 12,
				monochrome = false,
				outline = "OUTLINE",
				color = {1,1,1,1},
				classcolor = false,
			},
			clockConfig = {
				x = 0,
				y = -4,
				align = "LEFT",
				font = media:GetDefault("font"),
				fontSize = 12,
				monochrome = false,
				outline = "OUTLINE",
				color = {1,1,1,1},
				classcolor = false,
			},
			blizzButtonLocation = {
				zoomIn = 328,
				zoomOut = 302,
				difficulty = MiniMapInstanceDifficulty and 140 or nil, -- If it exists...
				calendar = 44,
				mail = 20,
				pvp = 210,
				lfg = 215,
			},
		},
	}
	self.db = LibStub("AceDB-3.0"):New("BasicMinimapSV", defaults, true)
	do
		local rl = function() ReloadUI() end
		self.db.RegisterCallback(self, "OnProfileChanged", rl)
		self.db.RegisterCallback(self, "OnProfileCopied", rl)
		self.db.RegisterCallback(self, "OnProfileReset", rl)
	end

	-- Capability flags, computed once now that any frozen/legacy LibDBIcon fork
	-- (registered before us at minor=math.huge) is the live `ldbi`. The options
	-- addon reads these to disable the controls a given client can't support.
	--   radius     — SetButtonRadius exists (radius slider works)
	--   hideAddons — modern hover API present, OR the classic `objects` table is
	--                available for the legacy hover shim below
	--   refresh    — GetButtonList + Refresh exist (options can re-lay LDB icons)
	local modernHover = ldbi.GetButtonList ~= nil and ldbi.ShowOnEnter ~= nil
	self.ldbiCan = {
		radius = ldbi.SetButtonRadius ~= nil,
		hideAddons = modernHover or type(ldbi.objects) == "table",
		refresh = ldbi.Refresh ~= nil and ldbi.GetButtonList ~= nil,
	}

	if self.db.profile.hideAddons then
		if modernHover then
			-- Modern LibDBIcon path.
			local tbl = ldbi:GetButtonList()
			for i = 1, #tbl do
				ldbi:ShowOnEnter(tbl[i], true)
			end
			if ldbi.RegisterCallback then
				ldbi.RegisterCallback(self, "LibDBIcon_IconCreated", function(_, _, buttonName)
					ldbi:ShowOnEnter(buttonName, true)
				end)
			end
		elseif type(ldbi.objects) == "table" then
			-- Legacy/frozen fork path: no ShowOnEnter, so drive a minimal
			-- hide-until-hover shim directly on the fork's button frames. All
			-- pcall-wrapped — these are foreign fork internals and a cosmetic
			-- feature must never crash Init the way GetButtonList did in the field.
			local function shim(button)
				if button and button.SetAlpha and button.HookScript then
					pcall(function()
						button:SetAlpha(0)
						button:HookScript("OnEnter", function(b) b:SetAlpha(1) end)
						button:HookScript("OnLeave", function(b) b:SetAlpha(0) end)
					end)
				end
			end
			for _, button in next, ldbi.objects do
				shim(button)
			end
			if ldbi.RegisterCallback then
				pcall(function()
					ldbi.RegisterCallback(self, "LibDBIcon_IconCreated", function(_, button)
						shim(button)
					end)
				end)
			end
		end
		-- else: neither modern methods nor an objects table — skip silently.
	end
end

local function CreateClock(self) -- Create our own clock
	local clockButton = CreateFrame("Button", nil, Minimap) -- Having a nil frame name prevents minimap button grabbing addons mistaking it for an addon button
	clockButton:SetFrameStrata("LOW")
	clockButton:SetFrameLevel(100)
	local clockFont = clockButton:CreateFontString()

	do
		if TimeManagerClockButton and TimeManagerClockTicker then
			-- Kill Blizz Frame
			clockButton.SetParent(TimeManagerClockButton, self)
			clockFont.SetParent(TimeManagerClockTicker, self)
			local function blockBtn(TimeManagerClockButton)
				clockButton.SetParent(TimeManagerClockButton, frame)
			end
			local function blockText(TimeManagerClockTicker)
				clockFont.SetParent(TimeManagerClockTicker, frame)
			end
			hooksecurefunc(TimeManagerClockButton, "SetParent", blockBtn)
			hooksecurefunc(TimeManagerClockTicker, "SetParent", blockText)
		end
	end

	clockButton:SetPoint("TOPLEFT", backdrop, "BOTTOMLEFT", self.db.profile.clockConfig.x, self.db.profile.clockConfig.y)
	clockFont:SetAllPoints(clockButton)
	clockButton:SetHeight(self.db.profile.clockConfig.fontSize+1)
	clockButton:EnableMouse(true)
	clockButton:RegisterForClicks("AnyUp")
	do
		local num = 0
		local function UpdateFont()
			num = num + 1
			local clockFlags = nil
			if self.db.profile.clockConfig.monochrome and self.db.profile.clockConfig.outline ~= "NONE" then
				clockFlags = "MONOCHROME," .. self.db.profile.clockConfig.outline
			elseif self.db.profile.clockConfig.monochrome then
				clockFlags = "MONOCHROME"
			elseif self.db.profile.clockConfig.outline ~= "NONE" then
				clockFlags = self.db.profile.clockConfig.outline
			end
			local prevText = clockFont:GetText()
			clockFont:SetFont(media:Fetch("font", self.db.profile.clockConfig.font), self.db.profile.clockConfig.fontSize, clockFlags)
			clockFont:SetText("99:99")
			local width = clockFont:GetStringWidth()
			clockButton:SetWidth(width + 5)
			if prevText and prevText ~= "" then
				clockButton:SetText(prevText)
			end
			if num < 3 then
				After(1, UpdateFont) -- Workaround custom fonts not loading
			end
		end
		UpdateFont()
	end
	clockFont:SetTextColor(unpack(self.db.profile.clockConfig.color))
	clockFont:SetJustifyH(self.db.profile.clockConfig.align)
	if not self.db.profile.clock then
		clockButton:SetParent(self)
	end
	do
		local function updateClock()
			After(60, updateClock)
			local hour, minute
			if GetCVarBool("timeMgrUseLocalTime") then
				hour, minute = tonumber(date("%H")), tonumber(date("%M"))
			else
				hour, minute = GetGameTime()
			end

			if GetCVarBool("timeMgrUseMilitaryTime") then
				clockFont:SetFormattedText(TIMEMANAGER_TICKER_24HOUR, hour, minute)
			else
				if hour == 0 then
					hour = 12
				elseif hour > 12 then
					hour = hour - 12
				end
				clockFont:SetFormattedText(TIMEMANAGER_TICKER_12HOUR, hour, minute)
			end

			if clockButton:IsMouseOver() then
				clockButton:GetScript("OnLeave")()
				clockButton:GetScript("OnEnter")(clockButton)
			end
		end
		local prevMin = -1
		local function warmupClock() -- Run warmup clock every 0.1 sec until the minute changes, then swap to 60sec
			local hour, minute
			if GetCVarBool("timeMgrUseLocalTime") then
				hour, minute = tonumber(date("%H")), tonumber(date("%M"))
			else
				hour, minute = GetGameTime()
			end
			if prevMin == -1 then
				prevMin = minute
			elseif minute ~= prevMin then
				warmupClock = nil
				updateClock()
				return
			end
			After(0.1, warmupClock)
			if GetCVarBool("timeMgrUseMilitaryTime") then
				clockFont:SetFormattedText(TIMEMANAGER_TICKER_24HOUR, hour, minute)
			else
				if hour == 0 then
					hour = 12
				elseif hour > 12 then
					hour = hour - 12
				end
				clockFont:SetFormattedText(TIMEMANAGER_TICKER_12HOUR, hour, minute)
			end
		end
		warmupClock()
	end
	do
		local CALENDAR_MONTH_NAMES = {
			MONTH_JANUARY,
			MONTH_FEBRUARY,
			MONTH_MARCH,
			MONTH_APRIL,
			MONTH_MAY,
			MONTH_JUNE,
			MONTH_JULY,
			MONTH_AUGUST,
			MONTH_SEPTEMBER,
			MONTH_OCTOBER,
			MONTH_NOVEMBER,
			MONTH_DECEMBER,
		}
		clockButton:SetScript("OnEnter", function(clockButtonFrame) -- Blizzard_TimeManager.lua line 428 function "TimeManagerClockButton_OnEnter" as of wow 9.0.1
			local whiteR, whiteG, whiteB = HIGHLIGHT_FONT_COLOR.r, HIGHLIGHT_FONT_COLOR.g, HIGHLIGHT_FONT_COLOR.b
			local normalR, normalG, normalB = NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b

			local dateTbl = date("*t")
			local d, m, y = dateTbl.day, dateTbl.month, dateTbl.year
			local dateDisplay = ("%d %s %d"):format(d, CALENDAR_MONTH_NAMES[m], y)

			bmTooltip:SetOwner(clockButtonFrame, "ANCHOR_LEFT")
			-- GameTime.lua line 107 function "GameTime_UpdateTooltip" as of wow 9.0.1
			bmTooltip:AddLine(TIMEMANAGER_TOOLTIP_TITLE, whiteR, whiteG, whiteB)
			bmTooltip:AddDoubleLine( -- Realm
				TIMEMANAGER_TOOLTIP_REALMTIME,
				GameTime_GetGameTime(true),
				normalR, normalG, normalB,
				whiteR, whiteG, whiteB)
			bmTooltip:AddDoubleLine( -- Local
				TIMEMANAGER_TOOLTIP_LOCALTIME,
				GameTime_GetLocalTime(true),
				normalR, normalG, normalB,
				whiteR, whiteG, whiteB)
			bmTooltip:AddLine(" ")
			bmTooltip:AddLine(dateDisplay, whiteR, whiteG, whiteB)
			bmTooltip:AddLine(" ")
			bmTooltip:AddLine(RESET, whiteR, whiteG, whiteB) -- Reset
			local resetTime = GetQuestResetTime()
			if resetTime and resetTime > 0 then
				bmTooltip:AddDoubleLine( -- Daily quests
					STAT_FORMAT:format(DAILY),
					SecondsToTime(resetTime),
					normalR, normalG, normalB,
					whiteR, whiteG, whiteB)
			end
			bmTooltip:AddLine(" ")

			bmTooltip:AddLine(GAMETIME_TOOLTIP_TOGGLE_CLOCK)
			bmTooltip:Show()
		end)
	end
	clockButton:SetScript("OnLeave", function() bmTooltip:Hide() end)
	clockButton:SetScript("OnClick", function()
		if not TimeManagerFrame then return end
		if TimeManagerFrame:IsShown() then
			TimeManagerFrame:Hide()
		else
			TimeManagerFrame:Show()
		end
	end)
	self.clock = clockButton
	self.clock.text = clockFont
end

local function CreateZoneText(self, fullMinimapSize) -- Create our own zone text
	local zoneText = CreateFrame("Button", nil, Minimap) -- Having a nil frame name prevents minimap button grabbing addons mistaking it for an addon button
	zoneText:SetFrameStrata("LOW")
	zoneText:SetFrameLevel(100)
	local zoneTextFont = zoneText:CreateFontString()

	do
		-- Kill Blizz Frame
		zoneText.SetParent(MinimapZoneTextButton, self)
		zoneTextFont.SetParent(MinimapZoneText, self)
		MinimapCluster:UnregisterEvent("ZONE_CHANGED") -- Minimap.xml line 719-722 script "<OnLoad>" as of wow 9.0.1
		MinimapCluster:UnregisterEvent("ZONE_CHANGED_INDOORS")
		MinimapCluster:UnregisterEvent("ZONE_CHANGED_NEW_AREA")
		local function blockBtn(MinimapZoneTextButton)
			zoneText.SetParent(MinimapZoneTextButton, frame)
		end
		local function blockText(MinimapZoneText)
			zoneTextFont.SetParent(MinimapZoneText, frame)
		end
		hooksecurefunc(MinimapZoneTextButton, "SetParent", blockBtn)
		hooksecurefunc(MinimapZoneText, "SetParent", blockText)
	end

	zoneText:SetPoint("BOTTOM", backdrop, "TOP", self.db.profile.zoneTextConfig.x, self.db.profile.zoneTextConfig.y)
	zoneTextFont:SetAllPoints(zoneText)
	zoneText:SetWidth(fullMinimapSize) -- Prevent text cropping
	zoneText:SetHeight(self.db.profile.zoneTextConfig.fontSize+1) -- Prevent text cropping
	do
		local function UpdateFont()
			local zoneTextFlags = nil
			if self.db.profile.zoneTextConfig.monochrome and self.db.profile.zoneTextConfig.outline ~= "NONE" then
				zoneTextFlags = "MONOCHROME," .. self.db.profile.zoneTextConfig.outline
			elseif self.db.profile.zoneTextConfig.monochrome then
				zoneTextFlags = "MONOCHROME"
			elseif self.db.profile.zoneTextConfig.outline ~= "NONE" then
				zoneTextFlags = self.db.profile.zoneTextConfig.outline
			end
			local prevText = zoneTextFont:GetText()
			zoneTextFont:SetFont(media:Fetch("font", self.db.profile.zoneTextConfig.font), self.db.profile.zoneTextConfig.fontSize, zoneTextFlags)
			zoneTextFont:SetText("TEST")
			if prevText and prevText ~= "" then
				zoneTextFont:SetText(prevText)
			end
		end
		After(1, UpdateFont) -- Workaround custom fonts not loading
		UpdateFont()
	end
	zoneTextFont:SetJustifyH(self.db.profile.zoneTextConfig.align)
	if not self.db.profile.zoneText then
		zoneText:SetParent(self)
	else
		zoneText:RegisterEvent("ZONE_CHANGED")
		zoneText:RegisterEvent("ZONE_CHANGED_INDOORS")
		zoneText:RegisterEvent("ZONE_CHANGED_NEW_AREA")
	end
	do
		local GetMinimapZoneText, GetZonePVPInfo = GetMinimapZoneText, C_PvP and C_PvP.GetZonePVPInfo or GetZonePVPInfo
		local function UpdateDisplay(zoneTextFrame) -- Minimap.lua line 47 function "Minimap_Update" as of wow 9.0.1
			local text = GetMinimapZoneText()
			zoneTextFont:SetText(text)

			local pvpType = GetZonePVPInfo()
			if pvpType == "sanctuary" then
				local c = frame.db.profile.zoneTextConfig.colorSanctuary
				zoneTextFont:SetTextColor(c[1], c[2], c[3], c[4])
			elseif pvpType == "arena" then
				local c = frame.db.profile.zoneTextConfig.colorArena
				zoneTextFont:SetTextColor(c[1], c[2], c[3], c[4])
			elseif pvpType == "friendly" then
				local c = frame.db.profile.zoneTextConfig.colorFriendly
				zoneTextFont:SetTextColor(c[1], c[2], c[3], c[4])
			elseif pvpType == "hostile" then
				local c = frame.db.profile.zoneTextConfig.colorHostile
				zoneTextFont:SetTextColor(c[1], c[2], c[3], c[4])
			elseif pvpType == "contested" then
				local c = frame.db.profile.zoneTextConfig.colorContested
				zoneTextFont:SetTextColor(c[1], c[2], c[3], c[4])
			else
				local c = frame.db.profile.zoneTextConfig.colorNormal
				zoneTextFont:SetTextColor(c[1], c[2], c[3], c[4])
			end

			if zoneTextFrame:IsMouseOver() then
				zoneTextFrame:GetScript("OnLeave")()
				zoneTextFrame:GetScript("OnEnter")(zoneTextFrame)
			end
		end
		zoneText:SetScript("OnEvent", UpdateDisplay)
		zoneText:SetScript("OnEnter", function(zoneTextFrame) -- Minimap.lua line 68 function "Minimap_SetTooltip" as of wow 9.0.1
			bmTooltip:SetOwner(zoneTextFrame, "ANCHOR_LEFT")
			local pvpType, _, factionName = GetZonePVPInfo()
			local zoneName = GetZoneText()
			local subzoneName = GetSubZoneText()
			if subzoneName == zoneName then
				subzoneName = ""
			end
			bmTooltip:AddLine(zoneName, 1.0, 1.0, 1.0)
			if pvpType == "sanctuary" then
				bmTooltip:AddLine(subzoneName, unpack(frame.db.profile.zoneTextConfig.colorSanctuary))
				bmTooltip:AddLine(SANCTUARY_TERRITORY, unpack(frame.db.profile.zoneTextConfig.colorSanctuary))
			elseif pvpType == "arena" then
				bmTooltip:AddLine(subzoneName, unpack(frame.db.profile.zoneTextConfig.colorArena))
				bmTooltip:AddLine(FREE_FOR_ALL_TERRITORY, unpack(frame.db.profile.zoneTextConfig.colorArena))
			elseif pvpType == "friendly" then
				if factionName and factionName ~= "" then
					bmTooltip:AddLine(subzoneName, unpack(frame.db.profile.zoneTextConfig.colorFriendly))
					bmTooltip:AddLine((FACTION_CONTROLLED_TERRITORY):format(factionName), unpack(frame.db.profile.zoneTextConfig.colorFriendly))
				end
			elseif pvpType == "hostile" then
				if factionName and factionName ~= "" then
					bmTooltip:AddLine(subzoneName, unpack(frame.db.profile.zoneTextConfig.colorHostile))
					bmTooltip:AddLine((FACTION_CONTROLLED_TERRITORY):format(factionName), unpack(frame.db.profile.zoneTextConfig.colorHostile))
				end
			elseif pvpType == "contested" then
				bmTooltip:AddLine(subzoneName, unpack(frame.db.profile.zoneTextConfig.colorContested))
				bmTooltip:AddLine(CONTESTED_TERRITORY, unpack(frame.db.profile.zoneTextConfig.colorContested))
			elseif pvpType == "combat" then
				bmTooltip:AddLine(subzoneName, unpack(frame.db.profile.zoneTextConfig.colorArena))
				bmTooltip:AddLine(COMBAT_ZONE, unpack(frame.db.profile.zoneTextConfig.colorArena))
			else
				bmTooltip:AddLine(subzoneName, unpack(frame.db.profile.zoneTextConfig.colorNormal))
			end
			bmTooltip:Show()
		end)
		zoneText:SetScript("OnLeave", function() bmTooltip:Hide() end)
		UpdateDisplay(zoneText)
	end
	self.zonetext = zoneText
	self.zonetext.text = zoneTextFont
end

local function CreateCoords(self)
	local coordsFrame = CreateFrame("Frame", nil, Minimap) -- Having a nil frame name prevents minimap button grabbing addons mistaking it for an addon button
	coordsFrame:SetFrameStrata("LOW")
	coordsFrame:SetFrameLevel(100)

	local coords = coordsFrame:CreateFontString()
	if not self.db.profile.coords then
		coordsFrame:SetParent(self)
		coords.shown = false
	else
		coordsFrame:SetParent(Minimap)
		coords.shown = true
	end
	coords:ClearAllPoints()
	coords:SetPoint("TOPRIGHT", backdrop, "BOTTOMRIGHT", self.db.profile.coordsConfig.x, self.db.profile.coordsConfig.y)
	coords:SetHeight(self.db.profile.coordsConfig.fontSize+1) -- Prevent text cropping
	do
		local function UpdateFont()
			local coordsFlags = nil
			if self.db.profile.coordsConfig.monochrome and self.db.profile.coordsConfig.outline ~= "NONE" then
				coordsFlags = "MONOCHROME," .. self.db.profile.coordsConfig.outline
			elseif self.db.profile.coordsConfig.monochrome then
				coordsFlags = "MONOCHROME"
			elseif self.db.profile.coordsConfig.outline ~= "NONE" then
				coordsFlags = self.db.profile.coordsConfig.outline
			end
			local prevText = coords:GetText()
			coords:SetFont(media:Fetch("font", self.db.profile.coordsConfig.font), self.db.profile.coordsConfig.fontSize, coordsFlags)
			coords:SetFormattedText(self.db.profile.coordPrecision, 100.77, 100.77)
			local width = coords:GetStringWidth()
			coords:SetWidth(width + 5)
			if prevText and prevText ~= "" then
				coords:SetText(prevText)
			end
		end
		After(1, UpdateFont) -- Workaround custom fonts not loading
		UpdateFont()
	end
	coords:SetTextColor(unpack(self.db.profile.coordsConfig.color))
	coords:SetJustifyH(self.db.profile.coordsConfig.align)
	do
		local function GetPlayerCoords()
			if not WorldMapFrame:IsShown() then
				SetMapToCurrentZone() -- keep the map API pointed at our zone, but never fight an open world map
			end
			local x, y = GetPlayerMapPosition("player")
			if x and y and (x > 0 or y > 0) then
				return x, y
			end
		end
		frame.GetPlayerCoords = GetPlayerCoords
		local function updateCoords()
			if coords.shown then
				local x, y = GetPlayerCoords()
				if x then
					local db = frame.db.profile
					After(db.coordTime, updateCoords)
					coords:SetFormattedText(db.coordPrecision, x*100, y*100)
					return
				end
			end
			After(5, updateCoords)
			coords:SetText("0,0")
		end
		updateCoords()
	end
	self.coords = coords
	self.coordsFrame = coordsFrame
end

-- Enable
local function Login(self)
	self:CALENDAR_UPDATE_PENDING_INVITES()

	self.EnableMouse(MinimapCluster, false)
	local fullMinimapSize = self.db.profile.size + self.db.profile.borderSize

	do
		local _, class = UnitClass("player")
		local color = frame.GetClassColor(class)
		if self.db.profile.classcolor then
			local a = self.db.profile.colorBorder[4]
			self.db.profile.colorBorder = {color.r, color.g, color.b, a}
		end
		if self.db.profile.coordsConfig.classcolor then
			local a = self.db.profile.coordsConfig.color[4]
			self.db.profile.coordsConfig.color = {color.r, color.g, color.b, a}
		end
		if self.db.profile.clockConfig.classcolor then
			local a = self.db.profile.clockConfig.color[4]
			self.db.profile.clockConfig.color = {color.r, color.g, color.b, a}
		end
		if self.db.profile.zoneTextConfig.classcolor then
			local a = self.db.profile.zoneTextConfig.colorNormal[4]
			self.db.profile.zoneTextConfig.colorNormal = {color.r, color.g, color.b, a}
			a = self.db.profile.zoneTextConfig.colorSanctuary[4]
			self.db.profile.zoneTextConfig.colorSanctuary = {color.r, color.g, color.b, a}
			a = self.db.profile.zoneTextConfig.colorArena[4]
			self.db.profile.zoneTextConfig.colorArena = {color.r, color.g, color.b, a}
			a = self.db.profile.zoneTextConfig.colorFriendly[4]
			self.db.profile.zoneTextConfig.colorFriendly = {color.r, color.g, color.b, a}
			a = self.db.profile.zoneTextConfig.colorHostile[4]
			self.db.profile.zoneTextConfig.colorHostile = {color.r, color.g, color.b, a}
			a = self.db.profile.zoneTextConfig.colorContested[4]
			self.db.profile.zoneTextConfig.colorContested = {color.r, color.g, color.b, a}
		end
	end
	backdrop:SetSize(fullMinimapSize, fullMinimapSize)
	frame.backdrop = backdrop
	-- Underlay is exactly the map's size (not size+borderSize): it sits under
	-- the map render area only, not the border ring.
	underlay:SetSize(self.db.profile.size, self.db.profile.size)
	frame.underlay = underlay

	self.ClearAllPoints(Minimap)
	self.SetPoint(Minimap, self.db.profile.position[1], UIParent, self.db.profile.position[2], self.db.profile.position[3], self.db.profile.position[4])
	self.RegisterForDrag(Minimap, "LeftButton")
	self.SetClampedToScreen(Minimap, true)

	self.SetScript(Minimap, "OnDragStart", function(minimapFrame)
		if frame.IsMovable(minimapFrame) then
			frame.StartMoving(minimapFrame)
		end
	end)
	self.SetScript(Minimap, "OnDragStop", function(minimapFrame)
		frame.StopMovingOrSizing(minimapFrame)
		local a, _, b, c, d = frame.GetPoint(minimapFrame)
		frame.db.profile.position[1] = a
		frame.db.profile.position[2] = b
		frame.db.profile.position[3] = c
		frame.db.profile.position[4] = d
	end)
	self.SetMovable(Minimap, not self.db.profile.lock)

	if self.db.profile.scale ~= 1 then -- Non-default
		self.SetScale(Minimap, self.db.profile.scale)
	end
	if self.db.profile.size ~= 140 then -- Non-default
		self.SetSize(Minimap, self.db.profile.size, self.db.profile.size)
		-- I'm not sure of a better way to update the render layer to the new size
		-- Ascension has 8 zoom levels (0-7) vs stock's 6 (0-5); use the client's real max
		local maxZoom = Minimap:GetZoomLevels() - 1
		if Minimap:GetZoom() ~= maxZoom then
			Minimap_ZoomInClick()
			Minimap_ZoomOutClick()
		else
			Minimap_ZoomOutClick()
			Minimap_ZoomInClick()
		end
	end
	if ldbi.SetButtonRadius then
		ldbi:SetButtonRadius(self.db.profile.radius) -- Do this after changing size as an easy way to avoid having to call :Refresh
	end
	self.SetParent(MinimapNorthTag, self) -- North tag (static minimap)
	-- When rotating minimap is enabled, it has it's own special north tag. I don't think we need to hide it
	--self.SetParent(MinimapCompassTexture, self) -- North tag & compass (when rotating minimap is enabled)
	self.SetParent(MinimapBorderTop, self) -- Zone text border
	self.SetParent(MinimapBorder, self) -- Minimap border

	self:ApplyShape(self.db.profile.shape)

	-- Removes the circular "waffle-like" texture that shows when using a non-circular minimap in the blue quest objective area.
	--Minimap:SetArchBlobRingScalar(0)
	--Minimap:SetArchBlobRingAlpha(0)
	--Minimap:SetQuestBlobRingScalar(0)
	--Minimap:SetQuestBlobRingAlpha(0)

	-- Zoom buttons
	if not self.db.profile.zoomBtn then
		self.SetParent(MinimapZoomIn, self)
		self.SetParent(MinimapZoomOut, self)
	else
		self.SetParent(MinimapZoomIn, Minimap)
		self.SetParent(MinimapZoomOut, Minimap)
	end

	-- New mail button
	if self.db.profile.mail then
		self.SetParent(MiniMapMailFrame, Minimap)
	else
		self.SetParent(MiniMapMailFrame, self)
	end

	-- World map button
	self.SetParent(MiniMapWorldMapButton, self)

	-- Tracking button: hide the ring button, the configurable click opens the menu
	self.SetParent(MiniMapTracking, self)

	-- Calendar button
	self.SetParent(GameTimeFrame, Minimap) -- Calendar isn't parented to Minimap by default

	 -- The "X" close button next to zone text
	if MinimapToggleButton then
		self.SetParent(MinimapToggleButton, self)
	end

	-- Difficulty indicators
	if not self.db.profile.raidDiffIcon then
		if MiniMapInstanceDifficulty then
			self.SetParent(MiniMapInstanceDifficulty, self)
		end
		if GuildInstanceDifficulty then
			self.SetParent(GuildInstanceDifficulty, self)
		end
		if MiniMapChallengeMode then
			self.SetParent(MiniMapChallengeMode, self)
		end
	else
		if MiniMapInstanceDifficulty then
			self.SetParent(MiniMapInstanceDifficulty, Minimap)
		end
		if GuildInstanceDifficulty then
			self.SetParent(GuildInstanceDifficulty, Minimap)
		end
		if MiniMapChallengeMode then
			self.SetParent(MiniMapChallengeMode, Minimap)
		end
	end

	-- Missions button
	--self.SetParent(GarrisonLandingPageMinimapButton, Minimap)
	--self.SetSize(GarrisonLandingPageMinimapButton, 36, 36) -- Shrink the missions button
	-- Stop Blizz changing the icon size || GarrisonLandingPageMinimapButton_UpdateIcon() >> SetLandingPageIconFromAtlases() >> self:SetSize()
	--hooksecurefunc(GarrisonLandingPageMinimapButton, "SetSize", function()
	--	frame.SetSize(GarrisonLandingPageMinimapButton, 36, 36)
	--end)
	-- Stop Blizz moving the icon || GarrisonLandingPageMinimapButton_UpdateIcon() >> ApplyGarrisonTypeAnchor() >> anchor:SetPoint()
	--hooksecurefunc("GarrisonLandingPageMinimapButton_UpdateIcon", function() -- GarrisonLandingPageMinimapButton, "SetPoint" || LDBI would call :SetPoint and cause an infinite loop
	--	frame.ClearAllPoints(GarrisonLandingPageMinimapButton)
	--	ldbi:SetButtonToPosition(GarrisonLandingPageMinimapButton, self.db.profile.blizzButtonLocation.missions)
	--end)
	--if not self.db.profile.missions then
	--	self.SetParent(GarrisonLandingPageMinimapButton, self)
	--end

	-- PvP Queue button
	self.SetParent(MiniMapBattlefieldFrame, Minimap) -- QueueStatusMinimapButton (Retail) > MiniMapBattlefieldFrame (Classic)

	-- Voice chat button (3.3.5 only): clutter, hide it
	if MiniMapVoiceChatFrame then
		self.SetParent(MiniMapVoiceChatFrame, self)
	end

	-- Dungeon finder queue eye (exists at load on 3.3.5, unlike the classic-era equivalent)
	self.SetParent(MiniMapLFGFrame, Minimap)
	self.SetFrameStrata(MiniMapLFGFrame, "MEDIUM")
	self.SetFrameLevel(MiniMapLFGFrame, 8)
	if not self.db.profile.lfg then
		self.SetParent(MiniMapLFGFrame, self)
	end

	-- Update all blizz button positions
	for nickName, button in next, blizzButtonNicknames do
		self.ClearAllPoints(button)
		SetButtonToPosition(button, self.db.profile.blizzButtonLocation[nickName])
		if nickName == "difficulty" then
			if GuildInstanceDifficulty then
				self.ClearAllPoints(GuildInstanceDifficulty)
				SetButtonToPosition(GuildInstanceDifficulty, self.db.profile.blizzButtonLocation[nickName])
			end
			if MiniMapChallengeMode then
				self.ClearAllPoints(MiniMapChallengeMode)
				SetButtonToPosition(MiniMapChallengeMode, self.db.profile.blizzButtonLocation[nickName])
			end
		end
	end

	-- This is our method of cancelling timers, we only let the very last scheduled timer actually run the code.
	-- We do this by using a simple counter, which saves us using the more expensive C_Timer.NewTimer API.
	local started, current = 0, 0
	--[[ Auto Zoom Out ]]--
	local zoomOut = function()
		current = current + 1
		if started == current then
			Minimap:SetZoom(0)
			MinimapZoomIn:Enable()
			MinimapZoomOut:Disable()
			started, current = 0, 0
		end
	end

	local zoomBtnFunc = function()
		if frame.db.profile.autoZoom then
			started = started + 1
			After(10, zoomOut)
		end
	end
	zoomBtnFunc()
	self.HookScript(MinimapZoomIn, "OnClick", zoomBtnFunc)
	self.HookScript(MinimapZoomOut, "OnClick", zoomBtnFunc)

	self.EnableMouseWheel(Minimap, true)
	self.SetScript(Minimap, "OnMouseWheel", function(_, d)
		if d > 0 then
			MinimapZoomIn:Click()
		elseif d < 0 then
			MinimapZoomOut:Click()
		end
	end)

	self.SetScript(Minimap, "OnMouseUp", function(minimapFrame, btn)
		if btn == frame.db.profile.calendarBtn then
			if not InCombatLockdown() then
				GameTimeFrame:Click()
			end
		elseif btn == frame.db.profile.trackingBtn then
			if MiniMapTrackingDropDown then
				ToggleDropDownMenu(1, nil, MiniMapTrackingDropDown, "Minimap", 0, 0)
			end
		elseif btn == frame.db.profile.mapBtn then
			if not InCombatLockdown() then
				MiniMapWorldMapButton:Click()
			end
		elseif btn == frame.db.profile.lfgBtn then
			ToggleLFDParentFrame()
		elseif btn == "LeftButton" then
			Minimap_OnClick(minimapFrame)
		end
	end)
end

function frame:CALENDAR_ACTION_PENDING()
	if not CalendarGetNumPendingInvites or CalendarGetNumPendingInvites() < 1 then
		self.Hide(GameTimeFrame)
	else
		self.Show(GameTimeFrame)
	end
end
frame.CALENDAR_UPDATE_PENDING_INVITES = frame.CALENDAR_ACTION_PENDING
frame:RegisterEvent("CALENDAR_UPDATE_PENDING_INVITES")
frame:RegisterEvent("CALENDAR_ACTION_PENDING")

-- Deferred creation: font-width APIs return 0 during a cold-boot login screen
function frame:PLAYER_ENTERING_WORLD(event)
	self:UnregisterEvent(event)
	self[event] = nil
	CreateClock(self)
	CreateCoords(self)
	local fullMinimapSize = self.db.profile.size + self.db.profile.borderSize
	CreateZoneText(self, fullMinimapSize)
	self:RaiseOverlays()
	-- Ascension render quirk: their client leaves the minimap render cropped when the
	-- mask is (re)applied/resized during the loading screen (see their ElvUI issue tracker);
	-- re-assert the shape + a zoom jiggle after load to force a render-layer refresh.
	-- Idempotent and harmless on stock clients (same mask + one in/out zoom click pair).
	self:ApplyShape(self.db.profile.shape)
	local maxZoom = Minimap:GetZoomLevels() - 1
	if Minimap:GetZoom() ~= maxZoom then
		Minimap_ZoomInClick()
		Minimap_ZoomOutClick()
	else
		Minimap_ZoomOutClick()
		Minimap_ZoomInClick()
	end
end
frame:RegisterEvent("PLAYER_ENTERING_WORLD")

frame:SetScript("OnEvent", function(self, event, addon)
	if event == "ADDON_LOADED" and addon == "BasicMinimap" then
		self:UnregisterEvent(event)
		Init(self)
	elseif event == "PLAYER_LOGIN" then
		self:UnregisterEvent(event)
		Login(self)
		self:SetScript("OnEvent", function(s, e, a)
			s[e](s, e, a)
		end)
	end
end)
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
