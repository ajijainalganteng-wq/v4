#!/bin/bash
set -euo pipefail

# =====================================================================
# Installer SlowDNS (dnstt) + delegasi NS otomatis ke Cloudflare
# Repo sumber: https://github.com/ajijainalganteng-wq/v4/tree/main/slowdns
# =====================================================================

REPOS="https://raw.githubusercontent.com/ajijainalganteng-wq/v4/main/slowdns/"
NS_FILE="/etc/xray/dns"          # tempat NS_DOMAIN disimpan agar bisa dideteksi ulang
DOMAIN_FILE="/etc/xray/domain"
IP_FILE="/usr/bin/ipsave"
SLOWDNS_DIR="/etc/slowdns"
BACKEND_PORT="2223"              # port tujuan tunnel di localhost (lihat saran port di bawah)

# ---------------------------------------------------------------------
# 0. Cek dependensi dasar dulu, supaya gagalnya jelas di awal, bukan
#    di tengah proses setelah DNS sudah terlanjur diubah.
# ---------------------------------------------------------------------
check_deps() {
	for bin in curl jq wget systemctl; do
		if ! command -v "$bin" >/dev/null 2>&1; then
			echo "Error: '$bin' tidak ditemukan, install dulu sebelum lanjut." >&2
			exit 1
		fi
	done
	for f in "$DOMAIN_FILE" "$IP_FILE"; do
		if [[ ! -s "$f" ]]; then
			echo "Error: file $f belum ada/kosong. Pastikan domain & IP sudah di-setup." >&2
			exit 1
		fi
	done
}

# ---------------------------------------------------------------------
# 1. Delegasi domain NS ke Cloudflare + auto-detect NS_DOMAIN
#    NS_DOMAIN dihitung dari /etc/xray/domain, lalu ditulis ke $NS_FILE
#    supaya langkah instalasi berikutnya (atau run terpisah di lain
#    waktu) bisa auto-detect tanpa perlu hardcode ulang.
# ---------------------------------------------------------------------
ns_domain_cloudflare() {
	local DOMAIN="satsetvpn.web.id"
	local DOMAIN_PATH SUB
	DOMAIN_PATH=$(cat "$DOMAIN_FILE")
	SUB=$(cut -d "." -f1 < "$DOMAIN_FILE")
	NS_DOMAIN="ns-${SUB}.${DOMAIN}"

	local CF_ID="ajijainalganteng@gmail.com"
	local CF_KEY="cfk_ZVBC9kEehWaK7jShVSqrBzvGidktF41BvKPxusM4a0895611"
	local IP
	IP=$(cat "$IP_FILE")

	echo ">> Mendelegasikan NS record untuk ${NS_DOMAIN} -> ${DOMAIN_PATH} ..."

	local ZONE
	ZONE=$(curl -sfLX GET "https://api.cloudflare.com/client/v4/zones?name=${DOMAIN}&status=active" \
		-H "X-Auth-Email: ${CF_ID}" -H "X-Auth-Key: ${CF_KEY}" \
		-H "Content-Type: application/json" | jq -r '.result[0].id // empty')

	if [[ -z "$ZONE" ]]; then
		echo "Error: zone untuk ${DOMAIN} tidak ditemukan di akun Cloudflare ini." >&2
		exit 1
	fi

	local RECORD
	RECORD=$(curl -sfLX GET "https://api.cloudflare.com/client/v4/zones/${ZONE}/dns_records?type=NS&name=${NS_DOMAIN}" \
		-H "X-Auth-Email: ${CF_ID}" -H "X-Auth-Key: ${CF_KEY}" \
		-H "Content-Type: application/json" | jq -r '.result[0].id // empty')

	if [[ -z "$RECORD" ]]; then
		# Belum ada -> buat baru
		RECORD=$(curl -sfLX POST "https://api.cloudflare.com/client/v4/zones/${ZONE}/dns_records" \
			-H "X-Auth-Email: ${CF_ID}" -H "X-Auth-Key: ${CF_KEY}" \
			-H "Content-Type: application/json" \
			--data "{\"type\":\"NS\",\"name\":\"${NS_DOMAIN}\",\"content\":\"${DOMAIN_PATH}\",\"proxied\":false}" \
			| jq -r '.result.id // empty')
	else
		# Sudah ada -> update supaya tetap sinkron dengan domain/IP terbaru
		curl -sfLX PUT "https://api.cloudflare.com/client/v4/zones/${ZONE}/dns_records/${RECORD}" \
			-H "X-Auth-Email: ${CF_ID}" -H "X-Auth-Key: ${CF_KEY}" \
			-H "Content-Type: application/json" \
			--data "{\"type\":\"NS\",\"name\":\"${NS_DOMAIN}\",\"content\":\"${DOMAIN_PATH}\",\"proxied\":false}" >/dev/null
	fi

	if [[ -z "$RECORD" ]]; then
		echo "Error: gagal membuat/mengambil NS record untuk ${NS_DOMAIN}." >&2
		exit 1
	fi

	mkdir -p "$(dirname "$NS_FILE")"
	echo "$NS_DOMAIN" > "$NS_FILE"
	echo ">> NS_DOMAIN tersinkron: ${NS_DOMAIN} (disimpan di ${NS_FILE})"
}

