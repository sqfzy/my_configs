#!/usr/bin/env fish

set --local project_directory (realpath (path dirname (status filename))/../..)
source "$project_directory/fish/functions/noxe.fish"

set --global noxe_test_temporary_directory (mktemp -d)
set --local temporary_directory "$noxe_test_temporary_directory"
set --local editor_path "$temporary_directory/editor"

function cleanup --on-event fish_exit
    command rm -rf "$noxe_test_temporary_directory"
end

function assert_equals --argument-names actual expected description
    if test "$actual" != "$expected"
        printf 'FAIL: %s\nexpected: %s\nactual: %s\n' "$description" "$expected" "$actual" >&2
        exit 1
    end
end

function assert_nonzero --argument-names exit_status description
    if test "$exit_status" -eq 0
        printf 'FAIL: %s\n' "$description" >&2
        exit 1
    end
end

function write_editor --argument-names editor_path exit_status
    printf '%s\n' \
        '#!/bin/sh' \
        'printf "%s\\n" "$1" > "$NOXE_TEST_EDITOR_CAPTURE"' \
        "exit $exit_status" > "$editor_path"
    chmod +x "$editor_path"
end

function create_diary --argument-names diary_directory file_name timestamp
    set --local file_path "$diary_directory/$file_name"
    touch "$file_path"
    touch -t "$timestamp" "$file_path"
    printf '%s\n' "$file_path"
end

set --local capture_path "$temporary_directory/opened-path"
set --local diary_directory "$temporary_directory/diary"
mkdir "$diary_directory"
set --export NOXE_DIARY_DIR "$diary_directory"
set --export NOXE_AUTHOR 'test author'
set --export NOXE_LOG_LEVEL error
set --export EDITOR "$editor_path"
set --export NOXE_TEST_EDITOR_CAPTURE "$capture_path"

write_editor "$editor_path" 0
set --local older_path (create_diary "$diary_directory" 'older.md' 202601010101)
set --local newer_path (create_diary "$diary_directory" 'newer.md' 202601020101)
noxe edit
assert_equals $status 0 'edit succeeds when diaries exist'
assert_equals (string collect < "$capture_path") "$newer_path" 'edit opens the most recently modified diary'

command rm -f "$diary_directory"/*.md "$capture_path"
set --local tie_a_path (create_diary "$diary_directory" 'a.md' 202601030101)
set --local tie_z_path (create_diary "$diary_directory" 'z.md' 202601030101)
noxe edit
assert_equals $status 0 'edit succeeds when modification times tie'
assert_equals (string collect < "$capture_path") "$tie_z_path" 'edit resolves modification-time ties by descending file name'

command rm -f "$diary_directory"/*.md "$capture_path"
noxe edit
assert_nonzero $status 'edit rejects an empty diary directory'
if test -e "$capture_path"
    printf 'FAIL: edit must not start the editor for an empty diary directory\n' >&2
    exit 1
end

set --local missing_directory "$temporary_directory/missing"
set --export NOXE_DIARY_DIR "$missing_directory"
noxe edit
assert_nonzero $status 'edit rejects a missing diary directory'

set --export NOXE_DIARY_DIR "$diary_directory"
set --local failure_path (create_diary "$diary_directory" 'failure.md' 202601040101)
write_editor "$editor_path" 23
noxe edit
assert_equals $status 23 'edit propagates the editor failure status'

write_editor "$editor_path" 0
command rm -f "$diary_directory"/*.md "$capture_path"
noxe -- edit
assert_equals $status 0 'double dash preserves edit as a diary topic'
set --local created_edit_paths (command find "$diary_directory" -maxdepth 1 -type f -name '* edit.md' -print)
assert_equals (count $created_edit_paths) 1 'double dash creates a diary titled edit'

command rm -f "$capture_path"
noxe edit unexpected
assert_nonzero $status 'edit rejects extra arguments'
if test -e "$capture_path"
    printf 'FAIL: edit must not start the editor when arguments are supplied\n' >&2
    exit 1
end

printf 'PASS: noxe edit behavior\n'
