#!/usr/bin/env bash
# Apply the local Technitium JSON template (config/technitium.json, created
# from config/technitium.example.json if missing) through the Technitium REST API.
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

if [ -f ./.env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi

TECHNITIUM_VMBR1_IP="${TECHNITIUM_VMBR1_IP:-172.16.173.10}"
TECHNITIUM_BIND_IP="${TECHNITIUM_BIND_IP:-127.0.0.9}"
TECHNITIUM_HTTP_PORT="${TECHNITIUM_HTTP_PORT:-5380}"
TECHNITIUM_ADMIN_PASSWORD="${TECHNITIUM_ADMIN_PASSWORD:-}"
JSON_FILE="${TECHNITIUM_JSON:-$root/config/technitium.json}"
EXAMPLE_FILE="$root/config/technitium.example.json"
TECHNITIUM_VMBR1_IP="$(grep -E '^TECHNITIUM_VMBR1_IP=' .env 2>/dev/null | cut -d= -f2 || true)"
TECHNITIUM_VMBR1_IP="${TECHNITIUM_VMBR1_IP:-172.16.173.10}"
API="http://${TECHNITIUM_VMBR1_IP}:${TECHNITIUM_HTTP_PORT}/api"

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

for cmd in curl jq; do
  command -v "$cmd" >/dev/null 2>&1 || die "required command not found: $cmd"
done
[[ -n "$TECHNITIUM_ADMIN_PASSWORD" ]] || die "TECHNITIUM_ADMIN_PASSWORD is empty; run 'make enforce-password' first"

if [[ ! -f "$JSON_FILE" ]]; then
  [[ -f "$EXAMPLE_FILE" ]] || die "missing $EXAMPLE_FILE"
  cp "$EXAMPLE_FILE" "$JSON_FILE"
  log "created $JSON_FILE from $EXAMPLE_FILE"
fi
jq -e . "$JSON_FILE" >/dev/null 2>&1 || die "$JSON_FILE is not valid JSON"

api() {
  local path="$1"; shift
  curl -sS -X POST "$@" "${API}/${path}"
}

log "waiting for Technitium API at ${API}"
login=""
for _ in $(seq 1 60); do
  login="$(api user/login --data-urlencode user=admin --data-urlencode "pass=$TECHNITIUM_ADMIN_PASSWORD" --data-urlencode includeInfo=true 2>/dev/null || true)"
  if [[ "$(jq -r '.status // empty' <<<"$login" 2>/dev/null || true)" == "ok" ]]; then
    break
  fi
  sleep 2
done
[[ "$(jq -r '.status // empty' <<<"$login" 2>/dev/null || true)" == "ok" ]] ||
  die "Technitium login failed: $login"
token="$(jq -r '.token' <<<"$login")"
[[ -n "$token" && "$token" != "null" ]] || die "Technitium login returned no token"

check() {
  local out="$1" what="$2"
  [[ "$(jq -r '.status // empty' <<<"$out" 2>/dev/null || true)" == "ok" ]] ||
    die "$what failed: $out"
}

# Forwarders
forwarders="$(jq -r '(.forwarders // []) | join(",")' "$JSON_FILE")"
if [[ -n "$forwarders" ]]; then
  log "setting forwarders: $forwarders"
  check "$(api settings/set --data-urlencode token="$token" --data-urlencode "forwarders=$forwarders")" "settings/set forwarders"
fi

# DNS apps (install before any records)
apps="$(api apps/list --data-urlencode token="$token")"
check "$apps" "apps/list"
while IFS= read -r app; do
  [[ -n "$app" ]] || continue
  app_name="$(jq -r '.name' <<<"$app")"
  app_url="$(jq -r '.url' <<<"$app")"
  [[ -n "$app_name" && "$app_name" != "null" ]] || continue
  if jq -e --arg n "$app_name" '.response.apps[]? | select(.name == $n)' <<<"$apps" >/dev/null; then
    log "app already installed: $app_name"
  else
    [[ -n "$app_url" && "$app_url" != "null" ]] || die "missing url for app $app_name"
    log "installing app $app_name"
    check "$(api apps/downloadAndInstall --data-urlencode token="$token" --data-urlencode "name=$app_name" --data-urlencode "url=$app_url")" "apps/downloadAndInstall $app_name"
    apps="$(api apps/list --data-urlencode token="$token")"
  fi
done < <(jq -c '.apps[]?' "$JSON_FILE")

# Primary zone
zone="$(jq -r '.zone' "$JSON_FILE")"
[[ -n "$zone" && "$zone" != "null" ]] || die "missing 'zone' in $JSON_FILE"
zones="$(api zones/list --data-urlencode token="$token")"
if ! jq -e --arg z "$zone" '.response.zones[]? | select(.name == $z)' <<<"$zones" >/dev/null; then
  log "creating zone $zone"
  check "$(api zones/create --data-urlencode token="$token" --data-urlencode "zone=$zone" --data-urlencode type=Primary)" "zones/create $zone"
fi

# Reverse zones + Auto PTR APP records
while IFS= read -r rzone; do
  [[ -n "$rzone" ]] || continue
  z="$(jq -r '.zone' <<<"$rzone")"
  app="$(jq -r '.app // "Auto PTR"' <<<"$rzone")"
  class_path="$(jq -r '.classPath // "AutoPtr.App"' <<<"$rzone")"
  ttl="$(jq -r '.ttl // 300' <<<"$rzone")"
  data="$(jq -c '.recordData // {}' <<<"$rzone")"
  [[ -n "$z" && "$z" != "null" ]] || die "missing reverseZones[].zone in $JSON_FILE"
  zones="$(api zones/list --data-urlencode token="$token")"
  if ! jq -e --arg z "$z" '.response.zones[]? | select(.name == $z)' <<<"$zones" >/dev/null; then
    log "creating reverse zone $z"
    check "$(api zones/create --data-urlencode token="$token" --data-urlencode "zone=$z" --data-urlencode type=Primary)" "zones/create $z"
  fi
  log "adding APP record ($app) at $z"
  check "$(api zones/records/add --data-urlencode token="$token" --data-urlencode "zone=$z" --data-urlencode "domain=$z" --data-urlencode type=APP --data-urlencode "ttl=$ttl" --data-urlencode "appName=$app" --data-urlencode "classPath=$class_path" --data-urlencode "recordData=$data" --data-urlencode overwrite=true)" "zones/records/add APP $z"
done < <(jq -c '.reverseZones[]?' "$JSON_FILE")

# Records (first A/AAAA per IP gets an explicit PTR record; Auto PTR covers the rest)
count=0
declare -A seen_ips=()
while IFS= read -r rec; do
  [[ -n "$rec" ]] || continue
  name="$(jq -r '.name' <<<"$rec")"
  type="$(jq -r '.type // "A"' <<<"$rec")"
  ttl="$(jq -r '.ttl // 300' <<<"$rec")"
  [[ "$name" == *".$zone" || "$name" == "$zone" ]] || name="${name}.${zone}"
  ip="$(jq -r '.ip // empty' <<<"$rec")"
  if [[ "$type" == "A" || "$type" == "AAAA" ]]; then
    [[ -n "$ip" ]] || die "record $name is missing ip"
    ptr_args=()
    if [[ -z "${seen_ips[$ip]:-}" ]]; then
      ptr_args=(--data-urlencode ptr=true)
      seen_ips[$ip]=1
    fi
    out="$(api zones/records/add --data-urlencode token="$token" --data-urlencode "zone=$zone" --data-urlencode "domain=$name" --data-urlencode "type=$type" --data-urlencode "ttl=$ttl" --data-urlencode "ipAddress=$ip" --data-urlencode overwrite=true "${ptr_args[@]}")"
  else
    die "unsupported record type $type for $name"
  fi
  check "$out" "zones/records/add $name"
  count=$((count + 1))
done < <(jq -c '.records[]?' "$JSON_FILE")
log "applied $count records in $zone"

# DHCP scopes
apply_dhcp_scope() {
  local dhcp="$1" name lh ld k v router use_dns dnsservers dnsupdates dnsttl
  local -a args

  name="$(jq -r '.name' <<<"$dhcp")"
  [[ -n "$name" && "$name" != "null" ]] || die "missing dhcp scope name in $JSON_FILE"
  args=(--data-urlencode token="$token"
    --data-urlencode "name=$name"
    --data-urlencode "startingAddress=$(jq -r '.startingAddress' <<<"$dhcp")"
    --data-urlencode "endingAddress=$(jq -r '.endingAddress' <<<"$dhcp")"
    --data-urlencode "subnetMask=$(jq -r '.subnetMask' <<<"$dhcp")")
  lh="$(jq -r '.leaseTimeHours // .leaseHours // empty' <<<"$dhcp")"
  [[ -n "$lh" ]] && args+=(--data-urlencode "leaseTimeHours=$lh")
  ld="$(jq -r '.leaseTimeDays // empty' <<<"$dhcp")"
  [[ -n "$ld" ]] && args+=(--data-urlencode "leaseTimeDays=$ld")
  for k in domainName domainSearchList serverAddress serverHostName; do
    v="$(jq -r --arg k "$k" '.[$k] // empty' <<<"$dhcp")"
    [[ -n "$v" ]] && args+=(--data-urlencode "$k=$v")
  done
  router="$(jq -r '.routerAddress // empty' <<<"$dhcp")"
  [[ -n "$router" ]] && args+=(--data-urlencode "routerAddress=$router")
  use_dns="$(jq -r '.useThisDnsServer // false' <<<"$dhcp")"
  args+=(--data-urlencode "useThisDnsServer=$use_dns")
  dnsservers="$(jq -r '(.dnsServers // []) | join(",")' <<<"$dhcp")"
  args+=(--data-urlencode "dnsServers=$dnsservers")
  dnsupdates="$(jq -r '.dnsUpdates // false' <<<"$dhcp")"
  args+=(--data-urlencode "dnsUpdates=$dnsupdates")
  dnsttl="$(jq -r '.dnsTtl // empty' <<<"$dhcp")"
  [[ -n "$dnsttl" ]] && args+=(--data-urlencode "dnsTtl=$dnsttl")
  check "$(api dhcp/scopes/set "${args[@]}")" "dhcp/scopes/set $name"
  check "$(api dhcp/scopes/enable --data-urlencode token="$token" --data-urlencode "name=$name")" "dhcp/scopes/enable $name"
  log "applied DHCP scope $name"
}

if jq -e '.dhcpScopes | type == "array"' "$JSON_FILE" >/dev/null 2>&1; then
  while IFS= read -r dhcp; do
    [[ -n "$dhcp" ]] || continue
    apply_dhcp_scope "$dhcp"
  done < <(jq -c '.dhcpScopes[]?' "$JSON_FILE")
elif jq -e '.dhcp // empty' "$JSON_FILE" >/dev/null 2>&1; then
  apply_dhcp_scope "$(jq -c '.dhcp' "$JSON_FILE")"
fi

log "Technitium configuration applied from $JSON_FILE"
