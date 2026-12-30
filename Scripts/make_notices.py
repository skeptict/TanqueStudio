#!/usr/bin/env python3
"""Regenerate DrawThingsStudio/Resources/THIRD_PARTY_NOTICES.txt.

Reads the resolved Swift packages from Package.resolved and copies each one's
license text, plus every NOTICE file it ships, from the package checkouts.
Then appends the notices for bundled resources that are not packages
(Scripts/notices/).

Run a build first so the checkouts exist:
    xcodebuild -project TanqueStudio.xcodeproj -scheme TanqueStudio \
        -configuration Debug -derivedDataPath .build build
    Scripts/make_notices.py [--checkouts DIR]

Exits non-zero if any resolved package has no license file or no checkout.
"""

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESOLVED = ROOT / "TanqueStudio.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
OUTPUT = ROOT / "DrawThingsStudio/Resources/THIRD_PARTY_NOTICES.txt"
EXTRAS = ROOT / "Scripts/notices"

LICENSE_NAMES = ["LICENSE", "LICENSE.txt", "LICENSE.md", "LICENCE", "COPYING"]
NOTICE_NAMES = ["NOTICE", "NOTICE.txt", "NOTICE.md", "NOTICES", "NOTICES.txt", "NOTICES.md"]
# License files deeper in a package cover vendored code (llhttp in swift-nio, fpzip in
# DT-gRPC-Swift-Client, ...). Directories that never reach the app are skipped.
NESTED_PATTERN = re.compile(r"^(licen[cs]e|copying|notices?)([-_.][\w.-]*)?$", re.IGNORECASE)
NESTED_EXTENSIONS = {"", ".txt", ".md"}
SKIP_DIRS = {".git", "Tests", "IntegrationTests", "Benchmarks", "scripts", "dev", "docs", "Examples"}

RULE = "=" * 78
SUBRULE = "-" * 78


def section(title, body):
    return f"{RULE}\n{title}\n{RULE}\n\n{body.strip()}\n\n"


