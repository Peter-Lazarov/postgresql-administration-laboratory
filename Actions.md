# 01 - Virtual machine with Rocky Linux
## KVM/libvirt с virt-manager on (Arch linux at host machine) ------------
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

## First check on pg-primary (virtual machine rocky9-a) -------
```bash
cat /etc/os-release # Rocky 9.9
ip -br a
sudo hostnamectl set-hostname pg-primary
```

## SSH on (Arch linux at host machine) ------------
```bash
ssh-keygen -t ed25519

ssh-copy-id peter@192.168.122.x # use ip of the Rocky linux
```

## Normal way of making current user administrator
```bash
su -
usermod -aG wheel peter
groups peter
exit

newgrp wheel # instead of reconnect to see the changes

sudo whoami # to check
```

## set static IP for the virtual machine on (Arch linux at host machine) ------------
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


## Update and main checkings on pg-primary (virtual machine rocky9-a) -------
```bash
sudo dnf update -y
sudo reboot
timedatectl # Europe/Sofia, "System clock synchronized: yes"
systemctl status chronyd # in Rocky is set on by defaut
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
lsblk # to see drive names/letters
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

## Snapshot on (Arch linux at host machine) ------------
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

## Snapshot of the virtual machine on (Arch linux at host machine) ------------
```bash
# On turned off machine
sudo virsh snapshot-create-as rocky9-a clean-03-initdb

# Check
sudo virsh snapshot-list rocky9-a
```


# 04 - Service and network access

## Postgre to start on Rocky linux start
```bash
sudo systemctl enable --now postgresql-18

systemctl status postgresql-18 # Check
```
```text
CGroup: /system.slice/postgresql-18.service
    ├─2056 /usr/pgsql-18/bin/postgres -D /var/lib/pgsql/18/data/
    ├─2057 "postgres: logger "
    ├─2058 "postgres: io worker 0" asynchronious input/output
    ├─2059 "postgres: io worker 2" asynchronious input/output
    ├─2060 "postgres: io worker 1" asynchronious input/output
    ├─2061 "postgres: checkpointer "
    ├─2062 "postgres: background writer "
    ├─2064 "postgres: walwriter "
    ├─2065 "postgres: autovacuum launcher "
    └─2066 "postgres: logical replication launcher "
```
```bash
# By default PostgreSQL is set to listen on port 5432
# so we can see its ip address with this
sudo ss -tlnp | grep 5432
# Or we can see all open ports with 
sudo ss -tlnp

# Log in into Postgre Database as user postgres
sudo -u postgres psql

SELECT version(); # Server version

\l # List with databases

\q # Quit from psql
```
```text
postgres=# SELECT version();
                                                  version                                                  
-----------------------------------------------------------------------------------------------------------
 PostgreSQL 18.7 on x86_64-pc-linux-gnu, compiled by gcc (GCC) 11.5.0 20240719 (Red Hat 11.5.0-17), 64-bit
(1 row)

postgres=# \l
                                                     List of databases
   Name    |  Owner   | Encoding | Locale Provider |   Collate   |    Ctype    | Locale | ICU Rules |   Access privileges   
-----------+----------+----------+-----------------+-------------+-------------+--------+-----------+-----------------------
 postgres  | postgres | UTF8     | libc            | en_US.UTF-8 | en_US.UTF-8 |        |           | 
 template0 | postgres | UTF8     | libc            | en_US.UTF-8 | en_US.UTF-8 |        |           | =c/postgres          +
           |          |          |                 |             |             |        |           | postgres=CTc/postgres
 template1 | postgres | UTF8     | libc            | en_US.UTF-8 | en_US.UTF-8 |        |           | =c/postgres          +
           |          |          |                 |             |             |        |           | postgres=CTc/postgres
(3 rows)

postgres=# \q
```

## Network access
```bash
# Set postgre to listen on static ip of the virtual machine
# This is set into postgresql.auto.conf, not in postgresql.conf
sudo -u postgres psql -c "ALTER SYSTEM SET listen_addresses = 'localhost,192.168.122.28';"

sudo systemctl restart postgresql-18 # restart
sudo ss -tlnp | grep 5432 # Check
```
```text
sudo ss -tlnp | grep 5432 # Check
[sudo] password for peter: 
ALTER SYSTEM
LISTEN 0      200    192.168.122.28:5432      0.0.0.0:*    users:(("postgres",pid=2263,fd=9))
LISTEN 0      200         127.0.0.1:5432      0.0.0.0:*    users:(("postgres",pid=2263,fd=8))
LISTEN 0      200             [::1]:5432         [::]:*    users:(("postgres",pid=2263,fd=7))
[peter@pg-primary ~]$ 
```

## pg_hba.conf - settings who from where and with what method could connect to Postgre
```bash
# Show the active rules (without comments and empty lines)
sudo grep -vE '^\s*(#|$)' /var/lib/pgsql/18/data/pg_hba.conf

# Allow password login (scram-sha-256) from the lab subnet only
echo "host    all    all    192.168.122.0/24    scram-sha-256" | sudo -u postgres tee -a /var/lib/pgsql/18/data/pg_hba.conf

# Reload the config (reload is enough for pg_hba.conf, no restart needed)
sudo systemctl reload postgresql-18

# Check that PostgreSQL parsed the file without errors (the error column must be empty)
sudo -u postgres psql -c "SELECT line_number, type, database, user_name, address, auth_method, error FROM pg_hba_file_rules;"
```
```text
[peter@pg-primary ~]$ sudo grep -vE '^\s*(#|$)' /var/lib/pgsql/18/data/pg_hba.conf
local   all             all                                     peer
host    all             all             127.0.0.1/32            scram-sha-256
host    all             all             ::1/128                 scram-sha-256
local   replication     all                                     peer
host    replication     all             127.0.0.1/32            scram-sha-256
host    replication     all             ::1/128                 scram-sha-256
[peter@pg-primary ~]$ echo "host    all    all    192.168.122.0/24    scram-sha-256" | sudo -u postgres tee -a /var/lib/pgsql/18/data/pg_hba.conf
host    all    all    192.168.122.0/24    scram-sha-256
[peter@pg-primary ~]$ sudo systemctl reload postgresql-18
[peter@pg-primary ~]$ sudo -u postgres psql -c "SELECT line_number, type, database, user_name, address, auth_method, error FROM pg_hba_file_rules;"
 line_number | type  |   database    | user_name |    address    |  auth_method  | error 
-------------+-------+---------------+-----------+---------------+---------------+-------
         113 | local | {all}         | {all}     |               | peer          | 
         115 | host  | {all}         | {all}     | 127.0.0.1     | scram-sha-256 | 
         117 | host  | {all}         | {all}     | ::1           | scram-sha-256 | 
         120 | local | {replication} | {all}     |               | peer          | 
         121 | host  | {replication} | {all}     | 127.0.0.1     | scram-sha-256 | 
         122 | host  | {replication} | {all}     | ::1           | scram-sha-256 | 
         123 | host  | {all}         | {all}     | 192.168.122.0 | scram-sha-256 | 
(7 rows)
```

## firewalld
```bash
# Show the current firewall state (active zone, allowed services and ports)
sudo firewall-cmd --list-all

# Open the PostgreSQL port (5432) permanently using the predefined "postgresql" service
sudo firewall-cmd --permanent --add-service=postgresql

# Apply the permanent rules to the running firewall
sudo firewall-cmd --reload

# Check that "postgresql" now appears in the services list
sudo firewall-cmd --list-services
```
```text
[peter@pg-primary ~]$ sudo firewall-cmd --list-all
public (active)
  target: default
  icmp-block-inversion: no
  interfaces: enp1s0
  sources: 
  services: cockpit dhcpv6-client ssh
  ports: 
  protocols: 
  forward: yes
  masquerade: no
  forward-ports: 
  source-ports: 
  icmp-blocks: 
  rich rules: 
[peter@pg-primary ~]$ sudo firewall-cmd --permanent --add-service=postgresql
success
[peter@pg-primary ~]$ sudo firewall-cmd --reload
success
[peter@pg-primary ~]$ sudo firewall-cmd --list-services
cockpit dhcpv6-client postgresql ssh
[peter@pg-primary ~]$ 

```


## Test connection from the host 
### on pg-primary (virtual machine rocky9-a) -------
```bash
# Create an admin role for the laboratory
sudo -u postgres psql -c "CREATE ROLE manager WITH LOGIN SUPERUSER;"

# Set its password interactively (the password stays out of shell history and server logs)
sudo -u postgres psql -c "\password manager"
```

### on (Arch linux at host machine) ------------
```bash
sudo pacman -S postgresql-libs
psql --version # Check that the psql client is installed

# Connect from the host to the VM over the network
psql -h 192.168.122.28 -U manager -d postgres

SELECT inet_server_addr(), inet_client_addr();
\q

```

## Snapshot
```bash
sudo virsh snapshot-create-as rocky9-a clean-04-network-access

sudo virsh snapshot-list rocky9-a # Check
```


# 05 - Data directory internals

## Postgre Files
```bash
# List the content of the data directory
sudo ls -l /var/lib/pgsql/18/data

# Show the major version of this cluster
sudo cat /var/lib/pgsql/18/data/PG_VERSION

# Show how much space the databases (base) and the shared tables (global) take
sudo du -sh /var/lib/pgsql/18/data/base /var/lib/pgsql/18/data/global

# Show the control file: cluster state, last checkpoint, WAL position, checksums
sudo -u postgres /usr/pgsql-18/bin/pg_controldata /var/lib/pgsql/18/data
```
```text
[peter@pg-primary ~]$ sudo ls -l /var/lib/pgsql/18/data
total 68
drwx------. 5 postgres postgres    33 Dec 13 22:32 base
-rw-------. 1 postgres postgres    30 Dec 14 14:36 current_logfiles
drwx------. 2 postgres postgres  4096 Dec 14 14:37 global
drwx------. 2 postgres postgres    32 Dec 14 10:21 log
drwx------. 2 postgres postgres     6 Dec 13 22:32 pg_commit_ts
drwx------. 2 postgres postgres     6 Dec 13 22:32 pg_dynshmem
-rw-------. 1 postgres postgres  5565 Dec 14 11:07 pg_hba.conf
-rw-------. 1 postgres postgres  2681 Dec 13 22:32 pg_ident.conf
drwx------. 4 postgres postgres    68 Dec 14 14:41 pg_logical
drwx------. 4 postgres postgres    36 Dec 13 22:32 pg_multixact
drwx------. 2 postgres postgres     6 Dec 13 22:32 pg_notify
drwx------. 2 postgres postgres     6 Dec 13 22:32 pg_replslot
drwx------. 2 postgres postgres     6 Dec 13 22:32 pg_serial
drwx------. 2 postgres postgres     6 Dec 13 22:32 pg_snapshots
drwx------. 2 postgres postgres     6 Dec 14 14:36 pg_stat
drwx------. 2 postgres postgres     6 Dec 13 22:32 pg_stat_tmp
drwx------. 2 postgres postgres    18 Dec 13 22:32 pg_subtrans
drwx------. 2 postgres postgres     6 Dec 13 22:32 pg_tblspc
drwx------. 2 postgres postgres     6 Dec 13 22:32 pg_twophase
-rw-------. 1 postgres postgres     3 Dec 13 22:32 PG_VERSION
lrwxrwxrwx. 1 postgres postgres     9 Dec 13 22:32 pg_wal -> /pgwal/18
drwx------. 2 postgres postgres    18 Dec 13 22:32 pg_xact
-rw-------. 1 postgres postgres   134 Dec 14 11:04 postgresql.auto.conf
-rw-------. 1 postgres postgres 32689 Dec 13 22:32 postgresql.conf
-rw-------. 1 postgres postgres    58 Dec 14 14:36 postmaster.opts
-rw-------. 1 postgres postgres    98 Dec 14 14:36 postmaster.pid

[peter@pg-primary ~]$ sudo -u postgres /usr/pgsql-18/bin/pg_controldata /var/lib/pgsql/18/data
pg_control version number:            1800
Catalog version number:               202506291
Database system identifier:           7718889155867970541
Database cluster state:               in production
pg_control last modified:             Mon 14 Dec 2026 02:41:42 PM EET
Latest checkpoint location:           0/181CDF0
Latest checkpoint's REDO location:    0/181CD98
Latest checkpoint's REDO WAL file:    000000010000000000000001
Latest checkpoint's TimeLineID:       1
Latest checkpoint's PrevTimeLineID:   1
Latest checkpoint's full_page_writes: on
Latest checkpoint's NextXID:          0:768
Latest checkpoint's NextOID:          16391
Latest checkpoint's NextMultiXactId:  1
Latest checkpoint's NextMultiOffset:  0
Latest checkpoint's oldestXID:        744
Latest checkpoint's oldestXID's DB:   1
Latest checkpoint's oldestActiveXID:  768
Latest checkpoint's oldestMultiXid:   1
Latest checkpoint's oldestMulti's DB: 1
Latest checkpoint's oldestCommitTsXid:0
Latest checkpoint's newestCommitTsXid:0
Time of latest checkpoint:            Mon 14 Dec 2026 02:41:42 PM EET
Fake LSN counter for unlogged rels:   0/3E8
Minimum recovery ending location:     0/0
Min recovery ending loc's timeline:   0
Backup start location:                0/0
Backup end location:                  0/0
End-of-backup record required:        no
wal_level setting:                    replica
wal_log_hints setting:                off
max_connections setting:              100
max_worker_processes setting:         8
max_wal_senders setting:              10
max_prepared_xacts setting:           0
max_locks_per_xact setting:           64
track_commit_timestamp setting:       off
Maximum data alignment:               8
Database block size:                  8192
Blocks per segment of large relation: 131072
WAL block size:                       8192
Bytes per WAL segment:                16777216
Maximum length of identifiers:        64
Maximum columns in an index:          32
Maximum size of a TOAST chunk:        1996
Size of a large-object chunk:         2048
Date/time type storage:               64-bit integers
Float8 argument passing:              by value
Data page checksum version:           1
Default char data signedness:         signed
Mock authentication nonce:            700e113001c6faaac5d1aea4afe4f521d0c5e5ce68e7c5a581b07a66e8a0226c
[peter@pg-primary ~]$ 

            Latest checkpoint's REDO location: (0/181CD98)             Latest checkpoint location: 0/181CDF0 
WAL---------*----------------------------------------------------------*--------------------------------------------
                Transaction happening during the checkpoint                 Transaction happening after the checkpoint
                (MUST BE REDONE)                                                    (MUST BE REDONE)
                
