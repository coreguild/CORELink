-- CORELink/NewsApprove.lua: another guild's announcement waits for one of our officers.
-- An announcement from a linked guild (item.from) is taken and handed on like any other, but only our
-- officers see it until one of them approves it. The approval names the copy ("rev.age"): an edit made in
-- the other guild waits again. Approving is local to each receiving guild. Guild addon packets:
--   NEWSOK~officer~id.rev.age,...    that officer approved these copies
--   NEWSNO~officer~id.rev.age,...    that officer rejected these copies: nobody in our guild sees them
--   NEWSOKQ~id.rev.age,...           the sender holds these unapproved: who knows of an approval?
-- The officer's client says NEWSOK when they approve. A client that holds a waiting copy asks at login and
-- every ten minutes, unless a guildmate just asked the same; whoever knows the approval answers. An approval
-- is believed if the officer it names is an officer on our roster, whoever hands it on, as with the
-- announcements themselves: it stops another guild's members, not a guildmate with a changed client.
-- A rejection is final for its copy: it replaces an approval, and an approval never replaces it. A client
-- that hears an approval of a copy it knows as rejected says the rejection.
-- Provides NS.NewsApproved, NS.NewsRejected, NS.NewsWaiting, NS.NewsVisible, NS.NewsApprove, NS.NewsReject,
-- NS.NewsOkAsk.
local _, NS = ...
local SEP = NS.SEP

local MAX_OK = 60           -- approvals kept, those for announcements we do not hold yet included
local ASK_EVERY = 600       -- seconds before the same copy is asked about again, by anyone
local askedAt = {}          -- id.rev.age -> when we or a guildmate last asked
local saidAt = {}           -- id.rev.age -> when we or a guildmate last said its approval
local saidNo = {}           -- id.rev.age -> when we or a guildmate last said its rejection

