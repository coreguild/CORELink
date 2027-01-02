-- CORELink/NewsSync.lua: announcements on the guild addon channel.
-- Two packet kinds, both new (a release that does not know them ignores them):
--   NEWSITEM~id~rev~part~parts~<piece>     one piece of an announcement; the pieces joined are
--                                          author~by~at~mod~event~flags~title~body (body: \n and \\ escaped;
--                                          flags: D deleted, I important, W for linked
--                                          guilds too, then "@TAG" or "@TAG Name" in a guild that
--                                          received it from TAG, whispered across by Name)
--   NEWSHAVE~floor~ceil~id.rev.age,...     what the sender holds, newest first. age is mod - at, which tells
--                                          two copies with the same rev apart. A list too long for one message
--                                          is sent as several, each covering the announcements dated after
--                                          floor and before ceil (0: no limit); the last floor is 0 unless
--                                          the sender's store is full.
-- An officer's post goes out as NEWSITEM at once. Every client sends NEWSHAVE at login and every ten minutes
-- unless a guildmate just sent the same list. Whoever holds something the sender lacks sends it after a random
-- wait, unless a guildmate began sending it meanwhile; whoever lacks something the sender holds answers with
-- its own list. Messages leave one a second from a queue. Provides NS.NewsBroadcast, NS.NewsSendHave,
-- NS.NewsPack, NS.NewsUnpack, NS.NewsPieces, NS.NewsDigests, NS.NewsSend, NS.NewsSyncCounts.
local _, NS = ...
local SEP, IsMe = NS.SEP, NS.IsMe

local PIECE = 190           -- bytes of an announcement in one message
local LIST = 200            -- bytes of entries in one NEWSHAVE
local MAX_PARTS = 12
local MAX_QUEUE, MAX_PARTIAL, MAX_NOTED = 150, 30, 200
local queue = {}            -- { text =, id =, rev =, auto =, first =, since = } waiting to be sent
local partial = {}          -- sender~id~rev -> { n =, got =, parts =, t = } while pieces arrive
local lastHeard = {}        -- id -> { rev =, t = }: the last piece of it a guildmate sent
local pushedAt = {}         -- id.rev -> when we last queued it for a guildmate who lacked it
local asked = {}            -- id -> the copy we already answered a list for: asked once, not every ten minutes
local sameAt = {}           -- one of our lists -> when a guildmate last sent exactly that
local lastHave = -1000

