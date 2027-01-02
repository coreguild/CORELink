-- CORELink/NewsAck.lua: important announcements, which a member confirms having read, and who confirmed.
-- An officer marks an announcement important. It then stays pending (window at every login, minimap count)
-- on each account until the player clicks "I have read this"; reading alone is not enough, and an edit asks
-- again. Officers see who confirmed. Two packet kinds, both new (a release that lacks them ignores them):
--   NEWSACK~id.rev.age,...      the sender confirmed these copies (age is mod - at, as in NEWSHAVE: two
--                               edits can carry the same rev, and a confirmation is of one text only)
--   NEWSACKQ                    an officer asks everyone to send their NEWSACK again
-- A client sends NEWSACK when its player confirms, at each login (so every character of an account is
-- counted, and officers who were offline catch up), and 2 to 30 seconds after an officer's NEWSACKQ, which
-- an officer's client sends at login and when an important announcement reaches it later. Only officers'
-- clients keep the names:
--   store.acked[id] = "rev.age"              the copy this account confirmed
--   store.acks[id] = { name -> "rev.age" }   what this officer's client heard, at most 1000 names each
-- Provides NS.NewsNeedsAck, NS.NewsPending, NS.NewsAcknowledge, NS.NewsAckedBy, NS.NewsNotAcked,
-- NS.NewsAckText, NS.NewsAckAsk, NS.NewsAckLogin.
local _, NS = ...
local SEP, IsMe, MyName = NS.SEP, NS.IsMe, NS.MyName

local MAX_NAMES = 1000      -- names kept per announcement
local SHOWN = 150           -- names listed in the window
local LIST = 200            -- bytes of entries in one NEWSACK
local replying = false      -- an answer to NEWSACKQ is waiting for its moment
local asking = false        -- our own NEWSACKQ is waiting for its moment

-- Which copy of an announcement: its revision and how long after posting it was made.
local function Copy(item) return item.rev .. "." .. (item.mod - item.at) end

function NS.NewsNeedsAck(item)
  local store = NS.NewsStore()
  return store ~= nil and item.important == true and not item.deleted and store.acked[item.id] ~= Copy(item)
end

-- Announcements that still want something from the player: unread, or important and not confirmed.
function NS.NewsPending()
  local n = 0
  for _, item in ipairs(NS.NewsList()) do
    if NS.NewsIsUnread(item) or NS.NewsNeedsAck(item) then n = n + 1 end
  end
  return n
end

-- Keep that name confirmed this copy ("rev.age") of id. True when that was new. It may be a copy we do not
-- hold yet: the edit can arrive after the confirmation of it.
local function Note(id, copy, name)
  local store = NS.NewsStore()
  local item = store and store.items[id]
  if not item or item.deleted or not item.important or #copy > 16 then return false end
  local names = store.acks[id] or {}
  store.acks[id] = names
  if names[name] == copy then return false end
  if not names[name] then
    local n = 0
    for _ in pairs(names) do n = n + 1 end
    if n >= MAX_NAMES then return false end
  end
  names[name] = copy
  return true
end

