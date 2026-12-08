#!/usr/bin/env python3
"""Version and release helper for Lumen Bridge.

Release tag format:

    v<base>-<type><area><number>

    base      X.Y.Z
    type      T  technical
              S  security
              H  hotfix
              P  pre-release
              F  feature
    area      C  Colibri
              R  relay
              L  LM Computer / MCP
              B  bridge
    number    1, 2, 3, ...

Old tags (`v0.1.1-r3`, `-c2`, `-W1`) still parse for rollback. Inside one
base every new-scheme tag sorts after every legacy tag; a newer base always
wins.

Commands:

    parse v0.1.1-FC1
    validate v0.1.1-FC1
    check v0.1.1-FC1
    set v0.1.1-FC1 [--build 7]
    bump --base 0.1.1 --type F --area C --number 2
    next v0.1.1-FC1
    manifest v0.1.1-FC1 --assets-dir DIR --out-dir DIR
    compare v0.1.1-FC1 v0.1.1-c3
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PUBSPEC = ROOT / "pubspec.yaml"
APP_VERSION = ROOT / "lib" / "app_version.dart"
VERSION_FILE = ROOT / "VERSION"

BASE_PATTERN = r"(\d+)\.(\d+)\.(\d+)"
TAG_RE = re.compile(
    rf"^[vV]?{BASE_PATTERN}(?:-([TSHPF])([CRLB])(\d+)|-([rcWw])(\d+))?(?:\+\S+)?$"
)
CHANNEL_RANK = {"": 0, "r": 1, "c": 2, "W": 3}
CHANNEL_LABEL = {"": "", "r": "r", "c": "c", "W": "W"}
KIND_RANK = {"T": 1, "F": 2, "P": 3, "H": 4, "S": 5}
KIND_LABEL = {
    "T": "Техническое",
    "F": "Функция",
    "P": "Pre-release",
    "H": "Hotfix",
    "S": "Безопасность",
}
AREA_RANK = {"C": 1, "R": 2, "L": 3, "B": 4}
AREA_LABEL = {
    "C": "Colibri",
    "R": "Relay",
    "L": "LM Computer / MCP",
    "B": "Bridge",
}
ASSET_NAMES = {
    "android": re.compile(r"^lm-chat-universal\.apk$"),
    "fork": re.compile(
        r"^(?:lumen-bridge-\d+\.\d+\.\d+[0-9A-Za-z._-]*|lm-chat-fork-.*)\.apk$"
    ),
    "linux": re.compile(
        r"^(?:lumen-bridge|lm-chat)(?:-[0-9A-Za-z._-]+)?-linux-x64\.tar\.gz$"
    ),
    "windows": re.compile(r"^(?:lumen-bridge|lm-chat)-setup-.*\.exe$"),
    "windows_portable": re.compile(
        r"^(?:lumen-bridge|lm-chat)-windows-x64\.zip$"
    ),
}


class VersionError(ValueError):
    pass


@dataclass(frozen=True)
class ReleaseTag:
    major: int
    minor: int
    patch: int
    kind: str = ""
    area: str = ""
    channel: str = ""
    number: int = 0

    @property
    def base(self) -> str:
        return f"{self.major}.{self.minor}.{self.patch}"

    @property
    def legacy(self) -> bool:
        return not (self.kind and self.area)

    @property
    def label(self) -> str:
        if self.kind and self.area:
            return f"{self.base}-{self.kind}{self.area}{self.number}"
        if self.channel:
            return f"{self.base}-{self.channel}{self.number}"
        return self.base

    @property
    def tag(self) -> str:
        return f"v{self.label}"

    @property
    def rank(self) -> int:
        return KIND_RANK.get(self.kind, CHANNEL_RANK.get(self.channel, 0))

    def key(self) -> tuple[int, int, int, int, int, int, int]:
        if self.kind and self.area:
            return (
                self.major,
                self.minor,
                self.patch,
                1,
                KIND_RANK[self.kind],
                AREA_RANK[self.area],
                self.number,
            )
        return (
            self.major,
            self.minor,
            self.patch,
            0,
            CHANNEL_RANK.get(self.channel, 0),
            0,
            self.number,
        )

    def __lt__(self, other: "ReleaseTag") -> bool:
        return self.key() < other.key()

    def __le__(self, other: "ReleaseTag") -> bool:
        return self.key() <= other.key()

    def __gt__(self, other: "ReleaseTag") -> bool:
        return self.key() > other.key()

    def __ge__(self, other: "ReleaseTag") -> bool:
        return self.key() >= other.key()


def parse_tag(value: str) -> ReleaseTag:
    match = TAG_RE.match(value.strip())
    if not match:
        raise VersionError(
            f"invalid tag {value!r}; expected vX.Y.Z-TC1 or legacy vX.Y.Z-rN"
        )
    major, minor, patch = (int(match.group(i)) for i in range(1, 4))
    if match.group(4):
        kind = match.group(4)
        area = match.group(5)
        number = int(match.group(6))
        if kind not in KIND_RANK:
            raise VersionError(f"unknown update type {kind!r}")
        if area not in AREA_RANK:
            raise VersionError(f"unknown update area {area!r}")
        if number < 1:
            raise VersionError("the update number must be 1 or greater")
        return ReleaseTag(major, minor, patch, kind=kind, area=area, number=number)
    raw_channel = match.group(7)
    number = int(match.group(8) or 0)
    if raw_channel is None:
        return ReleaseTag(major, minor, patch)
    channel = "W" if raw_channel in {"W", "w"} else raw_channel
    if number < 1:
        raise VersionError("the update number must be 1 or greater")
    return ReleaseTag(major, minor, patch, channel=channel, number=number)


def read_pubspec_version() -> tuple[str, int]:
    text = PUBSPEC.read_text(encoding="utf-8")
    match = re.search(r"^version:\s*(\S+)\s*$", text, re.MULTILINE)
    if not match:
        raise VersionError("version: not found in pubspec.yaml")
    raw = match.group(1)
    label, _, build = raw.partition("+")
    if not build.isdigit() or int(build) < 1:
        raise VersionError("pubspec.yaml version needs a positive +build number")
    return label, int(build)


def read_app_label() -> str:
    text = APP_VERSION.read_text(encoding="utf-8")
    match = re.search(r"appVersionLabel\s*=\s*'([^']+)'", text)
    if not match:
        raise VersionError("appVersionLabel not found in lib/app_version.dart")
    return match.group(1)


def write_version(tag: ReleaseTag, build: int) -> None:
    text = PUBSPEC.read_text(encoding="utf-8")
    updated, count = re.subn(
        r"^version:\s*\S+\s*$",
        f"version: {tag.label}+{build}",
        text,
        count=1,
        flags=re.MULTILINE,
    )
    if count != 1:
        raise VersionError("could not update version: in pubspec.yaml")
    PUBSPEC.write_text(updated, encoding="utf-8")

    old = APP_VERSION.read_text(encoding="utf-8")
    updated, count = re.subn(
        r"(appVersionLabel\s*=\s*')[^']+(')",
        rf"\g<1>{tag.label}\g<2>",
        old,
        count=1,
    )
    if count != 1:
        raise VersionError("could not update appVersionLabel")
    APP_VERSION.write_text(updated, encoding="utf-8")
    VERSION_FILE.write_text(tag.label + "\n", encoding="utf-8")


def command_parse(args: argparse.Namespace) -> int:
    tag = parse_tag(args.value)
    print(
        json.dumps(
            {
                "tag": tag.tag,
                "version": tag.label,
                "base": tag.base,
                "channel": tag.channel or "base",
                "type": tag.kind or "",
                "type_label": KIND_LABEL.get(tag.kind, ""),
                "area": tag.area or "",
                "area_label": AREA_LABEL.get(tag.area, ""),
                "legacy": tag.legacy,
                "number": tag.number,
                "rank": tag.rank,
            },
            indent=2,
            ensure_ascii=False,
        )
    )
    return 0


def command_validate(args: argparse.Namespace) -> int:
    tag = parse_tag(args.value)
    print(f"{tag.tag} -> {tag.label}")
    return 0


def command_check(args: argparse.Namespace) -> int:
    tag = parse_tag(args.value)
    pub_label, build = read_pubspec_version()
    app_label = read_app_label()
    errors = []
    if pub_label != tag.label:
        errors.append(
            f"pubspec.yaml has {pub_label}, the tag expects {tag.label}"
        )
    if app_label != tag.label:
        errors.append(
            f"appVersionLabel is {app_label}, the tag expects {tag.label}"
        )
    if not VERSION_FILE.exists():
        errors.append("VERSION file is missing")
    elif VERSION_FILE.read_text(encoding="utf-8").strip() != tag.label:
        errors.append("VERSION does not match the tag")
    if errors:
        for error in errors:
            print(f"error: {error}", file=sys.stderr)
        return 1
    print(f"{tag.tag} matches pubspec.yaml ({tag.label}+{build})")
    return 0


def command_set(args: argparse.Namespace) -> int:
    tag = parse_tag(args.value)
    if args.build is None:
        _, build = read_pubspec_version()
    else:
        build = args.build
    if build < 1:
        raise VersionError("build number must be positive")
    write_version(tag, build)
    print(f"set {tag.label}+{build}")
    return 0


def command_bump(args: argparse.Namespace) -> int:
    if args.number < 1:
        raise VersionError("the update number must be 1 or greater")
    if args.base:
        base = parse_tag(args.base)
        if base.channel or base.number:
            raise VersionError("--base expects a plain X.Y.Z version")
        major, minor, patch = base.major, base.minor, base.patch
    else:
        if None in (args.major, args.minor, args.patch):
            raise VersionError(
                "pass --base X.Y.Z or all of --major/--minor/--patch"
            )
        major, minor, patch = args.major, args.minor, args.patch
    _, current_build = read_pubspec_version()
    if args.type or args.area:
        if not args.type or not args.area:
            raise VersionError("pass both --type and --area")
        tag = ReleaseTag(
            major, minor, patch,
            kind=args.type, area=args.area, number=args.number,
        )
    else:
        tag = ReleaseTag(
            major, minor, patch,
            channel=args.channel or "r", number=args.number,
        )
    write_version(tag, current_build + 1)
    print(f"bump -> {tag.label}+{current_build + 1}")
    return 0


def command_next(args: argparse.Namespace) -> int:
    tag = parse_tag(args.value)
    if tag.kind and tag.area:
        following = ReleaseTag(
            tag.major, tag.minor, tag.patch,
            kind=tag.kind, area=tag.area, number=tag.number + 1,
        )
    elif tag.channel:
        following = ReleaseTag(
            tag.major, tag.minor, tag.patch,
            channel=tag.channel, number=tag.number + 1,
        )
    else:
        raise VersionError("next needs a tag with a type/area or channel")
    print(following.tag)
    return 0


def command_compare(args: argparse.Namespace) -> int:
    left = parse_tag(args.left)
    right = parse_tag(args.right)
    if left < right:
        print(f"{right.tag} is newer")
    elif left > right:
        print(f"{left.tag} is newer")
    else:
        print("equal")
    return 0


def _asset_kind(name: str) -> str | None:
    for kind, pattern in ASSET_NAMES.items():
        if pattern.match(name):
            return kind
    return None


def command_manifest(args: argparse.Namespace) -> int:
    tag = parse_tag(args.value)
    assets_dir = Path(args.assets_dir).resolve()
    out_dir = Path(args.out_dir).resolve() if args.out_dir else assets_dir
    out_dir.mkdir(parents=True, exist_ok=True)

    assets: dict[str, dict[str, object]] = {}
    lines: list[str] = []
    for file in sorted(assets_dir.iterdir()):
        if not file.is_file():
            continue
        kind = _asset_kind(file.name)
        if kind is None or kind in assets:
            continue
        digest = hashlib.sha256(file.read_bytes()).hexdigest()
        assets[kind] = {
            "name": file.name,
            "size": file.stat().st_size,
            "sha256": digest,
        }
        lines.append(f"{digest}  {file.name}")

    (out_dir / "SHA256SUMS").write_text(
        "\n".join(lines) + ("\n" if lines else ""), encoding="utf-8"
    )
    _, build = read_pubspec_version()
    manifest = {
        "schema": 1,
        "tag": tag.tag,
        "version": tag.label,
        "base": tag.base,
        "channel": tag.channel or "base",
        "type": tag.kind or "",
        "type_label": KIND_LABEL.get(tag.kind, ""),
        "area": tag.area or "",
        "area_label": AREA_LABEL.get(tag.area, ""),
        "legacy": tag.legacy,
        "number": tag.number,
        "build": build,
        "generated_at": datetime.now(timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z"),
        "assets": assets,
    }
    (out_dir / "update.json").write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    print(json.dumps(manifest, indent=2, ensure_ascii=False))
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    parse = sub.add_parser("parse", help="print a tag as JSON")
    parse.add_argument("value")
    parse.set_defaults(func=command_parse)

    validate = sub.add_parser("validate", help="validate a tag")
    validate.add_argument("value")
    validate.set_defaults(func=command_validate)

    check = sub.add_parser(
        "check", help="check that the tree matches a release tag"
    )
    check.add_argument("value")
    check.set_defaults(func=command_check)

    set_cmd = sub.add_parser("set", help="write a release tag into the tree")
    set_cmd.add_argument("value")
    set_cmd.add_argument("--build", type=int)
    set_cmd.set_defaults(func=command_set)

    bump = sub.add_parser(
        "bump", help="set a tag and increment the build number"
    )
    bump.add_argument("--base", help="base version X.Y.Z")
    bump.add_argument("--major", type=int)
    bump.add_argument("--minor", type=int)
    bump.add_argument("--patch", type=int)
    bump.add_argument("--type", choices=sorted(KIND_RANK), help="T/S/H/P/F update type")
    bump.add_argument("--area", choices=sorted(AREA_RANK), help="C/R/L/B affected area")
    bump.add_argument("--channel", choices=["r", "c", "W"], default="r")
    bump.add_argument("--number", type=int, required=True)
    bump.set_defaults(func=command_bump)

    next_cmd = sub.add_parser("next", help="print the next tag in a channel")
    next_cmd.add_argument("value")
    next_cmd.set_defaults(func=command_next)

    compare = sub.add_parser("compare", help="compare two tags")
    compare.add_argument("left")
    compare.add_argument("right")
    compare.set_defaults(func=command_compare)

    manifest = sub.add_parser(
        "manifest", help="write SHA256SUMS and update.json for release assets"
    )
    manifest.add_argument("value")
    manifest.add_argument("--assets-dir", required=True)
    manifest.add_argument("--out-dir")
    manifest.set_defaults(func=command_manifest)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return args.func(args)
    except VersionError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
