#!/usr/bin/env python3
"""Write the ExportOptions.plist used by `xcodebuild -exportArchive`.

Generated at build time (instead of a checked-in file) because the team ID
and the provisioning profile name come from the profile stored in GitHub
Secrets. Using plistlib avoids XML escaping problems with profile names.

Usage:
  python3 -I ci/export_options.py --team-id ABCDE12345 \
      --bundle-id dk.woxen.recipes --profile-name "Opskrifter App Store" \
      --output "$RUNNER_TEMP/ExportOptions.plist"
"""

import argparse
import plistlib


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--team-id", required=True)
    parser.add_argument("--bundle-id", required=True)
    parser.add_argument("--profile-name", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    options = {
        # Xcode 15.3+ name for App Store / TestFlight distribution.
        # ("app-store" is the deprecated pre-15.3 spelling.)
        "method": "app-store-connect",
        # Write a local .ipa; the upload is done separately with altool.
        "destination": "export",
        "signingStyle": "manual",
        "teamID": args.team_id,
        "signingCertificate": "Apple Distribution",
        "provisioningProfiles": {args.bundle_id: args.profile_name},
        "uploadSymbols": True,
        "stripSwiftSymbols": True,
        # Keep the build number we set (CURRENT_PROJECT_VERSION).
        "manageAppVersionAndBuildNumber": False,
    }

    with open(args.output, "wb") as fh:
        plistlib.dump(options, fh)


if __name__ == "__main__":
    main()
