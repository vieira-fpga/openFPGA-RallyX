<div align="center">
    <p>
        <a href="https://github.com/vieira-openfpga" target="_blank">
            <picture>
                <source media="(prefers-color-scheme: dark)" srcset="https://github.com/vieira-openfpga/.github/raw/HEAD/.github/assets/svg/logo-dark.svg" />
                <source media="(prefers-color-scheme: light)" srcset="https://github.com/vieira-openfpga/.github/raw/HEAD/.github/assets/svg/logo-light.svg" />
                <img height="100" src="https://github.com/vieira-openfpga/.github/raw/HEAD/.github/assets/svg/logo-light.svg" alt="Vieira FPGA" />
            </picture>
        </a>
    </p>
</div>

___

# openFPGA-RallyX
Rally-X and New Rally-X core for the Analogue Pocket.

___

## Introduction
<sup><i>The core is licensed under the GNU GPL v3, see LICENSE for more information.</i></sup>

Rally-X is Namco's 1980 maze-chase arcade game. You drive a car through a scrolling maze and collect every flag while enemy cars chase you. A smoke screen holds them off for a moment, and a radar shows where the flags and the chasers are. New Rally-X followed in 1981.

<table>
    <tr>
        <th>Rally-X</th>
        <th>New Rally-X</th>
    </tr>
    <tr>
        <td><img width="400" src=".github/assets/screenshots/rallyx-chase.png" alt="Rally-X: three red cars chase the player's blue car" /></td>
        <td><img width="400" src=".github/assets/screenshots/nrallyx-smoke.png" alt="New Rally-X: the player's car lays a smoke screen" /></td>
    </tr>
    <tr>
        <td><img width="400" src=".github/assets/screenshots/rallyx-smoke.png" alt="Rally-X: the player's car lays a smoke screen" /></td>
        <td><img width="400" src=".github/assets/screenshots/nrallyx-cast.png" alt="New Rally-X: the attract-mode cast screen" /></td>
    </tr>
</table>

## Installation

The core ships without game data. Each game needs its own ROM image, `rallyx.rom` or `nrallyx.rom`, in `Assets/rallyx/common/` on your SD card.

### Via Update Tool ([Pupdate](https://github.com/mattpannella/pupdate/releases), [Pocket Sync](https://github.com/neil-morrison44/pocket-sync/releases), etc.)

The core is listed in the [openFPGA library](https://openfpga-library.github.io/analogue-pocket/), so update tools can install it and keep it current. Pupdate also downloads both ROM images unless you've turned its asset downloads off, and writes `analogizer.bin` if you use an Analogizer. If your tool doesn't fetch the ROMs, follow steps 2 and 3 under Manual.

### Manual
1. Download the [latest release](https://github.com/vieira-openfpga/openFPGA-RallyX/releases/latest), unzip it, and merge `Assets`, `Cores` and `Platforms` into the root of your SD card.
2. Build a ROM image from your own MAME set (`rallyx.zip` or `nrallyx.zip`) with Python 3 and a clone of this repository:
   ```
   python tools/build_rom.py --zip path/to/rallyx.zip
   ```
   The script checks each file against its CRC32 and writes `build/rallyx.rom` or `build/nrallyx.rom`.
3. Copy the image to `Assets/rallyx/common/` without renaming it. The core finds each game by its filename.

Each time the core starts, pick `rallyx` or `nrallyx`.

## Analogizer
[Analogizer](https://github.com/RndMnkIII/Analogizer) is a cartridge-slot adapter that adds analog video output and SNAC controller support, and this core works with it. [ANALOGIZER.md](ANALOGIZER.md) covers the video modes, which pads work and where the A/B switch has to sit for each one, where the config lives, and which problems to report here rather than upstream.

> [!WARNING]
> The adapter draws its power from the cartridge slot, so this core switches that slot on for everybody, adapter or not. Don't leave a cartridge in the slot while this core is running.

## Legal
Rally-X © 1980 NAMCO LTD. All rights reserved. Rally-X is a trademark of BANDAI NAMCO ENTERTAINMENT INC. All other trademarks, logos, and copyrights are property of their respective owners.
<br /> <br />
The authors, contributors, and maintainers of this core are in no way associated with or endorsed by Bandai Namco Entertainment Inc.

## Credits
- MiSTer-X (Rally-X arcade hardware) - [MiSTer core](https://github.com/MiSTer-devel/Arcade-RallyX_MiSTer)
- Daniel Wallner (T80 Z80 CPU core), with fixes by MikeJ, TobiFlex, Sorgelig and the ZX Spectrum core's contributors - [MiSTer ZX Spectrum core](https://github.com/MiSTer-devel/ZX-Spectrum_MISTer)
- Frank D. Cringle and J.G. Harston (zexdoc and zexall Z80 exercisers, and the CPU test ROM built from zexall)
- Patrik Rak (z80test Z80 tests) - [GitHub](https://github.com/raxoft/z80test)
- The Fuse emulator project (Z80 core tests) - [Fuse](https://fuse-emulator.sourceforge.net/)
- David Banks and TonyB (Z80 undocumented flag measurements) - [Z80Decoder wiki](https://github.com/hoglet67/Z80Decoder/wiki/Undocumented-Flags)
- Adam Gastineau `agg23` (APF data loader) - [analogue-pocket-utils](https://github.com/agg23/analogue-pocket-utils)
- opengateware (Pocket I2S audio output) - [pocket_i2s](https://github.com/opengateware/arcade-digdug/tree/master/modules/pocket-i2s)
- RndMnkIII (Analogizer) - [GitHub](https://github.com/RndMnkIII/Analogizer)
