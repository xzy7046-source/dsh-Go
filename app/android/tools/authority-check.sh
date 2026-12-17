#!/usr/bin/env bash
# G3 native-authority test entry: build + JVM checks WITHOUT the Flutter/Gradle app build.
#   ANDROID_HOME  SDK with platforms;android-35 (android.jar)
#   KOTLINC       kotlinc 2.4.0 (product's Kotlin version)
#   JUNIT_DIR     dir holding junit-4.13.2.jar and hamcrest-core-1.3.jar
# Step 1 compiles the pure logic and runs the JUnit class on the JVM.
# Step 2 compiles the Android-dependent files (Keystore signer, local-socket bridge) against
#        android.jar: a compile check only. It does NOT run them (needs a device/emulator).
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"; pkg=app/src
auth="$here/$pkg/debug/kotlin/io/github/ccch1mneyyy/dsh_app/authority"
test="$here/$pkg/test/kotlin/io/github/ccch1mneyyy/dsh_app/authority"
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
cp="$JUNIT_DIR/junit-4.13.2.jar:$JUNIT_DIR/hamcrest-core-1.3.jar"
"$KOTLINC/bin/kotlinc" -nowarn -cp "$cp" -d "$out/jvm" \
  "$auth/AuthorityRecord.kt" "$auth/AuthorityStore.kt" "$auth/AuthorityIssuer.kt" "$auth/AuthorityProtocol.kt" \
  "$test/AuthorityTestEntryTest.kt"
java -cp "$out/jvm:$cp:$("$KOTLINC/bin/kotlinc" -version >/dev/null 2>&1; echo "$KOTLINC/lib/kotlin-stdlib.jar")" org.junit.runner.JUnitCore \
  io.github.ccch1mneyyy.dsh_app.authority.AuthorityTestEntryTest
"$KOTLINC/bin/kotlinc" -nowarn -cp "$ANDROID_HOME/platforms/android-35/android.jar:$out/jvm" -d "$out/android" \
  "$auth/KeystoreSigner.kt" "$auth/AuthorityTestBridge.kt"
# Step 3: the device/emulator suite, compile-check only.
"$KOTLINC/bin/kotlinc" -nowarn -cp "$ANDROID_HOME/platforms/android-35/android.jar:$ANDROID_HOME/platforms/android-35/optional/android.test.base.jar:$ANDROID_HOME/platforms/android-35/optional/android.test.runner.jar:$out/jvm:$out/android:$cp" -d "$out/device" \
  "$here/$pkg/androidTest/kotlin/io/github/ccch1mneyyy/dsh_app/authority/AuthorityDeviceTest.kt"
echo "android compile-check OK (not executed)"
