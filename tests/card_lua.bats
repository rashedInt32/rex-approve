#!/usr/bin/env bats
#
# Tests for lib/card.lua, the review card as a Rex block. Each runs one case
# of tests/card_lua_test.lua, against a fake Rex.
#
# Run: bats tests/card_lua.bats

case_() { run lua "$BATS_TEST_DIRNAME/card_lua_test.lua" "$1"; [ "$status" -eq 0 ] || { echo "$output" >&2; return 1; }; }

@test "block card: a diff keeps every line of both sides" { case_ "a diff keeps every line of both sides"; }
@test "block card: a hook that has gone is left no file" { case_ "a hook that has gone is left no file"; }
@test "block card: a long command wraps and reads back exactly" { case_ "a long command wraps and reads back exactly"; }
@test "block card: a multi-line command keeps its lines" { case_ "a multi-line command keeps its lines"; }
@test "block card: a new file and a fetch show all of it" { case_ "a new file and a fetch show all of it"; }
@test "block card: a non-ASCII letter is shown and highlighted" { case_ "a non-ASCII letter is shown and highlighted"; }
@test "block card: a paste never answers" { case_ "a paste never answers"; }
@test "block card: a plain command has no warning" { case_ "a plain command has no warning"; }
@test "block card: a request it can't read is never allowed" { case_ "a request it can't read is never allowed"; }
@test "block card: a resize means seeing it again" { case_ "a resize means seeing it again"; }
@test "block card: a second key never answers twice" { case_ "a second key never answers twice"; }
@test "block card: a typed sentence answers nothing" { case_ "a typed sentence answers nothing"; }
@test "block card: an early paste counts as typing" { case_ "an early paste counts as typing"; }
@test "block card: an edit of every match, and one that changes nothing" { case_ "an edit of every match, and one that changes nothing"; }
@test "block card: an edit shows as a diff" { case_ "an edit shows as a diff"; }
@test "block card: an odd character in the pane's title is highlighted" { case_ "an odd character in the pane's title is highlighted"; }
@test "block card: another tool shows the hook's JSON, untouched" { case_ "another tool shows the hook's JSON, untouched"; }
@test "block card: d takes a note, then denies with it" { case_ "d takes a note, then denies with it"; }
@test "block card: esc in the note goes back to the keys" { case_ "esc in the note goes back to the keys"; }
@test "block card: esc, q and ctrl+c answer later" { case_ "esc, q and ctrl+c answer later"; }
@test "block card: every printable key counts as typing" { case_ "every printable key counts as typing"; }
@test "block card: files that are not the hook's are never opened" { case_ "files that are not the hook's are never opened"; }
@test "block card: g goes to the pane" { case_ "g goes to the pane"; }
@test "block card: hiding characters show their codes, with a warning" { case_ "hiding characters show their codes, with a warning"; }
@test "block card: it doesn't arm before it is drawn" { case_ "it doesn't arm before it is drawn"; }
@test "block card: lines that look like diff headers are shown" { case_ "lines that look like diff headers are shown"; }
@test "block card: losing the keyboard shows a banner" { case_ "losing the keyboard shows a banner"; }
@test "block card: n denies" { case_ "n denies"; }
@test "block card: paging shows every line before y" { case_ "paging shows every line before y"; }
@test "block card: random text reads back at any width" { case_ "random text reads back at any width"; }
@test "block card: the footer fits a narrow float" { case_ "the footer fits a narrow float"; }
@test "block card: the head says who asks, where and why" { case_ "the head says who asks, where and why"; }
@test "block card: the request is never in the saved state" { case_ "the request is never in the saved state"; }
@test "block card: too small never allows" { case_ "too small never allows"; }
@test "block card: y after a look allows" { case_ "y after a look allows"; }
@test "block card: Y allows too" { case_ "Y allows too"; }
@test "block card: y waits for the end of the request" { case_ "y waits for the end of the request"; }

@test "block card: an answer file outside the request's folder is refused" { case_ "an answer file outside the request's folder is refused"; }

@test "block card: this file runs every case" {
  lua "$BATS_TEST_DIRNAME/card_lua_test.lua" --list | while IFS= read -r n; do
    grep -qF "case_ \"$n\"" "$BATS_TEST_FILENAME" || { echo "not run: $n" >&2; exit 1; }
  done
}

# A character shown as itself must be one you can see. Unicode's categories
# decide, from Python, as in lib/card.py.
@test "block card: nothing that can hide is shown as itself" {
  lua "$BATS_TEST_DIRNAME/card_lua_test.lua" --visible > "$BATS_TEST_TMPDIR/visible"
  [ -s "$BATS_TEST_TMPDIR/visible" ]
  python3 -I - "$BATS_TEST_TMPDIR/visible" <<'PY'
import sys, unicodedata as u
bad = [hex(c) for c in map(int, open(sys.argv[1])) if chr(c).isspace() or u.category(chr(c)) in
       ("Cc", "Cf", "Cs", "Co", "Cn", "Zs", "Zl", "Zp", "Mn", "Me", "Mc")]
print(bad); sys.exit(bool(bad))
PY
}
