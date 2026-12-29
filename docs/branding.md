# FitNep visual baseline and splash

The original image fill was exported from Figma node `4:994`:
https://www.figma.com/design/LFz2aFEFAJjVBlVjrnEsFW/Untitled?node-id=4-994
The supplied `146:2` link is a separate 100×100 vector, not the auth logo.
The source asset is `lib/view/assets/images/fitnep_logo.png` (641×615).
`FitNepWordmark` displays the original symbol and typesets **FitNep** and
**Your Health Partner** in Inter on startup, authentication, and app headers.
The transparent variant uses the theme's primary color over the Himalayan
artwork. Welcome and About use the shared symbol alongside their own text
layouts. The source PNGs contain historical lettering outside the displayed
symbol.

Linen & Olive pairs a linen background with olive actions and pale sage cards.
Charcoal & Soft Sage pairs graphite cards with off-white text and muted sage actions.
The FitNep mark uses deep olive on sage in light mode and pale sage on graphite
in dark mode.
Inter is bundled with its OFL license, so startup does not download a font.
`AppTheme.light` and the legacy `lightTheme` name resolve to one shared theme.

The native splash on Android 12 and newer follows the saved app appearance
once FitNep has applied it. Older Android releases and iOS use device
appearance for the system launch screen. FitNep restores the saved mode before
its first Flutter frame. Regenerate the native
logo bitmaps from the Flutter wordmark with
`flutter test scripts/prepare_branding_test.dart`. If the scaffold background
colors change, update the Android `launch_background` colors and the iOS
`LaunchBackground` color asset.

The text-free home-screen icon follows **Appearance** on Android and iOS.
Light uses `#52613B` on `#E9EDDC` and Dark uses `#83C9A5` on `#25302C`.
System uses the platform’s automatic icon appearance where supported. iOS
displays its system alert when FitNep switches to an alternate icon. Android
launchers control when the refreshed icon appears. On Android 13 or later,
compatible launchers can tint the same monochrome mark in Light, Dark, and
System when themed icons are enabled.

The Swift script is the source of truth for launcher artwork. Run it from the
repository root on macOS.

```sh
swift scripts/prepare_launcher_icons.swift
```

It crops the symbol from `fitnep_logo.png` and writes the Android legacy,
adaptive, and monochrome PNGs, the primary and alternate iOS catalog PNGs,
and the web manifest icons and favicon. Keep its color values in sync with
`AppColors` and the Android adaptive backgrounds. Review the generated PNGs
in `git diff` before checking them in.

Use the Swift script for FitNep launcher artwork. The `flutter_launcher_icons`
tool rewrites Android launcher aliases and Xcode alternate-icon settings when
run with a launcher configuration.

The Flutter startup view shows the logo while Firebase initializes. Connection
failure remains retryable. No forced delay or splash route is inserted, so cold
recovery links keep their destination after initialization. Native Android 12
splash checks must launch through the launcher; a direct adb activity launch can
skip the system splash.

The Android debug APK was built, installed on Infinix X6817 (Android 12), and the
startup/recovery logo and visual baseline were inspected. Startup and recovery
tests also cover compact screens, enlarged text, retry and cold recovery links.
iOS resources were updated but require macOS/Xcode for device validation.
