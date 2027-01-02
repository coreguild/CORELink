-- CORELink/NewsLink.lua: announcements for the linked guilds.
-- An officer can mark an announcement for the linked guilds too (item.wide). The guild's courier offers those
-- to one peer of every other guild by addon whisper (greeting the link channel's members first, to know who
-- is in which guild); the peer asks for the ones its guild lacks, takes them,
-- and hands them to its own guild as NEWSITEM, where the usual sync spreads them. In the receiving guild the
-- announcement carries the tag of the guild it came from (item.from) and is taken only if that tag is on the
-- guild's own list, news=TAG,TAG on the CORELink line of Guild Info: each guild decides whose announcements
-- it shows, and taking a tag off the list hides them. A received announcement is never offered onward, and
-- cannot be edited or deleted outside the guild that wrote it. Three whisper packet kinds, all new:
--   NEWSWH~proof~id.rev.age,...          the sender's guild has these announcements for linked guilds
--   NEWSWQ~id,id,...                     the ones the receiver wants (none: it has them all)
--   NEWSWI~proof~id~rev~part~parts~<piece>   one piece of one, packed as in NEWSITEM with from set
-- proof is a hash over the link channel's name and password and the rest of the message: a stranger who
-- whispers a peer does not know them. It is a deterrent, not cryptography: every member of a linked guild
-- knows them, and a tag is what the whisperer's HELLO said it is.
-- Provides NS.NewsFromAllowed, NS.NewsTrusted, NS.NewsLinkOffer, NS.NewsLinkSoon.
local _, NS = ...
local SEP, Debug = NS.SEP, NS.Debug

local MAX_PARTS, MAX_PARTIAL, MAX_WANT = 12, 10, 20
local OFFER_SECS = 300      -- how long an offer waits for its answer
local ASK_AGAIN = 3600      -- a copy we asked for is not asked for again this soon (it may be too old for us)
local offered = {}          -- peer's name -> { at =, tag =, all =, left = }: our offer, until answered
local told = {}             -- tag -> the offer that guild last answered with "nothing wanted"
local asked = {}            -- id.rev.age -> when we asked a peer for it
local partial = {}          -- sender~id~rev -> { n =, got =, parts =, t = } while pieces arrive
local soon = false          -- an offer is waiting for its moment

