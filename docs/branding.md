# FitNep visual baseline and splash

The original image fill was exported from Figma node `4:994`:
https://www.figma.com/design/LFz2aFEFAJjVBlVjrnEsFW/Untitled?node-id=4-994
The supplied `146:2` link is a separate 100×100 vector, not the auth logo.
The source asset is `lib/view/assets/images/fitnep_logo.png` (641×615).
`FitNepWordmark` displays the original symbol and typesets **FitNep** and
**Your Health Partner** in Inter on startup, welcome, recovery, and the app
headers.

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
Light uses olive on pale linen and Dark uses pale sage on graphite. System uses the
platform’s automatic icon appearance where supported. iOS displays its system
alert when FitNep switches to an alternate icon. Android launchers control
when the refreshed icon appears.

Run `swift scripts/prepare_launcher_icons.swift` from the repository root on
macOS to regenerate the Android, iOS, and installable web icons. The installed
web app uses the icon from its manifest.

The Flutter startup view shows the logo while Firebase initializes. Connection
failure remains retryable. No forced delay or splash route is inserted, so cold
recovery links keep their destination after initialization. Native Android 12
splash checks must launch through the launcher; a direct adb activity launch can
skip the system splash.

The Android debug APK was built, installed on Infinix X6817 (Android 12), and the
startup/recovery logo and visual baseline were inspected. Startup and recovery
tests also cover compact screens, enlarged text, retry and cold recovery links.
iOS resources were updated but require macOS/Xcode for device validation.