```
```text
The Directory:
- base/ contains the databases (one folder per database OID)
- global/ holds cluster-wide shared tables.
- pg_wal is a symlink pointing to /pgwal/18, confirming that the WAL is indeed located on the second disk.
- PG_VERSION is 3 bytes (18\n).
- postmaster.pid contains the PID of the main process and indicates that the server is running.
- postgresql.auto.conf is from 11:04: this is where listen_addresses is saved after we set it with ALTER SYSTEM. pg_hba.conf is from 11:07, when we added the authentication rule.
pg_controldata:
- in production and Data page checksum version: 1 confirm that the cluster is running and data checksums are enabled.
- Database block size: 8192 is the page size (8 KB), and Bytes per WAL segment: 16777216 equals 16 MB per WAL file.
- Latest checkpoint's REDO WAL file: 000000010000000000000001 is the name of the first WAL segment: 00000001 is the timeline, and the rest is the segment number.
- wal_level: replica is the default value, which is sufficient for archiving and replication that we will set up later.

```

## Table
```bash
# Open psql as the postgres user
sudo -u postgres psql

-- Create a separate laboratory database and connect to it
CREATE DATABASE laboratory;
\c laboratory

-- Create a table with 1000 rows
CREATE TABLE test (id int, name text);
INSERT INTO test SELECT g, 'row ' || g FROM generate_series(1, 1000) AS g;

-- Show where the table file is (path relative to the data directory) and its size in bytes
SELECT pg_relation_filepath('test'), pg_relation_size('test');

\q

```
```text
[peter@pg-primary ~]$ sudo ls -l /var/lib/pgsql/18/data/base
total 48
drwx------. 2 postgres postgres 8192 Dec 14 14:37 1
drwx------. 2 postgres postgres 8192 Dec 14 14:52 16391
drwx------. 2 postgres postgres 8192 Dec 13 22:32 4
drwx------. 2 postgres postgres 8192 Dec 14 14:37 5
[peter@pg-primary ~]$ sudo ls -l /var/lib/pgsql/18/data/base/16391/16392
-rw-------. 1 postgres postgres 49152 Dec 14 14:52 /var/lib/pgsql/18/data/base/16391/16392
[peter@pg-primary ~]$ 
```
```text
- base/16391/16392 is the path to the table: 
    16391 is the folder for the laboratory database,
     and 16392 is the file for the test table.
- The size 49152 is exactly 6 × 8192, meaning 1,000 rows take up 6 pages of 8 KB each. 
    The file always grows in full pages.
- The folders in base/ are the databases: 
    1 is template1, 
    4 is template0, 
    5 is postgres. 
    Verify this with SELECT oid, datname FROM pg_database;.
```

## WAL Files
```bash
# WAL files location (each file is 16 MB)
sudo ls -l /pgwal/18

# Show the current WAL position and the name of the file that contains it
sudo -u postgres psql -c "SELECT pg_current_wal_lsn(), pg_walfile_name(pg_current_wal_lsn());"

# Show only the last 5 heap records (the inserted rows) from the WAL file
sudo -u postgres /usr/pgsql-18/bin/pg_waldump -p /pgwal/18 -r Heap 000000010000000000000001 | tail -5
```
```text
[peter@pg-primary ~]$ sudo ls -l /pgwal/18
total 32768
-rw-------. 1 postgres postgres 16777216 Dec 14 14:58 000000010000000000000001
-rw-------. 1 postgres postgres 16777216 Dec 14 14:58 000000010000000000000002
drwx------. 2 postgres postgres        6 Dec 13 22:32 archive_status
drwx------. 2 postgres postgres        6 Dec 13 22:32 summaries
[peter@pg-primary ~]$ sudo -u postgres psql -c "SELECT pg_current_wal_lsn(), pg_walfile_name(pg_current_wal_lsn());"
 pg_current_wal_lsn |     pg_walfile_name      
--------------------+--------------------------
 0/1CB4C58          | 000000010000000000000001
(1 row)

[peter@pg-primary ~]$ sudo -u postgres /usr/pgsql-18/bin/pg_waldump -p /pgwal/18 -r Heap 000000010000000000000001 | tail -5
pg_waldump: error: error in WAL record at 0/1CB4C20: invalid record length at 0/1CB4C58: expected at least 24, got 0
rmgr: Heap        len (rec/tot):     67/    67, tx:        770, lsn: 0/01CB3FE8, prev 0/01CB3FA0, desc: INSERT off: 74, flags: 0x00, blkref #0: rel 1663/16391/16392 blk 5
rmgr: Heap        len (rec/tot):     68/    68, tx:        770, lsn: 0/01CB4048, prev 0/01CB3FE8, desc: INSERT off: 75, flags: 0x00, blkref #0: rel 1663/16391/16392 blk 5
rmgr: Heap        len (rec/tot):    603/   603, tx:        771, lsn: 0/01CB40F0, prev 0/01CB40B8, desc: INSERT off: 1, flags: 0x01, blkref #0: rel 1663/16391/2619 blk 0, blkref #1: rel 1663/16391/2619 fork vm blk 0
rmgr: Heap        len (rec/tot):   1403/  1403, tx:        771, lsn: 0/01CB4390, prev 0/01CB4350, desc: INSERT off: 2, flags: 0x00, blkref #0: rel 1663/16391/2619 blk 0
rmgr: Heap        len (rec/tot):    258/   258, tx:        771, lsn: 0/01CB4950, prev 0/01CB4910, desc: INPLACE off: 5; inval msgs: catcache 57 catcache 56 relcache 16392, blkref #0: rel 1663/16391/1259 blk 0
[peter@pg-primary ~]$ 


- Two WAL files of 16 MB each. ...01 is the current one, 
    while ...02 is pre-allocated to prevent delays when the first one fills up. 
    summaries/ is a new folder (introduced in version 17) used for incremental backups.
- The error at the end of pg_waldump is expected behavior. 
    The file is 16 MB, while only the beginning has been written to. 
    The error occurs right at position 0/1CB4C58, 
    which matches pg_current_wal_lsn() from the second command—marking 
    the end of the recorded WAL data.
- The INSERT records are our rows. rel 1663/16391/16392 
    represents the tablespace/database/file, 
    matching base/16391/16392 from earlier. 
    blk 5 is the sixth page (zero-indexed), 
    which is the last of the 6 pages we saw previously. 
    off: 74 and 
    off: 75 are the row offsets within that page. 
    Transaction 770 is our 1,000-row INSERT.
    Transaction 771 is not ours. 
    It writes to rel .../2619 and .../1259, which are the system catalogs pg_statistic and pg_class. This is most likely autovacuum, which analyzed the table after the insert and updated its statistics (relcache 16392 refers to our table).

```

## One single change - tracked
```bash
# Remember the WAL position before the change
START=$(sudo -u postgres psql -Atc "SELECT pg_current_wal_lsn();")

# Make one change
sudo -u postgres psql -d laboratory -c "INSERT INTO test VALUES (1001, 'row 1001');"

# Remember the WAL position after the change
END=$(sudo -u postgres psql -Atc "SELECT pg_current_wal_lsn();")
echo $START $END

# Show every WAL record written between the two positions (no filter this time)
sudo -u postgres /usr/pgsql-18/bin/pg_waldump -p /pgwal/18 -s $START -e $END 000000010000000000000001

# Checkpoint
# Force a checkpoint: changed pages are written from shared buffers to the data files
sudo -u postgres psql -c "CHECKPOINT;"

# Compare with the earlier pg_controldata output: new checkpoint location and time
sudo -u postgres /usr/pgsql-18/bin/pg_controldata /var/lib/pgsql/18/data | grep -E "Latest checkpoint(location|.s REDO location)|Time of latest checkpoint"
```

```text
[peter@pg-primary ~]$ START=$(sudo -u postgres psql -Atc "SELECT pg_current_wal_lsn();")
[sudo] password for peter: 
[peter@pg-primary ~]$ sudo -u postgres psql -d laboratory -c "INSERT INTO test VALUES (1001, 'row 1001');"
INSERT 0 1
[peter@pg-primary ~]$ END=$(sudo -u postgres psql -Atc "SELECT pg_current_wal_lsn();")
echo $START $END
0/1CB4C58 0/1CB5A18
[peter@pg-primary ~]$ sudo -u postgres /usr/pgsql-18/bin/pg_waldump -p /pgwal/18 -s $START -e $END 000000010000000000000001
rmgr: Heap        len (rec/tot):     54/  3422, tx:        772, lsn: 0/01CB4C58, prev 0/01CB4C20, desc: INSERT off: 76, flags: 0x00, blkref #0: rel 1663/16391/16392 blk 5 FPW
rmgr: Transaction len (rec/tot):     34/    34, tx:        772, lsn: 0/01CB59B8, prev 0/01CB4C58, desc: COMMIT 2026-12-14 15:58:53.813329 EET
rmgr: Standby     len (rec/tot):     50/    50, tx:          0, lsn: 0/01CB59E0, prev 0/01CB59B8, desc: RUNNING_XACTS nextXid 773 latestCompletedXid 772 oldestRunningXid 773
[peter@pg-primary ~]$ sudo -u postgres psql -c "CHECKPOINT;"
CHECKPOINT
[peter@pg-primary ~]$ sudo -u postgres /usr/pgsql-18/bin/pg_controldata /var/lib/pgsql/18/data | grep -E "Latest checkpoint(location|.s REDO location)|Time of latest checkpoint"
Latest checkpoint's REDO location:    0/1CB5A18
Time of latest checkpoint:            Mon 14 Dec 2026 04:01:28 PM EET


- The first record is a Heap INSERT at 0/1CB4C58, right at the START position, followed by COMMIT (transaction 772). This is the row with id 1001.
- The FPW flag and the size 3422 are the most interesting part. 
    A single small row wrote almost the entire page into the WAL (rec 54 bytes, total 3422). 
    This is a full page write: 
        the first modification to a page after a checkpoint writes its entire image. 
        This protects against torn pages, as PostgreSQL writes in 8 KB blocks while the disk does not guarantee atomic writes of the whole page at once. This mode is enabled (full_page_writes: on from pg_controldata).
        The page had previously been flushed to disk by an automatic checkpoint, which is why it was written in full again during our INSERT.
- RUNNING_XACTS is not ours. This is a periodic record of active transactions logged automatically by the server, which is why END appears after it.
- Checkpoint: The previous one was at 0/181CDF0 (14:41), and the new one is at 0/1CB5A70 (16:01), immediately after the end of our records. The checkpoint itself is a WAL record, which is why its position is slightly past END.

```

## Shared buffers, WAL buffers
```bash
# The table file after the checkpoint: same size (the new row fits in the last page), newer modification time
sudo ls -l --time-style=full-iso /var/lib/pgsql/18/data/base/16391/16392

# The settings behind this: buffers in memory, checkpoint frequency, WAL size limit
sudo -u postgres psql -c "SELECT name, setting, unit FROM pg_settings WHERE name IN ('shared_buffers','wal_buffers','checkpoint_timeout','max_wal_size','full_page_writes');"
```

## Snapshot on (Arch linux at host machine) ------------
```bash
# Turn off the virtual machine and then run these commands
sudo virsh snapshot-create-as rocky9-a clean-05-internals \
  --description "Rocky 9.9, 05 - Data directory internals"

sudo virsh snapshot-list rocky9-a # check if exist
```


# 06 - Roles and databases
## Information
```bash
Cluster (one PostgreSQL server, port 5432)
├── Roles (for whole cluster, writes in global/): postgres, manager, ...
├── Base: postgres
├── Base: laboratory
│   └── Schema: public
│       └── Table: test
└── Base: shop
    └── Schema: public

- Owner role: Owns only the specific tables and performs schema changes (during new version deployments/migrations).
- Application role: Reads and writes data, but cannot drop or alter tables.
- Read-only (reporting) role: Only reads data. Used by analysts and reporting tools.
- Administrative role (like your manager): Reserved strictly for DBAs and is never granted to applications.
    controls the entire PostgreSQL server cluster.

```

## Roles

```bash
# Open psql as the postgres user
sudo -u postgres psql
```
```sql
-- Group role that will own the database and its tables (cannot log in)
CREATE ROLE shop_owner NOLOGIN;

-- Application role (can log in, read/write rights come in the next step)
CREATE ROLE shop_app LOGIN;

-- Reporting role (can log in, read-only rights come in the next step)
CREATE ROLE shop_readonly LOGIN;

-- Create the database, owned by shop_owner
CREATE DATABASE shop OWNER shop_owner;

-- Set the passwords at an interactive prompt (kept out of history and logs)
\password shop_app
\password shop_readonly

-- List roles and databases to check the result
\du
\l

-- Table 2
-- Connect to the shop database
\c shop

-- Act as the owner role for the next commands
SET ROLE shop_owner;

-- Create a table and two rows, owned by shop_owner
CREATE TABLE products (id serial PRIMARY KEY, name text, price numeric);
INSERT INTO products (name, price) VALUES ('Coffee', 5.50), ('Tea', 3.20);

-- Go back to the postgres role
RESET ROLE;

-- Allow both roles to connect and to see the objects in the public schema
GRANT CONNECT ON DATABASE shop TO shop_app, shop_readonly;
GRANT USAGE ON SCHEMA public TO shop_app, shop_readonly;

-- The application can read and change rows (but not drop or alter the table)
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO shop_app;

-- The application also needs the sequence behind the serial id, otherwise INSERT fails
GRANT USAGE ON ALL SEQUENCES IN SCHEMA public TO shop_app;

-- The reporting role can only read
GRANT SELECT ON ALL TABLES IN SCHEMA public TO shop_readonly;

-- Show the table privileges to check the result
\dp products

-- In the Access privileges column, you'll see short codes: r (read), a (add), w (write), and d (delete)
```

## Test the roles on (Arch linux at host machine) ------------
```bash
psql -h 192.168.122.28 -U shop_app -d shop # Connect as the application role
```
```sql
-- Should work: read, add and change rows
SELECT * FROM products;
INSERT INTO products (name, price) VALUES ('Milk', 2.10);
UPDATE products SET price = 6.00 WHERE name = 'Coffee';

-- Should FAIL: the application is not the owner of the table
DROP TABLE products;

-- Should FAIL: the application cannot create new tables in the public schema
CREATE TABLE extra (id int);

