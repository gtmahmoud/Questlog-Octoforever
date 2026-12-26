local ADDON_NAME, ns = ...

-- WoW Forever (1.60+, game type "Camelot") dropped the classic QuestLogFrame: the quest log key opens
-- the retail-style quest list docked inside the world map instead. There's nothing left to widen, so
-- this file builds the two-pane quest log as a window of its own, in the shared layout (Layout.lua),
-- and routes the quest log key, the micro menu button and the objective tracker to it.
-- Clients that still have the classic quest log are handled by Classic.lua
if not (ns.Compat and ns.Compat.isForever) then
	return
end

-- Keep API capability checks close to the implementation. Compat decides which client this is;
-- Forever.lua decides whether that client exposes the APIs this recreation requires.
if not (C_QuestLog and C_QuestLog.GetInfo and ns.CreateForeverDetails) then
	return
end

-- Taint: the window is the addon's own, unprotected frame, so showing it, hiding it and everything in
-- it is fine in combat. What Blizzard's code sees of it:
--  * ToggleQuestLog() and QuestMapFrame_OpenToQuestDetails() are replaced (see the end of the file).
--    Their callers - the key binding, the micro menu button and a click on a quest in the objective
--    tracker - call them last thing, so the taint goes no further than that one keypress or click.
--  * QuestInfo_Display() is Blizzard's own detail renderer, shared with the quest giver window, so it
--    is only ever called while neither that nor the map's details are using it (QuestInfoInUseElsewhere).
--    Each caller sets up everything it reads before using it, so nothing from here carries over. A
--    hooksecurefunc() on it puts the shared objective lines and reward values back Blizzard's way after
--    anyone else uses them; hooks like that run after Blizzard's code without tainting it.
--  * The window's name goes in UISpecialFrames so Escape closes it. Blizzard reads that list through
--    securecall(), which keeps the taint from going any further.

local L = ns.Layout
local BASE_WIDTH, BASE_HEIGHT, PANE_TOP, ROW_HEIGHT = L.BASE_WIDTH, L.BASE_HEIGHT, L.PANE_TOP, L.ROW_HEIGHT
local DEFAULT_POINT = {"TOPLEFT", "UIParent", "TOPLEFT", 0, -104}

local selectedQuestID -- The quest shown in the details
local scrollToQuestID -- A quest opened from elsewhere, to bring into view in the list
local currentHeight

local UpdateAll, ShowQuest, RequestUpdate

---------------------------------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------------------------------

local frame = CreateFrame("Frame", "WideQuestLogPlusFrame", UIParent)
frame:Hide()
frame:SetSize(BASE_WIDTH, BASE_HEIGHT)
frame:SetPoint(unpack(DEFAULT_POINT))
frame:SetFrameStrata("MEDIUM")
frame:SetToplevel(true)
frame:EnableMouse(true)
frame:SetMovable(true)
frame:SetClampedToScreen(true)
frame:RegisterForDrag("LeftButton")
tinsert(UISpecialFrames, frame:GetName())

-- Book icon behind the portrait ring of the art
local bookIcon = frame:CreateTexture(nil, "BACKGROUND")
bookIcon:SetTexture("Interface\\QuestFrame\\UI-QuestLog-BookIcon")
bookIcon:SetSize(64, 64)
bookIcon:SetPoint("TOPLEFT", 4, -4)

local LayoutArt = ns.CreateWindowArt(frame)

local windowTitle = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
windowTitle:SetPoint("TOP", 0, -17)
windowTitle:SetText(QUEST_LOG)

local closeButton = CreateFrame("Button", nil, frame, "UIPanelCloseButtonNoScripts")
closeButton:SetPoint("CENTER", frame, "TOPRIGHT", -46, -24)
closeButton:SetScript("OnClick", function()
	frame:Hide()
end)

local settingsButton = CreateFrame("Button", nil, frame)
settingsButton:SetSize(18, 18)
settingsButton:SetPoint("RIGHT", closeButton, "LEFT", -2, 0)
settingsButton:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
settingsButton:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
settingsButton:SetScript("OnClick", function()
	if (ns.OpenOptions) then
		ns.OpenOptions()
	end
end)
settingsButton:SetScript("OnEnter", function(self)
	GameTooltip:SetOwner(self, "ANCHOR_TOP")
	GameTooltip:AddLine("WideQuestLogPlus Settings", 1, 1, 1)
	GameTooltip:AddLine("Click to open addon options.", 1, 0.82, 0)
	GameTooltip:Show()
end)
settingsButton:SetScript("OnLeave", GameTooltip_Hide)

local questCount = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
questCount:SetPoint("RIGHT", frame, "TOPRIGHT", -52, -53)

-- Moved by dragging its title bar
frame:SetScript("OnDragStart", function(self)
	local _, y = GetCursorPosition()
	if ((self:GetTop() - y / self:GetEffectiveScale()) <= PANE_TOP) then
		self:StartMoving()
	end
end)
frame:SetScript("OnDragStop", function(self)
	self:StopMovingOrSizing()
	local point, _, relativePoint, x, y = self:GetPoint(1)
	ns.GetDB().point = {point, "UIParent", relativePoint, x, y}
end)

---------------------------------------------------------------------------------------------------
-- Tracking, and Questie
---------------------------------------------------------------------------------------------------

-- Questie's tracker keeps its own list of tracked quests and only learns about new ones through
-- C_QuestLog.AddQuestWatch(). The client's automatic watch on accepting a quest bypasses that, so a
-- quest can be watched by Blizzard yet missing from Questie's tracker. And Questie's tracker only shows
-- quests in its database, which much of WoW Forever's new content isn't yet. So while Questie's
-- tracker is in charge, a quest counts as tracked only if Questie's tracker shows it
local questieTracker, questiePlayer

local function ImportQuestieModule(name)
	if (not QuestieLoader) then
		return
	end
	local ok, module = pcall(QuestieLoader.ImportModule, QuestieLoader, name)
	return ok and type(module) == "table" and module or nil
end

-- Returns Questie's tracker if it's in charge of this quest, false if it's in charge but can't show
-- the quest, or nil if Blizzard's tracker is in charge
local function TrackerFor(questID)
	if (not (Questie and Questie.db and Questie.db.profile and Questie.db.profile.trackerEnabled)) then
		return nil
	end
	questieTracker = questieTracker or ImportQuestieModule("QuestieTracker")
	questiePlayer = questiePlayer or ImportQuestieModule("QuestiePlayer")
	if (not (questieTracker and questieTracker.IsTrackedByQuestie and questiePlayer)) then
		return nil
	end
	local log = questiePlayer.currentQuestlog
	return (log and log[questID] ~= nil) and questieTracker or false
end

local function CanTrack(questID)
	return TrackerFor(questID) ~= false
end

