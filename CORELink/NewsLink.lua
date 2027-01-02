-- CORELink/NewsLink.lua: announcements for the linked guilds.
-- An officer can mark an announcement for the linked guilds too (item.wide). The guild's courier offers those
-- to one peer of every other guild by addon whisper (greeting the link channel's members first, to know who
-- is in which guild); the peer asks for the ones its guild lacks, takes them, and hands them to its own guild
-- as NEWSITEM, where the usual sync spreads them. In the receiving guild the announcement carries the tag of
-- the guild it came from (item.from). A received announcement is never offered onward, and cannot be edited
-- or deleted outside the guild that wrote it. Three whisper packet kinds, all new:
--   NEWSWH~mac~id.rev.age,...              the sender's guild has these announcements for linked guilds
--   NEWSWQ~mac~id,id,...                   the ones the receiver wants (none: it has them all)
--   NEWSWI~mac~id~rev~part~parts~<piece>   one piece of one, packed as in NEWSITEM with from set
-- A linked guild is one that shares the link channel and its password: mac is NS.NewsMac (keyed with both)
-- over the packet kind, the sender's name and the rest of the message, so only a client that knows them can
-- send any of the three, and a message cannot be sent again by someone else. Every member of every linked
-- guild knows them, and which guild a peer is in is what its HELLO said: a member of one linked guild can
-- pose as another's courier. A player outside the linked guilds cannot, unless the channel has no password.
-- Provides NS.NewsTrusted, NS.NewsLinkOffer, NS.NewsLinkSoon.
local _, NS = ...
local SEP, Debug = NS.SEP, NS.Debug

local MAX_PARTS, MAX_PARTIAL, MAX_WANT, MAX_OUT = 12, 10, 20, 400
local OFFER_SECS = 300      -- how long an offer waits for its answer
local ASK_AGAIN = 60        -- a copy we asked for is asked for again after this long without it
local SILENT_SECS = 3600    -- a peer that did not answer an offer is passed over this long, if there is another
local offered = {}          -- peer's name -> { at =, tag =, all =, left =, wanted = }: our offer, until answered
local told = {}             -- tag -> the offer that guild last answered with "nothing wanted"
local silent = {}           -- peer's name -> when an offer to them ran out unanswered
local asked = {}            -- id.rev.age -> when we asked a peer for it
local refused = {}          -- id.rev.age -> true: it came and we could not keep it (too old for us)
local partial = {}          -- sender~id~rev -> { n =, got =, parts =, t = } while pieces arrive
local outbox = {}           -- { target =, body = }: pieces waiting, one a second, apart from the chat
local soon = false          -- an offer is waiting for its moment
local capable = {}          -- guildmate -> true: their client sent an announcement packet, so it can offer too

local function On()
  local db = NS.db
  return db ~= nil and db.enabled and db.whisper ~= false and NS.Configured() and NS.NewsMac("") ~= nil
