#!/usr/bin/env bash
# =============================================================================
#  fedoragameforge.sh — Fedora Game Forge
#  Prépare une installation Linux pour le jeu : pilotes graphiques, Steam,
#  GE-Proton, launchers (Epic, Ubisoft, Rockstar) et Fortnite (EAC Linux v2).
#  Fedora en priorité ; Ubuntu/Debian, Arch et openSUSE pris en charge.
#  Relançable sans risque. À lancer en utilisateur normal (jamais avec sudo).
# =============================================================================
set -Eeuo pipefail

readonly SCRIPT_NAME="fedoragameforge.sh"
readonly SCRIPT_VERSION="2.0.1"
readonly ACCENT="#16ac77"
# Noms « fedora-gaming-setup » historiques : les machines déjà configurées en dépendent.
LOG_FILE="/tmp/fedora-gaming-setup.log"
readonly DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fedora-gaming-setup"
readonly CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/fedora-gaming-setup"
readonly LAUNCHERS_DIR="$HOME/Games/Launchers"
HOSTS_FILE="${HOSTS_FILE:-/etc/hosts}"

readonly ROCKSTAR_URL="https://gamedownloads.rockstargames.com/public/installer/Rockstar-Games-Launcher.exe"
readonly UBISOFT_URL="https://ubistatic3-a.akamaihd.net/orbit/launcher_installer/UbisoftConnectInstaller.exe"
readonly EPIC_BASE="https://launcher-public-service-prod06.ol.epicgames.com/launcher/api/installer/download"
readonly EPIC_APPIMAGE_URL="$EPIC_BASE/EpicGamesLauncher-x86_64.AppImage"
readonly EPIC_DEB_URL="$EPIC_BASE/EpicGamesLauncher-x86_64.deb"
readonly STEAM_DEB_URL="https://repo.steampowered.com/steam/archive/stable/steam_latest.deb"
readonly GE_API="https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases/latest"
readonly UBLUE_KEY_URL="https://raw.githubusercontent.com/ublue-os/akmods/main/certs/public_key.der"
readonly UBLUE_KEY_SHA256="4E:5C:68:47:4C:B1:33:FD:89:84:D9:59:97:62:CE:CE:91:00:C3:E6:CD:8A:97:09:AE:AA:BD:85:DD:9E:70:D1"
readonly UBLUE_COSIGN_URL="https://raw.githubusercontent.com/ublue-os/main/main/cosign.pub"
readonly NEGATIVO_REPO_URL="https://negativo17.org/repos/fedora-nvidia.repo"
readonly SUSE_NVIDIA_REPO_URL="https://download.nvidia.com/opensuse/tumbleweed"
# Options noyau exigées par Easy Anti-Cheat Linux v2 (guide joueur Epic).
readonly EAC_KARGS="lockdown=integrity iommu.passthrough=0 intel_iommu=on sysctl.kernel.kexec_load_disabled=1"
# Liste LSM de repli (valeur Epic pour Ubuntu ≤ 26.04) si CONFIG_LSM est illisible.
readonly EAC_LSM_FALLBACK="landlock,lockdown,yama,integrity,apparmor,bpf"
readonly EAC_GRUB_CFG="/etc/default/grub.d/eac.cfg"
readonly GTA_HOST="prod.telemetry.ros.rockstargames.com"

HAS_GUM=0
SUDO_PID=""
RUN_DIR=""
MODULE_LEVEL=0          # niveau de sous-shell du module en cours (voir on_error)
declare -a FAILED=()

# Distribution (detect_distro)
DISTRO_ID="" DISTRO_NAME="" DISTRO_VER="" DISTRO_FAMILY="" IS_UBUNTU=0
# Matériel (detect_gpus)
declare -a GPU_FOUND=()

# Choix de l'utilisateur (assistant ou options)
GPU_VENDOR=""           # nvidia | amd | intel
WANT_GPU_DRIVER=0
NVIDIA_CHOICE="auto"    # auto | yes | no
NVIDIA_MODE=""          # Fedora : signed (Universal Blue) | rpmfusion
WANT_PERF=0
WANT_STEAM=0
WANT_GE=0
WANT_ROCKSTAR=0
WANT_UBISOFT=0
WANT_GTA_HOSTS=1
WANT_EPIC=0
WANT_EAC=0
WANT_FORTNITE=0
WANT_EAC_REVERT=0
WANT_CHECK=0
CLI_MODE=0
INTERACTIVE=0           # 1 si stdin et stdout sont un terminal (figé au démarrage)

# ---------------------------------------------------------------- Affichage ---
log_raw() { printf '[%(%F %T)T] %s\n' -1 "$*" >>"$LOG_FILE"; }

msg() {  # msg <info|warn|error> <texte>
    local level="$1"; shift
    log_raw "${level^^}: $*"
    if ((HAS_GUM)); then
        gum log --level "$level" -- "$*"
    else
        local c=36
        [[ $level == warn ]] && c=33
        [[ $level == error ]] && c=31
        printf '\033[1;%sm%-5s\033[0m %s\n' "$c" "${level^^}" "$*" >&2
    fi
}
info() { msg info "$@"; }
warn() { msg warn "$@"; }
err()  { msg error "$@"; }
die()  { err "$@"; exit 1; }

box() {  # box <ligne>...
    if ((HAS_GUM)); then
        gum style --border rounded --border-foreground "$ACCENT" --padding "0 2" --margin "1 0" -- "$@" >&2
    else
        printf '\n\033[38;2;22;172;119m%s\033[0m\n' "------------------------------------------------------------" >&2
        printf '  %s\n' "$@" >&2
        printf '\033[38;2;22;172;119m%s\033[0m\n\n' "------------------------------------------------------------" >&2
    fi
}

section() {
    log_raw "=== $* ==="
    if ((HAS_GUM)); then
        gum style --foreground "$ACCENT" --bold --margin "1 0 0 0" -- "▶ $*" >&2
    else
        printf '\n\033[1;38;2;22;172;119m▶ %s\033[0m\n' "$*" >&2
    fi
}

# Figé dans main : dans un $(…), stdout n'est plus un terminal mais on peut toujours poser des questions.
is_tty() { ((INTERACTIVE)); }

confirm() {  # confirm <question> [yes|no] ; sans TTY, applique le défaut
    local q="$1" def="${2:-no}" ans
    if ! is_tty; then [[ $def == yes ]]; return; fi
    if ((HAS_GUM)); then
        if [[ $def == yes ]]; then gum confirm --default=true "$q"; else gum confirm --default=false "$q"; fi
    else
        read -r -p "$q [$([[ $def == yes ]] && echo 'O/n' || echo 'o/N')] " ans
        ans="${ans:-$([[ $def == yes ]] && echo o || echo n)}"
        [[ ${ans,,} == o* || ${ans,,} == y* ]]
    fi
}

# choose_one <question> <défaut> <option>... : écrit l'option choisie sur stdout
choose_one() {
    local q="$1" def="$2" ans i; shift 2
    local -a opts=("$@")
    if ((HAS_GUM)); then
        gum choose --header "$q" --selected "$def" --cursor.foreground "$ACCENT" \
            --selected.foreground "$ACCENT" -- "${opts[@]}" || die "Annulé."
        return
    fi
    printf '%s\n' "$q" >&2
    for i in "${!opts[@]}"; do
        printf '  %d) %s%s\n' "$((i + 1))" "${opts[i]}" "$([[ ${opts[i]} == "$def" ]] && echo '  (défaut)')" >&2
    done
    while :; do
        read -r -p "Votre choix [1-${#opts[@]}, Entrée = défaut] : " ans
        [[ -z $ans ]] && { printf '%s\n' "$def"; return; }
        if [[ $ans =~ ^[0-9]+$ ]] && ((ans >= 1 && ans <= ${#opts[@]})); then
            printf '%s\n' "${opts[ans - 1]}"; return
        fi
    done
}

# run_step <titre> <commande|fonction> [args] : spinner à l'écran, détails dans le log
run_step() {
    local title="$1" pid rc=0; shift
    log_raw "--- $title"
    ( "$@" ) >>"$LOG_FILE" 2>&1 </dev/null &
    pid=$!
    if ((HAS_GUM)) && is_tty; then
        gum spin --spinner dot --spinner.foreground "$ACCENT" --title "$title" -- \
            tail --pid="$pid" -f /dev/null || true
    elif is_tty; then
        local frames='|/-\' i=0
        while kill -0 "$pid" 2>/dev/null; do
            printf '\r\033[K %s %s' "${frames:i++%4:1}" "$title"
            sleep 0.15
        done
        printf '\r\033[K'
    fi
    wait "$pid" || rc=$?
    if ((rc)); then
        err "Échec : $title (code $rc), étape appelée ligne ${BASH_LINENO[0]} : $*"
        tail -n 15 "$LOG_FILE" >&2
        err "Journal complet : $LOG_FILE"
        return "$rc"
    fi
    info "OK : $title"
}

# Récapitulatif et actions manuelles : stockés dans des fichiers, car chaque module
# tourne dans un sous-shell (un échec n'interrompt plus les modules suivants).
summary_add() { printf '%s\n' "$*" >>"$RUN_DIR/summary"; }
todo_add()    { printf '%s\n' "$*" >>"$RUN_DIR/todo"; }

# ------------------------------------------------------------ Erreurs / sudo ---
on_error() {
    local rc=$1 line=$2 cmd=$3
    # Sous-shell interne (run_step, $(…)) : noter la ligne fautive, l'appelant affiche le message.
    if ((BASH_SUBSHELL > MODULE_LEVEL)); then log_raw "Échec ligne $line (code $rc) : $cmd"; return "$rc"; fi
    [[ $cmd == 'return "$rc"' ]] && exit "$rc"   # déjà signalé par run_step
    err "Erreur ligne $line (code $rc) : $cmd"
    err "Journal complet : $LOG_FILE"
    exit "$rc"
}
set_err_trap() { trap 'on_error $? $LINENO "$BASH_COMMAND"' ERR; }

cleanup() {
    [[ -n $SUDO_PID ]] && kill "$SUDO_PID" 2>/dev/null || true
    [[ -n $RUN_DIR && -d $RUN_DIR ]] && rm -rf -- "$RUN_DIR" || true
}

setup_log() {
    if [[ -L $LOG_FILE || ( -e $LOG_FILE && ! -O $LOG_FILE ) ]]; then
        LOG_FILE="$(mktemp /tmp/fedora-gaming-setup.XXXXXX.log)"
    fi
    (umask 077; : >>"$LOG_FILE")
    RUN_DIR="$(mktemp -d)"
    : >"$RUN_DIR/summary"; : >"$RUN_DIR/todo"
}

start_sudo() {
    info "Droits administrateur requis (sudo)."
    sudo -v || die "sudo indisponible : ajoutez votre compte au groupe sudo/wheel."
    ( while kill -0 "$$" 2>/dev/null; do sudo -n -v 2>/dev/null || true; sleep 50; done ) >/dev/null 2>&1 &
    SUDO_PID=$!
}

# run_module <nom> <fonction> : isole le module dans un sous-shell ; un échec est
# signalé puis on passe au module suivant (sauf Ctrl+C).
run_module() {
    local name="$1" fn="$2" rc=0
    trap - ERR; set +e
    ( MODULE_LEVEL=$BASH_SUBSHELL; set -e; set_err_trap; "$fn" )
    rc=$?
    set -e; set_err_trap
    ((rc == 130)) && exit 130
    if ((rc)); then
        FAILED+=("$name")
        warn "Module « $name » en échec (code $rc) : on continue avec la suite."
    fi
    return 0
}

# ------------------------------------------------------------ Distribution ---
os_field() { (. /etc/os-release && eval "printf '%s' \"\${$1:-}\""); }

detect_distro() {
    # os-release définit VERSION, NAME… : toujours lu dans un sous-shell (cf. os_field).
    local like
    DISTRO_ID="$(os_field ID)"
    DISTRO_VER="$(os_field VERSION_ID)"
    DISTRO_NAME="$(os_field PRETTY_NAME)"
    like="$(os_field ID_LIKE)"
    [[ $DISTRO_ID != steamos ]] || die "SteamOS n'est pas pris en charge (et Fortnite y est bloqué par Epic)."
    case " $DISTRO_ID $like " in
        *" fedora "*) DISTRO_FAMILY=fedora ;;
        *" ubuntu "*) DISTRO_FAMILY=debian; IS_UBUNTU=1 ;;
        *" debian "*) DISTRO_FAMILY=debian ;;
        *" arch "*) DISTRO_FAMILY=arch ;;
        *" suse "*|*" opensuse "*) DISTRO_FAMILY=suse ;;
        *) die "Distribution non prise en charge : ${DISTRO_NAME:-$DISTRO_ID}. Familles gérées : Fedora, Ubuntu/Debian, Arch, openSUSE." ;;
    esac
}

