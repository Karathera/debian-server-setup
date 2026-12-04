#!/usr/bin/env bash
# collect-info.sh: print the hardware and Debian details needed to plan the config files.
#
# Read-only: it changes nothing and writes no files. Redirect the output to save it.
# Runs without root, but memory (DIMM/ECC) details need root, so sudo gives a fuller report.
#
# Usage (works from bash, zsh and fish):
#   sudo ./scripts/collect-info.sh > info.txt
#   ./scripts/collect-info.sh --help

# No `set -e`: one missing tool or unreadable file must not stop the rest of the report.
set -u

VERSION="0.1.0"

usage() {
    cat <<'EOF'
collect-info.sh: print hardware and Debian info for planning the config files.

Read-only; writes nothing. Run with sudo for memory (DIMM/ECC) details.

  sudo ./scripts/collect-info.sh > info.txt
  ./scripts/collect-info.sh --help

Sections: system, board, cpu, memory, storage, gpu, network, debian.
EOF
}

case "${1:-}" in
    -h | --help) usage; exit 0 ;;
    "") ;;
    *) echo "unknown argument: $1 (try --help)" >&2; exit 2 ;;
esac

section() { printf '\n== %s ==\n' "$1"; }
have() { command -v "$1" >/dev/null 2>&1; }
note() { printf '  (%s)\n' "$1"; }
is_root() { [[ $EUID -eq 0 ]]; }
# Reads a sysfs file or prints "-", so a missing attribute doesn't break the line.
rd() { local v; v=$(cat "$1" 2>/dev/null) && [[ -n $v ]] && printf '%s' "$v" || printf '%s' "-"; }
missing() { note "$1 not installed; on Debian: apt install $2"; }

printf 'collect-info.sh %s  |  %s  |  run as %s\n' \
    "$VERSION" "$(date -u '+%Y-%m-%d %H:%M UTC')" "$(is_root && echo root || echo "user (some details skipped)")"

# ---------------------------------------------------------------- system
section "system"
if [[ -r /etc/os-release ]]; then
    # Subshell so os-release variables don't leak into this script.
    (. /etc/os-release; printf 'os:           %s (codename: %s)\n' "${PRETTY_NAME:-?}" "${VERSION_CODENAME:-?}")
fi
printf 'kernel:       %s (%s)\n' "$(uname -r)" "$(uname -m)"
printf 'hostname:     %s\n' "$(uname -n)"
# systemd-detect-virt prints "none" itself but exits 1 on bare metal, so don't add a fallback.
have systemd-detect-virt && printf 'virtualized:  %s\n' "$(systemd-detect-virt 2>/dev/null)"

