# Architecture

How the code is organised and how one line travels through it. Read this before changing anything in
`CORELink/`.

## What the game allows, and the design that follows

Measured on live WoW: Forever on 2026-11-08:

| The game | So CORELink |
|---|---|
| A custom chat channel is shared by every realm, and its text is readable by addons | uses one hidden channel as the broadcast path, with no realm bookkeeping |
| Addon messages on a custom channel are refused by the server | never sends addon messages on the channel |
| Chat text can be sent only from inside the player's own keypress | posts a player's own lines from the chat send hooks, and nothing else |
| Guild addon messages reach guildmates on every realm | uses them for presence, nicknames, and fanning a carried line out to the guild |
| Whisper addon messages reach any player by plain `First Surname`, from a timer | uses them for lines nobody's keypress can post: the courier carries them |
| Community text reaches addons sealed | mirrors into the community for humans to read, and shows posts by channel name |

Two transports, chosen by who typed the line:

1. **An addon user's own line** goes into the hidden channel as packed text from the chat send hooks, inside
   their keypress. Every addon user in every guild reads it.
2. **A line from a member without the addon** is carried by the guild's courier: whispered to one peer in each
   other guild, who shows it and fans it out to their guildmates over the guild addon channel.

## The files

The game loads the files in the order the TOC lists them. Every file begins with `local _, NS = ...`: the game
hands each file the same private table, and a file puts on it whatever later files need. A file copies off
`NS` at load time only what earlier files defined (`tests/load-order.lua` checks it); anything else it reaches
as `NS.Name()` when called.

| File | What it owns |
|---|---|
| `Core.lua` | Constants, the shared tables (`seen`, `heard`, the whisper queue, the registries), small helpers (`Print`, `Debug`, `Hash`, `Truncate`, `IsMe`, `GetTag`, `RankNickPrefix`). |
| `Channel.lua` | The hidden chat channel: join, hide, notices and refusals, `SendChannelText`, the whisper queue drain. Owns `NS.conn`. |
| `Club.lua` | The Blizzard Community: resolving the `club=` token, its channels, keeping them subscribed, post authors. Owns `NS.club`. |
| `GuildInfo.lua` | The `CORELink:` line in Guild Info: parse it, build it, clear it when a guild has none, the copy box. |
| `Roster.lua` | Our guild's members: ranks, our own full name, nicknames, presence, the guild addon channel dispatcher. Owns `NS.addonUsers`. |
| `Echo.lua` | Re-posting linked guilds' lines into plain guild chat for members without the addon (ECHO claims). |
| `Display.lua` | Drawing another guild's line in guild chat; the dedupe between relay and community copies; the officer colour filter. |
| `Whisper.lua` | The courier election, peers, greetings, carrying lines (HELLO, PEER, DIR, WB). Owns `NS.peers`. |
| `Relay.lua` | Our own typed line out as channel text, the courier's carry of a guildmate's line, every packet in (`ShowPacket`), the LINE fan-out. |
| `Mirror.lua` | Posting typed guild lines into the community and showing its posts in guild chat. Owns `NS.mirror`. |
| `Hooks.lua` | The chat send hooks, the one place the addon runs inside the player's keypress. |
| `Events.lua` | The event frame, saved variables, login, message dispatch, the housekeeping ticker, `StatusLine`. |
| `Report.lua` | `/cl report`, `/cl guilds`, `/cl peers`. |
| `Members.lua` | `/cl members`: the link channel's member list from the game, grouped by guild. |
| `Suspects.lua` | `/cl suspects`, for officers only: lines the relay did not believe, kept in the saved variables with who delivered them. |
| `News.lua` | CORE News, the guild's announcements: the saved store (`CORENewsDB`), what makes an announcement valid, who may post, read status, event dates. Owns `NS.news`. |
| `NewsSync.lua` | Announcements on the guild addon channel: `NEWSITEM` pieces, the `NEWSHAVE` list of what a client holds, the one-a-second send queue. |
| `NewsAck.lua` | Important announcements: what this account confirmed, the `NEWSACK`, `NEWSACKH` and `NEWSACKS` packets, and the names of who confirmed, which every client keeps and hands on. |
| `NewsMac.lua` | HMAC-SHA-256 keyed with the link channel's name and password: the check value on what one guild's client whispers to another's about announcements. |
| `NewsApprove.lua` | Another guild's announcement waits for an officer of this guild: who approved which copy, the `NEWSOK`, `NEWSNO` and `NEWSOKQ` packets. |
| `NewsLink.lua` | Announcements for linked guilds: the courier's offer by whisper (`NEWSWH`, `NEWSWQ`, `NEWSWI`), and what a peer takes and hands to its own guild. |
| `NewsUI.lua` | The announcements window: the list, the reader, the officer's New, Edit and Delete buttons. |
| `NewsEdit.lua` | The officer's editor (title, text, optional event date and time) and `NS.NewsSubmit`, its one function. |
| `NewsAlerts.lua` | The window at login when something is unread, the chat line for news that arrives later, event reminders, the minimap button, `/corenews`. |
| `Commands.lua` | Every other `/cl` command, one function each, the dispatcher, the help line built from the command table. |

