#!/usr/bin/env python3
"""Post-process a Sparkle generate_appcast XML feed for GitHub Releases hosting.

Keeps the raw XML text intact (only rewriting <enclosure url="..."> and inserting
release notes elements) so the DMG's sparkle:edSignature attribute is preserved
byte-for-byte, then verifies the signature against the final DMG.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from xml.sax.saxutils import escape

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"


def fail(message: str) -> None:
    raise SystemExit(f"error: {message}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--raw", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--dmg", type=Path, required=True)
    parser.add_argument("--arch", choices=("arm64", "x86_64"), required=True)
    parser.add_argument("--url", required=True)
    parser.add_argument("--notes-html-file", type=Path, required=True)
    parser.add_argument("--release-notes-url", required=True)
    parser.add_argument("--sign-update", type=Path)
    args = parser.parse_args()

    text = args.raw.read_text(encoding="utf-8")
    try:
        root = ET.fromstring(text)
    except ET.ParseError as exc:
        fail(f"invalid appcast XML: {exc}")

    items = root.findall("./channel/item")
    if len(items) != 1:
        fail(f"expected exactly one appcast item, got {len(items)}")
    item = items[0]

    enclosures = item.findall("enclosure")
    if len(enclosures) != 1:
        fail(f"expected exactly one enclosure, got {len(enclosures)}")
    enclosure = enclosures[0]

    signature = enclosure.attrib.get(f"{{{SPARKLE_NS}}}edSignature", "")
    if not signature:
        fail("enclosure is missing sparkle:edSignature; check SUPublicEDKey and SPARKLE_PRIVATE_KEY")

    length_attr = enclosure.attrib.get("length", "")
    if not length_attr.isdigit():
        fail(f"invalid enclosure length: {length_attr!r}")
    dmg_size = args.dmg.stat().st_size
    if int(length_attr) != dmg_size:
        fail(f"enclosure length {length_attr} does not match DMG size {dmg_size}")

    short_version = item.find(f"{{{SPARKLE_NS}}}shortVersionString")
    build_version = item.find(f"{{{SPARKLE_NS}}}version")
    if short_version is None or not (short_version.text or "").strip():
        fail("missing sparkle:shortVersionString")
    if build_version is None or not (build_version.text or "").strip():
        fail("missing sparkle:version")

    hardware = item.find(f"{{{SPARKLE_NS}}}hardwareRequirements")
    if hardware is not None and hardware.text:
        supported = set(hardware.text.split())
        if args.arch not in supported:
            fail(f"appcast hardwareRequirements {sorted(supported)} does not include {args.arch}")

    if len(re.findall(r"<enclosure\b", text)) != 1:
        fail("unexpected number of raw <enclosure> tags")

    escaped_url = escape(args.url)
    new_text, count = re.subn(
        r'(<enclosure\b[^>]*?\burl=")[^"]*(")',
        lambda m: m.group(1) + escaped_url + m.group(2),
        text,
        count=1,
    )
    if count != 1:
        fail("could not rewrite enclosure url")

    notes_html = args.notes_html_file.read_text(encoding="utf-8").strip()
    if not notes_html:
        fail("release notes HTML is empty")
    cdata_safe = notes_html.replace("]]>", "]]]]><![CDATA[>")
    notes_elements = (
        f"<description><![CDATA[{cdata_safe}]]></description>\n"
        f"            <sparkle:fullReleaseNotesLink>{escape(args.release_notes_url)}</sparkle:fullReleaseNotesLink>"
    )

    new_text, count = re.subn(
        r"(<sparkle:minimumSystemVersion>[^<]+</sparkle:minimumSystemVersion>)",
        lambda m: m.group(1) + "\n            " + notes_elements,
        new_text,
        count=1,
    )
    if count != 1:
        fail("could not find sparkle:minimumSystemVersion to attach release notes")

    try:
        ET.fromstring(new_text)
    except ET.ParseError as exc:
        fail(f"post-processed appcast is invalid XML: {exc}")

    args.output.write_text(new_text, encoding="utf-8")

    if args.sign_update is not None:
        private_key = os.environ.get("SPARKLE_PRIVATE_KEY", "")
        if not private_key:
            fail("SPARKLE_PRIVATE_KEY environment variable is required for verification")
        result = subprocess.run(
            [
                str(args.sign_update),
                "--verify",
                str(args.dmg),
                signature,
                "--ed-key-file",
                "-",
            ],
            input=private_key.rstrip("\n") + "\n",
            text=True,
            capture_output=True,
            check=False,
        )
        if result.returncode != 0:
            sys.stderr.write(result.stderr)
            fail(f"sign_update --verify failed for {args.dmg.name} (exit {result.returncode})")

    print(
        f"Wrote {args.output.name} for {short_version.text} ({build_version.text}) "
        f"arch={args.arch} size={dmg_size} signature_verified={args.sign_update is not None}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
