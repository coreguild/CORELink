-- CORELink/NewsAck.lua: important announcements, which a member confirms having read, and who confirmed.
-- An officer marks an announcement important. It then stays pending (window at every login, minimap count)
-- on each account until the player clicks "I have read this"; reading alone is not enough, and an edit asks
-- again. Officers see who confirmed. Every client keeps the names and hands them on, so an officer who was
-- offline learns them from whoever is online. Three packet kinds, all new (an older release ignores them):
--   NEWSACK~id.rev.age,...             the sender confirmed these copies (age is mod - at, as in NEWSHAVE:
--                                      two edits can carry the same rev, and a confirmation is of one text)
--   NEWSACKH~id.rev.age.n.hash,...     the sender holds n names for the current copy of each important
--                                      announcement; hash is of those names, sorted
--   NEWSACKS~id~rev.age~name,name,...  names the sender holds for that copy
-- A client sends NEWSACK when its player confirms and at each login, and NEWSACKH at login and when an
-- important announcement reaches it. Whoever hears a NEWSACKH that differs from its own sends its names if it
-- holds as many or more, after a random wait and leaving out names a guildmate sent meanwhile; if it holds
-- fewer it answers with its own NEWSACKH, unless a guildmate with the same names did. Whoever hears names
-- then sends those it holds that nobody sent. Saved per guild:
--   store.acked[id] = "rev.age"              the copy this account confirmed
--   store.acks[id] = { name -> "rev.age" }   who confirmed, heard from their own client (the game names the
--                                            sender; our own comes back to us the same way)
--   store.told[id] = { name -> "rev.age" }   who confirmed according to a guildmate's client
-- At most 1000 names each. A handed-on name is taken on a guildmate's word: anyone in the guild can send one
-- for someone who did not confirm, so officers are shown which names were only handed on, and such names
-- never crowd out the ones heard directly.
-- Provides NS.NewsNeedsAck, NS.NewsPending, NS.NewsAcknowledge, NS.NewsAckedBy, NS.NewsNotAcked,
-- NS.NewsAckText, NS.NewsAckTell, NS.NewsAckLogin, NS.NewsLists.
local _, NS = ...
local SEP, IsMe = NS.SEP, NS.IsMe

local MAX_NAMES = 1000      -- names kept per announcement
local SHOWN = 150           -- names listed in the window
local LIST = 200            -- bytes of entries in one message
local HEARD_SECS = 120      -- a name sent this recently is not sent again
local heard = {}            -- id -> { start =, last =, names = { name -> when } }: names sent to the guild, by
                            -- anyone, since start; forgotten after HEARD_SECS without any
local otherAt = {}          -- id -> when a guildmate last sent names for it
local pushing = {}          -- id -> while our names for it are waiting or going out: those not sent since then
local saidAt = {}           -- one of our NEWSACKH entries -> when it was last sent, by a guildmate or us
local entries = {}          -- id -> { copy =, n =, text = }: our NEWSACKH entry, until the names change
local telling = false       -- our NEWSACKH is waiting for its moment

