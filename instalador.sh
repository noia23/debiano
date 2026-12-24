#!/bin/sh
set -eu
export PATH="/usr/sbin:/sbin:/usr/bin:/bin:${PATH:-}"

MODE="install"; DO_UPGRADE=0; DO_AUTOREMOVE=0; FORCE_CONFIGS=0

parse_args() {
    for arg in "$@"; do
        case "$arg" in
            --update|--sync) MODE="update"; DO_UPGRADE=1 ;;
            --install) MODE="install" ;;
            --upgrade) DO_UPGRADE=1 ;;
            --autoremove) DO_AUTOREMOVE=1 ;;
            --force-configs) FORCE_CONFIGS=1 ;;
            --help|-h)
                printf '%s\n' \
                    "Uso: install-debaino.sh [opcoes]" \
                    "  --install        Forca modo instalacao limpa" \
                    "  --update,--sync  Atualiza pacotes e reaplica configs com backup" \
                    "  --upgrade        Executa 'apt upgrade -y' antes de instalar extras" \
                    "  --force-configs  Sobrescreve tint2rc, jgmenu e autostart (com backup)" \
                    "  --autoremove     Remove pacotes orfaos ('apt autoremove -y')" >&2
                exit 0 ;;
        esac
    done
}

backup_if_exists() {
    [ -e "$1" ] || return 0
    rel="${1#/}"
    mkdir -p "$2/$(dirname "$rel")"
    cp -a "$1" "$2/$rel"
}

install_if_available() {
    avail=""; missing=""
    for pkg in "$@"; do
        if apt-cache show "$pkg" >/dev/null 2>&1; then avail="$avail $pkg"; else missing="$missing $pkg"; fi
    done
    [ -n "$missing" ] && echo "==> Aviso: pulando pacotes ausentes:$missing" >&2
    # shellcheck disable=SC2086
    [ -n "$avail" ] && apt install -y --no-install-recommends $avail
}

detect_extra_pkgs() {
    extra=""
    if [ -d /sys/class/power_supply ] && ls /sys/class/power_supply/BAT* >/dev/null 2>&1; then
        extra="$extra upower acpi tlp cbatticon"
    elif [ -d /sys/class/power_supply ]; then
        extra="$extra upower"
    fi
    [ -d /sys/class/backlight ] && [ -n "$(ls -A /sys/class/backlight 2>/dev/null || true)" ] && extra="$extra brightnessctl"
    if ([ -d /sys/class/bluetooth ] && [ -n "$(ls -A /sys/class/bluetooth 2>/dev/null || true)" ]) \
       || (command -v lspci >/dev/null 2>&1 && lspci | grep -qi bluetooth) \
       || (command -v lsusb >/dev/null 2>&1 && lsusb | grep -qi bluetooth); then
        extra="$extra blueman"
    fi
    printf '%s\n' "$extra"
}

resolve_target_user() {
    u="${SUDO_USER:-}"
    [ -z "$u" ] || [ "$u" = "root" ] && u="$(awk -F: '$3 >= 1000 && $1 != "nobody" {print $1; exit}' /etc/passwd || true)"
    if [ -n "$u" ]; then h="$(getent passwd "$u" | cut -d: -f6)"; else u="root"; h="/root"; fi
    printf '%s:%s\n' "$u" "$h"
}

detect_mode() {
    h="$(resolve_target_user)"; h="${h##*:}"
    if [ "$MODE" = "install" ] && [ -f "$h/.config/tint2/tint2rc" ]; then
        echo "==> Ambiente existente detectado: modo update automatico." >&2
        MODE="update"; DO_UPGRADE=1
    fi
}

detect_theme() {
    base="$1"; shift
    for c in "$@"; do [ -d "$base/$c" ] && { printf '%s\n' "$c"; return 0; }; done
    printf '%s\n' "$1"
}

