#!/bin/sh
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
#
# single-node Slurm: munge, optionally mariadb + slurmdbd, slurmctld, slurmd, sshd
set -e
ACCOUNTING="${ACCOUNTING:-yes}"
H=$(hostname)
mkdir -p /etc/slurm /var/spool/slurmctld /var/spool/slurmd /var/log/slurm /run/munge /run/sshd
chown slurm:slurm /var/spool/slurmctld /var/log/slurm
chown munge:munge /run/munge
[ -s /etc/munge/munge.key ] || { dd if=/dev/urandom bs=1 count=1024 of=/etc/munge/munge.key 2>/dev/null; }
chown munge:munge /etc/munge/munge.key; chmod 400 /etc/munge/munge.key
su -s /bin/sh munge -c "/usr/sbin/munged"
if [ "$ACCOUNTING" = yes ]; then
  acct="AccountingStorageType=accounting_storage/slurmdbd
AccountingStorageHost=$H
JobAcctGatherType=jobacct_gather/linux"
  DB_HOST="${DB_HOST:-localhost}"
  if [ "$DB_HOST" = localhost ]; then
    mysql_install_db --user=mysql >/dev/null 2>&1 || true
    mkdir -p /run/mysqld; chown mysql:mysql /run/mysqld
    mysqld_safe --user=mysql >/dev/null 2>&1 &
    for i in $(seq 60); do mysqladmin ping >/dev/null 2>&1 && break; sleep 0.5; done
    mysql -e "CREATE USER IF NOT EXISTS 'slurm'@'localhost' IDENTIFIED BY 'slurm'; GRANT ALL ON slurm_acct_db.* TO 'slurm'@'localhost'; FLUSH PRIVILEGES;"
  else
    for i in $(seq 120); do mysqladmin -h "$DB_HOST" -uslurm -pslurm ping >/dev/null 2>&1 && break; sleep 0.5; done
  fi
  cat > /etc/slurm/slurmdbd.conf <<C
AuthType=auth/munge
DbdHost=$H
SlurmUser=slurm
LogFile=/var/log/slurm/slurmdbd.log
PidFile=/run/slurmdbd.pid
StorageType=accounting_storage/mysql
StorageHost=$DB_HOST
StorageUser=slurm
StoragePass=slurm
StorageLoc=slurm_acct_db
C
  chown slurm:slurm /etc/slurm/slurmdbd.conf; chmod 600 /etc/slurm/slurmdbd.conf
  /usr/sbin/slurmdbd
  for i in $(seq 60); do sacctmgr -i show cluster >/dev/null 2>&1 && break; sleep 0.5; done
else
  acct="AccountingStorageType=accounting_storage/none
JobAcctGatherType=jobacct_gather/none"
fi
case "$(dpkg-query -W -f "\${Version}" slurm-client)" in
  2[3-9]*) echo CgroupPlugin=disabled > /etc/slurm/cgroup.conf ;;
  *) printf 'CgroupPlugin=cgroup/v2\nIgnoreSystemd=yes\n' > /etc/slurm/cgroup.conf; CGROUP_NEST=yes ;;
esac
cat > /etc/slurm/slurm.conf <<C
ClusterName=jtest
SlurmctldHost=$H
AuthType=auth/munge
CredType=cred/munge
ProctrackType=proctrack/linuxproc
TaskPlugin=task/none
SelectType=select/cons_tres
SelectTypeParameters=CR_Core_Memory
SlurmUser=slurm
SlurmdUser=root
StateSaveLocation=/var/spool/slurmctld
SlurmdSpoolDir=/var/spool/slurmd
SlurmctldLogFile=/var/log/slurm/slurmctld.log
SlurmdLogFile=/var/log/slurm/slurmd.log
ReturnToService=2
MinJobAge=600
$acct
NodeName=$H CPUs=2 RealMemory=1000 State=UNKNOWN
PartitionName=debug Nodes=ALL Default=YES MaxTime=INFINITE State=UP
PartitionName=short Nodes=ALL MaxTime=00:10:00 State=UP
C
if [ "$ACCOUNTING" = yes ]; then
  sacctmgr -i add cluster jtest >/dev/null 2>&1 || true
  sacctmgr -i add account research Cluster=jtest >/dev/null 2>&1 || true
  sacctmgr -i add user ada Account=research >/dev/null 2>&1 || true
  sacctmgr -i add user root Account=research >/dev/null 2>&1 || true
fi
/usr/sbin/slurmctld
if [ "${CGROUP_NEST:-no}" = yes ] && [ -w /sys/fs/cgroup/cgroup.subtree_control ]; then
  mkdir -p /sys/fs/cgroup/init
  for p in $(cat /sys/fs/cgroup/cgroup.procs); do echo "$p" > /sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true; done
  sed -e 's/ / +/g' -e 's/^/+/' < /sys/fs/cgroup/cgroup.controllers > /sys/fs/cgroup/cgroup.subtree_control || true
  mkdir -p /sys/fs/cgroup/system.slice
fi
/usr/sbin/slurmd || { tail -5 /var/log/slurm/slurmd.log; exit 1; }
if [ -d /keys ]; then
  mkdir -p /home/ada/.ssh; cp /keys/authorized_keys /home/ada/.ssh/; chown -R ada:ada /home/ada/.ssh; chmod 700 /home/ada/.ssh; chmod 600 /home/ada/.ssh/authorized_keys
  ssh-keygen -A >/dev/null
  /usr/sbin/sshd
fi
for i in $(seq 60); do sinfo -h -o %T 2>/dev/null | grep -q idle && break; sleep 0.5; done
echo READY
exec sleep infinity
