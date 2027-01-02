CORE News: officers post guild announcements with /corenews; members see unread ones at login and on the minimap button. Announcements can be marked important (members confirm they read it, officers see who did) and can be sent to linked guilds, where that guild's officers approve or reject them first. The news= Guild Info field and /cl newsfrom mentioned below were dropped during development and are not in this release.

## [0.4.0-rc1](https://github.com/coreguild/CORELink/compare/v0.3.0...v0.4.0-rc1) (2027-01-02)


### Features

* **news:** CORE News, guild announcements with a window, catch-up for offline members and event reminders ([4d3c8ab](https://github.com/coreguild/CORELink/commit/4d3c8ab44e7ef3baa630527695e7e68a3c690901))
* **news:** important announcements that members confirm, and officers see who did ([a27eb58](https://github.com/coreguild/CORELink/commit/a27eb5814dca7c6079d982f39815f742dd6b81da))
* **news:** guildmates hand on who confirmed an important announcement ([a29a71c](https://github.com/coreguild/CORELink/commit/a29a71c12a656e3df2b3439011fd7d654a450df8))
* **news:** announcements for linked guilds, shown by the guilds that list the sender under news= ([9d74b35](https://github.com/coreguild/CORELink/commit/9d74b35b74bc98df2e2592add07208fefbc3f5fb))
* **news:** /cl newsfrom sets the guilds whose announcements a guild shows ([795d638](https://github.com/coreguild/CORELink/commit/795d638debe916f1fada4ccbfb1b19a1a4d55afe))
* **news:** every linked guild shows a linked announcement; whispers carry a keyed check value ([21c1ed0](https://github.com/coreguild/CORELink/commit/21c1ed0a7af3ca5a5579ae13c4c1a70d6b1ff174))
* **news:** another guild's announcement waits for approval by one of our officers ([05e310f](https://github.com/coreguild/CORELink/commit/05e310f39bd8f420c7231e0a6385cdcc6c55680b))
* **news:** officers see which character delivered another guild's announcement ([a6b9b8d](https://github.com/coreguild/CORELink/commit/a6b9b8d64f5f68b0877a6248dc686cd8ed344603))
* **news:** officers can reject another guild's announcement for their guild ([d7bd3b8](https://github.com/coreguild/CORELink/commit/d7bd3b83a3cbb9aebf636d3e73121aae9130d142))


### Bug Fixes

* **site:** review findings: download links, club= before guilds=, report fields, stricter command check ([bf1c93f](https://github.com/coreguild/CORELink/commit/bf1c93fa4cfae705c0b56b4405d0f677b6552709))
* **site:** review findings on the sectioned pages ([5068018](https://github.com/coreguild/CORELink/commit/5068018868c3a2c57b3d5913708bd55196fbd978))
* **news:** take an offline officer's announcement where the roster lists only who is online ([9bde2cc](https://github.com/coreguild/CORELink/commit/9bde2cca3969b5a5726b87ef797277c6127dd6d8))
* **news:** review fixes for handing on confirmations ([45b9b8a](https://github.com/coreguild/CORELink/commit/45b9b8aba97665b3ca693d39bed0ca0a242cd542))
* **news:** keep confirmations that a test build saved as a bare revision number ([c16edfc](https://github.com/coreguild/CORELink/commit/c16edfc4364ed1e87eb14358ed5ca93bd76ac4a9))
* **news:** the courier finds and greets a peer in each linked guild before offering announcements ([efe534e](https://github.com/coreguild/CORELink/commit/efe534e7fc40b535c35a40223a3bc836bce903fe))
* **news:** match a peer whether or not the whisper names their realm, and log why an offer is not taken ([af035b9](https://github.com/coreguild/CORELink/commit/af035b9fe6351cc01f35913e62a5d5c9585fefe9))
* **news:** the courier offers linked announcements soon after login ([3c3a94e](https://github.com/coreguild/CORELink/commit/3c3a94eb49b032a7a34e9c4bfbc48d28b6ca648d))
* **news:** review of linked announcements: who offers, per-guild limits, lost and waiting pieces ([998e45a](https://github.com/coreguild/CORELink/commit/998e45a24dca13b8afec563badb377dda1293e2a))


### Documentation

* **site:** guide pages for players, guild masters and troubleshooting on the download site ([6b1fd23](https://github.com/coreguild/CORELink/commit/6b1fd2344ea147db21e90f163516c09c5c63cb3d))
* **site:** the guide is the homepage, with a welcome and Download and CurseForge at the top; modern look ([d5e5658](https://github.com/coreguild/CORELink/commit/d5e56585d72ee6ea821b4b82acf3579f98ef147a))
* **release:** point the permanent-URL comment at site/download.html ([7660388](https://github.com/coreguild/CORELink/commit/76603886a04d0c24955bcf21577a4cccedaaaf25))
* **site:** a triangle accent in the hero, and fewer generic effects ([c7d538d](https://github.com/coreguild/CORELink/commit/c7d538d2c4f1f0e6879aedb29119704545c09eba))
* **site:** the CurseForge link is core-link ([f3d8f14](https://github.com/coreguild/CORELink/commit/f3d8f14fa9f00c639125d070f1cadb5b6947a5b6))
* **site:** the CORELink wolf in the hero, as the tab icon and brand mark, and the site in its colours ([bfbf23b](https://github.com/coreguild/CORELink/commit/bfbf23b7662b0275d35b331555086cc6df26ed75))
* **site:** every page in full-width sections themed on the logo ([ee7dbff](https://github.com/coreguild/CORELink/commit/ee7dbff3d942999e569dce2b47cca3d4c7780525))


### Maintenance

* **site:** match commands without a pipe into grep -q (broken pipe under pipefail in CI) ([d0bff68](https://github.com/coreguild/CORELink/commit/d0bff68b0dfea391aed6f16c3cf96b02ff2289e9))
* **news:** the linked-guild checks fail without the change instead of crashing ([babdf18](https://github.com/coreguild/CORELink/commit/babdf1834a7aa4f235de57ecd5ace2f62910ec93))

Direct download (RC channel): https://coreguild.github.io/CORELink/rc/CORELink.zip