ver_ge() {  # ver_ge <version> <minimum> : comparaison numérique (22.04 ≥ 22.04)
    [[ $1 =~ ^[0-9]+(\.[0-9]+)?$ ]] || return 1
    [[ $(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1) == "$2" ]]
}

preflight() {
    ((EUID != 0)) || die "Ne lancez pas ce script en root : il demandera sudo quand nécessaire."
    [[ -n ${HOME:-} && -d $HOME ]] || die "\$HOME invalide."
    [[ $(uname -m) == x86_64 ]] || die "Architecture x86_64 requise."
    detect_distro
    if [[ -e /run/ostree-booted ]]; then
        die "Système atomique (Silverblue, Kinoite, Bazzite…) non pris en charge. Sur Bazzite : 'ujust check-anticheat --set-kargs'."
    fi
    case "$DISTRO_ID" in
        fedora) ver_ge "$DISTRO_VER" 43 || die "Fedora 43 ou plus récent requis." ;;
        ubuntu) ver_ge "$DISTRO_VER" 22.04 || die "Ubuntu 22.04 ou plus récent requis." ;;
        debian) [[ -z $DISTRO_VER ]] || ver_ge "$DISTRO_VER" 12 || die "Debian 12 ou plus récente requise." ;;  # testing/sid : pas de VERSION_ID
        opensuse-leap) warn "openSUSE Leap : seuls Tumbleweed/Slowroll sont testés pour Nvidia." ;;
        *) if [[ $DISTRO_FAMILY == fedora || $DISTRO_FAMILY == debian ]]; then
               warn "Dérivée de $DISTRO_FAMILY ($DISTRO_NAME) : prise en charge au mieux, non testée."
           fi ;;
    esac
    # RHEL, Rocky, Alma déclarent ID_LIKE=fedora mais n'ont ni %fedora ni le même RPM Fusion.
    if [[ $DISTRO_FAMILY == fedora && ! $(rpm -E %fedora 2>/dev/null) =~ ^[0-9]+$ ]]; then
        die "Distribution de type RHEL ($DISTRO_NAME) non prise en charge."
    fi
    return 0
}

# --------------------------------------------------------- Gestion paquets ---
pkg_install() {
    case "$DISTRO_FAMILY" in
        fedora) sudo dnf install -y "$@" ;;
        debian) sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" ;;
        arch)   sudo pacman -S --needed --noconfirm "$@" ;;
        suse)   sudo zypper --non-interactive install --auto-agree-with-licenses "$@" ;;
    esac
}

pkg_installed() {
    case "$DISTRO_FAMILY" in
        fedora|suse) rpm -q "$1" >/dev/null 2>&1 ;;
        debian) grep -q 'install ok installed' <<<"$(dpkg-query -W -f='${Status}' "$1" 2>/dev/null)" ;;
        arch)   pacman -Q "$1" >/dev/null 2>&1 ;;
    esac
}

pkg_available() {
    case "$DISTRO_FAMILY" in
        fedora) [[ -n $(dnf -q repoquery --available "$1" 2>/dev/null) ]] ;;
        debian) local c; c="$(LC_ALL=C apt-cache policy "$1" 2>/dev/null | awk '/Candidate:/{print $2}')"
                [[ -n $c && $c != '(none)' ]] ;;
        arch)   pacman -Si "$1" >/dev/null 2>&1 ;;
        suse)   zypper -q search -x "$1" >/dev/null 2>&1 ;;
    esac
}

# pkg_install_optional <paquet>... : installe ceux qui existent, ignore les autres
pkg_install_optional() {
    if [[ $DISTRO_FAMILY == fedora ]]; then sudo dnf install -y --skip-unavailable "$@"; return; fi
    local -a ok=()
    local p
    for p in "$@"; do
        if pkg_installed "$p" || pkg_available "$p"; then ok+=("$p"); else echo "Paquet indisponible, ignoré : $p"; fi
    done
    ((${#ok[@]})) && pkg_install "${ok[@]}"
    return 0
}

# ---------------------------------------------------------------------- gum ---
install_gum() {
    command -v gum >/dev/null && { HAS_GUM=1; return 0; }
    # Uniquement depuis les dépôts officiels : pas de dépôt tiers juste pour l'affichage.
    case "$DISTRO_FAMILY" in
        fedora|arch|suse)
            info "Installation de gum (interface du terminal)…"
            pkg_install gum >>"$LOG_FILE" 2>&1 || true ;;
    esac
    if command -v gum >/dev/null; then HAS_GUM=1; else info "gum indisponible : affichage Bash simple."; fi
}

# ------------------------------------------------------------------- Outils ---
download() {  # download <url> <destination> : atomique
    local url="$1" dest="$2"
    mkdir -p "$(dirname "$dest")"
    curl -fL --retry 3 --retry-delay 2 --connect-timeout 20 -o "$dest.part" "$url"
    mv -f "$dest.part" "$dest"
}
has_magic() { [[ -f $1 && $(head -c "${#2}" "$1" | tr -d '\0') == "$2" ]]; }

steam_root() {
    local d
    for d in "$HOME/.steam/root" "$HOME/.local/share/Steam" "$HOME/.var/app/com.valvesoftware.Steam/data/Steam"; do
        [[ -d $d ]] && { readlink -f "$d"; return 0; }
    done
    # Ne jamais créer ~/.steam/root nous-mêmes : Steam doit en faire un lien.
    echo "$HOME/.local/share/Steam"
}

has_userdata() { compgen -G "$(steam_root)/userdata/[1-9]*/config" >/dev/null; }
steam_running() { pgrep -x steam >/dev/null 2>&1; }

close_steam() {
    steam_running || return 0
    confirm "Steam doit être fermé pour modifier ses fichiers. Le fermer ?" yes || return 1
    steam -shutdown >>"$LOG_FILE" 2>&1 || true
    local _
    for _ in {1..30}; do steam_running || return 0; sleep 1; done
    return 1
}

# Détection par sysfs : ne dépend pas de pciutils (absent avant le module de base).
detect_gpus() {
    local d cls ven
    GPU_FOUND=()
    for d in /sys/bus/pci/devices/*; do
        [[ -r $d/class && -r $d/vendor ]] || continue
        cls="$(<"$d/class")"; ven="$(<"$d/vendor")"
        [[ $cls == 0x03* ]] || continue
        case "$ven" in
            0x10de) GPU_FOUND+=(nvidia) ;;
            0x1002) GPU_FOUND+=(amd) ;;
            0x8086) GPU_FOUND+=(intel) ;;
        esac
    done
    return 0
}
gpu_has() { [[ " ${GPU_FOUND[*]} " == *" $1 "* ]]; }
gpu_has_nvidia() { gpu_has nvidia; }
gpu_default() {
    local v
    for v in nvidia amd intel; do gpu_has "$v" && { echo "$v"; return; }; done
    echo amd
}

secure_boot_enabled() { grep -qi 'enabled' <<<"$(mokutil --sb-state 2>/dev/null || true)"; }

default_kver() {  # noyau qui démarrera par défaut (Fedora : grubby), sinon le noyau courant
    local k=""
    if [[ $DISTRO_FAMILY == fedora ]] && command -v grubby >/dev/null; then
        k="$(sudo grubby --default-kernel 2>/dev/null || true)"; k="${k##*/vmlinuz-}"
    fi
    echo "${k:-$(uname -r)}"
}

nvidia_signer() { modinfo -k "$1" -F signer nvidia 2>/dev/null || true; }
# Signataires reconnus par EAC v2 pour un module Nvidia hors arbre.
signer_recognized() { grep -qiE 'ublue|universal blue|canonical|suse' <<<"$1"; }
# Ubuntu : modules Nvidia précompilés (linux-modules-nvidia-*), signés par Canonical.
ubuntu_prebuilt_nvidia() {
    ((IS_UBUNTU)) || return 1
    grep -q 'install ok installed' <<<"$(dpkg-query -W -f='${Status}\n' "linux-modules-nvidia-*-$(uname -r)" 2>/dev/null)"
}

# ================================================================ Module base ===
do_repos() {
    case "$DISTRO_FAMILY" in
        fedora)
            local fed; fed="$(rpm -E %fedora)"
            local -a missing=()
            rpm -q rpmfusion-free-release >/dev/null 2>&1 || missing+=(
                "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${fed}.noarch.rpm")
            rpm -q rpmfusion-nonfree-release >/dev/null 2>&1 || missing+=(
                "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${fed}.noarch.rpm")
            if ((${#missing[@]})); then sudo dnf install -y "${missing[@]}"; fi ;;
        debian)
            # Steam et les bibliothèques 32 bits exigent l'architecture i386.
            grep -qx i386 <<<"$(dpkg --print-foreign-architectures)" || sudo dpkg --add-architecture i386
            sudo apt-get update ;;
        arch)
            # Arch interdit les mises à jour partielles : on synchronise tout le système.
            sudo pacman -Syu --noconfirm ;;
        suse)
            sudo zypper --non-interactive --gpg-auto-import-keys refresh ;;
    esac
}