Limits, enforced by `tests/run.sh`: a file is at most 400 lines, a function at most 40, a line at most 120.
A function does one thing its name states and fits on a screen.

## Registries

Four tables on `NS` let a file add behaviour without the file that dispatches knowing about it:

| Registry | Filled by | Read by |
|---|---|---|
| `NS.events[event]` | any file, before or after `Events.lua` loads | `Events.lua` registers each key with the game as it is set and calls the handler |
| `NS.guildPackets[cmd]` | `Roster`, `Echo`, `Relay` | `Roster.lua` when a GUILD addon message arrives |
| `NS.whisperPackets[cmd]` | `Whisper` | `Whisper.lua` when a WHISPER addon message arrives |
| `NS.commands[name]` | `Commands`, `Report` | the `/cl` dispatcher in `Commands.lua`; the help line is built from the keys |

To add a `/cl` command, add `NS.commands.name = function(arg) ... end`. To handle a new packet on the guild
addon channel, add `NS.guildPackets.NAME = function(rest, sender) ... end`. To listen for a game event, add
`NS.events.EVENT_NAME = function(...) ... end`. Nothing else changes.

## Shared state

Defined in `Core.lua`, used everywhere:

| Table | Key -> value | Why |
|---|---|---|
| `NS.db` | the saved variables (`CORELinkDB`, per character) | settings, nicknames, mutes, saved peers, an officer's kept suspect list (up to 100 lines other players wrote); nil until ADDON_LOADED |
| `NS.seen` | packet id -> time | a line already relayed, read, carried or fanned: do not do it again |
| `NS.seenText` | `NS.TextKey` of a line -> time | the same line under another packet id (a quest link is written per viewer): not carried, not shown again |
| `NS.pending` | packet id -> true | the courier's back-off is deciding whether to carry it |
| `NS.displayed` | packet id -> time | already shown in guild chat |
| `NS.heard` | guild tag -> time | guilds whose lines reached us in the last 10 minutes, by any path |
| `NS.whisperQueue` | whispers waiting | drained a few per second by `Channel.lua` |
| `NS.whisperedAt` | whisper target -> when a whisper last left for them | written by the drain in `Channel.lua`; `Whisper.lua` reads it to recognise the game's "not playing" answer, and prunes it |
| `NS.authorClass`, `authorOfficer`, `authorNick`, `authorSeen` | author -> what packets told us | community posts carry none of it |

Each feature file owns its own state and exposes it for `/cl report`: `NS.conn` (channel diagnostics),
`NS.club` (stream state), `NS.mirror` (mirror counters and hooks), `NS.peers`, `NS.addonUsers` (guildmates
seen running the addon), `NS.relayStats`, `NS.whisperStats`, `NS.echoStats`.

## The life of a line

A member of guild MAIN types "hello" in guild chat.

**If the author runs the addon:**

1. **`Hooks.lua`** sees the send inside the author's keypress and calls `Relay.lua`, `RelayTyped`.
2. **`RelayTyped`** hashes the tag, author and text into an id, packs `CL4~id~MAIN~Author~CLASS~flags~nick~hello`,
   and `Channel.lua`, `SendChannelText` posts it into the hidden channel as text. One send, every realm.
