-- Mock WoW API harness for CORELink. Runs under plain Lua 5.1-5.5, no game needed.
-- Each check prints PASS/FAIL; the script exits non-zero if any check fails.
unpack = unpack or table.unpack
local failures, checks = 0, 0
local function check(name, cond, detail)
  checks = checks + 1
  if cond then print("PASS " .. name) else failures = failures + 1; print("FAIL " .. name .. (detail and ("  -- " .. tostring(detail)) or "")) end
end

---------------------------------------------------------------- fake client
local now = 1000
GetTime = function() return now end
date = function(fmt, t) return os.date(fmt, t or (1759680000 + now)) end  -- fixed wall clock for reproducible logs
GetServerTime = function() return 1759680000 + now end
time = function(t) if t then return os.time(t) end return 1759680000 + now end
local chatLines = {}                  -- what the player would see in chat windows
local function frame(id)
  return { id = id, AddMessage = function(_, m, r, g, b) chatLines[#chatLines + 1] = { frame = id, text = m, r = r, g = g, b = b } end }
end
NUM_CHAT_WINDOWS = 3
for i = 1, 3 do _G["ChatFrame" .. i] = frame(i) end
DEFAULT_CHAT_FRAME = ChatFrame1
GetChatWindowMessages = function(i) if i == 1 then return "SAY", "GUILD" elseif i == 3 then return "GUILD" end end
ChatTypeInfo = { GUILD = { r = .25, g = 1, b = .25 } }
RAID_CLASS_COLORS = { MAGE = { r = .25, g = .78, b = .92 }, WARRIOR = { r = .78, g = .61, b = .43 }, PRIEST = { r = 1, g = 1, b = 1 } }
ChatFrame_RemoveChannel = function() end
local filters = {}
ChatFrame_AddMessageEventFilter = function(ev, fn) filters[ev] = fn end
local joined = {}
GetChannelName = function(n) return joined[n] or 0, joined[n] and n or nil end
local joinCalls = {}
JoinChannelByName = function(n, pw) joinCalls[#joinCalls + 1] = { n, pw }; joined[n] = 6 end
LeaveChannelByName = function(n) joined[n] = nil end
local timers, tickers = {}, {}
C_Timer = {
  After = function(d, fn) timers[#timers + 1] = { at = now + d, fn = fn } end,
  NewTicker = function(d, fn) tickers[#tickers + 1] = { every = d, fn = fn } end,
}
local function advance(seconds)
  for _ = 1, seconds do
    now = now + 1
    local due = timers; timers = {}
    for _, t in ipairs(due) do if t.at <= now then t.fn() else timers[#timers + 1] = t end end
    for _, tk in ipairs(tickers) do if now % tk.every == 0 then tk.fn() end end
  end
end
local events = {}
local lastSetText
local function widget()
  return setmetatable({}, { __index = function(_, k)
    if k == "SetText" then return function(_, t) lastSetText = t end end
    if k == "CreateFontString" or k == "CreateTexture" then return function() return widget() end end
    return function() end
  end })
end
local registered = {}                 -- events the addon registered with the game
CreateFrame = function(kind, name, parent, template)
  local f = widget()
  rawset(f, "SetScript", function(_, ev, fn) if ev == "OnEvent" then events.handler = fn end end)
  rawset(f, "RegisterEvent", function(_, ev) registered[ev] = true end)
  return f
end
UIParent = {}
UnitName = function() return "Shockly" end
UnitGUID = function() return "guid-me" end
GetNormalizedRealmName = function() return "PvE" end
GetRealmName = function() return "Classic Beta PvE" end
UnitClass = function() return "Mage", "MAGE" end
Ambiguate = function(n) return (n:match("^[^-]+")) end
IsInGuild = function() return true end
local myRank = 3
GetGuildInfo = function() return "CORE Forever", "Member", myRank end
local guildInfoText = "Welcome!\nCORELink: CORELink7100 pw1 MAIN 1\n"
local savedTextForRestore = guildInfoText
GetGuildInfoText = function() return guildInfoText end
local roster = {
  { "Shockly-Beta", "Member", 3, "MAGE", "guid-me" },
  { "Bob-Beta", "Officer", 1, "WARRIOR", "guid-bob" },
  { "Tanner-Beta", "Guild Master", 0, "PRIEST" },
  { "Dora-Beta", "Member", 3, "PRIEST", "guid-dora" },   -- never sends addon messages: no addon
}
GetNumGuildMembers = function() return #roster end
GetGuildRosterInfo = function(i) local r = roster[i]; if r then return r[1], r[2], r[3], 60, r[4], "Zone", "", "", not r.offline, 0, r[4], nil, nil, nil, nil, nil, r[5] end end
GetPlayerInfoByGUID = function(guid) local map = { ["guid-bob"] = "WARRIOR", ["guid-me"] = "MAGE" }; if map[guid] then return "", map[guid] end end
math.randomseed(7)
wipe = function(t) for k in pairs(t) do t[k] = nil end end
-- The game's bit library, for the host Lua: operators where it has them, else its own library.
bit = rawget(_G, "bit") or rawget(_G, "bit32") or load([[return {
  band = function(a, b, c) local r = a & b if c then r = r & c end return r end,
  bor = function(a, b) return a | b end,
  bxor = function(a, b, c) local r = a ~ b if c then r = r ~ c end return r & 0xffffffff end,
  bnot = function(a) return (~a) & 0xffffffff end,
  rshift = function(a, n) return (a & 0xffffffff) >> n end,
  lshift = function(a, n) return (a << n) & 0xffffffff end }]])()
local sentAddon = {}
-- chat edit box + secure hooks (for the relay and the community mirror)
local hooks = {}
hooksecurefunc = function(a, b, c) if type(a) == "table" then hooks[a] = hooks[a] or {}; hooks[a][b] = c else hooks[a] = b end end
local editAttrs, editText = { chatType = "GUILD" }, ""
ChatFrame1EditBox = { ParseText = function() end, GetAttribute = function(_, k) return editAttrs[k] end, GetText = function() return editText end }
ChatFrame2EditBox = ChatFrame1EditBox; ChatFrame3EditBox = ChatFrame1EditBox
local function typeLine(text, chatType)
  editText = text; editAttrs.chatType = chatType or "GUILD"
  local h = hooks[ChatFrame1EditBox] and hooks[ChatFrame1EditBox].ParseText
  if h then h(ChatFrame1EditBox, 1) end
end
-- every chat send: guild lines (echo), channel text (relay)
local chatSends = {}
SendChatMessage = function(msg, kind, lang, target) chatSends[#chatSends + 1] = { text = msg, kind = kind, target = target }
  local hk = hooks["SendChatMessage"]; if hk then hk(msg, kind) end end   -- hooksecurefunc runs the hook after the call
local function channelSends(from) local t = {} for i = (from or 0) + 1, #chatSends do if chatSends[i].kind == "CHANNEL" then t[#t + 1] = chatSends[i].text end end return t end
local function guildSends(from, prefix) local t = {} for i = (from or 0) + 1, #sentAddon do if sentAddon[i].kind == "GUILD" and sentAddon[i].text:find(prefix, 1, true) == 1 then t[#t + 1] = sentAddon[i].text end end return t end
local function whisperSends(from, prefix) local t = {} for i = (from or 0) + 1, #sentAddon do if sentAddon[i].kind == "WHISPER" and sentAddon[i].text:find(prefix, 1, true) == 1 then t[#t + 1] = sentAddon[i] end end return t end
-- the same hash the addon uses for a line id
local function hash(s) local h = 5381 for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end return string.format("%08x", h) end
-- Blizzard Communities
local clubMember, clubPosts = true, {}
local clubMessages = {}
local clubSendFails = false
issecretvalue = function(v) return type(v) == "table" and rawget(v, "__sealed") == true end
local sealedMT = { __concat = function(a, b)
  if type(a) == "table" then a = a.t end
  if type(b) == "table" then b = b.t end
  return a .. b
end }
local function sealed(text) return setmetatable({ __sealed = true, t = text }, sealedMT) end
local clubs = {
  { clubId = 22703281, clubType = 2, name = "CORE Forever" },
  { clubId = 23112951, clubType = 0, name = "Core Test", shortName = "Guild" },
  { clubId = 23149801, clubType = 1, name = "Core Test 2", shortName = "Guild" },
}
local clubMembers = {}   -- memberId -> record
local clubStreams = { { streamId = 2, name = "Officers" }, { streamId = 1, name = "General" } }
C_Club = {
  GetClubInfo = function(id) if not clubMember then return nil end for _, c in ipairs(clubs) do if c.clubId == id then return c end end end,
  GetSubscribedClubs = function() if not clubMember then return {} end return clubs end,
  GetMemberInfo = function(id, mid) return clubMembers[mid] end,
  GetStreams = function(id) if id == 23112951 or id == 23149801 then return clubStreams end return {} end,
  SendMessage = function(id, stream, text) if clubSendFails then error("Couldn't send message") end clubPosts[#clubPosts + 1] = { club = id, stream = stream, text = text } end,
  FocusStream = function() return true end,
  GetMessageInfo = function(id, stream, mid) return clubMessages[mid] end,
}
local whoResults, whoSent = {}, {}
C_FriendList = {
  SetWhoToUi = function() end,
  SendWho = function(filter) whoSent[#whoSent + 1] = filter end,
  GetNumWhoResults = function() return #whoResults end,
  GetWhoInfo = function(i) return whoResults[i] end,
}
C_ChatInfo = {
  RegisterAddonMessagePrefix = function() end,
  SendChatMessage = function() end,
  SendAddonMessage = function(prefix, text, kind, target) sentAddon[#sentAddon + 1] = { prefix = prefix, text = text, kind = kind, target = target }; return 0 end,
  GuildRoster = function() end,
}
C_AddOns = { GetAddOnMetadata = function(_, key) if key == "Version" then return "0.2.0-test" end end }
SlashCmdList = {}
ColorPickerFrame = nil

---------------------------------------------------------------- load addon
-- The files in TOC order, each given the same private table, exactly as the game does it.
local NS = {}
for line in io.lines("CORELink/CORELink.toc") do
  local file = line:match("^([%w_]+%.lua)%s*$")
  if file then assert(loadfile("CORELink/" .. file))("CORELink", NS) end
end
-- Fire a game event the way the game would: only if the addon registered it.
local function H(_, event, ...)
  assert(registered[event], "the addon never registered " .. tostring(event) .. " with the game")
  return events.handler(nil, event, ...)
end
local nRegistered = 0
for _ in pairs(registered) do nRegistered = nRegistered + 1 end
check("events: every handler is registered with the game", nRegistered == 18, nRegistered)
local function slash(s) SlashCmdList["CORELINK"](s) end
-- text on the link channel, as the game delivers it
local function channelLine(text, author, channel)
  local base = channel and channel:match("^%d+%. (.*)$") or "CORELink7100"
  H(nil, "CHAT_MSG_CHANNEL", text, author, "", channel or "6. CORELink7100", author, "", 0, 6, base)
end
local function lines(fn) local start = #chatLines; fn(); local out = {}; for i = start + 1, #chatLines do out[#out + 1] = chatLines[i].text end; return table.concat(out, "\n") end
local function last() return chatLines[#chatLines] and chatLines[#chatLines].text or "" end
local function report() lastSetText = nil; slash("report"); return lastSetText or "" end

---------------------------------------------------------------- login
CORELinkDB = { debug = true,             -- left on by a previous session: must be off after login
  peers = { ["Old Friend"] = { tag = "OLD", realm = "CAMWOWUS2Realm3PvE", guild = "Old Guild", seen = 0 } } }
H(nil, "ADDON_LOADED", "CORELink")
check("debug echo is off at login even if saved on", CORELinkDB.debug == false)
H(nil, "PLAYER_LOGIN")
H(nil, "GUILD_ROSTER_UPDATE")
advance(8)                                   -- ReadGuildInfo (5s) then EnsureChannel (1.5s)
check("config read from Guild Info line", CORELinkDB.channel == "CORELink7100" and CORELinkDB.password == "pw1" and CORELinkDB.tag == "MAIN")
check("joined the link channel with the password", #joinCalls >= 1 and joinCalls[1][1] == "CORELink7100" and joinCalls[1][2] == "pw1")
local out = lines(function() slash("peers") end)
check("peers saved by a previous session are listed after login", out:find("Old Friend - OLD (Old Guild) not yet answered", 1, true) ~= nil, out)
check("a saved peer that never answered is not counted as live, even minutes after the game started", report():find("peers=0", 1, true) ~= nil)
advance(20)
check("presence is announced to the guild shortly after login", #guildSends(0, "PRESENT~0.2.0-test") == 1, #guildSends(0, "PRESENT~"))

---------------------------------------------------------------- relay: our own typed line goes into the channel as text
local mark = #chatSends
typeLine("hello co-guilds")
local cs = channelSends(mark)
check("own typed line is posted into the link channel as a CL4 packet, from the keypress", #cs == 1 and cs[1]:match("^CL4~%x+~MAIN~Shockly~MAGE~~~hello co%-guilds$") ~= nil, cs[1])
check("the channel send names the channel id", chatSends[#chatSends].target == 6, tostring(chatSends[#chatSends].target))
local ownPacket = cs[1]
typeLine("hello co-guilds")
check("the second hook firing for the same line does not post it twice", #channelSends(mark) == 1)
mark = #chatSends; local amark = #sentAddon
H(nil, "CHAT_MSG_GUILD", "hello co-guilds", "Shockly-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-me")
advance(3)
check("our own line arriving as a guild event is not relayed again or carried", #channelSends(mark) == 0 and #whisperSends(amark, "WB~") == 0)
check("report counts the typed relay", report():find("relay typed=1 carried=0", 1, true) ~= nil, report())

-- incoming: another guild's line on the channel shows in every GUILD-enabled window, class coloured, officer labelled
local n0 = #chatLines
channelLine("CL4~deadbeef~ALT~Carol~PRIEST~OCaptain~Cee~hi from alts", "Carol")
local shown = {}
for i = n0 + 1, #chatLines do shown[#shown + 1] = chatLines[i] end
check("incoming packet displayed in both GUILD windows (1 and 3)", #shown == 2 and shown[1].frame == 1 and shown[2].frame == 3, #shown)
check("display has tag, class colour, officer label and nickname", shown[1] and shown[1].text:find("[ALT]", 1, true) and shown[1].text:find("|cffffffff[Carol]|r", 1, true) and shown[1].text:find("(Captain Cee)", 1, true), shown[1] and shown[1].text)
channelLine("CL4~deadbeef~ALT~Carol~PRIEST~OCaptain~Cee~hi from alts", "Carol")
check("the same packet delivered twice is shown once", #chatLines == n0 + 2, #chatLines - n0)
out = lines(function() slash("peers") end)
check("the author of another guild's line becomes a live peer of that guild", out:find("Carol - ALT (?) seen 0s ago", 1, true) ~= nil, out)
n0 = #chatLines
channelLine(ownPacket, "Shockly")
check("our own guild's packet on the channel produces no chat line", #chatLines == n0)
channelLine("CL4~0badf00e~ALT~Carol~PRIEST~~~wrong channel", "Carol", "2. Trade")
check("packet on another channel ignored", #chatLines == n0)
channelLine("just some chat", "Someone")
check("plain text on the link channel is ignored", #chatLines == n0)
-- hostile packet on the channel (#24): | and control characters in tag, author, class and rank never reach the chat frame
n0 = #chatLines
channelLine("CL4~0000ba01~A|LT~Eve|cffff0000~PRI|EST~OCap\ntain~~hostile one", "Carol")
check("channel: a packet with | in tag, author and class is shown under its poster with the tag cleaned, the line intact",
  #chatLines == n0 + 2 and last() == "[ALT] |Hplayer:Carol|h[Carol]|h: hostile one", last())
out = lines(function() slash("guilds") end)
check("channel: the cleaned tag is the guild already known, not a new one", out:find("A|LT", 1, true) == nil and select(2, out:gsub("ALT %- heard", "")) == 1, out)
n0 = #chatLines; channelLine("CL4~0000ba04~|~Eve~PRIEST~~~no tag left", "Carol"); channelLine("CL4~0000ba05~ALT~|\1~PRIEST~~~no author left", "Carol")
check("channel: a packet whose tag or author is nothing but | and control characters is dropped", #chatLines == n0, #chatLines - n0)
channelLine("CL4~0000ba0a~ALT~Carol~PRIEST~OCapitaine~Z\195\169~accents stay", "Carol")
check("channel: a well-formed packet with accented letters in rank and nickname is displayed exactly as before",
  last() == "[ALT] |Hplayer:Carol|h|cffffffff[Carol]|r|h: (Capitaine Z\195\169) accents stay", last())
n0 = #chatLines
channelLine("CL4~0000ba0b~MA IN~Eve~PRIEST~~~own tag with a space", "Tanner"); channelLine("CL4~0000ba0c~MAIN\127~Eve~PRIEST~~~own tag with a delete", "Tanner")
check("channel: a space or control character in the tag does not turn our own guild's tag into another guild's", #chatLines == n0 and lines(function() slash("guilds") end):find("MA IN", 1, true) == nil, #chatLines - n0)
n0 = #chatLines
channelLine("CL4~0000ba0d~ALT~Carol~PRIEST~~~hi\n[Guild] [Boss]: forged\rline", "Carol")
check("channel: a line break in the text does not draw a second, forged line", #chatLines == n0 + 2 and last() == "[ALT] |Hplayer:Carol|h|cffffffff[Carol]|r|h: hi[Guild] [Boss]: forgedline", last())
channelLine("CL4~0000ba0e~ALT~Carol~PRIEST~~~\195\137t\195\169 |cffff0000red|r |Hitem:1|h[Thing]|h", "Carol")
check("channel: UTF-8 bytes in the 0x80-0x9F range, colours and links in a well-formed packet are displayed exactly as before",
  last() == "[ALT] |Hplayer:Carol|h|cffffffff[Carol]|r|h: \195\137t\195\169 |cffff0000red|r |Hitem:1|h[Thing]|h", last())
out = lines(function() slash("guilds") end)
check("/cl guilds lists the guilds heard, their peers, and the courier", out:find("ALT - heard", 1, true) and out:find("1 peer(s) to whisper to", 1, true) and out:find("MAIN (your guild) - heard", 1, true) and out:find("courier for your guild: you", 1, true), out)

-- the courier carries a line from a guildmate without the addon: whispered to one peer per other guild
amark = #sentAddon
H(nil, "CHAT_MSG_GUILD", "officer speaking", "Bob-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-bob")
advance(3)
local wb = whisperSends(amark, "WB~")
check("a guildmate's line is carried by whisper to the other guild's peer, with class and officer flag", #wb == 1 and wb[1].target == "Carol" and wb[1].text:match("^WB~CL4~%x+~MAIN~Bob~WARRIOR~OOfficer~~officer speaking$") ~= nil, wb[1] and (wb[1].target .. " " .. wb[1].text))
check("report counts the carried line", report():find("relay typed=1 carried=1", 1, true) ~= nil and report():find("sent=1", 1, true) ~= nil, report())
amark = #sentAddon
H(nil, "CHAT_MSG_GUILD", "officer speaking", "Bob-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-bob")
advance(3)
check("the same guild line within the dedupe window is not carried twice", #whisperSends(amark, "WB~") == 0)
-- a guildmate who runs the addon but whose copy never shows up (addon switched off) is carried all the same
-- (Tanner sorts after Shockly, so we stay the courier)
H(nil, "CHAT_MSG_ADDON", "CORELink", "PRESENT~0.2.0-test", "GUILD", "Tanner-Beta")
amark = #sentAddon
H(nil, "CHAT_MSG_GUILD", "tanner switched it off", "Tanner-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-tanner")
advance(1)
check("the courier waits at least a second for the author's own copy", #whisperSends(amark, "WB~") == 0)
advance(3)
check("a line from an addon user whose own copy never arrives is carried after the wait", #whisperSends(amark, "WB~") == 1)
-- the author shown for a channel line is the player the game says posted it, not the name typed into the packet
do
  local peers0 = report():match("peers=(%d+)")
  local at = #chatLines
  myRank = 1   -- an officer: only officers keep and see the lines not believed
  channelLine("CL4~0badf0aa~ALT~Beau's Beard~PRIEST~OCaptain~Fancy~I am majestic", "Mallory")
  local got = chatLines[at + 1] and chatLines[at + 1].text or ""
  check("a channel packet naming someone else as author is shown under its real sender",
    got:find("[Mallory]", 1, true) ~= nil and got:find("Beau", 1, true) == nil, got)
  check("the rank and nickname such a packet claims are not shown",
    got:find("Captain", 1, true) == nil and got:find("Fancy", 1, true) == nil, got)
  check("the report log names the author field and the real sender",
    report():find("names Beau's Beard as author but Mallory posted it", 1, true) ~= nil, report())
  check("its sender does not become a peer of the guild it names", report():match("peers=(%d+)") == peers0, report())
  channelLine("CL4~0badf0aa~ALT~Beau's Beard~PRIEST~OCaptain~Fancy~I am majestic", "Mallory")
  local _, said = report():gsub("names Beau's Beard as author", "")
  check("a repeat of the same packet adds no second log line", said == 1, said)
  -- an honest line: the game may spell the poster with a realm the packet does not carry
  at = #chatLines
  local _, forged = NS.ShowPacket("CL4~0badf0ab~ALT~Carol~PRIEST~OCaptain~Cee~honest", "channel", "Carol-Realm7")
  got = chatLines[at + 1] and chatLines[at + 1].text or ""
  check("a poster spelled with a realm is the packet's author: name, rank and nickname kept",
    forged == nil and got:find("[Carol]", 1, true) ~= nil and got:find("(Captain Cee)", 1, true) ~= nil
    and report():find("names Carol as author", 1, true) == nil, got)
  -- claiming our own tag does not make a stranger one of our addon users (they would be elected courier)
  channelLine("CL4~0badf0ac~MAIN~Aaa~PRIEST~~~hi", "Aaa")
  check("a stranger posting under our tag does not become the courier", report():find("courier=me", 1, true) ~= nil, report())
  -- a name the game could not have given a character is not an author, by any path
  for name, want in pairs({ ["Gobbs Stormblessed"] = true, ["Sir Zaghary"] = true, ["Be Mogue"] = true, ["K\195\169wzie Zombie"] = true,
      ["Beau's Beard"] = false, ["Bob2"] = false, ["A"] = false, ["Two  Spaces"] = false, [" Lead"] = false,
      ["Trail "] = false, ["Semi;Colon"] = false, [""] = false }) do
    check("name rule: '" .. name .. "' " .. (want and "is" or "is not") .. " a character name", NS.ValidName(name) == want)
  end
  local shown0, sent0 = report():match("relay typed=.- shown=(%d+)"), #sentAddon
  H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL4~0badf0ae~ALT~Beau's Beard~PRIEST~~~I am majestic", "WHISPER", "Carol")
  advance(3)
  check("a carried line whose author is not a character name is not shown, and the log names who delivered it",
    report():match("relay typed=.- shown=(%d+)") == shown0
    and report():find("dropped packet 0badf0ae via whisper, delivered by Carol: 'Beau's Beard' is not a character name", 1, true) ~= nil, report())
  check("such a line is not fanned out to the guild either", #guildSends(sent0, "LINE~") == 0)
  H(nil, "CHAT_MSG_ADDON", "CORELink", "LINE~CL4~0badf0af~ALT~Beau's Beard~PRIEST~~~I am majestic", "GUILD", "Tanner-Beta")
  check("nor is it shown when a guildmate fans it out", report():match("relay typed=.- shown=(%d+)") == shown0, report())
  -- someone on our own roster cannot be speaking for another guild
  channelLine("CL4~0badf0b0~ALT~Bob~WARRIOR~~~hello from the alts", "Bob")
  check("a channel packet from a guildmate under another guild's tag is not shown, and the log names them",
    report():match("relay typed=.- shown=(%d+)") == shown0
    and report():find("Bob is in our guild but the packet says <ALT>", 1, true) ~= nil, report())
  H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL4~0badf0b1~ALT~Carol~PRIEST~~~carried by one of ours", "WHISPER", "Bob")
  advance(3)
  check("a carried line whispered by a guildmate is not shown",
    report():match("relay typed=.- shown=(%d+)") == shown0
    and report():find("dropped a carried line from Bob: they are in our own guild", 1, true) ~= nil, report())
  -- a hyphen does not get an invented name past the rule, and what the log quotes cannot draw anything
  H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL4~0badf0b2~ALT~Beau-'s Beard |cffff0000GM|r~PRIEST~~~x", "WHISPER", "Carol")
  advance(3)
  check("a carried line whose author hides an invented name behind a hyphen is not shown",
    report():match("relay typed=.- shown=(%d+)") == shown0
    and report():find("'Beau-'s Beard cffff0000GMr' is not a character name", 1, true) ~= nil, report())
  H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL4~0badf0b3~ALT~Erin Vale-Zul'J\195\173n~PRIEST~~~with a realm", "WHISPER", "Carol")
  advance(3)
  check("a carried line whose author carries a realm is shown",
    tonumber(report():match("relay typed=.- shown=(%d+)")) == shown0 + 1, report())
  -- on the channel the poster's name comes from the game: extra text after it in the packet is a false author
  at = #chatLines
  channelLine("CL4~0badf0b4~ALT~Mallory-99 [GM]~PRIEST~OGuild Master~Boss~text", "Mallory")
  got = chatLines[at + 1] and chatLines[at + 1].text or ""
  check("a poster who adds to their own name in the packet is shown under the game's name, without the rank claimed",
    got:find("[Mallory]", 1, true) ~= nil and got:find("GM", 1, true) == nil and got:find("Boss", 1, true) == nil, got)
  -- a real character is never dropped for their name on the channel, whatever the name rule thinks of it
  at = #chatLines
  channelLine("CL4~0badf0b5~ALT~D'Arcy Vale~PRIEST~OCaptain~~my own name", "D'Arcy Vale")
  got = chatLines[at + 1] and chatLines[at + 1].text or ""
  check("a channel line from a poster whose real name the rule does not know is shown, rank kept",
    got:find("[D'Arcy Vale]", 1, true) ~= nil and got:find("(Captain)", 1, true) ~= nil, got)
  -- a client that does not know its surname yet writes its first name
  at = #chatLines
  channelLine("CL4~0badf0b6~ALT~Carol~PRIEST~OCaptain~Cee~first name only", "Carol Reed")
  got = chatLines[at + 1] and chatLines[at + 1].text or ""
  check("a packet with the poster's first name alone is theirs: full name shown, rank and nickname kept",
    got:find("[Carol Reed]", 1, true) ~= nil and got:find("(Captain Cee)", 1, true) ~= nil, got)
  -- a forged packet is not word from the guild it names
  channelLine("CL4~0badf0b7~FAKE~Someone Else~PRIEST~~~hi", "Mallory")
  check("a forged packet does not mark the guild it names as heard", report():match("heard ([^|]*)"):find("FAKE", 1, true) == nil, report():match("heard [^|]*"))
  -- a refused channel copy does not hide the same line arriving honestly afterwards
  at = #chatLines
  channelLine("CL4~0badf0b8~ALT~Bob~WARRIOR~~~moved guild", "Bob")
  H(nil, "CHAT_MSG_ADDON", "CORELink", "LINE~CL4~0badf0b8~ALT~Bob~WARRIOR~~~moved guild", "GUILD", "Tanner-Beta")
  check("a line refused on the channel is still shown when a guildmate fans it out", #chatLines > at, #chatLines - at)
  -- a carried line's log says who delivered it
  NS.ShowPacket("CL4~0badf0ad~ALT~Erin~PRIEST~~~carried", "whisper", "Carol")
  check("the log of a carried line names who delivered it",
    report():find("0badf0ad via whisper from Erin <ALT>, delivered by Carol", 1, true) ~= nil, report())
  -- every line not believed above is kept in the saved variables with who delivered it, once per packet
  local kept = CORELinkDB.suspects or {}
  local function find(kind, via, from, author)
    local n = 0
    for _, e in ipairs(kept) do
      if e.kind == kind and e.via == via and e.from == from and e.author == author then n = n + 1 end
    end
    return n
  end
  check("suspects: a forged channel line is kept once with its poster and the author it named, though sent twice",
    find("forged", "channel", "Mallory", "Beau's Beard") == 1, #kept)
  check("suspects: a carried line with an impossible author is kept with who delivered it",
    find("refused", "whisper", "Carol", "Beau's Beard") == 1 and find("refused", "guild", "Tanner", "Beau's Beard") == 1)
  check("suspects: a guildmate posting for another guild and a guildmate carrying to us are kept",
    find("refused", "channel", "Bob", "Bob") >= 1 and find("refused", "whisper", "Bob", "Carol") == 1)
  check("suspects: honest lines are not kept", find("forged", "channel", "Carol-Realm7", "Carol") == 0
    and find("forged", "channel", "Carol Reed", "Carol") == 0 and find("forged", "channel", "D'Arcy Vale", "D'Arcy Vale") == 0)
  local drawn = false
  for _, e in ipairs(kept) do for _, v in pairs(e) do if tostring(v):find("|", 1, true) then drawn = true end end end
  check("suspects: nothing kept can draw in chat", not drawn)
  local beau
  for _, e in ipairs(kept) do if e.from == "Mallory" and e.author == "Beau's Beard" then beau = e end end
  check("suspects: each entry has a date, the reason and the text", beau and beau.when:match("^%d%d%d%d%-%d%d%-%d%d %d")
    and beau.why ~= "" and beau.text == "I am majestic", beau and beau.when)
  lastSetText = nil
  out = lines(function() slash("suspects") end)
  check("/cl suspects prints how many and the lines, and puts them all in the copy box",
    out:find(#kept .. " suspect line(s) recorded", 1, true) ~= nil and out:find("delivered by Mallory", 1, true) ~= nil
    and (lastSetText or ""):find("forged via channel, delivered by Mallory: <ALT> Beau's Beard", 1, true) ~= nil, out)
  check("/cl suspects starts with who forged and who was refused",
    out:find("suspects " .. #kept .. ": forged by [^;]*Mallory") ~= nil and out:find("; refused from [^|]*Carol") ~= nil, out)
  check("/cl report names the forgers too",
    report():find("| suspects " .. #kept .. ": forged by [^;]*Mallory") ~= nil, report())
  -- packet ids are the sender's: one deliverer cannot crowd out the rest, a new id does not make a line new,
  -- and a reused id does not hide one
  local function count(field, value)
    local n = 0
    for _, e in ipairs(CORELinkDB.suspects) do if e[field] == value then n = n + 1 end end
    return n
  end
  local carol, total = count("from", "Carol"), #CORELinkDB.suspects
  for i = 1, 30 do channelLine(("CL4~%08x~ALT~Fake Name~PRIEST~~~spam %d"):format(0x5a000000 + i, i), "Mallory") end
  check("suspects: one deliverer keeps at most ten entries, their newest, and nobody else's go",
    count("from", "Mallory") == 10 and count("text", "spam 30") == 1 and count("text", "spam 20") == 0
    and count("from", "Carol") == carol and #CORELinkDB.suspects == total - 3 + 10, count("from", "Mallory"))
  channelLine("CL4~5b000001~ALT~Fake Name~PRIEST~~~spam 30", "Mallory")
  check("suspects: the same line under a new packet id is not kept twice", count("text", "spam 30") == 1)
  channelLine("CL4~0badf0aa~ALT~Other Name~PRIEST~~~reused id", "Erin")
  check("suspects: a line reusing an id already seen is still kept", count("text", "reused id") == 1)
  slash("mute HUSH")
  channelLine("CL4~5c000001~HUSH~Fake Name~PRIEST~~~from a muted guild", "Erin")
  slash("unmute HUSH")
  check("suspects: lines naming a muted guild are not kept", count("text", "from a muted guild") == 0)
  H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~not a packet at all", "WHISPER", "Bob")
  check("suspects: a guildmate's whisper that is no packet is not kept", count("text", "not a packet at all") == 0
    and count("why", "carried to us by someone in our own guild") == 1)
  -- what is kept stays readable: a link keeps its words, a cut never splits a character
  NS.NoteSuspect({ kind = "forged", via = "channel", from = "Linker", author = "A B",
    text = "|cffffff00|Hquest:1:60|h[The Missing Diplomat]|h|r we need help" })
  check("suspects: a link is kept as its words", count("text", "[The Missing Diplomat] we need help") == 1)
  NS.NoteSuspect({ kind = "forged", via = "channel", from = "Accents", author = "A B", text = "a" .. ("\195\169"):rep(50) })
  local accents
  for _, e in ipairs(CORELinkDB.suspects) do if e.from == "Accents" then accents = e.text end end
  check("suspects: a cut text ends on a whole character", accents and #accents == 79 and accents:byte(-1) == 169, accents and #accents)
  -- a saved list the game cannot have written does not break the relay
  CORELinkDB.suspects = { "junk", { from = 5 } }
  at = #chatLines
  channelLine("CL4~5d000001~ALT~Fake Name~PRIEST~~~after junk", "Mallory")
  check("suspects: a broken saved list does not stop a line from showing, and the line is kept",
    #chatLines > at and count("text", "after junk") == 1 and type(CORELinkDB.suspects[1]) == "table")
  check("/cl suspects copes with an entry missing its fields", pcall(slash, "suspects"))
  -- watch: each new catch is also said in chat as it arrives, at most ten a minute, until switched off
  check("suspects: nothing is said in chat unless watch is on", lines(function()
    channelLine("CL4~5e000000~ALT~Fake Name~PRIEST~~~quiet one", "Mallory") end):find("FORGERY", 1, true) == nil)
  local banners, sounds = {}, {}
  RaidWarningFrame, SOUNDKIT = {}, { RAID_WARNING = 8959 }
  RaidNotice_AddMessage = function(_, text, color) banners[#banners + 1] = { text = text, color = color } end
  PlaySound = function(id) sounds[#sounds + 1] = id end
  slash("suspects watch")
  out = lines(function() channelLine("CL4~5e000001~ALT~Fake Name~PRIEST~~~watch me", "Mallory") end)
  check("/cl suspects watch says a caught line in chat with its real poster",
    out:find("FORGERY CAUGHT", 1, true) ~= nil
    and out:find("forged via channel: Mallory posted as <ALT> Fake Name: \"watch me\"", 1, true) ~= nil, out)
  check("watch also puts a red banner in the middle of the screen and plays the raid warning sound",
    #banners == 1 and banners[1].text == "FORGERY: Mallory posted as <ALT> Fake Name: \"watch me\""
    and banners[1].color.r == 1
    and sounds[1] == 8959, banners[1] and banners[1].text)
  RaidNotice_AddMessage = function() error("no banner on this client") end
  check("a banner that fails does not stop the line from being kept",
    pcall(channelLine, "CL4~5e00000a~ALT~Fake Name~PRIEST~~~banner fails", "Mallory") and count("text", "banner fails") == 1)
  RaidNotice_AddMessage, PlaySound, RaidWarningFrame, SOUNDKIT = nil, nil, nil, nil
  check("without banner or sound the chat line still comes", lines(function()
    channelLine("CL4~5e00000b~ALT~Fake Name~PRIEST~~~no banner", "Mallory") end):find("FORGERY CAUGHT", 1, true) ~= nil)
  advance(61)
  out = lines(function()
    for i = 1, 15 do channelLine(("CL4~%08x~ALT~Fake Name~PRIEST~~~w %d"):format(0x5f000000 + i, i), "Watcher" .. i) end
  end)
  check("watch says at most ten a minute, and says when it stops", select(2, out:gsub("FORGERY CAUGHT", "")) == 10
    and out:find("more this minute go to /cl suspects only", 1, true) ~= nil and count("text", "w 15") == 1, out)
  advance(61)
  out = lines(function() channelLine("CL4~5e000002~ALT~Fake Name~PRIEST~~~next minute", "Watcher20") end)
  check("watch speaks again the next minute", out:find("FORGERY CAUGHT", 1, true) ~= nil, out)
  slash("suspects watch off")
  out = lines(function() channelLine("CL4~5e000003~ALT~Fake Name~PRIEST~~~off again", "Watcher21") end)
  check("/cl suspects watch off stops it; the line is still kept", out:find("FORGERY CAUGHT", 1, true) == nil
    and count("text", "off again") == 1, out)
  CORELinkDB.suspects = nil
  for i = 1, 120 do NS.NoteSuspect({ kind = "refused", via = "guild", from = "S" .. i, author = "N" .. i, text = "x" }) end
  check("suspects: the list keeps the newest 100", #CORELinkDB.suspects == 100 and CORELinkDB.suspects[100].author == "N120"
    and CORELinkDB.suspects[1].author == "N21", #CORELinkDB.suspects)
  out = lines(function() slash("suspects") end)
  check("/cl suspects shows only the last ten in chat when there are more", select(2, out:gsub("delivered by", "")) == 10, out)
  check("the summary names at most five, then says how many more", report():find("| suspects 100: refused from S100, S101, "
    .. "S102, S103, S104, +95 more |", 1, true) ~= nil, report())
  -- a member sees none of it: no list, no report line, no command in the help, nothing kept, nothing said
  myRank = 3
  out = lines(function() slash("suspects") end)
  check("/cl suspects refuses a member and shows no line", out:find("only officers", 1, true) ~= nil
    and out:find("delivered by", 1, true) == nil, out)
  check("a member who was an officer keeps no list", CORELinkDB.suspects == nil)
  check("a member's report has no suspects line", report():find("suspects", 1, true) == nil, report())
  check("a member's help line does not name /cl suspects", lines(function() slash("") end):find("suspects", 1, true) == nil)
  CORELinkDB.watchSuspects = true
  out = lines(function() channelLine("CL4~5e0000f0~ALT~Fake Name~PRIEST~~~member sees", "Mallory") end)
  check("a member's client keeps no line it did not believe and raises no alarm", CORELinkDB.suspects == nil
    and out:find("FORGERY", 1, true) == nil, out)
  check("a member's log says nothing about the line not believed, though the line was shown",
    report():find("5e0000f0 via channel names", 1, true) == nil and report():find("showing packet 5e0000f0", 1, true) ~= nil)
  CORELinkDB.watchSuspects = nil
  myRank = 1
  check("an officer's help line names /cl suspects", lines(function() slash("") end):find("suspects", 1, true) ~= nil)
  NS.NoteSuspect({ kind = "refused", via = "guild", from = "Last", author = "One", text = "x" })
  slash("suspects clear")
  check("/cl suspects clear empties the list", CORELinkDB.suspects == nil
    and lines(function() slash("suspects") end):find("no suspect lines recorded", 1, true) ~= nil
    and report():find("| suspects none |", 1, true) ~= nil)
  myRank = 3
end
-- a quest link reaches each client with its own colour and level, so the author's packet id is not the id the
-- courier computes from guild chat: the copy is recognised by what it says
do
  local function stat(name) return tonumber(report():match("relay typed=.- " .. name .. "=(%d+)")) end
  local c0 = stat("carried")
  H(nil, "CHAT_MSG_GUILD", "need |cffffff00|Hquest:123:20|h[Wanted]|h|r help", "Tanner-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-tanner")
  channelLine("CL4~0badf00d~MAIN~Tanner~PRIEST~~~need |cff40c040|Hquest:123:24|h[Wanted]|h|r help", "Tanner")
  advance(3)
  check("a quest link line whose own copy has another colour, level and id is not carried", stat("carried") == c0, stat("carried") - c0)
  H(nil, "CHAT_MSG_GUILD", "need |cffffff00|Hquest:124:20|h[Other]|h|r help", "Tanner-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-tanner")
  advance(3)
  check("a line linking a different quest is still carried", stat("carried") == c0 + 1, stat("carried") - c0)
  local s0 = stat("shown")
  channelLine("CL4~0badf001~ALT~Carol~PRIEST~~~see |cffffff00|Hquest:77:20|h[Lost]|h|r", "Carol")
  channelLine("CL4~0badf002~ALT~Carol~PRIEST~~~see |cffff8040|Hquest:77:31|h[Lost]|h|r", "Carol")
  check("a second copy of another guild's quest link line under another id is shown once", stat("shown") == s0 + 1, stat("shown") - s0)
  channelLine("CL4~0badf003~ALT~Carol~PRIEST~~~see |cffffff00|Hquest:78:20|h[Found]|h|r", "Carol")
  check("a line linking a different quest is shown", stat("shown") == s0 + 2, stat("shown") - s0)
  channelLine("CL4~0badf004~ALT~Carol~PRIEST~~~|cffffff00|Hworldmap:84:7222:5550|h[Map Pin Location]|h|r", "Carol")
  channelLine("CL4~0badf005~ALT~Carol~PRIEST~~~|cffffff00|Hworldmap:84:1200:9000|h[Map Pin Location]|h|r", "Carol")
  check("two map pins with one name, linked one after the other, are both shown", stat("shown") == s0 + 4, stat("shown") - s0)
  channelLine("CL4~0badf006~ALT~Carol~PRIEST~~~see |cffffff00|Hquest:78:20|h[Trouve]|h|r", "Carol")
  check("the same quest under another client's name for it is still one line", stat("shown") == s0 + 4, stat("shown") - s0)
  -- the author's copy can also arrive before the guild chat event
  c0 = stat("carried")
  channelLine("CL4~0badf007~MAIN~Tanner~PRIEST~~~early |cff40c040|Hquest:125:24|h[First]|h|r", "Tanner")
  H(nil, "CHAT_MSG_GUILD", "early |cffffff00|Hquest:125:20|h[First]|h|r", "Tanner-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-tanner")
  advance(3)
  check("a quest link line whose own copy arrived first is not carried", stat("carried") == c0, stat("carried") - c0)
  advance(20)   -- said again later: the new copy is the one that counts
  channelLine("CL4~0badf008~MAIN~Tanner~PRIEST~~~early |cff40c040|Hquest:125:24|h[First]|h|r", "Tanner")
  H(nil, "CHAT_MSG_GUILD", "early |cffffff00|Hquest:125:20|h[First]|h|r", "Tanner-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-tanner")
  advance(3)
  check("the same quest link line said again later is not carried either", stat("carried") == c0, stat("carried") - c0)
end
-- a copy arrives on the channel during the back-off: the courier stands down
amark = #sentAddon
H(nil, "CHAT_MSG_GUILD", "dora types", "Dora-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-dora")
channelLine("CL4~" .. hash("MAINDoradora types") .. "~MAIN~Dora~PRIEST~~~dora types", "Dora")
advance(3)
check("a line that shows up on the channel during the back-off is not carried", #whisperSends(amark, "WB~") == 0)
-- the courier is the alphabetically first guildmate running the addon
H(nil, "CHAT_MSG_ADDON", "CORELink", "PRESENT~0.2.0-test", "GUILD", "Aaron-Beta")
check("a guildmate earlier in the alphabet becomes the courier", report():find("courier=Aaron", 1, true) ~= nil, report())
amark = #sentAddon
H(nil, "CHAT_MSG_GUILD", "not ours to carry", "Dora-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-dora")
advance(3)
check("a client that is not the courier carries nothing", #whisperSends(amark, "WB~") == 0)
advance(400)
check("the courier role returns when that guildmate goes quiet", report():find("courier=me", 1, true) ~= nil, report())

-- inbound carried lines: shown once, fanned out to our guild once, never carried onward
amark = #sentAddon; n0 = #chatLines
H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL4~0000f003~Trois~Zag Mathris~MAGE~~Zaggy~from a stranger", "WHISPER", "Zag Mathris")
advance(3)
check("a carried line from an unknown sender for a guild never heard is dropped", #chatLines == n0 and #guildSends(amark, "LINE~") == 0, #chatLines - n0)
channelLine("CL4~0000f002~Trois~Pip Vale~MAGE~~~trois is on the link", "Pip Vale")
n0 = #chatLines; amark = #sentAddon
H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL4~0000f003~Trois~Zag Mathris~MAGE~~Zaggy~from across", "WHISPER", "Zag Mathris")
H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL4~0000f003~Trois~Zag Mathris~MAGE~~Zaggy~from across", "WHISPER", "Cosmo Vale")   -- a second courier's copy
advance(3)
local fan = guildSends(amark, "LINE~")
check("a carried line for a guild we have heard is shown once and fanned out to our guild once", #chatLines == n0 + 2 and last():find("[Trois] |Hplayer:Zag Mathris|h", 1, true) ~= nil and #fan == 1 and fan[1] == "LINE~CL4~0000f003~Trois~Zag Mathris~MAGE~~Zaggy~from across", (#chatLines - n0) .. " " .. #fan)
check("a carried line is never whispered onward", #whisperSends(amark, "WB~") == 0)
check("report counts both received copies and the one fan-out", report():find("recv=5 fanned=2", 1, true) ~= nil, report())
n0 = #chatLines; amark = #sentAddon
H(nil, "CHAT_MSG_ADDON", "CORELink", "LINE~CL4~0000f004~Deux~Dee Vale~PRIEST~~~fanned by tanner", "GUILD", "Tanner-Beta")
advance(3)
check("a line fanned out by a guildmate is shown and goes no further", #chatLines == n0 + 2 and last():find("[Deux]", 1, true) ~= nil and #guildSends(amark, "LINE~") == 0 and #whisperSends(amark, "WB~") == 0, #chatLines - n0)
H(nil, "CHAT_MSG_ADDON", "CORELink", "LINE~CL4~0000f003~Trois~Zag Mathris~MAGE~~Zaggy~from across", "GUILD", "Tanner-Beta")
check("our own fan-out coming back from the guild channel is not shown again", #chatLines == n0 + 2)
-- hostile packets by whisper and by guild fan-out (#24)
n0 = #chatLines; amark = #sentAddon
H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL4~0000ba02~Tr|ois~Zed|r Ward~MA|GE~~~hostile two", "WHISPER", "Zag Mathris")
advance(3)
check("whisper: a carried packet with | in tag, author and class is displayed with them cleaned, the line intact",
  #chatLines == n0 + 2 and last() == "[Trois] |Hplayer:Zedr Ward|h|cff40c7eb[Zedr Ward]|r|h: hostile two", last())
check("whisper: the packet is fanned out as it came, the wire format untouched", guildSends(amark, "LINE~")[1] == "LINE~CL4~0000ba02~Tr|ois~Zed|r Ward~MA|GE~~~hostile two", guildSends(amark, "LINE~")[1])
n0 = #chatLines
H(nil, "CHAT_MSG_ADDON", "CORELink", "LINE~CL4~0000ba03~De|ux~Dee|r Vale~PRI\1EST~O|cff00ff00Lead~|cff00ff00Dee~hostile three", "GUILD", "Tanner-Beta")
check("guild fan-out: a packet with | in tag, author, class, rank and nickname is displayed with them cleaned",
  #chatLines == n0 + 2 and last() == "[Deux] |Hplayer:Deer Vale|h|cffffffff[Deer Vale]|r|h: (cff00ff00Lead cff00ff00Dee) hostile three", last())
-- secret values in the addon-message event (#26 item 1): prefix and chat type go through NS.Plain before any compare
do
  local realPlain, asked = NS.Plain, {}
  NS.Plain = function(v) asked[v or false] = true; return realPlain(v) end
  local sp, st = sealed("CORELink"), sealed("GUILD")
  n0 = #chatLines
  local okSecret = pcall(H, nil, "CHAT_MSG_ADDON", sp, "LINE~CL4~0000ba06~Deux~Dee Vale~PRIEST~~~sealed prefix", "GUILD", "Tanner-Beta")
  okSecret = pcall(H, nil, "CHAT_MSG_ADDON", "CORELink", "LINE~CL4~0000ba07~Deux~Dee Vale~PRIEST~~~sealed type", st, "Tanner-Beta") and okSecret
  NS.Plain = realPlain
  check("an addon message whose prefix or chat type is a secret value is unwrapped before it is compared, and ignored", okSecret and asked[sp] == true and asked[st] == true and #chatLines == n0, #chatLines - n0)
end
-- events before the saved variables are loaded (#26 item 2): the chat handlers do nothing instead of erroring
do
  local savedDb = NS.db; NS.db = nil
  local ok1, e1 = pcall(H, nil, "CHAT_MSG_GUILD", "too early", "Dora-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-dora")
  local ok2, e2 = pcall(H, nil, "CHAT_MSG_ADDON", "CORELink", "NICK~Early", "GUILD", "Bob-Beta")
  local ok3, e3 = pcall(H, nil, "CHAT_MSG_ADDON", "CORELink", "HELLO~ALT~PvE~Alt Guild", "WHISPER", "Carol")
  local ok4, e4 = pcall(H, nil, "CHAT_MSG_ADDON", "CORELink", "LINE~CL4~0000ba08~Deux~Dee Vale~PRIEST~~~too early", "GUILD", "Tanner-Beta")
  NS.db = savedDb
  check("a guild line before the settings are loaded is ignored without an error", ok1, e1)
  check("guild and whisper addon messages before the settings are loaded are ignored without an error", ok2 and ok3 and ok4, tostring(e2) .. " / " .. tostring(e3) .. " / " .. tostring(e4))
end

-- a packet of a later protocol than ours (#25): said once per session whichever path brings it, never quoted
do
  local function notices(from) local n = 0 for i = from + 1, #chatLines do if chatLines[i].text:find("newer CORELink", 1, true) then n = n + 1 end end return n end
  local function quoted(from) for i = from + 1, #chatLines do if chatLines[i].text:find("f00d", 1, true) or chatLines[i].text:find("PAYLOAD", 1, true) then return true end end return false end
  local function logged() return select(2, table.concat(NS.debugLog, "\n"):gsub("newer protocol", "")) end
  local newer = "~0000f00d~Trois~Zag Mathris~MAGE~~~PAYLOAD"
  local ws = NS.whisperStats
  local recv, fannedOut = ws.recv, ws.fanned            -- put back below: later checks count carried lines
  local start = #chatLines; amark = #sentAddon
  channelLine("CL3" .. newer, "Zag Mathris")
  channelLine("CL4~0000f00d~Trois~~MAGE~~~PAYLOAD", "Zag Mathris")   -- our own number, broken: not newer
  channelLine("CL5~nothex~Trois~x", "Someone"); channelLine("CL99~x", "Someone")   -- a number, not a packet's shape
  channelLine("CL5~0000f00d~MAIN~Bob~WARRIOR~~~PAYLOAD", "Bob")       -- a guildmate's: we see that line natively
  slash("mute Trois"); channelLine("CL5" .. newer, "Zag Mathris"); slash("unmute Trois")
  channelLine("CL4 is what we speak, CL5 comes later", "Someone")
  channelLine("CL5 without the separator", "Someone")
  channelLine("xCL5" .. newer, "Someone")
  channelLine("CL99999999999999999999" .. newer, "Someone")
  channelLine("CL5" .. newer, "Zag Mathris", "2. Trade")
  H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL5~0000f00d~Quatre~Nobody Known~MAGE~~~PAYLOAD", "WHISPER", "Nobody Known")
  check("newer protocol: no notice for an older or equal number, plain chat, our own or a muted guild, another channel, a stranger",
    notices(start) == 0 and logged() == 0 and report():find("a linked guild sent", 1, true) == nil, report())
  start = #chatLines
  channelLine("CL5" .. newer, "Zag Mathris")
  check("newer protocol: a CL5 packet on the link channel prints one notice and shows no line",
    #chatLines == start + 1 and notices(start) == 1, #chatLines - start)
  check("newer protocol: the notice quotes nothing from the packet", notices(start) == 1 and not quoted(start), last())
  local seenRep = report()
  check("newer protocol: the report says it next to our own protocol and the log records the path",
    seenRep:find("| proto CL4 (a linked guild sent a newer one) |", 1, true) ~= nil and seenRep:find("newer protocol CL5 via channel", 1, true) ~= nil, seenRep)
  start = #chatLines
  channelLine("CL5" .. newer, "Zag Mathris"); channelLine("CL99" .. newer, "Someone"); channelLine("CL6" .. newer, "Someone")
  H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL5" .. newer, "WHISPER", "Zag Mathris")
  H(nil, "CHAT_MSG_ADDON", "CORELink", "LINE~CL7" .. newer, "GUILD", "Tanner-Beta")
  check("newer protocol: more of them, by every path and with any number, print and log nothing further",
    #chatLines == start and logged() == 1 and report():find("a linked guild sent a newer one", 1, true) ~= nil, (#chatLines - start) .. " " .. logged())
  -- a fresh session, once per remaining path
  NS.relayStats.newerProto = nil; start = #chatLines
  H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL5" .. newer, "WHISPER", "Zag Mathris")
  H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL5" .. newer, "WHISPER", "Zag Mathris")
  check("newer protocol: a whispered CL5 packet from a known guild prints the notice once",
    notices(start) == 1 and #chatLines == start + 1 and not quoted(start) and report():find("newer protocol CL5 via whisper", 1, true) ~= nil, #chatLines - start)
  NS.relayStats.newerProto = nil; start = #chatLines
  H(nil, "CHAT_MSG_ADDON", "CORELink", "LINE~CL12" .. newer, "GUILD", "Tanner-Beta")
  H(nil, "CHAT_MSG_ADDON", "CORELink", "LINE~CL12" .. newer, "GUILD", "Tanner-Beta")
  check("newer protocol: a CL12 packet fanned out by a guildmate prints the notice once",
    notices(start) == 1 and #chatLines == start + 1 and not quoted(start) and report():find("newer protocol CL12 via guild", 1, true) ~= nil, #chatLines - start)
  NS.relayStats.newerProto = nil; ws.recv, ws.fanned = recv, fannedOut
  advance(3)
  check("newer protocol: our protocol is unchanged; the unread line is fanned out to the guild once, as before, and never whispered on",
    NS.PROTO == "CL4" and #guildSends(amark, "LINE~CL5") == 1 and #whisperSends(amark, "WB~") == 0, #guildSends(amark, "LINE~CL5"))
end

-- the server refuses our channel text: said once, counted
n0 = #chatLines
typeLine("refused line")
H(nil, "CHAT_MSG_CHANNEL_NOTICE", "NOT_ALLOWED_IN_CHANNEL", nil, nil, "CORELink7100", nil, nil, nil, 6, "CORELink7100")
local refusals = 0
for i = n0 + 1, #chatLines do if chatLines[i].text:find("the server refused your line on CORELink7100", 1, true) then refusals = refusals + 1 end end
check("a refusal right after our send is reported to the player and the report says refused", refusals == 1 and report():find("lastSend refused", 1, true) ~= nil, refusals)
n0 = #chatLines; advance(2); typeLine("refused again")
H(nil, "CHAT_MSG_CHANNEL_NOTICE", "NOT_ALLOWED_IN_CHANNEL", nil, nil, "CORELink7100", nil, nil, nil, 6, "CORELink7100")
refusals = 0
for i = n0 + 1, #chatLines do if chatLines[i].text:find("the server refused", 1, true) then refusals = refusals + 1 end end
check("a second refusal within ten minutes is not repeated to the player", refusals == 0)
H(nil, "CHAT_MSG_CHANNEL_NOTICE", "NOT_ALLOWED_IN_CHANNEL", nil, nil, "CORELink7100", nil, nil, nil, 6, "CORELink7100")
advance(30); typeLine("fine again")
check("a send with no refusal reads ok in the report", report():find("lastSend ok", 1, true) ~= nil, report())

-- nickname sync over the guild addon channel, then shown as a prefix in real guild chat via the filter
H(nil, "CHAT_MSG_ADDON", "CORELink", "NICK~Bobby", "GUILD", "Bob-Beta")
local _, newMsg = filters.CHAT_MSG_GUILD(nil, "CHAT_MSG_GUILD", "yo", "Bob-Beta")
check("nickname + officer rank prefix in guild chat filter", type(newMsg) == "string" and newMsg:find("(Officer Bobby) yo", 1, true) ~= nil, newMsg)
-- nicknames of members who left are forgotten on a complete roster read, and only then (#26 item 5)
do
  H(nil, "CHAT_MSG_ADDON", "CORELink", "NICK~Lefty", "GUILD", "Gone-Beta")      -- not on the roster: left the guild
  CORELinkDB.nicks["Shock"] = "Shocks"                                          -- ours, saved under the short name
  local realNum, realInfo, realUnitName, realGetTime = GetNumGuildMembers, GetGuildRosterInfo, UnitName, GetTime
  UnitName = function() return "Shock" end
  GetNumGuildMembers = function() return 0 end
  local refreshed = NS.RefreshRoster()
  check("an empty roster read forgets no nickname", refreshed == false and CORELinkDB.nicks["Gone"] == "Lefty" and CORELinkDB.nicks["Bob"] == "Bobby")
  GetNumGuildMembers = realNum
  GetGuildRosterInfo = function(i) if i == 1 then return realInfo(i) end end   -- the roster stops after one of four
  NS.RefreshRoster()
  check("a roster read that stops short forgets no nickname", CORELinkDB.nicks["Gone"] == "Lefty" and CORELinkDB.nicks["Bob"] == "Bobby", tostring(CORELinkDB.nicks["Bob"]))
  GetGuildRosterInfo = realInfo
  NS.RefreshRoster()
  check("a complete roster read does not forget a missing member's nickname at once (the roster may lag)", CORELinkDB.nicks["Gone"] == "Lefty", CORELinkDB.nicks["Gone"])
  GetTime = function() return now + 601 end
  GetGuildRosterInfo = function(i) if i == 1 then return realInfo(i) end end
  NS.RefreshRoster()
  check("a roster read that stops short forgets no nickname, however long the member has been missing", CORELinkDB.nicks["Gone"] == "Lefty" and CORELinkDB.nicks["Bob"] == "Bobby")
  GetGuildRosterInfo = realInfo
  NS.RefreshRoster()
  check("a member still missing from a complete roster read ten minutes later has their nickname forgotten", CORELinkDB.nicks["Gone"] == nil, CORELinkDB.nicks["Gone"])
  check("guildmates' nicknames and our own under the short name are kept", CORELinkDB.nicks["Bob"] == "Bobby" and CORELinkDB.nicks["Shock"] == "Shocks", tostring(CORELinkDB.nicks["Shock"]))
  GetTime = realGetTime; UnitName = realUnitName
  CORELinkDB.nicks["Shock"] = nil
end

-- link channel text is hidden from chat windows by the filter
check("raw channel text hidden", filters.CHAT_MSG_CHANNEL(nil, "CHAT_MSG_CHANNEL", "anything", "x", "", "6. CORELink7100") == true)
check("other channel text not hidden", filters.CHAT_MSG_CHANNEL(nil, "CHAT_MSG_CHANNEL", "anything", "x", "", "2. Trade") ~= true)

-- GM-only commands refused for a member, allowed for the GM; per-client commands open to members
slash("setup Other pw2 X")
check("member cannot run /cl setup", last():find("only the guild master", 1, true) ~= nil and CORELinkDB.channel == "CORELink7100")
slash("off"); check("member can run /cl off", CORELinkDB.enabled == false)
slash("on");  check("member can run /cl on", CORELinkDB.enabled == true)
slash("mute alt"); check("member can mute a guild tag", CORELinkDB.muted["alt"] == true)
n0 = #chatLines; channelLine("CL4~0badf00f~ALT~Carol~PRIEST~~~muted line", "Carol")
check("a muted guild's line is not shown", #chatLines == n0)
slash("unmute alt"); check("member can unmute a guild tag", CORELinkDB.muted["alt"] == nil)
slash("reload")
check("member can run /cl reload", last():find("re-read Guild Info", 1, true) ~= nil, last())
myRank = 0; slash("officerrank 2"); myRank = 3
check("GM can change officer rank cutoff", CORELinkDB.officerRank == 2)
-- /cl publish always writes all four fields, including the default officer rank 1 (#16)
myRank = 0
slash("officerrank 1"); lastSetText = nil; slash("publish")
check("publish line includes officer rank 1", lastSetText == "CORELink: CORELink7100 pw1 MAIN 1", lastSetText)
slash("officerrank 2"); lastSetText = nil; slash("publish")
check("publish line includes officer rank 2", lastSetText == "CORELink: CORELink7100 pw1 MAIN 2", lastSetText)
local savedTag = CORELinkDB.tag; CORELinkDB.tag = nil; lastSetText = nil; slash("publish")
check("publish line writes - for an empty tag so the rank stays in place", lastSetText == "CORELink: CORELink7100 pw1 - 2", lastSetText)
CORELinkDB.tag = savedTag; slash("officerrank 1"); myRank = 3

-- long message truncated without breaking UTF-8
local long = string.rep("\195\169", 150)  -- 300 bytes of 'é'
mark = #chatSends; advance(11); typeLine(long)
local p = channelSends(mark)[1]
local body = p and p:match("^CL4~%x+~MAIN~Shockly~MAGE~~~(.*)$")
check("long message truncated on a UTF-8 boundary with ellipsis", body and #p <= 255 and body:sub(-3) == "..." and (#body - 3) % 2 == 0, p and #p)

-- /cl report: one pasteable line with version, channel, last send result and the debug log
n0 = #chatLines; local rep = report()
check("/cl report fills the copy box", rep ~= "")
check("report starts with the version in words", rep:find("CORELink version 0.2.0-test | ", 1, true) == 1, rep)
check("report has version, channel id, last send result and log", rep:find("CORELink version 0.2.0-test", 1, true) and rep:find("channel CORELink7100 id 6", 1, true) and rep:find("lastSend ok", 1, true) and rep:find("log: ", 1, true), rep)
check("report is also printed to chat", #chatLines > n0 and chatLines[#chatLines].text == "|cff33ff99CORELink:|r " .. rep)
check("the chat line above the report says the version too",
  chatLines[#chatLines - 1].text == "|cff33ff99CORELink:|r version 0.2.0-test. Report (also in the copy box, Ctrl+C and paste it to whoever is helping):", chatLines[#chatLines - 1].text)
check("plain /cl says the version in its status line",
  lines(function() slash("") end):find("CORELink:|r version 0.2.0-test | ON | tag: MAIN", 1, true) ~= nil, lines(function() slash("") end))
-- plain /cl: the send result is a word (ok, error, refused) since 0.2.0, so no "(0 = success)" hint after it
out = lines(function() slash("") end) .. "\n"
check("plain /cl prints the last send result without the old numeric hint", out:find("last send result: ok\n", 1, true) ~= nil, out)
-- a reply to a /cl command goes to the chat window the command was typed in; anything else to the default one
do
  local function typedIn(editBox, command)
    local at = #chatLines
    SlashCmdList["CORELINK"](command or "", editBox)
    return chatLines[at + 1] and chatLines[at + 1].frame
  end
  local got = typedIn(nil)
  check("a /cl reply goes to the default chat window when the game names no edit box", got == 1, got)
  got = typedIn({ chatFrame = ChatFrame3 })
  check("a /cl reply goes to the chat window the command was typed in", got == 3, got)
  got = typedIn({ chatFrame = ChatFrame2 })
  check("a /cl reply typed in the combat log window goes to the default window", got == 1, got)
  ChatFrame3.IsShown = function() return false end
  got = typedIn({ chatFrame = ChatFrame3 })
  check("a /cl reply typed in a window that is not shown goes to the default window", got == 1, got)
  ChatFrame3.IsShown = nil
  got = typedIn({ chatFrame = { id = 9 } })
  check("a /cl reply goes to the default window when the edit box's window cannot take it", got == 1, got)
  typedIn({ chatFrame = ChatFrame3 })
  local at = #chatLines
  NS.Print("said later, by the addon itself")
  got = chatLines[at + 1] and chatLines[at + 1].frame
  check("what the addon says by itself after a command goes to the default window again", got == 1 and NS.replyFrame == nil, got)
end
-- an unstamped (dev) checkout reports "dev" instead of the placeholder
local realMeta = C_AddOns.GetAddOnMetadata
C_AddOns.GetAddOnMetadata = function() return "@project-version@" end
check("placeholder version shows as an unreleased build", report():find("CORELink version dev (unreleased build) |", 1, true) == 1, report())
C_AddOns.GetAddOnMetadata = realMeta

-- /cl debug on echoes debug lines to chat; off silences them but the report still keeps the log
slash("debug on"); n0 = #chatLines; advance(11)
typeLine("debug me")
check("debug on echoes the relay line", #chatLines > n0 and last():find("debug|r relayed own line", 1, true) ~= nil, last())
slash("debug off"); n0 = #chatLines; advance(11)
typeLine("quiet now")
check("debug off prints nothing for a relayed line", #chatLines == n0)
rep = report()
check("report log keeps entries recorded while debug was off", rep:find("quiet now", 1, true) == nil and rep:find("relayed own line", 1, true) ~= nil)

-- Login sync: Guild Info text arrives late and the channel list is not ready at +5s; the addon must still
-- configure and join on its own, then print the status line exactly once.
do
  local savedText, savedJoin = guildInfoText, JoinChannelByName
  CORELinkDB = {}; joined = {}; joinCalls = {}
  guildInfoText = ""                                   -- not delivered yet
  local joinReady = false
  JoinChannelByName = function(n, pw) joinCalls[#joinCalls + 1] = { n, pw }; if joinReady then joined[n] = 6 end end
  H(nil, "ADDON_LOADED", "CORELink")
  H(nil, "PLAYER_LOGIN")
  advance(6)                                           -- attempt 1 at +5s: no text yet
  check("login sync: nothing configured while Guild Info is empty", CORELinkDB.channel == nil)
  guildInfoText = savedText                            -- text arrives; channel system still not ready
  advance(10)                                          -- attempt 2 at +15s: reads config, join requested but fails
  check("login sync: config read without /cl reload", CORELinkDB.channel == "CORELink7100")
  joinReady = true
  n0 = #chatLines
  advance(16)                                          -- attempt 3 at +30s joins; attempt 4 at +50s sees joined
  advance(21)
  local status = 0
  for i = n0 + 1, #chatLines do if chatLines[i].text:find("ON | tag: MAIN | channel: CORELink7100 (joined)", 1, true) then status = status + 1 end end
  check("login sync: joined and status line printed once", joined["CORELink7100"] == 6 and status == 1, status)
  n0 = #chatLines; advance(60)
  local extra = 0
  for i = n0 + 1, #chatLines do if chatLines[i].text:find("ON | tag:", 1, true) then extra = extra + 1 end end
  check("login sync: no further status lines after it connected", extra == 0)
  -- CHANNEL_UI_UPDATE re-joins if the channel dropped
  joined["CORELink7100"] = nil; local jc = #joinCalls
  H(nil, "CHANNEL_UI_UPDATE")
  check("CHANNEL_UI_UPDATE triggers a rejoin when not in the channel", #joinCalls == jc + 1)
  -- the client rejoined the remembered channel without its password and asks the player for it
  local hidden = {}
  StaticPopup_Hide = function(which) hidden[#hidden + 1] = which end
  jc = #joinCalls
  H(nil, "CHANNEL_PASSWORD_REQUEST", "CORELink7100")
  check("a password request for the link channel is answered from the config",
    #joinCalls == jc + 1 and joinCalls[#joinCalls][1] == "CORELink7100" and joinCalls[#joinCalls][2] == "pw1")
  check("the password prompt is closed", hidden[1] == "CHAT_CHANNEL_PASSWORD")
  H(nil, "CHANNEL_PASSWORD_REQUEST", "SomeOtherChannel")
  check("a password request for another channel is left alone", #joinCalls == jc + 1 and #hidden == 1)
  StaticPopup_Hide = nil
  JoinChannelByName = savedJoin
end

-- Connection diagnostics (#17 / #22): wrong password is reported once, retries pause, /cl reload clears it
do
  CORELinkDB = {}; joined = {}; joinCalls = {}
  guildInfoText = "CORELink: CORELink7100 wrongpw MAIN 1\n"
  JoinChannelByName = function(n, pw) joinCalls[#joinCalls + 1] = { n, pw } end   -- never succeeds
  H(nil, "ADDON_LOADED", "CORELink")
  H(nil, "PLAYER_LOGIN")
  advance(6)
  local jc = #joinCalls
  n0 = #chatLines
  H(nil, "CHAT_MSG_CHANNEL_NOTICE", "WRONG_PASSWORD", nil, nil, "CORELink7100", nil, nil, nil, 0, "CORELink7100")
  local notices = 0
  for i = n0 + 1, #chatLines do if chatLines[i].text:find("could not join CORELink7100: wrong channel password", 1, true) then notices = notices + 1 end end
  check("wrong password is reported to the player once", notices == 1)
  advance(130)                                           -- login retries + two housekeeping ticks
  check("join retries pause after a wrong-password notice", #joinCalls == jc, #joinCalls - jc)
  H(nil, "CHAT_MSG_CHANNEL_NOTICE", "YOU_CHANGED", nil, nil, "CORELink7100", nil, nil, nil, 0, "CORELink7100")
  check("a successful join clears the hold", report():find("joinHold no", 1, true) ~= nil, report())
  H(nil, "CHANNEL_UI_UPDATE")                           -- our own attempt, answered with WRONG_PASSWORD
  H(nil, "CHAT_MSG_CHANNEL_NOTICE", "WRONG_PASSWORD", nil, nil, "CORELink7100", nil, nil, nil, 0, "CORELink7100")
  rep = report()
  check("report shows guild info state, join attempts and the last notice",
    rep:find("guildInfo line ", 1, true) and rep:find("joinAttempts ", 1, true) and rep:find("lastNotice WRONG_PASSWORD at ", 1, true) and rep:find("joinHold WRONG_PASSWORD", 1, true), rep)
  check("debug log uses wall-clock timestamps", rep:match("log: %d%d:%d%d:%d%d ") ~= nil)
  slash("reload")                                   -- a member may reload (#23)
  check("/cl reload clears the hold and retries the join", #joinCalls == jc + 2, #joinCalls - jc)
end

-- The client rejoins the remembered channel without its password at login, before the addon's first attempt;
-- the server's WRONG_PASSWORD for that is not ours: join with the password instead of pausing for ten minutes.
do
  -- config saved by the previous session, so the addon is configured from the first frame
  CORELinkDB = { channel = "CORELink7100", password = "pw1", tag = "MAIN", source = "Guild Info" }
  joined = {}; joinCalls = {}
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1\n"
  JoinChannelByName = function(n, pw) joinCalls[#joinCalls + 1] = { n, pw }; joined[n] = 6 end
  H(nil, "ADDON_LOADED", "CORELink")
  H(nil, "PLAYER_LOGIN")
  advance(80)                                          -- login sync joined at +5s; nothing tried since
  local jc = #joinCalls
  n0 = #chatLines
  H(nil, "CHAT_MSG_CHANNEL_NOTICE", "WRONG_PASSWORD", nil, nil, "CORELink7100", nil, nil, nil, 0, "CORELink7100")
  check("client's password-less rejoin: the addon joins with the password",
    #joinCalls == jc + 1 and joinCalls[#joinCalls][2] == "pw1", #joinCalls - jc)
  local quiet = #chatLines == n0                       -- before report(), which prints a line itself
  check("client's password-less rejoin: no hold, no complaint",
    quiet and report():find("joinHold no", 1, true) ~= nil, quiet and report() or chatLines[#chatLines].text)
  H(nil, "CHAT_MSG_CHANNEL_NOTICE", "WRONG_PASSWORD", nil, nil, "CORELink7100", nil, nil, nil, 0, "CORELink7100")
  check("a wrong password right after our own attempt still pauses the join",
    report():find("joinHold WRONG_PASSWORD", 1, true) ~= nil and #joinCalls == jc + 1, report())
  slash("reload")                                      -- clear the hold for the blocks that follow
end

-- Login gives up with a reason when Guild Info never has a line
do
  CORELinkDB = {}; joined = {}; joinCalls = {}
  guildInfoText = "Welcome, no link configured here\n"
  H(nil, "ADDON_LOADED", "CORELink")
  H(nil, "PLAYER_LOGIN")
  n0 = #chatLines
  advance(90)
  local found, late = 0, 0
  for i = n0 + 1, #chatLines do
    if chatLines[i].text:find("not configured: no CORELink: line. Guild leaders:", 1, true) then found = found + 1 end
    if chatLines[i].text:find("not connected after login", 1, true) then late = late + 1 end
  end
  check("unconfigured login reports what Guild Info held, once, with no second message", found == 1 and late == 0, found .. "/" .. late)
  guildInfoText = savedTextForRestore or "CORELink: CORELink7100 pw1 MAIN 1\n"
end

-- Configured but the join never lands: the login sync explains after its last attempt
do
  CORELinkDB = {}; joined = {}; joinCalls = {}
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1\n"
  JoinChannelByName = function(n, pw) joinCalls[#joinCalls + 1] = { n, pw } end   -- never succeeds, no notice
  H(nil, "ADDON_LOADED", "CORELink")
  H(nil, "PLAYER_LOGIN")
  n0 = #chatLines
  advance(90)
  local late = 0
  for i = n0 + 1, #chatLines do if chatLines[i].text:find("not connected after login: ", 1, true) and chatLines[i].text:find("CORELink7100", 1, true) then late = late + 1 end end
  check("configured client whose join never lands gets one explanation after the retries", late == 1, late)
  JoinChannelByName = function(n, pw) joinCalls[#joinCalls + 1] = { n, pw }; joined[n] = 6 end
end

-- Reading Guild Info is a call the game blocks at times and reports to the player as an addon failure. It is
-- made rarely, never in combat or chat lockdown, and a read that had to wait is done when the fight is over.
do
  CORELinkDB = {}; joined = {}; joinCalls = {}
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1\n"
  local reads, realRead = 0, GetGuildInfoText
  local function counted() reads = reads + 1; return realRead() end
  GetGuildInfoText = counted
  H(nil, "ADDON_LOADED", "CORELink"); H(nil, "PLAYER_LOGIN"); H(nil, "GUILD_ROSTER_UPDATE"); advance(8)
  check("guild info: read at login", reads >= 1 and CORELinkDB.channel == "CORELink7100", reads)
  advance(300); reads = 0
  for _ = 1, 4 do advance(60); H(nil, "GUILD_ROSTER_UPDATE") end
  check("guild info: once read, roster updates and the minute tick read it at most once in five minutes", reads <= 1, reads)
  reads = 0; out = lines(function() slash("reload") end)
  check("guild info: /cl reload reads it at once", reads == 1 and out:find("re-read Guild Info and retried the channel", 1, true) ~= nil, reads .. " " .. out)
  -- in combat: not read, the player is told, and the read is done when the fight is over
  InCombatLockdown = function() return true end
  guildInfoText = "CORELink: CORELink7100 pw1 OTHER 1\n"
  reads = 0; advance(20); H(nil, "GUILD_ROSTER_UPDATE")
  check("guild info: a read that is not due in combat leaves the report alone", reads == 0 and report():find("guildInfo line read", 1, true) ~= nil, report())
  out = lines(function() slash("reload") end)
  check("guild info: /cl reload in combat reads nothing and says the read will follow", reads == 0 and CORELinkDB.tag == "MAIN" and out:find("Guild Info will be re-read when the fight or lockdown is over", 1, true) ~= nil and report():find("guildInfo waiting: not read in combat or chat lockdown", 1, true) ~= nil, out)
  InCombatLockdown = nil
  H(nil, "PLAYER_REGEN_ENABLED"); advance(3)
  check("guild info: the read that waited is done when the fight is over, and the changed line is picked up", reads == 1 and CORELinkDB.tag == "OTHER", reads .. " " .. tostring(CORELinkDB.tag))
  UnitAffectingCombat = function(unit) return unit == "player" end
  reads = 0; slash("reload")
  check("guild info: not read while the player is fighting, whatever the lockdown flag says", reads == 0, reads)
  UnitAffectingCombat = nil
  local inLockdown = C_ChatInfo.InChatMessagingLockdown
  C_ChatInfo.InChatMessagingLockdown = function() return true end
  advance(400)
  check("guild info: not read in chat lockdown", reads == 0, reads)
  C_ChatInfo.InChatMessagingLockdown = inLockdown
  advance(60)
  check("guild info: the read that waited through a lockdown is done on the next tick", reads == 1, reads)
  -- a read that gives nothing is tried again soon, not in five minutes
  guildInfoText = ""; slash("reload")
  guildInfoText = "CORELink: CORELink7100 pw1 THIRD 1\n"; reads = 0; advance(90)
  check("guild info: after a read that gave no text, the next one comes within a minute or so", reads >= 1 and CORELinkDB.tag == "THIRD", reads .. " " .. tostring(CORELinkDB.tag))
  -- the game blocks the read anyway: it reports that by event during the call, and the call returns nothing
  advance(400)
  GetGuildInfoText = function() reads = reads + 1; H(nil, "ADDON_ACTION_BLOCKED", "CORELink", "UNKNOWN()") end
  reads = 0; advance(400)
  check("guild info: a read the game blocked changes no setting and is logged with the state it happened in", reads == 1 and CORELinkDB.tag == "THIRD" and CORELinkDB.channel == "CORELink7100" and report():find("guildInfo blocked by the game", 1, true) ~= nil and report():find("guild info read blocked: lockdown=", 1, true) ~= nil, reads .. " " .. report())
  reads = 0; advance(1200); for _ = 1, 3 do H(nil, "GUILD_ROSTER_UPDATE"); advance(6) end
  check("guild info: after a blocked read it is not tried again for half an hour", reads == 0, reads)
  advance(700)
  check("guild info: then it is tried again", reads == 1, reads)
  GetGuildInfoText = counted
  H(nil, "ADDON_ACTION_BLOCKED", "CORELink", "UNKNOWN()")
  reads = 0; slash("reload")
  check("guild info: a block reported outside our read is not taken for ours", reads == 1 and report():find("blocked by the game", 1, true) == nil, report())
  GetGuildInfoText = realRead
end

-- A character that moves to a guild without a CORELink line does not keep the old guild's settings
do
  CORELinkDB = {}; joined = {}; joinCalls = {}
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1\n"
  H(nil, "ADDON_LOADED", "CORELink"); H(nil, "PLAYER_LOGIN"); advance(8)
  check("settings came from Guild Info", CORELinkDB.channel == "CORELink7100" and CORELinkDB.source == "Guild Info")
  guildInfoText = "A different guild, no link here\n"
  local realGuild = GetGuildInfo
  GetGuildInfo = function() return "Another Guild", "Member", 3 end   -- the character changed guild
  advance(60)
  GetGuildInfo = realGuild
  check("a guild with no CORELink line clears settings inherited from Guild Info and leaves the channel",
    CORELinkDB.channel == nil and joined["CORELink7100"] == nil and last():find("settings from the previous guild were cleared", 1, true) ~= nil, last())
  guildInfoText = savedTextForRestore
end

-- WoW: Forever reports "First Surname" in chat and the roster while UnitName gives the first name only.
do
  CORELinkDB = {}; joined = {}; joinCalls = {}
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1\n"
  roster[1][1] = "Shockly Stormgale-Beta"
  H(nil, "ADDON_LOADED", "CORELink")
  H(nil, "PLAYER_LOGIN")
  advance(8)
  check("forever names: our full name is learned from the roster before any roster event", report():find("| me Shockly Stormgale |", 1, true) ~= nil, report())
  myRank = 0
  slash("nickname Jake")
  check("nickname is stored under the roster/chat name", CORELinkDB.nicks["Shockly Stormgale"] == "Jake" and CORELinkDB.nicks["Shockly"] == nil, CORELinkDB.nicks["Shockly"])
  local _, ownLine = filters.CHAT_MSG_GUILD(nil, "CHAT_MSG_GUILD", "hi all", "Shockly Stormgale-Beta")
  check("own guild line shows rank and nickname with the surname name format", type(ownLine) == "string" and ownLine:find("Jake) hi all", 1, true) ~= nil and ownLine:find("(Member", 1, true) ~= nil, ownLine)
  mark = #chatSends; typeLine("my own line")
  local own = channelSends(mark)[1]
  check("own typed line is relayed under the full name with the nickname", own ~= nil and own:find("~MAIN~Shockly Stormgale~MAGE~OMember~Jake~my own line", 1, true) ~= nil, own)
  local am = #sentAddon
  H(nil, "CHAT_MSG_GUILD", "my own line", "Shockly Stormgale-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-me")
  advance(3)
  check("our own line arriving as a guild event under the full name is recognised as ours and not carried", #whisperSends(am, "WB~") == 0)
  -- gossip naming ourselves is not greeted
  am = #sentAddon
  H(nil, "CHAT_MSG_ADDON", "CORELink", "DIR~Shockly Stormgale@PvE@MAIN@CORE Forever", "WHISPER", "Zag Mathris")
  advance(2)
  check("gossip that names ourselves does not make us greet ourselves", #whisperSends(am, "HELLO~") == 0 and lines(function() slash("peers") end):find("Shockly Stormgale", 1, true) == nil)
  myRank = 3; roster[1][1] = "Shockly-Beta"; slash("nickname clear")
end

-- Community mirror: typed guild lines are posted into the club from the Guild Info "club=" token
do
  CORELinkDB = {}; joined = {}; joinCalls = {}; clubPosts = {}; clubMember = true
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1 club=23112951\n"
  JoinChannelByName = function(n, pw) joinCalls[#joinCalls + 1] = { n, pw }; joined[n] = 6 end
  H(nil, "ADDON_LOADED", "CORELink"); H(nil, "PLAYER_LOGIN"); advance(8)
  check("mirror: club id parsed from the Guild Info line", CORELinkDB.clubId == 23112951, CORELinkDB.clubId)
  check("mirror: stream is focused as soon as login connects", report():find("focused=true", 1, true) ~= nil)
  typeLine("hello everyone")
  check("mirror: a typed guild line is posted to the club's General stream as [TAG] Name: text",
    #clubPosts == 1 and clubPosts[1].club == 23112951 and clubPosts[1].stream == 1 and clubPosts[1].text:match("^%[MAIN%] Shockly[^:]*: hello everyone$") ~= nil, clubPosts[1] and clubPosts[1].text)
  typeLine("/cl report"); typeLine("in say", "SAY")
  check("mirror: slash commands and non-guild chat are not posted", #clubPosts == 1, #clubPosts)
  myRank = 0; lastSetText = nil; slash("publish"); myRank = 3
  check("mirror: /cl publish keeps the club token on the line", lastSetText == "CORELink: CORELink7100 pw1 MAIN 1 club=23112951", lastSetText)
  check("mirror: report shows club, membership, stream and counts", report():find("mirror post=on read=on club=23112951 id=23112951 type=0 member=true stream=1:General channels=1 posted=1 failed=0 shown=0 skipped=0 hidden=0 focused=true hooks=editbox+send", 1, true) ~= nil, report())
  -- SendChatMessage hook: "/g text" from another chat type, macros and other addons are mirrored too
  local sendHook = hooks["SendChatMessage"]
  check("mirror: SendChatMessage is hooked", type(sendHook) == "function" and type(hooks[C_ChatInfo] and hooks[C_ChatInfo].SendChatMessage) == "function")
  sendHook("from a macro", "GUILD")
  check("mirror: a guild send outside the edit box is posted", #clubPosts == 2 and clubPosts[2].text:match(": from a macro$") ~= nil, clubPosts[2] and clubPosts[2].text)
  sendHook("whisper text", "WHISPER", nil, "Bob"); sendHook("   ", "GUILD")
  check("mirror: non-guild and blank sends are not posted", #clubPosts == 2, #clubPosts)
  mark = #chatSends
  typeLine("same keypress"); sendHook("same keypress", "GUILD"); hooks[C_ChatInfo].SendChatMessage("same keypress", "GUILD")
  check("mirror: one typed line that fires every hook is posted once", #clubPosts == 3, #clubPosts)
  check("relay: one typed line that fires every hook is relayed once", #channelSends(mark) == 1, #channelSends(mark))
  advance(2); sendHook("same keypress", "GUILD")
  check("mirror: the same text sent again later is posted again", #clubPosts == 4, #clubPosts)
  -- stream focus: lost on CLUB_ERROR or a failed post, re-done before the next post
  H(nil, "CLUB_ERROR", 3, 7)
  check("mirror: CLUB_ERROR drops the stream focus", report():find("focused=false", 1, true) ~= nil)
  advance(2); sendHook("after error", "GUILD")
  check("mirror: the stream is focused again before posting", #clubPosts == 5 and report():find("focused=true", 1, true) ~= nil)
  clubSendFails = true; advance(2); sendHook("will fail", "GUILD"); clubSendFails = false
  rep = report()
  check("mirror: a failed post is counted and drops the focus", rep:find("failed=1", 1, true) ~= nil and rep:find("focused=false", 1, true) ~= nil, rep)
  -- raw community channel lines are hidden while we show them in guild chat
  local cf = filters["CHAT_MSG_COMMUNITIES_CHANNEL"]
  check("mirror hide: community channel filter installed", type(cf) == "function")
  check("mirror hide: our community's raw line is hidden", cf and cf(nil, "CHAT_MSG_COMMUNITIES_CHANNEL", "[ALT] Zag Mathris: boink", "Zag", "", "Community:23112951:1") == true)
  check("mirror hide: other communities and unknown channels are left alone",
    cf and cf(nil, "CHAT_MSG_COMMUNITIES_CHANNEL", "x", "Zag", "", "Community:22703281:1") ~= true and cf(nil, "CHAT_MSG_COMMUNITIES_CHANNEL", "x", "Zag", "", "Community:23112951:9") ~= true)
  slash("mirror hide off")
  check("mirror hide: /cl mirror hide off shows raw lines again", cf and cf(nil, "CHAT_MSG_COMMUNITIES_CHANNEL", "x", "Zag", "", "Community:23112951:1") ~= true)
  slash("mirror hide on"); slash("mirror read off")
  check("mirror hide: raw lines are not hidden while read is off", cf and cf(nil, "CHAT_MSG_COMMUNITIES_CHANNEL", "x", "Zag", "", "Community:23112951:1") ~= true)
  slash("mirror read on")
  check("mirror hide: report counts hidden raw lines", report():find("hidden=1", 1, true) ~= nil)
  -- inbound: a formatted line from another guild in the club shows in guild chat; own guild's and own lines don't
  clubMessages[101] = { messageId = 101, content = "[ALT] Carol Smith (Cee): hi from the community", author = { name = "Carol Smith", isSelf = false } }
  clubMessages[102] = { messageId = 102, content = "[MAIN] Bob Jones: our own guild", author = { name = "Bob Jones", isSelf = false } }
  clubMessages[103] = { messageId = 103, content = "[MAIN] Shockly Stormgale: me", author = { name = "Shockly Stormgale", isSelf = true } }
  clubMessages[104] = { messageId = 104, content = "just chatting in the community", author = { name = "Dana Reed", isSelf = false } }
  n0 = #chatLines
  H(nil, "CLUB_MESSAGE_ADDED", 23112951, 1, 101)
  H(nil, "CLUB_MESSAGE_ADDED", 23112951, 1, 101)      -- duplicate delivery
  H(nil, "CLUB_MESSAGE_ADDED", 23112951, 1, 102)
  H(nil, "CLUB_MESSAGE_ADDED", 23112951, 1, 103)
  H(nil, "CLUB_MESSAGE_ADDED", 23112951, 2, 101)      -- other stream
  local clubShown = {}
  for i = n0 + 1, #chatLines do clubShown[#clubShown + 1] = chatLines[i].text end
  local clubJoined = table.concat(clubShown, "\n")
  check("mirror read: another guild's community line shows once as [ALT] with the nickname",
    clubJoined:find("[ALT]", 1, true) ~= nil and clubJoined:find("[Carol Smith]", 1, true) ~= nil and clubJoined:find("(Cee) hi from the community", 1, true) ~= nil
    and select(2, clubJoined:gsub("hi from the community", "")) == 2, clubJoined)   -- 2 = both GUILD windows, once each
  check("mirror read: own guild's and own lines from the community are not shown", clubJoined:find("our own guild", 1, true) == nil and clubJoined:find("Stormgale: me", 1, true) == nil)
  -- colours: class from the member record when given, else from what relay packets taught us; officer from the relay cache
  GetClassInfo = function(id) if id == 8 then return "Mage", "MAGE" end end
  clubMessages[110] = { messageId = 110, content = "[ALT] Fay Brook: classy", author = { name = "Fay Brook", isSelf = false, classID = 8 } }
  n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23112951, 1, 110)
  check("mirror read: class colour from the community member record", #chatLines > n0 and last():find("|cff40c7eb[Fay Brook]|r", 1, true) ~= nil, last())
  channelLine("CL4~c0000001~ALT~Gus Pine~WARRIOR~OCaptain~~via relay", "Gus Pine")
  clubMessages[111] = { messageId = 111, content = "[ALT] Gus Pine: now via the community", author = { name = "Gus Pine", isSelf = false } }
  n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23112951, 1, 111)
  local cl = chatLines[#chatLines]
  check("mirror read: class and officer colour learned from an earlier relay packet", #chatLines > n0 and cl.text:find("|cffc79c6e[Gus Pine]|r", 1, true) ~= nil and cl.text:find("(Captain) now via the community", 1, true) ~= nil and math.floor(cl.g * 255 + 0.5) == 0xdb, cl.text .. " g=" .. tostring(cl.g))
  n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23112951, 1, 104); advance(2)
  check("mirror read: plain community chat shows under the author's name only", #chatLines > n0 and last():find("[Dana Reed]|h: just chatting", 1, true) ~= nil and last():find("Core Test", 1, true) == nil, last())
  slash("mirror read off"); n0 = #chatLines
  clubMessages[105] = { messageId = 105, content = "[ALT] Carol Smith: while read off", author = { name = "Carol Smith", isSelf = false } }
  H(nil, "CLUB_MESSAGE_ADDED", 23112951, 1, 105)
  check("mirror read: /cl mirror read off stops showing", #chatLines == n0)
  slash("mirror on")
  slash("mirror off"); typeLine("while off")
  check("mirror: /cl mirror off stops posting", #clubPosts == 5, #clubPosts)
  slash("mirror on")
  -- not a member: nothing posted, one reminder after login
  clubMember = false
  CORELinkDB = {}; joined = {}; clubPosts = {}
  H(nil, "ADDON_LOADED", "CORELink"); H(nil, "PLAYER_LOGIN")
  n0 = #chatLines; advance(20)
  local reminders = 0
  for i = n0 + 1, #chatLines do if chatLines[i].text:find("this character is not a member", 1, true) then reminders = reminders + 1 end end
  typeLine("not a member line")
  check("mirror: non-member gets one reminder and nothing is posted", reminders == 1 and #clubPosts == 0, reminders .. "/" .. #clubPosts)
  clubMember = true
end

-- Community named by short name (or full name without spaces) instead of its number
do
  CORELinkDB = {}; joined = {}; clubPosts = {}; clubMember = true
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1 club=coretest\n"
  H(nil, "ADDON_LOADED", "CORELink"); H(nil, "PLAYER_LOGIN"); advance(8)
  check("club name: token kept as written and resolved to the club id", CORELinkDB.club == "coretest" and CORELinkDB.clubId == 23112951, tostring(CORELinkDB.club) .. "/" .. tostring(CORELinkDB.clubId))
  typeLine("by name")
  check("club name: typed line posted to the named community", #clubPosts == 1 and clubPosts[1].club == 23112951, #clubPosts)
  myRank = 0; lastSetText = nil; slash("publish"); myRank = 3
  check("club name: /cl publish keeps the name token", lastSetText == "CORELink: CORELink7100 pw1 MAIN 1 club=coretest", lastSetText)
  check("club name: report shows token and id", report():find("club=coretest id=23112951 type=0 member=true", 1, true) ~= nil)
  clubMessages[120] = { messageId = 120, content = "[ALT] Hal Moss: named club", author = { name = "Hal Moss", isSelf = false } }
  n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23112951, 1, 120)
  check("club name: inbound lines from the named community are shown", #chatLines > n0 and last():find("named club", 1, true) ~= nil)
  -- a saved id from an older version keeps working and is written back as the token
  CORELinkDB = { clubId = 23112951 }; guildInfoText = ""; joined = {}
  H(nil, "ADDON_LOADED", "CORELink")
  check("club name: old saved clubId migrates to the club token", CORELinkDB.club == "23112951")
  -- unknown name: nothing resolves, nothing posts, reminder explains
  CORELinkDB = {}; joined = {}; clubPosts = {}
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1 club=NoSuchClub\n"
  H(nil, "ADDON_LOADED", "CORELink"); H(nil, "PLAYER_LOGIN"); n0 = #chatLines; advance(20)
  typeLine("nowhere")
  local explained = false
  for i = n0 + 1, #chatLines do if chatLines[i].text:find("no community you belong to has that name", 1, true) then explained = true end end
  check("club name: unknown name posts nothing and the reminder says so", CORELinkDB.clubId == nil and #clubPosts == 0 and explained)
  guildInfoText = savedTextForRestore
end

-- World of Warcraft (character) community: short name resolves to it, posts carry only the tag, sealed text
-- is shown under the character's name with class colour, guildmates and own lines are skipped, and a line
-- that also came over the relay is shown once.
do
  CORELinkDB = {}; joined = {}; clubPosts = {}; clubMember = true
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1 club=Guild\n"
  H(nil, "ADDON_LOADED", "CORELink"); H(nil, "PLAYER_LOGIN"); H(nil, "GUILD_ROSTER_UPDATE"); advance(8)
  check("wow club: a short name shared by two communities picks the WoW one", CORELinkDB.clubId == 23149801, CORELinkDB.clubId)
  typeLine("short post")
  check("wow club: posts carry only the tag, no character name", #clubPosts == 1 and clubPosts[1].club == 23149801 and clubPosts[1].text == "[MAIN] short post", clubPosts[1] and clubPosts[1].text)
  slash("nickname Jake"); myRank = 0; advance(2); typeLine("as the gm"); myRank = 3
  check("wow club: an officer's post carries (Rank Nick) in the text", #clubPosts == 2 and clubPosts[2].text == "[MAIN] (Member Jake) as the gm", clubPosts[2] and clubPosts[2].text)
  slash("nickname"); advance(2)
  check("wow club: report shows type=wow", report():find("club=Guild id=23149801 type=wow member=true", 1, true) ~= nil)
  clubMembers[7] = { memberId = 7, name = "Zag Mathris", guid = "guid-zag", classID = 8 }
  clubMembers[8] = { memberId = 8, name = "Bob", guid = "guid-bob", classID = 1 }
  clubMembers[9] = { memberId = 9, name = "Shockly Stormgale", guid = "guid-me", classID = 8 }
  clubMessages[201] = { messageId = 201, content = sealed("[Trois] I'm here!"), author = { memberId = 7 } }
  n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 201); advance(2)
  check("wow club: sealed text shows once per guild window under the class-coloured character name",
    #chatLines == n0 + 2 and last():find("|cff40c7eb[Zag Mathris]|r|h: [Trois] I'm here!", 1, true) ~= nil and last():find("Core Test", 1, true) == nil, last())
  clubMessages[202] = { messageId = 202, content = sealed("[MAIN] from bob"), author = { memberId = 8 } }
  clubMessages[203] = { messageId = 203, content = sealed("[MAIN] from me"), author = { memberId = 9 } }
  n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 202); H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 203); advance(2)
  check("wow club: guildmates' and own sealed lines are not shown (roster guid, own guid)", #chatLines == n0, #chatLines - n0)
  -- author record lags the message: retried, then shown
  clubMessages[204] = { messageId = 204, content = sealed("[Trois] late author"), author = { memberId = 11 } }
  n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 204)
  check("wow club: a message without an author yet is not shown immediately", #chatLines == n0)
  clubMembers[11] = { memberId = 11, name = "Cosmo Vale", guid = "guid-cosmo", classID = 1, role = 3 }
  advance(4)
  check("wow club: it is shown once the member record loads", #chatLines == n0 + 2 and last():find("[Cosmo Vale]", 1, true) ~= nil, last())
  local cl = chatLines[#chatLines]
  check("wow club: a community Moderator never heard on the relay gets the officer colour, text prefix untouched",
    math.floor(cl.g * 255 + 0.5) == 0xdb and cl.text:find("|h: [Trois] late author", 1, true) ~= nil, cl.text .. " g=" .. tostring(cl.g))
  clubMessages[212] = { messageId = 212, content = sealed("[Trois] (Captain Zaggy) ranked"), author = { memberId = 7 } }
  channelLine("CL4~00000b01~Trois~Zag Mathris~MAGE~~Zaggy~plain member", "Zag Mathris")
  advance(10); n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 212); advance(2)
  cl = chatLines[#chatLines]
  check("wow club: relay knowledge wins: a non-officer's sealed line is not officer-coloured and the prefix is not doubled",
    #chatLines == n0 + 2 and math.floor(cl.g * 255 + 0.5) ~= 0xdb and cl.text:find("|h: [Trois] (Captain Zaggy) ranked", 1, true) ~= nil, cl.text .. " g=" .. tostring(cl.g))
  -- relay first, community copy within 5 s: shown once
  advance(10); n0 = #chatLines
  channelLine("CL4~0000cafe~Trois~Zag Mathris~MAGE~~Zaggy~both ways", "Zag Mathris")
  clubMessages[205] = { messageId = 205, content = sealed("[Trois] both ways"), author = { memberId = 7 } }
  advance(1); H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 205); advance(2)
  check("wow club: a line heard on the relay is not shown again from the community", #chatLines == n0 + 2, #chatLines - n0)
  check("wow club: report counts the skipped copy", report():find("skipped=1", 1, true) ~= nil)
  -- community first, relay copy within 5 s: shown once
  advance(10); n0 = #chatLines
  clubMessages[206] = { messageId = 206, content = sealed("[Trois] club first"), author = { memberId = 7 } }
  H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 206); advance(2)
  check("wow club: a sealed line is shown as posted, without a locally added prefix (the poster's client wrote it)", last():find("|h: [Trois] club first", 1, true) ~= nil, last())
  advance(1)
  channelLine("CL4~0000beef~Trois~Zag Mathris~MAGE~~Zaggy~club first", "Zag Mathris")
  check("wow club: the relay copy of a line already shown from the community is dropped", #chatLines == n0 + 2, #chatLines - n0)
  -- two quick lines from the same person on both paths are both shown once
  advance(10); n0 = #chatLines
  channelLine("CL4~00000a01~Trois~Zag Mathris~MAGE~~Zaggy~one", "Zag Mathris")
  channelLine("CL4~00000a02~Trois~Zag Mathris~MAGE~~Zaggy~two", "Zag Mathris")
  clubMessages[207] = { messageId = 207, content = sealed("[Trois] one"), author = { memberId = 7 } }
  clubMessages[208] = { messageId = 208, content = sealed("[Trois] two"), author = { memberId = 7 } }
  H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 207); H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 208); advance(2)
  check("wow club: two quick lines on both paths show exactly twice", #chatLines == n0 + 4, #chatLines - n0)
  -- readable "[TAG] text" lines still honour the tag: own guild skipped, muted skipped
  advance(10)
  clubMessages[209] = { messageId = 209, content = "[MAIN] readable own guild", author = { memberId = 7 } }
  clubMessages[210] = { messageId = 210, content = "[QUIET] readable muted", author = { memberId = 7 } }
  clubMessages[211] = { messageId = 211, content = "[Trois] readable other", author = { memberId = 7 } }
  slash("mute QUIET"); n0 = #chatLines
  H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 209); H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 210); H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 211)
  check("wow club: readable [TAG] text lines keep tag filtering", #chatLines == n0 + 2 and last():find("[Trois] |Hplayer:Zag Mathris|h", 1, true) ~= nil, last())
  -- a readable post with | in its tag, name and nickname (#24): cleaned like a packet's fields
  clubMessages[213] = { messageId = 213, content = "[Tr|ois] Zed|cffff0000 (Z|red): readable hostile", author = { memberId = 7 } }
  clubMessages[214] = { messageId = 214, content = "[QU|IET] Zed: readable hostile muted", author = { memberId = 7 } }
  advance(10); n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 213); H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 214)
  check("wow club: a readable post with | in tag, name and nickname is displayed with them cleaned, and a muted tag stays muted",
    #chatLines == n0 + 2 and last() == "[Trois] |Hplayer:Zedcffff0000|h|cff40c7eb[Zedcffff0000]|r|h: (Zred) readable hostile", last())
  check("wow club: the cleaned tag is the guild already known, not a new one", lines(function() slash("guilds") end):find("Tr|ois", 1, true) == nil)
  clubMessages[215] = { messageId = 215, content = "[Trois] |: nothing left of the name", author = { memberId = 7 } }
  advance(10); H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 215)
  check("wow club: a readable post whose name is nothing but | shows under the community member's name", last():find("[Trois] |Hplayer:Zag Mathris|h", 1, true) ~= nil, last())
  clubMembers[12] = { memberId = 12, name = "|Kq12|k", guid = "guid-kay", classID = 8 }
  clubMessages[216] = { messageId = 216, content = sealed("[Trois] from a sealed name"), author = { memberId = 12 } }
  advance(10); H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 216)
  check("wow club: a member name the game gives as a |K token is drawn as given", last():find("|Hplayer:|Kq12|k|h|cff40c7eb[|Kq12|k]|r|h: [Trois] from a sealed name", 1, true) ~= nil, last())
  slash("unmute QUIET")
  -- a readable copy of a relay line whose quest link was written for another viewer is not a second line
  advance(10)
  channelLine("CL4~0badf010~Trois~Zag Mathris~MAGE~~~go |cffffff00|Hquest:300:20|h[Deep]|h|r", "Zag Mathris")
  advance(8); n0 = #chatLines
  clubMessages[213] = { messageId = 213, content = "[Trois] go |cff40c040|Hquest:300:27|h[Deep]|h|r", author = { memberId = 7 } }
  H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 213); advance(2)
  check("wow club: a readable copy of a relay quest link line is not shown again", #chatLines == n0, #chatLines - n0)
  guildInfoText = savedTextForRestore
end

-- Per-guild community channels: the channel named after the tag carries the guild's lines, so readers get the
-- tag from the channel and the name from the member record, and show "[TAG] [Name]: (Rank Nick) text".
do
  CORELinkDB = {}; joined = {}; clubPosts = {}; clubMember = true
  clubStreams = { { streamId = 2, name = "Officers" }, { streamId = 1, name = "General" } }
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1 club=Guild\n"
  H(nil, "ADDON_LOADED", "CORELink"); H(nil, "PLAYER_LOGIN"); H(nil, "GUILD_ROSTER_UPDATE"); advance(8)
  typeLine("before the channel")
  check("channels: without a channel for our tag, General gets [TAG] text", #clubPosts == 1 and clubPosts[1].stream == 1 and clubPosts[1].text == "[MAIN] before the channel", clubPosts[1] and clubPosts[1].text)
  clubStreams = { { streamId = 2, name = "Officers" }, { streamId = 1, name = "General" }, { streamId = 3, name = "Main" },
                  { streamId = 4, name = "Trois", subject = "CORELink guild channel" }, { streamId = 5, name = "Deux", subject = "nothing special" },
                  { streamId = 6, name = "Raids", subject = "CORELink", leadersAndModeratorsOnly = true } }
  H(nil, "CLUB_STREAM_ADDED", 23149801, 3); H(nil, "CLUB_STREAM_ADDED", 23149801, 4)
  advance(2); typeLine("in our channel")
  check("channels: a channel named after our tag (any case) takes our posts, without the tag in the text", #clubPosts == 2 and clubPosts[2].stream == 3 and clubPosts[2].text == "in our channel", clubPosts[2] and (clubPosts[2].stream .. " " .. clubPosts[2].text))
  rep = report()
  check("channels: report names the post channel and counts only guild channels plus General", rep:find("stream=3:Main channels=3", 1, true) ~= nil and rep:find("focused=true", 1, true) ~= nil, rep)
  clubMessages[405] = { messageId = 405, content = sealed("officer talk"), author = { memberId = 7 } }
  clubMessages[406] = { messageId = 406, content = sealed("deux without a description"), author = { memberId = 7 } }
  n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23149801, 2, 405); H(nil, "CLUB_MESSAGE_ADDED", 23149801, 5, 406); H(nil, "CLUB_MESSAGE_ADDED", 23149801, 6, 405); advance(2)
  check("channels: channels that are not guild channels (no CORELink description, unknown tag, leaders-only) are ignored", #chatLines == n0, #chatLines - n0)
  channelLine("CL4~0000d001~Deux~Dee Vale~MAGE~~~heard on the relay", "Dee Vale")
  H(nil, "CLUB_STREAM_ADDED", 23149801, 5); advance(1)
  n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23149801, 5, 406); advance(2)
  check("channels: a channel named after a tag heard on the relay becomes a guild channel", #chatLines == n0 + 2 and last():find("[Deux] |Hplayer:Zag Mathris|h", 1, true) ~= nil, last())
  slash("nickname Jake"); myRank = 0; advance(2); typeLine("ranked"); myRank = 3; slash("nickname"); advance(2)
  check("channels: rank and nickname still travel in the text", #clubPosts == 3 and clubPosts[3].text == "(Member Jake) ranked", clubPosts[3] and clubPosts[3].text)
  clubMembers[7] = { memberId = 7, name = "Zag Mathris", guid = "guid-zag", classID = 8 }
  clubMessages[401] = { messageId = 401, content = sealed("(Captain Zaggy) hello from the channel"), author = { memberId = 7 } }
  n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23149801, 4, 401); advance(2)
  local cl = chatLines[#chatLines]
  check("channels: a sealed line in another guild's channel shows as [TAG] [Name]: text",
    #chatLines == n0 + 2 and cl.text:find("[Trois] |Hplayer:Zag Mathris|h|cff40c7eb[Zag Mathris]|r|h: (Captain Zaggy) hello from the channel", 1, true) ~= nil, cl and cl.text)
  clubMessages[402] = { messageId = 402, content = sealed("posted in our own channel"), author = { memberId = 7 } }
  n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23149801, 3, 402); advance(2)
  check("channels: lines in our own guild's channel are not shown", #chatLines == n0, #chatLines - n0)
  slash("mute Trois"); n0 = #chatLines
  clubMessages[403] = { messageId = 403, content = sealed("muted"), author = { memberId = 7 } }
  H(nil, "CLUB_MESSAGE_ADDED", 23149801, 4, 403); advance(2)
  check("channels: a muted tag's channel is not shown", #chatLines == n0, #chatLines - n0)
  slash("unmute Trois")
  clubMessages[404] = { messageId = 404, content = sealed("[Deux] general line"), author = { memberId = 7 } }
  n0 = #chatLines; H(nil, "CLUB_MESSAGE_ADDED", 23149801, 1, 404); advance(2)
  check("channels: General still shows under the name with the text as posted", #chatLines == n0 + 2 and last():find("|Hplayer:Zag Mathris|h|cff40c7eb[Zag Mathris]|r|h: [Deux] general line", 1, true) ~= nil, last())
  local cf = filters["CHAT_MSG_COMMUNITIES_CHANNEL"]
  check("channels: raw copies from General and the guild channels are hidden, other channels left alone",
    cf(nil, "CHAT_MSG_COMMUNITIES_CHANNEL", "x", "Zag", "", "Community:23149801:4") == true and cf(nil, "CHAT_MSG_COMMUNITIES_CHANNEL", "x", "Zag", "", "Community:23149801:1") == true
    and cf(nil, "CHAT_MSG_COMMUNITIES_CHANNEL", "x", "Zag", "", "Community:23149801:2") ~= true and cf(nil, "CHAT_MSG_COMMUNITIES_CHANNEL", "x", "Zag", "", "Community:23149801:9") ~= true)
  clubStreams = { { streamId = 2, name = "Officers" }, { streamId = 1, name = "General" } }
  guildInfoText = savedTextForRestore
end

-- Echo: with echo=on in Guild Info, one addon user per guild re-posts other guilds' readable lines as real
-- guild messages for members without the addon; addon users hide them and never relay or carry them.
do
  CORELinkDB = {}; joined = {}; clubPosts = {}; clubMember = true; chatSends = {}
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1 club=Guild echo=on\n"
  H(nil, "ADDON_LOADED", "CORELink"); H(nil, "PLAYER_LOGIN"); H(nil, "GUILD_ROSTER_UPDATE"); advance(8)
  check("echo: report shows the guild setting and this client's", report():find("echo on me=on sent=0 hidden=0", 1, true) ~= nil, report())
  myRank = 0; lastSetText = nil; slash("publish"); myRank = 3
  check("echo: /cl publish keeps echo=on on the line", lastSetText == "CORELink: CORELink7100 pw1 MAIN 1 club=Guild echo=on", lastSetText)
  local nSent, nPosts = #sentAddon, #clubPosts
  channelLine("CL4~0000e001~ALT~Carol~PRIEST~OCaptain~Cee~hi echo", "Carol")
  advance(2)
  check("echo: another guild's relayed line is re-posted into real guild chat with name, rank and nickname",
    #chatSends == 1 and chatSends[1].kind == "GUILD" and chatSends[1].text == "[ALT] Carol (Captain Cee): hi echo", chatSends[1] and chatSends[1].text)
  check("echo: the echo is claimed to guildmates first", #guildSends(nSent, "ECHO~0000e001") == 1)
  check("echo: our own echo send is not mirrored into the community or relayed", #clubPosts == nPosts and #channelSends(0) == 0, #clubPosts - nPosts)
  channelLine("CL4~0000e002~ALT~Carol~PRIEST~~~claimed by tanner", "Carol")
  H(nil, "CHAT_MSG_ADDON", "CORELink", "ECHO~0000e002", "GUILD", "Tanner-Beta")
  advance(2)
  check("echo: a line a guildmate already claimed is not echoed again", #chatSends == 1, #chatSends)
  local gf = filters["CHAT_MSG_GUILD"]
  check("echo: an echoed line from an addon user is hidden in our guild chat", gf(nil, "CHAT_MSG_GUILD", "[ALT] Carol (Captain Cee): hi echo", "Tanner-Beta") == true)
  check("echo: the same text from a member without the addon is not hidden", gf(nil, "CHAT_MSG_GUILD", "[ALT] Carol: hi echo", "Dora-Beta") ~= true)
  check("echo: our own guild's tag in brackets is not treated as an echo", gf(nil, "CHAT_MSG_GUILD", "[MAIN] Carol: not an echo", "Tanner-Beta") ~= true)
  nSent = #sentAddon; mark = #chatSends
  H(nil, "CHAT_MSG_GUILD", "[ALT] Carol (Captain Cee): hi echo", "Tanner-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-tanner")
  advance(3)
  check("echo: an echoed line is not carried and is counted as hidden", #whisperSends(nSent, "WB~") == 0 and #channelSends(mark) == 0 and report():find("echo on me=on sent=1 hidden=1", 1, true) ~= nil, report())
  slash("echo off")
  channelLine("CL4~0000e003~ALT~Carol~PRIEST~~~after opt out", "Carol")
  advance(2)
  check("echo: /cl echo off stops this client echoing", #chatSends == 1, #chatSends)
  slash("echo on")
  channelLine("CL4~0000ba09~A|LT~Carol~PRIEST~OCap\ntain~~echo hostile", "Carol")
  advance(2)
  check("echo: a packet with | and control characters in its fields is echoed into guild chat without them (#24)",
    #chatSends == 2 and chatSends[2].text == "[ALT] Carol (Captain): echo hostile", chatSends[2] and chatSends[2].text)
  CORELinkDB = {}; joined = {}; chatSends = {}
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1 club=Guild\n"
  H(nil, "ADDON_LOADED", "CORELink"); H(nil, "PLAYER_LOGIN"); advance(8)
  channelLine("CL4~0000e004~ALT~Carol~PRIEST~~~no echo", "Carol")
  advance(2)
  check("echo: nothing is echoed when the Guild Info line has no echo=on", #chatSends == 0, #chatSends)
  guildInfoText = savedTextForRestore
end

-- Whisper bridge: the courier's peers, greetings, the /cl who lookup, routing to every other guild
do
  CORELinkDB = { peers = {} }; joined = {}; clubPosts = {}; clubMember = true; whoSent = {}; whoResults = {}; sentAddon = {}
  guildInfoText = "CORELink: CORELink7100 pw1 MAIN 1 echo=on guilds=Trois Royaume, Deux\n"
  H(nil, "ADDON_LOADED", "CORELink"); H(nil, "PLAYER_LOGIN"); H(nil, "GUILD_ROSTER_UPDATE"); advance(8)
  check("whisper: guilds= parsed from the end of the line, other tokens intact", CORELinkDB.guilds and #CORELinkDB.guilds == 2 and CORELinkDB.guilds[1] == "Trois Royaume" and CORELinkDB.guilds[2] == "Deux" and CORELinkDB.echo == true, CORELinkDB.guilds and table.concat(CORELinkDB.guilds, "|"))
  myRank = 0; lastSetText = nil; slash("publish"); myRank = 3
  check("whisper: /cl publish writes guilds= last", lastSetText == "CORELink: CORELink7100 pw1 MAIN 1 echo=on guilds=Trois Royaume, Deux", lastSetText)
  advance(400)                                                   -- earlier blocks' guildmates age out of the election
  check("whisper: we are the courier when no guildmate runs the addon", report():find("courier=me guilds=2", 1, true) ~= nil, report())
  -- there is no who lookup: the game blocks it outside a keypress and tells the player an addon failed.
  -- guilds= is still read from the line (above); nothing asks the game who is online.
  advance(700)
  out = lines(function() slash("who") end)
  check("whisper: nothing asks the game who is online: not after login, not on a timer, not from /cl who", #whoSent == 0, #whoSent)
  check("whisper: /cl who says the lookup was removed, in one line", out:find("the who lookup was removed in 0.2.1", 1, true) ~= nil and not out:find("\n", 1, true), out)
  check("whisper: the addon does not listen for who results", not registered["WHO_LIST_UPDATE"])
  out = lines(function() slash("guilds") end)
  check("whisper: /cl guilds lists no online counts", out:find(" online (asked", 1, true) == nil and out:find("courier for your guild", 1, true) ~= nil, out)
  -- a player without the addon never answers; one with it answers PEER and becomes a peer
  H(nil, "CHAT_MSG_ADDON", "CORELink", "PEER~Trois~CAMWOWUS2Realm1PvE~Trois Royaume", "WHISPER", "Zag Mathris")
  check("whisper: a PEER answer is remembered with its guild", CORELinkDB.peers["Zag Mathris"] and CORELinkDB.peers["Zag Mathris"].tag == "Trois" and CORELinkDB.peers["Zag Mathris"].guild == "Trois Royaume" and report():find("peers=1", 1, true) ~= nil, report())
  -- someone greets us: we answer PEER and share our directory
  local nSent = #sentAddon
  H(nil, "CHAT_MSG_ADDON", "CORELink", "HELLO~Deux~CAMWOWUS2Realm1PvE~Deux", "WHISPER", "Dee Vale"); advance(3)
  local gotPeer, gotDir = false, false
  for i = nSent + 1, #sentAddon do
    if sentAddon[i].kind == "WHISPER" and sentAddon[i].target == "Dee Vale" then
      if sentAddon[i].text == "PEER~MAIN~PvE~CORE Forever" then gotPeer = true end
      if sentAddon[i].text:find("^DIR~.*Zag Mathris@CAMWOWUS2Realm1PvE@Trois@Trois Royaume") then gotDir = true end
    end
  end
  check("whisper: a HELLO is answered with PEER and a directory of live peers", gotPeer and gotDir)
  -- routing: a guildmate without the addon types; the courier whispers the line once to every other guild
  nSent = #sentAddon
  H(nil, "CHAT_MSG_GUILD", "over the water", "Dora-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-dora")
  advance(3)
  local carried = whisperSends(nSent, "WB~")
  local targets = {}
  for _, w in ipairs(carried) do targets[w.target] = w.text end
  check("whisper: the line is carried once to each other guild, to its freshest peer",
    #carried == 2 and targets["Zag Mathris"] and targets["Dee Vale"] and targets["Zag Mathris"]:match("^WB~CL4~%x+~MAIN~Dora~~~~over the water$") ~= nil, #carried)
  check("whisper: report counts the carried line per guild", report():find("sent=5", 1, true) ~= nil, report())
  -- inbound: a carried line from a peer is shown once and fanned out to our guild once; never carried onward
  nSent = #sentAddon; n0 = #chatLines
  H(nil, "CHAT_MSG_ADDON", "CORELink", "WB~CL4~0000f003~Trois~Zag Mathris~MAGE~~Zaggy~from across", "WHISPER", "Zag Mathris")
  advance(4)
  local fanned = guildSends(nSent, "LINE~")
  check("whisper: a carried line from a peer is shown once, fanned out once, and echoed for members without the addon",
    #chatLines >= n0 + 2 and chatLines[n0 + 1].text:find("[Trois] |Hplayer:Zag Mathris|h", 1, true) ~= nil and #fanned == 1 and #whisperSends(nSent, "WB~") == 0, (#chatLines - n0) .. " " .. #fanned)
  check("whisper: report counts answers, carried, received and fanned lines", report():find("answered=2 sent=5 recv=7 fanned=4", 1, true) ~= nil, report())
  -- gossip: an unknown name in a directory gets a hello; the game's "not playing" reply is hidden
  nSent = #sentAddon
  H(nil, "CHAT_MSG_ADDON", "CORELink", "DIR~Rook Hale@CAMWOWUS2Realm1PvE@Deux@Deux", "WHISPER", "Zag Mathris"); advance(2)
  local greeted = whisperSends(nSent, "HELLO~")
  check("whisper: a name learned from gossip is greeted, not trusted", #greeted == 1 and greeted[1].target == "Rook Hale" and CORELinkDB.peers["Rook Hale"].seen == 0 and CORELinkDB.peers["Rook Hale"].tag == "Deux")
  local sf = filters["CHAT_MSG_SYSTEM"]
  check("whisper: the game's 'not playing' line for our own hello is hidden", sf(nil, "CHAT_MSG_SYSTEM", "No player named 'Rook Hale' is currently playing.") == true)
  check("whisper: other 'not playing' lines are left alone", sf(nil, "CHAT_MSG_SYSTEM", "No player named 'Someone Else' is currently playing.") ~= true)
  out = lines(function() slash("peers") end)
  check("whisper: /cl peers lists peers with tag, guild and state", out:find("Zag Mathris - Trois (Trois Royaume) seen", 1, true) ~= nil and out:find("Rook Hale - Deux (Deux) not yet answered", 1, true) ~= nil, out)
  -- a peer logged off: the game answers every whisper to them, a carried line as much as a hello, with a
  -- "not playing" line. It is hidden, and that peer gets no more carried lines until heard from again.
  do
    local zag, st, carriedN = CORELinkDB.peers["Zag Mathris"], NS.whisperStats, NS.relayStats.carried
    local seenBefore, sent, hello, answered = zag.seen, st.sent, st.hello, st.answered
    local gone = "No player named 'Zag Mathris' is currently playing."
    local function system(msg) H(nil, "CHAT_MSG_SYSTEM", msg); return sf(nil, "CHAT_MSG_SYSTEM", msg) == true end
    local function toZag(from, prefix)
      local n = 0
      for _, w in ipairs(whisperSends(from, prefix)) do if w.target == "Zag Mathris" then n = n + 1 end end
      return n
    end
    local function carriedTo(text, wait)
      local from = #sentAddon
      H(nil, "CHAT_MSG_GUILD", text, "Bob-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-bob"); advance(wait or 4)
      return toZag(from, "WB~")
    end
    advance(30)   -- well past the last whisper to anyone
    check("whisper: a 'not playing' line about a peer we have not just whispered is shown and changes nothing", not system(gone) and not zag.gone)
    check("whisper: a guildmate's line is carried to the live peer", carriedTo("is anyone there") == 1)
    check("whisper: a 'not playing' line in other words, or about another name, is shown and changes nothing", not system("Zag Mathris is away.") and not system("No player named 'Zag' is currently playing.") and not zag.gone)
    -- two more lines are waiting in the queue for that peer when the game's answer to the first arrives
    NS.whisperQueue[#NS.whisperQueue + 1] = { target = "Zag Mathris", text = "WB~queued one" }
    NS.whisperQueue[#NS.whisperQueue + 1] = { target = "Someone Else", text = "WB~for another" }
    nSent = #sentAddon
    check("whisper: the game's 'not playing' line for a carried line is hidden", system(gone))
    advance(2)
    check("whisper: with no other live peer in that guild, lines queued for that peer are dropped; others go out", #whisperSends(nSent, "WB~queued one") == 0 and #whisperSends(nSent, "WB~for another") == 1)
    check("whisper: a peer the game says is not playing gets no more carried lines, and stays known", carriedTo("still nobody") == 0 and zag.gone ~= nil and zag.seen == seenBefore)
    out = lines(function() slash("peers") end)
    check("whisper: /cl peers says that peer logged off", out:find("Zag Mathris - Trois (Trois Royaume) logged off", 1, true) ~= nil, out)
    nSent = #sentAddon; advance(660)
    check("whisper: a peer who logged off is greeted again later, in case they came back quietly", toZag(nSent, "HELLO~") == 1, toZag(nSent, "HELLO~"))
    H(nil, "CHAT_MSG_ADDON", "CORELink", "PEER~Trois~CAMWOWUS2Realm1PvE~Trois Royaume", "WHISPER", "Zag Mathris")
    check("whisper: once that peer answers, lines are carried to them again", not zag.gone and carriedTo("welcome back") == 1)
    -- with another live peer in that guild nothing is lost: the line that just left and the one still queued move on
    CORELinkDB.peers["Zed Orr"] = { tag = "Trois", realm = "?", seen = zag.seen - 5 }
    NS.whisperQueue[#NS.whisperQueue + 1] = { target = "Zag Mathris", text = "WB~queued two" }
    nSent = #sentAddon
    system(gone); advance(2)
    local toZed = ""
    for _, w in ipairs(whisperSends(nSent, "WB~")) do if w.target == "Zed Orr" then toZed = toZed .. w.text .. "\n" end end
    check("whisper: the carried line that just left for a peer who is not playing goes to the guild's next peer", toZed:find("welcome back", 1, true) ~= nil and toZag(nSent, "WB~") == 0, toZed)
    check("whisper: so does a line still queued for them", toZed:find("WB~queued two\n", 1, true) ~= nil, toZed)
    nSent = #sentAddon
    system(gone); advance(2)
    check("whisper: a second 'not playing' line about the same peer sends nothing again", #whisperSends(nSent, "WB~") == 0)
    CORELinkDB.peers["Zed Orr"] = nil
    advance(3700)
    check("whisper: an hour after logging off, that peer is no longer greeted", zag.gone ~= nil and (function() local m = #sentAddon; advance(700); return toZag(m, "HELLO~") == 0 end)())
    zag.gone, zag.seen = nil, GetTime()
    check("whisper: (the peer is live again for the next check)", carriedTo("one more") == 1)
    zag.gone, zag.seen, st.sent, st.hello, st.answered, NS.relayStats.carried = nil, GetTime(), sent, hello, answered, carriedN
  end
  slash("whisper off")
  nSent = #sentAddon
  H(nil, "CHAT_MSG_GUILD", "while off", "Dora-Beta", nil, nil, nil, nil, nil, nil, nil, nil, nil, "guid-dora"); advance(3)
  check("whisper: /cl whisper off stops carrying lines", #whisperSends(nSent, "WB~") == 0)
  slash("whisper on")
  -- /cl hello: greet one player by hand
  nSent = #sentAddon
  slash("hello Ivy Marsh"); advance(2)
  local manual = whisperSends(nSent, "HELLO~")
  check("whisper: /cl hello <name> whispers a HELLO to that player", #manual == 1 and manual[1].target == "Ivy Marsh" and manual[1].text == "HELLO~MAIN~PvE~CORE Forever" and last():find("hello sent to Ivy Marsh", 1, true) ~= nil, #manual)
  H(nil, "CHAT_MSG_ADDON", "CORELink", "PEER~Quat~CAMWOWUS2Realm3PvE~Quatre", "WHISPER", "Ivy Marsh")
  check("whisper: the answer to a manual hello becomes a peer", CORELinkDB.peers["Ivy Marsh"] and CORELinkDB.peers["Ivy Marsh"].tag == "Quat")
  nSent = #sentAddon
  slash("hello Ivy Marsh"); advance(2)
  check("whisper: a repeated /cl hello is sent again despite the 10 min throttle", #whisperSends(nSent, "HELLO~") == 1)
  slash("hello")
  check("whisper: /cl hello without a name prints usage", last():find("usage: /cl hello", 1, true) ~= nil, last())
  -- a peer's card and gossip (HELLO, DIR) are saved and printed by /cl peers: cleaned like a packet's fields
  H(nil, "CHAT_MSG_ADDON", "CORELink", "HELLO~Ci|nq~Realm|cffff00005~Cinq| Royaume", "WHISPER", "Mal Vex")
  H(nil, "CHAT_MSG_ADDON", "CORELink", "DIR~Rae| Moss@Realm|5@Ci|nq@Cinq|cffff0000 Royaume", "WHISPER", "Mal Vex")
  local hostilePeers, mal, rae = lines(function() slash("peers") end), CORELinkDB.peers["Mal Vex"], CORELinkDB.peers["Rae Moss"]
  check("whisper: a card and gossip with | in tag, realm, guild and name are saved and listed without it",
    hostilePeers:find("Mal Vex - Cinq (Cinq Royaume)", 1, true) ~= nil and mal ~= nil and mal.realm == "Realmcffff00005"
    and rae ~= nil and rae.tag == "Cinq" and rae.guild == "Cinqcffff0000 Royaume" and rae.realm == "Realm5", hostilePeers)
  guildInfoText = savedTextForRestore
end

-- Commands that only change this client's settings, and the guild master's configuration commands.
do
  CORELinkDB = {}; joined = {}; joinCalls = {}
  guildInfoText = "nothing here\n"
  H(nil, "ADDON_LOADED", "CORELink"); H(nil, "PLAYER_LOGIN"); H(nil, "GUILD_ROSTER_UPDATE"); advance(8)
  out = lines(function() slash("") end)
  check("commands: plain /cl prints the status line and the member command list", out:find("NOT CONFIGURED", 1, true) and out:find("/cl classcolor | debug | echo", 1, true) and not out:find("| channel |", 1, true), out)
  slash("setup chan pw TAG")
  check("commands: /cl setup is refused for a member", last():find("only the guild master", 1, true) ~= nil, last())
  myRank = 0
  slash("setup chan pw TAG"); advance(2)
  check("commands: /cl setup configures and joins", CORELinkDB.channel == "chan" and CORELinkDB.password == "pw" and CORELinkDB.tag == "TAG" and joined.chan == 6, tostring(joined.chan))
  out = lines(function() slash("") end)
  check("commands: plain /cl for the guild master lists the setup commands too", out:find("/cl channel | classcolor |", 1, true) ~= nil, out)
  out = lines(function() slash("channel") end)
  check("commands: /cl channel without a name shows the status", out:find("tag: TAG", 1, true) ~= nil, out)
  slash("channel other"); advance(2)
  check("commands: /cl channel <name> moves to that channel", CORELinkDB.channel == "other" and joined.other == 6 and not joined.chan)
  slash("password -")
  check("commands: /cl password - clears the password", CORELinkDB.password == "")
  slash("tag auto")
  check("commands: /cl tag auto derives the tag from the guild name", CORELinkDB.tag == nil and last():find("guild tag: COREFo", 1, true) ~= nil, last())
  slash("officer off"); check("commands: /cl officer off", CORELinkDB.officer == false and last():find("officer highlighting: off", 1, true) ~= nil)
  slash("nicknames off"); check("commands: /cl nicknames off", CORELinkDB.showNick == false)
  slash("classcolor off"); check("commands: /cl classcolor off", CORELinkDB.classColor == false)
  slash("window 3"); check("commands: /cl window 3 pins the window", CORELinkDB.window == 3 and last():find("window 3", 1, true) ~= nil)
  slash("window"); check("commands: /cl window alone unpins it", CORELinkDB.window == nil)
  slash("officercolor e8c63e"); check("commands: /cl officercolor RRGGBB sets the colour", CORELinkDB.officerColorHex == "e8c63e")
  slash("officercolor reset"); check("commands: /cl officercolor reset clears it and names the default", CORELinkDB.officerColorHex == nil and last():find("(#40db27)", 1, true) ~= nil, last())
  slash("officercolor"); check("commands: /cl officercolor without a picker explains the fallback", last():find("couldn't open the colour picker", 1, true) ~= nil, last())
  CORELinkDB.nicks[UnitName("player")] = "Shocky"; sentAddon = {}
  H(nil, "CHAT_MSG_ADDON", "CORELink", "NREQ", "GUILD", "Bob-Beta"); advance(8)
  check("commands: an NREQ from a guildmate makes us re-send our nickname", #guildSends(0, "NICK~Shocky") == 1)
  -- /cl members: the channel's member list, read from the game's answer, grouped by guild, also in the copy box
  do
    local asked
    local ch, me = CORELinkDB.channel, UnitName("player")
    local function list(text, channel) H(nil, "CHAT_MSG_CHANNEL_LIST", text, "", "", channel or ("6. " .. ch), "", "", 0, 6, channel and "Trade" or ch) end
    ListChannelByName = function(id)
      asked = id
      list("*Bob, Carol Reed, Dave Hill, Gossip Girl"); list("@Mallory, Old Timer, " .. me); list("Trader Joe", "2. Trade")
      H(nil, "CHAT_MSG_CHANNEL_LIST", "Number Nine", "", "", 6, "", "", 0, 6, 9)   -- arguments of another shape
    end
    NS.peers["Carol Reed-Realm7"] = { tag = "ALT", guild = "Alt Guild", realm = "Realm7", seen = GetTime() }
    NS.peers["Dave Hill"] = { tag = "ALT", realm = "?", seen = GetTime() }                       -- spoke on the link
    NS.peers["Old Timer"] = { tag = "ALT", guild = "Alt Guild", realm = "?", seen = GetTime() - 5000 }
    NS.peers["Gossip Girl"] = { tag = "ALT", guild = "Alt Guild", realm = "?", seen = 0 }        -- only named in a DIR
    list("Nobody Asked")
    sentAddon = {}; lastSetText = nil
    local at = #chatLines
    SlashCmdList["CORELINK"]("members", { chatFrame = ChatFrame3 })
    check("members: nothing is printed before the list has had time to arrive", #chatLines == at and asked == 6, asked)
    advance(2)
    local got = {}
    for i = at + 1, #chatLines do got[#got + 1] = chatLines[i].text end
    got = table.concat(got, "\n")
    check("members: the count and channel head the list", got:find("8 in " .. ch, 1, true) ~= nil, got)
    check("members: our own guild's members are grouped under its name, marks removed",
      got:find("CORE Forever (2): Bob, " .. me, 1, true) ~= nil, got)
    check("members: peers of one guild share a line, whether known by name or by tag only",
      got:find("Alt Guild (3): Carol Reed, Dave Hill, Old Timer", 1, true) ~= nil, got)
    check("members: a stranger and a name only gossiped to us are listed as guild not known",
      got:find("guild not known (3): Gossip Girl, Mallory, Number Nine", 1, true) ~= nil, got)
    check("members: names from another channel or from before the request are left out",
      got:find("Trader Joe", 1, true) == nil and got:find("Nobody Asked", 1, true) == nil, got)
    check("members: the reply goes to the window the command was typed in", chatLines[at + 1] and chatLines[at + 1].frame == 3)
    check("members: the list is in the copy box on one line",
      lastSetText == "8 in " .. ch .. " | Alt Guild (3): Carol Reed, Dave Hill, Old Timer | CORE Forever (2): Bob, " .. me
        .. " | guild not known (3): Gossip Girl, Mallory, Number Nine", lastSetText)
    check("members: it says how many were greeted", got:find("greeted 5 of 5 member(s)", 1, true) ~= nil, got)
    check("members: the report log records the request and what came back",
      report():find("members: 8 name(s) in 3 list event(s)", 1, true) ~= nil, report())
    advance(5)
    local to = {}
    for _, w in ipairs(whisperSends(0, "HELLO~")) do to[#to + 1] = w.target end
    table.sort(to)
    check("members: strangers, a tag-only peer and a peer not heard lately are greeted; a fresh named peer and guildmates are not",
      table.concat(to, ",") == "Dave Hill,Gossip Girl,Mallory,Number Nine,Old Timer", table.concat(to, ","))
    at = #chatLines; slash("members"); advance(2)
    got = {}
    for i = at + 1, #chatLines do got[#got + 1] = chatLines[i].text end
    check("members: asked again at once, nobody is greeted twice and it says why",
      table.concat(got, "\n"):find("could be asked their guild, but they were greeted in the last ten minutes", 1, true) ~= nil, table.concat(got, "\n"))
    ListChannelByName = function() end
    slash("members"); advance(2)
    check("members: no answer from the game is said plainly", last():find("no member list arrived", 1, true) ~= nil, last())
    ListChannelByName = function() error("refused") end
    slash("members")
    check("members: a refused request says so", last():find("refused to list", 1, true) ~= nil, last())
    ListChannelByName = function() list("Bob") end
    at = #chatLines; slash("members"); advance(2)
    check("members: and the next request works", chatLines[at + 1] and chatLines[at + 1].text:find("1 in " .. ch, 1, true) ~= nil, last())
    ListChannelByName = nil
    slash("members")
    check("members: a client without the list call says so", last():find("cannot list a channel's members", 1, true) ~= nil, last())
    NS.peers["Carol Reed-Realm7"], NS.peers["Dave Hill"], NS.peers["Old Timer"], NS.peers["Gossip Girl"] = nil, nil, nil, nil
  end
  slash("clear"); check("commands: /cl clear forgets the configuration", CORELinkDB.channel == nil and joined.other == nil)
  myRank = 3
end

---------------------------------------------------------------- a guildmate runs a newer release
do
  local newer = NS.IsNewerVersion or function() return false end   -- absent before this feature: fail, not crash
  check("versions: releases compare by number, not as text", newer("0.10.0", "0.9.9") and newer("1.0.0", "0.9.9") and newer("0.2.1", "0.2.0") and not newer("0.2.0", "0.2.0") and not newer("0.1.9", "0.2.0"))
  check("versions: a dev checkout and anything that is not N.N.N compare as not newer", not newer("0.3.0", "dev") and not newer("dev", "0.2.0") and not newer("9.9.9|cffff0000", "0.2.0") and not newer("9.9.9-rc1", "0.2.0") and not newer("999999999999999999.0.0", "0.2.0") and not newer(nil, "0.2.0"))
  -- a PRESENT from a guildmate, then long enough for a delayed notice to print
  check("versions: on a candidate, its own release and later ones are newer; other candidates and older releases are not", newer("0.3.0", "0.3.0-rc2") and newer("0.3.1", "0.3.0-rc2") and not newer("0.2.9", "0.3.0-rc2") and not newer("0.3.0-rc3", "0.3.0-rc2") and not newer("0.4.0-rc1", "0.3.0-rc2") and not newer("0.3.0", "0.3.0-rc") and not newer("0.3.0", "0.3.0-rc2-x"))
  local function present(version, who)
    return lines(function() H(nil, "CHAT_MSG_ADDON", "CORELink", "PRESENT~" .. version, "GUILD", who); advance(20) end)
  end
  local stampedMeta, wasEnabled = C_AddOns.GetAddOnMetadata, CORELinkDB.enabled
  CORELinkDB.enabled = true
  C_AddOns.GetAddOnMetadata = function() return "@project-version@" end
  check("update notice: a dev checkout is never told to update", present("9.0.0", "Tanner-Beta") == "" and NS.newest == nil)
  C_AddOns.GetAddOnMetadata = function() return "0.2.0" end
  check("update notice: the same, an older or a made-up version says nothing", present("0.2.0", "Tanner-Beta") .. present("0.1.9", "Tanner-Beta") .. present("9.9.9|cffff0000", "Tanner-Beta") == "" and NS.newest == nil)
  check("update notice: the report names no newer version before one is seen", report():find("newer seen", 1, true) == nil)
  CORELinkDB.enabled = false
  check("update notice: nothing while the addon is switched off", present("0.3.0", "Tanner-Beta") == "" and NS.newest == nil)
  CORELinkDB.enabled = true
  CORELinkDB.updateTold = "0.3.0"
  check("update notice: a release an earlier session announced is not announced again, but the report has it", present("0.3.0", "Tanner-Beta") == "" and report():find("CORELink version 0.2.0 (newer seen: 0.3.0)", 1, true) ~= nil, report())
  out = lines(function() H(nil, "CHAT_MSG_ADDON", "CORELink", "PRESENT~0.3.1", "GUILD", "Tanner-Beta") end)
  check("update notice: the line waits for the login messages to pass", out == "", out)
  out = lines(function() advance(20) end)
  check("update notice: a guildmate on a newer release produces one line with their name and both versions", out:find("Tanner runs CORELink 0.3.1, newer than your 0.2.0", 1, true) ~= nil and not out:find("\n", 1, true), out)
  check("update notice: it is said once per session, also when a still newer release shows up", present("0.3.1", "Aaron-Beta") .. present("0.3.2", "Aaron-Beta") == "")
  check("update notice: the report carries the newest version seen; the saved one is the version announced", report():find("CORELink version 0.2.0 (newer seen: 0.3.2)", 1, true) ~= nil and CORELinkDB.updateTold == "0.3.1", report())
  C_AddOns.GetAddOnMetadata = stampedMeta
  CORELinkDB.enabled, CORELinkDB.updateTold, NS.newest = wasEnabled, nil, nil
end

---------------------------------------------------------------- CORE News: guild announcements
if not NS.NewsPost then
  check("news: the announcements module is loaded", false)   -- absent before this feature: fail, not crash
else
  local me = NS.MyName()
  for i = #roster, 1, -1 do roster[i] = nil end
  roster[1] = { me .. "-Beta", "Member", 3, "MAGE", "guid-me" }
  roster[2] = { "Bob-Beta", "Officer", 1, "WARRIOR", "guid-bob" }
  roster[3] = { "Tanner-Beta", "Guild Master", 0, "PRIEST" }
  roster[4] = { "Dora-Beta", "Member", 3, "PRIEST", "guid-dora" }
  myRank = 3; CORELinkDB.enabled = true; CORELinkDB.officerRank = 1; CORENewsDB.guilds = {}
  IsInGuild = function() return true end
  NS.RefreshRoster()
  local function store() return CORENewsDB.guilds["CORE Forever"] end
  local function guildMsg(text, who) H(nil, "CHAT_MSG_ADDON", "CORELink", text, "GUILD", who) end
  local function item(id, rev, by, title, text, extra)
    local t = { id = id, rev = rev, at = GetServerTime() - 100, mod = GetServerTime() - 100 + rev, author = by, by = by, title = title, body = text or "" }
    for k, v in pairs(extra or {}) do t[k] = v end
    return t
  end
  local function deliver(it, who, size)   -- as NEWSITEM pieces from a guildmate, optionally in another order
    local payload, parts = NS.NewsPack(it), {}
    for i = 1, #payload, size or 190 do parts[#parts + 1] = payload:sub(i, i + (size or 190) - 1) end
    for i = #parts, 1, -1 do guildMsg(table.concat({ "NEWSITEM", it.id, it.rev, i, #parts, parts[i] }, "~"), who) end
  end
  -- a guildmate's NEWSHAVE: everything we hold except one id, plus anything extra
  local function theirList(without, extra)
    local t = {}
    for _, it in ipairs(NS.NewsAll()) do if it.id ~= without then t[#t + 1] = it.id .. "." .. it.rev .. "." .. (it.mod - it.at) end end
    t[#t + 1] = extra
    return "NEWSHAVE~0~0~" .. table.concat(t, ",")
  end
  local function digest() return table.concat(NS.NewsDigests() or {}, " | ") end
  local function titles() local t = {} for _, it in ipairs(NS.NewsList()) do t[#t + 1] = it.title end return table.concat(t, ",") end
  advance(120)   -- well past the login window

  -- who may post
  amark = #sentAddon
  local id, why = NS.NewsPost("Member news", "should not go out")
  advance(3)
  check("news: a member below the officer rank cannot post, and nothing is sent", id == nil and why:find("only officers", 1, true) ~= nil and #guildSends(amark, "NEWSITEM~") == 0, why)

  -- an officer's announcement arrives
  local raid = item("aaaa0001", 1, "Bob", "Raid night", "Bring flasks.\nInvites at 19:45.")
  out = lines(function() deliver(raid, "Bob-Beta"); advance(10) end)
  check("news: an officer's announcement is stored for the guild, unread", titles() == "Raid night" and NS.NewsUnread() == 1 and store().items.aaaa0001.body == "Bring flasks.\nInvites at 19:45.", titles())
  check("news: its arrival while playing is one chat line naming the officer and the title", out:find("new guild announcement from Bob: Raid night. Type /corenews", 1, true) ~= nil and not out:find("\n", 1, true), out)
  out = lines(function() deliver(raid, "Tanner-Beta"); advance(10) end)
  check("news: the same announcement from another guildmate is not stored or announced twice", titles() == "Raid night" and out == "", out)
  check("news: the report counts announcements", report():find("news items=1 unread=1", 1, true) ~= nil, report())

  -- what is refused
  deliver(item("bbbb0001", 1, "Dora", "From a member", "x"), "Dora-Beta")
  deliver(item("bbbb0002", 1, "Mallory", "From a stranger", "x"), "Dora-Beta")
  deliver(item("bbbb0003", 1, "Bob", "From tomorrow", "x", { at = GetServerTime() + 3 * 86400, mod = GetServerTime() + 3 * 86400 }), "Bob-Beta")
  deliver(item("bbbb0004", 1, "Bob", "Ancient", "x", { at = GetServerTime() - 100 * 86400, mod = GetServerTime() - 100 * 86400 }), "Bob-Beta")
  guildMsg("NEWSITEM~nothex!!~1~1~1~Bob~Bob~1~1~~~T~b", "Bob-Beta"); guildMsg("NEWSITEM~bbbb0005~1~2~1~x", "Bob-Beta"); guildMsg("NEWSITEM~bbbb0006~1~1~99~x", "Bob-Beta"); guildMsg("NEWSITEM~bbbb0007", "Bob-Beta")
  check("news: an announcement by a member, a stranger, from the future, too old or malformed is not taken", titles() == "Raid night", titles())
  deliver(item("bbbb0008", 1, "Bob", "Loud |cffff0000red|r\1 title", "body |TInterface\\Icons\\x:64|t with\rbreak\1"), "Bob-Beta")
  check("news: | codes, ~ and control characters never reach the window", store().items.bbbb0008.title == "Loud cffff0000redr title" and store().items.bbbb0008.body == "body TInterface\\Icons\\x:64t with\nbreak", store().items.bbbb0008.title .. " / " .. store().items.bbbb0008.body)
  NS.NewsAccept(item("bbbb0008", 2, "Bob", "", "", { deleted = true }))

  -- a long announcement arrives in pieces, out of order, next to another sender's pieces
  local longText = ("Line of text number one. "):rep(20) .. "\195\169nd"
  local longItem, other = item("cccc0001", 1, "Tanner", "Long one", longText), item("cccc0001", 1, "Tanner", "Long one", ("Other sender. "):rep(30))
  local half = NS.NewsPack(other):sub(1, 150)
  guildMsg("NEWSITEM~cccc0001~1~1~3~" .. half, "Dora-Beta")
  deliver(longItem, "Tanner-Beta", 150)
  check("news: an announcement in several pieces is put together, whatever the order, and never mixed with another sender's pieces", store().items.cccc0001 ~= nil and store().items.cccc0001.body == longText, store().items.cccc0001 and #store().items.cccc0001.body)
  advance(4)

  -- reading, edits, deletion
  NS.NewsMarkAllRead()
  check("news: read status is kept in the account-wide saved variables, per guild", NS.NewsUnread() == 0 and store().read.aaaa0001 == 1 and store().read.cccc0001 == 1)
  deliver(item("aaaa0001", 2, "Tanner", "Raid night (moved)", "Now on Thursday.", { author = "Bob" }), "Tanner-Beta")
  check("news: an edit replaces the announcement and makes it unread again", titles() == "Long one,Raid night (moved)" or titles() == "Raid night (moved),Long one", titles())
  check("news: the edit is unread, the untouched announcement stays read", NS.NewsUnread() == 1 and NS.NewsIsUnread(store().items.aaaa0001) and store().items.aaaa0001.author == "Bob" and store().items.aaaa0001.by == "Tanner")
  deliver(item("aaaa0001", 1, "Bob", "Raid night", "old text"), "Dora-Beta")
  check("news: an older revision handed on later does not undo the edit", store().items.aaaa0001.rev == 2 and store().items.aaaa0001.title == "Raid night (moved)")
  deliver(item("aaaa0001", 3, "Bob", "", "", { deleted = true }), "Bob-Beta")
  check("news: a deletion removes the announcement from the list and keeps a marker to hand on", titles() == "Long one" and store().items.aaaa0001.deleted == true and NS.NewsUnread() == 0 and digest():find("aaaa0001.3.", 1, true) ~= nil, digest())
  advance(4)

  -- an officer writes
  myRank = 1
  amark = #sentAddon
  local meeting = ("Guild meeting on Sunday. "):rep(24)
  id, why = NS.NewsPost("  Guild |meeting~  ", meeting)
  advance(8)
  local pieces, payload = guildSends(amark, "NEWSITEM~"), {}
  for _, text in ipairs(pieces) do local _, _, i, n, piece = select(2, NS.Split(text, 6)); payload[tonumber(i)] = piece; payload.n = tonumber(n) end
  local back = id and NS.NewsUnpack(id, 1, table.concat(payload)) or {}
  check("news: an officer's post is stored, read by its author, and sent to the guild in pieces that fit a message", id ~= nil and #pieces == payload.n and #pieces >= 3 and store().items[id].title == "Guild meeting" and not NS.NewsIsUnread(store().items[id]), tostring(why) .. " " .. #pieces)
  local longest = 0 for _, text in ipairs(pieces) do longest = math.max(longest, #text) end
  check("news: every piece is under the 255-byte message limit, and the pieces put together are the announcement", longest <= 255 and back.title == "Guild meeting" and back.body == NS.NewsCleanBody(meeting) and back.by == me, longest)
  check("news: an announcement needs a title", select(2, NS.NewsPost("  ", "text")) == "an announcement needs a title.")
  amark = #sentAddon
  local edited = NS.NewsEdit(id, "Guild meeting", "Moved to Monday.")
  advance(3)
  check("news: an officer's edit goes out as the next revision", edited == id and store().items[id].rev == 2 and #guildSends(amark, "NEWSITEM~" .. id .. "~2~1~1~") == 1 and store().items[id].body == "Moved to Monday.")
  local received = NS.news.received
  guildMsg("NEWSITEM~" .. id .. "~2~1~1~" .. NS.NewsPack(store().items[id]), me .. "-Beta")
  check("news: our own message coming back from the guild channel is not read as a guildmate's", store().items[id].rev == 2 and NS.news.received == received)

  -- handing on: a guildmate's list of what they hold
  advance(61); amark = #sentAddon
  guildMsg(theirList(id), "Dora-Beta")
  advance(14)
  local handed = guildSends(amark, "NEWSITEM~")
  check("news: a guildmate who lacks an announcement is sent it, and only what they lack", #handed == 1 and handed[1]:find("NEWSITEM~" .. id .. "~2~", 1, true) == 1, table.concat(handed, " | "))
  advance(61); amark = #sentAddon
  guildMsg(theirList(id), "Dora-Beta")
  guildMsg("NEWSITEM~" .. id .. "~2~1~1~" .. NS.NewsPack(store().items[id]), "Tanner-Beta")
  advance(14)
  check("news: it is not sent when another guildmate was heard sending it first", #guildSends(amark, "NEWSITEM~") == 0, #guildSends(amark, "NEWSITEM~"))
  advance(61); amark = #sentAddon
  guildMsg(theirList(nil, "dddd0001.4.0"), "Dora-Beta")
  advance(8)
  check("news: a guildmate who holds something we lack is answered with our own list, so they send it", #guildSends(amark, "NEWSHAVE~0~0~") == 1 and #guildSends(amark, "NEWSITEM~") == 0, #guildSends(amark, "NEWSHAVE~"))
  advance(61); amark = #sentAddon
  guildMsg(theirList(nil, "dddd0001.4.0"), "Dora-Beta")
  advance(8)
  check("news: the same missing announcement is asked for once, not every time their list is heard", #guildSends(amark, "NEWSHAVE~") == 0)
  advance(31); amark = #sentAddon
  guildMsg("NEWSHAVE~" .. NS.NewsDigests()[1], "Dora-Beta"); NS.NewsSendHave(false); advance(3)
  check("news: the ten-minute list is skipped when a guildmate just sent the same one", #guildSends(amark, "NEWSHAVE~") == 0)
  NS.NewsSendHave(true); advance(3)
  check("news: the login list is sent all the same, and names every item with its revision", #guildSends(amark, "NEWSHAVE~") == 1 and guildSends(amark, "NEWSHAVE~")[1]:find(id .. ".2.", 1, true) ~= nil, guildSends(amark, "NEWSHAVE~")[1])
  local wasOfficer = roster[2][3]; roster[2][3] = 3; NS.RefreshRoster()
  NS.NewsAccept(item("eeee0001", 1, me, "Mine", "x"))
  store().items.eeee0002 = item("eeee0002", 1, "Bob", "By a demoted officer", "x")
  advance(61); amark = #sentAddon
  guildMsg("NEWSHAVE~0~0~", "Dora-Beta"); advance(20)
  check("news: an announcement whose author is no longer an officer is not handed on (the reader would refuse it)", #guildSends(amark, "NEWSITEM~eeee0001~") == 1 and #guildSends(amark, "NEWSITEM~eeee0002~") == 0)
  roster[2][3] = wasOfficer; NS.RefreshRoster(); store().items.eeee0002 = nil

  -- an officer the roster does not show: offline, on a client whose roster lists only who is online
  local bobRow = table.remove(roster, 2); NS.RefreshRoster()
  check("news: an officer missing from the roster read is remembered as one", NS.IsOfficer("Bob") == false and NS.NewsIsOfficer("Bob") == true)
  deliver(item("0ff10001", 1, "Bob", "Posted before logging off", "x"), "Dora-Beta")
  check("news: an announcement by an officer who is offline is taken from a guildmate", store().items["0ff10001"] ~= nil)
  advance(61); amark = #sentAddon
  guildMsg(theirList("0ff10001"), "Dora-Beta"); advance(20)
  check("news: and handed on to a guildmate who lacks it", #guildSends(amark, "NEWSITEM~0ff10001~") == 1, #guildSends(amark, "NEWSITEM~"))
  check("news: someone the roster never showed as an officer is not one", NS.NewsIsOfficer("Mallory") == false and NS.NewsAccept(item("0ff10002", 1, "Mallory", "Forged", "x"), "Dora") == false)
  table.insert(roster, 2, { "Bob-Beta", "Member", 3, "WARRIOR", "guid-bob" }); NS.RefreshRoster()
  check("news: an officer the roster now shows as a member is forgotten", NS.NewsIsOfficer("Bob") == false and store().officers.Bob == nil)
  roster[2] = bobRow; NS.RefreshRoster(); table.remove(roster, 2); NS.RefreshRoster()
  store().officers.Bob.at = GetServerTime() - 31 * 86400
  check("news: an officer not seen for thirty days is no longer taken for one", NS.NewsIsOfficer("Bob") == false)
  NS.RefreshRoster()
  check("news: and the next roster read forgets them", store().officers.Bob == nil)
  table.insert(roster, 2, bobRow); NS.RefreshRoster(); table.remove(roster, 2)
  roster[3].offline = true; NS.RefreshRoster()
  check("news: a roster that lists offline members and lacks the officer means they left: forgotten at once", NS.NewsIsOfficer("Bob") == false and store().officers.Bob == nil and NS.NewsIsOfficer("Tanner") == true)
  roster[3].offline = nil; table.insert(roster, 2, bobRow); NS.RefreshRoster()
  check("news: the officers remembered are the ones the roster shows", store().officers.Bob ~= nil and store().officers.Tanner ~= nil and store().officers.Dora == nil)
  store().items["0ff10001"], store().read["0ff10001"] = nil, nil
  NS.NewsMarkAllRead(); advance(10)

  -- the editor's one function, with a date
  local when = os.time({ year = tonumber(os.date("%Y", GetServerTime())) + 1, month = 1, day = 15, hour = 20, min = 30, sec = 0 })
  local year = os.date("%Y", when)
  local eid, ewhy = NS.NewsSubmit(nil, "Officer meeting", "In voice.", year .. "-01-15", "20:30")
  check("news: an announcement can carry an event date and time", eid ~= nil and store().items[eid].event == when, tostring(ewhy))
  check("news: a date that is not a date, or lacks its time, is refused with how to write it", select(2, NS.NewsSubmit(nil, "T", "b", "15/01", "20:30")):find("use a date like", 1, true) ~= nil and select(2, NS.NewsSubmit(nil, "T", "b", year .. "-01-15", "")):find("use a date like", 1, true) ~= nil and select(2, NS.NewsSubmit(nil, "T", "b", year .. "-13-01", "20:30")):find("use a date like", 1, true) ~= nil)
  check("news: a date in the past is refused", select(2, NS.NewsSubmit(nil, "T", "b", "2020-01-15", "20:30")) == "that date and time have already passed.")
  check("news: saving an edit through the editor keeps the id and can clear the date", NS.NewsSubmit(eid, "Officer meeting", "In voice, bring coffee.", "", "") == eid and store().items[eid].event == nil and store().items[eid].rev == 2)
  check("news: deleting is refused for an announcement that is gone", NS.NewsDelete(eid) == eid and select(2, NS.NewsDelete(eid)) == "that announcement no longer exists." and select(2, NS.NewsEdit("ffff0000", "T", "b")) == "that announcement no longer exists.")

  -- reminders
  myRank = 3
  deliver(item("abcd0001", 1, "Bob", "Molten Core", "Be on time.", { event = GetServerTime() + 20 * 60 }), "Bob-Beta")
  deliver(item("abcd0002", 1, "Bob", "Onyxia", "Later today.", { event = GetServerTime() + 5 * 3600 }), "Bob-Beta")
  out = lines(function() advance(240) end)
  check("news: nothing is said about an event more than fifteen minutes away", out:find("Molten Core starts", 1, true) == nil, out)
  out = lines(function() advance(180) end)
  check("news: an event is announced once when it is fifteen minutes away", select(2, out:gsub("Molten Core starts in %d+ min", "")) == 1 and out:find("Onyxia starts", 1, true) == nil, out)
  out = lines(function() advance(180) end)
  check("news: and not again a minute later", out:find("Molten Core starts", 1, true) == nil, out)

  -- the window: at login when something is unread, never in a fight, not when switched off
  local popups = NS.news.popups
  NS.NewsLogin(); out = lines(function() advance(25) end)
  check("news: at login the window opens when something is unread", NS.news.popups == popups + 1 and NS.news.open == true and NS.news.selected ~= nil)
  check("news: at login the events of the next day are listed in chat", out:find("coming up: Onyxia, ", 1, true) ~= nil and out:find("coming up: Guild meeting", 1, true) == nil, out)
  check("news: opening an announcement marks it read, and the window says what is left", NS.NewsIsUnread(store().items[NS.news.selected]) == false and (lastSetText or ""):find("unread of", 1, true) ~= nil, lastSetText)
  NS.NewsMarkAllRead(); NS.ToggleNews()
  check("news: /corenews closes the open window and opens it again", NS.news.open == false and (SlashCmdList["CORENEWS"]("") or NS.news.open == true))
  NS.ToggleNews(); popups = NS.news.popups
  NS.NewsLogin(); advance(70)
  check("news: with nothing unread the window stays closed at login", NS.news.popups == popups and NS.news.open == false)
  NS.NewsLogin(); advance(40)
  out = lines(function() deliver(item("abcd0003", 1, "Bob", "Arrived at login", "x"), "Bob-Beta"); advance(5) end)
  check("news: an announcement that arrives during login opens the window instead of a chat line", NS.news.popups == popups + 1 and NS.news.open == true and out:find("new guild announcement", 1, true) == nil, out)
  NS.ToggleNews(); popups = NS.news.popups
  deliver(item("abcd0004", 1, "Bob", "During a fight", "x"), "Bob-Beta")
  InCombatLockdown = function() return true end
  NS.NewsLogin(); advance(70)
  check("news: the window does not open during a fight", NS.news.popups == popups and NS.news.open == false)
  InCombatLockdown = nil; H(nil, "PLAYER_REGEN_ENABLED")
  check("news: it opens when the fight is over", NS.news.popups == popups + 1 and NS.news.open == true)
  NS.ToggleNews(); popups = NS.news.popups
  deliver(item("abcd0005", 1, "Bob", "Popup off", "x"), "Bob-Beta")
  out = lines(function() SlashCmdList["CORENEWS"]("popup off") end)
  NS.NewsLogin(); advance(70)
  check("news: /corenews popup off keeps the window closed at login", CORENewsDB.popup == false and NS.news.popups == popups and out:find("opens at login when something is unread: off", 1, true) ~= nil, out)
  slash("news popup on")
  check("news: /cl news is the same command", CORENewsDB.popup == true)
  NS.NewsMarkAllRead()

  -- handing on, again: what the first review of this feature found
  local late = item("a1a10001", 1, "Bob", "Heard earlier", "x")
  deliver(late, "Bob-Beta"); advance(130); NS.NewsMarkAllRead(); amark = #sentAddon
  guildMsg(theirList("a1a10001"), "Dora-Beta"); advance(20)
  check("news: an announcement we got from a guildmate is still handed on to a member who logs in later", #guildSends(amark, "NEWSITEM~a1a10001~1~") == 1, #guildSends(amark, "NEWSITEM~"))
  advance(61); amark = #sentAddon
  guildMsg(theirList("cccc0001"), "Dora-Beta")
  for _ = 1, 15 do if #guildSends(amark, "NEWSITEM~cccc0001~") == 0 then advance(1) end end
  local firstPiece = guildSends(amark, "NEWSITEM~cccc0001~")[1] or ""
  guildMsg("NEWSITEM~cccc0001~1~1~4~a guildmate started too", "Tanner-Beta"); advance(12)
  check("news: once our first piece has left, a guildmate starting the same announcement does not make us drop the rest", tonumber(firstPiece:match("^NEWSITEM~cccc0001~1~1~(%d+)~")) == #guildSends(amark, "NEWSITEM~cccc0001~") and #guildSends(amark, "NEWSITEM~cccc0001~") >= 3, firstPiece:sub(1, 30) .. " " .. #guildSends(amark, "NEWSITEM~cccc0001~"))
  NS.NewsAccept(item("71e10001", 2, "Bob", "Two copies", "the later one", { at = GetServerTime() - 100, mod = GetServerTime() - 50 }))
  NS.NewsMarkAllRead(); advance(61); amark = #sentAddon
  guildMsg(theirList("71e10001", "71e10001.2.10"), "Dora-Beta"); advance(20)
  check("news: a guildmate holding an earlier copy with the same revision number is sent ours", #guildSends(amark, "NEWSITEM~71e10001~2~") == 1 and #guildSends(amark, "NEWSITEM~") == 1, #guildSends(amark, "NEWSITEM~"))
  check("news: a date more than five minutes ahead of the server's clock is not a real one", NS.NewsAccept(item("f9f90001", 1, "Bob", "Ten minutes ahead", "x", { at = GetServerTime() + 600, mod = GetServerTime() + 600 })) == false)
  deliver(item("a1a10001", 9999, "Bob", "", "", { deleted = true }), "Dora-Beta")
  check("news: a revision far past ours is not taken from someone who is not its author", store().items.a1a10001.rev == 1 and not store().items.a1a10001.deleted)
  deliver(item("a1a10001", 150, "Bob", "Heard earlier, edited a lot", "x"), "Bob-Beta")
  check("news: and is taken from the author", store().items.a1a10001.rev == 150)
  NS.NewsMarkAllRead(); advance(10)
  store().items.e0e00001 = item("e0e00001", 1, "Bob", "Expired", "x", { at = GetServerTime() - 95 * 86400, mod = GetServerTime() - 95 * 86400 })
  advance(61); amark = #sentAddon
  guildMsg("NEWSHAVE~0~0~", "Dora-Beta"); advance(60)
  check("news: an announcement past ninety days is not handed on (the reader would refuse it)", #guildSends(amark, "NEWSITEM~e0e00001~") == 0 and #guildSends(amark, "NEWSITEM~a1a10001~") >= 1)
  NS.NewsLogin(); advance(12)
  check("news: and it is dropped at the next login", store().items.e0e00001 == nil and titles():find("Expired", 1, true) == nil)
  advance(120)

  -- the window and the chat line, again
  if NS.news.open then NS.ToggleNews() end
  deliver(item("b2b20001", 1, "Bob", "Unread one", "x"), "Bob-Beta"); deliver(item("b2b20002", 1, "Bob", "Unread two", "x"), "Bob-Beta"); advance(10)
  popups = NS.news.popups
  NS.NewsLogin(); advance(20); NS.ToggleNews(); advance(60)
  check("news: the window that opened at login and was closed does not open again, even with more unread", NS.news.popups == popups + 1 and NS.news.open == false and NS.NewsUnread() >= 1, (NS.news.popups - popups) .. " open=" .. tostring(NS.news.open) .. " unread=" .. NS.NewsUnread())
  slash("news popup off"); NS.NewsLogin(); advance(35)
  out = lines(function() deliver(item("b2b20003", 1, "Bob", "Popup is off", "x"), "Bob-Beta"); advance(10) end)
  check("news: with the popup off, an announcement that arrives during login is still a chat line", out:find("guild announcement", 1, true) ~= nil and out:find("Type /corenews", 1, true) ~= nil and NS.news.open == false, out)
  slash("news popup on"); advance(120)
  if NS.news.open then NS.ToggleNews() end
  out = lines(function() for i = 1, 5 do deliver(item("b2b3000" .. i, 1, "Bob", "Catching up " .. i, "x"), "Bob-Beta"); advance(4) end advance(10) end)
  check("news: several announcements arriving seconds apart are one chat line, not one each", select(2, out:gsub("guild announcement", "")) == 1 and out:find("unread guild announcements", 1, true) ~= nil, out)
  NS.ShowNews()
  out = lines(function() deliver(item("b2b40001", 1, "Bob", "While the window is open", "x"), "Bob-Beta"); advance(10) end)
  check("news: nothing is said in chat while the window is open", out == "" and NS.news.open == true, out)
  NS.NewsMarkAllRead(); NS.ToggleNews()

  -- the minimap button appears when the guild's name arrives late
  local built, plainCreate = 0, CreateFrame
  CreateFrame = function(kind, name, ...) if name == "CORELinkNewsButton" then built = built + 1 end return plainCreate(kind, name, ...) end
  Minimap = widget()
  IsInGuild = function() return false end
  NS.NewsLogin(); advance(12)
  local early = built
  IsInGuild = function() return true end
  advance(60)
  check("news: the minimap button is built once the guild is known, however late that is", early == 0 and built == 1, early .. " " .. built)
  advance(120)
  check("news: and only once", built == 1, built)
  CreateFrame, Minimap = plainCreate, nil

  -- only the newest twenty are kept, and guildmates do not keep offering what was dropped
  for i = 1, 25 do NS.NewsAccept(item(string.format("f000%04d", i), 1, "Bob", "Filler " .. i, "x", { at = GetServerTime() - 5000 + i, mod = GetServerTime() - 5000 + i })) end
  local kept = 0 for _ in pairs(store().items) do kept = kept + 1 end
  local lists = NS.NewsDigests()
  local floor = tonumber(lists[#lists]:match("^(%d+)~"))
  check("news: the twenty newest are kept, and the list of what we hold says how far back it goes", kept == 20 and floor > 0, kept .. " " .. digest())
  check("news: an announcement older than everything kept is not taken", NS.NewsAccept(item("f1000001", 1, "Bob", "Too far back", "x", { at = floor - 10, mod = floor - 10 })) == false)
  advance(61); amark = #sentAddon
  local theirFloor = GetServerTime() + 10
  guildMsg("NEWSHAVE~" .. theirFloor .. "~0~f2000001.1.0", "Dora-Beta"); advance(20)
  check("news: a guildmate whose list is full of newer announcements is not sent our older ones", #guildSends(amark, "NEWSITEM~") == 0, #guildSends(amark, "NEWSITEM~"))

  -- a full store with long entries needs more than one list message, and they work together
  local pick = NS.NewsAll()[5]
  local pickAge = GetServerTime() - pick.at
  NS.NewsAccept(item(pick.id, 12, "Bob", "Edited many times", "x", { at = pick.at, mod = pick.at + pickAge }))
  NS.NewsMarkAllRead()
  lists = NS.NewsDigests()
  local listed, tooLong = 0, false
  for _, l in ipairs(lists) do if #("NEWSHAVE~" .. l) > 255 then tooLong = true end for _ in l:gmatch("%x%x%x%x%x%x%x%x%.%d+%.%d+") do listed = listed + 1 end end
  check("news: every one of the twenty is named in the lists, and each list fits a message", listed == 20 and #lists >= 2 and not tooLong and digest():find(pick.id .. ".12." .. pickAge, 1, true) ~= nil, listed .. " in " .. #lists)
  local all = NS.NewsAll()
  local oldest = all[#all]
  advance(61); amark = #sentAddon
  for i, l in ipairs(lists) do guildMsg("NEWSHAVE~" .. (i == #lists and l:gsub(",?" .. oldest.id .. "%.%d+%.%d+", ""):gsub("^%d+~", "0~") or l), "Dora-Beta") end
  advance(25)
  check("news: a guildmate whose lists lack only the oldest announcement is sent that one", #guildSends(amark, "NEWSITEM~") == 1 and #guildSends(amark, "NEWSITEM~" .. oldest.id .. "~") == 1, #guildSends(amark, "NEWSITEM~"))
  advance(61); amark = #sentAddon
  for _, l in ipairs(lists) do guildMsg("NEWSHAVE~" .. l, "Dora-Beta") end
  NS.NewsSendHave(false); advance(25)
  check("news: a guildmate who sent all of our lists is sent nothing, and ours are skipped", #guildSends(amark, "NEWS") == 0, #guildSends(amark, "NEWS"))

  -- important announcements: confirmed by the player, and officers see who did
  CORENewsDB.guilds = {}; NS.RefreshRoster(); myRank = 3; advance(130)
  local function acksSent(from) return table.concat(guildSends(from, "NEWSACK~"), " | ") end
  -- the game hands our own guild addon messages back to us, under our own name
  local function echo(from) for _, text in ipairs(guildSends(from, "NEWSACK~")) do guildMsg(text, me .. "-Beta") end end
  local function letters(i) return "Fill" .. string.char(97 + i % 26, 97 + math.floor(i / 26) % 26, 97 + math.floor(i / 676) % 26) end
  local rules = item("1a1a0001", 1, "Bob", "New loot rules", "Read them.", { important = true })
  check("news: important travels in the flags of the packet", NS.NewsPack(rules):find("~I~New loot rules~", 1, true) ~= nil and NS.NewsUnpack("1a1a0001", 1, NS.NewsPack(rules)).important == true and NS.NewsUnpack("aaaa0001", 1, NS.NewsPack(item("aaaa0001", 1, "Bob", "Plain", "x"))).important == nil)
  deliver(rules, "Bob-Beta"); deliver(item("1a1a0002", 1, "Bob", "Ordinary", "x"), "Bob-Beta"); advance(10)
  check("news: an important announcement waits to be confirmed, an ordinary one does not", NS.NewsNeedsAck(store().items["1a1a0001"]) == true and NS.NewsNeedsAck(store().items["1a1a0002"]) == false and NS.NewsPending() == 2)
  NS.ShowNews(); NS.NewsMarkAllRead(); NS.ToggleNews()
  check("news: reading it is not confirming it", NS.NewsUnread() == 0 and NS.NewsPending() == 1 and NS.NewsNeedsAck(store().items["1a1a0001"]) == true)
  popups = NS.news.popups
  NS.NewsLogin(); advance(70)
  check("news: the window opens at login while an important announcement is not confirmed, on that announcement", NS.news.popups == popups + 1 and NS.news.open == true and NS.news.selected == "1a1a0001", tostring(NS.news.selected))
  check("news: a member is not shown who confirmed", NS.NewsAckText(store().items["1a1a0001"]) == "")
  NS.ToggleNews(); advance(60); amark = #sentAddon
  check("news: confirming is refused for an ordinary announcement", NS.NewsAcknowledge("1a1a0002") == false and NS.NewsAcknowledge("ffff0000") == false)
  local did = NS.NewsAcknowledge("1a1a0001"); advance(3); echo(amark)
  check("news: the player confirms once, and the guild is told which revision", did == true and NS.NewsAcknowledge("1a1a0001") == false and acksSent(amark) == "NEWSACK~1a1a0001.1.1" and NS.NewsPending() == 0, acksSent(amark))
  popups = NS.news.popups
  NS.NewsLogin(); amark = #sentAddon; advance(70)
  check("news: once confirmed the window stays closed at login, and the login repeats what this account confirmed", NS.news.popups == popups and NS.news.open == false and acksSent(amark) == "NEWSACK~1a1a0001.1.1" and #guildSends(amark, "NEWSACKH~1a1a0001.1.1.1.") == 1, acksSent(amark))
  guildMsg("NEWSACK~1a1a0001.1.1", "Dora-Beta")
  check("news: every client keeps who confirmed, to hand it on", store().acks["1a1a0001"].Dora == "1.1" and store().acks["1a1a0001"][me] == "1.1")
  deliver(item("1a1a0001", 2, "Bob", "New loot rules", "Read them again.", { important = true }), "Bob-Beta"); advance(10)
  check("news: an edit of an important announcement asks again", NS.NewsNeedsAck(store().items["1a1a0001"]) == true)
  NS.ShowNews("1a1a0001"); NS.NewsAcknowledge("1a1a0001")
  local again = item("1a1a0001", 2, "Bob", "New loot rules", "Another officer's edit, same number.", { important = true }); again.mod = again.mod + 50
  deliver(again, "Tanner-Beta"); advance(10)
  check("news: another edit with the same revision number is another text, and asks again", NS.NewsNeedsAck(store().items["1a1a0001"]) == true and NS.news.open == true)
  NS.NewsAcknowledge("1a1a0001")
  deliver(item("1a1a0001", 3, "Bob", "New loot rules", "Edited while the window shows it.", { important = true }), "Bob-Beta"); advance(10)
  CORELinkDB.enabled = false; amark = #sentAddon
  NS.NewsAcknowledge("1a1a0001"); advance(3); echo(amark)
  check("news: confirming an edit that arrived in the open window also marks it read, and is sent even with the addon switched off", NS.NewsPending() == 0 and NS.NewsUnread() == 0 and acksSent(amark) == "NEWSACK~1a1a0001.3.3", acksSent(amark))
  CORELinkDB.enabled = true; NS.ToggleNews(); advance(5)

  myRank = 1
  guildMsg("PRESENT~0.2.0-test", "Dora-Beta"); guildMsg("PRESENT~0.2.0-test", "Tanner-Beta")
  guildMsg("NEWSACK~1a1a0001.2.52", "Dora-Beta")
  check("news: a confirmation of another copy does not count for this one", table.concat(NS.NewsAckedBy(store().items["1a1a0001"]), ",") == me and table.concat(NS.NewsNotAcked(store().items["1a1a0001"]), ","):find("Dora", 1, true) ~= nil)
  guildMsg("NEWSACK~1a1a0001.3.3,1a1a0002.1.1,zzzz,ffff0009.1.1,1a1a0001.2", "Dora-Beta")
  check("news: a confirmation is kept, and nothing for an ordinary or unknown announcement", table.concat(NS.NewsAckedBy(store().items["1a1a0001"]), ",") == "Dora," .. me and store().acks["1a1a0002"] == nil and store().acks.ffff0009 == nil)
  guildMsg("NICK~Dee), Carol Reed (Caz", "Dora-Beta")
  local seen = NS.NewsAckText(store().items["1a1a0001"])
  check("news: the officer is shown who confirmed, with a CORELink nickname that cannot pose as another entry, and who of those with the addon has not", seen:find("Confirmed by 2:|r Dora (Dee Carol Reed Ca), " .. me, 1, true) ~= nil and seen:find("Not yet", 1, true) ~= nil and seen:find("Tanner", 1, true) ~= nil and seen:match("Not yet.*Dora") == nil, seen)
  amark = #sentAddon
  local vote = NS.NewsSubmit(nil, "Vote by Friday", "On the forum.", "", "", true); advance(8); echo(amark)
  check("news: an officer posts an important announcement, confirmed by its author from the start", vote ~= nil and store().items[vote].important == true and NS.NewsNeedsAck(store().items[vote]) == false and table.concat(NS.NewsAckedBy(store().items[vote]), ",") == me and acksSent(amark) == "NEWSACK~" .. vote .. ".1.0" and guildSends(amark, "NEWSITEM~" .. vote)[1]:find("~I~Vote by Friday~", 1, true) ~= nil, acksSent(amark))
  check("news: an edit in the editor can make it ordinary again", NS.NewsSubmit(vote, "Vote by Friday", "On the forum.", "", "", false) == vote and store().items[vote].important == nil)
  -- handing on who confirmed
  local rules3 = store().items["1a1a0001"]
  local function sentNames() return table.concat(guildSends(amark, "NEWSACKS~"), " | ") end
  advance(60); NS.NewsLogin(); amark = #sentAddon; advance(70)
  local mine = (guildSends(amark, "NEWSACKH~")[1] or ""):match("1a1a0001%.3%.3%.2%.%x+")
  check("news: at login the client says how many names it holds for each important announcement, and sends none", mine ~= nil and #guildSends(amark, "NEWSACKH~") == 1 and sentNames() == "", table.concat(guildSends(amark, "NEWSACKH~"), " | "))
  mine = mine or "none"
  advance(130); amark = #sentAddon
  guildMsg("NEWSACKH~" .. mine, "Tanner-Beta"); advance(60)
  check("news: a guildmate who holds the same names is sent nothing", #guildSends(amark, "NEWSACK") == 0)
  guildMsg("NEWSACKH~1a1a0001.3.3.0.00001505", "Tanner-Beta"); guildMsg("NEWSACKH~1a1a0001.3.3.0.00001505", "Bob-Beta"); advance(60)
  check("news: a guildmate who holds fewer names is sent ours, once", #guildSends(amark, "NEWSACKS~") == 1 and sentNames():find("^NEWSACKS~1a1a0001~3%.3~") ~= nil and sentNames():find("Dora", 1, true) ~= nil and sentNames():find(me, 1, true) ~= nil, sentNames())
  advance(130); amark = #sentAddon
  guildMsg("NEWSACKH~1a1a0001.3.3.7.0badf00d", "Tanner-Beta"); guildMsg("NEWSACKH~1a1a0001.3.3.7.0badf00d", "Bob-Beta"); advance(60)
  check("news: a guildmate who holds more names is answered with what we hold, once, so they send theirs", table.concat(guildSends(amark, "NEWSACK"), " | ") == "NEWSACKH~" .. mine, table.concat(guildSends(amark, "NEWSACK"), " | "))
  advance(130); amark = #sentAddon
  guildMsg("NEWSACKH~1a1a0001.3.3.7.0badf00d", "Tanner-Beta"); guildMsg("NEWSACKH~" .. mine, "Dora-Beta"); advance(60)
  check("news: and not answered when a guildmate holding the same names already did", #guildSends(amark, "NEWSACK") == 0, table.concat(guildSends(amark, "NEWSACK"), " | "))
  advance(130); amark = #sentAddon
  guildMsg("NEWSACKS~1a1a0001~3.3~Tanner,Carol Reed,Bad|Name,x", "Tanner-Beta"); guildMsg("NEWSACKS~1a1a0001~2.52~Old Copy", "Tanner-Beta"); advance(60)
  local want = { "Tanner", "Carol Reed", "Dora", me }; table.sort(want)
  check("news: names a guildmate hands on are kept, for the copy we hold and only if they are names", table.concat(NS.NewsAckedBy(rules3), ",") == table.concat(want, ","), table.concat(NS.NewsAckedBy(rules3), ","))
  check("news: and the names we hold that were not among them follow", #guildSends(amark, "NEWSACKS~") == 1 and sentNames():find("Dora", 1, true) ~= nil and sentNames():find(me, 1, true) ~= nil and sentNames():find("Tanner", 1, true) == nil and sentNames():find("Carol", 1, true) == nil, sentNames())
  advance(130); amark = #sentAddon
  guildMsg("NEWSACKH~1a1a0001.3.3.0.00001505", "Bob-Beta"); guildMsg("NEWSACKS~1a1a0001~3.3~Tanner,Carol Reed,Dora," .. me, "Tanner-Beta"); advance(60)
  check("news: names a guildmate sent while we waited are not sent again", sentNames() == "", sentNames())
  seen = NS.NewsAckText(rules3)
  check("news: the officer is shown which names were only passed on", seen:find("Carol Reed*, Dora", 1, true) ~= nil and seen:find("Tanner*", 1, true) ~= nil and seen:find(me .. "*", 1, true) == nil and seen:find("* passed on by a guildmate's client", 1, true) ~= nil, seen)
  guildMsg("NEWSACK~1a1a0001.3.3", "Tanner-Beta")
  check("news: and no longer once the member's own client says so", NS.NewsAckText(rules3):find("Tanner*", 1, true) == nil and #NS.NewsAckedBy(rules3) == 4)
  advance(130); amark = #sentAddon
  guildMsg("NEWSACKH~1a1a0001.3.3.0.00001505", "Bob-Beta"); advance(40)
  local firstRound = #guildSends(amark, "NEWSACKS~")
  guildMsg("NEWSACKH~1a1a0001.3.3.0.00001505", "Dora-Beta"); advance(60)
  check("news: a second guildmate who asks half a minute after the first is sent the names too", firstRound == 1 and #guildSends(amark, "NEWSACKS~") == 2, firstRound .. " " .. #guildSends(amark, "NEWSACKS~"))
  advance(130); amark = #sentAddon
  guildMsg("NEWSACKH~1a1a0001.3.3.9.0badf00d", "Tanner-Beta"); guildMsg("NEWSACK~1a1a0001.3.3", "Bob-Beta"); advance(60)
  check("news: a guildmate who holds more is still answered when someone confirms meanwhile", #guildSends(amark, "NEWSACKH~1a1a0001.3.3.5.") == 1, table.concat(guildSends(amark, "NEWSACK"), " | "))
  local savedAcked, savedAcks = store().acked["1a1a0001"], store().acks["1a1a0001"]
  store().acked["1a1a0001"], store().acks["1a1a0001"] = 3, { Dora = 3, Bob = 2 }
  NS.LoadNews()
  check("news: confirmations saved as a bare revision number by a test build are kept, as the copy they were for", store().acked["1a1a0001"] == "3.3" and store().acks["1a1a0001"].Dora == "3.3" and store().acks["1a1a0001"].Bob == nil and NS.NewsNeedsAck(rules3) == false)
  store().acked["1a1a0001"], store().acks["1a1a0001"] = savedAcked, savedAcks
  store().acked["1a1a0002"] = 1; store().acked.dddd0009 = 7
  local okLogin = pcall(function() NS.NewsLogin(); advance(70) end)
  check("news: a confirmation saved as a number by an earlier build is not an error", okLogin)
  store().acked["1a1a0002"], store().acked.dddd0009 = nil, nil
  CORELinkDB.enabled = false; advance(130); amark = #sentAddon
  guildMsg("NEWSACKH~1a1a0001.3.3.0.00001505", "Bob-Beta"); advance(60)
  check("news: with the addon switched off nothing is handed on", #guildSends(amark, "NEWSACK") == 0)
  CORELinkDB.enabled = true
  advance(60); amark = #sentAddon
  deliver(item("1a1a0003", 1, "Bob", "Arrived after login", "x", { important = true }), "Bob-Beta"); deliver(item("1a1a0004", 1, "Bob", "And another", "x", { important = true }), "Bob-Beta"); advance(15)
  check("news: an important announcement that arrives later makes the client say what it holds, once, so guildmates send who confirmed", #guildSends(amark, "NEWSACKH~") == 1 and guildSends(amark, "NEWSACKH~")[1]:find("1a1a0003.1.1.0.", 1, true) ~= nil, table.concat(guildSends(amark, "NEWSACKH~"), " | "))
  local made = {}
  for i = 1, 1100 do made[#made + 1] = "Made" .. letters(i):sub(5); if #made == 12 or i == 1100 then guildMsg("NEWSACKS~1a1a0001~3.3~" .. table.concat(made, ","), "Dora-Beta"); made = {} end end
  local kept1 = 0 for _ in pairs(store().told["1a1a0001"]) do kept1 = kept1 + 1 end
  guildMsg("NEWSACK~1a1a0001.3.3", "Carol Reed-Beta"); guildMsg("NEWSACK~1a1a0001.3.3", "Filler1-Beta")
  check("news: passed-on names are capped, and cannot keep out a confirmation heard from the member's own client", kept1 == 1000 and store().acks["1a1a0001"]["Carol Reed"] == "3.3" and store().acks["1a1a0001"].Filler1 == nil, kept1)
  for i = 1, 1100 do guildMsg("NEWSACK~1a1a0001.3.3", letters(i) .. "-Beta") end
  kept1 = 0 for _ in pairs(store().acks["1a1a0001"]) do kept1 = kept1 + 1 end
  check("news: the names kept for one announcement are capped", kept1 == 1000, kept1)
  advance(400)
  deliver(item("1a1a0001", 4, "Bob", "", "", { deleted = true }), "Bob-Beta")
  check("news: deleting the announcement forgets who confirmed it", store().acks["1a1a0001"] == nil and store().told["1a1a0001"] == nil and store().acked["1a1a0001"] == nil)
  myRank = 3; NS.NewsMarkAllRead(); advance(120)

  -- a guildmate cannot make the bookkeeping grow without end
  for i = 1, 500 do guildMsg(string.format("NEWSITEM~%08x~1~1~2~half", i), "Dora-Beta"); guildMsg(string.format("NEWSHAVE~0~0~%08x.1.0", 70000 + i), "Dora-Beta") end
  local _, partialNow = NS.NewsSyncCounts()
  advance(600)
  local queuedLater, partialLater, notedLater = NS.NewsSyncCounts()
  check("news: half-delivered announcements are capped and forgotten, and so are the ids guildmates name", partialNow <= 30 and partialLater == 0 and notedLater <= 400 and queuedLater == 0, partialNow .. " " .. partialLater .. " " .. notedLater)

  -- announcements for linked guilds: the check value
  local function hex(bytes) return (bytes:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
  check("linked news: SHA-256 and HMAC-SHA-256 give the published answers", NS.Sha256 ~= nil and hex(NS.Sha256("abc")) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" and hex(NS.Sha256(("a"):rep(200))) == "c2a908d98f5df987ade41b5fce213067efbcc21ef2240212a41e54b5e7c28ae5" and NS.Hmac("Jefe", "what do ya want for nothing?") == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
  CORELinkDB.channel, CORELinkDB.password = CORELinkDB.channel or "CORELink7100", CORELinkDB.password or "pw1"
  CORELinkDB.tag = CORELinkDB.tag or "MAIN"
  local newsMac = NS.NewsMac or function() return "none" end   -- absent before this change: checks fail, not crash
  local macNow, savedChannel, savedPassword = newsMac("x"), CORELinkDB.channel, CORELinkDB.password
  CORELinkDB.channel = savedChannel:upper(); local macUpper = newsMac("x")
  CORELinkDB.channel, CORELinkDB.password = savedChannel, "another"; local macOther = newsMac("x")
  CORELinkDB.channel = nil; local macNone = newsMac("x")
  CORELinkDB.channel, CORELinkDB.password = savedChannel, savedPassword
  check("linked news: the check value depends on the link channel and password, not on the channel's capitals, and there is none without a channel", #macNow == 16 and macUpper == macNow and macOther ~= macNow and macNone == nil, tostring(macNow))

  -- announcements for linked guilds: the receiving side
  CORENewsDB.guilds = {}; NS.RefreshRoster(); myRank = 3; CORELinkDB.enabled = true; advance(130)
  local function mac(kind, name, text) return newsMac(kind .. "~" .. name .. "~" .. text) end
  local function whisperMsg(text, who) H(nil, "CHAT_MSG_ADDON", "CORELink", text, "WHISPER", who) end
  local function from(kind, name, text, as) whisperMsg(kind .. "~" .. mac(kind, name, text) .. "~" .. text, as or (name .. "-Beta")) end
  local function wsent(since, prefix) local t = {} for _, w in ipairs(whisperSends(since, prefix)) do t[#t + 1] = w.target .. ">" .. w.text end return table.concat(t, " | ") end
  local function carry(it, name)   -- as NEWSWI pieces from a peer
    local parts = NS.NewsPieces(NS.NewsPack(it))
    for i, piece in ipairs(parts) do from("NEWSWI", name, table.concat({ it.id, it.rev, i, #parts, piece }, "~")) end
  end
  local myTag = NS.GetTag()
  CORELinkDB.peers["Zoe Alt"] = { tag = "ALT", realm = "?", seen = GetTime() }
  CORELinkDB.peers["Quin Quat"] = { tag = "Quat", realm = "?", seen = GetTime() }
  local wmark = #sentAddon
  from("NEWSWH", "Zoe Alt", "ab120001.1.1"); advance(3)
  check("linked news: a peer of a linked guild who offers an announcement is asked for it, with our own check value", wsent(wmark, "NEWSW") == "Zoe Alt-Beta>NEWSWQ~" .. mac("NEWSWQ", me, "ab120001") .. "~ab120001", wsent(wmark, "NEWSW"))
  wmark = #sentAddon
  whisperMsg("NEWSWH~0000000000000000~ab120002.1.1", "Zoe Alt-Beta")
  from("NEWSWH", "Zoe Alt", "ab120003.1.1", "Quin Quat-Beta")       -- a message heard from Zoe, sent again by Quin
  from("NEWSWH", "Nobody Known", "ab120004.1.1"); advance(3)
  check("linked news: an offer with a wrong check value, one made for another sender, or one from a stranger is not answered", wsent(wmark, "NEWSW") == "", wsent(wmark, "NEWSW"))
  amark = #sentAddon
  local foreign = item("ab120001", 1, "Ann Alt", "From the other guild", "Hello neighbours.", { from = "ALT", important = true })
  carry(foreign, "Zoe Alt"); advance(8)
  local got = store().items.ab120001
  check("linked news: the announcement a linked guild's peer carries is taken, though its author is not on our roster", got ~= nil and got.from == "ALT" and got.by == "Ann Alt", titles())
  check("approval: a member does not see another guild's announcement before an officer approved it", NS.NewsWaiting and NS.NewsWaiting(got) and titles() == "" and not NS.NewsIsUnread(got) and not NS.NewsNeedsAck(got) and NS.NewsUnread() == 0, titles())
  check("linked news: and handed to our own guild, marked with where it came from", #guildSends(amark, "NEWSITEM~ab120001~1~") == 1 and guildSends(amark, "NEWSITEM~ab120001~1~")[1]:find("~I@ALT Zoe Alt~From the other guild~", 1, true) ~= nil, table.concat(guildSends(amark, "NEWSITEM~"), " | "))
  check("delivered by: the client that took the whisper records who sent it, as the game named them", got.via == "Zoe Alt" and got.direct == true, tostring(got.via))
  local function copyOf(key) local it = store().items[key]; return key .. "." .. it.rev .. "." .. (it.mod - it.at) end
  local approve = NS.NewsApprove or function() return false, "" end   -- absent before this change
  local okAsk = NS.NewsOkAsk or function() end
  check("approval: a member cannot approve", approve("ab120001") == false and titles() == "")
  guildMsg("NEWSOK~Dora~" .. copyOf("ab120001"), "Dora-Beta"); guildMsg("NEWSOK~Bob~ab120001.7.7", "Bob-Beta")
  check("approval: one naming someone who is not an officer, or another copy, shows nothing", titles() == "", titles())
  amark = #sentAddon; okAsk(); okAsk(); advance(5)
  check("approval: a client holding a waiting announcement asks the guild about it, once", #guildSends(amark, "NEWSOKQ~" .. copyOf("ab120001")) == 1, table.concat(guildSends(amark, "NEWSOK"), " | "))
  out = lines(function() guildMsg("NEWSOK~Bob~" .. copyOf("ab120001"), "Dora-Beta"); advance(12) end)
  check("approval: once an officer approved it, also when a guildmate hands the approval on, members see it as a new announcement", titles() == "From the other guild" and NS.NewsIsUnread(got) and NS.NewsNeedsAck(got) and NS.NewsApproved(got) == "Bob" and out:find("From the other guild", 1, true) ~= nil, titles() .. " / " .. out)
  amark = #sentAddon
  guildMsg("NEWSOKQ~" .. copyOf("ab120001"), "Cara-Beta"); advance(8)
  check("approval: asked by a guildmate, we say the approval we know", #guildSends(amark, "NEWSOK~Bob~" .. copyOf("ab120001")) == 1, table.concat(guildSends(amark, "NEWSOK"), " | "))
  amark = #sentAddon
  guildMsg("NEWSOKQ~" .. copyOf("ab120001"), "Cara-Beta"); guildMsg("NEWSOK~Bob~" .. copyOf("ab120001"), "Dora-Beta"); advance(8)
  check("approval: but not when another guildmate already answered", #guildSends(amark, "NEWSOK~") == 0, table.concat(guildSends(amark, "NEWSOK"), " | "))
  carry(item("ab120020", 1, "Ann Alt", "Needs our officer", "x", { from = "ALT" }), "Zoe Alt"); advance(8)
  myRank = 1
  check("approval: an officer sees what waits", titles():find("Needs our officer", 1, true) ~= nil and NS.NewsWaiting and NS.NewsWaiting(store().items.ab120020), titles())
  amark = #sentAddon
  local approved = approve("ab120020"); advance(5)
  check("approval: an officer approves it, and tells the guild which copy", approved == true and #guildSends(amark, "NEWSOK~" .. me .. "~" .. copyOf("ab120020")) == 1 and NS.NewsApproved(store().items.ab120020) == me, table.concat(guildSends(amark, "NEWSOK"), " | "))
  myRank = 3
  local seenApproved = titles():find("Needs our officer", 1, true) ~= nil
  carry(item("ab120020", 2, "Ann Alt", "Needs our officer, edited", "x", { from = "ALT" }), "Zoe Alt"); advance(8)
  check("approval: an edit made in the other guild waits for approval again", seenApproved and store().items.ab120020.rev == 2 and titles():find("Needs our officer", 1, true) == nil, titles())
  guildMsg("NEWSOK~Bob~" .. copyOf("ab120020"), "Bob-Beta")
  check("approval: and shows when that copy is approved", titles():find("Needs our officer, edited", 1, true) ~= nil, titles())
  local reject = NS.NewsReject or function() return false end   -- absent before this change
  carry(item("ab120021", 1, "Ann Alt", "Not for us", "x", { from = "ALT" }), "Zoe Alt"); advance(8)
  check("reject: a member cannot reject", reject("ab120021") == false)
  myRank = 1; amark = #sentAddon
  local rejected = reject("ab120021"); advance(5)
  check("reject: an officer rejects a waiting announcement, tells the guild, and no longer sees it", rejected == true and #guildSends(amark, "NEWSNO~" .. me .. "~" .. copyOf("ab120021")) == 1 and titles():find("Not for us", 1, true) == nil and store().items.ab120021 ~= nil, table.concat(guildSends(amark, "NEWSNO"), " | "))
  guildMsg("NEWSOK~Bob~" .. copyOf("ab120021"), "Bob-Beta"); amark = #sentAddon; advance(8)
  check("reject: an approval does not bring it back, and whoever says it approved is told it was rejected", titles():find("Not for us", 1, true) == nil and #guildSends(amark, "NEWSNO~" .. me .. "~" .. copyOf("ab120021")) == 1, table.concat(guildSends(amark, "NEWSNO"), " | "))
  myRank = 3
  guildMsg("NEWSNO~Dora~" .. copyOf("ab120020"), "Dora-Beta")
  local stillThere = titles():find("Needs our officer, edited", 1, true) ~= nil
  guildMsg("NEWSNO~Bob~" .. copyOf("ab120020"), "Dora-Beta")
  check("reject: an officer's rejection takes back an approval for every member; one naming a non-officer does nothing", stillThere and titles():find("Needs our officer, edited", 1, true) == nil, titles())
  advance(2); amark = #sentAddon
  guildMsg("NEWSOKQ~" .. copyOf("ab120020"), "Cara-Beta"); advance(8)
  check("reject: asked about a copy we know as rejected, we say so", #guildSends(amark, "NEWSNO~Bob~" .. copyOf("ab120020")) == 1 and #guildSends(amark, "NEWSOK~") == 0, table.concat(guildSends(amark, "NEWS"), " | "))
  carry(item("ab120021", 2, "Ann Alt", "Not for us, rewritten", "x", { from = "ALT" }), "Zoe Alt"); advance(8)
  myRank = 1
  check("reject: a rewritten copy waits for a decision again", titles():find("Not for us, rewritten", 1, true) ~= nil and NS.NewsWaiting and NS.NewsWaiting(store().items.ab120021), titles())
  myRank = 3
  carry(item("ab120005", 1, "Ann Alt", "Claims another guild", "x", { from = "Trois" }), "Zoe Alt")
  carry(item("ab120006", 1, "Ann Alt", "From nowhere", "x"), "Zoe Alt")
  carry(item("ab120007", 1, "Ann Alt", "Claims to be ours", "x", { from = myTag }), "Zoe Alt")
  local tampered = NS.NewsPieces(NS.NewsPack(item("ab120008", 1, "Ann Alt", "Tampered", "x", { from = "ALT" })))[1]
  whisperMsg("NEWSWI~" .. mac("NEWSWI", "Zoe Alt", "ab120008~1~1~1~" .. tampered) .. "~ab120008~1~1~1~" .. tampered:gsub("Tampered", "Changed"), "Zoe Alt-Beta")
  check("linked news: nothing is taken that names another guild than the peer's, no guild, our own guild, or was changed on the way", store().items.ab120005 == nil and store().items.ab120006 == nil and store().items.ab120007 == nil and store().items.ab120008 == nil)
  deliver(item("ab120009", 1, "Ann Alt", "Handed on by a guildmate", "x", { from = "ALT" }), "Dora-Beta")
  deliver(item("ab12000a", 1, "Ann Alt", "Ours, says a guildmate", "x", { from = myTag }), "Dora-Beta")
  deliver(item("ab12000b", 1, "Ann Alt", "Not an officer of ours", "x"), "Dora-Beta")
  check("linked news: inside the guild it spreads like any announcement", store().items.ab120009 ~= nil and store().items.ab12000a == nil and store().items.ab12000b == nil)
  deliver(item("ab12000c", 1, "Bob", "Our own rules", "x"), "Bob-Beta")
  carry(item("ab12000c", 2, "Ann Alt", "", "", { from = "ALT", deleted = true }), "Zoe Alt")
  carry(item("ab120001", 5, "Quin Quat", "Rewritten by a third guild", "x", { from = "Quat" }), "Quin Quat")
  check("linked news: a linked guild cannot change or delete our announcements, or another guild's", store().items.ab12000c.rev == 1 and store().items.ab12000c.from == nil and store().items.ab120001.rev == 1 and store().items.ab120001.from == "ALT")
  myRank = 1
  check("linked news: our officers cannot edit or delete another guild's announcement", select(2, NS.NewsEdit("ab120001", "Ours now", "x")):find("belongs to another guild", 1, true) ~= nil and select(2, NS.NewsDelete("ab120001")):find("belongs to another guild", 1, true) ~= nil and store().items.ab120001.title == "From the other guild")
  myRank = 3; advance(5); wmark = #sentAddon
  from("NEWSWH", "Zoe Alt", "ab120001.1.1,ab120009.1.1"); advance(3)
  check("linked news: offered what we already hold, we want nothing", wsent(wmark, "NEWSW") == "Zoe Alt-Beta>NEWSWQ~" .. mac("NEWSWQ", me, "") .. "~", wsent(wmark, "NEWSW"))
  wmark = #sentAddon
  from("NEWSWH", "Zoe Alt", "ab120001.2.9"); advance(3)
  local askedOnce = #whisperSends(wmark, "NEWSWQ~" .. mac("NEWSWQ", me, "ab120001"))
  from("NEWSWH", "Zoe Alt", "ab120001.2.9"); advance(3)
  local askedSoon = #whisperSends(wmark, "NEWSWQ~" .. mac("NEWSWQ", me, "ab120001"))
  advance(61); from("NEWSWH", "Zoe Alt", "ab120001.2.9"); advance(3)
  check("linked news: what we asked for and did not get is asked for again at the next offer, not seconds later", askedOnce == 1 and askedSoon == 1 and #whisperSends(wmark, "NEWSWQ~" .. mac("NEWSWQ", me, "ab120001")) == 2, askedOnce .. " " .. askedSoon)
  carry(item("ab120001", 2, "Ann Alt", "", "", { from = "ALT", deleted = true }), "Zoe Alt"); advance(8)
  check("linked news: an edit or deletion in the guild that wrote it follows the same way", store().items.ab120001.deleted == true and store().items.ab120001.from == "ALT" and titles():find("From the other guild", 1, true) == nil, titles())
  for i = 1, 10 do from("NEWSWI", "Zoe Alt", string.format("ab13%04d~1~1~2~half", i)) end
  carry(item("ab140001", 1, "Ann Alt", "Behind ten unfinished ones", "x", { from = "ALT" }), "Zoe Alt")
  local blocked = store().items.ab140001 == nil
  advance(61); carry(item("ab140001", 1, "Ann Alt", "Behind ten unfinished ones", "x", { from = "ALT" }), "Zoe Alt")
  check("linked news: unfinished announcements are capped, and forgotten after a minute when the next piece comes", blocked and store().items.ab140001 ~= nil)
  for i = 1, 25 do NS.NewsAccept(item(string.format("ab15%04d", i), 1, "Ann Alt", "Theirs " .. i, "x", { from = "ALT", at = GetServerTime() - 50 + i, mod = GetServerTime() - 50 + i })) end
  local oursKept, theirsKept = 0, 0
  for _, it in pairs(store().items) do if it.from then theirsKept = theirsKept + 1 else oursKept = oursKept + 1 end end
  check("linked news: other guilds' announcements are counted apart, and do not push out our own", theirsKept == 20 and oursKept == 1 and store().items.ab12000c ~= nil, theirsKept .. " " .. oursKept)
  for i = 1, 25 do NS.NewsAccept(item(string.format("ab16%04d", i), 1, "Quin Quat", "Quat " .. i, "x", { from = "Quat", at = GetServerTime() - 20 + i, mod = GetServerTime() - 20 + i })) end
  local perTag = {}
  for _, it in pairs(store().items) do if it.from then perTag[it.from] = (perTag[it.from] or 0) + 1 end end
  check("linked news: and one guild's do not push out another's", perTag.ALT == 20 and perTag.Quat == 20, tostring(perTag.ALT) .. " " .. tostring(perTag.Quat))
  check("linked news: holding other guilds' announcements, we do not tell guildmates our list ends at a date", (NS.NewsDigests()[#NS.NewsDigests()] or ""):find("^0~") ~= nil, NS.NewsDigests()[#NS.NewsDigests()])
  carry(item("ab170001", 3, "Ann Alt", "", "", { from = "ALT", deleted = true, at = GetServerTime(), mod = GetServerTime() }), "Zoe Alt")
  check("linked news: the deletion of an announcement we never held is not kept", store().items.ab170001 == nil)
  CORELinkDB.lockdown = nil
  carry(item("ab120030", 1, "Ann Alt", "Names another carrier", "x", { from = "ALT", via = "Quin Quat", at = GetServerTime(), mod = GetServerTime() }), "Zoe Alt")
  deliver(item("ab120031", 1, "Ann Alt", "Handed on with its carrier", "x", { from = "ALT", via = "Zoe Alt", at = GetServerTime(), mod = GetServerTime() }), "Dora-Beta")
  check("delivered by: a carrier named inside the whisper is not believed, and a guildmate's word is kept as such", store().items.ab120030 ~= nil and store().items.ab120030.via == "Zoe Alt" and store().items.ab120031 ~= nil and store().items.ab120031.via == "Zoe Alt" and store().items.ab120031.direct == nil, tostring(store().items.ab120030 and store().items.ab120030.via))
  NS.NewsMarkAllRead()

  -- announcements for linked guilds: the sending side
  -- the guildmates' PRESENT is old: we are the courier. 460 and not 400: the ten-minute round of offers
  -- (NewsLink.lua) must not fall between an offer and its answer in the checks below.
  CORENewsDB.guilds = {}; NS.RefreshRoster(); myRank = 1; advance(460)
  CORELinkDB.peers["Zoe Alt"].seen = GetTime(); CORELinkDB.peers["Quin Quat"].seen = GetTime()
  amark = #sentAddon; wmark = #sentAddon
  local plain = NS.NewsSubmit(nil, "Only for us", "x", "", "", false, false); advance(30)
  check("linked news: an ordinary announcement is not offered to other guilds", plain ~= nil and wsent(wmark, "NEWSW") == "", wsent(wmark, "NEWSW"))
  amark = #sentAddon
  local plainList, listCalls = ListChannelByName, 0
  ListChannelByName = function() listCalls = listCalls + 1; H(nil, "CHAT_MSG_CHANNEL_LIST", "Zoe Alt, Newt Trois, Bob", "", "", "6. " .. CORELinkDB.channel, "", "", 0, 6, CORELinkDB.channel) end
  local plainChannel = GetChannelName; GetChannelName = function() return 6 end
  local wideBox = {}
  NS.ForgetHello("Zoe Alt")               -- a card sent in the last ten minutes is not sent again
  out = lines(function() wideBox[1] = NS.NewsSubmit(nil, "For everyone", "Cross-guild raid on Sunday.", "", "", false, true); advance(30) end)
  local wideId = wideBox[1]
  ListChannelByName, GetChannelName = plainList, plainChannel
  check("linked news: before offering, the courier quietly greets link channel members whose guild it does not know", listCalls == 1 and wsent(wmark, "HELLO~"):find("Newt Trois>HELLO~", 1, true) ~= nil and out:find("Newt", 1, true) == nil and out:find("greeted", 1, true) == nil, wsent(wmark, "HELLO~") .. " / " .. out)
  local firstTo = {}
  for _, w in ipairs(whisperSends(wmark, "")) do if w.target == "Zoe Alt" and not firstTo[1] and (w.text:find("^HELLO~") or w.text:find("^NEWSWH~")) then firstTo[1] = w.text end end
  check("linked news: a peer is sent our card before the offer, so it knows which guild is asking", (firstTo[1] or ""):find("^HELLO~" .. myTag .. "~") ~= nil, firstTo[1])
  local offer = wideId .. ".1.0"
  local offers = wsent(wmark, "NEWSWH~")
  check("linked news: an announcement marked for linked guilds says so in its packet", store().items[wideId].wide == true and guildSends(amark, "NEWSITEM~" .. wideId)[1]:find("~W~For everyone~", 1, true) ~= nil)
  check("linked news: the courier offers it to one peer of every other guild, with the check value", offers:find("Zoe Alt>NEWSWH~" .. mac("NEWSWH", me, offer) .. "~" .. offer, 1, true) ~= nil and offers:find("Quin Quat>NEWSWH~" .. mac("NEWSWH", me, offer) .. "~" .. offer, 1, true) ~= nil and #whisperSends(wmark, "NEWSWH~") == 2, offers)
  wmark = #sentAddon
  whisperMsg("NEWSWQ~0000000000000000~" .. wideId, "Zoe Alt-Beta"); from("NEWSWQ", "Nobody Known", wideId); advance(8)
  check("linked news: an answer with a wrong check value, or from someone we did not offer to, is sent nothing", wsent(wmark, "NEWSWI~") == "", wsent(wmark, "NEWSWI~"))
  from("NEWSWQ", "Zoe Alt", wideId .. "," .. plain); advance(8)
  local carried = whisperSends(wmark, "NEWSWI~")
  local rest1 = carried[1] and carried[1].text:match("^NEWSWI~%x+~(.*)$") or ""
  check("linked news: the peer that asks is sent the announcement with our tag as where it is from, and not the ordinary one", #carried == 1 and carried[1].target == "Zoe Alt-Beta" and carried[1].text == "NEWSWI~" .. mac("NEWSWI", me, rest1) .. "~" .. rest1 and rest1:find("~@" .. myTag .. "~For everyone~", 1, true) ~= nil, wsent(wmark, "NEWSWI~"))
  from("NEWSWQ", "Zoe Alt", wideId); advance(8)
  check("linked news: one answer per offer: asking again sends nothing more", #whisperSends(wmark, "NEWSWI~") == 1, #whisperSends(wmark, "NEWSWI~"))
  CORELinkDB.peers["Zed Alt"] = { tag = "ALT", realm = "?", seen = GetTime() - 100 }
  wmark = #sentAddon
  for _ = 1, 700 do if #whisperSends(wmark, "NEWSWH~") < 2 then advance(1) end end
  local second = wsent(wmark, "NEWSWH~")
  from("NEWSWQ", "Zoe Alt", ""); advance(3)
  for _, name in ipairs({ "Zoe Alt", "Zed Alt", "Quin Quat" }) do CORELinkDB.peers[name].seen = GetTime() - (name == "Zed Alt" and 100 or 0) end
  wmark = #sentAddon; advance(700)
  local third = wsent(wmark, "NEWSWH~")
  check("linked news: it is offered again until a guild answers that it wants nothing, then no more to that guild", second:find("Zoe Alt>", 1, true) ~= nil and second:find("Quin Quat>", 1, true) ~= nil and third:find("Alt>", 1, true) == nil and third:find("Quin Quat>", 1, true) ~= nil, second .. " // " .. third)
  for _, name in ipairs({ "Zoe Alt", "Zed Alt", "Quin Quat" }) do CORELinkDB.peers[name].seen = GetTime() - (name == "Zed Alt" and 100 or 0) end
  CORELinkDB.peers["Quill Quat"] = { tag = "Quat", realm = "?", seen = GetTime() - 100 }
  wmark = #sentAddon; advance(700)
  check("linked news: a peer that left two offers unanswered is passed over for another of its guild", wsent(wmark, "NEWSWH~"):find("Quill Quat>", 1, true) ~= nil and wsent(wmark, "NEWSWH~"):find("Quin Quat>", 1, true) == nil, wsent(wmark, "NEWSWH~"))
  for _, name in ipairs({ "Zoe Alt", "Quin Quat", "Quill Quat" }) do CORELinkDB.peers[name].seen = GetTime() end
  wmark = #sentAddon
  NS.NewsSubmit(wideId, "For everyone", "Moved to Monday.", "", "", false, false); advance(30)
  check("linked news: an edit is offered as the new copy, and stays for the linked guilds", store().items[wideId].wide == true and wsent(wmark, "NEWSWH~"):find(wideId .. ".2.", 1, true) ~= nil and wsent(wmark, "NEWSWH~"):find("Zoe Alt>", 1, true) ~= nil, wsent(wmark, "NEWSWH~"))
  for _, name in ipairs({ "Zoe Alt", "Quin Quat", "Quill Quat" }) do CORELinkDB.peers[name].seen = GetTime() end
  wmark = #sentAddon; NS.NewsLogin(); advance(60)
  check("linked news: the courier offers soon after login, not only at the ten-minute round", wsent(wmark, "NEWSWH~"):find(wideId .. ".2.", 1, true) ~= nil, wsent(wmark, "NEWSWH~"))
  guildMsg("PRESENT~0.2.0-test", "Aab Old-Beta"); wmark = #sentAddon
  NS.NewsSubmit(wideId, "For everyone", "Moved to Tuesday.", "", "", false, true); advance(30)
  check("linked news: a guildmate ahead of us whose client does not know announcements does not keep ours from offering", #whisperSends(wmark, "NEWSWH~") > 0)
  guildMsg("NEWSHAVE~0~0~", "Bob-Beta"); guildMsg("PRESENT~0.2.0-test", "Bob-Beta"); wmark = #sentAddon
  NS.NewsDelete(wideId); advance(30)
  check("linked news: one client offers: the first of those that know announcements", store().items[wideId].deleted == true and store().items[wideId].wide == true and #whisperSends(wmark, "NEWSWH~") == 0)
  myRank = 3; advance(130)

  -- not in a guild
  IsInGuild = function() return false end
  out = lines(function() NS.ShowNews() end)
  check("news: without a guild there is nothing to show or send, and no error", out:find("you are not in a guild", 1, true) ~= nil and NS.NewsUnread() == 0 and NS.NewsPost("T", "b") == nil and NS.NewsDigests() == nil and pcall(advance, 61), out)
  IsInGuild = function() return true end
end

print(string.format("\n%d checks, %d failed", checks, failures))
os.exit(failures == 0 and 0 or 1)
