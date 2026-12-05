#!/bin/sh
# Gradle settings for Android builds on GitHub's runners. The user Gradle home
# takes precedence over android/gradle.properties, whose 1.5 GB heap is meant
# for building on a developer's computer.
set -eu

gradle_home="${GRADLE_USER_HOME:-$HOME/.gradle}"
mkdir -p "$gradle_home"
cat >> "$gradle_home/gradle.properties" <<'EOF'
# Packaging reads files whole, several at once. With two ABIs' debug engines
# in one APK, a 1.5 GB heap ran out now and then at
# :app:packagePlayDebug and :app:packageSideloadRelease. Runners have 16 GB.
org.gradle.jvmargs=-Xmx4g -XX:MaxMetaspaceSize=768m -XX:ReservedCodeCacheSize=512m -XX:+HeapDumpOnOutOfMemoryError
# Print a failed task's whole cause chain. Without it, an OutOfMemoryError
# inside a Gradle worker shows only "A failure occurred while executing ...".
org.gradle.logging.stacktrace=all
EOF
