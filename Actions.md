# 01 - Virtual machine with Rocky Linux
## KVM/libvirt с virt-manager on (Arch linux at host machine)
sudo pacman -Syu
sudo pacman -S qemu-full libvirt virt-manager dnsmasq edk2-ovmf

### run service
sudo systemctl enable --now libvirtd

systemctl status libvirtd

lsmod | grep kvm
    kvm_intel             532480  0
    kvm                  1433600  1 kvm_intel
    irqbypass              16384  1 kvm


### iso 
https://rockylinux.org/download
Rocky Linux 9 - v9.9

### virtual machine
virt-manager

### Machine created
    2 vCPU
    4 GB RAM
    39 GB диск

### Installation of Rocky linux
Key points is
- to choose LVM for harddrive separation (Logical Volume Manager)
- don't create root user
- User Creation and set for it "Make this user administrator"

## First check on (Rocky linux in virtual machine)
```bash
cat /etc/os-release # Rocky 9.9
ip -br a
sudo hostnamectl set-hostname pg-primary
```

## SSH on (Arch linux at host machine)
```bash
ssh-keygen -t ed25519

ssh-copy-id peter@192.168.122.x # use ip of the Rocky linux
```

## No one user with root previledges
1. Restart
2. Taping - Esc, Up, Down
3. On line Rocky linux - e
4. Type in end of the line that starts with linux add rd.break and then Ctrl + x
5. 
mount -o remount,rw /sysroot
chroot /sysroot
usermod -aG wheel peter
passwd -u root
touch /.autorelabel
exit
exit

## Normal way of making current user administrator
```bash
su -
usermod -aG wheel peter
groups peter
exit

newgrp wheel # instead of reconnect to see the changes

sudo whoami # to check
```

## set static IP for the virtual machine on (Arch linux at host machine)
```bash
sudo virsh list --all
sudo virsh domiflist rocky9-a

# MAC address from previous command
sudo virsh net-update default add ip-dhcp-host \
  "<host mac='52:54:00:d6:58:13' name='pg-primary' ip='192.168.122.28'/>" --live --config

cat << 'EOF' > ~/.ssh/config
Host pg-primary
    HostName 192.168.122.28
    User peter
    WarnWeakCrypto no-pq-kex
EOF

chmod 600 ~/.ssh/config

sudo virsh start "rocky9-a"

ssh pg-primary
```


## if on virtual machine have no internet but the host is on Arch linix
```bash
echo 'firewall_backend = "iptables"' | sudo tee -a /etc/libvirt/network.conf

sudo sysctl -w net.ipv4.ip_forward=1

sudo systemctl restart libvirtd
sudo virsh net-destroy default
sudo virsh net-start default

# if Docker is installed on Host machine
sudo iptables -I FORWARD -i virbr0 -j ACCEPT
sudo iptables -I FORWARD -o virbr0 -j ACCEPT
```


## Update and main checkings
```bash
sudo dnf update -y
sudo reboot
timedatectl # Europe/Sofia, "System clock synchronized: yes"
systemctl status chronyd # в Rocky е включен по подразбиране
getenforce # Enforcing
sudo systemctl status firewalld
sudo firewall-cmd --list-all
```

## Hard drives in the virtual machine
1 In current virtual machine > View > Details > right click on left list of devices > Add new hardware
2 Add Hardware > Storage.
    Create a disk image for the virtual machine: 
        10 GiB, 
        Device type Disk device,
        Bus type VirtIO,
        format qcow2 is by default.
3 Make one more disk 5 GB.
4 Start the virtual machine and run lsblk

### Drive 10GB for Postgre data
```bash
# Create volumes
sudo pvcreate /dev/vdb
sudo vgcreate vg_pgdata /dev/vdb
sudo lvcreate -L 8G -n lv_pgdata vg_pgdata
sudo mkfs.xfs /dev/vg_pgdata/lv_pgdata

# Mounting
sudo mkdir -p /var/lib/pgsql
echo '/dev/mapper/vg_pgdata-lv_pgdata  /var/lib/pgsql  xfs  defaults  0 0' | sudo tee -a /etc/fstab
sudo systemctl daemon-reload
sudo mount -a

# Important check if there is an error don't restart!
df -h /var/lib/pgsql
sudo vgs
sudo lvs
lsblk
```

### Drive 5GB for Postgre WAL files
```bash
# Create volumes
sudo pvcreate /dev/vdc
sudo vgcreate vg_pgwal /dev/vdc
sudo lvcreate -L 4G -n lv_pgwal vg_pgwal
sudo mkfs.xfs /dev/vg_pgwal/lv_pgwal

# Mounting
sudo mkdir -p /pgwal
echo '/dev/mapper/vg_pgwal-lv_pgwal  /pgwal  xfs  defaults  0 0' | sudo tee -a /etc/fstab
sudo systemctl daemon-reload
sudo mount -a

# Important check if there is an error don't restart!
df -h /pgwal
lsblk
```

### Last check before restart
```bash
sudo findmnt --verify
# if result is - Success, no errors or warnings detected
sudo reboot
# else fix it first


# After restart check if mounting works properly automatically
df -h /var/lib/pgsql /pgwal

# Expected result
Filesystem                       Size  Used Avail Use% Mounted on
/dev/mapper/vg_pgdata-lv_pgdata  8.0G   89M  7.9G   2% /var/lib/pgsql
/dev/mapper/vg_pgwal-lv_pgwal    4.0G   61M  3.9G   2% /pgwal

```

