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
| Database   | PostgreSQL from the official PGDG repository (version: 18.7) and then version: 19.0, upgraded from 18.7 |
| VM sizing (pg-primary) | 2 vCPU, 4 GB RAM, 15 GB system disk, 10 GB data disk, 5 GB WAL disk |
| VM sizing (pg-replica) | 2 vCPU, 4 GB RAM, 10 GB system disk, 10 GB data disk, 5 GB WAL disk |

## Topology
```
Arch Linux host (KVM/libvirt)
├── pg-primary   Rocky 9   PostgreSQL 19 primary (192.168.122.28)
├── pg-replica   Rocky 9   PostgreSQL 19 streaming standby (192.168.122.29)
└── ~/pg-backups on the host: backups and WAL archive, outside the VMs and the repository
```

## Roadmap
- [x] [01 - Virtual machine with Rocky Linux]
  - KVM/libvirt setup, Rocky 9 minimal install, static IP (libvirt DHCP reservation)
  - Sudo user, SSH keys, system update, time sync (chrony)
  - Storage layout of pg-primary (LVM + XFS on separate disks):
    - `vda`: `/`, OS and PostgreSQL binaries (Rocky is ~2.2 GB after update, 12-15 GB is enough)
    - `vdb` 10 GB: `/var/lib/pgsql`, data directory
    - `vdc` 5 GB: `/pgwal`, WAL (`initdb --waldir`)
  - Backups live on the host
  - Extending a logical volume online, snapshot of the clean state

- [x] [02 - Install PostgreSQL]
  - Official PGDG repository for Rocky 9, built-in PostgreSQL module disabled
  - PostgreSQL 18 chosen: mature release (19 is only weeks old). Repositories of the other versions are disabled, so the major version cannot change by accident
  - `postgresql18-server` installed with dnf; the service is installed but not initialized or started

- [x] [03 - Cluster initialization]
  - Disks prepared for PostgreSQL: owner `postgres`, mode 700, SELinux label `postgresql_db_t` (`semanage fcontext` + `restorecon`)
  - Manual `initdb` as the postgres user: UTF-8, `en_US.UTF-8`, data checksums, WAL on a separate disk (`--waldir=/pgwal/18`)
  - Secure authentication from the start (`peer` locally, `scram-sha-256` over the network)

- [x] [04 - Service and network access]
  - systemd service enabled and started, first `psql` connection as `postgres` (peer authentication)
  - `listen_addresses` limited to localhost and the VM address (not `*`)
  - `pg_hba.conf` rule for the lab subnet only (`192.168.122.0/24`, `scram-sha-256`)
  - firewalld: `postgresql` service opened
  - Remote connection from the host with the admin role `manager`

- [x] [05 - Data directory internals]
  - Data directory layout: `base/`, `global/`, `pg_wal` (symlink to the WAL disk), `PG_VERSION`, `pg_control`
  - `pg_controldata`: cluster state, checkpoint location, checksums, block and WAL segment size
  - A table is a real file (`base/<database>/<file>`), a multiple of the 8 KB page size
  - `pg_waldump`: INSERT and COMMIT records of one change, full page write after a checkpoint
  - Relation to shared buffers, WAL buffers and checkpoints (change in memory, WAL on commit, data file at checkpoint)

- [x] [06 - Roles and databases]
  - Owner, application and read-only roles; database owned by a non-login group role
  - Table and schema privileges (`GRANT`), tested with real `permission denied` errors
  - `pg_hba.conf` narrowed: application roles only to their own database, admin role separate

- [x] [07 - Backup and restore]
  - Logical: `pg_dump` of one database, restored into a new database and compared by row counts; one schema restored after an accidental `DROP TABLE`
  - `pg_dumpall --globals-only` for the roles (contains password hashes, kept out of git)
  - Dedicated backup role with `REPLICATION` and its own `pg_hba.conf` rule
  - Physical: `pg_basebackup` (tar, compressed, WAL streamed), checked with `pg_verifybackup`
  - Backups are stored on the host, outside the VM and outside the repository

- [x] [08 - WAL archiving and PITR]
  - Continuous WAL archiving from the VM to the host via SSH (`archive_mode = on`, `archive_command`), verified with `pg_switch_wal()` and `pg_stat_archiver`
  - Base backup taken in plain format (`pg_basebackup -Fp -Xs`) and verified with `pg_verifybackup`
  - Inspected WAL records with `pg_waldump` to pinpoint exact transaction `COMMIT` timestamps before and after an accidental `DELETE`
  - Isolated PITR on the host (custom port, `listen_addresses = ''`, `archive_mode = off`, `postgresql.auto.conf` cleared) using `recovery.signal`, `restore_command`, `recovery_target_time`, and `recovery_target_action = 'pause'`
  - Surgical recovery: extracted the restored table from the paused test instance (`pg_dump --data-only`) and imported it back into the live VM database

