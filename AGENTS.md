# Agent notes for Grindset

## Releasing

- A push to `main` releases when its `pubspec.yaml` version has no release on `danarrigo/grindset-releases` yet. `tool/release_plan.sh` decides this; the `publish` job in `.github/workflows/verify.yml` does it.
- Merging alone releases nothing if the version is already out. To release, bump the version in `pubspec.yaml`, `extension/manifest.json` and `site/latest.json`, and add `docs/releases/v<version>.md`. Commit it as `chore: release <version>`.
- Choose the version bump by change type and cross-device compatibility:
  - **Patch (`x.y.Z`)**: bug fixes, security/reliability fixes, and small UI or performance tweaks only. Never ship new features or synced-behavior changes as a patch.
  - **Minor (`x.Y.0`)**: any new user-facing feature, or any change to synced data, shared behavior, or cross-device calculations. When it changes synced data or cross-device behavior, note that all devices should update together in `docs/releases/v<version>.md` and `site/latest.json`.
  - **Major (`X.0.0`)**: breaking sync or storage changes where older versions can no longer safely sync with newer ones; all devices must update.
- A release publishes the Windows installer, the sideload APK and the Mozilla-signed Firefox `.xpi` to grindset-releases, writes `firefox/updates.json` on the site, and uploads the Play bundle to the closed testing track. Signing needs the `AMO_JWT_ISSUER` and `AMO_JWT_SECRET` secrets.
- New Supabase migrations must be applied to the hosted project before a release that needs them.

## Android memory

- Gradle builds are capped at 1.5 GB of heap (`org.gradle.jvmargs=-Xmx1536m` in `android/gradle.properties`) and at two parallel workers (`org.gradle.workers.max=2`).
- GitHub's Android runners raise the heap to 4 GB with `tool/ci_gradle_properties.sh`, because packaging an APK there ran out of 1.5 GB now and then. Keep that override in CI only; `android/gradle.properties` stays at 1.5 GB for local builds.
- The Android emulator (AVD) runs with 2 GB of RAM. In the AVD settings, set Memory to 2048 MB, or `hw.ram.size=2048` in the AVD's `config.ini`. The emulator's RAM is separate from the Gradle build's limit above.
- Run one heavy job at a time (a build, an emulator, or a test run), and start an emulator only when the task needs it.
