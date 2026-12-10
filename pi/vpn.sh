# shellcheck shell=bash
# vpn: which devices of the home network go out through ProtonVPN.
#
# The Pi's command for its VPN gateway. pi/vpn-gateway.nix installs it and
# puts WG, TABLE, STATE and PIHOLE above this text; docs/raspberry-pi.md
# says how to use it.
#
# A device is picked by the address its packets come from: a routing rule
# sends what arrives from it to a routing table of its own, whose only way
# out is the tunnel. Without the tunnel that table refuses the packets, so
# a picked device is offline, never on the normal connection by accident.

DEVICES=$STATE/devices # one per line: an IPv4 address, or "all"
NAMES=$STATE/names     # "name address" per line
MACS=$STATE/macs       # "address hardware-address": the ones seen so far
SERVERS=$STATE/servers # NAME.conf: WireGuard configs from ProtonVPN
ACTIVE=$STATE/active   # the name of the one in use
MARK=vpn-gateway       # what this command's entries in Pi-hole are called
# Pi-hole's rule for the picked devices: AAAA (IPv6 address) lookups are
# blocked, which answers them with "::", an address nothing can connect
# to. Not with an empty answer (";reply=nodata"): the TV's Netflix app
# never took that for an answer, asked again several times a second, and
# sat at its loading screen.
NO_IPV6='.*;querytype=AAAA'

usage() {
  cat <<'EOF'
vpn                      what goes through the VPN now, and the tunnel's state
vpn on  NAME|ADDRESS     send that device through the VPN
vpn on  all              send every device that uses the Pi as its gateway
vpn off NAME|ADDRESS     back to the normal connection
vpn off all              the same for everything
vpn name NAME ADDRESS    remember a device's address under a name
vpn forget NAME          forget the name
vpn server               the ProtonVPN servers stored here
vpn server NAME          switch the tunnel to that one
vpn import NAME < FILE   store a WireGuard config downloaded from ProtonVPN
vpn remove NAME          delete a stored server
vpn test                 the address and country the tunnel comes out at
EOF
}

die() {
  echo "vpn: $*" >&2
  exit 1
}