\q
```

```bash
psql -h 192.168.122.28 -U shop_readonly -d shop # Connect as the reporting role
```
```sql
-- Should work: read only
SELECT * FROM products;

-- Should FAIL: no right to add rows
INSERT INTO products (name, price) VALUES ('Juice', 4.00);

\q
```


## Roles lowering right at pg_hba.conf
```bash
# Add a rule: the shop roles may enter only the shop database
echo "host    shop    shop_app,shop_readonly    192.168.122.0/24    scram-sha-256" | sudo -u postgres tee -a /var/lib/pgsql/18/data/pg_hba.conf

# Add a rule: the admin role manager may enter any database
echo "host    all     manager                   192.168.122.0/24    scram-sha-256" | sudo -u postgres tee -a /var/lib/pgsql/18/data/pg_hba.conf

# Remove the old broad rule (all databases, all roles)
sudo -u postgres sed -i -E '/^host\s+all\s+all\s+192\.168\.122\.0\/24\s+scram-sha-256$/d' /var/lib/pgsql/18/data/pg_hba.conf

# Reload the configuration
sudo systemctl reload postgresql-18

# Check the rules for the lab subnet (the error column must be empty)
sudo -u postgres psql -c "SELECT line_number, database, user_name, address, auth_method, error FROM pg_hba_file_rules WHERE address LIKE '192.168%';"
```

### on (Arch linux at host machine) ------------
```bash
# Should work: shop_app enters its own database
psql -h 192.168.122.28 -U shop_app -d shop -c "SELECT count(*) FROM products;"

# Should FAIL: shop_app is not allowed to enter any other database
psql -h 192.168.122.28 -U shop_app -d postgres
```

```text
[peter@pg-primary ~]$ sudo -u postgres psql -c "SELECT line_number, database, user_name, address, auth_method, error FROM pg_hba_file_rules WHERE address LIKE '192.168%';"
 line_number | database |        user_name         |    address    |  auth_method  | error 
-------------+----------+--------------------------+---------------+---------------+-------
         123 | {shop}   | {shop_app,shop_readonly} | 192.168.122.0 | scram-sha-256 | 
         124 | {all}    | {manager}                | 192.168.122.0 | scram-sha-256 | 
(2 rows)

```

## Schemas
```bash
# Open psql in the shop database as postgres
sudo -u postgres psql -d shop
```

```sql
-- Create a schema and a table in it, owned by shop_owner
SET ROLE shop_owner;
CREATE SCHEMA sales;
CREATE TABLE sales.orders (id serial PRIMARY KEY, product_id int, qty int);
RESET ROLE;

-- Give the application access to the new schema; the read-only role gets nothing here
GRANT USAGE ON SCHEMA sales TO shop_app;
GRANT SELECT, INSERT ON sales.orders TO shop_app;
GRANT USAGE ON SEQUENCE sales.orders_id_seq TO shop_app;

-- List the schemas and the table privileges
\dn
\dp sales.orders
\q

```
### on (Arch linux at host machine) ------------
```bash
# Should work: the application can add and read orders
psql -h 192.168.122.28 -U shop_app -d shop -c "INSERT INTO sales.orders (product_id, qty) VALUES (1, 2);"

# Should FAIL: the read-only role has no access to the sales schema
psql -h 192.168.122.28 -U shop_readonly -d shop -c "SELECT * FROM sales.orders;"

# Snapshot
sudo virsh snapshot-create-as rocky9-a clean-06-roles

```

# 07 - Backup and restore
```bash
## Two Types of Backups

Since WAL (Write-Ahead Log) is shared across the entire cluster, there are two main types of backups:

1. Logical (`pg_dump`)
   - What it copies: The contents of a single database as SQL commands and data.
   - Best suited for: Small databases, migrating to a different version or server, restoring a single database or table, and taking backups before risky changes.
   - Restore speed: Slower (re-executes everything from scratch).

2. Physical (`pg_basebackup` / WAL + Archive)
   - What it copies: The files of the entire cluster (all databases, roles, and configurations).
   - Best suited for: Large databases, fast full restores, PITR (Point-in-Time Recovery), and replication.
   - Restore speed: Fast (copies raw files directly).
   - Production setup: Typically combined with a nightly physical backup (using tools like `pgBackRest`) plus WAL archiving for point-in-time recovery.

> The Golden Rule: A backup that hasn't been tested with a restore is not a backup. Always test restoring at every step.
```


## Logical backup on (Arch linux at host machine) ------------

```bash
# Create a folder for backups (outside the git repository)
mkdir -p ~/pg-backups

# Dump the shop database over the network in custom format (compressed, supports selective restore)
pg_dump -h 192.168.122.28 -U manager -d shop -Fc -f ~/pg-backups/shop_$(date +%F).dump

# Check that the file exists and see its size
ls -lh ~/pg-backups

# List what is inside the dump (tables, sequences, data, permissions)
pg_restore --list ~/pg-backups/shop_$(date +%F).dump
```

## Logical restore on (Arch linux at host machine) ------------
```bash
# Create an empty database for the test restore
psql -h 192.168.122.28 -U manager -d postgres -c "CREATE DATABASE shop_restore;"

# Restore the dump into it (tables, data, sequences, permissions)
pg_restore -h 192.168.122.28 -U manager -d shop_restore ~/pg-backups/shop_$(date +%F).dump

# Count rows in the original database
psql -h 192.168.122.28 -U manager -d shop -c "SELECT (SELECT count(*) FROM products) AS products, (SELECT count(*) FROM sales.orders) AS orders;"

# Count rows in the restored database (the numbers must be identical)
psql -h 192.168.122.28 -U manager -d shop_restore -c "SELECT (SELECT count(*) FROM products) AS products, (SELECT count(*) FROM sales.orders) AS orders;"
```

## Logical backup for the roles on (Arch linux at host machine) ------------
```bash
# Dump only the roles and tablespaces of the whole cluster (no databases)
pg_dumpall -h 192.168.122.28 -U manager --globals-only -f ~/pg-backups/globals_$(date +%F).sql

# The file contains password hashes, so only you may read it
chmod 600 ~/pg-backups/globals_$(date +%F).sql

# Show the role definitions inside (without the hashes)
grep -E "^(CREATE|ALTER) ROLE" ~/pg-backups/globals_$(date +%F).sql | cut -c1-90
```

## Simulate the accident: somebody drops the orders table

```bash
psql -h 192.168.122.28 -U manager -d shop -c "DROP TABLE sales.orders;"

# Confirm it is gone (expect: relation "sales.orders" does not exist)
psql -h 192.168.122.28 -U manager -d shop -c "SELECT * FROM sales.orders;"

# Restore only the sales schema objects from the backup (table, sequence, data, permissions)
pg_restore -h 192.168.122.28 -U manager -d shop -n sales ~/pg-backups/shop_$(date +%F).dump

# Check that the data is back
psql -h 192.168.122.28 -U manager -d shop -c "SELECT * FROM sales.orders;"

# Check that the permissions are back too (shop_app should have "ar")
psql -h 192.168.122.28 -U manager -d shop -c "\dp sales.orders"
```

## Preparation before physical backup on pg-primary (virtual machine rocky9-a) -------
```bash
# Create a dedicated backup role (can log in and take physical backups, nothing else)
sudo -u postgres psql -c "CREATE ROLE backup_user WITH LOGIN REPLICATION;"

# Set its password at an interactive prompt
sudo -u postgres psql -c "\password backup_user"

# Allow replication connections for this role from the lab subnet only
echo "host    replication    backup_user    192.168.122.0/24    scram-sha-256" | sudo -u postgres tee -a /var/lib/pgsql/18/data/pg_hba.conf

# Reload the configuration
sudo systemctl reload postgresql-18

# Check the rules for the lab subnet (the error column must be empty)
sudo -u postgres psql -c "SELECT line_number, database, user_name, address, error FROM pg_hba_file_rules WHERE address LIKE '192.168%';"
```

## Physical backup with pg_basebackup on (Arch linux at host machine) ------------
```bash
# Take a physical backup of the whole cluster: tar format (-Ft), compressed (-z), WAL streamed during the backup (-Xs), with progress (-P)
pg_basebackup -h 192.168.122.28 -U backup_user -D ~/pg-backups/base_$(date +%F) -Ft -z -Xs -P

# List the files of the backup and their sizes
ls -lh ~/pg-backups/base_$(date +%F)

# Verify the backup against its manifest (checks that every file is present and has the right checksum)
pg_verifybackup -n ~/pg-backups/base_$(date +%F)
```

## Snapshot
```bash
sudo virsh snapshot-create-as rocky9-a clean-07-backups
```

# 08 - WAL archiving and PITR
```text
                                                                    WAL constant archive
----*--------------------------------------------*-*--------------------------------------- time
    10:28 - base backup                          |  11:20 - Drop Table shop
                                                 11:19 - Recovery target time (Point in time)


pg-primarty                                   /srv/pg-archive/wal
on pg-primary (virtual machine rocky9-a) -------           on (Arch linux at host machine) ------------
*---------------------------------------------*

```

## Setting SSH server on (Arch linux at host machine) ------------
```bash
# Install openshh
sudo pacman -S --needed openssh

# User for receiving WAL files only
sudo useradd -m -s /bin/bash pgarchive
sudo passwd -l pgarchive

# Folder for the WAL Archive
sudo mkdir -p /srv/pg-archive/wal
# Make pgarchive user owner of folder
sudo chown pgarchive:pgarchive /srv/pg-archive/wal
sudo chmod 750 /srv/pg-archive/wal
# Give permissions of peter to read this folder
sudo usermod -aG pgarchive peter

# Configuration file for ssh
# Accept connection only from virtual network 192.168.122.1
# Allow only user pgarchive
sudo tee /etc/ssh/sshd_config.d/99-pgarchive.conf <<'EOF'
ListenAddress 192.168.122.1
PasswordAuthentication no
AllowUsers pgarchive
EOF

sudo ssh-keygen -A
sudo sshd -t # Check the configuration for errors (no output means it is fine)
sudo systemctl start sshd # Start the SSH server for this session only (start, not enable: it will not return after a reboot)
sudo ss -tlnp | grep ':22' # Check that it listens only on 192.168.122.1

```

## generate SSH key for Postgre on pg-primary (virtual machine rocky9-a) -------
```bash
# SSH folder for the postgres user (its home is /var/lib/pgsql, on the data disk)
sudo -u postgres mkdir -p -m 700 /var/lib/pgsql/.ssh

# Key pair without a passphrase, because the server uses it unattended
sudo -u postgres ssh-keygen -t ed25519 -N "" -C "postgres@pg-primary" -f /var/lib/pgsql/.ssh/id_ed25519

# Show the public key (copy the whole line)
sudo cat /var/lib/pgsql/.ssh/id_ed25519.pub
```

## Public key add on (Arch linux at host machine) ------------
```bash
# Allow this key for pgarchive; "restrict" disables everything but file transfer, "from" allows only the VM address
sudo -u pgarchive mkdir -m 700 /home/pgarchive/.ssh
echo 'restrict,from="192.168.122.28" PASTE_KEY_HERE' | sudo -u pgarchive tee /home/pgarchive/.ssh/authorized_keys
sudo -u pgarchive chmod 600 /home/pgarchive/.ssh/authorized_keys
```

## Test the SSH connection on pg-primary (virtual machine rocky9-a) -------
```bash
# First connection: remembers the fingerprint of the Arch host (accept-new), then prints a message
sudo -u postgres ssh -o StrictHostKeyChecking=accept-new pgarchive@192.168.122.1 'echo connection ok; hostname'

# Copy a test file into the archive folder
sudo -u postgres scp -q /etc/hostname pgarchive@192.168.122.1:/srv/pg-archive/wal/test-file
```

### Test if the file exist on (Arch linux at host machine) ------------
```bash
# The test file must be there
sudo ls -la /srv/pg-archive/wal

# Remove the test file
sudo -u pgarchive rm /srv/pg-archive/wal/test-file
```

## Activate the WAL archiving in Postgre on pg-primary (virtual machine rocky9-a) -------
```bash
# Open psql as the postgres user
sudo -u postgres psql
```

```sql
-- Turn archiving on (this setting needs a restart)
ALTER SYSTEM SET archive_mode = 'on';

-- The command PostgreSQL runs for every finished WAL file: 
-- %p is the file path, 
-- %f is the file name
-- First check that the file is not already in the archive (never overwrite), then copy it
ALTER SYSTEM SET archive_command = 'ssh -o BatchMode=yes pgarchive@192.168.122.1 "test ! -f /srv/pg-archive/wal/%f" && scp -q -o BatchMode=yes %p pgarchive@192.168.122.1:/srv/pg-archive/wal/%f';

\q
```

## Database restart and forced test for archiving on pg-primary (virtual machine rocky9-a) -------
```bash
# Restart the service so archive_mode takes effect
sudo systemctl restart postgresql-18

# Check that archiving is on
sudo -u postgres psql -c "SHOW archive_mode;"

# Close the current WAL file, so it is archived right away
sudo -u postgres psql -c "SELECT pg_switch_wal();"

# Archiver statistics: archived_count must grow, failed_count must stay 0
sudo -u postgres psql -c "SELECT archived_count, last_archived_wal, last_archived_time, failed_count, last_failed_wal FROM pg_stat_archiver;"
```




## Check for arrived WAL archives on (Arch linux at host machine) ------------
```bash
# Activate the new group in this terminal (or open a new one)
newgrp pgarchive

# The archived WAL files (each one is 16 MB)
ls -lh /srv/pg-archive/wal
```

## Full base backup for PITR on (Arch linux at host machine) ------------
```bash
# Take a new base backup as a ready-to-use data directory (plain format), WAL streamed, with progress and a label
pg_basebackup -h 192.168.122.28 -U backup_user -D ~/pg-backups/base_pitr -Fp -Xs -P -l "pitr-base-$(date +%F)"

# Verify the backup against its manifest
pg_verifybackup ~/pg-backups/base_pitr

# Show where the backup starts: the first WAL file needed to restore it, and the start time
head -5 ~/pg-backups/base_pitr/backup_label
```

## Simulation of data change - accidentally on (Arch linux at host machine) ------------
```bash
psql -h 192.168.122.28 -U manager -d shop
```
```sql
-- A change made AFTER the base backup (it exists only in the WAL archive)
INSERT INTO products (name, price) VALUES ('Sugar', 1.80);

-- Remember this moment: this is the time we want to return to (copy the value)
SELECT now();

