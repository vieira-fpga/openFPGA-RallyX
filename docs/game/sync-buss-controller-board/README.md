# Z80 sync bus controller (285) replacement board

Notes on Midway's schematic of the TTL board that replaces the `NVC285`
custom, drawing `M051-00932-B030`, part `A082-91383-B000`, titled
`Z80 SYNC BUS CONTROLER (285)` (sic). Drawn by M.M., dated Nov-21-80.

This is a Pac-Man document. It is printed as page 36 of Midway's Pac-Man
schematic package, filed by the International Arcade Museum as
`pac-man_p2.pdf`, page 8 of 35, with its component layout on the next page.
Rally-X's parts list names the same part number, `A082-91383-B000`, as the
plug-in replacement for its own `NVC285`
([boards.md](../midway-parts-operating-manual/boards.md#device-inventory)), so
the one board fits both games. How Rally-X wires the chip is in
[boards.md](../midway-parts-operating-manual/boards.md#the-sync-bus-controller).

The drawing is the only circuit-level description of the 285 found. The custom
itself has never been documented, and these notes assume it does what its
drop-in replacement does.

## Pinout

The 28-pin header matches the custom's socket.

| Pin | Signal | Dir | Pin | Signal  | Dir |
| --- | ------ | --- | --- | ------- | --- |
| 1   | `6M*`  | in  | 15  | `/IORQ` | in  |
| 2   | `1H`   | in  | 16  | `/RD`   | in  |
| 3   | `2H`   | in  | 17  | `/WREQ` | out |
| 4   | `BD4`  | i/o | 18  | `D1`    | i/o |
| 5   | `BD3`  | i/o | 19  | `D0`    | i/o |
| 6   | `BD5`  | i/o | 20  | `D7`    | i/o |
| 7   | `BD6`  | i/o | 21  | `D2`    | i/o |
| 8   | `BD2`  | i/o | 22  | `D6`    | i/o |
| 9   | `BD7`  | i/o | 23  | `D5`    | i/o |
| 10  | `BD0`  | i/o | 24  | `D4`    | i/o |
| 11  | `BD1`  | i/o | 25  | `D3`    | i/o |
| 12  | `CK`   | out | 26  | `/M1`   | in  |
| 13  | `R/W`  | out | 27  | `/CS`   | in  |
| 14  | `GND`  |     | 28  | `VCC`   |     |

`D0-D7` is the Z80's data bus, `BD0-BD7` the buffered bus shared with the
video. The obscure.nesdev.org wiki's Pac-Man custom pinout agrees pin for pin,
but draws pin 17 as an input. On this drawing and on the Rally-X Board II
schematic it is an output to the Z80's `/WAIT`.

## The circuit

Eight parts: `U0` 74LS139, `U1` and `U3` 74LS02, `U2` and `U4` 74LS74, `U5`
74LS244, `U6` and `U7` 74LS374.

**The wait request.** One half of `U0` decodes `/CS`, `2H` and `/RD`. Its
output for "`/CS` low, `2H` high, `/RD` low" is `/WREQ`, pin 17, with no
register in the way: a CPU read of the 285's address range, while `2H` is
high.

**Reads.** `U6` latches `BD0-BD7` on the rising edge of `2H` and drives the
latched byte onto `D0-D7` while `/WREQ` is low. Nothing else in the 285 drives
the CPU's data bus for a read, so the Z80 must sample the data while `2H` is
high, from the latch.

**Writes.** `U5` drives the CPU's byte onto the buffered bus when `R/W` is low.
The other two outputs of `U0`'s decoder, read and write with `2H` low, go to the
two halves of `U2`, clocked by `6M*` while `1H` is low. Their outputs make `R/W`
and, gated with `/RP` and `/WP` from `U4`, the `CK` strobe. Writes never touch
`/WREQ`.

**The interrupt vector.** The other half of `U0` decodes `/IORQ` and `/M1`.
An I/O write (`/IORQ` low, `/M1` high) clocks the CPU's byte into `U7`. An
interrupt acknowledge (`/IORQ` and `/M1` low) enables `U7` onto the data bus.
That is the register the game sets with `OUT ($00),A`.

`U0`'s drawing labels its outputs `2`, `1`, `3` next to pins 10, 11, 12, which
does not match a 74LS139's `Y2`, `Y1`, `Y0` order. These notes read it by the
standard pinout, where pin 11 is `Y1`, the `2H`-high read, and that is the pin
wired to `/WREQ`. The other reading would make the 285 wait on reads during the
CPU's own half of the bus, which leaves the latch-and-drive path above unable
to work.

## What it does to the CPU's timing

`1H` is 3.072 MHz, the CPU clock rate, and `2H` half that, so each level of
`2H` lasts one T-state. The bus alternates: the CPU's T-state while `2H` is low,
the video's while it is high.

A Z80 samples `/WAIT` at T2 of a memory cycle. If a read's T2 falls in a video
T-state, `/WREQ` is low and the Z80 adds one wait T-state. By the next sample
`2H` is low and `/WREQ` has let go, so it never waits twice. Either way T3, where
the Z80 samples the data, falls in a video T-state, while `U6` holds what was on
the bus during the CPU's T-state before it. Reads therefore take 3 or 4
T-states, depending on where they fall against `2H`. Writes, I/O, refresh and
anything outside `/CS` take their datasheet time.

MikeJ's Pac-Man model, the CPU glue in MiSTer's `Arcade-Pacman_MiSTer`
(`rtl/pacman.vhd`), asserts T80's `WAIT_n` on the same terms:
`sync_bus_cs_l = '0' and hcnt(1) = '1' and cpu_rd_l = '0'`, with the CPU
clocked once every two pixels.

## In this core

`src/fpga/rtl/fpga_nrx.v` models the wait and nothing else. The core's video
RAM is dual-port block RAM, so the CPU never contends with the video for it,
and the latch, the buffers and the strobes have no work to do. `h2` toggles
every CPU clock, standing in for `2H` one T-state per level, and `WAIT_n` is
low for a memory read at `$8000-$FFFF` outside refresh while `h2` is high.

The freeze switch (Rally-X's DIP 8) shares the line. The core's `pause` input
drives `WAIT_n` the same way.

`roms/syncbus/syncbus.s` shows the effect on the Pocket. `sim/vhdl/` has two
benches: `tb_t80_syncbus` checks T80 takes one wait per request, and
`tb_t80_syncbus_rom` runs the test ROM with and without the 285.

## Unconfirmed

- **The Z80 clock's phase against `2H`.** Rally-X's Board II takes the Z80's
  clock from an off-sheet reference that was not traced. The analysis above
  assumes each `2H` level spans exactly one CPU T-state, which the 285's latch
  needs in order to work. Which T-state parity is the video's, measured from
  the frame interrupt, is not known. `tb_t80_syncbus_rom` shows the test ROM's
  counts do not depend on it, but the game's own instruction-by-instruction
  timing does.
- **The custom against its replacement.** Midway says either fits. Nothing found
  describes the custom's insides.
- **`U0`'s output labels**, discussed above.

## Sources

- Midway, `M051-00932-B030`, Pac-Man schematic package page 36:
  https://www.arcade-museum.com/manuals-videogames/P/pac-man_p2.pdf
- Midway, Rally-X Parts and Operating Manual, January 1981, pages 39 (Board I)
  and 41 (Board II): https://www.arcade-museum.com/manuals-videogames/R/RallyX.pdf
- Namco Pac-Man custom IC pinouts, Obscure Wiki:
  https://obscure.nesdev.org/wiki/Namco_Pac-Man/Custom_IC_Pinouts
- Aussie Arcade wiki, Pac-Man 2-in-1 repair log, on the `2H` bus split:
  https://wiki.aussiearcade.com/index.php/PCB_Repair_Logs_Pacman_2_1
- MAME, `src/mame/namco/rallyx.cpp`, the freeze switch note.
- MiSTer-devel/Arcade-Pacman_MiSTer, `rtl/pacman.vhd`.
