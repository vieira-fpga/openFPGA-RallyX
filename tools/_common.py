import glob
import os
import shutil
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent


# Where Quartus lands by default, newest version first once sorted.
QUARTUS_INSTALL_GLOBS = (
    "C:/altera_lite/*/quartus",
    "C:/intelFPGA_lite/*/quartus",
    "C:/intelFPGA/*/quartus",
    "~/altera_lite/*/quartus",
    "~/intelFPGA_lite/*/quartus",
    "~/intelFPGA/*/quartus",
    "/opt/intelFPGA_lite/*/quartus",
)


class Fail(Exception):
    pass


# Finds one of Quartus's command line programs, such as quartus_sh or quartus_pgm.
def find_quartus(tool, override=None):
    if override:
        if not override.is_file():
            raise Fail(f"{tool} not found: {override}")
        return override

    exe = f"{tool}.exe" if os.name == "nt" else tool

    rootdir = os.environ.get("QUARTUS_ROOTDIR")
    if rootdir:
        for bindir in ("bin64", "bin"):
            candidate = Path(rootdir) / bindir / exe
            if candidate.is_file():
                return candidate

    on_path = shutil.which(tool)
    if on_path:
        return Path(on_path)

    found = []
    for pattern in QUARTUS_INSTALL_GLOBS:
        for quartus in glob.glob(os.path.expanduser(pattern)):
            for bindir in ("bin64", "bin"):
                candidate = Path(quartus) / bindir / exe
                if candidate.is_file():
                    found.append(candidate)
    if found:
        # crude but adequate: the path carries the version, so the highest sorts newest
        return max(found)

    raise Fail(
        f"Could not find {tool}. Set QUARTUS_ROOTDIR, put it on PATH, "
        f"or pass --quartus /path/to/{tool}"
    )


def _paint(code, text):
    if sys.stdout.isatty():
        return f"\033[{code}m{text}\033[0m"
    return text


def step(msg):
    print(_paint("36", f"==> {msg}"))


def ok(msg):
    print(_paint("32", f"    {msg}"))


def skip(msg):
    print(_paint("90", f"    {msg}"))


def run(fn):
    try:
        fn()
    except Fail as exc:
        print(f"error: {exc}", file=sys.stderr)
        sys.exit(1)
    except KeyboardInterrupt:
        sys.exit(130)