arch_enable_multilib() {
    grep -qx multilib <<<"$(pacman-conf --repo-list 2>/dev/null)" && return 0
    confirm "Le dépôt multilib (bibliothèques 32 bits, Steam) est désactivé. L'activer ?" yes \
        || { warn "multilib désactivé : Steam et les pilotes 32 bits seront indisponibles."; return 0; }
    [[ -e /etc/pacman.conf.fgs-backup ]] || sudo cp /etc/pacman.conf /etc/pacman.conf.fgs-backup
    if grep -q '^#\[multilib\]' /etc/pacman.conf; then
        sudo sed -i '/^#\[multilib\]$/{s/^#//;n;s/^#[[:space:]]*Include/Include/}' /etc/pacman.conf
    else   # bloc absent (images minimales) : on l'ajoute
        printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' | sudo tee -a /etc/pacman.conf >/dev/null
    fi
    grep -qx multilib <<<"$(pacman-conf --repo-list)" || die "Impossible d'activer multilib : éditez /etc/pacman.conf."
}

do_deps() {
    local -a req=() opt=()
    case "$DISTRO_FAMILY" in
        fedora) req=(curl jq python3 tar openssl pciutils)
                opt=(wget unzip fuse fuse-libs mokutil dnf5-plugins desktop-file-utils) ;;
        debian) req=(curl jq python3 python3-venv tar openssl pciutils ca-certificates)
                opt=(wget unzip mokutil desktop-file-utils libfuse2t64 libfuse2) ;;
        arch)   req=(curl jq python tar openssl pciutils)
                opt=(wget unzip mokutil desktop-file-utils fuse2) ;;
        suse)   req=(curl jq python3 tar openssl pciutils)
                opt=(wget unzip mokutil desktop-file-utils libfuse2) ;;
    esac
    pkg_install "${req[@]}"
    pkg_install_optional "${opt[@]}"
}

do_perf() {
    case "$DISTRO_FAMILY" in
        arch) pkg_install_optional gamemode lib32-gamemode mangohud lib32-mangohud ;;
        *)    pkg_install_optional gamemode mangohud ;;
    esac
}

module_base() {
    section "Prérequis système et dépôts"
    [[ $DISTRO_FAMILY == arch ]] && arch_enable_multilib
    run_step "Dépôts et métadonnées ($DISTRO_NAME)" do_repos
    run_step "Dépendances (curl, jq, python…)" do_deps
    summary_add "Dépôts et dépendances : prêts ($DISTRO_NAME)"
    if ((WANT_PERF)); then
        run_step "GameMode et MangoHud" do_perf
        summary_add "GameMode et MangoHud : installés (si disponibles)"
    fi
}

# ======================================================= Module pilotes GPU ===
do_mesa() {
    case "$DISTRO_FAMILY" in
        fedora) pkg_install_optional mesa-vulkan-drivers mesa-vulkan-drivers.i686 mesa-dri-drivers.i686 ;;
        debian) pkg_install_optional mesa-vulkan-drivers mesa-vulkan-drivers:i386 libgl1-mesa-dri:i386 ;;
        arch)   if [[ $GPU_VENDOR == intel ]]; then
                    pkg_install_optional mesa lib32-mesa vulkan-intel lib32-vulkan-intel
                else
                    pkg_install_optional mesa lib32-mesa vulkan-radeon lib32-vulkan-radeon
                fi ;;
        suse)   if [[ $GPU_VENDOR == intel ]]; then
                    pkg_install_optional libvulkan_intel libvulkan_intel-32bit Mesa-32bit
                else
                    pkg_install_optional libvulkan_radeon libvulkan_radeon-32bit Mesa-32bit
                fi ;;
    esac
}

module_gpu() {
    if [[ $GPU_VENDOR == nvidia ]]; then
        module_nvidia
    else
        section "Pilotes graphiques ${GPU_VENDOR^^} (Mesa, Vulkan 32 et 64 bits)"
        run_step "Pilotes Mesa / Vulkan" do_mesa
        summary_add "Pilotes ${GPU_VENDOR^^} : Mesa et Vulkan (64 + 32 bits)"
    fi
}

secure_boot_report() {
    local state keys
    state="$(mokutil --sb-state 2>&1 || true)"
    keys="$(mokutil --list-enrolled 2>/dev/null | grep -E 'Subject:' || true)"
    box "Secure Boot : ${state:-inconnu}" "Clés MOK enrôlées :" "${keys:-  (aucune)}"
    box "EAC Linux v2 exige que TOUTES les clés MOK soient reconnues par Epic." \
        "Si une clé personnelle (akmods, DKMS, VirtualBox) apparaît ci-dessus :" \
        "  1. mkdir ~/mok-backup && cd ~/mok-backup && sudo mokutil --export" \
        "  2. openssl x509 -inform DER -in MOK-000N.der -noout -subject" \
        "  3. sudo mokutil --delete MOK-000N.der   (uniquement VOTRE clé)" \
        "  4. Redémarrez : MOK Manager > Delete MOK > confirmer" \
        "Gardez les clés de la distribution et d'Universal Blue. Jamais de 'mokutil --reset'." \
        "Vérifiez d'abord qu'aucun autre module (VirtualBox, DKMS) n'en dépend."
}

module_nvidia() {
    if [[ $NVIDIA_CHOICE == no ]]; then warn "Pilotes Nvidia exclus (--no-nvidia)."; return 0; fi
    gpu_has_nvidia || { confirm "Aucun GPU Nvidia détecté. Continuer quand même ?" no || { warn "Module Nvidia ignoré."; return 0; }; }
    # Puces antérieures à Turing (GF/GK/GM/GP/GV) : non gérées par les modules 'open'.
    if grep -qE 'NVIDIA.*\bG[FKMPV][0-9]{3}' <<<"$(lspci 2>/dev/null || true)"; then
        warn "GPU Nvidia antérieur à Turing détecté : pilotes inchangés (installez la branche 580 de votre distribution)."
        return 0
    fi
    case "$DISTRO_FAMILY" in
        fedora) if [[ $NVIDIA_MODE == rpmfusion ]]; then nvidia_fedora_rpmfusion; else nvidia_fedora_signed; fi ;;
        debian) if ((IS_UBUNTU)); then nvidia_ubuntu; else nvidia_debian; fi ;;
        arch)   nvidia_arch ;;
        suse)   nvidia_suse ;;
    esac
}

# --- Fedora : modules signés Universal Blue (compatibles EAC v2) --------------
nvidia_fetch() {  # nvidia_fetch <image> <dossier>
    local image="$1" dir="$2" cid
    podman pull "$image"
    cid="$(podman create "$image" /bin/true)"
    mkdir -p "$dir/rpms" "$dir/kernel-rpms"
    podman cp "$cid:/rpms/." "$dir/rpms/"
    podman cp "$cid:/kernel-rpms/." "$dir/kernel-rpms/" || echo "Pas de kernel-rpms dans l'image."
    podman rm "$cid"
}

nvidia_verify_image() {  # nvidia_verify_image <image>
    local image="$1" digest
    digest="$(podman image inspect --format '{{.Digest}}' "$image")"
    cosign verify --key "$UBLUE_COSIGN_URL" "${image%:*}@${digest}"
}

enroll_ublue_key() {
    local der="$DATA_DIR/ublue.der" fp
    download "$UBLUE_KEY_URL" "$der" >>"$LOG_FILE" 2>&1
    fp="$(openssl x509 -inform DER -in "$der" -noout -fingerprint -sha256 | cut -d= -f2)"
    [[ $fp == "$UBLUE_KEY_SHA256" ]] || die "Empreinte de la clé Universal Blue inattendue : $fp. Arrêt par sécurité."
    if grep -qi 'already enrolled' <<<"$(sudo mokutil --test-key "$der" 2>&1 || true)"; then
        info "Clé Universal Blue déjà enrôlée."
    elif is_tty; then
        box "Choisissez un mot de passe TEMPORAIRE (clavier souvent en QWERTY au boot)." \
            "Au redémarrage : MOK Manager > Enroll MOK > Continue > Yes."
        sudo mokutil --import "$der" || die "Import de la clé MOK annulé."
        todo_add "Au reboot : MOK Manager > Enroll MOK (clé Universal Blue)"
    else
        todo_add "Lancer : sudo mokutil --import $der puis redémarrer"
    fi
}

