#!/bin/sh
set -eu

export PATH="/usr/sbin:/sbin:/usr/bin:/bin:${PATH:-}"

BACKUP_DIR="/tmp/debaino-gpu-revert-$(date +%Y%m%d-%H%M%S)"
PURGE_PKGS=0

for arg in "$@"; do
    case "$arg" in
        --purge)
            PURGE_PKGS=1
            ;;
        --help|-h)
            cat >&2 <<'EOF'
Uso: revert-gpu-debaino.sh [--purge]
  --purge   Usa 'apt purge' em vez de 'apt remove' nos pacotes de GPU
EOF
            exit 0
            ;;
    esac
done

if [ "$(id -u)" -ne 0 ]; then
    echo "Execute com sudo ou como root (ex.: sudo sh revert-gpu-debaino.sh)." >&2
    exit 1
fi

backup_file() {
    f="$1"
    if [ -e "$f" ]; then
        rel="${f#/}"
        mkdir -p "$BACKUP_DIR/$(dirname "$rel")"
        cp -a "$f" "$BACKUP_DIR/$rel"
    fi
}

echo "==> Fazendo backup em $BACKUP_DIR..." >&2
backup_file /etc/modprobe.d/nvidia-debaino.conf
backup_file /etc/X11/xorg.conf.d/20-amdgpu.conf
backup_file /etc/default/grub

echo "==> Removendo arquivos de configuracao de GPU criados pelo script..." >&2
rm -f /etc/modprobe.d/nvidia-debaino.conf
rm -f /etc/X11/xorg.conf.d/20-amdgpu.conf

if [ -f /etc/default/grub ] && grep -q 'nvidia-drm\.modeset=1' /etc/default/grub; then
    echo "==> Removendo nvidia-drm.modeset=1 de /etc/default/grub..." >&2
    sed -i 's/[[:space:]]*nvidia-drm\.modeset=1//g' /etc/default/grub
fi

GPU_REMOVE_PKGS="nvidia-driver nvidia-vaapi-driver firmware-misc-nonfree firmware-amd-graphics mesa-vulkan-drivers libvulkan1 intel-media-va-driver i965-va-driver mesa-vdpau-drivers vainfo"
INSTALLED_REMOVE=""

for pkg in $GPU_REMOVE_PKGS; do
    if dpkg -s "$pkg" >/dev/null 2>&1; then
        INSTALLED_REMOVE="$INSTALLED_REMOVE $pkg"
    fi
done

export DEBIAN_FRONTEND=noninteractive
if [ -n "$INSTALLED_REMOVE" ]; then
    echo "==> Removendo pacotes de GPU instalados:$INSTALLED_REMOVE" >&2
    if [ "$PURGE_PKGS" -eq 1 ]; then
        # shellcheck disable=SC2086
        apt purge -y $INSTALLED_REMOVE || true
    else
        # shellcheck disable=SC2086
        apt remove -y $INSTALLED_REMOVE || true
    fi
    apt autoremove -y || true
else
    echo "==> Nenhum dos pacotes extras de GPU estava instalado." >&2
fi

echo "==> Reconstruindo initramfs e atualizando GRUB..." >&2
if command -v update-initramfs >/dev/null 2>&1; then
    update-initramfs -u -k all || true
fi

if command -v update-grub >/dev/null 2>&1; then
    update-grub || true
elif command -v grub-mkconfig >/dev/null 2>&1; then
    grub-mkconfig -o /boot/grub/grub.cfg || true
fi

echo "==> Reversao concluida. Backup salvo em: $BACKUP_DIR" >&2
echo "==> Reinicie o sistema e teste o LightDM." >&2
