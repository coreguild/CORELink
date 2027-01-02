# Development

New here? Start with [ONBOARDING.md](../ONBOARDING.md). Branch and commit rules are in
[CONTRIBUTING.md](../CONTRIBUTING.md); how the code is organised is in [ARCHITECTURE.md](ARCHITECTURE.md).
AI agents (and people using one) read [AGENTS.md](../AGENTS.md) and `agents/`.

## Repository layout

| Path | What it is |
|---|---|
| `CORELink/` | The addon: twenty-three Lua files and two TOCs. This folder is what goes into `Interface/AddOns/`. |
| `tests/` | `run.sh` runs the checks below without the game. `harness.lua` is the mock WoW API, `compat.sh` and `compat.lua` the test against the released addon, `size.sh` the size limits, `site-render.sh` the site test, `secrets.sh` and `curseforge-args.sh` the release scripts' guard rails. `mutation.sh` (CI runs it too, separately) proves a check fails without the change. `review-evals/` measures the reviewer against past bugs. |
| `scripts/install-local.sh` | Symlinks the addon into your WoW client so edits are live after `/reload`. |
| `scripts/package.sh` | Builds `dist/CORELink-<version>.zip`, stamping the version into the TOCs, after running tests. |
| `scripts/release.sh` | `rc` / `final` / `site`: tags, GitHub pre-release or release, and the site on `gh-pages`. Run by the **release** workflow button, or locally. |
| `scripts/release-names.sh` | The version a tag's build is stamped with and the names its zip may have; sourced by `release.sh` and `curseforge-upload.sh`, checked by `tests/release-names.sh`. |
| `scripts/render-site.sh` | Renders every page in `site/` with the current channel versions, notes and CurseForge link. |
| `scripts/check-game-version.sh` | Compares the TOC `## Interface:` numbers with the live client version. CI runs it on every PR and every 6 hours. |
| `site/` | The public site: `index.html` (the player guide and welcome), `download.html` (downloads and release notes), `guild-masters.html`, `troubleshooting.html`, `style.css`, and the logo, icon and triangle images. Never edited on `gh-pages` by hand. When you change `docs/COMMANDS.md` or `docs/TROUBLESHOOTING.md`, change the pages too; `tests/site-render.sh` fails when a command in `docs/COMMANDS.md` is on no page. They go live with the next release, or the release button with `site`. |
| `docs/` | This folder: commands, troubleshooting, architecture, development. |
| `agents/` | Rules for AI agents: branching, testing, gotchas, review. |
| `.claude/skills/` | Step-by-step procedures (start a feature, test, self-review, unslop the prose, release). Claude Code loads them from this hidden folder; they are plain Markdown anyone can follow. |

## Everyday commands

```
scripts/install-local.sh            # link CORELink/ into the Forever client (macOS default path), then /reload in game
tests/run.sh                        # syntax, luacheck, size limits, mock harness, released-version test, site render, secrets; CI runs this and mutation.sh
scripts/package.sh                  # tests + dist/CORELink-<version>.zip
scripts/release.sh rc --dry-run     # what the next release-candidate press would produce
tests/mutation.sh origin/main       # the branch's harness must fail against main's addon files
tests/review-evals/run.py           # how well the reviewer catches past bugs (uses the claude CLI, costs plan usage)
```

Needs a Lua interpreter and luacheck: macOS `brew install lua luacheck`; Windows `winget install DEVCOM.Lua`;
Linux `apt install lua5.4 lua-check`.

## Tests

`tests/run.sh` is the single gate, locally and in CI:

1. `luac -p` on every addon file.
2. `luacheck` with the WoW globals listed in `.luacheckrc`. Undefined globals, typos in API names, unused
   variables and lines over 120 characters fail it. The harness is checked too, without the line limit.
3. `tests/size.sh`: no file over 400 lines, no function over 40 lines.
4. `tests/harness.lua`: a mock of the WoW API in plain Lua that loads the real addon files in TOC order and
   drives them through login, Guild Info parsing, channel join, the text relay out and in, the courier path and
   fan-out, the community mirror, echo, filters, nicknames and commands. Every
   check prints `PASS` or `FAIL` with a sentence saying what it claims, and the script exits non-zero on any
   failure.
5. `tests/compat.sh`: the addon as released at the baseline tag (`BASELINE` in the script, the oldest release
   that must keep working) and the working copy, each in its own fake clients, exchange lines, greetings, the
   Guild Info line and saved variables. It needs the tag: without it the script says how to fetch it
   (`git fetch origin tag v0.2.2`), skips with a note on your machine and fails in CI.
6. `tests/site-render.sh`: the site renders with awkward release notes, and its pages name every command.
7. `tests/mutation.sh <base>` (not in `run.sh`; CI runs it on pull requests): when `CORELink/` changed, the
   harness is run against the base branch's addon files and must fail there, so at least one check depends on
   the change. Changes that compile to the same bytecode (comments, whitespace, local names) have nothing to
   prove; PRs titled `refactor` are exempt on the author's word. Only the self-review's walk of the diff can say
   whether every behaviour change has its own check.

When you change behaviour, add a `check(...)` to the harness that fails without the change. Mock only what the
addon calls, in the harness, never in the addon. If you use a WoW API that is not in `.luacheckrc`, add it to
`read_globals` in the same PR and guard the call with `if X then`.

