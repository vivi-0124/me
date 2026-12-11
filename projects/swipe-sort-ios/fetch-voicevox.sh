#!/bin/sh
# VOICEVOX をアプリに組み込むためのファイルを取ってくる（大きいので git には入れない）
#   Vendor/voicevox_core.xcframework, Vendor/voicevox_onnxruntime.xcframework
#   SwipeSort/Voicevox.bundle/0.vvm（四国めたん・ずんだもん・春日部つむぎ・雨晴はう）
#   SwipeSort/Voicevox.bundle/open_jtalk_dic_utf_8-1.11（日本語の辞書）
set -eu
cd "$(dirname "$0")"
CORE=0.17.1
ORT=1.17.3
VVM=0.17.1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir -p Vendor SwipeSort/Voicevox.bundle
if [ ! -d Vendor/voicevox_core.xcframework ]; then
  gh release download "$CORE" -R VOICEVOX/voicevox_core -p "voicevox_core-xcframework-$CORE.zip" -D "$tmp"
  unzip -q "$tmp/voicevox_core-xcframework-$CORE.zip" -d Vendor
  # Mac 用は使わないので外す（Info.plist からも消す）
  rm -rf Vendor/voicevox_core.xcframework/macos-*
  python3 -c 'import plistlib,sys; p=sys.argv[1]; d=plistlib.load(open(p,"rb")); d["AvailableLibraries"]=[l for l in d["AvailableLibraries"] if l["SupportedPlatform"]!="macos"]; plistlib.dump(d,open(p,"wb"))' Vendor/voicevox_core.xcframework/Info.plist
fi
if [ ! -d Vendor/voicevox_onnxruntime.xcframework ]; then
  gh release download "voicevox_onnxruntime-$ORT" -R VOICEVOX/onnxruntime-builder -p "voicevox_onnxruntime-ios-xcframework-$ORT.zip" -D "$tmp"
  unzip -q "$tmp/voicevox_onnxruntime-ios-xcframework-$ORT.zip" -d Vendor
fi
if [ ! -f SwipeSort/Voicevox.bundle/0.vvm ]; then
  gh release download "$VVM" -R VOICEVOX/voicevox_vvm -p 0.vvm -p TERMS.txt -D SwipeSort/Voicevox.bundle
fi
if [ ! -d SwipeSort/Voicevox.bundle/open_jtalk_dic_utf_8-1.11 ]; then
  curl -fsSL -o "$tmp/dic.tar.gz" https://github.com/r9y9/open_jtalk/releases/download/v1.11.1/open_jtalk_dic_utf_8-1.11.tar.gz
  tar -xzf "$tmp/dic.tar.gz" -C SwipeSort/Voicevox.bundle
fi
# 公式の Info.plist の CFBundleIdentifier に _ が入っていて Xcode に弾かれるので、- に直す
for plist in Vendor/*.xcframework/*/*.framework/Info.plist; do
  id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$plist")
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $(echo "$id" | tr '_' '-')" "$plist"
done
echo "done"
du -sh Vendor/* SwipeSort/Voicevox.bundle
