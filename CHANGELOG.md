# Changelog

## 0.2.2 (2026-12-31)

With two Claude sessions asking at once, the ⌘ keys could follow the ask that
was waiting, not the one on screen. Now one ask holds the keys at a time, and
the others wait without opening a palette.

- ⌘Y could close the palette and approve nothing. ⌘R could open the other
  ask's review card, which then stayed open.
- With a second device connected, ⌘Y for one ask could allow the other, if
  that one was cancelled there within 2 seconds.
- An ask keeps its turn while I type a deny note.
- If a hook is killed outright, the next ask takes its turn once the killed
  hook's palette is gone too.

Update the Claude plugin and the Rex extension together.

## 0.2.1 (2026-12-24)

- An ask that came while Rex was behind another app could vanish. The click
  that brought Rex forward also closed the palette, and the hook read that as
  Esc. Now the palette opens once more. After that, Esc is final.

## 0.2.0 (2026-12-22)

On Rex 1.1 and later, the review card is a Rex block written in Lua
(`lib/card.lua`), so it no longer needs Python. Same layout, same keys, same
rules about what counts as an answer. Rex 1.1 is a preview for now, and its
block API isn't documented yet.

- Older versions of Rex still get the Python card. So does a card whose block
  can't open.
- The block uses the theme's own named colours. It can't ask what the
  background is, so it can't check their contrast as the Python card does.
- A deny note is typed in Rex's own prompt, at the bottom of the card.
- A paste never answers.
- When the hook can't tell which session I'm in, it still asks the app for a
  floating pane, but now only to learn the session. The card then opens in its
  place, and no command is typed into a shell.

Update the Claude plugin and the Rex extension together.

## 0.1.10 (2026-12-20)

The review card slides up into place. It opens about 16 px low and moves up
in eight small steps that ease out, over about an eighth of a second. Moving
a float doesn't resize its terminal, so the card isn't redrawn on the way.

- It slides however it was opened: by ⌘R or ⌘Y, or by Enter on a row.
- No slide when Rex's Animation Style is off, when macOS is set to reduce
  motion, or with `REX_APPROVE_SLIDE=0`.
- Rex's config Lua has no timers, so a card ⌘R opens is slid by a script the
  hook runs, `scripts/slide-card.lua`.

## 0.1.9 (2026-12-20)

Enter on a review row opens the card with no shell first when Claude's pane
is in another session, which is the usual case. 0.1.8 only managed it when
the pane was in the session on screen. A Rex script can open a float only in
the session it runs against, so the hook now runs the script against the
session the Mac app shows. Before, the open was refused and the card fell
back to the shell.

## 0.1.8 (2026-12-20)

A review row picked with Enter or the mouse no longer shows a shell first.
The card used to be typed into a new floating pane's shell, so the prompt and
the command showed for about half a second. The hook now reads the session
the Mac app shows, as it does for the active pane check, and opens the card
there directly. The old way stays as the fallback.

## 0.1.7 (2026-12-20)

The review card reads in a light theme. Its colours were fixed, and chosen
for a dark background: on a cream one the labels were near white, and the
lime, cyan and pink were too pale.

- The card asks the terminal for its background and text colours, and shades
  every colour until it reads on that background at 4.5:1 or better (WCAG AA).
  The warning block stands out from the page at 3:1 or better.
- A terminal that doesn't answer gets the theme's own named colours.
- A colour report that arrives late, or in pieces, is never taken for keys.
  Its letters include `d` and `g`.
- The dots between session, pane and folder in the header were highlighted
  as odd characters. They are the card's own, and no longer are.

## 0.1.6 (2026-12-19)

The palette's title names the Rex session that asks, after the project
folder: "Claude asks: Bash · my-project · API WORK". The review card's header
says it too. A session named like the project is not said twice.

## 0.1.5 (2026-12-19)

No palette opens while I'm looking at Claude's pane: its dialog is already in
front of me. The hook steps aside when Rex is the frontmost app, the app
shows the pane's session, and the pane is the focused one in the active tab.

Rex has no API for the session the app shows. The hook reads it from the Mac
app's preferences, `Workspace.lastFocusedSession`. If that can't be read, the
palette opens as before. `REX_APPROVE_ACTIVE=1` brings the old behaviour back.

## 0.1.4 (2026-12-19)

The review card gets the keyboard when I open it with Enter on its row, as it
already did with ⌘R. As the palette closes, Rex gives the keyboard back to the
pane I was in. The hook now waits for the palette to finish closing before it
opens the card, then has the app select the session again.

## 0.1.3 (2026-12-19)

⌘R shows once, on the Review row. The command row showed it too, so the
palette listed ⌘R twice. Enter on the command row still opens the review card.

## 0.1.2 (2026-12-19)

Found by a probe of every kind of ask a real Claude makes.

- An ask is matched by what it acts on (the command, file, URL or path),
  never by Claude's name for the tool. Claude names tools its own way: an MCP
  ask reads "approve superlogical - list_docs (MCP)", with no tool name at all.
- The palette and the review card name the ask the way Claude does.
- A subagent's ask gets a palette. Claude shows it in its pane only after the
  hook returns, so the palette opens at once, says which agent asks, and Esc
  hands it to Claude's dialog. The hook used to look for it, find nothing, and
  step aside.
- A headless `claude -p` started from a Rex pane gets no palette: the hook
  checks that the pane's Claude is the one running it.
- The ⌘ keys act only while the hook behind the palette is still running. It
  keeps an alive file for that, instead of reading the pane's status.
- A tool with no arguments shows "(no arguments)", not `{}`. Whitespace in a
  command is compared loosely, since Claude shows a newline as a space.

## 0.1.1 (2026-12-19)

File edits now get a palette. Claude reports an edit ask by a display name,
"approve Update: <file>", not the tool's own name, so the hook missed it and
left it to the pane. It now matches an ask by what it acts on: the command,
file or URL at the end of the message.

## 0.1.0 (2026-12-19)

First release: the palette, one-press keys, the review card, the watcher,
and the Claude Code plugin.
