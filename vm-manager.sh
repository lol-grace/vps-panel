#!/usr/bin/env bash
set -e

# ==============================================================================
#   NESTED VPS CREATION WIZARD - BY MrSkyEshan , grace.lol10
# ==============================================================================

WORK_DIR="$HOME/nested-vps"
CONFIG_FILE="$WORK_DIR/vm.conf"
IMG_URL="https://ubuntu.com"
BASE_IMG="$WORK_DIR/base-ubuntu.img"
DISK_IMG="$WORK_DIR/vps-disk.qcow2"
SEED_IMG="$WORK_DIR/seed.img"
PID_FILE="$WORK_DIR/qemu.pid"
LOG_FILE="$WORK_DIR/qemu.log"
SSHX_LOG="$WORK_DIR/sshx.log"

mkdir -p "$WORK_DIR"
export PATH="$HOME/.local/bin:/usr/local/bin:$PATH"

# Rich ANSI Colors & Styles
BOLD='\033[1m'
DIM='\033[2m'
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
BG_BLUE='\033[44m'
NC='\033[0m'

print_banner() {
    clear
    echo -e "${CYAN}${BOLD}╔══════════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${CYAN}${BOLD}║${NC}  ${MAGENTA}${BOLD}★${NC} ${WHITE}${BOLD}NESTED VPS CREATION WIZARD${NC} ${YELLOW}${BOLD}- BY MrSkyEshan , grace.lol10${NC} ${MAGENTA}${BOLD}★${NC}  ${CYAN}${BOLD}║${NC}"
    echo -e "${CYAN}${BOLD}╚══════════════════════════════════════════════════════════════════╝${NC}"
}

install_host_deps() {
    echo -e "\n${CYAN}${BOLD}[*] Installing Host Dependencies (QEMU, Cloud-Init, Curl, Wget, sshx)...${NC}"
    if command -v apt-get >/dev/null 2>&1; then
        SUDO=""
        if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
            SUDO="sudo"
        fi
        $SUDO apt-get update -qq
        $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
            qemu-system-x86 qemu-utils cloud-image-utils wget curl \
            openssh-client net-tools procps iproute2 > /dev/null
    fi

    if ! command -v sshx >/dev/null 2>&1; then
        echo -e "${MAGENTA}[*] Installing sshx binary for browser terminal access...${NC}"
        curl -sSf https://sshx.io | sh > /dev/null
    fi
    echo -e "${GREEN}[✓] All host packages are ready!${NC}"
}

is_running() {
    if [ -f "$PID_FILE" ]; then
        PID=$(cat "$PID_FILE")
        if ps -p "$PID" > /dev/null 2>&1; then
            return 0
        fi
    fi
    return 1
}

get_host_stats() {
    TOTAL_RAM=$(free -m 2>/dev/null | awk '/^Mem:/{print $2}' || echo "N/A")
    USED_RAM=$(free -m 2>/dev/null | awk '/^Mem:/{print $3}' || echo "N/A")
    CPU_CORES=$(nproc 2>/dev/null || echo "1")
    DISK_FREE=$(df -h "$WORK_DIR" 2>/dev/null | awk 'NR==2{print $4}' || echo "N/A")
}

