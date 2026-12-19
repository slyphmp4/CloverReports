#!/usr/bin/env bash
# Headless startup test using pinned Cardboard and Fabric API for each supported version.
set -Eeuo pipefail

minecraft_version="${1:?Usage: smoke-cardboard.sh <Minecraft version> <plugin jar>}"
plugin_jar="${2:?Missing plugin jar}"
[[ -f "$plugin_jar" ]] || { echo "Missing CloverReports JAR: $plugin_jar" >&2; exit 1; }
plugin_jar="$(realpath "$plugin_jar")"
workdir="$(mktemp -d)"
server_pid=""
cleanup() {
  if [[ -n "$server_pid" ]] && kill -0 "$server_pid" 2>/dev/null; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  if [[ -f "$workdir/server/server.log" ]]; then
    echo "=== Fabric/Cardboard server log (last 120 lines) ==="
    tail -n 120 "$workdir/server/server.log"
  fi
  rm -rf "$workdir"
}
trap cleanup EXIT

user_agent="CloverReports-CI/1.5.0 (https://github.com/slyphmp4/CloverReports)"
server="$workdir/server"
mkdir -p "$server/mods" "$server/plugins"

case "$minecraft_version" in
  26.2) loader=0.19.3; api=0.161.0+26.2; bridge=26.2.27; sha=04289962aeeff84201afdf5b5d02e40a89acdff33fc00ccae4f06d6ddd1e938a ;;
  26.3) loader=0.20.1; api=0.166.2+26.3; bridge=26.3.1; sha=3b9d4fee10978c2317ab3232100ddfaedd913f62d620ed59a11d4e8173ab2b68 ;;
  26.4) loader=0.20.1; api=0.169.3+26.4; bridge=26.4.1; sha=518486d3156979914e6d65e08733d67fad05c4fbb6cbaf2622fc6ee3667ea8dc ;;
  *) echo "Unsupported Minecraft version" >&2; exit 2 ;;
esac
fabric_launcher="https://meta.fabricmc.net/v2/versions/loader/$minecraft_version/$loader/1.1.2/server/jar"
curl -fLsS --retry 3 --connect-timeout 15 --max-time 180 -H "User-Agent: $user_agent" -o "$server/fabric-server.jar" "$fabric_launcher"
cardboard_url="https://github.com/slyphmp4/Cardboard/releases/download/v$bridge/Cardboard-$bridge.jar"
curl -fLsS --retry 3 --connect-timeout 15 --max-time 180 -o "$server/mods/Cardboard.jar" "$cardboard_url"
printf '%s  %s\n' "$sha" "$server/mods/Cardboard.jar" | sha256sum --check --strict
fabric_meta_url="https://api.modrinth.com/v2/project/P7dR8mSH/version?game_versions=%5B%22$minecraft_version%22%5D&loaders=%5B%22fabric%22%5D"
fabric_meta="$(curl -fLsS --retry 3 --connect-timeout 15 --max-time 180 -H "User-Agent: $user_agent" "$fabric_meta_url")"
fabric_file="$(jq -ec --arg api "$api" 'first(.[] | select(.version_number == $api) | .files[] | select(.primary))' <<<"$fabric_meta")"
fabric_url="$(jq -er '.url' <<<"$fabric_file")"
fabric_sha512="$(jq -er '.hashes.sha512' <<<"$fabric_file")"
[[ "$fabric_url" == https://cdn.modrinth.com/* ]] || { echo "Unexpected Fabric API download host" >&2; exit 1; }
[[ "$fabric_sha512" =~ ^[a-f0-9]{128}$ ]] || { echo "Invalid Fabric API SHA-512" >&2; exit 1; }
curl -fLsS --retry 3 --connect-timeout 15 -H "User-Agent: $user_agent" -o "$server/mods/fabric-api.jar" "$fabric_url"
echo "$fabric_sha512  $server/mods/fabric-api.jar" | sha512sum --check --strict

cp "$plugin_jar" "$server/plugins/CloverReports.jar"
python3 "$(dirname "$0")/smoke_storage.py" seed "$server" "$minecraft_version"
printf 'eula=true\n' > "$server/eula.txt"
printf 'online-mode=false\nserver-ip=127.0.0.1\nserver-port=25574\nmax-players=1\n' > "$server/server.properties"
mkfifo "$server/console.in"
exec 3<>"$server/console.in"
(
  cd "$server"
  exec java --enable-native-access=ALL-UNNAMED -Xms512M -Xmx3G -jar fabric-server.jar nogui < console.in > server.log 2>&1
) &
server_pid=$!

started=0
for ((i = 0; i < 240; i++)); do
  if grep -Eq 'Done \([0-9.]+s\)!' "$server/server.log" 2>/dev/null; then
    started=1
    break
  fi
  if ! kill -0 "$server_pid" 2>/dev/null; then
    echo "Fabric/Cardboard exited during startup" >&2
    exit 1
  fi
  sleep 1
done
[[ "$started" == 1 ]] || { echo "Timed out waiting for Fabric/Cardboard startup" >&2; exit 1; }

if ! grep -Eq '\[CloverReports\] Enabling CloverReports v' "$server/server.log"; then
  echo "CloverReports did not enable on Cardboard" >&2
  exit 1
fi
if grep -Eq '\[CloverReports\] Disabling CloverReports|Error occurred while enabling CloverReports|Could not load .+CloverReports' "$server/server.log"; then
  echo "CloverReports startup failure on Cardboard" >&2
  exit 1
fi
[[ -f "$server/plugins/CloverReports/config.yml" ]] || { echo "Missing Cardboard plugin config" >&2; exit 1; }
[[ -f "$server/plugins/CloverReports/reports.db" ]] || { echo "Missing Cardboard SQLite database" >&2; exit 1; }
echo "Cardboard $bridge: CloverReports enabled and SQLite initialized."

python3 "$(dirname "$0")/smoke_storage.py" check "$server" "$minecraft_version" >&3
printf 'stop\n' >&3
for ((i = 0; i < 35; i++)); do
  if ! kill -0 "$server_pid" 2>/dev/null; then
    wait "$server_pid"
    server_pid=""
    exit 0
  fi
  sleep 1
done
echo "Fabric/Cardboard failed to stop cleanly" >&2
exit 1
