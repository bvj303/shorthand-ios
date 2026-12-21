#!/usr/bin/env bash
#
# Archives Shorthand and uploads it to TestFlight.
# Adapted from bvj303/vj_test_kitchen_ios.
#
# Put these in the gitignored .env, or export them. Never commit them:
#   ASC_KEY_ID      App Store Connect API key ID (App Manager role)
#   ASC_ISSUER_ID   its issuer ID
#   ASC_KEY_PATH    absolute path to AuthKey_XXXX.p8
#
# Usage:
#   scripts/deploy-testflight.sh               bump the build number, archive, upload
#   scripts/deploy-testflight.sh --no-bump     keep the current build number
#   scripts/deploy-testflight.sh --no-upload   stop after exporting the .ipa
#   scripts/deploy-testflight.sh --check       check prerequisites only
#
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

check_only=false do_upload=true do_bump=true
for arg in "$@"; do
  case "$arg" in
    --check)     check_only=true ;;
    --no-upload) do_upload=false ;;
    --no-bump)   do_bump=false ;;
    -h|--help)   sed -n '3,18s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *)           echo "unknown option '$arg'" >&2; exit 2 ;;
  esac
done

step() { printf '\n▶︎  %s\n' "$1"; }
fail() { echo "error: $1" >&2; exit 1; }
build_number() { sed -nE 's/^ *CURRENT_PROJECT_VERSION: "([0-9]+)"$/\1/p' project.yml; }

step "Checking prerequisites"
if [[ -f .env ]]; then set -a; source .env; set +a; fi
command -v xcodegen >/dev/null || fail "xcodegen not found: brew install xcodegen"
sdk="$(xcrun --sdk iphoneos --show-sdk-version)"
[[ "$(printf '27.1\n%s\n' "$sdk" | sort -V | head -1)" == 27.1 ]] || fail "needs the iOS 27.1 SDK or later, found $sdk"
[[ "$(build_number)" =~ ^[0-9]+$ ]] || fail "no build number in project.yml"
: "${ASC_KEY_ID:?not set, see the top of this script}"
: "${ASC_ISSUER_ID:?not set, see the top of this script}"
: "${ASC_KEY_PATH:?not set, see the top of this script}"
[[ -f "$ASC_KEY_PATH" ]] || fail "ASC_KEY_PATH doesn't point to a file"
echo "   ready: build $(build_number), iOS $sdk SDK"
$check_only && exit 0

if $do_bump; then
  next=$(( $(build_number) + 1 ))
  step "Bumping the build number to $next"
  sed -i '' -E "s/^( *CURRENT_PROJECT_VERSION: )\"[0-9]+\"$/\1\"$next\"/" project.yml
fi
xcodegen generate -q

out=build/testflight
rm -rf "$out"
mkdir -p "$out"
auth=(-allowProvisioningUpdates -authenticationKeyPath "$ASC_KEY_PATH"
      -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")

step "Archiving build $(build_number)"
xcodebuild archive -quiet -project Shorthand.xcodeproj -scheme Shorthand -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$out/Shorthand.xcarchive" "${auth[@]}"

step "Exporting the signed .ipa"
xcodebuild -exportArchive -quiet -archivePath "$out/Shorthand.xcarchive" -exportPath "$out/export" \
  -exportOptionsPlist Config/ExportOptions.plist "${auth[@]}"
ipa="$(find "$out/export" -maxdepth 1 -name '*.ipa' | head -1)"
[[ -n "$ipa" ]] || fail "no .ipa in $out/export"
echo "   $ipa"
$do_upload || exit 0

step "Uploading to TestFlight"
xcrun altool --upload-app --type ios --file "$ipa" \
  --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" --p8-file-path "$ASC_KEY_PATH"
step "Uploaded build $(build_number). Commit project.yml so the number isn't reused."
