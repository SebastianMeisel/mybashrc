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
          findutils gawk git grep gzip less make tar man-db neovim openssl python3 sed sudo tmux)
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

# User-local files belong to the account that will run Bash.
if (( EUID == 0 )) && [[ -n ${SUDO_USER:-} && $SUDO_USER != root ]]; then
    echo "Run without sudo. The script uses sudo for system packages only." >&2
    exit 1
fi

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

# Pin upstream inputs so a new release cannot silently change the install.
ble_revision=152942758f567e51fd17bdc7b3783d27b3c476aa
atuin_version=v18.28.0
ble_dir="$HOME/.local/share/blesh"
bin_dir="$HOME/.local/bin"

install_ble() (
    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT
    cd "$work"
    git init -q
    git remote add origin https://github.com/akinomyoga/ble.sh.git
    git fetch --depth=1 origin "$ble_revision"
    git checkout -q --detach "$ble_revision"
    git submodule update --init --recursive
    make install INSDIR="$ble_dir"
    test -s "$ble_dir/ble.sh"
)

install_atuin() (
    arch=$(uname -m)
    case "$arch" in
        x86_64) digest=f497f5c9af88c45f2015683330d292939ede572283f86b11bf97102d221e0119 ;;
        aarch64) digest=8848770807b2a9916d644ab84353f6f897b00ed5f9607d9c06b00d24d48621ba ;;
        *) echo "No bundled Atuin checksum for $arch. Install Atuin manually." >&2; exit 1 ;;
    esac
    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT
    cd "$work"
    asset="atuin-$arch-unknown-linux-musl.tar.gz"
    echo "Downloading Atuin $atuin_version for $arch from GitHub Releases."
    curl -fsSL --proto '=https' --retry 3 -o atuin.tar.gz \
        "https://github.com/atuinsh/atuin/releases/download/$atuin_version/$asset"
    printf '%s  atuin.tar.gz\n' "$digest" | sha256sum -c -
    tar -xOzf atuin.tar.gz --no-anchored atuin > atuin
    chmod 755 atuin
    ./atuin --version
    install -Dm755 atuin "$bin_dir/atuin"
)

if [[ ! -s "$ble_dir/ble.sh" ]]; then
    if "$preview"; then
        echo "# Build ble.sh ($ble_revision) from GitHub into $ble_dir"
    else
        install_ble
    fi
fi

if ! type -P atuin >/dev/null && [[ ! -x "$bin_dir/atuin" ]]; then
    if "$preview"; then
        echo "# If available in the configured repositories:"
        run "$manager" install "${flags[@]}" atuin
        echo "# Otherwise verify and install Atuin $atuin_version into $bin_dir"
    elif { [[ $manager == apt-get ]] && LC_ALL=C apt-cache policy atuin |
            grep -E 'Candidate: [0-9]' >/dev/null; } ||
         { [[ $manager == dnf ]] && dnf list --available atuin >/dev/null 2>&1; }; then
        run "$manager" install "${flags[@]}" atuin
    else
        install_atuin
    fi
fi
if "$extras"; then
    run "$manager" install "${flags[@]}" "${optional[@]}"
fi
