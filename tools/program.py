#!/usr/bin/env python3
from __future__ import annotations

import argparse
import pathlib
import subprocess

import _common

SOF = _common.REPO_ROOT / "src" / "fpga" / "output_files" / "ap_core.sof"


def program(sof: pathlib.Path, quartus: pathlib.Path | None) -> None:
    if not sof.is_file():
        raise _common.Fail(f"No bitstream at {sof}. Run tools/build.py first.")

    quartus_pgm = _common.find_quartus("quartus_pgm", quartus)
    _common.step(f"Programming {sof} over JTAG")

    result = subprocess.run(
        [str(quartus_pgm), "-m", "jtag", "-o", f"p;{sof}"],
        check=False,
    )
    if result.returncode != 0:
        # JTAG reaches the FPGA only while a core is loaded, so a Pocket sitting in
        # its menu fails the same way as one that is switched off.
        raise _common.Fail(
            f"quartus_pgm failed (exit {result.returncode}). Start the core from the "
            "Pocket's menu first, and check the USB-Blaster with jtagconfig."
        )
    _common.ok("The Pocket restarts the core with the new bitstream.")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Load the compiled bitstream into a running Pocket over JTAG."
    )
    parser.add_argument(
        "--sof",
        type=pathlib.Path,
        default=SOF,
        help="bitstream to load (default: %(default)s)",
    )
    parser.add_argument(
        "--quartus", type=pathlib.Path, help="path to quartus_pgm (default: autodetect)"
    )
    args = parser.parse_args()

    program(args.sof, args.quartus)


if __name__ == "__main__":
    _common.run(main)
