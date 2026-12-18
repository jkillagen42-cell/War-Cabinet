# Installation on an iPhone 11

There is no Mac in this setup, so the app is built in the cloud and signed on
the phone.

## How it works

1. GitHub Actions builds the app on a macOS runner with signing disabled and
   packs it as an **unsigned `.ipa`** (workflow: `.github/workflows/build.yml`,
   artifact: `WarCabinetMobile-unsigned`).
2. You download that `.ipa` onto the phone.
3. **SideStore** or **AltStore** signs it on the device with your Apple ID and
   installs it.

## Steps

1. Push this repository to GitHub and let the **Build unsigned IPA** workflow
   run; download the artifact `WarCabinetMobile-unsigned.zip`, unzip, and save
   `WarCabinetMobile-unsigned.ipa` to the Files app (or AirDrop it to the
   phone).
2. Install **SideStore** (or AltStore). Follow its own setup: it needs a
   WireGuard/StosVPN connection and your Apple ID.
3. In SideStore: **My Apps → + → choose the `.ipa` file**. SideStore signs it
   with your free Apple ID and installs it.
4. If it asks for a bundle identifier, keep the one in the project,
   `com.organizationName.War-Cabinet-Mobile`. SideStore re-signs with your
   team's prefix; that is expected.
5. If it says the app is not trusted: Settings → General → VPN & Device
   Management → your Apple ID's developer certificate → Trust.

## Companion on Windows 11

The same repository holds the Windows companion. See [docs/WINDOWS.md](WINDOWS.md):
download `WarCabinetSetup-<version>.exe` or the portable zip from the Releases
page (both built by `.github/workflows/windows.yml`). Campaigns move between the
two with the interchange file: **Export Campaign…** on one, **Import Campaign…**
on the other.

## What to expect

- **Free Apple ID:** the signature lasts **7 days**. After that, reopen
  SideStore → My Apps → **Refresh** to re-sign. Your campaign data stays on the
  phone; only the signature is renewed.
- **No paid Apple Developer account is needed.** A paid account ($99/year) is
  only useful if you want 1-year signatures instead of 7-day ones, and it needs
  a Mac for the standard route.
- **No Mac is needed** for either signing or installation.
- The app is not on the App Store and not TestFlight; it is a sideload.

## What cannot be signed outside a Mac

- Push Notifications, Siri, Widgets, App Clips, CarPlay, Universal Links and
  Apple Pay need entitlements or extensions. None of them are in this build,
  so nothing is lost.
- **ReplayKit Broadcast Upload Extension** (live capture) is in the project and
  is signed as part of the app. It writes only compact text records into the
  shared App Group `group.com.organizationName.War-Cabinet-Mobile.shared`, so
  SideStore must sign that App Group with your team's prefix. You start a
  broadcast from Control Centre (or the picker in the Collection screen) and
  stop it from Control Centre; iOS never starts one silently.
- If the workflow fails because of signing: the workflow builds with
  `CODE_SIGNING_ALLOWED=NO`, so a failure is a build failure, not a signing
  problem. The workflow log shows the compiler errors.
- SideStore on a non-jailbroken phone requires iOS 16.3 or later and a
  WireGuard VPN; iOS 18 or later is recommended.
- SideStore cannot install a build that includes an **App Group**, unless it
  signs it with an identifier in your team namespace. `com.organizationName` is
  a placeholder for a team prefix; SideStore replaces it at signing.
