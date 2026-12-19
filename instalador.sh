#!/bin/sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
    echo "Execute com sudo ou como root (ex.: wget -qO- \"URL\" | sudo sh)." >&2
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive

# Descobre o usuario real (evita jogar configs em /root quando usado com sudo)
TARGET_USER="${SUDO_USER:-}"
if [ -z "$TARGET_USER" ] || [ "$TARGET_USER" = "root" ]; then
    TARGET_USER="$(awk -F: '$3 >= 1000 && $1 != "nobody" {print $1; exit}' /etc/passwd || true)"
fi

if [ -n "$TARGET_USER" ]; then
    TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
else
    TARGET_HOME="/root"
fi

echo "==> Atualizando indices do APT..."
apt-get update

# Pacotes base da sua lista (corrigido jbmenu -> jgmenu)
BASE_PKGS="
    xorg
    lightdm
    lightdm-gtk-greeter
    plymouth
    plymouth-themes
    openbox
    tint2
    obconf
    jgmenu
    gsimplecal
    sakura
    pcmanfm
    gvfs
    gvfs-backends
    numix-gtk-theme
    papirus-icon-theme
    lxappearance
    firefox-esr
    network-manager
    network-manager-gnome
    pipewire
    pipewire-pulse
    wireplumber
    pavucontrol
    volumeicon-alsa
    light-locker
    galculator
    feh
    scrot
    mousepad
    lxpolkit
    ffmpeg
    libavcodec-extra
    gstreamer1.0-plugins-base
    gstreamer1.0-plugins-good
    gstreamer1.0-plugins-bad
    gstreamer1.0-plugins-ugly
    gstreamer1.0-libav
    mesa-va-drivers
    fonts-noto-core
    fonts-noto-color-emoji
    fonts-liberation
    fonts-dejavu-core
    fonts-roboto
    fonts-font-awesome
    xarchiver
    zip
    unzip
    7zip
    bzip2
    xz-utils
    zstd
    unar
    udisks2
    ntfs-3g
    exfatprogs
    dosfstools
    e2fsprogs
    btrfs-progs
    xfs-progs
    gparted
    cups
    cups-client
    cups-bsd
    cups-filters
    system-config-printer
    printer-driver-all
    avahi-daemon
    ipp-usb
    hplip
"

# Deteccao de componentes opcionais de hardware
EXTRA_PKGS=""

# Bateria / ACPI / Backlight / TLP (notebooks)
if [ -d /sys/class/power_supply ] && ls /sys/class/power_supply/BAT* >/dev/null 2>&1; then
    EXTRA_PKGS="$EXTRA_PKGS upower acpi tlp"
elif [ -d /sys/class/power_supply ]; then
    EXTRA_PKGS="$EXTRA_PKGS upower"
fi

if [ -d /sys/class/backlight ] && [ -n "$(ls -A /sys/class/backlight 2>/dev/null || true)" ]; then
    EXTRA_PKGS="$EXTRA_PKGS brightnessctl"
fi

# Bluetooth
if [ -d /sys/class/bluetooth ] && [ -n "$(ls -A /sys/class/bluetooth 2>/dev/null || true)" ]; then
    EXTRA_PKGS="$EXTRA_PKGS blueman"
elif command -v lspci >/dev/null 2>&1 && lspci | grep -qi bluetooth; then
    EXTRA_PKGS="$EXTRA_PKGS blueman"
elif command -v lsusb >/dev/null 2>&1 && lsusb | grep -qi bluetooth; then
    EXTRA_PKGS="$EXTRA_PKGS blueman"
fi

echo "==> Instalando pacotes principais..."
# shellcheck disable=SC2086
apt-get install -y --no-install-recommends $BASE_PKGS

if [ -n "$EXTRA_PKGS" ]; then
    echo "==> Instalando pacotes detectados para o hardware:$EXTRA_PKGS"
    # shellcheck disable=SC2086
    apt-get install -y --no-install-recommends $EXTRA_PKGS || true
fi

echo "==> Baixando configuracoes do tint2 e jgmenu..."
TINT2_DIR="$TARGET_HOME/.config/tint2"
JGMENU_DIR="$TARGET_HOME/.config/jgmenu"
OPENBOX_DIR="$TARGET_HOME/.config/openbox"
mkdir -p "$TINT2_DIR" "$JGMENU_DIR" "$OPENBOX_DIR"

wget -qO "$TINT2_DIR/tint2rc" \
    "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/tint2/tint2rc"

wget -qO "$JGMENU_DIR/append.csv" \
    "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/jgmenu/append.csv"
wget -qO "$JGMENU_DIR/jgmenurc" \
    "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/jgmenu/jgmenurc"
wget -qO "$JGMENU_DIR/menu.sh" \
    "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/jgmenu/menu.sh"
chmod +x "$JGMENU_DIR/menu.sh"

echo "==> Criando autostart do Openbox..."
cat >"$OPENBOX_DIR/autostart" <<'EOF'
lxpolkit &
tint2 &
pcmanfm --desktop &
nm-applet &
volumeicon &
EOF

if [ -n "$TARGET_USER" ] && [ "$TARGET_USER" != "root" ]; then
    chown -R "$TARGET_USER:$TARGET_USER" "$TINT2_DIR" "$JGMENU_DIR" "$OPENBOX_DIR"
fi

echo "==> Configurando LightDM (tema Numix e lista de usuarios)..."
mkdir -p /etc/lightdm/lightdm-gtk-greeter.conf.d
cat >/etc/lightdm/lightdm-gtk-greeter.conf.d/99-numix.conf <<'EOF'
[greeter]
theme-name = Numix
icon-theme-name = Papirus-Dark
EOF

if [ -f /etc/lightdm/lightdm-gtk-greeter.conf ]; then
    sed -i 's/^#\?theme-name=.*/theme-name = Numix/' /etc/lightdm/lightdm-gtk-greeter.conf || true
    sed -i 's/^#\?icon-theme-name=.*/icon-theme-name = Papirus-Dark/' /etc/lightdm/lightdm-gtk-greeter.conf || true
fi

if [ -d /etc/lightdm/lightdm.conf.d ]; then
    cat >/etc/lightdm/lightdm.conf.d/50-greeter-users.conf <<'EOF'
[Seat:*]
greeter-session=lightdm-gtk-greeter
greeter-hide-users=false
EOF
fi

echo "==> Configurando Plymouth (tema spinfinity)..."
if command -v plymouth-set-default-theme >/dev/null 2>&1; then
    plymouth-set-default-theme -R spinfinity || plymouth-set-default-theme spinfinity
fi

echo "==> Instalando papirus-folders e aplicando cor vermelha no Papirus-Dark..."
wget -qO- "https://raw.githubusercontent.com/PapirusDevelopmentTeam/papirus-folders/master/install.sh" | sh
if command -v papirus-folders >/dev/null 2>&1; then
    papirus-folders -C red --theme Papirus-Dark
fi

echo "==> Habilitando servicos..."
systemctl enable --now cups avahi-daemon
systemctl enable NetworkManager || true

echo "==> Concluido! Reinicie o sistema para aplicar LightDM e Plymouth."