local function IsTracked(questID)
	local tracker = TrackerFor(questID)
	if (tracker) then
		return tracker.IsTrackedByQuestie(questID) and true or false
	elseif (tracker == false) then
		return false
	end
	return QuestUtils_IsQuestWatched(questID)
end

local warnedUntrackable = {}
local function ToggleTracking(questID)
	local tracker = TrackerFor(questID)
	if (tracker == false) then
		if (not warnedUntrackable[questID]) then
			warnedUntrackable[questID] = true
			ns.Print(format("Questie's tracker can't show %s because the quest is missing from Questie's database.",
				GetQuestLink(questID) or C_QuestLog.GetTitleForQuestID(questID) or questID))
		end
		UIErrorsFrame:AddMessage("Questie can't track this quest yet", 1.0, 0.1, 0.1, 1.0)
		return
	end

	local watched = QuestUtils_IsQuestWatched(questID)
	if (IsTracked(questID)) then
		if (tracker and not watched) then
			tracker:UntrackQuestId(questID)
		elseif (QuestUtil.CanRemoveQuestWatch()) then
			C_QuestLog.RemoveQuestWatch(questID) -- Also untracks it in Questie
		end
	elseif (not watched and C_QuestLog.GetNumQuestWatches() >= Constants.QuestWatchConsts.MAX_QUEST_WATCHES) then
		UIErrorsFrame:AddMessage(OBJECTIVES_WATCH_TOO_MANY, 1.0, 0.1, 0.1, 1.0)
	else
		-- Adding a watch that already exists is harmless, and is what tells Questie to track it
		C_QuestLog.AddQuestWatch(questID)
	end
	RequestUpdate()
end

---------------------------------------------------------------------------------------------------
-- Quest list (left pane)
---------------------------------------------------------------------------------------------------

local listBox = CreateFrame("Frame", nil, frame, "WowScrollBoxList")
listBox:SetPoint("TOPLEFT", L.LIST_LEFT, -PANE_TOP)
listBox:SetWidth(L.LIST_WIDTH)

local listBar = CreateFrame("EventFrame", nil, frame, "MinimalScrollBar")
listBar:SetPoint("TOPLEFT", listBox, "TOPRIGHT", 8, -4)
listBar:SetPoint("BOTTOMLEFT", listBox, "BOTTOMRIGHT", 8, 4)

local noQuestsText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
noQuestsText:SetPoint("TOP", listBox, "TOP", 0, -90)
noQuestsText:SetText(QUESTLOG_NO_QUESTS_TEXT)
noQuestsText:Hide()

local PLUS_TEXTURE = "Interface\\Buttons\\UI-PlusButton-Up"
local MINUS_TEXTURE = "Interface\\Buttons\\UI-MinusButton-Up"
local TITLE_HIGHLIGHT = "Interface\\QuestFrame\\UI-QuestLogTitleHighlight"

local function ToggleHeader(questLogIndex)
	local info = C_QuestLog.GetInfo(questLogIndex)
	if (not info) then
		return
	end
	if (info.isCollapsed) then
		ExpandQuestHeader(questLogIndex)
	else
		CollapseQuestHeader(questLogIndex)
	end
	RequestUpdate()
end

-- Every zone starts the session open; collapsing one only lasts until the next login or reload
local function ExpandAllHeaders()
	for index = C_QuestLog.GetNumQuestLogEntries(), 1, -1 do
		local info = C_QuestLog.GetInfo(index)
		if (info and info.isHeader and info.isCollapsed) then
			ExpandQuestHeader(index)
		end
	end
end

-- The tag at the right of a quest's row: (Failed), (Complete), or its type
local function GetQuestTag(questID)
	if (C_QuestLog.IsFailed(questID)) then
		return FAILED
	elseif (C_QuestLog.IsComplete(questID)) then
		return COMPLETE
	end
	local tagInfo = C_QuestLog.GetQuestTagInfo(questID)
	if (tagInfo and tagInfo.tagName) then
		return tagInfo.tagName
	elseif (C_QuestLog.IsEliteQuest(questID)) then
		return ELITE
	end
end

local function ColorRow(row, highlighted)
	local data = row.data
	if (not data) or data.isSpacer then
		return
	end
	local color, highlight
	if (data.isHeader) then
		color, highlight = QuestDifficultyColors.header, QuestDifficultyHighlightColors.header
	else
		-- Forever's native quest log uses the server-rated quest difficulty when available.
		-- This differs from GetQuestDifficultyColor(level, isScaling) on scaling quests.
		local difficulty = C_PlayerInfo and C_PlayerInfo.GetContentDifficultyQuestForPlayer
			and C_PlayerInfo.GetContentDifficultyQuestForPlayer(data.questID)
		if difficulty and GetDifficultyColor then
			color, highlight = GetDifficultyColor(difficulty)
		else
			color, highlight = GetQuestDifficultyColor(data.difficultyLevel or data.level, data.isScaling, data.questID)
		end
	end
	local text = (highlighted or (data.questID and data.questID == selectedQuestID)) and highlight or color
	row.Text:SetTextColor(text.r, text.g, text.b)
	row.Tag:SetTextColor(text.r, text.g, text.b)
	row.Highlight:SetVertexColor(color.r, color.g, color.b)
	row.Selected:SetVertexColor(color.r, color.g, color.b)
end

local function IsGreyQuest(info)
	if (not info or info.isHeader or info.isHidden or info.isTask or info.isBounty) then
		return false
	end
	local questID = info.questID
	if (not questID or C_QuestLog.IsQuestDisabledForSession(questID) or not C_QuestLog.CanAbandonQuest(questID)) then
		return false
	end
	if (ns.GetOption and ns.GetOption("skipCompletedGrey") and C_QuestLog.IsComplete(questID)) then
		return false
	end
	local difficulty = C_PlayerInfo and C_PlayerInfo.GetContentDifficultyQuestForPlayer
		and C_PlayerInfo.GetContentDifficultyQuestForPlayer(questID)
	if (difficulty ~= nil) then
		if (Enum and Enum.RelativeContentDifficulty and difficulty == Enum.RelativeContentDifficulty.Trivial) then
			return true
		end
		if (GetDifficultyColor) then
			local c = GetDifficultyColor(difficulty)
			local t = QuestDifficultyColors and QuestDifficultyColors.trivial
			if (c and t) then
				return (c == t) or (math.abs((c.r or 0) - t.r) < 0.03 and math.abs((c.g or 0) - t.g) < 0.03 and math.abs((c.b or 0) - t.b) < 0.03)
			end
		end
	end
	local color = GetQuestDifficultyColor(info.difficultyLevel or info.level, info.isScaling, questID)
	local trivial = QuestDifficultyColors and QuestDifficultyColors.trivial
	if (color and trivial) then
		return (color == trivial) or (math.abs((color.r or 0) - trivial.r) < 0.03 and math.abs((color.g or 0) - trivial.g) < 0.03 and math.abs((color.b or 0) - trivial.b) < 0.03)
	end
	return false