setup_wizard() {
    print_banner
    echo -e "${YELLOW}${BOLD}  >> Welcome to the Interactive Nested VPS Setup Wizard <<${NC}\n"

    read -rp "$(echo -e "${CYAN}1. Enter VM Username${NC} [default: ${GREEN}root${NC}]: ")" VM_USER
    VM_USER=${VM_USER:-root}

    while true; do
        read -rsp "$(echo -e "${CYAN}2. Enter VM Root/User Password${NC} (${RED}required${NC}): ")" VM_PASS
        echo ""
        if [ -n "$VM_PASS" ]; then break; fi
        echo -e "${RED}[!] Password cannot be empty. Please try again.${NC}"
    done

    read -rp "$(echo -e "${CYAN}3. Allocate RAM in MB${NC} (e.g., 2048 for 2GB) [default: ${GREEN}2048${NC}]: ")" VM_RAM
    VM_RAM=${VM_RAM:-2048}

    read -rp "$(echo -e "${CYAN}4. Allocate CPU Cores${NC} (e.g., 1 or 2) [default: ${GREEN}1${NC}]: ")" VM_CPU
    VM_CPU=${VM_CPU:-1}

    read -rp "$(echo -e "${CYAN}5. Virtual Disk Size${NC} (e.g., 10G, 15G, 20G) [default: ${GREEN}12G${NC}]: ")" VM_DISK
    VM_DISK=${VM_DISK:-12G}

    read -rp "$(echo -e "${CYAN}6. Host Port for VM SSH${NC} [default: ${GREEN}2222${NC}]: ")" SSH_PORT
    SSH_PORT=${SSH_PORT:-2222}

    read -rp "$(echo -e "${CYAN}7. Host Port for Your Python Panel${NC} [default: ${GREEN}8080${NC}]: ")" PANEL_PORT
    PANEL_PORT=${PANEL_PORT:-8080}

    read -rp "$(echo -e "${CYAN}8. Extra Host Port to Forward${NC} (for Bots/SFTP/Apps) [default: ${GREEN}25565${NC}]: ")" EXTRA_PORT
    EXTRA_PORT=${EXTRA_PORT:-25565}

    read -rp "$(echo -e "${CYAN}9. Auto-install Docker, Python3, Git & sshx inside VM on boot?${NC} [Y/n]: ")" AUTO_SETUP
    AUTO_SETUP=${AUTO_SETUP:-Y}

    # Save configuration
    cat << EOF > "$CONFIG_FILE"
VM_USER="$VM_USER"
VM_PASS="$VM_PASS"
VM_RAM="$VM_RAM"
VM_CPU="$VM_CPU"
VM_DISK="$VM_DISK"
SSH_PORT="$SSH_PORT"
PANEL_PORT="$PANEL_PORT"
EXTRA_PORT="$EXTRA_PORT"
AUTO_SETUP="$AUTO_SETUP"
EOF

    install_host_deps

    if [ ! -f "$BASE_IMG" ]; then
        echo -e "\n${CYAN}[*] Downloading Ubuntu 22.04 LTS Minimal Cloud Image...${NC}"
        wget -q --show-progress -O "$BASE_IMG" "$IMG_URL"
    else
        echo -e "\n${GREEN}[✓] Base Ubuntu image already cached.${NC}"
    fi

    echo -e "${CYAN}[*] Creating ${YELLOW}${VM_DISK}${CYAN} QCOW2 virtual hard drive...${NC}"
    rm -f "$DISK_IMG"
    qemu-img create -f qcow2 -b "$BASE_IMG" -F qcow2 "$DISK_IMG" "$VM_DISK" > /dev/null

    echo -e "${CYAN}[*] Building Cloud-Init user-data & auto-installer scripts...${NC}"

    # Build runcmd block depending on user choice
    if [[ "$AUTO_SETUP" =~ ^[Yy]$ ]]; then
        EXTRA_RUNCMD=$(cat << 'INNER'
  - apt-get update -y
  - apt-get install -y curl wget git python3 python3-pip python3-venv tmux nano htop ca-certificates gnupg
  - curl -fsSL https://docker.com | sh
  - systemctl enable docker && systemctl start docker
  - curl -sSf https://sshx.io | sh
  - echo "VM_SETUP_COMPLETE" > /var/log/vm-ready.flag
INNER
)
    else
        EXTRA_RUNCMD=$(cat << 'INNER'
  - echo "VM_SETUP_COMPLETE" > /var/log/vm-ready.flag
INNER
)
    fi

    cat << EOF > "$WORK_DIR/user-data"
#cloud-config
hostname: MrSkyEshan-VPS
manage_etc_hosts: true
disable_root: false
ssh_pwauth: true
chpasswd:
  list: |
    root:$VM_PASS
    $VM_USER:$VM_PASS
  expire: false
users:
  - default
  - name: $VM_USER
    sudo: ALL=(ALL) NOPASSWD:ALL
    groups: users, admin, sudo
    shell: /bin/bash
    lock_passwd: false
runcmd:
  - sed -i 's/^#*PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
  - sed -i 's/^#*PasswordAuthentication.*/PasswordAuthentication yes/' /etc/ssh/sshd_config
  - systemctl restart ssh || systemctl restart sshd
$EXTRA_RUNCMD
EOF

    cat << EOF > "$WORK_DIR/meta-data"
instance-id: mrskyeshan-gracelol10-vm
local-hostname: MrSkyEshan-VPS
EOF

    cloud-localds "$SEED_IMG" "$WORK_DIR/user-data" "$WORK_DIR/meta-data"
    echo -e "\n${GREEN}${BOLD}[✓] Nested VPS successfully created!${NC}"
    echo -e "${YELLOW}[i] Starting your VPS automatically in 2 seconds...${NC}"
    sleep 2
    start_vm
}