-- Wait 10 seconds so that the accident clearly has a later time
SELECT pg_sleep(10);

-- The accident: all products are deleted by mistake (no WHERE clause)
DELETE FROM products;

-- Confirm the damage (the result must be 0)
SELECT count(*) FROM products;

-- Close the current WAL file so that the accident is archived too
SELECT pg_switch_wal();

\q
```
## Check the new WAL files after on (Arch linux at host machine) ------------
```bash
# Archived WAL files: expect ...08 and newer (the one with the accident is the newest)
ls -lh /srv/pg-archive/wal
```




## Second check on archive status on pg-primary (virtual machine rocky9-a) -------
```bash
# failed_count must still be 0
sudo -u postgres psql -c "SELECT archived_count, last_archived_wal, failed_count FROM pg_stat_archiver;"
```
```bash
# Check is statement logging enabled? (default is "none")
sudo -u postgres psql -c "SHOW log_statement;"

# Search all server logs for the DELETE (expect: nothing found)
sudo grep -ri "delete" /var/lib/pgsql/18/data/log/ | tail -5

```




## Search transaction that caused the problem in the WAL files on (Arch linux at host machine) ------------
```bash
psql -h 192.168.122.28 -U manager -d shop -c "SELECT pg_relation_filepath('products');"

# Show INSERT, DELETE and COMMIT records of the newest archived file (only pgarchive can read it)
sudo -u pgarchive pg_waldump -r Heap -r Transaction /srv/pg-archive/wal/00000001000000000000000A | grep -E "INSERT|DELETE|COMMIT"

    # Remove the old test file from the archive folder (a leftover of the SSH test)
    sudo -u pgarchive rm /srv/pg-archive/wal/test-file

# COMMIT 2026-12-18 19:05:35.552993 EET
# my point in time must be COMMIT 2026-12-18 19:05:42 EET
# COMMIT 2026-12-18 19:05:45.559146 EET
```

## Preparation for restoring of the archive before incident on (Arch linux at host machine) ------------
```bash
# Check that the base backup exists and starts in a WAL file that is in the archive (expect ...09)
head -5 ~/pg-backups/base_pitr/backup_label

# Work on a copy, so the base backup stays untouched and can be reused
cp -a ~/pg-backups/base_pitr ~/pg-restore
chmod 700 ~/pg-restore

# Take a readable copy of the WAL archive (archived files are readable only by pgarchive)
sudo cp -r /srv/pg-archive/wal ~/pg-restore-wal
sudo chown -R peter:peter ~/pg-restore-wal

# Empty postgresql.auto.conf: it carries the VM's network and archiving settings, we must not inherit them
: > ~/pg-restore/postgresql.auto.conf

# Allow local password authentication (scram-sha-256) for local socket connections
sed -i 's/^\(local\s\+all\s\+all\s\+\)peer/\1scram-sha-256/' ~/pg-restore/pg_hba.conf

# Settings of the test instance: own port, no network, no archiving, recovery up to the chosen time
cat >> ~/pg-restore/postgresql.conf <<'EOF'

# --- test restore ---
port = 5433
listen_addresses = ''
unix_socket_directories = '/tmp'
archive_mode = off
restore_command = 'cp /home/peter/pg-restore-wal/%f %p'
recovery_target_time = '2026-12-18 19:05:42+02'
recovery_target_inclusive = off
recovery_target_action = 'pause'
EOF

# Ask PostgreSQL to start in recovery mode (without this file it would ignore the target time)
touch ~/pg-restore/recovery.signal

# Check the result
tail -9 ~/pg-restore/postgresql.conf
wc -c ~/pg-restore/postgresql.auto.conf
ls ~/pg-restore-wal ~/pg-restore/recovery.signal
```

## Start the test instance and verify recovery on (Arch linux at host machine) ------------
```bash
# Check that PostgreSQL 18 server binaries are installed on Arch
pg_ctl --version

# Start the test instance in recovery mode with a dedicated log file
pg_ctl -D ~/pg-restore -l ~/pg-restore.log start

