#!/bin/bash
set -euo pipefail

installer=''
on_exit() {
  status=$?
  if [[ -n "$installer" ]]; then /bin/rm -f -- "$installer"; fi
  if (( status != 0 )); then
    printf '\nSetup stopped. Review the error above.\n' >&2
    if [[ -t 0 ]]; then read -r -p 'Press Return to close. ' || true; fi
  fi
}
trap on_exit EXIT
fail() { printf '%s\n' "$*" >&2; exit 1; }

cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] ||
  fail 'Use Terminal on an Apple Silicon Mac with Open using Rosetta disabled.'
(( EUID != 0 )) || fail 'Launch Setup as your regular logged-in user, without sudo.'

# Private tool directories avoid collisions with other uv or Ansible installations.
tool_root="$HOME/.local/share/mac-provisioner"
export UV_TOOL_DIR="$tool_root/tools" UV_TOOL_BIN_DIR="$tool_root/bin"
export UV_PYTHON_PREFERENCE=only-managed
existing=$(type -P ansible-playbook || true)
if [[ -n "$existing" && "$existing" != "$UV_TOOL_BIN_DIR/ansible-playbook" ]]; then
  printf 'Existing Ansible at %s. Interactive zsh sessions will prefer %s.\n' "$existing" "$UV_TOOL_BIN_DIR"
fi

uv_bin=$(type -P uv || true)
if [[ -z "$uv_bin" ]]; then
  for candidate in "$tool_root/uv/uv" "$HOME/.local/bin/uv" "$HOME/.cargo/bin/uv"; do
    if [[ -x "$candidate" ]]; then uv_bin="$candidate"; break; fi
  done
fi
if [[ -z "$uv_bin" ]]; then
  installer=$(/usr/bin/mktemp -t mac-provisioner-uv)
  /usr/bin/curl --fail --show-error --silent --location --proto '=https' --proto-redir '=https' \
    https://astral.sh/uv/install.sh --output "$installer"
  UV_UNMANAGED_INSTALL="$tool_root/uv" /bin/sh "$installer"
  uv_bin="$tool_root/uv/uv"
  /bin/rm -f -- "$installer"
  installer=''
fi
[[ -x "$uv_bin" ]] || fail "Cannot execute uv at $uv_bin"
export PATH="$UV_TOOL_BIN_DIR:$(dirname -- "$uv_bin"):$PATH"
[[ "$("$uv_bin" tool dir --bin)" == "$UV_TOOL_BIN_DIR" ]] ||
  fail 'This uv does not support a private tool bin. Update uv and retry.'

if [[ -f "$UV_TOOL_DIR/ansible-core/uv-receipt.toml" ]]; then
  "$uv_bin" tool upgrade ansible-core
else
  "$uv_bin" tool install --python 3.12 'ansible-core>=2.21,<2.22'
fi
"$UV_TOOL_BIN_DIR/ansible-galaxy" collection install -r "$PWD/requirements.yml"
for cli in ansible ansible-playbook; do
  [[ "$(type -P "$cli")" == "$UV_TOOL_BIN_DIR/$cli" ]] || fail "PATH is shadowing $cli."
  version=$(ANSIBLE_CONFIG="$PWD/ansible.cfg" "$UV_TOOL_BIN_DIR/$cli" --version)
  printf '%s\n' "$version"
  [[ "$version" == *"config file = $PWD/ansible.cfg"* ]] || fail "Unexpected configuration for $cli."
done
ANSIBLE_CONFIG="$PWD/ansible.cfg" ansible localhost -i 'localhost,' -c local -m ansible.builtin.ping \
  -e '{"ansible_python_interpreter":"{{ ansible_playbook_python }}"}'

# Persist only command discovery. Each playbook keeps its own Ansible configuration.
zsh_dir=$(/bin/zsh -c 'print -r -- "${ZDOTDIR:-$HOME}"')
zshrc="$zsh_dir/.zshrc"
path_line='typeset -gU path; path=("$HOME/.local/share/mac-provisioner/bin" "${path[@]}") # Mac Provisioner'
if [[ ! -f "$zshrc" ]] || ! /usr/bin/grep -Fqx -- "$path_line" "$zshrc"; then
  printf '\n%s\n' "$path_line" >> "$zshrc"
fi
printf '\nReady in %s. Preview with: ansible-playbook site.yml\n' "$PWD"
if [[ -t 0 && -t 1 ]]; then
  # A clean interactive shell preserves PATH and cwd even with personal startup scripts.
  exec /bin/bash --noprofile --norc -i
fi
