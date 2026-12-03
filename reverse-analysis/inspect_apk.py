"""Read APK metadata and count public protocol indicators in top-level DEX files."""

import argparse
import hashlib
import json
import re
from pathlib import Path
from zipfile import BadZipFile, ZipFile

from androguard.core.apk import APK
from androguard.core.dex import DEX
from loguru import logger


DEX_NAME = re.compile(r"classes(?:[2-9]|[1-9]\d+)?\.dex")
MARKERS = {
    "adb": re.compile(r"(?:^CNXN$|^A_STLS$|AdbConnection|AdbClient|AdbProtocol|_adb(?:-tls-[\w-]+)?\._tcp)", re.I),
    "android_package_installer": re.compile(r"PackageInstaller|ACTION_INSTALL_PACKAGE"),
    "android_network_discovery": re.compile(r"NsdManager|MulticastSocket|MulticastLock"),
    "websocket": re.compile(r"websocket", re.I),
    "webrtc": re.compile(r"webrtc", re.I),
}


def inspect(path: Path, sha256: str) -> dict:
    with ZipFile(path) as archive:
        dex_reports = []
        for entry in archive.infolist():
            if DEX_NAME.fullmatch(entry.filename) is None:
                continue
            dex = DEX(archive.read(entry))
            strings = dex.get_strings()
            dex_reports.append({
                "name": entry.filename,
                "size_bytes": entry.file_size,
                "classes": sorted(cls.get_name() for cls in dex.get_classes()),
                "string_count": len(strings),
                "marker_counts": {
                    protocol: sum(bool(pattern.search(value)) for value in strings)
                    for protocol, pattern in MARKERS.items()
                },
            })
        entries = archive.namelist()

    apk = APK(str(path))
    if not apk.is_valid_APK():
        raise ValueError("AndroidManifest.xml could not be parsed")

    # Signature data can be present even when the scheme does not verify.
    # Use Android Build Tools apksigner for cryptographic verification.
    certificates = sorted({
        hashlib.sha256(cert.dump()).hexdigest()
        for cert in apk.get_certificates()
    })
    return {
        "file": path.name,
        "size_bytes": path.stat().st_size,
        "sha256": sha256,
        "label": apk.get_app_name(),
        "package": apk.get_package(),
        "version_name": apk.get_androidversion_name(),
        "version_code": apk.get_androidversion_code(),
        "min_sdk": apk.get_min_sdk_version(),
        "target_sdk": apk.get_target_sdk_version(),
        "application": apk.get_attribute_value("application", "name"),
        "component_factory": apk.get_attribute_value("application", "appComponentFactory"),
        "launcher_activity": apk.get_main_activity(),
        "cleartext_traffic": apk.get_attribute_value("application", "usesCleartextTraffic"),
        "permissions": sorted(set(apk.get_permissions())),
        "archive_entries": len(entries),
        "top_level_dex": dex_reports,
        "native_libraries": sorted(name for name in entries if name.endswith(".so")),
        "signing_data_present": {
            "v1": apk.is_signed_v1(),
            "v2": apk.is_signed_v2(),
            "v3": apk.is_signed_v3(),
        },
        "embedded_certificate_sha256": certificates,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("--expected-sha256", help="SHA-256 published for this release")
    args = parser.parse_args()
    if args.expected_sha256 and not re.fullmatch(r"[\da-fA-F]{64}", args.expected_sha256):
        parser.error("--expected-sha256 must contain 64 hexadecimal digits")

    logger.disable("androguard")
    try:
        with args.apk.open("rb") as source:
            sha256 = hashlib.file_digest(source, "sha256").hexdigest()
        if args.expected_sha256 and sha256 != args.expected_sha256.lower():
            parser.exit(1, f"SHA-256 mismatch. Actual: {sha256}\n")
        report = inspect(args.apk, sha256)
    except (OSError, ValueError, BadZipFile) as error:
        parser.exit(1, f"APK inspection failed: {error}\n")
    print(json.dumps(report, ensure_ascii=True, indent=2))


if __name__ == "__main__":
    main()