3. **`Events.lua`, `CHAT_MSG_CHANNEL`** on every addon user's client hands the text to `Relay.lua`,
   `OnLinkMessage`, which calls `ShowPacket`. The author is the player the game says posted the text; a packet
   naming someone else is shown under its poster, without the rank and nickname it claims, and its poster is
   noted as nothing. MAIN clients note the author as an addon user and show nothing,
   since they saw the line natively. Other guilds' clients note the author as a live peer of MAIN and show
   `[MAIN] [Author]: (Rank Nick) hello` in every chat window with Guild chat, class and officer coloured
   (`Display.lua`), unless the same author was just shown from the community (`CrossSeen`).
4. **`Echo.lua`, `MaybeEcho`**: with `echo=on`, one client in each receiving guild claims the id over the guild
   addon channel (ECHO) and re-posts the line as real guild chat for members without the addon.
5. **`Mirror.lua`** also posts the typed line into the community from the same keypress.

**If the author does not run the addon:**

1. Every MAIN client sees the line natively (`CHAT_MSG_GUILD`, `Relay.lua`, `OnGuildMessage`). Only the courier
   acts: the alphabetically first MAIN member seen running the addon in the last six minutes (`Whisper.lua`,
   `Courier`). It waits a short back-off, and if no copy of the line appeared on the channel meanwhile, packs it.
2. **`Whisper.lua`, `WhisperOut`** whispers `WB~<packet>` to the freshest live peer of every other guild.
3. **The peer** (`whisperPackets.WB`) accepts it if the sender is a known peer or the guild has been heard on
   the channel, shows it with `ShowPacket`, and sends `LINE~<packet>` once to its own guild over the guild addon
   channel. Every guildmate's client shows it (`guildPackets.LINE`). Nothing is carried onward.

## Packets

Addon messages carry the prefix `CORELink`; fields are separated by `~`.

| Where | Packet | Meaning |
|---|---|---|
| hidden channel, as text | `CL4~id~tag~author~class~flags~nick~text` | an addon user's own guild line (`flags` = `O<rank>` for officers) |
| guild | `PRESENT~version` | I run the addon (elects the courier); every two minutes and at login. A version higher than the reader's own produces the update notice |
| guild | `NICK~name`, `NREQ` | nickname, request for nicknames |
| guild | `LINE~<CL4 packet>` | a carried line fanned out to guildmates |
| guild | `ECHO~id` | this client is echoing that line |
| guild | `NEWSITEM~id~rev~part~parts~<piece>` | one piece of an announcement; the pieces joined are `author~by~at~mod~event~flags~title~body` |
| guild | `NEWSHAVE~floor~ceil~id.rev.age,...` | the announcements the sender holds, newest first; `age` is `mod - at`; a long list is several messages, each covering the dates after `floor` and before `ceil` |
| guild | `NEWSACK~id.rev.age,...` | the sender confirmed these copies of important announcements (`age` as in `NEWSHAVE`) |
| guild | `NEWSACKH~id.rev.age.n.hash,...` | the sender holds `n` names of who confirmed the current copy of each important announcement; `hash` is of those names, sorted |
| guild | `NEWSACKS~id~rev.age~name,name,...` | names the sender holds of who confirmed that copy |
| guild | `NEWSOK~officer~id.rev.age,...` | that officer approved these copies of another guild's announcements for this guild |
| guild | `NEWSNO~officer~id.rev.age,...` | that officer rejected these copies: nobody in this guild sees them |
| guild | `NEWSOKQ~id.rev.age,...` | the sender holds these copies unapproved and asks who knows of an approval |
| whisper | `HELLO~tag~realm~guild`, `PEER~tag~realm~guild` | greeting and answer between addon users of different guilds |
| whisper | `DIR~name@realm@tag@guild;...` | gossip: peers worth greeting |
| whisper | `WB~<CL4 packet>` | a carried line |
| whisper | `NEWSWH~mac~id.rev.age,...` | the sender's guild has these announcements for linked guilds |
| whisper | `NEWSWQ~mac~id,id,...` | the answer: the ones the receiver's guild wants (none: it has them) |
| whisper | `NEWSWI~mac~id~rev~part~parts~<piece>` | one piece of one, packed as in `NEWSITEM` with `@TAG` in the flags |

These formats cannot change while a release that reads them is still supported: see the next section.

## Announcements (CORE News)

