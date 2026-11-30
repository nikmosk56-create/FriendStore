#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
build_dir="$PWD/build"
mkdir -p "$build_dir"
run_dir=$(mktemp -d "$build_dir/run.XXXXXX")

xcodebuild -version
xcodegen --version
xcodegen generate --spec project.yml

simulator_id=${SIMULATOR_UDID:-}
if [[ -z "$simulator_id" ]]; then
    sdk_version=$(xcrun --sdk iphonesimulator --show-sdk-version)
    runtime="com.apple.CoreSimulator.SimRuntime.iOS-${sdk_version//./-}"
    xcrun simctl list devices available --json > "$run_dir/devices.json"
    simulator_id=$(jq -er --arg runtime "$runtime" '
        [.devices[$runtime][]? | select(.isAvailable and (.name | startswith("iPhone")))]
        | first.udid // error("Нет доступного iPhone для " + $runtime)
    ' "$run_dir/devices.json")
fi

project=(-project FriendStoreCore.xcodeproj -scheme FriendStoreCore -derivedDataPath "$build_dir/DerivedData")
result="$run_dir/Tests.xcresult"
xcodebuild "${project[@]}" -configuration Debug -destination "platform=iOS Simulator,id=$simulator_id" \
    -parallel-testing-enabled NO -resultBundlePath "$result" test
xcrun xcresulttool get test-results summary --path "$result" > "$run_dir/tests.json"
jq -e '.result == "Passed" and .passedTests > 0 and .failedTests == 0' "$run_dir/tests.json" >/dev/null
jq '{result, passedTests, failedTests, skippedTests}' "$run_dir/tests.json"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    jq -r '"XCTest на симуляторе iPhone — пройдено \(.passedTests), ошибок \(.failedTests), пропущено \(.skippedTests)."' \
        "$run_dir/tests.json" >> "$GITHUB_STEP_SUMMARY"
fi

xcodebuild "${project[@]}" -configuration Release -destination 'generic/platform=iOS' \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build

app="$build_dir/DerivedData/Build/Products/Release-iphoneos/FriendStoreCore.app"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Info.plist")
platform=$(plutil -extract CFBundleSupportedPlatforms.0 raw -o - "$app/Info.plist")
[[ "$platform" == iPhoneOS && -x "$app/FriendStoreCore" ]]
[[ ! -e "$app/embedded.mobileprovision" && ! -e "$app/_CodeSignature" ]]
metadata=$(find "$app" -type f -name extract.actionsdata -size +0c -print)
if [[ -z "$metadata" ]]; then
    echo "Сборка не содержит метаданных App Intents." >&2
    exit 1
fi

mkdir "$run_dir/Payload"
ditto "$app" "$run_dir/Payload/FriendStoreCore.app"
ipa="FriendStoreCore-$version.ipa"
(cd "$run_dir" && /usr/bin/zip -q -r -y "$ipa" Payload)
unzip -tq "$run_dir/$ipa"
mv -f "$run_dir/$ipa" "$build_dir/$ipa"
printf 'IPA: %s\n' "$build_dir/$ipa"
