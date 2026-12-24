#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen
#
# Tests for generate.sh — the documents that stow.sh makes from the usage text,
# and the install of these files. Each test has its own source and home directory.

ROOT="$BATS_TEST_DIRNAME/.."
STOW_SH="$ROOT/bin/stow.sh"

setup_file() {
    local shell
    for shell in bash zsh fish; do
        "$STOW_SH" --completion "$shell" > "$BATS_FILE_TMPDIR/completion.$shell"
    done
    "$STOW_SH" --man > "$BATS_FILE_TMPDIR/stow.sh.1"
}

setup() {
    bats_require_minimum_version 1.5.0
    TEST_DIR="$(cd "$(mktemp -d)" && pwd -P)"
    SOURCE_DIR="$TEST_DIR/dotfiles"
    export HOME="$TEST_DIR/home"
    mkdir -p "$HOME" "$SOURCE_DIR"/{vim,bash,"my pkg",tools/git,tools/vim,dot-config,.hidden}
    unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_BIN_HOME XDG_RUNTIME_DIR
    unset MAKEFLAGS MAKEOVERRIDES MFLAGS MAKELEVEL
    source "$ROOT/src/log.sh"
    source "$ROOT/src/path.sh"
    source "$ROOT/src/version.sh"
    source "$ROOT/src/args.sh"
    source "$ROOT/src/xdg.sh"
    source "$ROOT/src/generate.sh"
}

teardown() {
    cd "$BATS_TEST_DIRNAME"
    rm -rf "$TEST_DIR"
}

# Print the packages for a command line, sorted and with "|" after each name.
#
# Usage: packages [word ...]
packages() {
    "$STOW_SH" --complete-packages "$@" 2>&1 | LC_ALL=C sort | tr '\n' '|'
}

# Complete a command line with the bash script, as readline calls it.
#
# Usage: complete_bash "line" [word ...]
#   line — the text after the command name, up to the cursor
#   word — the words that readline makes of the text
# Sets: COMPREPLY, and REPLIES: the replies sorted, with "|" after each one
complete_bash() {
    local COMP_LINE="$STOW_SH $1"
    local COMP_POINT="${#COMP_LINE}"
    shift
    local -a COMP_WORDS=("$STOW_SH" "$@")
    local COMP_CWORD="$#"
    source "$BATS_FILE_TMPDIR/completion.bash"
    _stow_sh
    REPLIES=""
    [[ ${#COMPREPLY[@]} -eq 0 ]] || REPLIES="$(printf '%s\n' "${COMPREPLY[@]}" | LC_ALL=C sort | tr '\n' '|')"
    echo "line: $COMP_LINE, replies: $REPLIES"
}

# --- Usage text ---

@test "__read_usage: makes a record of each part of the text" {
    stow_sh::usage_text() {
        cat << 'TEXT'

tool — a summary

Usage:
  tool [OPTIONS]

First line
second line.

Group:
  -a, --all                 Take all,
                            and more
      --size N, --size=N
                            The size

  A note on
  two lines.

Examples:
  tool -a b                 Do it
TEXT
    }
    stow_sh::__read_usage
    [ "${_stow_sh_usage_kinds[*]}" = "text heading syntax text heading entry entry text heading entry" ]
    [ "${_stow_sh_usage_heads[2]}" = "tool [OPTIONS]" ]
    [ "${_stow_sh_usage_texts[3]}" = "First line second line." ]
    [ "${_stow_sh_usage_heads[5]}" = "-a, --all" ]
    [ "${_stow_sh_usage_texts[5]}" = "Take all, and more" ]
    [ "${_stow_sh_usage_heads[6]}" = "--size N, --size=N" ]
    [ "${_stow_sh_usage_texts[6]}" = "The size" ]
    [ "${_stow_sh_usage_texts[7]}" = "A note on two lines." ]
    [ "${_stow_sh_usage_heads[9]}" = "tool -a b" ]
    [ "${_stow_sh_usage_texts[9]}" = "Do it" ]
}

@test "__usage_options: gives the spellings, the value and a short description" {
    stow_sh::__usage_options
    local i found=0
    for i in "${!_stow_sh_option_spellings[@]}"; do
        case "${_stow_sh_option_spellings[i]}" in
            "-t --target --target=")
                [ "${_stow_sh_option_values[i]}" = DIR ]
                [ "${_stow_sh_option_briefs[i]}" = "Target directory for symlinks" ]
                found=$((found + 1))
                ;;
            "-S --stow")
                [ -z "${_stow_sh_option_values[i]}" ]
                found=$((found + 1))
                ;;
            --no-xdg)
                [ "${_stow_sh_option_briefs[i]}" = "Don't treat XDG directories as fold barriers" ]
                found=$((found + 1))
                ;;
        esac
    done
    [ "$found" -eq 3 ]
}

