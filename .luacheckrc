-- luacheck configuration for CORELink (WoW addon, game Lua is 5.1)
std = "lua51"
max_line_length = 120              -- tests/size.sh caps files at 400 lines and functions at 40
codes = true
ignore = { "212", "581" }          -- WoW callbacks have fixed signatures; style-only rewrite hints
-- Globals this addon legitimately creates
globals = {
  "CORELinkDB", "CORENewsDB",
  "SLASH_CORELINK1", "SLASH_CORELINK2", "SLASH_CORENEWS1",
  "SlashCmdList",
  "StaticPopupDialogs",
  "ColorPickerFrame",              -- legacy picker API is configured by assigning fields
}
-- WoW API and UI globals the addon reads. Keep this list honest: if the game lacks one of these,
-- the code must guard it with `if X then`; luacheck only proves we spelled it right.
read_globals = {
  -- frames / UI
  "CreateFrame", "UIParent", "InCombatLockdown", "UnitAffectingCombat", "IsInInstance", "DEFAULT_CHAT_FRAME", "ChatFrame2", "NUM_CHAT_WINDOWS", "ChatTypeInfo", "RAID_CLASS_COLORS",
  "RaidNotice_AddMessage", "RaidWarningFrame", "PlaySound", "SOUNDKIT",
  "ChatFrame_AddMessageEventFilter", "ChatFrame_RemoveChannel", "ListChannelByName", "StaticPopup_Show", "C_AddOns", "GetAddOnMetadata",
  "GetChatWindowMessages", "GetChatWindowChannels", "ChatFrame1EditBox", "ChatEdit_ParseText", "hooksecurefunc",
  "Minimap", "GameTooltip", "GetCursorPosition", "UISpecialFrames", "RaidNotice_AddMessage", "RaidWarningFrame",
  -- chat / channels
  "SendChatMessage", "SendAddonMessage", "ERR_CHAT_PLAYER_NOT_FOUND_S", "JoinChannelByName", "StaticPopup_Hide", "JoinTemporaryChannel", "LeaveChannelByName",
  "GetChannelName", "GetChannelList", "C_ChatInfo", "C_Club",
  -- guild / player
  "GetGuildInfo", "GetGuildInfoText", "IsInGuild", "GetNumGuildMembers", "GetGuildRosterInfo", "GuildRoster",
  "C_GuildInfo", "GetClassInfo", "GetRealmName", "GetNormalizedRealmName", "UnitName", "UnitGUID", "UnitClass", "UnitFullName", "Ambiguate", "GetPlayerInfoByGUID",
  -- misc
  "C_Timer", "GetTime", "GetServerTime", "time", "date", "wipe", "issecretvalue", "strsplit", "unpack", "bit",
}
files["tests/harness.lua"] = {
  std = "+lua53",                 -- harness runs on the host Lua, defines the mocks as globals
  allow_defined_top = true,
  ignore = { "1.." },             -- setting mocks as globals is the point of the harness
}
files["tests/compat.lua"] = {
  std = "+lua53",                 -- runs on the host Lua (5.1 to 5.5); defines no globals
}
