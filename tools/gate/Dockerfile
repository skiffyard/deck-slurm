# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
#
# A single-node Slurm cluster for tools/check-extra.sh: munge, slurmctld,
# slurmd, slurmdbd with MariaDB (local, or DB_HOST), sshd for the user ada.
# BASE debian:trixie-slim gives Slurm 24.11, debian:bookworm Slurm 22.05.
ARG BASE=debian:trixie-slim
FROM ${BASE}
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
      slurm-wlm slurmdbd mariadb-server munge openssh-server procps >/dev/null \
    && rm -rf /var/lib/apt/lists/*
COPY entrypoint.sh /entrypoint.sh
RUN chmod 755 /entrypoint.sh && useradd -m -s /bin/sh -p '*' ada \
 && printf '%s\n' 'PasswordAuthentication no' 'KbdInteractiveAuthentication no' > /etc/ssh/sshd_config.d/gate.conf
ENTRYPOINT ["/entrypoint.sh"]