nvidia_fedora_signed() {
    section "Pilotes Nvidia pré-signés Universal Blue (compatibles Fortnite / EAC v2)"
    box "Les modules signés proviennent des images OCI ghcr.io/ublue-os/akmods-nvidia-open." \
        "Pilote 'open' uniquement : GTX 16xx, RTX 20xx et plus récents." \
        "Le noyau peut être remplacé par celui qui correspond au module." \
        "Noyau et pilote seront verrouillés (versionlock) : relancez ce script" \
        "avec --nvidia pour les mettre à jour ensemble."
    confirm "Votre carte est-elle une GTX 16xx / RTX 20xx ou plus récente, et continuer ?" \
        "$([[ $NVIDIA_CHOICE == yes ]] && echo yes || echo no)" || { warn "Module Nvidia ignoré."; return 0; }

    local fed image work
    fed="$(rpm -E %fedora)"
    image="${UBLUE_NVIDIA_IMAGE:-ghcr.io/ublue-os/akmods-nvidia-open:main-${fed}}"
    mkdir -p "$CACHE_DIR" "$DATA_DIR"
    work="$(mktemp -d "$CACHE_DIR/nvidia.XXXXXX")"

    run_step "Outils (podman, cosign, versionlock)" sudo dnf install -y podman cosign dnf5-plugins
    run_step "Téléchargement de $image" nvidia_fetch "$image" "$work"
    if ! run_step "Vérification de la signature de l'image" nvidia_verify_image "$image"; then
        confirm "Signature NON vérifiée. Installer malgré tout (déconseillé) ?" no || die "Installation Nvidia interrompue."
    fi

    local kmod kver
    kmod="$(find "$work/rpms/kmods" -name 'kmod-nvidia*.rpm' ! -name '*debug*' | sort -V | tail -n1)"
    [[ -n $kmod ]] || die "Aucun kmod-nvidia dans l'image."
    kver="$(rpm -qpl "$kmod" 2>/dev/null | sed -nE 's#^(/usr)?/lib/modules/([^/]+)/.*#\2#p' | sort -u | head -n1)"
    [[ -n $kver ]] || die "Version du noyau introuvable dans $kmod."
    info "Module prévu pour le noyau $kver"

    local -a pkgs=("$kmod")
    local f name
    while IFS= read -r f; do pkgs+=("$f"); done < <(find "$work/rpms/nvidia" -name '*.rpm' \
        ! -name '*.src.rpm' ! -name '*debug*' ! -name '*devel*' 2>/dev/null | sort)
    if ! rpm -q "kernel-core-$kver" >/dev/null 2>&1; then
        local found=0
        while IFS= read -r f; do
            name="$(rpm -qp --qf '%{NAME}' "$f" 2>/dev/null)"
            case "$name" in
                kernel|kernel-core|kernel-modules|kernel-modules-core|kernel-modules-extra)
                    if [[ $f == *"$kver"* ]]; then pkgs+=("$f"); found=1; fi ;;
            esac
        done < <(find "$work/kernel-rpms" -name '*.rpm' | sort)
        ((found)) || pkgs+=("kernel-core-$kver" "kernel-modules-$kver" "kernel-$kver" "kernel-modules-extra-$kver")
    fi

    local boot_free
    boot_free="$(df --output=avail -m /boot | tail -n1 | tr -d ' ')"
    ((boot_free > 300)) || die "Espace insuffisant sur /boot (${boot_free} Mo). Supprimez un ancien noyau."

    # Dépôt négativo17 désactivé par défaut : utilisé seulement pour les dépendances.
    download "$NEGATIVO_REPO_URL" "$work/negativo.repo" >>"$LOG_FILE" 2>&1
    sed 's/^enabled=1/enabled=0/' "$work/negativo.repo" \
        | sudo tee /etc/yum.repos.d/ublue-fedora-nvidia.repo >/dev/null

    rpm -qa | sort >"$DATA_DIR/packages-before-nvidia-$(date +%Y%m%d%H%M%S).txt"

    # Lever nos anciens verrous avant mise à jour.
    local -a locked=()
    if [[ -s $DATA_DIR/locked-packages.txt ]]; then
        mapfile -t locked <"$DATA_DIR/locked-packages.txt"
        sudo dnf versionlock delete "${locked[@]}" >>"$LOG_FILE" 2>&1 || true
    fi

    local -a dnfi=(sudo dnf --enablerepo=fedora-nvidia --setopt=installonly_limit=0 install --allowerasing)
    box "Aperçu de la transaction : LISEZ la liste des paquets supprimés."
    "${dnfi[@]}" --assumeno "${pkgs[@]}" 2>&1 | tee -a "$LOG_FILE" || true
    if ! confirm "Appliquer cette transaction ?" "$([[ $NVIDIA_CHOICE == yes ]] && ! is_tty && echo yes || echo no)"; then
        if ((${#locked[@]})); then sudo dnf versionlock add "${locked[@]}" >>"$LOG_FILE" 2>&1 || true; fi
        warn "Pilotes inchangés."; return 0
    fi
    # La transaction remplace les pilotes RPM Fusion d'un seul bloc (rien n'est purgé avant).
    run_step "Installation du noyau et des pilotes signés" "${dnfi[@]}" -y "${pkgs[@]}"

    # Si un module homonyme compilé localement existait, dnf l'a conservé : on le remplace.
    if ! grep -qiE 'ublue|universal blue' <<<"$(nvidia_signer "$kver")"; then
        run_step "Réinstallation du module signé" sudo dnf --setopt=installonly_limit=0 reinstall -y "$kmod"
    fi
    grep -qiE 'ublue|universal blue' <<<"$(nvidia_signer "$kver")" \
        || die "Le module nvidia installé n'est pas signé par Universal Blue. Ne redémarrez pas avec Secure Boot."

    # Purge des sources de compilation locale (jamais nvidia-gpu-firmware).
    local -a old=()
    local p
    for p in akmod-nvidia akmod-nvidia-open xorg-x11-drv-nvidia-kmodsrc; do
        rpm -q "$p" >/dev/null 2>&1 && old+=("$p")
    done
    if ((${#old[@]})); then
        run_step "Purge des akmods Nvidia locaux" sudo dnf remove -y --no-autoremove "${old[@]}"
    fi
    if rpm -q akmods >/dev/null 2>&1 && [[ -z $(rpm -qa 'akmod-*') ]]; then
        run_step "Suppression d'akmods" sudo dnf remove -y --no-autoremove akmods
    fi

    if ! rpm -q nvidia-driver-libs.i686 >/dev/null 2>&1; then
        run_step "Bibliothèques Nvidia 32 bits (Steam)" sudo dnf --enablerepo=fedora-nvidia install -y \
            "nvidia-driver-libs-$(rpm -q --qf '%{VERSION}' nvidia-driver-libs).i686" \
            || warn "Bibliothèques 32 bits à installer manuellement (voir le log)."
    fi

    printf '%s\n' 'omit_drivers=""' 'force_drivers+=" nvidia nvidia_drm nvidia_modeset nvidia_uvm "' \
        | sudo tee /etc/dracut.conf.d/99-ublue-nvidia.conf >/dev/null
    run_step "Reconstruction de l'initramfs" sudo dracut --force --kver "$kver"
    run_step "Options de démarrage Nvidia" sudo grubby --update-kernel="/boot/vmlinuz-$kver" \
        --args="rd.driver.blacklist=nouveau,nova_core modprobe.blacklist=nouveau,nova_core nvidia-drm.modeset=1"
    run_step "Noyau $kver par défaut" sudo grubby --set-default "/boot/vmlinuz-$kver"

    locked=()
    for p in kernel kernel-core kernel-modules kernel-modules-core kernel-modules-extra kmod-nvidia \
             "kmod-nvidia-$kver" nvidia-driver nvidia-driver-libs nvidia-driver-cuda \
             nvidia-driver-cuda-libs nvidia-kmod-common nvidia-modprobe nvidia-settings; do
        rpm -q "$p" >/dev/null 2>&1 && locked+=("$p")
    done
    printf '%s\n' "${locked[@]}" >"$DATA_DIR/locked-packages.txt"
    run_step "Verrouillage noyau + pilote" sudo dnf versionlock add "${locked[@]}"
    rm -rf -- "$work"

    enroll_ublue_key
    secure_boot_report
    summary_add "Nvidia : pilote signé Universal Blue pour le noyau $kver (noyau verrouillé)"
    todo_add "Après reboot : vérifier 'nvidia-smi', puis activer Secure Boot dans l'UEFI"
}

# --- Fedora : RPM Fusion (akmods, suit les mises à jour, incompatible EAC v2) --
nvidia_fedora_rpmfusion() {
    section "Pilotes Nvidia RPM Fusion (akmods)"
    if [[ -s $DATA_DIR/locked-packages.txt ]] || grep -qiE 'ublue|universal blue' <<<"$(nvidia_signer "$(default_kver)")"; then
        warn "Les pilotes signés Universal Blue sont en place : on n'y touche pas."
        warn "Pour revenir à RPM Fusion : levez les verrous listés dans $DATA_DIR/locked-packages.txt (dnf versionlock delete), puis relancez."
        return 0
    fi
    box "Le module est compilé sur votre machine à chaque mise à jour du noyau." \
        "Avec Secure Boot, une clé locale doit être enrôlée (MOK) : ce pilote" \
        "fonctionne, mais il n'est PAS accepté par Easy Anti-Cheat v2 (Fortnite)."
    run_step "Outils akmods" sudo dnf install -y akmods mokutil
    if secure_boot_enabled; then
        # La clé doit exister AVANT la compilation pour que le module soit signé.
        run_step "Clé de signature locale (kmodgenca)" sudo kmodgenca -a
        local der=/etc/pki/akmods/certs/public_key.der
        if grep -qi 'already enrolled' <<<"$(sudo mokutil --test-key "$der" 2>&1 || true)"; then
            info "Clé akmods déjà enrôlée."
        elif is_tty; then
            box "Choisissez un mot de passe TEMPORAIRE pour enrôler la clé akmods." \
                "Au redémarrage : MOK Manager > Enroll MOK > Continue > Yes."
            sudo mokutil --import "$der" || warn "Import de la clé annulé : le module ne se chargera pas avec Secure Boot."
            todo_add "Au reboot : MOK Manager > Enroll MOK (clé akmods locale)"
        else
            todo_add "Lancer : sudo mokutil --import $der puis redémarrer"
        fi
    fi
    run_step "Pilote Nvidia (akmod-nvidia, CUDA, 32 bits)" \
        sudo dnf install -y akmod-nvidia xorg-x11-drv-nvidia-cuda xorg-x11-drv-nvidia-libs.i686
    local kver; kver="$(default_kver)"
    run_step "Compilation du module pour $kver (quelques minutes)" sudo akmods --force --kernels "$kver" \
        || warn "Compilation reportée : elle aura lieu au prochain démarrage."
    summary_add "Nvidia : pilote RPM Fusion (akmods), suit les mises à jour du noyau"
    todo_add "Après reboot : vérifier 'nvidia-smi'"
}

# --- Ubuntu : modules précompilés signés Canonical (compatibles EAC v2) -------
nvidia_ubuntu() {
    section "Pilotes Nvidia Ubuntu (précompilés, signés Canonical)"
    run_step "Outil ubuntu-drivers" pkg_install ubuntu-drivers-common
    run_step "Pilote recommandé (ubuntu-drivers install)" sudo ubuntu-drivers install
    local ver
    ver="$(dpkg-query -W -f='${Package}\n' 'nvidia-driver-*' 2>/dev/null | sed -nE 's/^nvidia-driver-([0-9]+).*/\1/p' | sort -n | tail -n1)"
    if [[ -n $ver ]]; then
        run_step "Bibliothèques Nvidia 32 bits (Steam)" pkg_install_optional "libnvidia-gl-$ver:i386"
    fi
    if [[ -n $(dpkg-query -W -f='${Package}\n' 'linux-modules-nvidia-*' 2>/dev/null) ]]; then
        summary_add "Nvidia : pilote ${ver:-?} précompilé, signé Canonical (compatible EAC v2)"
    else
        warn "Pilote installé via DKMS (signé localement) : incompatible avec EAC v2."
        summary_add "Nvidia : pilote ${ver:-?} via DKMS (incompatible EAC v2)"
        secure_boot_enabled && todo_add "Au reboot : MOK Manager > Enroll MOK (clé DKMS)"
    fi
    todo_add "Après reboot : vérifier 'nvidia-smi'"
}

# --- Debian : pilote non-free via DKMS (incompatible EAC v2) ------------------
nvidia_debian() {
    section "Pilotes Nvidia Debian (non-free, DKMS)"
    pkg_available nvidia-driver || die "Paquet nvidia-driver introuvable : ajoutez les composants 'contrib non-free' à vos sources APT, puis relancez."
    run_step "Pilote Nvidia (DKMS)" pkg_install linux-headers-amd64 nvidia-driver firmware-misc-nonfree
    run_step "Bibliothèques Nvidia 32 bits (Steam)" pkg_install_optional nvidia-driver-libs:i386
    if secure_boot_enabled; then
        todo_add "Secure Boot : sudo mokutil --import /var/lib/dkms/mok.pub puis redémarrer (MOK Manager > Enroll MOK)"
    fi
    summary_add "Nvidia : pilote Debian via DKMS (incompatible EAC v2)"
    todo_add "Après reboot : vérifier 'nvidia-smi'"
}

# --- Arch : nvidia-open (incompatible EAC v2 hors CachyOS) --------------------
nvidia_arch() {
    section "Pilotes Nvidia Arch (nvidia-open)"
    if [[ $DISTRO_ID == cachyos ]]; then
        warn "CachyOS gère ses pilotes (chwd) : utilisez l'outil CachyOS, pilotes inchangés."
        return 0
    fi
    local -a kernels=() pkgs=(nvidia-utils lib32-nvidia-utils nvidia-settings)
    local k
    for k in linux linux-lts linux-zen linux-hardened; do pacman -Q "$k" >/dev/null 2>&1 && kernels+=("$k"); done
    if [[ ${kernels[*]} == linux ]]; then
        pkgs+=(nvidia-open)
    else
        pkgs+=(nvidia-open-dkms)
        for k in "${kernels[@]}"; do pkgs+=("$k-headers"); done
    fi
    run_step "Pilote Nvidia (${pkgs[*]})" pkg_install "${pkgs[@]}"
    summary_add "Nvidia : nvidia-open (Arch, incompatible EAC v2)"
    todo_add "Après reboot : vérifier 'nvidia-smi'"
}

# --- openSUSE Tumbleweed : KMP signés (expérimental) --------------------------
suse_nvidia_repo() {
    grep -q 'download.nvidia.com' <<<"$(zypper lr -u 2>/dev/null)" && return 0
    sudo zypper --non-interactive addrepo --refresh "$SUSE_NVIDIA_REPO_URL" NVIDIA
    sudo zypper --non-interactive --gpg-auto-import-keys refresh
}
nvidia_suse() {
    section "Pilotes Nvidia openSUSE (KMP signés, expérimental)"
    [[ $DISTRO_ID == opensuse-tumbleweed || $DISTRO_ID == opensuse-slowroll ]] \
        || die "Pilote Nvidia automatisé seulement sur Tumbleweed/Slowroll. Voir https://en.opensuse.org/SDB:NVIDIA_drivers"
    run_step "Dépôt NVIDIA" suse_nvidia_repo
    run_step "Module noyau signé (G07)" pkg_install nvidia-open-driver-G07-signed-kmp-meta
    run_step "Pilote utilisateur (G07)" pkg_install_optional nvidia-video-G07 nvidia-video-G07-32bit nvidia-compute-utils-G07
    secure_boot_enabled && todo_add "Si un écran MOK apparaît au reboot : Enroll MOK"
    summary_add "Nvidia : pilote open G07 (openSUSE, expérimental)"
    todo_add "Après reboot : vérifier 'nvidia-smi'"
}

# ====================================================== EAC Linux v2 (Fortnite) ===
kernel_config_lsm() {  # valeur CONFIG_LSM du noyau courant, vide si introuvable
    local cfg="/boot/config-$(uname -r)"
    if [[ -r $cfg ]]; then sed -nE 's/^CONFIG_LSM="([^"]*)"/\1/p' "$cfg"
    elif [[ -r /proc/config.gz ]]; then zcat /proc/config.gz | sed -nE 's/^CONFIG_LSM="([^"]*)"/\1/p'
    fi
    return 0
}

# Écrit « lsm=… » si le BPF LSM n'est pas actif, rien sinon. Ne devine jamais une
# liste au hasard : une liste fausse peut désactiver SELinux ou AppArmor.
eac_lsm_arg() {
    local cur cfg list
    cur="$(cat /sys/kernel/security/lsm 2>/dev/null || true)"
    cfg="$(kernel_config_lsm)"
    if [[ -n $cur ]]; then
        [[ ,$cur, == *,bpf,* ]] && return 0
    elif [[ ,$cfg, == *,bpf,* ]] && ! grep -qE '(^| )lsm=' /proc/cmdline; then
        return 0   # securityfs illisible, mais bpf est dans la liste par défaut du noyau
    fi
    list="$cfg"
    [[ -z $list && $DISTRO_ID == ubuntu ]] && list="$EAC_LSM_FALLBACK"
    if [[ -z $list ]]; then
        echo "Liste des LSM indéterminable : ajoutez bpf à lsm= vous-même si 'cat /sys/kernel/security/lsm' ne le contient pas." >&2
        return 0
    fi
    [[ ,$list, == *,bpf,* ]] || list="$list,bpf"
    echo "lsm=$list"
}

eac_supported() {  # code 0 si la configuration automatique est possible ici
    case "$DISTRO_FAMILY" in
        fedora|debian) return 0 ;;
        *) return 1 ;;
    esac
}

eac_unsupported_help() {
    case "$DISTRO_FAMILY" in
        arch)
            if [[ $DISTRO_ID == cachyos ]]; then
                box "CachyOS fournit son propre outillage EAC v2 :" \
                    "  sudo eac-setup     puis     sudo eac-status" \
                    "Voir https://wiki.cachyos.org/configuration/easy_anti_cheat/"
            else
                box "Arch : le noyau n'est pas signé par une clé reconnue par Epic." \
                    "Fortnite (EAC v2) n'y fonctionne pas sans noyau signé spécifique (ex. CachyOS)."
            fi ;;
        suse)
            box "openSUSE : noyau signé par une clé reconnue, mais le chargeur varie (GRUB, systemd-boot)." \
                "Ajoutez à la ligne de commande du noyau : $EAC_KARGS" \
                "  (GRUB : GRUB_CMDLINE_LINUX_DEFAULT dans /etc/default/grub, puis grub2-mkconfig)" \
                "Ajoutez aussi lsm=…,bpf si 'cat /sys/kernel/security/lsm' ne contient pas bpf." ;;
    esac
}

eac_report() {
    local sb tpm iommu lock lsm kexec
    sb="$(mokutil --sb-state 2>/dev/null | head -n1 || true)"
    tpm="$(cat /sys/class/tpm/tpm0/tpm_version_major 2>/dev/null || true)"
    iommu="$(cat /sys/kernel/iommu_groups/*/type 2>/dev/null | sort -u | tr '\n' ' ' || true)"
    lock="$(cat /sys/kernel/security/lockdown 2>/dev/null || true)"
    lsm="$(cat /sys/kernel/security/lsm 2>/dev/null || true)"
    kexec="$(cat /proc/sys/kernel/kexec_load_disabled 2>/dev/null || true)"
    mark() { if "$@"; then echo "[OK]"; else echo "[!!]"; fi; }
    box "État Easy Anti-Cheat Linux v2 (système actuellement démarré)" "" \
        "$(mark grep -qi enabled <<<"$sb") Secure Boot : ${sb:-inconnu}" \
        "$(mark test "$tpm" = 2) TPM : ${tpm:+version }${tpm:-absent}" \
        "$(mark grep -qE 'DMA' <<<"$iommu") IOMMU (attendu DMA / DMA-FQ) : ${iommu:-inactif}" \
        "$(mark grep -q '\[integrity\]' <<<"$lock") Lockdown : ${lock:-inconnu}" \
        "$(mark grep -q 'bpf' <<<"$lsm") BPF LSM : ${lsm:-inconnu}" \
        "$(mark test "$kexec" = 1) kexec désactivé : ${kexec:-?}"
}

module_eac() {
    section "Options de démarrage pour Easy Anti-Cheat Linux v2 (Fortnite)"
    if ! eac_supported; then eac_unsupported_help; return 0; fi
    if ((IS_UBUNTU)) && [[ $DISTRO_ID == ubuntu ]] && ! ver_ge "$DISTRO_VER" 26.04; then
        warn "Epic annonce Fortnite sur Ubuntu 26.04 LTS et plus : versions antérieures non garanties."
    fi
    local lsm; lsm="$(eac_lsm_arg)"
    box "Ajoute à la ligne de commande du noyau : $EAC_KARGS${lsm:+ $lsm}" \
        "Effets : kernel lockdown (modules non signés refusés, hibernation bloquée)," \
        "IOMMU strict (le passthrough de périphériques aux VM peut en pâtir)." \
        "Annulation : ./$SCRIPT_NAME --eac-revert"
    confirm "Appliquer ces options ?" "$( ((WANT_EAC)) && echo yes || echo no)" || { warn "Options EAC ignorées."; return 0; }
    # Le lockdown refuse un module Nvidia signé localement : écran noir garanti.
    local signer
    if signer="$(modinfo -k "$(default_kver)" -F signer nvidia 2>/dev/null)" && ! signer_recognized "$signer" \
       && ! ubuntu_prebuilt_nvidia; then
        warn "Pilote Nvidia signé par « $signer » (non reconnu) : options EAC NON appliquées."
        warn "Installez d'abord un pilote signé reconnu (Fedora : --nvidia ; Ubuntu : ubuntu-drivers)."
        return 0
    fi
    mkdir -p "$DATA_DIR"
    case "$DISTRO_FAMILY" in
        fedora)
            run_step "grubby : options EAC v2" sudo grubby --update-kernel=ALL --args="$EAC_KARGS${lsm:+ $lsm}" ;;
        debian)
            if command -v kernelstub >/dev/null; then   # Pop!_OS (systemd-boot)
                run_step "kernelstub : options EAC v2" sudo kernelstub -a "$EAC_KARGS${lsm:+ $lsm}"
            else
                command -v update-grub >/dev/null || die "update-grub introuvable : ajoutez les options à la main."
                printf 'GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT %s"\n' "$EAC_KARGS${lsm:+ $lsm}" \
                    | sudo tee "$EAC_GRUB_CFG" >/dev/null
                run_step "update-grub : options EAC v2" sudo update-grub
            fi ;;
    esac
    if [[ -n $lsm ]]; then echo "$lsm" >"$DATA_DIR/eac-lsm"; else rm -f "$DATA_DIR/eac-lsm"; fi
    secure_boot_report
    [[ -c /dev/tpmrm0 ]] || warn "Aucun TPM détecté : activez TPM 2.0 (fTPM / PTT) dans l'UEFI."
    grep -q 'resume=' /proc/cmdline && warn "Hibernation configurée (resume=) : elle sera bloquée par le lockdown."
    summary_add "EAC v2 : options noyau appliquées (actives au prochain démarrage)"
    todo_add "UEFI : activer Secure Boot, TPM 2.0 et IOMMU (AMD-Vi / VT-d)"
    todo_add "Après reboot : ./$SCRIPT_NAME --check pour vérifier les prérequis EAC"
}

