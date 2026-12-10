#!/bin/sh
# Container CMD (see Dockerfile). Normal boot is exactly the previous CMD
# (`hermes gateway run`); HERMES_MAINTENANCE keeps the container up WITHOUT the
# gateway so the SQLite store can be rewritten offline, e.g.
#   hermes sessions optimize-storage --yes
# (that command refuses while the gateway, dashboard or cron holds state.db).
#
# Why a plain `sleep infinity` CMD is not enough, and why this pairs with the
# MAINTENANCE block in cont-init.d/03-hermes-mentor-setup:
#   * `hermes gateway run` inside the s6 image does not run the gateway itself;
#     it starts the supervised `gateway-default` slot (s6-svc -u). Skipping it
#     here stops that path.
#   * 02-reconcile-profiles ALSO autostarts the slot from the run intent persisted
#     on the volume (gateway_state.json = running). The hook holds that slot down.
# Both are needed; neither changes the persisted intent, so unsetting
# HERMES_MAINTENANCE and redeploying brings the gateway back on its own.
set -e

case "${HERMES_MAINTENANCE:-}" in
  1|true|TRUE|True|yes|YES|Yes)
    echo "[hermes-mentor] MAINTENANCE MODE: gateway, dashboard and cron are NOT running." >&2
    echo "[hermes-mentor] Open a shell (railway ssh), do the maintenance, then unset HERMES_MAINTENANCE and redeploy." >&2
    exec sleep infinity
    ;;
esac

exec hermes gateway run "$@"
