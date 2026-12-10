#!/usr/bin/env python3
from __future__ import annotations

import argparse
import dataclasses
import json
import os
import pathlib
import re
import subprocess
import sys
import textwrap
import urllib.error
import urllib.request
from collections.abc import Sequence
from typing import Any

import _common

MODEL = "claude-opus-5-5"
MODEL_NAME = "Claude Opus 5.5"
MAX_HIGHLIGHTS = 5
SOURCE_LIMIT = 300

PULL_REQUEST_NUMBER = re.compile(r"\(#(\d+)\)$")
RELEASE_COMMIT = re.compile(r"^chore\(release\)")
COMMIT_TYPE = re.compile(r"^([a-z]+)(?:\([^)]*\))?!?:", re.IGNORECASE)

INSTRUCTIONS = textwrap.dedent("""\
    Write up to 5 bullet points for the release notes of an Analogue Pocket core that plays the arcade games Rally-X and New Rally-X. The readers are players who install the core on their Pocket.

    Give a bullet to changes that reach the player: the game looks, sounds or plays differently, a menu option or control changed, a bug they could hit is gone, installing and updating got easier, or the emulated arcade hardware changed (CPU, video, sound, clocks, bus timing). Describe a hardware change in plain words, and name an effect on play only when the source states one. Judge the change itself, regardless of the commit prefix.

    Skip work that never reaches the Pocket: simulation, testbenches, tools, documentation, formatting, CI, and refactors that leave the hardware unchanged. Group commits only when they deliver the same outcome. Five is a ceiling. Stop when the qualifying changes run out, even if that leaves zero bullets.

    Each bullet has a short name and one sentence of at most 20 words saying what the player gets. Never claim the core is accurate, cycle-accurate, faithful or more accurate; say what changed instead. No title, headings, introduction, hype, PR numbers or em dashes.

    Return only JSON: {"highlights": [{"label": "...", "detail": "...", "commits": [1, 2]}]}. "label" is plain text with no final period, "detail" is one sentence, and "commits" lists the bracketed numbers of every commit the highlight covers. The release script adds the formatting and a count of the remaining fixes.""")


@dataclasses.dataclass(frozen=True)
class Commit:
    sha: str
    subject: str
    body: str


@dataclasses.dataclass(frozen=True)
class Highlight:
    label: str
    detail: str
    commits: tuple[int, ...]


def git(*args: str) -> str:
    result = subprocess.run(
        ["git", *args], capture_output=True, text=True, encoding="utf-8", check=False
    )
    if result.returncode != 0:
        raise _common.Fail(f"git {' '.join(args)} failed: {result.stderr.strip()}")
    return result.stdout


def read_commits(previous_tag: str, ref: str) -> list[Commit]:
    log = git(
        "log", "--reverse", "--format=%h%x1f%s%x1f%b%x1e", f"{previous_tag}..{ref}"
    )

    commits = []
    for record in log.split("\x1e"):
        if not record.strip():
            continue

        sha, subject, body = record.strip("\n").split("\x1f")
        if not RELEASE_COMMIT.match(subject):
            commits.append(Commit(sha, subject, body.strip()))
    return commits


def pull_request_number(subject: str) -> int | None:
    match = PULL_REQUEST_NUMBER.search(subject)
    return int(match.group(1)) if match else None


