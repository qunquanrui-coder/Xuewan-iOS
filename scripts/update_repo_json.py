#!/usr/bin/env python3
"""Update repo/apps.json with a newly published Xuewan-iOS release.

Usage:
    python scripts/update_repo_json.py --version 0.5.3 --build 16 --size 7012037 --notes "修复..."
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
from pathlib import Path

REPO_JSON = Path(__file__).resolve().parents[1] / "repo" / "apps.json"
REPO_SLUG = "qunquanrui-coder/Xuewan-iOS"


def main() -> None:
    parser = argparse.ArgumentParser(description="Update ESign/AltStore/SideStore repo/apps.json")
    parser.add_argument("--version", required=True, help="Marketing version without leading v (e.g. 0.5.3)")
    parser.add_argument("--build", required=True, help="CFBundleVersion build number (e.g. 16)")
    parser.add_argument("--size", required=True, type=int, help="Exact IPA file size in bytes")
    parser.add_argument("--notes", required=True, help="Release description text")
    parser.add_argument("--sha256", default="", help="Optional IPA SHA-256 hex digest")
    parser.add_argument(
        "--date",
        default=dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        help="ISO-8601 UTC timestamp",
    )
    args = parser.parse_args()

    ver = args.version.lstrip("v")
    tag = f"v{ver}"
    download_url = f"https://github.com/{REPO_SLUG}/releases/download/{tag}/LightboxTrial-unsigned.ipa"
    cdn_icon_url = f"https://cdn.jsdelivr.net/gh/{REPO_SLUG}@main/ios-app/LightboxTrial/Assets.xcassets/AppIcon.appiconset/AppIcon.png"

    data = json.loads(REPO_JSON.read_text(encoding="utf-8"))
    data["iconURL"] = cdn_icon_url
    app = data["apps"][0]
    app["iconURL"] = cdn_icon_url
    app["localizedDescription"] = (
        "学玩 LIGHTBOX 手机端（领克 900 / Flyme Auto 2.5）原生 iOS 移植版：\n"
        "• 官方车机包 OTA 下载、SHA-256 校验、随机热点网关发现、多屏空间（user 12/13/100）ADB 安装与权限体检\n"
        "• 车机应用市场在线浏览、带进度下载并一键推送安装\n"
        "• 行车记录仪热点扫码直连、在线播放、字节完整性校验与保存到相册\n"
        "• 车辆实时信息全量中文看板、四轮胎压图示与离线缓存\n"
        "• 远程灯语库、车机内置灯效、凝视场景开关与 WebRTC 实时查看/远程喊话\n"
        "• 灯语创作工作室（前 364×28 / 后 246×8 双段布局、视频裁剪、本地分享与热点传车机）\n"
        "• 社区动态、官方公告、行人停留预警配置与带图意见反馈\n"
        "• 原生适配标准 iPhone（iOS 16+）与 iPhone Duo 折叠屏分栏布局"
    )
    app["version"] = ver
    app["buildVersion"] = str(args.build)
    app["versionDate"] = args.date
    app["versionDescription"] = args.notes
    app["downloadURL"] = download_url
    app["size"] = args.size
    if args.sha256:
        app["sha256"] = args.sha256.lower()

    new_entry = {
        "version": ver,
        "buildVersion": str(args.build),
        "date": args.date,
        "localizedDescription": args.notes,
        "downloadURL": download_url,
        "size": args.size,
        "minOSVersion": app.get("minOSVersion", "16.0"),
    }
    if args.sha256:
        new_entry["sha256"] = args.sha256.lower()
    versions = [v for v in app.get("versions", []) if v.get("version") != ver]
    versions.insert(0, new_entry)
    app["versions"] = versions[:15]

    news_id = f"xuewan-ios-{tag.replace('.', '-')}"
    news_item = {
        "title": f"{tag} 已发布",
        "identifier": news_id,
        "caption": args.notes.splitlines()[0][:120],
        "date": args.date,
        "tintColor": "#0D9488",
        "notify": True,
        "appID": app["bundleIdentifier"],
        "url": f"https://github.com/{REPO_SLUG}/releases/tag/{tag}",
    }
    news = [n for n in data.get("news", []) if n.get("identifier") != news_id]
    news.insert(0, news_item)
    data["news"] = news[:10]

    REPO_JSON.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Updated {REPO_JSON} -> {tag} (build {args.build}, {args.size} bytes)")


if __name__ == "__main__":
    main()
