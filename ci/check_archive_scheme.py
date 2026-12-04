#!/usr/bin/env python3
"""Fail early if the scheme would archive anything but the app target.

The TestFlight workflow passes manual signing settings (provisioning profile,
"Apple Distribution" identity) as command-line build settings, which apply
to every target that gets built. That is only safe if `xcodebuild archive`
builds the app target alone. XcodeGen adds the unit test target to the
scheme's build action for testing only (buildForArchiving="NO"); this script
verifies that assumption still holds after `xcodegen generate`.

Usage: python3 -I ci/check_archive_scheme.py <path/to/Scheme.xcscheme> <AppTarget>
"""

import sys
import xml.etree.ElementTree as ET


def main() -> None:
    scheme_path, app_target = sys.argv[1], sys.argv[2]
    root = ET.parse(scheme_path).getroot()

    archived = []
    for entry in root.iter("BuildActionEntry"):
        if entry.get("buildForArchiving") != "YES":
            continue
        for ref in entry.iter("BuildableReference"):
            archived.append(ref.get("BlueprintName"))

    print(f"Targets built for archiving: {archived}")
    if archived != [app_target]:
        sys.exit(
            f"error: expected only '{app_target}' to be built for archiving. "
            "Command-line manual signing settings would also apply to the other "
            "targets and break the archive. Check the scheme in project.yml."
        )


if __name__ == "__main__":
    main()
