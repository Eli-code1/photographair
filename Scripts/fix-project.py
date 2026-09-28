#!/usr/bin/env python3
"""Adds a Resources build phase to the app target of the generated Xcode project.

XcodeGen creates the app target's sources as a synced folder. Xcode only compiles asset
catalogs and copies resources from a synced folder when the target HAS a Resources build
phase, and XcodeGen does not create one for synced folders. Without it the app ships with
no Assets.car: no app icon and no accent color.

Run automatically after `xcodegen generate` (see options.postGenCommand in project.yml).
Safe to run more than once.
"""
import re
import sys
from pathlib import Path

PROJECT = Path(__file__).resolve().parent.parent / "IndoorAirMapper.xcodeproj" / "project.pbxproj"
PHASE_ID = "A1B2C3D4E5F60718293A4B5C"
APP_TARGET_NAME = "IndoorAirMapper"


def main() -> int:
    text = PROJECT.read_text()
    if "PBXResourcesBuildPhase" in text:
        print("fix-project: Resources build phase already present")
        return 0

    section = (
        "/* Begin PBXResourcesBuildPhase section */\n"
        f"\t\t{PHASE_ID} /* Resources */ = {{\n"
        "\t\t\tisa = PBXResourcesBuildPhase;\n"
        "\t\t\tbuildActionMask = 2147483647;\n"
        "\t\t\tfiles = (\n"
        "\t\t\t);\n"
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
        "\t\t};\n"
        "/* End PBXResourcesBuildPhase section */\n\n"
    )
    marker = "/* Begin PBXSourcesBuildPhase section */"
    if marker not in text:
        print("fix-project: could not find the Sources build phase section", file=sys.stderr)
        return 1
    text = text.replace(marker, section + marker, 1)

    # The app target is the native target whose name is exactly the app target name.
    target = re.search(
        r"(isa = PBXNativeTarget;.*?buildPhases = \(\n)(.*?)(\t\t\t\);.*?name = "
        + re.escape(APP_TARGET_NAME)
        + r";)",
        text,
        re.S,
    )
    if target is None:
        print("fix-project: could not find the app target", file=sys.stderr)
        return 1
    phases = target.group(2) + f"\t\t\t\t{PHASE_ID} /* Resources */,\n"
    text = text[: target.start(2)] + phases + text[target.end(2):]
    PROJECT.write_text(text)
    print("fix-project: added a Resources build phase to the app target")
    return 0


if __name__ == "__main__":
    sys.exit(main())
