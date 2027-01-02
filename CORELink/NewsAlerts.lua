-- CORELink/NewsAlerts.lua: what tells the player there is news: the window at login when something is unread
-- or an important announcement is not confirmed,
-- one chat line when an announcement arrives later, event reminders, the minimap button, and /corenews.
-- Provides NS.NewsLogin, NS.NewsArrived, NS.NewsRefresh, NS.NewsShowButton, NS.NewsButton, NS.NewsSummary.
local _, NS = ...
local news = NS.news
local Print = NS.Print

local LOGIN_WINDOW = 90     -- seconds after login in which arriving news opens the window instead of a chat line
local REMIND_SECS = 900     -- an event is announced once when it is this close
local loginAt
local button, badge         -- the minimap button and its unread count
local arrived = {}          -- announcements that came in since the last chat line
local arrivals = 0          -- counts them, so the chat line waits until they stop coming
local QUIET = 8             -- seconds without a new arrival before the chat line
local poppedUp = false      -- the window opened by itself this login: once is enough

---------------------------------------------------------------- the window at login
-- Open the window by itself, once per login: closing it is an answer, and it does not come back.
local function MaybePopup()
  if poppedUp or not CORENewsDB or not CORENewsDB.popup or news.open or NS.NewsPending() == 0 then return end
  if InCombatLockdown and InCombatLockdown() then news.popupWaiting = true return end
  poppedUp = true
  news.popups = news.popups + 1
  local ok, err = pcall(NS.ShowNews)
  if not ok then NS.Debug("news window failed: %s", tostring(err)) end
end

-- The fight is over: open the window that had to wait. GuildInfo.lua listens for the same event, and an
-- event has one handler, so this one calls that one first.
local afterFight = NS.events.PLAYER_REGEN_ENABLED
NS.events.PLAYER_REGEN_ENABLED = function(...)
  if afterFight then afterFight(...) end
  if not news.popupWaiting then return end
  news.popupWaiting = false
  MaybePopup()
end

---------------------------------------------------------------- news that arrives while playing
-- One chat line for everything that arrived, once nothing new has come for QUIET seconds. Nothing while
-- the window is open: the list there already shows it.
local function TellArrived(count)
  if count ~= arrivals then return end
  local n, first = #arrived, arrived[1]
  arrived = {}
  if n == 0 or news.open or NS.NewsUnread() == 0 then return end
  if n == 1 and NS.NewsIsUnread(first) then
    Print("new guild announcement from " .. first.by .. ": " .. first.title .. ". Type /corenews to read it.")
  else
    Print(NS.NewsUnread() .. " unread guild announcements. Type /corenews to read them.")
  end
end

