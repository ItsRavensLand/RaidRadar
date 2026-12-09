# RaidRadar (WotLK 3.3.5a)

<p align="center">
  <img src="assets/icon-small.png" alt="RaidRadar Icon" />
</p>

Minimal, ultra-light **Live `/global` LFM Raid Grid Finder**, **1-Click Auto-Spec & GearScore Whisper**, and **Raid Leader LFM Builder** for **World of Warcraft: Wrath of the Lich King (3.3.5a / Warmane)** — built by **Council of Nerds**.

## Screenshots

### Find Raid (Live `/global` LFM Grid)
<p align="center">
  <img src="assets/find-raid.png" alt="RaidRadar Find Raid Grid" />
</p>

### Click Any Row for Full Details & Quick Actions
<p align="center">
  <img src="assets/detail-popup.png" alt="RaidRadar Detail Popup" />
</p>

### Lead / Post LFM Builder
<p align="center">
  <img src="assets/lead-lfm.png" alt="RaidRadar Lead / Post LFM Builder" />
</p>

## Features
- **Live `/global` LFM Grid:** Parses Warmane LFM messages into a clean matte-dark table (`Raid` | `GS Req` | `Slots` | `Leader` | `Roles / Info` | `Age` | `Whisper`) with vertical/horizontal gridlines and mouse-wheel + scrollbar scrolling.
- **Spam & Duplicate Filtering:** Automatically blocks WTS/WTB trade spam and multi-language guild recruitment spam (`recluta`, `guild`, `rosters`, `dkp`, etc.), and deduplicates repeated officer macros.
- **Quick Filters & Class Highlighting:** One-click filters (`All`, `ICC`, `RS`, `ToC`, `VoA`, `Weekly`, `FoS/PoS`, `RDF/Old`, `PvP`), live search box, and subtle green row highlight when a group asks for your class.
- **1-Click Auto-Whisper:** Automatically reads your **Class**, **Active Talent Spec (`0/53/18`)**, and **GearScore** (from `GearScoreLite`, or equipped iLvl fallback) and whispers the raid leader in 1 click.
- **Clickable Row Detail Popup:** Click any row to read the full original message, send a 1-click whisper, open custom `/w`, run `/who`, or remove the entry.
- **Lead / Post LFM Tab:** Built-in raid leader composer — pick Raid/Dungeon, GS Req, live Auto Group Size (`X/25`), Tank/Healer/MDPS/RDPS/DPS slot counters, reserved notes, target channel (`Global`, `Trade`, `Yell`, `Say`, `Guild`), **1-Click Post to Chat**, and **Copy Text** (`Ctrl+C`).
- **Tiny RAM Footprint:** Works standalone or with ElvUI (< 250 KB RAM).

## Slash Commands
```text
/rr          Toggle the RaidRadar window
/rr test     Load 6 sample Warmane LFM groups to preview the UI
/rr clear    Clear all captured LFM entries
/rr hidebtn  Show/hide the floating RaidRadar toggle button
```

## Installation
1. Download the repository ZIP: [Download ZIP](https://github.com/ItsRavensLand/RaidRadar/archive/refs/heads/main.zip)
2. Extract the `RaidRadar` folder into `World of Warcraft 3.3.5a/Interface/AddOns/`.
3. Restart WoW and type `/rr` (or click the floating `RaidRadar` button).
