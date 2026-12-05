# Agent notes for Grindset

## Android memory

- Gradle builds are capped at 1.5 GB of heap (`org.gradle.jvmargs=-Xmx1536m` in `android/gradle.properties`) and at two parallel workers (`org.gradle.workers.max=2`).
- GitHub's Android runners raise the heap to 4 GB with `tool/ci_gradle_properties.sh`, because packaging an APK there ran out of 1.5 GB now and then. Keep that override in CI only; `android/gradle.properties` stays at 1.5 GB for local builds.
- The Android emulator (AVD) runs with 2 GB of RAM. In the AVD settings, set Memory to 2048 MB, or `hw.ram.size=2048` in the AVD's `config.ini`. The emulator's RAM is separate from the Gradle build's limit above.
- Run one heavy job at a time (a build, an emulator, or a test run), and start an emulator only when the task needs it.
