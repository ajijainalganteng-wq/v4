#!/usr/bin/env bash
set -Eeuo pipefail

WORK_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
SCRIPT_FILE="$WORK_DIR/$(basename -- "${BASH_SOURCE[0]}")"

SLOWDNS_DIR="/etc/slowdns"
SYSTEMD_DIR="/etc/systemd/system"
SERVICE="slowdns.service"
ENV_FILE="$SLOWDNS_DIR/slowdns.env"

GO_VERSION="1.24.4"
DNSTT_VERSION="v1.20260501.0"

BINARY="$SLOWDNS_DIR/slowdns-amd64"
UDP_ADDR=""
DOMAIN=""
UPSTREAM="127.0.0.1:22"
DIRECT_BINDINGS=""
TEMP_DIR=""

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

log() {
    echo "[*] $*"
}

ok() {
    echo "[OK] $*"
}

check_root() {
    [[ $EUID -eq 0 ]] || fail "Jalankan sebagai root."
    command -v apt-get >/dev/null || fail "Ubuntu/Debian diperlukan."
    command -v systemctl >/dev/null || fail "systemd tidak ditemukan."
    command -v ss >/dev/null || fail "iproute2 belum tersedia."

    [[ "$(dpkg --print-architecture)" == "amd64" ]] ||
        fail "Binary slowdns-amd64 membutuhkan VPS amd64."

    [[ "$SCRIPT_FILE" != *[[:space:]]* ]] ||
        fail "Folder installer tidak boleh mengandung spasi."
}

ask() {
    local answer
    read -r -p "$1 [$2]: " answer || fail "Input dibatalkan."
    printf -v "$3" '%s' "${answer:-$2}"
}

install_dependencies() {
    log "Memasang dependensi..."

    export DEBIAN_FRONTEND=noninteractive

    apt-get update -y

    apt-get install -y \
        ca-certificates \
        curl \
        wget \
        tar \
        iproute2 \
        iptables \
        iptables-persistent \
        netfilter-persistent

    ok "Dependensi terpasang."
}

install_go() {
    log "Memasang Go ${GO_VERSION}..."

    local archive="/tmp/go${GO_VERSION}.linux-amd64.tar.gz"

    if [[ -x /usr/local/go/bin/go ]] &&
       /usr/local/go/bin/go version | grep -q "go${GO_VERSION}"; then
        ok "Go ${GO_VERSION} sudah tersedia."
    else
        curl -fL --retry 3 \
            "https://go.dev/dl/go${GO_VERSION}.linux-amd64.tar.gz" \
            -o "$archive"

        rm -rf /usr/local/go
        tar -C /usr/local -xzf "$archive"
        rm -f "$archive"
    fi

    cat > /etc/profile.d/go.sh <<'EOF'
export GOROOT=/usr/local/go
export GOPATH=/root/go
export PATH=/usr/local/go/bin:/root/go/bin:/usr/local/bin:$PATH
EOF

    export GOROOT=/usr/local/go
    export GOPATH=/root/go
    export PATH="/usr/local/go/bin:/root/go/bin:/usr/local/bin:$PATH"
    export GOTOOLCHAIN=local

    go version | grep -q "go${GO_VERSION}" ||
        fail "Verifikasi Go gagal."

    ok "$(go version)"
}

install_dnstt() {
    log "Membangun DNSTT resmi..."

    export GOROOT=/usr/local/go
    export GOPATH=/root/go
    export PATH="/usr/local/go/bin:/root/go/bin:/usr/local/bin:$PATH"
    export GOTOOLCHAIN=local

    mkdir -p "$SLOWDNS_DIR" /usr/local/bin

    GOBIN=/usr/local/bin go install \
        "www.bamsoftware.com/git/dnstt.git/dnstt-server@${DNSTT_VERSION}"

    GOBIN=/usr/local/bin go install \
        "www.bamsoftware.com/git/dnstt.git/dnstt-client@${DNSTT_VERSION}"

    [[ -x /usr/local/bin/dnstt-server ]] ||
        fail "dnstt-server gagal dibangun."

    [[ -x /usr/local/bin/dnstt-client ]] ||
        fail "dnstt-client gagal dibangun."

    install -m 755 /usr/local/bin/dnstt-server \
        "$SLOWDNS_DIR/dnstt-server"

    install -m 755 /usr/local/bin/dnstt-client \
        "$SLOWDNS_DIR/dnstt-client"

    local private="$SLOWDNS_DIR/dnstt-server.key"
    local public="$SLOWDNS_DIR/dnstt-server.pub"

    if [[ -s "$private" && -s "$public" ]]; then
        chmod 600 "$private"
        chmod 644 "$public"
        ok "Key DNSTT lama dipertahankan."

    elif [[ ! -e "$private" && ! -e "$public" ]]; then
        "$SLOWDNS_DIR/dnstt-server" -gen-key \
            -privkey-file "$TEMP_DIR/dnstt-server.key" \
            -pubkey-file "$TEMP_DIR/dnstt-server.pub" ||
            fail "DNSTT gagal membuat key."

        [[ -s "$TEMP_DIR/dnstt-server.key" &&
           -s "$TEMP_DIR/dnstt-server.pub" ]] ||
            fail "Pasangan key DNSTT tidak lengkap."

        install -m 600 "$TEMP_DIR/dnstt-server.key" "$private"
        install -m 644 "$TEMP_DIR/dnstt-server.pub" "$public"

    else
        fail "Pasangan key DNSTT tidak lengkap. Key lama tidak diubah."
    fi

    ok "DNSTT resmi selesai dipasang."
}

