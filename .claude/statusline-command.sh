#!/bin/bash
# Claude Code statusLine: starship-themed, single line, width-aware.
#  Opus 5.6·medium │ ctx 42% │ 5h 30% │ dotfiles main* │ ✎ session │ 12m │ ◇ pithy │ ◐ thinking
#
# Drops segments in this order on narrow terminals:
#   session name → duration → style → thinking → 5h limit → git dirty marker
#
# Speed: one jq call, one git call, bash builtins for the rest. Must stay
# compatible with macOS bash 3.2 (always brace ${vars} next to non-ASCII text).
set -f

# ── Input ───────────────────────────────────────────────────────
# Joined with \x1f because `read` collapses empty fields for whitespace separators.
IFS=$'\x1f' read -r model effort ctx_pct limit_pct cwd session duration_ms style thinking < <(
    jq -r '[
        .model.display_name // "Claude",
        .effort.level // "",
        (.context_window.used_percentage // 0 | floor),
        (.rate_limits.five_hour.used_percentage // "" | if type == "number" then floor else . end),
        .workspace.current_dir // .cwd // "",
        .session_name // "",
        (.cost.total_duration_ms // 0 | floor),
        (.output_style.name // "" | ascii_downcase),
        .thinking.enabled // false
    ] | map(tostring | gsub("[[:cntrl:]]"; " ")) | join("\u001f")' 2>/dev/null
)

if [ -z "$model" ]; then
    printf "Claude"
    exit 0
fi
[ -z "$cwd" ] && cwd=$PWD

# ── Palette: GitHub theme, matching the Starship prompt in home.nix ─
accent=$'\033[38;2;31;111;235m'    # #1f6feb  starship accent block
git_green=$'\033[38;2;63;185;80m'  # #3fb950  starship git_branch fg
warn=$'\033[38;2;247;129;102m'     # #f78166  starship git_status fg
info=$'\033[38;2;121;192;255m'     # #79c0ff  starship time fg
white=$'\033[38;2;255;255;255m'    # starship directory fg
red=$'\033[38;2;255;85;85m'
yellow=$'\033[38;2;230;200;0m'
orange=$'\033[38;2;255;176;85m'
green=$'\033[38;2;0;175;80m'
magenta=$'\033[38;2;180;140;255m'
dim=$'\033[2m'
reset=$'\033[0m'

# Sets pct_color.
set_pct_color() {
    if   [ "$1" -ge 90 ]; then pct_color=$red
    elif [ "$1" -ge 70 ]; then pct_color=$orange
    elif [ "$1" -ge 50 ]; then pct_color=$yellow
    else pct_color=$green
    fi
}

# ── Git ─────────────────────────────────────────────────────────
branch=""
dirty=""
if git_status=$(git -C "$cwd" --no-optional-locks status --porcelain --branch --no-ahead-behind 2>/dev/null); then
    branch=${git_status%%$'\n'*}
    branch=${branch#"## "}
    branch=${branch#"No commits yet on "}
    branch=${branch%%...*}
    [ "$branch" = "HEAD (no branch)" ] && branch=$(git -C "$cwd" rev-parse --short HEAD 2>/dev/null)
    [[ "$git_status" == *$'\n'* ]] && dirty="*"
fi

# ── Session duration ────────────────────────────────────────────
secs=$(( duration_ms / 1000 ))
if   [ "$secs" -ge 3600 ]; then duration="$(( secs / 3600 ))h$(( secs % 3600 / 60 ))m"
elif [ "$secs" -ge 60 ];   then duration="$(( secs / 60 ))m"
elif [ "$secs" -gt 0 ];    then duration="${secs}s"
else duration=""
fi

# ── Build ───────────────────────────────────────────────────────
# `line` is the colored output; `plain` is the same text uncolored, for measuring.
add() { line+="$1$2${reset}"; plain+="$2"; }

build() {
    local drop=" $1 "
    line=""; plain=""
    add "$accent" "$model"
    [ -n "$effort" ] && { add "$dim" "·"; add "$accent" "$effort"; }

    add "$dim" " │ ctx "
    set_pct_color "$ctx_pct"
    add "$pct_color" "${ctx_pct}%"

    if [ -n "$limit_pct" ] && [[ "$drop" != *" limit "* ]]; then
        add "$dim" " │ 5h "
        set_pct_color "$limit_pct"
        add "$pct_color" "${limit_pct}%"
    fi

    add "$dim" " │ "
    local dir=${cwd##*/}
    add "$white" "${dir:-/}"
    if [ -n "$branch" ]; then
        add "$git_green" " $branch"
        [ -n "$dirty" ] && [[ "$drop" != *" dirty "* ]] && add "$warn" "$dirty"
    fi

    [ -n "$session" ]  && [[ "$drop" != *" session "* ]]  && { add "$dim" " │ "; add "$white" "✎ $session"; }
    [ -n "$duration" ] && [[ "$drop" != *" duration "* ]] && { add "$dim" " │ "; add "$white" "$duration"; }
    [ -n "$style" ]    && [[ "$drop" != *" style "* ]]    && { add "$dim" " │ "; add "$info" "◇ $style"; }
    [ "$thinking" = "true" ] && [[ "$drop" != *" thinking "* ]] && { add "$dim" " │ "; add "$magenta" "◐ thinking"; }
}

# Claude Code sets COLUMNS on each run. Keep a right margin because its renderer
# truncates lines that reach the edge. Tune via $CLAUDE_STATUSLINE_RIGHT_MARGIN.
usable_cols=$(( ${COLUMNS:-80} - ${CLAUDE_STATUSLINE_RIGHT_MARGIN:-6} ))
[ "$usable_cols" -lt 20 ] && usable_cols=20

dropped=""
build "$dropped"
for segment in session duration style thinking limit dirty; do
    [ "${#plain}" -le "$usable_cols" ] && break
    dropped+=" $segment"
    build "$dropped"
done

printf "%s" "$line"
exit 0
