#!/bin/bash
set -euo pipefail
umask 077
ip=$(python3 -c 'import ipaddress,sys; print(ipaddress.IPv4Address(sys.argv[1]))' "${FAQ_IP:?Set FAQ_IP to the worker IPv4 address}")
mkdir -p pki
cd pki
k(){ kubectl -n faq-bot "$@"; }
if [ ! -f ca.crt ]; then
  openssl req -new -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1825 -subj '/CN=FAQ internal TLS' -keyout ca.key -out ca.crt
fi
issue(){
  local id=$1 dns=$2 usage=$3
  if [ ! -f "$id.crt" ]; then
    openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=$dns" -keyout "$id.key" -out "$id.csr"
    openssl x509 -req -in "$id.csr" -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 -out "$id.crt" -extfile <(printf 'subjectAltName=DNS:%s\nextendedKeyUsage=%s\nbasicConstraints=CA:FALSE\n' "$dns" "$usage")
  fi
}
issue server faq-ai serverAuth
issue client faq-backend.internal clientAuth
issue other unrelated.internal clientAuth
issue auth faq-auth serverAuth
if [ ! -f web.crt ]; then
  openssl req -new -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=$ip" -addext "subjectAltName=IP:$ip" -addext 'basicConstraints=critical,CA:FALSE' -addext 'extendedKeyUsage=serverAuth' -keyout web.key -out web.crt 2>/dev/null
fi
secret(){
  local name=$1
  shift
  if ! k get secret "$name" >/dev/null 2>&1; then k create secret generic "$name" "$@"; fi
}
secret faq-005-ai --from-file=server.crt --from-file=server.key --from-file=client-ca.crt=ca.crt
for name in client other; do
  secret faq-005-$name --from-file=client.crt=$name.crt --from-file=client.key=$name.key --from-file=server-ca.crt=ca.crt
done
for name in auth web; do
  secret faq-005-$name-tls --from-file=tls.crt=$name.crt --from-file=tls.key=$name.key
done
openssl x509 -in web.crt -noout -fingerprint -sha256 -enddate