-- An announcement from a guildmate was stored.
function NS.NewsArrived(item)
  if item.deleted or not NS.NewsIsUnread(item) then return end
  local atLogin = loginAt and GetTime() - loginAt < LOGIN_WINDOW
  if atLogin and CORENewsDB.popup and not poppedUp then
    C_Timer.After(2, MaybePopup)
    return
  end
  arrived[#arrived + 1] = item
  arrivals = arrivals + 1
  local count = arrivals
  C_Timer.After(QUIET, function() TellArrived(count) end)
end

---------------------------------------------------------------- events with a date
local function Notice(text)
  Print(text)
  if RaidNotice_AddMessage and RaidWarningFrame and ChatTypeInfo and ChatTypeInfo["RAID_WARNING"] then
    pcall(RaidNotice_AddMessage, RaidWarningFrame, text, ChatTypeInfo["RAID_WARNING"])
  end
end

-- Once a minute: an event that starts within fifteen minutes is announced, once per account. The minimap
-- button is looked after here too: the guild's name can arrive long after login, or change.
local function Remind()
  NS.NewsButton()
  local store = NS.NewsStore()
  if not store then return end
  local now = NS.NewsNow()
  for _, item in ipairs(NS.NewsList()) do
    local left = item.event and (item.event - now)
    if left and left > 0 and left <= REMIND_SECS and store.reminded[item.id] ~= item.event then
      store.reminded[item.id] = item.event
      Notice(string.format("%s starts in %d min (%s).", item.title, math.ceil(left / 60),
        NS.NewsWhen(item.event, "%H:%M")))
    end
  end
end
C_Timer.NewTicker(60, function() Remind() end)

-- At login: the events of the next 24 hours, at most three lines.
local function Upcoming()
  local now, shown = NS.NewsNow(), 0
  local list = NS.NewsList()
  table.sort(list, function(a, b) return (a.event or 0) < (b.event or 0) end)
  for _, item in ipairs(list) do
    local left = item.event and (item.event - now)
    if left and left > REMIND_SECS and left <= 86400 and shown < 3 then
      shown = shown + 1
      Print("coming up: " .. item.title .. ", " .. NS.NewsWhen(item.event) .. ".")
    end
  end
end

---------------------------------------------------------------- minimap button
local function PlaceButton()
  local angle = math.rad(CORENewsDB.minimapAngle or 200)
  local radius = (Minimap:GetWidth() or 140) / 2 + 5
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function DragButton()
  local mx, my = Minimap:GetCenter()
  local cx, cy = GetCursorPosition()
  local scale = Minimap:GetEffectiveScale()
  if not (mx and cx and scale) then return end
  CORENewsDB.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
  PlaceButton()
end

local function ButtonTooltip(self)
  if not GameTooltip then return end
  local pending = NS.NewsPending()
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:SetText("CORE News")
  GameTooltip:AddLine(pending > 0 and (pending .. " to read or confirm") or "Nothing new", 1, 1, 1)
  GameTooltip:AddLine("Click to open. Drag to move.", 0.6, 0.6, 0.6)
  GameTooltip:Show()
end

local function BuildButton()
  local b = CreateFrame("Button", "CORELinkNewsButton", Minimap)
  b:SetSize(31, 31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local icon = b:CreateTexture(nil, "BACKGROUND")
  icon:SetTexture("Interface\\Icons\\INV_Scroll_03")
  icon:SetSize(20, 20)
  icon:SetPoint("CENTER")
  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  badge = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
  badge:SetPoint("BOTTOMRIGHT", 2, -2)
  badge:SetTextColor(1, 0.3, 0.3)
  b:RegisterForClicks("LeftButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", DragButton) end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnClick", function() NS.ToggleNews() end)
  b:SetScript("OnEnter", ButtonTooltip)
  b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  return b
end

-- Show or hide the button to match the setting and the guild, building it the first time it is wanted.
function NS.NewsShowButton()
  if not Minimap or not CORENewsDB then return end
  local wanted = CORENewsDB.button ~= false and NS.NewsStore() ~= nil
  if wanted and not button then
    button = BuildButton()
    PlaceButton()
  end
  if not button then return end
  button:SetShown(wanted)
  local pending = NS.NewsPending()
  badge:SetText(pending > 0 and pending or "")
end

-- The button must never break the feature it opens: an error building it is logged once and not retried.
local buttonBroken = false
function NS.NewsButton()
  if buttonBroken then return end
  local ok, err = pcall(NS.NewsShowButton)
  if ok then return end
  buttonBroken = true
  NS.Debug("news minimap button failed: %s", tostring(err))
end

-- Something about the announcements changed: redraw whatever shows them.
function NS.NewsRefresh()
  if NS.NewsRefreshWindow then NS.NewsRefreshWindow() end
  NS.NewsButton()
end

---------------------------------------------------------------- login, report, commands
function NS.NewsLogin()
  loginAt, poppedUp = GetTime(), false
  C_Timer.After(10, function() NS.NewsPrune() NS.NewsRefresh() end)   -- the guild's name is usually known by now
  C_Timer.After(15, MaybePopup)
  C_Timer.After(20, Upcoming)
  C_Timer.After(30, function() NS.NewsSendHave(true) end)   -- guildmates answer with what we lack
  C_Timer.After(60, MaybePopup)
  NS.NewsAckLogin()
  C_Timer.After(30, NS.NewsLinkSoon)          -- the courier offers what it has soon after login too
  C_Timer.After(45, NS.NewsOkAsk)             -- was another guild's announcement approved while we were away?
end

function NS.NewsSummary()
  local queued, partial, noted = NS.NewsSyncCounts()
  return string.format("news items=%d unread=%d sent=%d received=%d taken=%d popups=%d queue=%d partial=%d noted=%d",
    #NS.NewsList(), NS.NewsUnread(), news.sent, news.received, news.taken, news.popups, queued, partial, noted)
end

local function OnOff(flag) return flag and "on" or "off" end

-- /corenews, /cl news: open the window. "popup on|off" and "button on|off" are per account.
local function Command(arg)
  local what, value = (arg or ""):lower():match("^(%a*)%s*(%a*)")
  if what == "popup" and (value == "on" or value == "off") then
    CORENewsDB.popup = value == "on"
    Print("the news window opens at login when something is unread: " .. OnOff(CORENewsDB.popup))
  elseif what == "button" and (value == "on" or value == "off") then
    CORENewsDB.button = value == "on"
    NS.NewsRefresh()
    Print("news minimap button: " .. OnOff(CORENewsDB.button))
  elseif what == "" then
    NS.ToggleNews()
  else
    Print("/corenews opens the guild announcements. /corenews popup on|off, /corenews button on|off")
  end
end
NS.commands.news = Command

SLASH_CORENEWS1 = "/corenews"
SlashCmdList["CORENEWS"] = function(input, editBox)
  NS.replyFrame = type(editBox) == "table" and editBox.chatFrame or nil
  local ok, err = pcall(Command, input)
  NS.replyFrame = nil
  if not ok then error(err, 0) end
end