eac_revert() {
    local keys="" a lsm=""
    [[ -s $DATA_DIR/eac-lsm ]] && lsm="$(<"$DATA_DIR/eac-lsm")"
    case "$DISTRO_FAMILY" in
        fedora)
            for a in $EAC_KARGS ${lsm:+lsm}; do keys+="${a%%=*} "; done
            run_step "Retrait des options EAC v2" sudo grubby --update-kernel=ALL --remove-args="${keys% }" ;;
        debian)
            if command -v kernelstub >/dev/null; then
                run_step "Retrait des options EAC v2" sudo kernelstub -d "$EAC_KARGS${lsm:+ $lsm}"
            else
                sudo rm -f "$EAC_GRUB_CFG"
                run_step "update-grub" sudo update-grub
            fi ;;
        *) die "Retrait automatique non géré sur cette distribution." ;;
    esac
    rm -f "$DATA_DIR/eac-lsm"
}

# ====================================================== Module Steam / GE-Proton ===
steam_install() {
    case "$DISTRO_FAMILY" in
        fedora|suse) pkg_install steam ;;
        arch)
            # Sans fournisseur Vulkan 32 bits déjà installé, --noconfirm en choisirait un au hasard.
            local vk
            case "${GPU_VENDOR:-$(gpu_default)}" in
                nvidia) vk=lib32-nvidia-utils ;; intel) vk=lib32-vulkan-intel ;; *) vk=lib32-vulkan-radeon ;;
            esac
            pkg_install "$vk" steam ;;
        debian)
            if pkg_installed steam-launcher || pkg_installed steam-installer; then echo "Steam déjà installé."; return 0; fi
            # Paquet officiel Valve : évite d'activer multiverse/contrib.
            local deb="$CACHE_DIR/steam_latest.deb"
            mkdir -p "$CACHE_DIR"
            download "$STEAM_DEB_URL" "$deb"
            sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "$deb"
            sudo apt-get update
            pkg_install_optional steam-libs-amd64 steam-libs-i386:i386
            rm -f "$deb" ;;
    esac
}

