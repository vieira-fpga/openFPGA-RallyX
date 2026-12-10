#!/usr/bin/env python3
from __future__ import annotations

import argparse
import dataclasses
import pathlib
import re
import subprocess
import xml.etree.ElementTree
import xml.sax.saxutils

import _common

STP = _common.REPO_ROOT / "src" / "fpga" / "core" / "stp1.stp"
FPGA_DIR = _common.REPO_ROOT / "src" / "fpga"

INSTANCE = "auto_signaltap_0"
SIGNAL_SET = "signal_set_1"
TRIGGER = "trigger_1"
DATA_LOG = "log_1"

# A hierarchical node name as SignalTap's pre-synthesis filter shows it, with an
# optional Verilog range: core_top:ic|fpga_NRX:game|ad[15:0]
PROBE_PATTERN = re.compile(r"([A-Za-z_][\w:|]*?)(?:\[(\d+)(?::(\d+))?\])?")
BIT_PATTERN = re.compile(r"(.+)\[(\d+)\]")

TRIGGER_LEVELS = {
    "0": "low",
    "1": "high",
    "rise": "rising_edge",
    "fall": "falling_edge",
    "edge": "either_edge",
}

# Every bit is a data, trigger and storage input at the same index, which is how
# the SignalTap GUI writes a node added with all three boxes ticked.
BIT_ATTRIBUTES = (
    'data_index="{index}" duplicate_name_allowed="false" is_data_input="true" '
    'is_node_valid="true" is_selected="false" is_storage_input="true" '
    'is_trigger_input="true" level-0="{level}" name="{name}" '
    'pwr_level-0="dont_care" pwr_storage-0="dont_care" pwr_storage-1="dont_care" '
    'pwr_storage-2="dont_care" storage-0="dont_care" storage-1="dont_care" '
    'storage-2="dont_care" storage_index="{index}" tap_mode="classic" '
    'trigger_index="{index}" type="unknown"'
)
# level-0 is how a bus's bits combine into its trigger condition. alt_and makes
# A=0xA181 mean every bit matches; alt_or fired as soon as any one bit did.
BUS_ATTRIBUTES = (
    'is_selected="false" level-0="alt_and" name="{name}" order="msb_to_lsb" '
    'storage-0="alt_or" storage-1="alt_or" storage-2="alt_or" type="combinatorial"'
)


@dataclasses.dataclass(frozen=True)
class Probe:
    name: str
    msb: int | None = None
    lsb: int | None = None

    def bits(self) -> list[str]:
        if self.msb is None or self.lsb is None:
            return [self.name]
        return [f"{self.name}[{bit}]" for bit in range(self.msb, self.lsb - 1, -1)]

    def label(self) -> str:
        if self.msb is None or self.lsb is None:
            return self.name
        return f"{self.name}[{self.msb}..{self.lsb}]"


def parse_probe(text: str) -> Probe:
    match = PROBE_PATTERN.fullmatch(text)
    if match is None:
        raise _common.Fail(f"Not a node name: {text!r}")

    name, msb, lsb = match.groups()
    if msb is None:
        return Probe(name)

    high = int(msb)
    low = high if lsb is None else int(lsb)
    if low > high:
        raise _common.Fail(f"Write the range high bit first: {text!r}")
    return Probe(name, high, low)


def all_bits(probes: list[Probe]) -> list[str]:
    bits = []
    for probe in probes:
        bits.extend(probe.bits())
    return bits


def render_view(
    probes: list[Probe],
    index_of: dict[str, int],
    levels: dict[str, str],
    bus_tag: str,
    bit_tag: str,
) -> list[str]:
    lines = []
    for probe in probes:
        is_bus = probe.msb is not None
        indent = "            " if is_bus else "          "
        if is_bus:
            attributes = BUS_ATTRIBUTES.format(name=probe.label())
            lines.append(f"          <{bus_tag} {attributes}>")

        for bit in probe.bits():
            attributes = BIT_ATTRIBUTES.format(
                index=index_of[bit], level=levels.get(bit, "dont_care"), name=bit
            )
            lines.append(f"{indent}<{bit_tag} {attributes}/>")

        if is_bus:
            lines.append(f"          </{bus_tag}>")
    return lines


