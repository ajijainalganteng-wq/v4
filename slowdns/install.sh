#!/usr/bin/env bash
# Installer SlowDNS untuk VPS Ubuntu/Debian amd64.
# Cara pakai (harus dari file, bukan pipe):
#   sudo bash slowdns-installer.sh             -> menu
#   sudo bash slowdns-installer.sh install
#   sudo bash slowdns-installer.sh uninstall
set -Eeuo pipefail

SRC="${BASH_SOURCE[0]:-}"
if [[ -z "$SRC" || ! -f "$SRC" ]]; then
    echo "[ERROR] Jalankan installer dari file, jangan lewat pipe (curl | bash)." >&2
    exit 1
fi
WORK_DIR="$(CDPATH='' cd -- "$(dirname -- "$SRC")" && pwd -P)"
SCRIPT_FILE="$WORK_DIR/$(basename -- "$SRC")"

SLOWDNS_DIR="/etc/slowdns"
SYSTEMD_DIR="/etc/systemd/system"
SERVICE="slowdns.service"
ENV_FILE="$SLOWDNS_DIR/slowdns.env"
HELPER_FILE="$SLOWDNS_DIR/slowdns-net.sh"
BINARY="$SLOWDNS_DIR/slowdns-amd64"

GO_VERSION="1.24.4"
DNSTT_VERSION="v1.20260501.0"

UDP_PORT=""
UDP_ADDR=""
LISTEN_HOST=""
DOMAIN=""
UPSTREAM="127.0.0.1:22"
BINDINGS=()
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
    [[ "$(dpkg --print-architecture)" == "amd64" ]] ||
        fail "Binary slowdns-amd64 membutuhkan VPS amd64."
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
        git \
        tar \
        iproute2 \
        iptables

    local cmd
    for cmd in ip ss iptables; do
        command -v "$cmd" >/dev/null || fail "$cmd tidak tersedia setelah instalasi."
    done

    ok "Dependensi terpasang."
}

go_env() {
    export GOROOT=/usr/local/go
    export GOPATH=/root/go
    export GOTOOLCHAIN=local
    export PATH="/usr/local/go/bin:/root/go/bin:/usr/local/bin:$PATH"
}

go_ok() {
    local out
    out="$(/usr/local/go/bin/go version 2>/dev/null || true)"
    [[ "$out" == *" go${GO_VERSION} "* ]]
}

install_go() {
    log "Memasang Go ${GO_VERSION}..."

    local archive="/tmp/go${GO_VERSION}.linux-amd64.tar.gz"

    if go_ok; then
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

    go_env
    go_ok || fail "Verifikasi Go gagal."
    ok "$(/usr/local/go/bin/go version)"
}

install_dnstt() {
    log "Membangun DNSTT resmi ${DNSTT_VERSION}..."

    go_env
    mkdir -p "$SLOWDNS_DIR" /usr/local/bin

    GOBIN=/usr/local/bin go install \
        "www.bamsoftware.com/git/dnstt.git/dnstt-server@${DNSTT_VERSION}"

    GOBIN=/usr/local/bin go install \
        "www.bamsoftware.com/git/dnstt.git/dnstt-client@${DNSTT_VERSION}"

    [[ -x /usr/local/bin/dnstt-server ]] || fail "dnstt-server gagal dibangun."
    [[ -x /usr/local/bin/dnstt-client ]] || fail "dnstt-client gagal dibangun."

    install -m 755 /usr/local/bin/dnstt-server "$SLOWDNS_DIR/dnstt-server"
    install -m 755 /usr/local/bin/dnstt-client "$SLOWDNS_DIR/dnstt-client"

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
    local src="$WORK_DIR/slowdns-amd64"

    if [[ -f "$src" ]]; then
        install -m 755 "$src" "$BINARY"
    elif [[ ! -x "$BINARY" ]]; then
        fail "Letakkan slowdns-amd64 di folder installer."
    fi

    [[ -x "$BINARY" ]] || fail "Binary utama tidak tersedia."

    ok "Binary SlowDNS utama tersedia."
}

install_helper() {
    # Service memanggil salinan installer ini untuk memasang/melepas NOTRACK,
    # supaya service tetap jalan walaupun folder installer dipindah atau dihapus.
    if [[ "$SCRIPT_FILE" != "$HELPER_FILE" ]]; then
        install -m 755 "$SCRIPT_FILE" "$HELPER_FILE"
    fi
    ok "Helper jaringan: $HELPER_FILE"
}

