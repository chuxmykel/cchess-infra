#!/bin/sh
# Each server's .env, encrypted with SOPS for your age key as
# secrets/<name>.env (README, "Secrets"). <name> is the ssh host less any
# user@, as deploy.sh looks it up.
#
#   scripts/secrets.sh new <name>                from .env.example, secrets generated
#   scripts/secrets.sh import <ssh host> <name>  from a server's own .env
#   scripts/secrets.sh edit <name>               open it decrypted in $EDITOR
#   scripts/secrets.sh show <name>               print it decrypted
set -eu
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
cd "$infra_dir"

usage="usage: secrets.sh new <name> | import <ssh host> <name> | edit <name> | show <name>"
action=${1:?$usage}
command -v sops >/dev/null || die "needs sops (brew install sops age)"

# Where sops looks for your private key.
if [ "$(uname)" = Darwin ]; then
  key_file=${SOPS_AGE_KEY_FILE:-$HOME/Library/Application Support/sops/age/keys.txt}
else
  key_file=${SOPS_AGE_KEY_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/sops/age/keys.txt}
fi

recipients() {
  if [ -n "${SOPS_AGE_RECIPIENTS:-}" ]; then
    echo "$SOPS_AGE_RECIPIENTS"
  else
    [ -f "$key_file" ] || die "no age key at $key_file - make one: age-keygen -o \"$key_file\""
    age-keygen -y "$key_file"
  fi
}

sops_dotenv() {
  sops "$@" --input-type dotenv --output-type dotenv
}

# Encrypts a plain file as secrets/<name>.env; never replaces one.
encrypt() {
  out="secrets/$2.env"
  [ ! -e "$out" ] || die "$out already exists - edit it instead"
  sops_dotenv encrypt --age "$(recipients)" "$1" >"$out.partial"
  mv "$out.partial" "$out"
  echo "wrote $out"
}

with_plain_file() {
  plain=$(mktemp)
  chmod 600 "$plain"
  trap 'rm -f "$plain"' EXIT
}

case $action in
  new)
    name=${2:?$usage}
    with_plain_file
    cp .env.example "$plain"
    scripts/gen-secrets.sh "$plain" >/dev/null
    encrypt "$plain" "$name"
    echo "now set DOMAIN and CADDY_TLS: scripts/secrets.sh edit $name"
    ;;
  import)
    host=${2:?$usage}
    name=${3:?$usage}
    with_plain_file
    in_stack "$host" "cat .env" >"$plain"
    encrypt "$plain" "$name"
    ;;
  edit) sops_dotenv edit "secrets/${2:?$usage}.env" ;;
  show) sops_dotenv decrypt "secrets/${2:?$usage}.env" ;;
  *) die "$usage" ;;
esac