ge_install() {
    local json tag name url sum_url tmp dest top
    dest="$(steam_root)/compatibilitytools.d"
    mkdir -p "$dest" "$CACHE_DIR" "$DATA_DIR"
    json="$(curl -fsSL --retry 3 -H 'Accept: application/vnd.github+json' "$GE_API")"
    tag="$(jq -r '.tag_name' <<<"$json")"
    [[ $tag == GE-Proton* ]] || { echo "Réponse API GitHub inattendue"; return 1; }
    if [[ -f $DATA_DIR/ge-tag && $(<"$DATA_DIR/ge-tag") == "$tag" && -f $DATA_DIR/ge-dir \
          && -x $dest/$(<"$DATA_DIR/ge-dir")/proton ]]; then
        echo "$tag déjà installé."; return 0
    fi
    name="$(jq -r '[.assets[].name | select(endswith(".tar.gz")) | select(test("aarch64|arm64")|not)][0] // empty' <<<"$json")"
    [[ -n $name ]] || { echo "Archive x86_64 introuvable pour $tag"; return 1; }
    url="$(jq -r --arg n "$name" '.assets[] | select(.name==$n) | .browser_download_url' <<<"$json")"
    sum_url="$(jq -r --arg n "${name%.tar.gz}.sha512sum" '.assets[] | select(.name==$n) | .browser_download_url' <<<"$json")"
    [[ -n $sum_url ]] || { echo "Somme de contrôle absente : abandon."; return 1; }
    tmp="$(mktemp -d "$CACHE_DIR/ge.XXXXXX")"
    download "$url" "$tmp/$name"
    download "$sum_url" "$tmp/sum"
    (cd "$tmp" && sha512sum -c sum)
    mkdir "$tmp/x"
    tar -xzf "$tmp/$name" -C "$tmp/x"
    top="$(find "$tmp/x" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | head -n1)"
    [[ -n $top && -x $tmp/x/$top/proton ]] || { echo "Archive GE-Proton invalide"; return 1; }
    if [[ ! -d $dest/$top ]]; then mv "$tmp/x/$top" "$dest/"; fi
    echo "$tag" >"$DATA_DIR/ge-tag"
    echo "$top" >"$DATA_DIR/ge-dir"
    rm -rf -- "$tmp"
}

# Nom interne de l'outil de compatibilité (celui attendu par CompatToolMapping).
ge_tool_name() {
    [[ -f $DATA_DIR/ge-dir ]] || return 0
    local dir vdf_file name=""
    dir="$(<"$DATA_DIR/ge-dir")"
    vdf_file="$(steam_root)/compatibilitytools.d/$dir/compatibilitytool.vdf"
    if [[ -f $vdf_file ]]; then
        name="$(awk '/"compat_tools"/{f=1;next} f && /^[[:space:]]*"[^"]+"/{split($0,a,"\""); print a[2]; exit}' "$vdf_file")"
    fi
    echo "${name:-$dir}"
}

module_steam() {
    section "Steam$( ((WANT_GE)) && echo ' et GE-Proton')"
    run_step "Installation de Steam" steam_install
    summary_add "Steam : installé"
    if ((WANT_GE)); then
        run_step "Dernière version stable de GE-Proton" ge_install
        summary_add "GE-Proton : $(cat "$DATA_DIR/ge-tag" 2>/dev/null || echo '?')"
    fi
    box "Dans Steam, installez 'Proton BattlEye Runtime' (steam://install/1161040)" \
        "et 'Proton EasyAntiCheat Runtime' (steam://install/1826330)."
    todo_add "Steam : installer Proton BattlEye Runtime (steam://install/1161040) et EasyAntiCheat Runtime (steam://install/1826330)"
}

# ============================================== Module Rockstar / Ubisoft ===
write_shortcut_tool() {
    mkdir -p "$DATA_DIR"
    cat >"$DATA_DIR/steam_shortcuts.py" <<'PYEOF'
#!/usr/bin/env python3
"""Gère les raccourcis non-Steam.
Usage : add <racine_steam> <dossier_launchers> <outil|""> [rockstar] [ubisoft]
        switch <racine_steam> <dossier_launchers>"""
import os
import shutil
import sys
import time
import zlib
from pathlib import Path

import vdf

APPS = {
    "rockstar": ("Rockstar Games Launcher", "Rockstar-Games-Launcher.exe",
                 "pfx/drive_c/Program Files/Rockstar Games/Launcher/Launcher.exe"),
    "ubisoft": ("Ubisoft Connect", "UbisoftConnectInstaller.exe",
                "pfx/drive_c/Program Files (x86)/Ubisoft/Ubisoft Game Launcher/UbisoftConnect.exe"),
}


def ci(d, key):
    """Clé existante sans tenir compte de la casse (Steam varie : Valve/valve)."""
    return next((k for k in d if k.lower() == key.lower()), key)


def child(d, key):
    return d.setdefault(ci(d, key), {})


def save(path, data, binary):
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        shutil.copy2(path, f"{path}.bak-{time.strftime('%Y%m%d%H%M%S')}")
    tmp = path.with_name(path.name + ".tmp")
    if binary:
        tmp.write_bytes(vdf.binary_dumps(data))
    else:
        tmp.write_text(vdf.dumps(data, pretty=True), encoding="utf-8")
    os.replace(tmp, path)


def load_shortcuts(path):
    if path.exists() and path.stat().st_size:
        return vdf.binary_loads(path.read_bytes())
    return {"shortcuts": {}}


def find(entries, name):
    for entry in entries.values():
        if entry.get(ci(entry, "AppName")) == name:
            return entry
    return None


def new_appid(exe, name):
    value = zlib.crc32((exe + name).encode()) | 0x80000000
    return value - 2**32  # entier signé 32 bits pour le format binaire


def add(entries, launchers, keys):
    appids, changed = [], False
    for key in keys:
        name, installer, _ = APPS[key]
        entry = find(entries, name)
        if entry is None:
            exe = f'"{launchers / installer}"'
            index = max((int(k) for k in entries), default=-1) + 1
            entry = {"appid": new_appid(exe, name), "AppName": name, "Exe": exe,
                     "StartDir": f'"{launchers}/"', "icon": "", "ShortcutPath": "",
                     "LaunchOptions": "", "IsHidden": 0, "AllowDesktopConfig": 1,
                     "AllowOverlay": 1, "OpenVR": 0, "Devkit": 0, "DevkitGameID": "",
                     "DevkitOverrideAppID": 0, "LastPlayTime": 0, "FlatpakAppID": "",
                     "tags": {}}
            entries[str(index)] = entry
            changed = True
            print(f"Ajouté : {name}")
        else:
            print(f"Déjà présent : {name}")
        appids.append(str(entry.get(ci(entry, "appid"), 0) & 0xFFFFFFFF))
    return appids, changed


def switch(entries, root):
    changed = False
    compat = root / "steamapps" / "compatdata"
    for name, _, relative in APPS.values():
        entry = find(entries, name)
        if entry is None:
            continue
        own = str(entry.get(ci(entry, "appid"), 0) & 0xFFFFFFFF)
        # Seul le préfixe du raccourci est utilisé : changer la cible conserve l'appid.
        target = compat / own / relative
        if not target.is_file():
            others = [str(p) for p in compat.glob(f"*/{relative}")]
            print(f"{name} : pas encore installé dans le préfixe {own}.")
            for other in others:
                print(f"  trouvé ailleurs (non utilisé) : {other}")
            continue
        exe = f'"{target}"'
        if entry.get(ci(entry, "Exe")) != exe:
            entry[ci(entry, "Exe")] = exe
            entry[ci(entry, "StartDir")] = f'"{target.parent}/"'
            changed = True
            print(f"{name} : cible mise à jour -> {target}")
        else:
            print(f"{name} : déjà à jour.")
    return changed


def map_compat(root, appids, tool):
    path = root / "config" / "config.vdf"
    if not path.exists():
        print("config.vdf absent : choisissez GE-Proton manuellement.")
        return
    data = vdf.loads(path.read_text(encoding="utf-8", errors="surrogateescape"))
    node = data
    for key in ("InstallConfigStore", "Software", "Valve", "Steam", "CompatToolMapping"):
        node = child(node, key)
    changed = False
    for appid in appids:
        wanted = {"name": tool, "config": "", "priority": "250"}
        current = node.get(appid)
        # Un choix fait à la main (autre Proton) est respecté.
        if current is None or (current.get("name", "").startswith("GE-Proton") and current != wanted):
            node[appid] = wanted
            changed = True
    if changed:
        save(path, data, binary=False)
        print(f"Outil de compatibilité : {tool}")


def main():
    action, root, launchers = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
    tool = sys.argv[4] if len(sys.argv) > 4 else ""
    # Sans liste explicite : les deux launchers (comportement historique).
    keys = [k for k in sys.argv[5:] if k in APPS] or list(APPS)
    users = [p for p in (root / "userdata").glob("*/config")
             if p.parent.name.isdigit() and p.parent.name != "0"]
    if not users:
        sys.exit("Aucun profil Steam : lancez Steam et connectez-vous d'abord.")
    appids = []
    for config in users:
        path = config / "shortcuts.vdf"
        data = load_shortcuts(path)
        entries = child(data, "shortcuts")
        if action == "add":
            ids, changed = add(entries, launchers, keys)
            appids += ids
        elif action == "switch":
            changed = switch(entries, root)
        else:
            sys.exit(f"Action inconnue : {action}")
        if changed:
            save(path, data, binary=True)
    if action == "add" and tool:
        map_compat(root, sorted(set(appids)), tool)


if __name__ == "__main__":
    main()
PYEOF
}

setup_venv() {
    [[ -x $DATA_DIR/venv/bin/python ]] || python3 -m venv "$DATA_DIR/venv"
    "$DATA_DIR/venv/bin/python" -c 'import vdf' 2>/dev/null || "$DATA_DIR/venv/bin/pip" install vdf
}

fetch_installer() {  # fetch_installer <url> <fichier>
    if has_magic "$2" MZ; then echo "Déjà présent : $2"; return 0; fi
    download "$1" "$2"
    has_magic "$2" MZ || { echo "Le fichier reçu n'est pas un exécutable Windows."; rm -f "$2"; return 1; }
}

write_companion() {
    local out="$LAUNCHERS_DIR/switch-to-installed.sh"
    mkdir -p "$LAUNCHERS_DIR"
    {
        echo '#!/usr/bin/env bash'
        echo 'set -euo pipefail'
        printf 'DATA_DIR=%q\nLAUNCHERS_DIR=%q\nSTEAM_ROOT=%q\n' "$DATA_DIR" "$LAUNCHERS_DIR" "$(steam_root)"
        cat <<'EOF'
say() { if command -v gum >/dev/null; then gum style --foreground "#16ac77" -- "$*"; else echo "$*"; fi; }
ask() {
    if command -v gum >/dev/null; then gum confirm "$1"
    else read -r -p "$1 [o/N] " r; [[ ${r,,} == o* ]]; fi
}
((EUID != 0)) || { echo "Ne pas lancer en root." >&2; exit 1; }
say "Bascule des raccourcis Steam vers les launchers installés"
if pgrep -x steam >/dev/null; then
    ask "Fermer Steam (obligatoire) ?" || exit 1
    steam -shutdown >/dev/null 2>&1 || true
    for _ in {1..30}; do pgrep -x steam >/dev/null || break; sleep 1; done
    ! pgrep -x steam >/dev/null || { echo "Steam tourne toujours." >&2; exit 1; }
fi
"$DATA_DIR/venv/bin/python" "$DATA_DIR/steam_shortcuts.py" switch "$STEAM_ROOT" "$LAUNCHERS_DIR"
say "Terminé. Relancez Steam."
EOF
    } >"$out"
    chmod +x "$out"
}

gta_hosts() {
    if grep -qE "^[[:space:]]*0\.0\.0\.0[[:space:]]+${GTA_HOST//./\\.}([[:space:]]|$)" "$HOSTS_FILE"; then
        info "$GTA_HOST déjà présent dans $HOSTS_FILE."
        return 0
    fi
    [[ -e $HOSTS_FILE.fgs-backup ]] || sudo cp "$HOSTS_FILE" "$HOSTS_FILE.fgs-backup"
    # Le saut de ligne initial protège un fichier sans retour à la ligne final.
    printf '\n0.0.0.0 %s # fedora-gaming-setup\n' "$GTA_HOST" | sudo tee -a "$HOSTS_FILE" >/dev/null
    info "Entrée ajoutée à $HOSTS_FILE."
}

module_launchers() {
    local -a keys=() names=()
    ((WANT_ROCKSTAR)) && { keys+=(rockstar); names+=("Rockstar Games Launcher"); }
    ((WANT_UBISOFT)) && { keys+=(ubisoft); names+=("Ubisoft Connect"); }
    section "Launchers dans Steam : ${names[*]}"
    ((WANT_ROCKSTAR)) && run_step "Installateur Rockstar" fetch_installer "$ROCKSTAR_URL" "$LAUNCHERS_DIR/Rockstar-Games-Launcher.exe"
    ((WANT_UBISOFT)) && run_step "Installateur Ubisoft Connect" fetch_installer "$UBISOFT_URL" "$LAUNCHERS_DIR/UbisoftConnectInstaller.exe"
    write_shortcut_tool
    run_step "Environnement Python (vdf)" setup_venv
    write_companion
    summary_add "Installateurs et script compagnon : $LAUNCHERS_DIR"

    if ((WANT_ROCKSTAR)); then
        box "GTA V : le mode histoire fonctionne ; GTA Online reste BLOQUÉ sous Linux" \
            "car Rockstar n'a pas activé BattlEye pour Proton."
        if ((WANT_GTA_HOSTS)); then
            gta_hosts
            summary_add "hosts : télémétrie Rockstar bloquée (ne débloque pas GTA Online)"
        fi
    fi

    if ! has_userdata && is_tty && command -v steam >/dev/null; then
        if confirm "Aucun profil Steam. Lancer Steam maintenant pour vous connecter ?" yes; then
            nohup steam >>"$LOG_FILE" 2>&1 &
            box "Connectez-vous à Steam, attendez la bibliothèque, puis revenez ici."
            while ! has_userdata; do confirm "Profil créé, vérifier à nouveau ?" yes || break; done
        fi
    fi
    if has_userdata && close_steam; then
        local tool; tool="$(ge_tool_name)"
        run_step "Injection des raccourcis non-Steam" "$DATA_DIR/venv/bin/python" \
            "$DATA_DIR/steam_shortcuts.py" add "$(steam_root)" "$LAUNCHERS_DIR" "$tool" "${keys[@]}"
        [[ -n $tool ]] || warn "GE-Proton absent : choisissez un Proton pour ces raccourcis dans Steam."
        summary_add "Raccourcis ajoutés à Steam : ${names[*]}"
        todo_add "Steam : lancer une fois chaque installateur, puis quitter le launcher"
        todo_add "Exécuter : $LAUNCHERS_DIR/switch-to-installed.sh"
    else
        warn "Raccourcis non injectés (profil Steam absent ou Steam ouvert)."
        local flags=""
        ((WANT_ROCKSTAR)) && flags+=" --rockstar"
        ((WANT_UBISOFT)) && flags+=" --ubisoft"
        todo_add "Se connecter à Steam, le quitter, puis relancer : ./$SCRIPT_NAME$flags"
    fi
}

# ======================================================= Module Epic Games ===
make_icon() {  # icône neutre de secours (carré uni), sans dépendance
    python3 - "$1" <<'PYEOF'
import struct, sys, zlib
size = 128
row = b"\x00" + bytes((22, 172, 119)) * size
def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
       + chunk(b"IDAT", zlib.compress(row * size)) + chunk(b"IEND", b""))
open(sys.argv[1], "wb").write(png)
PYEOF
}

