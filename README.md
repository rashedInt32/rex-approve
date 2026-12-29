# rex-approve

https://github.com/user-attachments/assets/e3621898-cf3a-47e4-9c5b-fd1f04bd61b7

When Claude Code needs my permission and I'm in another Rex tab or session, the
question comes to me. It opens in Rex's command palette wherever I am, and on my
phone. One key answers it. I don't switch tabs.

Claude's own dialog stays open in its pane too. The first answer wins, and the
other one closes.

When I'm already looking at Claude's pane, no palette opens. The dialog is
right there.

```
 Claude asks: Bash · my-project · API WORK      Push main branch to origin
 ──────────────────────────────────────────────────────────────────────────
  git push origin main
  Allow              the command above, once                           ⌘Y
  Review in a float… All of it, in monospace, with keys                ⌘R
  Deny               Claude is told no                                 ⌘N
  Deny, and tell Claude why…                                           ⌘D
  Open in the pane   API REFACTOR                                      ⌘G
```

The title says who asks: what Claude wants to do, its project folder, and the
Rex session its pane is in. The last row names the pane.

For anything long, multi-line, or a file edit, the review card shows the whole
request in a float: the full command, or the diff of an edit, with hidden
characters highlighted.

## Keys

In the palette:

| Key | Does |
| --- | --- |
| ⌘Y | Allow, once. If the palette can't offer Allow, it opens the review card |
| ⌘N | Deny |
| ⌘D | Deny, and type a note for Claude |
| ⌘R | Open the review card here |
| ⌘G | Go to Claude's pane |
| Enter on the command | Open the review card |
| Esc | Not now. The dialog stays in Claude's pane |

Plain letters can't work in the palette, because its search field takes them.

In the review card: `y` allow, `n` deny, `d` deny with a note, `g` go to the
pane, `esc` later. `j`, `k` and space scroll.

## Install

It needs:

- Rex for Mac 1.0.1 or later
- Claude Code 2.1.322 or later, which reports its status to Rex (OSC 7501) and
  has PermissionRequest hooks
- `jq`
- `python3`, only before Rex 1.1, for the review card. Without it the palette
  still works. Since 1.1, Rex draws the card itself.

It has two halves, and it does nothing until both are in.

