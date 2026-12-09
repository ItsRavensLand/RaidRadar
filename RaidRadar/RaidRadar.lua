--[[--------------------------------------------------------------------------
	RaidRadar - Live Warmane /global LFM Grid Finder & 1-Click Whisper
	WotLK 3.3.5a (Interface 30300, Lua 5.1) • Council of Nerds
--------------------------------------------------------------------------]]

local ADDON_NAME = "RaidRadar"
local RR = {}
_G.RaidRadar = RR

local floor, max, min = math.floor, math.max, math.min
local format, lower, find, match, gsub = string.format, string.lower, string.find, string.match, string.gsub
local tinsert, tremove, tsort = table.insert, table.remove, table.sort

local ENTRY_EXPIRE_SEC = 240 -- 4 minutes
local MAX_ENTRIES = 80
local VISIBLE_ROWS = 11
local ROW_HEIGHT = 24

local FONT = "Fonts\\FRIZQT__.TTF"
local WHITE_TEX = "Interface\\Buttons\\WHITE8X8"

local CLASS_SHORT = {
	DEATHKNIGHT = "DK",
	DRUID       = "Druid",
	HUNTER      = "Hunter",
	MAGE        = "Mage",
	PALADIN     = "Pala",
	PRIEST      = "Priest",
	ROGUE       = "Rogue",
	SHAMAN      = "Sham",
	WARLOCK     = "Lock",
	WARRIOR     = "Warr",
}

local CLASS_ALIASES = {
	DEATHKNIGHT = { "dk", "death knight", "fdk", "uhdk", "bdk" },
	DRUID       = { "druid", "rdruid", "bdruid", "boomkin", "boomy", "feral", "resto" },
	HUNTER      = { "hunter", "hunt", "mm" },
	MAGE        = { "mage", "fmage", "amage" },
	PALADIN     = { "pala", "paladin", "hpala", "ppala", "ret", "rpal" },
	PRIEST      = { "priest", "disc", "hpriest", "spriest", "shadow" },
	ROGUE       = { "rogue", "rog" },
	SHAMAN      = { "sham", "shaman", "rsham", "esham", "ele", "enh" },
	WARLOCK     = { "lock", "warlock", "demo", "affli" },
	WARRIOR     = { "warr", "warrior", "fwar", "pwar", "arms" },
}

local FILTERS = {
	{ key = "ALL",    label = "All",     color = { 0.85, 0.90, 0.95 } },
	{ key = "ICC",    label = "ICC",     color = { 0.41, 0.80, 0.94 } },
	{ key = "RS",     label = "RS",      color = { 1.00, 0.42, 0.25 } },
	{ key = "TOC",    label = "ToC",     color = { 0.95, 0.80, 0.25 } },
	{ key = "VOA",    label = "VoA",     color = { 0.55, 0.85, 1.00 } },
	{ key = "WEEKLY", label = "Weekly",  color = { 0.30, 1.00, 0.45 } },
	{ key = "FOSPOS", label = "FoS/PoS", color = { 0.78, 0.45, 1.00 } },
	{ key = "DUN",    label = "RDF/Old", color = { 0.85, 0.72, 0.50 } },
	{ key = "PVP",    label = "PvP",     color = { 1.00, 0.28, 0.35 } },
}

local FILTER_COLORS = {}
for _, f in ipairs(FILTERS) do
	FILTER_COLORS[f.key] = f.color
end

RR.entries = {}       -- ordered list of parsed LFM entries
RR.byLeader = {}      -- leaderLower -> entry
RR.whispered = {}     -- leaderLower -> timestamp
RR.activeFilter = "ALL"
RR.searchText = ""
RR.paused = false
RR.scrollOffset = 0
RR.roleOverride = nil -- nil (auto), "DPS", "Tank", "Heal"

-- Helpers -----------------------------------------------------------

local function PrintMsg(text)
	DEFAULT_CHAT_FRAME:AddMessage("|cff00e5ff[RaidRadar]|r " .. tostring(text))
end

local function ApplyBox(frame, bgAlpha)
	frame:SetBackdrop({
		bgFile = WHITE_TEX,
		edgeFile = WHITE_TEX,
		tile = false,
		edgeSize = 1,
		insets = { left = 0, right = 0, top = 0, bottom = 0 },
	})
	frame:SetBackdropColor(0.06, 0.07, 0.09, bgAlpha or 0.94)
	frame:SetBackdropBorderColor(0.20, 0.24, 0.30, 1)
end

local function FormatAge(sec)
	if sec < 5 then return "now" end
	if sec < 60 then return format("%ds", floor(sec)) end
	return format("%dm", floor(sec / 60))
end

local function StripLinks(text)
	-- Turn item/achievement/spell links into readable [Name]
	local clean = gsub(text, "|c%x%x%x%x%x%x%x%x", "")
	clean = gsub(clean, "|r", "")
	clean = gsub(clean, "|H.-|h(.-)|h", "%1")
	return clean
end

-- Auto-Detect Player Class, Talent Spec & GearScore -----------------

function RR:GetPlayerGearScore()
	if GearScore_GetScore then
		local ok, gs = pcall(GearScore_GetScore, UnitName("player"), "player")
		if ok and type(gs) == "number" and gs > 0 then
			return floor(gs), "GS"
		end
	end
	-- Fallback: average equipped item level
	local sum, count = 0, 0
	for slot = 1, 18 do
		if slot ~= 4 and slot ~= 19 then -- skip shirt & tabard
			local link = GetInventoryItemLink("player", slot)
			if link then
				local _, _, _, ilvl = GetItemInfo(link)
				if ilvl and ilvl > 0 then
					sum = sum + ilvl
					count = count + 1
				end
			end
		end
	end
	if count > 0 then
		return floor(sum / count), "iLvl"
	end
	return 0, "GS"
end

function RR:GetPlayerSpecString()
	local _, classFile = UnitClass("player")
	local classShort = CLASS_SHORT[classFile] or UnitClass("player") or "Player"

	local t1, t2, t3 = 0, 0, 0
	local bestName, bestPts = "", -1
	for i = 1, 3 do
		local name, _, pts = GetTalentTabInfo(i)
		pts = tonumber(pts) or 0
		if i == 1 then t1 = pts
		elseif i == 2 then t2 = pts
		else t3 = pts end
		if pts > bestPts and name then
			bestPts = pts
			bestName = name
		end
	end

	local gs, gsTag = self:GetPlayerGearScore()
	local roleStr = self.roleOverride and (" " .. self.roleOverride) or ""
	local specPart = (bestName ~= "") and (bestName .. " " .. classShort) or classShort
	local treePart = format("%d/%d/%d", t1, t2, t3)
	local scorePart = (gs > 0) and format(" | %d %s", gs, gsTag) or ""

	return format("%s%s %s%s", specPart, roleStr, treePart, scorePart)
