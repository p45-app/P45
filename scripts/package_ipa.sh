#!/bin/bash
# Build a device IPA on the user's Mac. AltStore/SideStore supplies Apple signing.
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "$(uname -s)" != "Darwin" ]]; then
    printf '%s\n' 'Dette skriptet må kjøres på Mac med Xcode installert.' >&2
    exit 1
fi

if ! xcrun --find xcodebuild >/dev/null 2>&1; then
    printf '%s\n' 'Åpne Xcode og fullfør førstegangsoppsettet før du prøver igjen.' >&2
    exit 1
fi

build_root="${P45_IPA_BUILD_DIR:-${project_root}/build-ipa}"
mkdir -p "$build_root"

# No Apple Account or signing credential is needed for this build.
# P45 uses App Intents for widget buttons, but defines no App Shortcuts phrases.
# Skip the optional Siri flexible-matching training step (AppIntentsSSUTraining).
# Keep App Intents metadata extraction enabled for widget configuration/actions.
xcodebuild -project "$project_root/OpenBlue.xcodeproj" \
    -scheme OpenBlue -configuration Release \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$build_root/DerivedData" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    APP_SHORTCUTS_ENABLE_FLEXIBLE_MATCHING=NO build

app_path="$build_root/DerivedData/Build/Products/Release-iphoneos/OpenBlue.app"
if [[ ! -f "$app_path/Info.plist" ]]; then
    printf '%s\n' 'Xcode opprettet ikke forventet OpenBlue.app. Se byggmeldingen ovenfor.' >&2
    exit 1
fi

package_dir="$(mktemp -d "${TMPDIR:-/tmp}/p45-ipa.XXXXXX")"
trap 'rm -rf "$package_dir"' EXIT
mkdir -p "$package_dir/Payload"
/usr/bin/ditto "$app_path" "$package_dir/Payload/OpenBlue.app"

# Keep the widget embedded. A local ad-hoc signature carries the requested App
# Group into the IPA so AltStore can provision/rewrite it for this Apple Account.
# This is not an Apple development/distribution signature and uses no credentials.
copied_app="$package_dir/Payload/OpenBlue.app"
widget="$copied_app/PlugIns/P45Widgets.appex"
if [[ ! -f "$widget/Info.plist" ]]; then
    printf '%s\n' 'Widgeten mangler i bygget. Bygg OpenBlue-skjemaet med P45Widgets inkludert.' >&2
    exit 1
fi
group_id="$(/usr/libexec/PlistBuddy -c 'Print :P45WidgetGroup' "$copied_app/Info.plist")"
widget_group="$(/usr/libexec/PlistBuddy -c 'Print :P45WidgetGroup' "$widget/Info.plist")"
if [[ ! "$group_id" =~ ^group\.[A-Za-z0-9.-]+$ ]] || [[ "$group_id" != "$widget_group" ]]; then
    printf '%s\n' 'App og widget må ha samme gyldige P45_WIDGET_GROUP i prosjektet.' >&2
    exit 1
fi
entitlements="$package_dir/WidgetSharing.plist"
/usr/libexec/PlistBuddy -c 'Add :com.apple.security.application-groups array' "$entitlements"
/usr/libexec/PlistBuddy -c "Add :com.apple.security.application-groups:0 string $group_id" "$entitlements"
/usr/bin/codesign --force --sign - --entitlements "$entitlements" "$widget"
/usr/bin/codesign --force --sign - --entitlements "$entitlements" "$copied_app"
/usr/bin/codesign --verify --deep --strict "$copied_app"
/usr/bin/ditto -c -k --norsrc --keepParent "$package_dir/Payload" "$build_root/P45.ipa"

printf '\n%s\n' "Ferdig: $build_root/P45.ipa"
printf '%s\n' 'Denne IPA-filen signeres og installeres gjennom AltStore eller SideStore.'
