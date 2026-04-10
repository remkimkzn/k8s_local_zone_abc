#!/bin/bash
set -e

# --- Параметры ---
POOL="/var/lib/libvirt/images"
#BASE_QCOW2="noble-server-cloudimg-amd64.img"
BASE_QCOW2="debian-13-genericcloud-amd64.qcow2"
#IMAGE_URL="https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
IMAGE_URL="https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2"
CLOUDINIT_DIR="$POOL/cloudinit"
WORKDIR=~/cloudinit_tmp
VMS=(master node-1 node-2)

# --- Сеть ---
declare -A STATIC_IPS
STATIC_IPS=( ["master"]="192.168.122.101" ["node-1"]="192.168.122.102" ["node-2"]="192.168.122.103" )
GATEWAY="192.168.122.1"
DNS="8.8.8.8"
VM_PASSWORD="deb"

# --- Очистка ---
cleanup() {
    echo " Очистка..."
    for vm in "${VMS[@]}"; do
        sudo virsh -c qemu:///system destroy "$vm" 2>/dev/null || true
        sudo virsh -c qemu:///system undefine "$vm" --remove-all-storage 2>/dev/null || true
        [ -f "$POOL/$vm.qcow2" ] && sudo rm -f "$POOL/$vm.qcow2"
        [ -f "$CLOUDINIT_DIR/$vm-seed.iso" ] && sudo rm -f "$CLOUDINIT_DIR/$vm-seed.iso"
    done
    [ -f "$POOL/$BASE_QCOW2" ] && sudo rm -f "$POOL/$BASE_QCOW2"
    [ -d "$CLOUDINIT_DIR" ] && sudo rm -rf "$CLOUDINIT_DIR"
    [ -d "$WORKDIR" ] && rm -rf "$WORKDIR"

     # 🗑️ Удалить libvirt-пул  cloudinit
    sudo virsh -c qemu:///system pool-destroy cloudinit 2>/dev/null || true
    sudo virsh -c qemu:///system pool-undefine cloudinit 2>/dev/null || true

    echo " Очистка завершена"
    exit 0
}
[ "$1" == "0" ] && cleanup

# --- Скачать образ ---
echo "Скачивание образа..."
sudo mkdir -p "$POOL"
cd "$POOL"
sudo wget -nc --progress=bar:force "$IMAGE_URL"

# --- Создать диски ---
echo " Создание дисков ВМ..."
for vm in "${VMS[@]}"; do
    sudo qemu-img create -f qcow2 -F qcow2 -b "$POOL/$BASE_QCOW2" "$POOL/$vm.qcow2" 10G
done

# --- Cloud-init ISO ---
echo " Генерация cloud-init ISO..."
mkdir -p "$WORKDIR"
sudo mkdir -p "$CLOUDINIT_DIR"

for vm in "${VMS[@]}"; do
#  Ключевое: явный метка ISO и минимальный user-data
cat > "$WORKDIR/user-data" <<EOF
#cloud-config
datasource_list: [NoCloud]
hostname: $vm
users:
  - default
  - name: deb
    sudo: ALL=(ALL) NOPASSWD:ALL
    groups: sudo
    shell: /bin/bash
chpasswd:
  list: deb:$VM_PASSWORD
  expire: false
ssh_pwauth: true
EOF

cat > "$WORKDIR/meta-data" <<EOF
instance-id: $vm
local-hostname: $vm
EOF

cat > "$WORKDIR/network-config" <<EOF
version: 2
ethernets:
  enp1s0:
    dhcp4: no
    addresses: [${STATIC_IPS[$vm]}/24]
    gateway4: $GATEWAY
    nameservers:
      addresses: [$DNS]
    match:
      driver: virtio_net
EOF


cloud-localds "$WORKDIR/$vm-seed.iso" "$WORKDIR/user-data" "$WORKDIR/meta-data" --network-config="$WORKDIR/network-config"
sudo mv "$WORKDIR/$vm-seed.iso" "$CLOUDINIT_DIR/"
done

# --- Создать ВМ ---
echo " Создание ВМ..."
for vm in "${VMS[@]}"; do
    sudo virt-install \
      --name "$vm" \
      --memory 3000 \
      --vcpus 3 \
      --disk "$POOL/$vm.qcow2",format=qcow2 \
      --disk "$CLOUDINIT_DIR/$vm-seed.iso",device=cdrom \
      --os-variant debian13 \
      --virt-type kvm \
      --graphics none \
      --network network=default,model=virtio \
      --import \
      --noautoconsole \
      --console pty,target_type=virtio
done

rm -rf "$WORKDIR"

echo
echo " Готово!"
echo " Консоль: sudo virsh -c qemu:///system console master"
echo " login: debian / password: $VM_PASSWORD"
echo " Ждите 2-3 минуты после запуска — cloud-init работает"
echo " Выход из консоли: Ctrl+]"


#sudo nmap -sn 192.168.122.0/24
#ssh debian@192.168.122.102
