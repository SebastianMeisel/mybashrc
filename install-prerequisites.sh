#!/usr/bin/env bash
# Run explicitly after cloning. Never install packages during shell startup.
if [[ ${BASH_SOURCE[0]} != "$0" ]]; then
    echo "Run this script with bash instead of sourcing it." >&2
    return 1
fi
set -euo pipefail

usage() {
    echo "Usage: $0 [--dry-run] [--extras] [-y|--yes]"
    echo "  --dry-run   Print commands without sudo, network access or changes"
    echo "  --extras    Include desktop, printing, diff and application helpers"
    echo "  -y, --yes   Accept package manager prompts"
}

preview=false
extras=false
flags=()
for arg in "$@"; do
    case "$arg" in
        --dry-run) preview=true ;;
        --extras) extras=true ;;
        -y|--yes) flags=(-y) ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

if [[ -r /etc/os-release ]]; then
    . /etc/os-release
elif [[ -r /usr/lib/os-release ]]; then
    . /usr/lib/os-release
else
    echo "Cannot identify distribution: missing os-release." >&2
    exit 1
fi

packages=(bash bash-completion bc ca-certificates coreutils diffutils direnv
          findutils gawk git grep less man-db neovim openssl python3 sed sudo tmux)
# Fedora minimal images may already supply curl via curl-minimal.
if ! type -P curl >/dev/null; then packages+=(curl); fi
optional=(colordiff wdiff distrobox pipenv xdg-utils file emacs)
case " ${ID:-} ${ID_LIKE:-} " in
    *" fedora "*)
        manager=dnf
        packages+=(iproute iputils openssh-clients util-linux which)
        optional+=(cups-client glib2)
        ;;
    *" debian "*|*" ubuntu "*)
        manager=apt-get
        packages+=(iproute2 iputils-ping iputils-tracepath openssh-client
                   bsdextrautils debianutils libc-bin)
        optional+=(cups-client cups-bsd libglib2.0-bin)
        ;;
    *)
        echo "Unsupported distribution: ${ID:-unknown}. Expected Fedora or Debian family." >&2
        exit 1 ;;
esac

admin=()
if (( EUID != 0 )); then admin=(sudo); fi
run() {
    if "$preview"; then
        printf '%q ' "${admin[@]}" "$@"
        printf '\n'
    else
        "${admin[@]}" "$@"
    fi
}

if ! "$preview"; then
    for cmd in "${admin[@]}" "$manager"; do
        if ! type -P "$cmd" >/dev/null; then
            echo "Missing $cmd. Run as root on a system with $manager." >&2
            exit 1
        fi
    done
fi
if [[ $manager == apt-get ]]; then run apt-get update; fi
run "$manager" install "${flags[@]}" "${packages[@]}"

# Atuin is called at shell startup but isn't packaged on every release.
if ! type -P atuin >/dev/null; then
    if "$preview"; then
        echo "# If available in the configured repositories:"
        run "$manager" install "${flags[@]}" atuin
    elif { [[ $manager == apt-get ]] && apt-cache show atuin >/dev/null 2>&1; } ||
         { [[ $manager == dnf ]] && dnf list --available atuin >/dev/null 2>&1; }; then
        run "$manager" install "${flags[@]}" atuin
    else
        echo "Atuin unavailable. Install it separately or disable 21-atuin before reloading Bash." >&2
    fi
fi
echo "For 21-atuin, see the README for ble.sh or bash-preexec setup."
if "$extras"; then
    run "$manager" install "${flags[@]}" "${optional[@]}"
fi
