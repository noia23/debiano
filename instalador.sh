#!/bin/sh
set -eu

export PATH="/usr/sbin:/sbin:/usr/bin:/bin:${PATH:-}"

MODE="install"
DO_UPGRADE=0
DO_AUTOREMOVE=0
FORCE_CONFIGS=0

parse_args() {
    for arg in "$@"; do
        case "$arg" in
            --update|--sync)
                MODE="update"
                DO_UPGRADE=1
                ;;
            --install)
                MODE="install"
                ;;
            --upgrade)
                DO_UPGRADE=1
                ;;
            --autoremove)
                DO_AUTOREMOVE=1
                ;;
            --force-configs)
                FORCE_CONFIGS=1
                ;;
            --help|-h)
                cat >&2 <<'EOF'
Uso: install-debaino.sh [opcoes]
  --install          Forca modo instalacao limpa
  --update, --sync   Atualiza pacotes do sistema e reaplica configuracoes com backup
  --upgrade          Executa 'apt upgrade -y' antes de instalar extras
  --force-configs    Sobrescreve tint2rc, jgmenu e autostart (faz backup antes)
  --autoremove       Remove pacotes orfaos com 'apt autoremove -y'
EOF
                exit 0
                ;;
        esac
    done
}

backup_if_exists() {
    path="$1"
    backup_root="$2"
    if [ -e "$path" ]; then
        rel="${path#/}"
        mkdir -p "$backup_root/$(dirname "$rel")"
        cp -a "$path" "$backup_root/$rel"
    fi
}

install_if_available() {
    avail_pkgs=""
    missing_pkgs=""

    echo "==> Verificando disponibilidade dos pacotes no APT..." >&2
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
        echo "==> Instalando/atualizando pacotes:$avail_pkgs" >&2
        # shellcheck disable=SC2086
        apt install -y --no-install-recommends $avail_pkgs
    fi
}

detect_extra_pkgs() {
    extra_pkgs=""

    if [ -d /sys/class/power_supply ] && ls /sys/class/power_supply/BAT* >/dev/null 2>&1; then
        extra_pkgs="$extra_pkgs upower acpi tlp cbatticon"
    elif [ -d /sys/class/power_supply ]; then
        extra_pkgs="$extra_pkgs upower"
    fi

    if [ -d /sys/class/backlight ] && [ -n "$(ls -A /sys/class/backlight 2>/dev/null || true)" ]; then
        extra_pkgs="$extra_pkgs brightnessctl"
    fi

    if [ -d /sys/class/bluetooth ] && [ -n "$(ls -A /sys/class/bluetooth 2>/dev/null || true)" ]; then
        extra_pkgs="$extra_pkgs blueman"
    elif command -v lspci >/dev/null 2>&1 && lspci | grep -qi bluetooth; then
        extra_pkgs="$extra_pkgs blueman"
    elif command -v lsusb >/dev/null 2>&1 && lsusb | grep -qi bluetooth; then
        extra_pkgs="$extra_pkgs blueman"
    fi

    printf '%s\n' "$extra_pkgs"
}