end

function RR:BuildDefaultWhisper()
	local prefix = (RaidRadarDB and RaidRadarDB.prefix) or "Inv please!"
	if prefix ~= "" then
		return prefix .. " " .. self:GetPlayerSpecString()
	end
	return self:GetPlayerSpecString()
end

function RR:RefreshWhisperBox()
	if not self.whisperBox then return end
	if not self.customWhisperEdited then
		self.whisperBox:SetText(self:BuildDefaultWhisper())
	end
end

-- Chat Parser (Warmane /global LFM) ---------------------------------

local function DetectRaidCategory(low)
	-- ICC
	if find(low, "%f[%a]icc%f[%A]") or find(low, "icecrown") or find(low, "icc%d") then
		local size = find(low, "25") and "25" or (find(low, "10") and "10" or "")
		local diff = (find(low, "hc") or find(low, "heroic") or find(low, "bane") or find(low, "lod")) and "HC" or (find(low, "%d+n") and "N" or "")
		return "ICC", "ICC" .. (size ~= "" and (" " .. size .. diff) or (diff ~= "" and (" " .. diff) or ""))
	end
	-- Ruby Sanctum
	if find(low, "%f[%a]rs%d") or find(low, "%f[%a]rs%f[%A]") or find(low, "ruby sanctum") or find(low, "halion") then
		local size = find(low, "25") and "25" or (find(low, "10") and "10" or "")
		local diff = (find(low, "hc") or find(low, "heroic")) and "HC" or ""
		return "RS", "RS" .. (size ~= "" and (" " .. size .. diff) or "")
	end
	-- ToC / ToGC
	if find(low, "togc") or find(low, "toc%d") or find(low, " toc") or find(low, "^toc") or find(low, "trial of the crusader") then
		local size = find(low, "25") and "25" or (find(low, "10") and "10" or "")
		local diff = (find(low, "togc") or find(low, "hc") or find(low, "heroic")) and "HC" or ""
		return "TOC", (diff == "HC" and "ToGC" or "ToC") .. (size ~= "" and (" " .. size) or "")
	end
	-- VoA
	if find(low, "voa") or find(low, "vault of archavon") or find(low, "toravon") then
		local size = find(low, "25") and "25" or (find(low, "10") and "10" or "")
		return "VOA", "VoA" .. (size ~= "" and (" " .. size) or "")
	end
	-- Weekly Raid Quest
	if find(low, "weekly") or find(low, "must die") or find(low, "razorscale") or find(low, "flame leviathan") or find(low, "ignis") or find(low, "xt%-002") or find(low, "anub'rekhan") or find(low, "noth") or find(low, "patchwerk") or find(low, "sartharion") or find(low, "malygos") or find(low, "lord jaraxxus") then
		return "WEEKLY", "Weekly"
	end
	-- FoS / PoS / HoR
	if find(low, "fos") or find(low, "pos") or find(low, "hor") or find(low, "forge of souls") or find(low, "pit of saron") or find(low, "halls of reflection") then
		local tag = ""
		if find(low, "fos") then tag = tag .. "FoS" end
		if find(low, "pos") then tag = (tag ~= "" and (tag .. "/") or "") .. "PoS" end
		if find(low, "hor") then tag = (tag ~= "" and (tag .. "/") or "") .. "HoR" end
		if tag == "" then tag = "FoS/PoS" end
		return "FOSPOS", tag
	end
	-- PvP / Arena / Premade BG / WG
	if find(low, "2v2") or find(low, "3v3") or find(low, "arena") or find(low, "premade") or find(low, "rbg") or find(low, "bg farm") or find(low, "2s ") or find(low, "3s ") then
		local tag = find(low, "2v2") and "Arena 2v2" or (find(low, "3v3") and "Arena 3v3" or (find(low, "premade") and "Premade BG" or "PvP"))
		return "PVP", tag
	end
	-- Classic/TBC/Other WotLK raids & RDF
	if find(low, "ony") or find(low, "onyxia") then return "DUN", "Onyxia" end
	if find(low, "ulduar") or find(low, "uld%d") or find(low, " uld ") then return "DUN", "Ulduar" end
	if find(low, "naxx") then return "DUN", "Naxx" end
	if find(low, "os%d") or find(low, "os 10") or find(low, "os 25") or find(low, "obsidian") then return "DUN", "OS" end
	if find(low, "eoe") then return "DUN", "EoE" end
	if find(low, "rdf") or find(low, "rhc") or find(low, "heroic") or find(low, "dungeon") or find(low, "toc5") or find(low, "toc 5") then
		return "DUN", find(low, "toc") and "ToC 5" or "RDF HC"
	end
	if find(low, "kara") or find(low, "bt ") or find(low, "swp") or find(low, "sunwell") or find(low, "aq40") or find(low, "bwl") or find(low, "mc ") then
		return "DUN", "Tmog/Old"
	end

	return nil, nil
end

local function ExtractGS(low)
	-- Match patterns like 5.5k, 6k, 5.8k+, 5500, 5800+, 6.2
	local kNum = match(low, "(%d%.%d)%s*k")
	if kNum then return kNum .. "k+" end
	local kInt = match(low, "([456])%s*k%s*[+g ]")
	if kInt then return kInt .. ".0k+" end
	local rawGs = match(low, "([456]%d%d%d)%s*[+g ]?")
	if rawGs then
		local n = tonumber(rawGs)
		if n and n >= 4000 and n <= 6900 then
			return format("%.1fk+", n / 1000)
		end
	end
	local decGs = match(low, "([456]%.%d)%s*[+ ]?gs")
	if decGs then return decGs .. "k+" end
	return "Any"
end

local function ExtractSlots(low)
	-- Match 18/25, 8/10, 4/5
	local cur, tot = match(low, "(%d+)%s*/%s*(%d+)")
	if cur and tot then
		local c, t = tonumber(cur), tonumber(tot)
		if c and t and (t == 5 or t == 10 or t == 25 or t == 40) and c <= t then
			return format("%d/%d", c, t)
		end
	end
	local lfNum = match(low, "lf(%d+)m")
	if lfNum then return "Need " .. lfNum end
	if find(low, "last spot") or find(low, "last 1") or find(low, "1 last") then return "Last 1" end
	return "-"
end