local function CountKeys(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

---------------------------------------------------------------- one announcement as text
local function Escape(s) return (s:gsub("\\", "\\\\"):gsub("\n", "\\n")) end
local function Unescape(s)
  return (s:gsub("\\(.)", function(c) return c == "n" and "\n" or c end))
end

function NS.NewsPack(item)
  return table.concat({ item.author, item.by, item.at, item.mod, item.event or "",
    (item.deleted and "D" or "") .. (item.important and "I" or "") .. (item.wide and "W" or "")
      .. (item.from and ("@" .. item.from .. (item.via and (" " .. item.via) or "")) or ""),
    item.title or "", Escape(item.body or "") }, SEP)
end

-- The item a guildmate sent, cleaned; nil when the fields are not all there. NS.NewsAccept judges it.
function NS.NewsUnpack(id, rev, payload)
  local author, by, at, mod, event, flags, title, body = NS.Split(payload, 8)
  if not body then return nil end
  local letters, from = flags:match("^(%u*)(.*)$")
  local via                                                 -- after the letters: nothing, @TAG or "@TAG Name"
  if from ~= "" then from, via = from:match("^@(%S+) ?(.*)$") end
  if not from then return nil end
  local deleted = letters:find("D", 1, true) ~= nil
  return { id = id, rev = rev, author = NS.CleanField(author), by = NS.CleanField(by),
    at = tonumber(at), mod = tonumber(mod), event = (not deleted) and tonumber(event) or nil,
    deleted = deleted or nil, important = (not deleted and letters:find("I", 1, true) ~= nil) or nil,
    wide = letters:find("W", 1, true) ~= nil or nil, from = from ~= "" and from or nil,
    via = (via and NS.ValidName(via)) and via or nil,
    title = deleted and "" or NS.NewsCleanTitle(title),
    body = deleted and "" or NS.NewsCleanBody(Unescape(body)) }
end

-- Cut into pieces of at most PIECE bytes, never inside a UTF-8 character.
local function Pieces(payload)
  local out, pos = {}, 1
  while pos <= #payload do
    local stop = math.min(pos + PIECE - 1, #payload)
    while stop < #payload and stop > pos do
      local nextByte = payload:byte(stop + 1)
      if nextByte < 128 or nextByte >= 192 then break end
      stop = stop - 1
    end
    out[#out + 1] = payload:sub(pos, stop)
    pos = stop + 1
  end
  return out
end

NS.NewsPieces = Pieces

---------------------------------------------------------------- the queue
local function Unqueue(id, rev, autoOnly)
  for i = #queue, 1, -1 do
    local entry = queue[i]
    if entry.id == id and entry.rev <= rev and (entry.auto or not autoOnly) then table.remove(queue, i) end
  end
end

-- auto: sent for a guildmate who lacked it, since the moment their list arrived.
local function Enqueue(item, auto, since)
  if #queue >= MAX_QUEUE then return end
  local pieces = Pieces(NS.NewsPack(item))
  for i, piece in ipairs(pieces) do
    queue[#queue + 1] = { id = item.id, rev = item.rev, auto = auto, first = i == 1, since = since,
      text = table.concat({ "NEWSITEM", item.id, item.rev, i, #pieces, piece }, SEP) }
  end
end

-- Any other packet of the announcements (NewsAck.lua), through the same queue.
function NS.NewsSend(text)
  if #queue < MAX_QUEUE then queue[#queue + 1] = { text = text } end
end

-- Our own new revision: it replaces whatever older one was still waiting.
function NS.NewsBroadcast(item)
  Unqueue(item.id, item.rev, false)
  Enqueue(item, false)
end

-- Did a guildmate send a piece of this announcement, at this revision or later, since that moment?
local function HeardSince(id, rev, since)
  local h = lastHeard[id]
  return h ~= nil and h.rev >= rev and h.t >= since
end

-- Once a second: send one message, and forget pieces whose rest never came. An announcement we were about
-- to hand on is dropped whole if a guildmate began sending it first; once its first piece left, it is finished.
local function Drain()
  local now = GetTime()
  for key, p in pairs(partial) do
    if now - p.t > 60 then partial[key] = nil end
  end
  if #queue == 0 or NS.Locked() or not IsInGuild() then return end
  local entry = table.remove(queue, 1)
  if entry.auto and entry.first and HeardSince(entry.id, entry.rev, entry.since) then
    return Unqueue(entry.id, entry.rev, true)
  end
  NS.news.sent = NS.news.sent + 1
  NS.SendGuildAddon(entry.text)
end
C_Timer.NewTicker(1, Drain)

---------------------------------------------------------------- what we hold
local function Age(item) return item.mod - item.at end

-- How far back our store goes: the date of the oldest announcement when it is full, else 0. Ours and other
-- guilds' are counted apart (News.lua), so it is full when every kind we hold is.
local function Floor(all)
  local ours, theirs = 0, 0
  for _, item in ipairs(all) do
    if item.from then theirs = theirs + 1 else ours = ours + 1 end
  end
  local max = NS.NEWS_MAX_ITEMS
  if #all == 0 or (ours > 0 and ours < max) or (theirs > 0 and theirs < max) then return 0 end
  return all[#all].at
end

-- Our lists, "floor~ceil~id.rev.age,...": every item newest first, in as many messages as it takes.
function NS.NewsDigests()
  if not NS.NewsStore() then return nil end
  local all, out, entries, len, ceil = NS.NewsAll(), {}, {}, 0, 0
  for i, item in ipairs(all) do
    local entry = item.id .. "." .. item.rev .. "." .. Age(item)
    if len + #entry + 1 > LIST then
      local floor = all[i - 1].at
      out[#out + 1] = floor .. SEP .. ceil .. SEP .. table.concat(entries, ",")
      entries, len, ceil = {}, 0, floor
    end
    entries[#entries + 1] = entry
    len = len + #entry + 1
  end
  local floor = Floor(all)
  out[#out + 1] = floor .. SEP .. ceil .. SEP .. table.concat(entries, ",")
  return out
end

-- True when a guildmate sent every one of our lists in the last nine minutes: ours would say nothing new.
local function JustSaid(digests, now)
  local kept = {}
  for _, digest in ipairs(digests) do kept[digest] = sameAt[digest] end
  sameAt = kept
  for _, digest in ipairs(digests) do
    if not kept[digest] or now - kept[digest] >= 540 then return false end
  end
  return true
end

-- force: the login list and the answer to a guildmate who holds more.
function NS.NewsSendHave(force)
  local digests = NS.NewsDigests()
  if not digests or not NS.db or not NS.db.enabled or not NS.RosterLoaded() then return end
  local now = GetTime()
  if now - lastHave < 30 or (JustSaid(digests, now) and not force) then return end
  lastHave = now
  for _, digest in ipairs(digests) do
    if #queue < MAX_QUEUE then queue[#queue + 1] = { text = "NEWSHAVE" .. SEP .. digest } end
  end
end

-- heard, asked and pushedAt are keyed by ids guildmates name, so they are emptied before they can grow large.
local function Forget()
  local now = GetTime()
  for key, t in pairs(pushedAt) do
    if now - t > 60 then pushedAt[key] = nil end
  end
  for id, h in pairs(lastHeard) do
    if now - h.t > 120 then lastHeard[id] = nil end
  end
  if CountKeys(asked) > MAX_NOTED then wipe(asked) end
end

C_Timer.NewTicker(600, function()
  Forget()
  NS.NewsPrune()
  NS.NewsSendHave(false)
end)

-- For /cl report: how much the sync is holding.
function NS.NewsSyncCounts()
  return #queue, CountKeys(partial), CountKeys(lastHeard) + CountKeys(asked) + CountKeys(pushedAt)
end

-- Queue what a guildmate lacked, unless someone began sending it while we waited, or we just did. Nothing
-- the reader would refuse is sent: too old, or by someone who is no longer an officer.
local function PushUnheard(items, since)
  local store, now = NS.NewsStore(), GetTime()
  if not store or not NS.db.enabled then return end
  for _, item in ipairs(items) do
    local key = item.id .. "." .. item.rev
    local fresh = store.items[item.id] == item and not HeardSince(item.id, item.rev, since)
    if fresh and now - (pushedAt[key] or -1000) > 60 and NS.NewsValid(item) and NS.NewsTrusted(item) then
      pushedAt[key] = now
      Enqueue(item, true, since)
    end
  end
end

-- Is the copy (rev, age) newer than the other? The same order NS.NewsAccept uses.
local function Ahead(rev, age, otherRev, otherAge)
  if rev ~= otherRev then return rev > otherRev end
  return age > otherAge
end

-- What of ours the sender lacks (to send), and whether they hold something we lack (to ask for, once).
local function Compare(theirs, floor, ceil)
  local store, push, behind = NS.NewsStore(), {}, false
  for _, item in ipairs(NS.NewsAll()) do
    local t = theirs[item.id]
    if t then
      if Ahead(item.rev, Age(item), t.rev, t.age) then push[#push + 1] = item end
    elseif item.at > floor and (ceil == 0 or item.at < ceil) then
      push[#push + 1] = item
    end
  end
  for id, t in pairs(theirs) do
    local mine, copy = store.items[id], t.rev .. "." .. t.age
    if (not mine or Ahead(t.rev, t.age, mine.rev, Age(mine))) and asked[id] ~= copy then
      asked[id] = copy
      behind = true
    end
  end
  return push, behind
end

NS.guildPackets.NEWSHAVE = function(rest, sender)
  if IsMe(sender) or not NS.NewsStore() or not NS.RosterLoaded() or #rest > 250 then return end
  local now = GetTime()
  for _, digest in ipairs(NS.NewsDigests()) do
    if rest == digest then sameAt[digest] = now return end
  end
  local floorText, ceilText, list = NS.Split(rest, 3)
  local floor, ceil = tonumber(floorText), tonumber(ceilText)
  if not floor or not ceil then return end
  local theirs = {}
  for id, rev, age in list:gmatch("(%x%x%x%x%x%x%x%x)%.(%d+)%.(%d+)") do
    theirs[id] = { rev = tonumber(rev), age = tonumber(age) }
  end
  local push, behind = Compare(theirs, floor, ceil)
  if #push > 0 then C_Timer.After(1 + math.random() * 9, function() PushUnheard(push, now) end) end
  if behind then C_Timer.After(1 + math.random() * 5, function() NS.NewsSendHave(true) end) end
end

---------------------------------------------------------------- an announcement arrives
local function Complete(id, rev, payload, sender)
  NS.news.received = NS.news.received + 1
  local item = NS.NewsUnpack(id, rev, payload)
  if not item or not NS.NewsAccept(item, sender) then
    NS.Debug("news %s.%d from %s not taken", id, rev, sender)
    return
  end
  NS.news.taken = NS.news.taken + 1
  NS.Debug("news %s.%d from %s taken%s", id, rev, sender, item.deleted and " (a deletion)" or "")
  if item.wide and not item.from and NS.NewsLinkSoon then NS.NewsLinkSoon() end   -- the courier offers it
  if item.important and NS.NewsAckTell then NS.NewsAckTell() end   -- guildmates send who confirmed it
  if NS.NewsArrived then NS.NewsArrived(item) end
end

-- NEWSITEM~id~rev~part~parts~<piece>
NS.guildPackets.NEWSITEM = function(rest, sender)
  if IsMe(sender) then return end
  local id, rev, i, n, piece = NS.Split(rest, 5)
  rev, i, n = tonumber(rev), tonumber(i), tonumber(n)
  if not piece or not rev or not i or not n or not id:match("^%x%x%x%x%x%x%x%x$") then return end
  if n < 1 or n > MAX_PARTS or i < 1 or i > n or i ~= math.floor(i) or rev ~= math.floor(rev) then return end
  if CountKeys(lastHeard) < MAX_NOTED or lastHeard[id] then lastHeard[id] = { rev = rev, t = GetTime() } end
  local key = sender .. SEP .. id .. SEP .. rev
  local p = partial[key]
  if not p or p.n ~= n then
    if CountKeys(partial) >= MAX_PARTIAL then return end
    p = { n = n, got = 0, parts = {}, t = GetTime() }
    partial[key] = p
  end
  if not p.parts[i] then
    p.parts[i] = piece
    p.got = p.got + 1
  end
  if p.got < n then return end
  partial[key] = nil
  Complete(id, rev, table.concat(p.parts), sender)
end