find_debian_wallpaper() {
    for c in /usr/share/images/desktop-base/login-background.svg \
             /usr/share/desktop-base/active-wallpaper/wallpaper/contents/images/* \
             /usr/share/desktop-base/*/wallpaper/*.* \
             /usr/share/backgrounds/debian*/*.* /usr/share/backgrounds/*.*; do
        [ -f "$c" ] && { printf '%s\n' "$c"; return 0; }
    done
    [ -d /usr/share/desktop-base ] && find /usr/share/desktop-base -type f \( -iname "*.png" -o -iname "*.jpg" -o -iname "*.jpeg" -o -iname "*.svg" \) 2>/dev/null | head -n 1 || true
}

setup_locale_and_dirs() {
    target_user="$1"; target_home="$2"
    if [ -f /etc/locale.gen ]; then
        sed -i 's/^#\s*pt_BR\.UTF-8 UTF-8/pt_BR.UTF-8 UTF-8/' /etc/locale.gen
        grep -q '^pt_BR\.UTF-8 UTF-8' /etc/locale.gen || echo 'pt_BR.UTF-8 UTF-8' >> /etc/locale.gen
    fi
    command -v locale-gen >/dev/null 2>&1 && locale-gen
    if command -v update-locale >/dev/null 2>&1; then
        update-locale LANG=pt_BR.UTF-8 LANGUAGE=pt_BR:pt:en LC_ALL=pt_BR.UTF-8 || true
    else
        printf 'LANG=pt_BR.UTF-8\nLANGUAGE=pt_BR:pt:en\nLC_ALL=pt_BR.UTF-8\n' >/etc/default/locale
    fi
    if [ -f /etc/default/keyboard ]; then
        sed -i 's/^XKBLAYOUT=.*/XKBLAYOUT="br"/' /etc/default/keyboard || true
        command -v setupcon >/dev/null 2>&1 && setupcon --force || true
    fi
    if command -v xdg-user-dirs-update >/dev/null 2>&1; then
        if [ "$target_user" != "root" ]; then
            (command -v runuser >/dev/null 2>&1 && runuser -u "$target_user" -- env HOME="$target_home" LANG=pt_BR.UTF-8 xdg-user-dirs-update --force) \
            || su -s /bin/sh "$target_user" -c "HOME=\"$target_home\" LANG=pt_BR.UTF-8 xdg-user-dirs-update --force" || true
        else
            LANG=pt_BR.UTF-8 xdg-user-dirs-update --force || true
        fi
    fi
}