end

local function CollectGreyQuests()
	local grey = {}
	for index = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(index)
		if (IsGreyQuest(info)) then
			grey[#grey + 1] = { questID = info.questID, title = info.title or ("Quest " .. info.questID), level = info.difficultyLevel or info.level or 0 }
		end
	end
	return grey
end

local function CollectQuestsByZone()
	local zones = {}
	local byName = {}
	local currentZone = nil
	for index = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(index)
		if (info and info.isHeader) then
			currentZone = info.title or "Other"
		elseif (info and not info.isHidden and not info.isTask and not info.isBounty and info.questID) then
			if (not C_QuestLog.IsQuestDisabledForSession(info.questID) and C_QuestLog.CanAbandonQuest(info.questID)) then
				local zName = currentZone or "Other"
				local entry = byName[zName]
				if (not entry) then
					entry = { name = zName, quests = {} }
					byName[zName] = entry
					zones[#zones + 1] = entry
				end
				entry.quests[#entry.quests + 1] = {
					questID = info.questID,
					title = info.title or ("Quest " .. info.questID),
					level = info.difficultyLevel or info.level or 0,
				}
			end
		end
	end
	return zones, byName
end

local function AbandonQuestList(list, label)
	local abandoned = 0
	for _, q in ipairs(list or {}) do
		if (C_QuestLog.GetLogIndexForQuestID(q.questID) and C_QuestLog.CanAbandonQuest(q.questID)) then
			C_QuestLog.SetSelectedQuest(q.questID)
			C_QuestLog.SetAbandonQuest()
			C_QuestLog.AbandonQuest()
			abandoned = abandoned + 1
		end
	end
	if (abandoned > 0) then
		ns.Print(format("Abandoned %d %s %s.", abandoned, label, abandoned == 1 and "quest" or "quests"))
		RequestUpdate()
	end
end

StaticPopupDialogs["WQLP_ABANDON_BULK_QUESTS"] = {
	text = "%s",
	button1 = YES,
	button2 = NO,
	OnAccept = function(_, data)
		if (data and data.quests) then
			AbandonQuestList(data.quests, data.label or "")
		end
	end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
	preferredIndex = 3,
}

local function PromptAbandonList(quests, headerText, label, colorHex)
	if (not quests or #quests == 0) then
		ns.Print("No matching quests to abandon.")
		return
	end
	local hex = colorHex or "ffd100"
	local lines = { headerText }
	local limit = math.min(#quests, 8)
	for i = 1, limit do
		lines[#lines + 1] = format("|cff%s[%d] %s|r", hex, quests[i].level, quests[i].title)
	end
	if (#quests > limit) then
		lines[#lines + 1] = format("|cff%s... and %d more|r", hex, #quests - limit)
	end
	StaticPopup_Show("WQLP_ABANDON_BULK_QUESTS", table.concat(lines, "\n"), nil, { quests = quests, label = label })
end

local function PromptAbandonGreyQuests()
	local grey = CollectGreyQuests()
	if (#grey == 0) then
		ns.Print("No grey quests to abandon.")
		return
	end
	PromptAbandonList(grey, format("Abandon %d grey %s?", #grey, #grey == 1 and "quest" or "quests"), "grey", "999999")
end

local function PromptAbandonZoneQuests(zoneName)
	local zones, byName = CollectQuestsByZone()
	local target = zoneName and byName[zoneName]
	if (not target and zoneName) then
		local needle = strlower(zoneName)
		for _, z in ipairs(zones) do
			if (strlower(z.name):find(needle, 1, true)) then
				target = z
				break
			end
		end
	end
	if (not target or #target.quests == 0) then
		ns.Print("No abandonable quests found in " .. tostring(zoneName or "that zone") .. ".")
		return
	end
	PromptAbandonList(
		target.quests,
		format("Abandon all %d %s in %s?", #target.quests, #target.quests == 1 and "quest" or "quests", target.name),
		format("%s", target.name),
		"ffd100"
	)
end

local function OpenZoneAbandonMenu(anchor, specificZone)
	if (specificZone) then
		local _, byName = CollectQuestsByZone()
		local z = byName[specificZone]
		MenuUtil.CreateContextMenu(anchor, function(_, root)
			local count = z and #z.quests or 0
			root:CreateButton(format("Abandon All in %s (%d)", specificZone, count), function()
				PromptAbandonZoneQuests(specificZone)
			end):SetEnabled(count > 0)
		end)
		return
	end
	local zones = CollectQuestsByZone()
	MenuUtil.CreateContextMenu(anchor, function(_, root)
		root:CreateTitle("Abandon All Quests in Zone")
		if (#zones == 0) then
			root:CreateButton("No abandonable quests", function() end):SetEnabled(false)
			return
		end
		for _, z in ipairs(zones) do
			local zName = z.name
			root:CreateButton(format("%s (%d)", zName, #z.quests), function()
				PromptAbandonZoneQuests(zName)
			end)
		end
	end)
end

local zoneMapCache
local function ResolveZoneMapID(zoneName)
	if (not zoneName or zoneName == "" or not (C_Map and C_Map.GetMapInfo)) then
		return nil
	end
	if (not zoneMapCache) then
		zoneMapCache = {}
		local zoneType = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
		local dungeonType = Enum and Enum.UIMapType and Enum.UIMapType.Dungeon or 4
		for id = 1, 5000 do
			local info = C_Map.GetMapInfo(id)
			if (info and info.name and info.name ~= "") then
				local key = strlower(info.name)
				local existing = zoneMapCache[key]
				if (not existing) then
					zoneMapCache[key] = { id = id, mapType = info.mapType }
				elseif (info.mapType == zoneType and existing.mapType ~= zoneType) then
					zoneMapCache[key] = { id = id, mapType = info.mapType }
				elseif (info.mapType == dungeonType and existing.mapType ~= zoneType and existing.mapType ~= dungeonType) then
					zoneMapCache[key] = { id = id, mapType = info.mapType }
				end
			end
		end
	end
	local hit = zoneMapCache[strlower(zoneName)]
	return hit and hit.id or nil
end

local function GetQuestMapLocation(questID)
	if (not questID) then
		return nil, nil, nil
	end
	if (C_QuestLog and C_QuestLog.GetNextWaypoint) then
		local ok, mapID, x, y = pcall(C_QuestLog.GetNextWaypoint, questID)
		if (ok and mapID and mapID > 0 and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)) then
			return mapID, x, y
		end
	end
	if (GetQuestUiMapID) then
		local ok, mapID = pcall(GetQuestUiMapID, questID)
		if (ok and mapID and mapID > 0 and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)) then
			return mapID, nil, nil
		end
	end
	-- Fallback: resolve the quest's zone header name (works for custom Turtle WoW zones/dungeons)
	local headerIndex = C_QuestLog.GetHeaderIndexForQuest and C_QuestLog.GetHeaderIndexForQuest(questID)
	local header = headerIndex and C_QuestLog.GetInfo(headerIndex)
	if (header and header.title) then
		local mapID = ResolveZoneMapID(header.title)
		if (mapID) then
			return mapID, nil, nil
		end
	end
	return nil, nil, nil
end

local lastOpenedMapQuestID

local function PositionMapNextToLog()
	if (not WorldMapFrame or not WorldMapFrame:IsShown() or (InCombatLockdown and InCombatLockdown())) then
		return
	end
	if (WorldMapFrame.Raise) then
		pcall(WorldMapFrame.Raise, WorldMapFrame)
	end
	-- Only dock beside the quest log when the map is windowed (not maximized fullscreen)
	if (WorldMapFrame.IsMaximized and WorldMapFrame:IsMaximized()) then
		return
	end
	if (frame and frame:IsShown()) then
		pcall(function()
			WorldMapFrame:SetClampedToScreen(true)
			WorldMapFrame:ClearAllPoints()
			WorldMapFrame:SetPoint("TOPLEFT", frame, "TOPRIGHT", 6, 0)
			if (WorldMapFrame.Raise) then
				WorldMapFrame:Raise()
			end
		end)
	end
end

local function CloseQuestMap()
	lastOpenedMapQuestID = nil
	if (not WorldMapFrame or not WorldMapFrame:IsShown()) then
		return
	end
	if (HideUIPanel) then
		local ok = pcall(HideUIPanel, WorldMapFrame)
		if (ok and not WorldMapFrame:IsShown()) then
			return
		end
	end
	if (ToggleWorldMap) then
		pcall(ToggleWorldMap)
	elseif (WorldMapFrame.Hide) then
		pcall(WorldMapFrame.Hide, WorldMapFrame)
	end
end

local function ShowQuestOnMap(questID)
	if (not questID) then
		return
	end
	if (InCombatLockdown and InCombatLockdown()) then
		ns.Print("Cannot toggle the World Map during combat.")
		return
	end
	-- Second click while the map is already open for this quest closes the map
	if (WorldMapFrame and WorldMapFrame:IsShown() and lastOpenedMapQuestID == questID) then
		CloseQuestMap()
		return
	end
	if (C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID) then
		pcall(C_SuperTrack.SetSuperTrackedQuestID, questID)
	end
	-- Let Questie focus the quest if available and it knows the quest
	local qMap = ImportQuestieModule("QuestieMap")
	if (qMap and type(qMap.ShowQuestOnMap) == "function") then
		local ok = pcall(qMap.ShowQuestOnMap, qMap, questID)
		if (ok and WorldMapFrame and WorldMapFrame:IsShown()) then
			lastOpenedMapQuestID = questID
			C_Timer.After(0, PositionMapNextToLog)
			return
		end
	end
	local mapID, x, y = GetQuestMapLocation(questID)
	if (mapID) then
		if (x and y and (x > 0 or y > 0) and C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates) then
			pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(mapID, x, y))
		end
		if (OpenWorldMap) then
			pcall(OpenWorldMap, mapID)
		else
			if (ToggleWorldMap and (not WorldMapFrame or not WorldMapFrame:IsShown())) then
				pcall(ToggleWorldMap)
			end
			if (WorldMapFrame and WorldMapFrame.SetMapID) then
				pcall(WorldMapFrame.SetMapID, WorldMapFrame, mapID)
			end
		end
		lastOpenedMapQuestID = questID
		C_Timer.After(0, PositionMapNextToLog)
	else
		ns.Print("Could not find a map location for this quest.")
	end
end

local function OpenQuestMenu(row)
	local questID = row.data.questID
	MenuUtil.CreateContextMenu(row, function(_, root)
		root:CreateButton("Show on Map", function()
			ShowQuestOnMap(questID)
		end):SetEnabled(GetQuestMapLocation(questID) ~= nil)
		root:CreateButton(IsTracked(questID) and UNTRACK_QUEST or TRACK_QUEST, function()
			ToggleTracking(questID)
		end):SetEnabled(CanTrack(questID))
		root:CreateButton(SHARE_QUEST, function()
			QuestMapQuestOptions_ShareQuest(questID)
		end):SetEnabled(C_QuestLog.IsPushableQuest(questID) and IsInGroup())
		if (C_QuestLog.CanAbandonQuest(questID)) then
			root:CreateButton(ABANDON_QUEST, function()
				QuestMapQuestOptions_AbandonQuest(questID)
			end)
		end
	end)
end

local function Row_OnClick(self, button)
	local data = self.data
	if (not data) or data.isSpacer then
		return
	end

	if (data.isHeader) then
		if (button == "RightButton") then
			OpenZoneAbandonMenu(self, data.title)
		else
			PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
			ToggleHeader(data.questLogIndex)
		end
	elseif (ChatFrameUtil and ChatFrameUtil.TryInsertQuestLinkForQuestID(data.questID)) then
		return -- Shift-click with a chat box open links the quest
	elseif (IsShiftKeyDown()) then
		ToggleTracking(data.questID) -- Otherwise it toggles tracking, as in Classic
	elseif (button == "RightButton") then
		OpenQuestMenu(self)
	else
		PlaySound(SOUNDKIT.IG_QUEST_LOG_OPEN)
		ShowQuest(data.questID)
	end
end

local function Row_OnEnter(self)
	ColorRow(self, true)
end

local function Row_OnLeave(self)
	ColorRow(self, false)
end

local function SetupRow(row)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

	row.Icon = row:CreateTexture(nil, "ARTWORK")
	row.Icon:SetSize(16, 16)
	row.Icon:SetPoint("LEFT", 3, 0)

	row.Text = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	row.Text:SetJustifyH("LEFT")
	row.Text:SetWordWrap(false)

	row.Tag = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	row.Tag:SetPoint("RIGHT", -2, 0)
	row.Tag:SetJustifyH("RIGHT")

	row.Check = row:CreateTexture(nil, "ARTWORK")
	row.Check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
	row.Check:SetSize(16, 16)
	row.Check:SetPoint("LEFT", L.CHECK_X, 0)
	row.Check:SetVertexColor(64 / 255, 224 / 255, 208 / 255)

	row.Selected = row:CreateTexture(nil, "BACKGROUND")
	row.Selected:SetTexture(TITLE_HIGHLIGHT)
	row.Selected:SetBlendMode("ADD")
	row.Selected:SetAllPoints()

	row.Highlight = row:CreateTexture(nil, "HIGHLIGHT")
	row.Highlight:SetTexture(TITLE_HIGHLIGHT)
	row.Highlight:SetBlendMode("ADD")
	row.Highlight:SetAllPoints()

	row:SetScript("OnClick", Row_OnClick)
	row:SetScript("OnEnter", Row_OnEnter)
	row:SetScript("OnLeave", Row_OnLeave)
end

-- Rows are recycled between zone headers, quests and the blank spacers above headers, so each one is
-- set up from scratch for whatever it's showing now
local function InitRow(row, data)
	if (not row.Text) then
		SetupRow(row)
	end
	row.data = data

	row.Text:SetWidth(0)
	row.Tag:SetText(nil)
	row.Check:Hide()
	row:EnableMouse(not data.isSpacer)

	if (data.isSpacer) then
		row.Icon:Hide()
		row.Text:SetText(nil)
		row.Selected:Hide()
		return
	end

	if (data.isHeader) then
		row.Text:SetPoint("LEFT", L.HEADER_TEXT_X, 0)
		row.Icon:SetTexture(data.isCollapsed and PLUS_TEXTURE or MINUS_TEXTURE)
		row.Icon:Show()
		row.Text:SetText(data.title)
		row.Selected:Hide()
	else
		local questID = data.questID
		local tagInfo = C_QuestLog.GetQuestTagInfo(questID)
		local elite = C_QuestLog.IsEliteQuest(questID) or (tagInfo and tagInfo.isElite)
		row.Text:SetPoint("LEFT", L.QUEST_TEXT_X, 0)
		row.Icon:Hide()
		row.Text:SetText(ns.LevelTitle(data.difficultyLevel or data.level, data.title, ns.QuestSuffix(tagInfo and tagInfo.tagID, elite)))

		local tag = GetQuestTag(questID)
		if (tag) then
			row.Tag:SetText(PARENS_TEMPLATE and PARENS_TEMPLATE:format(tag) or ("(" .. tag .. ")"))
		end

		-- Shorten the title if it would run into the tag
		local room = L.LIST_WIDTH - L.QUEST_TEXT_X - (tag and (row.Tag:GetStringWidth() + 6) or 2)
		if (row.Text:GetStringWidth() > room) then
			row.Text:SetWidth(room)
		end
		row.Check:SetShown(IsTracked(questID))
		row.Selected:SetShown(questID == selectedQuestID)
	end

	ColorRow(row, row:IsMouseOver())
end

local listView = CreateScrollBoxListLinearView()
listView:SetElementExtentCalculator(function(_, data)
	return data.isSpacer and L.HEADER_GAP or ROW_HEIGHT
end)
listView:SetElementInitializer("Button", InitRow)
ScrollUtil.InitScrollBoxListWithScrollBar(listBox, listBar, listView)

-- Collapse or expand every zone at once, like the classic "All" toggle
local collapseAll = CreateFrame("Button", nil, frame)
collapseAll:SetSize(60, 16)
collapseAll:SetPoint("TOPLEFT", 74, -45)
collapseAll.Icon = collapseAll:CreateTexture(nil, "ARTWORK")
collapseAll.Icon:SetSize(16, 16)
collapseAll.Icon:SetPoint("LEFT")
collapseAll:SetHighlightTexture("Interface\\Buttons\\UI-PlusButton-Hilight", "ADD")
collapseAll:GetHighlightTexture():ClearAllPoints()
collapseAll:GetHighlightTexture():SetAllPoints(collapseAll.Icon)
collapseAll.Text = collapseAll:CreateFontString(nil, "ARTWORK", "GameFontNormal")
collapseAll.Text:SetPoint("LEFT", collapseAll.Icon, "RIGHT", 2, 0)
collapseAll.Text:SetText(ALL)
collapseAll:SetScript("OnClick", function(self)
	PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	local collapse = not self.allCollapsed
	for index = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(index)
		if (info and info.isHeader and info.isCollapsed ~= collapse) then
			if (collapse) then
				CollapseQuestHeader(index)
			else
				ExpandQuestHeader(index)
			end
		end
	end
	RequestUpdate()
end)

---------------------------------------------------------------------------------------------------
-- Quest details (right pane)
---------------------------------------------------------------------------------------------------

-- Independent right-pane renderer. Unlike Blizzard's shared QuestInfo_Display,
-- this never reparents or restyles frames used by quest givers and the world map.
local detail = CreateFrame("Frame", nil, frame)
detail:SetPoint("TOPLEFT", L.PARCHMENT_LEFT, -(PANE_TOP - 2))
detail:SetWidth(L.PARCHMENT_RIGHT - L.PARCHMENT_LEFT)

-- Forever's native quest details use this atlas (confirmed by /wqlpart).
-- Replace only the parchment surface, not the classic window frame or the
-- native Rewards shelf. Retain the bundled art underneath as a fallback.
local nativeParchment = detail:CreateTexture(nil, "BACKGROUND", nil, -2)
nativeParchment:SetAllPoints(detail)
if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("QuestDetailsBackgrounds") then
	nativeParchment:SetAtlas("QuestDetailsBackgrounds")
else
	nativeParchment:Hide()
end

detail.ContrastBG = detail:CreateTexture(nil, "BACKGROUND", nil, -1)
detail.ContrastBG:SetAllPoints()
detail.ContrastBG:Hide()

local detailScroll = CreateFrame("ScrollFrame", nil, detail, "ScrollFrameTemplate")
detailScroll:SetPoint("TOPLEFT", 0, -2)
detailScroll:SetPoint("BOTTOMRIGHT", 0, 2)
local scrollBarX = (L.DETAIL_SCROLL_SLOT_X - 4) - L.PARCHMENT_RIGHT
detailScroll.ScrollBar:ClearAllPoints()
detailScroll.ScrollBar:SetPoint("TOPLEFT", detailScroll, "TOPRIGHT", scrollBarX, -4)
detailScroll.ScrollBar:SetPoint("BOTTOMLEFT", detailScroll, "BOTTOMRIGHT", scrollBarX, 4)

local RenderDetails = ns.CreateForeverDetails(detail, detailScroll, L)
local function DisplayDetails(resetScroll)
	detailScroll:SetShown(selectedQuestID ~= nil)
	if QuestTextContrast and QuestTextContrast.IsEnabled() then
		detail.ContrastBG:SetAtlas(QuestTextContrast.GetDefaultBackgroundAtlas())
		detail.ContrastBG:Show()
	else
		detail.ContrastBG:Hide()
	end
	RenderDetails(selectedQuestID, resetScroll)
end

---------------------------------------------------------------------------------------------------
-- Buttons along the bottom
---------------------------------------------------------------------------------------------------

local function CreateBottomButton(text, width, onClick)
	local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	button:SetSize(width or L.BUTTON_WIDTH, L.BUTTON_HEIGHT)
	button:SetText(text)
	button:SetScript("OnClick", onClick)
	return button
end

local function ForSelectedQuest(action)
	return function()
		if (selectedQuestID) then
			action(selectedQuestID)
		end
	end
end

local showMapButton = CreateFrame("Button", nil, detail)
showMapButton:SetSize(30, 30)
showMapButton:SetPoint("TOPRIGHT", detail, "TOPRIGHT", -10, -20)
showMapButton:SetFrameLevel(detailScroll:GetFrameLevel() + 10)
showMapButton:SetMotionScriptsWhileDisabled(true)

showMapButton.bg = showMapButton:CreateTexture(nil, "BACKGROUND")
showMapButton.bg:SetPoint("TOPLEFT", -1, 1)
showMapButton.bg:SetPoint("BOTTOMRIGHT", 1, -1)
showMapButton.bg:SetColorTexture(0.18, 0.12, 0.06, 0.85)

showMapButton.icon = showMapButton:CreateTexture(nil, "ARTWORK")
showMapButton.icon:SetAllPoints()
showMapButton.icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
showMapButton.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

showMapButton:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
showMapButton:SetScript("OnMouseDown", function(self)
	if (self:IsEnabled()) then
		self.icon:SetPoint("TOPLEFT", 1, -1)
		self.icon:SetPoint("BOTTOMRIGHT", 1, -1)
	end
end)
showMapButton:SetScript("OnMouseUp", function(self)
	self.icon:ClearAllPoints()
	self.icon:SetAllPoints()
end)
showMapButton:SetScript("OnClick", ForSelectedQuest(ShowQuestOnMap))
showMapButton:SetScript("OnEnter", function(self)
	GameTooltip:SetOwner(self, "ANCHOR_LEFT")
	GameTooltip:AddLine("Show / Hide Quest on Map", 1, 1, 1)
	if (WorldMapFrame and WorldMapFrame:IsShown() and lastOpenedMapQuestID == selectedQuestID) then
		GameTooltip:AddLine("Click to close map", 1, 0.82, 0)
	elseif (selectedQuestID) then
		local mapID = GetQuestMapLocation(selectedQuestID)
		local mapInfo = mapID and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
		if (mapInfo and mapInfo.name) then
			GameTooltip:AddLine("Click to open map to " .. mapInfo.name, 1, 0.82, 0)
		else
			GameTooltip:AddLine("No map location found for this quest.", 0.7, 0.7, 0.7)
		end
	else
		GameTooltip:AddLine("Select a quest first.", 0.7, 0.7, 0.7)
	end
	GameTooltip:Show()
end)
showMapButton:SetScript("OnLeave", GameTooltip_Hide)

local abandonButton = CreateBottomButton(ABANDON_QUEST, 112, ForSelectedQuest(QuestMapQuestOptions_AbandonQuest))
abandonButton:SetPoint("BOTTOMLEFT", L.BUTTON_LEFT, L.BUTTON_BOTTOM)

local abandonGreyButton = CreateBottomButton("Abandon Grey", 118, PromptAbandonGreyQuests)
abandonGreyButton:SetPoint("LEFT", abandonButton, "RIGHT", 4, 0)
abandonGreyButton:SetMotionScriptsWhileDisabled(true)
abandonGreyButton:SetScript("OnEnter", function(self)
	local grey = CollectGreyQuests()
	GameTooltip:SetOwner(self, "ANCHOR_TOP")
	GameTooltip:AddLine("Abandon All Grey Quests", 1, 1, 1)
	if (#grey == 0) then
		local note = (ns.GetOption and ns.GetOption("skipCompletedGrey")) and "No incomplete grey quests to abandon." or "No grey quests to abandon."
		GameTooltip:AddLine(note, 0.7, 0.7, 0.7, true)
	else
		GameTooltip:AddLine(format("Click to abandon %d grey %s:", #grey, #grey == 1 and "quest" or "quests"), 1, 0.82, 0)
		local limit = math.min(#grey, 10)
		for i = 1, limit do
			GameTooltip:AddLine(format("  [%d] %s", grey[i].level, grey[i].title), 0.6, 0.6, 0.6)
		end
		if (#grey > limit) then
			GameTooltip:AddLine(format("  ... and %d more", #grey - limit), 0.6, 0.6, 0.6)
		end
	end
	GameTooltip:Show()
end)
abandonGreyButton:SetScript("OnLeave", GameTooltip_Hide)

local abandonZoneButton = CreateBottomButton("Abandon Zone", 112, function(self)
	OpenZoneAbandonMenu(self)
end)
abandonZoneButton:SetPoint("LEFT", abandonGreyButton, "RIGHT", 4, 0)
abandonZoneButton:SetMotionScriptsWhileDisabled(true)
abandonZoneButton:SetScript("OnEnter", function(self)
	GameTooltip:SetOwner(self, "ANCHOR_TOP")
	GameTooltip:AddLine("Abandon All Quests in a Zone", 1, 1, 1)
	GameTooltip:AddLine("Click to pick a zone, or right-click any zone header in the list.", 1, 0.82, 0, true)
	GameTooltip:Show()
end)
abandonZoneButton:SetScript("OnLeave", GameTooltip_Hide)

local exitButton = CreateBottomButton(EXIT, 77, function()
	frame:Hide()
end)
exitButton:SetPoint("BOTTOMRIGHT", -L.BUTTON_RIGHT, L.BUTTON_BOTTOM)

local shareButton = CreateBottomButton(SHARE_QUEST, nil, ForSelectedQuest(QuestMapQuestOptions_ShareQuest))
shareButton:SetPoint("RIGHT", exitButton, "LEFT")

local trackButton = CreateBottomButton(TRACK_QUEST_ABBREV, nil, ForSelectedQuest(ToggleTracking))
trackButton:SetPoint("RIGHT", shareButton, "LEFT")

-- Say why the button is greyed out for quests Questie can't track
trackButton:SetMotionScriptsWhileDisabled(true)
trackButton:SetScript("OnEnter", function(self)
	if (self.untrackable) then
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Can't track with Questie", 1, 1, 1)
		GameTooltip:AddLine("This quest is missing from Questie's database, so Questie's tracker can't show it.", nil, nil, nil, true)
		GameTooltip:Show()
	end
end)
trackButton:SetScript("OnLeave", GameTooltip_Hide)

local function UpdateButtons()
	local showGrey = not ns.GetOption or ns.GetOption("showAbandonGrey")
	local showZone = not ns.GetOption or ns.GetOption("showAbandonZone")
	abandonGreyButton:SetShown(showGrey)
	if (showGrey) then
		local greyCount = #CollectGreyQuests()
		abandonGreyButton:SetText(greyCount > 0 and format("Abandon Grey (%d)", greyCount) or "Abandon Grey")
		abandonGreyButton:SetEnabled(greyCount > 0)
	end
	abandonZoneButton:SetShown(showZone)
	if (showZone) then
		abandonZoneButton:ClearAllPoints()
		abandonZoneButton:SetPoint("LEFT", showGrey and abandonGreyButton or abandonButton, "RIGHT", 4, 0)
		local zones = CollectQuestsByZone()
		abandonZoneButton:SetEnabled(#zones > 0)
	end
	local showMap = not ns.GetOption or ns.GetOption("showMapButton")
	local questID = selectedQuestID
	if (not questID) then
		abandonButton:Disable()
		shareButton:Disable()
		trackButton:Disable()
		showMapButton:Hide()
		return
	end
	showMapButton:SetShown(showMap)
	if (showMap) then
		local hasLoc = GetQuestMapLocation(questID) ~= nil
		showMapButton:SetEnabled(hasLoc)
		showMapButton.icon:SetDesaturated(not hasLoc)
		showMapButton:SetAlpha(hasLoc and 1 or 0.45)
	end

	local disabled = C_QuestLog.IsQuestDisabledForSession(questID)
	abandonButton:SetEnabled(not disabled and C_QuestLog.CanAbandonQuest(questID))
	shareButton:SetEnabled(not disabled and C_QuestLog.IsPushableQuest(questID) and IsInGroup())

	local tracked, trackable = IsTracked(questID), CanTrack(questID)
	trackButton:SetText(tracked and UNTRACK_QUEST_ABBREV or TRACK_QUEST_ABBREV)
	trackButton:SetEnabled(trackable and ((tracked and QuestUtil.CanRemoveQuestWatch()) or (not tracked and not disabled)))
	trackButton.untrackable = not trackable
end

---------------------------------------------------------------------------------------------------
-- Refreshing
---------------------------------------------------------------------------------------------------

-- Zones with the same average quest level sort alphabetically, ignoring a leading "The" (The Barrens
-- goes under B)
local function ZoneSortKey(header)
	return (strlower(header.title or ""):gsub("^the%s+", ""))
end

-- Zone order, by name, worked out when the window opens and held while it stays open, so dropping or
-- finishing a quest doesn't shuffle the zones on screen. Zones that turn up while it's open go after
-- the rest
local zoneOrder

local function QuestLevel(quest)
	return quest.difficultyLevel or quest.level or 0
end

-- Quests sort highest level first; quests of the same level keep the quest log's order
local function SortQuests(quests)
	table.sort(quests, function(a, b)
		local levelA, levelB = QuestLevel(a), QuestLevel(b)
		if (levelA ~= levelB) then
			return levelA > levelB
		end
		return a.questLogIndex < b.questLogIndex
	end)
end

-- The average level of the quests showing under a zone
local function AverageLevel(quests)
	local total = 0
	for _, quest in ipairs(quests) do
		total = total + QuestLevel(quest)
	end
	return total / math.max(#quests, 1)
end

-- Same visibility rules as the map's quest list: no hidden quests, world quests or bonus objectives,
-- and zones only when something under them would show. Quests outside any zone come first, then the
-- zones from the highest average quest level to the lowest, so the zones you're levelling in now sit
-- at the top, each after a blank spacer but the first. Within each, quests go highest level first. Returns the list entries,
-- every quest that would show with its zone open, and whether every zone is collapsed
local function BuildEntries()
	local entries, quests, zones = {}, {}, {}
	local header

	for index = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(index)
		if (info and info.isHeader) then
			header = info
			header.quests = {}
			header.sortKey = ZoneSortKey(header)
			zones[#zones + 1] = header
		elseif (info and not info.isHidden and not info.isTask and (not info.isBounty or C_QuestLog.IsComplete(info.questID))) then
			quests[#quests + 1] = info
			if (header) then
				header.quests[#header.quests + 1] = info
			else
				entries[#entries + 1] = info
			end
		end
	end

	-- Preserve Blizzard's quest-log order. WideQuestLogPlus is a presentation addon by default;
	-- alternate sorting belongs in an opt-in preference, not the canonical Forever recreation.
	local anyHeader, anyExpanded = false, false
	for _, zone in ipairs(zones) do
		if (#zone.quests > 0) then
			entries[#entries + 1] = zone
			anyHeader = true
			if (not zone.isCollapsed) then
				anyExpanded = true
				for _, quest in ipairs(zone.quests) do
					entries[#entries + 1] = quest
				end
			end
		end
	end

	return entries, quests, anyHeader and not anyExpanded
end

-- Picks a quest to show when nothing (or a quest no longer in the log) is selected: the first one
-- showing, or failing that the first one under a collapsed zone
local function ValidateSelection(entries, quests)
	if (selectedQuestID and C_QuestLog.GetLogIndexForQuestID(selectedQuestID)) then
		return
	end
	selectedQuestID = nil
	for _, info in ipairs(entries) do
		if (info.questID and not info.isHeader) then
			selectedQuestID = info.questID
			return
		end
	end
	selectedQuestID = quests[1] and quests[1].questID
end

local function UpdateList(entries)
	listBox:SetDataProvider(CreateDataProvider(entries), ScrollBoxConstants.RetainScrollPosition)

	-- Bring a quest opened from elsewhere into view once it's in the list (its zone may still have been
	-- opening)
	if (scrollToQuestID) then
		local index = listBox:FindElementDataIndexByPredicate(function(data)
			return data.questID == scrollToQuestID
		end)
		if (index) then
			scrollToQuestID = nil
			listBox:ScrollToElementDataIndex(index, ScrollBoxConstants.AlignNearest, 0, ScrollBoxConstants.NoScrollInterpolation)
		end
	end
end

local function UpdateCount(numQuests)
	local maxQuests = C_QuestLog.GetMaxNumQuestsCanAccept and C_QuestLog.GetMaxNumQuestsCanAccept() or 0
	local color = (numQuests > maxQuests) and RED_FONT_COLOR_CODE or HIGHLIGHT_FONT_COLOR_CODE
	questCount:SetFormattedText(QUEST_LOG_COUNT_TEMPLATE, color, numQuests, maxQuests)
end

function UpdateAll(resetScroll)
	if (not frame:IsShown()) then
		return
	end

	local entries, quests, allCollapsed = BuildEntries()
	ValidateSelection(entries, quests)

	noQuestsText:SetShown(#quests == 0)
	collapseAll.allCollapsed = allCollapsed
	collapseAll.Icon:SetTexture(allCollapsed and PLUS_TEXTURE or MINUS_TEXTURE)

	UpdateList(entries)
	UpdateCount(#quests)
	DisplayDetails(resetScroll)
	UpdateButtons()
end

ns.RegisterOptionsRefresh(function()
	UpdateAll(false)
end)

function ShowQuest(questID)
	selectedQuestID = questID
	scrollToQuestID = questID

	-- Open the quest's zone if it's collapsed
	local headerIndex = C_QuestLog.GetHeaderIndexForQuest(questID)
	local header = headerIndex and C_QuestLog.GetInfo(headerIndex)
	if (header and header.isCollapsed) then
		ExpandQuestHeader(headerIndex)
	end

	if (frame:IsShown()) then
		UpdateAll(true)
	else
		frame:Show()
	end
end

-- QUEST_LOG_UPDATE comes in bursts, so repaint at most once a frame
local updatePending
function RequestUpdate()
	if (updatePending or not frame:IsShown()) then
		return
	end
	updatePending = true
	C_Timer.After(0, function()
		updatePending = nil
		UpdateAll()
	end)
end

frame:SetScript("OnEvent", function(_, event, unit)
	if (event ~= "UNIT_QUEST_LOG_CHANGED" or unit == "player") then
		RequestUpdate()
	end
end)
for _, event in ipairs({
	"QUEST_LOG_UPDATE",
	"QUEST_WATCH_LIST_CHANGED",
	"QUEST_ACCEPTED",
	"QUEST_REMOVED",
	"QUEST_TURNED_IN",
	"UNIT_QUEST_LOG_CHANGED",
	"GROUP_ROSTER_UPDATE",
	"PLAYER_LEVEL_UP"
}) do
	frame:RegisterEvent(event)
end

-- Take the QuestInfo elements back once whatever borrowed them closes
for _, borrower in pairs({QuestFrame, QuestLogPopupDetailFrame, QuestMapFrame and QuestMapFrame.DetailsFrame or nil}) do
	borrower:HookScript("OnHide", RequestUpdate)
end

---------------------------------------------------------------------------------------------------
-- Resizing
---------------------------------------------------------------------------------------------------

local function ApplyHeight(height)
	height = ns.ClampHeight(frame, height or BASE_HEIGHT, ROW_HEIGHT)
	if (height == currentHeight) then
		return
	end
	currentHeight = height

	frame:SetHeight(height)
	local paneHeight = height - L.PANE_INSET
	listBox:SetHeight(paneHeight)
	detail:SetHeight(paneHeight + 4)
	LayoutArt(height)
end

ns.CreateResizeGrip(frame, ApplyHeight, function()
	return currentHeight
end)

ApplyHeight(BASE_HEIGHT)

---------------------------------------------------------------------------------------------------
-- Showing and hiding
---------------------------------------------------------------------------------------------------

-- The saved height is applied every time the window opens rather than when it loads, because the
-- screen size and UI scale aren't settled then and the clamp to the screen would cut it short. The
-- saved value is left alone, so a smaller screen only shrinks the window, not the setting
local headersOpened
frame:SetScript("OnShow", function()
	PlaySound(SOUNDKIT.IG_QUEST_LOG_OPEN)
	ApplyHeight(ns.GetDB().height)
	if (not headersOpened) then
		headersOpened = true
		ExpandAllHeaders()
	end
	UpdateAll(true)
end)

frame:SetScript("OnHide", function()
	scrollToQuestID = nil
	zoneOrder = nil -- Sorted afresh next time the window opens
	PlaySound(SOUNDKIT.IG_QUEST_LOG_CLOSE)
	StaticPopup_Hide("ABANDON_QUEST")
	StaticPopup_Hide("ABANDON_QUEST_WITH_ITEMS")
	StaticPopup_Hide("WQLP_ABANDON_BULK_QUESTS")
	lastOpenedMapQuestID = nil
end)

local function Toggle()
	frame:SetShown(not frame:IsShown())
end

---------------------------------------------------------------------------------------------------
-- Taking over the quest log
---------------------------------------------------------------------------------------------------

-- The quest log key binding and the micro menu button call ToggleQuestLog(); the objective tracker (and
-- Questie, and a few others) call QuestMapFrame_OpenToQuestDetails(). See the taint note at the top.
-- The world map (M) keeps its own quest list, and /wqlp map hands the quest log key back to it
local BlizzardToggleQuestLog = ToggleQuestLog
local BlizzardOpenToQuestDetails = QuestMapFrame_OpenToQuestDetails

function ToggleQuestLog(...)
	if (ns.GetDB().useMap) then
		return BlizzardToggleQuestLog(...)
	end
	Toggle()
end

function QuestMapFrame_OpenToQuestDetails(questID, ...)
	if (ns.GetDB().useMap or not questID or not C_QuestLog.GetLogIndexForQuestID(questID)) then
		return BlizzardOpenToQuestDetails(questID, ...)
	end
	ShowQuest(questID)
end

SLASH_WIDEQUESTLOGPLUS1 = "/wqlp"
SLASH_WIDEQUESTLOGPLUS2 = "/widequestlogplus"
SlashCmdList.WIDEQUESTLOGPLUS = function(msg)
	msg = strlower(strtrim(msg or ""))
	local db = ns.GetDB()
	if (msg == "") then
		Toggle()
	elseif (msg == "reset") then
		db.height, db.point = nil, nil
		frame:ClearAllPoints()
		frame:SetPoint(unpack(DEFAULT_POINT))
		ApplyHeight(BASE_HEIGHT)
		ns.Print("quest log size and position reset.")
	elseif (msg == "abandongrey" or msg == "grey" or msg == "gray") then
		PromptAbandonGreyQuests()
	elseif (msg:match("^abandonzone%s+(.+)")) then
		PromptAbandonZoneQuests(msg:match("^abandonzone%s+(.+)"));
	elseif (msg == "options" or msg == "settings" or msg == "config") then
		if (ns.OpenOptions) then ns.OpenOptions() end
	elseif (msg == "showmap") then
		if (selectedQuestID) then ShowQuestOnMap(selectedQuestID) else ns.Print("No quest selected.") end
	elseif (msg == "map") then
		db.useMap = (not db.useMap) or nil
		if (db.useMap) then
			frame:Hide()
			ns.Print("the quest log key now opens Blizzard's map quest log. |cffffd200/wqlp map|r switches back.")
		else
			ns.Print("the quest log key now opens the wide quest log.")
		end
	else
		ns.Print("commands:")
		print("  |cffffd200/wqlp|r - open or close the quest log")
		print("  |cffffd200/wqlp reset|r - restore the default size and position")
		print("  |cffffd200/wqlp abandongrey|r - abandon all grey (trivial) quests")
		print("  |cffffd200/wqlp abandonzone <zone>|r - abandon all quests in a zone")
		print("  |cffffd200/wqlp options|r - open WideQuestLogPlus settings")
		print("  |cffffd200/wqlp showmap|r - open the World Map to the selected quest")
		print("  |cffffd200/wqlp map|r - switch the quest log key between this log and Blizzard's map log")
	end
end

-- The saved position, once saved variables have loaded, and a refresh whenever Questie's tracker
-- updates (untracking from its own menu doesn't always touch Blizzard's watch list)
local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, _, name)
	if (name ~= ADDON_NAME) then
		return
	end
	self:UnregisterEvent("ADDON_LOADED")

	local point = ns.GetDB().point
	if (point) then
		frame:ClearAllPoints()
		frame:SetPoint(point[1], UIParent, point[3], point[4], point[5])
	end

	local tracker = ImportQuestieModule("QuestieTracker")
	if (tracker and type(tracker.Update) == "function") then
		hooksecurefunc(tracker, "Update", RequestUpdate)
	end
end)
