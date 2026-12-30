#!/usr/bin/env fish

set --local functions_directory (path resolve (path dirname (status filename))/../functions)
source "$functions_directory/codex-lite.fish"

set --global codex_lite_test_directory (mktemp -d)
set --export CODEX_LITE_TEST_CAPTURE "$codex_lite_test_directory/invocation"
set --export PATH "$codex_lite_test_directory" $PATH

function cleanup --on-event fish_exit
    command rm -rf "$codex_lite_test_directory"
end

for program in codex codex-sessions-mcp uv
    printf '%s\n' '#!/bin/sh' 'printf "%s\n" "${0##*/}" "$@" > "$CODEX_LITE_TEST_CAPTURE"' >"$codex_lite_test_directory/$program"
    command chmod +x "$codex_lite_test_directory/$program"
end

function __codex_lite_api_key
    printf '%s\n' fixture-key
end

function __codex_lite_model_config
    printf '%s\n' 'model="remembered-model"'
end

function assert_backend --argument-names expected
    set --local invocation (cat "$CODEX_LITE_TEST_CAPTURE")
    if test "$invocation[1]" != "$expected"
        printf 'FAIL expected %s, got %s\n' "$expected" "$invocation[1]" >&2
        exit 1
    end
end

function assert_argument --argument-names expected
    if not contains -- "$expected" (cat "$CODEX_LITE_TEST_CAPTURE")
        printf 'FAIL missing argument: %s\n' "$expected" >&2
        exit 1
    end
end

codex-lite
assert_backend codex-sessions-mcp
assert_argument terminal
assert_argument 'model="remembered-model"'

codex-lite resume session-id
assert_backend codex-sessions-mcp
assert_argument resume
assert_argument session-id

codex-lite -m app-server resume session-id
assert_backend codex-sessions-mcp
assert_argument app-server

codex-lite --search -C /tmp fork --last
assert_backend codex-sessions-mcp
assert_argument fork

codex-lite -a never resume session-id
assert_backend codex-sessions-mcp
assert_argument 'approval_policy="never"'

codex-lite -c example=true exec --json prompt
assert_backend codex
assert_argument exec

codex-lite app-server daemon start
assert_backend codex
assert_argument app-server

codex-lite --remote unix:///custom.sock resume session-id
assert_backend codex
assert_argument unix:///custom.sock

codex-lite --no-daemon
assert_backend codex
assert_argument --no-daemon

codex-lite resume --no-daemon session-id
assert_backend codex

codex-lite -- exec
assert_backend codex-sessions-mcp
assert_argument --

function __codex_lite_api_key
    return 23
end
command rm "$CODEX_LITE_TEST_CAPTURE"
codex-lite
if test $status -ne 23; or test -e "$CODEX_LITE_TEST_CAPTURE"
    printf 'FAIL keychain failure must stop before launching Codex\n' >&2
    exit 1
end

codex-lite usage --help
assert_backend uv
assert_argument --help

printf 'PASS shared interactive startup/resume, native commands, explicit transports, model arguments and keychain errors\n'
