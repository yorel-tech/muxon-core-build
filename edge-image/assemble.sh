#!/bin/sh
# Puts the system on a disk with three partitions: boot loader and kernel, the system (read only),
# and the state of the agent. Needs no loop devices, so it runs in an ordinary container build.
set -eu
root="${1:?}"
out="${2:?}"
work=$(mktemp -d)
mkdir -p "$out"

boot_mb=64
used_mb=$(du -sm "$root" | cut -f1)
root_mb=$((used_mb + used_mb / 5 + 64))
state_mb=64

mv "$root/boot/vmlinuz-virt" "$root/boot/initramfs-virt" "$work/"
cat > "$work/syslinux.cfg" <<'EOF'
SERIAL 0 115200
DEFAULT muxon
PROMPT 0
LABEL muxon
  KERNEL vmlinuz-virt
  INITRD initramfs-virt
  APPEND root=LABEL=muxonroot rootfstype=ext4 ro modules=ext4,virtio_pci,virtio_scsi,sd_mod console=ttyS0,115200 panic=10 quiet
EOF

truncate -s ${boot_mb}M "$work/boot.img"
mkfs.vfat -n MUXONBOOT "$work/boot.img" >/dev/null
mcopy -i "$work/boot.img" "$work/vmlinuz-virt" "$work/initramfs-virt" "$work/syslinux.cfg" ::/
syslinux --install "$work/boot.img"

truncate -s ${root_mb}M "$work/root.img"
mke2fs -q -t ext4 -L muxonroot -d "$root" "$work/root.img"
mkdir "$work/state"
chown "$(grep '^muxon-edge:' "$root/etc/passwd" | cut -d: -f3,4)" "$work/state"
chmod 700 "$work/state"
truncate -s ${state_mb}M "$work/state.img"
mke2fs -q -t ext4 -L muxonstate -d "$work/state" "$work/state.img"

disk="$work/disk.img"
truncate -s $((1 + boot_mb + root_mb + state_mb + 1))M "$disk"
sfdisk -q "$disk" <<EOF
label: dos
start=1MiB, size=${boot_mb}MiB, type=c, bootable
size=${root_mb}MiB, type=83
size=${state_mb}MiB, type=83
EOF
dd if=/usr/share/syslinux/mbr.bin of="$disk" bs=440 count=1 conv=notrunc status=none
offset=1
for part in boot root state; do
  dd if="$work/$part.img" of="$disk" bs=1M seek=$offset conv=notrunc status=none
  offset=$((offset + $(stat -c %s "$work/$part.img") / 1048576))
done
qemu-img convert -c -f raw -O qcow2 "$disk" "$out/muxon-edge.qcow2"