# PR descriptions are the best source for a squash-merged change. A failure here
# only costs the summary some context, so it warns and carries on.
def read_pull_request_bodies(repository: str, numbers: Sequence[int]) -> dict[int, str]:
    if not numbers or not repository:
        return {}

    owner, name = repository.split("/")
    fields = " ".join(
        f"pr{number}: pullRequest(number: {number}) {{ body }}" for number in numbers
    )
    query = f'query {{ repository(owner: "{owner}", name: "{name}") {{ {fields} }} }}'

    try:
        result = subprocess.run(
            ["gh", "api", "graphql", "-f", f"query={query}"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            check=False,
        )
    except FileNotFoundError:
        _common.skip("gh not found, so the summary goes without PR descriptions")
        return {}
    if result.returncode != 0:
        _common.skip(f"Could not read PR descriptions: {result.stderr.strip()}")
        return {}

    pull_requests = json.loads(result.stdout)["data"]["repository"]
    return {
        int(alias[2:]): pull_request["body"]
        for alias, pull_request in pull_requests.items()
        if pull_request
    }


# Keeps the opening prose: no headings, tables, images, HTML, or the verification
# and disclosure sections that follow it.
def trim_source(text: str) -> str:
    prose = re.split(
        r"\n#+\s*(?:Verification|Test|Testing|Screenshots)\b", text, flags=re.IGNORECASE
    )[0]

    lines = []
    for line in prose.splitlines():
        if line.strip() and not re.match(r"\s*[!|#<]", line):
            lines.append(line.strip())

    joined = " ".join(lines)
    if len(joined) <= SOURCE_LIMIT:
        return joined
    return f"{joined[:SOURCE_LIMIT]}..."


def build_summary_input(
    commits: Sequence[Commit], pull_request_bodies: dict[int, str]
) -> str:
    lines = []
    for index, commit in enumerate(commits, start=1):
        lines.append(f"[{index}] {commit.subject}")

        number = pull_request_number(commit.subject)
        source = pull_request_bodies.get(number, "") if number is not None else ""
        source = trim_source(source or commit.body)
        if source:
            lines.append(f"  > {source}")
    return "\n".join(lines)


def call_model(api_key: str, summary_input: str) -> str:
    request = urllib.request.Request(
        "https://api.anthropic.com/v1/messages",
        data=json.dumps(
            {
                "model": MODEL,
                "max_tokens": 2048,
                "system": INSTRUCTIONS,
                "messages": [
                    {
                        "role": "user",
                        "content": f"Choose highlights as JSON from these commits:\n{summary_input}",
                    }
                ],
            }
        ).encode(),
        headers={
            "x-api-key": api_key,
            "anthropic-version": "2023-06-01",
            "content-type": "application/json",
        },
    )

    with urllib.request.urlopen(request, timeout=180) as response:
        reply = json.load(response)

    if reply.get("stop_reason") != "end_turn":
        raise ValueError(f"The model stopped early: {reply.get('stop_reason')=}")
    return "".join(part["text"] for part in reply["content"] if part["type"] == "text")


# Anything off-spec, such as a highlight citing a commit outside the range,
# returns None so the notes go out without a summary rather than a wrong one.
def parse_highlights(text: str, commit_count: int) -> list[Highlight] | None:
    match = re.search(r"\{.*\}", text, re.DOTALL)
    if match is None:
        return None

    try:
        data: Any = json.loads(match.group(0))
    except json.JSONDecodeError:
        return None
    if not isinstance(data, dict) or not isinstance(data.get("highlights"), list):
        return None

    highlights = []
    for item in data["highlights"]:
        if not isinstance(item, dict):
            return None

        label = str(item.get("label", "")).strip().rstrip(".")
        detail = str(item.get("detail", "")).strip()
        commits = item.get("commits")
        if not label or not detail or not isinstance(commits, list) or not commits:
            return None
        if not all(
            isinstance(number, int) and 1 <= number <= commit_count
            for number in commits
        ):
            return None
        highlights.append(Highlight(label, detail, tuple(commits)))
    return highlights[:MAX_HIGHLIGHTS]


def summarise(commits: Sequence[Commit], summary_input: str) -> list[Highlight] | None:
    api_key = os.environ.get("ANTHROPIC_API_KEY")
    if not api_key:
        _common.skip("ANTHROPIC_API_KEY is not set, so the notes go without a summary")
        return None

    try:
        text = call_model(api_key, summary_input)
    except (urllib.error.URLError, TimeoutError, ValueError, KeyError) as e:
        _common.skip(f"No summary, the model call failed: {e}")
        return None

    highlights = parse_highlights(text, len(commits))
    if highlights is None:
        _common.skip(
            f"No summary, the reply was not the JSON asked for: {text[:200]!r}"
        )
    return highlights


def format_summary(commits: Sequence[Commit], highlights: Sequence[Highlight]) -> str:
    covered = {number for highlight in highlights for number in highlight.commits}
    remaining = 0
    for index, commit in enumerate(commits, start=1):
        match = COMMIT_TYPE.match(commit.subject)
        if index not in covered and match and match.group(1).lower() in ("fix", "perf"):
            remaining += 1

    bullets = [
        f"- **{highlight.label}.** {highlight.detail}" for highlight in highlights
    ]
    if remaining == 0:
        return "\n".join(bullets)

    fixes = "fix" if remaining == 1 else "fixes"
    if not bullets:
        return f"**{remaining} {fixes}.**"
    return "\n".join(bullets) + f"\n\n### Plus {remaining} more {fixes}."


def assemble_notes(
    version: str,
    previous_tag: str,
    commits: Sequence[Commit],
    summary: str | None,
) -> str:
    changes = f"{len(commits)} change{'' if len(commits) == 1 else 's'}"
    header = f"**v{version.lstrip('v')}** · {changes} since {previous_tag}"

    full_list = "\n".join(f"- {commit.subject} ({commit.sha})" for commit in commits)
    folded = (
        f"<details>\n<summary>Full changelog</summary>\n\n{full_list}\n\n</details>"
    )

    sections = [header]
    if summary:
        sections += [
            summary,
            f"<sub>Highlights written by {MODEL_NAME} from the changes below.</sub>",
        ]
    sections.append(folded)
    return "\n\n".join(sections) + "\n"


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Write release notes: a model's highlights over the full changelog."
    )
    parser.add_argument("--tag", required=True, help="tag being released, e.g. v1.6.0")
    parser.add_argument("--ref", help="commit being released (default: the tag)")
    parser.add_argument(
        "--previous-tag", help="last release (default: the tag before --ref)"
    )
    parser.add_argument(
        "--repository",
        default=os.environ.get("GITHUB_REPOSITORY", ""),
        help="GitHub owner/name, for PR descriptions (default: $GITHUB_REPOSITORY)",
    )
    parser.add_argument(
        "--output", type=pathlib.Path, help="file to write (default: stdout)"
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="print what the model would read, and the notes without a summary",
    )
    args = parser.parse_args()

    ref = args.ref or args.tag
    previous_tag = (
        args.previous_tag or git("describe", "--tags", "--abbrev=0", f"{ref}^").strip()
    )

    commits = read_commits(previous_tag, ref)
    if not commits:
        raise _common.Fail(f"No changes between {previous_tag} and {ref}")

    numbers = [
        n for n in (pull_request_number(c.subject) for c in commits) if n is not None
    ]
    summary_input = build_summary_input(
        commits, read_pull_request_bodies(args.repository, numbers)
    )

    if args.dry_run:
        print(summary_input, end="\n\n", file=sys.stderr)
        highlights = None
    else:
        highlights = summarise(commits, summary_input)

    summary = format_summary(commits, highlights) if highlights is not None else None
    notes = assemble_notes(args.tag, previous_tag, commits, summary)

    if args.output is None:
        sys.stdout.write(notes)
    else:
        args.output.write_text(notes, encoding="utf-8")
        _common.ok(f"Release notes: {args.output}")


if __name__ == "__main__":
    _common.run(main)