# Inspect the actual PostgreSQL log inside the data directory to verify the recovery pause
cat ~/pg-restore/log/*.log

# Connect via /tmp socket on port 5433 (will prompt for manager's password) and check products
psql -h /tmp -p 5433 -U manager -d shop -c "SELECT * FROM products;"
```

## Recover the database into the production server on (Arch linux at host machine) ------------
```bash
# Dump only the data of the 'products' table from the paused test instance (port 5433)
pg_dump -h /tmp -p 5433 -U manager -d shop -t products --data-only > ~/products_recovered.sql

# Import the recovered rows back into the live database on the VM
psql -h 192.168.122.28 -U manager -d shop -f ~/products_recovered.sql

# Verify the live table now has all 4 products
psql -h 192.168.122.28 -U manager -d shop -c "SELECT * FROM products;"
```

## Delete the temporary restored database on (Arch linux at host machine) ------------
```bash
# Stop the temporary PostgreSQL test instance
pg_ctl -D ~/pg-restore stop

# Remove the temporary restore directory, copied WAL files, log, and SQL dump
rm -rf ~/pg-restore ~/pg-restore-wal ~/pg-restore.log ~/products_recovered.sql

# Verify that the original base backup and WAL archive remain untouched
ls -lh ~/pg-backups/base_pitr/backup_label /srv/pg-archive/wal
```

## Snapshot
```bash
sudo virsh snapshot-create-as rocky9-a clean-08-pitr
```


## Turn off archiving of WAL files
## on pg-primary (virtual machine rocky9-a) -------
```bash
# Turn archiving off and remove the command
sudo -u postgres psql -c "ALTER SYSTEM SET archive_mode = 'off';"
sudo -u postgres psql -c "ALTER SYSTEM RESET archive_command;"
sudo systemctl restart postgresql-18
sudo -u postgres psql -c "SHOW archive_mode;"
```


## on (Arch linux at host machine) ------------
```bash
# Stop the SSH server and remove its lab settings
sudo systemctl stop sshd
sudo rm /etc/ssh/sshd_config.d/99-pgarchive.conf
sudo ss -tlnp | grep ':22'
```


# 09 - Replica

## VM Parameters (virt-manager)
* VM Name: `rocky9-b` (primary is `rocky9-a`)
* Hostname: `pg-replica`
* OS: Rocky Linux 9.9 (minimal install, same ISO)
* Compute: 2 vCPU, 4 GB RAM (3 GB works if host memory is tight)
* System Disk: 10 GB, thin-provisioned `qcow2`
* Network: `default` (NAT)
* Static IP: `192.168.122.29` (primary is `.28`)
* User: `peter` (administrator / wheel), `root` disabled

### Installation & Storage Layout
* OS Partitioning: Automatic LVM on `vda` (10 GB)
* Data Disks (attach post-install): Match `pg-primary` paths and layout exactly for seamless replication setup:
  * `vdb` (10 GB) → `/var/lib/pgsql` (VG: `vg_pgdata`, LV: 8 GB)
  * `vdc` (5 GB) → `/pgwal` (VG: `vg_pgwal`, LV: 4 GB)

## After completed installation

### See Ip and change hostname on pg-replica (virtual machine rocky9-b) ---
```bash
ip -br a
sudo hostnamectl set-hostname pg-replica
```

### SSH on (Arch linux at host machine) ------------
```bash
    # if there was not generated ssh key for another connection
    # ssh-keygen -t ed25519

ssh-copy-id peter@192.168.122.x # use ip of the Rocky linux
# ssh-copy-id peter@192.168.122.194
```
### set static IP for the virtual machine 2 on (Arch linux at host machine) ------------
```bash
sudo virsh list --all
sudo virsh domiflist rocky9-b

# MAC address from previous command
sudo virsh net-update default add ip-dhcp-host \
  "<host mac='52:54:00:d0:2b:13' name='pg-replica' ip='192.168.122.29'/>" --live --config

cat << 'EOF' >> ~/.ssh/config
Host pg-replica
    HostName 192.168.122.29
    User peter
    WarnWeakCrypto no-pq-kex
EOF

chmod 600 ~/.ssh/config

sudo virsh start "rocky9-b"

ssh pg-replica
```


## Update and main checkings on pg-replica (virtual machine rocky9-b) ---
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
lsblk # to see drive names/letters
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

## Snapshot on (Arch linux at host machine) ------------
```bash
# Turn off the virtual machine and then run these commands
sudo virsh snapshot-create-as rocky9-b clean-09-lab-replica \
  --description "Rocky 9.9, data and WAL disks mounted, static IP, SSH"

sudo virsh snapshot-list rocky9-b # check if exist
```


## Install Postgre on pg-replica (virtual machine rocky9-b) ---
```bash
# Configuration package from official repository for PostgreSQL
sudo dnf install -y https://download.postgresql.org/pub/repos/yum/reporpms/EL-9-x86_64/pgdg-redhat-repo-latest.noarch.rpm

sudo dnf -qy module disable postgresql # disable Rocky version of Postgre

# Turn off other version so it can't change to them
sudo dnf config-manager --disable pgdg14 pgdg15 pgdg16 pgdg17 pgdg19

dnf repolist # show catalog with packages

# Install PostgreSQL
sudo dnf install -y postgresql18-server

# Add PostgreSQL binaries to PATH for current user AND postgres user
# Add PostgreSQL binaries to PATH for current user AND postgres user
echo 'export PATH=$PATH:/usr/pgsql-18/bin' >> ~/.bashrc
echo 'export PATH=$PATH:/usr/pgsql-18/bin' | sudo tee -a /var/lib/pgsql/.bashrc > /dev/null
source ~/.bashrc


# Check
rpm -q postgresql18-server # the installation
id postgres # the user
ls /usr/pgsql-18/bin # postgre programs
systemctl status postgresql-18 # status of postgre
```
### Preparation
```bash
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
```

## Replica scheme
```bash
pg-primary 192.168.122.28                pg-replica 192.168.122.29
 ├─ данни /var/lib/pgsql                   ├─ данни /var/lib/pgsql   (копие)
 ├─ WAL   /pgwal                           ├─ WAL   /pgwal
 └─ walsender ── поток от WAL ───────────► walreceiver
    слот "replica1": пази WAL, докато репликата го получи
```

### Preparation on main server on pg-primary (virtual machine rocky9-a) -------
```bash
# Check that archiving from step 08 is off (expected: off; if it says "on", turn it off first)
sudo -u postgres psql -c "SHOW archive_mode;"

# Create a dedicated role that can log in and stream WAL, nothing else
sudo -u postgres psql -c "CREATE ROLE replicator WITH LOGIN REPLICATION;"

# Set its password at an interactive prompt
sudo -u postgres psql -c "\password replicator"

# Allow replication connections for this role from the replica only
echo "host    replication    replicator    192.168.122.29/32    scram-sha-256" | sudo -u postgres tee -a /var/lib/pgsql/18/data/pg_hba.conf

# Reload the configuration
sudo systemctl reload postgresql-18

# Check the rules for the lab subnet (the error column must be empty)
sudo -u postgres psql -c "SELECT line_number, database, user_name, address, error FROM pg_hba_file_rules WHERE address LIKE '192.168%';"
```

### Test is it reachable on pg-replica (virtual machine rocky9-b) ---
```bash
# Is the primary reachable on port 5432? (expected: accepting connections)
pg_isready -h 192.168.122.28
```

## Copy the whole cluster from the primary to replica
### on pg-replica (virtual machine rocky9-b) ---
```bash
# Both folders must be empty: pg_basebackup refuses to copy into a non-empty data folder
sudo ls -la /var/lib/pgsql/18/data /pgwal

# Copy the whole cluster from the primary as the postgres user:
# -X stream = stream WAL during the copy, 
# -C -S = create the replication slot "replica1" on the primary,
# -R = write standby.signal and the connepostgres sed -ition settings, 
# -P = show progress
sudo -u postgres /usr/pgsql-18/bin/pg_basebackup \
  -h 192.168.122.28 -U replicator \
  -D /var/lib/pgsql/18/data \
  --waldir=/pgwal/18 \
  -X stream -C -S replica1 -R -P


    # standby.signal is an empty marker file: it tells PostgreSQL to start as a replica
    sudo ls -l /var/lib/pgsql/18/data/standby.signal

    # Connection settings written by -R (the last lines of the file)
    # Slot name
    sudo tail -5 /var/lib/pgsql/18/data/postgresql.auto.conf

    # WAL is on the separate disk again, through the link
    sudo ls -l /var/lib/pgsql/18/data/pg_wal
```
### Settings repair on pg-replica (virtual machine rocky9-b) ---
```bash
# Change the address only in the listen_addresses line (primary_conninfo must keep host=...28)
sudo -u postgres sed -i "/^listen_addresses/s/192.168.122.28/192.168.122.29/" /var/lib/pgsql/18/data/postgresql.auto.conf

# Check: listen_addresses shows .29, the connection to the primary still shows host=192.168.122.28
sudo grep -E "^listen_addresses" /var/lib/pgsql/18/data/postgresql.auto.conf
sudo grep -o "host=[0-9.]*" /var/lib/pgsql/18/data/postgresql.auto.conf
```


### Start the replica
```bash
# Start the replica and enable it at boot
sudo systemctl enable --now postgresql-18

# Status: look for the process "walreceiver streaming" at the bottom
systemctl status postgresql-18

# Is it a replica? (expected: t)
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"
```

### Checks on pg-primary (virtual machine rocky9-a) -------
```bash
# The replica must appear here: state "streaming" and no big gap between sent_lsn and replay_lsn
sudo -u postgres psql -c "SELECT client_addr, state, sent_lsn, replay_lsn, sync_state FROM pg_stat_replication;"

# The slot must be active
sudo -u postgres psql -c "SELECT slot_name, slot_type, active FROM pg_replication_slots;"
```



## Replication on live on pg-primary (virtual machine rocky9-a) -------
```bash
# Add a new product on the primary
sudo -u postgres psql -d shop -c "INSERT INTO products (name, price) VALUES ('Bread', 1.50);"
```


## Test on replica on pg-replica (virtual machine rocky9-b) ---
```bash
# The new row must already be here
sudo -u postgres psql -d shop -c "SELECT * FROM products ORDER BY id;"

# A write on the replica must fail: it is read-only
sudo -u postgres psql -d shop -c "INSERT INTO products (name, price) VALUES ('Test', 1.00);"

# How far behind is the replica? WAL received vs applied, and the time of the last applied transaction
sudo -u postgres psql -c "SELECT pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn(), pg_last_xact_replay_timestamp();"
```

## Snapshots on (Arch linux at host machine) ------------
```bash
# On Arch: stop the replica first, then the primary
sudo virsh shutdown rocky9-b
sudo virsh shutdown rocky9-a

# Take the snapshots of both
sudo virsh snapshot-create-as rocky9-a clean-09-replication
sudo virsh snapshot-create-as rocky9-b clean-09-replication
```



## 09 Part 2 pg-primary stops, incidents simulation and promote the replica

### Check on pg-primary (virtual machine rocky9-a) -------
```bash
# Expected: the replica 192.168.122.29 in state "streaming"
sudo -u postgres psql -c "SELECT client_addr, state, replay_lsn FROM pg_stat_replication;"
```

### Stop on pg-primary (virtual machine rocky9-a) -------
```bash
# Stop PostgreSQL on the primary (simulates a failure; a hard crash with kill -9 comes in step 12)
sudo systemctl stop postgresql-18
```

### Checks on pg-replica (virtual machine rocky9-b) ---
```bash
# Last lines of the log: the connection to the primary is lost, the replica keeps trying to reconnect
sudo tail -5 /var/lib/pgsql/18/data/log/$(sudo ls -t /var/lib/pgsql/18/data/log | head -1)

# Still a replica (expected: t)
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"
```


### Promote on pg-replica (virtual machine rocky9-b) ---
```bash
# Promote the replica to a primary
sudo -u postgres psql -c "SELECT pg_promote();"

# Not a replica anymore (expected: f)
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"

# It accepts writes now
sudo -u postgres psql -d shop -c "INSERT INTO products (name, price) VALUES ('After failover', 9.99);"
sudo -u postgres psql -d shop -c "SELECT * FROM products ORDER BY id;"

# The WAL file name starts with 00000002: the new primary works on timeline 2
sudo -u postgres psql -c "SELECT pg_walfile_name(pg_current_wal_lsn());"

# The marker file for a replica is gone
sudo ls /var/lib/pgsql/18/data/standby.signal
```



### pg-primary become new Replica on pg-replica (virtual machine rocky9-b) ---
```bash
# Checkpoint after promotion: pg_rewind needs it when the source is a promoted replica
sudo -u postgres psql -c "CHECKPOINT;"

# Open the PostgreSQL port: the old primary will connect here (this VM only had outgoing connections until now)
sudo firewall-cmd --permanent --add-service=postgresql
sudo firewall-cmd --reload

# Allow the old primary (192.168.122.28) to stream WAL from this server
echo "host    replication    replicator    192.168.122.28/32    scram-sha-256" | sudo -u postgres tee -a /var/lib/pgsql/18/data/pg_hba.conf
sudo systemctl reload postgresql-18

# Create a replication slot for the old primary
sudo -u postgres psql -c "SELECT pg_create_physical_replication_slot('pg_primary');"
```

### Move the last data that is not synchronized on pg-primary (virtual machine rocky9-a) -------
```bash
# The old primary must still be stopped (expected: inactive)
systemctl is-active postgresql-18

# Type the manager password without echo; it stays out of history and out of the chat
read -s -p "manager password: " PGPASSWORD; echo

# Rewind the old primary to the state of the new one (connection as manager: pg_rewind needs superuser rights)
sudo -u postgres env PGPASSWORD="$PGPASSWORD" /usr/pgsql-18/bin/pg_rewind \
  --target-pgdata=/var/lib/pgsql/18/data \
  --source-server="host=192.168.122.29 port=5432 user=manager dbname=postgres" \
  --progress

unset PGPASSWORD
```



### pg-primary starts as replica on pg-primary (virtual machine rocky9-a) -------
```bash
# Marker file: tells PostgreSQL to start as a replica
sudo -u postgres touch /var/lib/pgsql/18/data/standby.signal

# Type the replicator password without echo (it stays out of history and out of the chat)
read -s -p "replicator password: " RPW; echo

# Connection to the NEW primary (192.168.122.29) and the slot created for this server
printf "primary_conninfo = 'user=replicator password=%s host=192.168.122.29 port=5432'\nprimary_slot_name = 'pg_primary'\n" "$RPW" | sudo -u postgres tee -a /var/lib/pgsql/18/data/postgresql.auto.conf > /dev/null
unset RPW

# Check that the settings are written (shows only the slot and the host, not the password)
sudo grep -E "^primary_slot_name" /var/lib/pgsql/18/data/postgresql.auto.conf
sudo grep -o "host=[0-9.]*" /var/lib/pgsql/18/data/postgresql.auto.conf

# Start it
sudo systemctl start postgresql-18

# Status: look for the process "walreceiver"
systemctl status postgresql-18

# A replica now (expected: t)
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"

# The row from the new primary must be here too
sudo -u postgres psql -d shop -c "SELECT * FROM products ORDER BY id;"

# Leftover: the slot "replica1" was made for the old replica and nobody uses it now (drop it, otherwise it holds WAL)
sudo -u postgres psql -c "SELECT pg_drop_replication_slot('replica1');"
```

### Check the streaming on pg-replica (virtual machine rocky9-b) ---
```bash
# The old primary 192.168.122.28 must appear here in state "streaming"
sudo -u postgres psql -c "SELECT client_addr, state, sent_lsn, replay_lsn FROM pg_stat_replication;"
```

## Snapshots on (Arch linux at host machine) ------------
```bash
# Stop the replica first (now rocky9-a), then the primary (now rocky9-b)
sudo virsh shutdown rocky9-a
sudo virsh shutdown rocky9-b

# Snapshots of both
sudo virsh snapshot-create-as rocky9-a clean-09-failover
sudo virsh snapshot-create-as rocky9-b clean-09-failover
```

# 10 - Maintenance and monitoring

## Logging: who did what on pg-primary (virtual machine rocky9-a) -------
```bash
# Current values
sudo -u postgres psql -c "SELECT name, setting FROM pg_settings WHERE name IN ('log_line_prefix','log_statement','log_min_duration_statement');"

# Every log line starts with: time [process] user@database app=application host=client address
sudo -u postgres psql -c "ALTER SYSTEM SET log_line_prefix = '%m [%p] %u@%d app=%a host=%h ';"

# Log all structure-changing commands (CREATE, ALTER, DROP): the answer to "who dropped it"
sudo -u postgres psql -c "ALTER SYSTEM SET log_statement = 'ddl';"

# Log every query slower than half a second, with its time
sudo -u postgres psql -c "ALTER SYSTEM SET log_min_duration_statement = '500ms';"

sudo -u postgres psql -c "SELECT pg_reload_conf();"
```

```bash
# Test: PGAPPNAME sets the application name (what real programs set themselves)
sudo -u postgres env PGAPPNAME=test_tool psql -c "CREATE DATABASE audit_test;"
sudo -u postgres env PGAPPNAME=test_tool psql -c "DROP DATABASE audit_test;"
sudo -u postgres env PGAPPNAME=test_tool psql -c "SELECT pg_sleep(1);"

# Check the log: user, database, application and command are visible
sudo grep -E "audit_test|pg_sleep" /var/lib/pgsql/18/data/log/$(sudo ls -t /var/lib/pgsql/18/data/log | head -1)
```

## Slow queries - pg_stat_statements on pg-primary (virtual machine rocky9-a) -------
```bash
# Is the extension package installed? If not, install it (it is part of the contrib package)
rpm -q postgresql18-contrib || sudo dnf install -y postgresql18-contrib

# What is preloaded now (empty is expected)
sudo -u postgres psql -c "SHOW shared_preload_libraries;"


# Preload the library at server start (this setting needs a restart, not just a reload)
sudo -u postgres psql -c "ALTER SYSTEM SET shared_preload_libraries = 'pg_stat_statements';"
sudo systemctl restart postgresql-18

# Confirm it is loaded, and that the replica came back by itself
sudo -u postgres psql -c "SHOW shared_preload_libraries;"
sudo -u postgres psql -c "SELECT client_addr, state FROM pg_stat_replication;"

# Create the extension in the shop database (it provides the pg_stat_statements view)
sudo -u postgres psql -d shop -c "CREATE EXTENSION pg_stat_statements;"

# Start counting from zero (for example before a test)
sudo -u postgres psql -d shop -c "SELECT pg_stat_statements_reset();"
```

### Make load on pg-primary (virtual machine rocky9-a) -------
```bash
# 20 identical quick queries, 2 queries that differ only in the constant, and one slow query
for i in $(seq 1 20); do sudo -u postgres psql -d shop -qt -c "SELECT count(*) FROM public.products;" > /dev/null; done
sudo -u postgres psql -d shop -c "SELECT * FROM sales.orders WHERE id = 1;"
sudo -u postgres psql -d shop -c "SELECT * FROM sales.orders WHERE id = 2;"
sudo -u postgres psql -d shop -c "SELECT pg_sleep(1);"

# The top 5 queries by total time: how many calls, total and average milliseconds
sudo -u postgres psql -d shop -c "SELECT calls, round(total_exec_time::numeric,1) AS total_ms, round(mean_exec_time::numeric,1) AS mean_ms, left(query,50) AS query FROM pg_stat_statements ORDER BY total_exec_time DESC LIMIT 5;"
```
```bash
# The replica should be back by now (it reconnects on its own within seconds) - expect 192.168.122.29 | streaming |
sudo -u postgres psql -c "SELECT client_addr, state, sent_lsn, replay_lsn FROM pg_stat_replication;"
```

###
```bash
## Common slow-query causes (typical numbers, illustrative)
| Cause                                              | Typical slow time                    | After the fix       | Fix                                          |
|---                                                 |                                   ---|                  ---|                                           ---|
| Missing index (Seq Scan on 5M rows)                | 1.5 - 3 s                            | 0.1 - 1 ms          | `CREATE INDEX`; check with `EXPLAIN ANALYZE` |
| N+1 queries (1 query + 100 more per page)          | 100 - 200 ms per page (100 x 1-2 ms) | 2 - 5 ms (one JOIN) | fix in the application: JOIN or batch |
| Stale statistics / bloat (no ANALYZE or VACUUM)    | 0.5 - 2 s (was 10 ms)                | back to ~10 ms      | `ANALYZE` / `VACUUM`; check autovacuum |
| Returning too much (`SELECT *`, no LIMIT, 1M rows) | 5 - 30 s                             | 1 - 5 ms            | only needed columns, `LIMIT`, pagination |
| Waiting on a lock (`idle in transaction`)          | 3 ms work + 30 - 60 s waiting        | 3 ms                | find the blocker in `pg_stat_activity`, end it, fix the application |

## When to fix and when to leave it
| One execution | Decision |
|---            |       ---|
| under 10 ms   | great, leave it |
| 10 - 100 ms   | normal, leave it (unless called thousands of times per second) |
| 100 ms - 1 s  | noticeable: fix if it is frequent or on a user-facing page |
| over 1 s      | fix it |
| over 10 s     | urgent: timeouts and angry users |

Rule: look at total time (calls x mean), not only at mean.
- 30 ms x 3 calls = 0.09 s total: ignore.
- 2 ms x 5,000,000 calls = 10,000 s total: top of the list, fix it.
```

## Missing index on pg-primary (virtual machine rocky9-a) -------
```bash
# Scratch database for the demo (dropped at the end)
sudo -u postgres psql -c "CREATE DATABASE index_demo;"

# 3 million customers, each with a unique email (takes a few seconds)
sudo -u postgres psql -d index_demo -c "CREATE TABLE customers AS SELECT g AS id, md5(g::text) || '@example.com' AS email FROM generate_series(1, 3000000) g;"

# Fresh statistics, like after a real data load
sudo -u postgres psql -d index_demo -c "ANALYZE customers;"

# Search one customer by email, WITHOUT an index: ANALYZE runs the query and shows how it was done
sudo -u postgres psql -d index_demo -c "EXPLAIN (ANALYZE) SELECT * FROM customers WHERE email = md5('777777') || '@example.com';"
```

```bash
# Same query again, now that the data is in memory (fair baseline)
sudo -u postgres psql -d index_demo -c "EXPLAIN (ANALYZE) SELECT * FROM customers WHERE email = md5('777777') || '@example.com';"

# Create the index on the email column (a few seconds)
sudo -u postgres psql -d index_demo -c "CREATE INDEX customers_email_idx ON customers (email);"

# The same query, now WITH the index
sudo -u postgres psql -d index_demo -c "EXPLAIN (ANALYZE) SELECT * FROM customers WHERE email = md5('777777') || '@example.com';"

# The price of an index: disk space
sudo -u postgres psql -d index_demo -c "SELECT pg_size_pretty(pg_relation_size('customers')) AS table_size, pg_size_pretty(pg_relation_size('customers_email_idx')) AS index_size;"

# Result
Parallel Seq Scan 133 ms - pages readed ~ 28 000
Index Scan 0.094 ms - pages readed 5

# price for index 
# - is 194 mb for table 242 mb
# - every insert and update must maintain the index and this makes slower queries, for this index is good in id, email columns where have many searches

# Cleanup: the scratch database is no longer needed (the replica follows)
sudo -u postgres psql -c "DROP DATABASE index_demo;"
```

## VACUUM, ANALYZE and autovacuum


### Step 1: Bloat on pg-primary (virtual machine rocky9-a) -------
```bash
# Scratch database; the table has autovacuum switched off so it does not interfere with the demo
sudo -u postgres psql -c "CREATE DATABASE vacuum_demo;"
sudo -u postgres psql -d vacuum_demo -c "CREATE TABLE items WITH (autovacuum_enabled = false) AS SELECT g AS id, 0 AS counter FROM generate_series(1, 1000000) g;"
sudo -u postgres psql -d vacuum_demo -c "ANALYZE items;"

# State BEFORE: table size, live and dead rows
sudo -u postgres psql -d vacuum_demo -c "SELECT pg_size_pretty(pg_relation_size('items')) AS size, n_live_tup, n_dead_tup FROM pg_stat_user_tables WHERE relname = 'items';"

# Update every row once (the table still has the same 1 million rows after it)
sudo -u postgres psql -d vacuum_demo -c "UPDATE items SET counter = counter + 1;"

# State AFTER (statistics can lag by a second, repeat if dead rows show 0)
sudo -u postgres psql -d vacuum_demo -c "SELECT pg_size_pretty(pg_relation_size('items')) AS size, n_live_tup, n_dead_tup FROM pg_stat_user_tables WHERE relname = 'items';"

```

### Step 2: `VACUUM` and reuse of free space on pg-primary (virtual machine rocky9-a) -------
```bash
# Clean up: dead rows become free space inside the table
sudo -u postgres psql -d vacuum_demo -c "VACUUM items;"

# State: dead rows gone; does the size shrink? (watch it)
sudo -u postgres psql -d vacuum_demo -c "SELECT pg_size_pretty(pg_relation_size('items')) AS size, n_live_tup, n_dead_tup FROM pg_stat_user_tables WHERE relname = 'items';"

# Update everything again
sudo -u postgres psql -d vacuum_demo -c "UPDATE items SET counter = counter + 1;"

# Did the table grow again, or did it reuse the freed space?
sudo -u postgres psql -d vacuum_demo -c "SELECT pg_size_pretty(pg_relation_size('items')) AS size, n_live_tup, n_dead_tup FROM pg_stat_user_tables WHERE relname = 'items';"
```

### Step 3: VACUUM FULL: give the space back to the disk on pg-primary (virtual machine rocky9-a) -------
```bash
# Rewrite the whole table into a new compact file and return the space to the operating system
# WARNING: it takes an exclusive lock: nobody can read or write the table while it runs
sudo -u postgres psql -d vacuum_demo -c "VACUUM FULL items;"

# Size now: back to the real data size?
sudo -u postgres psql -d vacuum_demo -c "SELECT pg_size_pretty(pg_relation_size('items')) AS size, n_live_tup, n_dead_tup FROM pg_stat_user_tables WHERE relname = 'items';"
```

### Step 4: autovacuum does it by itself
```bash
# The dead-rows counter is only an estimate; ANALYZE refreshes it (expect 0)
sudo -u postgres psql -d vacuum_demo -c "ANALYZE items;"
sudo -u postgres psql -d vacuum_demo -c "SELECT n_live_tup, n_dead_tup FROM pg_stat_user_tables WHERE relname = 'items';"

# autovacuum settings: on/off, how often it wakes up, and the trigger (threshold + scale factor x rows)
sudo -u postgres psql -c "SELECT name, setting FROM pg_settings WHERE name IN ('autovacuum','autovacuum_naptime','autovacuum_vacuum_threshold','autovacuum_vacuum_scale_factor');"

# Switch autovacuum back on for this table and create 1 million dead rows again
sudo -u postgres psql -d vacuum_demo -c "ALTER TABLE items SET (autovacuum_enabled = true);"
sudo -u postgres psql -d vacuum_demo -c "UPDATE items SET counter = counter + 1;"

# Wait and watch: autovacuum should clean the table on its own (no VACUUM command from us)
sleep 90
sudo -u postgres psql -d vacuum_demo -c "SELECT last_autovacuum, n_dead_tup FROM pg_stat_user_tables WHERE relname = 'items';"
```
### Step 5: Cleanup
```bash
# The scratch database is no longer needed (the replica follows)
sudo -u postgres psql -c "DROP DATABASE vacuum_demo;"
```

### Note: autovacuum on very large tables

The default rule (`autovacuum_vacuum_threshold + autovacuum_vacuum_scale_factor x rows`, i.e. 50 + 0.2 x rows) works well for small tables. On a huge table (100 million rows) 20 million dead rows must pile up before autovacuum cleans it. So for large tables the scale factor is lowered for that table only:

```sql
-- Clean this table when about 2% of its rows are dead (instead of 20%)
ALTER TABLE big_table SET (autovacuum_vacuum_scale_factor = 0.02);
```

## Daily checks - what does the server doing 
### Step 1: Who is connected and how big is everything on pg-primary (virtual machine rocky9-a) -------
```bash
# Connections right now: who, to which database, from which application, doing what
sudo -u postgres psql -c "SELECT pid, usename, datname, application_name AS app, client_addr, state, left(query, 40) AS query FROM pg_stat_activity WHERE backend_type = 'client backend';"

# Connections limit, connections count
# How many connections per state, and the limit
sudo -u postgres psql -c "SELECT state, count(*) FROM pg_stat_activity WHERE backend_type = 'client backend' GROUP BY state;"
sudo -u postgres psql -c "SHOW max_connections;"

# Size of each database
sudo -u postgres psql -c "SELECT datname, pg_size_pretty(pg_database_size(datname)) AS size FROM pg_database ORDER BY pg_database_size(datname) DESC;"
```

### Step 2: A stuck transaction blocks everyone 
### on pg-primary (virtual machine rocky9-a) ------- terminal A
```bash
# Open a transaction and touch one row, but do NOT finish it
sudo -u postgres psql -d shop
```
```sql
BEGIN;
UPDATE sales.orders SET qty = qty WHERE id = 1;
-- leave this window as it is: no COMMIT
```

### on pg-primary (virtual machine rocky9-a) ------- terminal B
```bash
# The same row from another session: it has to wait for A
sudo -u postgres psql -d shop -c "UPDATE sales.orders SET qty = qty WHERE id = 1;"
```

### on pg-primary (virtual machine rocky9-a) ------- terminal C
```bash
# Who is waiting, and who blocks them
sudo -u postgres psql -d shop -c "SELECT pid, pg_blocking_pids(pid) AS blocked_by, state, wait_event_type, wait_event, now() - query_start AS waiting FROM pg_stat_activity WHERE cardinality(pg_blocking_pids(pid)) > 0;"

# The culprit: a transaction that is open but doing nothing
sudo -u postgres psql -d shop -c "SELECT pid, usename, state, now() - xact_start AS transaction_age, left(query, 40) AS last_query FROM pg_stat_activity WHERE state = 'idle in transaction';"
```

### Step 3: End the blocker
### on pg-primary (virtual machine rocky9-a) ------- terminal B
```bash
# End the idle-in-transaction session 2351 (use the pid from the output above)
# pg_cancel_backend would not help here: there is no running query to cancel, only an open transaction
sudo -u postgres psql -c "SELECT pg_terminate_backend(2351);"

# Nobody should be blocked or idle in transaction any more (expect 0 rows in both)
sudo -u postgres psql -d shop -c "SELECT pid FROM pg_stat_activity WHERE cardinality(pg_blocking_pids(pid)) > 0 OR state = 'idle in transaction';"

# Prevention: the server ends any session that sits idle in a transaction for more than 10 minutes
sudo -u postgres psql -c "ALTER SYSTEM SET idle_in_transaction_session_timeout = '10min';"
sudo -u postgres psql -c "SELECT pg_reload_conf();"
```

### on pg-primary (virtual machine rocky9-a) ------- terminal A
```bash
SELECT 1;
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Expected: only shop, shop_restore, laboratory, postgres, template0, template1 (no index_demo, vacuum_demo, audit_test)
sudo -u postgres psql -c "\l" | cut -d'|' -f1
```

## Keep the replica configuration in sync with the primary 
### on pg-replica (virtual machine rocky9-b) ---
```bash
# The library file comes from the contrib package: it must be installed BEFORE preloading it, or the server will not start
rpm -q postgresql18-contrib || sudo dnf install -y postgresql18-contrib

# Same settings as on the primary (ALTER SYSTEM is local to this machine and is not replicated)
sudo -u postgres psql -c "ALTER SYSTEM SET log_line_prefix = '%m [%p] %u@%d app=%a host=%h ';"
sudo -u postgres psql -c "ALTER SYSTEM SET log_statement = 'ddl';"
sudo -u postgres psql -c "ALTER SYSTEM SET log_min_duration_statement = '500ms';"
sudo -u postgres psql -c "ALTER SYSTEM SET idle_in_transaction_session_timeout = '10min';"
sudo -u postgres psql -c "ALTER SYSTEM SET shared_preload_libraries = 'pg_stat_statements';"

# The preloaded library needs a restart (the extension itself is already here: it was replicated)
sudo systemctl restart postgresql-18

# Check: settings are active, and pg_stat_statements works on the replica
sudo -u postgres psql -c "SELECT name, setting FROM pg_settings WHERE name IN ('shared_preload_libraries','log_statement','log_min_duration_statement','idle_in_transaction_session_timeout');"
sudo -u postgres psql -d shop -c "SELECT count(*) FROM pg_stat_statements;"
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# The replica must be back in streaming state
sudo -u postgres psql -c "SELECT client_addr, state, sent_lsn, replay_lsn FROM pg_stat_replication;"
```
### Snapshots
```bash
# Snapshots of both (same name: they are one pair)
sudo virsh snapshot-create-as rocky9-a clean-10-maintenance
sudo virsh snapshot-create-as rocky9-b clean-10-maintenance

# Check that both exist
sudo virsh snapshot-list rocky9-a
sudo virsh snapshot-list rocky9-b
```

# 11 - Upgrades
## Step 1: What is installed and what is available on pg-replica (virtual machine rocky9-b) ---
```bash
# Installed PostgreSQL packages and the exact running version
rpm -qa 'postgresql18*'
sudo -u postgres psql -c "SELECT version();"

# Is a newer minor version available in the repository? (no output / "No updates" is also an answer)
sudo dnf check-update 'postgresql18*'
```

```bash
# Force a metadata refresh and check again
sudo dnf --refresh check-update 'postgresql18*'

# All versions the repository offers, not only the newest
sudo dnf --showduplicates list 'postgresql18-server'
```
## Step 2: go to lower version for the exercise 

### on pg-replica (virtual machine rocky9-b) ---
```bash
# Stop PostgreSQL and go back one minor version (same major version, same data format)
sudo systemctl stop postgresql-18
sudo dnf downgrade -y postgresql18-18.6-1PGDG.rhel9.8 postgresql18-libs-18.6-1PGDG.rhel9.8 postgresql18-server-18.6-1PGDG.rhel9.8 postgresql18-contrib-18.6-1PGDG.rhel9.8
```
### on pg-primary (virtual machine rocky9-a) -------
```bash
# The same on the primary, and start it again
sudo systemctl stop postgresql-18
sudo dnf downgrade -y postgresql18-18.6-1PGDG.rhel9.8 postgresql18-libs-18.6-1PGDG.rhel9.8 postgresql18-server-18.6-1PGDG.rhel9.8 postgresql18-contrib-18.6-1PGDG.rhel9.8
sudo systemctl start postgresql-18
```

### on pg-replica (virtual machine rocky9-b) ---
```bash
sudo systemctl start postgresql-18
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Expected: 18.6 here, and the replica streaming
sudo -u postgres psql -c "SHOW server_version;"
sudo -u postgres psql -c "SELECT client_addr, state FROM pg_stat_replication;"
```

## Step 3: Minor update, replica first, then primary
### on pg-replica (virtual machine rocky9-b) ---
```bash
# Install the newer minor version (the running server is not touched yet)
sudo dnf update -y 'postgresql18*'

# The binary on disk is new, the running server is still the old one
/usr/pgsql-18/bin/postgres --version
sudo -u postgres psql -c "SHOW server_version;"

# Restart so the new binary is loaded, then check again
sudo systemctl restart postgresql-18
sudo -u postgres psql -c "SHOW server_version;"
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
sudo dnf update -y 'postgresql18*'
/usr/pgsql-18/bin/postgres --version
sudo -u postgres psql -c "SHOW server_version;"
sudo systemctl restart postgresql-18
sudo -u postgres psql -c "SHOW server_version;"

# The replica must reconnect on its own; give it a few seconds
sleep 10
sudo -u postgres psql -c "SELECT client_addr, state, sent_lsn, replay_lsn FROM pg_stat_replication;"
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Did the package restart the service by itself during the update?
sudo journalctl -u postgresql-18 --since "19:04" --no-pager | grep -E "Stopping|Stopped|Started"

sudo -u postgres psql -c "SELECT client_addr, state, sent_lsn, replay_lsn FROM pg_stat_replication;"
```

## Big Update to 19

### Step 1: Snapshot of the pair before the major upgrade on (Arch linux at host machine) ------------
```bash
# Stop the replica first, then the primary, and wait until both are really off
sudo virsh shutdown rocky9-b
while sudo virsh domstate rocky9-b | grep -q running; do sleep 2; done
sudo virsh shutdown rocky9-a
while sudo virsh domstate rocky9-a | grep -q running; do sleep 2; done

# Snapshots of both (one pair)
sudo virsh snapshot-create-as rocky9-a clean-11-minor
sudo virsh snapshot-create-as rocky9-b clean-11-minor
sudo virsh snapshot-list rocky9-a
sudo virsh snapshot-list rocky9-b

# Start the primary first, then the replica
sudo virsh start rocky9-a
sudo virsh start rocky9-b
```

### Step 2: What does the repository offer for version 19 on pg-primary (virtual machine rocky9-a) -------
```bash
# Which repositories are enabled (README says only 18 should be)
sudo dnf repolist

# One-off: allow the pgdg19 repository for this single command
sudo dnf --enablerepo=pgdg19 --showduplicates list 'postgresql19*'

# Size of the cluster to upgrade (sudo needed: the directory belongs to postgres)
sudo du -sh /var/lib/pgsql/18/data

# Free space where the new cluster would live (the old one stays until we are sure)
df -h /var/lib/pgsql /pgwal
du -sh /var/lib/pgsql/18/data
```

### Step 3: Match the replica repositories and install 19 on pg-replica (virtual machine rocky9-b) ---
```bash
# Which repositories are enabled here (compare with the primary: only pgdg-common and pgdg18)
sudo dnf repolist

# Same repositories as the primary: only pgdg-common and pgdg18 enabled
sudo dnf config-manager --set-disabled pgdg15 pgdg16 pgdg17 pgdg19

# Expected: appstream, baseos, extras, pgdg-common, pgdg18
sudo dnf repolist
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Install version 19 next to 18 (the repository is allowed only for this one command)
# The 18 cluster is not touched; the 19 service is installed but not initialized
sudo dnf install -y --enablerepo=pgdg19 postgresql19 postgresql19-server postgresql19-contrib

# Both versions' binaries exist side by side
ls /usr/ | grep pgsql
/usr/pgsql-19/bin/postgres --version
```

### on pg-replica (virtual machine rocky9-b) ---
```bash
# On pg-replica: the same install of version 19 (the 18 cluster is not touched)
sudo dnf install -y --enablerepo=pgdg19 postgresql19 postgresql19-server postgresql19-contrib
/usr/pgsql-19/bin/postgres --version
```

### Step 4: Create the empty 19 cluster on pg-primary (virtual machine rocky9-a) -------
```bash
# Directories for the new cluster, same layout as 18 (data and WAL on their own disks)
sudo mkdir -p /var/lib/pgsql/19/data /pgwal/19
sudo chown postgres:postgres /var/lib/pgsql/19 /var/lib/pgsql/19/data /pgwal/19
sudo chmod 700 /var/lib/pgsql/19/data /pgwal/19
sudo restorecon -Rv /var/lib/pgsql/19 /pgwal/19

# initdb with the same options as for 18 (the new cluster stays stopped)
sudo -u postgres /usr/pgsql-19/bin/initdb -D /var/lib/pgsql/19/data --waldir=/pgwal/19 --data-checksums --encoding=UTF8 --locale=en_US.UTF-8 --auth-local=peer --auth-host=scram-sha-256

# Look at the result
sudo ls /var/lib/pgsql/19/data | head -20
```
### Step 5: Dry run of the upgrade on pg-primary (virtual machine rocky9-a) -------
```bash
# Stop the old cluster (from now on the shop is "in maintenance"; the replica just waits)
sudo systemctl stop postgresql-18

# Dry run: changes nothing. Run from /tmp because pg_upgrade writes its logs into the current directory
cd /tmp
sudo -u postgres /usr/pgsql-19/bin/pg_upgrade --check \
  --old-datadir=/var/lib/pgsql/18/data --new-datadir=/var/lib/pgsql/19/data \
  --old-bindir=/usr/pgsql-18/bin --new-bindir=/usr/pgsql-19/bin
```

### Step 6: The real upgrade on pg-replica (virtual machine rocky9-b) ---
```bash
# The old replica will be rebuilt on 19, so stop it now
sudo systemctl stop postgresql-18
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# The real upgrade in link mode (old cluster is stopped)
cd /tmp
sudo -u postgres /usr/pgsql-19/bin/pg_upgrade --link \
  --old-datadir=/var/lib/pgsql/18/data --new-datadir=/var/lib/pgsql/19/data \
  --old-bindir=/usr/pgsql-18/bin --new-bindir=/usr/pgsql-19/bin
```

### Step 7: What the old cluster had configured on pg-primary (virtual machine rocky9-a) -------
```bash
cd ~

# Active (non-comment) settings in the three config files of the OLD cluster
# password=*** hides a password if there is one
echo "=== postgresql.conf ==="
sudo sed 's/#.*//' /var/lib/pgsql/18/data/postgresql.conf | grep -v '^\s*$'

