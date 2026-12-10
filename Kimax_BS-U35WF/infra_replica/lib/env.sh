# Sourced by on-device scripts. INFRA_ENV defaults to /etc/infra_replica.env
INFRA_ENV="${INFRA_ENV:-/etc/infra_replica.env}"
if [ -f "$INFRA_ENV" ]; then
	# shellcheck disable=SC1090
	. "$INFRA_ENV"
fi
