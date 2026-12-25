#!/usr/bin/env python3
"""Adds a release to a Sparkle appcast, replacing any item with the same build number.

The existing feed signature is dropped (ElementTree discards comments), so sign the result again with
`sign_update` afterwards. Used by publish-appcast.sh.
"""

import argparse
import email.utils
import os
import xml.etree.ElementTree as ET

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
PRERELEASE_CHANNEL = "prerelease"  # AppUpdater.prereleaseChannel

ET.register_namespace("sparkle", SPARKLE)


def sparkle(tag):
    return f"{{{SPARKLE}}}{tag}"


def three_part(version):
    parts = version.split(".")
    return ".".join(parts + ["0"] * (3 - len(parts)))


def load(path, title, link):
    if os.path.exists(path) and os.path.getsize(path):
        return ET.parse(path)
    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = title
    ET.SubElement(channel, "link").text = link
    return ET.ElementTree(rss)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("appcast", help="appcast file to update; created when missing or empty")
    parser.add_argument("--version", required=True, help="displayed version, such as 1.2.0 or 1.2.0-rc1")
    parser.add_argument("--build", required=True, help="CFBundleVersion of the update")
    parser.add_argument("--url", required=True, help="download URL of the update archive")
    parser.add_argument("--length", required=True, help="size of the archive in bytes")
    parser.add_argument("--ed-signature", required=True, help="sign_update -p output for the archive")
    parser.add_argument("--minimum-system-version", required=True, help="LSMinimumSystemVersion of the update")
    parser.add_argument("--release-url", required=True, help="web page of this release")
    parser.add_argument("--releases-url", required=True, help="web page listing all releases")
    parser.add_argument("--notes-file", help="Markdown release notes")
    parser.add_argument("--prerelease", action="store_true", help="publish on the pre-release channel")
    parser.add_argument("--keep", type=int, default=20, help="number of most recent items to keep")
    args = parser.parse_args()

    tree = load(args.appcast, "MarkdownBrowser", args.releases_url)
    channel = tree.getroot().find("channel")
    for old in channel.findall("item"):
        if old.findtext(sparkle("version")) == args.build:
            channel.remove(old)

    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"Version {args.version}"
    ET.SubElement(item, "link").text = args.release_url
    ET.SubElement(item, "pubDate").text = email.utils.formatdate(usegmt=True)
    ET.SubElement(item, sparkle("version")).text = args.build
    ET.SubElement(item, sparkle("shortVersionString")).text = args.version
    if args.prerelease:
        ET.SubElement(item, sparkle("channel")).text = PRERELEASE_CHANNEL
    ET.SubElement(item, sparkle("minimumSystemVersion")).text = three_part(args.minimum_system_version)
    ET.SubElement(item, sparkle("hardwareRequirements")).text = "arm64"
    ET.SubElement(item, sparkle("fullReleaseNotesLink")).text = args.releases_url
    if args.notes_file:
        with open(args.notes_file, encoding="utf-8") as notes:
            text = notes.read().strip()
        if text:
            ET.SubElement(item, "description", {sparkle("format"): "markdown"}).text = text
    ET.SubElement(item, "enclosure", {
        "url": args.url,
        "length": args.length,
        "type": "application/octet-stream",
        sparkle("edSignature"): args.ed_signature,
    })

    # Items go after the channel's own elements, newest first.
    first_item = next((i for i, child in enumerate(channel) if child.tag == "item"), len(channel))
    channel.insert(first_item, item)
    for old in channel.findall("item")[args.keep:]:
        channel.remove(old)

    ET.indent(tree, space="  ")
    tree.write(args.appcast, encoding="utf-8", xml_declaration=True)


if __name__ == "__main__":
    main()
