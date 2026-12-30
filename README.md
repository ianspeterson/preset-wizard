# Preset Wizard

A grandMA3 Lua plugin. It reads your fixture types' channel functions and
channel sets (what the sMArt window shows) and builds starting-point presets
for gobos, beam and focus, stored Global (one value per fixture type).

## Status

Written for grandMA3 **2.5** and used on onPC (macOS) with the author's own
rig. Check the results on your fixtures before a show.

## Install

1. Copy `PresetWizard.lua` and `PresetWizard.xml` into
   `gma3_library/datapools/plugins`.
2. In the plugin pool, import `PresetWizard.xml`.

## Use

1. Run the plugin from the DataPool whose groups you want to build for.
2. Pick the groups. Type groups are on by default, overlapping groups off.
3. For each group, pick which presets to build.
4. A fixture in two chosen groups gets both groups' choices.

Each run writes a log to `gma3_library/PresetWizard_log.txt`.

## What it builds

### Gobo pool (3)

- **Top presets:** G1 / G2 / G1 + G2 Open; per wheel Stop, `>>`, `>>>`,
  `<<`, `<<<` (rotation only, every fixture type merged in); Animation Off /
  On / spins.
- **Then** one preset per gobo per fixture type (for example
  "Rivale Dot Line 11", or "Diablo G1-3" when the gobo has no real name).
  Each wheel starts a new row, and each preset gets the gobo's image as its
  appearance. Fixture types follow group number order, with no gaps.

New per-fixture gobos start at the next free slot of the gobo pool unless
you type a start number.

### Beam pool (5)

- Strobe: No Strobe, Slow, Mid, MAX, RND, Pulse Strobe, Shutter Closed.
- Prism Off, Prism1, Prism2, Prism 1 + 2, and prism rotation (Stop, `>>`,
  `>>>`, `<<`, `<<<`) for every chosen prism that rotates, plus extra prism
  inserts per fixture type.
- Iris Open / Mid / Narrow.
- Frost Min / Mid / Max, Frost<n> Max.

### Focus pool (6)

- Zoom: Narrow, Narrow-Mid, Medium, Mid-Wide, Wide.
- Focus Near / Far, from the Focus1 parameter.

## How values are chosen

1. Named channel sets first ("Heavy Frost", "close", "narrow", "CW min").
2. Then the single-point set at that end of the range.
3. Physical values only where the profile has no set (mid values, slowest
   rotation), and where MA accepts them (exact rotation speeds, zoom
   degrees).

## Merging and clean-up

- Top presets below number 1000 merge into presets with the same name, so
  template blocks from 1000 up are left alone. Missing ones go in the first
  free slot.
- **Remove fixture gobos** clears the per-fixture gobo presets and their
  image appearances, for a new rig.
- Gobo image appearances carry the note "PresetWizard gobo image" and start
  at appearance 3101. After a build or a removal, any of them that nothing
  uses any more is deleted. A preset only reuses the plugin's own
  appearances, never one of yours.

## Versions

| Version | Change |
|---|---|
| 1.3 | Appearance clean-up for gobo images |
| 1.2 | sMArt channel sets first, gobos stacked with no gaps, Remove fixture gobos, Focus Near / Far |
| 1.1 | Works from the current DataPool's groups, with per-group choices |
| 1.0 | First version; replaces GoboFamilies |