epic_install_deb() {
    local deb="$CACHE_DIR/EpicGamesLauncher-x86_64.deb" pkg=""
    [[ -s $DATA_DIR/epic-deb-pkg ]] && pkg="$(<"$DATA_DIR/epic-deb-pkg")"
    if [[ -n $pkg ]] && pkg_installed "$pkg"; then echo "Epic Games Launcher déjà installé ($pkg)."; return 0; fi
    mkdir -p "$CACHE_DIR" "$DATA_DIR"
    download "$EPIC_DEB_URL" "$deb"
    pkg="$(dpkg-deb -f "$deb" Package)"
    [[ -n $pkg ]] || { echo "Paquet .deb Epic invalide"; return 1; }
    sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "$deb"
    echo "$pkg" >"$DATA_DIR/epic-deb-pkg"
    rm -f "$deb"
}

epic_install_appimage() {
    local app="$HOME/.local/bin/EpicGamesLauncher.AppImage"
    local icon="$HOME/.local/share/icons/epic-games-launcher.png"
    local apps="$HOME/.local/share/applications"
    local tmp src="" wmclass="" flags="" icon_value="applications-games"
    if [[ ! -f $app || $(head -c 4 "$app" | tail -c 3) != ELF ]]; then
        download "$EPIC_APPIMAGE_URL" "$app"
    fi
    [[ $(head -c 4 "$app" | tail -c 3) == ELF ]] || { echo "AppImage invalide"; rm -f "$app"; return 1; }
    chmod +x "$app"
    mkdir -p "$apps" "$(dirname "$icon")" "$CACHE_DIR"
    # L'icône et la classe de fenêtre sont lues dans l'AppImage officielle.
    tmp="$(mktemp -d "$CACHE_DIR/epic.XXXXXX")"
    if (cd "$tmp" && "$app" --appimage-extract >/dev/null); then
        src="$(find "$tmp/squashfs-root" -maxdepth 1 -name '*.desktop' | head -n1)"
        if [[ -n $src ]]; then
            wmclass="$(sed -n 's/^StartupWMClass=//p' "$src" | head -n1)"
            if grep -q '^Exec=.*--no-sandbox' "$src"; then flags="--no-sandbox"; fi
        fi
        local png
        png="$(find "$tmp/squashfs-root" -name '*.png' -printf '%s %p\n' \
               | grep -iE 'epic|launcher' | sort -rn | sed -n '1s/^[0-9]* //p' || true)"
        [[ -z $png && -e $tmp/squashfs-root/.DirIcon ]] && png="$tmp/squashfs-root/.DirIcon"
        if [[ -n $png ]] && [[ $(head -c 4 "$png" | tail -c 3) == PNG ]]; then cp -L "$png" "$icon"; fi
    fi
    rm -rf -- "$tmp"
    [[ -f $icon ]] || make_icon "$icon"
    [[ -f $icon ]] && icon_value="$icon"
    # --no-sandbox affaiblit la sécurité : seulement si Epic le demande ou si vous le forcez.
    [[ ${EPIC_NO_SANDBOX:-0} == 1 ]] && flags="--no-sandbox"
    cat >"$apps/epic-games-launcher.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Epic Games Launcher
Comment=Client officiel Epic Games (Preview)
Exec="$app"${flags:+ $flags} %U
Icon=$icon_value
Terminal=false
Categories=Game;
StartupNotify=true
StartupWMClass=${wmclass:-EpicGamesLauncher}
EOF
    update-desktop-database "$apps" 2>/dev/null || true
}

module_epic() {
    section "Epic Games Launcher natif (Preview)"
    if [[ $DISTRO_FAMILY == debian ]]; then
        run_step "Paquet .deb officiel Epic" epic_install_deb
        summary_add "Epic Games Launcher : paquet .deb officiel"
    else
        run_step "AppImage officielle, icône et lanceur" epic_install_appimage
        summary_add "Epic Games Launcher : ~/.local/bin/EpicGamesLauncher.AppImage"
    fi
    if ((WANT_FORTNITE)); then
        todo_add "Fortnite : dans l'Epic Games Launcher, installer Fortnite puis accepter le service Easy Anti-Cheat"
    fi
}

# ====================================================================== CLI ===
usage() {
    cat <<EOF
$SCRIPT_NAME $SCRIPT_VERSION

Usage : ./$SCRIPT_NAME [options]   (sans option : assistant interactif par questions)

  --all              Steam, GE-Proton, Rockstar, Ubisoft, Epic, GameMode/MangoHud
                     et pilotes graphiques (Nvidia après confirmation)
  --fortnite         Epic Games Launcher + options EAC v2 (+ pilote Nvidia signé)
  --gpu=<marque>     nvidia | amd | intel : installer les pilotes de cette carte
  --nvidia           Pilotes Nvidia (Fedora : signés Universal Blue par défaut)
  --nvidia-driver=<t> Fedora : signed (Universal Blue, compatible EAC) | rpmfusion
  --no-nvidia        Exclure Nvidia
  --base             Dépôts et dépendances seulement
  --perf             GameMode et MangoHud
  --steam            Steam et GE-Proton
  --launchers        Rockstar et Ubisoft Connect dans Steam
  --rockstar         Rockstar Games Launcher dans Steam
  --ubisoft          Ubisoft Connect dans Steam
  --epic             Epic Games Launcher
  --eac              Options noyau Easy Anti-Cheat v2 (non inclus dans --all)
  --eac-revert       Retirer ces options
  --check            Afficher l'état des prérequis EAC v2 et quitter
  --no-gta-hosts     Ne pas modifier /etc/hosts (avec Rockstar)
  -h, --help         Cette aide

Distributions : Fedora 43+, Ubuntu 22.04+, Debian 12+, Arch, openSUSE Tumbleweed.
Variables : UBLUE_NVIDIA_IMAGE=<image OCI>  EPIC_NO_SANDBOX=1
Journal   : $LOG_FILE
EOF
}

