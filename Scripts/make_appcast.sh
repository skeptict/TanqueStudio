#!/usr/bin/env bash
# Writes the Sparkle appcast for one release: a single <item> for the notarized,
# stapled zip that notarize.sh produced, with the release notes embedded as markdown.
#
# Usage: bash Scripts/make_appcast.sh X.Y.Z [--notes FILE] [--download-url URL] [--out FILE]
#
#   --notes         default Docs/release-notes-X.Y.Z.md
#   --download-url  default https://github.com/skeptict/TanqueStudio/releases/download/vX.Y.Z/TanqueStudio-X.Y.Z.zip
#   --out           default Archives/appcast/X.Y.Z/appcast.xml
#
# The file must be uploaded to the release as exactly `appcast.xml`: the app's
# SUFeedURL is .../releases/latest/download/appcast.xml.
#
# Signing uses the EdDSA private key in the login Keychain (created once with
# Sparkle's generate_keys). Run outside Claude's sandbox, like notarize.sh.
#
# Not used for test builds (X.Y.Z.1) except with --download-url pointing at a local
# test feed — test builds never publish an appcast.

set -euo pipefail

VERSION="${1:?Usage: $0 <version> [--notes FILE] [--download-url URL] [--out FILE]}"
shift
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DISPLAY_NAME="Tanque Studio"
ZIP_PATH="${PROJECT_DIR}/Archives/TanqueStudio-${VERSION}.zip"
NOTES="${PROJECT_DIR}/Docs/release-notes-${VERSION}.md"
DOWNLOAD_URL="https://github.com/skeptict/TanqueStudio/releases/download/v${VERSION}/TanqueStudio-${VERSION}.zip"
OUT="${PROJECT_DIR}/Archives/appcast/${VERSION}/appcast.xml"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --notes)        NOTES="$2"; shift 2 ;;
        --download-url) DOWNLOAD_URL="$2"; shift 2 ;;
        --out)          OUT="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

die() { echo "✘ FATAL: $1" >&2; exit 1; }
ok()  { echo "  ✔ $1"; }

# ─── Sparkle tools ────────────────────────────────────────────────────────────
# SPM puts them in the resolved package's artifacts folder. Prefer an explicit
# SPARKLE_BIN, then the project's .build, then Xcode's DerivedData.
find_sign_update() {
    if [[ -n "${SPARKLE_BIN:-}" && -x "${SPARKLE_BIN}/sign_update" ]]; then
        echo "${SPARKLE_BIN}/sign_update"; return
    fi
    local candidate
    for candidate in \
        "${PROJECT_DIR}/.build/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update" \
        "${HOME}"/Library/Developer/Xcode/DerivedData/TanqueStudio-*/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update; do
        [[ -x "${candidate}" ]] && { echo "${candidate}"; return; }
    done
}
SIGN_UPDATE="$(find_sign_update || true)"
[[ -n "${SIGN_UPDATE}" ]] || die "sign_update not found. Resolve packages first:
  xcodebuild -resolvePackageDependencies -project TanqueStudio.xcodeproj -scheme TanqueStudio -derivedDataPath .build
or set SPARKLE_BIN to Sparkle's bin folder."

# ─── Inputs ───────────────────────────────────────────────────────────────────
[[ -f "${ZIP_PATH}" ]] || die "Release zip not found: ${ZIP_PATH} (run notarize.sh first)"
[[ -f "${NOTES}" ]]    || die "Release notes not found: ${NOTES}"
grep -qF ']]>' "${NOTES}" && die "Release notes contain ']]>', which would end the CDATA block early."

# Read the version facts from the app inside the zip — the bytes being shipped —
# rather than from the project, which may have moved on.
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
unzip -p "${ZIP_PATH}" "${APP_DISPLAY_NAME}.app/Contents/Info.plist" > "${WORK}/Info.plist" \
    || die "Could not read ${APP_DISPLAY_NAME}.app/Contents/Info.plist from ${ZIP_PATH}"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "${WORK}/Info.plist"; }
SHORT_VERSION="$(plist CFBundleShortVersionString)"
BUILD="$(plist CFBundleVersion)"
MIN_OS="$(plist LSMinimumSystemVersion)"
FEED_URL="$(plist SUFeedURL)"
[[ "${SHORT_VERSION}" == "${VERSION}" ]] || die "Zip holds version ${SHORT_VERSION}, expected ${VERSION}."
# Sparkle wants a three-part minimum version.
[[ "${MIN_OS}" =~ ^[0-9]+\.[0-9]+$ ]] && MIN_OS="${MIN_OS}.0"
ok "Zip: ${SHORT_VERSION} (build ${BUILD}), macOS ${MIN_OS}+, feed ${FEED_URL}"

# ─── Sign ─────────────────────────────────────────────────────────────────────
SIG_OUT="$("${SIGN_UPDATE}" "${ZIP_PATH}")"
SIGNATURE="$(echo "${SIG_OUT}" | sed -nE 's/.*sparkle:edSignature="([^"]+)".*/\1/p')"
LENGTH="$(echo "${SIG_OUT}" | sed -nE 's/.*length="([0-9]+)".*/\1/p')"
[[ -n "${SIGNATURE}" && -n "${LENGTH}" ]] || die "Could not parse sign_update output: ${SIG_OUT}"
[[ "${LENGTH}" == "$(stat -f%z "${ZIP_PATH}")" ]] || die "Signed length ${LENGTH} ≠ zip size."
"${SIGN_UPDATE}" --verify "${ZIP_PATH}" "${SIGNATURE}" >/dev/null || die "Signature did not verify."
ok "EdDSA signature verified (length ${LENGTH})"

# ─── Write ────────────────────────────────────────────────────────────────────
PUB_DATE="$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")"
mkdir -p "$(dirname "${OUT}")"
{
    cat <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel>
        <title>Tanque Studio</title>
        <item>
            <title>Version ${SHORT_VERSION}</title>
            <pubDate>${PUB_DATE}</pubDate>
            <sparkle:version>${BUILD}</sparkle:version>
            <sparkle:shortVersionString>${SHORT_VERSION}</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>${MIN_OS}</sparkle:minimumSystemVersion>
            <description sparkle:format="markdown"><![CDATA[
XML
    cat "${NOTES}"
    cat <<XML
]]></description>
            <enclosure url="${DOWNLOAD_URL}" type="application/octet-stream" sparkle:edSignature="${SIGNATURE}" length="${LENGTH}"/>
        </item>
    </channel>
</rss>
XML
} > "${OUT}"
xmllint --noout "${OUT}" || die "Generated appcast is not well-formed XML."
ok "Appcast: ${OUT}"
echo "  Upload it to the release as appcast.xml alongside $(basename "${ZIP_PATH}")."
