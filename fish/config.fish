fish_add_path --global --move \
    "$HOME/.local/bin" \
    /opt/homebrew/bin \
    /opt/homebrew/sbin

# Prevent macOS tar from creating AppleDouble ._* metadata files.
set -gx COPYFILE_DISABLE 1

if status is-interactive
    starship init fish | source
end


# Added by Antigravity CLI installer
set -gx PATH "/Users/sqfzy/.local/bin" $PATH