- [x] [09 - Streaming replication]
  - Second VM (pg-replica) with the same disk layout as the primary
  - Dedicated role `replicator` (REPLICATION) and a `pg_hba.conf` rule for the replica address only
  - `pg_basebackup -R -C -S replica1`: copies the cluster, creates the replication slot, writes `standby.signal`
  - Verified: `pg_stat_replication` (streaming), a row inserted on the primary appears on the replica, writes on the replica are refused
  - Failover: primary stopped, replica promoted with `pg_promote()` (timeline 2), it accepts writes
  - Old primary returned as a replica of the new one (`pg_rewind` reported no rewind needed after a clean stop, `standby.signal`, new slot); roles swapped, hostnames did not, later switched back with a planned switchover (clean stop of the new primary, pg_promote on the old one)

- [x] [10 - Maintenance and monitoring]
  - Logging: `log_line_prefix` with user, database, application and host; `log_statement = 'ddl'` records every CREATE/ALTER/DROP; `log_min_duration_statement` records slow queries
  - Slow queries: `pg_stat_statements` finds the costly ones (check total time, not only average); `EXPLAIN (ANALYZE)` shows how a query runs; a missing index on 3M rows turned 133 ms (Seq Scan) into 0.09 ms (Index Scan), at the cost of 194 MB of disk
  - Vacuum: `UPDATE`/`DELETE` leave dead rows; a 1M-row table doubled from 35 MB to 70 MB after one `UPDATE`; `VACUUM` frees the space inside the table (no shrink, no growth on the next update), `VACUUM FULL` returns it to the disk (exclusive lock); `autovacuum` cleaned the table by itself within a minute
  - Daily checks: `pg_stat_activity` (who is connected, `idle in transaction`), `pg_blocking_pids()` finds who blocks whom, `pg_terminate_backend()` ends the culprit; prevention with `idle_in_transaction_session_timeout`
  - Replica configuration: `ALTER SYSTEM` settings are local to each server, so the logging, `pg_stat_statements` and timeout settings were applied on the replica too (contrib package first, then restart)

- [x] [11 - Upgrades]
  - Minor update: both nodes put on 18.6 with `dnf downgrade`, then updated to 18.7 with `dnf update`, replica first, then the primary; the package restarts the service by itself, so the maintenance window starts at the update, not at a manual restart
  - Major upgrade 18 -> 19 with `pg_upgrade --link`: new empty cluster with the same `initdb` options, `--check` dry run, real upgrade in link mode (seconds, the old cluster is unusable afterwards), configuration copied by hand, statistics rebuilt with `vacuumdb`, extensions updated, replica rebuilt with `pg_basebackup`, old cluster and packages removed, repository switched from 18 to 19

- [x] [12 - Failure drills]
  - Wrong `pg_hba.conf` (typo in the database name): diagnosed from the log and `pg_hba_file_rules`, fixed from a backup copy
  - `kill -9` of the postmaster: systemd restart, crash recovery, no data lost
  - Power cut with an unreplicated commit: compared WAL positions on both sides, the last commit was missing on the replica until the primary came back
  - Full WAL disk: an unused replication slot kept WAL until `/pgwal` was 100%, the primary could not start; fixed with `lvextend -r`, dropped the slot, rebuilt the replica; prevention: `max_slot_wal_keep_size`
  - `DROP DATABASE shop`: restored from a `pg_dump -Fc` with `pg_restore -C` in about 2.5 minutes; the replica is not a backup (the DROP replicated), and orders made after the dump were lost


## Problems and solutions
/var/lib/pgsql #get labels automatically (restorecon)
/pgwal and /pgbackup are not standart paths for this semanage fcontext + restorecon

## Lessons learned
- Do not name replication nodes by role (`pg-primary`, `pg-replica`): roles swap after a failover or switchover and the names start to lie. Use neutral names (`pg01`, `pg02`) and track the current roles separately.
- A replication slot with no consumer keeps WAL forever and can fill the WAL disk and stop the primary. Set `max_slot_wal_keep_size`, monitor `pg_replication_slots` and disk usage, and never delete files from `pg_wal` by hand.
- A replica is not a backup: destructive commands replicate. A dump restores only up to the moment it was taken; to recover newer data you need continuous WAL archiving (PITR) kept switched on.
- ALTER SYSTEM write into postgresql.auto.conf on particular server, it doesn't replicate
- `pg_upgrade` moves the data only: configuration files and statistics are not carried over and a physical replica is not upgraded, it is rebuilt. After the upgrade, switch the package repository to the new major version, or the new cluster never receives updates.
- `pg_basebackup` copies the primary's `postgresql.auto.conf` to the replica, including node-specific settings such as `listen_addresses`: check them after every rebuild.

