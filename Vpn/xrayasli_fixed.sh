#!/bin/bash
Green="\e[92;1m"
RED="\033[1;31m"
YELLOW="\033[33m"
BLUE="\033[36m"
FONT="\033[0m"
GREENBG="\033[42;37m"
REDBG="\033[41;37m"
OK="${Green}--->${FONT}"
ERROR="${RED}[ERROR]${FONT}"
GRAY="\e[1;30m"
NC='\e[0m'
EROR="${ERROR}"
export NEEDRESTART_MODE=a          # cegah prompt needrestart di Ubuntu 22.04+
export DEBIAN_FRONTEND=noninteractive
XRAY_VERSION="1.8.24"              # versi Xray yang dipin (sesuai config.json repo)
red='\e[1;31m'
green='\e[0;32m'
TIME=$(date '+%d %b %Y')
TIMES="10"
CHATID="7325977028"
KEY="8980826138:AAGSWatgSRP5JuqWo2tOVmlWZx_0UUz5mu0"   # PERINGATAN: token bocor, sebaiknya di-revoke via @BotFather
URL="https://api.telegram.org/bot$KEY/sendMessage"
function print_ok() {
    echo -e "${OK} ${BLUE} $1 ${FONT}"
}
function print_install() {
    echo -e "${green} =============================== ${FONT}"
    echo -e "${YELLOW} # $1 ${FONT}"
    echo -e "${green} =============================== ${FONT}"
    sleep 1
}
function print_error() {
    echo -e "${ERROR} ${REDBG} $1 ${FONT}"
}
function print_success() {
    if [[ 0 -eq $? ]]; then
        echo -e "${green} =============================== ${FONT}"
        echo -e "${Green} # $1 berhasil dipasang"
        echo -e "${green} =============================== ${FONT}"
        sleep 2
    fi
}
clear
# Pasang daftar paket; jika satu paket tidak ada di rilis ini, paket lain tetap terpasang
apt_install_list() {
    if ! apt-get install -y "$@" >/dev/null 2>&1; then
        local p
        for p in "$@"; do
            apt-get install -y "$p" >/dev/null 2>&1 || echo "[WARN] paket '$p' dilewati (tidak tersedia di OS ini)"
        done
    fi
}
function check_os_version() {
    local os_id os_version

    os_id=$(grep -w ID /etc/os-release | cut -d= -f2 | tr -d '"')
    os_version=$(grep -w VERSION_ID /etc/os-release | cut -d= -f2 | tr -d '"')

    case "$os_id" in
        ubuntu)
            case "$os_version" in
                20.04|22.04|22.10|23.04|24.04|24.10|25.04|25.10|26.04|26.10)
                    print_ok "OS Supported: Ubuntu $os_version"
                ;;
                *)
                    print_error "Ubuntu $os_version is not supported."
                    exit 1
                ;;
            esac
        ;;
        debian)
            case "$os_version" in
                10|11|12|13|14|15)
                    print_ok "OS Supported: Debian $os_version"
                ;;
                *)
                    print_error "Debian $os_version is not supported."
                    exit 1
                ;;
            esac
        ;;
        *)
            print_error "OS ($os_id $os_version) is not supported."
            exit 1
        ;;
    esac
}

if [[ $(uname -m) == "x86_64" ]]; then
    print_ok "Architecture Supported: $(uname -m)"
else
    print_error "Architecture Not Supported: $(uname -m)"
    exit 1
fi

# Cek versi OS
check_os_version

if [ "${EUID}" -ne 0 ]; then
    print_error "You need to run this script as root"
    exit 1
fi
if [ "$(systemd-detect-virt)" == "openvz" ]; then
    print_error "OpenVZ is not supported"
    exit 1
fi
apt-get update -y
apt install -y wget curl
print_install "Menambakan Data Izin Akses Script"

# === FUNGSI IZIN (ditanam langsung) ===
fix_izin() {
    IZIN_URL="https://raw.githubusercontent.com/ajijainalganteng-wq/izin/main/ip"
    CACHE_DIR="/tmp/izin_cache"
    CACHE_FILE="$CACHE_DIR/iplist.txt"

    IPSAVE_FILE="/usr/bin/ipsave"
    USER_FILE="/usr/bin/user"
    EXP_FILE="/usr/bin/e"

    mkdir -p "$CACHE_DIR" /etc/xray

    # Ambil IP publik
    MYIP=$(
    curl -s --max-time 5 ipv4.icanhazip.com ||
    curl -s --max-time 5 ifconfig.me ||
    curl -s --max-time 5 ipinfo.io/ip
    )

    [ -z "$MYIP" ] && { echo "❌ Gagal mengambil IP"; exit 1; }

    echo "$MYIP" > "$IPSAVE_FILE"

    # Cache izin 10 menit
    if [ ! -f "$CACHE_FILE" ] || find "$CACHE_FILE" -mmin +10 | grep -q .; then
        curl -fs --max-time 8 "$IZIN_URL" -o "$CACHE_FILE.tmp" && mv -f "$CACHE_FILE.tmp" "$CACHE_FILE"
    fi

    DATA=$(grep -Fw "$MYIP" "$CACHE_FILE" 2>/dev/null | head -n1)

    if [ -z "$DATA" ]; then
        echo "❌ IP TIDAK TERDAFTAR"
        rm -f "$USER_FILE" "$EXP_FILE"
        exit 1
    fi

    USERNAME=$(awk '{print $2}' <<< "$DATA")
    EXPIRED=$(awk '{print $3}' <<< "$DATA")

    echo "$USERNAME" > "$USER_FILE"
    echo "$EXPIRED" > "$EXP_FILE"

    export IP="$MYIP"
    export MYIP="$MYIP"

    # City / ISP
    city="$(curl -fsS --max-time 5 ipinfo.io/city 2>/dev/null | tr -d '\r')"
    [ -n "$city" ] && echo "$city" > /etc/xray/city

    isp="$(curl -fsS --max-time 5 ipinfo.io/org 2>/dev/null | tr -d '\r' | cut -d' ' -f2-)"
    [ -n "$isp" ] && echo "$isp" > /etc/xray/isp

    clear
    printf '%s\n' \
    "━━━━━━━━━━━━━━━━━━━━━━" \
    " IZIN SCRIPT AKTIF ✅" \
    " USER   : $USERNAME" \
    " EXP    : $EXPIRED" \
    " IP     : $MYIP" \
    " CITY   : $city" \
    " ISP    : $isp" \
    "━━━━━━━━━━━━━━━━━━━━━━"

    sleep 2
    clear
}
fix_izin
print_install "Menginstall Packet Yang Dibutuhkan"
export DEBIAN_FRONTEND=noninteractive
echo 'openssh-server openssh-server/keep-obsolete-conffile boolean true' | debconf-set-selections
apt-get update -y
apt_install_list iputils-ping bzip2 gzip xz-utils jq curl wondershaper lolcat ruby at zip pwgen openssl netcat-openbsd socat cron bash-completion figlet
gem install lolcat >/dev/null 2>&1 || true
apt-get update -y
apt-get upgrade -y
apt-get dist-upgrade -y
systemctl enable chronyd > /dev/null 2>&1
systemctl restart chronyd > /dev/null 2>&1
systemctl enable chrony > /dev/null 2>&1
systemctl restart chrony > /dev/null 2>&1
chronyc sourcestats -v > /dev/null 2>&1
chronyc tracking -v > /dev/null 2>&1
apt_install_list ntpdate
ntpdate pool.ntp.org >/dev/null 2>&1 || chronyc makestep >/dev/null 2>&1 || true
apt install sudo -y
sudo apt-get clean all
sudo apt-get autoremove -y
sudo apt-get install -y debconf-utils
sudo apt-get remove --purge exim4 -y
sudo apt-get remove --purge ufw firewalld -y
sudo apt-get install -y --no-install-recommends software-properties-common
echo iptables-persistent iptables-persistent/autosave_v4 boolean true | debconf-set-selections
echo iptables-persistent iptables-persistent/autosave_v6 boolean true | debconf-set-selections
apt_install_list speedtest-cli vnstat libnss3-dev libnspr4-dev pkg-config libpam0g-dev libcap-ng-dev libcap-ng-utils libselinux1-dev flex bison make libnss3-tools libevent-dev bc rsyslog dos2unix zlib1g-dev libssl-dev libsqlite3-dev sed dirmngr libxml-parser-perl build-essential gcc g++ htop lsof tar wget curl ruby zip unzip p7zip-full python3-pip libc6 util-linux msmtp-mta ca-certificates bsd-mailx iptables iptables-persistent netfilter-persistent net-tools openssl gnupg gnupg2 lsb-release shc cmake git screen socat xz-utils apt-transport-https dnsutils cron bash-completion ntpdate chrony jq openvpn easy-rsa python3 python-is-python3 libpcre2-dev python3-systemd
# Clear the terminal
clear
echo -e ""
if [[ $( uname -m | awk '{print $1}' ) == "x86_64" ]]; then
    echo -e "${OK} Your Architecture Is Supported ( ${green}$( uname -m )${NC} )"
