# RaidRadar (WotLK 3.3.5a)

<p align="center">
  <img src="assets/icon-small.png" alt="RaidRadar Icon" />
</p>

Live `/global` LFM Raid & Dungeon Grid Finder with **1-Click Auto-Spec & GearScore Whisper** for **World of Warcraft: Wrath of the Lich King (3.3.5a / Warmane)** — built by **Council of Nerds**.

## Features
- **Live `/global` LFM Grid:** Automatically parses Warmane LFM messages into a clean table (`Raid` | `GS Req` | `Slots` | `Leader` | `Message` | `Age` | `Whisper`), filtering out WTS/WTB & guild recruitment spam.
- **Quick Filter Pills & Search:** One-click filters for `All`, `ICC`, `RS`, `ToC`, `VoA`, `Weekly`, `FoS/PoS`, `RDF/Old`, and `PvP`, plus live text search.
- **Class-Match Highlighting:** Rows asking for your class are highlighted in green so you never miss a spot.
- **1-Click Auto-Whisper:** Automatically reads your **Class**, **Active Talent Spec (`53/17/0`)**, and **GearScore** (from `GearScoreLite`, or equipped iLvl fallback) and whispers the raid leader in 1 click (marks the button `Sent` so you never double-whisper).
- **Zero-Clutter & Tiny RAM:** Works standalone or with ElvUI, uses < 250 KB RAM, and includes a movable `RaidRadar (N)` toggle pill.

## Slash Commands
```text
/rr          Toggle the RaidRadar grid window
/rr test     Load 6 sample Warmane LFM groups to preview the UI
/rr clear    Clear all captured LFM entries
/rr hidebtn  Show/hide the floating RaidRadar toggle button
```

## Installation
1. Download the repo ZIP and extract the `RaidRadar` folder into `World of Warcraft 3.3.5a/Interface/AddOns/`.
2. Restart WoW and type `/rr` (or `/rr test` to preview).
