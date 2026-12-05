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
    data["name"] = "领驭 900（LynkPulse）iOS 订阅源"
    data["subtitle"] = "领克 900（Flyme Auto 2.5）独立原生 SwiftUI 车机互联客户端"
    data["description"] = "领驭 900（LynkPulse）原生 SwiftUI iOS 客户端订阅源，兼容全能签（ESign）、轻松签、SideStore 与 AltStore。保持原 Bundle ID 与同一签名证书即可直接覆盖更新，仅限个人学习与自用，禁止商用。"
    data["iconURL"] = cdn_icon_url
    app = data["apps"][0]
    app["name"] = "领驭 900（LynkPulse）"
    app["developerName"] = "LynkPulse · 个人非商用版"
    app["subtitle"] = "旗舰车况看板 · 远程看车抓拍 · 灯语创作 · 多屏 ADB 装机"
    app["iconURL"] = cdn_icon_url
    app["localizedDescription"] = (
        "领驭 900（LynkPulse）—— 面向领克 900 与自研车机生态的 100% 原生 SwiftUI 独立 iOS 客户端（仅限个人学习与自用，禁止商用）：\n"
        "• 深邃极光旗舰视觉：首页与车况双色油电续航看板、领克 900 矢量四轮胎压俯视图、油电出行占比、Swift Charts 90 天本地趋势图与自定义提醒阈值\n"
        "• WebRTC 远程看车与喊话：多镜头切换（含车内 2 防镜像）、横竖屏全屏沉浸、4x 双指缩放拖动与帧级原画高清抓拍存相册\n"
        "• 灯语创作工作室：前 364×28 / 后 246×8 双段像素画布、GIF 动图导入、视频裁剪、30 个本地收藏夹与热点直传车机\n"
        "• 原生 Swift ADB 装机与市场：自定义 APK 与 OTA 校验推送、随机热点发现、多屏空间（user 12/13/100）安装与权限体检\n"
        "• 行车记录仪热点扫码直连、字节完整性校验保存相册\n"
        "• 原生 Siri & 快捷指令（App Intents）、标准 iPhone 与 iPhone Duo 折叠屏自适应分栏"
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
