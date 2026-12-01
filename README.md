# Stay Awake

One big button that keeps a Mac running with its lid closed and its screen always on. Made for a MacBook driving an office TV that shows a live slideshow all day.

## Download

**[Download Stay Awake](https://github.com/alfonsokkim/stay-awake/releases/latest/download/Stay-Awake.zip)**

Unzip it, drag **Stay Awake** into your Applications folder, and open it. It's signed and notarized by Apple, so it opens without security warnings. Works on Apple Silicon and Intel Macs running macOS 13 or later.

## Using it

1. Plug the Mac into power (it runs all day with the lid closed, so keep it charging).
2. Open Stay Awake and press the big button. The first time, your Mac asks for its password.
3. The button turns orange and says **AWAKE**. Close the lid; the Mac and the TV stay on.
4. Press it again to let the Mac sleep normally.

The setting survives restarts and keeps working after you quit the app.

### What "awake" changes

- The Mac doesn't sleep, even with the lid closed.
- The screen never turns off.
- The screen saver is off.

Turning it off puts all three back to what they were before.

### The one-time password

The first press installs a tiny helper at `/Library/PrivilegedHelperTools/com.alfonsokim.stayawake.sh` and a rule in `/etc/sudoers.d/stayawake` that lets your user account run only that helper, with only "on" or "off", without a password. After that the button never asks again. The app shows a "One-time setup" note until this is in place, and brings it back if the permission is ever removed.

**Remove saved permission** (under the button) turns Stay Awake off and deletes the helper and the rule. Using the app again asks for the password once more.

The account needs a password for this step: macOS won't approve admin changes with a blank password. If the account isn't an administrator, an admin's name and password approve it once.

## Uninstalling

Press **Remove saved permission** in the app, then drag Stay Awake to the Bin.

## Building from source

Needs the Xcode command line tools (`xcode-select --install`).

```sh
./build.sh
```

That builds `build/Stay Awake.app` for Apple Silicon and Intel, ad-hoc signed. With `SIGN_IDENTITY` (a Developer ID Application identity) and `NOTARY_PROFILE` (a notarytool keychain profile) set, it also signs, notarizes, staples and zips it.

Files:

- `StayAwake.swift`: the app (SwiftUI).
- `stayawake-helper.sh`: the helper that switches the power settings.
- `icon.swift`: draws the app icon.
