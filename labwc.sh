#!/bin/sh
set -eu

log() { printf '\n[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
warn() { printf 'Aviso: %s\n' "$*" >&2; }
die() { printf 'Erro: %s\n' "$*" >&2; exit 1; }

backup_if_exists() {
    target="$1"
    if [ -e "$target" ] && [ ! -L "$target" ]; then
        cp -a "$target" "${target}.bak.$(date +%Y%m%d%H%M%S)"
    fi
}

install_optional_pkgs() {
    for pkg in "$@"; do
        if apt-cache show "$pkg" >/dev/null 2>&1; then
            sudo apt-get install -y --no-install-recommends "$pkg" || warn "Falha ao instalar opcional: $pkg"
        fi
    done
}

remove_greetd_tuigreet() {
    log "Removendo greetd e tuigreet (se existirem)..."
    sudo systemctl disable --now greetd 2>/dev/null || true

    pkgs_to_remove=""
    for p in greetd tuigreet; do
        if dpkg -s "$p" >/dev/null 2>&1; then
            pkgs_to_remove="$pkgs_to_remove $p"
        fi
    done

    if [ -n "$pkgs_to_remove" ]; then
        # shellcheck disable=SC2086
        sudo apt-get purge -y $pkgs_to_remove || warn "Falha ao purgar alguns pacotes do greetd/tuigreet."
        sudo apt-get autoremove -y || true
    fi

    sudo rm -rf /etc/greetd /var/cache/tuigreet
}

main() {
    [ "$(id -u)" -ne 0 ] || die "Execute este script com seu usuario normal (ele usara sudo)."
    command -v sudo >/dev/null 2>&1 || die "O pacote 'sudo' nao esta instalado."

    log "Validando permissao sudo..."
    sudo -v

    ( while true; do sleep 50; sudo -n true 2>/dev/null || exit 0; done ) &
    SUDO_KEEPALIVE_PID=$!
    trap 'kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true' EXIT INT TERM

    export DEBIAN_FRONTEND=noninteractive

    log "Atualizando lista de pacotes..."
    sudo apt-get update

    remove_greetd_tuigreet

    log "Instalando labwc, Wayland, terminal, menu e utilitarios..."
    sudo apt-get install -y --no-install-recommends \
        labwc waybar swaybg foot wofi mako-notifier wlr-randr xwayland \
        xdg-desktop-portal xdg-desktop-portal-wlr \
        dbus-user-session \
        sddm \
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

    log "Instalando pacotes de compactacao e GUI (com fallback por repo)..."
    sudo apt-get install -y --no-install-recommends \
        tar gzip bzip2 xz-utils zstd unzip p7zip-full file-roller || true
    install_optional_pkgs 7zip unrar rar lzop lrzip xarchiver thunar-archive-plugin

    log "Instalando codecs essenciais..."
    sudo apt-get install -y --no-install-recommends \
        ffmpeg gstreamer1.0-libav \
        gstreamer1.0-plugins-base gstreamer1.0-plugins-good \
        gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly \
        gstreamer1.0-pipewire || warn "Alguns codecs opcionais nao puderam ser instalados."

    log "Habilitando NetworkManager e SDDM..."
    sudo systemctl enable --now NetworkManager 2>/dev/null || sudo systemctl enable NetworkManager
    sudo systemctl set-default graphical.target
    sudo systemctl enable sddm

    log "Garantindo entrada Wayland do labwc em /usr/share/wayland-sessions..."
    if [ ! -f /usr/share/wayland-sessions/labwc.desktop ]; then
        sudo mkdir -p /usr/share/wayland-sessions
        sudo tee /usr/share/wayland-sessions/labwc.desktop >/dev/null <<'EOF'
[Desktop Entry]
Name=labwc
Comment=A wlroots-based Wayland window switcher
Exec=labwc
Type=Application
EOF
    fi

    log "Criando script de ajuste de tela Wayland..."
    sudo tee /usr/local/bin/ajustar-tela-wayland >/dev/null <<'EOF'
#!/bin/sh
set -eu
TARGET_MODE="${WAYLAND_TARGET_MODE:-1280x720}"

command -v wlr-randr >/dev/null 2>&1 || exit 0

i=0
outputs=""
while [ "$i" -lt 25 ]; do
    outputs="$(wlr-randr 2>/dev/null | awk '/^[^[:space:]]/ {print $1}')"
    [ -n "$outputs" ] && break
    sleep 0.2
    i=$((i + 1))
done

for out in $outputs; do
    wlr-randr --output "$out" --mode "$TARGET_MODE" >/dev/null 2>&1 \
        || wlr-randr --output "$out" --preferred >/dev/null 2>&1 \
        || true
done
EOF
    sudo chmod 0755 /usr/local/bin/ajustar-tela-wayland

    log "Configurando GTK 3..."
    sudo mkdir -p /etc/gtk-3.0
    sudo tee /etc/gtk-3.0/settings.ini >/dev/null <<'EOF'
[Settings]
gtk-icon-theme-name=Papirus-Dark
gtk-application-prefer-dark-theme=1
EOF

    log "Criando configuracoes do usuario em $HOME..."
    mkdir -p "$HOME/.config/labwc" "$HOME/.config/gtk-3.0" "$HOME/.config/waybar" "$HOME/.config/wofi"

    backup_if_exists "$HOME/.config/gtk-3.0/settings.ini"
    cp /etc/gtk-3.0/settings.ini "$HOME/.config/gtk-3.0/settings.ini"

    backup_if_exists "$HOME/.config/labwc/environment"
    cat <<'EOF' > "$HOME/.config/labwc/environment"
XDG_CURRENT_DESKTOP=wlroots
XDG_SESSION_TYPE=wayland
XKB_DEFAULT_LAYOUT=br
XKB_DEFAULT_MODEL=abnt2
MOZ_ENABLE_WAYLAND=1
ELECTRON_OZONE_PLATFORM_HINT=auto
EOF

    backup_if_exists "$HOME/.config/labwc/autostart"
    cat <<'EOF' > "$HOME/.config/labwc/autostart"
/usr/local/bin/ajustar-tela-wayland >/dev/null 2>&1 &
swaybg -c '#1e1e2e' >/dev/null 2>&1 &
waybar >/dev/null 2>&1 &
mako >/dev/null 2>&1 &
nm-applet --indicator >/dev/null 2>&1 &
EOF
    chmod 0755 "$HOME/.config/labwc/autostart"

    backup_if_exists "$HOME/.config/wofi/config"
    cat <<'EOF' > "$HOME/.config/wofi/config"
show=drun
prompt=Menu
width=420
height=320
insensitive=true
EOF

    backup_if_exists "$HOME/.config/waybar/config.jsonc"
    cat <<'EOF' > "$HOME/.config/waybar/config.jsonc"
{
    "layer": "top",
    "position": "bottom",
    "height": 30,
    "modules-left": ["custom/menu", "wlr/taskbar"],
    "modules-right": ["pulseaudio", "tray", "clock"],
    "custom/menu": {
        "format": "Menu",
        "on-click": "wofi --show drun"
    },
    "wlr/taskbar": {
        "format": "{icon} {title:.20}",
        "icon-size": 18,
        "on-click": "activate",
        "on-click-middle": "close"
    },
    "pulseaudio": {
        "format": "{volume}%",
        "format-muted": "mute",
        "on-click": "foot -e wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"
    },
    "tray": {
        "icon-size": 16,
        "spacing": 8
    },
    "clock": {
        "format": "{:%H:%M  %d/%m/%Y}"
    }
}
EOF

    backup_if_exists "$HOME/.config/waybar/style.css"
    cat <<'EOF' > "$HOME/.config/waybar/style.css"
* {
    font-family: sans-serif;
    font-size: 13px;
    border: none;
    border-radius: 0;
}
window#waybar {
    background-color: #181825;
    color: #cdd6f4;
}
#custom-menu {
    background-color: #313244;
    color: #89b4fa;
    padding: 0 12px;
    font-weight: bold;
}
#taskbar button {
    padding: 0 8px;
    color: #cdd6f4;
}
#taskbar button.active {
    background-color: #313244;
    border-bottom: 2px solid #89b4fa;
}
#pulseaudio, #tray, #clock {
    padding: 0 10px;
}
EOF

    backup_if_exists "$HOME/.config/labwc/menu.xml"
    cat <<'EOF' > "$HOME/.config/labwc/menu.xml"
<?xml version="1.0" ?>
<openbox_menu>
  <menu id="root-menu" label="">
    <item label="Menu de Apps">
      <action name="Execute" command="wofi --show drun" />
    </item>
    <item label="Terminal">
      <action name="Execute" command="foot" />
    </item>
    <item label="Arquivos">
      <action name="Execute" command="thunar" />
    </item>
    <item label="Compactador">
      <action name="Execute" command="file-roller" />
    </item>
    <item label="Navegador">
      <action name="Execute" command="firefox-esr" />
    </item>
    <separator />
    <item label="Recarregar Config">
      <action name="Reconfigure" />
    </item>
    <item label="Sair">
      <action name="Exit" />
    </item>
  </menu>
</openbox_menu>
EOF

    log "Concluido! Reinicie com: sudo reboot"
}

main "$@"
