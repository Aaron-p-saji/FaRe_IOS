"""Check the downloadable archive before offering it for local signing."""
import plistlib
import sys
from zipfile import ZipFile

ROOT = "Payload/FormaDepth.app/"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def check(path, build_number):
    with ZipFile(path) as ipa:
        require(ipa.testzip() is None, "Corrupt IPA")
        entries = ipa.namelist()
        for name in entries:
            require(name == "Payload/" or name.startswith(ROOT), "Unexpected package entry")
            require(".." not in name.split("/"), "Unsafe archive path")
            require("_CodeSignature" not in name and not name.endswith(
                (".mobileprovision", ".p12", ".p8", ".formadepth")), "Unexpected private file")
        info = plistlib.loads(ipa.read(ROOT + "Info.plist"))
        require(info["CFBundlePackageType"] == "APPL", "Missing iOS application")
        require(info["CFBundleSupportedPlatforms"] == ["iPhoneOS"], "Expected a device build")
        require(info["CFBundleVersion"] == str(build_number), "Wrong build number")
        require(info["CFBundleIdentifier"] and "$(" not in info["CFBundleIdentifier"], "Missing bundle ID")
        for permission in ("NSCameraUsageDescription", "NSLocalNetworkUsageDescription"):
            require(info[permission].strip(), "Missing " + permission)
        executable = ipa.getinfo(ROOT + info["CFBundleExecutable"])
        require(executable.file_size and (executable.external_attr >> 16) & 0o111,
                "Missing executable or execute permission")
        print(f"Verified {info['CFBundleIdentifier']} build {build_number} for iPhoneOS")


if __name__ == "__main__":
    check(*sys.argv[1:])
