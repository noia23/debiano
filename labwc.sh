#!/bin/sh
set -eu

main() {
    # Garante que nao seja executado diretamente como root sem sudo (para nao jogar configs em /root)
    if [ "$(id -u)" -eq 0 ]; then
        echo "Erro: Execute este script com seu usuario normal (ele pedira senha via sudo)." >&2
        exit 1
    fi

    if ! command -v sudo >/dev/null 2>&1; then
        echo "Erro: O pacote 'sudo' nao esta instalado." >&2
        exit 1
    fi

    echo "Atualizando lista de pacotes..."
    sudo apt-get update

    echo "Instalando labwc e utilitarios Wayland..."
    sudo apt-get install -y --no-install-recommends \
        labwc waybar swaybg foot mako-notifier wlr-randr xwayland \
        xdg-desktop-portal xdg-desktop-portal-wlr

    echo "Instalando gerenciador de login leve (greetd + tuigreet)..."
    sudo apt-get install -y --no-install-recommends greetd tuigreet

    echo "Instalando servidor de audio PipeWire..."
    sudo apt-get install -y pipewire-audio

    echo "Instalando codecs de audio e video..."
    sudo apt-get install -y \
        ffmpeg gstreamer1.0-libav \
        gstreamer1.0-plugins-base gstreamer1.0-plugins-good \
        gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly \
        gstreamer1.0-vaapi gstreamer1.0-pipewire

    echo "Instalando rede, navegador, gerenciador de arquivos e temas..."
    sudo apt-get install -y --no-install-recommends \
        network-manager network-manager-gnome \
        firefox-esr thunar gvfs gvfs-backends \
        gnome-themes-extra papirus-icon-theme

    sudo systemctl enable NetworkManager

    echo "Criando script inteligente de resolucao de tela..."
    sudo tee /usr/local/bin/ajustar-tela-wayland >/dev/null << 'EOF'
#!/bin/sh
sleep 0.5
for out in $(wlr-randr | grep -E '^[^ ]' | awk '{print $1}'); do
    wlr-randr --output "$out" --mode 1280x720 2>/dev/null || wlr-randr --output "$out" --preferred
done
EOF
    sudo chmod 0755 /usr/local/bin/ajustar-tela-wayland

    echo "Configurando tema GTK global (modo escuro e icones)..."
    sudo mkdir -p /etc/gtk-3.0
    sudo tee /etc/gtk-3.0/settings.ini >/dev/null << 'EOF'
[Settings]
gtk-theme-name=Adwaita-dark
gtk-icon-theme-name=Papirus-Dark
gtk-application-prefer-dark-theme=1
EOF

    echo "Configurando o gerenciador de login greetd com tuigreet..."
    sudo mkdir -p /etc/greetd /var/cache/tuigreet
    sudo chown _greetd:_greetd /var/cache/tuigreet
    sudo chmod 0750 /var/cache/tuigreet

    sudo tee /etc/greetd/config.toml >/dev/null << 'EOF'
[terminal]
vt = 1

[default_session]
command = "tuigreet --time --asterisks --remember --remember-session --cmd labwc"
user = "_greetd"
EOF

    sudo systemctl enable greetd

    echo "Criando configuracoes da sessao do usuario em $HOME..."
    mkdir -p "$HOME/.config/labwc" "$HOME/.config/gtk-3.0" "$HOME/.config/waybar"

    cp /etc/gtk-3.0/settings.ini "$HOME/.config/gtk-3.0/settings.ini"

    cat << 'EOF' > "$HOME/.config/labwc/environment"
XKB_DEFAULT_LAYOUT=br
XKB_DEFAULT_MODEL=abnt2
MOZ_ENABLE_WAYLAND=1
GTK_THEME=Adwaita:dark
EOF

    cat << 'EOF' > "$HOME/.config/labwc/autostart"
/usr/local/bin/ajustar-tela-wayland &
swaybg -c '#1e1e2e' &
waybar &
mako &
nm-applet --indicator &
EOF

    cat << 'EOF' > "$HOME/.config/waybar/config.jsonc"
{
    "layer": "top",
    "position": "bottom",
    "height": 30,
    "modules-left": ["wlr/taskbar"],
    "modules-right": ["tray", "clock"],
    "wlr/taskbar": {
        "format": "{icon} {title:.20}",
        "icon-size": 18,
        "on-click": "activate",
        "on-click-middle": "close"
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

    cat << 'EOF' > "$HOME/.config/waybar/style.css"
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
#taskbar button {
    padding: 0 8px;
    color: #cdd6f4;
}
#taskbar button.active {
    background-color: #313244;
    border-bottom: 2px solid #89b4fa;
}
#tray, #clock {
    padding: 0 10px;
}
EOF

    cat << 'EOF' > "$HOME/.config/labwc/menu.xml"
<?xml version="1.0" ?>
<openbox_menu>
  <menu id="root-menu" label="">
    <item label="Terminal">
      <action name="Execute" command="foot" />
    </item>
    <item label="Arquivos">
      <action name="Execute" command="thunar" />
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

    echo "Tudo pronto! Reinicie o sistema (sudo reboot) para entrar pelo tuigreet."
}

main "$@"
