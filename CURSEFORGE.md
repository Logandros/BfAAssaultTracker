# CurseForge project page (BfA Assault Tracker)

Text to paste into the CurseForge project page: https://www.curseforge.com/wow/addons/bfa-assault-tracker (project ID 1819305). Not shipped in the addon zip (listed in `.pkgmeta`).

**Version:** v2.1

## Summary

N'Zoth assault schedule for Uldum and the Vale of Eternal Blossoms, plus which Darkshore rares you can still loot.

## Description

**BfA Assault Tracker** shows a small, movable window with this week's N'Zoth assaults in Uldum and the Vale of Eternal Blossoms, when they change, and which Darkshore warfront rares your character can still loot.

### N'Zoth assaults

- The **major assault** (Black Empire) for the week and when it resets.
- The **minor assault** in the other zone, and when it swaps to the next one.
- The world boss in the minor zone.
- Next week's assaults, so you can plan ahead.

The game no longer reports this schedule, so the addon works it out from your region's weekly reset. If the names are ever wrong, `/bfaat phase <0-3>` corrects them.

### Darkshore rares

Darkshore warfront rares don't reset loot daily or weekly. You get one loot chance per rare each time control of Darkshore changes hands, which can take weeks. Easy to lose track of.

- A line in the tracker shows how many **Darkshore mount rares** this character can still loot.
- **Click it** for a window listing every rare your faction can fight, with its **mount, pet or toy**, whether you already own it, and whether this character has **looted** it this cycle.
- Hover a drop for its item tooltip. Tick **Hide collected** to turn the list into a to-do list.
- The tracker notices when Darkshore loot resets and shows the date, and the gap between resets once it has seen two.

### Settings and commands

Right-click the tracker for settings: text size, background transparency, and which sections to show. Ctrl-right-click hides it.

- `/bfaat` show or hide the tracker
- `/bfaat darkshore` open the Darkshore rares window
- `/bfaat settings` open settings
- `/bfaat reset` move the tracker back to the center
- `/bfaat help` all commands

### Credits

Based on [Vale Assault Tracker](https://www.curseforge.com/wow/addons/vale-assault-tracker-nzoth-assaults) by Meleager @ Saurfang OCE.

Source and issues: https://github.com/Logandros/BfAAssaultTracker

## Changes for v2.1

- **New: Darkshore rares.** The tracker shows how many Darkshore mount rares this character can still loot. Click the line for a window listing every rare, its mount, pet or toy, whether you own it, and whether you've looted it this cycle.
- The tracker notes when Darkshore loot resets and shows the date in the rares window.
- The tracker is narrower: the "Next" assault line and the help hint now wrap onto two lines.
- New setting: Show Darkshore Rares. New command: `/bfaat darkshore`.

## Updating the description at a release

1. Set the **Version** line above to the new version.
2. Replace "Changes for …" with the new version's entries from `CHANGELOG.md`.
3. Update the Description section for any feature that was added, changed or removed.
4. Give the maintainer the Description and Changes text to paste on CurseForge.
