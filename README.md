![Cave 68000 banner](pocket/art/cave68000-banner.png)

# Cave 68000 for the Analogue Pocket

**DonPachi, DoDonPachi, ESP Ra.De., Guwange and more, now on the Analogue
Pocket!**

This core recreates the board these games all run on – The Cave 68000. It
plays twelve games in total.

## Supported ROMs

| ROM id | game | notes |
| --- | --- | --- |
| `donpachi` | DonPachi (1995) | The US release |
| `sailormn` | Pretty Soldier Sailor Moon (1995) | By Gazelle. Ver. 95/03/22B, the Japanese release (Bishoujo Senshi Sailor Moon) |
| `agallet` | Air Gallet (1996) | By Gazelle. The European release |
| `ddonpach` | DoDonPachi (1997) | The world release |
| `esprade` | ESP Ra.De. (1998) | The world release, the International Ver. |
| `dfeveron` | Dangun Feveron (1998) | The Japanese release |
| `uopoko` | Puzzle Uo Poko (1998) | The world release |
| `guwange` | Guwange (1999) | The 1999 Master Ver. |
| `gaia` | Gaia Crusaders (1999) | By Noise Factory |
| `theroes` | Thunder Heroes (2001) | By Primetek |
| `pwrinst2` | Power Instinct 2 (1994) | Fighting game by Atlus, the US release |
| `plegends` | Gogetsuji Legends (1995) | Fighting game by Atlus. The follow-up to Power Instinct 2, US release |

### Other versions

Regional releases and revisions of the games above. On the Analogue
Pocket they're added to the `_alternatives` folder, which is next to the
main games.

| ROM id | game | notes |
| --- | --- | --- |
| `donpachij` | DonPachi (1995) | The Japanese release |
| `donpachijs` | DonPachi (1995) | Japan, the "Satsuei" version |
| `donpachikr` | DonPachi (1995) | The Korean release |
| `donpachihk` | DonPachi (1995) | The Hong Kong release |
| `ddonpachj` | DoDonPachi (1997) | The Japanese release |
| `espradej` | ESP Ra.De. (1998) | Japan, the 4/21 Master Ver. |
| `espradejo` | ESP Ra.De. (1998) | Japan, the earlier 4/14 Master Ver. |
| `feversos` | Fever SOS (1998) | Dangun Feveron's world release |
| `uopokoj` | Puzzle Uo Poko (1998) | The Japanese release |
| `guwanges` | Guwange (2000) | The 2000 Special Ver. |
| `theroesa` | Thunder Heroes (2001) | The second set |
| `pwrinst2a` | Power Instinct 2 (1994) | The US release, the second set |
| `pwrinst2j`, `pwrinst2ja` | Power Instinct 2 (1994) | The Japanese release (Gouketsuji Ichizoku 2), two sets |
| `plegendsj` | Gogetsuji Legends (1995) | The Japanese release (Gouketsuji Gaiden – Saikyou Densetsu) |
| `sailormne`, `sailormnu`, `sailormnk`, `sailormnt`, `sailormnh` | Pretty Soldier Sailor Moon (1995) | Ver. 95/03/22B: the European, US, Korean, Taiwanese and Hong Kong releases |
| `sailormnnj`, `sailormnne`, `sailormnnu`, `sailormnnk`, `sailormnnt`, `sailormnnh` | Pretty Soldier Sailor Moon (1995) | Ver. 95/03/22, in the same six regions |
| `sailormnoj`, `sailormnoe`, `sailormnou`, `sailormnok`, `sailormnot`, `sailormnoh` | Pretty Soldier Sailor Moon (1995) | Ver. 95/03/21, in the same six regions |
| `agalletu`, `agalletj`, `agalletk`, `agallett`, `agalleth` | Air Gallet (1996) | The US, Japanese (Akuu Gallet), Korean, Taiwanese and Hong Kong releases |
| `agalleta`, `agalletau`, `agalletaj`, `agalletak`, `agalletat`, `agalletah` | Air Gallet (1996) | Older version, in the same six regions |

Air Gallet's and Sailor Moon's regions differ only in the factory
settings, each version is otherwise the same.

## Installation