end
local function CountKeys(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- May this announcement be kept and handed on? Ours: made by an officer. Another guild's: it says which
-- guild, and not ours.
function NS.NewsTrusted(item)
  if item.from then return item.from ~= NS.GetTag() end
  return NS.NewsIsOfficer(item.by)
end

-- Who offers for our guild: the alphabetically first of ourselves and the guildmates seen in the last six
-- minutes whose client knows announcements. The chat courier (Whisper.lua) may run a release that does not;
-- when two clients both think it is them, a guild is offered the same list twice and asks once.
local function Offers()
  local me, now = NS.MyName(), GetTime()
  for name, t in pairs(NS.addonUsers) do
    if capable[name] and now - t <= 360 and name < me then return false end
  end
  return true
end
for _, kind in ipairs({ "NEWSHAVE", "NEWSITEM" }) do
  local plain = NS.guildPackets[kind]
  NS.guildPackets[kind] = function(rest, sender)
    capable[sender] = true
    return plain(rest, sender)
  end
end

-- The check value of a message of that kind from that player.
local function Mac(kind, name, body)
  return NS.NewsMac(kind .. SEP .. NS.PeerName(name) .. SEP .. body)
end

local function Whisper(kind, target, body)
  NS.QueueWhisper(target, table.concat({ kind, Mac(kind, NS.MyName(), body), body }, SEP))
end

-- The body of a whisper of that kind if its check value is right, else nil (and a line for /cl report).
local function Checked(kind, rest, sender)
  local mac, body = NS.Split(rest, 2)
  if not body or #rest > 250 then return nil end
  if mac ~= Mac(kind, sender, body) then
    Debug("news: %s from %s refused, the check value is wrong (another channel or password?)", kind, sender)
    return nil
  end
  return body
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

-- One live peer of every other guild: the freshest that did not leave an offer unanswered lately, or else
-- the freshest. tag -> whisper target.
local function Targets()
  local mine, now, best, quiet = NS.GetTag(), GetTime(), {}, {}
  for key, p in pairs(NS.peers) do
    if p.tag ~= mine and NS.LivePeer(p, now) then
      local pick = (now - (silent[NS.PeerName(key)] or -SILENT_SECS) >= SILENT_SECS) and best or quiet
      if not pick[p.tag] or p.seen > NS.peers[pick[p.tag]].seen then pick[p.tag] = key end
    end
  end
  for tag, key in pairs(quiet) do best[tag] = best[tag] or key end
  return best
end

-- The courier tells one peer of every other guild what we have, unless that guild already answered this
-- very list with "nothing wanted". Every ten minutes, and soon after such an announcement is posted or edited.
function NS.NewsLinkOffer()
  soon = false
  if not On() or not NS.NewsStore() or not Offers() or not NS.WhisperAvailable() then return end
  local lists = NS.NewsLists(Wide())
  if #lists == 0 then return end
  local all, now, targets = table.concat(lists, ","), GetTime(), Targets()
  if not next(targets) then Debug("news: nobody known in a linked guild to offer to") end
  for tag, key in pairs(targets) do
    if told[tag] ~= all then
      offered[NS.PeerName(key)] = { at = now, tag = tag, all = all, left = #lists, wanted = 0 }
      NS.Hello(key)                            -- our card first: a peer answers only a guild it knows us by
      for _, list in ipairs(lists) do Whisper("NEWSWH", key, list) end
      Debug("news: offered %d list(s) for linked guilds to %s <%s>", #lists, NS.PeerName(key), tag)
    end
  end
end

-- Offer in fifteen seconds. Meanwhile the courier greets the members of the link channel it does not know,
-- so that a guild nobody has spoken from yet has a peer by then.
function NS.NewsLinkSoon()
  if soon then return end
  soon = true
  if On() and Offers() and #Wide() > 0 then NS.FindPeers() end
  C_Timer.After(15, NS.NewsLinkOffer)
end

local function SendItem(target, item)
  local copy = {}
  for k, v in pairs(item) do copy[k] = v end
  copy.from, copy.wide, copy.via, copy.direct = NS.GetTag(), nil, nil, nil
  local pieces = NS.NewsPieces(NS.NewsPack(copy))
  for i, piece in ipairs(pieces) do
    if #outbox < MAX_OUT then
      outbox[#outbox + 1] = { target = target, body = table.concat({ item.id, item.rev, i, #pieces, piece }, SEP) }
    end
  end
end

-- NEWSWQ~mac~id,id,...: the answer to our offer, one per list we sent. Only someone we offered to in the
-- last five minutes is sent anything, and only what was on offer.
NS.whisperPackets.NEWSWQ = function(rest, sender)
  local who = NS.PeerName(sender)            -- a whisper's sender may carry a realm the saved peer does not
  local o, store = offered[who], NS.NewsStore()
  if not o or not store or not On() or GetTime() - o.at > OFFER_SECS then return end
  local body = Checked("NEWSWQ", rest, sender)
  if not body then return end
  local sent = 0
  for id in body:gmatch("%x%x%x%x%x%x%x%x") do
    local item = store.items[id]
    if item and item.wide and not item.from and sent < MAX_WANT and NS.NewsIsOfficer(item.by) then
      sent = sent + 1
      SendItem(sender, item)
    end
  end
  Debug("news: %s <%s> wanted %d announcement(s)", who, o.tag, sent)
  o.left, o.wanted = o.left - 1, o.wanted + sent
  if o.left > 0 then return end
  offered[who] = nil                           -- answered: what they wanted is offered again, to hear it arrived
  if o.wanted == 0 then told[o.tag] = o.all end
end

---------------------------------------------------------------- a peer receives
-- The tag of the other guild this whisperer is a known peer of.
local function FromPeer(sender)
  local p, who = NS.peers[sender], NS.PeerName(sender)
  if not p then                            -- saved with or without a realm; the whisper may differ
    for key, peer in pairs(NS.peers) do
      if peer.seen > 0 and NS.PeerName(key) == who then p = peer break end
    end
  end
  if not On() or not NS.NewsStore() or NS.IsGuildmate(Ambiguate(sender, "none")) then return nil end
  if not p or p.tag == NS.GetTag() then
    Debug("news from %s not taken: not a known peer of another guild", who)
    return nil
  end
  return p.tag
end

-- NEWSWH~mac~id.rev.age,...: answer with the ones we lack or hold an older copy of.
NS.whisperPackets.NEWSWH = function(rest, sender)
  local tag = FromPeer(sender)
  local list = tag and Checked("NEWSWH", rest, sender)
  if not list then return end
  local store, want, now, waiting = NS.NewsStore(), {}, GetTime(), false
  if CountKeys(asked) > 200 then wipe(asked) end
  for id, rev, age in list:gmatch("(%x%x%x%x%x%x%x%x)%.(%d+)%.(%d+)") do
    local mine, copy = store.items[id], id .. "." .. rev .. "." .. age
    rev, age = tonumber(rev), tonumber(age)
    local newer = not mine
      or (mine.from == tag and (rev > mine.rev or (rev == mine.rev and age > mine.mod - mine.at)))
    local fresh = now - (asked[copy] or -ASK_AGAIN) < ASK_AGAIN
    if newer and not refused[copy] and fresh then waiting = true end
    if newer and not refused[copy] and not fresh and #want < MAX_WANT then want[#want + 1], asked[copy] = id, now end
  end
  -- "nothing wanted" tells the other guild to stop offering: not while what we asked for is still on its way
  if #want > 0 or not waiting then Whisper("NEWSWQ", sender, table.concat(want, ",")) end
end

-- Every piece is here: take the announcement if it says it is from the whisperer's guild, and give it to ours.
local function Complete(id, rev, payload, sender, tag)
  local item = NS.NewsUnpack(id, rev, payload)
  if item then item.via, item.direct = NS.PeerName(sender), true end   -- who whispered it: the game vouches
  local unknown = item and item.deleted and not NS.NewsStore().items[id]   -- a deletion of nothing we hold
  if not item or item.from ~= tag or unknown or not NS.NewsAccept(item, sender) then
    if CountKeys(refused) > 200 then wipe(refused) end
    if item and item.mod and item.at then refused[id .. "." .. rev .. "." .. (item.mod - item.at)] = true end
    Debug("news %s.%d from %s <%s> not taken", id, rev, NS.PeerName(sender), tag)
    return
  end
  Debug("news %s.%d from %s <%s> taken, handed to our guild", id, rev, NS.PeerName(sender), tag)
  NS.NewsBroadcast(item)
  if NS.NewsArrived then NS.NewsArrived(item) end
end

-- Pieces whose rest never came are forgotten after a minute.
local function Expire(now)
  for key, p in pairs(partial) do
    if now - p.t > 60 then partial[key] = nil end
  end
end

-- NEWSWI~mac~id~rev~part~parts~<piece>
NS.whisperPackets.NEWSWI = function(rest, sender)
  local tag = FromPeer(sender)
  local body = tag and Checked("NEWSWI", rest, sender)
  if not body then return end
  local id, rev, i, n, piece = NS.Split(body, 5)
  rev, i, n = tonumber(rev), tonumber(i), tonumber(n)
  if not piece or not rev or not i or not n or not id:match("^%x%x%x%x%x%x%x%x$") then return end
  if n < 1 or n > MAX_PARTS or i < 1 or i > n or i ~= math.floor(i) or rev ~= math.floor(rev) then return end
  local key = sender .. SEP .. id .. SEP .. rev
  local p = partial[key]
  if not p or p.n ~= n then
    Expire(GetTime())
    if CountKeys(partial) >= MAX_PARTIAL then Debug("news: too many unfinished announcements, piece dropped") return end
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

-- Once a second, while whispers can be sent: one waiting piece joins the whisper queue, so carried chat is
-- never far behind. In chat lockdown the pieces wait.
C_Timer.NewTicker(1, function()
  if not outbox[1] or not On() or not NS.WhisperAvailable() then return end
  local w = table.remove(outbox, 1)
  Whisper("NEWSWI", w.target, w.body)
end)

-- Every ten minutes: an offer nobody answered marks that peer as silent, then offer again.
C_Timer.NewTicker(600, function()
  local now = GetTime()
  if CountKeys(silent) > 200 then wipe(silent) end
  for who, o in pairs(offered) do
    if now - o.at > OFFER_SECS then offered[who], silent[who] = nil, now end
  end
  Expire(now)
  NS.NewsLinkSoon()
end)
