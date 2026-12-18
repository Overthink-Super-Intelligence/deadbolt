# Deadbolt for Android

The same blocker as the Mac app: block apps, websites and search words until a timer runs out or a password is entered, with no stop button. Saved lists let you load a set of apps, sites and words in one tap.

## Build and install

```bash
cd android
./gradlew assembleDebug
adb install app/build/outputs/apk/debug/app-debug.apk
```

You can also copy `app-debug.apk` to the phone and open it to sideload it.

## First run

The app lists what to switch on:

| Permission | Why |
|---|---|
| **Accessibility** | Sees which app or page is open, so it can block it. If Android calls it a "restricted setting", open App info → ⋮ → **Allow restricted settings**, then try again. |
| **Display over apps** | Covers the whole screen if Accessibility is switched off mid-block. |
| **Device admin** | Stops Deadbolt being uninstalled during a block. |
| Notifications *(optional)* | Shows the countdown. |
| No battery limits *(optional)* | Stops Android pausing the timer. |

## What gets blocked during a block

- **Apps:** sent to a "Blocked" screen the moment they open.
- **Sites and words in browsers:** the address bar is read in Chrome, Brave, Edge, Samsung Internet, Firefox, Opera, Vivaldi, DuckDuckGo and Kiwi. Blocked pages get sent back. Any other browser is closed while sites or words are blocked.
- **Words typed into search boxes:** in the Google app, YouTube, Play Store, TikTok, Instagram, Reddit and any field that looks like a search box.
- **Deadbolt's own settings:** any Settings screen that shows Deadbolt is closed. That covers App info (force stop, uninstall), the Accessibility page and Device admin.

The timer uses the phone's uptime clock, so changing the date does nothing. Restarting resumes the block, and time while the phone is off doesn't count.

## Tested

On an Android 16 emulator, all of these were blocked mid-block:
- a blocked app
- a Google or Bing search for a blocked word in Chrome
- m.youtube.com
- typing a blocked word in the Google app
- Deadbolt's App info and the Accessibility settings page
- `adb uninstall`

Ordinary pages and Wi-Fi settings stayed usable. A wrong password was rejected, and the right one ended the block.

## Limits

Without Device Owner mode, a determined person can still get out:
- Boot into **safe mode**, which turns off all downloaded apps.
- **Factory reset** from recovery mode.
- Use `adb` from a computer to turn off the Accessibility service.

Browser address-bar IDs can also change when browsers update. If a browser stops being checked, it's an ID in `BlockerService.BROWSERS`.

### Device Owner mode (the "really can't escape" option)

This only works on a phone with **no accounts added**, so in practice right after a factory reset, before signing in:

```bash
adb shell dpm set-device-owner com.deadbolt.app/.DeadboltAdmin
```

After that, a block also disables safe mode, factory reset (from Settings) and uninstalling. You can then sign in to your accounts as normal. To undo it, open Deadbolt when no block is running and tap **Turn off Device Owner mode**.
