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
	for bin in wget systemctl dig; do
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
# DELEGASI NS MANUAL + VERIFIKASI DNS OTOMATIS
# Tanpa API Token Cloudflare
# ---------------------------------------------------------------------
ns_domain_cloudflare() {
    local DOMAIN="satsetvpn.web.id"
    local DOMAIN_PATH SUB IP EXPECTED
    local ACTUAL A_ACTUAL PARENT_NS
    local ATTEMPT=0
    local VERIFIED=0
    local NS_RECORDS=""

    DOMAIN_PATH=$(tr -d '[:space:]' < "$DOMAIN_FILE")
    IP=$(tr -d '[:space:]' < "$IP_FILE")

    if [[ -z "$DOMAIN_PATH" || -z "$IP" ]]; then
        echo "Error: domain atau IP VPS kosong."
        return 1
    fi

    SUB="${DOMAIN_PATH%%.*}"
    NS_DOMAIN="ns-${SUB}.${DOMAIN}"

    EXPECTED=$(printf '%s' "$DOMAIN_PATH" |
        tr '[:upper:]' '[:lower:]' | sed 's/\.$//')

    echo
    echo "=============================================="
    echo "       RIPZZ STORE SLOWDNS DELEGATION"
    echo "=============================================="
    echo
    echo "Domain utama : $DOMAIN_PATH"
    echo "Domain NS    : $NS_DOMAIN"
    echo "IP VPS       : $IP"
    echo
    echo "Tambahkan record berikut di Cloudflare:"
    echo
    echo "----------------------------------------------"
    echo "RECORD A"
    echo "Type    : A"
    echo "Name    : $SUB"
    echo "Content : $IP"
    echo "Proxy   : DNS Only"
    echo "----------------------------------------------"
    echo
    echo "RECORD NS"
    echo "Type      : NS"
    echo "Name      : ns-$SUB"
    echo "Nameserver: $DOMAIN_PATH"
    echo "Proxy     : DNS Only"
    echo "----------------------------------------------"
    echo
    echo "Buka: https://dash.cloudflare.com/"
    echo "Pilih domain: $DOMAIN"
    echo "Masuk DNS > Records."
    echo "Pastikan kedua record sudah tersedia."
    echo

    read -r -p "Tekan ENTER jika DNS sudah disimpan di Cloudflare..."

    echo
    echo ">> Memulai verifikasi authoritative DNS..."
    echo ">> NS yang diharapkan: $EXPECTED"
    echo

    while [[ "$ATTEMPT" -lt 12 ]]; do

        NS_RECORDS=""

        # Ambil authoritative nameserver zona induk
        for PARENT_NS in $(dig +short NS "$DOMAIN" @1.1.1.1); do

            ACTUAL=$(dig +norecurse NS "$NS_DOMAIN" \
                @"$PARENT_NS" +noall +answer +authority 2>/dev/null |
                awk '$4 == "NS" {
                    gsub(/\.$/, "", $5)
                    print tolower($5)
                }')

            NS_RECORDS+="${ACTUAL}"$'\n'

            if echo "$ACTUAL" | grep -Fxq "$EXPECTED"; then
                VERIFIED=1
                break
            fi
        done

        if [[ "$VERIFIED" -eq 1 ]]; then
            break
        fi

        ATTEMPT=$((ATTEMPT + 1))
        echo ">> Menunggu publikasi DNS ($ATTEMPT/12)..."
        sleep 5
    done

    # Periksa apakah delegasi ditemukan
    if [[ "$VERIFIED" -ne 1 ]]; then
        echo
        echo "=============================================="
        echo "          VERIFIKASI NS GAGAL"
        echo "=============================================="
        echo
        echo "NS diharapkan : $EXPECTED"
        echo "NS ditemukan  : ${NS_RECORDS:-Belum ditemukan}"
        echo
        echo "Periksa kembali NS record Cloudflare."
        return 1
    fi

    echo ">> Record NS berhasil ditemukan."

    # Periksa IP domain target
    A_ACTUAL=$(dig +short A "$EXPECTED" @1.1.1.1 2>/dev/null |
        tr -d '\r')

    if ! echo "$A_ACTUAL" | grep -Fxq "$IP"; then
        echo
        echo "=============================================="
        echo "          VERIFIKASI IP GAGAL"
        echo "=============================================="
        echo
        echo "IP diharapkan : $IP"
        echo "IP ditemukan  : ${A_ACTUAL:-Belum ditemukan}"
        echo
        echo "Periksa A record domain di Cloudflare."
        return 1
    fi

    # Simpan domain NS setelah kedua pemeriksaan berhasil
    mkdir -p "$(dirname "$NS_FILE")"
    printf '%s\n' "$NS_DOMAIN" > "$NS_FILE"

    echo
    echo "=============================================="
    echo "       DELEGASI DNS BERHASIL"
    echo "=============================================="
    echo
    echo "NS_DOMAIN : $NS_DOMAIN"
    echo "TARGET    : $EXPECTED"
    echo "SERVER IP : $IP"
    echo "STATUS    : VERIFIED"
    echo "DISIMPAN  : $NS_FILE"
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