# SignalTap triggers on this expression, written as the text of the condition's
# level element. The level-0 attribute on each node only shows the condition in
# the GUI; with no expression the trigger is always true and fires at once.
def trigger_expression(levels: dict[str, str]) -> str:
    terms = [
        f"'{bit}' == {level.replace('_', ' ')}" for bit, level in sorted(levels.items())
    ]
    return xml.sax.saxutils.escape(" && ".join(terms))


def render_stp(
    clock: str, probes: list[Probe], depth: int, levels: dict[str, str]
) -> str:
    # SignalTap's own files list the nodes in string order, and each node's index
    # is its position in that list.
    wires = sorted(all_bits(probes))
    index_of = {name: index for index, name in enumerate(wires)}
    vector = [f'          <wire name="{name}" tap_mode="classic"/>' for name in wires]
    every_node = "1" * len(wires)

    lines = [
        (
            '<session jtag_chain="USB-Blaster [USB-0]" '
            'jtag_device="@1: 5CE(BA4|FA4) (0x02B050DD)" '
            'sof_file="../output_files/ap_core.sof">'
        ),
        '  <display_tree gui_logging_enabled="0">',
        (
            f'    <display_branch instance="{INSTANCE}" log="USE_GLOBAL_TEMP" '
            'signal_set="USE_GLOBAL_TEMP" trigger="USE_GLOBAL_TEMP"/>'
        ),
        "  </display_tree>",
        "  <mnemonics/>",
        "  <static_plugin_mnemonics/>",
        (
            '  <instance enabled="true" entity_name="sld_signaltap" is_auto_node="yes" '
            f'is_expanded="true" name="{INSTANCE}" source_file="sld_signaltap.vhd">'
        ),
        '    <node_ip_info instance_id="0" mfg_id="110" node_id="0" version="6"/>',
        f'    <signal_set global_temp="1" is_expanded="true" name="{SIGNAL_SET}">',
        f'      <clock name="{clock}" polarity="posedge" tap_mode="classic"/>',
        (
            '      <config pipeline_level="0" ram_type="AUTO" reserved_data_nodes="0" '
            'reserved_storage_qualifier_nodes="0" reserved_trigger_nodes="0" '
            f'sample_depth="{depth}" trigger_in_enable="no" trigger_out_enable="no"/>'
        ),
        "      <top_entity/>",
        "      <signal_vec>",
        "        <trigger_input_vec>",
        *vector,
        "        </trigger_input_vec>",
        "        <data_input_vec>",
        *vector,
        "        </data_input_vec>",
        "        <storage_qualifier_input_vec>",
        *vector,
        "        </storage_qualifier_input_vec>",
        "      </signal_vec>",
        "      <presentation>",
        "        <unified_setup_data_view>",
        *render_view(probes, index_of, levels, "node", "node"),
        "        </unified_setup_data_view>",
        "        <data_view>",
        *render_view(probes, index_of, levels, "bus", "net"),
        "        </data_view>",
        "        <setup_view>",
        *render_view(probes, index_of, levels, "bus", "net"),
        "        </setup_view>",
        "        <trigger_in_editor/>",
        "        <trigger_out_editor/>",
        "      </presentation>",
        (
            '      <trigger attribute_mem_mode="false" gap_record="true" global_temp="1" '
            f'is_expanded="true" name="{TRIGGER}" position="pre" '
            'power_up_trigger_mode="false" record_data_gap="true" '
            f'segment_size="{depth}" storage_mode="off" storage_qualifier_disabled="no" '
            'storage_qualifier_port_is_pin="false" '
            'storage_qualifier_port_name="auto_stp_external_storage_qualifier" '
            'storage_qualifier_port_tap_mode="classic" trigger_type="circular">'
        ),
        '        <power_up_trigger position="pre" storage_qualifier_disabled="no"/>',
        '        <events use_custom_flow_control="no">',
        (
            '          <level enabled="yes" name="condition1" type="basic">'
            + trigger_expression(levels)
        ),
        '            <power_up enabled="yes">',
        "            </power_up><op_node/>",
        "          </level>",
        "        </events>",
        "        <storage_qualifier_events>",
        f"          <transitional>{every_node}",
        f"            <pwr_up_transitional>{every_node}</pwr_up_transitional>",
        "          </transitional>",
        *(
            [
                '          <storage_qualifier_level type="basic">',
                "            <power_up>",
                "            </power_up>",
                "            <op_node/>",
                "          </storage_qualifier_level>",
            ]
            * 3
        ),
        "        </storage_qualifier_events>",
        "      </trigger>",
        "    </signal_set>",
        "  </instance>",
        "</session>",
        "",
    ]
    return "\n".join(lines)