### Extend Postgre data volumes
```bash
sudo lvextend -L +1G /dev/vg_pgdata/lv_pgdata
sudo xfs_growfs /var/lib/pgsql

# Expected result
Filesystem                       Size  Used Avail Use% Mounted on
/dev/mapper/vg_pgdata-lv_pgdata  9.0G   97M  8.9G   2% /var/lib/pgsql
  VG        #PV #LV #SN Attr   VSize   VFree   
  vg_pgdata   1   1   0 wz--n- <10.00g 1020.00m

```

## Snapshot on (Arch linux at host machine)
```bash
# Turn off the virtual machine and then run these commands
sudo virsh snapshot-create-as rocky9-a clean-01-lab-environment \
  --description "Rocky 9.9, data and WAL disks mounted, static IP, SSH"

sudo virsh snapshot-list rocky9-a # check if exist
```

# 02 - Install Postgre

## Install 
```bash
# Configuration package from official repository for PostgreSQL
sudo dnf install -y https://download.postgresql.org/pub/repos/yum/reporpms/EL-9-x86_64/pgdg-redhat-repo-latest.noarch.rpm

sudo dnf -qy module disable postgresql # disable Rocky version of Postgre

# Turn off other version so it can't change to them
sudo dnf config-manager --disable pgdg14 pgdg15 pgdg16 pgdg17 pgdg19

dnf repolist # show catalog with packages

# Install PostgreSQL
sudo dnf install -y postgresql18-server

# Check
rpm -q postgresql18-server # the installation
id postgres # the user
ls /usr/pgsql-18/bin # postgre programs
systemctl status postgresql-18 # status of postgre
```

# 03 - Cluster initialization

## Preparation
```bash
ls -ldZ /var/lib/pgsql /pgwal # Check

drwxr-xr-x. 2 root     root     system_u:object_r:unlabeled_t:s0      6 Dec 13 19:14 /pgwal
drwx------. 3 postgres postgres system_u:object_r:postgresql_db_t:s0 37 Dec 13 20:37 /var/lib/pgsql

# Information
- The dot . after the permissions (drwxr-xr-x.): 
    Indicates that the directory has an active SELinux security context.
- system_u (User): SELinux user (for system processes and objects).
- object_r (Role): SELinux role (indicates that this is a file or directory).
- postgresql_db_t / unlabeled_t (Type — the most important part): 
    The type determines which process is allowed to access the folder:
	- postgresql_db_t – PostgreSQL has full permissions to read and write here.
	- unlabeled_t – A new disk/folder without a label; 
        SELinux will block PostgreSQL if it tries to write WAL logs inside.
- s0 (Level): Security level (Sensitivity).

# set ownership and rights to postgres user
sudo chown postgres:postgres /var/lib/pgsql /pgwal
sudo chmod 700 /var/lib/pgsql /pgwal

# semanage for SELinux rights
sudo dnf install -y policycoreutils-python-utils

# SELinux to use /pgwal like /var/lib/pgsql (PostgreSQL data)
sudo semanage fcontext -a -e /var/lib/pgsql /pgwal

# Set labels to both two disks
sudo restorecon -Rv /var/lib/pgsql /pgwal

ls -ldZ /var/lib/pgsql /pgwal # Check


drwxr-xr-x. 2 root     root     system_u:object_r:unlabeled_t:s0      6 Dec 13 19:14 /pgwal
drwx------. 3 postgres postgres system_u:object_r:postgresql_db_t:s0 37 Dec 13 20:37 /var/lib/pgsql
# compare
drwx------. 2 postgres postgres system_u:object_r:postgresql_db_t:s0  6 Dec 13 19:14 /pgwal
drwx------. 3 postgres postgres system_u:object_r:postgresql_db_t:s0 37 Dec 13 20:37 /var/lib/pgsql
```

## initdb
```bash
locale -a | grep -i en_US
# expected en_US.utf8

sudo ls -l /var/lib/pgsql /var/lib/pgsql/18

# make cluster
sudo -u postgres /usr/pgsql-18/bin/initdb \
  -D /var/lib/pgsql/18/data \
  --waldir=/pgwal/18 \
  --data-checksums \
  --encoding=UTF8 \
  --locale=en_US.UTF-8 \
  --auth-local=peer \
  --auth-host=scram-sha-256

# Information for the command
    -D: Where the data is located. This is the path that the postgresql-18 service expects by default.
    --waldir: Places the WAL files on a separate disk (/pgwal). A symlink pointing to it remains inside the data directory.
    --data-checksums: Adds checksums to data pages so PostgreSQL can detect disk corruption. It is difficult to enable later, so it is best to set it from the start.
    --encoding and --locale: Character encoding and language/regional rules. These cannot be easily changed later. The WAL segment size remains at the default (16 MB), as there is no reason to change it.
    --auth-local=peer and --auth-host=scram-sha-256: Secure authentication right from the start. Without these, initdb defaults to trust (allowing anyone to log in without a password), which would force us to fix it later in step 04.

sudo ls -l /var/lib/pgsql/18/data/pg_wal

```

