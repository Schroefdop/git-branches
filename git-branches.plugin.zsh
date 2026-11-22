#!/usr/bin/env zsh

# ----------------------
# Git helper functions (zsh) - source this file from your .zshrc
#
#   gm   [name]  merge a branch (--no-ff)
#   gco  [name]  checkout a local branch (jumps to its worktree if it has one)
#   gcor [name]  checkout a remote branch (creates a tracking branch)
#   gbd  [name]  delete a local branch (asks for confirmation)
#
# Without an argument you get a numbered list to pick from.
# With an argument that is not an exact match, branches are searched by keyword.
# ----------------------

autoload -U colors && colors

_INPUT=
_CHOSEN=
typeset -ga _BRANCHES

_ACTION_MERGE="merge"
_ACTION_CHECKOUT="checkout"
_ACTION_DELETE="deletion"
_ACTION_REMOTE_CHECKOUT="remote checkout"

# git merge
gm() {
    _showListOrHandleUserInputForAction "$_ACTION_MERGE" "$1"
}

# git checkout
gco() {
    _showListOrHandleUserInputForAction "$_ACTION_CHECKOUT" "$1"
}

# git branch -d
gbd() {
    _showListOrHandleUserInputForAction "$_ACTION_DELETE" "$1"
}

# git checkout -t
gcor() {
    _showListOrHandleUserInputForAction "$_ACTION_REMOTE_CHECKOUT" "$1"
}

_showListOrHandleUserInputForAction() {
    local _action=$1
    local _user_input=$2

    if [[ -z $_user_input ]]; then
        _presentBranchList "$_action"
    else
        _handleActionWithUserInput "$_action" "$_user_input"
    fi
}

# Print the branches that are relevant for an action, one per line, without
# markers, without the current branch and without origin/HEAD.
_branchesForAction() {
    local action=$1
    local current
    current=$(git branch --show-current 2>/dev/null)

    if [[ $action == "$_ACTION_REMOTE_CHECKOUT" ]]; then
        git for-each-ref --format='%(refname)' refs/remotes \
            | sed 's#^refs/remotes/##' \
            | grep -v '/HEAD$'
    else
        git for-each-ref --format='%(refname)' refs/heads \
            | sed 's#^refs/heads/##' \
            | if [[ -n $current ]]; then grep -vxF -- "$current"; else cat; fi
    fi
}

# Fill the global array _BRANCHES for an action.
_loadBranches() {
    _BRANCHES=("${(@f)$(_branchesForAction "$1")}")
    _BRANCHES=("${(@)_BRANCHES:#}") # drop empty elements
}

