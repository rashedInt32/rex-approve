# Changelog

## 0.1.1 (2026-12-19)

File edits now get a palette. Claude reports an edit ask by a display name,
"approve Update: <file>", not the tool's own name, so the hook missed it and
left it to the pane. It now matches an ask by what it acts on: the command,
file or URL at the end of the message.

## 0.1.0 (2026-12-19)

First release: the palette, one-press keys, the review card, the watcher,
and the Claude Code plugin.
