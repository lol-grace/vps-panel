#!/usr/bin/env bash
set -u

# Base Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
BOLD='\033[1m'
RESET='\033[0m'

# Rainbow palette for color-shifting names
PALETTE=(
  '\033[1;31m' # Bright Red
  '\033[1;33m' # Bright Yellow
  '\033[1;32m' # Bright Green
  '\033[1;36m' # Bright Cyan
  '\033[1;34m' # Bright Blue
  '\033[1;35m' # Bright Magenta
)

# Print text with per-character cycling colors
color_shift_line() {
  local text="$1"
  local offset="${2:-0}"
  local len=${#text}
  local num_colors=${#PALETTE[@]}
  local out=""
  for (( i=0; i<len; i++ )); do
    local ch="${text:$i:1}"
    local color_idx=$(( (i + offset) % num_colors ))
    out+="${PALETTE[$color_idx]}${ch}"
  done
  echo -e "${out}${RESET}"
}

# Auto-detect half of RAM (GB), CPU cores, and free Disk (GB)
calc_half_resources() {
  local total_ram_mb total_cpu free_disk_gb
  total_ram_mb=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
  HALF_RAM_GB=$(( total_ram_mb / 2048 ))
  [ "$HALF_RAM_GB" -lt 1 ] && HALF_RAM_GB=1

  total_cpu=$(nproc 2>/dev/null || echo 2)
  HALF_CPU=$(( total_cpu / 2 ))
  [ "$HALF_CPU" -lt 1 ] && HALF_CPU=1

  free_disk_gb=$(df -BG / | awk 'NR==2 {gsub("G","",$4); print $4}')
  HALF_DISK_GB=$(( free_disk_gb / 2 ))
  [ "$HALF_DISK_GB" -lt 10 ] && HALF_DISK_GB=10
}

draw_banner() {
  calc_half_resources
  local kvm_status
  if [ -e /dev/kvm ]; then
    kvm_status="${GREEN}/dev/kvm AVAILABLE${RESET}"
  else
    kvm_status="${YELLOW}NOT FOUND (TCG fallback)${RESET}"
  fi

  # Animate the credit line colors briefly when opening the dashboard
  for step in {0..11}; do
    tput cup 0 0 2>/dev/null || clear
    echo -e "${CYAN}${BOLD}"
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║           VPS & PTERODACTYL SETUP WIZARD                     ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo -e "${RESET}"
    printf "     "
    color_shift_line "★ Credit: grace.lol10  |  Made by MrSkyEshan ★" "$step"
    echo ""
    echo "────────────────────────────────────────────────────────────────"
    echo -e "  KVM Status : ${kvm_status}"
    echo -e "  Half Alloc : ${BOLD}RAM=${HALF_RAM_GB}G${RESET} | ${BOLD}CPU=${HALF_CPU}${RESET} | ${BOLD}DISK=${HALF_DISK_GB}G${RESET}"
    echo "────────────────────────────────────────────────────────────────"
    echo -e "  ${CYAN}1.${RESET} Make Vps Pterodactyl & Aerodactyl Support"
    echo -e "  ${CYAN}2.${RESET} Install Cloudflared Tunnel"
    echo -e "  ${CYAN}3.${RESET} Install Pterodactyl(Not Added Yet)"
    echo -e "  ${CYAN}4.${RESET} Install CLOUD VPS IN CURRENT VPS"
    echo -e "  ${RED}0.${RESET} Exit"
    echo "────────────────────────────────────────────────────────────────"
    sleep 0.08
  done
}

run_base_prep() {
  echo -e "${CYAN}[1/3] Installing QEMU & cloud-image tools...${RESET}"
  sudo apt install -y qemu-system cloud-image-utils wget

  echo -e "${CYAN}[2/3] Refreshing apt package lists...${RESET}"
  sudo apt-get update && sudo apt update

  echo -e "${CYAN}[3/3] Checking /dev/kvm...${RESET}"
  KVM_CHECK=$(ls /dev/kvm 2>/dev/null || true)
  if [ "$KVM_CHECK" = "/dev/kvm" ]; then
    HAS_KVM=1
    echo -e "${GREEN}Detected: /dev/kvm${RESET}"
  else
    HAS_KVM=0
    echo -e "${YELLOW}/dev/kvm not present; running without hardware KVM.${RESET}"
  fi
}

fallback_qemu_ubuntu() {
  echo -e "${YELLOW}Docker could not start; booting an inner Ubuntu VM via QEMU instead...${RESET}"
  mkdir -p /opt/inner-ubuntu && cd /opt/inner-ubuntu || return 1
  if [ ! -f ubuntu.img ]; then
    wget -O ubuntu.img "https://ubuntu.com"
    qemu-img resize ubuntu.img "${HALF_DISK_GB}G"
  fi
  cat > user-data <<EOF
#cloud-config
password: root123
chpasswd: { expire: false }
ssh_pwauth: true
runcmd:
  - apt-get update
  - apt-get install -y docker.io
  - systemctl enable --now docker
EOF
  cloud-localds seed.img user-data

  local accel="-accel tcg"
  [ "$HAS_KVM" -eq 1 ] && accel="-enable-kvm -cpu host"

  nohup qemu-system-x86_64 $accel \
    -m "$((HALF_RAM_GB * 1024))" \
    -smp "$HALF_CPU" \
    -drive file=ubuntu.img,if=virtio \
    -drive file=seed.img,if=virtio,format=raw \
    -netdev user,id=n1,hostfwd=tcp::2026-:22,hostfwd=tcp::8080-:8080,hostfwd=tcp::2022-:2022 \
    -device virtio-net-pci,netdev=n1 \
    -nographic >/opt/inner-ubuntu/qemu.log 2>&1 &
  echo -e "${GREEN}Inner Ubuntu VM started in background (SSH port 2026, log: /opt/inner-ubuntu/qemu.log).${RESET}"
}

deploy_debvps_container() {
  calc_half_resources
  if ! command -v docker >/dev/null 2>&1; then
    echo -e "${YELLOW}Docker not installed. Installing docker.io...${RESET}"
    if ! sudo apt install -y docker.io; then
      fallback_qemu_ubuntu
      return
    fi
    sudo systemctl enable --now docker 2>/dev/null || true
  fi

  if ! docker info >/dev/null 2>&1; then
    fallback_qemu_ubuntu
    return
  fi

  docker rm -f mydebvps >/dev/null 2>&1 || true

  if [ "$HAS_KVM" -eq 1 ]; then
    docker run -d \
      --name mydebvps \
      --privileged \
      --device /dev/kvm \
      -p 6080:6080 \
      -p 2026:2222 \
      -e RAM="${HALF_RAM_GB}G" \
      -e CPU="${HALF_CPU}" \
      -e DISK="${HALF_DISK_GB}G" \
      -e VNC_PASS=admin123 \
      -e ROOT_PASS=root123 \
      -v mydebvps-data:/vm \
      --restart unless-stopped \
      my/debianvps || fallback_qemu_ubuntu
  else
    docker run -d \
      --name mydebvps \
      --privileged \
      -p 6080:6080 \
      -p 2026:2222 \
      -e RAM="${HALF_RAM_GB}G" \
      -e CPU="${HALF_CPU}" \
      -e DISK="${HALF_DISK_GB}G" \
      -e VNC_PASS=admin123 \
      -e ROOT_PASS=root123 \
      -v mydebvps-data:/vm \
      --restart unless-stopped \
      my/debianvps || fallback_qemu_ubuntu
  fi
}

option_ptero_support() {
  run_base_prep
  deploy_debvps_container
  local arch
  arch=$([ "$(uname -m)" = "x86_64" ] && echo amd64 || echo arm64)
  sudo mkdir -p /etc/pterodactyl
  sudo curl -sSL -o /usr/local/bin/wings \
    "https://github.com{arch}" || true
  sudo chmod u+x /usr/local/bin/wings 2>/dev/null || true
  echo -e "${GREEN}Pterodactyl & Aerodactyl environment setup finished.${RESET}"
}

option_cloudflared() {
  local arch pkg
  arch=$([ "$(uname -m)" = "x86_64" ] && echo amd64 || echo arm64)
  pkg="/tmp/cloudflared-linux-${arch}.deb"
  wget -O "$pkg" "https://github.com{arch}.deb"
  sudo dpkg -i "$pkg" || sudo apt-get install -f -y
  echo -e "${GREEN}cloudflared installed. Run: cloudflared tunnel login${RESET}"
}

clear
while true; do
  draw_banner
  read -rp "Choose an option [0-4]: " choice
  case "$choice" in
    1) option_ptero_support ;;
    2) option_cloudflared ;;
    3) echo -e "${YELLOW}Install Pterodactyl is not added yet.${RESET}" ;;
    4) run_base_prep && deploy_debvps_container ;;
    0) exit 0 ;;
    *) echo -e "${RED}Invalid option.${RESET}" ;;
  esac
  read -rp "Press Enter to return to the menu..." _
  clear
done
