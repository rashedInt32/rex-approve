# The palette spec for one permission ask: the rows Rex shows, and what the
# hook may accept back. Input is Claude Code's PermissionRequest JSON.
# hooks/rex-approve runs it with these arguments:
#   $pane        the title of Claude's pane            $ask       the ask's status message
#   $label       what Claude calls the ask, such as "Update" for an Edit
#   $em          row width, in estimated em            $maxrows   longest command the palette may allow
#   $timeout     seconds the palette waits             $retry     true after a too-fast answer
#   $review      true if the review card can open      $card_input, $card_fifo   the card's files
#   $alive       a file that exists while the hook waits for an answer
#   $dead        the alive file of a killed hook that still holds the turn, or ""
#   $session     the name of the Rex session that holds Claude's pane
#   $slide       true if the review card should slide into place
# $ask is "" for a subagent's ask, which Claude shows in its pane only after
# the hook returns.
#
# Rows are built from Claude's text here, in jq, so none of it ever reaches a
# shell word or a format string.

# Display only: anything outside printable ASCII becomes a dot. Such text is
# never offered for Allow, so the dot hides nothing that matters.
def shown: gsub("[^ -~]"; "·");

# The palette's font is proportional. Estimate each character's width in em,
# rounding up, so a row of estimated width $em always fits.
def cw:
  if   test("^[ijlI!|',.:;`]$")        then 0.3
  elif test("^[ frt/\\\\()\\[\\]{}\"-]$") then 0.4
  elif test("^[mwMW@%&]$")              then 1.0
  elif test("^[A-Z]$")                  then 0.8
  else 0.65 end;

# Hard breaks, so the rows joined back together are exactly the text.
def rows($budget):
  reduce (split("")[]) as $c ({rows: [], cur: "", w: 0};
    ($c | cw) as $x
    | if .w + $x > $budget and .cur != ""
      then .rows += [.cur] | .cur = $c | .w = $x
      else .cur += $c | .w += $x end)
  | .rows + (if .cur != "" then [.cur] else [] end);

# A space at a row's edge would be invisible. Show it.
def edges: sub("^ "; "␣") | sub(" $"; "␣");

.tool_name as $tool
| (.tool_input // {}) as $in
| (.cwd // "" | sub(".*/"; "")) as $project
| (if $tool == "Bash" then ($in.command // "")
   elif ($in.file_path // "") != "" then $in.file_path
   elif ($in.notebook_path // "") != "" then $in.notebook_path
   elif ($in.url // "") != "" then $in.url
   elif ($in.path // "") != "" then $in.path
   elif $in == {} then "(no arguments)"
   else ($in | tojson) end) as $text
# A row holds at most $em / 0.3 characters, so text past this many can't fit
# in $maxrows rows. Cutting it here keeps a huge request fast.
| (($maxrows + 1) * ($em / 0.3 | ceil)) as $cap
| ($text | .[0:$cap] | shown | rows($em) | map(edges)) as $rows
| ([if $in.dangerouslyDisableSandbox == true then "outside the sandbox" else empty end,
    if $in.run_in_background == true then "in the background" else empty end]) as $flags
| ($tool == "Bash"
   and ($text | test("\\A[ -~]+\\z"))
   and ($rows | length) <= $maxrows
   and $in.dangerouslyDisableSandbox != true) as $ok
| ($pane | shown | .[0:60]) as $where
# The session's name goes in the title, unless it only repeats the project.
| ($session | shown | .[0:30]) as $named
| (if $named != "" and ($named | ascii_downcase) != ($project | ascii_downcase)
   then $named else "" end) as $named
| {
    version: 1,
    ask: $ask,
    alive: $alive,
    dead: $dead,
    allow: $ok,
    timeout: $timeout,
    card: (if $review then {input: $card_input, fifo: $card_fifo, slide: $slide} else null end),
    title: ((if $retry then "Too quick, read it first · " else "" end)
            + "Claude asks: " + ($label | shown)
            + (if $project != "" then " · " + ($project | shown) else "" end)
            + (if $named != "" then " · " + $named else "" end)),
    placeholder: ($in.description // "" | shown | .[0:120]),
    items: (
      # The command first: a stray Enter only opens it in full. ⌘R belongs to
      # the Review row alone, so each key shows once.
      ($rows[0:$maxrows] | to_entries
        | map({id: ("row_" + (.key | tostring)), title: .value, icon: "code"}))
      + (if ($rows | length) > $maxrows
         then [{id: "row_more", title: "… more, in the review card or the pane", icon: "code"}]
         else [] end)
      + (if ($flags | length) > 0
         then [{id: "row_flags", title: ("Runs " + ($flags | join(" and "))), icon: "tag"}]
         else [] end)
      + (if $ok then [{id: "allow", title: "Allow", icon: "terminal", detail: "⌘Y",
                       subtitle: (if ($rows | length) == 1 then "the command above, once"
                                  else "the command above, all of it, once" end)}]
         else [] end)
      + (if $review then [{id: "review", title: "Review in a float…", icon: "document",
                           detail: "⌘R", subtitle: "All of it, in monospace, with keys"}]
         else [] end)
      + [{id: "deny", title: "Deny", subtitle: "Claude is told no", detail: "⌘N"},
         {id: "deny_why", title: "Deny, and tell Claude why…", detail: "⌘D"},
         {id: "goto", title: "Open in the pane", icon: "link", detail: "⌘G",
          subtitle: (if $ok or $review then $where
                     elif $tool == "Bash" then "Too long or unusual to allow from here"
                     else "Review the full request there" end)}]
    )
  }
