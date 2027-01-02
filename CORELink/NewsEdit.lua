-- CORELink/NewsEdit.lua: the officer's editor for an announcement: title, text, an optional date and time, and
-- whether it is important. The Post or Save button hands those to NS.NewsSubmit, which is all the logic there is.
-- Provides NS.NewsOpenEditor, NS.NewsSubmit.
local _, NS = ...

local ui                    -- the widgets, built the first time the editor opens
local editing               -- id of the announcement being edited, nil for a new one

-- Post a new announcement (id nil) or save an edit. Returns the id, or nil and what to fix.
function NS.NewsSubmit(id, title, body, dateText, timeText, important, wide)
  local when, why = NS.NewsParseWhen(dateText, timeText)
  if why then return nil, why end
  if id then return NS.NewsEdit(id, title, body, when, important, wide) end
  return NS.NewsPost(title, body, when, important, wide)
end

local function Label(fr, text, x, y)
  local fs = fr:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  fs:SetPoint("TOPLEFT", x, y)
  fs:SetText(text)
  return fs
end

local function Input(fr, width, x, y, maxBytes)
  local eb = CreateFrame("EditBox", nil, fr, "InputBoxTemplate")
  eb:SetSize(width, 22)
  eb:SetPoint("TOPLEFT", x, y)
  eb:SetAutoFocus(false)
  if eb.SetMaxBytes then eb:SetMaxBytes(maxBytes + 1) end
  eb:SetScript("OnEscapePressed", eb.ClearFocus)
  return eb
end

local function Count()
  local text = ui.body:GetText() or ""
  ui.count:SetText(#text .. " / " .. NS.NEWS_BODY_MAX)
end

-- The multi-line text box: an edit box inside a scroll frame, on a dark panel.
local function BuildBody(fr)
  local panel = CreateFrame("Frame", nil, fr, "BackdropTemplate")
  panel:SetPoint("TOPLEFT", 14, -100)
  panel:SetPoint("BOTTOMRIGHT", -14, 160)
  NS.NewsBackdrop(panel)
  local scroll = CreateFrame("ScrollFrame", "CORELinkNewsEditScroll", panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 8, -8)
  scroll:SetPoint("BOTTOMRIGHT", -28, 8)
  local eb = CreateFrame("EditBox", nil, scroll)
  eb:SetMultiLine(true)
  eb:SetAutoFocus(false)
  eb:SetFontObject("ChatFontNormal")
  eb:SetWidth(396)
  if eb.SetMaxBytes then eb:SetMaxBytes(NS.NEWS_BODY_MAX + 1) end
  eb:SetScript("OnEscapePressed", eb.ClearFocus)
  eb:SetScript("OnTextChanged", Count)
  scroll:SetScrollChild(eb)
  panel:EnableMouse(true)
  panel:SetScript("OnMouseDown", function() eb:SetFocus() end)
  return eb
end

local function Save()
  local id, why = NS.NewsSubmit(editing, ui.title:GetText(), ui.body:GetText(), ui.date:GetText(),
    ui.time:GetText(), ui.important:GetChecked() == true, ui.wide:GetChecked() == true)
  if not id then ui.error:SetText("|cffff4040" .. tostring(why) .. "|r") return end
  ui.frame:Hide()
  NS.ShowNews(id)
end

local function BuildFrame()
  local fr = CreateFrame("Frame", "CORELinkNewsEditFrame", UIParent, "BackdropTemplate")
  fr:SetSize(460, 476)
  fr:SetPoint("CENTER", 0, 20)
  fr:SetFrameStrata("DIALOG")
  NS.NewsBackdrop(fr)
  fr:EnableMouse(true)
  fr:SetMovable(true)
  fr:RegisterForDrag("LeftButton")
  fr:SetScript("OnDragStart", fr.StartMoving)
  fr:SetScript("OnDragStop", fr.StopMovingOrSizing)
  local x = CreateFrame("Button", nil, fr, "UIPanelCloseButton")
  x:SetPoint("TOPRIGHT", -2, -2)
  fr:Hide()
  return fr
end

local function BuildButtons(fr)
  local save = CreateFrame("Button", nil, fr, "UIPanelButtonTemplate")
  save:SetSize(110, 22)
  save:SetPoint("BOTTOMRIGHT", -14, 14)
  save:SetScript("OnClick", Save)
  local cancel = CreateFrame("Button", nil, fr, "UIPanelButtonTemplate")
  cancel:SetSize(90, 22)
  cancel:SetPoint("RIGHT", save, "LEFT", -6, 0)
  cancel:SetText("Cancel")
  cancel:SetScript("OnClick", function() fr:Hide() end)
  return save
end

local function Build()
  local fr = BuildFrame()
  ui = { frame = fr }
  ui.caption = fr:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  ui.caption:SetPoint("TOP", 0, -12)
  Label(fr, "Title", 16, -40)
  ui.title = Input(fr, 420, 20, -54, NS.NEWS_TITLE_MAX)
  Label(fr, "Announcement", 16, -84)
  ui.body = BuildBody(fr)
  ui.count = fr:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  ui.count:SetPoint("BOTTOMRIGHT", -16, 144)
  Label(fr, "Event date and time, your local time (optional). Members get a reminder.", 16, -324)
  ui.date = Input(fr, 100, 20, -340, 10)
  ui.time = Input(fr, 60, 132, -340, 5)
  local hint = Label(fr, "2027-01-15   20:30", 204, -346)
  hint:SetTextColor(0.5, 0.5, 0.5)
  ui.important = CreateFrame("CheckButton", nil, fr, "UICheckButtonTemplate")
  ui.important:SetSize(24, 24)
  ui.important:SetPoint("TOPLEFT", 14, -366)
  Label(fr, "Important: members must confirm they have read it. You see who did.", 42, -372)
  ui.wide = CreateFrame("CheckButton", nil, fr, "UICheckButtonTemplate")
  ui.wide:SetSize(24, 24)
  ui.wide:SetPoint("TOPLEFT", 14, -390)
  Label(fr, "Also for the linked guilds that take our announcements (news= in their Guild Info).", 42, -396)
  ui.error = fr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  ui.error:SetPoint("BOTTOMLEFT", 16, 42)
  ui.error:SetWidth(430)
  ui.error:SetJustifyH("LEFT")
  ui.save = BuildButtons(fr)
end

-- id: the announcement to edit; nil writes a new one.
function NS.NewsOpenEditor(id)
  if not NS.NewsCanPost() then NS.Print("only officers can write announcements.") return end
  local store = NS.NewsStore()
  local item = id and store.items[id] or nil
  if item and (item.deleted or item.from) then item = nil end   -- another guild's is not ours to edit
  if not ui then Build() end
  editing = item and item.id or nil
  ui.caption:SetText(item and "Edit announcement" or "New announcement")
  ui.save:SetText(item and "Save" or "Post to guild")
  ui.title:SetText(item and item.title or "")
  ui.body:SetText(item and item.body or "")
  local upcoming = item and item.event and item.event > NS.NewsNow()
  ui.date:SetText(upcoming and NS.NewsWhen(item.event, "%Y-%m-%d") or "")
  ui.time:SetText(upcoming and NS.NewsWhen(item.event, "%H:%M") or "")
  ui.important:SetChecked(item ~= nil and item.important == true)
  ui.wide:SetChecked(item ~= nil and item.wide == true)
  ui.error:SetText("")
  Count()
  ui.frame:Show()
  ui.title:SetFocus()
end
