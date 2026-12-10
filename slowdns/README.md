# SlowDNS Server (HC-only)

Server SlowDNS untuk HTTP Custom. Dipasang sebagai service systemd `slowdns`.

## Isi repo

| Berkas | Fungsi |
| --- | --- |
| `install.sh` | Installer (install / uninstall) |
| `slowdns-amd64` | Binary Linux x86_64 |
| `SHA256SUMS` | Hash untuk verifikasi berkas |

Server ARM: tambahkan binary dengan nama `slowdns-arm64`, lalu perbarui `SHA256SUMS`.

## Persiapan

1. VPS Linux dengan systemd, akses root.
2. Record DNS:
   - `A`  : `ns.domainanda.com` -> IP VPS
   - `NS` : `dns.domainanda.com` -> `ns.domainanda.com`
3. Buka **UDP 53** di firewall VPS dan panel penyedia server.
4. Pastikan port 53 belum dipakai:

   ```bash
   ss -ulnp | grep ':53 '
   ```

   Di Ubuntu, `systemd-resolved` biasanya memakai 53. Karena itu isi
   *Listener IP* dengan IP publik VPS, jangan `auto`.

## Instalasi

```bash
git clone https://github.com/USERNAME/REPO /root/slowdns
cd /root/slowdns
sha256sum -c SHA256SUMS
bash install.sh
```

Pilih **1. Install**, lalu isi:

| Pengaturan | Isi |
| --- | --- |
| Listener IP | IP publik VPS |
| UDP port | `53` |
| SlowDNS domain | `dns.domainanda.com` |
| SSH/upstream | `127.0.0.1:22` |

Ambil public key untuk HTTP Custom:

```bash
cat /root/slowdns/server.pub
```

Di HTTP Custom isi IP VPS, domain, dan public key tersebut.
`server.key` adalah private key dan harus tetap di server.

## Cek status

```bash
systemctl status slowdns
journalctl -u slowdns -f
```

## Update

```bash
systemctl stop slowdns.service
cd /root/slowdns && git pull
sha256sum -c SHA256SUMS
bash install.sh install
```

`slowdns.env`, `server.key`, dan `server.pub` tidak ikut berubah.

## Hapus service

```bash
bash /root/slowdns/install.sh uninstall
```

Konfigurasi, key, dan binary tetap tersimpan di folder.

## Keamanan

- Jangan commit `server.key`, `server.pub`, atau `slowdns.env`
  (sudah ada di `.gitignore`).
- Folder instalasi harus milik root dan tidak bisa ditulis user lain.
- Path instalasi tidak boleh mengandung spasi.
- Service berjalan sebagai root tanpa sandbox tambahan.