local function On() return NS.db ~= nil and NS.db.enabled end
local function CountKeys(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- Which copy of an announcement: its revision and how long after posting it was made.
local function Copy(item) return item.rev .. "." .. (item.mod - item.at) end

-- The important announcement with that id and its store, or nil.
local function Held(id)
  local store = NS.NewsStore()
  local item = store and store.items[id]
  if item and item.important and not item.deleted then return item, store end
end

function NS.NewsNeedsAck(item)
  local store = NS.NewsStore()
  return store ~= nil and item.important == true and not item.deleted and store.acked[item.id] ~= Copy(item)
    and not NS.NewsWaiting(item)
end

-- Announcements that still want something from the player: unread, or important and not confirmed.
function NS.NewsPending()
  local n = 0
  for _, item in ipairs(NS.NewsList()) do
    if NS.NewsIsUnread(item) or NS.NewsNeedsAck(item) then n = n + 1 end
  end
  return n
end

-- Did that name confirm this copy, by either account?
local function Has(store, id, name, copy)
  local own, told = store.acks[id], store.told[id]
  return (own ~= nil and own[name] == copy) or (told ~= nil and told[name] == copy)
end

-- Room for one more name: when the table is full, names for copies that are gone make way.
local function Room(names, copy)
  if CountKeys(names) < MAX_NAMES then return true end
  for name, theirs in pairs(names) do
    if theirs ~= copy then names[name] = nil end
  end
  return CountKeys(names) < MAX_NAMES
end

-- Keep that name confirmed this copy ("rev.age") of id. own: heard from that player's client, not handed
-- on. True when that was new.
local function Note(id, copy, name, own)
  local item, store = Held(id)
  if not item or type(copy) ~= "string" or #copy > 16 or not NS.ValidName(name) then return false end
  local kind = own and store.acks or store.told
  local names = kind[id] or {}
  kind[id] = names
  if names[name] == copy or (not own and store.acks[id] and store.acks[id][name] == copy) then return false end
  if not names[name] and not Room(names, Copy(item)) then return false end
  names[name], entries[id] = copy, nil
  if own and store.told[id] then store.told[id][name] = nil end
  return true
end

-- That name for id was just sent to the guild, by a guildmate or by us.
local function Heard(id, name, now)
  local h = heard[id]
  if not h or now - h.last > HEARD_SECS then
    h = { start = now, names = {} }
    heard[id] = h
  end
  h.last, h.names[name] = now, now
end

-- Pack entries into comma lists that each fit a message.
local function Lists(list)
  local out, cur, len = {}, {}, 0
  for _, entry in ipairs(list) do
    if len + #entry + 1 > LIST and #cur > 0 then
      out[#out + 1] = table.concat(cur, ",")
      cur, len = {}, 0
    end
    cur[#cur + 1] = entry
    len = len + #entry + 1
  end
  if #cur > 0 then out[#out + 1] = table.concat(cur, ",") end
  return out
end

NS.NewsLists = Lists

---------------------------------------------------------------- this account's confirmations
local function SendMine()
  local store, mine = NS.NewsStore(), {}
  if not store or not On() then return end
  for _, item in ipairs(NS.NewsList()) do
    local copy = item.important and store.acked[item.id]
    if type(copy) == "string" then mine[#mine + 1] = item.id .. "." .. copy end
  end
  for _, list in ipairs(Lists(mine)) do NS.NewsSend("NEWSACK" .. SEP .. list) end
end

-- The player confirms an important announcement: it is read too, and the guild is told, even with the addon
-- switched off (the player clicked). Our name joins the list when the message comes back from the guild
-- channel, under the name the game gives us. True when confirming was still wanted.
function NS.NewsAcknowledge(id)
  local store = NS.NewsStore()
  local item = store and store.items[id]
  if not item or not NS.NewsNeedsAck(item) then return false end
  local copy = Copy(item)
  store.acked[id], store.read[id] = copy, item.rev
  NS.NewsSend("NEWSACK" .. SEP .. id .. "." .. copy)
  if NS.NewsRefresh then NS.NewsRefresh() end
  return true
end

---------------------------------------------------------------- what officers see
-- Who confirmed this copy, in alphabetical order, and which of them were only handed on.
function NS.NewsAckedBy(item)
  local store, out, told, copy = NS.NewsStore(), {}, {}, Copy(item)
  for name, theirs in pairs(store and store.acks[item.id] or {}) do
    if theirs == copy then out[#out + 1] = name end
  end
  for name, theirs in pairs(store and store.told[item.id] or {}) do
    if theirs == copy then out[#out + 1], told[name] = name, true end
  end
  table.sort(out)
  return out, told
end

-- Guildmates seen with the addon this session who have not confirmed. Members without the addon cannot
-- confirm and are not listed: nothing tells us who they are.
function NS.NewsNotAcked(item)
  local store, out, copy = NS.NewsStore(), {}, Copy(item)
  if not store then return out end
  for name in pairs(NS.addonUsers) do
    if not Has(store, item.id, name, copy) and NS.IsGuildmate(name) and not IsMe(name) then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

-- "Name (Nickname), Name*, ...": the nickname a member chose in CORELink says who the character is (without
-- the characters that would make it read as another entry), and * marks a name that was only handed on.
local function Names(list, told)
  local nicks, shown = (NS.db and NS.db.nicks) or {}, {}
  for i = 1, math.min(#list, SHOWN) do
    local name = list[i]
    local nick = nicks[name] and nicks[name]:gsub("[,()*]", "") or ""
    shown[i] = name .. (nick ~= "" and (" (" .. nick .. ")") or "") .. (told and told[name] and "*" or "")
  end
  local more = #list > SHOWN and (" and " .. (#list - SHOWN) .. " more") or ""
  return table.concat(shown, ", ") .. more
end

-- For the window, under the text of an important announcement, officers only.
function NS.NewsAckText(item)
  if not item.important or not NS.NewsCanPost() then return "" end
  local by, told = NS.NewsAckedBy(item)
  local waiting = NS.NewsNotAcked(item)
  local text = "\n\n|cffffd100Confirmed by " .. #by .. ":|r " .. (#by > 0 and Names(by, told) or "nobody yet")
  if next(told) then text = text .. "\n|cffb0b0b0* passed on by a guildmate's client, not heard from their own|r" end
  if #waiting > 0 then
    text = text .. "\n|cffffd100Not yet, of those seen with the addon this session (" .. #waiting .. "):|r "
      .. Names(waiting)
  end
  return text
end

local function Redraw(changed)
  if changed and NS.news.open and NS.NewsRefreshWindow then NS.NewsRefreshWindow() end
end

---------------------------------------------------------------- handing names on
-- Seconds to wait before sending: longer in a large guild, so that few clients start at once, and always
-- well inside HEARD_SECS, so that what went by meanwhile is still remembered.
local function Wait(least, spread)
  return least + math.random() * math.min(60, spread + CountKeys(NS.addonUsers) * 0.3)
end

-- Our NEWSACKH entry for an announcement, "id.rev.age.n.hash", and n.
local function Entry(item)
  local copy, e = Copy(item), entries[item.id]
  if e and e.copy == copy then return e.text, e.n end
  local list = NS.NewsAckedBy(item)      -- the first of its two results
  e = { copy = copy, n = #list }
  e.text = table.concat({ item.id, copy, #list, NS.Hash(table.concat(list, ",")) }, ".")
  entries[item.id] = e
  return e.text, e.n
end

-- The names we hold for the current copy that nobody sent to the guild since that moment.
local function Unheard(item, since)
  local h, out = heard[item.id], {}
  local sent = (h and GetTime() - h.last <= HEARD_SECS) and h.names or {}
  for _, name in ipairs((NS.NewsAckedBy(item))) do
    if (sent[name] or -100) < since then out[#out + 1] = name end
  end
  return out
end

-- Once a second while names are left: one message of them, starting anywhere in the list so that clients
-- sending at the same time cover different parts. While a guildmate is sending too, mostly stand back; while
-- our own queue is busy (another announcement's names, or an officer's post), wait.
local function PushStep(id, left)
  local item, since = Held(id), pushing[id]
  local list = (item and since and left > 0 and On()) and Unheard(item, since) or {}
  if #list == 0 then pushing[id] = nil return end
  local now = GetTime()
  local clear = NS.NewsSyncCounts() < 3 and (now - (otherAt[id] or -100) >= 2 or math.random() >= 0.7)
  if clear then
    local start, names, len = math.random(#list), {}, 0
    for k = 0, #list - 1 do
      local name = list[(start + k - 1) % #list + 1]
      if len + #name + 1 > 190 then break end
      names[#names + 1] = name
      len = len + #name + 1
      Heard(id, name, now)
    end
    NS.NewsSend(table.concat({ "NEWSACKS", id, Copy(item), table.concat(names, ",") }, SEP))
  end
  C_Timer.After(1, function() PushStep(id, left - 1) end)
end

-- Send the names we hold for id that nobody sent since that moment, after a wait. Asked again while waiting
-- or sending: the later moment counts, which sends more.
local function Push(id, wait, since)
  if not On() then return end
  if pushing[id] then pushing[id] = math.max(pushing[id], since) return end
  pushing[id] = since
  C_Timer.After(wait, function() PushStep(id, 600) end)
end

-- A guildmate holds more names than we do: say what we hold, so they send theirs. Not if we hold that many
-- by now, or a guildmate holding what we hold said so since.
local function Answer(id, theirN, since)
  local item = Held(id)
  if not item or not On() then return end
  local mine, n = Entry(item)
  if n >= theirN or (saidAt[mine] or -100) >= since then return end
  saidAt[mine] = GetTime()
  NS.NewsSend("NEWSACKH" .. SEP .. mine)
end

-- A guildmate's entry for an announcement we hold the same copy of.
local function Weigh(item, theirs, theirN, now)
  local mine, n = Entry(item)
  if CountKeys(saidAt) > 200 then wipe(saidAt) end
  if mine == theirs then saidAt[mine] = now return end
  if n > theirN or (n == theirN and n > 0) then return Push(item.id, Wait(2, 10), now) end
  C_Timer.After(Wait(1, 7), function() Answer(item.id, theirN, now) end)
end

-- Say which names we hold, ten seconds from now, once for however many reasons: at login, and when an
-- important announcement arrives (NewsSync.lua).
function NS.NewsAckTell()
  if telling or not On() then return end
  telling = true
  C_Timer.After(10, function()
    telling = false
    local store, list, now = NS.NewsStore(), {}, GetTime()
    if not store or not On() then return end
    for _, item in ipairs(NS.NewsList()) do
      if item.important then
        list[#list + 1] = (Entry(item))
        saidAt[list[#list]] = now
      end
    end
    for _, text in ipairs(Lists(list)) do NS.NewsSend("NEWSACKH" .. SEP .. text) end
  end)
end

-- Forty seconds after login, when the announcements we missed have arrived.
function NS.NewsAckLogin()
  C_Timer.After(40, function()
    SendMine()
    NS.NewsAckTell()
  end)
end

---------------------------------------------------------------- packets
-- NEWSACK~id.rev.age,...: the sender confirmed. The name is the game's, and our own message coming back
-- is how our own name gets on the list.
NS.guildPackets.NEWSACK = function(rest, sender)
  if #rest > 250 then return end
  local changed, now = false, GetTime()
  for id, copy in rest:gmatch("(%x%x%x%x%x%x%x%x)%.(%d+%.%d+)") do
    if Note(id, copy, sender, true) then changed = true end
    local item, store = Held(id)
    if item and Has(store, id, sender, Copy(item)) then Heard(id, sender, now) end
  end
  Redraw(changed)
end

-- NEWSACKH~id.rev.age.n.hash,...
NS.guildPackets.NEWSACKH = function(rest, sender)
  if IsMe(sender) or #rest > 250 or not On() then return end
  local now = GetTime()
  for entry in rest:gmatch("[^,]+") do
    local id, copy, n = entry:match("^(%x%x%x%x%x%x%x%x)%.(%d+%.%d+)%.(%d+)%.%x+$")
    local item = Held(id or "")
    if item and copy == Copy(item) then Weigh(item, entry, tonumber(n), now) end
  end
end

-- NEWSACKS~id~rev.age~name,name,...: taken for the copy we hold, and then whatever we hold that nobody
-- sent follows.
NS.guildPackets.NEWSACKS = function(rest, sender)
  if IsMe(sender) or #rest > 250 then return end
  local id, copy, list = NS.Split(rest, 3)
  local item, store = Held(list and id or "")
  if not item or copy ~= Copy(item) then return end
  local now, changed = GetTime(), false
  otherAt[id] = now
  for name in list:gmatch("[^,]+") do
    if Note(id, copy, name, false) then changed = true end
    if Has(store, id, name, copy) then Heard(id, name, now) end
  end
  Push(id, Wait(5, 10), heard[id] and heard[id].start or now)
  Redraw(changed)
end
