# CORELink commands and settings

Type `/cl` in WoW to see whether CORELink is on, whether it joined the chat channel, and which commands you can run. Guild masters can also change the settings their guild uses to connect.

## Check your connection

| Command | What it does |
|---|---|
| `/cl` | Shows whether CORELink is on, your guild tag, which channel you are connected to, where your settings came from, and which commands you can run. |
| `/cl guilds` | Lists guilds heard in the last 10 minutes. It also shows who is carrying chat for your guild. |
| `/cl report` | Opens a copy box with your addon version, connection status, and recent events. Share it when asking for help. |
| `/cl reload` | Re-reads Guild Information and tries to connect to the channel again. In combat it retries the channel and re-reads Guild Information when the fight is over. |

## Mute a guild, set a nickname, or turn CORELink off

| Command | What it does |
|---|---|
| `/cl on` | Turns CORELink on for this character. |
| `/cl off` | Turns CORELink off for this character. If your guild uses echo, you can still see messages another member re-posts into guild chat. |
| `/cl mute <tag>` | Hides messages from the linked guild with that tag on your client. |
| `/cl unmute <tag>` | Shows messages from the linked guild with that tag again on your client. |
| `/cl nickname <name>` | Sets the nickname shown to your guild and linked guilds. |
| `/cl nickname clear` | Clears your nickname. |

## Change how chat looks on your client

| Command | What it does |
|---|---|
| `/cl nicknames on/off` | Shows or hides other people's nicknames. |
| `/cl classcolor on/off` | Turns class colours for player names on or off. |
| `/cl officer on/off` | Turns highlighting for officers' messages on or off. |
| `/cl officercolor [RRGGBB\|reset]` | Sets the colour for officers' messages or restores the default, `40db27`: the guild green a shade darker. Type `/cl officercolor` on its own to open the colour picker. |
| `/cl window <n>` | Shows linked messages in the chat window you specify. Type `/cl window` on its own to show them in windows that already display guild chat. |

## Help relay messages

The courier is the addon user who carries messages from guildmates without CORELink. A peer is an addon user in another linked guild.

| Command | What it does |
|---|---|
| `/cl whisper on/off` | Controls whether your client can act as courier and pass along messages it receives from another courier. This is on by default. |
| `/cl echo on/off` | Controls whether your client can re-post linked messages into guild chat. This is on by default and only takes effect if your guild master adds `echo=on` to the CORELink line. |
| `/cl members` | Lists everyone in the link channel right now, grouped by guild, and puts the list in the copy box. A member whose guild CORELink doesn't know is greeted; run it again a few seconds later, and whoever is still under "guild not known" has no addon or didn't answer. |
| `/cl suspects` | Officers only (guild rank at or above the officer rank); a member's client keeps no such list, and the command isn't in their help line. Lists the lines CORELink didn't believe: lines dropped and lines shown under their real poster instead of the name written in them. Each entry has the date, who the game says delivered the line, the name and guild it claimed, its text and the reason. Up to 100 are kept on each character, and they survive logout. It starts with who sent them ("forged by Mallory x3; refused from Carol"), the same line `/cl report` carries. The last ten print in chat; all of them go in the copy box. `/cl suspects clear` empties the list. `/cl suspects watch` also says each one in chat as it's caught, with a red raid-warning banner and sound naming the poster, at most ten a minute; `/cl suspects watch off` stops that. |
| `/cl peers` | Lists known peers, their guilds and tags, and when CORELink last heard from them. |
| `/cl who` | Removed in 0.2.1. It only says so. |
| `/cl hello <First Surname>` | Contacts an addon user in another guild by character name. They appear in `/cl peers` once they answer. |

## Read and write guild announcements (CORE News)

Officers post announcements for their own guild. Everyone in the guild with CORELink gets them. Members who were offline get them from the next guildmate who is online. Read status is shared by all your characters on the account.

| Command | What it does |
|---|---|
| `/corenews` | Opens or closes the announcements window. Opening an announcement marks it read. An important one also has an **I have read this** button. `/cl news` does the same. |
| `/corenews popup on/off` | Controls whether the window opens by itself at login when something is unread or an important announcement is not confirmed. This is on by default. |
| `/corenews button on/off` | Shows or hides the minimap button. The button shows how many announcements are unread or wait to be confirmed. |

