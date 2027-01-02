# Runs inside the new system.
set -eu

addgroup -S muxon-edge
adduser -S -D -H -G muxon-edge -h /var/lib/muxon-edge -s /sbin/nologin muxon-edge
mkdir -p /var/lib/muxon-edge

# Nobody signs in: no password, and no terminal that asks for one.
sed -i 's/^root:[^:]*:/root:!:/' /etc/shadow
cat > /etc/inittab <<'EOF'
::sysinit:/sbin/openrc sysinit
::sysinit:/sbin/openrc boot
::wait:/sbin/openrc default
::ctrlaltdel:/sbin/reboot
::shutdown:/sbin/openrc shutdown
EOF

cat > /etc/fstab <<'EOF'
LABEL=muxonroot  /                    ext4   ro                        0 0
LABEL=muxonstate /var/lib/muxon-edge  ext4   rw,nosuid,nodev,noexec    0 0
tmpfs            /tmp                 tmpfs  nosuid,nodev,noexec       0 0
tmpfs            /var/log             tmpfs  nosuid,nodev,noexec,size=16m 0 0
EOF
echo muxon-edge > /etc/hostname
ln -sf /run/resolv.conf /etc/resolv.conf

# The devices of the VM, and what the agent needs. The ISO is on an IDE drive.
printf '%s\n' virtio_pci virtio_net ata_piix sr_mod isofs button evdev \
  vrf 8021q xfrm_interface esp4 > /etc/modules

rc-update add devfs sysinit
rc-update add dmesg sysinit
rc-update add mdev sysinit
rc-update add hwdrivers sysinit
for service in modules fsck root localmount hostname sysctl bootmisc syslog; do
  rc-update add "$service" boot
done
for service in acpid muxon-config charon-vici muxon-edge-agent; do
  rc-update add "$service" default
done
rc-update add mount-ro shutdown
rc-update add killprocs shutdown

echo 'features="ata base ext4 scsi virtio"' > /etc/mkinitfs/mkinitfs.conf
mkinitfs "$(ls /lib/modules)"
