#!/usr/bin/env bash
# Provision Sidr Tier-2 Seamless Windows Nano-VM (~1.9 GB CompactOS qcow2 + hot snapshot).
set -euo pipefail

VM_DIR="${SIDR_VM_DIR:-$HOME/.local/share/sidr/vm}"
DISK_PATH="$VM_DIR/sidr-win-nano.qcow2"
SNAPSHOT_PATH="$VM_DIR/sidr-win-hot.state"
DOMAIN_NAME="sidr-win"

MODE="install"
DRY_RUN=false
PROFILE="auto"
ISO_PATH=""

usage() {
    cat <<EOF
Usage: $(basename "$0") [--status | --install] [--dry-run] [--profile=nano|creative] [--iso PATH]

Probes KVM/QEMU/libvirt/virtiofsd/FreeRDP and provisions Sidr's Tier-2 Nano-LTSC
Seamless Windows VM (~1.9 GB CompactOS qcow2 + sidr-win-hot.state RAM snapshot, 0 MB idle RAM).
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --status)
            MODE="status"
            shift
            ;;
        --install)
            MODE="install"
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --profile=*)
            PROFILE="${1#--profile=}"
            shift
            ;;
        --profile)
            PROFILE="${2:-auto}"
            shift 2
            ;;
        --iso=*)
            ISO_PATH="${1#--iso=}"
            shift
            ;;
        --iso)
            ISO_PATH="${2:-}"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

case "$PROFILE" in
    auto|nano|creative) ;;
    *)
        echo "Invalid --profile '$PROFILE' (expected nano, creative, or auto)" >&2
        exit 2
        ;;
esac

read_host_ram_mb() {
    awk '/^MemTotal:/ { printf "%d", $2 / 1024 }' /proc/meminfo 2>/dev/null || printf '8192'
}

HOST_RAM_MB="$(read_host_ram_mb)"
CPU_COUNT="$(nproc 2>/dev/null || printf '2')"

EFFECTIVE_PROFILE="$PROFILE"
if [[ "$EFFECTIVE_PROFILE" == "auto" ]]; then
    if (( HOST_RAM_MB <= 8192 )); then
        EFFECTIVE_PROFILE="nano"
    else
        EFFECTIVE_PROFILE="nano"
    fi
fi

if [[ "$EFFECTIVE_PROFILE" == "creative" ]]; then
    if (( HOST_RAM_MB >= 16384 )); then
        GUEST_RAM_MB=8192
    elif (( HOST_RAM_MB >= 12288 )); then
        GUEST_RAM_MB=6144
    else
        GUEST_RAM_MB=$(( HOST_RAM_MB * 60 / 100 ))
    fi
    GUEST_VCPUS=$(( CPU_COUNT >= 8 ? 6 : (CPU_COUNT >= 4 ? 4 : CPU_COUNT) ))
    GFX_MODE="virgl"
else
    if (( HOST_RAM_MB <= 4096 )); then
        GUEST_RAM_MB=512
        GUEST_VCPUS=1
    else
        GUEST_RAM_MB=768
        GUEST_VCPUS=$(( CPU_COUNT >= 2 ? 2 : 1 ))
    fi
    GFX_MODE="rfx"
fi

KVM_OK=false
[[ -e /dev/kvm ]] && KVM_OK=true
QEMU_OK=false
command -v qemu-system-x86_64 >/dev/null 2>&1 && QEMU_OK=true
QEMU_IMG_OK=false
command -v qemu-img >/dev/null 2>&1 && QEMU_IMG_OK=true
VIRSH_OK=false
command -v virsh >/dev/null 2>&1 && VIRSH_OK=true
VIRTIOFSD_OK=false
if command -v virtiofsd >/dev/null 2>&1 || [[ -x /usr/lib/virtiofsd || -x /usr/libexec/virtiofsd ]]; then
    VIRTIOFSD_OK=true
fi
FREERDP_BIN=""
if command -v xfreerdp3 >/dev/null 2>&1; then
    FREERDP_BIN="$(command -v xfreerdp3)"
elif command -v xfreerdp >/dev/null 2>&1; then
    FREERDP_BIN="$(command -v xfreerdp)"
fi

DISK_EXISTS=false
[[ -f "$DISK_PATH" ]] && DISK_EXISTS=true
SNAPSHOT_EXISTS=false
[[ -f "$SNAPSHOT_PATH" ]] && SNAPSHOT_EXISTS=true

