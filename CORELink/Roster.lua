-- CORELink/Roster.lua: our own guild's members and the guild addon channel.
-- The roster (ranks, guids, our own full name), officer rank labels, nickname sharing, presence (who in the
-- guild runs the addon, which elects the courier), and the dispatcher for packets on the guild addon channel
-- (NICK, NCLASS, NREQ, PRESENT here; LINE registers from Relay.lua). Guild addon messages cross realms. PRESENT carries
-- the sender's version, which is how a client learns that a newer release exists: addons cannot reach the web.
-- Provides NS.RefreshRoster, NS.LearnMyNameFromRoster, NS.IsGuildmate, NS.OfficerRankName, NS.IsOfficer, NS.ClassOf,
-- NS.SendGuildAddon, NS.BroadcastNick, NS.SendPresence, NS.IsAddonUser, NS.OnGuildAddon, NS.addonUsers,
-- NS.IsNewerVersion, NS.newest.
local _, NS = ...
local Locked, IsMe, MyName, SEP = NS.Locked, NS.IsMe, NS.MyName, NS.SEP
local issecret = NS.issecret

local rankNameOf = {}   -- guild member name -> rank name
local rankOf = {}       -- guild member name -> rank index (0 = guild master)
local rosterGuid = {}   -- guild member guid -> name (to recognise guildmates' community posts)
NS.addonUsers = {}      -- guildmate -> last time a CORELink guild message came from them
NS.ADDON_USER_SECS = 900
local lastNameLookup = -100

function NS.ClassOf(author, guid)
  if guid and not issecret(guid) and GetPlayerInfoByGUID then
    local ok, _, class = pcall(GetPlayerInfoByGUID, guid)
    if ok and type(class) == "string" then return class end
  end
  if IsMe(author, guid) then
    local _, class = UnitClass("player")
    return class or ""
  end
  return ""
end

-- Forget the saved nicknames of members who left the guild. Only called after a complete roster read, and a
-- name must stay missing for ten minutes of such reads (the roster can lag behind someone who just joined).
-- Our own nickname stays: it may be saved under the short name until the roster teaches us the full one.
local goneSince = {}    -- nickname holder missing from the roster -> when a complete read first missed them
local PRUNE_AFTER = 600
local function PruneNicks()
  local nicks = NS.db and NS.db.nicks
  if not nicks then return end
  local now, short = GetTime(), UnitName("player")
  for name in pairs(goneSince) do
    if rankOf[name] ~= nil or not nicks[name] then goneSince[name] = nil end
  end
  for name in pairs(nicks) do
    if rankOf[name] == nil and name ~= short then
      goneSince[name] = goneSince[name] or now
      if now - goneSince[name] >= PRUNE_AFTER then nicks[name], goneSince[name] = nil, nil end
    end
  end
  local classes = NS.db.nickClasses or {}
  for name in pairs(classes) do
    if not nicks[name] then classes[name] = nil end   -- a colour is only drawn on a nickname
  end
end

-- Read the roster: ranks, guids, and our own full name when our GUID is in it. False when it was empty.
-- News.lua is told what was read, and whether the read plainly covers offline members too (it was complete
-- and named one): it remembers the officers, in case this client lists only who is online.
function NS.RefreshRoster()
  if not IsInGuild() then return false end
  local n = GetNumGuildMembers() or 0
  if n == 0 then return false end
  wipe(rankOf); wipe(rankNameOf)
  local read, sawOffline = 0, false
  for i = 1, n do
    local name, rankName, rankIndex, _, _, _, _, _, online, _, _, _, _, _, _, _, guid = GetGuildRosterInfo(i)
    if not name then break end
    read = read + 1
    if online == false then sawOffline = true end
    name = Ambiguate(name, "none")
    rankOf[name] = rankIndex
    rankNameOf[name] = rankName
    if guid and not issecret(guid) then rosterGuid[guid] = name end
    if NS.me.guid and guid and not issecret(guid) and guid == NS.me.guid then NS.LearnMyName(name) end
  end
  if read == n then PruneNicks() end   -- a roster that stopped short says nothing about who left
  if NS.NewsRosterRead then NS.NewsRosterRead(rankOf, read == n and sawOffline) end
  return true
end

-- Called by NS.MyName while our full name is unknown: look ourselves up by GUID, at most every 5 seconds.
function NS.LearnMyNameFromRoster()
  if GetTime() - lastNameLookup < 5 then return end
  lastNameLookup = GetTime()
  NS.RefreshRoster()
end

function NS.RosterLoaded() return next(rankOf) ~= nil end

function NS.IsGuildmate(name, guid)
  if guid and rosterGuid[guid] then return true end
  return name ~= nil and rankOf[name] ~= nil
end

-- The author's guild rank name if they are at or above the officer cutoff, otherwise nil.
function NS.OfficerRankName(author)
  local db = NS.db
  if not db or db.officer == false then return nil end
  local rank, rankName
  if IsMe(author) then
    local _, rn, r = GetGuildInfo("player")
    rank, rankName = r, rn
  else
    rank, rankName = rankOf[author], rankNameOf[author]
  end
  if rank == nil or rank > (db.officerRank or 1) then return nil end
  rankName = (type(rankName) == "string" and rankName ~= "") and rankName or "Officer"
  return (rankName:gsub("[~|]", "")):sub(1, 20)
end

-- At or above the officer cutoff by guild rank, whatever the display settings say. Someone who is not on
-- the roster is not an officer.
function NS.IsOfficer(name)
  local rank = rankOf[name]
  if IsMe(name) then
    local _, _, mine = GetGuildInfo("player")
    rank = mine
  end
  return type(rank) == "number" and rank <= ((NS.db and NS.db.officerRank) or 1)
end

---------------------------------------------------------------- guild addon channel
function NS.SendGuildAddon(text)
  if not IsInGuild() or Locked() then return end
  if C_ChatInfo and C_ChatInfo.SendAddonMessage then
    pcall(C_ChatInfo.SendAddonMessage, NS.PREFIX, text, "GUILD")
  end
end
local SendGuildAddon = NS.SendGuildAddon

-- NICK is frozen (0.2.2 reads it), so the nickname's colour follows in its own packet, NCLASS, when there is one.
-- A NICK clears the colour on receivers, so a nickname without a class needs no second packet.
function NS.BroadcastNick()
  local db, me = NS.db, MyName()
  SendGuildAddon("NICK" .. SEP .. (db.nicks[me] or ""))
  local class = db.nicks[me] and db.nickClasses[me]
  if class then SendGuildAddon("NCLASS" .. SEP .. class) end
end

-- PRESENT~<version>: I run the addon. Sent at login and every two minutes; it is what elects the courier.
function NS.SendPresence()
  if not NS.db or not NS.db.enabled then return end
  SendGuildAddon("PRESENT" .. SEP .. NS.Version())
end

-- A guildmate who sent a CORELink guild message within the window (or ourselves).
function NS.IsAddonUser(name, withinSecs)
  if IsMe(name) then return true end
  local t = NS.addonUsers[name]
  return t ~= nil and GetTime() - t <= (withinSecs or NS.ADDON_USER_SECS)
end

---------------------------------------------------------------- newer version
NS.newest = nil         -- the newest release a guildmate reported this session, when it is newer than ours
local notNewer          -- the last reported version that was not: the usual PRESENT, skipped with a compare
local announced = false -- one notice per session
local ANNOUNCE_WAIT = 15   -- seconds, so the line does not drown in the login messages

-- "0.3.0" -> 0, 3, 0. nil for anything else: a dev checkout, a release candidate ("0.3.0-rc1"), or text a
-- guildmate's client made up.
local function ParseVersion(v)
  if type(v) ~= "string" or #v > 20 then return nil end
  local major, minor, patch = v:match("^(%d+)%.(%d+)%.(%d+)$")
  return tonumber(major), tonumber(minor), tonumber(patch)
end

-- True when a guildmate's version a is a later release than our version b. Only releases are announced: a
-- candidate reported by a guildmate compares as not newer. When we run a candidate ourselves ("0.3.0-rc2"),
-- its own release counts as newer, so a tester left on a candidate still hears that the release is out.
function NS.IsNewerVersion(a, b)
  local base = type(b) == "string" and #b <= 20 and b:match("^(.-)%-rc%d+$")
  local a1, a2, a3 = ParseVersion(a)
  local b1, b2, b3 = ParseVersion(base or b)
  if not a1 or not b1 then return false end
  if a1 ~= b1 then return a1 > b1 end
  if a2 ~= b2 then return a2 > b2 end
  if a3 ~= b3 then return a3 > b3 end
  return base ~= nil
end

-- One chat line per session, and not for a version an earlier session already announced (db.updateTold).
local function Announce(version, sender)
  local db = NS.db
  if announced or db.updateTold == version then return end
  announced, db.updateTold = true, version
  local mine = NS.Version()
  C_Timer.After(ANNOUNCE_WAIT, function()
    NS.Print(sender .. " runs CORELink " .. version .. ", newer than your " .. mine
      .. ". Check CurseForge, or wherever you installed it, for the update.")
  end)
end

-- PRESENT~<version>: the dispatcher noted the sender as an addon user. A version newer than ours is kept for
-- /cl report and announced. The line names the guildmate instead of claiming a release: candidates built
-- before they carried their number ("0.3.0" for rc1) look like releases.
NS.guildPackets.PRESENT = function(rest, sender)
  local db = NS.db
  if rest == notNewer or rest == NS.newest or not db or not db.enabled then return end
  if not NS.IsNewerVersion(rest, NS.newest or NS.Version()) then notNewer = rest return end
  NS.newest = rest
  NS.Debug("%s runs CORELink %s, newer than ours", sender, rest)
  Announce(rest, sender)
end

-- NICK~<name>: a guildmate's nickname (empty clears it). It also clears the nickname's colour: a client with a
-- colour sends NCLASS right after, one without (0.2.2) never will.
NS.guildPackets.NICK = function(rest, sender)
  local n = NS.CleanNick(rest)
  NS.db.nicks[sender] = (n ~= "") and n or nil
  NS.db.nickClasses[sender] = nil
end

-- NCLASS~<CLASS>: the class token whose colour a guildmate's nickname is drawn in. Anything but a token's
-- capital letters clears it; an unknown token is kept and drawn uncoloured.
NS.guildPackets.NCLASS = function(rest, sender)
  local class = rest:match("^%u+$")
  NS.db.nickClasses[sender] = (class and #class <= 20) and class or nil
end

-- NREQ: a guildmate asks everyone to re-send their nickname.
NS.guildPackets.NREQ = function(_, sender)
  if not IsMe(sender) and NS.db.nicks[MyName()] then
    C_Timer.After(1 + math.random() * 6, NS.BroadcastNick)
  end
end

-- A packet on the guild addon channel: note the sender as an addon user, then hand it to its handler.
function NS.OnGuildAddon(text, sender)
  if issecret(text) or issecret(sender) or type(text) ~= "string" or type(sender) ~= "string" then return end
  if not NS.db then return end               -- the handlers read settings
  sender = Ambiguate(sender, "none")
  NS.addonUsers[sender] = GetTime()
  local cmd, rest = text:match("^(%a+)" .. SEP .. "?(.*)$")
  local handler = cmd and NS.guildPackets[cmd]
  if handler then handler(rest, sender) end
end

---------------------------------------------------------------- events
local lastRead = 0
NS.events.GUILD_ROSTER_UPDATE = function()
  if GetTime() - lastRead > 5 then
    if NS.RefreshRoster() then lastRead = GetTime() end   -- an empty roster does not use up the throttle
    NS.ReadGuildInfo()
  end
end

C_Timer.NewTicker(120, NS.SendPresence)
