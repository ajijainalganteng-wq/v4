#!/bin/bash
# Copyright (c) 2026 Eng. Abdelrahman Rabie. All rights reserved.
# ==========================================================
#  AutoVPN-Pro - install/slowdns.sh
#  Installs SlowDNS (DNSTT): DNS tunnelling on UDP 53.
#
#  ORIGINAL module for AutoVPN-Pro — the AutoscriptXRAY base
#  has no SlowDNS/DNSTT at all, so this was written for this
#  project. DNSTT is built from the Bam Software git source
#  ONLY (https://www.bamsoftware.com/git/dnstt.git): the
#  dnsgt/dnstt GitHub repository has NO releases, so any
#  GitHub-release download of DNSTT always fails with 404.
#
#  The installer asks for the NS domain (e.g.
#  dns.example.com) whose NS record points at this VPS.
#  DNSTT listens on UDP 5300; iptables redirects UDP 53 to it.
# ==========================================================
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$SCRIPT_DIR/install/common.sh"

step "Installing SlowDNS (DNSTT)..."
run_with_progress "Updating package lists" apt update -y || warn "apt update failed; continuing."
run_with_progress "Installing SlowDNS dependencies" apt install -y git iptables \
    || warn "Some SlowDNS dependencies failed to install."

mkdir -p /etc/vpn /etc/slowdns

# ---------- NS domain ----------
# Asked up front by setup.sh (setup_slowdns_domain) so the installer
# prompts for it like the main domain. This module only asks when it
# is run standalone and no saved domain exists.
NS_DOMAIN=""
if [[ -s /etc/vpn/slowdns.conf ]]; then
    NS_DOMAIN=$(grep -oP '^NS_DOMAIN="\K[^"]+' /etc/vpn/slowdns.conf 2>/dev/null || true)
fi
if [[ -z "$NS_DOMAIN" ]]; then
    NS_DOMAIN="$(setup_slowdns_domain)"
fi
step "SlowDNS NS domain: $NS_DOMAIN"
warn "SlowDNS needs an NS record at your DNS provider: $NS_DOMAIN NS -> $(cat /root/domain 2>/dev/null | tr -d '[:space:]') — without it, no client can reach the tunnel."

# ---------- build DNSTT from Bam Software git source ONLY ----------
if ! command -v dnstt-server >/dev/null 2>&1 && [[ ! -x /usr/local/bin/dnstt-server ]]; then
    step "Building DNSTT from Bam Software git source..."
    rm -rf /tmp/dnstt
    ensure_go || warn "No usable Go toolchain — the DNSTT build will probably fail."
    export HOME="${HOME:-/root}" GOFLAGS="-buildvcs=false"
    _cloned=0
    # No --depth 1 here: Bam Software's git server is dumb-HTTP and
    # does not support shallow clones ("dumb http transport does not
    # support shallow capabilities") — a shallow clone fails every time.
    for _try in 1 2 3; do
        rm -rf /tmp/dnstt
        if run_with_progress "Cloning DNSTT (try $_try/3)" git clone https://www.bamsoftware.com/git/dnstt.git /tmp/dnstt; then _cloned=1; break; fi
        sleep 5
    done
    if (( _cloned == 1 )); then
        cd /tmp/dnstt || exit 1
        # Build errors are shown (they used to be sent to /dev/null).
        run_with_progress "Building DNSTT" bash -c 'go build -o /usr/local/bin/dnstt-server ./dnstt-server || go build -o /usr/local/bin/dnstt-server ./cmd/dnstt-server' \
            || warn "DNSTT build failed — SlowDNS will not start."
        chmod +x /usr/local/bin/dnstt-server 2>/dev/null || true
        cd / && rm -rf /tmp/dnstt
    else
        warn "Could not clone the DNSTT git source — SlowDNS will not start."
    fi
fi
# v2.47: a failed build must not be recorded DONE (poisoning resume).
# Fail loudly when the binary is still absent after the build attempt.
[[ -x /usr/local/bin/dnstt-server ]] || { err "DNSTT build failed — /usr/local/bin/dnstt-server is missing after the build attempt."; exit 1; }

