#!/usr/bin/env python3
import argparse
import re
import subprocess
import sys
from pathlib import Path

from _common import REPO_ROOT, Fail, find_quartus, ok, run, step

PROJECT = "ap_core"


def report_utilization(fpga_dir):
    summary = fpga_dir / "output_files" / f"{PROJECT}.fit.summary"
    if not summary.is_file():
        return
    wanted = ("Logic utilization", "Total registers", "Total block memory bits")
    for line in summary.read_text(encoding="utf-8", errors="replace").splitlines():
        if any(line.strip().startswith(key) for key in wanted):
            ok(line.strip())


STP = "core/stp1.stp"


# SignalTap is built in only for a debug session over JTAG, never for a release,
# so the committed qsf keeps it off. quartus_stp writes the probes in the .stp
# into the qsf as assignments, which is the only place a compile reads them from,
# and takes them out again.
def set_signaltap(fpga_dir, quartus_sh, enable):
    quartus_stp = quartus_sh.with_name(
        quartus_sh.name.replace("quartus_sh", "quartus_stp")
    )
    if enable:
        step(f"SignalTap: writing the probes in {STP} into {PROJECT}.qsf")
        args = [f"--stp_file={STP}", "--enable"]
    else:
        step(f"SignalTap: taking it out of {PROJECT}.qsf")
        args = ["--disable"]
    result = subprocess.run(
        [str(quartus_stp), PROJECT, *args], cwd=str(fpga_dir), check=False
    )
    if result.returncode != 0:
        raise Fail(f"quartus_stp failed (exit {result.returncode})")


def signaltap_on(fpga_dir):
    qsf = (fpga_dir / f"{PROJECT}.qsf").read_text(encoding="utf-8", errors="replace")
    return re.search(
        r"^set_global_assignment -name ENABLE_SIGNALTAP ON\s*$", qsf, re.MULTILINE
    )


# Quartus ties a probe it cannot find to ground and still compiles, so a capture
# would show a flat line. A pre-synthesis name goes missing when synthesis
# renames or merges its node, as it does with wires straight off a VHDL port.
def check_signaltap(fpga_dir, expected):
    report = fpga_dir / "output_files" / f"{PROJECT}.map.rpt"
    lines = report.read_text(encoding="utf-8", errors="replace").splitlines()
    start = next(
        (
            index
            for index, line in enumerate(lines)
            if line.startswith("; Connections to In-System Debugging Instance")
        ),
        None,
    )
    if not expected:
        if start is not None:
            raise Fail(f"{report.name} shows a SignalTap instance in this build")
        return
    if start is None:
        raise Fail(f"{report.name} shows no SignalTap instance")

    missing = set()
    for line in lines[start + 4 :]:
        cells = [cell.strip() for cell in line.split(";")]
        if len(cells) < 8:
            break
        if cells[3] != "connected":
            missing.add(cells[1])
    if missing:
        raise Fail(
            "SignalTap probes not found, so tied to ground: "
            + ", ".join(sorted(missing))
            + ". Probe names that survive synthesis, such as registers."
        )
    ok("SignalTap: every probe connected")


def compile_project(fpga_dir, quartus_sh):
    step(f"Compiling {PROJECT} (this takes a while)")
    result = subprocess.run(
        [str(quartus_sh), "--flow", "compile", PROJECT],
        cwd=str(fpga_dir),
        check=False,
    )
    if result.returncode != 0:
        raise Fail(
            f"Quartus compile failed (exit {result.returncode}). "
            f"See {fpga_dir / 'output_files' / (PROJECT + '.flow.rpt')}"
        )


def build(root, quartus_sh, signaltap, do_package, sd_root, make_zip):
    fpga_dir = root / "src" / "fpga"
    if not (fpga_dir / f"{PROJECT}.qpf").is_file():
        raise Fail(f"Quartus project not found: {fpga_dir / (PROJECT + '.qpf')}")

    quartus_sh = find_quartus("quartus_sh", quartus_sh)
    step(f"Quartus: {quartus_sh}")

    if signaltap:
        set_signaltap(fpga_dir, quartus_sh, True)
        try:
            compile_project(fpga_dir, quartus_sh)
        finally:
            set_signaltap(fpga_dir, quartus_sh, False)
    else:
        if signaltap_on(fpga_dir):
            set_signaltap(fpga_dir, quartus_sh, False)
        compile_project(fpga_dir, quartus_sh)

    rbf = fpga_dir / "output_files" / f"{PROJECT}.rbf"
    if not rbf.is_file():
        raise Fail(
            f"Compile finished but no bitstream at {rbf}. "
            "Check that GENERATE_RBF_FILE is ON in ap_core.qsf."
        )

    ok(f"Bitstream: {rbf} ({rbf.stat().st_size} bytes)")
    report_utilization(fpga_dir)
    check_signaltap(fpga_dir, signaltap)

    if not do_package:
        step("Done. Run tools/package.py to lay out the SD payload.")
        return

    step("Packaging")
    args = [sys.executable, str(Path(__file__).with_name("package.py"))]
    if sd_root:
        args += ["--sd-root", str(sd_root)]
    if make_zip:
        args.append("--zip")
    result = subprocess.run(args, check=False)
    if result.returncode != 0:
        raise Fail(f"package.py failed (exit {result.returncode})")


def main():
    parser = argparse.ArgumentParser(
        description="Compile the Quartus project into a bitstream, optionally packaging it."
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=REPO_ROOT,
        help="repository root (default: %(default)s)",
    )
    parser.add_argument(
        "--quartus", type=Path, help="path to quartus_sh (default: autodetect)"
    )
    parser.add_argument(
        "--signaltap",
        action="store_true",
        help=f"build in SignalTap with the probes in {STP}, for tools/signaltap.py "
        "over JTAG; never for a release",
    )
    parser.add_argument(
        "--package",
        action="store_true",
        help="also run package.py to build the SD layout",
    )
    parser.add_argument(
        "--sd-root", type=Path, help="with --package, copy the layout onto this SD root"
    )
    parser.add_argument(
        "--zip", action="store_true", help="with --package, write a release archive"
    )
    args = parser.parse_args()

    if (args.sd_root or args.zip) and not args.package:
        raise Fail("--sd-root and --zip only apply with --package")
    if args.signaltap and args.package:
        raise Fail("--signaltap builds are for JTAG only, so they are never packaged")

    build(args.root, args.quartus, args.signaltap, args.package, args.sd_root, args.zip)


if __name__ == "__main__":
    run(main)
