#!/usr/bin/env bash
# Builds the Iras OS live ISO. Run on Arch Linux:  sudo ./build-iras-os.sh
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run with sudo"; exit 1; }

pacman -S --needed --noconfirm archiso
P=$PWD/iras-profile
W=/var/tmp/iras-work
rm -rf "$P" "$W"
cp -r /usr/share/archiso/configs/releng "$P"
R=$P/airootfs
mkdir -p "$R"/etc/{iras,dconf/profile,dconf/db/local.d,lightdm,systemd/system/multi-user.target.wants} "$R/usr/local/bin"

# ---- Apps ----
cat > "$R/etc/iras/packages" <<'EOF'
xorg-server
cinnamon
nemo-fileroller
lightdm
lightdm-gtk-greeter
gnome-terminal
gnome-text-editor
gnome-screenshot
gnome-calculator
evince
loupe
file-roller
firefox
libreoffice-fresh
vlc
vlc-plugins-all
gnome-software
flatpak
timeshift
networkmanager
network-manager-applet
bluez
blueman
cups
system-config-printer
pipewire
pipewire-pulse
pipewire-alsa
wireplumber
ufw
gufw
arc-gtk-theme
papirus-icon-theme
noto-fonts
noto-fonts-emoji
noto-fonts-cjk
EOF
cat "$R/etc/iras/packages" >> "$P/packages.x86_64"
sort -u -o "$P/packages.x86_64" "$P/packages.x86_64"

# ---- Look and feel ----
printf 'user-db:user\nsystem-db:local\n' > "$R/etc/dconf/profile/user"
cat > "$R/etc/dconf/db/local.d/00-iras" <<'EOF'
[org/cinnamon/desktop/interface]
gtk-theme='Arc-Dark'
icon-theme='Papirus-Dark'

[org/cinnamon/theme]
name='Arc-Dark'
EOF
cat > "$R/etc/lightdm/lightdm-gtk-greeter.conf" <<'EOF'
[greeter]
theme-name=Arc-Dark
icon-theme-name=Papirus-Dark
EOF

# ---- Shared setup (live and installed system) ----
cat > "$R/usr/local/bin/iras-configure" <<'EOF'
#!/usr/bin/env bash
set -e
rm -f /etc/os-release
cat > /etc/os-release <<OS
NAME="Iras OS"
PRETTY_NAME="Iras OS"
ID=iras
ID_LIKE=arch
BUILD_ID=rolling
OS
dconf update
EOF

# ---- Live session ----
cat > "$R/usr/local/bin/iras-live" <<'EOF'
#!/usr/bin/env bash
set -e
iras-configure
groupadd -rf autologin
id iras &>/dev/null || useradd -m -G wheel,autologin iras
passwd -d iras
echo 'iras ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/iras-live
mkdir -p /etc/lightdm/lightdm.conf.d
printf '[Seat:*]\nautologin-user=iras\nautologin-session=cinnamon\n' > /etc/lightdm/lightdm.conf.d/live.conf
mkdir -p /home/iras/Desktop
cat > /home/iras/Desktop/install.desktop <<D
[Desktop Entry]
Type=Application
Name=Install Iras OS
Exec=gnome-terminal -- sudo iras-install
Icon=system-software-install
D
chmod +x /home/iras/Desktop/install.desktop
chown -R iras:iras /home/iras/Desktop
EOF

# ---- Installer ----
cat > "$R/usr/local/bin/iras-install" <<'EOF'
#!/usr/bin/env bash
set -e
echo "Iras OS installer"
echo "In the menu: choose your disk, create a user with sudo, keep Profile = Minimal,"
echo "and set Network to NetworkManager. When finished, do NOT reboot: exit the installer."
read -rp "Press Enter to start..."
archinstall
if ! mountpoint -q /mnt || [[ ! -f /mnt/etc/arch-release ]]; then
  echo "New system not found at /mnt. Iras setup was not applied."
  read -rp "Press Enter to close"; exit 1
fi
arch-chroot /mnt pacman -Syu --needed --noconfirm $(cat /etc/iras/packages)
mkdir -p /mnt/etc/{iras,dconf/profile,dconf/db/local.d,lightdm}
cp /etc/dconf/profile/user /mnt/etc/dconf/profile/
cp /etc/dconf/db/local.d/00-iras /mnt/etc/dconf/db/local.d/
cp /etc/lightdm/lightdm-gtk-greeter.conf /mnt/etc/lightdm/
cp /usr/local/bin/iras-configure /mnt/usr/local/bin/
arch-chroot /mnt bash /usr/local/bin/iras-configure
arch-chroot /mnt systemctl enable lightdm NetworkManager bluetooth cups ufw
sed -i 's/^ENABLED=no/ENABLED=yes/' /mnt/etc/ufw/ufw.conf
arch-chroot /mnt flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
read -rp "Iras OS is installed. Remove the USB, then press Enter to reboot."
reboot
EOF

cat > "$R/etc/systemd/system/iras-live.service" <<'EOF'
[Unit]
Description=Iras OS live setup
Before=display-manager.service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/iras-live

[Install]
WantedBy=multi-user.target
EOF

# ---- Services ----
S=$R/etc/systemd/system
find "$S" \( -name '*networkd*' -o -name 'iwd.service' -o -name '*network1*' \) -prune -exec rm -rf {} +
ln -sf ../iras-live.service "$S/multi-user.target.wants/iras-live.service"
for u in NetworkManager bluetooth cups; do
  ln -sf /usr/lib/systemd/system/$u.service "$S/multi-user.target.wants/$u.service"
done
ln -sf /usr/lib/systemd/system/lightdm.service "$S/display-manager.service"
ln -sf /usr/lib/systemd/system/graphical.target "$S/default.target"

# ---- Branding ----
sed -i 's/^iso_name=.*/iso_name="irasos"/; s/^iso_label=.*/iso_label="IRASOS"/; s/^iso_publisher=.*/iso_publisher="Iras OS"/; s/^iso_application=.*/iso_application="Iras OS Live"/' "$P/profiledef.sh"
cat >> "$P/profiledef.sh" <<'EOF'
file_permissions+=(
  ["/usr/local/bin/iras-configure"]="0:0:755"
  ["/usr/local/bin/iras-live"]="0:0:755"
  ["/usr/local/bin/iras-install"]="0:0:755"
)
EOF
grep -rl 'Arch Linux' "$P"/{efiboot,syslinux,grub} | xargs -r sed -i 's/Arch Linux/Iras OS/g'

mkarchiso -v -w "$W" -o "$PWD/out" "$P"
echo "Done! Your ISO is in: $PWD/out"
