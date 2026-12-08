# OneMac

OneMac brings useful Mac maintenance and developer workflows together in a native macOS app, with an Android companion for remote control.

## Features

- **Clean up macOS:** review storage usage, scan caches and other junk, find large files, and manage installed apps. Cleanup uses macOS Trash and protects system locations and OneMac itself.
- **GitHub and local Git:** browse repositories and workspace files; work with branches, pull requests, issues, Actions, releases, and repository settings from the GitHub dashboard.
- **Database management:** connect to MySQL, MariaDB, and PostgreSQL; inspect local service status, databases, tables, schemas, and records; and open the local Database Studio.
- **Project tools:** manage development projects, inspect listening ports, and view system and hardware information.
- **Android remote control:** pair with a Mac using QR pairing, discover it on the local network, and use an authenticated, TLS-encrypted connection for screen, input, file, and clipboard features.

## Download for macOS

Download the latest installer from [GitHub Releases](https://github.com/khalil2357/Onemac/releases/latest). Open the `.dmg` and drag **OneMac** into **Applications**. The app requires macOS 14 or later and supports both Apple silicon and Intel Macs.

This community build is not signed with an Apple Developer ID or notarized. On first launch, Control-click **OneMac** in Applications, choose **Open**, and confirm the macOS prompt.

## Screenshots

The following captures show the main OneMac sections. Device metrics, account and repository details, local project/database data, and third-party video previews have been hidden for public sharing.

| Home | Clean My Mac |
| --- | --- |
| ![OneMac home](screenshots/01-home.png) | ![Clean My Mac](screenshots/02-cleaner.png) |

| YouTube | Services |
| --- | --- |
| ![YouTube](screenshots/03-youtube.png) | ![Services](screenshots/04-services.png) |

| GitHub | Project Hub |
| --- | --- |
| ![GitHub](screenshots/05-github.png) | ![Project Hub](screenshots/06-project-hub.png) |

| Database Management |
| --- |
| ![Database Management](screenshots/07-database-management.png) |

## Project layout

- `macOS/` — Swift 6 macOS app and tests (macOS 14 or later).
- `android/` — Kotlin and Jetpack Compose companion app (JDK 17 and Android SDK 35).

## Build and test

### macOS

```bash
cd macOS
swift test
swift run MacRemoteSelfTest
./build_app.sh
open build/OneMac.app
```

For screen capture and input control, grant the app **Screen Recording** and **Accessibility** access in **System Settings → Privacy & Security**.

### Android

Open `android/` in Android Studio, or use the Gradle wrapper:

```bash
cd android
./gradlew testDebugUnitTest
./gradlew assembleDebug
```

Install the debug APK on a connected device with:

```bash
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

## Security notes

Android pairing uses a one-time QR code and pins the Mac's TLS certificate fingerprint. GitHub tokens and database credentials are stored locally using the platform's secure storage. Do not commit credentials, private keys, local configuration, or real user data. For remote connections outside your local network, use a trusted VPN such as Tailscale or WireGuard; avoid exposing the service directly to the public internet.

## Contributing

Bug reports, feature ideas, and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) for the workflow and local checks.

**License status:** this repository does not yet include a license. It is publicly viewable, but public visibility alone does not grant permission to reuse or redistribute the code. A license should be chosen and added before presenting this project as open source.