No game data comes with this core – you will need to supply your own MAME ROM
sets (`ddonpach.zip`, `esprade.zip` etc). For a clone, like `ddonpachj`, you
also need its parent's zip, unless your set is merged.

### Make the game files

You can't just drag and drop your MAME files. The Analogue Pocket can't read
zips, and the core needs each game as one file with every chip in its correct
place. There's a script in the repository that puts this all together for you,
or you can use a tool like Pocket Updater.

1. Download this repository (**Code → Download ZIP**, then unzip it) or clone it. You'll need Python 3 to run the build script.
2. Put your MAME zips in a folder.
3. In a terminal, from the repository's folder, run the script with the ROM ids you want from the tables above, separated by commas (or `all` for every one your zips have):
   
   ```sh
   python3 tools/pocket/build_rom.py ddonpach,esprade ~/path/to/roms build/pocket
   ```
   
   So this will write `build/pocket/ddonpach.rom` and `build/pocket/esprade.rom`. The script finds the right chips in whatever zips you have, merged or split, and checks them against MAME's checksums.

[`tools/pocket/README.md`](tools/pocket/README.md) includes more info on this.

### Copy to the Pocket

1. Copy the `Cores`, `Platforms` and `Assets` folders from a release onto your Pocket's SD card.
2. Copy your `.rom` files into `Assets/cave68000/common/` – for example `Assets/cave68000/common/ddonpach.rom`.
3. On the Pocket: openFPGA → Arcade → Cave 68000, and pick your rom.

## Controls

| Input | Action |
| --- | --- |
| D-pad | move |
| A | shot (button 1) |
| B | bomb (button 2) |
| X | button 3, or rapid shot when the Rapid Shot setting is applied |
| Y | button 4 (Gaia Crusaders and Thunder Heroes) |
| R | rapid shot – the same as quickly tapping the A button |
| Select | insert coin |
| Start | start |

Note that in Power Instinct 2 and Gogetsuji Legends, Y and X are punches and
B and A kicks.

Opening the Analogue Pocket menu will pause the game.

This includes usual **Display Mode** and **Controls** entries. Under **Core
Settings** there are seven options:

- **Test Mode** – the arcade cabinet's operator menu, where you can set the difficulty, lives etc. Most of the games keep these settings on the SD card. Note that this is a button on the Cave 68000 and selecting this option is the equivalent of pressing this button.
- **Reset Game**
- **Screen Rotation** – Upright, Tate (left) or Tate (right). Tate shows the vertical games full size with the Pocket on its side.
- **Rapid Shot** – which button fires the rapid shot: R (default), X, both R and X, or Off. In the beat 'em ups and fighters – Gaia Crusaders, Thunder Heroes, Sailor Moon, Power Instinct 2 and Gogetsuji Legends – where the X is used, this always stays as button 3.
- **Volume** – Balanced (default) ensures each game plays at around the same volume. Original uses the arcade board's own level, which means some games are louder than others.
- **Underscan (Docked)** – adds a thin black border so that when outputting on a CRT with overscan (using Analogue DAC and Dock) the HUD is contained within the screen's edges. This applies to Gaia Crusaders, Thunder Heroes, Sailor Moon, Uo Poko, Power Instinct 2 and Gogetsuji Legends, as the vertical games don't need it. Off by default.
- **Diagnostic overlay** – probably best to ignore this

## Memories and Sleep

This core supports **Memories** (save states) and **Sleep**. Save a Memory
from the Pocket's menu or with a quick save, and load it to carry on from that
exact moment.

- A Memory belongs to the game it was saved in. Loading another game's Memory, even a different version of the same game, is refused.
- A Memory also brings back the game's saved settings and scores as they were when it was made, so anything you've changed in Test Mode since will be lost when you load it.
- Some games can't save in their first few seconds after starting. If you try, the Memory fails and the game carries on.

## Analogizer

The core supports RndMnkIII's [Analogizer](https://github.com/RndMnkIII/Analogizer),
which plugs into the Pocket's cartridge slot. It sends the arcade board's own
picture to a CRT or TV, and lets you play with SNAC controllers.

