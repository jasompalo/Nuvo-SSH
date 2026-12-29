#!/bin/sh
# Discover the NuVo P200 on the direct Ethernet link (default en8) via SSDP and SSH in.
set -e
IFACE="${NUVO_IFACE:-en8}"
KEY="${NUVO_KEY:-$HOME/.ssh/nuvo_p200_key}"
if [ ! -f "$KEY" ]; then
    echo "SSH private key not found: $KEY" >&2
    echo "Set NUVO_KEY=/path/to/key or create ~/.ssh/nuvo_p200_key" >&2
    exit 1
fi

if [ -n "${NUVO_HOST:-}" ]; then
    IP="$NUVO_HOST"
else
IP=$(python3 - "$IFACE" <<'PY'
import socket, subprocess, re, sys, time

iface = sys.argv[1]
deadline = time.time() + 20
ifaddr = None
found = None
last_err = ''

while time.time() < deadline and not found:
    out = subprocess.check_output(['ifconfig', iface], stderr=subprocess.DEVNULL).decode('utf8', 'replace')
    m = re.search(r'inet (\d+\.\d+\.\d+\.\d+)', out)
    if not m:
        last_err = f'{iface} has no IPv4 address yet (link may still be coming up)'
        time.sleep(0.5)
        continue
    ifaddr = m.group(1)

    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    try:
        s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(ifaddr))
        s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 2)
        s.settimeout(0.3)
        msg = (b'M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\n'
               b'MAN: "ssdp:discover"\r\nMX: 1\r\nST: ssdp:all\r\n\r\n')
        for _ in range(3):
            try:
                s.sendto(msg, ('239.255.255.250', 1900))
            except OSError as e:
                last_err = f'sendto failed: {e}'
            time.sleep(0.1)
        end = time.time() + 1.5
        while time.time() < end:
            try:
                d, a = s.recvfrom(4096)
            except socket.timeout:
                break
            except OSError as e:
                last_err = f'recv failed: {e}'
                break
            if (b'0025ed1c12b9' in d or b'NuVo' in d or b'nuvo' in d or
                    b'GUPnP' in d or b'Zone' in d):
                found = a[0]
                break
    except OSError as e:
        last_err = f'socket error: {e}'
    finally:
        s.close()

if not found:
    sys.stderr.write(f'NuVo not found on {iface}'
                     f'{"" if not last_err else " (" + last_err + ")"}\n')
    sys.exit(1)
print(found)
PY
) || exit 1
fi
exec ssh -o ConnectTimeout=30 \
  -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
  -o KexAlgorithms=+diffie-hellman-group1-sha1 \
  -o HostKeyAlgorithms=+ssh-rsa \
  -o PubkeyAcceptedAlgorithms=+ssh-rsa \
  -i "$KEY" "root@$IP" "$@"
