#!/usr/bin/env bash
#
# QEMU VM launcher for testing bastion-harden
#
# Usage:
#   ./test-vm.sh setup    -- download image, generate SSH key, create VM
#   ./test-vm.sh start    -- boot the VM
#   ./test-vm.sh ssh      -- SSH into the VM
#   ./test-vm.sh test     -- copy harden.sh into VM and run dry-run
#   ./test-vm.sh run      -- copy harden.sh into VM and run for real
#   ./test-vm.sh stop     -- shutdown the VM
#   ./test-vm.sh clean    -- delete all VM files
#
set -euo pipefail

VM_DIR="$(cd "$(dirname "$0")" && pwd)/.vm"
VM_IMAGE="$VM_DIR/test-vm.img"
BASE_IMAGE="$VM_DIR/noble-server-cloudimg-amd64.img"
SEED_IMAGE="$VM_DIR/seed.img"
SSH_KEY="$VM_DIR/vm_key"
SSH_PORT=2222
VM_RAM=2048
VM_CPUS=2
VM_DISK=10G
PID_FILE="$VM_DIR/vm.pid"

log() { echo -e "\033[1;34m[vm]\033[0m $1"; }
err() { echo -e "\033[1;31m[vm]\033[0m $1" >&2; exit 1; }

cmd_setup() {
    log "Setting up test VM environment..."
    mkdir -p "$VM_DIR"

    # Install cloud-image-utils if missing
    if ! command -v cloud-localds &>/dev/null; then
        log "Installing cloud-image-utils..."
        sudo apt-get update -qq && sudo apt-get install -y -qq cloud-image-utils
    fi

    # Download Ubuntu 24.04 cloud image
    if [[ ! -f "$BASE_IMAGE" ]]; then
        log "Downloading Ubuntu 24.04 cloud image..."
        wget -q --show-progress -O "$BASE_IMAGE" \
            "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
    else
        log "Base image already exists, skipping download"
    fi

    # Generate SSH key for VM access
    if [[ ! -f "$SSH_KEY" ]]; then
        log "Generating SSH key pair..."
        ssh-keygen -t ed25519 -f "$SSH_KEY" -N "" -C "bastion-harden-test"
    else
        log "SSH key already exists, skipping"
    fi

    # Create working copy of disk image
    log "Creating VM disk ($VM_DISK)..."
    cp "$BASE_IMAGE" "$VM_IMAGE"
    qemu-img resize "$VM_IMAGE" "$VM_DISK"

    # Create cloud-init user-data
    local pubkey
    pubkey=$(cat "$SSH_KEY.pub")

    cat > "$VM_DIR/user-data" <<EOF
#cloud-config
hostname: bastion-test
users:
  - name: testuser
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    lock_passwd: false
    plain_text_passwd: testpass
    ssh_authorized_keys:
      - $pubkey
package_update: true
packages:
  - git
EOF

    # Build seed ISO
    log "Building cloud-init seed image..."
    cloud-localds "$SEED_IMAGE" "$VM_DIR/user-data"

    log "Setup complete! Run: ./test-vm.sh start"
}

