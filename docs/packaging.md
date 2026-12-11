# Install and update packages

Grindset releases are distributed for personal use. They are not a Play Store submission, and no Windows trust certificate signs them. A package that builds does not prove native enforcement or cloud behavior.

## Windows

Build with Flutter on Windows and the Visual Studio C++ workload:

```powershell
flutter pub get
flutter build windows --release
./tool/package_windows.ps1
```

The packaging script needs Inno Setup 6.4 or newer and the Visual C++ redistributable files that come with Visual Studio. It bundles the CRT next to the app, then creates `build/installers/grindset-<version>-windows-x64-setup.exe`.

- Installs for the current user under `%LOCALAPPDATA%\Programs\Grindset`, without admin rights.
- The installer ID stays `app.lockin.lockin`. It adds a Start menu shortcut, an optional desktop shortcut and the notification AppUserModelID.
- The installer does not turn on start at sign-in. The app's tracking opt-in controls it.
- An update closes the installed app and replaces its executable and assets. The journal and auth storage live in the normal application support folder, outside the install folder, so updates keep them. Existing installations keep their old install folder. New installations use Grindset.
- Some names keep the old Lockin identity on purpose: the Android package ID, the Windows installer and AppUserModelID, the startup registry key, the executable `lockin.exe`, the Dart package, the Windows resource identity, and the storage and export schema identifiers. The Windows resource identity decides where application support and auth data live, so renaming it for branding would leave existing data behind. The visible labels for the app, tray, notifications, shortcuts, extension and installer say Grindset. Old acceptance records and local SDK and signing paths keep their original names.
- Uninstalling keeps app data. To clear local data and sign out, use Settings > Reset this device first. Uninstalling removes the startup entry only when it points at this installation.
- The installer is **unsigned**, so SmartScreen and trust warnings can appear. No publisher certificate has been bought or set up.

The Verify workflow builds the installer on a temporary Windows runner. It installs it silently, runs the existing native checks for startup and closing to the tray against the installed executable, and uninstalls it. It uploads `grindset-windows-installer-unsigned` next to the portable bundle `grindset-windows-unsigned`. A quick check on a runner does not certify a clean physical machine.

For native acceptance without an account, use `--data-dir=<owned-test-folder> --local-only --no-alerts`. `--local-only` skips starting the cloud client and reusing auth. `--no-alerts` leaves the normal installation's completion notification schedule alone. `--data-dir` previews use the journals you point them at. They do not register for start at Windows sign-in, and their reset does not remove the normal installation's startup entry. Their tracking disclosure says so. Installing the app does not import those folders or change the account. Keep or export an old preview's data before you decide how to move it.

### Defender acceptance blocker, 2026-11-13

During native testing of the portable `4791d85` build, opting into tracking registered its temporary executable for start at sign-in under `HKCU`. Microsoft Defender flagged that as `Behavior:Win32/Persistence.A!ml`, threat ID `2147737394`. It killed PID `27544` and quarantined the executable. The detection time was `08:31:01 UTC`. The last tracking heartbeat in the test journal was `08:32:11.464199 UTC`. This neither confirms a false positive nor passes native tracking acceptance.

The source now stops `--data-dir` previews from turning start at sign-in on or off. Regression tests cover both operations, the behavior of a normal installation and the tracking disclosure. The rebuilt `14b597f` build from CI run `43403540374` then ran real foreground tracking and Chrome checks for websites, idle and video. Defender real-time protection was on, there was no startup entry, and Defender reported nothing new for that preview. This confirms that previews leave startup alone. It does not test the installer or a normal startup registration against Defender. Defender was never turned off, excluded or bypassed, and the quarantined executable was not restored.

## Android stable signing

Release builds no longer fall back to the debug key. Without the owner's complete signing configuration, they fail before packaging. Normal debug builds still work.

For a local release, copy `android/key.properties.example` to `android/key.properties`, which git ignores, or set these variables:

- `LOCKIN_KEYSTORE_PATH`
- `LOCKIN_KEYSTORE_PASSWORD`
- `LOCKIN_KEY_ALIAS`
- `LOCKIN_KEY_PASSWORD`

Keep the keystore out of git and keep an offline backup. Use the same key and package ID for every update. Raise the build number for each new release. Losing the signing key can make it impossible to update an existing installation.

Running **Verify and build** by hand calls the reusable **Build signed Android APK** workflow. This also works on a feature branch without merging `main`. Builds from pushes and pull requests cannot read the signing secrets. The signed job expects these repository secrets:

| Secret | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | The owner's keystore, encoded as Base64 |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password |
| `ANDROID_KEY_ALIAS` | Existing signing alias |
| `ANDROID_KEY_PASSWORD` | Alias password |

The workflow builds an ARM64 release with the same key. It uses the run number of **Verify and build**, which only goes up, as the base build number. It checks the APK with Android's `apksigner` and removes the key material from the runner afterwards. Every signed build goes through this one workflow, so there is only one version counter. A local build that must update an APK built by the workflow needs a higher build number. Later pushes do not cancel manual signing runs.

The signing material the owner approved lives outside git in `~/.local/share/lockin/signing/`. It holds `lockin-release.p12`, `credentials.json` that only the owner can read, and the public `certificate.der`. The four encrypted repository secrets above are set. The owner confirmed an encrypted Google Drive backup, and its recovery was tested at `2026-11-13T09:36:41Z`. The downloaded archive decrypted, and all three recovered files matched the originals exactly. The owner keeps the backup passphrase separately on paper. It was never sent to the agent or stored in the repository. The verification receipt is at `~/.local/share/lockin/signing-backup-verification.txt` on the local machine. GitHub secrets cannot be downloaded as a recovery copy. Do not replace or regenerate this key for later updates.

SHA-256 of the public signing certificate: `e5cd43267649b0cda8082dac47eab1332c1d826f9308d3ddbe503df57cf9ac38`. Signed builds include `signing-certificate.txt`, so you can compare the certificate without exposing the private key. The first build with the owner's key, run `43337652818`, passed APK signature verification and all jobs. That build came before the public Supabase configuration and runs in local mode. Use a later build with the configuration for cloud access.

**Debug previews use a different signing key.** Older CI debug keys may be lost and cannot be made compatible for upgrades by this configuration. Do not uninstall a personal installation to get around a signature mismatch without keeping its data first. A JSON export is an archive. The app cannot restore or migrate from it.

## Optional cloud configuration

Native CI builds use the repository **variables** `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY`. If both are empty, the app runs in local mode. If both are set, the build compiles the public configuration into the app. Old `anon` keys work. Privileged and service-role keys are rejected. Never give admin credentials to a client build.

The build does not create a Supabase project or apply migrations. The owner's project and public variables are now set up. See the [deployment state](supabase-deployment.md). Live Auth and email checks and acceptance with two devices are separate from a signed package that builds.