echo "=== postgresql.auto.conf ==="
sudo grep -v '^\s*#' /var/lib/pgsql/18/data/postgresql.auto.conf | sed 's/password=[^ ]* /password=*** /'

echo "=== pg_hba.conf ==="
sudo sed 's/#.*//' /var/lib/pgsql/18/data/pg_hba.conf | grep -v '^\s*$'
```

### Step 8: Move the configuration and start 19 on pg-primary (virtual machine rocky9-a) -------
```bash
# Settings made with ALTER SYSTEM and the access rules move over unchanged
sudo -u postgres cp /var/lib/pgsql/18/data/postgresql.auto.conf /var/lib/pgsql/19/data/postgresql.auto.conf
sudo -u postgres cp /var/lib/pgsql/18/data/pg_hba.conf /var/lib/pgsql/19/data/pg_hba.conf
sudo -u postgres chmod 600 /var/lib/pgsql/19/data/postgresql.auto.conf /var/lib/pgsql/19/data/pg_hba.conf

# Control: the active lines of postgresql.conf should be the same in both versions
# (no output = identical; any lines shown are version differences, show them to me)
diff <(sudo sed 's/#.*//' /var/lib/pgsql/18/data/postgresql.conf | grep -v '^\s*$') <(sudo sed 's/#.*//' /var/lib/pgsql/19/data/postgresql.conf | grep -v '^\s*$')