1. Give Rex the extension. With [rexpkg](https://github.com/bedirhangull/rexpkg),
   once rex-approve is listed in the
   [plugin registry](https://github.com/bedirhangull/rex-plugin-registry):

   ```sh
   rexpkg install rex-approve
   ```

   Or by hand:

   ```sh
   git clone https://github.com/rashedInt32/rex-approve ~/.config/rex/plugins/rex-approve
   ```

   Add one line to `~/.config/rex/init.lua`, then run `rex config reload`:

   ```lua
   require("plugins.rex-approve").setup()
   ```

   `rex do rex_approve_check` says where it was loaded from, and whether it
   found the review card.

   An older install in `~/.config/rex/extensions/rex-approve` keeps working.

2. Give Claude Code the hook. Either install the plugin:

   ```sh
   claude plugin marketplace add rashedInt32/rex-approve
   claude plugin install rex-approve@rex-approve
   ```

   or add it to `~/.claude/settings.json` yourself:

   ```json
   "hooks": {
     "PermissionRequest": [{
       "matcher": "*",
       "hooks": [{
         "type": "command",
         "command": "\"$HOME/.config/rex/plugins/rex-approve/hooks/rex-approve\"",
         "timeout": 1900
       }]
     }]
   }
   ```

Claude Code reads hooks when a session starts, so restart open sessions.

The plugin and the Rex extension are two copies of the same code: the plugin
runs the hook, and Rex runs the extension. Update both together:

- **Rex:** `rexpkg update rex-approve`, or `git pull` in its folder and then
  `rex config reload`.
- **Claude Code:** `claude plugin marketplace update rex-approve`, then
  `claude plugin update rex-approve@rex-approve`.

If they ever disagree on the palette format, the palette refuses the request
and Claude asks in its pane as usual.

## What it will and won't do

It never says yes on its own. Anything odd, an error, a timeout, or Esc leaves
the answer to Claude's dialog.

- **Allow from the palette is only for what I can read in full.** That means a
  Bash command in plain printable ASCII, short enough to show in a few rows,
  that doesn't ask to leave the sandbox. Newlines, escape codes, bidi marks, lookalike
  characters, file edits and long commands get the review card instead.
- **Rows never cut text off.** The palette's font is proportional, so rows are
  measured by estimated width with room to spare. A space at the edge of a row
  shows as `␣`, so the rows read back as exactly the command.
- **A stray key doesn't answer.**
  - The first row is the command, not Allow, so a stray Enter only opens the
    review card.
  - An Allow or Deny in the first 0.8 s asks again.
  - The review card waits until my typing pauses, and `y` waits until the whole
    request has been on screen.
- **It answers only the ask it showed.** If I answer in Claude's pane, the
  palette or card closes at once. With several agents in one pane, it tracks
  the ask that names this command, file or URL, never Claude's name for the
  tool, which Claude chooses freely.
- **No palette over the pane I'm looking at.** The hook steps aside when all
  three hold:
  - Rex is the frontmost app on this Mac.
  - The app shows the session that holds Claude's pane.
  - That pane is the focused one in the session's active tab.

  It checks once, when Claude asks. If I then switch away, the ask stays in
  the pane.
- **Subagents' asks get a palette too.** Claude shows a subagent's ask in its
  pane only after the hook steps aside. So the palette opens at once and says
  which agent asks, and Esc hands it to Claude's dialog.
- **Claude's deny rules still win.** A hook can't approve what a deny rule
  refuses.
- **Headless `claude -p` runs never get a palette.** The hook checks that the
  Claude running it is the one that owns the pane.

Read it as a guard against mistakes, not a sandbox. A Claude that can run code
could also rewrite these files.

## Settings

`setup` takes one option, `modifier`, the key held in the palette. The default
is `"cmd"`. For ⌃ instead of ⌘:

```lua
require("plugins.rex-approve").setup({ modifier = "ctrl" })
```

With rexpkg, it goes in `~/.config/rex/rexpkg/options.lua`:

```lua
["rex-approve"] = { modifier = "ctrl" },
```

It binds Y, N, D, R and G with that modifier, only in Rex's palette. They do
nothing unless a Claude ask is open.

The hook reads these from its environment. Each must be a whole number, except
`REX_APPROVE_BUSY_S`, and `REX_APPROVE_ACTIVE` and `REX_APPROVE_SLIDE` are 0 or 1. Any other value
turns the hook off, so Claude asks in its pane as usual.

| Variable | Default | Meaning |
| --- | --- | --- |
| `REX_APPROVE_ARM_MS` | 800 | An Allow or Deny faster than this asks again |
| `REX_APPROVE_ROW_EM` | 18 | Palette row width, in estimated em |
| `REX_APPROVE_MAXROWS` | 6 | Longest command the palette may allow, in rows |
| `REX_APPROVE_TIMEOUT` | 1800 | Seconds the palette waits. Keep it under the hook's own timeout (1900) |
| `REX_APPROVE_BUSY_S` | 2 | Wait between tries while another palette is open |
| `REX_APPROVE_ACTIVE` | 0 | 1 opens the palette even over the pane I'm looking at |
| `REX_APPROVE_SLIDE` | 1 | 0 opens the review card in place, with no slide |

## Limits

Rex doesn't say which session the app is showing. So each way into the review
card finds me differently:

- **⌘R runs inside the app.** The app knows my session, and the card opens
  there with the keyboard.
- **A review row picked with Enter or the mouse runs outside the app.** The
  hook reads the session the Mac app shows from the app's preferences, opens
  the card there, and has the app give it the keyboard. If that can't be
  read, it asks the app for a New Floating Pane to learn where I am, then
  puts the card in its place. That pane's shell shows for a moment first.
- **"Open in the pane" picked with Enter or the mouse** may not switch
  sessions in Rex for Mac 1.0.1. ⌘G always does.

The same gap shapes the check for the pane I'm looking at. The Mac app keeps
the session it shows in its preferences, as `Workspace.lastFocusedSession`,
and the hook reads it from there. That key is not a documented API. If a
later Rex drops it, or the hook runs on another machine than the app, the
palette opens over Claude's pane again, as it did before 0.1.5.

The check can't tell that I've left the Mac. If Claude's pane is on screen
with Rex in front and I walk away, the phone gets no palette. Set
`REX_APPROVE_ACTIVE=1` to get one every time.

The review card opens about 16 px low and slides up into place, in about an
eighth of a second. Rex can't animate a float for an extension, so the slide
is eight small moves that ease out. It is off when Rex's Animation Style is
off, when macOS is set to reduce motion, or with `REX_APPROVE_SLIDE=0`.

The review card uses the theme's own named colours. A Rex block can't ask what
the background is, so it can't check their contrast. Before Rex 1.1, the Python
card asks the terminal for its background and text colours, and shades each of
its own until it reads at 4.5:1 or better.

The review card is Mac only. A review picked on the phone opens on the Mac.

One Claude palette shows at a time. Others wait their turn.

## How it works

| File | Role |
| --- | --- |
| `hooks/rex-approve` | The Claude Code PermissionRequest hook. Steps aside if I'm looking at Claude's pane. Else checks that the pane shows this ask, waits for the first answer, prints the decision. |
| `lib/spec.jq` | The palette rows for one ask, and what the hook may accept back. |
| `init.lua` | The Rex side: `rex_approve` shows the palette, `rex_approve_key` takes the ⌘ keys, `rex_approve_check` checks the install. |
| `scripts/watch.lua` | Closes the palette or card when the ask ends in Claude's pane. Event driven, no polling. |
| `scripts/open-card.lua` | Opens the review card for a row picked outside the app: in the session the app shows, or else through the app's own floating pane. |
| `scripts/slide-card.lua` | Slides a card that ⌘R opened up into place. |
| `scripts/show-pane.lua` | Shows Claude's pane, for a row picked outside the app. |
| `lib/card.lua` | The review card, as a Rex block. For Rex 1.1 and later. |
| `lib/card.py` | The same card for older versions of Rex, or if the block can't open. |

On each ask, the hook runs on the Mac where Claude runs:

- **It runs** `rex`, `jq`, `ps`, `lsappinfo`, `defaults` and `plutil`, and
  `python3` for the Python card.
- **It reads** the ask Claude Code hands it, the status of Claude's pane, which
  app is in front, Rex's own preferences, and the macOS reduce-motion setting.
- **It writes** only to a temp folder, which it deletes when the ask ends.
- **It never uses the network** itself.

It does nothing between asks: no polling. On Rex 1.1 and later, Rex keeps the
card's plugin process running, at about 30 MB and no CPU. During an ask, the palette
opens about 150 ms after Claude asks.

## Tests

```sh
bats tests/
```

That needs `bats`, `jq`, `lua`, `perl` and `python3`. The suites cover:

- the hook's decisions, against a fake `rex`
- the Lua actions, against a fake Rex
- the review card against a fake Rex, and the Python card in a real
  pseudo-terminal

## License

MIT
