<p align="center">
  <img src="docs/map.png" alt="Placard's map: terminal windows in miniature where they sit on screen, the one that needs you in white" width="100%">
</p>

<h1 align="center">Placard</h1>

<p align="center"><b>A map of your terminal windows.</b><br>
Ten Claude Code windows open and no idea which one wants you? Press one key: every window, where it sits, what it is on, and the one waiting for you in white.</p>

---

## What it does

- **The map.** Your screens in miniature, a tile per terminal window, with the agent's own name for its task, how long it has been working or waiting, and the last thing it said or the thing it asks to do. Windows you can't see (covered, minimized, on another Space) get a row underneath. Pick one and it comes forward.
- **Waiting windows flip and blink.** When an agent stops on a permission prompt or a question, its window turns white with black letters and blinks steadily, a second on and a second off, until you answer. Its tile and the menu bar count (`2 waiting`, or `All clear`) blink with it. The window you are typing in holds still. Menus you opened yourself (`/theme`, `/model`) don't count, and neither does a prompt that is gone in under 1.5 seconds.
- **Next.** One key goes to the window that has waited longest.
- **Projects.** Each agent window is sorted into a project by itself. One key arranges a project's windows side by side, the same key puts them back.
- **Your names.** Rename any window, on the map or from the window itself. A Claude session is renamed for real, with its own `/rename`, so the name is in the title bar and in `/resume` too.

Nothing floats over your windows and nothing follows them around, so moving windows with Rectangle or by hand costs nothing. Idle, Placard uses under 0.1% of one core, and under 2% while a window blinks.

## Install

Needs macOS 14 or later and the Xcode command line tools. No Xcode project, no dependencies.

```sh
git clone https://github.com/karimbabasf/placard.git
cd placard
./build.sh --install
```

That builds `Placard.app`, copies it to `~/Applications`, puts the `placard` command in `~/.local/bin` and starts it. It adds itself to login items on first launch, and macOS asks once whether Placard may control Terminal. Say yes: that is how it finds and raises windows. Ghostty, iTerm2 and the others also need Accessibility.

Builds are signed ad hoc, so macOS may ask again after a rebuild. Put a signing identity's name in a file called `.sign` to stop that.

## Use it

| To | Press |
|---|---|
| Open the map | `⌃⌥Space`, or click the menu bar item |
| Go to the longest wait | `⌃⌥Tab` |
| Rename the front window | `⌃⌥L` or `⌃⌘L` |
| Arrange the front window's project, or undo it | `⌃⌥A` |

On the map: arrows move, `Tab` walks the windows in order of need, `Return` opens, `R` renames, `N` is next waiting, `A` arranges, `Esc` closes. Right-click a tile to change its project. Right-click the menu bar item for settings, including flip and blink.

```sh
placard                  # open the map
placard next             # go to the longest wait
placard name "Checkout"  # rename this window ("" gives the agent's name back)
placard api              # put this window in project "api"
placard -u               # take it out
placard -r api           # bring the project forward
placard -t api           # arrange it, again to undo
```

Each is also a URL (`placard://map`, `placard://next`, `placard://rename?name=Checkout&tty=...`), so a macropad or Hammerspoon can call it: `open -g placard://next`.

## Ink

The `ink` folder holds a matching look: a Terminal profile (near black, Geist Mono, soft colors, title bar with the task and nothing else) and a Claude Code theme.

```sh
cp ink/GeistMono.ttf ~/Library/Fonts/ && open ink/Ink.terminal
mkdir -p ~/.claude/themes && cp ink/ink.json ~/.claude/themes/
```

Then make Ink the default in Terminal's settings, and pick it with `/theme` in Claude Code. Sessions already open keep their old colors until you do. `swift ink/make.swift Pro` rebuilds the profile on top of one of yours.

## How it works

- **Claude sessions are read from their files.** Claude Code keeps `~/.claude/sessions/<pid>.json` for every running session: status (`busy`, `idle`, `waiting`), folder and live name. Placard looks at them once a second and maps each to its window by tty.
- **Last words come from transcripts.** When a session changes state, Placard reads the end of its transcript under `~/.claude/projects`. They are shown, never stored or sent.
- **Terminal is asked rarely.** One `osascript` call reads windows, ttys and colors when the map opens or an unknown session appears. Window positions come from the window server, only while the map is up.
- **Projects come from Claude.** Once a session has its real name, the `claude` CLI (your own plan, Haiku, tools and hooks off) picks one word for it from the name, the folder, your first message and the projects already open. Without the CLI, plain rules do it. List your own in `~/Library/Application Support/Placard/projects.txt`, one `Name: what it is` per line.
- **Renames wait their turn.** Placard types `/rename` into a session only when it is idle and its prompt is empty, so it never lands in something you are writing. Until then the map shows the new name and the title bar the old one.
- **Colors always come back.** A flipped window's own background is written to disk before the flip, so even a killed Placard restores it at its next launch.
- **Nothing else leaves your Mac.** No telemetry. State is in `~/Library/Application Support/Placard/state.json`, logs in `~/Library/Logs/Placard.log`.

## Test it

```sh
tests/run.sh            # layout, sessions, project rules, naming
python3 tests/live.py   # the installed app, end to end, on a scratch window (it flashes)
python3 tests/live_rename.py   # renames a real Claude session (uses a little of your plan)
docs/make-shot.sh 0     # redraw the picture above from sample sessions
```

## Limits

- Terminal.app has every feature. In other terminals a name shows on the map only, and those that don't say which tty sits in which window (WezTerm, kitty, Alacritty and the rest) flip only when they have one window.
- Windows get new ids when Terminal relaunches, so names and projects survive a Placard restart but not a Terminal restart.
- On a flipped window, colors a program sets itself stay as they are. Claude Code's syntax colors are pale on white.

Fonts: [Geist and Geist Mono](https://github.com/vercel/geist-font) by Vercel, under the SIL Open Font License (`Resources/Fonts/OFL.txt`).