detect_gpu_pkgs() {
    gpu_pkgs=""
    vga_info=""

    if command -v lspci >/dev/null 2>&1; then
        vga_info="$(lspci -nn 2>/dev/null | grep -iE 'VGA|3D|Display' || true)"
    fi

    if printf '%s\n' "$vga_info" | grep -qi 'Intel'; then
        gpu_pkgs="$gpu_pkgs mesa-vulkan-drivers libvulkan1 intel-media-va-driver i965-va-driver vainfo"
    fi

    if printf '%s\n' "$vga_info" | grep -qiE 'AMD|ATI|Advanced Micro Devices'; then
        gpu_pkgs="$gpu_pkgs mesa-vulkan-drivers libvulkan1 firmware-amd-graphics mesa-vdpau-drivers vainfo"
    fi

    if printf '%s\n' "$vga_info" | grep -qi 'NVIDIA'; then
        gpu_pkgs="$gpu_pkgs nvidia-driver firmware-misc-nonfree nvidia-vaapi-driver"
    fi

    printf '%s\n' "$gpu_pkgs"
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

detect_mode() {
    user_info="$(resolve_target_user)"
    target_home="${user_info##*:}"

    if [ "$MODE" = "install" ] && [ -f "$target_home/.config/tint2/tint2rc" ]; then
        echo "==> Ambiente existente detectado: ativando modo update automatico." >&2
        MODE="update"
        DO_UPGRADE=1
    fi
}

detect_adwaita_dark_theme() {
    for candidate in "Adwaita-dark" "Adwaita-Dark" "Adwaita"; do
        if [ -d "/usr/share/themes/$candidate" ]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done

    found="$(find /usr/share/themes -maxdepth 1 -iname "*adwaita*dark*" -printf '%f\n' 2>/dev/null | head -n 1 || true)"
    if [ -n "$found" ]; then
        printf '%s\n' "$found"
        return 0
    fi

    printf 'Adwaita-dark\n'
}

detect_papirus_icon_theme() {
    for candidate in "Papirus-Dark" "Papirus"; do
        if [ -d "/usr/share/icons/$candidate" ]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    printf 'Papirus\n'
}

find_debian_wallpaper() {
    for candidate in \
        /usr/share/images/desktop-base/login-background.svg \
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

setup_pt_br_locale() {
    echo "==> Configurando idioma pt_BR.UTF-8 no sistema..." >&2
    if [ -f /etc/locale.gen ]; then
        sed -i 's/^#\s*pt_BR\.UTF-8 UTF-8/pt_BR.UTF-8 UTF-8/' /etc/locale.gen
        grep -q '^pt_BR\.UTF-8 UTF-8' /etc/locale.gen || echo 'pt_BR.UTF-8 UTF-8' >> /etc/locale.gen
    fi

    if command -v locale-gen >/dev/null 2>&1; then
        locale-gen
    fi

    if command -v update-locale >/dev/null 2>&1; then
        update-locale LANG=pt_BR.UTF-8 LANGUAGE=pt_BR:pt:en LC_ALL=pt_BR.UTF-8 || true
    else
        cat >/etc/default/locale <<'EOF'
LANG=pt_BR.UTF-8
LANGUAGE=pt_BR:pt:en
LC_ALL=pt_BR.UTF-8
EOF
    fi

    if [ -f /etc/default/keyboard ]; then
        sed -i 's/^XKBLAYOUT=.*/XKBLAYOUT="br"/' /etc/default/keyboard || true
        command -v setupcon >/dev/null 2>&1 && setupcon --force || true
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
                runuser -u "$target_user" -- env HOME="$target_home" LANG=pt_BR.UTF-8 xdg-user-dirs-update --force || true
            elif command -v su >/dev/null 2>&1; then
                su -s /bin/sh "$target_user" -c "HOME=\"$target_home\" LANG=pt_BR.UTF-8 xdg-user-dirs-update --force" || true
            fi
        else
            LANG=pt_BR.UTF-8 xdg-user-dirs-update --force || true
        fi
    fi
}

setup_tint2_calendar() {
    tint2rc_path="$1"

    if [ ! -f "$tint2rc_path" ]; then
        return 0
    fi

    if grep -q '^clock_lclick_command' "$tint2rc_path"; then
        sed -i 's|^clock_lclick_command.*|clock_lclick_command = gsimplecal|' "$tint2rc_path"
    else
        printf '\nclock_lclick_command = gsimplecal\n' >> "$tint2rc_path"
    fi
}

setup_tint2_battery() {
    tint2rc_path="$1"

    if [ ! -f "$tint2rc_path" ]; then
        return 0
    fi

    echo "==> Removendo indicador nativo de bateria (B) do tint2 (usando cbatticon)..." >&2
    sed -i '/^panel_items =/s/B//g' "$tint2rc_path"

    awk '
        /^#-------------------------------------$/ { pending=$0; next }
        /^# Battery$/ { pending=""; skip=1; next }
        skip && /^#-------------------------------------$/ { skip=0; print; next }
        skip && /^(battery_|bat1_|bat2_|ac_connected_cmd|ac_disconnected_cmd)/ { next }
        skip && /^[[:space:]]*$/ { next }
        skip { skip=0 }
        pending != "" { print pending; pending="" }
        /^(battery_|bat1_|bat2_|ac_connected_cmd|ac_disconnected_cmd)/ { next }
        { print }
        END { if (pending != "") print pending }
    ' "$tint2rc_path" > "$tint2rc_path.tmp" && mv "$tint2rc_path.tmp" "$tint2rc_path"
}

hide_vim_desktop_entry() {
    target_home="$1"
    user_apps_dir="$target_home/.local/share/applications"
    sys_apps_dir="/usr/local/share/applications"

    echo "==> Ocultando atalho do Vim nos menus..." >&2
    mkdir -p "$user_apps_dir" "$sys_apps_dir"

    for entry in vim.desktop gvim.desktop; do
        if [ -f "/usr/share/applications/$entry" ]; then
            cp "/usr/share/applications/$entry" "$user_apps_dir/$entry"
            if grep -q '^NoDisplay=' "$user_apps_dir/$entry"; then
                sed -i 's/^NoDisplay=.*/NoDisplay=true/' "$user_apps_dir/$entry"
            else
                printf 'NoDisplay=true\n' >> "$user_apps_dir/$entry"
            fi

            cp "/usr/share/applications/$entry" "$sys_apps_dir/$entry"
            if grep -q '^NoDisplay=' "$sys_apps_dir/$entry"; then
                sed -i 's/^NoDisplay=.*/NoDisplay=true/' "$sys_apps_dir/$entry"
            else
                printf 'NoDisplay=true\n' >> "$sys_apps_dir/$entry"
            fi
        fi
    done

    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$sys_apps_dir" >/dev/null 2>&1 || true
        update-desktop-database "$user_apps_dir" >/dev/null 2>&1 || true
    fi
}

install_blackfate_openbox_theme() {
    target_home="$1"
    theme_dir="$target_home/.themes/blackfate/openbox-3"
    api_url="https://api.github.com/repos/noia23/debaino/contents/blackfate/openbox-3?ref=main"
    raw_base="https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/blackfate/openbox-3"

    mkdir -p "$theme_dir"
    echo "==> Sincronizando tema blackfate para o Openbox..." >&2

    downloaded=0
    if command -v python3 >/dev/null 2>&1; then
        api_json="$(wget -qO- "$api_url" 2>/dev/null || true)"
        if [ -n "$api_json" ]; then
            entries="$(printf '%s' "$api_json" | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
    if isinstance(data, list):
        for item in data:
            if item.get("type") == "file" and item.get("download_url"):
                print(item["name"] + "\t" + item["download_url"])
except Exception:
    pass
' 2>/dev/null || true)"
            if [ -n "$entries" ]; then
                tab_char="$(printf '\t')"
                printf '%s\n' "$entries" | while IFS="$tab_char" read -r name url; do
                    if [ -n "$name" ] && [ -n "$url" ]; then
                        wget -O "$theme_dir/$name" "$url" && downloaded=1 || true
                    fi
                done
                downloaded=1
            fi
        fi
    fi

    if [ "$downloaded" -eq 0 ] || [ ! -f "$theme_dir/themerc" ]; then
        wget -O "$theme_dir/themerc" "$raw_base/themerc" || true
    fi
}

setup_openbox_theme() {
    openbox_dir="$1"
    wm_theme="$2"
    rc_path="$openbox_dir/rc.xml"

    if [ -f /etc/xdg/openbox/rc.xml ] && [ ! -f "$rc_path" ]; then
        cp /etc/xdg/openbox/rc.xml "$rc_path"
    fi

    if [ -f "$rc_path" ] && grep -q '<theme>' "$rc_path"; then
        awk -v theme="$wm_theme" '
            /<theme>/ { in_theme=1; print; next }
            /<\/theme>/ { in_theme=0; print; next }
            in_theme && /<name>/ {
                sub(/<name>[^<]*<\/name>/, "<name>" theme "</name>")
            }
            { print }
        ' "$rc_path" > "$rc_path.tmp" && mv "$rc_path.tmp" "$rc_path"
    fi
}

setup_openbox_printscreen() {
    openbox_dir="$1"
    rc_path="$openbox_dir/rc.xml"

    if [ ! -f "$rc_path" ]; then
        return 0
    fi

    echo "==> Atualizando teclas Print e Alt+Print no Openbox para xfce4-screenshooter..." >&2
    awk '
        BEGIN { skip_bind=0; replaced_print=0; replaced_alt_print=0 }
        /<keybind key="Print">/ {
            skip_bind=1
            replaced_print=1
            print "    <keybind key=\"Print\">"
            print "      <action name=\"Execute\">"
            print "        <command>xfce4-screenshooter</command>"
            print "      </action>"
            print "    </keybind>"
            next
        }
        /<keybind key="A-Print">/ {
            skip_bind=1
            replaced_alt_print=1
            print "    <keybind key=\"A-Print\">"
            print "      <action name=\"Execute\">"
            print "        <command>xfce4-screenshooter -r</command>"
            print "      </action>"
            print "    </keybind>"
            next
        }
        skip_bind && /<\/keybind>/ { skip_bind=0; next }
        skip_bind { next }
        /<\/keyboard>/ {
            if (!replaced_print) {
                print "    <keybind key=\"Print\">"
                print "      <action name=\"Execute\">"
                print "        <command>xfce4-screenshooter</command>"
                print "      </action>"
                print "    </keybind>"
            }
            if (!replaced_alt_print) {
                print "    <keybind key=\"A-Print\">"
                print "      <action name=\"Execute\">"
                print "        <command>xfce4-screenshooter -r</command>"
                print "      </action>"
                print "    </keybind>"
            }
        }
        { print }
    ' "$rc_path" > "$rc_path.tmp" && mv "$rc_path.tmp" "$rc_path"
}

setup_openbox_autostart() {
    autostart_path="$1"

    if [ ! -f "$autostart_path" ] || [ "$FORCE_CONFIGS" -eq 1 ]; then
        echo "==> Criando autostart do Openbox..." >&2
        cat >"$autostart_path" <<'EOF'
if [ -x "$HOME/.screenlayout/monitor.sh" ]; then
    "$HOME/.screenlayout/monitor.sh"
fi
if command -v numlockx >/dev/null 2>&1; then
    numlockx on || true
fi
if command -v xss-lock >/dev/null 2>&1 && command -v xsecurelock >/dev/null 2>&1; then
    xss-lock -l -- env XSECURELOCK_PAM_SERVICE=lightdm xsecurelock &
fi
if command -v xfce4-power-manager >/dev/null 2>&1; then
    xfce4-power-manager &
fi
if command -v cbatticon >/dev/null 2>&1; then
    cbatticon -u 5 &
fi
lxpolkit &
tint2 &
pcmanfm --desktop &
nm-applet &
volumeicon &
EOF
        return 0
    fi

    if ! grep -q 'xfce4-power-manager' "$autostart_path"; then
        echo "==> Adicionando xfce4-power-manager ao autostart do Openbox..." >&2
        cat >>"$autostart_path" <<'EOF'
if command -v xfce4-power-manager >/dev/null 2>&1; then
    xfce4-power-manager &
fi
EOF
    fi

    if ! grep -q 'cbatticon' "$autostart_path"; then
        echo "==> Adicionando cbatticon ao autostart do Openbox..." >&2
        cat >>"$autostart_path" <<'EOF'
if command -v cbatticon >/dev/null 2>&1; then
    cbatticon -u 5 &
fi
EOF
    fi
}

setup_jgmenu_lock_entry() {
    append_file="$1"

    if [ ! -f "$append_file" ]; then
        return 0
    fi

    lock_line="Bloquear Tela,sh -c 'if command -v xsecurelock >/dev/null 2>&1; then env XSECURELOCK_PAM_SERVICE=lightdm xsecurelock; elif command -v dm-tool >/dev/null 2>&1; then dm-tool lock; elif command -v light-locker-command >/dev/null 2>&1; then light-locker-command -l; fi',system-lock-screen"

    echo "==> Atualizando botao Bloquear Tela no append.csv do jgmenu..." >&2
    if grep -q '^Bloquear Tela,' "$append_file"; then
        awk -v line="$lock_line" '
            /^Bloquear Tela,/ { print line; next }
            { print }
        ' "$append_file" > "$append_file.tmp" && mv "$append_file.tmp" "$append_file"
    else
        printf '%s\n' "$lock_line" >> "$append_file"
    fi
}

setup_touchpad_config() {
    conf_dir="/etc/X11/xorg.conf.d"
    conf_file="$conf_dir/40-libinput-touchpad.conf"

    echo "==> Configurando touchpad para notebook (libinput)..." >&2
    mkdir -p "$conf_dir"
    cat >"$conf_file" <<'EOF'
Section "InputClass"
    Identifier "libinput touchpad catchall"
    MatchIsTouchpad "on"
    MatchDevicePath "/dev/input/event*"
    Driver "libinput"
    Option "Tapping" "on"
    Option "TapButton1" "1"
    Option "TapButton2" "3"
    Option "TapButton3" "2"
    Option "NaturalScrolling" "true"
    Option "ScrollMethod" "twofinger"
    Option "DisableWhileTyping" "true"
EndSection
EOF
}

setup_gpu_acceleration() {
    vga_info=""
    if command -v lspci >/dev/null 2>&1; then
        vga_info="$(lspci -nn 2>/dev/null | grep -iE 'VGA|3D|Display' || true)"
    fi

    if printf '%s\n' "$vga_info" | grep -qi 'NVIDIA'; then
        echo "==> Configurando modesetting antecipado para GPU NVIDIA..." >&2
        mkdir -p /etc/modprobe.d
        cat >/etc/modprobe.d/nvidia-debaino.conf <<'EOF'
options nvidia-drm modeset=1 fbdev=1
EOF

        if [ -f /etc/default/grub ] && ! grep -q 'nvidia-drm.modeset=1' /etc/default/grub; then
            backup_dir="/tmp/debaino-backup-$(date +%Y%m%d-%H%M%S)"
            backup_if_exists /etc/default/grub "$backup_dir"
            awk '
                /^GRUB_CMDLINE_LINUX_DEFAULT=/ {
                    sub(/"$/, " nvidia-drm.modeset=1\"")
                }
                { print }
            ' /etc/default/grub > /etc/default/grub.tmp && mv /etc/default/grub.tmp /etc/default/grub
            if command -v update-grub >/dev/null 2>&1; then
                update-grub || true
            elif command -v grub-mkconfig >/dev/null 2>&1; then
                grub-mkconfig -o /boot/grub/grub.cfg || true
            fi
        fi
    fi

    if [ -d /etc/X11/xorg.conf.d ] && printf '%s\n' "$vga_info" | grep -qiE 'AMD|ATI|Advanced Micro Devices'; then
        if [ ! -f /etc/X11/xorg.conf.d/20-amdgpu.conf ]; then
            cat >/etc/X11/xorg.conf.d/20-amdgpu.conf <<'EOF'
Section "Device"
    Identifier "AMD Graphics"
    Driver "amdgpu"
    Option "TearFree" "true"
EndSection
EOF
        fi
    fi

    if command -v update-initramfs >/dev/null 2>&1; then
        update-initramfs -u -k all || true
    fi
}

setup_screenlayout_scripts() {
    target_home="$1"
    screenlayout_dir="$target_home/.screenlayout"
    mkdir -p "$screenlayout_dir"

    if [ ! -f "$screenlayout_dir/monitor.sh" ]; then
        cat >"$screenlayout_dir/monitor.sh" <<'EOF'
#!/bin/sh
# Salve sua resolucao via arandr em ~/.screenlayout/monitor.sh para persistir na sessao.
if command -v xrandr >/dev/null 2>&1; then
    xrandr --auto
fi
EOF
    fi
    chmod 755 "$screenlayout_dir/monitor.sh"
    chmod 755 "$screenlayout_dir"
}

repair_user_ownership() {
    target_user="$1"
    target_home="$2"

    if [ "$target_user" = "root" ] || [ ! -d "$target_home" ]; then
        return 0
    fi

    echo "==> Reparando permissoes de propriedade em $target_home/.config, .cache e .local..." >&2
    for dir in \
        "$target_home/.config" \
        "$target_home/.cache" \
        "$target_home/.local" \
        "$target_home/.screenlayout" \
        "$target_home/.themes"
    do
        if [ -e "$dir" ]; then
            chown -R "$target_user:$target_user" "$dir" || true
        fi
    done

    if [ -f "$target_home/.gtkrc-2.0" ]; then
        chown "$target_user:$target_user" "$target_home/.gtkrc-2.0" || true
    fi
}

setup_user_configs() {
    gtk_theme="$1"
    icon_theme="$2"

    user_info="$(resolve_target_user)"
    target_user="${user_info%%:*}"
    target_home="${user_info##*:}"

    backup_dir="/tmp/debaino-backup-$(date +%Y%m%d-%H%M%S)"
    tint2_dir="$target_home/.config/tint2"
    jgmenu_dir="$target_home/.config/jgmenu"
    openbox_dir="$target_home/.config/openbox"
    pcmanfm_dir="$target_home/.config/pcmanfm/default"
    gtk3_dir="$target_home/.config/gtk-3.0"
    gtk4_dir="$target_home/.config/gtk-4.0"
    mkdir -p "$tint2_dir" "$jgmenu_dir" "$openbox_dir" "$pcmanfm_dir" "$gtk3_dir" "$gtk4_dir"

    if [ "$MODE" = "update" ] || [ "$FORCE_CONFIGS" -eq 1 ]; then
        echo "==> Fazendo backup de configuracoes em $backup_dir..." >&2
        backup_if_exists "$tint2_dir/tint2rc" "$backup_dir"
        backup_if_exists "$jgmenu_dir/append.csv" "$backup_dir"
        backup_if_exists "$jgmenu_dir/jgmenurc" "$backup_dir"
        backup_if_exists "$openbox_dir/rc.xml" "$backup_dir"
        backup_if_exists "$openbox_dir/autostart" "$backup_dir"
    fi

    echo "==> Sincronizando configuracoes do tint2 e jgmenu..." >&2
    if [ ! -f "$tint2_dir/tint2rc" ] || [ "$FORCE_CONFIGS" -eq 1 ] || [ "$MODE" = "update" ]; then
        wget -O "$tint2_dir/tint2rc" \
            "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/tint2/tint2rc"
    fi
    setup_tint2_calendar "$tint2_dir/tint2rc"
    setup_tint2_battery "$tint2_dir/tint2rc"

    if [ ! -f "$jgmenu_dir/append.csv" ] || [ "$FORCE_CONFIGS" -eq 1 ] || [ "$MODE" = "update" ]; then
        wget -O "$jgmenu_dir/append.csv" \
            "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/jgmenu/append.csv"
    fi
    setup_jgmenu_lock_entry "$jgmenu_dir/append.csv"

    if [ ! -f "$jgmenu_dir/jgmenurc" ] || [ "$FORCE_CONFIGS" -eq 1 ] || [ "$MODE" = "update" ]; then
        wget -O "$jgmenu_dir/jgmenurc" \
            "https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/jgmenu/jgmenurc"
    fi

    echo "==> Aplicando tema $gtk_theme e icones $icon_theme para o usuario..." >&2
    cat >"$target_home/.gtkrc-2.0" <<EOF
gtk-theme-name="$gtk_theme"
gtk-icon-theme-name="$icon_theme"
gtk-font-name="Noto Sans 10"
gtk-button-images=1
gtk-menu-images=1
EOF

    cat >"$gtk3_dir/settings.ini" <<EOF
[Settings]
gtk-theme-name=$gtk_theme
gtk-icon-theme-name=$icon_theme
gtk-font-name=Noto Sans 10
gtk-application-prefer-dark-theme=1
EOF

    cat >"$gtk4_dir/settings.ini" <<EOF
[Settings]
gtk-theme-name=$gtk_theme
gtk-icon-theme-name=$icon_theme
gtk-font-name=Noto Sans 10
gtk-application-prefer-dark-theme=1
EOF

    cat >"$openbox_dir/environment" <<'EOF'
export LANG=pt_BR.UTF-8
export LANGUAGE=pt_BR:pt:en
export LC_ALL=pt_BR.UTF-8
EOF

    install_blackfate_openbox_theme "$target_home"
    setup_openbox_theme "$openbox_dir" "blackfate"
    setup_openbox_printscreen "$openbox_dir"
    setup_screenlayout_scripts "$target_home"
    hide_vim_desktop_entry "$target_home"
    setup_openbox_autostart "$openbox_dir/autostart"

    wallpaper="$(find_debian_wallpaper)"
    if [ -n "$wallpaper" ]; then
        echo "==> Aplicando papel de parede: $wallpaper" >&2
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
        echo "==> Aviso: papel de parede nao encontrado em /usr/share." >&2
    fi

    repair_user_ownership "$target_user" "$target_home"

    printf '%s\n' "$wallpaper:$target_home"
}

setup_grub_splash() {
    grub_file="/etc/default/grub"
    backup_dir="/tmp/debaino-backup-$(date +%Y%m%d-%H%M%S)"

    if [ ! -f "$grub_file" ]; then
        echo "==> Aviso: /etc/default/grub nao encontrado; pulando splash do GRUB." >&2
        return 0
    fi

    desired_line='GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"'
    current_line="$(grep '^GRUB_CMDLINE_LINUX_DEFAULT=' "$grub_file" 2>/dev/null | head -n 1 || true)"

    if [ "$current_line" = "$desired_line" ]; then
        echo "==> GRUB ja esta com GRUB_CMDLINE_LINUX_DEFAULT=\"quiet splash\"." >&2
        return 0
    fi

    echo "==> Atualizando GRUB_CMDLINE_LINUX_DEFAULT para \"quiet splash\"..." >&2
    backup_if_exists "$grub_file" "$backup_dir"

    awk '
        BEGIN { done = 0 }
        /^GRUB_CMDLINE_LINUX_DEFAULT=/ {
            print "GRUB_CMDLINE_LINUX_DEFAULT=\"quiet splash\""
            done = 1
            next
        }
        { print }
        END {
            if (!done) print "GRUB_CMDLINE_LINUX_DEFAULT=\"quiet splash\""
        }
    ' "$grub_file" > "$grub_file.tmp" && mv "$grub_file.tmp" "$grub_file"

    echo "==> Atualizando configuracao do GRUB..." >&2
    if command -v update-grub >/dev/null 2>&1; then
        update-grub || true
    elif command -v grub-mkconfig >/dev/null 2>&1; then
        grub-mkconfig -o /boot/grub/grub.cfg || true
    fi
}

setup_display_and_boot() {
    gtk_theme="$1"
    icon_theme="$2"
    wallpaper="$3"
    target_home="$4"
    monitor_script="$target_home/.screenlayout/monitor.sh"

    echo "==> Configurando LightDM ($gtk_theme, $icon_theme, resolucao e lista de usuarios)..." >&2
    mkdir -p /etc/lightdm/lightdm-gtk-greeter.conf.d /etc/lightdm/lightdm.conf.d
    rm -f /etc/lightdm/lightdm-gtk-greeter.conf.d/99-orchis.conf

    if [ -n "$wallpaper" ]; then
        cat >/etc/lightdm/lightdm-gtk-greeter.conf.d/99-adwaita-dark.conf <<EOF
[greeter]
theme-name = $gtk_theme
icon-theme-name = $icon_theme
background = $wallpaper
hide-user-list = false
EOF
    else
        cat >/etc/lightdm/lightdm-gtk-greeter.conf.d/99-adwaita-dark.conf <<EOF
[greeter]
theme-name = $gtk_theme
icon-theme-name = $icon_theme
hide-user-list = false
EOF
    fi

    if [ -f /etc/lightdm/lightdm-gtk-greeter.conf ]; then
        sed -i "s/^#\?theme-name=.*/theme-name = $gtk_theme/" /etc/lightdm/lightdm-gtk-greeter.conf || true
        sed -i "s/^#\?icon-theme-name=.*/icon-theme-name = $icon_theme/" /etc/lightdm/lightdm-gtk-greeter.conf || true
        sed -i "s/^#\?hide-user-list=.*/hide-user-list = false/" /etc/lightdm/lightdm-gtk-greeter.conf || true
    fi

    cat >/etc/lightdm/lightdm.conf.d/50-greeter-users.conf <<'EOF'
[Seat:*]
greeter-session=lightdm-gtk-greeter
greeter-hide-users=false
EOF

    cat >/etc/lightdm/lightdm.conf.d/60-resolution.conf <<EOF
[Seat:*]
display-setup-script=$monitor_script
EOF

    if [ -f /etc/lightdm/lightdm.conf ]; then
        sed -i 's/^#\?greeter-session=.*/greeter-session=lightdm-gtk-greeter/' /etc/lightdm/lightdm.conf || true
        sed -i 's/^#\?greeter-hide-users=.*/greeter-hide-users=false/' /etc/lightdm/lightdm.conf || true
        if grep -q '^#\?display-setup-script=' /etc/lightdm/lightdm.conf; then
            sed -i "s|^#\?display-setup-script=.*|display-setup-script=$monitor_script|" /etc/lightdm/lightdm.conf || true
        else
            printf '\ndisplay-setup-script=%s\n' "$monitor_script" >> /etc/lightdm/lightdm.conf
        fi
    fi

    setup_grub_splash

    echo "==> Configurando Plymouth (tema spinfinity)..." >&2
    plymouth_cmd="/usr/sbin/plymouth-set-default-theme"
    if [ ! -x "$plymouth_cmd" ] && command -v plymouth-set-default-theme >/dev/null 2>&1; then
        plymouth_cmd="$(command -v plymouth-set-default-theme)"
    fi

    if [ -x "$plymouth_cmd" ]; then
        if [ -d /usr/share/plymouth/themes/spinfinity ]; then
            "$plymouth_cmd" -R spinfinity || "$plymouth_cmd" spinfinity || true
        else
            echo "==> Aviso: tema spinfinity nao encontrado em /usr/share/plymouth/themes." >&2
            "$plymouth_cmd" -R || true
        fi
    else
        echo "==> Aviso: plymouth-set-default-theme nao encontrado." >&2
    fi
}

setup_services() {
    echo "==> Habilitando servicos..." >&2
    systemctl enable --now cups avahi-daemon NetworkManager || true

    if [ -d /sys/class/power_supply ] && ls /sys/class/power_supply/BAT* >/dev/null 2>&1; then
        if dpkg -s tlp >/dev/null 2>&1 && systemctl list-unit-files tlp.service >/dev/null 2>&1; then
            systemctl enable --now tlp || true
        fi
    fi

    if [ -f /etc/NetworkManager/NetworkManager.conf ] && ! grep -q '^\[ifupdown\]' /etc/NetworkManager/NetworkManager.conf; then
        cat >>/etc/NetworkManager/NetworkManager.conf <<'EOF'

[ifupdown]
managed=true
EOF
    fi

    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        for d in /usr/share/icons/*; do
            if [ -f "$d/index.theme" ]; then
                gtk-update-icon-cache -q -t -f "$d" || true
            fi
        done
    fi
}

main() {
    parse_args "$@"
    detect_mode

    if [ "$(id -u)" -ne 0 ]; then
        echo "Execute com sudo ou como root (ex.: sudo -v && wget -O- \"URL\" | sudo sh)." >&2
        exit 1
    fi

    export DEBIAN_FRONTEND=noninteractive

    echo "==> Atualizando indices do APT..." >&2
    apt update

    if [ "$DO_UPGRADE" -eq 1 ]; then
        echo "==> Atualizando pacotes do sistema (apt upgrade -y)..." >&2
        apt upgrade -y
    fi

    install_if_available \
        locales \
        console-setup \
        keyboard-configuration \
        numlockx \
        dbus-x11 \
        xorg \
        x11-xserver-utils \
        xserver-xorg-input-libinput \
        libfuse2t64 \
        fuse3 \
        arandr \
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
        gdebi \
        gdebi-core \
        gvfs \
        gvfs-backends \
        desktop-base \
        xdg-user-dirs \
        gnome-themes-extra \
        papirus-icon-theme \
        hicolor-icon-theme \
        adwaita-icon-theme \
        lxappearance \
        lxtask \
        firefox-esr \
        firefox-esr-l10n-pt-br \
        network-manager \
        network-manager-gnome \
        pipewire \
        pipewire-pulse \
        wireplumber \
        pavucontrol \
        volumeicon-alsa \
        xfce4-power-manager \
        cbatticon \
        light-locker \
        xsecurelock \
        xss-lock \
        galculator \
        feh \
        xfce4-screenshooter \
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
        echo "==> Instalando pacotes detectados para o hardware:$extra_pkgs" >&2
        # shellcheck disable=SC2086
        install_if_available $extra_pkgs
    fi

    gpu_pkgs="$(detect_gpu_pkgs)"
    if [ -n "$gpu_pkgs" ]; then
        echo "==> Instalando pacotes detectados para a GPU:$gpu_pkgs" >&2
        # shellcheck disable=SC2086
        install_if_available $gpu_pkgs
    fi

    if [ "$DO_AUTOREMOVE" -eq 1 ]; then
        echo "==> Removendo pacotes orfaos..." >&2
        apt autoremove -y
    fi

    setup_pt_br_locale
    setup_xdg_user_dirs
    setup_touchpad_config
    setup_gpu_acceleration

    gtk_theme="$(detect_adwaita_dark_theme)"
    icon_theme="$(detect_papirus_icon_theme)"

    user_meta="$(setup_user_configs "$gtk_theme" "$icon_theme")"
    wallpaper="${user_meta%%:*}"
    target_home="${user_meta##*:}"

    setup_display_and_boot "$gtk_theme" "$icon_theme" "$wallpaper" "$target_home"
    setup_services

    echo "==> Concluido (modo: $MODE)! Reinicie o sistema para aplicar idioma pt_BR, Adwaita-dark, blackfate, resolucao, LightDM e Plymouth." >&2
}

main "$@"