@test "__usage_options: no option is without a description, and no description is cut in parentheses" {
    stow_sh::__usage_options
    local brief open close
    for brief in "${_stow_sh_option_briefs[@]}"; do
        echo "brief: $brief"
        [ -n "$brief" ]
        open="${brief//[^(]/}" close="${brief//[^)]/}"
        [ "${#open}" -eq "${#close}" ]
    done
}

# --- --completion ---

@test "completion: prints a script for each shell, and nothing on stderr" {
    local shell
    for shell in bash zsh fish; do
        run --separate-stderr "$STOW_SH" --completion "$shell"
        [ "$status" -eq 0 ]
        [[ "$output" == *"$shell completion for stow.sh"* ]]
        [ -z "$stderr" ]
        [ "$output" = "$("$STOW_SH" "--completion=$shell")" ]
    done
}

@test "completion: an unknown shell or a missing value is an error" {
    local args
    for args in "--completion tcsh" "--completion=tcsh"; do
        # shellcheck disable=SC2086
        run --separate-stderr "$STOW_SH" $args
        [ "$status" -eq 1 ]
        [ -z "$output" ]
        [ "$stderr" = "[ERR] Invalid shell: 'tcsh' (expected bash, zsh or fish)" ]
    done
    for args in "--completion" "--completion="; do
        run --separate-stderr "$STOW_SH" "$args"
        [ "$status" -eq 1 ]
        [ -z "$output" ]
        [ "$stderr" = "[ERR] Option --completion requires a value" ]
    done
}

@test "completion: each script holds every option of the usage text" {
    local spelling name script="$BATS_FILE_TMPDIR/completion"
    stow_sh::__usage_options
    for spelling in ${_stow_sh_option_spellings[*]}; do
        echo "spelling: $spelling"
        name="${spelling%=}"
        grep -q -E -e "^        (-.* )?${spelling}( |\$)" "$script.bash"
        grep -q -E -e "^        '\*${name}[]=+[-]" "$script.zsh"
        if [[ "$name" == --* ]]; then
            grep -q -E -e "^complete .* -l ${name#--} " "$script.fish"
        else
            grep -q -E -e "^complete .* -s ${name#-} " "$script.fish"
        fi
    done
}

@test "completion: the internal option is no candidate, and not in the help" {
    local shell
    # The only place is the call of the program.
    for shell in bash zsh fish; do
        [ "$(grep -c -e '--complete-packages' "$BATS_FILE_TMPDIR/completion.$shell")" -eq 1 ]
        grep -q -e '--complete-packages .*2> *[/]dev/null' "$BATS_FILE_TMPDIR/completion.$shell"
    done
    complete_bash "--comp" --comp
    [ "$REPLIES" = "--completion|" ]
    run "$STOW_SH" --help
    [[ "$output" != *"--complete-packages"* ]]
}

@test "completion: each shell accepts its script" {
    local shell missing=""
    bash -n "$BATS_FILE_TMPDIR/completion.bash"
    if command -v zsh > /dev/null; then
        zsh -n "$BATS_FILE_TMPDIR/completion.zsh"
    else
        missing+=" zsh"
    fi
    if command -v fish > /dev/null; then
        fish --no-execute "$BATS_FILE_TMPDIR/completion.fish"
    else
        missing+=" fish"
    fi
    [ -z "$missing" ] || skip "not installed:$missing"
}

@test "completion: the bundle prints the same scripts" {
    local shell
    "$ROOT/scripts/bundle.sh" "$TEST_DIR/stow.sh"
    for shell in bash zsh fish; do
        "$TEST_DIR/stow.sh" --completion "$shell" | cmp - "$BATS_FILE_TMPDIR/completion.$shell"
    done
    cd "$SOURCE_DIR"
    [ "$("$TEST_DIR/stow.sh" --complete-packages "" | wc -l)" -eq 5 ]
}

