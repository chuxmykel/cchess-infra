# shellcheck shell=sh
# Sourced by the scripts beside it.

# shellcheck disable=SC2034 # for the scripts that source this
infra_dir=$(cd "$(dirname "$0")/.." && pwd)
remote_dir=${REMOTE_DIR:-/opt/cchess}

die() {
  echo "$*" >&2
  exit 1
}

# One ssh connection per server, shared by every script here and closed a
# minute after its last use. In /tmp, not $TMPDIR: a socket's path has to
# fit in about 100 characters.
ssh_options="-o ControlMaster=auto -o ControlPath=/tmp/cchess-ssh-%C -o ControlPersist=60"

# shellcheck disable=SC2029 # callers expand their commands here, on purpose
server() {
  # shellcheck disable=SC2086 # a list of options
  ssh $ssh_options "$@"
}

# Runs a shell command on the server, in the stack's folder.
in_stack() {
  host=$1
  shift
  server "$host" "cd $remote_dir && $*"
}

send_files() {
  rsync -a -e "ssh $ssh_options" "$@"
}