local function IsLFMMessage(low)
	-- Block guild recruitment spam (EN / ES / PT / FR / DE / RU)
	if find(low, "reclut") or find(low, "hermandad") or find(low, "recruit")
		or find(low, "guild") or find(low, "rosters") or find(low, "horario")
		or find(low, "por semana") or find(low, "sistema de loot") or find(low, "dkp")
		or find(low, "discord%.gg") or find(low, "recrute") or find(low, "gilde")
		or find(low, "raid diarias") or find(low, "apply") then
		return false
	end
	-- Skip pure trade spam
	if (find(low, "^wts ") or find(low, "^wtb ") or find(low, " wts ") or find(low, " wtb ")) and not find(low, "lfm") and not find(low, "lf%d+m") then
		return false
	end
	if find(low, "lfm") or find(low, "lf%d+m") or find(low, "lf ") or find(low, "need ") or find(low, "last ") or find(low, "fresh ") or find(low, "%d+/%d+") then
		return true
	end
	return false
end

local function BuildShortSummary(clean, low)
	local roles = {}
	if find(low, "tank") or find(low, "mt ") or find(low, "ot ") then roles[#roles + 1] = "|cff44aaffTank|r" end
	if find(low, "heal") or find(low, "hpala") or find(low, "rdruid") or find(low, "rsham") or find(low, "disc") or find(low, "priest") then roles[#roles + 1] = "|cff33ff66Heal|r" end
	if find(low, "rdps") or find(low, "ranged") then roles[#roles + 1] = "|cffffcc33RDPS|r"
	elseif find(low, "mdps") or find(low, "melee") then roles[#roles + 1] = "|cffff8833MDPS|r"
	elseif find(low, "dps") then roles[#roles + 1] = "|cffff6655DPS|r" end

	local tags = {}
	if find(low, "fresh") then tags[#tags + 1] = "Fresh" end
	if find(low, "res") or find(low, "reserved") then tags[#tags + 1] = "|cffff8844Res|r" end
	local bosses = match(low, "(%d+)%s*boss")
	if bosses then tags[#tags + 1] = bosses .. " Boss" end

	local prefix = ""
	if #roles > 0 then
		prefix = "Need: " .. table.concat(roles, ", ")
	end
	if #tags > 0 then
		prefix = (prefix ~= "" and (prefix .. " |cff667788•|r ") or "") .. table.concat(tags, ", ")
	end
	if prefix ~= "" then
		return prefix
	end

	-- Fallback: clean single-line truncated message
	local oneLine = gsub(clean, "%s+", " ")
	if #oneLine > 44 then
		return string.sub(oneLine, 1, 41) .. "..."
	end
	return oneLine
end

local function MentionsPlayerClass(low)
	local _, classFile = UnitClass("player")
	local aliases = CLASS_ALIASES[classFile]
	if not aliases then return false end
	for _, word in ipairs(aliases) do
		if find(low, "%f[%a]" .. word .. "%f[%A]") then
			return true
		end
	end
	return false
end

function RR:IngestMessage(sender, rawMsg, channelLabel)
	if self.paused or not sender or not rawMsg then return end
	local clean = StripLinks(rawMsg)
	local low = lower(clean)

	if not IsLFMMessage(low) then return end
	local cat, raidLabel = DetectRaidCategory(low)
	if not cat then return end

	-- Strip realm suffix if present
	local leader = match(sender, "^([^%-]+)") or sender
	local leaderKey = lower(leader)

	local now = GetTime()
	local gsReq = ExtractGS(low)
	local slots = ExtractSlots(low)
	local classMatch = MentionsPlayerClass(low)
	local shortMsg = BuildShortSummary(clean, low)

	-- Deduplicate identical spam macros posted by multiple people
	local msgKey = string.sub(gsub(low, "%s+", " "), 1, 60)
	for i = 1, #self.entries do
		local e = self.entries[i]
		if e.msgKey == msgKey and e.leaderKey ~= leaderKey then
			e.time = now
			tsort(self.entries, function(a, b) return a.time > b.time end)
			self:UpdateGrid()
			return
		end
	end

	local existing = self.byLeader[leaderKey]
	if existing then
		existing.cat = cat
		existing.raid = raidLabel
		existing.gs = gsReq
		existing.slots = slots
		existing.msg = clean
		existing.shortMsg = shortMsg
		existing.msgKey = msgKey
		existing.time = now
		existing.classMatch = classMatch
		existing.channel = channelLabel or ""
	else
		local entry = {
			leader = leader,
			leaderKey = leaderKey,
			cat = cat,
			raid = raidLabel,
			gs = gsReq,
			slots = slots,
			msg = clean,
			shortMsg = shortMsg,
			msgKey = msgKey,
			time = now,
			classMatch = classMatch,
			channel = channelLabel or "",
		}
		self.byLeader[leaderKey] = entry
		tinsert(self.entries, 1, entry)
	end

	-- Sort newest first
	tsort(self.entries, function(a, b) return a.time > b.time end)

	-- Cap list size
	while #self.entries > MAX_ENTRIES do
		local dropped = tremove(self.entries)
		if dropped then
			self.byLeader[dropped.leaderKey] = nil
		end
	end

	self:UpdateGrid()
end

function RR:PruneExpired()
	local now = GetTime()
	local changed = false
	for i = #self.entries, 1, -1 do
		local e = self.entries[i]
		if (now - e.time) > ENTRY_EXPIRE_SEC then
			self.byLeader[e.leaderKey] = nil
			tremove(self.entries, i)
			changed = true
		end
	end
	return changed
end

function RR:GetFilteredEntries()
	local out = {}
	local fKey = self.activeFilter
	local q = lower(self.searchText or "")
	for i = 1, #self.entries do
		local e = self.entries[i]
		local okCat = (fKey == "ALL") or (e.cat == fKey)
		if okCat then
			if q == "" or find(lower(e.msg), q, 1, true) or find(lower(e.raid), q, 1, true) or find(e.leaderKey, q, 1, true) then
				out[#out + 1] = e
			end
		end
	end
	return out
end

-- Whisper Action ----------------------------------------------------

function RR:WhisperLeader(entry)
	if not entry or not entry.leader then return end
	local text = (self.whisperBox and self.whisperBox:GetText()) or self:BuildDefaultWhisper()
	text = gsub(text, "^%s+", "")
	text = gsub(text, "%s+$", "")
	if text == "" then
		text = self:BuildDefaultWhisper()
	end
	SendChatMessage(text, "WHISPER", nil, entry.leader)
	self.whispered[entry.leaderKey] = GetTime()
	PrintMsg(format("Whispered |cff00ff88%s|r: %s", entry.leader, text))
	self:UpdateGrid()
end

-- Grid UI Construction ----------------------------------------------

local function CreateMiniButton(parent, width, height, text)
	local btn = CreateFrame("Button", nil, parent)
	btn:SetSize(width, height)
	ApplyBox(btn, 0.95)
	btn:SetBackdropColor(0.12, 0.14, 0.18, 0.95)

	local fs = btn:CreateFontString(nil, "OVERLAY")
	fs:SetFont(FONT, 10, "OUTLINE")
	fs:SetPoint("CENTER", btn, "CENTER", 0, 0)
	fs:SetText(text or "")
	fs:SetTextColor(0.92, 0.95, 1.0)
	btn.label = fs

	btn:SetScript("OnEnter", function(self)
		self:SetBackdropBorderColor(0.0, 0.90, 1.0, 1)
		self:SetBackdropColor(0.18, 0.22, 0.28, 1)
	end)
	btn:SetScript("OnLeave", function(self)
		if self.activeHighlight then
			self:SetBackdropBorderColor(0.0, 0.90, 1.0, 1)
			self:SetBackdropColor(0.08, 0.28, 0.34, 1)
		else
			self:SetBackdropBorderColor(0.22, 0.26, 0.32, 1)
			self:SetBackdropColor(0.12, 0.14, 0.18, 0.95)
		end
	end)
	return btn
end

function RR:CreateUI()
	if self.frame then return end

	local W, H = 770, 445
	local f = CreateFrame("Frame", "RaidRadarFrame", UIParent)
	f:SetSize(W, H)
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 30)
	f:SetFrameStrata("DIALOG")
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetClampedToScreen(true)
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint()
		RaidRadarDB = RaidRadarDB or {}
		RaidRadarDB.pos = { point, relPoint, x, y }
	end)
	ApplyBox(f, 0.95)
	f:SetBackdropBorderColor(0.0, 0.78, 0.95, 0.85)
	f:Hide()
	tinsert(UISpecialFrames, "RaidRadarFrame")
	self.frame = f

	-- Header Bar
	local header = CreateFrame("Frame", nil, f)
	header:SetHeight(28)
	header:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
	header:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
	ApplyBox(header, 1)
	header:SetBackdropColor(0.08, 0.10, 0.14, 1)
	header:SetBackdropBorderColor(0.15, 0.20, 0.26, 1)

	local title = header:CreateFontString(nil, "OVERLAY")
	title:SetFont(FONT, 13, "OUTLINE")
	title:SetPoint("LEFT", header, "LEFT", 10, 0)
	title:SetText("|cff00e5ffRaidRadar|r |cff8899aa— Live /global LFM Finder|r")

	local countText = header:CreateFontString(nil, "OVERLAY")
	countText:SetFont(FONT, 10, "OUTLINE")
	countText:SetPoint("LEFT", title, "RIGHT", 12, 0)
	countText:SetTextColor(0.65, 0.85, 0.70)
	self.countText = countText

	local closeBtn = CreateMiniButton(header, 22, 20, "X")
	closeBtn:SetPoint("RIGHT", header, "RIGHT", -5, 0)
	closeBtn.label:SetTextColor(1, 0.4, 0.4)
	closeBtn:SetScript("OnClick", function() f:Hide() end)

	local clearBtn = CreateMiniButton(header, 48, 20, "Clear")
	clearBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)
	clearBtn:SetScript("OnClick", function()
		RR.entries = {}
		RR.byLeader = {}
		RR.scrollOffset = 0
		RR:UpdateGrid()
	end)

	local pauseBtn = CreateMiniButton(header, 52, 20, "Pause")
	pauseBtn:SetPoint("RIGHT", clearBtn, "LEFT", -4, 0)
	pauseBtn:SetScript("OnClick", function(btn)
		RR.paused = not RR.paused
		btn.label:SetText(RR.paused and "Resume" or "Pause")
		btn.activeHighlight = RR.paused
		if RR.paused then
			btn:SetBackdropColor(0.35, 0.18, 0.08, 1)
			btn.label:SetTextColor(1, 0.75, 0.2)
		else
			btn:SetBackdropColor(0.12, 0.14, 0.18, 0.95)
			btn.label:SetTextColor(0.92, 0.95, 1.0)
		end
	end)
	self.pauseBtn = pauseBtn

	-- Filter Pills Row
	self.filterButtons = {}
	local fx = 10
	local fy = -35
	for _, fDef in ipairs(FILTERS) do
		local bw = max(44, (#fDef.label * 7) + 14)
		local b = CreateMiniButton(f, bw, 20, fDef.label)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", fx, fy)
		b.filterKey = fDef.key
		b:SetScript("OnClick", function()
			RR.activeFilter = fDef.key
			RR.scrollOffset = 0
			RR:UpdateFilterStyles()
			RR:UpdateGrid()
		end)
		self.filterButtons[#self.filterButtons + 1] = b
		fx = fx + bw + 4
	end

	-- Search Box on the right of filter bar
	local searchBox = CreateFrame("EditBox", nil, f)
	searchBox:SetSize(165, 20)
	searchBox:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, fy)
	searchBox:SetFont(FONT, 10, "")
	searchBox:SetAutoFocus(false)
	searchBox:SetTextInsets(6, 6, 0, 0)
	ApplyBox(searchBox, 1)
	searchBox:SetBackdropColor(0.04, 0.05, 0.07, 1)
	searchBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	searchBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	searchBox:SetScript("OnTextChanged", function(self)
		RR.searchText = self:GetText() or ""
		RR.scrollOffset = 0
		RR:UpdateGrid()
	end)
	local searchPH = searchBox:CreateFontString(nil, "OVERLAY")
	searchPH:SetFont(FONT, 10, "")
	searchPH:SetPoint("LEFT", searchBox, "LEFT", 6, 0)
	searchPH:SetText("Filter text...")
	searchPH:SetTextColor(0.45, 0.48, 0.55)
	searchBox:HookScript("OnTextChanged", function(self)
		if (self:GetText() or "") == "" then searchPH:Show() else searchPH:Hide() end
	end)
	self.searchBox = searchBox

	-- Column Header Bar
	local colBar = CreateFrame("Frame", nil, f)
	colBar:SetSize(W - 20, 20)
	colBar:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -61)
	ApplyBox(colBar, 1)
	colBar:SetBackdropColor(0.10, 0.12, 0.17, 1)

	local COLS = {
		{ x = 6,   w = 78,  label = "Raid" },
		{ x = 86,  w = 54,  label = "GS Req" },
		{ x = 142, w = 54,  label = "Slots" },
		{ x = 198, w = 96,  label = "Leader" },
		{ x = 296, w = 315, label = "Roles / Info (Hover for full msg)" },
		{ x = 613, w = 36,  label = "Age" },
		{ x = 654, w = 88,  label = "Action" },
	}
	for _, c in ipairs(COLS) do
		local hfs = colBar:CreateFontString(nil, "OVERLAY")
		hfs:SetFont(FONT, 10, "OUTLINE")
		hfs:SetPoint("LEFT", colBar, "LEFT", c.x, 0)
		hfs:SetTextColor(0.65, 0.85, 1.0)
		hfs:SetText(c.label)
	end

	-- Grid Container (MouseWheel scrollable)
	local gridBox = CreateFrame("Frame", nil, f)
	gridBox:SetSize(W - 20, VISIBLE_ROWS * ROW_HEIGHT + 4)
	gridBox:SetPoint("TOPLEFT", colBar, "BOTTOMLEFT", 0, -2)
	ApplyBox(gridBox, 0.9)
	gridBox:SetBackdropColor(0.04, 0.05, 0.07, 0.92)
	gridBox:EnableMouseWheel(true)
	gridBox:SetScript("OnMouseWheel", function(_, delta)
		local filtered = RR:GetFilteredEntries()
		local maxOff = max(0, #filtered - VISIBLE_ROWS)
		RR.scrollOffset = max(0, min(maxOff, RR.scrollOffset - delta))
		RR:UpdateGrid()
	end)
	self.gridBox = gridBox

	local emptyText = gridBox:CreateFontString(nil, "OVERLAY")
	emptyText:SetFont(FONT, 12, "OUTLINE")
	emptyText:SetPoint("CENTER", gridBox, "CENTER", 0, 0)
	emptyText:SetTextColor(0.50, 0.55, 0.62)
	emptyText:SetText("Listening to /global & chat for LFM groups... (type /rr test to preview)")
	self.emptyText = emptyText

	-- Grid Rows
	self.rows = {}
	for i = 1, VISIBLE_ROWS do
		local row = CreateFrame("Frame", nil, gridBox)
		row:SetSize(W - 24, ROW_HEIGHT)
		row:SetPoint("TOPLEFT", gridBox, "TOPLEFT", 2, -2 - (i - 1) * ROW_HEIGHT)
		row:EnableMouse(true)

		local bg = row:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints(row)
		bg:SetTexture(WHITE_TEX)
		row.bg = bg
		row.even = (i % 2 == 0)

		local raidFS = row:CreateFontString(nil, "OVERLAY")
		raidFS:SetFont(FONT, 10, "OUTLINE")
		raidFS:SetPoint("LEFT", row, "LEFT", 6, 0)
		raidFS:SetWidth(78)
		raidFS:SetJustifyH("LEFT")
		row.raidFS = raidFS

		local gsFS = row:CreateFontString(nil, "OVERLAY")
		gsFS:SetFont(FONT, 10, "OUTLINE")
		gsFS:SetPoint("LEFT", row, "LEFT", 86, 0)
		gsFS:SetWidth(54)
		gsFS:SetJustifyH("LEFT")
		row.gsFS = gsFS

		local slotFS = row:CreateFontString(nil, "OVERLAY")
		slotFS:SetFont(FONT, 10, "OUTLINE")
		slotFS:SetPoint("LEFT", row, "LEFT", 142, 0)
		slotFS:SetWidth(54)
		slotFS:SetJustifyH("LEFT")
		row.slotFS = slotFS

		local leaderFS = row:CreateFontString(nil, "OVERLAY")
		leaderFS:SetFont(FONT, 10, "OUTLINE")
		leaderFS:SetPoint("LEFT", row, "LEFT", 198, 0)
		leaderFS:SetWidth(94)
		leaderFS:SetJustifyH("LEFT")
		row.leaderFS = leaderFS

		local msgFS = row:CreateFontString(nil, "OVERLAY")
		msgFS:SetFont(FONT, 10, "")
		msgFS:SetPoint("LEFT", row, "LEFT", 296, 0)
		msgFS:SetWidth(312)
		msgFS:SetHeight(16)
		msgFS:SetJustifyH("LEFT")
		if msgFS.SetWordWrap then msgFS:SetWordWrap(false) end
		if msgFS.SetNonSpaceWrap then msgFS:SetNonSpaceWrap(false) end
		row.msgFS = msgFS

		local ageFS = row:CreateFontString(nil, "OVERLAY")
		ageFS:SetFont(FONT, 9, "OUTLINE")
		ageFS:SetPoint("LEFT", row, "LEFT", 613, 0)
		ageFS:SetWidth(36)
		ageFS:SetJustifyH("LEFT")
		ageFS:SetTextColor(0.60, 0.65, 0.72)
		row.ageFS = ageFS

		local wBtn = CreateMiniButton(row, 84, 19, "Whisper")
		wBtn:SetPoint("RIGHT", row, "RIGHT", -4, 0)
		wBtn:SetScript("OnClick", function()
			if row.entry then
				RR:WhisperLeader(row.entry)
			end
		end)
		row.wBtn = wBtn

		row:SetScript("OnMouseUp", function(self, mouseBtn)
			if self.entry and mouseBtn == "LeftButton" then
				RR:ShowDetailWindow(self.entry)
			end
		end)
		row:SetScript("OnEnter", function(self)
			self.bg:SetVertexColor(0.14, 0.22, 0.30, 0.9)
			if self.entry then
				GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
				GameTooltip:SetText(self.entry.raid .. "  —  " .. self.entry.leader, 0, 0.9, 1)
				GameTooltip:AddLine(self.entry.msg, 1, 1, 1, true)
				GameTooltip:AddLine(" ")
				GameTooltip:AddLine("GS Req: " .. self.entry.gs .. "   |   Slots: " .. self.entry.slots, 1, 0.85, 0.25)
				GameTooltip:AddLine("Click row for full details  •  Click [Whisper] for 1-click invite", 0.4, 1, 0.5)
				GameTooltip:Show()
			end
		end)
		row:SetScript("OnLeave", function(self)
			if self.entry and self.entry.classMatch then
				self.bg:SetVertexColor(0.08, 0.20, 0.12, 0.75)
			elseif self.even then
				self.bg:SetVertexColor(0.08, 0.09, 0.12, 0.85)
			else
				self.bg:SetVertexColor(0.05, 0.06, 0.08, 0.85)
			end
			GameTooltip:Hide()
		end)

		row:Hide()
		self.rows[i] = row
	end

	-- Bottom Auto-Whisper Profile Panel
	local footer = CreateFrame("Frame", nil, f)
	footer:SetSize(W - 20, 82)
	footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 10, 10)
	ApplyBox(footer, 0.95)
	footer:SetBackdropColor(0.07, 0.08, 0.11, 0.98)

	local profLabel = footer:CreateFontString(nil, "OVERLAY")
	profLabel:SetFont(FONT, 10, "OUTLINE")
	profLabel:SetPoint("TOPLEFT", footer, "TOPLEFT", 8, -8)
	profLabel:SetText("|cff00e5ffAuto-Whisper Message|r |cff8899aa(auto-detects your Spec, Talents & GearScore — editable):|r")

	-- Role quick toggles
	local roles = { "Auto", "DPS", "Tank", "Heal" }
	self.roleButtons = {}
	local rx = -8
	for idx = #roles, 1, -1 do
		local rName = roles[idx]
		local rb = CreateMiniButton(footer, 42, 18, rName)
		rb:SetPoint("TOPRIGHT", footer, "TOPRIGHT", rx, -6)
		rb.roleVal = (rName == "Auto") and nil or rName
		rb:SetScript("OnClick", function()
			RR.roleOverride = rb.roleVal
			RR.customWhisperEdited = false
			RR:UpdateRoleStyles()
			RR:RefreshWhisperBox()
		end)
		self.roleButtons[#self.roleButtons + 1] = rb
		rx = rx - 46
	end

	-- Editable Whisper Preview Box
	local wBox = CreateFrame("EditBox", nil, footer)
	wBox:SetSize(W - 140, 24)
	wBox:SetPoint("TOPLEFT", footer, "TOPLEFT", 8, -28)
	wBox:SetFont(FONT, 11, "")
	wBox:SetAutoFocus(false)
	wBox:SetTextInsets(8, 8, 0, 0)
	ApplyBox(wBox, 1)
	wBox:SetBackdropColor(0.03, 0.04, 0.06, 1)
	wBox:SetBackdropBorderColor(0.18, 0.35, 0.45, 1)
	wBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	wBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	wBox:SetScript("OnTextChanged", function(self, isUser)
		if isUser then
			RR.customWhisperEdited = true
		end
	end)
	self.whisperBox = wBox

	local refreshBtn = CreateMiniButton(footer, 106, 24, "Auto-Detect")
	refreshBtn:SetPoint("LEFT", wBox, "RIGHT", 6, 0)
	refreshBtn:SetScript("OnClick", function()
		RR.customWhisperEdited = false
		RR:RefreshWhisperBox()
		PrintMsg("Profile refreshed: " .. RR:GetPlayerSpecString())
	end)

	local tipLine = footer:CreateFontString(nil, "OVERLAY")
	tipLine:SetFont(FONT, 9, "")
	tipLine:SetPoint("BOTTOMLEFT", footer, "BOTTOMLEFT", 8, 8)
	tipLine:SetTextColor(0.55, 0.62, 0.70)
	tipLine:SetText("Green rows = mentions your class  •  Mouse wheel to scroll  •  /rr to toggle  •  /rr test to preview")

	-- Movable Minimap / Toggle Pill
	local mini = CreateFrame("Button", "RaidRadarToggleBtn", UIParent)
	mini:SetSize(82, 22)
	mini:SetPoint("TOP", UIParent, "TOP", -140, -10)
	mini:SetFrameStrata("MEDIUM")
	mini:SetMovable(true)
	mini:EnableMouse(true)
	mini:RegisterForDrag("LeftButton")
	mini:SetClampedToScreen(true)
	ApplyBox(mini, 0.9)
	mini:SetBackdropBorderColor(0.0, 0.80, 0.95, 0.9)
	mini:SetScript("OnDragStart", mini.StartMoving)
	mini:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local p, _, rp, x, y = self:GetPoint()
		RaidRadarDB = RaidRadarDB or {}
		RaidRadarDB.btnPos = { p, rp, x, y }
	end)
	mini:SetScript("OnClick", function()
		RR:Toggle()
	end)
	local miniFS = mini:CreateFontString(nil, "OVERLAY")
	miniFS:SetFont(FONT, 10, "OUTLINE")
	miniFS:SetPoint("CENTER", mini, "CENTER", 0, 0)
	miniFS:SetText("|cff00e5ffRaidRadar|r")
	mini.label = miniFS
	self.toggleBtn = mini

	self:UpdateFilterStyles()
	self:UpdateRoleStyles()
	self:RefreshWhisperBox()
end

function RR:UpdateFilterStyles()
	if not self.filterButtons then return end
	for _, b in ipairs(self.filterButtons) do
		local active = (b.filterKey == self.activeFilter)
		b.activeHighlight = active
		if active then
			b:SetBackdropBorderColor(0.0, 0.90, 1.0, 1)
			b:SetBackdropColor(0.08, 0.28, 0.34, 1)
		else
			b:SetBackdropBorderColor(0.22, 0.26, 0.32, 1)
			b:SetBackdropColor(0.12, 0.14, 0.18, 0.95)
		end
	end
end

function RR:UpdateRoleStyles()
	if not self.roleButtons then return end
	for _, b in ipairs(self.roleButtons) do
		local active = (b.roleVal == self.roleOverride)
		b.activeHighlight = active
		if active then
			b:SetBackdropBorderColor(0.0, 0.90, 1.0, 1)
			b:SetBackdropColor(0.08, 0.28, 0.34, 1)
		else
			b:SetBackdropBorderColor(0.22, 0.26, 0.32, 1)
			b:SetBackdropColor(0.12, 0.14, 0.18, 0.95)
		end
	end
end

function RR:UpdateGrid()
	if self.toggleBtn then
		local n = #self.entries
		self.toggleBtn.label:SetText(n > 0 and format("|cff00e5ffRR|r |cff33ff66(%d)|r", n) or "|cff00e5ffRaidRadar|r")
	end

	if not self.frame or not self.frame:IsShown() then return end

	local filtered = self:GetFilteredEntries()
	local total = #filtered
	if self.countText then
		self.countText:SetText(format("(%d groups)", total))
	end

	local maxOff = max(0, total - VISIBLE_ROWS)
	if self.scrollOffset > maxOff then self.scrollOffset = maxOff end

	if total == 0 then
		self.emptyText:Show()
	else
		self.emptyText:Hide()
	end

	local now = GetTime()
	for i = 1, VISIBLE_ROWS do
		local row = self.rows[i]
		local entry = filtered[i + self.scrollOffset]
		row.entry = entry
		if entry then
			local col = FILTER_COLORS[entry.cat] or { 0.9, 0.9, 0.9 }
			row.raidFS:SetText(entry.raid)
			row.raidFS:SetTextColor(col[1], col[2], col[3])

			row.gsFS:SetText(entry.gs)
			if entry.gs == "Any" then
				row.gsFS:SetTextColor(0.55, 0.60, 0.65)
			else
				row.gsFS:SetTextColor(1.0, 0.85, 0.25)
			end

			row.slotFS:SetText(entry.slots)
			row.slotFS:SetTextColor(0.85, 0.92, 1.0)

			row.leaderFS:SetText(entry.leader)
			row.leaderFS:SetTextColor(0.95, 0.95, 0.98)

			row.msgFS:SetText(entry.shortMsg or entry.msg)
			row.msgFS:SetTextColor(0.85, 0.88, 0.92)

			row.ageFS:SetText(FormatAge(now - entry.time))

			if entry.classMatch then
				row.bg:SetVertexColor(0.08, 0.20, 0.12, 0.75)
			elseif row.even then
				row.bg:SetVertexColor(0.08, 0.09, 0.12, 0.85)
			else
				row.bg:SetVertexColor(0.05, 0.06, 0.08, 0.85)
			end

			local sentAt = self.whispered[entry.leaderKey]
			if sentAt and (now - sentAt) < 180 then
				row.wBtn.label:SetText("Sent")
				row.wBtn.label:SetTextColor(0.30, 1.0, 0.45)
				row.wBtn:SetBackdropBorderColor(0.25, 0.85, 0.35, 1)
			else
				row.wBtn.label:SetText("Whisper")
				row.wBtn.label:SetTextColor(0.92, 0.95, 1.0)
				row.wBtn:SetBackdropBorderColor(0.22, 0.26, 0.32, 1)
			end

			row:Show()
		else
			row:Hide()
		end
	end
end

function RR:CreateDetailWindow()
	if self.detailFrame then return end

	local df = CreateFrame("Frame", "RaidRadarDetailFrame", UIParent)
	df:SetSize(440, 230)
	df:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	df:SetFrameStrata("FULLSCREEN_DIALOG")
	df:SetMovable(true)
	df:EnableMouse(true)
	df:RegisterForDrag("LeftButton")
	df:SetClampedToScreen(true)
	df:SetScript("OnDragStart", df.StartMoving)
	df:SetScript("OnDragStop", df.StopMovingOrSizing)
	ApplyBox(df, 0.98)
	df:SetBackdropBorderColor(0.0, 0.85, 1.0, 1)
	df:Hide()
	tinsert(UISpecialFrames, "RaidRadarDetailFrame")

	local hdr = CreateFrame("Frame", nil, df)
	hdr:SetHeight(26)
	hdr:SetPoint("TOPLEFT", df, "TOPLEFT", 1, -1)
	hdr:SetPoint("TOPRIGHT", df, "TOPRIGHT", -1, -1)
	ApplyBox(hdr, 1)
	hdr:SetBackdropColor(0.08, 0.11, 0.16, 1)

	local title = hdr:CreateFontString(nil, "OVERLAY")
	title:SetFont(FONT, 12, "OUTLINE")
	title:SetPoint("LEFT", hdr, "LEFT", 10, 0)
	df.title = title

	local closeBtn = CreateMiniButton(hdr, 20, 18, "X")
	closeBtn:SetPoint("RIGHT", hdr, "RIGHT", -4, 0)
	closeBtn.label:SetTextColor(1, 0.4, 0.4)
	closeBtn:SetScript("OnClick", function() df:Hide() end)

	local meta = df:CreateFontString(nil, "OVERLAY")
	meta:SetFont(FONT, 10, "OUTLINE")
	meta:SetPoint("TOPLEFT", df, "TOPLEFT", 12, -34)
	meta:SetPoint("TOPRIGHT", df, "TOPRIGHT", -12, -34)
	meta:SetJustifyH("LEFT")
	df.meta = meta

	local rolesFS = df:CreateFontString(nil, "OVERLAY")
	rolesFS:SetFont(FONT, 10, "OUTLINE")
	rolesFS:SetPoint("TOPLEFT", df, "TOPLEFT", 12, -52)
	rolesFS:SetPoint("TOPRIGHT", df, "TOPRIGHT", -12, -52)
	rolesFS:SetJustifyH("LEFT")
	df.rolesFS = rolesFS

	local msgBox = CreateFrame("Frame", nil, df)
	msgBox:SetPoint("TOPLEFT", df, "TOPLEFT", 12, -72)
	msgBox:SetPoint("BOTTOMRIGHT", df, "BOTTOMRIGHT", -12, 42)
	ApplyBox(msgBox, 1)
	msgBox:SetBackdropColor(0.03, 0.04, 0.06, 1)
	msgBox:SetBackdropBorderColor(0.16, 0.22, 0.28, 1)

	local fullMsg = msgBox:CreateFontString(nil, "OVERLAY")
	fullMsg:SetFont(FONT, 11, "")
	fullMsg:SetPoint("TOPLEFT", msgBox, "TOPLEFT", 8, -8)
	fullMsg:SetPoint("BOTTOMRIGHT", msgBox, "BOTTOMRIGHT", -8, 8)
	fullMsg:SetJustifyH("LEFT")
	fullMsg:SetJustifyV("TOP")
	fullMsg:SetTextColor(0.95, 0.96, 0.98)
	df.fullMsg = fullMsg

	local btnWhisper = CreateMiniButton(df, 134, 24, "1-Click Whisper")
	btnWhisper:SetPoint("BOTTOMLEFT", df, "BOTTOMLEFT", 12, 10)
	btnWhisper.label:SetTextColor(0.30, 1.0, 0.50)
	btnWhisper:SetBackdropBorderColor(0.20, 0.75, 0.35, 1)
	btnWhisper:SetScript("OnClick", function()
		if df.entry then
			RR:WhisperLeader(df.entry)
			df:Hide()
		end
	end)

	local btnChat = CreateMiniButton(df, 108, 24, "Custom /w")
	btnChat:SetPoint("LEFT", btnWhisper, "RIGHT", 6, 0)
	btnChat:SetScript("OnClick", function()
		if df.entry and ChatFrame_OpenChat then
			ChatFrame_OpenChat("/w " .. df.entry.leader .. " ")
		end
	end)

	local btnWho = CreateMiniButton(df, 78, 24, "/who")
	btnWho:SetPoint("LEFT", btnChat, "RIGHT", 6, 0)
	btnWho:SetScript("OnClick", function()
		if df.entry and SendWho then
			SendWho('n-"' .. df.entry.leader .. '"')
		end
	end)

	local btnRemove = CreateMiniButton(df, 78, 24, "Remove")
	btnRemove:SetPoint("BOTTOMRIGHT", df, "BOTTOMRIGHT", -12, 10)
	btnRemove.label:SetTextColor(1, 0.45, 0.45)
	btnRemove:SetScript("OnClick", function()
		if df.entry then
			local key = df.entry.leaderKey
			RR.byLeader[key] = nil
			for i = #RR.entries, 1, -1 do
				if RR.entries[i].leaderKey == key then
					tremove(RR.entries, i)
					break
				end
			end
			df:Hide()
			RR:UpdateGrid()
		end
	end)

	self.detailFrame = df
end

function RR:ShowDetailWindow(entry)
	if not entry then return end
	if not self.detailFrame then self:CreateDetailWindow() end
	local df = self.detailFrame
	df.entry = entry

	local col = FILTER_COLORS[entry.cat] or { 0.9, 0.9, 0.9 }
	local hex = format("%02x%02x%02x", floor(col[1] * 255), floor(col[2] * 255), floor(col[3] * 255))
	df.title:SetText(format("|cff%s%s|r  |cff8899aa—|r  |cffffffff%s|r", hex, entry.raid, entry.leader))

	local ageStr = FormatAge(GetTime() - entry.time)
	local chan = (entry.channel and entry.channel ~= "") and entry.channel or "Chat"
	df.meta:SetText(format("|cffffd040GS Req:|r %s   |cff556677•|r   |cff88ddffSlots:|r %s   |cff556677•|r   |cffaaaaaa%s (%s ago)|r", entry.gs, entry.slots, chan, ageStr))
	df.rolesFS:SetText(entry.shortMsg or "")
	df.fullMsg:SetText(entry.msg or "")

	df:ClearAllPoints()
	if self.frame and self.frame:IsShown() then
		df:SetPoint("CENTER", self.frame, "CENTER", 0, 15)
	else
		df:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	end
	df:Show()
end

function RR:Toggle()
	if not self.frame then self:CreateUI() end
	if self.frame:IsShown() then
		self.frame:Hide()
		if self.detailFrame then self.detailFrame:Hide() end
	else
		self:RefreshWhisperBox()
		self.frame:Show()
		self:UpdateGrid()
	end
end

function RR:PopulateTestEntries()
	self:IngestMessage("Arthaslead", "LFM ICC 25HC 6.1k+ gs need 1 DK dps and 1 hpala 23/25", "Global")
	self:IngestMessage("Valyria", "LFM VoA 25 fresh need all class run 18/25 5.2k+", "Global")
	self:IngestMessage("Kaelthas", "LF2M FoS PoS farm need Tank + DPS fast run", "Global")
	self:IngestMessage("Tirion", "LFM ToGC 10 5.5k+ gs 50/50 run 8/10 need 1 healer 1 dps", "Global")
	self:IngestMessage("Brann", "LFM Weekly Flame Leviathan Must Die! 19/25 last spots", "Global")
	self:IngestMessage("Halionx", "LFM RS 25N 5.8k+ gs need rdps and sham 21/25", "Global")
	if not self.frame or not self.frame:IsShown() then
		self:Toggle()
	end
	PrintMsg("Loaded 6 test Warmane LFM entries.")
end

-- Event Driver ------------------------------------------------------

local driver = CreateFrame("Frame")
driver:RegisterEvent("PLAYER_LOGIN")
driver:RegisterEvent("PLAYER_ENTERING_WORLD")
driver:RegisterEvent("PLAYER_TALENT_UPDATE")
driver:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
driver:RegisterEvent("CHAT_MSG_CHANNEL")
driver:RegisterEvent("CHAT_MSG_YELL")
driver:RegisterEvent("CHAT_MSG_SAY")

driver:SetScript("OnEvent", function(_, event, arg1, arg2, _, _, _, _, _, _, arg9)
	if event == "PLAYER_LOGIN" then
		RaidRadarDB = RaidRadarDB or {}
		RR:CreateUI()
		if RaidRadarDB.pos and RR.frame then
			RR.frame:ClearAllPoints()
			RR.frame:SetPoint(RaidRadarDB.pos[1], UIParent, RaidRadarDB.pos[2], RaidRadarDB.pos[3], RaidRadarDB.pos[4])
		end
		if RaidRadarDB.btnPos and RR.toggleBtn then
			RR.toggleBtn:ClearAllPoints()
			RR.toggleBtn:SetPoint(RaidRadarDB.btnPos[1], UIParent, RaidRadarDB.btnPos[2], RaidRadarDB.btnPos[3], RaidRadarDB.btnPos[4])
		end
		PrintMsg("Loaded! Type |cffffff00/rr|r (or click the RaidRadar pill) to open, |cffffff00/rr test|r to preview.")
	elseif event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_TALENT_UPDATE" or event == "ACTIVE_TALENT_GROUP_CHANGED" then
		RR:RefreshWhisperBox()
	elseif event == "CHAT_MSG_CHANNEL" or event == "CHAT_MSG_YELL" or event == "CHAT_MSG_SAY" then
		RR:IngestMessage(arg2, arg1, arg9 or event)
	end
end)

local ageAccum = 0
driver:SetScript("OnUpdate", function(_, elapsed)
	ageAccum = ageAccum + elapsed
	if ageAccum < 1.0 then return end
	ageAccum = 0
	RR:PruneExpired()
	if RR.frame and RR.frame:IsShown() then
		RR:UpdateGrid()
	end
end)

-- Slash Commands ----------------------------------------------------

SLASH_RAIDRADAR1 = "/raidradar"
SLASH_RAIDRADAR2 = "/rr"
SlashCmdList["RAIDRADAR"] = function(msg)
	local arg = lower(gsub(gsub(tostring(msg or ""), "^%s+", ""), "%s+$", ""))
	if arg == "test" then
		RR:PopulateTestEntries()
	elseif arg == "clear" then
		RR.entries = {}
		RR.byLeader = {}
		RR.scrollOffset = 0
		RR:UpdateGrid()
		PrintMsg("Cleared all entries.")
	elseif arg == "hidebtn" then
		if RR.toggleBtn then
			if RR.toggleBtn:IsShown() then RR.toggleBtn:Hide() else RR.toggleBtn:Show() end
		end
	else
		RR:Toggle()
	end
end
