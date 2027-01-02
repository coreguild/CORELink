-- CORELink/NewsApprove.lua: another guild's announcement waits for one of our officers.
-- An announcement from a linked guild (item.from) is taken and handed on like any other, but only our
-- officers see it until one of them approves it. The approval names the copy ("rev.age"): an edit made in
-- the other guild waits again. Approving is local to each receiving guild. Guild addon packets:
--   NEWSOK~officer~id.rev.age,...    that officer approved these copies
--   NEWSOKQ~id.rev.age,...           the sender holds these unapproved: who knows of an approval?
-- The officer's client says NEWSOK when they approve. A client that holds a waiting copy asks at login and
-- every ten minutes, unless a guildmate just asked the same; whoever knows the approval answers. An approval
-- is believed if the officer it names is an officer on our roster, whoever hands it on, as with the
-- announcements themselves: it stops another guild's members, not a guildmate with a changed client.
-- Provides NS.NewsApproved, NS.NewsWaiting, NS.NewsVisible, NS.NewsApprove, NS.NewsOkAsk.
local _, NS = ...
local SEP = NS.SEP

local MAX_OK = 60           -- approvals kept, those for announcements we do not hold yet included
local ASK_EVERY = 600       -- seconds before the same copy is asked about again, by anyone
local askedAt = {}          -- id.rev.age -> when we or a guildmate last asked
local saidAt = {}           -- id.rev.age -> when we or a guildmate last said its approval

local function Copy(item) return item.rev .. "." .. (item.mod - item.at) end
local function On() return NS.db ~= nil and NS.db.enabled end
local function CountKeys(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- The officer who approved the copy we hold, or nil.
function NS.NewsApproved(item)
  local store = NS.NewsStore()
  local ok = store and store.ok[item.id]
  return ok and ok.copy == Copy(item) and ok.by or nil
end

-- Another guild's announcement that no officer of ours approved yet.
function NS.NewsWaiting(item)
  return item.from ~= nil and not item.deleted and NS.NewsApproved(item) == nil
end

-- Members see what is ours or approved; officers see what waits, too.
function NS.NewsVisible(item)
  return not NS.NewsWaiting(item) or NS.NewsCanPost()
end

-- Keep an approval. True when it made the copy we hold visible. One that matches the copy we hold is never
-- replaced by one for another copy.
local function Note(store, id, copy, by)
  local item, old = store.items[id], store.ok[id]
  if old and old.copy == copy then return false end
  if old and item and old.copy == Copy(item) then return false end
  if not old and CountKeys(store.ok) >= MAX_OK then
    for key in pairs(store.ok) do
      if not store.items[key] then store.ok[key] = nil end
    end
    if CountKeys(store.ok) >= MAX_OK then return false end
  end
  store.ok[id] = { copy = copy, by = by }
  return item ~= nil and not item.deleted and Copy(item) == copy
end

-- An officer approves the announcement for our guild.
function NS.NewsApprove(id)
  local store = NS.NewsStore()
  local item = store and store.items[id]
  if not item or item.deleted or not item.from then return false, "there is nothing to approve." end
  if not NS.NewsCanPost() then return false, "only officers can approve another guild's announcement." end
  if NS.NewsApproved(item) then return true end
  store.ok[id] = nil
  Note(store, id, Copy(item), NS.MyName())
  saidAt[id .. "." .. Copy(item)] = GetTime()
  NS.NewsSend(table.concat({ "NEWSOK", NS.MyName(), id .. "." .. Copy(item) }, SEP))
  NS.NewsRefresh()
  return true
end

-- NEWSOK~officer~id.rev.age,...
NS.guildPackets.NEWSOK = function(rest)
  local by, list = NS.Split(rest, 2)
  local store = NS.NewsStore()
  if not list or #rest > 250 or not store or not NS.ValidName(by) or not NS.NewsIsOfficer(by) then return end
  local now, shown = GetTime(), {}
  for id, copy in list:gmatch("(%x%x%x%x%x%x%x%x)%.(%d+%.%d+)") do
    saidAt[id .. "." .. copy] = now
    if Note(store, id, copy, by) then shown[#shown + 1] = store.items[id] end
  end
  if #shown == 0 then return end
  NS.NewsRefresh()
  for _, item in ipairs(shown) do NS.NewsArrived(item) end     -- for a member it is new now
end

-- Ask the guild about the copies we hold unapproved, unless someone asked the same in the last ten minutes.
function NS.NewsOkAsk()
  local store = NS.NewsStore()
  if not store or not On() then return end
  local now, want = GetTime(), {}
  if CountKeys(askedAt) > 200 then wipe(askedAt) end
  for _, item in ipairs(NS.NewsAll()) do
    local key = item.id .. "." .. Copy(item)
    if NS.NewsWaiting(item) and #want < 8 and now - (askedAt[key] or -ASK_EVERY) >= ASK_EVERY then
      want[#want + 1], askedAt[key] = key, now
    end
  end
  if #want > 0 then NS.NewsSend("NEWSOKQ" .. SEP .. table.concat(want, ",")) end
end

-- Say the approvals we know for these copies, unless a guildmate said them while we waited our turn.
local function Answer(keys, since)
  local store = NS.NewsStore()
  if not store or not On() then return end
  local byOfficer = {}
  for _, key in ipairs(keys) do
    local id, copy = key:match("^(%x+)%.(.+)$")
    local ok = store.ok[id]
    if ok and ok.copy == copy and (saidAt[key] or -1) < since then
      byOfficer[ok.by] = byOfficer[ok.by] or {}
      table.insert(byOfficer[ok.by], key)
    end
  end
  for by, list in pairs(byOfficer) do
    NS.NewsSend(table.concat({ "NEWSOK", by, table.concat(list, ",") }, SEP))
  end
end

-- NEWSOKQ~id.rev.age,...
NS.guildPackets.NEWSOKQ = function(rest, sender)
  local store = NS.NewsStore()
  if #rest > 250 or not store or not On() or sender == NS.MyName() then return end
  local now, keys = GetTime(), {}
  if CountKeys(saidAt) > 200 then wipe(saidAt) end
  for id, copy in rest:gmatch("(%x%x%x%x%x%x%x%x)%.(%d+%.%d+)") do
    askedAt[id .. "." .. copy] = now
    local ok = store.ok[id]
    if ok and ok.copy == copy then keys[#keys + 1] = id .. "." .. copy end
  end
  if #keys > 0 then C_Timer.After(1 + math.random() * 4, function() Answer(keys, now) end) end
end

C_Timer.NewTicker(600, NS.NewsOkAsk)