_presentBranchList() {
    local action=$1
    local current

    _loadBranches "$action"

    current=$(git branch --show-current 2>/dev/null)
    [[ -z $current ]] && current="(detached HEAD at $(git rev-parse --short HEAD 2>/dev/null))"
    printf 'Current branch:\n%s%s%s\n' "$fg[green]" "$current" "$reset_color"

    if (( ${#_BRANCHES} == 0 )); then
        printf 'No branches available for %s.\n' "$action"
        return 1
    fi

    printf 'Branches available for %s:\n' "$action"
    _chooseBranch "${_BRANCHES[@]}" || return 1

    _handleActionWithBranch "$action" "$_CHOSEN"
}

# Show a numbered list, ask for a number, store the pick in _CHOSEN.
_chooseBranch() {
    local -a branches=("$@")
    local i

    for (( i = 1; i <= ${#branches}; i++ )); do
        printf '%s. %s%s%s\n' "$i" "$fg[red]" "${branches[$i]}" "$reset_color"
    done

    _validateInput 'Branch number: ' "${#branches}" || return 1
    _CHOSEN=${branches[$_INPUT]}
}

# Ask for a number between 1 and $2. Returns 1 on EOF (Ctrl-D).
_validateInput() {
    local prompt=$1
    local max=$2
    local tmp

    while true; do
        printf '%s' "$prompt"
        read -r tmp || { echo; return 1; }

        # If input is not an integer or is out of range, ask again
        if [[ ! $tmp =~ ^[0-9]+$ ]]; then
            printf '%sInvalid input%s\n' "$fg[red]" "$reset_color"
        elif (( tmp < 1 || tmp > max )); then
            printf '%sInput out of range%s\n' "$fg[red]" "$reset_color"
        else
            _INPUT=$tmp
            return 0
        fi
    done
}

# Does the user's input name something we can act on directly?
_refExists() {
    local action=$1
    local ref=$2

    case $action in
    "$_ACTION_REMOTE_CHECKOUT")
        git show-ref --verify --quiet "refs/remotes/$ref"
        ;;
    "$_ACTION_CHECKOUT")
        # local branch, tag/commit, or a remote branch git can auto-track
        git show-ref --verify --quiet "refs/heads/$ref" \
            || git rev-parse --verify --quiet "${ref}^{commit}" >/dev/null \
            || [[ -n $(git for-each-ref --format='%(refname)' "refs/remotes/*/$ref") ]]
        ;;
    *)
        git show-ref --verify --quiet "refs/heads/$ref"
        ;;
    esac
}

_handleActionWithUserInput() {
    local action=$1
    local user_input=$2

    # Only fall back to keyword search when the branch does not exist.
    # A failing merge/checkout (conflicts, local changes) must not trigger it.
    if _refExists "$action" "$user_input"; then
        _handleActionWithBranch "$action" "$user_input"
    else
        _handleActionWithKeyword "$action" "$user_input"
    fi
}

_handleActionWithKeyword() {
    local action=$1
    local keyword=$2
    local b choice
    local -a matches=()

    _loadBranches "$action"

    # Case-insensitive, literal (non-regex) substring match
    for b in "${_BRANCHES[@]}"; do
        if [[ ${(L)b} == *"${(L)keyword}"* ]]; then
            matches+=("$b")
        fi
    done

    case ${#matches} in
    # No results
    0)
        printf 'No branches found matching %s\n' "$keyword"
        return 1
        ;;

    # One result, offer to use it
    1)
        if read -q "choice?Did you mean $fg[green]${matches[1]}$reset_color? [y/n] "; then
            echo
            _handleActionWithBranch "$action" "${matches[1]}"
        else
            echo
        fi
        ;;

    # Multiple results, let the user choose
    *)
        printf "Found branches with keyword '%s'\n" "$keyword"
        _chooseBranch "${matches[@]}" || return 1
        _handleActionWithBranch "$action" "$_CHOSEN"
        ;;
    esac
}

_handleActionWithBranch() {
    local action=$1
    local branch=$2
    local choice force

    case $action in
    "$_ACTION_MERGE")
        git merge --no-ff "$branch"
        ;;
    "$_ACTION_REMOTE_CHECKOUT")
        git checkout -t "$branch"
        ;;
    "$_ACTION_CHECKOUT")
        _handleCheckout "$branch"
        ;;
    "$_ACTION_DELETE")
        if read -q "choice?${fg[red]}Are you sure you want to delete branch ${reset_color}${branch}${fg[red]}? [y/n]${reset_color} "; then
            echo
            # Safe delete first; only offer force when git says it is unmerged
            if ! git branch -d "$branch"; then
                if read -q "force?Branch is not fully merged. Force delete with -D? [y/n] "; then
                    echo
                    git branch -D "$branch"
                else
                    echo
                fi
            fi
        else
            echo
        fi
        ;;
    esac
}

_handleCheckout() {
    local branch=$1
    local worktree_path worktree_name

    # If the branch is checked out in another worktree, cd there instead.
    worktree_path=$(git worktree list --porcelain | awk -v b="refs/heads/${branch}" '
        /^worktree / { path = substr($0, 10) }
        $0 == "branch " b { print path }
    ')

    if [[ -n $worktree_path ]]; then
        worktree_name=${worktree_path:t}
        printf 'Checked out %s%s%s at worktree: %s%s%s\n' \
            "$fg[green]" "$branch" "$reset_color" \
            "$fg[green]" "$worktree_name" "$reset_color"
        cd "$worktree_path" || return 1
    else
        git checkout "$branch"
    fi
}