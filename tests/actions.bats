#!/usr/bin/env bats
#
# Tests for the extension's Lua actions (init.lua), run against a fake Rex by
# tests/actions_test.lua. The ones that matter most: a key's choice counts
# only for the palette close it caused, so Esc or a timeout never becomes an
# allow, and keys count only while the hook behind the palette is alive.
#
# Run: bats tests/actions.bats    (needs lua)

setup() { cd "$BATS_TEST_DIRNAME/.."; }
case_() { run lua tests/actions_test.lua "$1"; [ "$status" -eq 0 ] || { echo "$output" >&2; return 1; }; }

@test "a picked row is returned"                          { case_ a_picked_row_is_returned; }
@test "⌘Y answers allow"                                  { case_ cmd_y_answers_allow; }
@test "a key from a script is ignored"                    { case_ a_key_from_a_script_is_ignored; }
@test "a later Esc is not the key"                        { case_ a_later_esc_is_not_the_key; }
@test "a timeout is not the key"                          { case_ a_timeout_is_not_the_key; }
@test "the first key wins"                                { case_ the_first_key_wins; }
@test "a key with no ask open does nothing"               { case_ a_key_with_no_ask_open_does_nothing; }
@test "⌘R opens the card where I am"                      { case_ cmd_r_opens_the_card_where_i_am; }
@test "⌘R refuses files that are not the hook's"          { case_ cmd_r_refuses_files_that_are_not_the_hooks; }
@test "⌘Y without allow reviews instead"                  { case_ cmd_y_without_allow_reviews_instead; }
@test "⌘R without a card does nothing"                    { case_ cmd_r_without_a_card_does_nothing; }
@test "⌘G shows Claude's pane from inside the app"        { case_ cmd_g_shows_claudes_pane_from_inside_the_app; }
@test "a picked goto row is left to the hook"             { case_ a_picked_goto_row_is_left_to_the_hook; }
@test "a killed palette does not keep the keys"           { case_ a_killed_palette_does_not_keep_the_keys; }
@test "a late palette does not clear a newer one"         { case_ a_late_palette_does_not_clear_a_newer_one; }
@test "a spec from another version is refused"            { case_ a_spec_from_another_version_is_refused; }
@test "a spec without an alive file is refused"           { case_ a_spec_without_an_alive_file_is_refused; }
@test "a card block is always returned"                   { case_ a_card_block_is_always_returned; }
@test "two asks: the key answers the one on screen"       { case_ two_asks_the_key_answers_the_one_on_screen; }
@test "two asks: ⌘R opens the card of the one on screen"  { case_ two_asks_cmd_r_opens_the_card_of_the_one_on_screen; }
@test "two asks: a key for one never allows the other"    { case_ two_asks_a_key_for_one_never_allows_the_other; }
@test "two asks: the second gets the keys in its turn"    { case_ two_asks_the_second_gets_the_keys_in_its_turn; }
@test "two asks: a note keeps its turn"                   { case_ two_asks_a_note_keeps_its_turn; }
@test "a dead hook's ask gives up its turn"               { case_ a_dead_hooks_ask_gives_up_its_turn; }
@test "busy with another palette keeps nothing"           { case_ busy_with_another_palette_keeps_nothing; }
@test "deny with a note"                                  { case_ deny_with_a_note; }
@test "deny with a note, then Esc"                        { case_ deny_with_a_note_then_esc; }
@test "a bad spec is refused"                             { case_ a_bad_spec_is_refused; }
@test "keys are bound with ⌘"                             { case_ keys_are_bound_with_cmd; }
@test "setup moves the keys to ⌃"                         { case_ setup_moves_the_keys_to_ctrl; }
@test "it finds its own folder and card"                  { case_ it_finds_its_own_folder; }
@test "with the hook's word the card opens low, to slide"  { case_ with_the_hooks_word_the_card_opens_low_to_slide; }
@test "without the hook's word the card opens in place"   { case_ without_the_hooks_word_the_card_opens_in_place; }
@test "a card that did not open has nothing to slide"     { case_ a_card_that_did_not_open_has_nothing_to_slide; }
@test "on Rex 1.1 the card is a block"                    { case_ on_rex_1_1_the_card_is_a_block; }
@test "if the block can't open, the Python card does"     { case_ if_the_block_cannot_open_the_python_card_does; }