# ---------------------------------------------------------------------
# Deteksi otomatis NS_DOMAIN: pakai variabel yang baru dihitung kalau
# ada, kalau tidak (mis. fungsi di atas dilewati di run berikutnya),
# baca dari file yang sudah tersimpan.
# ---------------------------------------------------------------------
detect_ns_domain() {
	if [[ -z "${NS_DOMAIN:-}" ]]; then
		if [[ -s "$NS_FILE" ]]; then
			NS_DOMAIN=$(cat "$NS_FILE")
		else
			echo "Error: NS_DOMAIN tidak diketahui. Jalankan ns_domain_cloudflare dulu." >&2
			exit 1
		fi
	fi
}

# ---------------------------------------------------------------------
# Deteksi otomatis IP publik server dari $IP_FILE (sumber yang sama
# dipakai ns_domain_cloudflare), supaya client.service tidak perlu IP
# hardcoded lagi.
# ---------------------------------------------------------------------
detect_server_ip() {
	if [[ -s "$IP_FILE" ]]; then
		SERVER_IP=$(cat "$IP_FILE")
	else
		echo "Error: $IP_FILE tidak ditemukan, tidak bisa auto-detect IP server." >&2
		exit 1
	fi
}

# ---------------------------------------------------------------------
# 2. Install dnstt: download, generate key, pasang sebagai service
#    systemd yang aktif (enable + start), bukan cuma didownload.
# ---------------------------------------------------------------------
install_dnstt() {
	detect_ns_domain
	detect_server_ip

	mkdir -p "$SLOWDNS_DIR"
	cd "$SLOWDNS_DIR"

	echo ">> Mengunduh binary dnstt ..."
	wget -qO dnstt-server "${REPOS}dnstt-server"
	wget -qO dnstt-client "${REPOS}dnstt-client"
	chmod +x dnstt-server dnstt-client

	if [[ ! -f server.key || ! -f server.pub ]]; then
		echo ">> Generate keypair server ..."
		./dnstt-server -gen-key -privkey-file server.key -pubkey-file server.pub
	else
		echo ">> Keypair sudah ada, skip generate."
	fi

	echo ">> Mengunduh unit service systemd ..."
	wget -qO /etc/systemd/system/client.service "${REPOS}client.service"
	wget -qO /etc/systemd/system/server.service "${REPOS}server.service"

	echo ">> Menyisipkan domain (${NS_DOMAIN}), IP server (${SERVER_IP}), dan port backend (${BACKEND_PORT}) ke unit service ..."
	sed -i \
		-e "s/xxxx/${NS_DOMAIN}/g" \
		-e "s/yyyy/${SERVER_IP}/g" \
		-e "s/zzzz/${BACKEND_PORT}/g" \
		/etc/systemd/system/client.service
	sed -i \
		-e "s/xxxx/${NS_DOMAIN}/g" \
		-e "s/zzzz/${BACKEND_PORT}/g" \
		/etc/systemd/system/server.service

	echo ">> Memasang service (enable + start) ..."
	systemctl daemon-reload
	systemctl enable --now server.service
	systemctl enable --now client.service

	echo ">> Status:"
	systemctl --no-pager --full status server.service client.service || true
}

# ---------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------
check_deps
ns_domain_cloudflare   # delegasi NS dulu, sebelum service yang bergantung padanya dijalankan
install_dnstt          # baru download + pasang + nyalakan service-nya