is_address() {
  local part IFS=.
  [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
  for part in $1; do
    ((10#$part <= 255)) || return 1
  done
}

is_name() {
  [[ $1 =~ ^[A-Za-z][A-Za-z0-9_-]*$ ]] && [ "$1" != all ]
}

# The address behind a name, an address as it is, or "all".
resolve() {
  local found
  if [ "$1" = all ] || is_address "$1"; then
    echo "$1"
    return
  fi
  found=$(awk -v name="$1" 'tolower($1) == tolower(name) {print $2; exit}' "$NAMES")
  [ -n "$found" ] || die "no device called '$1'. Name one with: vpn name $1 ADDRESS"
  echo "$found"
}

# "tv (192.168.1.60)", or just the address when it has no name.
describe() {
  local name
  if [ "$1" = all ]; then
    echo "the whole network"
    return
  fi
  name=$(awk -v address="$1" '$2 == address {print $1; exit}' "$NAMES")
  if [ -n "$name" ]; then echo "$name ($1)"; else echo "$1"; fi
}

active() {
  cat "$ACTIVE" 2>/dev/null || true
}

# The interface of the Pi's own connection, the one the devices are on.
lan() {
  local dev tries=0
  while :; do
    dev=$(ip -4 route show default | awk '{for (i = 1; i < NF; i++) if ($i == "dev") {print $(i + 1); exit}}')
    [ -z "$dev" ] || break
    tries=$((tries + 1))
    [ "$tries" -lt 60 ] || die "the Pi has no connection of its own"
    sleep 1
  done
  echo "$dev"
}

# --- Routing ---

# Makes the routing rules match $DEVICES. The new set goes in before the
# old one comes out, so a device that stays picked never has a moment on
# the normal connection.
apply() {
  local dev net old new address from protocol mac
  dev=$(lan)

  # The table: the tunnel when it's there, and behind it a refusal.
  ip route replace unreachable default metric 4294967295 table "$TABLE"
  # The home network itself stays reachable directly.
  ip -4 route show dev "$dev" scope link | awk '{print $1}' | while read -r net; do
    ip route replace "$net" dev "$dev" table "$TABLE"
  done
  if [ -e "/sys/class/net/$WG" ]; then
    ip route replace default dev "$WG" table "$TABLE" 2>/dev/null || true
  fi

  if [ -n "$(ip rule show priority 1000)" ]; then
    old=1000 new=1001
  else
    old=1001 new=1000
  fi
  while ip rule del priority "$new" 2>/dev/null; do :; done
  # "iif": only what arrives from the network to be passed on. The Pi's own
  # traffic (Pi-hole's lookups, SSH, the tunnel's packets) never matches.
  while read -r address; do
    case $address in
      "") ;;
      all) ip rule add iif "$dev" lookup "$TABLE" priority "$new" ;;
      *) ip rule add iif "$dev" from "$address" lookup "$TABLE" priority "$new" ;;
    esac
  done <"$DEVICES"
  while ip rule del priority "$old" 2>/dev/null; do :; done

  # Every lookup a picked device makes, whichever DNS server it meant to
  # ask, goes to the Pi's second resolver (vpn-dns in vpn-gateway.nix),
  # which asks ProtonVPN's DNS through the tunnel and leaves IPv6 addresses
  # out. Two reasons. Asked from here, the names come back as seen from
  # Brazil, and a streaming service that sees a viewer in Japan looking it
  # up from Brazil calls that a proxy. And apps with a server of their own
  # built in (the TV's ask 8.8.8.8) would get IPv6 addresses there, and
  # reach those sites straight through the router, outside the VPN.
  [ -n "$(ip rule show priority 901)" ] || ip rule add to "$VPN_DNS" lookup "$TABLE" priority 901
  iptables -w -t nat -N vpn-dns 2>/dev/null || true
  iptables -w -t nat -C PREROUTING -j vpn-dns 2>/dev/null || iptables -w -t nat -A PREROUTING -j vpn-dns
  {
    echo "*nat"
    echo "-F vpn-dns"
    while read -r address; do
      case $address in
        "") continue ;;
        all) from="" ;;
        *) from="-s $address" ;;
      esac
      for protocol in udp tcp; do
        echo "-A vpn-dns -i $dev $from -p $protocol --dport 53 -j REDIRECT --to-ports $DNS_PORT"
      done
    done <"$DEVICES"
    echo "COMMIT"
  } | iptables-restore -w --noflush
  # The same for what a device asks the Pi over IPv6, where it's known by
  # its hardware address: its IPv6 addresses change. (Lookups sent over
  # IPv6 to any other server go straight through the router, out of reach.)
  ip6tables -w -t nat -N vpn-dns 2>/dev/null || true
  ip6tables -w -t nat -C PREROUTING -j vpn-dns 2>/dev/null || ip6tables -w -t nat -A PREROUTING -j vpn-dns
  {
    echo "*nat"
    echo "-F vpn-dns"
    while read -r address; do
      case $address in
        "") continue ;;
        all) from="" ;;
        *)
          mac=$(mac_of "$address")
          [ -n "$mac" ] || continue
          from="-m mac --mac-source $mac"
          ;;
      esac
      for protocol in udp tcp; do
        echo "-A vpn-dns -i $dev $from -p $protocol --dport 53 -j REDIRECT --to-ports $DNS_PORT"
      done
    done <"$DEVICES"
    echo "COMMIT"
  } | ip6tables-restore -w --noflush

  # For `vpn test`: a program told to use the tunnel finds its way out.
  [ -n "$(ip rule show priority 900)" ] || ip rule add oif "$WG" lookup "$TABLE" priority 900

  # Pass packets on, only now that the rules are there. And never tell a
  # device "the router is closer, go there directly": it would remember,
  # and keep going there once it's picked for the VPN.
  sysctl -qw net.ipv4.conf.all.send_redirects=0 "net.ipv4.conf.$dev.send_redirects=0"
  sysctl -qw net.ipv4.ip_forward=1
}

# Connections opened before a switch keep the way out they started with;
# forgetting them makes the device open them again, the new way.
forget_connections() {
  local net
  # Lookups over IPv6 are few and can't be picked out by device: all go.
  conntrack -f ipv6 -D -p udp --dport 53 >/dev/null 2>&1 || true
  if [ "$1" = all ]; then
    ip -4 route show dev "$(lan)" scope link | awk '{print $1}' | while read -r net; do
      conntrack -D -s "$net" >/dev/null 2>&1 || true
    done
  else
    conntrack -D -s "$1" >/dev/null 2>&1 || true
  fi
}

# --- The tunnel ---

