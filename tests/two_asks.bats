#!/usr/bin/env bats
#
# Two Claude sessions ask at the same moment. Runs two real hooks side by side
# against a fake `rex` that, like Rex, shows one palette at a time and answers
# "busy" to the other.
#
# The rule under test: an answer reaches only the ask it was given to, and the
# other one still gets its turn.
#
# Run: bats tests/two_asks.bats

HOOK="${HOOK:-$BATS_TEST_DIRNAME/../hooks/rex-approve}"

setup() {
  D="$(mktemp -d)"
  export D
  mkdir -p "$D/bin"
  # Files in $D steer it, one set per pane (a, b):
  #   ask-a      the ask's status message, while the pane is asking
  #   pick-a     what I pick in a's palette, once the test writes it
  #   lock/      a palette is on screen; opened lists whose, in order
#   holder     the alive file of the ask whose turn it is, as init.lua keeps it
#   dead       each turn a hook said was dead
#   palette-a  the process behind a's palette
  cat > "$D/bin/rex" <<'FAKE'
#!/usr/bin/env bash
p=${REX_BLOCK#block:}
argsfile() { for a in "$@"; do case "$a" in @*) printf '%s' "${a#@}" ;; esac; done; }
case "$1 $2" in
  "block call")
    case "$*" in *program_status*)
      if [ -f "$D/ask-$p" ]; then
        jq -cn --arg m "$(cat "$D/ask-$p")" --argjson o "$(cat "$D/owner")" \
          '{records: [{state: "blocked", kind: "permission", msg: $m, owner: {pid: $o}}]}'
      else echo '{"records":[]}'; fi ;;
    esac ;;
  "do rex_approve")
    args=$(argsfile "$@")
    dead=$(jq -r '.spec | fromjson | .dead' "$args")
    if [ -n "$dead" ]; then
      echo "$dead" >> "$D/dead"
      [ "$dead" = "$(cat "$D/holder")" ] && rmdir "$D/lock"
    fi
    if ! mkdir "$D/lock" 2>/dev/null; then
      echo "$p" >> "$D/busy"; jq -cn --arg h "$(cat "$D/holder")" '{why: "busy", holder: $h}'; exit
    fi
    trap 'rmdir "$D/lock"; exit 1' TERM
    jq -r '.spec | fromjson | .alive' "$args" > "$D/holder"
    echo "$$" > "$D/palette-$p"
    cp "$(argsfile "$@")" "$D/args-$p.json"
    echo "$p" >> "$D/opened"
    until [ -f "$D/pick-$p" ]; do sleep 0.02; done
    rmdir "$D/lock"; cat "$D/pick-$p" ;;
  "do "*watch.lua)
    pid=$(jq -r .pid "$(argsfile "$@")")
    while [ -f "$D/ask-$p" ]; do sleep 0.02; done
    kill "$pid" ;;
esac
FAKE
  printf '#!/usr/bin/env bash\necho com.apple.finder\n' > "$D/bin/lsappinfo"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$D/bin/defaults"
  chmod +x "$D/bin/"*
  echo "$$" > "$D/owner"
  export REX_APPROVE_ARM_MS=0 REX_APPROVE_BUSY_S=0.05
}

teardown() {
  local p
  for p in ${pids:-} $(cat "$D"/palette-* 2>/dev/null); do kill "$p" 2>/dev/null || true; done
  [ -n "${left:-}" ] && rm -rf "$left"
  rm -rf "$D"
}

start() { # <pane> <command>: Claude in this pane asks
  echo "approve Bash: $2" > "$D/ask-$1"
  jq -cn --arg c "$2" '{tool_name: "Bash", cwd: "/w/proj", tool_input: {command: $c}}' |
    env PATH="$D/bin:$PATH" REX_BLOCK="block:$1" bash "$HOOK" > "$D/out-$1" 2>/dev/null 3>&- &
  eval "pid_$1=$!"
  pids="${pids:-} $!"
}
pick() { echo "$2" > "$D/pick-$1.new"; mv "$D/pick-$1.new" "$D/pick-$1"; }
until_() { # <seconds> <test...>
  local i n=$(($1 * 50)); shift
  for ((i = 0; i < n; i++)); do "$@" && return 0; sleep 0.02; done
  echo "never happened: $*" >&2; return 1
}
opened() { [ "$(cat "$D/opened" 2>/dev/null | tr -d '\n')" = "$1" ]; }
waiting() { grep -qx "$1" "$D/busy" 2>/dev/null; }
alive() { kill -0 "$1" 2>/dev/null; }
ended() { ! alive "$1"; }
decision() { if [ -s "$D/out-$1" ]; then jq -r '.hookSpecificOutput.decision.behavior' "$D/out-$1"; else echo silent; fi; }
shows() { jq -r '.spec | fromjson | .items[0].title' "$D/args-$1.json"; }

# a's palette is up, and b has been told busy at least once.
both_ask() {
  start a 'git push origin main'
  until_ 5 opened a
  start b 'rm -r build'
  until_ 5 waiting b
}

@test "two asks at the same instant: one palette, never two" {
  start a 'git push origin main'
  start b 'rm -r build'
  until_ 5 test -s "$D/busy"
  [ "$(wc -l < "$D/opened")" -eq 1 ]
}

@test "approving one leaves the other unanswered, then its own palette opens" {
  both_ask
  pick a '{"choice":"allow"}'
  until_ 5 ended "$pid_a"
  [ "$(decision a)" = allow ]
  until_ 5 opened ab
  [ "$(decision b)" = silent ]
  alive "$pid_b"
  [ "$(shows b)" = 'rm -r build' ]
  pick b '{"choice":"deny"}'
  until_ 5 ended "$pid_b"
  [ "$(decision b)" = deny ]
  [ "$(decision a)" = allow ]
}

@test "Esc on one still gives the other its turn" {
  both_ask
  pick a '{"why":"cancelled"}'
  until_ 5 opened ab
  [ "$(decision a)" = silent ]
  alive "$pid_b"
}

@test "answering one in its pane closes its palette and opens the other's" {
  both_ask
  rm "$D/ask-a"
  until_ 5 ended "$pid_a"
  [ "$(decision a)" = silent ]
  until_ 5 opened ab
}

@test "answering the waiting one in its pane: it never opens a palette" {
  both_ask
  rm "$D/ask-b"
  until_ 5 ended "$pid_b"
  [ "$(decision b)" = silent ]
  opened a
  alive "$pid_a"
  pick a '{"choice":"allow"}'
  until_ 5 ended "$pid_a"
  [ "$(decision a)" = allow ]
}

@test "a killed hook keeps its turn while its palette is still up, and no longer" {
  both_ask
  left=$(dirname "$(cat "$D/holder")")   # a killed hook leaves its folder
  kill -9 "$pid_a"
  until_ 5 ended "$pid_a"
  : > "$D/busy"
  until_ 5 waiting b; : > "$D/busy"; until_ 5 waiting b; : > "$D/busy"; until_ 5 waiting b
  alive "$(cat "$D/palette-a")"
  [ ! -e "$D/dead" ]                     # a's palette still takes keys
  opened a
  kill -9 "$(cat "$D/palette-a")"
  until_ 5 opened ab
  pick b '{"choice":"allow"}'
  until_ 5 ended "$pid_b"
  [ "$(decision b)" = allow ]
}
