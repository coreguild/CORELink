-- CORELink/NewsUI.lua: the CORE News window: the announcements on the left, the chosen one on the right.
-- Opening an announcement marks it read; an important one also has a button to confirm it, and shows officers
-- who did (NewsAck.lua). Officers also get New, Edit and Delete (the editor is NewsEdit.lua).
-- What is open and selected lives in NS.news, not on the frames, so the rest of the addon can read it.
-- Provides NS.ShowNews, NS.ToggleNews, NS.NewsRefreshWindow, NS.NewsBackdrop.
local _, NS = ...
local news = NS.news

local ROWS = 12
local ui                    -- the widgets, built the first time the window opens
local offset = 0            -- first list row shown, minus one
local confirm               -- id of the announcement whose Delete was clicked once
local rejecting             -- id of the announcement whose Reject was clicked once

function NS.NewsBackdrop(fr)
  if not fr.SetBackdrop then return end
  fr:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
  })
  fr:SetBackdropColor(0, 0, 0, 0.92)
end

local function Text(parent, font, width, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY", font)
  if width then fs:SetWidth(width) end
  fs:SetJustifyH(justify or "LEFT")
  return fs
end

local function PanelButton(parent, label, width, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(label)
  b:SetScript("OnClick", onClick)
  return b
end

local function Select(id)
  news.selected, confirm = id, nil
  NS.NewsMarkRead(id)
  NS.NewsRefreshWindow()
end

---------------------------------------------------------------- building
local function BuildFrame()
  local fr = CreateFrame("Frame", "CORELinkNewsFrame", UIParent, "BackdropTemplate")
  fr:SetSize(680, 400)
  fr:SetPoint("CENTER", 0, 40)
  fr:SetFrameStrata("HIGH")
  NS.NewsBackdrop(fr)
  fr:EnableMouse(true)
  fr:SetMovable(true)
  fr:RegisterForDrag("LeftButton")
  fr:SetScript("OnDragStart", fr.StartMoving)
  fr:SetScript("OnDragStop", fr.StopMovingOrSizing)
  fr:SetScript("OnHide", function() news.open, confirm = false, nil end)
  fr:EnableMouseWheel(true)
  fr:SetScript("OnMouseWheel", function(_, delta)
    offset = offset - delta * 3
    NS.NewsRefreshWindow()
  end)
  if UISpecialFrames then table.insert(UISpecialFrames, "CORELinkNewsFrame") end   -- Escape closes it
  local caption = Text(fr, "GameFontNormalLarge")
  caption:SetPoint("TOP", 0, -12)
  caption:SetText("CORE News")
  local x = CreateFrame("Button", nil, fr, "UIPanelCloseButton")
  x:SetPoint("TOPRIGHT", -2, -2)
  fr:Hide()
  return fr
end

local function BuildRow(fr, i)
  local b = CreateFrame("Button", nil, fr)
  b:SetSize(236, 22)
  b:SetPoint("TOPLEFT", 12, -20 - i * 22)
  b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  local row = { button = b, title = Text(b, "GameFontHighlight", 176) }
  row.when = Text(b, "GameFontDisableSmall", 52, "RIGHT")
  row.title:SetPoint("LEFT", 4, 0)
  row.when:SetPoint("RIGHT", -4, 0)
  if row.title.SetWordWrap then row.title:SetWordWrap(false) end
  b:SetScript("OnClick", function() if row.id then Select(row.id) end end)
  return row
end

local function BuildReader(fr)
  local r = {}
  r.title = Text(fr, "GameFontNormalLarge", 400)
  r.title:SetPoint("TOPLEFT", 262, -44)
  r.meta = Text(fr, "GameFontDisableSmall", 400)
  r.meta:SetPoint("TOPLEFT", r.title, "BOTTOMLEFT", 0, -4)
  r.event = Text(fr, "GameFontNormal", 400)
  r.event:SetPoint("TOPLEFT", r.meta, "BOTTOMLEFT", 0, -6)
  r.scroll = CreateFrame("ScrollFrame", "CORELinkNewsScroll", fr, "UIPanelScrollFrameTemplate")
  r.scroll:SetPoint("TOPLEFT", 262, -112)
  r.scroll:SetPoint("BOTTOMRIGHT", -34, 72)
  r.child = CreateFrame("Frame", nil, r.scroll)
  r.child:SetSize(380, 10)
  r.scroll:SetScrollChild(r.child)
  r.body = Text(r.child, "GameFontHighlight", 376)
  r.body:SetPoint("TOPLEFT", 2, -2)
  r.body:SetJustifyV("TOP")
  r.body:SetSpacing(3)
  r.empty = Text(fr, "GameFontHighlight", 360, "CENTER")
  r.empty:SetPoint("TOPLEFT", 280, -150)
  return r
end

local function ClickDelete()
  local id = news.selected
  if not id then return end
  if confirm ~= id then
    confirm = id
    return NS.NewsRefreshWindow()
  end
  confirm = nil
  local ok, why = NS.NewsDelete(id)
  if not ok then NS.Print(why) end
  NS.NewsRefreshWindow()
end

local function BuildButtons(fr)
  local b = {}
  b.allRead = PanelButton(fr, "Mark all read", 110, function() NS.NewsMarkAllRead() end)
  b.allRead:SetPoint("BOTTOMLEFT", 12, 12)
  b.delete = PanelButton(fr, "Delete", 110, ClickDelete)
  b.delete:SetPoint("BOTTOMRIGHT", -12, 12)
  b.edit = PanelButton(fr, "Edit", 80, function() NS.NewsOpenEditor(news.selected) end)
  b.edit:SetPoint("RIGHT", b.delete, "LEFT", -6, 0)
  b.new = PanelButton(fr, "New announcement", 140, function() NS.NewsOpenEditor(nil) end)
  b.new:SetPoint("RIGHT", b.edit, "LEFT", -6, 0)
  b.count = Text(fr, "GameFontDisableSmall", 130)
  b.count:SetPoint("LEFT", b.allRead, "RIGHT", 8, 0)
  b.ack = PanelButton(fr, "I have read this", 150, function() NS.NewsAcknowledge(news.selected) end)
  b.ack:SetPoint("BOTTOMLEFT", 262, 42)
  b.approve = PanelButton(fr, "Approve for our guild", 170, function()
    local ok, why = NS.NewsApprove(news.selected)
    if not ok then NS.Print(why) end
  end)
  b.approve:SetPoint("BOTTOMLEFT", 262, 42)
  b.reject = PanelButton(fr, "Reject", 120, function()
    local id = news.selected
    if rejecting ~= id then rejecting = id return NS.NewsRefreshWindow() end
    rejecting = nil
    local ok, why = NS.NewsReject(id)
    if not ok then NS.Print(why) end
  end)
  b.reject:SetPoint("BOTTOMLEFT", 438, 42)
  b.acked = Text(fr, "GameFontDisableSmall", 170)
  b.acked:SetPoint("BOTTOMLEFT", 264, 48)
  return b
end

local function Build()
  local fr = BuildFrame()
  ui = { frame = fr, rows = {}, reader = BuildReader(fr), buttons = BuildButtons(fr) }
  for i = 1, ROWS do ui.rows[i] = BuildRow(fr, i) end
end

---------------------------------------------------------------- drawing
local function DrawList(list)
  offset = math.max(0, math.min(offset, #list - ROWS))
  for i, row in ipairs(ui.rows) do
    local item = list[offset + i]
    row.id = item and item.id or nil
    row.button:SetShown(item ~= nil)
    if item then
      local unread, wanted = NS.NewsIsUnread(item), NS.NewsNeedsAck(item)
      local colour = (unread or wanted or item.id == news.selected) and "|cffffffff" or "|cffb0b0b0"
      local mark = wanted and "|cffff4040! |r" or (unread and "|cffffd100* |r" or "  ")
      if NS.NewsWaiting(item) then mark = "|cffffd100? |r" end
      row.title:SetText(mark .. colour .. item.title .. "|r")
      row.when:SetText(NS.NewsWhen(item.at, "%d %b"))
      if item.id == news.selected then row.button:LockHighlight() else row.button:UnlockHighlight() end
    end
  end
end

-- "in 3 hours", "in 2 days", "passed".
local function Until(when)
  local left = when - NS.NewsNow()
  if left <= 0 then return "passed" end
  if left < 3600 then return "in " .. math.max(1, math.floor(left / 60)) .. " min" end
  if left < 2 * 86400 then return "in " .. math.floor(left / 3600) .. " h" end
  return "in " .. math.floor(left / 86400) .. " days"
end

local function DrawReader(item, total)
  local r = ui.reader
  local none = total == 0 and "No announcements yet." or "Choose an announcement on the left."
  r.empty:SetText(item and "" or none)
  r.title:SetText(item and item.title or "")
  r.event:SetText(item and item.event
    and ("Event: " .. NS.NewsWhen(item.event) .. "  |cffb0b0b0(" .. Until(item.event) .. ")|r") or "")
  local meta = ""
  if item then
    meta = (item.important and "|cffff4040Important.|r " or "")
      .. (item.from and ("From <" .. item.from .. ">. ") or "") .. "Posted by " .. item.author .. ", "
      .. NS.NewsWhen(item.at)
    if item.rev > 1 then meta = meta .. ". Edited by " .. item.by .. ", " .. NS.NewsWhen(item.mod) end
    if item.via and NS.NewsCanPost() then       -- for the officer who decides: the character that carried it
      meta = meta .. ". Delivered by " .. item.via .. (item.direct and "" or ", says a guildmate's client")
    end
    local approver = item.from and NS.NewsApproved(item)
    if approver then meta = meta .. ". Approved by " .. approver end
    if NS.NewsWaiting(item) then meta = "|cffffd100Waiting for approval: only officers see it.|r " .. meta end
  end
  r.meta:SetText(meta)
  r.body:SetText(item and (item.body .. NS.NewsAckText(item)) or "")
  r.child:SetHeight((r.body:GetStringHeight() or 0) + 10)
end

local function DrawButtons(item, total)
  local b, officer = ui.buttons, NS.NewsCanPost()
  b.new:SetShown(officer)
  local ours = item ~= nil and not item.from          -- another guild's announcement is not ours to change
  b.edit:SetShown(officer and ours)
  b.delete:SetShown(officer and ours)
  b.delete:SetText(item and confirm == item.id and "Really delete?" or "Delete")
  local wanted = item ~= nil and NS.NewsNeedsAck(item)
  local waiting = item ~= nil and NS.NewsWaiting(item)
  b.ack:SetShown(wanted)
  b.approve:SetShown(waiting and officer)
  b.reject:SetShown(officer and item ~= nil and item.from ~= nil)   -- also after approval, to take it back
  b.reject:SetText(item and rejecting == item.id and "Really reject?" or "Reject")
  b.acked:SetText(item and item.important and not wanted and not waiting
    and "You confirmed that you read this." or "")
  local unread = NS.NewsUnread()
  b.allRead:SetShown(unread > 0)
  b.count:SetText(unread > 0 and (unread .. " unread of " .. total) or (total .. " announcements"))
end

function NS.NewsRefreshWindow()
  if not ui or not news.open then return end
  local store, list = NS.NewsStore(), NS.NewsList()
  local item = store and news.selected and store.items[news.selected] or nil
  if item and item.deleted then item = nil end
  DrawList(list)
  DrawReader(item, #list)
  DrawButtons(item, #list)
end

---------------------------------------------------------------- opening
-- id: the announcement to open; without one, the newest that waits to be confirmed or read, or the newest.
function NS.ShowNews(id)
  if not NS.NewsStore() then NS.Print("CORE News shows your guild's announcements; you are not in a guild.") return end
  if not ui then Build() end
  local list = NS.NewsList()
  if not id then
    for _, item in ipairs(list) do
      if NS.NewsIsUnread(item) or NS.NewsNeedsAck(item) then id = item.id break end
    end
  end
  id = id or (list[1] and list[1].id)
  news.open, offset = true, 0
  ui.frame:Show()
  NS.NewsButton()
  if id then Select(id) else NS.NewsRefreshWindow() end
end

function NS.ToggleNews()
  if news.open and ui then ui.frame:Hide() news.open = false return end
  NS.ShowNews()
end