tunnel_up() {
  local name conf addresses address peer
  ip link del "$WG" 2>/dev/null || true
  name=$(active)
  [ -n "$name" ] || return 0
  conf=$SERVERS/$name.conf
  [ -f "$conf" ] || die "the server in use, '$name', has no config in $SERVERS"

  # "Address = 10.2.0.2/32", or several separated by commas. IPv4 only:
  # the Pi passes no IPv6 on.
  addresses=$(sed -E 's/#.*//' "$conf" |
    sed -nE 's/^[[:space:]]*Address[[:space:]]*=//Ip' |
    tr ',' '\n' |
    sed -E 's/[[:space:]]//g; /^$/d; /:/d')
  [ -n "$addresses" ] || die "no IPv4 Address line in $conf"

  # Not wg-quick: it would send the Pi's own traffic through the tunnel
  # too. Only its `strip`, which prints the config without the lines that
  # are wg-quick's own (Address, DNS).
  ip link add "$WG" type wireguard
  wg-quick strip "$conf" | wg setconf "$WG" /dev/stdin
  # A packet every 25 s keeps the tunnel answering with nothing using it,
  # so `vpn` can tell a working one from a dead one.
  for peer in $(wg show "$WG" peers); do
    wg set "$WG" peer "$peer" persistent-keepalive 25
  done
  for address in $addresses; do
    ip address add "$address" dev "$WG"
  done
  ip link set "$WG" up
  ip route replace default dev "$WG" table "$TABLE"
}

tunnel_state() {
  local name last age
  name=$(active)
  if [ -z "$name" ]; then
    echo "off: no server chosen (vpn server NAME)"
  elif [ ! -e "/sys/class/net/$WG" ]; then
    echo "$name: down (systemctl restart vpn-gateway)"
  else
    last=$(wg show "$WG" latest-handshakes | awk '{print $2; exit}')
    age=$(($(date +%s) - ${last:-0}))
    if [ "${last:-0}" -eq 0 ]; then
      echo "$name: no answer from ProtonVPN yet"
    elif [ "$age" -gt 180 ]; then
      echo "$name: no answer from ProtonVPN for $age s"
    else
      echo "$name: connected"
    fi
  fi
}

# --- Pi-hole: no IPv6 addresses for the picked devices ---
#
# The Pi only passes IPv4 on. A device also has an IPv6 connection, straight
# through the router, and would use it for every site that has IPv6,
# skipping the VPN. The picked devices' lookups go to the tunnel's
# resolver (apply, above), which gives no usable IPv6 address. This is the
# net under it, for a lookup that reaches Pi-hole all the same (over IPv6,
# from a device whose hardware address isn't known yet): the picked devices
# are in a Pi-hole group of their own, by address and by hardware address,
# and the rule in NO_IPV6 applies to that group.

api() {
  local method=$1 path=$2 data=()
  [ $# -lt 3 ] || data=(--data "$3")
  curl -fsS --max-time 15 -X "$method" -H 'Content-Type: application/json' \
    "$PIHOLE/$path" "${data[@]}"
}

uri() {
  jq -rn --arg text "$1" '$text | @uri'
}

mac_of() {
  local address=$1 mac
  ping -c 1 -W 1 "$address" >/dev/null 2>&1 || true
  mac=$(ip -4 neigh show "$address" |
    awk '{for (i = 1; i < NF; i++) if ($i == "lladdr") {print toupper($(i + 1)); exit}}')
  if [ -n "$mac" ]; then
    {
      grep -v "^$address " "$MACS" || true
      echo "$address $mac"
    } >"$MACS.new"
    mv "$MACS.new" "$MACS"
  else
    mac=$(awk -v address="$address" '$1 == address {print $2; exit}' "$MACS")
  fi
  echo "$mac"
}

pihole_sync() {
  local group groups current clients address mac everyone=false wanted=() id comment

  group=$(api GET groups | jq -r --arg name "$MARK" '.groups[] | select(.name == $name) | .id')
  if [ -z "$group" ]; then
    api POST groups "$(jq -nc --arg name "$MARK" \
      '{name: $name, comment: "Devices going through the VPN. Kept by the vpn command."}')" >/dev/null
    group=$(api GET groups | jq -r --arg name "$MARK" '.groups[] | select(.name == $name) | .id')
  fi

  while read -r address; do
    case $address in
      "") ;;
      all) everyone=true ;;
      *)
        wanted+=("$address")
        mac=$(mac_of "$address")
        [ -z "$mac" ] || wanted+=("$mac")
        ;;
    esac
  done <"$DEVICES"

  # The rule: for the group, and for everyone when the whole network is on.
  if $everyone; then groups="[0,$group]"; else groups="[$group]"; fi
  current=$(api GET domains/deny/regex |
    jq -c --arg rule "$NO_IPV6" '.domains[] | select(.domain == $rule) | .groups | sort')
  if [ -z "$current" ]; then
    api POST domains/deny/regex "$(jq -nc --arg rule "$NO_IPV6" --argjson groups "$groups" \
      '{domain: $rule, groups: $groups, comment: "No IPv6 addresses for devices on the VPN. Kept by the vpn command."}')" >/dev/null
  elif [ "$current" != "$groups" ]; then
    api PUT "domains/deny/regex/$(uri "$NO_IPV6")" "$(jq -nc --argjson groups "$groups" \
      '{type: "deny", kind: "regex", groups: $groups, enabled: true, comment: "No IPv6 addresses for devices on the VPN. Kept by the vpn command."}')" >/dev/null
  fi

  # The devices: put the wanted ones in the group, take the others out. An
  # entry somebody made in the dashboard only gains or loses the group.
  clients=$(api GET clients)
  for id in "${wanted[@]}"; do
    current=$(jq -c --arg id "$id" \
      '.clients[] | select((.client | ascii_upcase) == ($id | ascii_upcase))' <<<"$clients")
    if [ -z "$current" ]; then
      api POST clients "$(jq -nc --arg id "$id" --arg mark "$MARK" --argjson group "$group" \
        '{client: $id, comment: $mark, groups: [0, $group]}')" >/dev/null
    elif jq -e --argjson group "$group" '.groups | index($group) == null' <<<"$current" >/dev/null; then
      api PUT "clients/$(uri "$id")" "$(jq -c --argjson group "$group" \
        '{comment: .comment, groups: (.groups + [$group])}' <<<"$current")" >/dev/null
    fi
  done
  jq -r --argjson group "$group" \
    '.clients[] | select(.groups | index($group) != null) | [.client, .comment // ""] | @tsv' <<<"$clients" |
    while IFS=$'\t' read -r id comment; do
      for address in "${wanted[@]}"; do
        [ "${address^^}" != "${id^^}" ] || continue 2
      done
      if [ "$comment" = "$MARK" ]; then
        api DELETE "clients/$(uri "$id")" >/dev/null
      else
        api PUT "clients/$(uri "$id")" "$(jq -c --arg id "$id" --argjson group "$group" \
          '.clients[] | select(.client == $id) | {comment: .comment, groups: (.groups - [$group])}' <<<"$clients")" >/dev/null
      fi
    done
}

