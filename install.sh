#!/usr/bin/env bash
set -euo pipefail
umask 077

say() { printf '\n==> %s\n' "$*"; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }
ask() { local answer; read -r -p "$1 [y/N] " answer || return 1; [[ $answer =~ ^[Yy]([Ee][Ss])?$ ]]; }

[[ $(uname -s) == Linux ]] || fail 'This installer is for Linux.'
(( EUID != 0 )) || fail 'Run as your regular desktop user, not with sudo.'
case ${1:-} in
    '') ;;
    --help|-h) printf 'Usage: bash install.sh [--config /path/to/gns3_gui.conf]\n'; exit 0 ;;
    --config) [[ $# == 2 ]] || fail 'Supply one GNS3 GUI configuration path.' ;;
    *) fail 'Unknown option. Use --help.' ;;
esac

config_home=${XDG_CONFIG_HOME:-$HOME/.config}
kitty_config_dir=${KITTY_CONFIG_DIRECTORY:-$config_home/kitty}
launcher="$HOME/.local/bin/gns3-kitty-console"
kitty_config="$kitty_config_dir/gns3.conf"

printf '\n  GNS3 + Kitty | Tabbed Console Installer\n  --------------------------------------\n'
say 'Checking dependencies'
# Include the default location of the upstream Kitty binary.
export PATH="$PATH:$HOME/.local/bin:$HOME/.local/kitty.app/bin"
missing=()
for cmd in kitty telnet flock python3 timeout; do
    if command -v "$cmd" >/dev/null 2>&1; then
        printf '  [OK] %s\n' "$cmd"
    else
        printf '  [--] %s\n' "$cmd"
        missing+=("$cmd")
    fi
done
if ((${#missing[@]})); then
    packages=()
    if command -v apt-get >/dev/null; then
        manager=(apt-get install)
        for cmd in "${missing[@]}"; do
            case $cmd in telnet) packages+=(inetutils-telnet);; flock) packages+=(util-linux);; timeout) packages+=(coreutils);; *) packages+=("$cmd");; esac
        done
    elif command -v pacman >/dev/null; then
        manager=(pacman -S --needed)
        for cmd in "${missing[@]}"; do
            case $cmd in telnet) packages+=(inetutils);; flock) packages+=(util-linux);; python3) packages+=(python);; timeout) packages+=(coreutils);; *) packages+=("$cmd");; esac
        done
    elif command -v dnf >/dev/null; then
        manager=(dnf install)
        for cmd in "${missing[@]}"; do
            case $cmd in flock) packages+=(util-linux);; timeout) packages+=(coreutils);; *) packages+=("$cmd");; esac
        done
    else
        fail "Install these dependencies with your package manager: ${missing[*]}"
    fi
    printf '  Proposed command: sudo'; printf ' %q' "${manager[@]}" "${packages[@]}"; printf '\n'
    ask 'Install missing packages?' || fail 'Dependencies are required.'
    sudo "${manager[@]}" "${packages[@]}"
    for cmd in "${missing[@]}"; do command -v "$cmd" >/dev/null || fail "$cmd is still missing."; done
fi

say 'Installing the console launcher'
mkdir -p -- "$(dirname "$launcher")" "$kitty_config_dir"
# Preserve any existing launcher if it is replaced.
if [[ -e $launcher || -L $launcher ]]; then
    backup=$(mktemp "$launcher.bak.XXXXXX")
    cp -p -- "$launcher" "$backup"
    printf '  Backup: %s\n' "$backup"
fi
stage=$(mktemp "$launcher.new.XXXXXX")
trap 'rm -f -- "$stage"' EXIT
cat > "$stage" <<'LAUNCHER'
#!/usr/bin/env bash
set -euo pipefail
umask 077
export PATH="$PATH:$HOME/.local/bin:$HOME/.local/kitty.app/bin"