An officer writes an announcement in the window (`NewsEdit.lua`). `News.lua` gives it an id, revision 1, the
time, and the officer's name, stores it in `CORENewsDB` and hands it to `NewsSync.lua`, which cuts it into
`NEWSITEM` pieces and sends them to the guild one a second. Guild addon messages need no keypress and reach
every realm, so nothing here touches the link channel or other guilds.

Every guildmate's client puts the pieces together and takes the announcement if it is well-formed, not from
more than five minutes in the future, not older than 90 days, newer than the copy it holds (a higher `rev`; for the same `rev`, the later
`mod`), and made by someone who is an officer on its own roster (`NS.IsOfficer`, a rank at or below the
officer rank of the Guild Info line). A client remembers the officers its roster showed (`officers` in
`CORENewsDB`, at most 60 per guild), because a roster may list only who is online: an officer the roster no
longer shows is still taken for one for 30 days (`NS.NewsIsOfficer`). One the roster shows below the officer
rank is forgotten at once, and so is one missing from a complete read that names offline members, since that
read covers everyone and they have left the guild. An edit is the next `rev`; a deletion is a `rev` with the `D` flag and no
text, kept as a marker so the deletion spreads. Each client keeps the 20 newest (markers included) and drops
what is past 90 days at login and every ten minutes. A revision more than 100 past the copy a client holds is
taken only from its author, so nobody else can post a number that later edits cannot top.

Members who were offline catch up from guildmates. Every client sends `NEWSHAVE` 30 seconds after login and
every ten minutes, unless a guildmate just sent the same list. A client that holds something the sender
lacks sends it after a random 1 to 10 seconds, unless a guildmate began sending it during that wait. Once a
client's first piece has left, it sends the rest whatever it hears. A client that lacks something the sender
holds answers with its own list, once per copy, and is sent it the same way. The list carries `age` so that
two copies with the same `rev` are told apart.

A reader cannot verify the officer. Guild addon messages name their sender, but an announcement handed on names
its officer only in its text, so a guildmate with a changed addon can hand on an announcement that claims an
officer wrote it. Twenty such announcements dated now would also push every real one out of the 20 kept.
Players outside the guild cannot, because the guild addon channel reaches only the guild. The log (`/cl report`) names who
delivered each announcement taken.

Read status (`read[id] = rev`), the reminders already given and the settings are in `CORENewsDB`, which is
saved for the account, not per character, and keyed by guild name.

## Frozen formats

0.2.2 is the oldest supported release (the addon was announced to the guilds with it; 0.2.0 and 0.2.1 are
dropped) and those clients will never change. What they read and write is frozen:

* the addon message prefix `CORELink`;
* the channel line `CL4~id~tag~author~class~flags~nick~text`: exactly `CL4`, seven fields, text takes the rest.
  0.2.2 drops any other version, so a `CL5` line is a line 0.2.2 players never see;
* the line id, `NS.Hash(tag .. author .. msg)`: both sides must compute the same id or duplicates get through;
* the whisper packets `HELLO~tag~realm~guild`, `PEER~tag~realm~guild`, `DIR~name@realm@tag@guild;...`, `WB~<packet>`;
* the guild packets `PRESENT~version`, `NICK~name`, `NREQ`, `LINE~<packet>`, `ECHO~id`;
* the echoed guild chat line `[TAG] Name (Rank Nick): text`: 0.2.2 recognises an echo by `[TAG] ...: ` at the
  start, to hide it and to keep its courier from carrying it back out;
* the Guild Info line `CORELink: <channel> <password|-> [tag|-] [officerRank] [club=..] [echo=on] [guilds=a, b]`;
* the saved variables `CORELinkDB` as 0.2.2 wrote them.

### Important announcements

An officer can mark an announcement important (the `I` flag in the `NEWSITEM` flags field). Each account
then has to confirm it with the button in the window: reading is not enough, the window opens at every login
until it is done, and an edit asks again. `store.acked[id]` holds the copy the account confirmed, as
`rev.age`: two officers' edits can carry the same `rev`, and a confirmation is of one text. Confirming also
marks it read, and is sent even with the addon switched off.

A client sends `NEWSACK` when its player confirms and 40 seconds after every login (so every character of
the account is counted). The name is the sender the game reports; a client's own name gets on its list when
its own message comes back from the guild channel. Every client keeps the names and hands them on, so an
officer who was offline learns them from whoever is online. Names heard from the member's own client are in
`store.acks[id]`, names a guildmate handed on in `store.told[id]`; each holds at most 1000 per announcement
and is dropped with the announcement.

