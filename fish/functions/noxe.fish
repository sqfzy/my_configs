function __noxe_log --argument-names level message
    set --local configured_level (string lower -- "$NOXE_LOG_LEVEL")

    switch "$configured_level:$level"
        case 'debug:*' 'info:info' 'info:error' 'error:error'
            printf '[noxe] %s: %s\n' (string upper -- "$level") "$message" >&2
    end

    return 0
end

function __noxe_validate_topic --argument-names topic
    if test -z "$topic"
        __noxe_log error 'topic must not be empty'
        return 2
    end

    if string match --quiet --regex '[[:cntrl:]/]' -- "$topic"
        __noxe_log error 'topic must not contain control characters or /'
        return 2
    end
end

function __noxe_escape_yaml_string --argument-names value
    set value (string replace --all "\\" "\\\\" -- "$value")
    string replace --all "\"" "\\\"" -- "$value"
end

function __noxe_write_diary --argument-names file_path title author timestamp
    set --local escaped_title (__noxe_escape_yaml_string "$title")
    set --local escaped_author (__noxe_escape_yaml_string "$author")

    printf '%s\n' \
        '---' \
        "title: \"$escaped_title\"" \
        "author: \"$escaped_author\"" \
        "date: \"$timestamp\"" \
        '---' \
        '' >?"$file_path"
end

function __noxe_find_latest_diary --argument-names diary_directory
    __noxe_log debug "scanning diary_directory=$diary_directory"
    set --local diary_paths (command find "$diary_directory" -maxdepth 1 -type f -name '*.md' -print 2>/dev/null)
    or begin
        __noxe_log error "failed to scan diary directory diary_directory=$diary_directory"
        return 1
    end

    if test (count $diary_paths) -eq 0
        __noxe_log error "no Markdown diaries found diary_directory=$diary_directory"
        return 1
    end

    set --local latest_path
    set --local latest_modified_at
    for diary_path in $diary_paths
        set --local modified_at (command stat -f '%m' "$diary_path" 2>/dev/null)
        or begin
            __noxe_log error "failed to read diary modification time diary_path=$diary_path"
            return 1
        end

        if test -z "$latest_path"; or test "$modified_at" -gt "$latest_modified_at"
            set latest_path "$diary_path"
            set latest_modified_at "$modified_at"
        else if test "$modified_at" -eq "$latest_modified_at"
            set --local lexicographically_latest_path (printf '%s\n%s\n' "$latest_path" "$diary_path" | env LC_ALL=C sort -r | command head -n 1)
            if test "$lexicographically_latest_path" = "$diary_path"
                set latest_path "$diary_path"
            end
        end
    end

    printf '%s\n' "$latest_path"
end

function __noxe_edit_latest_diary --argument-names diary_directory editor
    set --local file_path (__noxe_find_latest_diary "$diary_directory")
    or return $status

    __noxe_log debug "selected latest_diary_path=$file_path"
    __noxe_log info "opening latest_diary_path=$file_path"
    command "$editor" "$file_path"
    set --local editor_status $status
    if test $editor_status -ne 0
        __noxe_log error "editor failed diary_path=$file_path"
        return $editor_status
    end

    __noxe_log debug "completed diary_edit_path=$file_path"
end

function __noxe_print_help
    printf '%s\n' \
        'Usage: noxe [--help] [--] [TOPIC ...]' \
        '       noxe edit' \
        '' \
        'Create a dated Markdown diary and open it in $EDITOR.' \
        'Use "noxe edit" to open the most recently modified Markdown diary.' \
        'When TOPIC is omitted, noxe prompts for it.' \
        'Use "noxe -- edit" to create a diary titled "edit".' \
        '' \
        'Configuration:' \
        '  NOXE_DIARY_DIR  Diary directory (default: $HOME/work_space/my_notes/Diary)' \
        '  NOXE_AUTHOR     Front-matter author (default: git config user.name)' \
        '  NOXE_LOG_LEVEL  error, info, or debug (default: info)' \
        '  EDITOR          Editor executable (default: nvim)'
end

function noxe --description 'Create and open a dated Markdown diary'
    set --local diary_directory "$HOME/work_space/my_notes/Diary"
    set --local log_level info
    set --local editor nvim

    set --query NOXE_DIARY_DIR; and set diary_directory "$NOXE_DIARY_DIR"
    set --query NOXE_LOG_LEVEL; and set log_level (string lower -- "$NOXE_LOG_LEVEL")
    set --query EDITOR; and test -n "$EDITOR"; and set editor "$EDITOR"
    set --local --export NOXE_LOG_LEVEL "$log_level"

    if not contains -- "$log_level" error info debug
        printf '[noxe] ERROR: NOXE_LOG_LEVEL must be error, info, or debug\n' >&2
        return 2
    end

    if test (count $argv) -gt 0; and contains -- "$argv[1]" -h --help
        __noxe_print_help
        return 0
    end

    set --local force_topic false
    if test (count $argv) -gt 0; and test "$argv[1]" = --
        set force_topic true
        set --erase argv[1]
    else if test (count $argv) -gt 0; and string match --quiet -- '-*' "$argv[1]"
        __noxe_log error "unknown option: $argv[1] (use -- before a topic beginning with -)"
        return 2
    end

    if not test -d "$diary_directory"
        __noxe_log error "diary directory does not exist: $diary_directory"
        return 2
    end

    if test "$force_topic" = false; and test (count $argv) -gt 0; and test "$argv[1]" = edit
        if test (count $argv) -ne 1
            __noxe_log error 'edit does not accept arguments'
            return 2
        end
        __noxe_edit_latest_diary "$diary_directory" "$editor"
        return $status
    end

    if not test -w "$diary_directory"
        __noxe_log error "diary directory is not writable: $diary_directory"
        return 2
    end

    set --local topic
    if test (count $argv) -gt 0
        set topic (string join ' ' -- $argv | string trim)
    else
        read --prompt-str 'Diary topic: ' topic
        or begin
            __noxe_log error 'failed to read topic'
            return 2
        end
        set topic (string trim -- "$topic")
    end

    __noxe_validate_topic "$topic"; or return $status

    set --local author
    if set --query NOXE_AUTHOR; and test -n "$NOXE_AUTHOR"
        set author "$NOXE_AUTHOR"
    else
        set author (command git -C "$diary_directory" config user.name 2>/dev/null)
    end
    if test -z "$author"
        __noxe_log error 'author is empty; set NOXE_AUTHOR or git config user.name'
        return 2
    end

    set --local date_prefix (command date '+%Y-%m-%d')
    set --local timestamp (command date '+%Y-%m-%d %H:%M:%S')
    set --local title "$date_prefix $topic"
    set --local file_path "$diary_directory/$title.md"

    __noxe_log debug "creating diary: $file_path"
    if not __noxe_write_diary "$file_path" "$title" "$author" "$timestamp"
        if test -e "$file_path"
            __noxe_log error "diary already exists: $file_path"
        else
            __noxe_log error "failed to create diary: $file_path"
        end
        return 1
    end

    __noxe_log info "created diary: $file_path"
    __noxe_log debug "opening editor: $editor"
    command "$editor" "$file_path"
    set --local editor_status $status
    if test $editor_status -ne 0
        __noxe_log error "editor failed; diary retained at: $file_path"
        return $editor_status
    end

    __noxe_log debug "completed diary creation: $file_path"
end