# Routing never waits on Pi-hole: a failure here is said, and the switch
# stands.
pihole() {
  local status
  set +e
  (
    set -e
    pihole_sync
  )
  status=$?
  set -e
  if [ "$status" -ne 0 ]; then
    echo "vpn: Pi-hole wasn't updated, so sites with IPv6 may still be reached outside the VPN. Run the command again." >&2
  fi
}

# --- Commands ---

cmd_status() {
  local address
  echo "Tunnel: $(tunnel_state)"
  if [ -s "$DEVICES" ]; then
    echo "Through the VPN:"
    while read -r address; do
      [ -z "$address" ] || echo "  $(describe "$address")"
    done <"$DEVICES"
    [ -e "/sys/class/net/$WG" ] || echo "  (offline until the tunnel is up: they're never let out the normal way)"
  else
    echo "Through the VPN: nothing"
  fi
  if [ -s "$NAMES" ]; then
    echo "Names:"
    sort "$NAMES" | awk '{printf "  %-16s %s\n", $1, $2}'
  fi
}

cmd_on() {
  local address
  address=$(resolve "$1")
  grep -qxF "$address" "$DEVICES" || echo "$address" >>"$DEVICES"
  apply
  forget_connections "$address"
  pihole
  echo "On: $(describe "$address")"
  if [ "$address" = all ]; then
    echo "That's every device whose gateway is this Pi."
  else
    echo "Its gateway has to be this Pi, or nothing changes for it."
  fi
  [ -e "/sys/class/net/$WG" ] || echo "The tunnel is down: offline until it's up (vpn server NAME)."
}

cmd_off() {
  local address
  address=$(resolve "$1")
  if [ "$address" = all ]; then
    : >"$DEVICES"
  elif grep -qxF "$address" "$DEVICES"; then
    {
      grep -vxF "$address" "$DEVICES" || true
    } >"$DEVICES.new"
    mv "$DEVICES.new" "$DEVICES"
  elif grep -qxF all "$DEVICES"; then
    die "the whole network is on. 'vpn off all' first, then 'vpn on' for the ones to keep"
  else
    echo "$(describe "$address") wasn't on."
    return
  fi
  apply
  forget_connections "$address"
  pihole
  echo "Off: $(describe "$address")"
}