- **Video** – the board's original 15 kHz signal as RGBS, RGsB, YPbPr or Y/C (NTSC or PAL), or 31 kHz for a VGA monitor through the scandoubler, with 0–75 % scanlines (HQ2x shows as the plain scandoubler).
- **Controllers** – DB15, NES, SNES and PC Engine pads through a SNAC adapter, for either player. The buttons work as they do on the Pocket (on a DB15 stick, A–D are buttons 1–4 and F is rapid shot).
- **Setup** – the core reads the shared `analogizer.bin` in `Assets/analogizer/common/`, which Pupdate or AnalogizerConfigurator writes. That file sets the video mode, the controllers and whether the Pocket's own screen stays on. Without it the core works as normal.

Once an Analogizer is set up in `analogizer.bin`, the core drives the cartridge
slot, as every Analogizer core does, so play with the adapter in the slot
rather than a game cartridge. Without it set up, the slot's pins are left idle,
and a cartridge left in the slot is fine. This is standard Analogizer
functionality.

Please note: The core screen rotation settings can only be used to rotate the Analogue Pocket's own screen. The majority of the games this core plays are vertical games where the monitor/CRT is designed to be placed on its side, as in the arcade. **If using an Analogizer, you will need to rotate your screen 90° counter-clockwise to play these games properly.**

## A note on Slowdown

When the screen fills with bullets, the game slows down. This is a 'feature'
not a bug.  It's not an issue with the core, but rather exactly how the 68000
board works, and the games are balanced around it. In DoDonPachi especially,
there are walls of bullets that are only dodgeable because the game slows
down for them. Run them at full speed and it would be a different, even
harder game.

The core slows down on the same frames as the original board, and no more.
This has been measured frame for frame in simulation.

## Technical details

- The core recreates Cave's first-generation 68000 board in hardware logic, built on [nullobject's Cave MiSTer core](https://github.com/MiSTer-devel/Arcade-Cave_MiSTer) with a Pocket shell. DonPachi's sound chips have their own bitstream, and so do Air Gallet and Sailor Moon's Z80 sound board and the board of Power Instinct 2 and Gogetsuji Legends.
- It's been checked against MAME in simulation – the main processor's moves identical from power-on, MAME's pictures redrawn pixel for pixel, and the sound equal to MAME's on every sample.
- To build it yourself: `tools/bootstrap.sh`, then `sh pocket/build.sh`, `sh pocket/build.sh --oki` for DonPachi's bitstream, `sh pocket/build.sh --z80` for Air Gallet and Sailor Moon's and `sh pocket/build.sh --pwr` for Power Instinct 2 and Gogetsuji Legends' (Quartus Prime Lite 21.1 in Docker, about fifteen minutes each). The finished SD card layout can be found in `pocket/dist/`.

## Credits and licence

- **Josh Bassett (nullobject)** – the Cave MiSTer core this is built on, which grew from **Rick Wertenbroek**'s reverse engineering of DoDonPachi.
- **Jorge Cwik (ijor)** – fx68k, the 68000 processor.
- **Guy Hutchison** – TV80, the Z80 of the sound boards in Air Gallet, Sailor Moon, Power Instinct 2 and Gogetsuji Legends, after **Daniel Wallner**'s T80.
- **Aaron Giles** – ymfm, MAME's YM2151 and YM2203, whose tables the core's own two use.
- **RndMnkIII** – the Analogizer and its adapter module, with **Mike Simone**'s Y/C encoder and **Till Harbaum**'s scandoubler from MiST.
- **alphanu1** – the SDRAM controller.
- **agg23** – the Pocket utilities used for loading and audio.
- **Analogue** – the openFPGA core framework.
- **The MAME team** – whose work on the Cave boards and their sound chips was referenced.
- Pocket port by **Frazilpop**.

GPL-3.0-only. [`THIRD-PARTY.md`](THIRD-PARTY.md) lists every dependency and its
licence.

DonPachi, DoDonPachi, ESP Ra.De., Guwange, Dangun Feveron and Uo Poko are ©
Cave, Gaia Crusaders is © Noise Factory, Thunder Heroes is © Primetek
Investments, Air Gallet is © Banpresto, Pretty Soldier Sailor Moon is © Naoko
Takeuchi, Kodansha, Toei Animation and Banpresto, and Power Instinct 2 and
Gogetsuji Legends are © Atlus. This project contains no game data.