# --- --complete-packages ---

@test "complete-packages: prints the packages of each spelling of the source directory" {
    local all="bash|dot-config|my pkg|tools|vim|"
    cd "$TEST_DIR"
    [ "$(packages -d "$SOURCE_DIR" "")" = "$all" ]
    [ "$(packages "-d$SOURCE_DIR" "")" = "$all" ]
    [ "$(packages "-vd$SOURCE_DIR" "")" = "$all" ]
    [ "$(packages -vd "$SOURCE_DIR" "")" = "$all" ]
    [ "$(packages --dir "$SOURCE_DIR" "")" = "$all" ]
    [ "$(packages "--dir=$SOURCE_DIR" "")" = "$all" ]
    [ "$(packages -d dotfiles "")" = "$all" ]
    [ "$(packages -d "$TEST_DIR" --dir dotfiles -S vim "")" = "$all" ]
}

@test "complete-packages: the source directory is the current directory by default" {
    cd "$SOURCE_DIR"
    [ "$(packages "")" = "bash|dot-config|my pkg|tools|vim|" ]
    [ "$(packages)" = "bash|dot-config|my pkg|tools|vim|" ]
    # The last word is under the cursor, so it is no option yet.
    [ "$(packages --dir=tools)" = "bash|dot-config|my pkg|tools|vim|" ]
}

@test "complete-packages: a leading ~ is the home directory" {
    mkdir -p "$HOME/dots/zed"
    [ "$(packages -d '~/dots' "")" = "zed|" ]
    [ "$(packages '--dir=~' "")" = "dots|" ]
    [ "$(packages -d '~root' "")" = "" ]
}

@test "complete-packages: --dotfiles hides the dot- directories" {
    cd "$SOURCE_DIR"
    [ "$(packages --dotfiles "")" = "bash|my pkg|tools|vim|" ]
}

@test "complete-packages: a hidden directory needs a dot in the last component" {
    mkdir "$SOURCE_DIR/tools/.secret"
    ln -s vim "$SOURCE_DIR/.link"
    cd "$SOURCE_DIR"
    [ "$(packages .)" = ".hidden|bash|dot-config|my pkg|tools|vim|" ]
    [ "$(packages tools/)" = "tools/git|tools/vim|" ]
    [ "$(packages tools/.s)" = "tools/.secret|tools/git|tools/vim|" ]
}

@test "complete-packages: a word with a slash gives the directories one level down" {
    [ "$(packages -d "$SOURCE_DIR" tools/v)" = "tools/git|tools/vim|" ]
    [ "$(packages -d "$SOURCE_DIR" nowhere/)" = "" ]
}

@test "complete-packages: the scan for options stops at --" {
    cd "$SOURCE_DIR"
    [ "$(packages -- -d /nowhere "")" = "bash|dot-config|my pkg|tools|vim|" ]
    [ "$(packages -d "$SOURCE_DIR/tools" -- "")" = "git|vim|" ]
}

@test "complete-packages: a problem gives no output and no error" {
    local -a dirs=("$TEST_DIR/nowhere" "" -x "$TEST_DIR/file")
    local dir
    touch "$TEST_DIR/file"
    cd "$HOME"
    for dir in "${dirs[@]}"; do
        run --separate-stderr "$STOW_SH" --complete-packages -d "$dir" ""
        [ "$status" -eq 0 ]
        [ -z "$output" ]
        [ -z "$stderr" ]
    done
}

@test "complete-packages: a failing discovery gives no output and no error" {
    stow_sh::__discover_packages() {
        echo "permission denied" >&2
        return 1
    }
    run --separate-stderr stow_sh::complete_packages -d "$SOURCE_DIR" ""
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ -z "$stderr" ]
}

@test "complete-packages: accepts a source directory that starts with a hyphen" {
    mkdir -p "$HOME/-x/pkg"
    cd "$HOME"
    [ "$(packages -d -x "")" = "pkg|" ]
}

@test "complete-packages: leaves out a name with a newline" {
    mkdir "$SOURCE_DIR/"$'new\nline'
    [ "$(packages -d "$SOURCE_DIR" "")" = "bash|dot-config|my pkg|tools|vim|" ]
}

