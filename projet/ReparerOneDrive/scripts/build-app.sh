#!/bin/bash
# Compile « Réparer OneDrive » en version universelle (Intel + Apple), lance l'autotest,
# assemble le .app et le pose dans /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="Réparer OneDrive"
EXE="ReparerOneDrive"
OUT=".build/app/$NAME.app"

for arch in x86_64 arm64; do
  echo "Compilation ${arch}…"
  swift build -c release --triple "$arch-apple-macosx13.0" --scratch-path ".build/$arch"
done

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
lipo -create ".build/x86_64/release/$EXE" ".build/arm64/release/$EXE" -output "$OUT/Contents/MacOS/$EXE"
# Le compilateur laisse dans le programme le chemin du dossier de travail (/Users/<nom>/…) : on l'enlève.
strip -S -x "$OUT/Contents/MacOS/$EXE"
if strings -a < "$OUT/Contents/MacOS/$EXE" | grep -q "/Users/"; then
  echo "ÉCHEC : le programme contient encore un chemin /Users/…"; exit 1
fi
echo "Icône…"
swiftc -O scripts/make-icon.swift -o .build/make-icon
rm -rf .build/AppIcon.iconset && .build/make-icon .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o "$OUT/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$OUT/Contents/Info.plist"
printf 'APPL????' > "$OUT/Contents/PkgInfo"

# L'ancien OneDrive (26.173, 400 Mo) n'est plus dans l'app : elle le télécharge depuis la page
# « installateurs » du dépôt public (voir Installation.swift et publier-public.sh).

echo "Autotest…"
"$OUT/Contents/MacOS/$EXE" --selftest

codesign --force --sign - "$OUT"
codesign --verify "$OUT"
lipo -info "$OUT/Contents/MacOS/$EXE"

rm -rf "/Applications/$NAME.app"
cp -R "$OUT" "/Applications/"
echo "Installé : /Applications/$NAME.app"

# Le zip à la racine du projet suit toujours la dernière version fabriquée.
RACINE="$(cd ../.. && pwd)"
ZIP="$RACINE/$NAME (app).zip"
rm -rf "$RACINE/app/$NAME.app" && mkdir -p "$RACINE/app"
ditto "$OUT" "$RACINE/app/$NAME.app"
rm -f "$ZIP"
ditto -c -k --keepParent "$RACINE/app/$NAME.app" "$ZIP"
echo "Zip refait : $ZIP"
