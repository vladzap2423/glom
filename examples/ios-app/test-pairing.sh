#!/bin/bash
# Run only against a simulator, with a disposable bundle ID and no account.
set -euo pipefail
cd "$(dirname "$0")"
sim=${1:?Pass a booted iOS simulator UDID}
[[ "$sim" =~ ^[0-9A-Fa-f-]{36}$ ]] || exit 2
id="io.pingvela.lab.tests.$(uuidgen)"
d=$(mktemp -d)
cleanup() {
    xcrun simctl uninstall "$sim" "$id" >/dev/null 2>&1 || true
    rm -rf "$d"
}
trap cleanup EXIT
cp -R Lab.xcconfig Sources SDK UITests PingVelaLab.xcodeproj "$d/"
cd "$d"
echo "PRODUCT_BUNDLE_IDENTIFIER = $id" >> Lab.xcconfig
python3 - <<'PY'
from pathlib import Path
p=Path('PingVelaLab.xcodeproj/project.pbxproj')
s=p.read_text().replace('targets = (A00000000000000000000006);','targets = (A00000000000000000000006,B00000000000000000000001);').replace('children = (A00000000000000000000009,','children = (B00000000000000000000002,A00000000000000000000009,').replace('children = (A00000000000000000000011);','children = (A00000000000000000000011,B00000000000000000000003);')
s=s.replace('objects = {','''objects = {
B00000000000000000000001 = {isa = PBXNativeTarget; buildConfigurationList = B00000000000000000000004; buildPhases = (B00000000000000000000005); buildRules = (); dependencies = (B00000000000000000000006); fileSystemSynchronizedGroups = (B00000000000000000000002); name = PairingTests; productName = PairingTests; productReference = B00000000000000000000003; productType = "com.apple.product-type.bundle.ui-testing"; };
B00000000000000000000002 = {isa = PBXFileSystemSynchronizedRootGroup; path = UITests; sourceTree = "<group>"; };
B00000000000000000000003 = {isa = PBXFileReference; explicitFileType = wrapper.cfbundle; path = PairingTests.xctest; sourceTree = BUILT_PRODUCTS_DIR; };
B00000000000000000000004 = {isa = XCConfigurationList; buildConfigurations = (B00000000000000000000007); defaultConfigurationIsVisible = 0; defaultConfigurationName = Debug; };
B00000000000000000000005 = {isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0; };
B00000000000000000000006 = {isa = PBXTargetDependency; target = A00000000000000000000006; };
B00000000000000000000007 = {isa = XCBuildConfiguration; name = Debug; buildSettings = { SWIFT_VERSION = 5.0; GENERATE_INFOPLIST_FILE = YES; PRODUCT_NAME = PairingTests; PRODUCT_BUNDLE_IDENTIFIER = io.pingvela.lab.tests; TEST_TARGET_NAME = PingVelaLab; TARGETED_DEVICE_FAMILY = 1; }; };
''')
p.write_text(s)
folder=p.parent/'xcshareddata/xcschemes'
folder.mkdir(exist_ok=True,parents=True)
app='<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="A00000000000000000000006" BuildableName="PingVelaLab.app" BlueprintName="PingVelaLab" ReferencedContainer="container:PingVelaLab.xcodeproj"/>'
test='<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="B00000000000000000000001" BuildableName="PairingTests.xctest" BlueprintName="PairingTests" ReferencedContainer="container:PingVelaLab.xcodeproj"/>'
(folder/'PingVelaLab.xcscheme').write_text(f'<Scheme version="1.7"><BuildAction buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES">{app}</BuildActionEntry><BuildActionEntry buildForTesting="YES">{test}</BuildActionEntry></BuildActionEntries></BuildAction><TestAction buildConfiguration="Debug"><Testables><TestableReference skipped="NO">{test}</TestableReference></Testables></TestAction><LaunchAction buildConfiguration="Debug"><BuildableProductRunnable runnableDebuggingMode="0">{app}</BuildableProductRunnable></LaunchAction></Scheme>')
PY
test_filter=(-only-testing:PairingTests/Pairing/testCodes)
if [[ "${PV_HANDOFF:-0}" == 1 ]]; then
    test_filter=(-only-testing:PairingTests/LoginHandoff)
    echo "SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG" >> Lab.xcconfig
elif [[ "${PV_OFFLINE:-0}" == 1 ]]; then
    test_filter=(-only-testing:PairingTests/Pairing/testOfflineProfiles -only-testing:PairingTests/InboxFlows)
    echo "SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG" >> Lab.xcconfig
fi
xcodebuild -project PingVelaLab.xcodeproj -scheme PingVelaLab -destination "platform=iOS Simulator,id=$sim" -derivedDataPath "$d/check" -parallel-testing-enabled NO -disableAutomaticPackageResolution "${test_filter[@]}" ONLY_ACTIVE_ARCH=YES ARCHS="$(uname -m)" test > "$d/test.log" 2>&1 || { grep -E 'error:|failed' "$d/test.log" |cut -c1-220|tail -8; exit 1; }
grep -E 'Test Case .*passed|Executed [0-9]+ tests?|TEST SUCCEEDED' "$d/test.log" |tail -10