@test "complete-packages: evaluates no word and changes nothing" {
    cd "$SOURCE_DIR"
    local before
    before="$(find "$TEST_DIR" -exec ls -ld {} + | sort)"
    [ -z "$(packages -d '$(touch marker)' "")" ]
    [ -z "$(packages -d '`touch marker`' "")" ]
    [ -z "$(packages '$(touch marker)/')" ]
    packages -d 'x[$(touch marker)]' '$(touch marker)'
    [ "$(find "$TEST_DIR" -exec ls -ld {} + | sort)" = "$before" ]
}

# --- The bash script ---

@test "bash completion: completes the options" {
    complete_bash "--co" --co
    [ "$REPLIES" = "--color=|--completion|" ]
    complete_bash "-S vim --ad" -S vim --ad
    [ "$REPLIES" = "--adopt|" ]
    complete_bash "--dir" --dir
    [ "$REPLIES" = "--dir|--dir=|" ]
    complete_bash "-" -
    [ "${#COMPREPLY[@]}" -gt 30 ]
}

@test "bash completion: completes the words of a value" {
    complete_bash "--color=al" --color = al
    [ "$REPLIES" = "always|" ]
    # The replaced text is empty when the cursor follows the "=".
    complete_bash "--color=" --color =
    [ "$REPLIES" = "always|auto|never|" ]
    complete_bash "--completion fi" --completion fi
    [ "$REPLIES" = "fish|" ]
    complete_bash "--completion=" --completion =
    [ "$REPLIES" = "bash|fish|zsh|" ]
    # A user can take "=" out of COMP_WORDBREAKS.
    complete_bash "--color=al" --color=al
    [ "$REPLIES" = "--color=always|" ]
}

@test "bash completion: completes only directories after a directory option" {
    cd "$SOURCE_DIR"
    touch vfile
    complete_bash "-d v" -d v
    [ "$REPLIES" = "vim|" ]
    complete_bash "-vt v" -vt v
    [ "$REPLIES" = "vim|" ]
    complete_bash "--target=v" --target = v
    [ "$REPLIES" = "vim|" ]
    complete_bash "--target=" --target =
    [ "$REPLIES" = "$(find . -mindepth 1 -maxdepth 1 -type d | sed 's|^\./||' | LC_ALL=C sort | tr '\n' '|')" ]
    complete_bash "-tv" -tv
    [ "$REPLIES" = "-tvim/|" ]
    complete_bash "--dir=v" --dir=v
    [ "$REPLIES" = "--dir=vim/|" ]
}

@test "bash completion: completes the packages of the source directory" {
    cd "$SOURCE_DIR"
    complete_bash "" ""
    [ "$REPLIES" = 'bash|dot-config|my\ pkg|tools|vim|' ]
    complete_bash "-S vim b" -S vim b
    [ "$REPLIES" = "bash|" ]
    complete_bash "tools/v" tools/v
    [ "$REPLIES" = "tools/vim|" ]
    cd "$TEST_DIR"
    complete_bash "-d $SOURCE_DIR v" -d "$SOURCE_DIR" v
    [ "$REPLIES" = "vim|" ]
    complete_bash "--dir=$SOURCE_DIR v" --dir = "$SOURCE_DIR" v
    [ "$REPLIES" = "vim|" ]
    complete_bash "-d$SOURCE_DIR v" "-d$SOURCE_DIR" v
    [ "$REPLIES" = "vim|" ]
    complete_bash "v" v
    [ -z "$REPLIES" ]
}

@test "bash completion: each word after -- is a package" {
    mkdir "$SOURCE_DIR/-odd"
    cd "$SOURCE_DIR"
    complete_bash "-- v" -- v
    [ "$REPLIES" = "vim|" ]
    complete_bash "-- -" -- -
    [ "$REPLIES" = "-odd|" ]
    complete_bash "-- -d v" -- -d v
    [ "$REPLIES" = "vim|" ]
}

@test "bash completion: offers nothing for a pattern or a number" {
    local option
    cd "$SOURCE_DIR"
    for option in -i -I --ignore --ignore-glob --defer --override -vi; do
        complete_bash "$option v" "$option" v
        [ -z "$REPLIES" ]
        # The word after the value is a package again.
        complete_bash "$option -d v" "$option" -d v
        [ "$REPLIES" = "vim|" ]
    done
    complete_bash "--defer=v" --defer = v
    [ -z "$REPLIES" ]
    complete_bash "--verbose=v" --verbose = v
    [ -z "$REPLIES" ]
    complete_bash "--verbose v" --verbose v
    [ "$REPLIES" = "vim|" ]
}