if [[ -d /sys/firmware/efi ]]; then
    printf 'boot mode:    UEFI\n'
    # Secure Boot matters because the NVIDIA kernel module then has to be signed (MOK).
    # Reading the EFI variable directly avoids depending on mokutil, which minimal installs lack.
    sb_file=$(ls /sys/firmware/efi/efivars/SecureBoot-* 2>/dev/null | head -n1)
    if [[ -n $sb_file ]] && sb=$(od -An -t u1 -j4 -N1 "$sb_file" 2>/dev/null); then
        [[ ${sb// /} == 1 ]] && printf 'secure boot:  ON\n' || printf 'secure boot:  off\n'
    elif have mokutil; then
        printf 'secure boot:  %s\n' "$(mokutil --sb-state 2>&1)"
    else
        printf 'secure boot:  unknown\n'
    fi
else
    printf 'boot mode:    legacy BIOS (secure boot n/a)\n'
fi
printf 'kernel args:  %s\n' "$(cat /proc/cmdline)"

# ---------------------------------------------------------------- board
section "board"
# /sys/class/dmi/id is world-readable for these fields; serial numbers are left out on purpose.
d=/sys/class/dmi/id
printf 'system:       %s %s\n' "$(rd $d/sys_vendor)" "$(rd $d/product_name)"
printf 'board:        %s %s\n' "$(rd $d/board_vendor)" "$(rd $d/board_name)"
printf 'bios:         %s (%s)\n' "$(rd $d/bios_version)" "$(rd $d/bios_date)"
# A BMC/IPMI controller usually shows up as this device node or an ASPEED/Matrox video chip in the gpu section.
[[ -e /dev/ipmi0 ]] && printf 'ipmi/bmc:     /dev/ipmi0 present\n'

# ---------------------------------------------------------------- cpu
section "cpu"
if have lscpu; then
    lscpu | grep -E '^(Model name|Socket\(s\)|Core\(s\) per socket|Thread\(s\) per core|CPU\(s\)|Virtualization|NUMA node\(s\)):' |
        sed 's/^/  /'
else
    grep -m1 'model name' /proc/cpuinfo
fi
# Absent flags usually mean virtualization is disabled in the firmware setup.
if grep -qE '\b(vmx|svm)\b' /proc/cpuinfo; then
    printf '  hw virt flag: %s\n' "$(grep -oE '\b(vmx|svm)\b' /proc/cpuinfo | head -n1)"
else
    printf '  hw virt flag: none (VT-x/AMD-V off in firmware?)\n'
fi
groups=$(find /sys/kernel/iommu_groups -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)
printf '  iommu groups: %s %s\n' "$groups" "$([[ $groups -gt 0 ]] && echo '(IOMMU active)' || echo '(IOMMU off: needed only for GPU passthrough to VMs)')"

# ---------------------------------------------------------------- memory
section "memory"
free -h | sed 's/^/  /'
# Kernel EDAC entries exist only when an ECC memory controller driver is loaded.
if compgen -G '/sys/devices/system/edac/mc/mc*' >/dev/null; then
    printf '  edac:         memory controller(s) registered (ECC likely active)\n'
fi
if is_root && have dmidecode; then
    printf '  dimm summary (count, field):\n'
    dmidecode -t memory 2>/dev/null |
        grep -E '^\s+(Error Correction Type|Maximum Capacity|Number Of Devices|Size|Type|Speed|Configured Memory Speed):' |
        sed 's/^\s*//' | sort | uniq -c | sed 's/^/   /'
elif is_root; then
    missing dmidecode dmidecode
else
    note "DIMM and ECC details skipped: needs root"
fi

# ---------------------------------------------------------------- storage
section "storage"
if have lsblk; then
    # -e 7,11 hides loop and optical devices, which are noise for disk planning.
    lsblk -d -e 7,11 -o NAME,SIZE,ROTA,TRAN,MODEL | sed 's/^/  /'
    printf '  (ROTA 1 = spinning disk, 0 = SSD/NVMe)\n\n'
    lsblk -e 7,11 -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT | sed 's/^/  /'
else
    missing lsblk util-linux
fi

# ---------------------------------------------------------------- gpu
section "gpu"
if have lspci; then
    # Match PCI class 03xx (display) instead of the word "VGA", which also hits "Non-VGA" devices.
    lspci -nn | grep -E '\[03[0-9a-f]{2}\]:' | sed 's/^/  /'
else
    missing lspci pciutils
fi

gpu_count=0
for dev in /sys/bus/pci/devices/*; do
    case $(rd "$dev/vendor") in
        0x10de) vendor=nvidia ;;
        # AMD (ex-ATI) vendor id; an AMD CPU's integrated graphics shows up here too.
        0x1002) vendor=amd ;;
        *) continue ;;
    esac
    # Class 0x03xxxx = display; skips the HDMI audio function on the same card.
    [[ $(rd "$dev/class") == 0x03* ]] || continue
    gpu_count=$((gpu_count + 1))
    addr=${dev##*/}
    driver=$(basename "$(readlink "$dev/driver" 2>/dev/null)" 2>/dev/null)
    printf '\n  %s #%s at %s\n' "$vendor" "$gpu_count" "$addr"
    have lspci && printf '    name:       %s\n' "$(lspci -s "$addr" | cut -d' ' -f2-)"
    printf '    pci id:     %s:%s\n' "$(rd "$dev/vendor")" "$(rd "$dev/device")"
    printf '    driver:     %s\n' "${driver:-none bound}"
    # Lane width/speed shows whether a slot throttles the card (e.g. x4 slot for a second GPU).
    printf '    pcie link:  %s x%s (max %s x%s)\n' \
        "$(rd "$dev/current_link_speed")" "$(rd "$dev/current_link_width")" \
        "$(rd "$dev/max_link_speed")" "$(rd "$dev/max_link_width")"
    # amdgpu reports VRAM in sysfs; NVIDIA's comes from nvidia-smi below.
    if [[ -r $dev/mem_info_vram_total ]]; then
        printf '    vram:       %s MiB\n' "$(($(rd "$dev/mem_info_vram_total") / 1048576))"
    fi
    if [[ -e $dev/iommu_group ]]; then
        grp=$(readlink "$dev/iommu_group")
        grp=${grp##*/}
        # Passthrough needs the whole group handed over, so list everything that shares it.
        members=$(ls "/sys/kernel/iommu_groups/$grp/devices" 2>/dev/null | tr '\n' ' ')
        printf '    iommu grp:  %s (members: %s)\n' "$grp" "$members"
    fi
done
[[ $gpu_count -eq 0 ]] && note "no NVIDIA or AMD display device found"

if have lsmod; then
    mods=$(lsmod | awk 'NR>1 && /^(nvidia|nouveau|amdgpu|radeon)/ {print $1}' | tr '\n' ' ')
    printf '\n  loaded gpu modules: %s\n' "${mods:-none}"
fi
if have nvidia-smi; then
    printf '\n'
    nvidia-smi --query-gpu=index,name,driver_version,memory.total,power.limit,pcie.link.gen.max \
        --format=csv 2>&1 | sed 's/^/  /'
fi

# ---------------------------------------------------------------- network
section "network"
if have lspci; then
    lspci | grep -Ei 'ethernet|network controller' | sed 's/^/  /'
    printf '\n'
fi
# Only physical NICs have a "device" link; this skips lo, bridges and container veths.
for nic in /sys/class/net/*; do
    [[ -e $nic/device ]] || continue
    speed=$(rd "$nic/speed")
    [[ $speed == -1 || $speed == - ]] && speed="unknown/down" || speed="${speed} Mb/s"
    printf '  %-14s state %-6s speed %s\n' "${nic##*/}" "$(rd "$nic/operstate")" "$speed"
done
if have ip; then
    printf '\n'
    # -br addr instead of link: shows addresses but not MAC addresses, which aren't needed.
    ip -br addr | sed 's/^/  /'
    printf '  default route: %s\n' "$(ip route show default 2>/dev/null | head -n1)"
fi

# ---------------------------------------------------------------- debian
section "debian"
if [[ -r /etc/debian_version ]]; then
    printf '  debian_version: %s\n' "$(cat /etc/debian_version)"
    # NVIDIA drivers and most GPU firmware (incl. firmware-amd-graphics) live in contrib / non-free / non-free-firmware.
    printf '  apt sources:\n'
    grep -hE '^\s*(deb |deb-src |URIs:|Suites:|Components:)' \
        /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources 2>/dev/null |
        sed 's/^\s*/    /'
    if have dpkg-query; then
        printf '  relevant installed packages:\n'
        dpkg-query -W -f='${db:Status-Abbrev} ${Package} ${Version}\n' \
            'nvidia*' 'libnvidia*' 'cuda*' 'rocm*' 'firmware-*' "linux-image-$(uname -r)" "linux-headers-$(uname -r)" \
            'dkms' 'docker*' 'containerd*' 'podman' 'nftables' 'ufw' 'firewalld' 'pciutils' 'dmidecode' 2>/dev/null |
            awk '$1 == "ii" {printf "    %s %s\n", $2, $3}'
        dpkg-query -W -f='${db:Status-Abbrev}\n' "linux-headers-$(uname -r)" 2>/dev/null | grep -q '^ii' ||
            note "linux-headers for the running kernel not installed (needed to build the NVIDIA module)"
    fi
else
    note "not a Debian system; section skipped"
fi

printf '\n== not detectable by software: please add by hand ==\n'
printf '  power supply wattage, and whether you plan GPU passthrough to VMs\n'