setup_touchpad() {
    mkdir -p /etc/X11/xorg.conf.d
    cat >/etc/X11/xorg.conf.d/40-libinput-touchpad.conf <<'EOF'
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

hide_vim_entries() {
    mkdir -p "$1/.local/share/applications" /usr/local/share/applications
    for e in vim.desktop gvim.desktop; do
        [ -f "/usr/share/applications/$e" ] || continue
        for d in "$1/.local/share/applications" /usr/local/share/applications; do
            cp "/usr/share/applications/$e" "$d/$e"
            if grep -q '^NoDisplay=' "$d/$e"; then sed -i 's/^NoDisplay=.*/NoDisplay=true/' "$d/$e"; else echo 'NoDisplay=true' >> "$d/$e"; fi
        done
    done
    command -v update-desktop-database >/dev/null 2>&1 && { update-desktop-database /usr/local/share/applications >/dev/null 2>&1 || true; update-desktop-database "$1/.local/share/applications" >/dev/null 2>&1 || true; }
}

install_blackfate_theme() {
    dir="$1/.themes/blackfate/openbox-3"
    raw="https://raw.githubusercontent.com/noia23/debaino/refs/heads/main/blackfate/openbox-3"
    mkdir -p "$dir"; downloaded=0
    if command -v python3 >/dev/null 2>&1; then
        api_json="$(wget -qO- "https://api.github.com/repos/noia23/debaino/contents/blackfate/openbox-3?ref=main" 2>/dev/null || true)"
        if [ -n "$api_json" ]; then
            entries="$(printf '%s' "$api_json" | python3 -c 'import json,sys
for i in json.load(sys.stdin):
    if i.get("type")=="file" and i.get("download_url"): print(i["name"]+"\t"+i["download_url"])' 2>/dev/null || true)"
            tab="$(printf '\t')"
            [ -n "$entries" ] && { printf '%s\n' "$entries" | while IFS="$tab" read -r n u; do [ -n "$n" ] && [ -n "$u" ] && wget -O "$dir/$n" "$u" || true; done; downloaded=1; }
        fi
    fi
    [ "$downloaded" -eq 0 ] || [ ! -f "$dir/themerc" ] && wget -O "$dir/themerc" "$raw/themerc" || true
}

setup_openbox() {
    ob="$1"; rc="$ob/rc.xml"; as="$ob/autostart"
    [ -f /etc/xdg/openbox/rc.xml ] && [ ! -f "$rc" ] && cp /etc/xdg/openbox/rc.xml "$rc"
    if [ -f "$rc" ]; then
        grep -q '<theme>' "$rc" && awk -v t="blackfate" '/<theme>/{i=1;print;next}/<\/theme>/{i=0;print;next}i&&/<name>/{sub(/<name>[^<]*<\/name>/,"<name>"t"</name>")}{print}' "$rc" > "$rc.tmp" && mv "$rc.tmp" "$rc"
        awk '
            BEGIN{s=0;p=0;a=0}
            /<keybind key="Print">/{s=1;p=1;print "    <keybind key=\"Print\">\n      <action name=\"Execute\">\n        <command>xfce4-screenshooter</command>\n      </action>\n    </keybind>";next}
            /<keybind key="A-Print">/{s=1;a=1;print "    <keybind key=\"A-Print\">\n      <action name=\"Execute\">\n        <command>xfce4-screenshooter -r</command>\n      </action>\n    </keybind>";next}
            s&&/<\/keybind>/{s=0;next} s{next}
            /<\/keyboard>/{
                if(!p) print "    <keybind key=\"Print\">\n      <action name=\"Execute\">\n        <command>xfce4-screenshooter</command>\n      </action>\n    </keybind>"
                if(!a) print "    <keybind key=\"A-Print\">\n      <action name=\"Execute\">\n        <command>xfce4-screenshooter -r</command>\n      </action>\n    </keybind>"
            }{print}' "$rc" > "$rc.tmp" && mv "$rc.tmp" "$rc"
    fi
    if [ ! -f "$as" ] || [ "$FORCE_CONFIGS" -eq 1 ]; then
        cat >"$as" <<'EOF'
[ -x "$HOME/.screenlayout/monitor.sh" ] && "$HOME/.screenlayout/monitor.sh"
command -v xset >/dev/null 2>&1 && xset s off -dpms || true
command -v numlockx >/dev/null 2>&1 && numlockx on || true
if command -v xss-lock >/dev/null 2>&1 && command -v xsecurelock >/dev/null 2>&1; then
    xss-lock -l -- sh -c 'env XSECURELOCK_PAM_SERVICE=lightdm xsecurelock; if [ -x "$HOME/.screenlayout/monitor.sh" ]; then "$HOME/.screenlayout/monitor.sh"; elif command -v xrandr >/dev/null 2>&1; then xrandr --auto; fi' &
fi
command -v xfce4-power-manager >/dev/null 2>&1 && xfce4-power-manager &
command -v cbatticon >/dev/null 2>&1 && cbatticon -u 5 &
lxpolkit &
tint2 &
pcmanfm --desktop &
nm-applet &
if command -v pasystray >/dev/null 2>&1; then pasystray & elif command -v volumeicon >/dev/null 2>&1; then volumeicon & fi
EOF
    else
        grep -q 'xset s off -dpms' "$as" || echo 'command -v xset >/dev/null 2>&1 && xset s off -dpms || true' >> "$as"
        grep -q 'xfce4-power-manager' "$as" || echo 'command -v xfce4-power-manager >/dev/null 2>&1 && xfce4-power-manager &' >> "$as"
        grep -q 'cbatticon' "$as" || echo 'command -v cbatticon >/dev/null 2>&1 && cbatticon -u 5 &' >> "$as"
        if grep -q 'volumeicon' "$as" && ! grep -q 'pasystray' "$as"; then
            sed -i 's/volumeicon &/pasystray \&/' "$as"
        fi
    fi
}

setup_user_configs() {
    gtk_theme="$1"; icon_theme="$2"; u="$3"; h="$4"
    bak="/tmp/debaino-backup-$(date +%Y%m%d-%H%M%S)"
    t2="$h/.config/tint2"; jg="$h/.config/jgmenu"; ob="$h/.config/openbox"
    pc="$h/.config/pcmanfm/default"; sl="$h/.screenlayout"
    mkdir -p "$t2" "$jg" "$ob" "$pc" "$sl" "$h/.config/gtk-3.0" "$h/.config/gtk-4.0"

    if [ "$MODE" = "update" ] || [ "$FORCE_CONFIGS" -eq 1 ]; then
        for f in "$t2/tint2rc" "$jg/append.csv" "$jg/jgmenurc" "$ob/rc.xml" "$ob/autostart"; do backup_if_exists "$f" "$bak"; done
    fi

    base="https://raw.githubusercontent.com/noia23/debaino/refs/heads/main"
    for item in "tint2/tint2rc:$t2/tint2rc" "jgmenu/append.csv:$jg/append.csv" "jgmenu/jgmenurc:$jg/jgmenurc"; do
        dst="${item#*:}"; src="${item%%:*}"
        [ ! -f "$dst" ] || [ "$FORCE_CONFIGS" -eq 1 ] || [ "$MODE" = "update" ] && wget -O "$dst" "$base/$src"
    done

    if [ -f "$t2/tint2rc" ]; then
        if grep -q '^clock_lclick_command' "$t2/tint2rc"; then sed -i 's|^clock_lclick_command.*|clock_lclick_command = gsimplecal|' "$t2/tint2rc"; else echo 'clock_lclick_command = gsimplecal' >> "$t2/tint2rc"; fi
        sed -i '/^panel_items =/s/B//g' "$t2/tint2rc"
        awk '/^#-------------------------------------$/{p=$0;next}/^# Battery$/{p="";s=1;next}s&&/^#-------------------------------------$/{s=0;print;next}s&&/^(battery_|bat1_|bat2_|ac_connected_cmd|ac_disconnected_cmd)/{next}s&&/^[[:space:]]*$/{next}s{s=0}p!=""{print p;p=""}/^(battery_|bat1_|bat2_|ac_connected_cmd|ac_disconnected_cmd)/{next}{print}END{if(p!="")print p}' "$t2/tint2rc" > "$t2/tint2rc.tmp" && mv "$t2/tint2rc.tmp" "$t2/tint2rc"
    fi

    if [ -f "$jg/append.csv" ]; then
        lock="Bloquear Tela,sh -c 'if command -v xsecurelock >/dev/null 2>&1; then env XSECURELOCK_PAM_SERVICE=lightdm xsecurelock; elif command -v dm-tool >/dev/null 2>&1; then dm-tool lock; elif command -v light-locker-command >/dev/null 2>&1; then light-locker-command -l; fi',system-lock-screen"
        if grep -q '^Bloquear Tela,' "$jg/append.csv"; then awk -v l="$lock" '/^Bloquear Tela,/{print l;next}{print}' "$jg/append.csv" > "$jg/append.csv.tmp" && mv "$jg/append.csv.tmp" "$jg/append.csv"; else printf '%s\n' "$lock" >> "$jg/append.csv"; fi
    fi

    printf 'gtk-theme-name="%s"\ngtk-icon-theme-name="%s"\ngtk-font-name="Noto Sans 10"\ngtk-button-images=1\ngtk-menu-images=1\n' "$gtk_theme" "$icon_theme" >"$h/.gtkrc-2.0"
    for g in gtk-3.0 gtk-4.0; do
        printf '[Settings]\ngtk-theme-name=%s\ngtk-icon-theme-name=%s\ngtk-font-name=Noto Sans 10\ngtk-application-prefer-dark-theme=1\n' "$gtk_theme" "$icon_theme" >"$h/.config/$g/settings.ini"
    done
    printf 'export LANG=pt_BR.UTF-8\nexport LANGUAGE=pt_BR:pt:en\nexport LC_ALL=pt_BR.UTF-8\n' >"$ob/environment"

    [ ! -f "$sl/monitor.sh" ] && printf '#!/bin/sh\ncommand -v xrandr >/dev/null 2>&1 && xrandr --auto\n' >"$sl/monitor.sh"
    chmod 755 "$sl" "$sl/monitor.sh"

    install_blackfate_theme "$h"
    setup_openbox "$ob"
    hide_vim_entries "$h"

    wp="$(find_debian_wallpaper)"
    if [ -n "$wp" ]; then
        printf '[*]\nwallpaper_mode=stretch\nwallpaper=%s\ndesktop_bg=#2e3436\ndesktop_fg=#ffffff\ndesktop_shadow=#000000\nshow_wm_menu=0\nsort=mtime;ascending;\nshow_documents=0\nshow_trash=1\nshow_mounts=1\n' "$wp" >"$pc/desktop-items-0.conf"
    fi

    if [ "$u" != "root" ] && [ -d "$h" ]; then
        for d in "$h/.config" "$h/.cache" "$h/.local" "$sl" "$h/.themes" "$h/.gtkrc-2.0"; do [ -e "$d" ] && chown -R "$u:$u" "$d" || true; done
    fi
    printf '%s\n' "$wp"
}

setup_display_and_boot() {
    gtk_theme="$1"; icon_theme="$2"; wp="$3"; mon="$4/.screenlayout/monitor.sh"
    mkdir -p /etc/lightdm/lightdm-gtk-greeter.conf.d /etc/lightdm/lightdm.conf.d
    rm -f /etc/lightdm/lightdm-gtk-greeter.conf.d/99-orchis.conf
    {
        printf '[greeter]\ntheme-name = %s\nicon-theme-name = %s\nhide-user-list = false\n' "$gtk_theme" "$icon_theme"
        [ -n "$wp" ] && printf 'background = %s\n' "$wp"
    } >/etc/lightdm/lightdm-gtk-greeter.conf.d/99-adwaita-dark.conf

    [ -f /etc/lightdm/lightdm-gtk-greeter.conf ] && sed -i -e "s/^#\?theme-name=.*/theme-name = $gtk_theme/" -e "s/^#\?icon-theme-name=.*/icon-theme-name = $icon_theme/" -e "s/^#\?hide-user-list=.*/hide-user-list = false/" /etc/lightdm/lightdm-gtk-greeter.conf || true
    printf '[Seat:*]\ngreeter-session=lightdm-gtk-greeter\ngreeter-hide-users=false\n' >/etc/lightdm/lightdm.conf.d/50-greeter-users.conf
    printf '[Seat:*]\ndisplay-setup-script=%s\n' "$mon" >/etc/lightdm/lightdm.conf.d/60-resolution.conf
    if [ -f /etc/lightdm/lightdm.conf ]; then
        sed -i -e 's/^#\?greeter-session=.*/greeter-session=lightdm-gtk-greeter/' -e 's/^#\?greeter-hide-users=.*/greeter-hide-users=false/' /etc/lightdm/lightdm.conf || true
        if grep -q '^#\?display-setup-script=' /etc/lightdm/lightdm.conf; then sed -i "s|^#\?display-setup-script=.*|display-setup-script=$mon|" /etc/lightdm/lightdm.conf || true; else printf '\ndisplay-setup-script=%s\n' "$mon" >> /etc/lightdm/lightdm.conf; fi
    fi

    grub="/etc/default/grub"
    if [ -f "$grub" ] && [ "$(grep '^GRUB_CMDLINE_LINUX_DEFAULT=' "$grub" | head -n 1 || true)" != 'GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"' ]; then
        backup_if_exists "$grub" "/tmp/debaino-backup-$(date +%Y%m%d-%H%M%S)"
        awk 'BEGIN{d=0}/^GRUB_CMDLINE_LINUX_DEFAULT=/{print "GRUB_CMDLINE_LINUX_DEFAULT=\"quiet splash\"";d=1;next}{print}END{if(!d)print "GRUB_CMDLINE_LINUX_DEFAULT=\"quiet splash\""}' "$grub" > "$grub.tmp" && mv "$grub.tmp" "$grub"
        (command -v update-grub >/dev/null 2>&1 && update-grub) || (command -v grub-mkconfig >/dev/null 2>&1 && grub-mkconfig -o /boot/grub/grub.cfg) || true
    fi

    ply="/usr/sbin/plymouth-set-default-theme"
    [ ! -x "$ply" ] && command -v plymouth-set-default-theme >/dev/null 2>&1 && ply="$(command -v plymouth-set-default-theme)"
    if [ -x "$ply" ]; then
        if [ -d /usr/share/plymouth/themes/spinfinity ]; then "$ply" -R spinfinity || "$ply" spinfinity || true; else "$ply" -R || true; fi
    fi
}

setup_services() {
    systemctl enable --now cups avahi-daemon NetworkManager || true
    if [ -d /sys/class/power_supply ] && ls /sys/class/power_supply/BAT* >/dev/null 2>&1 && dpkg -s tlp >/dev/null 2>&1 && systemctl list-unit-files tlp.service >/dev/null 2>&1; then
        systemctl enable --now tlp || true
    fi
    [ -f /etc/NetworkManager/NetworkManager.conf ] && ! grep -q '^\[ifupdown\]' /etc/NetworkManager/NetworkManager.conf && printf '\n[ifupdown]\nmanaged=true\n' >>/etc/NetworkManager/NetworkManager.conf
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        for d in /usr/share/icons/*; do [ -f "$d/index.theme" ] && gtk-update-icon-cache -q -t -f "$d" || true; done
    fi
}

main() {
    parse_args "$@"; detect_mode
    [ "$(id -u)" -ne 0 ] && { echo "Execute com sudo ou como root." >&2; exit 1; }
    export DEBIAN_FRONTEND=noninteractive

    apt update
    [ "$DO_UPGRADE" -eq 1 ] && apt upgrade -y

    install_if_available \
        locales console-setup keyboard-configuration numlockx dbus-x11 xorg x11-xserver-utils xserver-xorg-input-libinput \
        libfuse2t64 fuse3 arandr lightdm lightdm-gtk-greeter plymouth plymouth-themes openbox tint2 obconf jgmenu gsimplecal \
        sakura pcmanfm gdebi gdebi-core gvfs gvfs-backends desktop-base xdg-user-dirs gnome-themes-extra papirus-icon-theme \
        hicolor-icon-theme adwaita-icon-theme lxappearance lxtask firefox-esr firefox-esr-l10n-pt-br network-manager \
        network-manager-gnome pipewire pipewire-pulse pipewire-alsa wireplumber pavucontrol pasystray xfce4-power-manager \
        cbatticon light-locker xsecurelock xss-lock galculator feh xfce4-screenshooter mousepad lxpolkit ffmpeg \
        libavcodec-extra gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly \
        gstreamer1.0-libav mesa-va-drivers fonts-noto-core fonts-noto-color-emoji fonts-liberation fonts-dejavu-core \
        fonts-roboto fonts-font-awesome xarchiver zip unzip 7zip bzip2 xz-utils zstd unar udisks2 ntfs-3g exfatprogs \
        dosfstools e2fsprogs btrfs-progs xfsprogs cups cups-client cups-bsd cups-filters system-config-printer \
        printer-driver-all avahi-daemon ipp-usb hplip

    extra="$(detect_extra_pkgs)"
    # shellcheck disable=SC2086
    [ -n "$extra" ] && install_if_available $extra
    [ "$DO_AUTOREMOVE" -eq 1 ] && apt autoremove -y

    ui="$(resolve_target_user)"; tu="${ui%%:*}"; th="${ui##*:}"
    setup_locale_and_dirs "$tu" "$th"
    setup_touchpad
    gt="$(detect_theme /usr/share/themes "Adwaita-dark" "Adwaita-Dark" "Adwaita")"
    it="$(detect_theme /usr/share/icons "Papirus-Dark" "Papirus")"
    wp="$(setup_user_configs "$gt" "$it" "$tu" "$th")"
    setup_display_and_boot "$gt" "$it" "$wp" "$th"
    setup_services

    echo "==> Concluido (modo: $MODE)! Reinicie o sistema para aplicar." >&2
}

main "$@"
