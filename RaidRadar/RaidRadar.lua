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
local WHISPER_REMEMBER_SEC = 900 -- 15 minutes
local MAX_ENTRIES = 80
local VISIBLE_ROWS = 11
local ROW_HEIGHT = 24

local function PickHUDFont()
	if _G.ElvUI then
		local E = _G.ElvUI[1]
		if E and E.media and E.media.normFont then return E.media.normFont end
	end
	local probe = UIParent:CreateFontString(nil, "OVERLAY")
	if probe:SetFont("Interface\\AddOns\\ElvUI\\Media\\Fonts\\PTSansNarrow.ttf", 11, "") then
		probe:Hide()
		return "Interface\\AddOns\\ElvUI\\Media\\Fonts\\PTSansNarrow.ttf"
	end
	probe:Hide()
	return "Fonts\\ARIALN.TTF"
end

local FONT = PickHUDFont()
local WHITE_TEX = "Interface\\Buttons\\WHITE8X8"

local function SetHUDFont(fs, size)
	fs:SetFont(FONT, size, "")
	fs:SetShadowOffset(1, -1)
	fs:SetShadowColor(0, 0, 0, 0.85)
end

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
	{ key = "ALL",    label = "All",     color = { 0.86, 0.88, 0.90 } },
	{ key = "ICC",    label = "ICC",     color = { 0.62, 0.78, 0.90 } },
	{ key = "RS",     label = "RS",      color = { 0.88, 0.56, 0.46 } },
	{ key = "TOC",    label = "ToC",     color = { 0.86, 0.76, 0.48 } },
	{ key = "VOA",    label = "VoA",     color = { 0.64, 0.80, 0.88 } },
	{ key = "WEEKLY", label = "Weekly",  color = { 0.56, 0.82, 0.62 } },
	{ key = "FOSPOS", label = "FoS/PoS", color = { 0.74, 0.62, 0.86 } },
	{ key = "DUN",    label = "RDF/Old", color = { 0.76, 0.72, 0.64 } },
	{ key = "PVP",    label = "PvP",     color = { 0.86, 0.48, 0.50 } },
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
RR.pendingGridRefresh = false
RR._updatingScrollBar = false

-- Helpers -----------------------------------------------------------

local function IsCursorOverFrame(frame)
	if not frame or not frame:IsVisible() then return false end
	local left, right, top, bottom = frame:GetLeft(), frame:GetRight(), frame:GetTop(), frame:GetBottom()
	if not left then return false end
	local scale = frame:GetEffectiveScale()
	if not scale or scale == 0 then return false end
	local cx, cy = GetCursorPosition()
	cx = cx / scale
	cy = cy / scale
	return cx >= left and cx <= right and cy >= bottom and cy <= top
end

local function PrintMsg(text)
	DEFAULT_CHAT_FRAME:AddMessage("|cff00e5ff[RaidRadar]|r " .. tostring(text))
end

local function GetClassRGB()
	local _, cf = UnitClass("player")
	if cf == "PRIEST" then
		if GetTalentTabInfo then
			local _, _, p1 = GetTalentTabInfo(1)
			local _, _, p2 = GetTalentTabInfo(2)
			local _, _, p3 = GetTalentTabInfo(3)
			if (p3 or 0) > (p1 or 0) and (p3 or 0) > (p2 or 0) then
				return 0.68, 0.42, 0.98
			end
		end
		return 0.96, 0.76, 0.26
	end
	local c = cf and RAID_CLASS_COLORS and RAID_CLASS_COLORS[cf]
	if c then return c.r, c.g, c.b end
	return 0.28, 0.74, 0.98
end

local function ApplyBox(frame, bgAlpha)
	frame:SetBackdrop({
		bgFile = WHITE_TEX,
		edgeFile = WHITE_TEX,
		tile = false,
		edgeSize = 1,
		insets = { left = 0, right = 0, top = 0, bottom = 0 },
	})
	frame:SetBackdropColor(0.047, 0.047, 0.059, bgAlpha or 0.96)
	frame:SetBackdropBorderColor(0.155, 0.160, 0.195, 1)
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

local function GetTalentRankByName(tab, targetName)
	if not GetNumTalents or not GetTalentInfo then return 0 end
	local count = GetNumTalents(tab) or 0
	for i = 1, count do
		local name, _, _, _, rank = GetTalentInfo(tab, i)
		if name == targetName then
			return tonumber(rank) or 0
		end
	end
	return 0
end

