# openFPGA-RallyX

openFPGA-RallyX is an Analogue Pocket core for Namco's Rally-X (1980) and New Rally-X (1981). One FPGA design runs both games. The arcade hardware comes from MiSTer-X's MiSTer core, the Z80 is T80, and the Pocket side (APF glue, ROM loading, audio, high score saves, Analogizer support) is maintained here.

You can think of it as a port of the original Namco board to the Pocket: the goal is the board's behaviour and timing, delivered through the Pocket's openFPGA framework.

## What makes this core worth keeping right?

Players install this core through Pupdate or the release zip and expect it to play like the arcade board. It's important we keep the things that make it trustworthy as we continue to change it. Here's a brief list of the things we can never compromise on.

### 1. Open at the core

This core is truly open. The source is GPL v3 (see [LICENSE](LICENSE)), and it builds on other people's open work: MiSTer-X's arcade RTL, T80, Analogue's APF framework, and RndMnkIII's Analogizer, all credited in [README.md](README.md#credits). The games themselves are Bandai Namco's trademarks and copyrights (see [README.md](README.md#legal)), so the core ships no game data. We work in the open, and should strive to stay that way.

### 2. Accuracy without compromise

Lots of cores get close to the original and stop. We measure this one against the numbers the Namco board ran at, and we're proud that `sim/` asserts them: raster size, line and frame rate, CPU clock, the NVC285's wait states, sound sampling, and Z80 results against FUSE, zexall and z80test. Regressions usually come from a new clock or a missing clock enable, a skipped CDC synchroniser, or a timing change no bench covers. Make sure all changes are considerate of their timing and accuracy impact.

### 3. Analogizer ready

The core supports RndMnkIII's Analogizer adapter (analog video and SNAC controllers), switched on from the Core Settings menu and configured from `analogizer.bin`. See [ANALOGIZER.md](ANALOGIZER.md). Whether a player runs the Pocket screen alone, the Dock, or an Analogizer into a CRT, we need to make sure new features are properly supported. With the adapter switched off, every Analogizer path must stay inert.

### 4. Two games, several outputs

This core has 2 games: **Rally-X** and **New Rally-X**.

**The games** share one RTL design and one Difficulty menu, but read it differently (see `interact.json`). The player picks `rallyx` or `nrallyx` at boot and can switch from the core menu. Both games need to be supported by all new features where reasonable.

**Outputs** are the Pocket screen, the Dock (`core.json` sets `dock.supported`), and the Analogizer's analog video. The Pocket screen is what most players use first.

**Install paths** are Pupdate, which installs the core and can fetch the game ROMs, and the release zip copied by hand. Both install the layout `tools/package.py` builds.

## A note on approach

Prefer ambitious ideas, simple systems, and hardware descriptions that feel obvious. Do not preserve complexity just because it already exists. Do not introduce machinery because it looks architecturally impressive. Understand the real constraint, then fight for the smallest model that makes the correct behavior unsurprising.

Channel both "measure twice, cut once" and "yagni". Fight scope creep. Try to honor the dev's intent in both a minimal and realistic fashion.

The rest of this document is meant to help you navigate the codebase and make changes effectively. Think of these instructions less as "hard rules", more as "good defaults". The developer's preferences should be able to override anything here.

Of note: Most contributions come from coding agents running on the developer's own machine, next to their Pocket, SD card, and other sessions. This means you should be careful about accessing data, killing processes, and other things that may damage the setup the developer is using.

## Terminology

- **you** = the agent reading this file. **we / us / maintainers** = the people building this core. **user** = the developer driving you. **player** = person running the core on a Pocket. **agent** = coding agent working in this repo.
- Domain terms: there is no glossary. APF terms (bridge, data slot, interact variable, core definition files) are in [docs/analogue/](docs/analogue/README.md). Board terms (NVC285, 2H, DIP switches, board positions) are in [docs/game/](docs/game/).

## The three ways to hurt yourself

1. **Killing by pattern.** Never `pkill -f`, `taskkill /IM`, `Stop-Process -Name`, or kill a PID you found by matching a name, path, or checkout string. Your own agent process has this checkout's path in its command line, and other sessions on this machine may be running Quartus, GHDL, or Verilator at the same time. Kill only a PID you captured at spawn. There are no servers or ports in this repo to look up an owner for.
2. **Writing to the live install.** The developer's SD card and Pocket are their real install, in use while you work. `Saves/rallyx/common/*.sav` holds real high scores. Reading or copying from the card is fine (`build/sd-backup/` is one such copy). Never pass `--sd-root` to `tools/build.py` or `tools/package.py`, never delete or edit saves, and never clean the card up unless asked. `tools/program.py` restarts whatever core the Pocket is running, so load a bitstream over JTAG only for a hardware check the task calls for, and say that you did.
3. **Baking in SignalTap.** Never commit `ENABLE_SIGNALTAP ON` or `SLD_` assignments in `src/fpga/ap_core.qsf`. `python tools/build.py --signaltap` writes them for one compile and takes them out again. A committed copy puts debug logic in every local build; the release workflow strips it and fails if the bitstream still carries a SignalTap instance.

## Hit every surface

The most common defect in this repo is a change that works on the path you tested and is missing everywhere else. Before calling core work done, walk this list and say which entries applied:

- **Entry points.** The boot game picker, the Core Settings menu (`interact.json`), quitting, power-off and sleep (when the high score saves), and switching games from the menu. Fixing one is not fixing the feature.
- **Games.** Rally-X and New Rally-X (`rallyx.rom` and `nrallyx.rom`, one design). Shared Pocket logic lives in `src/fpga/core/`.
- **Outputs.** The Pocket screen, the Dock, and the Analogizer's analog video and SNAC input. Every output needs a decision, even if the decision is "not supported here".
- **Tools.** A workflow you repeat (build, flash, capture, simulate) should be a `tools/` script with `argparse` and `_common.py`, not a one-off shell recipe in a doc.
- **Contracts.** The core definition files (`core.json`, `data.json`, `interact.json`, `input.json`, `video.json`, `audio.json`, `variants.json`) and the bridge address decode in `src/fpga/core/core_top.v` must agree. A menu option at `0x10010000` does nothing unless `core_top.v` latches that address.
- **Reverse states.** Every way in needs a way out and a way to see it (Analogizer on/off, pause/unpause, save/restore the high score, SignalTap on/off). A one-way door is a bug.
- **Install paths.** Pupdate and the release zip by hand; Dock and handheld; with and without an Analogizer.
- **Languages.** The core has no translations. Player-facing copy is English and lives in `info.txt`, the labels in `interact.json`, [README.md](README.md), and [ANALOGIZER.md](ANALOGIZER.md).
- **Docs.** Check whether the change makes existing guidance inaccurate. Follow [Documentation](#documentation).

## Builds, hardware and test data

There is no setup runbook. Python 3 runs every script in `tools/`; only `make_pocket_image.py` needs packages (`python -m pip install -r tools/requirements.txt`). Quartus, the simulators, and SDCC are external installs. `tools/_common.py` finds Quartus through `QUARTUS_ROOTDIR`, `PATH`, or its default install folders; [sim/README.md](sim/README.md) and [roms/README.md](roms/README.md) name the rest. Agent-specific rules:

- **Checkout setup:** There is no install step or setup marker. Fetch the reference repos into `.repos/` with `python tools/sync.py` (or `--repo <name>`) when a task needs them. `sync.py` runs `reset --hard` and `clean -fdx` inside `.repos/`, so do not run two at once.
- **Process lifecycle:** Start Quartus compiles, simulations, and captures from your own shell so they exit with your session. Never detach with `Start-Process`, `start /b`, `nohup`, or `setsid` unless asked. Stop background tasks with your harness's own stop.
- **Sharing:** Does not apply. The core has no share mode or pairing links. A hardware check happens on the developer's Pocket: hand them the exact steps and what a pass and a failure look like, as [roms/README.md](roms/README.md) does.
- **Test data:** Always copy in (never symlink). Build ROM images from a MAME set with `python tools/build_rom.py --zip <rallyx.zip|nrallyx.zip>`, which writes `build/rallyx.rom` or `build/nrallyx.rom`. Bring a `.sav` from the card only if the flow under test needs it, and work on the copy.
- **Extra checkouts:** Put `git worktree add` next to this checkout, not in a temp directory, and remove it when done.

## Verifying

- Before you push a change to `src/fpga/`, run `python tools/sim.py`. **Do not run the long references** (`python tools/sim.py --test tb_t80 --exercisers`, hours of CPU) unless asked. There is no CI test suite; the only workflow builds releases from version tags.
- Iterate with `python tools/sim.py --test <substring>`. Compile with `python tools/build.py` to check that the design fits and meets timing. Format Verilog with `verible-verilog-format` and lint it with `verible-verilog-lint --rules_config_search`, which picks up `.rules.verible_lint`. Format and lint `tools/` with ruff.
- Proof of a fix is not automatically a permanent test: commit a new bench only when it pins down a number from the board that nothing else asserts, as each row of the table in [sim/README.md](sim/README.md) does (zero new benches is valid, and almost never add a new standalone bench for a single bug fix). Follow [sim/README.md](sim/README.md) for how benches step clock enables, why the Z80 runs under GHDL and Verilator, and what simulation cannot show (clock-domain crossings, `core_top.v`'s audio decimation).
- Give player-visible changes one integrated pass on a real Pocket (primary agent only; subagents do not run Quartus or JTAG). Build with `python tools/build.py`, then either load it with `python tools/program.py` while the core runs, or package it with `python tools/build.py --package` for the developer to copy. Play both games and check the screen, sound, controls, and menu as a player would, and fix anything rough until you are satisfied before handing back. For a single module, use the test ROMs in [roms/README.md](roms/README.md) rather than the game. To see signals inside the running core, use `python tools/signaltap.py` with a `--signaltap` build.

## Evals

There is no `evals/` directory. The only model-facing text in the repo is the prompt in `tools/release_notes.py`, which asks Claude for release highlights. Before changing that text, run `python tools/release_notes.py --tag <tag> --dry-run` to see what the model would read. When fixing a model behavior bug in the notes, show the dry run or the notes before and after.

## Pull requests

- Never make a PR unless the developer explicitly asks you to do so.
- `origin` is not always GitHub. Check `git remote get-url origin` before your first forge command and use that forge's CLI and skill. Today it is GitHub (`vieira-openfpga/openFPGA-RallyX`).
- Conventional commit titles, plain language: `fix(core): stop the high-score save resetting the game`. Scopes in use include `core`, `rtl`, `cpu`, `fpga`, `analogizer`, `tools`, `sim`, `assets`, `release`, and `docs`.
- Body: the problem in a sentence or two, then how you fixed it. In Verification, list your proof (sim output, Pocket screens, test ROM readings); add what you have not checked yet. `Tests kept: none` is normal when a fix does not clear the keep bar. End with the model and harness that did the work.
- Visible changes need before/after photos or screenshots of the Pocket screen; motion, timing, or sound needs a short video. Upload PR evidence to GitHub; never commit PR-only screenshots or assets.
- One request is one PR. Split only when asked. There is no CONTRIBUTING.md; outside contributions (such as RndMnkIII's Analogizer PRs) arrive as ordinary PRs.
- When babysitting: call `watch_pull_request` and end your turn. Do not poll or sleep. Verify each bot finding against the source, fix real ones, dismiss false positives with a written reason. Stay quiet when nothing is new; stop when bots are green on the latest commit.

## Documentation

Most code changes do not need a documentation change. Agents can read the code.

- [sim/README.md](sim/README.md) and [roms/README.md](roms/README.md) are for design decisions and their reasons, constraints that span modules, and traps that are hard to discover from the source. Before adding a paragraph, ask what a maintainer would get wrong without it. If reading the relevant code answers the question, leave it out.
- Do not document every feature, enumerate signals, registers, addresses, or constants, narrate control flow, maintain file catalogs, or append PR summaries. Anything that can drift will drift; the RTL, benches, and scripts already record the implementation. `docs/game/` records the original board; it is not a feature index for this core.
- A local reason the code can't show goes in a short nearby code comment. Use a README when the reasoning crosses modules or needs context the code cannot carry well. Link to the relevant source instead of copying it.
- When a documented decision or constraint changes, rewrite or remove the affected text. Do not append another account of the new behavior. A new doc page needs a distinct, durable reason to exist.
- [README.md](README.md), [ANALOGIZER.md](ANALOGIZER.md), and `info.txt` (shown on the Pocket) help players install and play the core, without implementation details or contributor tooling. Focus on what a feature does, how to start, and anything unintuitive, not descriptions of menus or screens.
- There is no maintainer runbook directory. The release process lives in `.github/workflows/release.yml` and `tools/release_notes.py`. `docs/analogue/` is a local copy of Analogue's openFPGA docs and `docs/game/` transcribes the original manuals and drawings; change either only to correct it against its source.

## Plans and work artifacts

- Do not commit implementation plans, research notes, or agent scratch files (keep temporary material in the ignored `tmp/` or outside the checkout).
- Never commit game data: ROM images, MAME sets, or anything under `build/`. `.gitignore` blocks `*.rom` and `build/`; do not work around it.
- Track active maintainer work in its GitHub issue (the repo has bug and feature request templates). Discussions are off. A merged PR is the implementation record.

## Where code lives

- `src/fpga/rtl/` - the arcade board, from MiSTer-X: `fpga_nrx.v` (`fpga_NRX`), video, sprites, sound, noise, raster timing, RAMs. `rtl/cpu/` is T80 from MiSTer-devel/ZX-Spectrum_MISTer with three local changes, each marked in its file. Read [sim/README.md](sim/README.md) first.
- `src/fpga/core/` - the Pocket side: `core_top.v` (bridge, PLL, controls, audio, Analogizer wiring), `core_bridge_cmd.v`, `data_loader.sv`, `nrx_hiscore.v`, `pocket_i2s.v`, the Quartus-generated PLL, and `stp1.stp` for SignalTap.
- `src/fpga/apf/` - Analogue's APF framework. `src/fpga/analogizer/` - RndMnkIII's Analogizer modules. `src/fpga/ap_core.qsf` - the Quartus project.
- Root `*.json`, `info.txt`, and `dist/` - the core definition files and platform art that `tools/package.py` lays out under `release/`.
- `sim/` - Icarus, GHDL and Verilator benches. `roms/` - test ROMs for the Pocket. `tools/` - build, package, flash, capture, simulate, and ROM scripts.
- `.repos/` - reference checkouts, read-only. Never edit or import from them (`python tools/sync.py` updates them).

### Docs by area

Read the matching doc before changing code in that area.

| Area                                            | Read first                                                                                                                                                                         |
| ----------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Simulation, timing, and the Z80                 | [sim/README.md](sim/README.md)                                                                                                                                                     |
| Test ROMs and hardware checks                   | [roms/README.md](roms/README.md)                                                                                                                                                   |
| APF bridge and host commands                    | [bus-communication.md](docs/analogue/bus-communication.md), [host-target-commands.md](docs/analogue/host-target-commands.md)                                                        |
| Core definition files and menus                 | [core-definition-files.md](docs/analogue/core-definition-files.md)                                                                                                                 |
| Packaging and the SD layout                     | [packaging-a-core.md](docs/analogue/packaging-a-core.md), [directories-and-sd-folder-structure.md](docs/analogue/directories-and-sd-folder-structure.md)                           |
| Platform art and icons                          | [platform-metadata.md](docs/analogue/platform-metadata.md)                                                                                                                         |
| JTAG and debugging                              | [debugging-aids.md](docs/analogue/debugging-aids.md)                                                                                                                               |
| Analogizer                                      | [ANALOGIZER.md](ANALOGIZER.md)                                                                                                                                                     |
| Board hardware and DIP switches                 | [midway-parts-operating-manual/](docs/game/midway-parts-operating-manual/README.md), [dip-switches.md](docs/game/midway-parts-operating-manual/dip-switches.md)                   |
| NVC285 sync bus                                 | [sync-buss-controller-board/](docs/game/sync-buss-controller-board/README.md)                                                                                                      |
| Verilog lint rules                              | [.rules.verible_lint](.rules.verible_lint)                                                                                                                                         |

## Taste

- Complexity belongs at the Pocket boundary. `src/fpga/core/` adapts the Pocket to the board; `src/fpga/rtl/` stays a model of the board.
- The game runs on one clock. Everything in `rtl/` runs on the 24.576 MHz `CLK24M`, and each slower part acts on its enable (`CCLK_EN`, `PCLK_EN`, `SCLK_EN`). Do not add a clock. Signals crossing from the APF domain go through a synchroniser (`synch_3` in `core_top.v`).
- Tools are plain `argparse` scripts that use `_common.py` (`Fail`, `step`, `ok`, `run`, `find_quartus`) and the standard library; see `tools/build.py`.
- Code we inherit (`src/fpga/apf/`, `src/fpga/analogizer/`, `rtl/cpu/`, the PLL wrappers) stays close to upstream. Mark each local change in the file it touches, as T80's are; `.rules.verible_lint` turns off rules that would only restyle it.
- Declare every net. `core_top.v` uses `` `default_nettype none `` so a typo is an error, not an implicit 1-bit wire.
- Default to no comment. Write one only for a constraint, external quirk, or invariant the code can't show (1–4 lines max; no lint enforces this here, so hold to it yourself).
- The React effects rule does not apply: there is no React or UI code. The equivalent habit holds: derive a value where it is used rather than keeping a second copy in sync.
- The animation rule does not apply: the core draws only what the game draws, and there is no app UI to animate.
- Security matters, but do not over-index on maintainer-only tooling. The core has no network access; the secrets in play are the release workflow's `GITHUB_TOKEN` and `ANTHROPIC_API_KEY`.
- If a rule here fights the task in front of you, say so loudly and get a human sign-off before breaking it.
