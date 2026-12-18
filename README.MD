<p align="center">
  <img src="Useful Information/MarvinsMaze.png" width="260">
  <img src="Useful Information/VanguardII.png" width="260">
  <img src="Useful Information/MadCrasher.png" width="260">
  <img src="Useful Information/JumpingCross.png" width="260">
  <img src="Useful Information/Gladiator1984.png" width="260">
  <img src="Useful Information/HAL21.png" width="260">
  <img src="Useful Information/TNKIII.png" width="260">
  <img src="Useful Information/ASO.png" width="260">
  <img src="Useful Information/Athena.png" width="260">
  <img src="Useful Information/LeeTrevinosFightingGolf.png" width="260">
  <img src="Useful Information/CountryClub.png" width="260">
  <img src="Useful Information/IkariWarriors.png" width="260">
  <img src="Useful Information/VictoryRoad.png" width="260">
  <img src="Useful Information/BermudaTriangle.png" width="260">
  <img src="Useful Information/WorldWars.png" width="260">
  <img src="Useful Information/PsychoSoldier.png" width="260">
  <img src="Useful Information/GuerrillaWar.png" width="260">
  <img src="Useful Information/ChopperI.png" width="260">
  <img src="Useful Information/TouchDownFever.png" width="260">
  <img src="Useful Information/FightingSoccer.png" width="260">
</p>

<h1 align="center">SNKZ80 FPGA Core</h1>

<p align="center">
  Arcade hardware implementation for MiSTer FPGA
</p>

---

## Overview

FPGA implementation of **Ikari Warriors (1986)** and the other SNK Z80 games of 1983-1988, on five arcade boards: the
Marvin's Maze board (Marvin's Maze, Vanguard II, Mad Crasher), the T.N.K III board family (Jumping Cross, Gladiator
1984, HAL21, T.N.K III, ASO, Athena, Fighting Golf, Country Club), the Ikari Warriors board (Ikari Warriors, Victory
Road), the Guerrilla War board family (Bermuda Triangle, World Wars, Psycho Soldier, Guerrilla War, Chopper I) and the
TouchDown Fever board (TouchDown Fever, Fighting Soccer). One core runs them all; the `.mra` you launch selects the
game and its board.

This core targets MiSTer FPGA and aims for accurate gameplay behavior, video timing, and sound reproduction.

---

## Core Information

| Field        | Value |
|--------------|--------|
| Core Name    | SNKZ80 |
| Developer    | SNK |
| Players      | 1–2 alternating or simultaneous; 1–4 simultaneous (TouchDown Fever, Fighting Soccer) |

## Games

20 games, plus 32 other versions in `_alternatives`:

| Game | Year | Genre | MAME set | Other versions (`_alternatives`) |
|------|------|-------|----------|----------------------------------|
| Marvin's Maze | 1983 | Maze | `marvins` | – |
| Vanguard II | 1984 | Shooter | `vangrd2` | – |
| Mad Crasher | 1984 | Driving | `madcrash` | Mad Crusher (Japan) |
| Jumping Cross | 1984 | Driving | `jcross` | Jumping Cross (Set 2) |
| Gladiator 1984 | 1984 | Fighter | `sgladiat` | – |
| HAL21 | 1985 | Shooter | `hal21` | HAL21 (Japan) |
| T.N.K III | 1985 | Shooter | `tnk3` | T.A.N.K (Japan) |
| ASO - Armored Scrum Object | 1985 | Shooter | `aso` | Alpha Mission, Arian Mission |
| Athena | 1986 | Platform | `athena` | Athena (Bootleg), Super Athena (Bootleg) |
| Lee Trevino's Fighting Golf | 1988 | Sports | `fitegolf` | Lee Trevino's Fighting Golf (US, Ver 2, Set 1), Lee Trevino's Fighting Golf (US, Ver 2, Set 2) |
| Country Club | 1988 | Sports | `countryc` | – |
| Ikari Warriors | 1986 | Shooter | `ikari` | Ikari (Japan No Continues), Ikari Warriors (US No Continues), Ikari Warriors (US, Set 1), Ikari Warriors (US, Set 2) |
| Victory Road | 1986 | Shooter | `victroad` | Dogou Souken (Japan), Dogou Souken (Joystick Hack Bootleg) |
| Bermuda Triangle | 1987 | Shooter | `bermudat` | Bermuda Triangle (Japan) |
| World Wars | 1987 | Shooter | `worldwar` | Bermuda Triangle (World Wars) (US) |
| Psycho Soldier | 1987 | Platform | `psychos` | Psycho Soldier (Japan) |
| Guerrilla War | 1987 | Shooter | `gwar` | Guerrilla War (Joystick Hack Bootleg), Guerrilla War (Version 1, Set 1), Guerrilla War (Version 1, Set 2), Guevara (Japan) |
| Chopper I | 1988 | Shooter | `chopper` | Chopper I (US Ver 1), Chopper I (US), Koukuu Kihei Monogatari - The Legend Of Air Cavalry (Japan) |
| TouchDown Fever | 1987 | Sports | `tdfever` | TouchDown Fever (Japan), TouchDown Fever 2, TouchDown Fever 2 (Bootleg) |
| Fighting Soccer | 1988 | Sports | `fsoccer` | Fighting Soccer (Japan), Fighting Soccer (Joystick Hack Bootleg), Fighting Soccer (Joystick Hack Bootleg, Alt) |