local function Copy(item) return item.rev .. "." .. (item.mod - item.at) end
local function On() return NS.db ~= nil and NS.db.enabled end
local function CountKeys(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- What our officers decided about the copy we hold: the officer's name and whether it was a rejection.
local function Verdict(item)
  local store = NS.NewsStore()
  local ok = store and store.ok[item.id]
  if not ok or ok.copy ~= Copy(item) then return nil end
  return ok.by, ok.no == true
end

-- The officer who approved the copy we hold, or nil.
function NS.NewsApproved(item)
  local by, no = Verdict(item)
  return (by and not no) and by or nil
end

-- The officer who rejected the copy we hold, or nil.
function NS.NewsRejected(item)
  local by, no = Verdict(item)
  return (by and no) and by or nil
end

-- Another guild's announcement that no officer of ours decided about yet.
function NS.NewsWaiting(item)
  return item.from ~= nil and not item.deleted and Verdict(item) == nil
end

-- Members see what is ours or approved; officers see what waits, too; nobody sees what was rejected.
function NS.NewsVisible(item)
  if NS.NewsRejected(item) then return false end
  return not NS.NewsWaiting(item) or NS.NewsCanPost()
end

-- Keep a decision. True when it changed what shows of the copy we hold. One about the copy we hold is never
-- replaced by one about another copy, and a rejection never by an approval.
local function Note(store, id, copy, by, no)
  local item, old = store.items[id], store.ok[id]
  if old and old.copy == copy and (old.no or not no) then return false end
  if old and old.copy ~= copy and item and old.copy == Copy(item) then return false end
  if not old and CountKeys(store.ok) >= MAX_OK then
    for key in pairs(store.ok) do
      if not store.items[key] then store.ok[key] = nil end
    end
    if CountKeys(store.ok) >= MAX_OK then return false end
  end
  store.ok[id] = { copy = copy, by = by, no = no or nil }
  return item ~= nil and not item.deleted and Copy(item) == copy
end

-- An officer decides about another guild's announcement, for our guild.
local function Decide(id, no)
  local store = NS.NewsStore()
  local item = store and store.items[id]
  if not item or item.deleted or not item.from or NS.NewsRejected(item) then
    return false, "there is nothing to decide."
  end
  if not NS.NewsCanPost() then return false, "only officers decide about another guild's announcement." end
  if not no and NS.NewsApproved(item) then return true end
  local key = id .. "." .. Copy(item)
  if not no then store.ok[id] = nil end
  Note(store, id, Copy(item), NS.MyName(), no)
  local said = no and saidNo or saidAt
  said[key] = GetTime()
  NS.NewsSend(table.concat({ no and "NEWSNO" or "NEWSOK", NS.MyName(), key }, SEP))
  if no and NS.news.selected == id then NS.news.selected = nil end
  NS.NewsRefresh()
  return true
end

function NS.NewsApprove(id) return Decide(id, false) end
function NS.NewsReject(id) return Decide(id, true) end

-- Say the decisions we know for these copies, unless a guildmate said them while we waited our turn.
local function Answer(keys, since)
  local store = NS.NewsStore()
  if not store or not On() then return end
  local lists = {}
  for _, key in ipairs(keys) do
    local id, copy = key:match("^(%x+)%.(.+)$")
    local ok = store.ok[id]
    if ok and ok.copy == copy and ((ok.no and saidNo or saidAt)[key] or -1) < since then
      local head = (ok.no and "NEWSNO" or "NEWSOK") .. SEP .. ok.by
      lists[head] = lists[head] or {}
      table.insert(lists[head], key)
    end
  end
  for head, list in pairs(lists) do NS.NewsSend(head .. SEP .. table.concat(list, ",")) end
end

local function AnswerSoon(keys, now)
  if #keys > 0 then C_Timer.After(1 + math.random() * 4, function() Answer(keys, now) end) end
end

-- NEWSOK / NEWSNO ~officer~id.rev.age,...
local function Heard(rest, no)
  local by, list = NS.Split(rest, 2)
  local store = NS.NewsStore()
  if not list or #rest > 250 or not store or not NS.ValidName(by) or not NS.NewsIsOfficer(by) then return end
  local now, shown, changed, correct = GetTime(), {}, false, {}
  local said = no and saidNo or saidAt
  if CountKeys(saidAt) > 200 then wipe(saidAt) end
  if CountKeys(saidNo) > 200 then wipe(saidNo) end
  for id, copy in list:gmatch("(%x%x%x%x%x%x%x%x)%.(%d+%.%d+)") do
    local key = id .. "." .. copy
    said[key] = now
    if Note(store, id, copy, by, no) then
      changed = true
      if not no then shown[#shown + 1] = store.items[id] end
    elseif not no and store.ok[id] and store.ok[id].copy == copy and store.ok[id].no then
      correct[#correct + 1] = key                 -- they think it approved; we know it was rejected
    end
  end
  AnswerSoon(correct, now + 0.001)
  if not changed then return end
  if no and NS.news.selected and store.ok[NS.news.selected] and store.ok[NS.news.selected].no then
    NS.news.selected = nil
  end
  NS.NewsRefresh()
  for _, item in ipairs(shown) do NS.NewsArrived(item) end     -- for a member it is new now
end
NS.guildPackets.NEWSOK = function(rest) Heard(rest, false) end
NS.guildPackets.NEWSNO = function(rest) Heard(rest, true) end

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

-- NEWSOKQ~id.rev.age,...
NS.guildPackets.NEWSOKQ = function(rest, sender)
  local store = NS.NewsStore()
  if #rest > 250 or not store or not On() or sender == NS.MyName() then return end
  local now, keys = GetTime(), {}
  for id, copy in rest:gmatch("(%x%x%x%x%x%x%x%x)%.(%d+%.%d+)") do
    askedAt[id .. "." .. copy] = now
    local ok = store.ok[id]
    if ok and ok.copy == copy then keys[#keys + 1] = id .. "." .. copy end
  end
  AnswerSoon(keys, now)
end

C_Timer.NewTicker(600, NS.NewsOkAsk)