def read_stp(path: pathlib.Path) -> tuple[str, list[Probe], int]:
    if not path.is_file():
        raise _common.Fail(f"SignalTap file not found: {path}")

    signal_set = xml.etree.ElementTree.parse(path).find(
        f"instance[@name='{INSTANCE}']/signal_set[@name='{SIGNAL_SET}']"
    )
    if signal_set is None:
        raise _common.Fail(
            f"{path} has no {INSTANCE}/{SIGNAL_SET}. "
            "Write it with: python tools/signaltap.py probe ..."
        )

    clock = signal_set.find("clock").get("name")
    depth = int(signal_set.find("config").get("sample_depth"))

    # The data view keeps the order the probes were given in, buses intact.
    probes = []
    for node in signal_set.find("presentation/data_view"):
        if node.tag == "net":
            probes.append(Probe(node.get("name")))
            continue

        bits = [BIT_PATTERN.fullmatch(net.get("name")) for net in node]
        probes.append(
            Probe(bits[0].group(1), int(bits[0].group(2)), int(bits[-1].group(2)))
        )
    return clock, probes, depth


def find_probe(probes: list[Probe], name: str) -> Probe:
    matches = [
        probe
        for probe in probes
        if probe.name == name or probe.name.endswith(f"|{name}")
    ]
    if len(matches) != 1:
        known = ", ".join(probe.label() for probe in probes)
        raise _common.Fail(f"Trigger names no single probe: {name!r}. Probes: {known}")
    return matches[0]


def parse_trigger(text: str, probes: list[Probe]) -> dict[str, str]:
    name, separator, value = text.partition("=")
    if not separator:
        raise _common.Fail(f"Write a trigger as name=value: {text!r}")

    probe = find_probe(probes, name)
    bits = probe.bits()
    if value in TRIGGER_LEVELS and len(bits) == 1:
        return {bits[0]: TRIGGER_LEVELS[value]}

    try:
        number = int(value, 0)
    except ValueError:
        raise _common.Fail(f"Not a trigger value: {text!r}") from None
    if number >= 1 << len(bits):
        raise _common.Fail(f"Trigger value is wider than {probe.label()}: {text!r}")

    levels = {}
    for position, bit in enumerate(reversed(bits)):
        levels[bit] = "high" if (number >> position) & 1 else "low"
    return levels


def write_probes(clock: str, names: list[str], depth: int) -> None:
    if depth & (depth - 1) or not 64 <= depth <= 131072:
        raise _common.Fail(f"Depth must be a power of two from 64 to 128K: {depth}")

    probes = [parse_probe(name) for name in names]
    bits = all_bits(probes)
    if len(set(bits)) != len(bits):
        raise _common.Fail("A node is listed twice")

    # The clock is one net, but it may be a bit of a bus, such as a PLL's
    # outclk_wire[2], so keep its index.
    if len(parse_probe(clock).bits()) != 1:
        raise _common.Fail(f"The clock must be a single net: {clock!r}")

    STP.write_text(
        render_stp(clock, probes, depth, {}),
        encoding="utf-8",
        newline="\n",
    )
    _common.ok(f"{STP}: {len(bits)} bits, {depth} samples on {clock}")
    _common.step(
        "Compile and program before capturing: tools/build.py --signaltap, "
        "tools/program.py"
    )


