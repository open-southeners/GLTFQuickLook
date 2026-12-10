#!/usr/bin/env bash
# Signs GLTFQuickLook.app with a Developer ID Application certificate (hardened runtime,
# secure timestamp), packs it into a disk image, signs the disk image, has Apple
# notarize it and staples the ticket to it. The disk image is what gets released.
#
#   scripts/sign-and-notarize.sh <path/to/GLTFQuickLook.app> <output.dmg>
#
# Signing goes inside out: the embedded frameworks, then each Quick Look extension with
# its own (sandbox) entitlements, then the app with its own.
#
# Environment:
#   SIGN_IDENTITY     Signing identity; default "Developer ID Application".
#                     "-" signs ad hoc, to check the script locally (needs SKIP_NOTARIZE=1).
#   SIGN_KEYCHAIN     Keychain holding it (CI uses a temporary one); optional.
#   Notarization credentials, one of:
#     APPLE_NOTARY_KEY_BASE64 + APPLE_NOTARY_KEY_ID + APPLE_NOTARY_ISSUER_ID
#                       an App Store Connect API key: the base64 of its .p8 file,
#                       its key ID and its issuer ID (CI)
#     NOTARY_PROFILE                              a `notarytool store-credentials` profile
#   SKIP_NOTARIZE=1   Only sign and build the disk image (for checking locally).
set -euo pipefail

APP="${1:?usage: sign-and-notarize.sh <GLTFQuickLook.app> <output.dmg>}"
DMG="${2:?usage: sign-and-notarize.sh <GLTFQuickLook.app> <output.dmg>}"
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
VOLNAME="GLTFQuickLook"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_ENTITLEMENTS="${ROOT}/App/GLTFQuickLook.entitlements"
PREVIEW_ENTITLEMENTS="${ROOT}/PreviewExtension/GLTFQuickLookExtension.entitlements"
THUMBNAIL_ENTITLEMENTS="${ROOT}/ThumbnailExtension/GLTFQuickLookThumbnail.entitlements"

keychain_args=()
if [[ -n "${SIGN_KEYCHAIN:-}" ]]; then
  keychain_args=(--keychain "${SIGN_KEYCHAIN}")
fi

# Ad-hoc signatures can't carry a secure timestamp, nor be notarized.
timestamp=(--timestamp)
if [[ "${IDENTITY}" == "-" ]]; then
  if [[ "${SKIP_NOTARIZE:-}" != "1" ]]; then
    echo "error: an ad-hoc signature can't be notarized; set SKIP_NOTARIZE=1" >&2
    exit 1
  fi
  timestamp=(--timestamp=none)
fi

sign() {
  codesign --force --options runtime "${timestamp[@]}" "$@" \
    --sign "${IDENTITY}" ${keychain_args[@]+"${keychain_args[@]}"}
}

echo "Signing ${APP} as \"${IDENTITY}\""

# Frameworks and loose dylibs first, wherever they are (GLTFKit2 lives in the app's
# Frameworks folder; an extension may carry its own). -depth lists nested ones first.
while IFS= read -r -d '' item; do
  echo "  ${item#"${APP}/"}"
  sign "${item}"
done < <(find "${APP}" -depth \( -name "*.framework" -o -name "*.dylib" \) -print0)

# Each extension with its own entitlements. An unknown extension fails the build
# rather than going out signed without the sandbox it needs.
while IFS= read -r -d '' appex; do
  case "$(basename "${appex}")" in
    GLTFQuickLookExtension.appex) entitlements="${PREVIEW_ENTITLEMENTS}" ;;
    GLTFQuickLookThumbnail.appex) entitlements="${THUMBNAIL_ENTITLEMENTS}" ;;
    *)
      echo "error: no entitlements known for ${appex}; add it to scripts/sign-and-notarize.sh" >&2
      exit 1
      ;;
  esac
  echo "  ${appex#"${APP}/"}"
  sign --entitlements "${entitlements}" "${appex}"
done < <(find "${APP}/Contents/PlugIns" -maxdepth 1 -name "*.appex" -print0)

echo "  $(basename "${APP}")"
sign --entitlements "${APP_ENTITLEMENTS}" "${APP}"
codesign --verify --strict --deep --verbose=2 "${APP}"

# The disk image holds the app and a link to /Applications to drag it onto.
STAGING="$(mktemp -d)"
trap 'rm -rf "${STAGING}"' EXIT
ditto "${APP}" "${STAGING}/$(basename "${APP}")"
ln -s /Applications "${STAGING}/Applications"
rm -f "${DMG}"
hdiutil create -volname "${VOLNAME}" -srcfolder "${STAGING}" -ov -format UDZO "${DMG}"
echo "Signing ${DMG}"
codesign --force "${timestamp[@]}" --sign "${IDENTITY}" ${keychain_args[@]+"${keychain_args[@]}"} "${DMG}"
codesign --verify --verbose=2 "${DMG}"

if [[ "${SKIP_NOTARIZE:-}" == "1" ]]; then
  echo "Signed only (SKIP_NOTARIZE=1): ${DMG}"
  exit 0
fi

if [[ -n "${APPLE_NOTARY_KEY_BASE64:-}" ]]; then
  KEY_DIR="$(mktemp -d)"
  trap 'rm -rf "${STAGING}" "${KEY_DIR}"' EXIT
  (umask 077 && printf '%s' "${APPLE_NOTARY_KEY_BASE64}" | base64 --decode > "${KEY_DIR}/AuthKey.p8")
  credentials=(--key "${KEY_DIR}/AuthKey.p8" --key-id "${APPLE_NOTARY_KEY_ID:?}" --issuer "${APPLE_NOTARY_ISSUER_ID:?}")
elif [[ -n "${NOTARY_PROFILE:-}" ]]; then
  credentials=(--keychain-profile "${NOTARY_PROFILE}")
else
  echo "error: set APPLE_NOTARY_KEY_BASE64/APPLE_NOTARY_KEY_ID/APPLE_NOTARY_ISSUER_ID or NOTARY_PROFILE to notarize" >&2
  exit 1
fi

echo "Submitting ${DMG} for notarization"
RESULT="$(xcrun notarytool submit "${DMG}" "${credentials[@]}" --wait --output-format json)"
echo "${RESULT}"
STATUS="$(/usr/bin/plutil -extract status raw - <<<"${RESULT}" 2>/dev/null || echo unknown)"
if [[ "${STATUS}" != "Accepted" ]]; then
  ID="$(/usr/bin/plutil -extract id raw - <<<"${RESULT}" 2>/dev/null || true)"
  [[ -n "${ID}" ]] && xcrun notarytool log "${ID}" "${credentials[@]}" || true
  echo "error: notarization finished as ${STATUS}" >&2
  exit 1
fi

# The ticket covers the disk image and the app inside it; it is stapled to the image.
xcrun stapler staple "${DMG}"
xcrun stapler validate "${DMG}"
spctl --assess --type open --context context:primary-signature --verbose=2 "${DMG}"

# Gatekeeper's verdict on the app as users get it, from the mounted image.
MOUNT="$(mktemp -d)"
hdiutil attach -nobrowse -readonly -mountpoint "${MOUNT}" "${DMG}" > /dev/null
trap 'hdiutil detach "${MOUNT}" -quiet || true; rm -rf "${STAGING}" "${KEY_DIR:-}"' EXIT
spctl --assess --type execute --verbose=2 "${MOUNT}/$(basename "${APP}")"

echo "Signed and notarized: ${DMG}"
