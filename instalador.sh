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

resolve_target_user() {
    target_user="${SUDO_USER:-}"
    if [ -z "$target_user" ] || [ "$target_user" = "root" ]; then
        target_user="$(awk -F: '$3 >= 1000 && $1 != "nobody" {print $1; exit}' /etc/passwd || true)"
    fi

    if [ -n "$target_user" ]; then
        target_home="$(getent passwd "$target_user" | cut -d: -f6)"
    else
        target_user="root"
        target_home="/root"
    fi

    printf '%s:%s\n' "$target_user" "$target_home"
}

find_debian_wallpaper() {
    for candidate in \
        /usr/share/desktop-base/active-wallpaper/wallpaper/contents/images/* \
        /usr/share/desktop-base/*/wallpaper/*.* \
        /usr/share/backgrounds/debian*/*.* \
        /usr/share/backgrounds/*.*
    do
        if [ -f "$candidate" ]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done

    if [ -d /usr/share/desktop-base ]; then
        find /usr/share/desktop-base -type f \( -iname "*.png" -o -iname "*.jpg" -o -iname "*.jpeg" -o -iname "*.svg" \) 2>/dev/null | head -n 1 || true
    fi
}

setup_xdg_user_dirs() {
    user_info="$(resolve_target_user)"
    target_user="${user_info%%:*}"
    target_home="${user_info##*:}"

    echo "==> Atualizando diretorios do usuario com xdg-user-dirs-update..." >&2
    if command -v xdg-user-dirs-update >/dev/null 2>&1; then
        if [ "$target_user" != "root" ]; then
            if command -v runuser >/dev/null 2>&1; then
                runuser -u "$target_user" -- env HOME="$target_home" xdg-user-dirs-update || true
            elif command -v su >/dev/null 2>&1; then
                su -s /bin/sh "$target_user" -c "HOME=\"$target_home\" xdg-user-dirs-update" || true
            fi
        else
            xdg-user-dirs-update || true
        fi
    fi
}

setup_user_configs() {
    user_info="$(resolve_target_user)"
    target_user="${user_info%%:*}"
    target_home="${user_info##*:}"

    tint2_dir="$target_home/.config/tint2"
    jgmenu_dir="$target_home/.config/jgmenu"
    openbox_dir="$target_home/.config/openbox"
    pcmanfm_dir="$target_home/.config/pcmanfm/default"
    mkdir -p "$tint2_dir" "$jgmenu_dir" "$openbox_dir" "$pcmanfm_dir"

    echo "==> Baixando configuracoes do tint2 e jgmenu..." >&2
    wget -qO "$tint2_dir/tint2rc" \
        "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/tint2/tint2rc"

    wget -qO "$jgmenu_dir/append.csv" \
        "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/jgmenu/append.csv"
    wget -qO "$jgmenu_dir/jgmenurc" \
        "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/jgmenu/jgmenurc"
    wget -qO "$jgmenu_dir/menu.sh" \
        "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/jgmenu/menu.sh"
    chmod +x "$jgmenu_dir/menu.sh"

    echo "==> Criando autostart do Openbox..." >&2
    cat >"$openbox_dir/autostart" <<'EOF'
lxpolkit &
tint2 &
pcmanfm --desktop &
nm-applet &
volumeicon &
EOF

    wallpaper="$(find_debian_wallpaper)"
    if [ -n "$wallpaper" ]; then
        echo "==> Aplicando papel de parede padrao do Debian: $wallpaper" >&2
        cat >"$pcmanfm_dir/desktop-items-0.conf" <<EOF
[*]
wallpaper_mode=stretch
wallpaper=$wallpaper
desktop_bg=#2e3436
desktop_fg=#ffffff
desktop_shadow=#000000
show_wm_menu=0
sort=mtime;ascending;
show_documents=0
show_trash=1
show_mounts=1
EOF
    else
        echo "==> Aviso: papel de parede padrao do Debian nao encontrado em /usr/share." >&2
    fi

    if [ "$target_user" != "root" ]; then
        chown -R "$target_user:$target_user" \
            "$tint2_dir" \
            "$jgmenu_dir" \
            "$openbox_dir" \
            "$target_home/.config/pcmanfm"
    fi

    printf '%s\n' "$wallpaper"
}

setup_display_and_boot() {
    wallpaper="${1:-}"

    echo "==> Configurando LightDM (tema Numix e lista de usuarios)..."
    mkdir -p /etc/lightdm/lightdm-gtk-greeter.conf.d
    if [ -n "$wallpaper" ]; then
        cat >/etc/lightdm/lightdm-gtk-greeter.conf.d/99-numix.conf <<EOF
[greeter]
theme-name = Numix
icon-theme-name = Papirus-Dark
background = $wallpaper
EOF
    else
        cat >/etc/lightdm/lightdm-gtk-greeter.conf.d/99-numix.conf <<'EOF'
[greeter]
theme-name = Numix
icon-theme-name = Papirus-Dark
EOF
    fi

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
    echo "==> Instalando papirus-folders e aplicando cor vermelha no Papirus-Dark (sem remover temas padrao)..."
    wget -qO- "https://raw.githubusercontent.com/PapirusDevelopmentTeam/papirus-folders/master/install.sh" | sh
    if command -v papirus-folders >/dev/null 2>&1; then
        papirus-folders -C red --theme Papirus-Dark
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        for d in /usr/share/icons/*; do
            if [ -f "$d/index.theme" ]; then
                gtk-update-icon-cache -q -t -f "$d" || true
            fi
        done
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
        desktop-base \
        xdg-user-dirs \
        numix-gtk-theme \
        gnome-themes-extra \
        gnome-themes-extra-data \
        gnome-accessibility-themes \
        papirus-icon-theme \
        hicolor-icon-theme \
        adwaita-icon-theme \
        gnome-icon-theme \
        gnome-icon-theme-symbolic \
        lxde-icon-theme \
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

    setup_xdg_user_dirs
    wallpaper="$(setup_user_configs)"
    setup_display_and_boot "$wallpaper"
    setup_papirus_folders
    setup_services

    echo "==> Concluido! Reinicie o sistema para aplicar LightDM e Plymouth."
}

main "$@"