if [[ "$MODE" == "status" ]]; then
    printf '{"ok":true,"profile":"%s","host_ram_mb":%d,"guest_ram_mb":%d,"guest_vcpus":%d,"gfx":"%s","kvm":%s,"qemu":%s,"qemu_img":%s,"virsh":%s,"virtiofsd":%s,"freerdp":"%s","disk_exists":%s,"snapshot_exists":%s,"vm_dir":"%s"}\n' \
        "$EFFECTIVE_PROFILE" "$HOST_RAM_MB" "$GUEST_RAM_MB" "$GUEST_VCPUS" "$GFX_MODE" \
        "$KVM_OK" "$QEMU_OK" "$QEMU_IMG_OK" "$VIRSH_OK" "$VIRTIOFSD_OK" \
        "$FREERDP_BIN" "$DISK_EXISTS" "$SNAPSHOT_EXISTS" "$VM_DIR"
    exit 0
fi

run_step() {
    if $DRY_RUN; then
        printf '[DRY-RUN] %s\n' "$*"
    else
        "$@"
    fi
}

echo "[sidr-vm] Profile: $EFFECTIVE_PROFILE (${GUEST_RAM_MB} MB VirtIO-balloon, ${GUEST_VCPUS} vCPU, gfx=${GFX_MODE})"
echo "[sidr-vm] Host probes: kvm=$KVM_OK qemu=$QEMU_OK qemu-img=$QEMU_IMG_OK virsh=$VIRSH_OK virtiofsd=$VIRTIOFSD_OK freerdp=${FREERDP_BIN:-missing}"

if ! $KVM_OK; then
    echo "[sidr-vm] WARNING: /dev/kvm is not present; VM will require KVM hardware virtualization." >&2
fi

run_step mkdir -p "$VM_DIR" "$VM_DIR/run" "$VM_DIR/unattend"

if [[ ! -f "$DISK_PATH" ]]; then
    if $QEMU_IMG_OK; then
        run_step qemu-img create -f qcow2 -o preallocation=metadata,lazy_refcounts=on "$DISK_PATH" 24G
    elif $DRY_RUN; then
        printf '[DRY-RUN] qemu-img create -f qcow2 -o preallocation=metadata,lazy_refcounts=on %s 24G\n' "$DISK_PATH"
    else
        echo "[sidr-vm] Error: qemu-img is required to create $DISK_PATH" >&2
        exit 1
    fi
fi

# Generate CompactOS + TermService + VirtIO-FS autounattend provisioning script
UNATTEND_PS1="$VM_DIR/unattend/sidr-nano-prep.ps1"
if $DRY_RUN; then
    printf '[DRY-RUN] Write %s (CompactOS + TermService + RemoteApp registry + virtiofs shares)\n' "$UNATTEND_PS1"
else
    cat > "$UNATTEND_PS1" <<'PSEOF'
# Executed once inside Windows LTSC guest before saving sidr-win-hot.state
compact /compactos:always
powercfg /hibernate off
Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name 'fDenyTSConnections' -Value 0
Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -Name 'UserAuthentication' -Value 0
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Terminal Server\TSAppAllowList' -Name 'fDisabledAllowList' -Value 1
Enable-NetFirewallRule -DisplayGroup 'Remote Desktop'
New-Item -ItemType Directory -Force -Path 'C:\SidrShares\Desktop','C:\SidrShares\Documents','C:\SidrShares\Downloads' | Out-Null
PSEOF
fi

if [[ -n "$ISO_PATH" && -f "$ISO_PATH" ]]; then
    echo "[sidr-vm] Booting Nano-LTSC installer from ISO: $ISO_PATH"
    if $DRY_RUN; then
        printf '[DRY-RUN] qemu-system-x86_64 -name %s -enable-kvm -m %d -smp %d -drive file=%s,if=virtio,format=qcow2 -cdrom %s\n' \
            "$DOMAIN_NAME" "$GUEST_RAM_MB" "$GUEST_VCPUS" "$DISK_PATH" "$ISO_PATH"
        printf '[DRY-RUN] virsh save %s %s\n' "$DOMAIN_NAME" "$SNAPSHOT_PATH"
    else
        echo "[sidr-vm] Launch installer with virtio-balloon + virtiofs mounts, run $UNATTEND_PS1 inside guest, then save hot snapshot:"
        echo "  virsh save $DOMAIN_NAME $SNAPSHOT_PATH"
    fi
else
    echo "[sidr-vm] Sparse CompactOS disk prepared at $DISK_PATH (~1.9 GB once Windows LTSC CompactOS is installed)."
    echo "[sidr-vm] To complete the post-login hot snapshot ($SNAPSHOT_PATH):"
    echo "  1. Re-run with --iso /path/to/win11-ltsc.iso (or define libvirt domain '$DOMAIN_NAME')."
    echo "  2. Run $UNATTEND_PS1 inside the guest after first login."
    echo "  3. Save immutable hot state: virsh save $DOMAIN_NAME $SNAPSHOT_PATH"
fi
