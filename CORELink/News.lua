-- CORELink/News.lua: CORE News, the guild's announcements: what is stored and who may change it.
-- An officer posts an announcement; every guildmate's client keeps a copy, shows it at login while it is
-- unread, and hands it on to guildmates who were offline (NewsSync.lua). The window is NewsUI.lua, the officer's
-- editor NewsEdit.lua, the login popup, reminders, minimap button and /corenews are NewsAlerts.lua.
-- Stored in CORENewsDB, shared by every character on the account and kept per guild:
--   CORENewsDB.guilds[guild] = { items = { id -> item }, read = { id -> rev read }, reminded = { id -> event },
--                                officers = { name -> { rank =, at = when the roster last showed them } },
--                                acked =, acks =, told = (NewsAck.lua) }
--   item = { id, rev, at, mod, author, by, title, body, event, important, wide, from, deleted }
-- wide: for the linked guilds too. from: the tag of the guild it came from, in a guild that received it
-- (NewsLink.lua); such an item is taken whoever made it, and kept apart from ours when counting to twenty.
-- rev counts edits; the higher rev wins everywhere. by is who made this rev and must be an officer on the
-- reader's own roster, or one the roster showed in the last 30 days and does not show now (offline, on a client
-- that lists only who is online), or the item is not taken. A deleted item stays as an empty marker so the
-- deletion spreads.
-- Provides NS.news, NS.LoadNews, NS.NewsStore, NS.NewsNow, NS.NewsAll, NS.NewsList, NS.NewsAccept, NS.NewsValid,
-- NS.NewsCanPost, NS.NewsPost, NS.NewsEdit, NS.NewsDelete, NS.NewsIsUnread, NS.NewsUnread, NS.NewsMarkRead,
-- NS.NewsMarkAllRead, NS.NewsPrune, NS.NewsRosterRead, NS.NewsIsOfficer, NS.NewsCleanTitle, NS.NewsCleanBody,
-- NS.NewsParseWhen, NS.NewsWhen.
local _, NS = ...
local MyName = NS.MyName

NS.NEWS_MAX_ITEMS = 20                  -- announcements kept per guild, deleted markers included
NS.NEWS_MAX_AGE = 90 * 86400            -- and none older than this
NS.NEWS_TITLE_MAX, NS.NEWS_BODY_MAX = 60, 800
local FUTURE = 300                      -- every client reads the server's clock: a later date is not a real one
local OFFICER_SECS = 30 * 86400         -- how long an officer the roster no longer shows is still taken for one
local MAX_OFFICERS = 60                 -- officers remembered per guild
local REV_JUMP = 100                    -- revisions past the copy we hold that we take from someone not its author
-- State for the window and for /cl report.
NS.news = { open = false, selected = nil, popups = 0, sent = 0, received = 0, taken = 0 }

function NS.NewsNow()
  return (GetServerTime and GetServerTime()) or (time and time()) or 0
end
local Now = NS.NewsNow

-- A test build saved a confirmation as the revision number alone; it is "rev.age" now (NewsAck.lua).
local function CopyOf(item, value)
  if type(value) == "string" then return value end
  return (item and value == item.rev) and (item.rev .. "." .. (item.mod - item.at)) or nil
end

function NS.LoadNews()
  CORENewsDB = CORENewsDB or {}
  CORENewsDB.guilds = CORENewsDB.guilds or {}
  if CORENewsDB.popup == nil then CORENewsDB.popup = true end
  for _, store in pairs(CORENewsDB.guilds) do
    for id, value in pairs(store.acked or {}) do store.acked[id] = CopyOf(store.items[id], value) end
    for id, names in pairs(store.acks or {}) do
      for name, value in pairs(names) do names[name] = CopyOf(store.items[id], value) end
    end
  end
end

-- This guild's announcements, or nil when not in a guild (or before the game says which).
function NS.NewsStore()
  local guild = IsInGuild() and GetGuildInfo("player")
  if not CORENewsDB or type(guild) ~= "string" or guild == "" then return nil end
  local store = CORENewsDB.guilds[guild]
  if not store then
    store = { items = {}, read = {}, reminded = {} }
    CORENewsDB.guilds[guild] = store
  end
  store.officers = store.officers or {}
  store.acked, store.acks, store.told = store.acked or {}, store.acks or {}, store.told or {}
  store.ok = store.ok or {}                    -- id -> { copy =, by = }: approved by our officer (NewsApprove.lua)
  return store
