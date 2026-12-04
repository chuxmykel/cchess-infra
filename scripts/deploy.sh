#!/bin/sh
# Deploys cchess-be to a server: builds its image here, sends it over ssh,
# waits for the live games to finish, and restarts the stack (README,
# "Deploying").
#
#   scripts/deploy.sh <ssh host>
#
# FORCE=1 restarts without waiting for games; ALLOW_DIRTY=1 ships changes
# not committed, as <commit>-dirty; SECRETS_FILE, KEEP_IMAGES (3),
# NOTICE_MINUTES (5), CCHESS_BE_DIR and CCHESS_DIR as the README says.
set -eu
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

host=${1:?usage: deploy.sh <ssh host>}
be_dir=${CCHESS_BE_DIR:-$infra_dir/../cchess-be}
app_dir=${CCHESS_DIR:-$infra_dir/../cchess}
keep_images=${KEEP_IMAGES:-3}
secrets_file=${SECRETS_FILE:-$infra_dir/secrets/${host#*@}.env}

# Prints the server's .env, or nothing to leave the server's own in place.
decrypt_secrets() {
  if [ -f "$secrets_file" ]; then
    sops decrypt --input-type dotenv --output-type dotenv "$secrets_file"
  elif [ -n "${SECRETS_FILE:-}" ]; then
    die "no such secrets file: $secrets_file"
  fi
}

image_tag() {
  rev=$(git -C "$be_dir" rev-parse --short HEAD)
  if [ -z "$(git -C "$be_dir" status --porcelain)" ]; then
    echo "$rev"
  elif [ "${ALLOW_DIRTY:-}" = 1 ]; then
    echo "$rev-dirty"
  else
    die "cchess-be has uncommitted changes - commit or stash them first (or ALLOW_DIRTY=1)"
  fi
}

server_platform() {
  case $(server "$host" uname -m) in
    aarch64 | arm64) echo linux/arm64 ;;
    x86_64) echo linux/amd64 ;;
    *) die "unknown server architecture" ;;
  esac
}

build_and_send_image() {
  platform=$(server_platform)
  echo "building cchess-be:$tag for $platform"
  docker buildx build --platform "$platform" --tag "cchess-be:$tag" --load "$be_dir"
  echo "sending the image to $host"
  docker save "cchess-be:$tag" | gzip | server "$host" 'gunzip | docker load'
}

wait_for_live_games() {
  if [ "${FORCE:-}" = 1 ]; then
    echo "FORCE=1: restarting without waiting for live games"
    return
  fi
  "$infra_dir/scripts/maintenance.sh" "$host" drain
  trap warn_maintenance_still_on EXIT
}

warn_maintenance_still_on() {
  [ $? = 0 ] || echo "the deploy failed - maintenance is still on, so no new live games start. Fix it and deploy again, or end it: scripts/maintenance.sh $host end" >&2
}

send_env() {
  if [ -z "$env_text" ]; then
    echo "no $(basename "$secrets_file"): the server keeps its own .env"
    return
  fi
  printf '%s\n' "$env_text" | in_stack "$host" "umask 077 && cat > .env.new && mv .env.new .env"
  echo "sent $(basename "$secrets_file") as the server's .env"
}

# Relative paths, from inside the repo: macOS's rsync ignores the "/./"
# that cuts a --relative path short in GNU's.
send_stack_files() {
  (cd "$infra_dir" && send_files --relative compose.yaml caddy backup housebots alloy "$host:$remote_dir/")
  send_files "$app_dir/scripts/opponent.js" "$app_dir/scripts/opponent-ai.js" "$host:$remote_dir/housebots/"
}

restart_stack() {
  in_stack "$host" "docker tag cchess-be:$tag cchess-be:current && docker compose up -d --build --wait --remove-orphans"
}

# Caddy's and Alloy's configs are mounted, so compose restarts neither for
# a new one. Alloy is sent SIGHUP from inside: `docker kill` would count as
# a manual stop, and leave it down after an unclean reboot.
reload_mounted_configs() {
  in_stack "$host" "docker compose exec -T caddy caddy reload --config /etc/caddy/Caddyfile &&
    if [ -n \"\$(docker compose ps -q alloy)\" ]; then docker compose exec -T alloy kill -HUP 1; fi"
}

# All but the newest $keep_images images, never current or the one just
# deployed (a rollback can make it older than the rest); then unused layers.
prune_old_images() {
  server "$host" "docker image ls cchess-be --format '{{.CreatedAt}}|{{.Tag}}' |
      grep -v -e '|current\$' -e '|$tag\$' | sort -r | tail -n +$((keep_images + 1)) | cut -d'|' -f2 |
      while read -r old; do docker image rm \"cchess-be:\$old\" >/dev/null && echo \"removed cchess-be:\$old\"; done
    docker image prune -f >/dev/null && docker builder prune -f >/dev/null"
}

# An api this deploy didn't restart still has maintenance on.
end_maintenance() {
  "$infra_dir/scripts/maintenance.sh" "$host" end >/dev/null
}

env_text=$(decrypt_secrets)
tag=$(image_tag)
build_and_send_image
wait_for_live_games
echo "updating the stack in $remote_dir"
send_env
send_stack_files
restart_stack
reload_mounted_configs
prune_old_images
end_maintenance
echo "deployed cchess-be $tag"
