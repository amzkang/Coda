#!/usr/bin/env bash
# Generates the AltStore / SideStore source JSON for a release.
# Uses custom Cloudflare Pages host (CODA_UPDATE_HOST) when configured so
# altstore.json, icon.png, and the .ipa download all route directly over CF
# without GitHub 302 redirects.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

VERSION="${1:-}"
IPA="${2:-}"
NOTES="${3:-}"
if [ -z "$VERSION" ] || [ -z "$IPA" ] || [ -z "$NOTES" ]; then
  echo "usage: BUILD_NUMBER=<n> $(basename "$0") <version> <ipa-path> <notes.md>" >&2
  exit 1
fi
if [ -z "${BUILD_NUMBER:-}" ]; then
  echo "ERROR: set BUILD_NUMBER to the CFBundleVersion of the IPA" >&2
  exit 1
fi

[ -f "$IPA" ] || { echo "ERROR: no IPA at $IPA" >&2; exit 1; }
[ -s "$NOTES" ] || { echo "ERROR: release notes at $NOTES are missing or empty" >&2; exit 1; }

XCCONFIG="$ROOT/Sources/iOS&iPadOS/Config/Shared.xcconfig"
setting() { awk -F'[[:space:]=]+' -v key="$1" '$1 == key { print $2; exit }' "$XCCONFIG"; }
source "$ROOT/Scripts/app-identity.sh"
MIN_OS="$(setting IPHONEOS_DEPLOYMENT_TARGET)"
[ -n "$BUNDLE_ID" ] || { echo "ERROR: no PRODUCT_BUNDLE_IDENTIFIER in $XCCONFIG" >&2; exit 1; }
[ -n "$MIN_OS" ] || { echo "ERROR: no IPHONEOS_DEPLOYMENT_TARGET in $XCCONFIG" >&2; exit 1; }

REPO="${GITHUB_REPOSITORY:-$REPO}"
IPA_NAME="$(basename "$IPA")"

if [ -n "${SOURCE_BASE_URL:-}" ]; then
  BASE="${SOURCE_BASE_URL%/}"
  SOURCE_URL="$BASE/altstore.json"
  ICON_URL="$BASE/icon.png"
  DOWNLOAD_URL="$BASE/$IPA_NAME"
elif [ -n "${UPDATE_HOST:-}" ]; then
  BASE="https://${UPDATE_HOST}"
  SOURCE_URL="$BASE/altstore.json"
  ICON_URL="$BASE/icon.png"
  DOWNLOAD_URL="$BASE/$IPA_NAME"
else
  SOURCE_URL="https://github.com/$REPO/releases/latest/download/altstore.json"
  ICON_URL="https://raw.githubusercontent.com/$REPO/main/docs/assets/icon.png"
  DOWNLOAD_URL="https://github.com/$REPO/releases/download/v$VERSION/$IPA_NAME"
fi

TINT="#00B4FF"
SIZE="$(wc -c < "$IPA" | tr -d '[:space:]')"
DATE="$(date -u +%Y-%m-%d)"

NOTES_JSON="$(
  LC_ALL=C awk '
    function esc(s,   out, i, c) {
      out = ""
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if      (c == "\\") out = out "\\\\"
        else if (c == "\"") out = out "\\\""
        else if (c == "\t") out = out "\\t"
        else if (c == "\r") out = out "\\r"
        else                out = out c
      }
      return out
    }
    BEGIN { printf "\"" }
    { printf "%s%s", (NR > 1 ? "\\n" : ""), esc($0) }
    END { printf "\"" }
  ' "$NOTES"
)"

cat <<JSON
{
  "name": "$APP_NAME",
  "subtitle": "酷狗概念版 iOS 26 液态玻璃客户端 · Liquid Glass Music Client",
  "description": "$APP_NAME 是基于开源项目 Coda 二次开发的原生 iOS 26 液态玻璃酷狗概念版音乐客户端，支持扫码登录、凭证导入、云盘、歌词、锁屏歌词与每日概念版 VIP 自动领取。iOS IPA 未签名，需通过 SideStore / AltStore 等侧载签名工具安装。",
  "iconURL": "$ICON_URL",
  "website": "https://github.com/$REPO",
  "sourceURL": "$SOURCE_URL",
  "tintColor": "$TINT",
  "featuredApps": ["$BUNDLE_ID"],
  "apps": [
    {
      "name": "$APP_NAME",
      "bundleIdentifier": "$BUNDLE_ID",
      "developerName": "$DEVELOPER_NAME",
      "subtitle": "酷狗概念版 iOS 26 液态玻璃客户端",
      "localizedDescription": "原生 iOS 26 液态玻璃酷狗概念版客户端，支持扫码登录、凭证导入、无损音质、逐字歌词、锁屏歌词与离线下载。安装前需通过 SideStore 等签名工具签名。",
      "iconURL": "$ICON_URL",
      "tintColor": "$TINT",
      "category": "entertainment",
      "versions": [
        {
          "version": "$VERSION",
          "buildVersion": "$BUILD_NUMBER",
          "marketingVersion": "$VERSION",
          "date": "$DATE",
          "localizedDescription": $NOTES_JSON,
          "downloadURL": "$DOWNLOAD_URL",
          "size": $SIZE,
          "minOSVersion": "$MIN_OS"
        }
      ],
      "appPermissions": {
        "entitlements": [],
        "privacy": {}
      }
    }
  ]
}
JSON
