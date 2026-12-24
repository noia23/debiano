    log "Instalando labwc, Wayland, terminal, menu e utilitarios..."
    sudo apt-get install -y --no-install-recommends \
        labwc waybar swaybg foot wofi mako-notifier wlr-randr xwayland \
        xdg-desktop-portal xdg-desktop-portal-wlr \
        dbus-user-session \
        greetd tuigreet \
        pipewire wireplumber pipewire-pulse pipewire-alsa \
        network-manager network-manager-gnome \
        firefox-esr thunar gvfs gvfs-backends tumbler \
        adwaita-icon-theme papirus-icon-theme fonts-noto-color-emoji

    log "Instalando servico de autenticacao (polkit)..."
    if apt-cache show polkitd >/dev/null 2>&1; then
        install_optional_pkgs polkitd pkexec
    else
        install_optional_pkgs policykit-1
    fi
