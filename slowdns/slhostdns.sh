#!/bin/bash
# ==========================================================
#  cf-dns.sh - Buat/Update record A + NS di Cloudflare
#  Sinkron dengan install/slowdns.sh:
#    - NS_DOMAIN disimpan ke /etc/vpn/slowdns.conf
#      (format NS_DOMAIN="...", dibaca oleh slowdns.sh)
#  Kredensial TIDAK ditulis di skrip. Simpan di:
#    /etc/vpn/cloudflare.conf  (chmod 600)
#      CF_ID="email-cloudflare"
#      CF_KEY="global-api-key"
# ==========================================================
set -uo pipefail

DOMAIN="satsetvpn.web.id"

# ---------- kredensial (ISI DI SINI) ----------
CF_ID="ajijainalganteng@gmail.com"
CF_KEY="507d5909dab363357fd089c9ff021e51"

if [[ "$CF_ID" == "email-cloudflare-anda" || "$CF_KEY" == "api-key-baru-anda" || -z "$CF_ID" || -z "$CF_KEY" ]]; then
    echo "ERROR: isi CF_ID dan CF_KEY di bagian atas skrip dulu." >&2
    exit 1
fi

# ---------- dependensi ----------
apt install -y jq curl >/dev/null 2>&1 || true
for bin in jq curl; do
    command -v "$bin" >/dev/null 2>&1 || { echo "ERROR: $bin belum terpasang." >&2; exit 1; }
done

# ---------- nama host ----------
if [[ ! -s /etc/xray/domain ]]; then
    echo "ERROR: /etc/xray/domain tidak ada/kosong." >&2
    exit 1
fi
XRAY_DOMAIN=$(tr -d '[:space:]' < /etc/xray/domain)
SUB="${XRAY_DOMAIN%%.*}"
SUB_DOMAIN="${SUB}.${DOMAIN}"
NS_DOMAIN="ns-${SUB_DOMAIN}"

# ---------- IP publik (sekali saja) ----------
IP=""
for url in ipv4.icanhazip.com ifconfig.me ipinfo.io/ip; do
    IP=$(curl -s --max-time 5 "$url" | tr -d '[:space:]')
    [[ "$IP" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] && break
    IP=""
done
if [[ -z "$IP" ]]; then
    echo "ERROR: gagal mendapatkan IP publik." >&2
    exit 1
fi

# ---------- helper Cloudflare ----------
cf_api() { # method path [json]
    curl -sL --max-time 20 -X "$1" "https://api.cloudflare.com/client/v4$2" \
        -H "X-Auth-Email: ${CF_ID}" \
        -H "X-Auth-Key: ${CF_KEY}" \
        -H "Content-Type: application/json" \
        ${3:+--data "$3"}
}

upsert() { # type name content
    local type="$1" name="$2" content="$3" id data resp
    data=$(jq -nc --arg t "$type" --arg n "$name" --arg c "$content" \
        '{type:$t,name:$n,content:$c,ttl:120,proxied:false}')
    id=$(cf_api GET "/zones/${ZONE}/dns_records?type=${type}&name=${name}" \
        | jq -r '.result[0].id // empty')
    if [[ -n "$id" ]]; then
        resp=$(cf_api PUT "/zones/${ZONE}/dns_records/${id}" "$data")
    else
        resp=$(cf_api POST "/zones/${ZONE}/dns_records" "$data")
    fi
    if [[ "$(jq -r '.success' <<<"$resp")" != "true" ]]; then
        echo "ERROR: gagal set record ${type} ${name}:" >&2
        jq -r '.errors[]?.message' <<<"$resp" >&2
        exit 1
    fi
}

# ---------- zone (sekali saja) ----------
ZONE=$(cf_api GET "/zones?name=${DOMAIN}&status=active" | jq -r '.result[0].id // empty')
if [[ -z "$ZONE" ]]; then
    echo "ERROR: zone ${DOMAIN} tidak ditemukan / kredensial salah." >&2
    exit 1
fi

echo "Updating DNS A  : ${SUB_DOMAIN} -> ${IP}"
upsert A "$SUB_DOMAIN" "$IP"

echo "Updating DNS NS : ${NS_DOMAIN} -> ${SUB_DOMAIN}"
upsert NS "$NS_DOMAIN" "$SUB_DOMAIN"

# ---------- simpan hasil ----------
mkdir -p /var/lib/crot /etc/vpn
echo "IP=${SUB_DOMAIN}" > /var/lib/crot/subdomain.conf
echo "$SUB_DOMAIN" > /root/subdomain
echo "$NS_DOMAIN"  > /root/nsdomain

# slowdns.sh membaca NS_DOMAIN dari file ini
touch /etc/vpn/slowdns.conf
sed -i '/^NS_DOMAIN=/d' /etc/vpn/slowdns.conf
echo "NS_DOMAIN=\"${NS_DOMAIN}\"" >> /etc/vpn/slowdns.conf

echo "Host    : $SUB_DOMAIN"
echo "Host NS : $NS_DOMAIN"