-- What this account confirmed, as "id.rev.age,..." lists that each fit a message.
local function MyAcks()
  local store, out, entries, len = NS.NewsStore(), {}, {}, 0
  if not store then return out end
  for _, item in ipairs(NS.NewsList()) do
    local copy = item.important and store.acked[item.id]
    if copy then
      local entry = item.id .. "." .. copy
      if len + #entry + 1 > LIST then
        out[#out + 1] = table.concat(entries, ",")
        entries, len = {}, 0
      end
      entries[#entries + 1] = entry
      len = len + #entry + 1
    end
  end
  if #entries > 0 then out[#out + 1] = table.concat(entries, ",") end
  return out
end

local function SendMine()
  replying = false
  if not NS.db or not NS.db.enabled then return end
  for _, list in ipairs(MyAcks()) do NS.NewsSend("NEWSACK" .. SEP .. list) end
end

-- The player confirms an important announcement: it is read too, and the guild is told, even with the addon
-- switched off (the player clicked). True when that was still wanted.
function NS.NewsAcknowledge(id)
  local store = NS.NewsStore()
  local item = store and store.items[id]
  if not item or not NS.NewsNeedsAck(item) then return false end
  local copy = Copy(item)
  store.acked[id], store.read[id] = copy, item.rev
  if NS.NewsCanPost() then Note(id, copy, MyName()) end
  NS.NewsSend("NEWSACK" .. SEP .. id .. "." .. copy)
  if NS.NewsRefresh then NS.NewsRefresh() end
  return true
end

---------------------------------------------------------------- what officers see
-- Who confirmed this copy, in alphabetical order.
function NS.NewsAckedBy(item)
  local store, out, copy = NS.NewsStore(), {}, Copy(item)
  for name, theirs in pairs(store and store.acks[item.id] or {}) do
    if theirs == copy then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

-- Guildmates seen with the addon this session who have not confirmed. Members without the addon cannot
-- confirm and are not listed: nothing tells us who they are.
function NS.NewsNotAcked(item)
  local store, out = NS.NewsStore(), {}
  local names, copy = store and store.acks[item.id] or {}, Copy(item)
  for name in pairs(NS.addonUsers) do
    if names[name] ~= copy and NS.IsGuildmate(name) and not IsMe(name) then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

-- "Name (Nickname), Name, ...": the nickname a member chose in CORELink says who the character is.
local function Names(list)
  local nicks, shown = (NS.db and NS.db.nicks) or {}, {}
  for i = 1, math.min(#list, SHOWN) do
    local nick = nicks[list[i]]
    shown[i] = nick and (list[i] .. " (" .. nick .. ")") or list[i]
  end
  local more = #list > SHOWN and (" and " .. (#list - SHOWN) .. " more") or ""
  return table.concat(shown, ", ") .. more
end

-- For the window, under the text of an important announcement, officers only.
function NS.NewsAckText(item)
  if not item.important or not NS.NewsCanPost() then return "" end
  local by, waiting = NS.NewsAckedBy(item), NS.NewsNotAcked(item)
  local text = "\n\n|cffffd100Confirmed by " .. #by .. ":|r " .. (#by > 0 and Names(by) or "nobody yet")
  if #waiting > 0 then
    text = text .. "\n|cffffd100Not yet, of those seen with the addon this session (" .. #waiting .. "):|r "
      .. Names(waiting)
  end
  return text
end

---------------------------------------------------------------- packets
-- NEWSACK~id.rev.age,...: the sender's name is the game's, so nobody confirms for someone else.
NS.guildPackets.NEWSACK = function(rest, sender)
  if IsMe(sender) or #rest > 250 or not NS.NewsCanPost() then return end
  local changed = false
  for id, copy in rest:gmatch("(%x%x%x%x%x%x%x%x)%.(%d+%.%d+)") do
    if Note(id, copy, sender) then changed = true end
  end
  if changed and NS.news.open and NS.NewsRefreshWindow then NS.NewsRefreshWindow() end
end

-- NEWSACKQ: an officer wants to know. One answer is prepared at a time, however many officers ask.
NS.guildPackets.NEWSACKQ = function(_, sender)
  if IsMe(sender) or replying or not NS.NewsIsOfficer(sender) or #MyAcks() == 0 then return end
  replying = true
  C_Timer.After(2 + math.random() * 28, SendMine)
end

-- As an officer, ask everyone who confirmed: ten seconds from now, once for however many reasons.
function NS.NewsAckAsk()
  if asking or not NS.NewsCanPost() or not NS.db or not NS.db.enabled then return end
  asking = true
  C_Timer.After(10, function()
    asking = false
    if NS.NewsCanPost() then NS.NewsSend("NEWSACKQ") end
  end)
end

-- Forty seconds after login: say what this account confirmed, and as an officer ask everyone else. An
-- important announcement that reaches an officer later asks again (NewsSync.lua).
function NS.NewsAckLogin()
  C_Timer.After(40, function()
    local store = NS.NewsStore()
    if not store or not NS.db or not NS.db.enabled then return end
    SendMine()
    if not NS.NewsCanPost() then return end
    local ask = false
    for _, item in ipairs(NS.NewsList()) do
      if item.important then
        ask = true
        if store.acked[item.id] then Note(item.id, store.acked[item.id], MyName()) end   -- this character too
      end
    end
    if ask then NS.NewsAckAsk() end
  end)
end