@test "bash completion: a name with a space or a colon" {
    mkdir "$SOURCE_DIR/a:b"
    cd "$SOURCE_DIR"
    complete_bash "my" my
    [ "$REPLIES" = 'my\ pkg|' ]
    complete_bash 'my\ p' 'my\ p'
    [ "$REPLIES" = 'my\ pkg|' ]
    # Readline replaces only the text after the ":".
    complete_bash "a:" a :
    [ "$REPLIES" = "b|" ]
    complete_bash "a:b" a : b
    [ "$REPLIES" = "b|" ]
}

@test "bash completion: reads the words only up to the cursor" {
    cd "$SOURCE_DIR"
    source "$BATS_FILE_TMPDIR/completion.bash"
    COMP_WORDS=("$STOW_SH" vimx bash)
    COMP_CWORD=1
    COMP_LINE="$STOW_SH  vimx bash"
    COMP_POINT=$((${#STOW_SH} + 4))
    _stow_sh
    [ "${COMPREPLY[*]}" = "vim" ]
}

@test "bash completion: evaluates no word" {
    cd "$SOURCE_DIR"
    complete_bash '-d $(touch marker) v' -d '$(touch marker)' v
    [ -z "$REPLIES" ]
    complete_bash '-t $(touch marker)' -t '$(touch marker)'
    complete_bash '-t `touch marker`/' -t '`touch marker`/'
    complete_bash '$(touch marker)' '$(touch marker)'
    complete_bash '--color=$(touch marker)' --color = '$(touch marker)'
    [ ! -e marker ]
}

@test "bash completion: calls the command word as typed" {
    mkdir "$HOME/bin"
    ln -s "$STOW_SH" "$HOME/bin/stow.sh"
    cd "$SOURCE_DIR"
    STOW_SH='~/bin/stow.sh'
    complete_bash "v" v
    [ "$REPLIES" = "vim|" ]
}

# --- --man ---

# Print the lines of one section of the man page.
#
# Usage: man_section NAME
man_section() {
    awk -v name=".SH $1" '/^\.SH / { on = ($0 == name); next } on' "$BATS_FILE_TMPDIR/stow.sh.1"
}

@test "man: prints the page with the version, and the same bytes each time" {
    run --separate-stderr "$STOW_SH" --man
    [ "$status" -eq 0 ]
    [ -z "$stderr" ]
    [ "${lines[0]}" = ".TH STOW.SH 1 \"\" \"stow.sh $STOW_SH_VERSION\" \"User Commands\"" ]
    "$STOW_SH" --man | cmp - "$BATS_FILE_TMPDIR/stow.sh.1"
}

@test "man: has each section one time, in order" {
    [ "$(grep '^\.SH ' "$BATS_FILE_TMPDIR/stow.sh.1" | cut -c5- | tr '\n' '|')" = \
        "NAME|SYNOPSIS|DESCRIPTION|OPTIONS|EXAMPLES|EXIT STATUS|ENVIRONMENT|FILES|SEE ALSO|" ]
    [ "$(man_section NAME)" = 'stow.sh \- a symlink manager for dotfiles' ]
    [ "$(man_section SYNOPSIS | sed -n 2p)" = '\fBstow.sh\fR [\fIOPTIONS\fR] [\fIPACKAGE\fR ...]' ]
    [[ "$(man_section DESCRIPTION)" == "Creates symlinks from"*"A short option takes its value"* ]]
    # The version is only in the title.
    [ "$(grep -c -F "$STOW_SH_VERSION" "$BATS_FILE_TMPDIR/stow.sh.1")" -eq 1 ]
}

@test "man: the options are those of the usage text" {
    stow_sh::__usage_options
    local expected found
    expected="$(printf '%s\n' ${_stow_sh_option_spellings[*]} | sort -u)"
    # The tag of an entry is the line after .TP.
    found="$(man_section OPTIONS | awk 'tag; { tag = ($0 == ".TP") }' \
        | grep -o '\\fB[^ ]*\\fR' | sed -e 's/^\\fB//' -e 's/\\fR.*$//' -e 's/\\-/-/g' | sort -u)"
    diff <(echo "$expected") <(echo "$found")
    [ "$(man_section OPTIONS | grep -c '^\.TP$')" -eq "${#_stow_sh_option_spellings[@]}" ]
}

@test "man: an entry has its value in italic and its description on one line" {
    local entry
    entry="$(man_section OPTIONS | grep -F -A 1 -e '\fB\-\-target\fR')"
    [ "${entry%%$'\n'*}" = '\fB\-t\fR, \fB\-\-target\fR \fIDIR\fR, \fB\-\-target=\fR\fIDIR\fR' ]
    [ "${entry#*$'\n'}" = "Target directory for symlinks (default: parent of source directory). It must not be, or lie inside, the source directory or a package" ]
}

@test "man: names each XDG variable and each state of a list" {
    local name
    for name in "${_STOW_SH_XDG_VARS[@]}"; do
        man_section ENVIRONMENT | grep -q -x -F -e "\\fB$name\\fR"
    done
    for name in linked folded missing stale other blocked skipped ignored; do
        man_section OPTIONS | grep -q -w "$name"
    done
}

@test "man: uses only the known macros and escapes, and only ASCII" {
    local page="$BATS_FILE_TMPDIR/stow.sh.1"
    [ -s "$page" ]
    run grep -v -E '^(\.(TH|SH|SS) .*|\.(TP|PP|nf|fi)|[^.'"'"'].*)$' "$page"
    [ -z "$output" ]
    run bash -c "sed -E 's/\\\\(e|-|&|f[BIR]|\\((aq|ti|ha|ga|em|->))//g' '$page' | grep -F '\\'"
    [ -z "$output" ]
    [ -z "$(LC_ALL=C tr -d '\n -~' < "$page")" ]
}

@test "man: converts the characters that roff reads as a command" {
    stow_sh::usage_text() {
        cat << 'TEXT'

tool — a summary

Usage:
  tool [-a]

.hidden first, then C:\dir and 'x' in ~/a-b → c

Group:
  -a, --all-of KIND         .dot \fB

Examples:
  tool -a 'b'               Do it

tool version 1
TEXT
    }
    run stow_sh::print_man
    [ "$status" -eq 0 ]
    [[ "$output" == *$'\n''\&.hidden first, then C:\edir and \(aqx\(aq in \(ti/a\-b \(-> c'$'\n'* ]]
    [[ "$output" == *$'\n''\fB\-a\fR, \fB\-\-all\-of\fR \fIKIND\fR'$'\n''\&.dot \efB'$'\n'* ]]
    [[ "$output" == *$'\n''\fBtool \-a \(aqb\(aq\fR'$'\n''Do it'$'\n'* ]]
    [[ "$output" != *"tool version 1"* ]]
}

@test "man: the roff tools report nothing" {
    local page="$BATS_FILE_TMPDIR/stow.sh.1" found=""
    if command -v mandoc > /dev/null; then
        found=1
        # The page has no date, so that each build gives the same bytes.
        run bash -c "mandoc -Tlint -Wwarning '$page' | grep -v 'missing date'"
        echo "$output"
        [ -z "$output" ]
    fi
    if command -v groff > /dev/null; then
        found=1
        run groff -man -ww -z "$page"
        [ "$status" -eq 0 ]
        [ -z "$output" ]
    fi
    [ -n "$found" ] || skip "not installed: mandoc, groff"
}

@test "man: the bundle prints the same page" {
    "$ROOT/scripts/bundle.sh" "$TEST_DIR/stow.sh"
    "$TEST_DIR/stow.sh" --man | cmp - "$BATS_FILE_TMPDIR/stow.sh.1"
}

# --- Install ---

# Run make on the repository, with the build output below the test directory.
run_make() {
    run make -C "$ROOT" DIST="$TEST_DIR/dist" DESTDIR="$TEST_DIR/root" PREFIX=/usr "$@"
    echo "$output"
    [ "$status" -eq 0 ]
}

# Print the mode of a file, such as -rw-r--r--.
mode_of() {
    local listing
    listing="$(ls -l "$1")"
    echo "${listing:0:10}"
}

@test "install: puts the man page in place, and uninstall removes only it" {
    local man1="$TEST_DIR/root/usr/share/man/man1"
    run_make install
    cmp "$man1/stow.sh.1" "$BATS_FILE_TMPDIR/stow.sh.1"
    [ "$(mode_of "$man1/stow.sh.1")" = "-rw-r--r--" ]
    touch "$man1/foreign.1"
    run_make uninstall
    [ ! -e "$man1/stow.sh.1" ]
    [ -e "$man1/foreign.1" ]

    run_make install mandir=/opt/man
    [ -f "$TEST_DIR/root/opt/man/man1/stow.sh.1" ]
    [ ! -e "$man1/stow.sh.1" ]
}

@test "install: puts the completion scripts in place, and uninstall removes only them" {
    local share="$TEST_DIR/root/usr/share" file
    local -A files=(
        [bash]="$share/bash-completion/completions/stow.sh"
        [zsh]="$share/zsh/site-functions/_stow.sh"
        [fish]="$share/fish/vendor_completions.d/stow.sh.fish"
    )
    run_make install
    for file in "${!files[@]}"; do
        cmp "${files[$file]}" "$BATS_FILE_TMPDIR/completion.$file"
        [ "$(mode_of "${files[$file]}")" = "-rw-r--r--" ]
        touch "${files[$file]%/*}/foreign"
    done

    run_make uninstall
    for file in "${files[@]}"; do
        [ ! -e "$file" ]
        [ -e "${file%/*}/foreign" ]
    done
}

@test "install: a directory of the completion scripts can be set" {
    run_make install bashcompdir=/etc/bash_completion.d
    [ -f "$TEST_DIR/root/etc/bash_completion.d/stow.sh" ]
    [ ! -e "$TEST_DIR/root/usr/share/bash-completion" ]
    [ -f "$TEST_DIR/root/usr/share/zsh/site-functions/_stow.sh" ]
}

# --- .stowrc ---

@test "complete-packages: --dotfiles in .stowrc hides the dot- directories" {
    echo --dotfiles > "$SOURCE_DIR/.stowrc"
    local hidden="bash|my pkg|tools|vim|"
    [ "$(packages -d "$SOURCE_DIR" "")" = "$hidden" ]
    [ "$(packages --no-stowrc -d "$SOURCE_DIR" "")" = "bash|dot-config|my pkg|tools|vim|" ]
    cd "$SOURCE_DIR"
    [ "$(packages "")" = "$hidden" ]
    mkdir "$HOME/dots"
    cp -R "$SOURCE_DIR/." "$HOME/dots"
    [ "$(packages -d '~/dots' "")" = "$hidden" ]
    # The file belongs to the source directory, not to the directory of the word.
    mkdir "$SOURCE_DIR/tools/dot-x"
    [ "$(packages tools/)" = "tools/git|tools/vim|" ]
}

@test "complete-packages: a .stowrc with an error has no effect and gives no message" {
    local line
    cd "$SOURCE_DIR"
    for line in --force --bogus vim --target "--ignore [" --help --version --man \
        "--completion bash" "--verbose=5" '--target=$(touch marker)'; do
        printf '%s\n' "--no-xdg" "$line" > .stowrc
        run --separate-stderr "$STOW_SH" --complete-packages ""
        echo "line: $line, output: $output, stderr: $stderr"
        [ "$status" -eq 0 ]
        [ "${#lines[@]}" -eq 5 ]
        [ -z "$stderr" ]
    done
    printf '%s\n' --dotfiles --force > .stowrc
    [ "$(packages "")" = "bash|dot-config|my pkg|tools|vim|" ]
    rm .stowrc
    mkdir .stowrc
    [ "$(packages "")" = "bash|dot-config|my pkg|tools|vim|" ]
    [ ! -e marker ]
}

@test "stowrc: the informational options work with a .stowrc that has an error" {
    local option
    echo --bogus > "$SOURCE_DIR/.stowrc"
    cd "$SOURCE_DIR"
    for option in -h -vh --help --version --man "--completion bash" --completion=bash; do
        # shellcheck disable=SC2086
        run --separate-stderr "$STOW_SH" $option
        echo "option: $option"
        [ "$status" -eq 0 ]
        [ -n "$output" ]
        [ -z "$stderr" ]
    done
    run "$STOW_SH" -n vim
    [ "$status" -eq 1 ]
}

@test "man: names the .stowrc file" {
    man_section FILES | grep -q -x -F '\fISOURCE\fR/.stowrc'
}
