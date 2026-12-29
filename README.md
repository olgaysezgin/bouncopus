# Bouncopus

Every Claude Code session gets its own octopus in your macOS Dock. It wiggles while working and bounces when it needs you.

<img src="docs/demo.gif" width="664" alt="Six octopuses in the macOS Dock move their legs. The blue one starts to bounce, then the purple one.">

They come in ten colors:

<p>
<img src="docs/octo-0.png" width="64" alt="Coral octopus"><img src="docs/octo-1.png" width="64" alt="Blue octopus"><img src="docs/octo-2.png" width="64" alt="Gray octopus"><img src="docs/octo-3.png" width="64" alt="Red octopus"><img src="docs/octo-4.png" width="64" alt="Purple octopus"><img src="docs/octo-5.png" width="64" alt="Pink octopus"><img src="docs/octo-6.png" width="64" alt="Teal octopus"><img src="docs/octo-7.png" width="64" alt="Green octopus"><img src="docs/octo-8.png" width="64" alt="Yellow octopus"><img src="docs/octo-9.png" width="64" alt="White octopus">
</p>

| The octopus | The session |
| :- | :- |
| stands still | is idle |
| moves its legs | is working |
| bounces | finished, failed, or is waiting for your answer |

- **Hover** to see the session's title.
- **Click** to go to its terminal tab. That also stops the bouncing.
- It does not bounce for the tab you are already looking at (iTerm2 and Terminal).
- No notifications, no sounds, nothing in the menu bar.

## Install

You need macOS 13 or later and Apple's Command Line Tools (`xcode-select --install`).

```
/plugin marketplace add olgaysezgin/bouncopus
/plugin install bouncopus@bouncopus
```

Run `/reload-plugins` or start a new session, then send a message. The first message builds the app on your Mac, which takes a few seconds. After that an octopus appears whenever a session starts working, up to 10 at a time.

The first time it checks or opens a tab, macOS asks whether Bouncopus may control your terminal. If you decline, clicking only brings the terminal to the front, and the session you are looking at bounces too.

## Commands

| Command | What it does |
| :- | :- |
| `/bouncopus:status` | Shows whether it is running and what is missing |
| `/bouncopus:off` | Quits it and keeps it off |
| `/bouncopus:on` | Turns it back on |
| `/bouncopus:numbers` | Shows or hides a number on each octopus, if colors are hard to tell apart |

## Terminals

| Terminal | Icon and bouncing | Click | Stays still for the tab in view |
| :- | :- | :- | :- |
| iTerm2 | yes | selects the tab | yes |
| Terminal | yes | selects the tab | yes |
| Any other, or inside tmux | yes | brings the app to the front | no |

Want your terminal to select tabs too? Add its two scripts to [`Sources/Terminal.swift`](Sources/Terminal.swift) and open a pull request.

## How it works

The Dock gives every app one icon, so each octopus is a tiny app of its own. An invisible manager starts and stops them. A `UserPromptSubmit` hook starts the manager if it is not running, and the manager quits when your last session closes. Session states come from `claude agents --json`.

If macOS is set to reduce motion, the legs stay still, a ring marks a working session, and a dot marks one that needs you.

## Privacy

Bouncopus makes no network connections and collects nothing. It reads the session list from Claude Code, and from each session's process only the name of its terminal app and whether it runs in tmux. Its log holds process ids and states, never titles or prompts.

## Uninstall

```
/bouncopus:off
/plugin uninstall bouncopus@bouncopus
```

## Known limits

- The Dock reads an icon's label only at launch. When a session's title changes, its icon closes and reopens, and may move.
- If a task ends while you are looking at its tab, the icon does not start bouncing after you leave.
- Stopping Claude with Esc counts as finished.
- Scripted runs (`claude -p`) also get an icon while they work.

## Development

```
python3 tests/run.py
```

This builds the app and runs it with a made-up session list. Octopuses appear in your Dock for about 40 seconds.

---

Bouncopus is an independent project. It is not affiliated with or endorsed by Anthropic. MIT licensed.