The harness cannot know what the game server does. Anything that depends on it (delivery across realms, what
`/who` returns, what a community hands back) is "not verified in game" until a person tries it. See
[TROUBLESHOOTING.md](TROUBLESHOOTING.md) for the in-game test steps.

## How a change gets to players

Branch, pull request, CI, then a release branch and two buttons: release candidate from the release branch,
release from `main` once the branch is merged. Nobody edits a version number or a changelog; the release button
computes the version from the branch name or the existing tags and builds the notes from the commits since the
last tag.

```
feat/x ──┐
feat/y ──┴─merge──▶ release/0.2.0 ──[release: rc]──▶ v0.2.0-rc1 (pre-release, rc/CORELink.zip)
                        │                                │ testers run it for a day; fixes merge in, rc again
                        └──PR──▶ main ──[release: final]─┴──▶ v0.2.0 (latest, latest/CORELink.zip)
```

1. **Branch.** `git switch -c feat/<name> main` (`fix/`, `docs/`, `chore/` for other kinds). One change per
   branch, under about 200 lines of diff. Commit subjects use Conventional Commits (`feat(scope): ...`,
   `fix: ...`); the changelog is generated from them.

2. **Pull request into `main`.** The template asks for feature notes (player-facing behaviour, commands, Guild
   Info and wire-protocol impact) and how it was tested. CI runs two required checks: `tests` (`tests/run.sh`
   plus a check that the TOCs still carry `@project-version@` and that a build stamps a version) and
   `game-version` (`scripts/check-game-version.sh` against Blizzard's version server). The `protect-main`
   ruleset blocks merging until both are green and the branch is up to date with `main`. The gameplay-impact
   review in `agents/review-checklist.md` is posted as a comment.

3. **Review and merge.** No second reviewer is required. The author runs `.claude/skills/self-review/SKILL.md`: tests,
   the mutation check, an independent review of the diff, fixes, and the verdict posted as a PR comment. Then a
   person clicks the button; agents never merge. Merge commits only, so the branch's history lands
   on `main`; the branch is deleted automatically.

4. **Release branch and candidate.** Create `release/<version>` from `main`, push it, and open a PR into it from
   each feature branch that belongs to that release, merged into `main` or not. Release branches are protected
   like `main`: green checks on each PR, no required approval. Then GitHub -> Actions -> **release** ->
   **Run workflow**, pick the release branch, `rc`. The job re-runs the checks, takes the version from the branch
   name (`release/0.2.0` -> `v0.2.0-rcN`, N counting up), stamps it with the rc number into the TOCs inside the
   zip (`0.2.0-rcN`, which is what `/cl report` then says; the zip is `CORELink-0.2.0-rcN.zip`), creates the
   tag, publishes a GitHub pre-release with the changelog section for that tag, and pushes `rc/CORELink.zip`,
   `v/CORELink-<ver>-rcN.zip`, the notes, `CHANGELOG.md` and the re-rendered page to `gh-pages`. Testers run the RC
   for a day on two clients in two guilds, with one client left on the previous stable to prove the protocol
   still interoperates. Fixes are PRs into the release branch, and `rc` again gives `rcN+1`. `rc` is refused on
   `main`.

   Both `rc` and `final` also upload the zip to CurseForge, as a beta or a release file, when the repository has
   the `CURSEFORGE_API_KEY` secret and the `CURSEFORGE_PROJECT_ID` variable (Settings -> Secrets and variables ->
   Actions). Game versions come from the TOC interface numbers; `CURSEFORGE_GAME_VERSIONS` overrides them with
   the names CurseForge uses. Without the secret the step says it skipped and the release is unaffected.
   The **curseforge-check** button (Actions -> curseforge-check -> Run workflow) proves the key and the version
   names without releasing anything; `scripts/curseforge-upload.sh --dry-run` shows what a release would send.
   The **curseforge-upload** button takes a release tag (`v0.2.0`) and uploads that existing GitHub release,
   for a release that shipped before CurseForge was set up or whose upload step failed. One press per tag:
   CurseForge keeps every upload.

5. **Release.** Open a PR from the release branch into `main` and merge it, then the same button on `main` with
   `final`. It finds the newest unreleased rc tag merged into `main` and refuses unless the addon files on
   `main` are identical to that rc, so what ships is what was tested (`no_rc` exists for a small hotfix that
   touches neither the relay path nor the protocol). It rebuilds the zip from those files with the plain version
   (`CORELink-<ver>.zip`, `/cl report` says `<ver>`), tags `v<ver>`, publishes the GitHub release as latest,
   and updates `latest/CORELink.zip` and the page. Everyone in every linked guild should run the same version.

Permanent download URLs: `latest/CORELink.zip` (stable), `rc/CORELink.zip` (candidate), `v/CORELink-<ver>.zip`
and `v/CORELink-<ver>-rcN.zip` (every build; a candidate keeps its own, the ones up to 0.2.0 shared their
version's), `channels.json` (`{"stable","rc","updated"}` for bots). Only the release job writes to
`gh-pages`. GitHub Pages serves that branch publicly even though the source is private.
