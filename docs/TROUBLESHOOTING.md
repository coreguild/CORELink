# Troubleshooting CORELink

Type `/cl` in WoW to check whether CORELink is on and whether it joined the channel. If you need help, type `/cl report` and copy the report from the box it opens. Tell the person helping you which guild sent the message and which guild couldn't see it.

## `/cl` says `NOT CONFIGURED`

Ask your guild master to check for a CORELink line in Guild Information. If they've just added or changed the line, type `/cl reload` to load the updated settings.

## CORELink says the channel password is wrong

Ask the guild masters to compare the CORELink lines in Guild Information. The channel name and password should match in every linked guild. Once your guild master saves the corrected line, type `/cl reload` to try connecting again.

## `/cl` still says `not joined` after login

Press a key or click in the game world, then type `/cl` again. If you still see `not joined`, share the output of `/cl report` so the person helping you can see the last message WoW sent about the channel.

## I can't see messages from another guild

1. Ask someone in the other guild to type `/cl` and check your own status too. Both should say `ON` and `joined`. Use `/cl report` to check that you're both running 0.2.0 or later on the live Forever servers.
2. Ask that player to send a message in guild chat, then send one back to check whether messages travel both ways.
3. If either message is missing, run `/cl report` on both characters. If the sender's report says `lastSend refused`, WoW refused a send. If the receiver's report lists the sending guild under `heard`, check whether the receiver has muted that guild.

## I only see messages from players who have CORELink

Send a guild chat message while CORELink is on. Then ask someone in the other guild to have their courier run `/cl peers` and look for your character's name. The courier is the player whose addon carries messages for guild members without CORELink. If your name isn't listed, the courier can type `/cl hello <FirstName Surname>` with your character's full name to make contact.

## A guild member without CORELink can't see linked messages

Ask them to install CORELink if they want to read linked chat. If your guild master wants members without the addon to see it too, they can try [enabling echo](COMMANDS.md#guild-information-settings) in a test guild first. Echo lets another member's addon re-post linked messages into guild chat.

## My nickname or officer label is missing from my own messages

Type `/cl report` and check the version at the start. If it's older than 0.2.0, install a newer version. If you're already up to date, share the report when asking for help.

## A message shows under a name that can't exist, or from the wrong guild

Update CORELink. Versions up to 0.2.2 showed whatever name, rank and guild a message claimed, and anyone in the link channel could type one. Newer versions show the character that really posted a line, drop a line whose author isn't a possible character name, and drop a line that a member of your own guild sends under another guild's name. `/cl report` on a client that dropped one says who delivered it.

For officers, `/cl suspects` lists every such line this character caught, with the date and who the game says delivered it, and keeps them after logout. On the link channel the deliverer is whoever typed the line. A line that arrived by whisper or from a guild member's client may have been passed on by someone who only carried another player's fake, so treat that name as a lead, not proof. A member's client keeps no list, and their `/cl report` has no `suspects` part and no log lines about refused or forged lines: to see why a line was dropped, read an officer's report.

## The same message appears twice

Older versions could show a message with a quest link more than once in the linked guild, because the game writes the link differently for each player. Update the addon in both guilds.

If it keeps happening, ask the sender and receiver to run `/cl report`. Share both reports and mention whether your guilds also share chat through a WoW Community.

## WoW says "No player named X is currently playing"

WoW shows this notice when someone logs off before a whisper reaches them. CORELink whispers players in linked guilds to greet them and to pass along messages from guild members without the addon. It hides the notices it recognizes as replies to its own whispers and stops whispering that player until they're back. Version 0.2.0 only hid the replies to greetings, so update if you see the notice repeat after a player in a linked guild logs off. If it keeps appearing on a newer version, share a report.

## WoW says "Interface action failed because of an AddOn"

If your Guild Information line has a `guilds=` list, update CORELink, or ask your guild master to delete `guilds=` and the names after it from the line. Version 0.2.0 looked up the listed guilds after login and every ten minutes, and WoW refuses that lookup from an addon. Version 0.2.1 no longer does the lookup. If the notice still appears, another addon may be the cause.

## CORELink says a guild member runs a newer version

Check CurseForge, or wherever you installed CORELink, for an update. Addons can't check the web, so CORELink learns about a newer version from guild members who already run it. If you find nothing newer there, the guild member may be testing a version that isn't published yet. You see the notice once per version.

## CORELink says a linked guild runs a newer CORELink it can't read

Update CORELink. A linked guild sent a message in a newer format than your version reads, so you won't see that guild's messages until you update. You see the notice once per session. It's about another guild's message format, not about a guild member's version.

## WoW says "Interface action failed because of an AddOn" during play

Update CORELink. Versions up to 0.2.1 re-read Guild Information at least once a minute, and WoW sometimes refuses that to addons and shows this notice. Newer versions read it at login and every five minutes after that, and never in combat. A changed CORELink line reaches members who are online within five minutes; `/cl reload` loads it at once, or right after the fight if you're in combat. If the notice still appears, send the `/cl report`: its log says what your character was doing when the read was refused.

## I type a `/cl` command and nothing appears

Update CORELink. Versions up to 0.2.1 print their replies in the first chat tab, usually named General, so you don't see them while you're reading another tab. Until you update, click the first tab after typing the command, or use `/cl report`, which also opens a copy box. Newer versions reply in the tab you typed the command in. Messages CORELink shows by itself, such as a failed channel join, still appear in the first tab.

## Read the report

| Field | What it tells you |
|---|---|
| `version` | The first words of the report: the CORELink version you run. `dev (unreleased build)` means a copy that didn't come from a release. `(newer seen: X)` after it means a guild member reported version X this session. Nothing after it means nobody online reported a newer one. |
| `proto` | The message format your version reads. `(a linked guild sent a newer one)` after it means a newer format arrived this session; the log has the number. |
| `channel` | A number after `id` means you joined the channel. `id not joined` means you haven't joined. |
| `lastNotice` | The most recent channel notice from WoW. If `NOT_ALLOWED_IN_CHANNEL` keeps appearing, include it when you ask for help. |
| `lastSend` | `ok` means the local send call completed. `refused` means the server reported a refusal. `error` means the call itself failed. |
| `me` | The name CORELink knows for your character. `short:` means it hasn't learned your full name, which can affect nicknames and who carries messages. |
| `heard` | Guild tags heard in the last ten minutes. |
| `relay` | Counts messages you typed and relayed, messages you carried for guild members, and linked messages shown to you. |
| `mirror` | Community connection details. `member=false` means this character isn't a member of the configured Community. |
| `whisper` | Shows the courier and counts known peers, carried messages sent or received, and messages passed on to your guild. |
| `log` | The last 20 debug events. Use `/cl debug on` to also show new events in chat. |

See the [testing guide](../agents/testing.md) for the full in-game checks and the [architecture guide](ARCHITECTURE.md) for how messages travel between guilds.