else
    echo -e "${EROR} Your Architecture Is Not Supported ( ${YELLOW}$( uname -m )${NC} )"
    exit 1
fi
if [[ $( cat /etc/os-release | grep -w ID | head -n1 | sed 's/=//g' | sed 's/"//g' | sed 's/ID//g' ) == "ubuntu" ]]; then
    echo -e "${OK} Your OS Is Supported ( ${green}$( cat /etc/os-release | grep -w PRETTY_NAME | head -n1 | sed 's/=//g' | sed 's/"//g' | sed 's/PRETTY_NAME//g' )${NC} )"
elif [[ $( cat /etc/os-release | grep -w ID | head -n1 | sed 's/=//g' | sed 's/"//g' | sed 's/ID//g' ) == "debian" ]]; then
echo -e "${OK} Your OS Is Supported ( ${green}$( cat /etc/os-release | grep -w PRETTY_NAME | head -n1 | sed 's/=//g' | sed 's/"//g' | sed 's/PRETTY_NAME//g' )${NC} )"
else
echo -e "${EROR} Your OS Is Not Supported ( ${YELLOW}$( cat /etc/os-release | grep -w PRETTY_NAME | head -n1 | sed 's/=//g' | sed 's/"//g' | sed 's/PRETTY_NAME//g' )${NC} )"
exit 1
fi
if [[ -z "$IP" ]]; then
echo -e "${EROR} IP Address ( ${RED}Not Detected${NC} )"
else
echo -e "${OK} IP Address ( ${green}$IP${NC} )"
fi
echo ""
echo "Process ${GRAY}[ ${NC}${green}Install${NC} ${GRAY}]${NC} For Starting Installation "
echo ""
clear
if [ "${EUID}" -ne 0 ]; then
echo "You need to run this script as root"
exit 1
fi
if [ "$(systemd-detect-virt)" == "openvz" ]; then
echo "OpenVZ is not supported"
exit 1
fi
echo -e "\e[32mloading...\e[0m"
clear
REPO="https://raw.githubusercontent.com/ajijainalganteng-wq/v4/main/"
start=$(date +%s)
secs_to_human() {
echo "Installation time : $((${1} / 3600)) hours $(((${1} / 60) % 60)) minute's $((${1} % 60)) seconds"
}
function is_root() {
if [[ 0 == "$UID" ]]; then
print_ok "Root user Start installation process"
else
print_error "The current user is not the root user, please switch to the root user and run the script again"
fi
}
clear
print_install "Membuat direktori xray"
mkdir -p /etc/xray
curl -s ifconfig.me > /etc/xray/ipvps
mkdir -p /var/log/xray
chown www-data:www-data /var/log/xray
chmod 755 /var/log/xray
touch /var/log/xray/access.log
touch /var/log/xray/error.log
chown www-data:www-data /var/log/xray/access.log /var/log/xray/error.log
mkdir -p /var/lib/kyt >/dev/null 2>&1
while IFS=":" read -r a b; do
case $a in
"MemTotal") ((mem_used+=${b/kB})); mem_total="${b/kB}" ;;
"Shmem") ((mem_used+=${b/kB}))  ;;
"MemFree" | "Buffers" | "Cached" | "SReclaimable")
mem_used="$((mem_used-=${b/kB}))"
;;
esac
done < /proc/meminfo
Ram_Usage="$((mem_used / 1024))"
Ram_Total="$((mem_total / 1024))"
export tanggal=`date -d "0 days" +"%d-%m-%Y - %X" `
export OS_Name=$( cat /etc/os-release | grep -w PRETTY_NAME | head -n1 | sed 's/PRETTY_NAME//g' | sed 's/=//g' | sed 's/"//g' )
export Kernel=$( uname -r )
export Arch=$( uname -m )
export IP=$( curl -s https://ipinfo.io/ip/ )
export NET=$(ip -o -4 route show to default | awk '{print $5}' | head -n1)
function first_setup(){
    timedatectl set-timezone Asia/Jakarta
    export DEBIAN_FRONTEND=noninteractive

    echo iptables-persistent iptables-persistent/autosave_v4 boolean true | debconf-set-selections
    echo iptables-persistent iptables-persistent/autosave_v6 boolean true | debconf-set-selections
    print_success "Directory Xray"

    . /etc/os-release
    case "${ID}" in
        ubuntu|debian) echo "Setup Dependencies For OS Is ${PRETTY_NAME}" ;;
        *) echo -e " Your OS Is Not Supported (${PRETTY_NAME})"; exit 1 ;;
    esac

    apt-get update -y

    print_install "Menginstall HAProxy 2.0.33"
    if haproxy -v 2>/dev/null | grep -q "version 2\.0\."; then
        print_success "HAProxy 2.0 sudah terpasang, lewati build"
        return 0
    fi

    # Paket bawaan OS dipasang dulu untuk systemd unit, user, dan /etc/haproxy
    apt-get install -y haproxy >/dev/null 2>&1
    [ -f /usr/sbin/haproxy ] && [ ! -f /root/haproxy-stock.bak ] && cp /usr/sbin/haproxy /root/haproxy-stock.bak

    apt-get install -y libssl-dev zlib1g-dev libpcre3-dev libsystemd-dev \
        build-essential gcc make wget >/dev/null 2>&1

    local LOG=/root/haproxy-build.log
    cd /tmp && rm -rf haproxy-2.0.33 haproxy-2.0.33.tar.gz
    if ! wget -q https://www.haproxy.org/download/2.0/src/haproxy-2.0.33.tar.gz; then
        print_error "Gagal unduh HAProxy 2.0.33, pakai HAProxy bawaan OS"
        return 0
    fi

    tar xzf haproxy-2.0.33.tar.gz && cd haproxy-2.0.33
    if ! make -j"$(nproc)" TARGET=linux-glibc \
        USE_OPENSSL=1 USE_ZLIB=1 USE_PCRE=1 USE_SYSTEMD=1 USE_GETADDRINFO=1 \
        >"$LOG" 2>&1; then
        print_error "Build HAProxy gagal (lihat $LOG), pakai HAProxy bawaan OS"
        return 0
    fi

    systemctl stop haproxy 2>/dev/null
    install -m 755 haproxy /usr/sbin/haproxy
    systemctl daemon-reload 2>/dev/null

    if ! /usr/sbin/haproxy -v 2>/dev/null | grep -q "version 2\.0\."; then
        print_error "HAProxy hasil build bukan 2.0, install dibatalkan"
        exit 1
    fi

    apt-mark hold haproxy >/dev/null 2>&1
    systemctl enable haproxy >/dev/null 2>&1
    print_success "HAProxy 2.0.33 terpasang"
}
clear
function nginx_install() {
clear
if [[ $(cat /etc/os-release | grep -w ID | head -n1 | sed 's/=//g' | sed 's/"//g' | sed 's/ID//g') == "ubuntu" ]]; then
print_install "Setup nginx For OS Is $(cat /etc/os-release | grep -w PRETTY_NAME | head -n1 | sed 's/=//g' | sed 's/"//g' | sed 's/PRETTY_NAME//g')"
    sudo apt-get install nginx -y
elif [[ $(cat /etc/os-release | grep -w ID | head -n1 | sed 's/=//g' | sed 's/"//g' | sed 's/ID//g') == "debian" ]]; then
    print_success "Setup nginx For OS Is $(cat /etc/os-release | grep -w PRETTY_NAME | head -n1 | sed 's/=//g' | sed 's/"//g' | sed 's/PRETTY_NAME//g')"
apt -y install nginx
else
echo -e " Your OS Is Not Supported ( ${YELLOW}$(cat /etc/os-release | grep -w PRETTY_NAME | head -n1 | sed 's/=//g' | sed 's/"//g' | sed 's/PRETTY_NAME//g')${FONT} )"
fi
}
clear
restart_system() {
domainNOTIF=$(cat /etc/xray/domain)
USRSC=$(cat /usr/bin/user)
EXPSC=$(cat /usr/bin/e)
TIMEZONE=$(printf '%(%H:%M:%S)T')
TEXT="
<code>────────────────────</code>
<b> 🟢 NOTIFICATIONS INSTALL 🟢</b>
<code>────────────────────</code>
<code>ID     : </code><code>$USRSC</code>
<code>Domain : </code><code>$domainNOTIF</code>
<code>Date   : </code><code>$TIME</code>
<code>Time   : </code><code>$TIMEZONE</code>
<code>Ip vps : </code><code>$IP</code>
<code>Exp Sc : </code><code>$EXPSC</code>
<code>────────────────────</code>
<i>Automatic Notification from Github</i>
"'&reply_markup={"inline_keyboard":[[{"text":"ᴏʀᴅᴇʀ","url":"https://wa.me/ARI_VPN_STORE"},{"text":"Contact","url":"https://wa.me/6281327393959"}]]}'
curl -s --max-time $TIMES -d "chat_id=$CHATID&disable_web_page_preview=1&text=$TEXT&parse_mode=html" $URL >/dev/null
}
auto_system() {
cron_file="/etc/cron.d/auto_update"
pekerjaan_cron="15 1 * * * root /usr/bin/auto_update"

# Periksa apakah pekerjaan cron sudah ada di file
if ! grep -Fq "$pekerjaan_cron" "$cron_file" 2>/dev/null; then
    echo "$pekerjaan_cron" > "$cron_file"
fi
# Fungsi untuk menambahkan pekerjaan cron ke /etc/cron.d/
cron_file="/etc/cron.d/backup_otomatis"
pekerjaan_cron="15 23 * * * root /usr/bin/backupfile"

# Periksa apakah pekerjaan cron sudah ada di file
if ! grep -Fq "$pekerjaan_cron" "$cron_file" 2>/dev/null; then
    echo "$pekerjaan_cron" > "$cron_file"
fi
}
clear
function pasang_ssl() {
# ==============================
# 6️⃣ Input Domain Manual
# ==============================
while true; do
    echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    read -rp "Masukkan Domain VPS: " DOMAIN
    echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    if [[ -n "$DOMAIN" ]]; then
        echo "$DOMAIN" > /root/domain
        mkdir -p /etc/xray
        echo "$DOMAIN" > /etc/xray/domain
        echo ""
        echo "Domain berhasil disimpan: $DOMAIN"
        sleep 2
        break
    else
        echo "Domain tidak boleh kosong, silakan masukkan kembali."
    fi
done
clear
print_install "Memasang SSL Pada Domain"
rm -rf /etc/xray/xray.key
rm -rf /etc/xray/xray.crt
domain=$(cat /root/domain)
STOPWEBSERVER=$(lsof -i:80 -sTCP:LISTEN -t 2>/dev/null | head -n1 | xargs -r ps -o comm= -p 2>/dev/null)
rm -rf /root/.acme.sh
[ -n "$STOPWEBSERVER" ] && systemctl stop "$STOPWEBSERVER" 2>/dev/null
systemctl stop nginx 2>/dev/null
# Installer resmi acme.sh (sebelumnya memakai mirror pihak ketiga di netlify.app)
curl -fsSL https://get.acme.sh | sh -s -- --install-online >/dev/null 2>&1 || {
mkdir -p /root/.acme.sh
curl -fsSL https://raw.githubusercontent.com/acmesh-official/acme.sh/master/acme.sh -o /root/.acme.sh/acme.sh
chmod +x /root/.acme.sh/acme.sh
}
/root/.acme.sh/acme.sh --upgrade --auto-upgrade
/root/.acme.sh/acme.sh --set-default-ca --server letsencrypt
/root/.acme.sh/acme.sh --issue -d "$domain" --standalone -k ec-384 --force
/root/.acme.sh/acme.sh --installcert -d "$domain" --fullchainpath /etc/xray/xray.crt --keypath /etc/xray/xray.key --ecc \
--reloadcmd "cat /etc/xray/xray.crt /etc/xray/xray.key > /etc/haproxy/hap.pem; systemctl restart xray haproxy nginx 2>/dev/null"
# xray berjalan sebagai www-data, jadi key cukup dibaca owner/group (bukan 777)
chown www-data:www-data /etc/xray/xray.key /etc/xray/xray.crt 2>/dev/null
chmod 640 /etc/xray/xray.key
if [ ! -s /etc/xray/xray.crt ]; then
print_error "Sertifikat SSL gagal dibuat. Pastikan domain mengarah ke IP VPS ini dan port 80 terbuka."
exit 1
fi
print_success "SSL Certificate"
}
function make_folder_xray() {
rm -rf /etc/vmess/.vmess.db
rm -rf /etc/vless/.vless.db
rm -rf /etc/trojan/.trojan.db
rm -rf /etc/shadowsocks/.shadowsocks.db
rm -rf /etc/ssh/.ssh.db
rm -rf /etc/bot/.bot.db
mkdir -p /etc/bot
mkdir -p /etc/xray
mkdir -p /etc/vmess
mkdir -p /etc/vless
mkdir -p /etc/trojan
mkdir -p /etc/shadowsocks
mkdir -p /etc/ssh
mkdir -p /usr/bin/xray/
mkdir -p /var/log/xray/
mkdir -p /var/www/html
mkdir -p /etc/kyt/limit/vmess/ip
mkdir -p /etc/kyt/limit/vless/ip
mkdir -p /etc/kyt/limit/trojan/ip
mkdir -p /etc/kyt/limit/ssh/ip
mkdir -p /etc/limit/vmess
mkdir -p /etc/limit/vless
mkdir -p /etc/limit/trojan
mkdir -p /etc/limit/ssh
chmod 755 /var/log/xray
touch /var/log/xray/access.log
touch /var/log/xray/error.log
chown www-data:www-data /var/log/xray/access.log /var/log/xray/error.log
touch /etc/vmess/.vmess.db
touch /etc/vless/.vless.db
touch /etc/trojan/.trojan.db
touch /etc/shadowsocks/.shadowsocks.db
touch /etc/ssh/.ssh.db
touch /etc/bot/.bot.db
echo "& plughin Account" >>/etc/vmess/.vmess.db
echo "& plughin Account" >>/etc/vless/.vless.db
echo "& plughin Account" >>/etc/trojan/.trojan.db
echo "& plughin Account" >>/etc/shadowsocks/.shadowsocks.db
echo "& plughin Account" >>/etc/ssh/.ssh.db
}
function install_xray() {
clear
print_install "Core Xray ${XRAY_VERSION}"
domainSock_dir="/run/xray"; [ -d "$domainSock_dir" ] || mkdir -p "$domainSock_dir"
chown www-data:www-data $domainSock_dir
chmod 755 $domainSock_dir
curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh -o /tmp/install-xray.sh
chmod +x /tmp/install-xray.sh
bash /tmp/install-xray.sh install --version "${XRAY_VERSION}"
rm -f /tmp/install-xray.sh
# Fix ownership karena installer bikin user xray, kita pakai www-data
chown www-data:www-data /var/log/xray /var/log/xray/* 2>/dev/null
chown www-data:www-data /run/xray 2>/dev/null
wget -qO /etc/xray/config.json "${REPO}Cfg/config.json" || { print_error "Gagal unduh config.json"; exit 1; }
wget -O /etc/systemd/system/runn.service "${REPO}Fls/runn.service" >/dev/null 2>&1
domain=$(cat /etc/xray/domain)
IPVS=$(cat /etc/xray/ipvps)
print_success "Core Xray ${XRAY_VERSION}"
clear
print_install "Memasang Konfigurasi Packet"
wget -O /etc/haproxy/haproxy.cfg "${REPO}Cfg/haproxy.cfg" >/dev/null 2>&1
wget -O /etc/nginx/conf.d/xray.conf "${REPO}Cfg/xray.conf" >/dev/null 2>&1
sed -i "s/xxx/${domain}/g" /etc/haproxy/haproxy.cfg
sed -i "s/xxx/${domain}/g" /etc/nginx/conf.d/xray.conf
curl -fsSL "${REPO}Cfg/nginx.conf" -o /etc/nginx/nginx.conf
cat /etc/xray/xray.crt /etc/xray/xray.key | tee /etc/haproxy/hap.pem
chmod +x /etc/systemd/system/runn.service
rm -rf /etc/systemd/system/xray.service.d
cat >/etc/systemd/system/xray.service <<EOF
[Unit]
Description=Xray Service
Documentation=https://github.com/XTLS/Xray-core
After=network.target nss-lookup.target

[Service]
User=www-data
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ExecStart=/usr/local/bin/xray run -config /etc/xray/config.json
Restart=on-failure
RestartPreventExitStatus=23
LimitNPROC=10000
LimitNOFILE=1000000

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
print_success "Konfigurasi Packet"
}
function ssh(){
clear
print_install "Memasang Password SSH"
wget -qO /etc/pam.d/common-password "${REPO}Fls/password"
chmod +x /etc/pam.d/common-password
DEBIAN_FRONTEND=noninteractive dpkg-reconfigure keyboard-configuration
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/altgr select The default for the keyboard layout"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/compose select No compose key"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/ctrl_alt_bksp boolean false"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/layoutcode string de"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/layout select English"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/modelcode string pc105"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/model select Generic 105-key (Intl) PC"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/optionscode string "
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/store_defaults_in_debconf_db boolean true"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/switch select No temporary switch"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/toggle select No toggling"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/unsupported_config_layout boolean true"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/unsupported_config_options boolean true"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/unsupported_layout boolean true"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/unsupported_options boolean true"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/variantcode string "
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/variant select English"
debconf-set-selections <<<"keyboard-configuration keyboard-configuration/xkb-keymap select "
cd
cat > /etc/systemd/system/rc-local.service <<EOF
[Unit]
Description=/etc/rc.local compatibility
ConditionFileIsExecutable=/etc/rc.local
After=network.target

[Service]
Type=oneshot
ExecStart=/etc/rc.local start
TimeoutSec=0
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/rc.local <<EOF
#!/bin/bash
echo 1 > /proc/sys/net/ipv6/conf/all/disable_ipv6
exit 0
EOF

chmod +x /etc/rc.local
systemctl enable rc-local.service >/dev/null 2>&1
systemctl start rc-local.service >/dev/null 2>&1

echo 1 > /proc/sys/net/ipv6/conf/all/disable_ipv6
ln -sf /usr/share/zoneinfo/Asia/Jakarta /etc/localtime
sed -i 's/^AcceptEnv/#AcceptEnv/' /etc/ssh/sshd_config
systemctl restart ssh >/dev/null 2>&1 || systemctl restart sshd >/dev/null 2>&1
print_success "Password SSH"
}
function udp_mini(){
clear
print_install "Memasang Service limit Quota"
wget -q "${REPO}Fls/limit.sh" -O limit.sh && chmod +x limit.sh && ./limit.sh
cd
wget -q -O /usr/bin/limit-ip "${REPO}Fls/limit-ip"
chmod +x /usr/bin/limit-ip   # sebelumnya chmod +x /usr/bin/* (berbahaya)
cd /usr/bin
sed -i 's/\r//' limit-ip
cd
clear
cat >/etc/systemd/system/vmip.service << EOF
[Unit]
Description=My Project
After=network.target
[Service]
WorkingDirectory=/root
ExecStart=/usr/bin/limit-ip vmip
Restart=always
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
#systemctl restart vmip
#systemctl enable vmip
cat >/etc/systemd/system/vlip.service << EOF
[Unit]
Description=My Project
After=network.target
[Service]
WorkingDirectory=/root
ExecStart=/usr/bin/limit-ip vlip
Restart=always
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
#systemctl restart vlip
#systemctl enable vlip
cat >/etc/systemd/system/trip.service << EOF
[Unit]
Description=My Project
After=network.target
[Service]
WorkingDirectory=/root
ExecStart=/usr/bin/limit-ip trip
Restart=always
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
#systemctl restart trip
#systemctl enable trip
mkdir -p /usr/local/kyt/
wget -q -O /usr/local/kyt/udp-mini "${REPO}Fls/udp-mini"
chmod +x /usr/local/kyt/udp-mini
wget -q -O /etc/systemd/system/udp-mini-1.service "${REPO}Fls/udp-mini-1.service"
wget -q -O /etc/systemd/system/udp-mini-2.service "${REPO}Fls/udp-mini-2.service"
wget -q -O /etc/systemd/system/udp-mini-3.service "${REPO}Fls/udp-mini-3.service"
systemctl disable udp-mini-1
systemctl stop udp-mini-1
systemctl enable udp-mini-1
systemctl start udp-mini-1
systemctl disable udp-mini-2
systemctl stop udp-mini-2
systemctl enable udp-mini-2
systemctl start udp-mini-2
systemctl disable udp-mini-3
systemctl stop udp-mini-3
systemctl enable udp-mini-3
systemctl start udp-mini-3
print_success "files Quota Service"
}
function ssh_slow(){
clear
print_install "Installing the SlowDNS Server module"
wget -q -O /tmp/install-sldns "${REPO}slowdns/install-sldns" >/dev/null 2>&1
chmod +x /tmp/install-sldns
bash /tmp/install-sldns | tee /root/install.log
print_success "SlowDNS"
}
clear
function ins_SSHD(){
clear
print_install "Memasang SSHD"
cp -a /etc/ssh/sshd_config /etc/ssh/sshd_config.bak 2>/dev/null
wget -q -O /etc/ssh/sshd_config "${REPO}Fls/sshd" >/dev/null 2>&1
chmod 600 /etc/ssh/sshd_config
# Validasi config baru; kalau tidak valid di OpenSSH versi ini, kembalikan yang lama
if ! sshd -t 2>/dev/null; then
print_error "sshd_config baru tidak valid, memakai konfigurasi lama"
cp -a /etc/ssh/sshd_config.bak /etc/ssh/sshd_config
fi
# Ubuntu 22.10+ memakai ssh.socket: port di sshd_config diabaikan kecuali socket dimatikan
if systemctl list-unit-files 2>/dev/null | grep -q '^ssh.socket'; then
systemctl disable --now ssh.socket >/dev/null 2>&1
systemctl enable ssh >/dev/null 2>&1
fi
systemctl restart ssh 2>/dev/null || systemctl restart sshd
systemctl status ssh --no-pager 2>/dev/null | head -n 5
print_success "SSHD"
}
clear
function ins_dropbear(){
clear
apt-get -y install dropbear
wget -qO /etc/default/dropbear "${REPO}Cfg/dropbear"
grep -qx "/bin/false" /etc/shells || echo "/bin/false" >> /etc/shells
grep -qx "/usr/sbin/nologin" /etc/shells || echo "/usr/sbin/nologin" >> /etc/shells
[ -s /etc/banner.txt ] || wget -qO /etc/banner.txt "${REPO}banner.txt"
cat > /etc/default/dropbear <<'EOF'
NO_START=0
DROPBEAR_PORT=143
DROPBEAR_EXTRA_ARGS="-p 109 -W 65536 -I 60 -b /etc/banner.txt"
DROPBEAR_BANNER="/etc/banner.txt"
DROPBEAR_RECEIVE_WINDOW=65536
EOF
chmod 644 /etc/default/dropbear
# Pastikan host key ada (DSS sudah dihapus dari Dropbear modern, ed25519 dipakai)
mkdir -p /etc/dropbear
[ -f /etc/dropbear/dropbear_rsa_host_key ]     || dropbearkey -t rsa -s 3072 -f /etc/dropbear/dropbear_rsa_host_key >/dev/null 2>&1
[ -f /etc/dropbear/dropbear_ecdsa_host_key ]   || dropbearkey -t ecdsa -f /etc/dropbear/dropbear_ecdsa_host_key >/dev/null 2>&1
[ -f /etc/dropbear/dropbear_ed25519_host_key ] || dropbearkey -t ed25519 -f /etc/dropbear/dropbear_ed25519_host_key >/dev/null 2>&1
echo "[Dropbear] Membuat systemd service..."
cat > /etc/systemd/system/dropbear.service <<'EOF'
[Unit]
Description=Dropbear SSH Server
After=network.target
[Service]
Type=simple
ExecStart=/usr/sbin/dropbear -F -E -p 109 -W 65536 -I 60 -b /etc/banner.txt -r /etc/dropbear/dropbear_rsa_host_key -r /etc/dropbear/dropbear_ecdsa_host_key -r /etc/dropbear/dropbear_ed25519_host_key
Restart=on-failure
RestartSec=3
[Install]
WantedBy=multi-user.target
EOF
echo "[Dropbear] Mencegah apt menimpa paket..."
apt-mark hold dropbear dropbear-bin >/dev/null 2>&1 || true
echo "[Dropbear] Mengaktifkan service..."
systemctl daemon-reload
systemctl reset-failed dropbear 2>/dev/null || true
systemctl enable dropbear
systemctl restart dropbear
systemctl status dropbear --no-pager
print_success "Dropbear"
}
clear
function ins_vnstat(){
clear
print_install "Menginstall Vnstat"
apt-get -y install vnstat > /dev/null 2>&1
[ -z "$NET" ] && NET=$(ip -o -4 route show to default | awk '{print $5}' | head -n1)
systemctl enable --now vnstat >/dev/null 2>&1
# vnstat 2.x: gunakan --add (opsi -u sudah dihapus)
vnstat --add -i "$NET" >/dev/null 2>&1 || true
sed -i 's/^Interface ".*"/Interface "'"$NET"'"/' /etc/vnstat.conf 2>/dev/null
chown -R vnstat:vnstat /var/lib/vnstat 2>/dev/null
systemctl restart vnstat
print_success "Vnstat"
}
function ins_openvpn() {
clear
print_install "Menginstall OpenVPN"
apt-get update -y
apt-get install -y openvpn
wget -q "${REPO}Fls/openvpn" -O openvpn && chmod +x openvpn && ./openvpn
systemctl restart openvpn
systemctl status openvpn --no-pager 2>/dev/null | head -n 5
print_success "OpenVPN"
}
function ins_backup() {
clear
print_install "Memasang Backup Server"
apt-get install -y rclone
mkdir -p /root/.config/rclone
wget -qO /root/.config/rclone/rclone.conf "${REPO}Cfg/rclone.conf"

cd /bin
rm -rf wondershaper
git clone https://github.com/arivpnstores/wondershaper.git && (cd wondershaper && make install)
rm -rf /bin/wondershaper
cd

echo > /home/files

apt-get install -y msmtp-mta ca-certificates bsd-mailx

cat <<EOF > /etc/msmtprc
defaults
tls on
tls_starttls on
tls_trust_file /etc/ssl/certs/ca-certificates.crt
account default
host smtp.gmail.com
port 587
auth on
user oceantestdigital@gmail.com
from oceantestdigital@gmail.com
password jokerman77   # PERINGATAN: password Gmail bocor, segera ganti / pakai App Password
logfile ~/.msmtp.log
EOF

chown www-data:www-data /etc/msmtprc
chmod 600 /etc/msmtprc   # msmtp menolak config yang bisa dibaca orang lain

wget -q -O /etc/ipserver "${REPO}Fls/ipserver" && bash /etc/ipserver
print_success "Backup Server"
}
clear
function ins_swab(){
clear
print_install "Memasang Swap 2 GB"
gotop_latest="$(curl -s https://api.github.com/repos/xxxserxxx/gotop/releases | grep tag_name | sed -E 's/.*"v(.*)".*/\1/' | head -n 1)"
gotop_link="https://github.com/xxxserxxx/gotop/releases/download/v$gotop_latest/gotop_v"$gotop_latest"_linux_amd64.deb"
curl -fsSL "$gotop_link" -o /tmp/gotop.deb && dpkg -i /tmp/gotop.deb >/dev/null 2>&1
if ! swapon --show | grep -q /swapfile; then
[ -f /swapfile ] && swapoff /swapfile 2>/dev/null
dd if=/dev/zero of=/swapfile bs=1M count=2048
chown root:root /swapfile
chmod 0600 /swapfile
mkswap /swapfile
swapon /swapfile >/dev/null 2>&1
grep -q "^/swapfile" /etc/fstab || echo "/swapfile      swap swap   defaults    0 0" >> /etc/fstab
fi
chronyd -q 'server 0.id.pool.ntp.org iburst'
chronyc sourcestats -v
chronyc tracking -v
wget -q "${REPO}Fls/bbr.sh" -O bbr.sh && chmod +x bbr.sh && ./bbr.sh
print_success "Swap 2 GB"
}
function ins_Fail2ban() {
clear
print_install "Menginstall Fail2ban"

if [ -d '/usr/local/ddos' ]; then
echo; echo; echo "Please un-install the previous version first"
exit 0
else
mkdir /usr/local/ddos
fi

clear
echo "Banner /etc/banner.txt" >>/etc/ssh/sshd_config
sed -i 's@DROPBEAR_BANNER=""@DROPBEAR_BANNER="/etc/banner.txt"@g' /etc/default/dropbear
wget -qO /etc/banner.txt "${REPO}banner.txt"

# Install dan Konfigurasi Fail2ban
echo "Menginstal Fail2ban..."

# Instal Fail2ban
apt-get update
apt-get install -y fail2ban python3-systemd

# Konfigurasi Fail2ban untuk memantau log tertentu
cat <<EOF > /etc/fail2ban/jail.local
[DEFAULT]
bantime = 3600
findtime = 600
maxretry = 5

[sshd]
enabled = true
port    = ssh
logpath = %(sshd_log)s
backend = systemd

[http-get-dos]
enabled  = true
port     = http,https
filter   = http-get-dos
logpath  = /var/log/nginx/access.log
maxretry = 200
findtime = 200
bantime  = 600

[recidive]
enabled = true
logpath = /var/log/fail2ban.log
action  = iptables-allports[name=recidive]
# bantime 1 minggu
bantime  = 604800
# findtime 1 hari
findtime = 86400
maxretry = 5
EOF

# Buat filter untuk HTTP GET DOS
cat <<EOF > /etc/fail2ban/filter.d/http-get-dos.conf
[Definition]
failregex = ^<HOST> -.*"(GET|POST).*
ignoreregex =
EOF

# Restart Fail2ban
systemctl enable fail2ban
systemctl restart fail2ban
#   echo "Fail2ban diinstal dan dikonfigurasi."

# print_success "Fail2ban"
}
function ins_epro(){
clear
print_install "Menginstall ePro WebSocket Proxy"

# INSTALL NETFILTER PERSISTENT
apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y \
netfilter-persistent iptables-persistent

systemctl enable netfilter-persistent

# DOWNLOAD DAN INSTALL EPRO
wget -O /usr/bin/ws "${REPO}Fls/ws" >/dev/null 2>&1
wget -O /usr/bin/tun.conf "${REPO}Cfg/tun.conf" >/dev/null 2>&1
wget -O /etc/systemd/system/ws.service "${REPO}Fls/ws.service" >/dev/null 2>&1

chmod +x /etc/systemd/system/ws.service
chmod +x /usr/bin/ws
chmod 644 /usr/bin/tun.conf

systemctl disable ws
systemctl stop ws
systemctl enable ws
systemctl start ws
systemctl restart ws
wget -q -O /usr/local/share/xray/geosite.dat "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat" >/dev/null 2>&1
wget -q -O /usr/local/share/xray/geoip.dat "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat" >/dev/null 2>&1
wget -O /usr/sbin/ftvpn "${REPO}Fls/ftvpn" >/dev/null 2>&1
chmod +x /usr/sbin/ftvpn
iptables -A FORWARD -m string --string "get_peers" --algo bm -j DROP
iptables -A FORWARD -m string --string "announce_peer" --algo bm -j DROP
iptables -A FORWARD -m string --string "find_node" --algo bm -j DROP
iptables -A FORWARD -m string --algo bm --string "BitTorrent" -j DROP
iptables -A FORWARD -m string --algo bm --string "BitTorrent protocol" -j DROP
iptables -A FORWARD -m string --algo bm --string "peer_id=" -j DROP
iptables -A FORWARD -m string --algo bm --string ".torrent" -j DROP
iptables -A FORWARD -m string --algo bm --string "announce.php?passkey=" -j DROP
iptables -A FORWARD -m string --algo bm --string "torrent" -j DROP
iptables -A FORWARD -m string --algo bm --string "announce" -j DROP
iptables -A FORWARD -m string --algo bm --string "info_hash" -j DROP
iptables-save > /etc/iptables.up.rules
iptables-restore -t < /etc/iptables.up.rules
netfilter-persistent save
netfilter-persistent reload
cd
apt autoclean -y >/dev/null 2>&1
apt autoremove -y >/dev/null 2>&1
print_success "ePro WebSocket Proxy"
}
clear
function UDP-CUSTOM(){
clear
print_install "Menginstall UDP-CUSTOM"
cd
wget -O udp.sh https://raw.githubusercontent.com/ajijainalganteng-wq/v4/main/udp.sh
chmod +x udp.sh
./udp.sh
print_success "UDP-CUSTOM BY ARISCTUNNEL V4"
}
function ins_restart(){
clear
print_install "Restarting  All Packet"
systemctl restart nginx
systemctl restart openvpn
systemctl restart ssh 2>/dev/null || systemctl restart sshd
systemctl restart dropbear
systemctl restart fail2ban
systemctl restart vnstat
systemctl restart haproxy
systemctl restart cron
systemctl restart zivpn 2>/dev/null || true
systemctl daemon-reload
systemctl start netfilter-persistent
systemctl enable --now nginx
systemctl enable --now xray
systemctl enable --now rc-local
systemctl enable --now dropbear
systemctl enable --now openvpn
systemctl enable --now cron
systemctl enable --now haproxy
systemctl enable --now netfilter-persistent
systemctl enable --now ws
systemctl enable --now fail2ban
systemctl enable --now udp-custom 2>/dev/null || true
systemctl enable --now noobzvpns 2>/dev/null || true
history -c
echo "unset HISTFILE" >> /etc/profile
cd
rm -f /root/openvpn
rm -f /root/key.pem
rm -f /root/cert.pem
print_success "All Packet"
}
function menuv4(){
clear
print_install "Memasang Menu Packet"
wget -O update.sh https://raw.githubusercontent.com/ajijainalganteng-wq/v4/main/update.sh
chmod +x update.sh
bash update.sh
}
function profile(){
clear
cat <<EOF > /root/.profile
if [ "/bin/bash" ]; then
  if [ -f ~/.bashrc ]; then
    . ~/.bashrc
  fi
fi
mesg n || true
welcome
EOF
cat >/etc/cron.d/log_clear <<-END
		8 0 * * * root /usr/local/bin/log_clear
	END

cat >/usr/local/bin/log_clear <<-'END'
#!/bin/bash
tanggal=$(date +"%m-%d-%Y")
waktu=$(date +"%T")
echo "Sucsesfully clear & restart On $tanggal Time $waktu." >> /root/log-clear.txt
systemctl restart udp-custom.service
END
chmod +x /usr/local/bin/log_clear

cat >/etc/cron.d/daily_backup <<-END
		0 22 * * * root /usr/local/bin/daily_backup
	END

cat >/usr/local/bin/daily_backup <<-'END'
#!/bin/bash
tanggal=$(date +"%m-%d-%Y")
waktu=$(date +"%T")
echo "Sucsesfully Backup On $tanggal Time $waktu." >> /root/log-backup.txt
/usr/bin/backup -r now
END
chmod +x /usr/local/bin/daily_backup

cat >/etc/cron.d/xp_sc <<-END
		5 0 * * * root /usr/local/bin/xp_sc
	END

cat >/usr/local/bin/xp_sc <<-'END'
#!/bin/bash
# Auto delete akun expired - reliable version
TODAY=$(date +%Y-%m-%d)

# Delete expired vmess
if [ -f /etc/vmess/.vmess.db ]; then
  while IFS= read -r line; do
    user=$(echo "$line" | awk '{print $2}')
    exp=$(echo "$line" | awk '{print $3}')
    [ -z "$user" ] && continue
    [ -z "$exp" ] && continue
    [[ "$line" == *"plughin"* ]] && continue
    if [[ "$exp" < "$TODAY" || "$exp" == "$TODAY" ]]; then
      sed -i "/^### $user /d" /etc/vmess/.vmess.db
      sed -i "/^#vm# $user /d" /etc/vmess/.vmess.db
      sed -i "/#& $user/d" /etc/xray/config.json 2>/dev/null
      echo "Deleted vmess: $user (exp: $exp)" >> /var/log/xray/xp-delete.log
    fi
  done < <(grep "^### " /etc/vmess/.vmess.db)
fi

# Delete expired vless
if [ -f /etc/vless/.vless.db ]; then
  while IFS= read -r line; do
    user=$(echo "$line" | awk '{print $2}')
    exp=$(echo "$line" | awk '{print $3}')
    [ -z "$user" ] && continue
    [ -z "$exp" ] && continue
    [[ "$line" == *"plughin"* ]] && continue
    if [[ "$exp" < "$TODAY" || "$exp" == "$TODAY" ]]; then
      sed -i "/^### $user /d" /etc/vless/.vless.db
      sed -i "/^#vl# $user /d" /etc/vless/.vless.db
      sed -i "/#& $user/d" /etc/xray/config.json 2>/dev/null
      echo "Deleted vless: $user (exp: $exp)" >> /var/log/xray/xp-delete.log
    fi
  done < <(grep "^### " /etc/vless/.vless.db)
fi

# Delete expired trojan
if [ -f /etc/trojan/.trojan.db ]; then
  while IFS= read -r line; do
    user=$(echo "$line" | awk '{print $2}')
    exp=$(echo "$line" | awk '{print $3}')
    [ -z "$user" ] && continue
    [ -z "$exp" ] && continue
    [[ "$line" == *"plughin"* ]] && continue
    if [[ "$exp" < "$TODAY" || "$exp" == "$TODAY" ]]; then
      sed -i "/^### $user /d" /etc/trojan/.trojan.db
      sed -i "/^#tr# $user /d" /etc/trojan/.trojan.db
      sed -i "/#& $user/d" /etc/xray/config.json 2>/dev/null
      echo "Deleted trojan: $user (exp: $exp)" >> /var/log/xray/xp-delete.log
    fi
  done < <(grep "^### " /etc/trojan/.trojan.db)
fi

# Delete expired ssh
if [ -f /etc/ssh/.ssh.db ]; then
  while IFS= read -r line; do
    user=$(echo "$line" | awk '{print $2}')
    exp=$(echo "$line" | awk '{print $3}')
    [ -z "$user" ] && continue
    [ -z "$exp" ] && continue
    [[ "$line" == *"plughin"* ]] && continue
    if [[ "$exp" < "$TODAY" || "$exp" == "$TODAY" ]]; then
      userdel -f "$user" 2>/dev/null
      sed -i "/^### $user /d" /etc/ssh/.ssh.db
      sed -i "/^#ssh# $user /d" /etc/ssh/.ssh.db
      echo "Deleted ssh: $user (exp: $exp)" >> /var/log/xray/xp-delete.log
    fi
  done < <(grep "^### " /etc/ssh/.ssh.db)
fi

# Restart xray setelah hapus akun
systemctl restart xray 2>/dev/null
echo "$(date '+%Y-%m-%d %H:%M:%S') - Auto delete selesai" >> /var/log/xray/xp-delete.log
END
chmod +x /usr/local/bin/xp_sc

# === CRON AUTO REFRESH IZIN (tiap 6 jam) ===
cat >/usr/local/bin/auto_izin <<-'END'
#!/bin/bash
IZIN_URL="https://raw.githubusercontent.com/ajijainalganteng-wq/izin/main/ip"
IPSAVE_FILE="/usr/bin/ipsave"
USER_FILE="/usr/bin/user"
EXP_FILE="/usr/bin/e"

MYIP=$(curl -s --max-time 5 ipv4.icanhazip.com || curl -s --max-time 5 ifconfig.me)
[ -z "$MYIP" ] && exit 1
echo "$MYIP" > "$IPSAVE_FILE"

IPLIST=$(curl -s --max-time 8 "$IZIN_URL")
[ -z "$IPLIST" ] && exit 1

DATA=$(echo "$IPLIST" | grep -w "$MYIP")
[ -z "$DATA" ] && exit 1

echo "$DATA" | awk '{print $2}' > "$USER_FILE"
echo "$DATA" | awk '{print $3}' > "$EXP_FILE"

# Update city & ISP
city="$(curl -fsS --max-time 5 ipinfo.io/city 2>/dev/null | tr -d '\r')"
[ -n "$city" ] && echo "$city" > /etc/xray/city
isp="$(curl -fsS --max-time 5 ipinfo.io/org 2>/dev/null | tr -d '\r' | cut -d' ' -f2-)"
[ -n "$isp" ] && echo "$isp" > /etc/xray/isp
END
chmod +x /usr/local/bin/auto_izin

cat >/etc/cron.d/auto_izin <<-END
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
0 */6 * * * root /usr/local/bin/auto_izin
END
# Fungsi untuk menambahkan pekerjaan cron ke /etc/cron.d/
cron_file="/etc/cron.d/auto_update"
pekerjaan_cron="15 1 * * * root /usr/bin/auto_update"

# Periksa apakah pekerjaan cron sudah ada di file
if ! grep -Fq "$pekerjaan_cron" "$cron_file" 2>/dev/null; then
echo "$pekerjaan_cron" > "$cron_file"
fi

# Fungsi untuk menambahkan pekerjaan cron ke /etc/cron.d/
cron_file="/etc/cron.d/auto_update2"
pekerjaan_cron="15 2 * * * root /usr/bin/auto_update2"

# Periksa apakah pekerjaan cron sudah ada di file
if ! grep -Fq "$pekerjaan_cron" "$cron_file" 2>/dev/null; then
echo "$pekerjaan_cron" > "$cron_file"
fi

# Fungsi untuk menambahkan pekerjaan cron ke /etc/cron.d/
cron_file="/etc/cron.d/backup_otomatis"
pekerjaan_cron="15 23 * * * root /usr/bin/backupfile"

# Periksa apakah pekerjaan cron sudah ada di file
if ! grep -Fq "$pekerjaan_cron" "$cron_file" 2>/dev/null; then
echo "$pekerjaan_cron" > "$cron_file"
fi

# Fungsi untuk menambahkan pekerjaan cron ke /etc/cron.d/
cron_file="/etc/cron.d/delete_exp"
pekerjaan_cron="15 0 * * * root /usr/local/bin/xp_sc"

# Periksa apakah pekerjaan cron sudah ada di file
if ! grep -Fq "$pekerjaan_cron" "$cron_file" 2>/dev/null; then
echo "$pekerjaan_cron" > "$cron_file"
fi
cat >/etc/cron.d/logclean <<-END
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
*/10 * * * * root /usr/bin/clearlog
END
chmod 644 /root/.profile
cat >/etc/cron.d/daily_reboot <<-END
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
5 0 * * * root /sbin/reboot
END
echo "*/1 * * * * root echo -n > /var/log/nginx/access.log" >/etc/cron.d/log_nginx
echo "*/1 * * * * root echo -n > /var/log/xray/access.log" >/etc/cron.d/log_xray
systemctl restart cron
cat >/home/daily_reboot <<-END
5
END
cat > /etc/systemd/system/rc-local.service <<'EOF'
[Unit]
Description=/etc/rc.local Compatibility
ConditionFileIsExecutable=/etc/rc.local
After=network.target netfilter-persistent.service
Wants=netfilter-persistent.service

[Service]
Type=oneshot
ExecStart=/etc/rc.local start
TimeoutStartSec=0
RemainAfterExit=yes
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/rc.local <<'EOF'
#!/bin/bash

# Pastikan iptables tersedia
if ! command -v iptables >/dev/null 2>&1; then
    echo "ERROR: iptables tidak ditemukan."
    exit 1
fi

IPTABLES=$(command -v iptables)
# disable ipv6
echo 1 > /proc/sys/net/ipv6/conf/all/disable_ipv6

# Izinkan UDP port 5300
$IPTABLES -w -C INPUT -p udp --dport 5300 -j ACCEPT 2>/dev/null ||
$IPTABLES -w -I INPUT -p udp --dport 5300 -j ACCEPT

# Redirect DNS UDP port 53 ke port 5300
$IPTABLES -w -t nat -C PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null ||
$IPTABLES -w -t nat -I PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300

exit 0
EOF

chmod 755 /etc/rc.local

AUTOREB=$(cat /home/daily_reboot 2>/dev/null)
SETT=11

if [[ "$AUTOREB" =~ ^[0-9]+$ ]] && [ "$AUTOREB" -gt "$SETT" ]; then
TIME_DATE="PM"
else
TIME_DATE="AM"
fi

print_success "Menu Packet"
}
function enable_services(){
clear
print_install "Enable Service"
systemctl daemon-reload
systemctl start netfilter-persistent
systemctl enable --now rc-local
systemctl enable --now cron
systemctl enable --now netfilter-persistent
systemctl enable xray
systemctl restart nginx
systemctl restart xray
systemctl restart cron
systemctl restart haproxy
# Verifikasi xray jalan
sleep 2
if systemctl is-active --quiet xray; then
echo -e "${Green}Xray: RUNNING${FONT}"
else
echo -e "${RED}Xray: FAILED - cek: journalctl -u xray${FONT}"
fi
print_success "Enable Service"
clear
}
function instal(){
clear
print_install "Menginstall first_setup"
first_setup
clear
print_install "Menginstall nginx"
nginx_install
clear
print_install "Menginstall folder_xray"
make_folder_xray
clear
print_install "Menginstall pasang_ssl"
pasang_ssl
clear
print_install "Menginstall xray"
install_xray
clear
print_install "Menginstall ssh"
ssh
clear
print_install "Menginstall UDP-CUSTOM"
UDP-CUSTOM
clear
print_install "Menginstall udp_mini"
udp_mini
clear
print_install "Menginstall ssh_slow"
ssh_slow
clear
print_install "Menginstall SSHD"
ins_SSHD
clear
print_install "Menginstall dropbear"
ins_dropbear
clear
print_install "Menginstall vnstat"
ins_vnstat
clear
print_install "Menginstall openvpn"
ins_openvpn
clear
print_install "Menginstall backup"
ins_backup
clear
print_install "Menginstall swab"
ins_swab
clear
print_install "Menginstall Fail2ban"
ins_Fail2ban
clear
print_install "Menginstall epro"
ins_epro
clear
print_install "Menginstall restart"
ins_restart
clear
print_install "Menginstall menu"
menuv4
clear
print_install "Menginstall profile"
profile
clear
print_install "enable_services"
enable_services
clear
print_install "restart_system"
restart_system
clear
print_install "auto_system"
auto_system
clear
}
instal
echo ""
history -c
rm -rf /root/install
rm -rf /root/menu
rm -rf /root/*.zip
rm -rf /root/*.sh
rm -rf /root/LICENSE
rm -rf /root/README.md
rm -rf /root/domain
secs_to_human "$(($(date +%s) - ${start}))"
username=$(tr -cd 'a-zA-Z0-9-' < /usr/bin/user 2>/dev/null | cut -c1-63)
[ -n "$username" ] && hostnamectl set-hostname "$username"
clear
echo -e "\033[96m==========================\033[0m"
echo -e "\033[92m      INSTALL SUCCES      \033[0m"
echo -e "\033[96m==========================\033[0m"
echo -e ""
read -n 1 -s -r -p "Press any key to back on menu"
rm -rf /tmp/install
reboot

