# Instructions for AI coding agents

These rules apply to every agent working on BfA Assault Tracker (Cursor local or cloud agents, Claude Code, or any other tool).

## One source of truth

- `main` on GitHub is the only official version of BfA Assault Tracker.
- The maintainer's installed addon folder is itself a git clone of this repo. What is in that folder is what has been tested in game.
- The installed folder and `main` must always end up identical. Never leave work only in the installed folder, and never leave merged work on GitHub that the installed folder does not have.

## Before starting any work

1. Run `git fetch` and `git status`.
2. If the working tree has uncommitted changes you did not make, stop and ask the maintainer before touching them. They may be untested or unpushed work.
3. If the branch is behind `origin/main`, pull first.
4. Do not run a local agent and a cloud agent on the same feature at the same time.

## Finishing a change

1. Work on a short-lived branch off `main` (for example `cursor/<topic>` or `claude/<topic>`).
2. Wait until the maintainer has confirmed the change in game before pushing.
3. Push, open a pull request, wait for the checks to pass, merge it, and delete the branch.
4. After the merge, pull `main` in the installed folder so it matches GitHub again.
5. Add a line to the `Unreleased` section of `CHANGELOG.md` for user-visible changes.

## Privacy (public repository)

Never write personal information into code, comments, docs, commit messages, pull requests or branch names. That includes:

- real names (the public handle `Logandros` is fine),
- local file paths or computer usernames,
- quotes or summaries of chat conversations with the maintainer,
- account names or email addresses.

Comments explain the code only, not who asked for a change or where files live on someone's computer. Check the diff for these before every commit.

## Project notes

- Retail only. One Lua file: `BfAAssaultTracker.lua`.
- The in-game contribution APIs no longer report the N'Zoth assault schedule, so it is computed from each region's weekly reset and a fixed anchor week. The rotation rules are documented in the header comment of `BfAAssaultTracker.lua`; keep that comment in step with the code.
- Credit to the original Vale Assault Tracker (Meleager @ Saurfang OCE) stays in the `.toc` and the Lua header.
- Adding a new file to `BfAAssaultTracker.toc` requires a full game restart, not `/reload`. Tell the maintainer when that applies.

## Releases

- Releases are built by the BigWigs packager (`.github/workflows/release.yml`, configured by `.pkgmeta`). Pushing a tag that starts with `v` (for example `v2.0.1`) builds `BfAAssaultTracker-<tag>.zip` with a single top-level `BfAAssaultTracker` folder, attaches it to a GitHub Release, and uploads it to CurseForge (project ID in the `X-Curse-Project-ID` line of `BfAAssaultTracker.toc`, API key in the `CF_API_KEY` repository secret).
- Merging to `main` never publishes anything. Only a tag does. Do not create or push a release tag unless the maintainer asks for a release.
- Before tagging, on a branch merged through a pull request like any other change:
  - set `## Version:` in `BfAAssaultTracker.toc` and the version in the `PREFIX` and header comment of `BfAAssaultTracker.lua` (the packager does not change them);
  - rename the `Unreleased` heading in `CHANGELOG.md` to the new version and add a new empty `Unreleased` heading above it. `CHANGELOG.md` becomes the release notes.
- Tag only from `main`, after the release commit is merged and the installed folder matches `main`. Then check the Release run on the Actions tab and the zip on the Releases page.
- After tagging, update `CURSEFORGE.md` by the rules in its "Updating the description at a release" section, and give the maintainer the new text to paste on CurseForge.
- Files that should not ship to players (agent docs, scripts) go in the `ignore` list in `.pkgmeta`. Do not change `package-as: BfAAssaultTracker`; players extract the zip straight into `Interface\AddOns`.
