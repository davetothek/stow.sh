# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# generate.sh — documents that are made from the usage text
#
# The usage text of args.sh is the only list of options. __read_usage reads it into
# records, and the generators print the records in another form, so the text, the
# shell completion, the man page and the parser cannot differ. The comment above usage_text gives
# the format that __read_usage needs.
#
# Depends on: args.sh (usage text, value words, package discovery), version.sh,
#             xdg.sh (names of the XDG variables)

# --- Usage text ---

# Read the usage text into records.
#
# Usage: stow_sh::__read_usage
# Sets: three arrays with one element for each record:
#   _stow_sh_usage_kinds — heading, syntax (a line below "Usage:"), entry (an option,
#                          or a command below "Examples:") or text (a paragraph)
#   _stow_sh_usage_heads — heading without ":", syntax line, or the first column of
#                          an entry; empty for text
#   _stow_sh_usage_texts — paragraph, or description of an entry, on one line
stow_sh::__read_usage() {
    local line text indent section="" is_open=false
    declare -ga _stow_sh_usage_kinds=() _stow_sh_usage_heads=() _stow_sh_usage_texts=()

    while IFS= read -r line; do
        text="${line#"${line%%[! ]*}"}"
        indent=$((${#line} - ${#text}))
        if [[ -z "$text" ]]; then
            is_open=false
        elif [[ $indent -eq 0 && "$text" == *: ]]; then
            section="${text%:}"
            stow_sh::__add_usage_record heading "$section" ""
            is_open=false
        elif [[ $indent -gt 0 && "$section" == Usage ]]; then
            stow_sh::__add_usage_record syntax "$text" ""
        elif [[ $indent -ge 2 && $indent -le 6 && ("$text" == -* || "$section" == Examples) ]]; then
            stow_sh::__add_usage_record entry "${text%%  *}" ""
            is_open=true
            text="${text#"${_stow_sh_usage_heads[-1]}"}"
            _stow_sh_usage_texts[-1]="${text#"${text%%[! ]*}"}"
        elif [[ "$is_open" == true ]]; then
            _stow_sh_usage_texts[-1]+="${_stow_sh_usage_texts[-1]:+ }$text"
        else
            stow_sh::__add_usage_record text "" "$text"
            is_open=true
        fi
    done < <(stow_sh::usage_text)
}

# Append one record of the usage text.
#
# Usage: stow_sh::__add_usage_record kind head text
stow_sh::__add_usage_record() {
    _stow_sh_usage_kinds+=("$1")
    _stow_sh_usage_heads+=("$2")
    _stow_sh_usage_texts+=("$3")
}

# Read the options of the usage text.
#
# Usage: stow_sh::__usage_options
# Sets: three arrays with one element for each option entry:
#   _stow_sh_option_spellings — the spellings, with a space between them. The form
#                               that takes its value after "=" ends with "=".
#   _stow_sh_option_values — kind of the value, such as DIR, or empty
#   _stow_sh_option_briefs — the description, short enough for a menu
stow_sh::__usage_options() {
    local i head part spellings value brief
    local -a parts
    local pattern='^(-[^ =]*=?) ?\[?([[:upper:]]*)'
    declare -ga _stow_sh_option_spellings=() _stow_sh_option_values=() _stow_sh_option_briefs=()

    stow_sh::__read_usage
    for i in "${!_stow_sh_usage_kinds[@]}"; do
        head="${_stow_sh_usage_heads[i]}"
        [[ "${_stow_sh_usage_kinds[i]}" == entry && "$head" == -* ]] || continue

        spellings="" value=""
        IFS=, read -r -a parts <<< "$head"
        for part in "${parts[@]}"; do
            [[ "${part# }" =~ $pattern ]] || continue
            spellings+=" ${BASH_REMATCH[1]}"
            [[ -z "${BASH_REMATCH[2]}" ]] || value="${BASH_REMATCH[2]}"
        done
        [[ "$value" != PACKAGE ]] || value=""

        stow_sh::__brief "${_stow_sh_usage_texts[i]}"
        brief="$REPLY"
        _stow_sh_option_spellings+=("${spellings# }")
        _stow_sh_option_values+=("$value")
        _stow_sh_option_briefs+=("$brief")
    done
}

# Shorten a description to its first clause, without the text in parentheses.
#
# Usage: stow_sh::__brief description
# Sets: REPLY
stow_sh::__brief() {
    local aside='^([^(]*) \([^)]*\) ([[:lower:]].*)$'
    REPLY="$1"
    while [[ "$REPLY" =~ $aside ]]; do
        REPLY="${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"
    done
    REPLY="${REPLY%% (*}"
    REPLY="${REPLY%%: *}"
    REPLY="${REPLY%%. *}"
    REPLY="${REPLY%.}"
}

# --- Package names for the completion ---

# Print the package names that fit an unfinished command line, one on each line.
# The completion scripts call this through --complete-packages. The names are those
# that auto-discovery finds. If the last word has a "/", they are the directories
# one level down. A hidden directory is a name only if the last component of that
# word starts with ".".
#
# A problem gives no output and no message, because the user is typing.
#
# Usage: stow_sh::complete_packages [word ...]
#   word — the words after the command name; the last one is under the cursor
# Returns: 0
stow_sh::complete_packages() {
    local word="" dir prefix="" name entry
    if [[ $# -gt 0 ]]; then
        word="${*: -1}"
        set -- "${@:1:$#-1}"
    fi

    stow_sh::__scan_source_dir "$@"
    # __discover_packages reads the --dotfiles flag.
    # shellcheck disable=SC2154  # set by __scan_source_dir (args.sh)
    _stow_sh_dotfiles="$_stow_sh_scanned_dotfiles"
    dir="${_stow_sh_scanned_dir:-.}"
    # The shell expands "~" when it runs the command, not while the user types.
    if [[ "$dir" == '~' || "$dir" == '~'/* ]]; then
        dir="${HOME:-}${dir:1}"
    fi
    # A relative path that starts with "-" must not read as an option of a tool.
    [[ "$dir" == /* ]] || dir="./$dir"
    # An error in .stowrc ends only the subshell, and the file then has no effect.
    # shellcheck disable=SC2154  # set by __scan_source_dir (args.sh)
    if [[ "$_stow_sh_scanned_rc" == true ]] \
        && (stow_sh::__parse_stowrc "$dir" && stow_sh::is_dotfiles) &> /dev/null; then
        _stow_sh_dotfiles=true
    fi
    if [[ "$word" == */* ]]; then
        prefix="${word%/*}/"
        dir+="/$prefix"
    fi
    [[ -d "$dir" ]] || return 0

    stow_sh::__discover_packages "$dir" 2> /dev/null || true
    if [[ "${word##*/}" == .* ]]; then
        for entry in "${dir%/}"/.*/; do
            name="${entry%/}"
            [[ ! -d "$name" || -L "$name" ]] && continue
            name="${name##*/}"
            [[ "$name" == "." || "$name" == ".." ]] || _stow_sh_discovered+=("$name")
        done
    fi

    for name in "${_stow_sh_discovered[@]}"; do
        [[ "$prefix$name" == *$'\n'* ]] || printf '%s\n' "$prefix$name"
    done
}

# --- Completion scripts ---

# Print the completion script for a shell.
#
# Usage: stow_sh::print_completion bash|zsh|fish
stow_sh::print_completion() {
    stow_sh::__usage_options
    case "$1" in
        bash) stow_sh::__print_bash_completion ;;
        zsh) stow_sh::__print_zsh_completion ;;
        fish) stow_sh::__print_fish_completion ;;
    esac
}

# Print the completion script for bash.
#
# The script also has to load in bash 3.2, which has neither compopt nor a negative
# array index.
stow_sh::__print_bash_completion() {
    local i kind spelling patterns
    local -A seen=()

    printf '%s\n' '# bash completion for stow.sh, printed by "stow.sh --completion bash".' ''
    printf '%s\n' '# Set "kind" to the kind of the value that an option takes, or to nothing.'
    # shellcheck disable=SC2016  # the text of the script, not an expansion
    printf '%s\n' '_stow_sh_value_kind() {' '    case "$1" in'
    for i in "${!_stow_sh_option_spellings[@]}"; do
        [[ -n "${_stow_sh_option_values[i]}" ]] || continue
        patterns=""
        for spelling in ${_stow_sh_option_spellings[i]}; do
            patterns+=" | $spelling"
            # The parser takes the value of each long option after "=" too.
            [[ "$spelling" != --*[!=] || " ${_stow_sh_option_spellings[i]} " == *" $spelling= "* ]] \
                || patterns+=" | $spelling="
        done
        printf '        %s) kind=%s ;;\n' "${patterns# | }" "${_stow_sh_option_values[i]}"
    done
    printf '%s\n' '        *) kind="" ;;' '    esac' '}' ''

    printf '%s\n' '_stow_sh() {' '    local -a options=('
    for i in "${!_stow_sh_option_spellings[@]}"; do
        printf '        %s\n' "${_stow_sh_option_spellings[i]}"
    done
    printf '%s\n' '    )'
    printf '    local value_shorts="%s"\n' "$_STOW_SH_VALUE_SHORTS"
    cat << 'SCRIPT'
    local line="${COMP_LINE:0:COMP_POINT}" piece="" cur kept value name reply command
    local kind="" prefix="" ended="" i n=-1
    local -a words=() replies=()
    COMPREPLY=()

    # Readline splits a word at "=" and ":". Two pieces without a space between
    # them are one word. The last word ends at the cursor.
    for ((i = 0; i <= COMP_CWORD; i++)); do
        piece="${COMP_WORDS[i]}"
        if [[ $i -eq 0 || "$line" == [[:space:]]* ]]; then
            n=$((n + 1))
            words[n]=""
            line="${line#"${line%%[![:space:]]*}"}"
        fi
        [[ $i -lt $COMP_CWORD ]] || piece="$line"
        words[n]="${words[n]}$piece"
        line="${line#"$piece"}"
    done
    cur="${words[n]}"

    # Each word before the cursor is an option, the value of one, or a package.
    for ((i = 1; i < n; i++)); do
        name="${words[i]}"
        if [[ -n "$kind" ]]; then
            kind=""
        elif [[ "$name" == -- ]]; then
            ended=1
            break
        elif [[ "$name" == -[!-]* ]]; then
            # Only the last letter of a group can take the next word.
            name="${name#"${name%%["$value_shorts"]*}"}"
            [[ ${#name} -ne 1 ]] || _stow_sh_value_kind "-$name"
        elif [[ "$name" != *= ]]; then
            _stow_sh_value_kind "$name"
        fi
    done

    # A value can be part of the word: --target=/path, -t/path
    value="$cur"
    if [[ -z "$ended$kind" ]]; then
        if [[ "$cur" == --*=* ]]; then
            prefix="${cur%%=*}="
            _stow_sh_value_kind "$prefix"
        elif [[ "$cur" == -[!-]* ]]; then
            name="${cur#"${cur%%["$value_shorts"]*}"}"
            if [[ ${#name} -gt 1 ]]; then
                prefix="${cur%"${name#?}"}"
                _stow_sh_value_kind "-${name%"${name#?}"}"
            fi
        fi
        value="${cur#"$prefix"}"
    fi

    # Readline replaces only the piece at the cursor, and nothing of a "=" or ":".
    kept="$cur"
    [[ -z "${piece//[=:]/}" ]] || kept="${cur%"$piece"}"

    case "$kind" in
        DIR)
            compopt -o filenames 2> /dev/null || :
            while IFS= read -r name; do
                reply="$prefix$name"
                reply="${reply#"$kept"}"
                # Readline adds the "/" only if the reply is the path itself.
                if [[ "$reply" != "$name" ]]; then
                    reply="$reply/"
                    compopt -o nospace 2> /dev/null || :
                fi
                COMPREPLY+=("$reply")
            done < <(compgen -d -- "$value")
            return 0
            ;;
SCRIPT
    for kind in "${_stow_sh_option_values[@]}"; do
        [[ -n "$kind" && -n "${_STOW_SH_VALUE_WORDS[$kind]:-}" && -z "${seen[$kind]:-}" ]] || continue
        seen[$kind]=1
        printf '        %s) replies=(%s) ;;\n' "$kind" "${_STOW_SH_VALUE_WORDS[$kind]}"
    done
    cat << 'SCRIPT'
        ?*) return 0 ;;
        *)
            [[ -z "$prefix" ]] || return 0
            if [[ -z "$ended" && "$cur" == -* ]]; then
                replies=("${options[@]}")
            else
                # The program reads the words; the shell does not expand them.
                command="${words[0]}"
                [[ "$command" != '~'/* ]] || command="$HOME/${command#??}"
                while IFS= read -r name; do
                    printf -v reply %q "$name"
                    [[ "$name" != "$cur"* && "$reply" != "$cur"* ]] || replies+=("$reply")
                done < <("$command" --complete-packages "${words[@]:1}" 2> /dev/null)
                value=""
            fi
            ;;
    esac

    for name in "${replies[@]}"; do
        [[ "$name" == "$value"* ]] || continue
        reply="$prefix$name"
        COMPREPLY+=("${reply#"$kept"}")
    done
    # The value follows "=" without a space.
    if [[ ${#COMPREPLY[@]} -eq 1 && "${COMPREPLY[0]}" == *= ]]; then
        compopt -o nospace 2> /dev/null || :
    fi
    return 0
}

complete -F _stow_sh stow.sh
SCRIPT
}

# Quote a word for a zsh or fish script: sets REPLY to the word in single quotes.
#
# Usage: stow_sh::__single_quote zsh|fish word
stow_sh::__single_quote() {
    local quote="'" escaped="'\\''"
    REPLY="$2"
    if [[ "$1" == fish ]]; then
        REPLY="${REPLY//\\/\\\\}"
        escaped="\\'"
    fi
    REPLY=${REPLY//"$quote"/"$escaped"}
    REPLY="'$REPLY'"
}

# Print the completion script for zsh.
#
# Each spelling is one specification of _arguments. The "*" lets the user give an
# option again. After the name, "+" takes a value in the same word or the next one,
# "=" takes it after "=" or in the next word, and "=-" only after "=".
stow_sh::__print_zsh_completion() {
    local i spelling value action brief form

    printf '%s\n' '#compdef stow.sh' '# zsh completion for stow.sh, printed by "stow.sh --completion zsh".' ''
    cat << 'SCRIPT'
_stow_sh_packages() {
    local command="${(Q)words[1]}" expl
    local -a before packages
    [[ "$command" != '~'/* ]] || command="$HOME/${command#??}"
    # (Q) removes the quotes of the user. Nothing expands the words.
    before=("${(@Q)words[2,CURRENT-1]}")
    packages=("${(@f)$("$command" --complete-packages "${before[@]}" "${(Q)PREFIX}" 2> /dev/null)}")
    packages=("${(@)packages:#}")
    _wanted packages expl package compadd -a packages
}

_stow_sh() {
    _arguments -s -S \
SCRIPT
    for i in "${!_stow_sh_option_spellings[@]}"; do
        value="${_stow_sh_option_values[i]}"
        brief="${_stow_sh_option_briefs[i]}"
        brief="${brief//\\/\\\\}"
        brief="${brief//\[/\\[}"
        brief="${brief//]/\\]}"
        action=""
        if [[ "$value" == DIR ]]; then
            action=":$value:_files -/"
        elif [[ -n "$value" ]]; then
            action=":$value:${_STOW_SH_VALUE_WORDS[$value]:+(${_STOW_SH_VALUE_WORDS[$value]})}"
            [[ "$action" != *: ]] || action+=" "
        fi
        for spelling in ${_stow_sh_option_spellings[i]}; do
            form="$spelling"
            if [[ "$spelling" == *= ]]; then
                # The form with a space has a specification that covers this one.
                [[ " ${_stow_sh_option_spellings[i]} " != *" ${spelling%=} "* ]] || continue
                form+="-"
            elif [[ -n "$value" && "$spelling" == --* ]]; then
                form+="="
            elif [[ -n "$value" ]]; then
                form+="+"
            fi
            stow_sh::__single_quote zsh "*${form}[$brief]$action"
            printf '        %s \\\n' "$REPLY"
        done
    done
    cat << 'SCRIPT'
        '*:package:_stow_sh_packages'
}

# In a directory of $fpath this file is the body of the function _stow.sh.
if [[ "${funcstack[1]}" == _stow.sh ]]; then
    _stow_sh "$@"
else
    compdef _stow_sh stow.sh
fi
SCRIPT
}

# Print the completion script for fish.
#
# When two entries share a long option (--verbose, --verbose=N), fish shows the
# description of the last command. The loop therefore starts at the last entry, and
# the description of the first one stays. Fish sorts the options itself.
stow_sh::__print_fish_completion() {
    local i spelling value name line

    printf '%s\n' '# fish completion for stow.sh, printed by "stow.sh --completion fish".' ''
    cat << 'SCRIPT'
function __stow_sh_packages
    # -o removes the quotes of the user. Nothing expands the words.
    set -l words (commandline -opc)
    set -l word (commandline -ct)
    set -l name (string replace -r '^~/' "$HOME/" -- $words[1])
    set -e words[1]
    command $name --complete-packages $words "$word" 2>/dev/null
end

function __stow_sh_directories
    # The value can be part of the word: --target=/path, -t/path
SCRIPT
    # shellcheck disable=SC2016  # the text of the script, not an expansion
    printf '    set -l value (commandline -ct | string replace -r -- "^(--[^=]*=|-[^-]*?[%s])" "")\n' "$_STOW_SH_VALUE_SHORTS"
    cat << 'SCRIPT'
    __fish_complete_directories "$value"
end

complete -c stow.sh -f
complete -c stow.sh -a '(__stow_sh_packages)' -d Package
SCRIPT
    for ((i = ${#_stow_sh_option_spellings[@]} - 1; i >= 0; i--)); do
        value="${_stow_sh_option_values[i]}"
        line="complete -c stow.sh"
        name=""
        for spelling in ${_stow_sh_option_spellings[i]}; do
            if [[ "$spelling" != --* ]]; then
                line+=" -s ${spelling#-}"
            elif [[ "$name" != "${spelling%=}" ]]; then
                name="${spelling%=}"
                line+=" -l ${name#--}"
            fi
        done
        # -x: the option needs a value, which can be the next word, and which is no
        # file name. An option that takes a value only after "=" has no -x. It has
        # -a in all cases, because fish offers "--long=" only then.
        [[ -z "$value" || " ${_stow_sh_option_spellings[i]} " != *[!=]" "* ]] || line+=" -x"
        if [[ "$value" == DIR ]]; then
            line+=" -a '(__stow_sh_directories)'"
        elif [[ -n "$value" && -n "${_STOW_SH_VALUE_WORDS[$value]:-}" ]]; then
            line+=" -a '${_STOW_SH_VALUE_WORDS[$value]}'"
        elif [[ -n "$value" && "$line" != *" -x" ]]; then
            line+=" -a '()'"
        fi
        stow_sh::__single_quote fish "${_stow_sh_option_briefs[i]}"
        printf '%s -d %s\n' "$line" "$REPLY"
    done
}

# --- Man page ---

# Print the man page as man(7) roff.
#
# The usage text gives every section up to EXAMPLES. __print_man_tail prints the
# sections that the usage text does not have. The title line has no date, so two
# builds of one version are equal.
#
# Usage: stow_sh::print_man
stow_sh::print_man() {
    local i kind head text section="" is_first=true
    stow_sh::__read_usage
    # The last line of the text is the version, which the title line holds.
    local count=$((${#_stow_sh_usage_kinds[@]} - 1))

    printf '.TH STOW.SH 1 "" "stow.sh %s" "User Commands"\n' "$STOW_SH_VERSION"
    # The first line of the text is "stow.sh — summary".
    stow_sh::__roff_escape "${_stow_sh_usage_texts[0]#* — }"
    printf '%s\n' '.SH NAME' "stow.sh \\- $REPLY" '.SH SYNOPSIS' .nf
    for ((i = 1; i < count; i++)); do
        [[ "${_stow_sh_usage_kinds[i]}" == syntax ]] || continue
        stow_sh::__roff_syntax "${_stow_sh_usage_heads[i]}"
        printf '%s\n' "$REPLY"
    done
    printf '%s\n' .fi '.SH DESCRIPTION'

    for ((i = 1; i < count; i++)); do
        kind="${_stow_sh_usage_kinds[i]}" head="${_stow_sh_usage_heads[i]}" text="${_stow_sh_usage_texts[i]}"
        case "$kind" in
            heading)
                # The paragraphs before and after the synopsis are the description.
                [[ "$head" != Usage ]] || continue
                if [[ "$head" == Examples ]]; then
                    printf '%s\n' '.SH EXAMPLES'
                else
                    [[ -n "$section" ]] || printf '%s\n' '.SH OPTIONS'
                    stow_sh::__roff_escape "$head"
                    printf '.SS %s\n' "$REPLY"
                fi
                section="$head" is_first=true
                ;;
            entry)
                if [[ "$section" == Examples ]]; then
                    stow_sh::__roff_escape "$head"
                    REPLY="\\fB$REPLY\\fR"
                else
                    stow_sh::__roff_syntax "$head"
                fi
                printf '%s\n' .TP "$REPLY"
                stow_sh::__roff_line "$text"
                is_first=false
                ;;
            text)
                [[ "$is_first" == true ]] || printf '%s\n' .PP
                stow_sh::__roff_line "$text"
                is_first=false
                ;;
        esac
    done
    stow_sh::__print_man_tail
}

# Print the sections of the man page that the usage text does not have.
stow_sh::__print_man_tail() {
    local name
    cat << 'ROFF'
.SH EXIT STATUS
.TP
\fB0\fR
The run is complete.
A list (\fB\-L\fR) gives 0 for each state of a file.
A dry run (\fB\-n\fR) gives 0 if it finds no conflict.
.TP
\fB1\fR
There is a conflict, an error, or a command line that is not correct.
If stow.sh finds a conflict, it changes nothing.
.SH ENVIRONMENT
If one of these directories is in the target directory, it stays a real directory.
stow.sh does not replace it with a symlink.
The option \fB\-\-no\-xdg\fR stops this.
ROFF
    # shellcheck disable=SC2154  # set in xdg.sh
    for name in "${_STOW_SH_XDG_VARS[@]}"; do
        printf '%s\n' .TP "\\fB$name\\fR"
        if [[ "$name" == XDG_CONFIG_HOME ]]; then
            printf '%s\n' 'A directory that stays real, and the location of the custom conditions (default: \(ti/.config).'
        else
            printf '%s\n' 'A directory that stays real.'
        fi
    done
    cat << 'ROFF'
.SH FILES
.TP
\fISOURCE\fR/.stowrc
The default options, one on each line.
stow.sh reads the file only from the source directory.
.TP
\fIPACKAGE\fR/.stowignore
The glob patterns of the files that stow.sh ignores in the package, one on each line.
.TP
$XDG_CONFIG_HOME/stow.sh/conditions/*.sh
The custom conditions.
.SH SEE ALSO
\fBstow\fR(8)
.PP
The user guide: https://github.com/davetothek/stow.sh/tree/main/docs
ROFF
}

# Escape text for roff.
#
# roff prints "-", "'", "~", "^" and "`" as other characters, which a user cannot
# paste into a shell. The escapes give the ASCII characters.
#
# Usage: stow_sh::__roff_escape text
# Sets: REPLY
stow_sh::__roff_escape() {
    REPLY="$1"
    REPLY=${REPLY//\\/'\e'}
    REPLY=${REPLY//-/'\-'}
    REPLY=${REPLY//\'/'\(aq'}
    REPLY=${REPLY//\~/'\(ti'}
    REPLY=${REPLY//^/'\(ha'}
    REPLY=${REPLY//\`/'\(ga'}
    REPLY=${REPLY//—/'\(em'}
    REPLY=${REPLY//→/'\(->'}
}

# Print one line of roff text. A line that starts with "." is a macro, unless "\&"
# comes before it.
#
# Usage: stow_sh::__roff_line text
stow_sh::__roff_line() {
    stow_sh::__roff_escape "$1"
    [[ "$REPLY" != .* ]] || REPLY="\\&$REPLY"
    printf '%s\n' "$REPLY"
}

# Format the spellings of an option, or a line of the synopsis: the command and the
# options in bold, the names in capital letters in italic.
#
# Usage: stow_sh::__roff_syntax text
# Sets: REPLY
stow_sh::__roff_syntax() {
    local rest="$1" output="" token
    while [[ -n "$rest" ]]; do
        if [[ "$rest" =~ ^(--?[[:alpha:]][[:alpha:]-]*=?|stow\.sh) ]]; then
            token="${BASH_REMATCH[0]}"
            stow_sh::__roff_escape "$token"
            output+="\\fB$REPLY\\fR"
        elif [[ "$rest" =~ ^[[:upper:]]+ ]]; then
            token="${BASH_REMATCH[0]}"
            output+="\\fI$token\\fR"
        else
            token="${rest:0:1}"
            stow_sh::__roff_escape "$token"
            output+="$REPLY"
        fi
        rest="${rest#"$token"}"
    done
    REPLY="$output"
}
