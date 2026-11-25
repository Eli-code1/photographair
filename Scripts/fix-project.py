#!/usr/bin/env python3
"""Adds a Resources build phase to the app target and the UI test target of the generated Xcode project.

XcodeGen creates the targets' sources as synced folders. Xcode only compiles asset catalogs and copies resources from a
synced folder when the target HAS a Resources build phase, and XcodeGen does not create one for synced folders. Without
it the app ships with no Assets.car (no app icon and no accent color), no privacy manifest, no Core ML models and no
release notes, and the UI tests' bundle has none of their committed pictures (task 94: the real picture check test
reads them from it). The unit test target gets none: its fixture is text in a Swift file (task 100).

Each target is found by its own block (`/* IndoorAirMapper */ = {`), never by its place in the file: task 95 added a
unit test target whose id sorts first, and a search from the first target put the app's phase on it.

Run automatically after `xcodegen generate` (see options.postGenCommand in project.yml). Safe to run more than once.
`python3 Scripts/fix-project.py --check` changes nothing and fails unless every target has the phases it should.
"""
import re
import sys
from pathlib import Path

PROJECT = Path(__file__).resolve().parent.parent / "IndoorAirMapper.xcodeproj" / "project.pbxproj"

# The targets that get a Resources build phase, with the phase's fixed id.
PHASES = {
    "IndoorAirMapper": "A1B2C3D4E5F60718293A4B5C",
    "IndoorAirMapperUITests": "B1C2D3E4F5A60718293A4B5D",
}
# The targets that must never have one.
NO_RESOURCES = ("IndoorAirMapperTests",)

SECTION_BEGIN = "/* Begin PBXResourcesBuildPhase section */"
SECTION_END = "/* End PBXResourcesBuildPhase section */"


def target_block(text: str, name: str):
    """The span of the native target block named `name`, or None."""
    return re.search(
        r"\t\t[0-9A-F]{24} /\* " + re.escape(name) + r" \*/ = \{\n\t\t\tisa = PBXNativeTarget;\n.*?\n\t\t\};\n",
        text,
        re.S,
    )


def build_phases(text: str, block):
    """The span of the lines inside the block's `buildPhases = ( ... );` list."""
    match = re.compile(r"\t\t\tbuildPhases = \(\n(.*?)\t\t\t\);\n", re.S).search(text, block.start(), block.end())
    if match is None:
        raise SystemExit("fix-project: a target has no buildPhases list")
    return match


def phase_line(phase_id: str) -> str:
    return f"\t\t\t\t{phase_id} /* Resources */,\n"


def add_phase(text: str, target_name: str, phase_id: str) -> str:
    block = target_block(text, target_name)
    if block is None:
        print(f"fix-project: no target {target_name}, so no Resources build phase for it")
        return text

    # The phase's own entry in the Resources section.
    if f"\t\t{phase_id} /* Resources */ = {{\n" not in text:
        phase = (
            f"\t\t{phase_id} /* Resources */ = {{\n"
            "\t\t\tisa = PBXResourcesBuildPhase;\n"
            "\t\t\tbuildActionMask = 2147483647;\n"
            "\t\t\tfiles = (\n"
            "\t\t\t);\n"
            "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
            "\t\t};\n"
        )
        if SECTION_END in text:
            text = text.replace(SECTION_END, phase + SECTION_END, 1)
        else:
            marker = "/* Begin PBXSourcesBuildPhase section */"
            if marker not in text:
                raise SystemExit("fix-project: could not find the Sources build phase section")
            text = text.replace(marker, SECTION_BEGIN + "\n" + phase + SECTION_END + "\n\n" + marker, 1)

    # Taken off any other target that has it (an old project made by the search from the first target).
    for other in re.finditer(r"\t\t[0-9A-F]{24} /\* (\w+) \*/ = \{\n\t\t\tisa = PBXNativeTarget;\n", text):
        if other.group(1) == target_name:
            continue
        other_block = target_block(text, other.group(1))
        phases = build_phases(text, other_block)
        if phase_line(phase_id) in phases.group(1):
            cleaned = phases.group(1).replace(phase_line(phase_id), "")
            text = text[: phases.start(1)] + cleaned + text[phases.end(1):]
            print(f"fix-project: took the Resources build phase of {target_name} off {other.group(1)}")

    block = target_block(text, target_name)
    phases = build_phases(text, block)
    if phase_line(phase_id) in phases.group(1):
        print(f"fix-project: Resources build phase already present for {target_name}")
        return text
    text = text[: phases.end(1)] + phase_line(phase_id) + text[phases.end(1):]
    print(f"fix-project: added a Resources build phase to {target_name}")
    return text


def problems(text: str) -> list:
    """What is wrong with the targets' Resources build phases, in plain words. Empty when all is right."""
    found = []
    for name in PHASES:
        block = target_block(text, name)
        if block is None:
            if name == "IndoorAirMapper":
                found.append("the app target IndoorAirMapper is missing")
            continue
        if "/* Resources */" not in build_phases(text, block).group(1):
            found.append(f"{name} has no Resources build phase")
    for name in NO_RESOURCES:
        block = target_block(text, name)
        if block is not None and "/* Resources */" in build_phases(text, block).group(1):
            found.append(f"{name} has a Resources build phase and shouldn't")
    return found


def main() -> int:
    text = PROJECT.read_text()
    if "--check" not in sys.argv[1:]:
        for name, phase_id in PHASES.items():
            text = add_phase(text, name, phase_id)
        PROJECT.write_text(text)
    found = problems(text)
    for line in found:
        print(f"fix-project: {line}", file=sys.stderr)
    if found:
        return 1
    print("fix-project: every target has the Resources build phase it should")
    return 0


if __name__ == "__main__":
    sys.exit(main())