# ---------- keypair ----------
if [[ ! -f /etc/vpn/dnstt.key ]]; then
    if [[ -x /usr/local/bin/dnstt-server ]]; then
        /usr/local/bin/dnstt-server -gen-key -privkey-file /etc/vpn/dnstt.key \
            -pubkey-file /etc/vpn/dnstt.pub >/dev/null 2>&1 \
            || warn "DNSTT key generation failed."
        chmod 600 /etc/vpn/dnstt.key 2>/dev/null || true
        chmod 644 /etc/vpn/dnstt.pub 2>/dev/null || true
    fi
fi
if [[ -f /etc/vpn/dnstt.pub ]]; then
    step "DNSTT public key (give this to clients): $(cat /etc/vpn/dnstt.pub)"
fi

# ---------- service ----------
# DNSTT listen address: :5300 normally (all interfaces — the
# iptables REDIRECT delivers to the interface IP, not loopback,
# so a loopback-only socket would never receive the packets), but
# 127.0.0.1:5302 when DNS Boost is installed — the router owns
# 5300 then and forwards to the old tunnel on loopback. A re-run
# of this installer must never steal 5300 back from the router,
# or the new tunnel (and the old one behind it) goes dark.
DNSTT_LISTEN=":5300"
if [[ -f /etc/vpn/dnsboost.conf ]]; then
    DNSTT_LISTEN="127.0.0.1:5302"
    step "DNS Boost is installed — old tunnel stays on 5302 (behind the router)."
fi
cat > /etc/systemd/system/slowdns.service <<EOF
# Copyright (c) 2026 Eng. Abdelrahman Rabie. All rights reserved.
[Unit]
Description=SlowDNS (DNSTT) Server
After=network.target

[Service]
Type=simple
User=root
ExecStart=/usr/local/bin/dnstt-server -udp $DNSTT_LISTEN -privkey-file /etc/vpn/dnstt.key $NS_DOMAIN 127.0.0.1:22
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
chmod 644 /etc/systemd/system/slowdns.service

# ---------- iptables: redirect UDP 53 to DNSTT on 5300 ----------
# Insert at the TOP of PREROUTING (-I 1), never append: udp-custom
# installs a catch-all DNAT (all UDP -> 36712) and iptables uses the
# first match, so an appended rule for port 53 would never fire and
# no query would ever reach DNSTT (verified live: resolvers got
# SERVFAIL while tcpdump showed the queries arriving). DNSTT listens
# on all interfaces (:5300) because REDIRECT delivers to the
# interface IP, not to 127.0.0.1, so a loopback-only socket would
# never receive the packets either.
iptables -t nat -D PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null || true
iptables -t nat -C PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null || \
iptables -t nat -I PREROUTING 1 -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null || true
netfilter-persistent save >/dev/null 2>&1 || true

if [[ -x /usr/local/bin/dnstt-server ]]; then
    enable_service slowdns
    # Verify the listener — enable_service only checks is-active,
    # and a service can report active while not bound. v2.48: when
    # DNS Boost is installed the old tunnel listens on 127.0.0.1:5302
    # (the dns-router owns 5300), so checking :5300 then only proves
    # the router is up, not the tunnel. Check :5302 in that case.
    _LS_PORT="5300"
    [[ -f /etc/vpn/dnsboost.conf ]] && _LS_PORT="5302"
    _LS_OK=0
    for _i in 1 2; do
        if ss -uln 2>/dev/null | grep -q ":$_LS_PORT "; then _LS_OK=1; break; fi
        sleep 2
        systemctl restart slowdns >/dev/null 2>&1 || true
    done
    if (( _LS_OK == 0 )); then
        warn "SlowDNS is not listening on UDP $_LS_PORT after 2 attempts — check 'systemctl status slowdns'."
        exit 1
    fi
else
    err "dnstt-server binary is missing — SlowDNS was not started."
    exit 1
fi
ok "SlowDNS installed. NS domain: $NS_DOMAIN | UDP 53 -> 5300 | Public key: /etc/vpn/dnstt.pub"