---

## Controls

Default MiSTer gamepad mapping:

| Games | D-Pad / Joystick | A | B | X | Y | Select | Start | Right Shoulder | Left Shoulder |
|-------|------------------|---|---|---|---|--------|-------|----------------|---------------|
| T.N.K III, Victory Road, Bermuda Triangle, World Wars, Guerrilla War | Move (8-way) | Fire | Button 2 | 2 Player Start | Pause | Insert Coin | 1 Player Start | Rotate Right | Rotate Left |
| Ikari Warriors | Move (8-way) | Fire | Grenade | 2 Player Start | Pause | Insert Coin | 1 Player Start | Rotate Right | Rotate Left |
| ASO - Armored Scrum Object | Move (8-way) | Fire | Button 2 | Button 3 | – | Insert Coin | 1 Player Start | 2 Player Start | Pause |
| Vanguard II, Mad Crasher, Jumping Cross, Gladiator 1984, HAL21, Athena, Fighting Golf, Psycho Soldier, Chopper I | Move (8-way) | Fire | Button 2 | – | – | Insert Coin | 1 Player Start | 2 Player Start | Pause |
| Country Club | Trackball (mouse, stick or D-pad) | Fire | Button 2 | – | – | Insert Coin | 1 Player Start | 2 Player Start | Pause |
| Marvin's Maze | Move (8-way) | Fire | – | – | – | Insert Coin | 1 Player Start | 2 Player Start | Pause |
| TouchDown Fever, Fighting Soccer (every pad, players 1–4) | Move (8-way) | Run | Pass | Pause | 1P+2P vs 3P (pad 3) | Insert Coin | Start (mode by pad, below) | Turn Right | Turn Left |

**Rotary joysticks** (T.N.K III, Ikari Warriors, Victory Road, Bermuda Triangle, World Wars, Guerrilla War) and the
**free-spinning knobs** of TouchDown Fever and Fighting Soccer turn with the shoulder buttons; a spinner also works.
OSD Dial Speed / Dial Direction set the turning rate and direction.

**TouchDown Fever / Fighting Soccer start buttons**: each Start begins the mode its pads play, so the players in the
game are the pads that start it. Modes C–E need the Cabinet DIP switch set to the 4-player cocktail cabinet.

| Pad button | Mode | Credits |
|------------|------|---------|
| Pad 1 Start | A: Player 1 vs Computer | 1 |
| Pad 2 Start | B: Players 1 + 2 vs Computer | 2 |
| Pad 3 Start | C: Player 1 vs Player 3 | 2 |
| Pad 3 Y | D: Players 1 + 2 vs Player 3 | 3 |
| Pad 4 Start | E: Players 1 + 2 vs Players 3 + 4 | 4 |

---

## Features

- Arcade-accurate CPU timing
- Sprite priority and layer handling, including the shadow sprites of TouchDown Fever and Fighting Soccer
- Five arcade boards in one core (Marvin's Maze, T.N.K III family, Ikari Warriors, Guerrilla War family, TouchDown
  Fever)
- Synthesized sound: AY-3-8910, SNK wave generator, YM3526, YM3812 and Y8950 (with its ADPCM samples)
- Rotary joystick and knob support (shoulder buttons, spinner), trackballs for Country Club
- Up to four players on TouchDown Fever and Fighting Soccer
- High score saving support on every game with a MAME hiscore entry (Arian Mission excepted: its entry is malformed)
- Flip Screen option: the whole picture turned 180° in the core (HDMI and analog)
- MiSTer-compatible .mra provided
- Verified ROM definitions with checksums

---

## ROM Requirements

ROM files are **not included**.

To use this arcade core, you must provide legally obtained ROM files.

To simplify setup:

- `.mra` files are provided in the **Releases** section.
- The `.mra` specifies all required ROM files along with checksums.
- The ROM `.zip` filename corresponds to the naming convention used by the MAME project.

For setup instructions and environment configuration, refer to:

MiSTer Arcade ROM guide:  
https://github.com/MiSTer-devel/Main_MiSTer/wiki/Arcade-Roms

---

## Installation

1. Copy the core `.rbf` file to your MiSTer `/_Arcade/cores` folder.
2. Copy the `.mra` files to your MiSTer `/_Arcade` folder, including the `_alternatives` folder (other versions of
   the games).
3. Place the appropriate ROM `.zip` files in your `/games/mame` directory.
4. Launch the core from the MiSTer Arcade menu.

---

## Legal Notice

This project contains **no copyrighted game data**.

Users are responsible for obtaining and using ROM files in accordance with applicable laws.

Do not request ROM files in issues or discussions.

---

## Credits

FPGA core development: RodimusFVC  
Original arcade games © SNK
