# PostgreSQL Administration Laboratory
Hands-on PostgreSQL administration lab on Rocky Linux 9, done the traditional
way: no Docker, no installers that hide the steps. Everything is installed,
initialized, configured and broken on purpose by hand, to understand what
automation normally does behind the scenes.

## Environment
| Component  | Details                                            |
|------------|----------------------------------------------------|
| Host       | Arch Linux, ThinkPad T14 Gen 1 (i5, 16 GB RAM)     |
| Hypervisor | KVM + libvirt + virt-manager                       |
| Guest OS   | Rocky Linux 9.9 (minimal install)                  |
| Database   | PostgreSQL from the official PGDG repository (version: TBD) |
| VM sizing (pg-primary) | 2 vCPU, 4 GB RAM, 15 GB system disk, 10 GB data disk, 5 GB WAL disk |
| Backup server (pg-backup) | 1 vCPU, 2 GB RAM, 10 GB backup disk |

## Topology
```
Arch Linux host (KVM/libvirt)
├── pg-primary   Rocky 9   PostgreSQL primary
├── pg-replica   Rocky 9   PostgreSQL standby (planned)
└── pg-backup    Rocky 9   Backup and WAL archive server (planned)
```

## Roadmap
- [x] [01 - Virtual machine with Rocky Linux]
  - KVM/libvirt setup, Rocky 9 minimal install, static IP (libvirt DHCP reservation)
  - Sudo user, SSH keys, system update, time sync (chrony)
  - Storage layout of pg-primary (LVM + XFS on separate disks):
    - `vda`: `/`, OS and PostgreSQL binaries (Rocky is ~2.2 GB after update, 12-15 GB is enough)
    - `vdb` 10 GB: `/var/lib/pgsql`, data directory
    - `vdc` 5 GB: `/pgwal`, WAL (`initdb --waldir`)
  - Backups live on a separate server (pg-backup, 10 GB disk `/pgbackup`), created later
  - Extending a logical volume online, snapshot of the clean state

- [ ] [02 - Installation]
  - PGDG repository, disabling the built-in PostgreSQL module
  - Installing server packages with dnf

- [ ] [03 - Cluster initialization]
  - Manual `initdb` as the postgres user
  - Encoding, locale, data checksums, WAL segment size
- [ ] [04 - Service and network access]
  - systemd unit, first `psql` connection
  - `postgresql.conf` (listen_addresses), `pg_hba.conf`
  - firewalld and SELinux
- [ ] [05 - Data directory internals]
  - `base/`, `global/`, `pg_wal/`, `PG_VERSION`, `pg_control`
  - `pg_controldata`, `pg_waldump`, WAL segments as real files
  - Relation to shared buffers, WAL buffers and checkpoints
- [ ] [06 - Roles and databases]
  - Roles, privileges, databases, schemas
  - Authentication methods (scram-sha-256)
- [ ] [07 - Backup and restore]
  - Logical: `pg_dump`, `pg_dumpall`, `pg_restore`
  - Physical: `pg_basebackup`
- [ ] [08 - WAL archiving and PITR]
  - `archive_mode`, `archive_command`, `restore_command`
  - Point-in-time recovery to a chosen timestamp
- [ ] [09 - Streaming replication]
  - Second VM as a standby, replication slots
  - Promotion, failover test, `pg_rewind`
- [ ] [10 - Maintenance and monitoring]
  - VACUUM, autovacuum, ANALYZE, REINDEX
  - `pg_stat_activity`, `pg_stat_replication`, `pg_stat_statements`, logs
- [ ] [11 - Upgrades]
  - Minor updates with dnf, major upgrade with `pg_upgrade`
- [ ] [12 - Failure drills]
  - Full disk caused by WAL, killed primary, wrong `pg_hba.conf`,
    lost replica, restoring from backup under time pressure

## Problems and solutions
/var/lib/pgsql #get labels automatically (restorecon)
/pgwal and /pgbackup are not standart paths for this semanage fcontext + restorecon

