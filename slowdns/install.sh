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
# 1. Konfigurasi delegasi NS manual melalui Cloudflare
#    Tanpa API Token dan tanpa Global API Key
# ---------------------------------------------------------------------
ns_domain_cloudflare() {
    local DOMAIN="satsetvpn.web.id"
    local DOMAIN_PATH SUB IP

    DOMAIN_PATH=$(cat "$DOMAIN_FILE" | tr -d '[:space:]')
    SUB=$(basename "$DOMAIN_PATH" | cut -d "." -f1)
    NS_DOMAIN="ns-${SUB}.${DOMAIN}"

    IP=$(cat "$IP_FILE" | tr -d '[:space:]')

    echo
    echo "=============================================="
    echo "       RIPZZ STORE - DELEGASI SLOWDNS"
    echo "=============================================="
    echo
    echo "Domain utama : $DOMAIN_PATH"
    echo "Domain NS    : $NS_DOMAIN"
    echo "IP VPS       : $IP"
    echo
    echo "Tambahkan DNS record berikut di Cloudflare:"
    echo
    echo "----------------------------------------------"
    echo "TYPE    : NS"
    echo "NAME    : $NS_DOMAIN"
    echo "TARGET  : $DOMAIN_PATH"
    echo "PROXY   : DNS Only"
    echo "----------------------------------------------"
    echo
    echo "Pastikan domain target memiliki A record:"
    echo
    echo "TYPE    : A"
    echo "NAME    : $DOMAIN_PATH"
    echo "CONTENT : $IP"
    echo "PROXY   : DNS Only"
    echo
    echo "=============================================="
    echo "1. Buka https://dash.cloudflare.com/"
    echo "2. Pilih domain $DOMAIN"
    echo "3. Masuk ke menu DNS > Records"
    echo "4. Tambahkan NS record di atas."
    echo "5. Pastikan target A record mengarah ke IP VPS."
    echo "=============================================="
    echo

    read -r -p "Jika DNS record sudah ditambahkan, tekan ENTER untuk melanjutkan..."

    echo
    echo ">> Memeriksa delegasi NS..."

    
local ATTEMPT=0
local VERIFIED=0

EXPECTED=$(echo "$DOMAIN_PATH" |
    tr '[:upper:]' '[:lower:]' |
    sed 's/\.$//')

while [[ $ATTEMPT -lt 12 ]]; do

    ACTUAL=$(dig +short NS "$NS_DOMAIN" @1.1.1.1 |
        sed 's/\.$//' |
        tr '[:upper:]' '[:lower:]')

    if echo "$ACTUAL" | grep -Fxq "$EXPECTED"; then
        VERIFIED=1
        echo ">> Delegasi NS berhasil terdeteksi."
        break
    fi

    ATTEMPT=$((ATTEMPT + 1))
    echo ">> Menunggu propagasi DNS ($ATTEMPT/12)..."
    sleep 5
done

if [[ "$VERIFIED" -ne 1 ]]; then
    echo "Error: Delegasi NS belum terdeteksi."
    exit 1
fi

    mkdir -p "$(dirname "$NS_FILE")"
    echo "$NS_DOMAIN" > "$NS_FILE"

    echo
    echo ">> Delegasi NS berhasil diverifikasi."
    echo ">> NS_DOMAIN: $NS_DOMAIN"
    echo ">> Disimpan di: $NS_FILE"
    echo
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