cmd_start() {
    [[ -f "$VM_IMAGE" ]] || err "VM not set up. Run: ./test-vm.sh setup"

    if [[ -f "$PID_FILE" ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
        err "VM already running (PID $(cat "$PID_FILE"))"
    fi

    log "Starting VM (SSH will be on localhost:$SSH_PORT)..."
    qemu-system-x86_64 \
        -m "$VM_RAM" \
        -smp "$VM_CPUS" \
        -enable-kvm \
        -drive file="$VM_IMAGE",format=qcow2 \
        -drive file="$SEED_IMAGE",format=raw \
        -net nic -net user,hostfwd=tcp::${SSH_PORT}-:22 \
        -display none \
        -serial none \
        -daemonize \
        -pidfile "$PID_FILE"

    log "VM started. Waiting for SSH..."

    local attempts=0
    while ! ssh -q -p "$SSH_PORT" -i "$SSH_KEY" \
        -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null \
        -o ConnectTimeout=2 \
        testuser@localhost exit 0 2>/dev/null; do
        ((attempts++))
        if [[ $attempts -ge 60 ]]; then
            err "Timeout waiting for SSH after 60 seconds"
        fi
        sleep 1
    done

    log "VM ready! Run: ./test-vm.sh ssh"
}

cmd_ssh() {
    [[ -f "$PID_FILE" ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null || err "VM not running. Run: ./test-vm.sh start"

    ssh -p "$SSH_PORT" -i "$SSH_KEY" \
        -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null \
        testuser@localhost
}

vm_scp() {
    scp -P "$SSH_PORT" -i "$SSH_KEY" \
        -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null \
        "$@"
}

vm_ssh() {
    ssh -p "$SSH_PORT" -i "$SSH_KEY" \
        -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null \
        testuser@localhost "$@"
}

cmd_test() {
    [[ -f "$PID_FILE" ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null || err "VM not running. Run: ./test-vm.sh start"

    local script_dir
    script_dir="$(cd "$(dirname "$0")" && pwd)"

    log "Copying harden.sh to VM..."
    vm_scp "$script_dir/harden.sh" testuser@localhost:~/

    log "Running harden.sh --dry-run inside VM..."
    vm_ssh "chmod +x ~/harden.sh && sudo ~/harden.sh --dry-run"
}

cmd_run() {
    [[ -f "$PID_FILE" ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null || err "VM not running. Run: ./test-vm.sh start"

    local script_dir
    script_dir="$(cd "$(dirname "$0")" && pwd)"

    log "Copying harden.sh to VM..."
    vm_scp "$script_dir/harden.sh" testuser@localhost:~/

    log "Running harden.sh for REAL inside VM..."
    vm_ssh "chmod +x ~/harden.sh && sudo ~/harden.sh --ssh-port 22 --allow-ports 80,443"
}

cmd_stop() {
    if [[ -f "$PID_FILE" ]]; then
        local pid
        pid=$(cat "$PID_FILE")
        if kill -0 "$pid" 2>/dev/null; then
            log "Shutting down VM (PID $pid)..."
            vm_ssh "sudo shutdown -h now" 2>/dev/null || true
            sleep 3
            kill "$pid" 2>/dev/null || true
            log "VM stopped"
        else
            log "VM not running"
        fi
        rm -f "$PID_FILE"
    else
        log "No VM PID file found"
    fi
}

cmd_clean() {
    cmd_stop 2>/dev/null || true
    if [[ -d "$VM_DIR" ]]; then
        log "Removing VM files..."
        rm -rf "$VM_DIR"
        log "Cleaned up"
    else
        log "Nothing to clean"
    fi
}

cmd_status() {
    if [[ -f "$PID_FILE" ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
        log "VM running (PID $(cat "$PID_FILE")), SSH on localhost:$SSH_PORT"
    else
        log "VM not running"
    fi
}

# ─── Main ────────────────────────────────────────────────────────────────────

case "${1:-help}" in
    setup)  cmd_setup ;;
    start)  cmd_start ;;
    ssh)    cmd_ssh ;;
    test)   cmd_test ;;
    run)    cmd_run ;;
    stop)   cmd_stop ;;
    clean)  cmd_clean ;;
    status) cmd_status ;;
    help|*)
        cat <<EOF
Usage: ./test-vm.sh <command>

Commands:
  setup    Download Ubuntu image, generate SSH key, prepare VM disk
  start    Boot the VM in background (SSH on localhost:$SSH_PORT)
  ssh      Open an interactive SSH session to the VM
  test     Copy harden.sh into VM and run --dry-run
  run      Copy harden.sh into VM and run for real
  stop     Shutdown the VM
  clean    Delete all VM files (.vm directory)
  status   Check if VM is running
EOF
        ;;
esac