def package_block(pin, checkouts):
    url = pin["location"]
    name = url.rstrip("/").removesuffix(".git").rsplit("/", 1)[-1]
    state = pin["state"]
    version = state.get("version") or f"revision {state['revision'][:12]}"
    directory = checkouts / name
    if not directory.is_dir():
        sys.exit(f"error: no checkout for {name} at {directory}. Build first.")

    licenses = [directory / n for n in LICENSE_NAMES if (directory / n).is_file()]
    if not licenses:
        sys.exit(f"error: {name} has no license file in {directory}")
    notices = [directory / n for n in NOTICE_NAMES if (directory / n).is_file()]
    # A top-level LICENSES/ folder (the REUSE layout) holds licences for bundled assets
    # under any file name, e.g. TanqueLoopsCore's OFL-AtkinsonHyperlegible.txt.
    licenses_dir = directory / "LICENSES"
    if licenses_dir.is_dir():
        notices += sorted(p for p in licenses_dir.iterdir()
                          if p.is_file() and p.suffix.lower() in NESTED_EXTENSIONS)
    top_level = set(licenses + notices)
    nested = sorted(
        path for path in directory.rglob("*")
        if path.is_file() and path not in top_level
        and NESTED_PATTERN.match(path.name) and path.suffix.lower() in NESTED_EXTENSIONS
        and not SKIP_DIRS.intersection(path.relative_to(directory).parts[:-1]))

    parts = [f"{name} {version}\n{url}"]
    seen = set()
    for path in licenses + notices + nested:
        text = path.read_text(encoding="utf-8", errors="replace").strip()
        if text in seen:
            continue
        seen.add(text)
        label = path.relative_to(directory)
        parts.append(f"{SUBRULE}\n{label}\n{SUBRULE}\n\n{text}")
    return section(name, "\n\n".join(parts)), name


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--checkouts", type=Path, default=ROOT / ".build/SourcePackages/checkouts")
    parser.add_argument("--resolved", type=Path, default=RESOLVED)
    args = parser.parse_args()

    pins = json.loads(args.resolved.read_text())["pins"]
    blocks, names = [], []
    for pin in sorted(pins, key=lambda p: p["identity"].lower()):
        block, name = package_block(pin, args.checkouts)
        blocks.append(block)
        names.append(name)

    plex = (EXTRAS / "IBM-Plex-OFL.txt").read_text(encoding="utf-8")
    comic_neue = (EXTRAS / "Comic-Neue-OFL.txt").read_text(encoding="utf-8")
    bangers = (EXTRAS / "Bangers-OFL.txt").read_text(encoding="utf-8")
    clio = (EXTRAS / "clio-style-preview-LICENSE.txt").read_text(encoding="utf-8")
    wada = (EXTRAS / "dictionary-of-colour-combinations-LICENSE.txt").read_text(encoding="utf-8")
    sanzo = (EXTRAS / "sanzo-wada-LICENSE.txt").read_text(encoding="utf-8")
    fpzip = (EXTRAS / "fpzip-LICENSE.txt").read_text(encoding="utf-8")
    blocks.append(section(
        "IBM Plex Mono",
        "The bundled IBMPlexMono-Regular, -Medium and -SemiBold fonts.\n"
        "https://github.com/IBM/plex\n\n" + plex))
    blocks.append(section(
        "Comic Neue",
        "The bundled ComicNeue-Regular and -Bold fonts, used for lettering.\n"
        "https://github.com/crozynski/comicneue\n\n" + comic_neue))
    blocks.append(section(
        "Bangers",
        "The bundled Bangers-Regular font, used for lettered sound effects.\n"
        "https://github.com/googlefonts/bangers\n\n" + bangers))
    blocks.append(section(
        "clio-style-preview",
        "Its styles.json ships as StyleLibrary/clio-styles.json.\n"
        "https://github.com/lumenastrum/clio-style-preview\n\n" + clio))
    blocks.append(section(
        "dictionary-of-colour-combinations",
        "Its colors.json (commit c142bd0bc804) ships as Palettes/wada-colors.json: the colours\n"
        "and palettes of Sanzo Wada's A Dictionary of Color Combinations, used by the\n"
        "Palette Browser.\n"
        "https://github.com/mattdesl/dictionary-of-colour-combinations\n\n" + wada.strip() +
        "\n\nThe original data was compiled by Dain M. Blodorn Kim (dblodorn/sanzo-wada):\n"
        "https://github.com/dblodorn/sanzo-wada\n\n" + sanzo))
    blocks.append(section(
        "Style Browser prompts",
        "The Style Browser's library of style prompts was compiled by u/Dear-Spend-2865\n"
        "(Reddit) and is used with credit, as requested."))
    blocks.append(section(
        "Draw Things community presets",
        "Draw Things' community preset list ships as community_models_configs.json, a copy of\n"
        "https://models.drawthings.ai/configs.json. It is built from the community-models\n"
        "repository, which is published under CC0 1.0 Universal (public domain).\n"
        "https://github.com/drawthingsai/community-models"))
    blocks.append(section(
        "wetcircuit (Cutscene Artist)",
        "StoryFlow (the project format, the instruction set and the Pipeline script that\n"
        "Tanque Studio's StoryFlow engine follows, including its wildcard tracker) and the\n"
        "XL Magic Config script whose size tables the XL Magic section uses.\n"
        "https://cutsceneartist.com/DrawThings\n\n"
        "Used with permission of wetcircuit (Cutscene Artist), Dec 2026."))
    blocks.append(section(
        "fpzip",
        "Vendored in DrawThingsStudio/fpzip and used to decode Draw Things clip audio tensors.\n"
        "https://github.com/LLNL/fpzip\n\n" + fpzip))

    header = (
        "Tanque Studio — Third-Party Notices\n\n"
        "Tanque Studio includes the following software and resources. Each is listed\n"
        "with its license and, where the project provides one, its NOTICE file.\n\n"
        "Swift packages:\n" + "".join(f"  - {n}\n" for n in names) +
        "Other resources:\n  - IBM Plex Mono\n  - Comic Neue\n  - Bangers\n  - clio-style-preview\n"
        "  - dictionary-of-colour-combinations\n  - Style Browser prompts\n"
        "  - Draw Things community presets\n  - wetcircuit (Cutscene Artist)\n  - fpzip\n\n"
        "This file is generated by Scripts/make_notices.py. Do not edit it by hand.\n\n")

    OUTPUT.write_text(header + "".join(blocks).rstrip() + "\n", encoding="utf-8")
    print(f"wrote {OUTPUT.relative_to(ROOT)}: {len(names)} packages + 9 resources")


if __name__ == "__main__":
    main()
