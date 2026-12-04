# SearXNG helpers for install.sh (sourced, not run directly).
#
# A local instance runs as a rootless podman Quadlet unit:
#   ~/.config/containers/systemd/searxng-pi.container   (systemctl --user ... searxng-pi)
#   ~/.config/searxng-pi/settings.yml                   (JSON output on, limiter off)
# Names end in -pi so an existing SearXNG setup is never touched.

SX_UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/containers/systemd"
SX_UNIT="$SX_UNIT_DIR/searxng-pi.container"
SX_CONF="${XDG_CONFIG_HOME:-$HOME/.config}/searxng-pi"
SX_IMAGE="docker.io/searxng/searxng:latest"

# searxng_ok URL: does URL answer a JSON search?
searxng_ok() {
	python3 -I - "$1" <<'PY'
import json, sys, urllib.request
try:
    with urllib.request.urlopen(sys.argv[1].rstrip("/") + "/search?q=test&format=json", timeout=15) as r:
        json.load(r)["results"]
except Exception:
    sys.exit(1)
PY
}

port_in_use() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }

# searxng_local_setup PORT LISTEN : create/start the local instance, then set SEARXNG_URL.
searxng_local_setup() {
	local port="$1" listen="$2" url
	url="http://$([ "$listen" = 0.0.0.0 ] && echo 127.0.0.1 || echo "$listen"):$port"

	command -v podman >/dev/null || die "a local SearXNG needs podman (e.g. 'sudo dnf install podman' or 'sudo apt install podman'), or pass --searxng-url"
	local v; v=$(podman --version | grep -oE '[0-9]+\.[0-9]+' | head -1)
	python3 -c "import sys; sys.exit(0 if tuple(map(int, '$v'.split('.'))) >= (4, 4) else 1)" \
		|| die "podman $v is too old for Quadlet (4.4+ needed); pass --searxng-url instead"
	systemctl --user show-environment >/dev/null 2>&1 || die "no systemd user session here; pass --searxng-url instead"

	if [ -f "$SX_UNIT" ]; then
		say "local SearXNG unit already exists ($SX_UNIT); reusing it"
		port=$(sed -nE 's/^PublishPort=(.*:)?([0-9]+):8080$/\2/p' "$SX_UNIT" | head -1)
		listen=$(sed -nE 's/^PublishPort=([0-9.]+):[0-9]+:8080$/\1/p' "$SX_UNIT" | head -1)
		url="http://${listen:-127.0.0.1}:${port:-8888}"; [ "$listen" = 0.0.0.0 ] && url="http://127.0.0.1:$port"
	else
		port_in_use "$port" && die "port $port is already in use; pick another with --searxng-port"
		mkdir -p "$SX_UNIT_DIR" "$SX_CONF"
		if [ ! -f "$SX_CONF/settings.yml" ]; then
			cat >"$SX_CONF/settings.yml" <<EOF
# SearXNG for the Pi agent (pi-small-agent). Defaults: https://docs.searxng.org/admin/settings/
use_default_settings: true
server:
  secret_key: "$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
  limiter: false
  image_proxy: false
  public_instance: false
search:
  formats:
    - html
    - json
EOF
		fi
		cat >"$SX_UNIT" <<EOF
[Unit]
Description=SearXNG for the Pi agent (pi-small-agent)

[Container]
ContainerName=searxng-pi
Image=$SX_IMAGE
PublishPort=$listen:$port:8080
Volume=$SX_CONF:/etc/searxng:Z
Volume=searxng-pi-cache:/var/cache/searxng

[Service]
Restart=always
TimeoutStartSec=900

[Install]
WantedBy=default.target
EOF
		ok "wrote $SX_UNIT and $SX_CONF/settings.yml"
		say "pulling $SX_IMAGE (about 300 MB, the first time)..."
		podman pull -q "$SX_IMAGE" >/dev/null || die "podman pull failed"
	fi

	systemctl --user daemon-reload
	systemctl --user restart searxng-pi.service || die "searxng-pi did not start; see: journalctl --user -u searxng-pi -n 50"
	local i
	for i in $(seq 1 45); do searxng_ok "$url" && break; sleep 2; done
	searxng_ok "$url" || die "searxng-pi started but $url gives no JSON yet; see: journalctl --user -u searxng-pi -n 50"
	ok "local SearXNG is running at $url (systemctl --user status searxng-pi)"
	if [ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" != yes ]; then
		say "it starts when you log in; to run it at boot without logging in: sudo loginctl enable-linger $(id -un)"
	fi
	SEARXNG_URL="$url"
	SX_LOCAL=1
}

searxng_local_remove() {
	if [ ! -f "$SX_UNIT" ]; then say "no local SearXNG (searxng-pi) found"; return 0; fi
	systemctl --user stop searxng-pi.service 2>/dev/null || true
	rm -f "$SX_UNIT"
	systemctl --user daemon-reload
	podman volume rm -f searxng-pi-cache >/dev/null 2>&1 || true
	rm -rf "$SX_CONF" 2>/dev/null || podman unshare rm -rf "$SX_CONF"
	ok "local SearXNG removed (unit, config, cache volume)"
	say "the image is kept; remove it with: podman rmi $SX_IMAGE"
}

# searxng_ask PORT LISTEN : interactive choice when no URL was given.
searxng_ask() {
	echo
	say "web_search needs a SearXNG instance with JSON output enabled."
	say "  1) I already have one: enter its URL"
	say "  2) Set one up on this machine (rootless podman, port $1)"
	say "  3) Skip for now (web_search will try http://localhost:8888)"
	local choice url
	read -r -p "  Choose [1-3]: " choice
	case "$choice" in
		1) read -r -p "  SearXNG URL (e.g. http://192.168.1.10:8888): " url
		   [ -n "$url" ] && SEARXNG_URL="${url%/}" || warn "no URL entered; skipping" ;;
		2) searxng_local_setup "$1" "$2" ;;
		*) say "skipped; rerun with --searxng-url URL or --setup-searxng later" ;;
	esac
}