* Ten seconds after that login step, and ten seconds after an important announcement reaches it, a client
  sends `NEWSACKH`: for each important announcement, how many names it holds for the current copy and a hash
  of them.
* A client that hears a `NEWSACKH` entry different from its own, for a copy it holds, sends its names in
  `NEWSACKS` if it holds as many or more. It waits a random time first (longer the more addon users it has
  seen, at most about a minute), sends one message a second while its send queue is short, leaves out every
  name anyone sent since that `NEWSACKH` arrived, and mostly stands back while a guildmate is sending.
* If it holds fewer, it answers with its own `NEWSACKH` entry so that the other side sends, unless it holds
  that many by then or a guildmate holding the same names answered first.
* A client that hears `NEWSACKS` keeps the names and then sends those it holds that nobody sent since the
  names started going by.

A handed-on name is taken on the sender's word, like a handed-on announcement: any guildmate can send one
for someone who did not confirm, with a one-line script. So the officers' list marks handed-on names with
`*`, and they are kept apart so that they cannot fill the table against names heard directly. A name must
pass `NS.ValidName` on both paths, so every client counts the same names. Names travel as the game shows them to the client, the same way
`by` does in `NEWSITEM`. Only officers are shown the list: who confirmed the current copy, and who of the
guildmates seen with the addon this session has not. Members without the addon cannot confirm and cannot be
listed.

### Announcements for linked guilds

An officer can mark an announcement for the linked guilds too (`wide`, the `W` flag). Every linked guild
shows it: a linked guild is one whose clients know the link channel's name and password, and there is no
list to keep. Each of the three whisper kinds carries a check value, `NS.NewsMac` (`NewsMac.lua`): the first
16 hex characters of HMAC-SHA-256, keyed with the lower-cased channel name and the password, over the packet
kind, the sender's name and the rest of the message. A client without the password cannot make one, and a
message heard from one player cannot be sent again by another. Two limits: every member of every linked
guild has the key, and a peer's guild is what its `HELLO` said, so a member of one linked guild can pose as
another's courier; and a channel without a password gives no protection at all. The game's `bit` library is
needed; without it nothing is sent or taken.

One client per guild offers its guild's own `wide` announcements to one live peer of every other guild: the
alphabetically first of the addon users seen in the last six minutes whose client has sent an announcement
packet (the chat courier may run a release without the feature). It sends
`NEWSWH~mac~id.rev.age,...`, 15 seconds after one is posted or edited and every ten minutes, until that
guild's peer answers the same list with an empty `NEWSWQ`. Before the offer the courier looks up the link
channel's members and greets the ones whose guild it does not know (`NS.FindPeers`), and sends the chosen
peer its own `HELLO`, so that each side knows the other's tag. The peer is the freshest one that did not
leave an offer unanswered in the last hour, so a peer on an older release does not block its guild.

