#!/bin/bash

# Exit immediately if a command exits with a non-zero status.
set -e

# --- Configuration ---
ANSIBLE_REPO="https://github.com/brootware/ansible-machine.git"
REPO_DIR="/tmp/ansible-machine"
MODE="full"
TARGET_USER=""
CREATE_AUTOMATION_USER="true"

# --- Helper Functions ---

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Bootstrap script for ansible-machine configuration.

Options:
  -u, --user <name>       Target username to provision (default: brootware).
  -m, --mac               Run the setup for macOS only (tags: mac).
  -d, --dotfiles          Run the setup for dotfiles only (tags: onlydotfiles).
      --no-automation-user Skip creating the dedicated automation user (goodegg).
  -h, --help              Display this help message and exit.

If no mode option is provided, the script performs a full setup for a new
Debian/Ubuntu-based system.
EOF
    exit 0
}

install_deps_debian() {
    echo ">>> Installing dependencies for Debian/Ubuntu..."
    sudo apt-get update
    sudo apt-get install -y zsh curl git pipx python3-passlib

    echo ">>> Installing Ansible with pipx..."
    pipx install --include-deps ansible
    pipx ensurepath
    pipx inject ansible passlib

    echo ">>> Setting root password (required for 'su' method BECOME password prompt)..."
    echo "Please enter a new password for the root user."
    sudo passwd root
}

install_galaxy_collections() {
    echo ">>> Installing Ansible Galaxy collections..."
    ansible-galaxy collection install ansible.posix community.general
}

verify_host_in_inventory() {
    echo ">>> Cloning/updating repository to check for hostname..."
    if [ -d "$REPO_DIR/.git" ]; then
        (cd "$REPO_DIR" && git pull)
    else
        git clone "$ANSIBLE_REPO" "$REPO_DIR"
    fi

    echo ">>> Verifying hostname exists in inventory..."
    if ! grep -q -E "^\s+($(hostname)|$(hostname -f)):" "$REPO_DIR/hosts.yml"; then
        echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!" >&2
        echo "ERROR: Host '$(hostname)' not found in hosts.yml." >&2
        echo "Please add this host to '$REPO_DIR/hosts.yml' and commit the change to your repository before proceeding." >&2
        echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!" >&2
        exit 1
    fi
    echo ">>> Host '$(hostname)' found in inventory."
}

run_ansible_full() {
    echo ">>> Running full Ansible playbook..."
    verify_host_in_inventory
    install_galaxy_collections

    if [ -z "$TARGET_USER" ]; then
        read -rp "Enter target username [brootware]: " TARGET_USER
    fi
    TARGET_USER=${TARGET_USER:-brootware}

    read -rsp "Enter password for ${TARGET_USER} (leave blank to skip password change): " user_passwd
    echo ""

    local extra_args=(
        -e "target_username=${TARGET_USER}"
        -e "create_automation_user=${CREATE_AUTOMATION_USER}"
    )
    if [ -n "$user_passwd" ]; then
        extra_args+=(-e "user_passwd=${user_passwd}")
    fi

    echo ">>> Running ansible-pull for user '${TARGET_USER}'..."
    # The -U flag handles both cloning for the first time and updating on subsequent runs.
    ansible-pull -U "$ANSIBLE_REPO" --purge -K "${extra_args[@]}"
}

run_ansible_mac() {
    echo ">>> Running Ansible for macOS setup..."
    install_galaxy_collections
    verify_host_in_inventory

    local extra_args=()
    if [ -n "$TARGET_USER" ]; then
        extra_args+=(
            -e "target_username=${TARGET_USER}"
            -e "target_user_home=/Users/${TARGET_USER}"
        )
    fi

    # The -K flag will prompt for the sudo password.
    ansible-pull -U "$ANSIBLE_REPO" -K --tags "mac" -vv "${extra_args[@]}"
}

run_ansible_dotfiles() {
    install_galaxy_collections
    verify_host_in_inventory
    echo ">>> Running Ansible for dotfiles setup..."

    echo ">>> Setting root password (required for 'su' method BECOME password prompt)..."
    echo "Please enter a new password for the root user."
    sudo passwd root

    if [ -z "$TARGET_USER" ]; then
        read -rp "Enter target username [brootware]: " TARGET_USER
    fi
    TARGET_USER=${TARGET_USER:-brootware}

    read -rp "Enter target group name [${TARGET_USER}]: " target_group
    read -rp "Enter target user home directory [/home/${TARGET_USER}]: " target_user_home

    # Use defaults for group and home if not provided
    target_group=${target_group:-$TARGET_USER}
    target_user_home=${target_user_home:-/home/$TARGET_USER}

    ansible-pull -U "$ANSIBLE_REPO" -K --tags "onlydotfiles" \
        -e "target_username=${TARGET_USER}" \
        -e "target_group=${target_group}" \
        -e "target_user_home=${target_user_home}"
}

# --- Main Logic ---

while [ "$#" -gt 0 ]; do
    case "$1" in
        -u|--user)
            if [ -z "${2:-}" ]; then
                echo "Error: '$1' requires a username argument." >&2
                usage
            fi
            TARGET_USER="$2"
            shift 2
            ;;
        -m|--mac)
            MODE="mac"
            shift
            ;;
        -d|--dotfiles)
            MODE="dotfiles"
            shift
            ;;
        --no-automation-user)
            CREATE_AUTOMATION_USER="false"
            shift
            ;;
        -h|--help)
            usage
            ;;
        *)
            echo "Error: Invalid option '$1'" >&2
            usage
            ;;
    esac
done

case "$MODE" in
    mac)
        run_ansible_mac
        ;;
    dotfiles)
        run_ansible_dotfiles
        ;;
    full)
        install_deps_debian
        run_ansible_full
        ;;
esac

echo "✅ Bootstrap complete!"
