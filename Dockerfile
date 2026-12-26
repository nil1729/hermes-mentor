FROM nousresearch/hermes-agent:latest

# Baked config, staged outside /opt/data (the persistent volume mount point).
# The cont-init.d hook below copies these onto the volume on every boot.
COPY config.yaml /opt/hermes-mentor/config.yaml
COPY SOUL.md /opt/hermes-mentor/SOUL.md
COPY MEMORY.md /opt/hermes-mentor/MEMORY.md
COPY scripts/storage-cleanup.sh /opt/hermes-mentor/scripts/storage-cleanup.sh
COPY --chmod=0755 scripts/start.sh /opt/hermes-mentor/start.sh
# Runs the Railway CLI with the token the boot hook wrote (optional, see README).
COPY --chmod=0755 scripts/railway-agent /usr/local/bin/railway-agent
# Runs tests in a disposable worktree under /tmp, away from the small volume.
COPY --chmod=0755 scripts/ephemeral-test /usr/local/bin/ephemeral-test
# Lets Hermes dispatch and monitor sessions on Omnigent-connected hosts.
COPY --chmod=0755 scripts/omnigent /usr/local/bin/omnigent

# Runs after the official 01-hermes-setup/02-reconcile-profiles hooks, inside
# the same s6-overlay cont-init.d chain: config/identity seeding + cron jobs.
COPY --chmod=0755 cont-init.d/03-hermes-mentor-setup /etc/cont-init.d/03-hermes-mentor-setup

# Normal boot is identical to the official `gateway run` CMD: start.sh execs
# `hermes gateway run`, which the s6 image upgrades to the supervised gateway
# slot. With HERMES_MAINTENANCE=1 it keeps the container up without the
# gateway instead (see start.sh and the MAINTENANCE block in the cont-init hook).
# main-wrapper.sh execs a bare executable CMD directly, as the hermes user.
CMD ["/opt/hermes-mentor/start.sh"]