end

local function Changed()
  if NS.NewsRefresh then NS.NewsRefresh() end
end

---------------------------------------------------------------- text
-- Cut to a byte limit without leaving half a UTF-8 character.
local function Cut(s, limit)
  if #s <= limit then return s end
  s = s:sub(1, limit)
  if s:byte(-1) >= 128 then s = s:gsub("[\192-\255][\128-\191]*$", "") end
  return s
end

local function Trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- A title: one line, no | (the chat frame's code character), no ~ (the packet separator).
function NS.NewsCleanTitle(s)
  if type(s) ~= "string" then return "" end
  return Cut(Trim((s:gsub("[~|%z\1-\31\127]", ""))), NS.NEWS_TITLE_MAX)
end

-- A body: line breaks stay, | and the other control characters go.
function NS.NewsCleanBody(s)
  if type(s) ~= "string" then return "" end
  s = s:gsub("\r\n?", "\n"):gsub("[|%z\1-\9\11-\31\127]", "")
  return Cut(Trim(s), NS.NEWS_BODY_MAX)
end

---------------------------------------------------------------- officers the roster does not show
local function Cutoff() return (NS.db and NS.db.officerRank) or 1 end

-- Roster.lua read the roster: rankOf is name -> rank for everyone it showed. Officers are remembered, so an
-- announcement by one who is offline is still taken where the roster lists only who is online. Forgotten:
-- whoever the roster shows below the cutoff, whoever has been missing for 30 days, and, when the read
-- covered offline members too (listsEveryone), whoever is missing from it: they left the guild.
function NS.NewsRosterRead(rankOf, listsEveryone)
  local store = NS.NewsStore()
  if not store then return end
  local known, now, cutoff, count = store.officers, Now(), Cutoff(), 0
  for name, seen in pairs(known) do
    local rank = rankOf[name]
    local gone = rank == nil and (listsEveryone or now - seen.at > OFFICER_SECS)
    if gone or (rank ~= nil and rank > cutoff) then known[name] = nil else count = count + 1 end
  end
  for name, rank in pairs(rankOf) do
    if rank <= cutoff and (known[name] or count < MAX_OFFICERS) then
      if not known[name] then count = count + 1 end
      known[name] = { rank = rank, at = now }
    end
  end
end

-- May this name's announcements be taken? An officer on the roster, or a remembered one the roster does not
-- show. Someone the roster shows below the cutoff is not, whatever was remembered.
function NS.NewsIsOfficer(name)
  if NS.IsOfficer(name) then return true end
  local store = NS.NewsStore()
  local seen = store and store.officers[name]
  if not seen or NS.IsGuildmate(name) then return false end
  return seen.rank <= Cutoff() and Now() - seen.at <= OFFICER_SECS
end

---------------------------------------------------------------- rules
local function IsTime(v)
  return type(v) == "number" and v == math.floor(v) and v > 0 and v < 4294967296
end

local function ValidStamps(item, now)
  if not IsTime(item.at) or not IsTime(item.mod) then return false end
  if item.at > now + FUTURE or item.mod > now + FUTURE or item.mod < item.at then return false end
  if now - item.at > NS.NEWS_MAX_AGE then return false end
  return item.event == nil or IsTime(item.event)
end

-- Well-formed, not from the future and not too old. Says nothing about who sent it.
function NS.NewsValid(item)
  if type(item) ~= "table" or type(item.id) ~= "string" or not item.id:match("^%x%x%x%x%x%x%x%x$") then
    return false
  end
  local rev = item.rev
  if type(rev) ~= "number" or rev < 1 or rev > 9999 or rev ~= math.floor(rev) then return false end
  if not ValidStamps(item, Now()) then return false end
  if not NS.ValidName(item.author) or not NS.ValidName(item.by) then return false end
  local from = item.from
  if from ~= nil and (type(from) ~= "string" or #from > 8 or from == "" or NS.Clean(from) ~= from) then return false end
  if item.via ~= nil and (not from or not NS.ValidName(item.via)) then return false end
  if item.deleted then return true end
  local title, body = item.title, item.body
  return type(title) == "string" and title ~= "" and #title <= NS.NEWS_TITLE_MAX
    and type(body) == "string" and #body <= NS.NEWS_BODY_MAX
end

local function Newer(item, old)
  if item.rev ~= old.rev then return item.rev > old.rev end
  return item.mod > old.mod
end

-- Every stored item, deleted markers included, newest first. The order is the same on every client.
function NS.NewsAll()
  local store, all = NS.NewsStore(), {}
  if not store then return all end
  for _, item in pairs(store.items) do all[#all + 1] = item end
  table.sort(all, function(a, b)
    if a.at ~= b.at then return a.at > b.at end
    return a.id > b.id
  end)
  return all
end

-- Keep the newest NEWS_MAX_ITEMS of our own and of each other guild, so that none crowds out another, at
-- most three times that from other guilds together, and nothing older than NEWS_MAX_AGE.
local function Prune(store)
  local now, count, theirs, max = Now(), {}, 0, NS.NEWS_MAX_ITEMS
  for _, item in ipairs(NS.NewsAll()) do
    local kind = item.from or ""
    count[kind] = (count[kind] or 0) + 1
    if item.from then theirs = theirs + 1 end
    if count[kind] > max or theirs > 3 * max or now - item.at > NS.NEWS_MAX_AGE then
      store.items[item.id], store.read[item.id], store.reminded[item.id] = nil, nil, nil
      store.acked[item.id], store.acks[item.id], store.told[item.id] = nil, nil, nil
      store.ok[item.id] = nil
    end
  end
end

-- Drop what is too old or beyond the newest twenty. At login and every ten minutes, and whenever an item is taken.
function NS.NewsPrune()
  local store = NS.NewsStore()
  if not store then return end
  local before = #NS.NewsAll()
  Prune(store)
  if #NS.NewsAll() ~= before then Changed() end
end

-- Take an item, ours or a guildmate's, if it is valid, made by an officer on our roster, and newer than what
-- we hold. True when it was stored. sender: the guildmate who delivered it, nil for our own. A revision far
-- past the copy we hold is taken only from its author: a number nobody could top would freeze the item.
function NS.NewsAccept(item, sender)
  local store = NS.NewsStore()
  if not store or not NS.NewsValid(item) or not NS.NewsTrusted(item) then return false end
  local old = store.items[item.id]
  if old and (not Newer(item, old) or old.from ~= item.from) then return false end   -- a guild changes only its own
  if old and sender and sender ~= item.by and item.rev > old.rev + REV_JUMP then return false end
  store.items[item.id] = item
  Prune(store)
  if store.items[item.id] ~= item then return false end
  if item.deleted then
    store.read[item.id], store.reminded[item.id] = nil, nil
    store.acked[item.id], store.acks[item.id], store.told[item.id] = nil, nil, nil
  end
  if NS.news.selected == item.id and item.deleted then NS.news.selected = nil end
  Changed()
  return true
end

---------------------------------------------------------------- reading
-- The announcements to show: not deleted, newest first. Another guild's shows once an officer of ours
-- approved it; until then only officers see it (NewsApprove.lua).
function NS.NewsList()
  local list = {}
  for _, item in ipairs(NS.NewsAll()) do
    if not item.deleted and NS.NewsVisible(item) then list[#list + 1] = item end
  end
  return list
end

function NS.NewsIsUnread(item)
  local store = NS.NewsStore()
  return store ~= nil and not item.deleted and (store.read[item.id] or 0) < item.rev and NS.NewsVisible(item)
end

function NS.NewsUnread()
  local n = 0
  for _, item in ipairs(NS.NewsList()) do
    if NS.NewsIsUnread(item) then n = n + 1 end
  end
  return n
end

function NS.NewsMarkRead(id)
  local store = NS.NewsStore()
  local item = store and store.items[id]
  if not item or (store.read[id] or 0) >= item.rev then return end
  store.read[id] = item.rev
  Changed()
end

function NS.NewsMarkAllRead()
  local store = NS.NewsStore()
  if not store then return end
  for _, item in ipairs(NS.NewsList()) do store.read[item.id] = item.rev end
  Changed()
end

---------------------------------------------------------------- writing (officers)
function NS.NewsCanPost()
  return NS.NewsStore() ~= nil and NS.IsOfficer(MyName())
end

local REFUSED = "only officers can change announcements (rank at or above the guild's officer rank)."

-- Store our own new revision, mark it read (and confirmed, if it is important), and send it to the guild.
-- Returns the id, or nil and why not.
local function Publish(item)
  if not NS.NewsAccept(item) then return nil, "the announcement could not be saved." end
  NS.NewsStore().read[item.id] = item.rev
  NS.NewsBroadcast(item)
  if item.important then NS.NewsAcknowledge(item.id) end
  if item.wide then NS.NewsLinkSoon() end
  Changed()
  return item.id
end

-- event: a time (seconds since 1970) for an announcement with a date, or nil. important: members must
-- confirm they read it. wide: for the linked guilds too.
function NS.NewsPost(title, body, event, important, wide)
  if not NS.NewsCanPost() then return nil, REFUSED end
  title, body = NS.NewsCleanTitle(title), NS.NewsCleanBody(body)
  if title == "" then return nil, "an announcement needs a title." end
  local now, me = Now(), MyName()
  return Publish({ id = NS.Hash(me .. now .. title), rev = 1, at = now, mod = now, author = me, by = me,
    title = title, body = body, event = event, important = important and true or nil,
    wide = wide and true or nil })
end

local FOREIGN = "that announcement belongs to another guild; only its officers can change it."

function NS.NewsEdit(id, title, body, event, important, wide)
  if not NS.NewsCanPost() then return nil, REFUSED end
  local old = NS.NewsStore().items[id]
  if not old or old.deleted then return nil, "that announcement no longer exists." end
  if old.from then return nil, FOREIGN end
  title, body = NS.NewsCleanTitle(title), NS.NewsCleanBody(body)
  if title == "" then return nil, "an announcement needs a title." end
  return Publish({ id = id, rev = old.rev + 1, at = old.at, mod = math.max(Now(), old.mod + 1),
    author = old.author, by = MyName(), title = title, body = body, event = event,
    important = important and true or nil, wide = (wide or old.wide) and true or nil })
end

function NS.NewsDelete(id)
  if not NS.NewsCanPost() then return nil, REFUSED end
  local old = NS.NewsStore().items[id]
  if not old or old.deleted then return nil, "that announcement no longer exists." end
  if old.from then return nil, FOREIGN end
  return Publish({ id = id, rev = old.rev + 1, at = old.at, mod = math.max(Now(), old.mod + 1),
    author = old.author, by = MyName(), title = "", body = "", deleted = true, wide = old.wide })
end

---------------------------------------------------------------- dates
local WHEN_HELP = "use a date like 2027-01-15 and a time like 20:30 (your local time), or leave both empty."

-- "2027-01-15", "20:30" in the player's local time -> seconds since 1970. Both empty: nil, no error.
function NS.NewsParseWhen(dateText, timeText)
  dateText, timeText = Trim(dateText or ""), Trim(timeText or "")
  if dateText == "" and timeText == "" then return nil end
  local y, m, d = dateText:match("^(%d%d%d%d)%-(%d%d?)%-(%d%d?)$")
  local hh, mm = timeText:match("^(%d%d?):(%d%d)$")
  y, m, d, hh, mm = tonumber(y), tonumber(m), tonumber(d), tonumber(hh), tonumber(mm)
  if not y or not hh or m < 1 or m > 12 or d < 1 or d > 31 or hh > 23 or mm > 59 or not time then
    return nil, WHEN_HELP
  end
  local when = time({ year = y, month = m, day = d, hour = hh, min = mm, sec = 0 })
  if not when or when <= Now() then return nil, "that date and time have already passed." end
  return when
end

-- A time in the reader's local time: "Fri 15 Jan, 20:30". fmt picks another form.
function NS.NewsWhen(when, fmt)
  return date and date(fmt or "%a %d %b, %H:%M", when) or tostring(when)
end
