#!/usr/bin/env python3
"""Adds a Resources build phase to the app target and the UI test target of the generated Xcode project.

XcodeGen creates the targets' sources as synced folders. Xcode only compiles asset catalogs and copies resources from a
synced folder when the target HAS a Resources build phase, and XcodeGen does not create one for synced folders. Without
it the app ships with no Assets.car (no app icon and no accent color), and the UI tests' bundle has none of their
committed pictures (task 94: the real picture check test reads them from it).

Run automatically after `xcodegen generate` (see options.postGenCommand in project.yml).
Safe to run more than once.
"""
import re
import sys
from pathlib import Path

PROJECT = Path(__file__).resolve().parent.parent / "IndoorAirMapper.xcodeproj" / "project.pbxproj"
PHASES = {
    "IndoorAirMapper": "A1B2C3D4E5F60718293A4B5C",
    "IndoorAirMapperUITests": "B1C2D3E4F5A60718293A4B5D",
}


def add_phase(text: str, target_name: str, phase_id: str) -> str:
    if phase_id in text:
        print(f"fix-project: Resources build phase already present for {target_name}")
        return text
    phase = (
        f"\t\t{phase_id} /* Resources */ = {{\n"
        "\t\t\tisa = PBXResourcesBuildPhase;\n"
        "\t\t\tbuildActionMask = 2147483647;\n"
        "\t\t\tfiles = (\n"
        "\t\t\t);\n"
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
        "\t\t};\n"
    )
    end = "/* End PBXResourcesBuildPhase section */"
    if end in text:
        text = text.replace(end, phase + end, 1)
    else:
        marker = "/* Begin PBXSourcesBuildPhase section */"
        if marker not in text:
            raise SystemExit("fix-project: could not find the Sources build phase section")
        text = text.replace(marker, "/* Begin PBXResourcesBuildPhase section */\n" + phase + end + "\n\n" + marker, 1)
    # The native target whose name is exactly the target name (no other text between its phases and its name line).
    for match in re.finditer(r"isa = PBXNativeTarget;.*?buildPhases = \(\n(.*?)\t\t\t\);.*?name = ([A-Za-z]+);", text, re.S):
        if match.group(2) == target_name:
            phases = match.group(1) + f"\t\t\t\t{phase_id} /* Resources */,\n"
            text = text[: match.start(1)] + phases + text[match.end(1):]
            print(f"fix-project: added a Resources build phase to {target_name}")
            return text
    raise SystemExit(f"fix-project: could not find the target {target_name}")


def main() -> int:
    text = PROJECT.read_text()
    for name, phase_id in PHASES.items():
        text = add_phase(text, name, phase_id)
    PROJECT.write_text(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