def capture(
    triggers: list[str], timeout: int, out: pathlib.Path, quartus: pathlib.Path | None
) -> None:
    clock, probes, depth = read_stp(STP)
    levels = {}
    for trigger in triggers:
        levels.update(parse_trigger(trigger, probes))

    # The trigger lives in the .stp, so arm from a copy and leave the tracked file
    # as the probe list alone. The copy sits beside it so its .sof path still holds.
    session = STP.with_name("capture.stp")
    session.write_text(
        render_stp(clock, probes, depth, levels), encoding="utf-8", newline="\n"
    )

    out = out.resolve()
    out.parent.mkdir(parents=True, exist_ok=True)
    script = session.with_suffix(".tcl")
    script.write_text(
        "\n".join(
            [
                f"open_session -name {{{session.as_posix()}}}",
                (
                    f"run -instance {INSTANCE} -signal_set {SIGNAL_SET} "
                    f"-trigger {TRIGGER} -data_log {DATA_LOG} -timeout {timeout}"
                ),
                (
                    f"export_data_log -instance {INSTANCE} -signal_set {SIGNAL_SET} "
                    f"-trigger {TRIGGER} -data_log {DATA_LOG} "
                    f"-filename {{{out.as_posix()}}} -format csv"
                ),
                "close_session",
                "",
            ]
        ),
        encoding="utf-8",
    )

    armed = ", ".join(triggers) if triggers else "no condition, captures at once"
    _common.step(f"Arming {INSTANCE}: {armed}")
    try:
        result = subprocess.run(
            [str(_common.find_quartus("quartus_stp", quartus)), "-t", str(script)],
            cwd=str(FPGA_DIR),
            check=False,
        )
    finally:
        script.unlink()
        session.unlink(missing_ok=True)

    if result.returncode != 0 or not out.is_file():
        raise _common.Fail(
            f"Capture failed (exit {result.returncode}). Is the Pocket running a "
            "bitstream from tools/build.py --signaltap, and did the trigger fire?"
        )
    _common.ok(f"Samples: {out}")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Choose what SignalTap probes on the Pocket, and capture it."
    )
    commands = parser.add_subparsers(dest="command", required=True)

    probe = commands.add_parser(
        "probe", help="rewrite core/stp1.stp with a new clock and probe list"
    )
    probe.add_argument(
        "clock", help="acquisition clock, e.g. core_top:ic|clk_core_24576"
    )
    probe.add_argument(
        "nodes",
        nargs="+",
        help="nodes to record, e.g. core_top:ic|fpga_NRX:game|ad[15:0]",
    )
    probe.add_argument(
        "--depth",
        type=int,
        default=16384,
        help="samples to keep (default: %(default)s)",
    )

    commands.add_parser("list", help="print the clock and probes in core/stp1.stp")

    grab = commands.add_parser(
        "capture", help="arm the trigger and write the samples to a CSV file"
    )
    grab.add_argument(
        "--trigger",
        action="append",
        default=[],
        metavar="NAME=VALUE",
        help="condition on a probe, all of them ANDed: a number for a bus, "
        "or 0, 1, rise, fall, edge for one bit",
    )
    grab.add_argument(
        "--timeout",
        type=int,
        default=10,
        help="seconds to wait for the trigger (default: %(default)s)",
    )
    grab.add_argument(
        "--out",
        type=pathlib.Path,
        default=_common.REPO_ROOT / "tmp" / "signaltap.csv",
        help="where to write the samples (default: %(default)s)",
    )
    grab.add_argument(
        "--quartus", type=pathlib.Path, help="path to quartus_stp (default: autodetect)"
    )
    args = parser.parse_args()

    if args.command == "probe":
        write_probes(args.clock, args.nodes, args.depth)
    elif args.command == "list":
        clock, probes, depth = read_stp(STP)
        _common.step(f"{depth} samples on {clock}")
        for item in probes:
            _common.ok(item.label())
    else:
        capture(args.trigger, args.timeout, args.out, args.quartus)


if __name__ == "__main__":
    _common.run(main)
