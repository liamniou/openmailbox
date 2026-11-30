#!/usr/bin/env bash
# Local GreenMail server (IMAPS 3993, SMTPS 3465) for the Mac app, without Docker: it runs the
# GreenMail standalone jar on the local Java, with the seed scripts and certificates of
# ../tools/mail-server (the same as the repository's Docker server, so either can be used).
#
#   mail-server.sh start [--messages N]   start the server in the background and seed it
#   mail-server.sh seed [--messages N]    replace the seeded content of a running server
#   mail-server.sh stop                   stop the server
#   mail-server.sh status                 show whether the server is running
#
# The certificate is signed by a local CA kept in ../tools/mail-server/.certificates; only a core
# built with `scripts/build-core.sh --test-ca` trusts it. Never ship such a build.
# Accounts: alice@example.com and bob@example.com, password "secret". Needs Java 17+ and Node 22+.
set -euo pipefail

macos="$(cd "$(dirname "$0")/.." && pwd)"
directory="$(cd "$macos/../tools/mail-server" && pwd)"
certificates="$directory/.certificates"
version=2.1.15
jar="$macos/build/greenmail/greenmail-standalone-$version.jar"
pidfile="$macos/build/greenmail/greenmail.pid"
log="$macos/build/greenmail/greenmail.log"

create_certificates() {
  [[ -f $certificates/server.p12 ]] && return
  mkdir -p "$certificates"
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=OpenMailbox Test CA" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" \
    -keyout "$certificates/ca.key" -out "$certificates/ca.pem" 2>/dev/null
  openssl req -newkey rsa:2048 -nodes -subj "/CN=localhost" \
    -keyout "$certificates/server.key" -out "$certificates/server.csr" 2>/dev/null
  printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\n' \
    > "$certificates/server.ext"
  openssl x509 -req -in "$certificates/server.csr" -CA "$certificates/ca.pem" -CAkey "$certificates/ca.key" \
    -CAcreateserial -days 3650 -extfile "$certificates/server.ext" -out "$certificates/server.pem" 2>/dev/null
  openssl pkcs12 -export -inkey "$certificates/server.key" -in "$certificates/server.pem" \
    -certfile "$certificates/ca.pem" -name greenmail -passout pass:changeit -out "$certificates/server.p12"
}

running() {
  [[ -f $pidfile ]] && kill -0 "$(cat "$pidfile")" 2>/dev/null
}

seed() {
  node "$directory/seed.mjs" --ca "$certificates/ca.pem" "$@"
}

command="${1:-start}"
shift || true

case "$command" in
  start)
    create_certificates
    if ! running; then
      mkdir -p "$(dirname "$jar")"
      [[ -f $jar ]] || curl -fsSL -o "$jar" \
        "https://repo1.maven.org/maven2/com/icegreen/greenmail-standalone/$version/greenmail-standalone-$version.jar"
      nohup java -Djava.net.preferIPv4Stack=true \
        -Dgreenmail.setup.test.all -Dgreenmail.hostname=127.0.0.1 \
        -Dgreenmail.tls.keystore.file="$certificates/server.p12" -Dgreenmail.tls.keystore.password=changeit \
        -Dgreenmail.users=alice:secret@example.com,bob:secret@example.com -Dgreenmail.users.login=email \
        -jar "$jar" > "$log" 2>&1 &
      echo $! > "$pidfile"
      for _ in $(seq 1 60); do
        grep -q "Starting GreenMail API" "$log" 2>/dev/null && break
        sleep 1
      done
      grep -q "Starting GreenMail API" "$log" || { echo "GreenMail did not start, see $log" >&2; exit 1; }
    fi
    seed --reset "$@"
    echo "Mail server ready: IMAPS localhost:3993, SMTPS localhost:3465 (alice@example.com / secret)"
    ;;
  seed)
    seed --reset "$@"
    ;;
  stop)
    if running; then kill "$(cat "$pidfile")"; fi
    rm -f "$pidfile"
    ;;
  status)
    running && echo "GreenMail running (pid $(cat "$pidfile"))" || echo "GreenMail stopped"
    ;;
  *)
    echo "Unknown command: $command (start, seed, stop, status)" >&2
    exit 1
    ;;
esac