local function DetectPlayerRole(classFile, t1, t2, t3)
	if classFile == "MAGE" or classFile == "WARLOCK" or classFile == "ROGUE" or classFile == "HUNTER" then
		return "DPS"
	elseif classFile == "PRIEST" then
		return (t3 > t1 and t3 > t2) and "DPS" or "Heal"
	elseif classFile == "SHAMAN" then
		return (t3 > t1 and t3 > t2) and "Heal" or "DPS"
	elseif classFile == "PALADIN" then
		if t1 >= t2 and t1 >= t3 then return "Heal" end
		if t2 >= t1 and t2 >= t3 then return "Tank" end
		return "DPS"
	elseif classFile == "WARRIOR" then
		return (t3 >= t1 and t3 >= t2) and "Tank" or "DPS"
	elseif classFile == "DRUID" then
		if t3 >= t1 and t3 >= t2 then return "Heal" end
		if t1 >= t2 and t1 >= t3 then return "DPS" end
		return (GetTalentRankByName(2, "Protector of the Pack") > 0) and "Tank" or "DPS"
	elseif classFile == "DEATHKNIGHT" then
		local bladeBarrier = GetTalentRankByName(1, "Blade Barrier")
		local toughness = GetTalentRankByName(2, "Toughness")
		local anticipation = GetTalentRankByName(3, "Anticipation")
		if bladeBarrier >= 5 and (toughness >= 5 or anticipation >= 3) then
			return "Tank"
		end
		return "DPS"
	end
	return "DPS"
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
	local effectiveRole = (self.roleOverride and self.roleOverride ~= "Auto") and self.roleOverride or DetectPlayerRole(classFile, t1, t2, t3)
	local roleStr = (effectiveRole and effectiveRole ~= "") and (" " .. effectiveRole) or ""
	local specPart = (bestName ~= "") and (bestName .. " " .. classShort) or classShort
	local treePart = format("%d/%d/%d", t1, t2, t3)
	local scorePart = (gs > 0) and format(" - %d %s", gs, gsTag) or ""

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
	if find(low, "tank") or find(low, "mt ") or find(low, "ot ") then roles[#roles + 1] = "|cff7ca8ccTank|r" end
	if find(low, "heal") or find(low, "hpala") or find(low, "rdruid") or find(low, "rsham") or find(low, "disc") or find(low, "priest") then roles[#roles + 1] = "|cff72b884Heal|r" end
	if find(low, "rdps") or find(low, "ranged") then roles[#roles + 1] = "|cffccb870RDPS|r"
	elseif find(low, "mdps") or find(low, "melee") then roles[#roles + 1] = "|cffcc9466MDPS|r"
	elseif find(low, "dps") then roles[#roles + 1] = "|cffcc7872DPS|r" end

	local tags = {}
	if find(low, "fresh") then tags[#tags + 1] = "Fresh" end
	if find(low, "res") or find(low, "reserved") then tags[#tags + 1] = "|cffb58963Res|r" end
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

function RR:IsWhispered(leaderKey, now)
	if not leaderKey then return false end
	local sentAt = self.whispered[leaderKey]
	if not sentAt then return false end
	return ((now or GetTime()) - sentAt) < WHISPER_REMEMBER_SEC
end

function RR:SortEntries(now)
	now = now or GetTime()
	tsort(self.entries, function(a, b)
		local aw = self:IsWhispered(a.leaderKey, now)
		local bw = self:IsWhispered(b.leaderKey, now)
		if aw ~= bw then
			return not aw
		end
		return a.time > b.time
	end)
end

function RR:ApplyRowBg(row, hovered, now)
	local entry = row and row.entry
	local isWisp = entry and self:IsWhispered(entry.leaderKey, now)
	if hovered then
		if isWisp then
			row.bg:SetVertexColor(0.20, 0.80, 0.42, 0.24)
		else
			row.bg:SetVertexColor(1, 1, 1, 0.08)
		end
	elseif isWisp then
		row.bg:SetVertexColor(0.18, 0.78, 0.40, 0.16)
	elseif entry and entry.classMatch then
		row.bg:SetVertexColor(0.22, 0.82, 0.46, 0.09)
	elseif row.even then
		row.bg:SetVertexColor(1, 1, 1, 0.025)
	else
		row.bg:SetVertexColor(0, 0, 0, 0)
	end
end

function RR:IsGridHoverFrozen()
	if not self.frame or not self.frame:IsShown() then return false end
	if self.activeTab ~= "FIND" then return false end
	return IsCursorOverFrame(self.gridBox)
end

function RR:AnchorScrollToEntry(anchorEntry)
	if not anchorEntry or self.scrollOffset <= 0 then return end
	local filtered = self:GetFilteredEntries()
	for i = 1, #filtered do
		if filtered[i] == anchorEntry then
			self.scrollOffset = max(0, i - 1)
			return
		end
	end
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

	-- Remember top visible entry when scrolled down so incoming messages never push viewport away
	local anchorEntry = (self.scrollOffset > 0 and self.rows and self.rows[1]) and self.rows[1].entry or nil

	-- Deduplicate identical spam macros posted by multiple people
	local msgKey = string.sub(gsub(low, "%s+", " "), 1, 60)
	for i = 1, #self.entries do
		local e = self.entries[i]
		if e.msgKey == msgKey and e.leaderKey ~= leaderKey then
			e.time = now
			self:SortEntries(now)
			self:AnchorScrollToEntry(anchorEntry)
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

	-- Sort newest first, keeping already-whispered leaders pinned at the bottom
	self:SortEntries(now)

	-- Cap list size
	while #self.entries > MAX_ENTRIES do
		local dropped = tremove(self.entries)
		if dropped then
			self.byLeader[dropped.leaderKey] = nil
		end
	end

	self:AnchorScrollToEntry(anchorEntry)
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
	-- Prevent SendChatMessage() invalid escape errors while preserving valid WoW links (|c, |H, |h, |r)
	text = gsub(text, "|([^crHhTt|])", "-%1")
	text = gsub(text, "|$", "")
	SendChatMessage(text, "WHISPER", nil, entry.leader)
	local now = GetTime()
	self.whispered[entry.leaderKey] = now
	self:SortEntries(now)
	PrintMsg(format("Whispered |cff00ff88%s|r: %s", entry.leader, text))
	self:UpdateGrid()
end

-- Grid UI Construction (Ultra-Minimal Compact HUD) ------------------

local function SetBtnActive(btn, active)
	btn.activeHighlight = active
	local cr, cg, cb = GetClassRGB()
	if active then
		if btn._fill then btn._fill:SetVertexColor(cr, cg, cb, 0.22) end
		if btn._ul then btn._ul:SetVertexColor(cr, cg, cb, 1.0); btn._ul:Show() end
		btn.label:SetTextColor(1, 1, 1)
	else
		if btn._fill then btn._fill:SetVertexColor(1, 1, 1, btn._isTab and 0.02 or 0.055) end
		if btn._ul then btn._ul:Hide() end
		btn.label:SetTextColor(0.76, 0.80, 0.87)
	end
end

local function CreateMiniButton(parent, width, height, text)
	local btn = CreateFrame("Button", nil, parent)
	btn:SetSize(width, height)

	local fill = btn:CreateTexture(nil, "BACKGROUND")
	fill:SetAllPoints(btn)
	fill:SetTexture(WHITE_TEX)
	fill:SetVertexColor(1, 1, 1, 0.04)
	btn._fill = fill

	local ul = btn:CreateTexture(nil, "OVERLAY")
	ul:SetHeight(2)
	ul:SetPoint("BOTTOMLEFT", 2, 0)
	ul:SetPoint("BOTTOMRIGHT", -2, 0)
	ul:SetTexture(WHITE_TEX)
	ul:Hide()
	btn._ul = ul

	local fs = btn:CreateFontString(nil, "OVERLAY")
	SetHUDFont(fs, 10.5)
	fs:SetPoint("CENTER", btn, "CENTER", 0, 0)
	fs:SetText(text or "")
	fs:SetTextColor(0.76, 0.79, 0.85)
	btn.label = fs

	btn:SetScript("OnEnter", function(self)
		if not self.activeHighlight then
			self._fill:SetVertexColor(1, 1, 1, 0.10)
			self.label:SetTextColor(1, 1, 1)
		end
	end)
	btn:SetScript("OnLeave", function(self)
		SetBtnActive(self, self.activeHighlight == true)
	end)
	return btn
end

function RR:CreateUI()
	if self.frame then return end

	local W, H = 746, 394
	local f = CreateFrame("Frame", "RaidRadarFrame", UIParent)
	f:SetSize(W, H)
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 30)
	f:SetFrameStrata("HIGH")
	f:SetToplevel(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetClampedToScreen(true)
	f:SetScript("OnShow", function(self) self:Raise() end)
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint()
		RaidRadarDB = RaidRadarDB or {}
		RaidRadarDB.pos = { point, relPoint, x, y }
	end)
	ApplyBox(f, 0.97)
	f:SetBackdropColor(0.045, 0.048, 0.062, 0.97)
	f:SetBackdropBorderColor(0.14, 0.15, 0.19, 1)
	f:Hide()
	tinsert(UISpecialFrames, "RaidRadarFrame")
	self.frame = f

	local cr, cg, cb = GetClassRGB()
	local bgGrad = f:CreateTexture(nil, "BACKGROUND")
	bgGrad:SetPoint("TOPLEFT", 1, -1)
	bgGrad:SetPoint("BOTTOMRIGHT", -1, 1)
	bgGrad:SetTexture(WHITE_TEX)
	bgGrad:SetGradientAlpha("VERTICAL", 0.032, 0.034, 0.046, 0.95, 0.072, 0.076, 0.098, 0.95)

	local topGlow = f:CreateTexture(nil, "BORDER")
	topGlow:SetHeight(36)
	topGlow:SetPoint("TOPLEFT", 1, -1)
	topGlow:SetPoint("TOPRIGHT", -1, -1)
	topGlow:SetTexture(WHITE_TEX)
	topGlow:SetGradientAlpha("VERTICAL", cr, cg, cb, 0.0, cr, cg, cb, 0.14)

	local stripe = f:CreateTexture(nil, "OVERLAY")
	stripe:SetHeight(1)
	stripe:SetPoint("TOPLEFT", 1, -1)
	stripe:SetPoint("TOPRIGHT", -1, -1)
	stripe:SetTexture(WHITE_TEX)
	stripe:SetVertexColor(cr, cg, cb, 0.95)

	-- Borderless Top Header Row
	local title = f:CreateFontString(nil, "OVERLAY")
	SetHUDFont(title, 13.5)
	title:SetPoint("TOPLEFT", 12, -9)
	title:SetText("|cfffafafaRaidRadar|r")

	local function MakeHeaderTab(width, label, onClick)
		local tb = CreateFrame("Button", nil, f)
		tb:SetSize(width, 28)
		local fs = tb:CreateFontString(nil, "OVERLAY")
		SetHUDFont(fs, 11)
		fs:SetPoint("CENTER", 0, 0)
		fs:SetText(label)
		tb.label = fs
		local ul = tb:CreateTexture(nil, "OVERLAY")
		ul:SetHeight(2)
		ul:SetPoint("BOTTOMLEFT", 4, 0)
		ul:SetPoint("BOTTOMRIGHT", -4, 0)
		ul:SetTexture(WHITE_TEX)
		ul:Hide()
		tb.ul = ul
		tb:SetScript("OnEnter", function(self)
			if not self.activeHighlight then self.label:SetTextColor(1, 1, 1) end
		end)
		tb:SetScript("OnLeave", function(self)
			if not self.activeHighlight then self.label:SetTextColor(0.74, 0.78, 0.85) end
		end)
		tb:SetScript("OnClick", onClick)
		return tb
	end

	local tabFind = MakeHeaderTab(58, "Find", function() RR:SetActiveTab("FIND") end)
	tabFind:SetPoint("TOPLEFT", 86, -3)
	self.tabFind = tabFind

	local tabLead = MakeHeaderTab(78, "Post LFM", function() RR:SetActiveTab("LEAD") end)
	tabLead:SetPoint("LEFT", tabFind, "RIGHT", 4, 0)
	self.tabLead = tabLead

	local countText = f:CreateFontString(nil, "OVERLAY")
	SetHUDFont(countText, 10)
	countText:SetPoint("LEFT", tabLead, "RIGHT", 10, 0)
	countText:SetTextColor(0.54, 0.72, 0.62)
	self.countText = countText

	local closeBtn = CreateFrame("Button", nil, f)
	closeBtn:SetSize(20, 20)
	closeBtn:SetPoint("TOPRIGHT", -7, -6)
	local cBg = closeBtn:CreateTexture(nil, "BACKGROUND")
	cBg:SetAllPoints(closeBtn)
	cBg:SetTexture(WHITE_TEX)
	cBg:SetVertexColor(0.85, 0.22, 0.24, 0)
	local cFS = closeBtn:CreateFontString(nil, "OVERLAY")
	SetHUDFont(cFS, 13)
	cFS:SetPoint("CENTER", 0, 0)
	cFS:SetText("×")
	cFS:SetTextColor(0.55, 0.58, 0.66)
	closeBtn:SetScript("OnEnter", function() cBg:SetVertexColor(0.85, 0.22, 0.24, 0.24); cFS:SetTextColor(1, 0.55, 0.55) end)
	closeBtn:SetScript("OnLeave", function() cBg:SetVertexColor(0.85, 0.22, 0.24, 0); cFS:SetTextColor(0.55, 0.58, 0.66) end)
	closeBtn:SetScript("OnClick", function() f:Hide() end)

	local clearBtn = CreateMiniButton(f, 44, 20, "Clear")
	clearBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)
	clearBtn:SetScript("OnClick", function()
		RR.entries = {}
		RR.byLeader = {}
		RR.scrollOffset = 0
		RR:UpdateGrid(true)
	end)
	self.clearBtn = clearBtn

	local pauseBtn = CreateMiniButton(f, 48, 20, "Pause")
	pauseBtn:SetPoint("RIGHT", clearBtn, "LEFT", -4, 0)
	pauseBtn:SetScript("OnClick", function(btn)
		RR.paused = not RR.paused
		btn.label:SetText(RR.paused and "Resume" or "Pause")
		btn.activeHighlight = RR.paused
		if RR.paused then
			btn._fill:SetVertexColor(0.95, 0.65, 0.15, 0.22)
			btn.label:SetTextColor(1, 0.82, 0.32)
		else
			SetBtnActive(btn, false)
			RR:UpdateGrid(true)
		end
	end)
	self.pauseBtn = pauseBtn

	local headLine = f:CreateTexture(nil, "ARTWORK")
	headLine:SetHeight(1)
	headLine:SetPoint("TOPLEFT", 0, -31)
	headLine:SetPoint("TOPRIGHT", 0, -31)
	headLine:SetTexture(WHITE_TEX)
	headLine:SetVertexColor(1, 1, 1, 0.06)

	-- Container for Tab 1: Find Raid
	local fp = CreateFrame("Frame", nil, f)
	fp:SetAllPoints(f)
	self.finderPanel = fp

	-- Borderless Filter Tabs Row
	self.filterButtons = {}
	local fx = 10
	local fy = -35
	for _, fDef in ipairs(FILTERS) do
		local bw = max(36, (#fDef.label * 6) + 14)
		local b = CreateMiniButton(fp, bw, 20, fDef.label)
		b._isTab = true
		b._fill:SetVertexColor(1, 1, 1, 0)
		b:SetPoint("TOPLEFT", fp, "TOPLEFT", fx, fy)
		b.filterKey = fDef.key
		b:SetScript("OnClick", function()
			RR.activeFilter = fDef.key
			RR.scrollOffset = 0
			RR:UpdateFilterStyles()
			RR:UpdateGrid(true)
		end)
		self.filterButtons[#self.filterButtons + 1] = b
		fx = fx + bw + 2
	end

	-- Sleek Minimal Search Box on right
	local searchBox = CreateFrame("EditBox", nil, fp)
	searchBox:SetSize(156, 20)
	searchBox:SetPoint("TOPRIGHT", fp, "TOPRIGHT", -10, fy)
	SetHUDFont(searchBox, 10.5)
	searchBox:SetAutoFocus(false)
	searchBox:SetTextInsets(6, 6, 0, 0)
	local sBg = searchBox:CreateTexture(nil, "BACKGROUND")
	sBg:SetAllPoints(searchBox)
	sBg:SetTexture(WHITE_TEX)
	sBg:SetVertexColor(0, 0, 0, 0.34)
	local sLine = searchBox:CreateTexture(nil, "OVERLAY")
	sLine:SetHeight(1)
	sLine:SetPoint("BOTTOMLEFT", 0, 0)
	sLine:SetPoint("BOTTOMRIGHT", 0, 0)
	sLine:SetTexture(WHITE_TEX)
	sLine:SetVertexColor(1, 1, 1, 0.12)
	searchBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	searchBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	searchBox:SetScript("OnTextChanged", function(self)
		RR.searchText = self:GetText() or ""
		RR.scrollOffset = 0
		RR:UpdateGrid(true)
	end)
	local searchPH = searchBox:CreateFontString(nil, "OVERLAY")
	SetHUDFont(searchPH, 10)
	searchPH:SetPoint("LEFT", searchBox, "LEFT", 6, 0)
	searchPH:SetText("Search...")
	searchPH:SetTextColor(0.42, 0.45, 0.52)
	searchBox:HookScript("OnTextChanged", function(self)
		if (self:GetText() or "") == "" then searchPH:Show() else searchPH:Hide() end
	end)
	self.searchBox = searchBox

	-- Hairline Column Header (Zero Boxes, Zero Vertical Spreadsheet Lines!)
	local colBar = CreateFrame("Frame", nil, fp)
	colBar:SetSize(W - 20, 18)
	colBar:SetPoint("TOPLEFT", fp, "TOPLEFT", 10, -60)
	local colUL = colBar:CreateTexture(nil, "ARTWORK")
	colUL:SetHeight(1)
	colUL:SetPoint("BOTTOMLEFT", 0, 0)
	colUL:SetPoint("BOTTOMRIGHT", 0, 0)
	colUL:SetTexture(WHITE_TEX)
	colUL:SetVertexColor(1, 1, 1, 0.08)

	local COLS = {
		{ x = 6,   label = "RAID" },
		{ x = 82,  label = "GS" },
		{ x = 132, label = "SLOTS" },
		{ x = 182, label = "LEADER" },
		{ x = 276, label = "INFO" },
		{ x = 594, label = "AGE" },
		{ x = 656, label = "ACTION" },
	}
	for _, c in ipairs(COLS) do
		local hfs = colBar:CreateFontString(nil, "OVERLAY")
		SetHUDFont(hfs, 9)
		hfs:SetPoint("LEFT", colBar, "LEFT", c.x, 1)
		hfs:SetTextColor(0.46, 0.50, 0.58)
		hfs:SetText(c.label)
	end

	-- Borderless Grid Container
	local gridBox = CreateFrame("Frame", nil, fp)
	gridBox:SetSize(W - 20, VISIBLE_ROWS * ROW_HEIGHT)
	gridBox:SetPoint("TOPLEFT", colBar, "BOTTOMLEFT", 0, -2)

	local function HandleGridScroll(_, delta)
		local filtered = RR:GetFilteredEntries()
		local maxOff = max(0, #filtered - VISIBLE_ROWS)
		RR.scrollOffset = max(0, min(maxOff, RR.scrollOffset - delta))
		RR:UpdateGrid(true)
	end
	gridBox:EnableMouseWheel(true)
	gridBox:SetScript("OnMouseWheel", HandleGridScroll)
	self.gridBox = gridBox

	-- Minimal 4px vertical scrollbar on right edge
	local sb = CreateFrame("Slider", nil, gridBox)
	sb:SetOrientation("VERTICAL")
	sb:SetSize(4, VISIBLE_ROWS * ROW_HEIGHT)
	sb:SetPoint("TOPRIGHT", gridBox, "TOPRIGHT", 0, 0)
	sb:SetMinMaxValues(0, 0)
	sb:SetValueStep(1)
	sb:SetValue(0)
	local sbTrack = sb:CreateTexture(nil, "BACKGROUND")
	sbTrack:SetAllPoints(sb)
	sbTrack:SetTexture(WHITE_TEX)
	sbTrack:SetVertexColor(1, 1, 1, 0.04)
	local sbThumb = sb:CreateTexture(nil, "OVERLAY")
	sbThumb:SetSize(4, 34)
	sbThumb:SetTexture(WHITE_TEX)
	sbThumb:SetVertexColor(0.45, 0.50, 0.58, 0.7)
	sb:SetThumbTexture(sbThumb)
	sb:SetScript("OnValueChanged", function(_, val)
		if RR._updatingScrollBar then return end
		local newOff = floor(val + 0.5)
		if newOff ~= RR.scrollOffset then
			RR.scrollOffset = newOff
			RR:UpdateGrid(true)
		end
	end)
	sb:EnableMouseWheel(true)
	sb:SetScript("OnMouseWheel", HandleGridScroll)
	self.scrollBar = sb

	local emptyText = gridBox:CreateFontString(nil, "OVERLAY")
	SetHUDFont(emptyText, 11)
	emptyText:SetPoint("CENTER", gridBox, "CENTER", 0, 0)
	emptyText:SetTextColor(0.46, 0.49, 0.56)
	emptyText:SetText("Listening to /global for LFM groups...")
	self.emptyText = emptyText

	-- Clean Borderless Rows (Zero Cell Gridlines!)
	self.rows = {}
	for i = 1, VISIBLE_ROWS do
		local row = CreateFrame("Frame", nil, gridBox)
		row:SetSize(W - 28, ROW_HEIGHT)
		row:SetPoint("TOPLEFT", gridBox, "TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
		row:EnableMouse(true)
		row:EnableMouseWheel(true)
		row:SetScript("OnMouseWheel", HandleGridScroll)

		local bg = row:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints(row)
		bg:SetTexture(WHITE_TEX)
		row.bg = bg
		row.even = (i % 2 == 0)

		local hLine = row:CreateTexture(nil, "BORDER")
		hLine:SetHeight(1)
		hLine:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
		hLine:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
		hLine:SetTexture(WHITE_TEX)
		hLine:SetVertexColor(1, 1, 1, 0.035)

		local raidFS = row:CreateFontString(nil, "OVERLAY")
		SetHUDFont(raidFS, 11)
		raidFS:SetPoint("LEFT", row, "LEFT", 6, 0)
		raidFS:SetWidth(74)
		raidFS:SetJustifyH("LEFT")
		row.raidFS = raidFS

		local gsFS = row:CreateFontString(nil, "OVERLAY")
		SetHUDFont(gsFS, 10.5)
		gsFS:SetPoint("LEFT", row, "LEFT", 82, 0)
		gsFS:SetWidth(48)
		gsFS:SetJustifyH("LEFT")
		row.gsFS = gsFS

		local slotFS = row:CreateFontString(nil, "OVERLAY")
		SetHUDFont(slotFS, 10.5)
		slotFS:SetPoint("LEFT", row, "LEFT", 132, 0)
		slotFS:SetWidth(48)
		slotFS:SetJustifyH("LEFT")
		row.slotFS = slotFS

		local leaderFS = row:CreateFontString(nil, "OVERLAY")
		SetHUDFont(leaderFS, 11)
		leaderFS:SetPoint("LEFT", row, "LEFT", 182, 0)
		leaderFS:SetWidth(90)
		leaderFS:SetJustifyH("LEFT")
		row.leaderFS = leaderFS

		local msgFS = row:CreateFontString(nil, "OVERLAY")
		SetHUDFont(msgFS, 10.5)
		msgFS:SetPoint("LEFT", row, "LEFT", 276, 0)
		msgFS:SetWidth(312)
		msgFS:SetHeight(16)
		msgFS:SetJustifyH("LEFT")
		if msgFS.SetWordWrap then msgFS:SetWordWrap(false) end
		if msgFS.SetNonSpaceWrap then msgFS:SetNonSpaceWrap(false) end
		row.msgFS = msgFS

		local ageFS = row:CreateFontString(nil, "OVERLAY")
		SetHUDFont(ageFS, 10)
		ageFS:SetPoint("LEFT", row, "LEFT", 594, 0)
		ageFS:SetWidth(34)
		ageFS:SetJustifyH("LEFT")
		ageFS:SetTextColor(0.52, 0.56, 0.64)
		row.ageFS = ageFS

		local wBtn = CreateMiniButton(row, 68, 18, "Whisper")
		wBtn:SetPoint("RIGHT", row, "RIGHT", -2, 0)
		wBtn:EnableMouseWheel(true)
		wBtn:SetScript("OnMouseWheel", HandleGridScroll)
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
			RR:ApplyRowBg(self, true)
			if self.entry then
				GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
				GameTooltip:SetText(self.entry.raid .. "  —  " .. self.entry.leader, 1, 1, 1)
				GameTooltip:AddLine(self.entry.msg, 0.92, 0.94, 0.98, true)
				GameTooltip:AddLine(" ")
				GameTooltip:AddLine("GS: " .. self.entry.gs .. "   ·   Slots: " .. self.entry.slots, 0.98, 0.82, 0.25)
				if RR:IsWhispered(self.entry.leaderKey) then
					GameTooltip:AddLine("Already whispered", 0.30, 0.88, 0.50)
				end
				GameTooltip:Show()
			end
		end)
		row:SetScript("OnLeave", function(self)
			RR:ApplyRowBg(self, false)
			GameTooltip:Hide()
		end)

		row:Hide()
		self.rows[i] = row
	end

	-- Ultra-Minimal Single-Row Whisper Bar (Zero Boxed Footer, Zero Tip Clutter!)
	local footLine = fp:CreateTexture(nil, "ARTWORK")
	footLine:SetHeight(1)
	footLine:SetPoint("BOTTOMLEFT", fp, "BOTTOMLEFT", 10, 38)
	footLine:SetPoint("BOTTOMRIGHT", fp, "BOTTOMRIGHT", -10, 38)
	footLine:SetTexture(WHITE_TEX)
	footLine:SetVertexColor(1, 1, 1, 0.06)

	local roleWrap = CreateFrame("Frame", nil, fp)
	roleWrap:SetSize(156, 22)
	roleWrap:SetPoint("BOTTOMLEFT", fp, "BOTTOMLEFT", 10, 9)
	local rwBg = roleWrap:CreateTexture(nil, "BACKGROUND")
	rwBg:SetAllPoints(roleWrap)
	rwBg:SetTexture(WHITE_TEX)
	rwBg:SetVertexColor(0, 0, 0, 0.32)

	local roles = { "Auto", "DPS", "Tank", "Heal" }
	self.roleButtons = {}
	for idx = 1, #roles do
		local rName = roles[idx]
		local rb = CreateFrame("Button", nil, roleWrap)
		rb:SetSize(39, 22)
		rb:SetPoint("LEFT", roleWrap, "LEFT", (idx - 1) * 39, 0)

		local rFill = rb:CreateTexture(nil, "BACKGROUND")
		rFill:SetAllPoints(rb)
		rFill:SetTexture(WHITE_TEX)
		rFill:SetVertexColor(1, 1, 1, 0)
		rb._fill = rFill

		local rFS = rb:CreateFontString(nil, "OVERLAY")
		SetHUDFont(rFS, 10)
		rFS:SetPoint("CENTER", 0, 1)
		rFS:SetText(rName)
		rb.label = rFS

		local rUL = rb:CreateTexture(nil, "OVERLAY")
		rUL:SetHeight(2)
		rUL:SetPoint("BOTTOMLEFT", 2, 0)
		rUL:SetPoint("BOTTOMRIGHT", -2, 0)
		rUL:SetTexture(WHITE_TEX)
		rUL:Hide()
		rb.ul = rUL

		if rName == "Auto" then
			rb.roleVal = nil
		else
			rb.roleVal = rName
		end
		rb:SetScript("OnEnter", function(self)
			if not self.activeHighlight then
				self._fill:SetVertexColor(1, 1, 1, 0.07)
				self.label:SetTextColor(0.90, 0.92, 0.96)
			end
		end)
		rb:SetScript("OnLeave", function(self)
			if not self.activeHighlight then
				self._fill:SetVertexColor(1, 1, 1, 0)
				self.label:SetTextColor(0.50, 0.54, 0.62)
			end
		end)
		rb:SetScript("OnClick", function()
			RR.roleOverride = rb.roleVal
			RR.customWhisperEdited = false
			RR:UpdateRoleStyles()
			RR:RefreshWhisperBox()
		end)
		self.roleButtons[#self.roleButtons + 1] = rb
	end

	local refreshBtn = CreateMiniButton(fp, 54, 22, "Sync")
	refreshBtn:SetPoint("BOTTOMRIGHT", fp, "BOTTOMRIGHT", -10, 9)
	refreshBtn:SetScript("OnClick", function()
		RR.customWhisperEdited = false
		RR:RefreshWhisperBox()
		PrintMsg("Profile refreshed: " .. RR:GetPlayerSpecString())
	end)

	local wBox = CreateFrame("EditBox", nil, fp)
	wBox:SetHeight(22)
	wBox:SetPoint("LEFT", roleWrap, "RIGHT", 6, 0)
	wBox:SetPoint("RIGHT", refreshBtn, "LEFT", -6, 0)
	SetHUDFont(wBox, 11)
	wBox:SetAutoFocus(false)
	wBox:SetTextInsets(7, 7, 0, 0)
	local wbBg = wBox:CreateTexture(nil, "BACKGROUND")
	wbBg:SetAllPoints(wBox)
	wbBg:SetTexture(WHITE_TEX)
	wbBg:SetVertexColor(0, 0, 0, 0.34)
	local wbLine = wBox:CreateTexture(nil, "OVERLAY")
	wbLine:SetHeight(1)
	wbLine:SetPoint("BOTTOMLEFT", 0, 0)
	wbLine:SetPoint("BOTTOMRIGHT", 0, 0)
	wbLine:SetTexture(WHITE_TEX)
	wbLine:SetVertexColor(1, 1, 1, 0.12)
	wBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	wBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	wBox:SetScript("OnTextChanged", function(self, isUser)
		if isUser then
			RR.customWhisperEdited = true
		end
	end)
	self.whisperBox = wBox

	-- Movable Minimap / Toggle Pill
	local mini = CreateFrame("Button", "RaidRadarToggleBtn", UIParent)
	mini:SetSize(82, 22)
	mini:SetPoint("TOP", UIParent, "TOP", -140, -10)
	mini:SetFrameStrata("MEDIUM")
	mini:SetMovable(true)
	mini:EnableMouse(true)
	mini:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	mini:RegisterForDrag("LeftButton")
	mini:SetClampedToScreen(true)
	ApplyBox(mini, 0.94)
	mini:SetBackdropBorderColor(0.24, 0.26, 0.30, 1)
	mini:SetScript("OnDragStart", mini.StartMoving)
	mini:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local p, _, rp, x, y = self:GetPoint()
		RaidRadarDB = RaidRadarDB or {}
		RaidRadarDB.btnPos = { p, rp, x, y }
	end)
	local function ShowMiniTooltip(self)
		local total = #RR.entries
		local classHits = 0
		local now = GetTime()
		for i = 1, total do
			if RR.entries[i].classMatch then classHits = classHits + 1 end
		end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine("RaidRadar", 1, 1, 1)
		local countTxt = tostring(total)
		if classHits > 0 then
			countTxt = countTxt .. format(" |cff4ade80(%d for your class)|r", classHits)
		end
		GameTooltip:AddDoubleLine("Live Groups:", countTxt, 0.65, 0.67, 0.72, 0.92, 0.94, 0.98)
		GameTooltip:AddDoubleLine("Scanner:", RR.paused and "|cfff59e0bPaused|r" or "|cff4ade80Listening|r", 0.65, 0.67, 0.72, 1, 1, 1)
		GameTooltip:AddDoubleLine("Filter:", RR.activeFilter or "ALL", 0.65, 0.67, 0.72, 0.85, 0.87, 0.92)
		if total > 0 then
			GameTooltip:AddLine(" ")
			local shown = 0
			for i = 1, total do
				local e = RR.entries[i]
				if e and not RR:IsWhispered(e.leaderKey, now) then
					shown = shown + 1
					local age = max(0, floor(now - (e.time or now)))
					local ageTxt = age < 60 and (age .. "s") or (floor(age / 60) .. "m")
					local leftTxt = (e.raid or "LFM") .. ((e.gs and e.gs ~= "Any") and ("  |cfffacc15" .. e.gs .. "|r") or "")
					local rC, gC, bC = 0.88, 0.90, 0.94
					if e.classMatch then rC, gC, bC = 0.35, 0.92, 0.55 end
					GameTooltip:AddDoubleLine(leftTxt, (e.leader or "") .. " · " .. ageTxt, rC, gC, bC, 0.60, 0.63, 0.70)
					if shown >= 3 then break end
				end
			end
		end
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine("|cff9ca3afLeft-Click:|r Open / Hide RaidRadar", 1, 1, 1)
		GameTooltip:AddLine("|cff9ca3afRight-Click:|r Pause / Resume Scanner", 1, 1, 1)
		GameTooltip:Show()
	end
	mini:SetScript("OnEnter", ShowMiniTooltip)
	mini:SetScript("OnLeave", function() GameTooltip:Hide() end)
	mini:SetScript("OnClick", function(self, btn)
		if btn == "RightButton" then
			RR.paused = not RR.paused
			if RR.pauseBtn and RR.pauseBtn.label then
				RR.pauseBtn.label:SetText(RR.paused and "Resume" or "Pause")
				RR.pauseBtn.activeHighlight = RR.paused
				if RR.paused then
					if RR.pauseBtn._fill then RR.pauseBtn._fill:SetVertexColor(0.95, 0.65, 0.15, 0.22) end
					RR.pauseBtn.label:SetTextColor(1, 0.82, 0.32)
				else
					SetBtnActive(RR.pauseBtn, false)
				end
			end
			if GameTooltip:IsOwned(self) then ShowMiniTooltip(self) end
		else
			RR:Toggle()
		end
	end)
	local miniFS = mini:CreateFontString(nil, "OVERLAY")
	SetHUDFont(miniFS, 11)
	miniFS:SetPoint("CENTER", mini, "CENTER", 0, 0)
	miniFS:SetText("|cffd4d8dfRaidRadar|r")
	mini.label = miniFS
	self.toggleBtn = mini

	self:CreateLeaderPanel(f, W, H)
	self:UpdateFilterStyles()
	self:UpdateRoleStyles()
	self:RefreshWhisperBox()
	self:SetActiveTab("FIND")
end

-- Tab 2: Raid Leader LFM Builder ------------------------------------

local LEADER_RAIDS = {
	{ label = "ICC 25N",  maxSize = 25 },
	{ label = "ICC 25HC", maxSize = 25 },
	{ label = "ICC 10N",  maxSize = 10 },
	{ label = "ICC 10HC", maxSize = 10 },
	{ label = "RS 25N",   maxSize = 25 },
	{ label = "ToC 25",   maxSize = 25 },
	{ label = "ToC 10",   maxSize = 10 },
	{ label = "VoA 25",   maxSize = 25 },
	{ label = "VoA 10",   maxSize = 10 },
	{ label = "Weekly",   maxSize = 25 },
	{ label = "FoS/PoS",  maxSize = 5  },
	{ label = "RDF HC",   maxSize = 5  },
}

local LEADER_GS = { "Any", "5.0k+", "5.2k+", "5.5k+", "5.8k+", "6.0k+", "6.2k+" }
local LEADER_CHANS = { "Global", "Trade", "Yell", "Say", "Guild" }

RR.leadCfg = {
	raid = "ICC 25N",
	maxSize = 25,
	gs = "5.5k+",
	includeSize = true,
	tank = 1,
	heal = 2,
	mdps = 0,
	rdps = 2,
	dps = 0,
	notes = "",
	channel = "Global",
}

function RR:GetCurrentGroupCount()
	local nRaid = GetNumRaidMembers and GetNumRaidMembers() or 0
	if nRaid > 0 then return nRaid end
	local nParty = GetNumPartyMembers and GetNumPartyMembers() or 0
	if nParty > 0 then return nParty + 1 end
	return 1
end

function RR:BuildLeaderLFMText()
	local c = self.leadCfg
	local parts = {}
	local totalNeed = (c.tank or 0) + (c.heal or 0) + (c.mdps or 0) + (c.rdps or 0) + (c.dps or 0)
	local headerWord = (totalNeed > 0 and totalNeed <= 5) and ("LF" .. totalNeed .. "M") or "LFM"

	parts[#parts + 1] = headerWord .. " " .. c.raid
	if c.gs and c.gs ~= "Any" then
		parts[#parts + 1] = c.gs .. " GS"
	end

	local roles = {}
	if (c.tank or 0) > 0 then roles[#roles + 1] = c.tank .. " Tank" end
	if (c.heal or 0) > 0 then roles[#roles + 1] = c.heal .. " Heal" end
	if (c.mdps or 0) > 0 then roles[#roles + 1] = c.mdps .. " MDPS" end
	if (c.rdps or 0) > 0 then roles[#roles + 1] = c.rdps .. " RDPS" end
	if (c.dps or 0) > 0 then roles[#roles + 1] = c.dps .. " DPS" end
	if #roles > 0 then
		parts[#parts + 1] = "Need: " .. table.concat(roles, ", ")
	end

	if c.includeSize and c.maxSize then
		local cur = self:GetCurrentGroupCount()
		if cur > c.maxSize then cur = c.maxSize end
		parts[#parts + 1] = format("%d/%d", cur, c.maxSize)
	end

	local note = gsub(gsub(c.notes or "", "^%s+", ""), "%s+$", "")
	if note ~= "" then
		parts[#parts + 1] = note
	end

	return table.concat(parts, " - ") .. " / Wisp spec & GS!"
end

function RR:RefreshLeaderPreview()
	if not self.leadPreviewBox then return end
	if not self.leadCustomEdited then
		self.leadPreviewBox:SetText(self:BuildLeaderLFMText())
	end
end

function RR:PostLeaderMessage()
	local text = (self.leadPreviewBox and self.leadPreviewBox:GetText()) or self:BuildLeaderLFMText()
	text = gsub(gsub(text, "^%s+", ""), "%s+$", "")
	if text == "" then return end
	-- Prevent SendChatMessage() invalid escape errors while preserving valid WoW links (|c, |H, |h, |r)
	text = gsub(text, "|([^crHhTt|])", "-%1")
	text = gsub(text, "|$", "")

	local ch = self.leadCfg.channel or "Global"
	if ch == "Global" then
		local id = GetChannelName("global")
		if not id or id == 0 then id = GetChannelName("Global") end
		if id and id > 0 then
			SendChatMessage(text, "CHANNEL", nil, id)
			PrintMsg("|cff33ff66Posted to /global:|r " .. text)
		else
			PrintMsg("|cffff5555You are not in /global! Join with /join global first.|r")
		end
	elseif ch == "Trade" then
		local id = GetChannelName("Trade - City")
		if not id or id == 0 then id = GetChannelName("Trade") end
		if id and id > 0 then
			SendChatMessage(text, "CHANNEL", nil, id)
			PrintMsg("|cff33ff66Posted to Trade:|r " .. text)
		else
			PrintMsg("|cffff5555Trade channel not available here (must be in a capital city).|r")
		end
	elseif ch == "Yell" then
		SendChatMessage(text, "YELL")
		PrintMsg("|cff33ff66Posted to /yell:|r " .. text)
	elseif ch == "Say" then
		SendChatMessage(text, "SAY")
		PrintMsg("|cff33ff66Posted to /say:|r " .. text)
	elseif ch == "Guild" then
		if IsInGuild() then
			SendChatMessage(text, "GUILD")
			PrintMsg("|cff33ff66Posted to Guild:|r " .. text)
		else
			PrintMsg("|cffff5555You are not in a guild.|r")
		end
	end
end

function RR:CreateLeaderPanel(parent, W, H)
	local lp = CreateFrame("Frame", nil, parent)
	lp:SetAllPoints(parent)
	lp:Hide()
	self.leaderPanel = lp

	local function AddSectionLabel(text, y)
		local fs = lp:CreateFontString(nil, "OVERLAY")
		SetHUDFont(fs, 9)
		fs:SetPoint("TOPLEFT", lp, "TOPLEFT", 14, y)
		fs:SetTextColor(0.46, 0.50, 0.58)
		fs:SetText(text)
		return fs
	end

	local function MakeMinimalEdit(w, h, y, fontSz)
		local eb = CreateFrame("EditBox", nil, lp)
		eb:SetSize(w, h)
		eb:SetPoint("TOPLEFT", lp, "TOPLEFT", 14, y)
		SetHUDFont(eb, fontSz or 11)
		eb:SetAutoFocus(false)
		eb:SetTextInsets(7, 7, 0, 0)
		eb:SetTextColor(0.92, 0.94, 0.98)
		local bg = eb:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints(eb)
		bg:SetTexture(WHITE_TEX)
		bg:SetVertexColor(0, 0, 0, 0.34)
		local line = eb:CreateTexture(nil, "OVERLAY")
		line:SetHeight(1)
		line:SetPoint("BOTTOMLEFT", 0, 0)
		line:SetPoint("BOTTOMRIGHT", 0, 0)
		line:SetTexture(WHITE_TEX)
		line:SetVertexColor(1, 1, 1, 0.14)
		eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
		eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
		return eb
	end

	-- 1. Raid / Dungeon Picker
	AddSectionLabel("RAID / INSTANCE", -40)
	self.leadRaidBtns = {}
	local rx, ry = 14, -55
	for _, rDef in ipairs(LEADER_RAIDS) do
		local b = CreateMiniButton(lp, 56, 22, rDef.label)
		b:SetPoint("TOPLEFT", lp, "TOPLEFT", rx, ry)
		b.raidDef = rDef
		b:SetScript("OnClick", function()
			RR.leadCfg.raid = rDef.label
			RR.leadCfg.maxSize = rDef.maxSize
			RR.leadCustomEdited = false
			RR:UpdateLeaderStyles()
			RR:RefreshLeaderPreview()
		end)
		self.leadRaidBtns[#self.leadRaidBtns + 1] = b
		rx = rx + 60
	end

	-- 2. GS Requirement + Group Size Toggle
	AddSectionLabel("MIN GEARSCORE", -88)
	self.leadGsBtns = {}
	local gx = 14
	for _, gVal in ipairs(LEADER_GS) do
		local b = CreateMiniButton(lp, 54, 22, gVal)
		b:SetPoint("TOPLEFT", lp, "TOPLEFT", gx, -103)
		b.gsVal = gVal
		b:SetScript("OnClick", function()
			RR.leadCfg.gs = gVal
			RR.leadCustomEdited = false
			RR:UpdateLeaderStyles()
			RR:RefreshLeaderPreview()
		end)
		self.leadGsBtns[#self.leadGsBtns + 1] = b
		gx = gx + 58
	end

	local sizeBtn = CreateMiniButton(lp, 126, 22, "Auto Size: ON")
	sizeBtn:SetPoint("TOPRIGHT", lp, "TOPRIGHT", -14, -103)
	sizeBtn:SetScript("OnClick", function(btn)
		RR.leadCfg.includeSize = not RR.leadCfg.includeSize
		btn.label:SetText(RR.leadCfg.includeSize and "Auto Size: ON" or "Auto Size: OFF")
		RR.leadCustomEdited = false
		RR:UpdateLeaderStyles()
		RR:RefreshLeaderPreview()
	end)
	self.leadSizeBtn = sizeBtn

	-- 3. Role Slot Counters
	AddSectionLabel("SLOTS NEEDED", -136)
	local slotDefs = {
		{ key = "tank", label = "Tank",    color = { 0.34, 0.72, 1.00 }, maxVal = 4  },
		{ key = "heal", label = "Healer",  color = { 0.28, 0.92, 0.50 }, maxVal = 8  },
		{ key = "mdps", label = "MDPS",    color = { 1.00, 0.58, 0.24 }, maxVal = 18 },
		{ key = "rdps", label = "RDPS",    color = { 1.00, 0.85, 0.28 }, maxVal = 18 },
		{ key = "dps",  label = "Any DPS", color = { 0.98, 0.42, 0.42 }, maxVal = 20 },
	}
	self.leadSlotLabels = {}
	local sx = 14
	for _, sd in ipairs(slotDefs) do
		local box = CreateFrame("Frame", nil, lp)
		box:SetSize(136, 42)
		box:SetPoint("TOPLEFT", lp, "TOPLEFT", sx, -151)

		local bBg = box:CreateTexture(nil, "BACKGROUND")
		bBg:SetAllPoints(box)
		bBg:SetTexture(WHITE_TEX)
		bBg:SetVertexColor(1, 1, 1, 0.03)

		local bAccent = box:CreateTexture(nil, "ARTWORK")
		bAccent:SetHeight(1)
		bAccent:SetPoint("TOPLEFT", 0, 0)
		bAccent:SetPoint("TOPRIGHT", 0, 0)
		bAccent:SetTexture(WHITE_TEX)
		bAccent:SetVertexColor(sd.color[1], sd.color[2], sd.color[3], 0.45)

		local lbl = box:CreateFontString(nil, "OVERLAY")
		SetHUDFont(lbl, 10)
		lbl:SetPoint("TOP", box, "TOP", 0, -4)
		lbl:SetText(sd.label)
		lbl:SetTextColor(sd.color[1], sd.color[2], sd.color[3])

		local minus = CreateMiniButton(box, 26, 18, "-")
		minus:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 6, 4)

		local valFS = box:CreateFontString(nil, "OVERLAY")
		SetHUDFont(valFS, 13.5)
		valFS:SetPoint("BOTTOM", box, "BOTTOM", 0, 5)
		valFS:SetTextColor(0.96, 0.97, 0.99)
		valFS:SetText(tostring(RR.leadCfg[sd.key] or 0))
		self.leadSlotLabels[sd.key] = valFS

		local plus = CreateMiniButton(box, 26, 18, "+")
		plus:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -6, 4)

		minus:SetScript("OnClick", function()
			RR.leadCfg[sd.key] = max(0, (RR.leadCfg[sd.key] or 0) - 1)
			valFS:SetText(tostring(RR.leadCfg[sd.key]))
			RR.leadCustomEdited = false
			RR:RefreshLeaderPreview()
		end)
		plus:SetScript("OnClick", function()
			RR.leadCfg[sd.key] = min(sd.maxVal, (RR.leadCfg[sd.key] or 0) + 1)
			valFS:SetText(tostring(RR.leadCfg[sd.key]))
			RR.leadCustomEdited = false
			RR:RefreshLeaderPreview()
		end)

		sx = sx + 145
	end

	-- 4. Extra Notes / Reserved Box
	AddSectionLabel("NOTES / RESERVED", -206)
	local notesBox = MakeMinimalEdit(W - 28, 22, -221, 10.5)
	notesBox:SetScript("OnTextChanged", function(self)
		RR.leadCfg.notes = self:GetText() or ""
		RR.leadCustomEdited = false
		RR:RefreshLeaderPreview()
	end)
	local notesPH = notesBox:CreateFontString(nil, "OVERLAY")
	SetHUDFont(notesPH, 10)
	notesPH:SetPoint("LEFT", notesBox, "LEFT", 7, 0)
	notesPH:SetText("DBW+SFS res, 6 bosses, link achv...")
	notesPH:SetTextColor(0.40, 0.44, 0.52)
	notesBox:HookScript("OnTextChanged", function(self)
		if (self:GetText() or "") == "" then notesPH:Show() else notesPH:Hide() end
	end)
	self.leadNotesBox = notesBox

	-- 5. Generated LFM Message Preview & Copy Box
	AddSectionLabel("MESSAGE PREVIEW", -255)
	local prevBox = MakeMinimalEdit(W - 28, 26, -270, 11)
	prevBox:SetScript("OnTextChanged", function(_, isUser)
		if isUser then RR.leadCustomEdited = true end
	end)
	self.leadPreviewBox = prevBox

	-- 6. Channel Picker + Post / Copy / Reset Buttons
	local footSep = lp:CreateTexture(nil, "ARTWORK")
	footSep:SetHeight(1)
	footSep:SetPoint("BOTTOMLEFT", lp, "BOTTOMLEFT", 0, 42)
	footSep:SetPoint("BOTTOMRIGHT", lp, "BOTTOMRIGHT", 0, 42)
	footSep:SetTexture(WHITE_TEX)
	footSep:SetVertexColor(1, 1, 1, 0.06)

	self.leadChanBtns = {}
	local cx = 14
	for _, chName in ipairs(LEADER_CHANS) do
		local cb = CreateMiniButton(lp, 58, 22, chName)
		cb:SetPoint("BOTTOMLEFT", lp, "BOTTOMLEFT", cx, 10)
		cb.chanVal = chName
		cb:SetScript("OnClick", function()
			RR.leadCfg.channel = chName
			RR:UpdateLeaderStyles()
		end)
		self.leadChanBtns[#self.leadChanBtns + 1] = cb
		cx = cx + 62
	end

	local postBtn = CreateMiniButton(lp, 114, 24, "Post to Chat")
	postBtn:SetPoint("BOTTOMRIGHT", lp, "BOTTOMRIGHT", -14, 9)
	postBtn._fill:SetVertexColor(0.16, 0.72, 0.38, 0.18)
	postBtn.label:SetTextColor(0.45, 0.96, 0.64)
	postBtn:SetScript("OnEnter", function(self)
		self._fill:SetVertexColor(0.16, 0.72, 0.38, 0.30)
		self.label:SetTextColor(0.70, 1, 0.80)
	end)
	postBtn:SetScript("OnLeave", function(self)
		self._fill:SetVertexColor(0.16, 0.72, 0.38, 0.18)
		self.label:SetTextColor(0.45, 0.96, 0.64)
	end)
	postBtn:SetScript("OnClick", function()
		RR:PostLeaderMessage()
	end)

	local copyBtn = CreateMiniButton(lp, 78, 24, "Copy")
	copyBtn:SetPoint("RIGHT", postBtn, "LEFT", -6, 0)
	copyBtn:SetScript("OnClick", function()
		if RR.leadPreviewBox then
			RR.leadPreviewBox:SetFocus()
			RR.leadPreviewBox:HighlightText()
			PrintMsg("Message highlighted — press |cffffff00Ctrl+C|r to copy!")
		end
	end)

	local resetBtn = CreateMiniButton(lp, 58, 24, "Reset")
	resetBtn:SetPoint("RIGHT", copyBtn, "LEFT", -6, 0)
	resetBtn:SetScript("OnClick", function()
		RR.leadCfg.tank = 0
		RR.leadCfg.heal = 0
		RR.leadCfg.mdps = 0
		RR.leadCfg.rdps = 0
		RR.leadCfg.dps = 0
		RR.leadCfg.notes = ""
		RR.leadCustomEdited = false
		for _, fs in pairs(RR.leadSlotLabels) do fs:SetText("0") end
		if RR.leadNotesBox then RR.leadNotesBox:SetText("") end
		RR:RefreshLeaderPreview()
	end)

	self:UpdateLeaderStyles()
	self:RefreshLeaderPreview()
end

function RR:UpdateLeaderStyles()
	if self.leadRaidBtns then
		for _, b in ipairs(self.leadRaidBtns) do
			SetBtnActive(b, b.raidDef.label == self.leadCfg.raid)
		end
	end
	if self.leadGsBtns then
		for _, b in ipairs(self.leadGsBtns) do
			SetBtnActive(b, b.gsVal == self.leadCfg.gs)
		end
	end
	if self.leadSizeBtn then
		SetBtnActive(self.leadSizeBtn, self.leadCfg.includeSize == true)
	end
	if self.leadChanBtns then
		for _, b in ipairs(self.leadChanBtns) do
			SetBtnActive(b, b.chanVal == self.leadCfg.channel)
		end
	end
end

function RR:SetActiveTab(tab)
	self.activeTab = tab
	local isFind = (tab == "FIND")
	if self.finderPanel then
		if isFind then self.finderPanel:Show() else self.finderPanel:Hide() end
	end
	if self.leaderPanel then
		if isFind then self.leaderPanel:Hide() else self.leaderPanel:Show(); self:RefreshLeaderPreview() end
	end
	if self.clearBtn then if isFind then self.clearBtn:Show() else self.clearBtn:Hide() end end
	if self.pauseBtn then if isFind then self.pauseBtn:Show() else self.pauseBtn:Hide() end end
	if self.countText then if isFind then self.countText:Show() else self.countText:Hide() end end

	local cr, cg, cb = GetClassRGB()
	local function StyleHeaderTab(tb, active)
		if not tb then return end
		tb.activeHighlight = active
		if active then
			tb.label:SetTextColor(1, 1, 1)
			if tb.ul then tb.ul:SetVertexColor(cr, cg, cb, 1); tb.ul:Show() end
		else
			tb.label:SetTextColor(0.74, 0.78, 0.85)
			if tb.ul then tb.ul:Hide() end
		end
	end
	StyleHeaderTab(self.tabFind, isFind)
	StyleHeaderTab(self.tabLead, not isFind)
end

function RR:UpdateFilterStyles()
	if not self.filterButtons then return end
	for _, b in ipairs(self.filterButtons) do
		SetBtnActive(b, b.filterKey == self.activeFilter)
	end
end

function RR:UpdateRoleStyles()
	if not self.roleButtons then return end
	local cr, cg, cb = GetClassRGB()
	for _, b in ipairs(self.roleButtons) do
		local active = (b.roleVal == self.roleOverride)
		b.activeHighlight = active
		if active then
			b._fill:SetVertexColor(cr, cg, cb, 0.24)
			b.label:SetTextColor(1, 1, 1)
			if b.ul then b.ul:SetVertexColor(cr, cg, cb, 1.0); b.ul:Show() end
		else
			b._fill:SetVertexColor(1, 1, 1, 0.03)
			b.label:SetTextColor(0.74, 0.78, 0.85)
			if b.ul then b.ul:Hide() end
		end
	end
end

function RR:UpdateGrid(force)
	if self.toggleBtn then
		local n = #self.entries
		if self.toggleBtn._ndDocked then
			if self.paused then
				self.toggleBtn.label:SetText("|cfff59e0bPaused|r")
			elseif n > 0 then
				self.toggleBtn.label:SetText(format("|cff4ade80%d|r", n))
			else
				self.toggleBtn.label:SetText("|cff8b93a20|r")
			end
		else
			self.toggleBtn.label:SetText(n > 0 and format("|cffd4d8dfRR|r |cff88aa94(%d)|r", n) or "|cffd4d8dfRaidRadar|r")
		end
	end

	if not self.frame or not self.frame:IsShown() then return end

	local now = GetTime()

	-- Auto-freeze row positions while hovering over the grid so entries never jump under the cursor
	if not force and self:IsGridHoverFrozen() then
		self.pendingGridRefresh = true
		local filtered = self:GetFilteredEntries()
		if self.countText then
			self.countText:SetText(format("(%d groups • |cffffc857Hold|r)", #filtered))
		end
		-- Lightweight in-place refresh of age, whispered green tint, and Whisper button state only (no row shifts)
		for i = 1, VISIBLE_ROWS do
			local row = self.rows[i]
			local entry = row and row.entry
			if entry and row:IsShown() then
				row.ageFS:SetText(FormatAge(now - entry.time))
				self:ApplyRowBg(row, IsCursorOverFrame(row), now)
				if self:IsWhispered(entry.leaderKey, now) then
					row.wBtn.label:SetText("Sent")
					row.wBtn.label:SetTextColor(0.28, 0.88, 0.50)
					if row.wBtn._fill then row.wBtn._fill:SetVertexColor(0.22, 0.80, 0.45, 0.14) end
				else
					row.wBtn.label:SetText("Whisper")
					row.wBtn.label:SetTextColor(0.86, 0.89, 0.94)
					if row.wBtn._fill then row.wBtn._fill:SetVertexColor(1, 1, 1, 0.05) end
				end
			end
		end
		return
	end

	self.pendingGridRefresh = false

	local filtered = self:GetFilteredEntries()
	local total = #filtered
	if self.countText then
		self.countText:SetText(format("(%d groups)", total))
	end

	local maxOff = max(0, total - VISIBLE_ROWS)
	if self.scrollOffset > maxOff then self.scrollOffset = maxOff end

	if self.scrollBar then
		self._updatingScrollBar = true
		self.scrollBar:SetMinMaxValues(0, maxOff)
		self.scrollBar:SetValue(self.scrollOffset)
		self._updatingScrollBar = false
		if maxOff > 0 then
			self.scrollBar:Show()
		else
			self.scrollBar:Hide()
		end
	end

	if total == 0 then
		self.emptyText:Show()
	else
		self.emptyText:Hide()
	end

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

			self:ApplyRowBg(row, IsCursorOverFrame(row), now)

			if self:IsWhispered(entry.leaderKey, now) then
				row.wBtn.label:SetText("Sent")
				row.wBtn.label:SetTextColor(0.28, 0.88, 0.50)
				if row.wBtn._fill then row.wBtn._fill:SetVertexColor(0.22, 0.80, 0.45, 0.14) end
			else
				row.wBtn.label:SetText("Whisper")
				row.wBtn.label:SetTextColor(0.86, 0.89, 0.94)
				if row.wBtn._fill then row.wBtn._fill:SetVertexColor(1, 1, 1, 0.05) end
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
	df:SetSize(420, 206)
	df:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	df:SetFrameStrata("FULLSCREEN_DIALOG")
	df:SetToplevel(true)
	df:SetMovable(true)
	df:EnableMouse(true)
	df:RegisterForDrag("LeftButton")
	df:SetClampedToScreen(true)
	df:SetScript("OnShow", function(self) self:Raise() end)
	df:SetScript("OnDragStart", df.StartMoving)
	df:SetScript("OnDragStop", df.StopMovingOrSizing)
	ApplyBox(df, 0.97)
	df:SetBackdropColor(0.045, 0.048, 0.062, 0.97)
	df:SetBackdropBorderColor(0.14, 0.15, 0.19, 1)
	df:Hide()
	tinsert(UISpecialFrames, "RaidRadarDetailFrame")

	local cr, cg, cb = GetClassRGB()
	local dGrad = df:CreateTexture(nil, "BACKGROUND")
	dGrad:SetPoint("TOPLEFT", 1, -1)
	dGrad:SetPoint("BOTTOMRIGHT", -1, 1)
	dGrad:SetTexture(WHITE_TEX)
	dGrad:SetGradientAlpha("VERTICAL", 0.032, 0.034, 0.046, 0.95, 0.072, 0.076, 0.098, 0.95)

	local dGlow = df:CreateTexture(nil, "BORDER")
	dGlow:SetHeight(32)
	dGlow:SetPoint("TOPLEFT", 1, -1)
	dGlow:SetPoint("TOPRIGHT", -1, -1)
	dGlow:SetTexture(WHITE_TEX)
	dGlow:SetGradientAlpha("VERTICAL", cr, cg, cb, 0.0, cr, cg, cb, 0.14)

	local dStripe = df:CreateTexture(nil, "OVERLAY")
	dStripe:SetHeight(1)
	dStripe:SetPoint("TOPLEFT", 1, -1)
	dStripe:SetPoint("TOPRIGHT", -1, -1)
	dStripe:SetTexture(WHITE_TEX)
	dStripe:SetVertexColor(cr, cg, cb, 0.95)

	local title = df:CreateFontString(nil, "OVERLAY")
	SetHUDFont(title, 12.5)
	title:SetPoint("TOPLEFT", 12, -8)
	df.title = title

	local closeBtn = CreateFrame("Button", nil, df)
	closeBtn:SetSize(20, 20)
	closeBtn:SetPoint("TOPRIGHT", -6, -5)
	local cBg = closeBtn:CreateTexture(nil, "BACKGROUND")
	cBg:SetAllPoints(closeBtn)
	cBg:SetTexture(WHITE_TEX)
	cBg:SetVertexColor(0.85, 0.22, 0.24, 0)
	local cFS = closeBtn:CreateFontString(nil, "OVERLAY")
	SetHUDFont(cFS, 13)
	cFS:SetPoint("CENTER", 0, 0)
	cFS:SetText("×")
	cFS:SetTextColor(0.55, 0.58, 0.66)
	closeBtn:SetScript("OnEnter", function() cBg:SetVertexColor(0.85, 0.22, 0.24, 0.24); cFS:SetTextColor(1, 0.55, 0.55) end)
	closeBtn:SetScript("OnLeave", function() cBg:SetVertexColor(0.85, 0.22, 0.24, 0); cFS:SetTextColor(0.55, 0.58, 0.66) end)
	closeBtn:SetScript("OnClick", function() df:Hide() end)

	local hSep = df:CreateTexture(nil, "ARTWORK")
	hSep:SetHeight(1)
	hSep:SetPoint("TOPLEFT", 0, -28)
	hSep:SetPoint("TOPRIGHT", 0, -28)
	hSep:SetTexture(WHITE_TEX)
	hSep:SetVertexColor(1, 1, 1, 0.06)

	local meta = df:CreateFontString(nil, "OVERLAY")
	SetHUDFont(meta, 10.5)
	meta:SetPoint("TOPLEFT", df, "TOPLEFT", 12, -36)
	meta:SetPoint("TOPRIGHT", df, "TOPRIGHT", -12, -36)
	meta:SetJustifyH("LEFT")
	df.meta = meta

	local rolesFS = df:CreateFontString(nil, "OVERLAY")
	SetHUDFont(rolesFS, 10)
	rolesFS:SetPoint("TOPLEFT", df, "TOPLEFT", 12, -52)
	rolesFS:SetPoint("TOPRIGHT", df, "TOPRIGHT", -12, -52)
	rolesFS:SetJustifyH("LEFT")
	rolesFS:SetTextColor(0.72, 0.78, 0.88)
	df.rolesFS = rolesFS

	local msgBox = CreateFrame("Frame", nil, df)
	msgBox:SetPoint("TOPLEFT", df, "TOPLEFT", 12, -70)
	msgBox:SetPoint("BOTTOMRIGHT", df, "BOTTOMRIGHT", -12, 40)
	local mBg = msgBox:CreateTexture(nil, "BACKGROUND")
	mBg:SetAllPoints(msgBox)
	mBg:SetTexture(WHITE_TEX)
	mBg:SetVertexColor(0, 0, 0, 0.28)
	local mAccent = msgBox:CreateTexture(nil, "ARTWORK")
	mAccent:SetWidth(2)
	mAccent:SetPoint("TOPLEFT", 0, 0)
	mAccent:SetPoint("BOTTOMLEFT", 0, 0)
	mAccent:SetTexture(WHITE_TEX)
	mAccent:SetVertexColor(cr, cg, cb, 0.55)

	local fullMsg = msgBox:CreateFontString(nil, "OVERLAY")
	SetHUDFont(fullMsg, 11)
	fullMsg:SetPoint("TOPLEFT", msgBox, "TOPLEFT", 10, -8)
	fullMsg:SetPoint("BOTTOMRIGHT", msgBox, "BOTTOMRIGHT", -8, 8)
	fullMsg:SetJustifyH("LEFT")
	fullMsg:SetJustifyV("TOP")
	fullMsg:SetTextColor(0.92, 0.94, 0.97)
	df.fullMsg = fullMsg

	local btnWhisper = CreateMiniButton(df, 114, 22, "Whisper")
	btnWhisper:SetPoint("BOTTOMLEFT", df, "BOTTOMLEFT", 12, 10)
	btnWhisper._fill:SetVertexColor(0.16, 0.72, 0.38, 0.18)
	btnWhisper.label:SetTextColor(0.45, 0.96, 0.64)
	btnWhisper:SetScript("OnEnter", function(self)
		self._fill:SetVertexColor(0.16, 0.72, 0.38, 0.30)
		self.label:SetTextColor(0.70, 1, 0.80)
	end)
	btnWhisper:SetScript("OnLeave", function(self)
		self._fill:SetVertexColor(0.16, 0.72, 0.38, 0.18)
		self.label:SetTextColor(0.45, 0.96, 0.64)
	end)
	btnWhisper:SetScript("OnClick", function()
		if df.entry then
			RR:WhisperLeader(df.entry)
			df:Hide()
		end
	end)

	local btnChat = CreateMiniButton(df, 88, 22, "Custom /w")
	btnChat:SetPoint("LEFT", btnWhisper, "RIGHT", 6, 0)
	btnChat:SetScript("OnClick", function()
		if df.entry and ChatFrame_OpenChat then
			ChatFrame_OpenChat("/w " .. df.entry.leader .. " ")
		end
	end)

	local btnWho = CreateMiniButton(df, 56, 22, "/who")
	btnWho:SetPoint("LEFT", btnChat, "RIGHT", 6, 0)
	btnWho:SetScript("OnClick", function()
		if df.entry and SendWho then
			SendWho('n-"' .. df.entry.leader .. '"')
		end
	end)

	local btnRemove = CreateMiniButton(df, 64, 22, "Remove")
	btnRemove:SetPoint("BOTTOMRIGHT", df, "BOTTOMRIGHT", -12, 10)
	btnRemove.label:SetTextColor(0.92, 0.45, 0.45)
	btnRemove:SetScript("OnEnter", function(self)
		self._fill:SetVertexColor(0.85, 0.22, 0.24, 0.20)
		self.label:SetTextColor(1, 0.58, 0.58)
	end)
	btnRemove:SetScript("OnLeave", function(self)
		self._fill:SetVertexColor(1, 1, 1, 0.04)
		self.label:SetTextColor(0.92, 0.45, 0.45)
	end)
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
			RR:UpdateGrid(true)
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
		self:UpdateGrid(true)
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
driver:RegisterEvent("CHAT_MSG_WHISPER_INFORM")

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
	elseif event == "CHAT_MSG_WHISPER_INFORM" then
		if arg2 then
			local target = match(arg2, "^([^%-]+)") or arg2
			local key = lower(target)
			if RR.byLeader[key] then
				local now = GetTime()
				RR.whispered[key] = now
				RR:SortEntries(now)
				RR:UpdateGrid()
			end
		end
	end
end)

local ageAccum = 0
local hoverAccum = 0
driver:SetScript("OnUpdate", function(_, elapsed)
	if RR.pendingGridRefresh then
		hoverAccum = hoverAccum + elapsed
		if hoverAccum >= 0.15 then
			hoverAccum = 0
			if not RR:IsGridHoverFrozen() then
				RR:UpdateGrid(true)
			end
		end
	else
		hoverAccum = 0
	end

	ageAccum = ageAccum + elapsed
	if ageAccum < 1.0 then return end
	ageAccum = 0
	if not RR.paused and not RR:IsGridHoverFrozen() then
		RR:PruneExpired()
	end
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
