<p align="center"><img src="Icon/banner.png" alt="Deadbolt: a Mac blocker you can't stop early, with on-device AI that blocks what's off-task"></p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-171513?style=flat-square" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Task%20mode-macOS%2026%20%2B%20Apple%20Intelligence-E5432A?style=flat-square" alt="Task mode needs macOS 26 and Apple Intelligence">
  <img src="https://img.shields.io/badge/Android-too-171513?style=flat-square" alt="Android version included">
  <img src="https://img.shields.io/badge/license-GPL--3.0-171513?style=flat-square" alt="GPL-3.0">
</p>

<p align="center"><b>Tell it what you're working on. It blocks everything else, even your off-task prompts to Claude and ChatGPT.</b><br>Runs fully on your Mac. No account, no cloud, no stop button.</p>

<p align="center"><img src="Icon/demo.gif" width="800" alt="Task mode demo: with the task Study for an Electronics end term, a music video is blocked, an electronics lecture plays, a prompt about Minecraft is held back and an electronics prompt is sent"></p>

## What it does

Blocks apps, websites and search words on your Mac. A block has no stop button. It ends one of two ways, whichever you pick when you start it:

- **Timer:** when the countdown runs out.
- **Until a password:** when the password set at the start is typed in. It's best if a friend types it so you don't know it. Wrong guesses make you wait longer each time (30s, 1m, 2m… up to 15m). Only a salted PBKDF2 hash is kept, in a root-only file.

**Saved lists:** pick your apps, sites and words once, then use **Save as new list…**. Next time, click the list to load it. The loaded list is outlined. You can also add a saved list to a block that's already running.

**Task mode:** give a block a task ("study for my physics exams") and the on-device model checks what you open against it. Off-task YouTube videos, websites, Reddit/X posts and AI chat prompts (Claude, ChatGPT, Gemini and others, in the browser and in their apps) are blocked; Shorts and social feeds always are. **Suggest apps and sites to block** fills a block's lists from the task. Everything runs on your Mac with Apple's Foundation Models: it needs macOS 26 with Apple Intelligence turned on. Without it, AI chats and videos are blocked outright instead of checked. Prompts are checked before they're sent, which needs DeadboltAgent to have the Accessibility permission. The model sometimes blocks real work, so pressing Return again within 8 seconds sends a blocked prompt anyway, up to 3 times per block. Without it, AI chats are blocked outright. Try the model with `deadboltctl judge "study physics" video "MrBeast Survives 100 Days"`.

There's an Android version in [android/](android/README.md).

## Install

Paste this into Terminal:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Overthink-Super-Intelligence/deadbolt/main/get.sh)"
```

It downloads the latest release, builds it on your Mac and asks for your password once. There's no signed download yet, but code built on your own Mac isn't blocked by Gatekeeper. If Apple's command line tools aren't installed, it opens their installer: finish that, then run the command again. Run it again any time to update. [get.sh](get.sh) is short, so read it first if you like.

Already cloned the repo? `sudo ./install.sh` does the same from your copy.

Either way, it installs three pieces:

| Piece | Where | Runs as | Job |
|---|---|---|---|
| `deadboltd` | `/Library/Application Support/Deadbolt` | root (LaunchDaemon) | owns the timer, kills blocked apps, edits `/etc/hosts` |
| `DeadboltAgent.app` | same folder | you (LaunchAgent) | reads browser tabs and redirects blocked searches and sites |
| `Deadbolt.app` | `/Applications` | you | the window where you pick what to block and start the timer |

There's also a `deadboltctl` command-line tool: `deadboltctl status`, `deadboltctl start 2h --site youtube.com --word minecraft`, `deadboltctl start-password --site youtube.com`, and `deadboltctl unlock`.

The first time a block runs, macOS asks whether **DeadboltAgent** may control Safari/Chrome. Click **Allow**. If you don't, those browsers get closed for the rest of the block.

## How it stops you getting around it

| Workaround | What happens |
|---|---|
| Quit / delete Deadbolt.app | Nothing changes. The app is only a remote control; root does the blocking. |
| Copy or rename a blocked app | Apps are matched by bundle ID and name, not file path. |
| Change the system clock | The timer uses a monotonic clock, so the date is ignored. |
| Restart / shut down | The time left is saved every second and the block picks up again at boot. Time spent powered off doesn't count down. Sleep does. |
| Edit `/etc/hosts` | Your edit is reverted within 2 seconds. |
| Kill the browser agent | It's restarted right away. While it's down, every browser is closed. |
| Deny the Automation permission | That browser is closed instead of checked. |
| Use Firefox / another browser | If words are blocked, browsers whose tabs can't be read get closed. |
| `sudo rm` the helper | Its files get the system-immutable flag (`schg`) for the length of the block. |
| `sudo ./uninstall.sh` | It refuses while a block is running. |
| Kill or unload the daemon | `/etc/hosts` stays blocked, and the block resumes when the daemon comes back. |
| Terminal / Activity Monitor | Turn on **Lockdown** and they're blocked, along with code editors and script tools. |
| System Settings → Login Items → "Allow in the Background" | Lockdown blocks System Settings too. Wi-Fi, sound and brightness still work from the menu bar and Control Center. |

You can make a running block **stricter**: add time, apps, sites or words. You can never make it weaker.

## Honest limits

An **administrator account can always get around this** with enough effort, for example by booting into Recovery, or by using `sudo` from a terminal when Lockdown is off. That's true of every blocker on macOS. Each workaround above is meant to take long enough, and be deliberate enough, that you won't do it on impulse.

To make it truly unbreakable, use the Mac day to day from a **Standard (non-admin) user** and have someone else keep the admin password. A Standard user has no way to stop the daemon.

Other limits:
- Sites are blocked through `/etc/hosts`, which has no wildcards. The common subdomains (www, m, mobile, api, web) and a few known aliases (youtu.be, x.com↔twitter.com…) are covered. The browser agent catches any subdomain in supported browsers.
- Word blocking checks the URL, so it catches submitted searches on any search engine, YouTube, Reddit and so on. It doesn't check text typed into an app.
- Supported browsers: Safari, Chrome, Brave, Edge, Vivaldi, Arc and Chromium.

## Uninstall

```bash
sudo ./uninstall.sh
```

This only works when no block is running.

Logs: `/var/log/deadbolt.log` (daemon), `/tmp/deadbolt-agent.log` (agent).

## Build from source

Needs macOS 14 or later and Xcode (or the Swift toolchain). Task mode needs macOS 26 with Apple Intelligence turned on.

```bash
./build.sh        # builds everything into ./build, no admin rights needed
swift test        # unit tests
sudo ./install.sh # builds and installs the helper, agent and app
```

If you rebuild often, run `scripts/make-signing-cert.sh` once first. It makes a local signing certificate, so macOS doesn't forget the Accessibility and Automation permissions every time you reinstall.

To see how Task mode's model judges things, run `scripts/eval-judge.sh`. It runs the cases in `Tests/judge-cases.tsv` and lists the ones it gets wrong. If you find a page or prompt it judges badly, adding it there is the most useful contribution you can make.

## Contributing

Issues and pull requests are welcome. One rule above all: a running block must never get weaker. Anything that adds a way to shorten, loosen or stop a block early won't be merged.

## License

[GPL-3.0](LICENSE). You can use, change and share it freely. If you distribute a modified version, its source has to be open too.