Officers (the guild master and every rank at or above the officer rank on the CORELink line) also see **New announcement**, **Edit** and **Delete** in the window. An announcement can carry an event date and time. Members see it at login on the day, and get a reminder 15 minutes before it starts. The 20 newest announcements are kept, for 90 days.

An officer can tick **Important** in the editor. Members then have to click **I have read this**; until they do, the window opens at every login. Officers see in the window who confirmed, with their CORELink nickname if they set one, and who of the members seen with the addon has not. A `*` marks a name that another member's client passed on while the officer was offline. Members without CORELink cannot confirm and are not listed.

An officer can also tick **Also for the linked guilds**. The announcement then goes to every linked guild, marked with your tag. In each of those guilds the officers see it first, marked as waiting; the members see it once one of their own officers clicks **Approve for our guild**. Officers also see which character delivered it. An officer can click **Reject** instead, also after it was approved: then nobody in the guild sees that announcement, and it cannot be brought back unless the other guild edits it. If it is edited later, the new text waits for approval again. Only your guild's officers can edit or delete it. It reaches another guild when one addon user of each guild is online at the same time; CORELink keeps offering it until then. Confirmations of an important announcement stay inside each guild.

## Control Community mirroring

| Command | What it does |
|---|---|
| `/cl mirror on/off` | Turns both reading and posting on or off for the Community configured with `club=`. Both are on by default. |
| `/cl mirror read on/off` | Shows or hides the Community's messages in guild chat. |
| `/cl mirror post on/off` | Starts or stops posting the guild messages you type to the Community. |
| `/cl mirror hide on/off` | Hides or shows the original Community messages in any chat tab where you added that channel. |

## Show debug messages

| Command | What it does |
|---|---|
| `/cl debug on/off` | Shows or hides debug messages in chat. Recent events still appear in `/cl report`. |

## Guild master commands

These commands change settings on your client. To share the settings with your guild, run `/cl publish` and paste the line it shows into Guild Information.

| Command | What it does |
|---|---|
| `/cl setup <channel> <password> [tag]` | Sets up CORELink on your client and shows the line to paste into Guild Information. Use `-` for no password. |
| `/cl publish` | Shows the current CORELink line again. |
| `/cl channel <name>` | Changes the channel name on your client. |
| `/cl password <password>` | Changes the channel password on your client. |
| `/cl tag <tag>` | Changes the guild tag on your client. |
| `/cl officerrank <n>` | Treats ranks 0 through `n` as officers when displaying chat. Rank 0 is the guild master. |
| `/cl clear` | Clears the connection settings on your client. |

## Guild Information settings

See [Link your guild](../README.md#link-your-guild) for a setup example. The square brackets below mark optional fields. Leave the brackets out of the line you paste into Guild Information.

```text
CORELink: <channel> <password|-> [tag|-] [officerRankCutoff] [club=<community>] [echo=on] [guilds=<name>, <name>]
```

- Use the same channel and password for all linked guilds. Use `-` in the password position if the channel has no password.
- Give each guild a distinct tag of up to eight characters. Use `-` or omit the tag to let CORELink make one from the guild name.
- The officer rank cutoff defaults to 1, so ranks 0 and 1 are shown as officers.
- Add `echo=on` if you want one addon user to re-post linked messages into guild chat for members without CORELink. Try this in a test guild before using it on the live Forever servers.
- `guilds=` followed by guild names is still accepted at the end of the line, and does nothing since 0.2.1. You can leave it or delete it.

### Mirror chat into a WoW Community

1. Create a World of Warcraft Community and give it a unique short name. Share its invite link with the members who need access.
2. Add `club=<short name>` to each guild's CORELink line before `guilds=`, if present. You can also use the Community's numeric ID or its full name without spaces.
3. In the Community settings, add one channel per linked guild. Name each channel after its guild tag and put `CORELink` in the channel description.

Members can read linked messages in guild chat without adding the Community channel to a chat tab.