parse_args() {
    while (($#)); do
        case "$1" in
            --all) CLI_MODE=1; WANT_STEAM=1 WANT_GE=1 WANT_ROCKSTAR=1 WANT_UBISOFT=1 WANT_EPIC=1 WANT_PERF=1
                   WANT_GPU_DRIVER=1 ;;
            --fortnite) CLI_MODE=1; WANT_FORTNITE=1 WANT_EPIC=1 WANT_EAC=1 ;;
            --gpu=*) CLI_MODE=1; WANT_GPU_DRIVER=1; GPU_VENDOR="${1#--gpu=}"
                     [[ $GPU_VENDOR =~ ^(nvidia|amd|intel)$ ]] || { usage >&2; exit 2; } ;;
            --nvidia) CLI_MODE=1; NVIDIA_CHOICE=yes WANT_GPU_DRIVER=1 GPU_VENDOR=nvidia ;;
            --nvidia-driver=*) NVIDIA_MODE="${1#--nvidia-driver=}"
                     [[ $NVIDIA_MODE =~ ^(signed|rpmfusion)$ ]] || { usage >&2; exit 2; } ;;
            --no-nvidia) NVIDIA_CHOICE=no ;;
            --base) CLI_MODE=1 ;;
            --perf) CLI_MODE=1; WANT_PERF=1 ;;
            --steam) CLI_MODE=1; WANT_STEAM=1 WANT_GE=1 ;;
            --launchers) CLI_MODE=1; WANT_ROCKSTAR=1 WANT_UBISOFT=1 ;;
            --rockstar) CLI_MODE=1; WANT_ROCKSTAR=1 ;;
            --ubisoft) CLI_MODE=1; WANT_UBISOFT=1 ;;
            --epic) CLI_MODE=1; WANT_EPIC=1 ;;
            --eac) CLI_MODE=1; WANT_EAC=1 ;;
            --eac-revert) CLI_MODE=1; WANT_EAC_REVERT=1 ;;
            --check) WANT_CHECK=1 ;;
            --no-gta-hosts) WANT_GTA_HOSTS=0 ;;
            -h|--help) usage; exit 0 ;;
            *) usage >&2; echo "Option inconnue : $1" >&2; exit 2 ;;
        esac
        shift
    done
}

# Complète les choix en mode options (CLI).
resolve_cli() {
    WANT_PERF=1   # comportement historique : GameMode/MangoHud toujours installés en mode options
    if ((WANT_GPU_DRIVER)) && [[ -z $GPU_VENDOR ]]; then GPU_VENDOR="$(gpu_default)"; fi
    # --fortnite avec une carte Nvidia : il faut un pilote signé reconnu.
    if ((WANT_FORTNITE)) && gpu_has_nvidia && [[ $NVIDIA_CHOICE != no ]]; then
        WANT_GPU_DRIVER=1 GPU_VENDOR=nvidia
    fi
    if [[ $GPU_VENDOR == nvidia && $DISTRO_FAMILY == fedora && -z $NVIDIA_MODE ]]; then NVIDIA_MODE=signed; fi
    if [[ $GPU_VENDOR == nvidia && $NVIDIA_CHOICE == no ]]; then WANT_GPU_DRIVER=0; fi
    return 0
}

yn() { if confirm "$1" "$2"; then echo 1; else echo 0; fi; }

wizard() {
    local label def
    section "Quelques questions pour personnaliser l'installation"
    box "Distribution : $DISTRO_NAME" \
        "Carte(s) graphique(s) détectée(s) : ${GPU_FOUND[*]:-aucune}" \
        "Répondez simplement : rien n'est installé avant le récapitulatif final."

    # 1. Carte graphique
    case "$(gpu_default)" in nvidia) def="NVIDIA" ;; intel) def="Intel" ;; *) def="AMD" ;; esac
    label="$(choose_one "Quelle carte graphique utilisez-vous pour jouer ?" "$def" "NVIDIA" "AMD" "Intel")"
    GPU_VENDOR="${label,,}"

    # 2. Fortnite / EAC v2
    box "Fortnite (bêta Linux) utilise Easy Anti-Cheat Linux v2. Il exige :" \
        "Secure Boot, TPM 2.0, IOMMU, un noyau et des pilotes signés par une clé" \
        "reconnue par Epic, et des options de démarrage (kernel lockdown)."
    if eac_supported; then
        WANT_FORTNITE="$(yn "Voulez-vous jouer à Fortnite (ou à d'autres jeux EAC v2) ?" no)"
    else
        eac_unsupported_help
        WANT_FORTNITE=0
    fi
    WANT_EAC=$WANT_FORTNITE

    # 3. Pilotes
    if [[ $GPU_VENDOR == nvidia ]]; then
        case "$DISTRO_FAMILY" in
            fedora)
                if ((WANT_FORTNITE)); then
                    box "Fortnite + Nvidia sur Fedora : il faut les modules signés Universal Blue." \
                        "Le noyau et le pilote seront verrouillés ensemble (mises à jour via --nvidia)."
                    WANT_GPU_DRIVER="$(yn "Installer les pilotes Nvidia signés Universal Blue ?" yes)"
                    NVIDIA_MODE=signed
                else
                    label="$(choose_one "Quel pilote Nvidia ?" "RPM Fusion (recommandé)" \
                        "RPM Fusion (recommandé)" "Universal Blue signé (compatible Fortnite)" "Ne pas toucher aux pilotes")"
                    case "$label" in
                        RPM*) WANT_GPU_DRIVER=1 NVIDIA_MODE=rpmfusion ;;
                        Universal*) WANT_GPU_DRIVER=1 NVIDIA_MODE=signed ;;
                        *) WANT_GPU_DRIVER=0 ;;
                    esac
                fi ;;
            *)
                WANT_GPU_DRIVER="$(yn "Installer le pilote Nvidia de votre distribution ?" yes)"
                if ((WANT_FORTNITE)) && ! ((IS_UBUNTU)); then
                    warn "Sur cette distribution, le pilote Nvidia n'est pas signé par une clé reconnue : Fortnite refusera de démarrer."
                fi ;;
        esac
        ((WANT_GPU_DRIVER)) && NVIDIA_CHOICE=yes
    else
        WANT_GPU_DRIVER="$(yn "Installer les pilotes Mesa / Vulkan 32 et 64 bits pour $label ?" yes)"
    fi

    # 4. Outils
    WANT_PERF="$(yn "Installer GameMode et MangoHud (performances, overlay FPS) ?" yes)"

    # 5. Steam et ses launchers
    WANT_STEAM="$(yn "Installer Steam ?" yes)"
    if ((WANT_STEAM)); then
        WANT_GE="$(yn "Installer la dernière version de GE-Proton (Proton communautaire) ?" yes)"
        WANT_UBISOFT="$(yn "Ajouter Ubisoft Connect dans Steam ?" no)"
        WANT_ROCKSTAR="$(yn "Ajouter le Rockstar Games Launcher dans Steam ?" no)"
        if ((WANT_ROCKSTAR)); then
            WANT_GTA_HOSTS="$(yn "Bloquer la télémétrie Rockstar dans /etc/hosts (ne débloque pas GTA Online) ?" no)"
        fi
    fi

    # 6. Epic
    WANT_EPIC="$(yn "Installer l'Epic Games Launcher (natif Linux) ?" "$( ((WANT_FORTNITE)) && echo yes || echo no)")"
    if ((WANT_FORTNITE && ! WANT_EPIC)); then
        warn "Fortnite s'installe uniquement depuis l'Epic Games Launcher : pensez à l'installer."
    fi

    # 7. Récapitulatif
    local -a recap=("Récapitulatif de vos choix :" "")
    recap+=("Distribution        : $DISTRO_NAME")
    if ((WANT_GPU_DRIVER)); then
        if [[ $GPU_VENDOR == nvidia ]]; then
            recap+=("Pilotes graphiques  : Nvidia${NVIDIA_MODE:+ ($NVIDIA_MODE)}")
        else
            recap+=("Pilotes graphiques  : ${GPU_VENDOR^^} (Mesa / Vulkan)")
        fi
    else
        recap+=("Pilotes graphiques  : inchangés")
    fi
    recap+=("GameMode / MangoHud : $( ((WANT_PERF)) && echo oui || echo non)")
    recap+=("Steam               : $( ((WANT_STEAM)) && echo oui || echo non)$( ((WANT_GE)) && echo ' + GE-Proton')")
    ((WANT_UBISOFT)) && recap+=("Ubisoft Connect     : dans Steam")
    ((WANT_ROCKSTAR)) && recap+=("Rockstar Launcher   : dans Steam$( ((WANT_GTA_HOSTS)) && echo ' (+ /etc/hosts)')")
    recap+=("Epic Games Launcher : $( ((WANT_EPIC)) && echo oui || echo non)")
    recap+=("Fortnite (EAC v2)   : $( ((WANT_EAC)) && echo 'oui, options noyau' || echo non)")
    [[ $DISTRO_FAMILY == arch ]] && recap+=("" "Arch : le système sera entièrement mis à jour (pacman -Syu).")
    box "${recap[@]}"
    confirm "Lancer l'installation ?" yes || die "Annulé : rien n'a été modifié."
}

main() {
    parse_args "$@"
    [[ -t 0 && -t 1 ]] && INTERACTIVE=1
    setup_log
    set_err_trap
    trap cleanup EXIT
    trap 'exit 130' INT TERM
    preflight
    detect_gpus

    if ((WANT_CHECK)); then eac_report; secure_boot_report; return 0; fi
    if ((!CLI_MODE)) && ! is_tty; then
        die "Pas de terminal interactif : utilisez les options (voir --help)."
    fi

    start_sudo
    install_gum

    box "FEDORA GAME FORGE  v$SCRIPT_VERSION" "" \
        "Pilotes · Steam + GE-Proton · Epic · Ubisoft · Rockstar · Fortnite (EAC v2)" \
        "Système : $DISTRO_NAME" "Journal : $LOG_FILE"

    if ((WANT_EAC_REVERT)); then eac_revert; info "Redémarrez pour appliquer."; return 0; fi
    if ((CLI_MODE)); then resolve_cli; else wizard; fi

    # Les dépendances de base sont nécessaires à tous les autres modules : un échec arrête tout.
    module_base
    ((WANT_GPU_DRIVER)) && run_module "pilotes graphiques" module_gpu
    ((WANT_STEAM)) && run_module "Steam" module_steam
    ((WANT_ROCKSTAR || WANT_UBISOFT)) && run_module "launchers Steam" module_launchers
    ((WANT_EPIC)) && run_module "Epic Games" module_epic
    ((WANT_EAC)) && run_module "EAC v2" module_eac

    section "Récapitulatif"
    local -a summary=() todo=()
    mapfile -t summary <"$RUN_DIR/summary"
    mapfile -t todo <"$RUN_DIR/todo"
    ((${#summary[@]})) && box "${summary[@]}"
    ((${#FAILED[@]})) && box "Modules en échec (voir $LOG_FILE) :" "${FAILED[@]}"
    ((${#todo[@]})) && box "À faire :" "${todo[@]}"
    info "Terminé. Redémarrez la machine. Journal : $LOG_FILE"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
