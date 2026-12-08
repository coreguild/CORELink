-- CORELink/Commands.lua: the /cl slash commands.
-- Each command is one function in NS.commands, keyed by its name; /cl report, guilds and peers live in Report.lua.
-- Only the guild master (rank 0) may change the shared configuration. Everything that affects only this client
-- (on, off, mute, unmute, reload, display toggles) is open to every member.
local _, NS = ...
local Print, Configured, Locked, Clean, GetTag = NS.Print, NS.Configured, NS.Locked, NS.Clean, NS.GetTag
local commands = NS.commands

SLASH_CORELINK1, SLASH_CORELINK2 = "/corelink", "/cl"

local GM_ONLY = {
  setup = true, channel = true, password = true, tag = true, publish = true,
  officerrank = true, clear = true,
}

local function IsGM()
  local _, _, rankIndex = GetGuildInfo("player")
  return rankIndex == 0
end

-- "/cl a | b | c" built from the command table, so it cannot drift from the commands that exist.
local function HelpLine(gm)
  local names = {}
  for name in pairs(commands) do if gm or not GM_ONLY[name] then names[#names + 1] = name end end
  table.sort(names)
  return "/cl " .. table.concat(names, " | ")
end

-- Plain /cl, or a command that needs an argument it did not get.
local function ShowStatus()
  Print(NS.StatusLine())
  local lastSend = NS.conn.lastSendResult
  if Configured() and lastSend then Print("last send result: " .. lastSend) end
  Print(HelpLine(IsGM()))
end

local function OnOff(flag) return flag and "on" or "off" end
local function IsOff(arg) return arg:lower() == "off" end

---------------------------------------------------------------- shared configuration (guild master)
commands.setup = function(arg)
  local ch, pw, tag = arg:match("^(%S+)%s+(%S+)%s*(%S*)")
  if not ch then
    Print("usage: /cl setup <channel> <password> [tag]   (use - for no password)")
    return
  end
  pw = (pw == "-") and "" or Clean(pw)
  tag = (tag ~= "" and tag ~= "-") and Clean(tag):sub(1, 8) or nil
  NS.SetConfig(Clean(ch), pw, tag, "local")
  Print("configured. Channel: " .. Clean(ch) .. ", tag: " .. tostring(tag or "auto"))
  NS.Publish()
end

commands.channel = function(arg)
  if arg == "" then return ShowStatus() end
  NS.SetConfig(Clean(arg), NS.db.password or "", NS.db.tag, "local")
  Print("channel set to " .. Clean(arg) .. ". Use /cl publish to get the Guild Info line for your guild.")
end

commands.password = function(arg)
  if not Configured() then Print("set a channel first: /cl channel <name>") return end
  local pw = (arg == "" or arg == "-") and "" or Clean(arg)
  NS.SetConfig(NS.db.channel, pw, NS.db.tag, "local")
  Print("password updated. Use /cl publish to get the Guild Info line for your guild.")
end

commands.tag = function(arg)
  local t = (arg ~= "" and arg:lower() ~= "auto") and Clean(arg):sub(1, 8) or nil
  NS.db.tag, NS.db.source = t, "local"
  Print("guild tag: " .. tostring(GetTag()) .. ". Use /cl publish to get the Guild Info line for your guild.")
end

commands.publish = function() NS.Publish() end

commands.officerrank = function(arg)
  local n = tonumber(arg)
  if n and n >= 0 then
    NS.db.officerRank = math.floor(n)
    Print("ranks 0 to " .. NS.db.officerRank .. " count as officers (0 = guild master)."
      .. " /cl publish to share via Guild Info.")
  else
    Print("officer rank cutoff: " .. (NS.db.officerRank or 1) .. " (usage: /cl officerrank <n>)")
  end
end

commands.clear = function()
  local db = NS.db
  NS.LeaveLink()
  db.channel, db.password, db.tag, db.source, db.lastGI = nil, nil, nil, nil, nil
  Print("settings cleared.")
end

---------------------------------------------------------------- officer colour
local function OpenColorPicker()
  local db = NS.db
  local r, g, b = NS.HexToRGB(db.officerColorHex)
  local prev = db.officerColorHex
  local function Save()
    local nr, ng, nb = ColorPickerFrame:GetColorRGB()
    db.officerColorHex = string.format("%02x%02x%02x", nr * 255 + 0.5, ng * 255 + 0.5, nb * 255 + 0.5)
  end
  local function Cancel() db.officerColorHex = prev end
  if ColorPickerFrame.SetupColorPickerAndShow then
    ColorPickerFrame:SetupColorPickerAndShow({
      r = r, g = g, b = b, hasOpacity = false, swatchFunc = Save, cancelFunc = Cancel,
    })
  else
    ColorPickerFrame.func = Save
    ColorPickerFrame.cancelFunc = Cancel
    ColorPickerFrame.hasOpacity = false
    ColorPickerFrame:SetColorRGB(r, g, b)
    ColorPickerFrame:Hide(); ColorPickerFrame:Show()
  end
end

commands.officercolor = function(arg)
  local a = arg:lower():gsub("^#", "")
  if a:match("^%x%x%x%x%x%x$") then
    NS.db.officerColorHex = a; Print("officer colour set to #" .. a)
  elseif a == "reset" then
    NS.db.officerColorHex = nil; Print("officer colour reset to the default (#" .. NS.DEFAULT_OFFICER_COLOR .. ").")
  elseif not pcall(OpenColorPicker) then
    Print("couldn't open the colour picker. Use /cl officercolor RRGGBB instead (e.g. "
      .. NS.DEFAULT_OFFICER_COLOR .. ").")
  end
end

---------------------------------------------------------------- this client's display and toggles
commands.officer = function(arg)
  NS.db.officer = not IsOff(arg)
  Print("officer highlighting: " .. OnOff(NS.db.officer))
end

-- "Big Bob class mage" -> "Big Bob", "mage". The last " class <word>" names the class; without one it is nil.
-- "class mage" alone gives an empty name: keep the nickname, change its colour.
local function SplitNickClass(arg)
  local cut, from = (" " .. arg:lower()):match("^.*()%sclass%s+()%S")
  if not cut then return arg, nil end
  return arg:sub(1, math.max(cut - 2, 0)), arg:sub(from - 1)
end

-- A class as typed ("mage", "Death Knight", "DEATHKNIGHT", or its name in the game's language) -> its token.
local function ClassToken(typed)
  local function Key(s) return (s:lower():gsub("[%s%p]", "")) end
  local want = Key(typed)
  local male, female = LOCALIZED_CLASS_NAMES_MALE or {}, LOCALIZED_CLASS_NAMES_FEMALE or {}
  for token in pairs(RAID_CLASS_COLORS or {}) do
    if want == Key(token) or want == Key(male[token] or token) or want == Key(female[token] or token) then
      return token
    end
  end
end

local function ClassList()
  local names = {}
  for token in pairs(RAID_CLASS_COLORS or {}) do names[#names + 1] = token:lower() end
  table.sort(names)
  return table.concat(names, ", ")
end

-- A word after " class " that is no class leaves the whole text as the nickname ("The class clown"), as before
-- the class keyword existed; the player is told, in case it was a typo.
local function SetNick(db, me, arg)
  local name, typedClass = SplitNickClass(arg)
  local class = typedClass and ClassToken(typedClass)
  if typedClass and not class then
    Print("'" .. typedClass:gsub("|", "||") .. "' is not a class, so it stays part of the nickname. Classes: "
      .. ClassList())
    name = arg
  end
  if name == "" and not db.nicks[me] then Print("set a nickname first: /cl nickname <name> class <class>") return end
  local n = NS.CleanNick(name ~= "" and name or db.nicks[me])
  if n == "" then Print("that nickname isn't valid.") return end
  db.nicks[me], db.nickClasses[me] = n, class
  NS.BroadcastNick()
  Print("nickname set to " .. n .. (class and (" in " .. class:lower() .. " colours") or "")
    .. ". Your guild and linked guilds will see it" .. (class and " (the colour only in your guild)." or "."))
  if Locked() then Print("(sharing is paused right now; it will sync after you leave the instance.)") end
end

commands.nickname = function(arg)
  local db, me = NS.db, NS.MyName()
  if arg == "" then
    local class = db.nicks[me] and db.nickClasses[me]
    Print("your nickname: " .. (db.nicks[me] or "(none)") .. (class and (" (" .. class:lower() .. ")") or "")
      .. "  (usage: /cl nickname <name> [class <class>] | clear)")
  elseif arg:lower() == "clear" then
    db.nicks[me], db.nickClasses[me] = nil, nil; NS.BroadcastNick(); Print("nickname cleared.")
  else
    SetNick(db, me, arg)
  end
end

commands.nicknames = function(arg)
  NS.db.showNick = not IsOff(arg)
  Print("showing nicknames: " .. OnOff(NS.db.showNick))
end

commands.mirror = function(arg)
  local db = NS.db
  local what, val = arg:lower():match("^(%a*)%s*(%a*)$")
  if what == "read" then db.mirrorRead = (val ~= "off")
  elseif what == "post" then db.mirror = (val ~= "off")
  elseif what == "hide" then db.hideClub = (val ~= "off")
  else db.mirror = (what ~= "off"); db.mirrorRead = (what ~= "off") end
  Print(string.format("community mirror: post %s, read %s, hide raw community lines %s%s", OnOff(db.mirror ~= false),
    OnOff(db.mirrorRead ~= false), OnOff(db.hideClub ~= false),
    db.club and (" (community " .. db.club .. ")") or " (no club= token in Guild Info)"))
  NS.FocusClubStream()
end

commands.whisper = function(arg)
  NS.db.whisper = not IsOff(arg)
  Print("whisper bridge: " .. OnOff(NS.db.whisper))
end

-- The lookup of other guilds' members is gone: the game blocks it outside a keypress (wow-api-gotchas.md).
commands.who = function()
  Print("the who lookup was removed in 0.2.1. Peers are found from their lines on the link; /cl hello greets one.")
end

-- Greet one player by hand: the smallest in-game test of whisper addon messages crossing realms (they show up
-- in /cl peers once they answer).
commands.hello = function(arg)
  local target = arg:match("^%s*(.-)%s*$")
  if target == "" then
    Print("usage: /cl hello <First Surname>  (an addon user in another guild, any realm;"
      .. " /cl peers once they answer)")
  elseif not NS.WhisperAvailable() then
    Print("whispers are not available right now (chat lockdown or missing API).")
  else
    NS.ForgetHello(target)
    NS.Hello(target)
    Print("hello sent to " .. target .. "; run /cl peers in a few seconds.")
  end
end

commands.echo = function(arg)
  local db = NS.db
  db.echoer = not IsOff(arg)
  Print("this client " .. (db.echoer and "may echo" or "will not echo") .. " other guilds' lines into guild chat"
    .. (db.echo and "" or " (echo is off for this guild: the Guild Master adds echo=on to the CORELink line)"))
end

commands.classcolor = function(arg)
  NS.db.classColor = not IsOff(arg)
  Print("class-coloured names: " .. OnOff(NS.db.classColor))
end

commands.debug = function(arg)
  NS.db.debug = (arg:lower() == "on")
  Print("debug output: " .. (NS.db.debug and "on (also kept in /cl report)" or "off"))
end

commands.window = function(arg)
  local n = tonumber(arg)
  if n and _G["ChatFrame" .. n] then
    NS.db.window = n; Print("bridged messages will show in chat window " .. n .. ".")
  else
    NS.db.window = nil; Print("bridged messages will show in the window(s) that have Guild chat enabled.")
  end
end

commands.reload = function()
  local conn = NS.conn
  NS.db.lastGI = nil; conn.blockedUntil = 0; conn.blockedWhy = nil
  local read = NS.ReadGuildInfo(true)
  NS.EnsureChannel()
  Print(read == false and "retried the channel. Guild Info will be re-read when the fight or lockdown is over."
    or "re-read Guild Info and retried the channel.")
end

commands.on = function() NS.db.enabled = true; NS.EnsureChannel(); Print("enabled.") end
commands.off = function() NS.db.enabled = false; NS.LeaveLink(); Print("disabled.") end

commands.mute = function(arg)
  if arg == "" then return ShowStatus() end
  NS.db.muted[arg:lower()] = true; Print("muted guild tag " .. arg)
end

commands.unmute = function(arg)
  if arg == "" then return ShowStatus() end
  NS.db.muted[arg:lower()] = nil; Print("unmuted guild tag " .. arg)
end

---------------------------------------------------------------- dispatch
local function Run(input)
  local cmd, arg = input:match("^(%S*)%s*(.-)$")
  cmd = cmd:lower()
  if GM_ONLY[cmd] and not IsGM() then
    Print("only the guild master can use /cl " .. cmd .. ".")
    return
  end
  local handler = commands[cmd]
  if handler then handler(arg) else ShowStatus() end
end

-- The game hands a slash command the edit box it was typed in; that box knows its chat window. Replies printed
-- while the command runs go there (NS.Print). What the addon says later, by itself, goes to the default window.
SlashCmdList["CORELINK"] = function(input, editBox)
  NS.replyFrame = type(editBox) == "table" and editBox.chatFrame or nil
  local ok, err = pcall(Run, input)
  NS.replyFrame = nil
  if not ok then error(err, 0) end
end