The peer answers `NEWSWQ~mac~id,id,...` with the ones its guild lacks or holds an older copy of from that
same guild; a copy it asked for and did not get is asked for again after a minute. The courier sends each as
`NEWSWI~mac~id~rev~part~parts~<piece>` (packed as in `NEWSITEM`, with `@TAG` naming the courier's guild),
one answer per offer, from its own queue of at most 400 pieces at one a second, so carried chat is not held
up; in chat lockdown the pieces wait. A peer that is still waiting for what it asked does not answer
"nothing wanted", and does not keep the deletion of an announcement it never held. The peer takes an announcement only if its `from` is the tag it knows the whisperer by, then hands it to
its own guild as `NEWSITEM`, where the usual sync spreads it.

Rules that hold on every client: an item with `from` is never offered onward and cannot be edited or deleted
outside the guild that wrote it; a copy never replaces one with a different `from` (none included), so no
guild can change another's announcement; the store keeps twenty of a guild's own and twenty per other guild (sixty
from other guilds at most), so none crowds out another. Confirmations of an important announcement stay inside each guild.

### Approval by the receiving guild's officers

Another guild's announcement is stored and handed on as soon as it arrives, but `NS.NewsList` shows it to
members only once an officer of their own guild approved it (`NewsApprove.lua`, `store.ok[id] = { copy, by }`).
Until then officers see it marked as waiting, with an **Approve for our guild** button; it is not unread, does
not pop up and asks for no confirmation on a member's client. The approval names the copy (`rev.age`), so an
edit made in the other guild waits again, and each receiving guild approves for itself.

The officer's client sends `NEWSOK~officer~id.rev.age`. A client that holds a waiting copy sends `NEWSOKQ`
45 seconds after login and every ten minutes, unless a guildmate asked about the same copy in the last ten
minutes; a client that knows the approval answers with `NEWSOK` after one to five seconds, unless a guildmate
answered first. When an approval makes a held copy visible, the client treats the announcement as newly
arrived.

An officer can also reject a copy, waiting or already approved (`NEWSNO`, `store.ok[id].no`). A rejected
copy shows to nobody in the guild, officers included, and stays stored so it is not fetched again. A
rejection is final for its copy: it replaces an approval and an approval never replaces it; a client that
hears `NEWSOK` for a copy it knows as rejected answers `NEWSNO`. A copy edited in the other guild waits for
a decision again.

An approval or rejection is believed when the officer it names is an officer on the roster, whoever hands it on, the same
rule as for the guild's own announcements. So approval stops members of other linked guilds from putting an
announcement in front of this guild's members. It does not stop a guildmate with a changed client, who could
already forge the guild's own announcements. A forged edit or deletion from another linked guild can still
hide an approved announcement until an officer approves again.

To help the officer decide, the client that takes an announcement by whisper records the character that
sent it (`item.via`; the game names a whisper's sender, so this is not the sender's claim) and hands it on
inside the flags field of `NEWSITEM` as `@TAG Name`. Officers see "Delivered by Name"; on a client that got
it from a guildmate the line adds "says a guildmate's client" (`item.direct` is set only where the whisper
arrived, and is never sent).

`NEWSITEM`, `NEWSHAVE`, `NEWSACK`, `NEWSACKH`, `NEWSACKS`, `NEWSOK`, `NEWSNO`, `NEWSOKQ`, the whisper kinds `NEWSWH`, `NEWSWQ`, `NEWSWI`
and `CORENewsDB` are newer than 0.2.2, which ignores them. They freeze the same way
with the first release that carries them.

New data never goes inside an existing format. It travels in:

* a new packet kind whose name is letters only and does not start with an existing kind's name. 0.2.2 reads
  the leading letters as the kind and ignores a kind it does not know, but it reads `NICK2~x` as `NICK` with
  the name `2x`;
* a new `key=value` field on the Guild Info line, after the four positional fields (`-` for no tag, then the
  officer rank) and before `guilds=`. 0.2.2 takes the third and fourth words as tag and rank whatever they are:
  it reads `CORELink: chan pw echo=on` as the tag `echo=on`. `/cl publish` always writes all four.

`tests/compat.sh` holds this: it loads the addon from the baseline tag and from the working tree into fake
clients, two guilds with one of each, and passes lines, greetings, settings and saved variables between them.
The baseline (`BASELINE` in that script, `v0.2.2`) is the oldest release that must keep working, not the
previous release. Changing a frozen format means dropping that release: a decision for a human, made by
raising `BASELINE`.

Today the code reads `CL4` only (`ParsePacket`); the rule above is for whoever adds `CL5`. A packet-shaped line with a later word (`CL5~id~tag~`) from another guild is not
shown; the first one in a session, by any path, prints one notice asking the player to update and is noted in
`/cl report` (`Relay.lua`, `NoteNewerProto`). An earlier word (`CL3~`) is ignored silently.

## Peers and the courier

A peer is an addon user of another guild. Clients learn them from ordinary traffic: the author of every line
on the channel is one. A HELLO/PEER exchange adds one by hand (`/cl hello`), and gossip (DIR) suggests more.
`guilds=` on the Guild Info line is still read but does nothing: it fed a `/who` lookup of the listed guilds,
which the game blocks outside a keypress (removed in 0.2.1). Peers are saved between sessions; one that never answered is never
whispered to. The courier pings its peers every ten minutes to keep them fresh.

## Things the game will not let us do

Collected in `agents/wow-api-gotchas.md`. The ones that shape this design: addons cannot write Guild Info;
chat text needs a keypress and addon packets are refused on channels; community sends work only inside a
keypress and community text arrives sealed; chat is paused in instanced lockdown.