# Two versions must not fight for port 5432: 18 is switched off for good, 19 on
sudo systemctl disable postgresql-18
sudo systemctl enable --now postgresql-19
sudo systemctl status postgresql-19 --no-pager | head -5

# Is the shop there? Version 19, and the same data as before (9 products, 1 order)
sudo -u postgres psql -c "SELECT version();"
sudo -u postgres psql -d shop -c "SELECT 'products' AS tbl, count(*) FROM public.products UNION ALL SELECT 'orders', count(*) FROM sales.orders;"
```

### Step 9: After the upgrade on the primary on pg-primary (virtual machine rocky9-a) -------
```bash
cd /tmp

# The settings we copied are active in 19
sudo -u postgres psql -c "SHOW shared_preload_libraries;"
sudo -u postgres psql -c "SHOW log_statement;"

# pg_upgrade does not transfer optimizer statistics: rebuild the missing ones (fast, in stages)
sudo -u postgres /usr/pgsql-19/bin/vacuumdb --all --analyze-in-stages --missing-stats-only

# Extensions: version before, update script from pg_upgrade, version after
sudo -u postgres psql -d shop -c "SELECT extname, extversion FROM pg_extension;"
sudo -u postgres psql -f /tmp/update_extensions.sql
sudo -u postgres psql -d shop -c "SELECT extname, extversion FROM pg_extension;"
```

### Step 10: Rebuild the replica on 19 on pg-replica (virtual machine rocky9-b) ---
```bash
# Directories for the 19 replica, same layout as on the primary
sudo mkdir -p /var/lib/pgsql/19/data /pgwal/19
sudo chown postgres:postgres /var/lib/pgsql/19 /var/lib/pgsql/19/data /pgwal/19
sudo chmod 700 /var/lib/pgsql/19/data /pgwal/19
sudo restorecon -Rv /var/lib/pgsql/19 /pgwal/19

# Fresh copy from the new primary; -C -S creates the slot replica1 (slots are not carried over by pg_upgrade)
# It asks for the password of the role replicator: type it, do not paste it in the chat
sudo -u postgres /usr/pgsql-19/bin/pg_basebackup -h 192.168.122.28 -U replicator -W -D /var/lib/pgsql/19/data --waldir=/pgwal/19 -X stream -R -C -S replica1 -P

# The copy brought the PRIMARY's listen_addresses (.28): set this machine's own address (.29)
sudo -u postgres sed -i "s/^listen_addresses.*/listen_addresses = 'localhost,192.168.122.29'/" /var/lib/pgsql/19/data/postgresql.auto.conf
sudo grep -E "^(listen_addresses|primary_)" /var/lib/pgsql/19/data/postgresql.auto.conf | sed 's/password=[^ ]* /password=*** /'

# 18 off for good, 19 on
sudo systemctl disable postgresql-18
sudo systemctl enable --now postgresql-19

# Expected: t, streaming, and port 5432 listening on 127.0.0.1 and 192.168.122.29
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"
sudo -u postgres psql -c "SELECT status FROM pg_stat_wal_receiver;"
sudo ss -tlnp | grep 5432
```
### on pg-primary (virtual machine rocky9-a) -------
```bash
# Expected: 192.168.122.29 streaming with equal positions
sudo -u postgres psql -c "SELECT client_addr, state, sent_lsn, replay_lsn FROM pg_stat_replication;"
sudo -u postgres psql -c "SHOW shared_preload_libraries;"
```

### Step 11: Clean up the old version on pg-primary (virtual machine rocky9-a) -------
```bash
cd /tmp

# Complete the optimizer statistics (second command suggested by pg_upgrade)
sudo -u postgres /usr/pgsql-19/bin/vacuumdb --all --analyze-only

# What exactly will the cleanup script delete?
sudo cat /tmp/delete_old_cluster.sh
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Delete the old 18 data directory (link mode: 19 keeps all its data)
sudo -u postgres sh /tmp/delete_old_cluster.sh

# The shop is still fine after the cleanup (expect 1)
sudo -u postgres psql -d shop -c "SELECT count(*) FROM sales.orders;"

# Leftovers: the old directory and the old WAL on the other disk
ls -la /var/lib/pgsql/18
sudo ls /pgwal

# Proof that the 19 cluster uses its own WAL directory (expect: pg_wal -> /pgwal/19)
sudo ls -l /var/lib/pgsql/19/data/pg_wal

# What is left of the old data directory (expect nothing inside)
sudo ls -la /var/lib/pgsql/18

# Remove the empty directory and the old WAL
sudo rmdir /var/lib/pgsql/18
sudo rm -rf /pgwal/18

# Expect only 19 left, and the disks are lighter
sudo ls /pgwal
df -h /pgwal

```

### on pg-replica (virtual machine rocky9-b) ---
```bash
# Again the proof that 19 uses /pgwal/19
sudo ls -l /var/lib/pgsql/19/data/pg_wal

# Remove the old 18 cluster completely (data and WAL), PostgreSQL 18 service is stopped and disabled
sudo rm -rf /var/lib/pgsql/18 /pgwal/18

sudo ls /var/lib/pgsql /pgwal
df -h /pgwal /var/lib/pgsql
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Empty folder left by the old package, then the directory itself
sudo rmdir /var/lib/pgsql/18/backups /var/lib/pgsql/18
sudo ls /var/lib/pgsql
```

### Step 12: Move the packages from 18 to 19
### on pg-primary (virtual machine rocky9-a) -------
### then
### on pg-replica (virtual machine rocky9-b) ---
```bash
# Remove the old 18 packages (read the list dnf shows, then answer y)
sudo dnf remove 'postgresql18*'

# From now on the repository for 19 is the active one, the one for 18 is off
sudo dnf config-manager --set-enabled pgdg19
sudo dnf config-manager --set-disabled pgdg18

# Expected: pgdg-common and pgdg19 among the repositories, and only 19 packages installed
sudo dnf repolist
rpm -qa 'postgresql*'
```

### Step 13: Snapshots of the finished pair on (Arch linux at host machine) ------------
```bash
# Stop the replica first, then the primary, and wait until both are really off
sudo virsh shutdown rocky9-b
while sudo virsh domstate rocky9-b | grep -q running; do sleep 2; done
sudo virsh shutdown rocky9-a
while sudo virsh domstate rocky9-a | grep -q running; do sleep 2; done

# Snapshots of both (one pair)
sudo virsh snapshot-create-as rocky9-a clean-11-upgraded
sudo virsh snapshot-create-as rocky9-b clean-11-upgraded
sudo virsh snapshot-list rocky9-a
sudo virsh snapshot-list rocky9-b

# Start the primary first, then the replica
sudo virsh start rocky9-a
sudo virsh start rocky9-b
```

```bash

```

# 12 - Failure drills

```text
Machine	                IP	            Role
pg-replica (rocky9-b)	192.168.122.29	main server
pg-primary (rocky9-a)	192.168.122.28	replica
```

## Start in this sequence
```bash
sudo virsh list --all
sudo virsh start rocky9-b
sudo virsh start rocky9-a
```

## Situation 1 - human failore in pg_hba.conf on pg-replica (virtual machine rocky9-b) ---
```bash
# Expected: f (not a replica) and the replica 192.168.122.28 in state "streaming"
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"
sudo -u postgres psql -c "SELECT client_addr, state FROM pg_stat_replication;"

# The habit of every DBA: a backup copy before touching the file
sudo -u postgres cp /var/lib/pgsql/18/data/pg_hba.conf /var/lib/pgsql/18/data/pg_hba.conf.bak

# The accident: a typo in the database name of the shop rule (shop -> shopp)
sudo -u postgres sed -i -E 's/^(host\s+)shop(\s+shop_app)/\1shopp\2/' /var/lib/pgsql/18/data/pg_hba.conf
sudo systemctl reload postgresql-18
```

### Try to connect and get data on (Arch linux at host machine) ------------
```bash
# FATAL: no pg_hba.conf entry for host "192.168.122.1", user "shop_app", database "shop"
psql -h 192.168.122.29 -U shop_app -d shop -c "SELECT count(*) FROM products;"
```

### on pg-replica (virtual machine rocky9-b) ---
```bash
# The same message is in the log
sudo tail -5 /var/lib/pgsql/18/data/log/$(sudo ls -t /var/lib/pgsql/18/data/log | head -1)

# The rules as PostgreSQL reads them now: look at the database column of the shop_app line
sudo -u postgres psql -c "SELECT line_number, database, user_name, address, error FROM pg_hba_file_rules WHERE address LIKE '192.168%';"

# What exactly changed compared with the backup
sudo diff /var/lib/pgsql/18/data/pg_hba.conf.bak /var/lib/pgsql/18/data/pg_hba.conf


# Repair -----
# Restore the file from the backup, reload, remove the backup copy
sudo -u postgres cp /var/lib/pgsql/18/data/pg_hba.conf.bak /var/lib/pgsql/18/data/pg_hba.conf
sudo systemctl reload postgresql-18
sudo -u postgres rm /var/lib/pgsql/18/data/pg_hba.conf.bak
```

### Try to connect and get data on (Arch linux at host machine) ------------
```bash
# FATAL: no pg_hba.conf entry for host "192.168.122.1", user "shop_app", database "shop"
psql -h 192.168.122.29 -U shop_app -d shop -c "SELECT count(*) FROM products;"
```


## Situation 2 - PostgreSQL process is down (This is power off equivalent )

### Preparation on pg-primary (virtual machine rocky9-a) -------
```bash
# Cut the replica off from the primary: an empty connection string stops streaming (it simulates a network failure)
sudo -u postgres psql -c "ALTER SYSTEM SET primary_conninfo = '';"
sudo -u postgres psql -c "SELECT pg_reload_conf();"

# Wait about 10 seconds. No WAL receiver anymore (expected: 0 rows)
sudo -u postgres psql -c "SELECT status FROM pg_stat_wal_receiver;"

# The last WAL position the replica has received
sudo -u postgres psql -c "SELECT pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn();"
```

### on pg-replica (virtual machine rocky9-b) ---
```bash
# After a crash an old primary must never start by itself (two servers accepting writes = split brain)
sudo systemctl disable postgresql-18

# The last order: committed on the primary, it never reaches the replica
sudo -u postgres psql -d shop -c "INSERT INTO products (name, price) VALUES ('Last order', 5.55);"

# Remember the WAL position and the time of this commit
sudo -u postgres psql -c "SELECT pg_current_wal_lsn(), now();"
```

### on (Arch linux at host machine) ------------
```bash
# Power cut: the VM stops instantly, like pulling the plug (it does not delete the VM)
sudo virsh destroy rocky9-b
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Still a replica (expected: t)
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"

# The last order is NOT here (expected: 0 rows)
sudo -u postgres psql -d shop -c "SELECT * FROM products WHERE name = 'Last order';"