host=${1:?Missing GNS3 host}
port=${2:?Missing GNS3 port}
name=${3:-GNS3-$port}
[[ $host != -* ]] || { echo 'Invalid console host' >&2; exit 1; }
[[ $port =~ ^[0-9]{1,5}$ ]] && (( 10#$port >= 1 && 10#$port <= 65535 )) || { echo 'Invalid console port' >&2; exit 1; }

config_dir=${KITTY_CONFIG_DIRECTORY:-${XDG_CONFIG_HOME:-$HOME/.config}/kitty}
# Private directory even on systems without XDG_RUNTIME_DIR.
runtime=${XDG_RUNTIME_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}}/gns3-kitty
mkdir -p -m 700 -- "$runtime"
[[ -d $runtime && -O $runtime && ! -L $runtime ]] || { echo 'Unsafe runtime directory' >&2; exit 1; }
chmod 700 -- "$runtime"
socket="$runtime/console.sock"
address="unix:$socket"
log="$runtime/console.log"
exec 9>"$runtime/console.lock"
flock -w 20 9 || { echo 'Timed out waiting for GNS3 console lock' >&2; exit 1; }
rc() { timeout 2 kitty @ --to "$address" "$@"; }

if rc ls >/dev/null 2>&1; then
    rc launch --type=tab --tab-title "$name" --hold telnet "$host" "$port" >/dev/null
    exit 0
fi

# Remove only a refused/stale socket, never one with a live listener.
if [[ -e $socket || -L $socket ]]; then
    python3 - "$socket" <<'PY'
import os, socket, stat, sys
path = sys.argv[1]
if not stat.S_ISSOCK(os.lstat(path).st_mode):
    sys.exit('Refusing to remove a non-socket runtime file: ' + path)
with socket.socket(socket.AF_UNIX) as conn:
    conn.settimeout(1)
    try:
        conn.connect(path)
    except ConnectionRefusedError:
        os.unlink(path)
    except FileNotFoundError:
        pass
    else:
        sys.exit('Kitty socket is active but remote control is unavailable.')
PY
fi

(
    exec 9>&-
    exec nohup kitty --config "$config_dir/gns3.conf" \
        -o allow_remote_control=socket-only --listen-on "$address" \
        --title "$name" --hold telnet "$host" "$port" </dev/null >"$log" 2>&1
) &
pid=$!
for ((i=0; i<50; i++)); do
    if rc ls >/dev/null 2>&1; then
        rc set-tab-title "$name" >/dev/null 2>&1 || true
        exit 0
    fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
done
printf 'Failed to start GNS3 console. See %s\n' "$log" >&2
exit 1
LAUNCHER
chmod 755 "$stage"
mv -fT -- "$stage" "$launcher"
trap - EXIT
printf '  Created: %s\n' "$launcher"

say 'Preparing a dedicated Kitty configuration'
if [[ -e $kitty_config || -L $kitty_config ]]; then
    printf '  Preserved existing: %s\n' "$kitty_config"
else
    {
        printf '# Kitty settings for GNS3 consoles only\n'
        if [[ -f $kitty_config_dir/kitty.conf ]]; then printf 'include kitty.conf\n'; fi
        printf '\nallow_remote_control socket-only\nlisten_on none\nstartup_session none\ntab_bar_style powerline\ntab_bar_min_tabs 1\n'
    } > "$kitty_config"
    printf '  Created: %s\n' "$kitty_config"
fi

# Use an absolute path so GNS3 need not have ~/.local/bin in its PATH.
command=$(python3 - "$launcher" <<'PY'
import shlex, sys
print(shlex.quote(sys.argv[1]) + ' {host} {port} "{name}"')
PY
)
say 'Configuring GNS3'
configs=()
if [[ ${1:-} == --config ]]; then
    [[ -f $2 ]] || fail "Configuration not found: $2"
    configs+=("$2")
elif [[ -d $config_home/GNS3 ]]; then
    while IFS= read -r -d '' path; do configs+=("$path"); done < <(find "$config_home/GNS3" -type f -name gns3_gui.conf -print0 | sort -z)
fi
selected=''
if ((${#configs[@]} == 1)); then
    selected=${configs[0]}
elif ((${#configs[@]} > 1)); then
    printf '  Multiple GNS3 versions/profiles found. Choose your active one:\n'
    PS3='  Configuration number: '
    select choice in "${configs[@]}" 'Skip automatic configuration'; do
        if [[ $choice == 'Skip automatic configuration' ]]; then break; fi
        if [[ -n $choice ]]; then selected=$choice; break; fi
        printf '  Choose a listed number.\n'
    done
else
    printf '  No GNS3 GUI configuration found. Start GNS3 once and rerun, or set it manually.\n'
fi
if [[ -n $selected ]]; then
    printf '  Target: %s\n' "$selected"
    if ask 'Have you closed GNS3 completely, and may I update this file?'; then
        if python3 - "$selected" "$command" <<'PY'
import json, os, pathlib, shutil, stat, sys, tempfile
path = pathlib.Path(sys.argv[1]).resolve()
command = sys.argv[2]
try:
    data = json.loads(path.read_text(encoding='utf-8'))
    if not isinstance(data, dict):
        raise ValueError('Expected a JSON settings object')
    settings = data.setdefault('MainWindow', {})
    if not isinstance(settings, dict):
        raise ValueError('Unexpected MainWindow settings format')
    if settings.get('telnet_console_command') == command:
        print('  GNS3 is already configured.')
        sys.exit(0)
    settings['telnet_console_command'] = command
    fd, backup = tempfile.mkstemp(prefix=path.name + '.bak.', dir=path.parent)
    os.close(fd)
    shutil.copyfile(path, backup)
    print('  Backup: ' + backup)
    fd, temporary = tempfile.mkstemp(prefix=path.name + '.new.', dir=path.parent)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as out:
            json.dump(data, out, indent=4, ensure_ascii=False)
            out.write('\n')
        os.chmod(temporary, stat.S_IMODE(path.stat().st_mode))
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    print('  GNS3 console command updated.')
except (OSError, ValueError) as exc:
    sys.exit('  Could not update GNS3 settings: ' + str(exc))
PY
        then :; else printf '  Automatic configuration failed; use the manual command below.\n'; fi
    else
        printf '  GNS3 settings left unchanged.\n'
    fi
fi
printf '\n  Console command (for manual setup if needed):\n  %s\n' "$command"
printf '\n  GNS3 > Edit > Preferences > General > Console applications\n'
printf '  Reopen GNS3, start a node, and open its console.\n'
printf '\n  Installation finished.\n'