configure_input() {
    local address port upstream_port

    ask "Listener IP (auto = semua IPv4 & IPv6)" "auto" address
    ask "UDP port" "53" port
    ask "SlowDNS domain" "" DOMAIN
    ask "SSH/upstream destination" "$UPSTREAM" UPSTREAM

    [[ "$port" =~ ^[0-9]{1,5}$ ]] || fail "Port UDP tidak valid."
    (( 10#$port >= 1 && 10#$port <= 65535 )) || fail "Port harus 1-65535."
    UDP_PORT="$((10#$port))"

    [[ "$DOMAIN" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}\.?$ ]] ||
        fail "Domain tidak valid."

    if [[ "$UPSTREAM" =~ ^\[[A-Fa-f0-9:.]+\]:([0-9]{1,5})$ ]] ||
       [[ "$UPSTREAM" =~ ^[A-Za-z0-9.-]+:([0-9]{1,5})$ ]]; then
        upstream_port="${BASH_REMATCH[1]}"
    else
        fail "Format upstream tidak valid (contoh: 127.0.0.1:22 atau [::1]:22)."
    fi

    (( 10#$upstream_port >= 1 && 10#$upstream_port <= 65535 )) ||
        fail "Port upstream harus 1-65535."

    if [[ "$address" == "auto" || "$address" == "0.0.0.0" || "$address" == "::" ]]; then
        LISTEN_HOST=""
        UDP_ADDR=":$UDP_PORT"
    elif [[ "$address" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        LISTEN_HOST="$address"
        UDP_ADDR="$address:$UDP_PORT"
    elif [[ "$address" == *:* && "$address" =~ ^[A-Fa-f0-9:]+$ ]]; then
        LISTEN_HOST="$address"
        UDP_ADDR="[$address]:$UDP_PORT"
    else
        fail "Listener IP tidak valid."
    fi
}

check_binding() {
    local binding="$1"
    local addr="${1%%,*}"

    [[ "$binding" =~ ^[A-Fa-f0-9:.]+,[A-Za-z0-9_][A-Za-z0-9_.:-]*$ ]] ||
        fail "Binding IP/interface tidak valid: $binding"

    case "$addr" in
        0.*|127.*|::|::1)
            fail "NOTRACK tidak boleh memakai loopback/unspecified: $addr"
            ;;
    esac
}

collect_bindings() {
    local host="${LISTEN_HOST,,}"
    local family line

    BINDINGS=()

    for family in 4 6; do
        while IFS= read -r line; do
            if [[ -n "$line" ]]; then
                BINDINGS+=("$line")
            fi
        done < <(
            ip -o "-$family" addr show scope global |
                awk -v host="$host" '
                    {
                        split($4, a, "/")
                        if (host == "" || tolower(a[1]) == host) print a[1] "," $2
                    }
                '
        )
    done

    (( ${#BINDINGS[@]} > 0 )) ||
        fail "IP listener tidak ditemukan di VPS (harus IP global yang terpasang di interface)."

    local binding
    for binding in "${BINDINGS[@]}"; do
        check_binding "$binding"
    done

    ok "Binding NOTRACK: ${BINDINGS[*]}"
}

# $1 = start|stop, $2 = iptables|ip6tables, $3 = PREROUTING|OUTPUT, $4... = spesifikasi aturan
notrack_rule() {
    local action="$1" tool="$2" chain="$3"
    shift 3

    local -a spec=("$@")
    local -a rule=(-m comment --comment slowdns-direct -j CT --notrack)

    if "$tool" -w 5 -t raw -C "$chain" "${spec[@]}" "${rule[@]}" 2>/dev/null; then
        if [[ "$action" == "stop" ]]; then
            "$tool" -w 5 -t raw -D "$chain" "${spec[@]}" "${rule[@]}" || return 1
        fi
    elif [[ "$action" == "start" ]]; then
        "$tool" -w 5 -t raw -I "$chain" 1 "${spec[@]}" "${rule[@]}" || return 1
    fi

    return 0
}

# $1 = start|stop, $2 = port, $3 = binding (ip,interface)
network_rules() {
    local action="$1" port="$2" binding="$3"
    local addr="${binding%%,*}"
    local iface="${binding#*,}"
    local tool="iptables"

    [[ "$addr" != *:* ]] || tool="ip6tables"
    command -v "$tool" >/dev/null || fail "$tool tidak ditemukan."

    notrack_rule "$action" "$tool" PREROUTING -i "$iface" -d "$addr" -p udp --dport "$port" || return 1
    notrack_rule "$action" "$tool" OUTPUT -s "$addr" -p udp --sport "$port" || return 1
}

# $1 = start|stop, $2 = port, $3... = binding
network_hook() {
    local action="$1" port="$2" binding
    shift 2

    case "$action" in
        start|stop) ;;
        *) fail "Aksi network tidak valid." ;;
    esac

    [[ "$port" =~ ^[0-9]+$ ]] || fail "Port NOTRACK tidak valid."
    (( $# > 0 )) || fail "Binding network tidak diberikan."

    for binding in "$@"; do
        check_binding "$binding"
    done

    if [[ "$action" == "start" ]]; then
        local -a applied=()
        local old

        for binding in "$@"; do
            if network_rules start "$port" "$binding"; then
                applied+=("$binding")
            else
                for old in "${applied[@]}"; do
                    network_rules stop "$port" "$old" || true
                done
                fail "Pemasangan aturan NOTRACK gagal untuk $binding."
            fi
        done
    else
        for binding in "$@"; do
            network_rules stop "$port" "$binding" || true
        done
    fi
}

stop_old_service() {
    systemctl stop "$SERVICE" 2>/dev/null || true
}

free_udp_port() {
    local holders

    holders="$(ss -H -lunp "sport = :$UDP_PORT" 2>/dev/null || true)"

    if [[ -z "$holders" ]]; then
        ok "Port UDP $UDP_PORT kosong."
        return 0
    fi

    # Ubuntu biasanya memakai systemd-resolved di 127.0.0.53:53 dan itu
    # menghalangi bind ke 0.0.0.0:53 / [::]:53.
    if [[ "$UDP_PORT" == "53" ]] && grep -Fq "systemd-resolve" <<< "$holders"; then
        log "Port 53 dipakai stub systemd-resolved, menonaktifkan stub listener..."

        mkdir -p /etc/systemd/resolved.conf.d
        printf '[Resolve]\nDNSStubListener=no\n' > /etc/systemd/resolved.conf.d/slowdns.conf

        systemctl restart systemd-resolved
        ln -sf /run/systemd/resolve/resolv.conf /etc/resolv.conf
        sleep 1

        holders="$(ss -H -lunp "sport = :$UDP_PORT" 2>/dev/null || true)"
    fi

    [[ -z "$holders" ]] ||
        fail "Port UDP $UDP_PORT sudah dipakai proses lain:"$'\n'"$holders"

    ok "Port UDP $UDP_PORT siap dipakai."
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

    log "Membuat key utama..."

    "$BINARY" -gen-key \
        -privkey-file "$TEMP_DIR/server.key" \
        -pubkey-file "$TEMP_DIR/server.pub" ||
        fail "Binary utama gagal membuat key."

    [[ -s "$TEMP_DIR/server.key" && -s "$TEMP_DIR/server.pub" ]] ||
        fail "Key utama tidak lengkap."

    install -m 600 "$TEMP_DIR/server.key" "$private"
    install -m 644 "$TEMP_DIR/server.pub" "$public"

    ok "Key utama berhasil dibuat."
}

write_config() {
    local tmp="$TEMP_DIR/environment"

    {
        printf 'SLOWDNS_UDP_ADDR="%s"\n' "$UDP_ADDR"
        printf 'SLOWDNS_UDP_PORT="%s"\n' "$UDP_PORT"
        printf 'SLOWDNS_DOMAIN="%s"\n' "$DOMAIN"
        printf 'SLOWDNS_UPSTREAM_ADDR="%s"\n' "$UPSTREAM"
        printf 'SLOWDNS_PRIVKEY_FILE="%s"\n' "$SLOWDNS_DIR/server.key"
        printf 'SLOWDNS_DIRECT_BINDINGS="%s"\n' "${BINDINGS[*]}"
    } > "$tmp"

    install -m 600 "$tmp" "$ENV_FILE"
}

write_service() {
    local unit="$SYSTEMD_DIR/$SERVICE"
    local binding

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

        for binding in "${BINDINGS[@]}"; do
            printf 'ExecStartPre=+/bin/bash "%s" __network start "%s" "%s"\n' \
                "$HELPER_FILE" "$UDP_PORT" "$binding"
        done

        cat <<EOF
ExecStart=$BINARY -udp \$SLOWDNS_UDP_ADDR -privkey-file \$SLOWDNS_PRIVKEY_FILE \$SLOWDNS_DOMAIN \$SLOWDNS_UPSTREAM_ADDR
Restart=on-failure
RestartSec=3s
LimitNOFILE=1048576
NoNewPrivileges=true

EOF

        for binding in "${BINDINGS[@]}"; do
            printf 'ExecStopPost=+/bin/bash "%s" __network stop "%s" "%s"\n' \
                "$HELPER_FILE" "$UDP_PORT" "$binding"
        done

        cat <<EOF
[Install]
WantedBy=multi-user.target
EOF
    } > "$TEMP_DIR/$SERVICE"

    install -m 644 "$TEMP_DIR/$SERVICE" "$unit"

    systemd-analyze verify "$unit" || fail "Validasi systemd gagal."

    systemctl daemon-reload
}

verify_listener() {
    local pid="" output=""

    log "Memeriksa UDP listener pada port ${UDP_PORT}..."

    for _ in {1..10}; do
        pid="$(systemctl show -p MainPID --value "$SERVICE")"
        output="$(ss -H -lunp "sport = :$UDP_PORT" 2>/dev/null || true)"

        if [[ "$pid" =~ ^[1-9][0-9]*$ ]] &&
           grep -Fq "pid=$pid," <<< "$output"; then

            ok "UDP listener aktif pada port $UDP_PORT (PID $pid)."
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

    fail "UDP listener SlowDNS tidak terdeteksi pada port $UDP_PORT."
}

print_summary() {
    echo
    echo "========== SLOWDNS SELESAI =========="
    echo "Binary       : $BINARY"
    echo "Domain       : $DOMAIN"
    echo "Listener     : $UDP_ADDR"
    echo "Upstream     : $UPSTREAM"
    echo "Go           : $(/usr/local/go/bin/go version)"
    echo "DNSTT        : $DNSTT_VERSION"
    echo "Private key  : $SLOWDNS_DIR/server.key"
    echo "Public key   : $SLOWDNS_DIR/server.pub"
    echo "Pubkey       : $(cat "$SLOWDNS_DIR/server.pub")"
    echo "DNSTT key    : $SLOWDNS_DIR/dnstt-server.key"
    echo "DNSTT pubkey : $SLOWDNS_DIR/dnstt-server.pub"
    echo "Service      : $SERVICE"
    echo "====================================="
    echo
    echo "Status : systemctl status slowdns"
    echo "Log    : journalctl -u slowdns -f"
}

install_service() {
    mkdir -p "$SLOWDNS_DIR"

    TEMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TEMP_DIR"' EXIT

    install_dependencies
    configure_input
    collect_bindings
    install_go
    resolve_binary
    install_helper

    stop_old_service
    free_udp_port
    generate_main_key
    install_dnstt

    write_config
    write_service

    log "Mengaktifkan service..."

    systemctl enable "$SERVICE" >/dev/null
    systemctl restart "$SERVICE" || true

    if ! systemctl is-active --quiet "$SERVICE"; then
        systemctl status "$SERVICE" --no-pager -l || true
        journalctl -u "$SERVICE" -n 40 --no-pager || true
        fail "SlowDNS gagal aktif."
    fi

    verify_listener
    print_summary
}

read_env() {
    grep -E "^$1=" "$ENV_FILE" | head -n 1 | cut -d= -f2- | tr -d '"'
}

uninstall_service() {
    log "Menghapus service SlowDNS..."

    systemctl disable --now "$SERVICE" 2>/dev/null || true

    # Bersihkan aturan NOTRACK sesuai konfigurasi yang tersimpan.
    if [[ -s "$ENV_FILE" ]]; then
        local port raw
        local -a saved=()

        port="$(read_env SLOWDNS_UDP_PORT || true)"
        raw="$(read_env SLOWDNS_DIRECT_BINDINGS || true)"
        read -r -a saved <<< "$raw" || true

        if [[ -n "$port" ]] && (( ${#saved[@]} > 0 )); then
            network_hook stop "$port" "${saved[@]}" || true
        fi
    fi

    rm -f "$SYSTEMD_DIR/$SERVICE" "$HELPER_FILE"

    systemctl daemon-reload
    systemctl reset-failed "$SERVICE" 2>/dev/null || true

    ok "Service dan aturan NOTRACK milik SlowDNS dihapus."
    echo "Binary, Go, konfigurasi, key, dan pengaturan systemd-resolved tetap dipertahankan."
}

main() {
    # Dipanggil oleh service: __network start|stop <port> <binding>...
    if [[ "${1:-}" == "__network" ]]; then
        [[ $# -ge 4 ]] || exit 1
        network_hook "$2" "$3" "${@:4}"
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

main "$@"