start_vm() {
    if [ ! -f "$CONFIG_FILE" ]; then
        echo -e "${RED}[!] No VPS configured yet. Please run Option 1 (Creation Wizard) first!${NC}"
        sleep 2
        return
    fi
    if is_running; then
        echo -e "${YELLOW}[!] Nested VPS is already running (PID: $(cat "$PID_FILE")).${NC}"
        sleep 2
        return
    fi

    source "$CONFIG_FILE"

    if [ -e /dev/kvm ] && [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
        ACCEL="-enable-kvm -cpu host"
        MODE="${GREEN}KVM Hardware Acceleration${NC}"
    else
        ACCEL="-cpu max"
        MODE="${YELLOW}QEMU Software Emulation (Altare Container Mode)${NC}"
    fi

    echo -e "${CYAN}[*] Booting Nested VPS with $MODE...${NC}"
    nohup qemu-system-x86_64 \
        $ACCEL \
        -m "$VM_RAM" \
        -smp "$VM_CPU" \
        -drive file="$DISK_IMG",format=qcow2,if=virtio,cache=writeback \
        -cdrom "$SEED_IMG" \
        -netdev user,id=net0,hostfwd=tcp::"$SSH_PORT"-:22,hostfwd=tcp::"$PANEL_PORT"-:"$PANEL_PORT",hostfwd=tcp::"$EXTRA_PORT"-:"$EXTRA_PORT" \
        -device virtio-net-pci,netdev=net0 \
        -nographic > "$LOG_FILE" 2>&1 &

    echo $! > "$PID_FILE"
    echo -e "${GREEN}${BOLD}[✓] Nested VPS is now booting in the background! (PID: $!)${NC}"
    echo -e "${YELLOW}[i] Tip: First boot takes 2-4 mins without KVM to install Docker & Python.${NC}"
    echo -e "${YELLOW}[i] Use Option 7 to watch live boot logs until 'login:' appears.${NC}"
    sleep 3
}

stop_vm() {
    if is_running; then
        PID=$(cat "$PID_FILE")
        echo -e "${YELLOW}[*] Shutting down Nested VPS (PID: $PID)...${NC}"
        kill "$PID" 2>/dev/null || true
        rm -f "$PID_FILE"
        echo -e "${GREEN}[✓] Nested VPS stopped cleanly.${NC}"
    else
        echo -e "${RED}[!] Nested VPS is not currently running.${NC}"
    fi
    sleep 2
}

restart_vm() {
    stop_vm
    start_vm
}

ssh_into_vm() {
    if [ ! -f "$CONFIG_FILE" ]; then
        echo -e "${RED}[!] No VPS configured yet.${NC}"
        sleep 2
        return
    fi
    if ! is_running; then
        echo -e "${RED}[!] VPS is stopped! Start it first using Option 2.${NC}"
        sleep 2
        return
    fi
    source "$CONFIG_FILE"
    echo -e "${CYAN}${BOLD}[*] Connecting to Nested VPS ($VM_USER@127.0.0.1 -p $SSH_PORT)...${NC}"
    echo -e "${YELLOW}[i] Your Password: ${WHITE}${BOLD}$VM_PASS${NC}"
    echo -e "${DIM}(If connection is refused, the VM is still booting—wait 60s and retry)${NC}\n"
    ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 -p "$SSH_PORT" "$VM_USER"@127.0.0.1 || true
    read -rp "Press Enter to return to dashboard..."
}

start_sshx() {
    install_host_deps
    echo -e "\n${MAGENTA}${BOLD}[*] Starting sshx Instant Web Terminal...${NC}"
    echo -e "${YELLOW}[i] Copy the https://sshx.io... link below to access your terminal from any browser!${NC}"
    echo -e "${DIM}(Press Ctrl+C inside sshx when you want to close the web session)${NC}\n"
    sshx || "$HOME/.local/bin/sshx"
    read -rp "Press Enter to return to dashboard..."
}

view_logs() {
    if [ -f "$LOG_FILE" ]; then
        echo -e "${CYAN}${BOLD}--- Last 30 Lines of Nested VPS Boot Console ---${NC}"
        tail -n 30 "$LOG_FILE"
        echo -e "${CYAN}${BOLD}------------------------------------------------${NC}"
    else
        echo -e "${RED}[!] No boot logs found yet.${NC}"
    fi
    read -rp "Press Enter to return to dashboard..."
}

show_credentials() {
    if [ ! -f "$CONFIG_FILE" ]; then
        echo -e "${RED}[!] No VPS configured yet.${NC}"
        sleep 2
        return
    fi
    source "$CONFIG_FILE"
    print_banner
    echo -e "${YELLOW}${BOLD}  >> Saved Nested VPS Connection Details <<${NC}\n"
    echo -e "  ${CYAN}Username:${NC}       ${WHITE}${BOLD}$VM_USER${NC}"
    echo -e "  ${CYAN}Password:${NC}       ${WHITE}${BOLD}$VM_PASS${NC}"
    echo -e "  ${CYAN}Local SSH Cmd:${NC}  ${GREEN}ssh $VM_USER@127.0.0.1 -p $SSH_PORT${NC}"
    echo -e "  ${CYAN}Allocated Spec:${NC} ${YELLOW}${VM_RAM}MB RAM | ${VM_CPU} vCPU | ${VM_DISK} Disk${NC}"
    echo -e "  ${CYAN}Forwarded Ports:${NC}"
    echo -e "     • SSH Port:    ${GREEN}$SSH_PORT -> 22${NC}"
    echo -e "     • Panel Port:  ${GREEN}$PANEL_PORT -> $PANEL_PORT${NC}"
    echo -e "     • Extra Port:  ${GREEN}$EXTRA_PORT -> $EXTRA_PORT${NC}"
    echo ""
    read -rp "Press Enter to return to dashboard..."
}

delete_vm() {
    read -rp "$(echo -e "${RED}${BOLD}Are you sure you want to permanently delete the Nested VPS? (y/N): ${NC}")" confirm
    if [[ "$confirm" =~ ^[Yy]$ ]]; then
        stop_vm
        rm -rf "$DISK_IMG" "$SEED_IMG" "$CONFIG_FILE" "$LOG_FILE"
        echo -e "${GREEN}[✓] Nested VPS disk and configuration wiped.${NC}"
    else
        echo -e "${YELLOW}[i] Deletion cancelled.${NC}"
    fi
    sleep 2
}

# ==============================================================================
#                              MAIN DASHBOARD LOOP
# ==============================================================================
while true; do
    print_banner
    get_host_stats

    echo -e "  ${BLUE}${BOLD}Host Resources:${NC} ${WHITE}${USED_RAM}/${TOTAL_RAM} MB RAM${NC} | ${WHITE}${CPU_CORES} vCPU${NC} | ${WHITE}${DISK_FREE} Free Disk${NC}"

    if [ -e /dev/kvm ] && [ -r /dev/kvm ]; then
        echo -e "  ${BLUE}${BOLD}Virtualization:${NC} ${GREEN}KVM Enabled (Fast)${NC}"
    else
        echo -e "  ${BLUE}${BOLD}Virtualization:${NC} ${YELLOW}QEMU Emulation (Altare Compatible)${NC}"
    fi

    if is_running; then
        source "$CONFIG_FILE"
        echo -e "  ${BLUE}${BOLD}VPS Status:${NC}     ${GREEN}${BOLD}● ONLINE${NC} (PID: $(cat "$PID_FILE"))"
        echo -e "  ${BLUE}${BOLD}Quick Connect:${NC}  ${CYAN}ssh $VM_USER@127.0.0.1 -p $SSH_PORT${NC} | ${MAGENTA}Panel Port: $PANEL_PORT${NC}"
    else
        echo -e "  ${BLUE}${BOLD}VPS Status:${NC}     ${RED}${BOLD}○ OFFLINE${NC}"
    fi

    echo -e "${CYAN}──────────────────────────────────────────────────────────────────${NC}"
    echo -e "  ${GREEN}${BOLD}[1]${NC} ${WHITE}Create / Reconfigure Nested VPS (Setup Wizard)${NC}"
    echo -e "  ${GREEN}${BOLD}[2]${NC} ${WHITE}Start Nested VPS${NC}"
    echo -e "  ${YELLOW}${BOLD}[3]${NC} ${WHITE}Stop Nested VPS${NC}"
    echo -e "  ${YELLOW}${BOLD}[4]${NC} ${WHITE}Restart Nested VPS${NC}"
    echo -e "  ${CYAN}${BOLD}[5]${NC} ${WHITE}Connect to Nested VPS (SSH Shell)${NC}"
    echo -e "  ${MAGENTA}${BOLD}[6]${NC} ${WHITE}Launch sshx Web Terminal (Browser Access)${NC}"
    echo -e "  ${BLUE}${BOLD}[7]${NC} ${WHITE}View Live Boot Logs & Docker Install Progress${NC}"
    echo -e "  ${BLUE}${BOLD}[8]${NC} ${WHITE}View Saved Credentials & Forwarded Ports${NC}"
    echo -e "  ${RED}${BOLD}[9]${NC} ${WHITE}Delete / Wipe Nested VPS${NC}"
    echo -e "  ${DIM}[0] Exit Dashboard${NC}"
    echo -e "${CYAN}──────────────────────────────────────────────────────────────────${NC}"
    read -rp "$(echo -e "${YELLOW}${BOLD}Select an option [0-9]: ${NC}")" choice

    case $choice in
        1) setup_wizard ;;
        2) start_vm ;;
        3) stop_vm ;;
        4) restart_vm ;;
        5) ssh_into_vm ;;
        6) start_sshx ;;
        7) view_logs ;;
        8) show_credentials ;;
        9) delete_vm ;;
        0) echo -e "${CYAN}Goodbye! - BY MrSkyEshan , grace.lol10${NC}"; exit 0 ;;
        *) echo -e "${RED}[!] Invalid selection!${NC}"; sleep 1 ;;
    esac
done