resolve_binary() {
    local source="$WORK_DIR/slowdns-amd64"

    if [[ -f "$source" ]]; then
        install -m 755 "$source" "$BINARY"
    elif [[ ! -x "$BINARY" ]]; then
        fail "Letakkan slowdns-amd64 di folder installer."
    fi

    [[ -x "$BINARY" ]] || fail "Binary utama tidak tersedia."

    ok "Binary SlowDNS utama tersedia."
}

configure_input() {
    local address port upstream_port

    ask "Listener IP (auto = IPv4 dan IPv6)" "auto" address
    ask "UDP port" "53" port
    ask "SlowDNS domain" "" DOMAIN
    ask "SSH/upstream destination" "$UPSTREAM" UPSTREAM

    [[ "$port" =~ ^[0-9]{1,5}$ ]] ||
        fail "Port UDP tidak valid."

    (( 10#$port >= 1 && 10#$port <= 65535 )) ||
        fail "Port harus 1-65535."

    [[ "$DOMAIN" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}\.?$ ]] ||
        fail "Domain tidak valid."

    if [[ "$UPSTREAM" =~ ^\[[A-Fa-f0-9:.]+\]:[0-9]{1,5}$ ]]; then
        upstream_port="${UPSTREAM##*:}"
        upstream_port="${upstream_port%]}"
    elif [[ "$UPSTREAM" =~ ^[A-Za-z0-9.-]+:[0-9]{1,5}$ ]]; then
        upstream_port="${UPSTREAM##*:}"
    else
        fail "Format upstream tidak valid."
    fi

    (( 10#$upstream_port >= 1 && 10#$upstream_port <= 65535 )) ||
        fail "Port upstream harus 1-65535."

    if [[ "$address" == "auto" ]]; then
        UDP_ADDR=":$port"
    elif [[ "$address" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        UDP_ADDR="$address:$port"
    elif [[ "$address" =~ ^[A-Fa-f0-9:]+$ && "$address" == *:* ]]; then
        UDP_ADDR="[$address]:$port"
    else
        fail "Listener IP tidak valid."
    fi
}

address_bindings() {
    local host="$1"
    local family

    for family in 4 6; do
        ip -o "-$family" addr show scope global |
        awk -v host="$host" '
            {
                split($4,a,"/")
                if(host=="" || a[1]==host)
                    print a[1] "," $2
            }
        '
    done
}

prepare_bindings() {
    local host="${UDP_ADDR%:*}"
    host="${host#[}"
    host="${host%]}"

    [[ "$host" == "0.0.0.0" || "$host" == "::" ]] && host=""

    DIRECT_BINDINGS="$(address_bindings "$host" | sort -u | tr '\n' ' ')"

    [[ -n "${DIRECT_BINDINGS// /}" ]] ||
        fail "IP VPS tidak ditemukan atau bukan IP global."

    [[ "${UDP_ADDR##*:}" == "53" ]] ||
        fail "Konfigurasi NOTRACK membutuhkan UDP 53."

    local binding
    for binding in $DIRECT_BINDINGS; do
        check_binding "$binding"
    done
}

check_binding() {
    [[ "$1" =~ ^[A-Fa-f0-9:.]+,[A-Za-z0-9_][A-Za-z0-9_.:-]*$ ]] ||
        fail "Binding IP/interface tidak valid: $1"

    case "${1%%,*}" in
        0.*|127.*|::|::1)
            fail "NOTRACK tidak boleh menggunakan loopback."
            ;;
    esac
}

network_rules() {
    local action="$1"
    local binding="$2"
    local address="${binding%%,*}"
    local interface="${binding#*,}"
    local tool="iptables"

    [[ "$address" != *:* ]] || tool="ip6tables"

    command -v "$tool" >/dev/null ||
        fail "$tool tidak ditemukan."

    if "$tool" -w 5 -t raw -C PREROUTING \
        -i "$interface" -d "$address" -p udp --dport 53 \
        -m comment --comment slowdns-direct -j CT --notrack \
        2>/dev/null; then

        if [[ "$action" == "stop" ]]; then
            "$tool" -w 5 -t raw -D PREROUTING \
                -i "$interface" -d "$address" -p udp --dport 53 \
                -m comment --comment slowdns-direct -j CT --notrack
        fi
    elif [[ "$action" == "start" ]]; then
        "$tool" -w 5 -t raw -I PREROUTING 1 \
            -i "$interface" -d "$address" -p udp --dport 53 \
            -m comment --comment slowdns-direct -j CT --notrack
    fi

    if "$tool" -w 5 -t raw -C OUTPUT \
        -s "$address" -p udp --sport 53 \
        -m comment --comment slowdns-direct -j CT --notrack \
        2>/dev/null; then

        if [[ "$action" == "stop" ]]; then
            "$tool" -w 5 -t raw -D OUTPUT \
                -s "$address" -p udp --sport 53 \
                -m comment --comment slowdns-direct -j CT --notrack
        fi
    elif [[ "$action" == "start" ]]; then
        "$tool" -w 5 -t raw -I OUTPUT 1 \
            -s "$address" -p udp --sport 53 \
            -m comment --comment slowdns-direct -j CT --notrack
    fi
}

network_hook() {
    local action="$1"
    shift

    local binding

    [[ "$action" == "start" || "$action" == "stop" ]] ||
        fail "Aksi network tidak valid."

    [[ "$#" -gt 0 ]] ||
        fail "Binding network tidak diberikan."

    for binding in "$@"; do
        check_binding "$binding"
    done

    if [[ "$action" == "start" ]]; then
        local completed=()

        for binding in "$@"; do
            if network_rules start "$binding"; then
                completed+=("$binding")
            else
                local old_binding
                for old_binding in "${completed[@]}"; do
                    network_rules stop "$old_binding" || true
                done
                fail "Pemasangan aturan NOTRACK gagal."
            fi
        done
    else
        for binding in "$@"; do
            network_rules stop "$binding" || true
        done
    fi
}

write_config() {
    cat > "$TEMP_DIR/environment" <<EOF
SLOWDNS_UDP_ADDR="$UDP_ADDR"
SLOWDNS_DOMAIN="$DOMAIN"
SLOWDNS_UPSTREAM_ADDR="$UPSTREAM"
SLOWDNS_PRIVKEY_FILE="$SLOWDNS_DIR/server.key"
SLOWDNS_DIRECT_BINDINGS="$DIRECT_BINDINGS"
EOF

    install -m 600 "$TEMP_DIR/environment" "$ENV_FILE"
}

generate_main_key() {
    local private="$SLOWDNS_DIR/server.key"
    local public="$SLOWDNS_DIR/server.pub"

    if [[ -s "$private" && -s "$public" ]]; then
        chmod 600 "$private"
        chmod 644 "$public"
        ok "Key SlowDNS lama dipertahankan."
        return
    fi

    [[ ! -e "$private" && ! -e "$public" ]] ||
        fail "Pasangan key utama tidak lengkap. Tidak mengganti key otomatis."

    "$BINARY" -gen-key \
        -privkey-file "$TEMP_DIR/server.key" \
        -pubkey-file "$TEMP_DIR/server.pub" ||
        fail "Binary utama gagal membuat key."

    [[ -s "$TEMP_DIR/server.key" &&
       -s "$TEMP_DIR/server.pub" ]] ||
        fail "Key utama tidak lengkap."

    install -m 600 "$TEMP_DIR/server.key" "$private"
    install -m 644 "$TEMP_DIR/server.pub" "$public"

    ok "Key utama berhasil dibuat."
}

write_service() {
    local unit="$SYSTEMD_DIR/$SERVICE"

    {
        cat <<EOF
[Unit]
Description=SlowDNS Main Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$SLOWDNS_DIR
EnvironmentFile=$ENV_FILE
EOF

        local binding

        for binding in $DIRECT_BINDINGS; do
            printf 'ExecStartPre=+/bin/bash "%s" __network start "%s"\n' \
                "$SCRIPT_FILE" "$binding"
        done

        cat <<EOF
ExecStart=$BINARY -udp \$SLOWDNS_UDP_ADDR -privkey-file \$SLOWDNS_PRIVKEY_FILE \$SLOWDNS_DOMAIN \$SLOWDNS_UPSTREAM_ADDR
Restart=on-failure
RestartSec=3s
LimitNOFILE=1048576
NoNewPrivileges=true

EOF

        for binding in $DIRECT_BINDINGS; do
            printf 'ExecStopPost=+/bin/bash "%s" __network stop "%s"\n' \
                "$SCRIPT_FILE" "$binding"
        done

        cat <<EOF
[Install]
WantedBy=multi-user.target
EOF
    } > "$TEMP_DIR/$SERVICE"

    install -m 644 "$TEMP_DIR/$SERVICE" "$SYSTEMD_DIR/$SERVICE"

    systemd-analyze verify "$SYSTEMD_DIR/$SERVICE" ||
        fail "Validasi systemd gagal."

    systemctl daemon-reload
}

verify_listener() {
    local port="${UDP_ADDR##*:}"
    local pid=""
    local output=""
    local attempt

    log "Memeriksa UDP listener pada port ${port}..."

    for attempt in {1..10}; do
        pid="$(systemctl show -p MainPID --value "$SERVICE")"
        output="$(ss -H -lunp "sport = :$port" 2>/dev/null || true)"

        if [[ "$pid" =~ ^[1-9][0-9]*$ ]] &&
           grep -Fq "slowdns-amd64" <<< "$output" &&
           grep -Fq "pid=$pid," <<< "$output"; then

            ok "UDP listener aktif pada port $port (PID $pid)."
            return 0
        fi

        sleep 1
    done

    echo
    echo "===== HASIL PEMERIKSAAN UDP ====="
    echo "$output"
    echo "===== STATUS SERVICE ====="
    systemctl status "$SERVICE" --no-pager -l || true
    echo "===== LOG SERVICE ====="
    journalctl -u "$SERVICE" -n 40 --no-pager || true

    fail "UDP listener SlowDNS tidak terdeteksi pada port $port."
}

install_service() {
    mkdir -p "$SLOWDNS_DIR"

    TEMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TEMP_DIR"' EXIT

    install_dependencies
    install_go
    resolve_binary

    configure_input
    prepare_bindings

    log "Membuat key utama..."
    generate_main_key

    install_dnstt

    # Hentikan service lama sebelum mengganti konfigurasi.
    systemctl stop "$SERVICE" 2>/dev/null || true

    write_config
    write_service

    log "Mengaktifkan service..."

    systemctl enable "$SERVICE"
    systemctl restart "$SERVICE"

    systemctl is-active --quiet "$SERVICE" ||
        {
            systemctl status "$SERVICE" --no-pager -l || true
            journalctl -u "$SERVICE" -n 40 --no-pager || true
            fail "SlowDNS gagal aktif."
        }

    verify_listener

    ok "SlowDNS berhasil diaktifkan."

    echo
    echo "========== SLOWDNS SELESAI =========="
    echo "Binary       : $BINARY"
    echo "Domain       : $DOMAIN"
    echo "Listener     : $UDP_ADDR"
    echo "Upstream     : $UPSTREAM"
    echo "Go           : $(go version)"
    echo "DNSTT        : $DNSTT_VERSION"
    echo "Private key  : $SLOWDNS_DIR/server.key"
    echo "Public key   : $SLOWDNS_DIR/server.pub"
    echo "DNSTT key    : $SLOWDNS_DIR/dnstt-server.key"
    echo "DNSTT pubkey : $SLOWDNS_DIR/dnstt-server.pub"
    echo "Service      : $SERVICE"
    echo "====================================="
    echo
    echo "Status : systemctl status slowdns"
    echo "Log    : journalctl -u slowdns -f"
}

uninstall_service() {
    log "Menghapus service SlowDNS..."

    systemctl disable --now "$SERVICE" 2>/dev/null || true

    # Bersihkan aturan NOTRACK berdasarkan konfigurasi installer.
    if [[ -s "$ENV_FILE" ]]; then
        local saved_bindings=""
        local -a bindings=()

        saved_bindings="$(
            sed -n 's/^SLOWDNS_DIRECT_BINDINGS="\(.*\)"$/\1/p' "$ENV_FILE"
        )"

        if [[ -n "$saved_bindings" ]]; then
            read -r -a bindings <<< "$saved_bindings"
            network_hook stop "${bindings[@]}" || true
        fi
    fi

    rm -f "$SYSTEMD_DIR/$SERVICE"

    systemctl daemon-reload
    systemctl reset-failed "$SERVICE" 2>/dev/null || true

    ok "Service dan aturan NOTRACK milik SlowDNS dihapus."
    echo "Binary, Go, konfigurasi dan key tetap dipertahankan."
}

main() {
    if [[ "${1:-}" == "__network" ]]; then
        local action="${2:-}"
        [[ "$#" -ge 2 ]] || exit 1
        shift 2
        network_hook "$action" "$@"
        return
    fi

    check_root

    local choice="${1:-}"

    if [[ -z "$choice" ]]; then
        echo "========== SLOWDNS =========="
        echo "1. Install SlowDNS"
        echo "2. Uninstall SlowDNS"
        echo "============================="
        ask "Pilih" "1" choice
    fi

    case "$choice" in
        1|install)
            install_service
            ;;
        2|uninstall)
            uninstall_service
            ;;
        *)
            fail "Pilihan tidak valid."
            ;;
    esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
