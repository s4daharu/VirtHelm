#!/usr/bin/env bash
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
shopt -s nullglob

fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ $# -le 1 ]] || fail "Usage: bash scripts/test_scheduled_native.sh [gradle-distribution]"

if [[ $# -eq 1 ]]; then
  dist="$1"
else
  props="$root/app/android/gradle/wrapper/gradle-wrapper.properties"
  [[ -f "$props" ]] || fail "Generate the Android runner before locating Gradle."
  url="$(sed -n 's/^distributionUrl=//p' "$props")"
  if [[ "${url##*/}" =~ ^(gradle-[0-9]+\.[0-9]+(\.[0-9]+)?)-(bin|all)\.zip$ ]]; then
    version="${BASH_REMATCH[1]}"
    archive="${url##*/}"
  else
    fail "The Android wrapper does not name a supported Gradle distribution."
  fi
  dirs=("${GRADLE_USER_HOME:-$HOME/.gradle}/wrapper/dists/${archive%.zip}"/*/"$version")
  [[ ${#dirs[@]} -eq 1 && -d "${dirs[0]}" ]] ||
    fail "Expected one installed $version wrapper distribution. Build the Android APK first."
  dist="${dirs[0]}"
fi

lib="$dist/lib"
compilers=("$lib"/kotlin-compiler-embeddable-*.jar)
stdlibs=("$lib"/kotlin-stdlib-*.jar)
[[ ${#compilers[@]} -eq 1 && ${#stdlibs[@]} -eq 1 && -f "${compilers[0]}" && -f "${stdlibs[0]}" ]] ||
  fail "The installed Gradle distribution must contain one Kotlin compiler and stdlib."
java=java
if [[ -n "${JAVA_HOME:-}" ]]; then
  java="$JAVA_HOME/bin/java"
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/virthelm-native.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT

native="$root/scripts/android"
tests="$root/scripts/tests/kotlin"
"$java" -Xmx384m -XX:MaxMetaspaceSize=256m -cp "$lib/*" \
  org.jetbrains.kotlin.cli.jvm.K2JVMCompiler \
  -jvm-target 17 -no-stdlib -no-reflect -classpath "${stdlibs[0]}" \
  -d "$work/scheduled-fixtures.jar" \
  "$native/HealthWidgetSnapshot.kt" "$tests/HealthWidgetSnapshotTest.kt" \
  "$native/ScheduledTaskIdentities.kt" "$native/ScheduledThresholdSamples.kt" \
  "$tests/ScheduledTaskIdentitiesTest.kt" "$tests/ScheduledThresholdSamplesTest.kt"

for test in ScheduledTaskIdentitiesTest ScheduledThresholdSamplesTest HealthWidgetSnapshotTest; do
  "$java" -Xmx128m -cp "$work/scheduled-fixtures.jar:${stdlibs[0]}" \
    "com.s4daharu.virthelm.${test}Kt"
done
