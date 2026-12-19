#!/bin/sh
set -eu

install_if_available() {
    avail_pkgs=""
    missing_pkgs=""

    for pkg in "$@"; do
        if apt-cache show "$pkg" >/dev/null 2>&1; then
            avail_pkgs="$avail_pkgs $pkg"
        else
            missing_pkgs="$missing_pkgs $pkg"
        fi
    done

    if [ -n "$missing_pkgs" ]; then
        echo "==> Aviso: pacotes nao encontrados no APT (pulando):$missing_pkgs" >&2
    fi

    if [ -n "$avail_pkgs" ]; then
        # shellcheck disable=SC2086
        apt-get install -y --no-install-recommends $avail_pkgs
    fi
}

detect_extra_pkgs() {
    extra_pkgs=""

    # Bateria / ACPI / TLP (notebooks)
    if [ -d /sys/class/power_supply ] && ls /sys/class/power_supply/BAT* >/dev/null 2>&1; then
        extra_pkgs="$extra_pkgs upower acpi tlp"
    elif [ -d /sys/class/power_supply ]; then
        extra_pkgs="$extra_pkgs upower"
    fi

    # Brilho de tela
    if [ -d /sys/class/backlight ] && [ -n "$(ls -A /sys/class/backlight 2>/dev/null || true)" ]; then
        extra_pkgs="$extra_pkgs brightnessctl"
    fi

    # Bluetooth
    if [ -d /sys/class/bluetooth ] && [ -n "$(ls -A /sys/class/bluetooth 2>/dev/null || true)" ]; then
        extra_pkgs="$extra_pkgs blueman"
    elif command -v lspci >/dev/null 2>&1 && lspci | grep -qi bluetooth; then
        extra_pkgs="$extra_pkgs blueman"
    elif command -v lsusb >/dev/null 2>&1 && lsusb | grep -qi bluetooth; then
        extra_pkgs="$extra_pkgs blueman"
    fi

    printf '%s\n' "$extra_pkgs"
}

setup_user_configs() {
    target_user="${SUDO_USER:-}"
    if [ -z "$target_user" ] || [ "$target_user" = "root" ]; then
        target_user="$(awk -F: '$3 >= 1000 && $1 != "nobody" {print $1; exit}' /etc/passwd || true)"
    fi

    if [ -n "$target_user" ]; then
        target_home="$(getent passwd "$target_user" | cut -d: -f6)"
    else
        target_home="/root"
    fi

    tint2_dir="$target_home/.config/tint2"
    jgmenu_dir="$target_home/.config/jgmenu"
    openbox_dir="$target_home/.config/openbox"
    mkdir -p "$tint2_dir" "$jgmenu_dir" "$openbox_dir"

    echo "==> Baixando configuracoes do tint2 e jgmenu..."
    wget -qO "$tint2_dir/tint2rc" \
        "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/tint2/tint2rc"

    wget -qO "$jgmenu_dir/append.csv" \
        "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/jgmenu/append.csv"
    wget -qO "$jgmenu_dir/jgmenurc" \
        "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/jgmenu/jgmenurc"
    wget -qO "$jgmenu_dir/menu.sh" \
        "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/jgmenu/menu.sh"
    chmod +x "$jgmenu_dir/menu.sh"

    echo "==> Criando autostart do Openbox..."
    cat >"$openbox_dir/autostart" <<'EOF'
lxpolkit &
tint2 &
pcmanfm --desktop &
nm-applet &
volumeicon &
EOF

    if [ -n "$target_user" ] && [ "$target_user" != "root" ]; then
        chown -R "$target_user:$target_user" "$tint2_dir" "$jgmenu_dir" "$openbox_dir"
    fi
}

setup_display_and_boot() {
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
}

setup_papirus_folders() {
    echo "==> Instalando papirus-folders e aplicando cor vermelha no Papirus-Dark..."
    wget -qO- "https://raw.githubusercontent.com/PapirusDevelopmentTeam/papirus-folders/master/install.sh" | sh
    if command -v papirus-folders >/dev/null 2>&1; then
        papirus-folders -C red --theme Papirus-Dark
    fi
}

setup_services() {
    echo "==> Habilitando servicos..."
    systemctl enable --now cups avahi-daemon
    systemctl enable NetworkManager || true
}

main() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "Execute com sudo ou como root (ex.: wget -qO- \"URL\" | sudo sh)." >&2
        exit 1
    fi

    export DEBIAN_FRONTEND=noninteractive

    echo "==> Atualizando indices do APT..."
    apt-get update

    install_if_available \
        xorg \
        lightdm \
        lightdm-gtk-greeter \
        plymouth \
        plymouth-themes \
        openbox \
        tint2 \
        obconf \
        jgmenu \
        gsimplecal \
        sakura \
        pcmanfm \
        gvfs \
        gvfs-backends \
        numix-gtk-theme \
        papirus-icon-theme \
        lxappearance \
        firefox-esr \
        network-manager \
        network-manager-gnome \
        pipewire \
        pipewire-pulse \
        wireplumber \
        pavucontrol \
        volumeicon-alsa \
        light-locker \
        galculator \
        feh \
        scrot \
        mousepad \
        lxpolkit \
        ffmpeg \
        libavcodec-extra \
        gstreamer1.0-plugins-base \
        gstreamer1.0-plugins-good \
        gstreamer1.0-plugins-bad \
        gstreamer1.0-plugins-ugly \
        gstreamer1.0-libav \
        mesa-va-drivers \
        fonts-noto-core \
        fonts-noto-color-emoji \
        fonts-liberation \
        fonts-dejavu-core \
        fonts-roboto \
        fonts-font-awesome \
        xarchiver \
        zip \
        unzip \
        7zip \
        bzip2 \
        xz-utils \
        zstd \
        unar \
        udisks2 \
        ntfs-3g \
        exfatprogs \
        dosfstools \
        e2fsprogs \
        btrfs-progs \
        xfsprogs \
        gparted \
        cups \
        cups-client \
        cups-bsd \
        cups-filters \
        system-config-printer \
        printer-driver-all \
        avahi-daemon \
        ipp-usb \
        hplip

    extra_pkgs="$(detect_extra_pkgs)"
    if [ -n "$extra_pkgs" ]; then
        echo "==> Instalando pacotes detectados para o hardware:$extra_pkgs"
        # shellcheck disable=SC2086
        install_if_available $extra_pkgs
    fi

    setup_user_configs
    setup_display_and_boot
    setup_papirus_folders
    setup_services

    echo "==> Concluido! Reinicie o sistema para aplicar LightDM e Plymouth."
}

main "$@"
