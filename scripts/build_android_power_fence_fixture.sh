#!/usr/bin/env bash
# Offline compile/sign/verify only. This script never looks for a device.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ $# != 3 ]]; then
  printf '%s\n' 'Usage: bash scripts/build_android_power_fence_fixture.sh <installed-sdk> <installed-gradle-distribution> <new-output.apk>' >&2
  exit 1
fi
sdk="$1"
lib="$2/lib"
output="$3"
fixture_pkg="com.s4daharu.virthelm.fencefixture"
[[ "$output" == *.apk && ! -e "$output" && ! -L "$output" ]]
android="$sdk/platforms/android-36/android.jar"
bt="$sdk/build-tools/36.0.0"
[[ -f "$android" && -x "$bt/d8" && -x "$bt/aapt2" && -x "$bt/zipalign" && -x "$bt/apksigner" ]]
shopt -s nullglob
compilers=("$lib"/kotlin-compiler-embeddable-*.jar)
stdlibs=("$lib"/kotlin-stdlib-[0-9]*.jar)
[[ ${#compilers[@]} == 1 && ${#stdlibs[@]} == 1 ]]
java=java
keytool=keytool
if [[ -n "${JAVA_HOME:-}" ]]; then java="$JAVA_HOME/bin/java"; keytool="$JAVA_HOME/bin/keytool"; fi
work="$(mktemp -d "${TMPDIR:-/tmp}/virthelm-android-fence.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
fixture="$root/scripts/tests/android_power_fence"
mkdir "$work/dex"

"$java" -Xmx384m -XX:MaxMetaspaceSize=256m -cp "$lib/*" \
  org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -jvm-target 17 -no-stdlib -no-reflect \
  -classpath "$android:${stdlibs[0]}" -d "$work/fixture.jar" \
  "$root/scripts/tests/kotlin/PowerFenceContract.kt" \
  "$root/scripts/tests/kotlin/PowerFenceBinding.kt" \
  "$root/scripts/tests/kotlin/PowerFenceCatalog.kt" \
  "$root/scripts/tests/kotlin/CatalogWitnessEnvelope.kt" \
  "$fixture/FenceInstrumentation.kt" "$fixture/AndroidPowerFenceStore.kt" \
  "$fixture/AndroidCatalogCase.kt" "$fixture/AndroidCatalogCases.kt" "$fixture/AndroidCatalogWitness.kt"
"$bt/d8" -JXmx512m --min-api 26 --lib "$android" --output "$work/dex" \
  "$work/fixture.jar" "${stdlibs[0]}"
"$bt/aapt2" link -I "$android" --manifest "$fixture/AndroidManifest.xml" -o "$work/resources.apk"
zip -q -j "$work/resources.apk" "$work"/dex/classes*.dex
"$bt/zipalign" -f 4 "$work/resources.apk" "$work/aligned.apk"

# Test-only isolated APK. No main app signing key or persistent key is used.
"$keytool" -genkeypair -storetype PKCS12 -keystore "$work/fixture.p12" \
  -storepass fixture-only -keypass fixture-only -alias isolated-fixture \
  -dname 'CN=VirtHelm Local Fence Fixture' -keyalg RSA -keysize 2048 -validity 30
"$bt/apksigner" sign --min-sdk-version 26 --ks "$work/fixture.p12" \
  --ks-pass pass:fixture-only --ks-key-alias isolated-fixture \
  --out "$work/signed.apk" "$work/aligned.apk"
"$bt/apksigner" verify --min-sdk-version 26 --verbose "$work/signed.apk"
"$bt/zipalign" -c 4 "$work/signed.apk"
"$bt/aapt2" dump badging "$work/signed.apk" > "$work/badging.txt"
"$bt/aapt2" dump xmltree --file AndroidManifest.xml "$work/signed.apk" > "$work/manifest.txt"
grep -F "package: name='$fixture_pkg'" "$work/badging.txt"
grep -Fx "minSdkVersion:'26'" "$work/badging.txt"
grep -Fx "targetSdkVersion:'36'" "$work/badging.txt"
grep -F "android:targetPackage" "$work/manifest.txt" | grep -F "$fixture_pkg"
grep -F 'FenceInstrumentation' "$work/manifest.txt"
grep -E 'android:testOnly.*=true$' "$work/manifest.txt"
grep -E 'android:allowBackup.*=false$' "$work/manifest.txt"
grep -E 'android:usesCleartextTraffic.*=false$' "$work/manifest.txt"
if grep -E 'E: (uses-permission[^ ]*|activity|activity-alias|service|receiver|provider) ' "$work/manifest.txt"; then
  printf '%s
' 'Unexpected permission or app component in fixture manifest.' >&2
  exit 1
fi
unzip -p "$work/signed.apk" 'classes*.dex' > "$work/compiled.dex"
[[ -s "$work/compiled.dex" ]]
if grep -aEq 'Ljava/util/HexFormat;|Lcom/sun/jna/|Lio/flutter/' "$work/compiled.dex"; then
  printf '%s
' 'Unexpected host-only or Flutter classes in fixture DEX.' >&2
  exit 1
fi
grep -aFq 'Lcom/s4daharu/virthelm/fencefixture/FenceInstrumentation;' "$work/compiled.dex"
grep -aFq 'Lcom/s4daharu/virthelm/fencefixture/AndroidCatalogCases;' "$work/compiled.dex"
grep -aFq 'Lcom/s4daharu/virthelm/fencefixture/AndroidCatalogWitness;' "$work/compiled.dex"
# Shell noclobber also protects a file created after the initial output check.
(set -o noclobber; cat "$work/signed.apk" > "$output")
sha256sum "$output"
