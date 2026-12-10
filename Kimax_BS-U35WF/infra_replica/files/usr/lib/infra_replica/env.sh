# Optional helper; scripts also inline-source /etc/infra_replica.env
INFRA_ENV="${INFRA_ENV:-/etc/infra_replica.env}"
[ -f "$INFRA_ENV" ] && . "$INFRA_ENV"