# Last transaction applied here and its time
sudo -u postgres psql -c "SELECT pg_last_wal_replay_lsn(), pg_last_xact_replay_timestamp();"
```

### on (Arch linux at host machine) ------------
```bash
sudo virsh start rocky9-b
```

### on pg-replica (virtual machine rocky9-b) ---
```bash
# PostgreSQL must not be running (expected: inactive)
systemctl is-active postgresql-18

# Control file: "in production" means it was not shut down cleanly
sudo -u postgres /usr/pgsql-18/bin/pg_controldata /var/lib/pgsql/18/data | grep -E "cluster state|Latest checkpoint location|REDO WAL file"

# The WAL files on the separate disk
sudo ls -l /pgwal/18

# The records after the last position the replica received (0/F0023B0), only data changes and commits
sudo -u postgres /usr/pgsql-18/bin/pg_waldump -p /pgwal/18 -s 0/F0023B0 00000002000000000000000F | grep -E "INSERT|UPDATE|DELETE|COMMIT"
```

### Power is back: on pg-replica (virtual machine rocky9-b) ---
```bash
# Power is back: start it, it recovers from its own WAL
sudo systemctl start postgresql-18
sudo grep -E "not properly shut down|redo starts|redo done|ready to accept" /var/lib/pgsql/18/data/log/$(sudo ls -t /var/lib/pgsql/18/data/log | head -1) | tail -4

# The last order must be here
sudo -u postgres psql -d shop -c "SELECT * FROM products WHERE name = 'Last order';"

# Put the auto-start back
sudo systemctl enable postgresql-18
```

### Return the network for replication on pg-primary (virtual machine rocky9-a) -------
```bash
read -s -p "replicator password: " RPW; echo
sudo -u postgres psql -c "ALTER SYSTEM SET primary_conninfo = 'user=replicator password=$RPW host=192.168.122.29 port=5432';"
unset RPW
sudo -u postgres psql -c "SELECT pg_reload_conf();"


# 10 seconds sleep


# Expected: streaming
sudo -u postgres psql -c "SELECT status FROM pg_stat_wal_receiver;"
# Expected: the order is here now
sudo -u postgres psql -d shop -c "SELECT * FROM products WHERE name = 'Last order';"
```

### on pg-replica (virtual machine rocky9-b) ---
```bash
# Expected: streaming, sent_lsn equal to replay_lsn
sudo -u postgres psql -c "SELECT client_addr, state, sent_lsn, replay_lsn FROM pg_stat_replication;"
```


## Switch roles of two servers for usefulness

### on pg-replica (virtual machine rocky9-b) ---
```bash
# Clean stop: it first sends everything, including the shutdown checkpoint, to the replica
sudo systemctl stop postgresql-18
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Everything received and applied? The two positions must be equal
sudo -u postgres psql -c "SELECT pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn();"

# Promote it: it becomes the primary again
sudo -u postgres psql -c "SELECT pg_promote();"

# Expected: f
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"

# Checkpoint after promotion
sudo -u postgres psql -c "CHECKPOINT;"

# The slot for the replica (it was dropped earlier, so create it again)
sudo -u postgres psql -c "SELECT pg_create_physical_replication_slot('replica1');"
```

### on pg-replica (virtual machine rocky9-b) ---
```bash
# Its old settings from the first replication are still in the file: host .28 and slot replica1 (password hidden)
sudo grep -E "^primary_" /var/lib/pgsql/18/data/postgresql.auto.conf | sed 's/password=[^ ]* /password=*** /'

# Marker file: start as a replica
sudo -u postgres touch /var/lib/pgsql/18/data/standby.signal

# Start it
sudo systemctl start postgresql-18

# Expected: t, and status streaming
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"
sudo -u postgres psql -c "SELECT status FROM pg_stat_wal_receiver;"

# The log shows that it follows the new timeline (3)
sudo grep -E "new timeline|new target timeline|started streaming" /var/lib/pgsql/18/data/log/$(sudo ls -t /var/lib/pgsql/18/data/log | head -1) | tail -3
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Expected: 192.168.122.29 in state streaming, equal positions
sudo -u postgres psql -c "SELECT client_addr, state, sent_lsn, replay_lsn FROM pg_stat_replication;"
```

### Cleaning
### on pg-primary (virtual machine rocky9-a) -------

```bash
# Leftover settings from the time it was a replica
sudo -u postgres psql -c "ALTER SYSTEM RESET primary_conninfo;"
sudo -u postgres psql -c "ALTER SYSTEM RESET primary_slot_name;"
sudo -u postgres psql -c "SELECT pg_reload_conf();"
```

### on pg-replica (virtual machine rocky9-b) ---
```bash
# See which slots exist; "pg_primary" was made for the time it was the primary
sudo -u postgres psql -c "SELECT slot_name, active FROM pg_replication_slots;"

# Drop the unused slot, otherwise it holds WAL
sudo -u postgres psql -c "SELECT pg_drop_replication_slot('pg_primary');"
```

### Snapshots on (Arch linux at host machine) ------------
```bash
# Stop the replica first, then the primary, and wait until both are really off
sudo virsh shutdown rocky9-b
while sudo virsh domstate rocky9-b | grep -q running; do sleep 2; done
sudo virsh shutdown rocky9-a
while sudo virsh domstate rocky9-a | grep -q running; do sleep 2; done

# Snapshots of both (same name: they are one pair)
sudo virsh snapshot-create-as rocky9-a clean-12-roles-restored
sudo virsh snapshot-create-as rocky9-b clean-12-roles-restored

# Check that both exist
sudo virsh snapshot-list rocky9-a
sudo virsh snapshot-list rocky9-b

# Start the primary first, then the replica
sudo virsh start rocky9-a
sudo virsh start rocky9-b
```


## Situation 3 - Replica off > Primary get filled up and block

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Free space on the WAL disk and how many WAL files exist now
df -h /pgwal
sudo ls /pgwal/18 | wc -l

# The slot: active = t, and how much WAL it retains
sudo -u postgres psql -c "SELECT slot_name, active, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained FROM pg_replication_slots;"
```

### on pg-replica (virtual machine rocky9-b) ---
```bash
# Replica goes away; the slot on the primary stays
sudo systemctl stop postgresql-18
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Expected: active = f
sudo -u postgres psql -c "SELECT slot_name, active, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained FROM pg_replication_slots;"
```

### Load and watch on pg-primary (virtual machine rocky9-a) -------
```bash
# Write about 500 MB of WAL (500 messages of 1 MB each)
sudo -u postgres psql -c "SELECT count(*) FROM (SELECT pg_logical_emit_message(false, 'fill', repeat('x', 1024*1024)) FROM generate_series(1, 500)) s;"

# Force a checkpoint: normally this would let old WAL be recycled
sudo -u postgres psql -c "CHECKPOINT;"

# Now look at the same three things as before
df -h /pgwal
sudo ls /pgwal/18 | wc -l
sudo -u postgres psql -c "SELECT slot_name, active, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained FROM pg_replication_slots;"
```

### Disk fill up on pg-primary (virtual machine rocky9-a) -------
```bash
    # Optional, in a second terminal: watch the disk fill every 2 seconds
    watch -n 2 df -h /pgwal
```

```bash
# Write about 4 GB of WAL: the disk will run out before this finishes
sudo -u postgres psql -c "SELECT count(*) FROM (SELECT pg_logical_emit_message(false, 'fill', repeat('x', 1024*1024)) FROM generate_series(1, 4000)) s;"
```

```bash
# Disk state
df -h /pgwal

# Service state (systemd may keep trying to start it)
sudo systemctl status postgresql-18 --no-pager | head -15

# What PostgreSQL itself says
sudo tail -n 15 /var/lib/pgsql/18/data/log/$(sudo ls -t /var/lib/pgsql/18/data/log | head -1)
```

### Give more space on pg-primary (virtual machine rocky9-a) -------
```bash
# Stop the restart loop while we fix the disk
sudo systemctl stop postgresql-18

# Free space in the volume group (column VFree)
sudo vgs vg_pgwal

# Grow the volume by 500 MB and the XFS filesystem with it (-r), online
sudo lvextend -r -L +500M /dev/vg_pgwal/lv_pgwal
df -h /pgwal

# Start again: crash recovery can now finish
sudo systemctl start postgresql-18
sudo -u postgres psql -c "SELECT slot_name, active, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained FROM pg_replication_slots;"
```

### Release the slot with WAL in it on pg-primary (virtual machine rocky9-a) -------
```bash
# Server is healthy and writable: expect f
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"

# Drop the slot: the primary no longer has to keep WAL for the replica
sudo -u postgres psql -c "SELECT pg_drop_replication_slot('replica1');"

# Checkpoint: old WAL files can now be removed or recycled
sudo -u postgres psql -c "CHECKPOINT;"

# Disk and file count again
df -h /pgwal
sudo ls /pgwal/18 | wc -l
```

### Set limit to slot and then get lost on pg-primary (virtual machine rocky9-a) -------
```bash
# A slot may hold at most 1 GB of WAL; beyond that the slot is dropped as "lost", the primary survives
sudo -u postgres psql -c "ALTER SYSTEM SET max_slot_wal_keep_size = '1GB';"
sudo -u postgres psql -c "SELECT pg_reload_conf();"

# Confirm the setting is active
sudo -u postgres psql -c "SHOW max_slot_wal_keep_size;"
```

### Create new Replica on pg-replica (virtual machine rocky9-b) ---
```bash
# Make sure PostgreSQL is stopped here
sudo systemctl stop postgresql-18

# Empty the old data directory and the WAL directory (the folders themselves stay)
sudo find /var/lib/pgsql/18/data -mindepth 1 -delete
sudo find /pgwal/18 -mindepth 1 -delete

# Fresh copy from the primary: -R writes standby.signal and primary_conninfo, -C -S creates the slot replica1
# It asks for the password of the role replicator: type it, do not paste it in the chat
sudo -u postgres /usr/pgsql-18/bin/pg_basebackup -h 192.168.122.28 -U replicator -W -D /var/lib/pgsql/18/data --waldir=/pgwal/18 -X stream -R -C -S replica1 -P

# Start as a replica
sudo systemctl start postgresql-18

# Expected: t and streaming
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"
sudo -u postgres psql -c "SELECT status FROM pg_stat_wal_receiver;"
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Expected: the replica 192.168.122.29 streaming, and the slot replica1 active with small retained WAL
sudo -u postgres psql -c "SELECT client_addr, state, sent_lsn, replay_lsn FROM pg_stat_replication;"
sudo -u postgres psql -c "SELECT slot_name, active, wal_status, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained FROM pg_replication_slots;"
```

## Situation 4 - Restore database for time

### on (Arch linux at host machine) ------------
```bash
# Which backups do we already have
ls -lh ~/pg-backups
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Databases and their size
sudo -u postgres psql -c "\l+ shop"

# Tables in the shop database, with row counts for later comparison
sudo -u postgres psql -d shop -c "SELECT schemaname, relname, n_live_tup FROM pg_stat_user_tables ORDER BY 1, 2;"
```

### New dump on pg-primary (virtual machine rocky9-a) -------
```bash
# Real row counts before the "incident"
sudo -u postgres psql -d shop -c "SELECT 'products' AS tbl, count(*) FROM public.products UNION ALL SELECT 'orders', count(*) FROM sales.orders;"

# Columns of the orders table (needed for the next step)
sudo -u postgres psql -d shop -c "\d sales.orders"

# Fresh custom-format dump; the redirect is done by your own shell, so the file is yours
sudo -u postgres pg_dump -Fc shop > ~/shop_2026-12-22.dump
ls -lh ~/shop_2026-12-22.dump
```

### on (Arch linux at host machine) ------------
```bash
# Take the dump to the backup folder and lock its permissions
scp pg-primary:shop_2026-12-22.dump ~/pg-backups/
chmod 600 ~/pg-backups/shop_2026-12-22.dump
ls -lh ~/pg-backups
```

### on pg-primary (virtual machine rocky9-a) -------
```bash 
# The copy on the VM is no longer needed
rm ~/shop_2026-12-22.dump
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# A new order AFTER the dump (copies product_id from an existing order, so no guessing)
sudo -u postgres psql -d shop -c "INSERT INTO sales.orders (product_id, qty) SELECT product_id, 1 FROM sales.orders LIMIT 1;"
sudo -u postgres psql -d shop -c "SELECT count(*) FROM sales.orders;"
```

### Incident ------
```bash
# THE INCIDENT: someone drops the database by mistake (FORCE kicks out any open connections)
sudo -u postgres psql -c "DROP DATABASE shop WITH (FORCE);"
date

# Confirm: the database is gone
sudo -u postgres psql -c "\l"
```

### on pg-replica (virtual machine rocky9-b) ---
```bash
# Expected: shop is gone here too, the DROP was replicated
sudo -u postgres psql -c "\l"
```

### on (Arch linux at host machine) ------------
```bash
# Take the fresh dump to the VM
scp ~/pg-backups/shop_2026-12-22.dump pg-primary:
```

### on pg-primary (virtual machine rocky9-a) -------
```bash
# Restore: -C recreates the database with its original owner and privileges, then loads the data
# The file is read by your own shell (stdin), so postgres does not need access to your home
sudo -u postgres pg_restore -C -d postgres --exit-on-error < ~/shop_2026-12-22.dump

# After a restore the planner statistics are empty: refresh them
sudo -u postgres psql -d shop -c "ANALYZE;"

# Stop the clock
date

# Check: database, owner and privileges are back, and the data
sudo -u postgres psql -c "\l shop"
sudo -u postgres psql -d shop -c "SELECT 'products' AS tbl, count(*) FROM public.products UNION ALL SELECT 'orders', count(*) FROM sales.orders;"

# Clean up the dump on the VM
rm ~/shop_2026-12-22.dump
```

### on pg-replica (virtual machine rocky9-b) ---
```bash
sudo -u postgres psql -d shop -c "SELECT count(*) FROM sales.orders;"
```

### on (Arch linux at host machine) ------------
```bash
systemctl is-active sshd
ls /etc/ssh/sshd_config.d/99-pgarchive.conf
```

### Snapshots on (Arch linux at host machine) ------------
```bash
# Snapshots of both (same name: they are one pair)
sudo virsh snapshot-create-as rocky9-a clean-12-failure-drills
sudo virsh snapshot-create-as rocky9-b clean-12-failure-drills

# Check that both exist
sudo virsh snapshot-list rocky9-a
sudo virsh snapshot-list rocky9-b
```
