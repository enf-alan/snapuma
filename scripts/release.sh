#!/bin/bash
# Publishes the version in VERSION: builds, signs, writes the update feed and makes the GitHub release.
# Every installed Snapuma picks it up by itself. Usage: scripts/release.sh   (DRY=1 builds everything but publishes nothing)
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/signing-env.sh
v=$(cat VERSION); tag="v$v"
[ -f "$KEYCHAIN" ] || { echo "Run scripts/setup-signing.sh first. A release without the certificate would make everyone lose the Screen Recording permission."; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first."; exit 1; }
[ "$(git rev-parse HEAD)" = "$(git rev-parse '@{u}' 2>/dev/null || true)" ] || [ "${DRY:-0}" = 1 ] || { echo "Push first."; exit 1; }
notes=$(awk -v v="$v" '$0 ~ "^## "v"( |$)" {on=1; next} /^## / {on=0} on' CHANGELOG.md | sed '/./,$!d')
[ -n "$notes" ] || { echo "CHANGELOG.md has no section for $v."; exit 1; }
scripts/check.sh
UNIVERSAL=1 scripts/bundle.sh
zip="dist/Snapuma-$v.zip"; rm -f dist/*.zip dist/appcast.xml
ditto -c -k --keepParent dist/Snapuma.app "$zip"
key=$(mktemp -u); trap 'rm -f "$key"' EXIT
(umask 077; "$SPARKLE/generate_keys" --account snapuma -x "$key" >/dev/null)
sig=$("$SPARKLE/sign_update" --ed-key-file "$key" "$zip"); rm -f "$key"
build=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' dist/Snapuma.app/Contents/Info.plist)
html=$(python3 - "$notes" <<'P'
import html,sys
out=[]
for l in sys.argv[1].splitlines():
    l=l.strip()
    if l.startswith("- "): out.append("<li>"+html.escape(l[2:])+"</li>")
    elif l: out.append("<p>"+html.escape(l)+"</p>")
print("<ul>"+"".join(out)+"</ul>" if any(x.startswith("<li>") for x in out) else "".join(out))
P
)
cat > dist/appcast.xml <<X
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Snapuma</title>
    <item>
      <title>$v</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$v</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <description><![CDATA[$html]]></description>
      <enclosure url="https://github.com/enf-alan/snapuma/releases/download/$tag/Snapuma-$v.zip" type="application/octet-stream" $sig/>
    </item>
  </channel>
</rss>
X
xmllint --noout dist/appcast.xml
[ "${DRY:-0}" = 1 ] && { echo "Dry run: dist/ is ready, nothing published."; exit 0; }
gh release create "$tag" "$zip" dist/appcast.xml --title "Snapuma $v" --notes "$notes" --target "$(git rev-parse HEAD)"