cmd_name() {
  local name=$1 address=$2 before
  is_name "$name" || die "a name is letters, digits, - and _, starting with a letter"
  is_address "$address" || die "'$address' isn't an IPv4 address"
  before=$(awk -v name="$name" 'tolower($1) == tolower(name) {print $2; exit}' "$NAMES")
  {
    awk -v name="$name" 'tolower($1) != tolower(name)' "$NAMES"
    echo "$name $address"
  } >"$NAMES.new"
  mv "$NAMES.new" "$NAMES"
  echo "$name is $address"
  # A name that moved takes its place in the VPN along.
  if [ -n "$before" ] && [ "$before" != "$address" ] && grep -qxF "$before" "$DEVICES"; then
    cmd_off "$before" >/dev/null
    cmd_on "$address"
  fi
}

cmd_forget() {
  awk -v name="$1" 'tolower($1) != tolower(name)' "$NAMES" >"$NAMES.new"
  mv "$NAMES.new" "$NAMES"
}

cmd_server() {
  local name conf
  if [ $# -eq 0 ]; then
    for conf in "$SERVERS"/*.conf; do
      [ -e "$conf" ] || {
        echo "No servers yet. Store one with: vpn import NAME < FILE"
        return
      }
      name=$(basename "$conf" .conf)
      if [ "$name" = "$(active)" ]; then echo "* $name"; else echo "  $name"; fi
    done
    return
  fi
  [ -f "$SERVERS/$1.conf" ] || die "no server called '$1' (vpn server lists them)"
  echo "$1" >"$ACTIVE"
  tunnel_up
  echo "Tunnel: $(tunnel_state)"
}

cmd_import() {
  local name=$1 conf
  # wg-quick reads the name from the file's, and takes 15 characters.
  [[ $name =~ ^[A-Za-z0-9_-]{1,15}$ ]] || die "a server name is up to 15 letters, digits, - and _"
  [ ! -t 0 ] || die "give the config on standard input: vpn import $name < FILE"
  conf=$SERVERS/$name.conf
  cat >"$conf.new"
  if ! grep -qi '^[[:space:]]*PrivateKey' "$conf.new" || ! grep -qi '^\[Peer\]' "$conf.new"; then
    rm -f "$conf.new"
    die "that isn't a WireGuard config (no PrivateKey, or no [Peer])"
  fi
  mv "$conf.new" "$conf"
  echo "Stored $name."
  # The first one is put to use; so is a new version of the one in use.
  if [ -z "$(active)" ] || [ "$(active)" = "$name" ]; then
    cmd_server "$name"
  fi
}

cmd_remove() {
  [ -f "$SERVERS/$1.conf" ] || die "no server called '$1' (vpn server lists them)"
  rm -f "$SERVERS/$1.conf"
  echo "Removed $1."
  if [ "$(active)" = "$1" ]; then
    rm -f "$ACTIVE"
    tunnel_up
    echo "It was the one in use. Tunnel: $(tunnel_state)"
  fi
}

cmd_test() {
  local answer
  [ -e "/sys/class/net/$WG" ] || die "the tunnel is down ($(tunnel_state))"
  answer=$(curl -fsS --max-time 10 --interface "$WG" https://ipinfo.io/json 2>/dev/null) ||
    die "nothing came back through the tunnel ($(tunnel_state))"
  jq -r '"Out at \(.ip): \(.city), \(.country) (\(.org))"' <<<"$answer"
}

# At startup: the rules first, so the picked devices are held back before
# anything is passed on, then the tunnel, then Pi-hole once it answers.
cmd_start() {
  local tries=0
  apply
  tunnel_up
  until api GET groups >/dev/null 2>&1; do
    tries=$((tries + 1))
    [ "$tries" -lt 60 ] || break
    sleep 2
  done
  pihole
}

case ${1:-status} in
  -h | --help | help)
    usage
    exit
    ;;
esac
[ "$(id -u)" -eq 0 ] || die "run it as root"
umask 077
mkdir -p "$SERVERS"
touch "$DEVICES" "$NAMES" "$MACS"
# One at a time: two switches at once would write the same files.
exec 9>"$STATE/lock"
flock 9

case "${1:-status} $#" in
  "status 0" | "status 1") cmd_status ;;
  "on 2") cmd_on "$2" ;;
  "off 2") cmd_off "$2" ;;
  "name 3") cmd_name "$2" "$3" ;;
  "forget 2") cmd_forget "$2" ;;
  "server 1") cmd_server ;;
  "server 2") cmd_server "$2" ;;
  "import 2") cmd_import "$2" ;;
  "remove 2") cmd_remove "$2" ;;
  "test 1") cmd_test ;;
  "start 1") cmd_start ;;
  *)
    usage >&2
    exit 1
    ;;
esac