local function On() return NS.db ~= nil and NS.db.enabled and NS.db.whisper ~= false end
local function CountKeys(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- Is that guild tag on our guild's news= list? Our own tag never is.
function NS.NewsFromAllowed(tag)
  local db = NS.db
  if type(tag) ~= "string" or not db or tag == NS.GetTag() then return false end
  for _, allowed in ipairs(db.newsFrom or {}) do
    if allowed == tag then return true end
  end
  return false
end

-- May this announcement be kept and handed on? Ours: made by an officer. Another guild's: from a guild on
-- our list.
function NS.NewsTrusted(item)
  if item.from then return NS.NewsFromAllowed(item.from) end
  return NS.NewsIsOfficer(item.by)
end

local function Proof(text)
  local db = NS.db
  return NS.Hash((db.channel or "") .. "\n" .. (db.password or "") .. "\n" .. text)
end

---------------------------------------------------------------- the courier offers
-- Our guild's own announcements for linked guilds, deletions included, as "id.rev.age".
local function Wide()
  local out = {}
  for _, item in ipairs(NS.NewsAll()) do
    if item.wide and not item.from and NS.NewsValid(item) and NS.NewsIsOfficer(item.by) then
      out[#out + 1] = item.id .. "." .. item.rev .. "." .. (item.mod - item.at)
    end
  end
  return out
end

-- The courier tells one peer of every other guild what we have, unless that guild already answered this
-- very list with "nothing wanted". Every ten minutes, and soon after such an announcement is posted or edited.
function NS.NewsLinkOffer()
  soon = false
  if not On() or not NS.NewsStore() or not NS.IsCourier() or not NS.WhisperAvailable() then return end
  local lists = NS.NewsLists(Wide())
  if #lists == 0 then return end
  local all, now = table.concat(lists, ","), GetTime()
  if not next(NS.BestPeers(NS.GetTag())) then Debug("news: nobody known in a linked guild to offer to") end
  for tag, key in pairs(NS.BestPeers(NS.GetTag())) do
    if told[tag] ~= all then
      offered[NS.PeerName(key)] = { at = now, tag = tag, all = all, left = #lists }
      NS.Hello(key)                            -- our card first: a peer answers only a guild it knows us by
      for _, list in ipairs(lists) do
        NS.QueueWhisper(key, table.concat({ "NEWSWH", Proof(list), list }, SEP))
      end
      Debug("news: offered %d list(s) for linked guilds to %s <%s>", #lists, NS.PeerName(key), tag)
    end
  end
end

-- Offer in fifteen seconds. Meanwhile the courier greets the members of the link channel it does not know,
-- so that a guild nobody has spoken from yet has a peer by then.
function NS.NewsLinkSoon()
  if soon then return end
  soon = true
  if On() and NS.IsCourier() and #Wide() > 0 then NS.FindPeers() end
  C_Timer.After(15, NS.NewsLinkOffer)
end

local function SendItem(target, item)
  local copy = {}
  for k, v in pairs(item) do copy[k] = v end
  copy.from, copy.wide = NS.GetTag(), nil
  local pieces = NS.NewsPieces(NS.NewsPack(copy))
  for i, piece in ipairs(pieces) do
    local rest = table.concat({ item.id, item.rev, i, #pieces, piece }, SEP)
    NS.QueueWhisper(target, table.concat({ "NEWSWI", Proof(rest), rest }, SEP))
  end
end

-- NEWSWQ~id,id,...: the answer to our offer. Only someone we offered to in the last five minutes is sent
-- anything, and only what was on offer.
NS.whisperPackets.NEWSWQ = function(rest, sender)
  local who = NS.PeerName(sender)          -- a whisper's sender may carry a realm the saved peer does not
  local o, store = offered[who], NS.NewsStore()
  if not o or not store or not On() or GetTime() - o.at > OFFER_SECS then return end
  local sent = 0
  for id in rest:gmatch("%x%x%x%x%x%x%x%x") do
    local item = store.items[id]
    if item and item.wide and not item.from and sent < MAX_WANT and NS.NewsIsOfficer(item.by) then
      sent = sent + 1
      SendItem(sender, item)
    end
  end
  Debug("news: %s <%s> wanted %d announcement(s)", NS.PeerName(sender), o.tag, sent)
  if sent > 0 then return end              -- offered again next time, to hear that it arrived
  o.left = o.left - 1
  if o.left <= 0 then told[o.tag], offered[who] = o.all, nil end
end

---------------------------------------------------------------- a peer receives
-- The tag of the guild this whisperer is a known peer of, if our guild takes that guild's announcements.
local function FromPeer(sender)
  local p, who = NS.peers[sender], NS.PeerName(sender)
  if not p then                            -- saved with or without a realm; the whisper may differ
    for key, peer in pairs(NS.peers) do
      if peer.seen > 0 and NS.PeerName(key) == who then p = peer break end
    end
  end
  local tag = p and p.tag
  if not On() or not NS.NewsStore() or NS.IsGuildmate(Ambiguate(sender, "none")) then return nil end
  if not tag or not NS.NewsFromAllowed(tag) then          -- /cl report shows why
    Debug("news from %s not taken: %s", who, tag and ("<" .. tag .. "> is not on our news= list")
      or "not a known peer")
    return nil
  end
  return tag
end

-- NEWSWH~proof~id.rev.age,...: answer with the ones we lack or hold an older copy of.
NS.whisperPackets.NEWSWH = function(rest, sender)
  local tag = FromPeer(sender)
  local proof, list = NS.Split(rest, 2)
  if not tag or not list or #rest > 250 then return end
  if proof ~= Proof(list) then Debug("news offer from %s refused: the proof does not match", sender) return end
  local store, want, now = NS.NewsStore(), {}, GetTime()
  if CountKeys(asked) > 200 then wipe(asked) end
  for id, rev, age in list:gmatch("(%x%x%x%x%x%x%x%x)%.(%d+)%.(%d+)") do
    local mine, copy = store.items[id], id .. "." .. rev .. "." .. age
    rev, age = tonumber(rev), tonumber(age)
    local newer = not mine
      or (mine.from == tag and (rev > mine.rev or (rev == mine.rev and age > mine.mod - mine.at)))
    if newer and #want < MAX_WANT and now - (asked[copy] or -ASK_AGAIN) >= ASK_AGAIN then
      want[#want + 1], asked[copy] = id, now
    end
  end
  NS.QueueWhisper(sender, "NEWSWQ" .. SEP .. table.concat(want, ","))
end

-- Every piece is here: take the announcement if it says it is from the whisperer's guild, and give it to ours.
local function Complete(id, rev, payload, sender, tag)
  local item = NS.NewsUnpack(id, rev, payload)
  if not item or item.from ~= tag or not NS.NewsAccept(item, sender) then
    Debug("news %s.%d from %s <%s> not taken", id, rev, NS.PeerName(sender), tag)
    return
  end
  Debug("news %s.%d from %s <%s> taken, handed to our guild", id, rev, NS.PeerName(sender), tag)
  NS.NewsBroadcast(item)
  if NS.NewsArrived then NS.NewsArrived(item) end
end

-- NEWSWI~proof~id~rev~part~parts~<piece>
NS.whisperPackets.NEWSWI = function(rest, sender)
  local tag = FromPeer(sender)
  local proof, body = NS.Split(rest, 2)
  if not tag or not body or proof ~= Proof(body) then return end
  local id, rev, i, n, piece = NS.Split(body, 5)
  rev, i, n = tonumber(rev), tonumber(i), tonumber(n)
  if not piece or not rev or not i or not n or not id:match("^%x%x%x%x%x%x%x%x$") then return end
  if n < 1 or n > MAX_PARTS or i < 1 or i > n or i ~= math.floor(i) or rev ~= math.floor(rev) then return end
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
  Complete(id, rev, table.concat(p.parts), sender, tag)
end

-- Every ten minutes: forget offers nobody answered and pieces whose rest never came, then offer again.
C_Timer.NewTicker(600, function()
  local now = GetTime()
  for key, o in pairs(offered) do
    if now - o.at > OFFER_SECS then offered[key] = nil end
  end
  for key, p in pairs(partial) do
    if now - p.t > 60 then partial[key] = nil end
  end
  NS.NewsLinkSoon()
end)
