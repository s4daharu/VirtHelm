# Scheduled Android threshold sample validity

VirtHelm 0.1.176 applies the resource checks from
[foreground alerts](218-fix-foreground-threshold-samples.md) to scheduled
Android checks. Node CPU must come from an online node. Guest CPU must
come from a running non-template workload with a unique VMID in the
visible inventory. Duplicate VMID rows cannot supply CPU evidence, even
if one is on a different node or has no CPU value. Disabled or inactive
storage does not contribute a usage sample.

An unusable sample leaves existing alerts unresolved and breaks a run of
samples used to confirm a new alert. It does not make an incomplete
scheduled check look successful. The change leaves request paths,
permissions, credentials, schedule settings and notification privacy
unchanged.

The sample policy is plain Kotlin and can be checked without Android or
a server. From the repo root with Kotlin and Java 17 or newer:

```sh
out="$(mktemp -d)"
kotlinc -jvm-target 17 -include-runtime -d "$out/fixtures.jar" \
  scripts/android/ScheduledThresholdSamples.kt \
  scripts/tests/kotlin/ScheduledThresholdSamplesTest.kt
java -jar "$out/fixtures.jar"
```

The fixtures cover node and guest state, duplicated VMIDs, invalid
numbers, and inactive or disabled storage. Generated-runner checks
verify the Android worker uses the same Kotlin policy. Real WorkManager
execution, device lifecycle, permissions and live PVE reads remain
unverified.
