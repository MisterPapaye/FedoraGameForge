#!/usr/bin/env bash
# =============================================================================
#  fedora-gaming-setup.sh — environnement gaming pour Fedora Workstation 43+
#  Relançable sans risque. À lancer en utilisateur normal (jamais avec sudo).
# =============================================================================
set -Eeuo pipefail

readonly SCRIPT_VERSION="1.0.0"
readonly ACCENT="#16ac77"
LOG_FILE="/tmp/fedora-gaming-setup.log"

readonly DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fedora-gaming-setup"
readonly CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/fedora-gaming-setup"
readonly LAUNCHERS_DIR="$HOME/Games/Launchers"
HOSTS_FILE="${HOSTS_FILE:-/etc/hosts}"

readonly ROCKSTAR_URL="https://gamedownloads.rockstargames.com/public/installer/Rockstar-Games-Launcher.exe"
readonly UBISOFT_URL="https://ubistatic3-a.akamaihd.net/orbit/launcher_installer/UbisoftConnectInstaller.exe"
readonly EPIC_URL="https://launcher-public-service-prod06.ol.epicgames.com/launcher/api/installer/download/EpicGamesLauncher-x86_64.AppImage"
readonly GE_API="https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases/latest"
readonly UBLUE_KEY_URL="https://raw.githubusercontent.com/ublue-os/akmods/main/certs/public_key.der"
readonly UBLUE_KEY_SHA256="4E:5C:68:47:4C:B1:33:FD:89:84:D9:59:97:62:CE:CE:91:00:C3:E6:CD:8A:97:09:AE:AA:BD:85:DD:9E:70:D1"
readonly UBLUE_COSIGN_URL="https://raw.githubusercontent.com/ublue-os/main/main/cosign.pub"
readonly NEGATIVO_REPO_URL="https://negativo17.org/repos/fedora-nvidia.repo"
readonly EAC_KARGS="lockdown=integrity iommu.passthrough=0 intel_iommu=on sysctl.kernel.kexec_load_disabled=1"
readonly GTA_HOST="prod.telemetry.ros.rockstargames.com"

HAS_GUM=0
SUDO_PID=""
WANT_ALL=0
NVIDIA_CHOICE="auto"   # auto | yes | no
WANT_EAC=0
WANT_EAC_REVERT=0
WANT_GTA_HOSTS=1
CLI_MODE=0
declare -a MODULES=()
declare -a SUMMARY=()
declare -a TODO_USER=()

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
        gum style --border rounded --border-foreground "$ACCENT" --padding "0 2" --margin "1 0" -- "$@"
    else
        printf '\n\033[38;2;22;172;119m%s\033[0m\n' "------------------------------------------------------------"
        printf '  %s\n' "$@"
        printf '\033[38;2;22;172;119m%s\033[0m\n\n' "------------------------------------------------------------"
    fi
}

section() {
    log_raw "=== $* ==="
    if ((HAS_GUM)); then
        gum style --foreground "$ACCENT" --bold --margin "1 0 0 0" -- "▶ $*"
    else
        printf '\n\033[1;38;2;22;172;119m▶ %s\033[0m\n' "$*"
    fi
}

is_tty() { [[ -t 0 && -t 1 ]]; }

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

# ------------------------------------------------------------ Erreurs / sudo ---
on_error() {
    local rc=$1 line=$2 cmd=$3
    # Dans un sous-shell : noter la ligne fautive, le parent affiche le message.
    if ((BASH_SUBSHELL)); then log_raw "Échec ligne $line (code $rc) : $cmd"; return "$rc"; fi
    [[ $cmd == 'return "$rc"' ]] && exit "$rc"   # déjà signalé par run_step
    err "Erreur ligne $line (code $rc) : $cmd"
    err "Journal complet : $LOG_FILE"
    exit "$rc"
}
cleanup() { [[ -n $SUDO_PID ]] && kill "$SUDO_PID" 2>/dev/null || true; }

setup_log() {
    if [[ -L $LOG_FILE || ( -e $LOG_FILE && ! -O $LOG_FILE ) ]]; then
        LOG_FILE="$(mktemp /tmp/fedora-gaming-setup.XXXXXX.log)"
    fi
    (umask 077; : >>"$LOG_FILE")
}

start_sudo() {
    info "Droits administrateur requis (sudo)."
    sudo -v || die "sudo indisponible."
    ( while kill -0 "$$" 2>/dev/null; do sudo -n -v 2>/dev/null || true; sleep 50; done ) >/dev/null 2>&1 &
    SUDO_PID=$!
}

preflight() {
    ((EUID != 0)) || die "Ne lancez pas ce script en root : il demandera sudo quand nécessaire."
    [[ -n ${HOME:-} && -d $HOME ]] || die "\$HOME invalide."
    # os-release définit VERSION, NAME, etc. : on le lit dans un sous-shell pour ne pas polluer le script.
    local os_id os_ver
    os_id="$(. /etc/os-release && printf '%s' "${ID:-}")"
    os_ver="$(. /etc/os-release && printf '%s' "${VERSION_ID:-0}")"
    [[ $os_id == fedora ]] || die "Ce script cible Fedora (détecté : ${os_id:-inconnu})."
    [[ $os_ver =~ ^[0-9]+ ]] && (( ${os_ver%%.*} >= 43 )) || die "Fedora 43 ou plus récent requis."
    [[ $(uname -m) == x86_64 ]] || die "Architecture x86_64 requise."
    [[ ! -e /run/ostree-booted ]] || die "Édition atomique (Silverblue…) non prise en charge."
}

# ---------------------------------------------------------------------- gum ---
install_gum() {
    command -v gum >/dev/null && { HAS_GUM=1; return 0; }
    info "Installation de gum (Charmbracelet)…"
    if ! sudo dnf install -y gum >>"$LOG_FILE" 2>&1; then
        sudo tee /etc/yum.repos.d/charm.repo >/dev/null <<'EOF'
[charm]
name=Charm
baseurl=https://repo.charm.sh/yum/
enabled=1
gpgcheck=1
gpgkey=https://repo.charm.sh/yum/gpg.key
EOF
        if ! sudo dnf install -y gum >>"$LOG_FILE" 2>&1; then
            sudo rm -f /etc/yum.repos.d/charm.repo
        fi
    fi
    if command -v gum >/dev/null; then HAS_GUM=1; else warn "gum indisponible : affichage Bash simple."; fi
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
    for d in "$HOME/.steam/root" "$HOME/.local/share/Steam"; do
        [[ -d $d ]] && { readlink -f "$d"; return 0; }
    done
    # Ne jamais créer ~/.steam/root nous-mêmes : Steam doit en faire un lien.
    echo "$HOME/.local/share/Steam"
}

has_userdata() {
    compgen -G "$(steam_root)/userdata/[1-9]*/config" >/dev/null
}

steam_running() { pgrep -x steam >/dev/null 2>&1; }

close_steam() {
    steam_running || return 0
    confirm "Steam doit être fermé pour modifier ses fichiers. Le fermer ?" yes || return 1
    steam -shutdown >>"$LOG_FILE" 2>&1 || true
    local _
    for _ in {1..30}; do steam_running || return 0; sleep 1; done
    return 1
}

gpu_has_nvidia() {
    command -v lspci >/dev/null || return 1
    grep -qiE '(VGA|3D|Display).*NVIDIA' <<<"$(lspci)"
}

# ================================================================ Module B ===
do_repos() {
    local fed; fed="$(rpm -E %fedora)"
    local -a missing=()
    rpm -q rpmfusion-free-release >/dev/null 2>&1 || missing+=(
        "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${fed}.noarch.rpm")
    rpm -q rpmfusion-nonfree-release >/dev/null 2>&1 || missing+=(
        "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${fed}.noarch.rpm")
    if ((${#missing[@]})); then sudo dnf install -y "${missing[@]}"; fi
}
do_deps() {
    sudo dnf install -y curl wget jq unzip python3 python3-pip fuse fuse-libs \
        gamemode mangohud pciutils mokutil openssl tar dnf5-plugins
}
module_base() {
    section "Prérequis système et dépôts (module B)"
    run_step "Dépôts RPM Fusion Free et Non-Free" do_repos
    run_step "Dépendances (jq, fuse, gamemode, mangohud…)" do_deps
    SUMMARY+=("RPM Fusion et dépendances : installés")
}

# ================================================================ Module A ===
secure_boot_report() {
    local state keys
    state="$(mokutil --sb-state 2>&1 || true)"
    keys="$(mokutil --list-enrolled 2>/dev/null | grep -E 'Subject:' || true)"
    box "Secure Boot : ${state:-inconnu}" "Clés MOK enrôlées :" "${keys:-  (aucune)}"
    box "EAC Linux v2 exige que TOUTES les clés MOK soient reconnues." \
        "Si une clé personnelle (akmods local) apparaît ci-dessus :" \
        "  1. mkdir ~/mok-backup && cd ~/mok-backup && sudo mokutil --export" \
        "  2. openssl x509 -inform DER -in MOK-000N.der -noout -subject" \
        "  3. sudo mokutil --delete MOK-000N.der   (uniquement VOTRE clé)" \
        "  4. Redémarrez : MOK Manager > Delete MOK > confirmer" \
        "Gardez les clés Fedora et Universal Blue. Jamais de 'mokutil --reset'." \
        "Vérifiez d'abord qu'aucun autre module (VirtualBox, DKMS) n'en dépend."
}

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
        TODO_USER+=("Au reboot : MOK Manager > Enroll MOK (clé Universal Blue)")
    else
        TODO_USER+=("Lancer : sudo mokutil --import $der puis redémarrer")
    fi
}

module_nvidia() {
    section "Pilotes Nvidia pré-signés Universal Blue (module A)"
    gpu_has_nvidia || { confirm "Aucun GPU Nvidia détecté. Continuer quand même ?" no || { warn "Module Nvidia ignoré."; return 0; }; }
    # Puces antérieures à Turing (GF/GK/GM/GP/GV) : non gérées par le module 'open'.
    if grep -qE 'NVIDIA.*\bG[FKMPV][0-9]{3}' <<<"$(lspci 2>/dev/null || true)"; then
        warn "GPU Nvidia antérieur à Turing détecté : pilotes inchangés."; return 0
    fi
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

    run_step "Outils (podman, cosign)" sudo dnf install -y podman cosign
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
        ! -name '*.src.rpm' ! -name '*debug*' ! -name '*devel*' | sort)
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
        ((${#locked[@]})) && sudo dnf versionlock add "${locked[@]}" >>"$LOG_FILE" 2>&1
        warn "Pilotes inchangés."; return 0
    fi
    # La transaction remplace les pilotes RPM Fusion d'un seul bloc (rien n'est purgé avant).
    run_step "Installation du noyau et des pilotes signés" "${dnfi[@]}" -y "${pkgs[@]}"

    # Si un module homonyme compilé localement existait, dnf l'a conservé : on le remplace.
    if ! grep -qiE 'ublue|universal blue' <<<"$(modinfo -k "$kver" -F signer nvidia 2>/dev/null || true)"; then
        run_step "Réinstallation du module signé" sudo dnf --setopt=installonly_limit=0 reinstall -y "$kmod"
    fi
    grep -qiE 'ublue|universal blue' <<<"$(modinfo -k "$kver" -F signer nvidia 2>/dev/null || true)" \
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
    SUMMARY+=("Nvidia : pilote signé Universal Blue pour le noyau $kver")
    TODO_USER+=("Après reboot : vérifier 'nvidia-smi', puis activer Secure Boot dans l'UEFI")
}

# ====================================================== EAC Linux v2 (opt) ===
module_eac() {
    section "Options de démarrage pour Easy Anti-Cheat Linux v2"
    box "Ajoute à tous les noyaux : $EAC_KARGS" \
        "Effets : kernel lockdown (modules non signés refusés, hibernation bloquée)." \
        "Annulation : ./fedora-gaming-setup.sh --eac-revert"
    confirm "Appliquer ces options ?" "$( ((WANT_EAC)) && echo yes || echo no)" || { warn "Options EAC ignorées."; return 0; }
    # Le lockdown refuse un module Nvidia signé localement : écran noir garanti.
    local def_kver signer
    def_kver="$(sudo grubby --default-kernel 2>/dev/null || true)"
    def_kver="${def_kver##*/vmlinuz-}"
    if signer="$(modinfo -k "${def_kver:-$(uname -r)}" -F signer nvidia 2>/dev/null)" \
       && ! grep -qiE 'ublue|universal blue' <<<"$signer"; then
        warn "Pilote Nvidia non signé par Universal Blue : options EAC NON appliquées (lancez --nvidia d'abord)."
        return 0
    fi
    run_step "grubby : options EAC v2" sudo grubby --update-kernel=ALL --args="$EAC_KARGS"
    secure_boot_report
    [[ -c /dev/tpmrm0 ]] || warn "Aucun TPM détecté : activez TPM 2.0 (fTPM / PTT) dans l'UEFI."
    SUMMARY+=("EAC v2 : options noyau appliquées (actives au prochain démarrage)")
    TODO_USER+=("UEFI : activer Secure Boot, TPM 2.0 et IOMMU")
}
eac_revert() {
    local keys="" a
    for a in $EAC_KARGS; do keys+="${a%%=*} "; done
    run_step "Retrait des options EAC v2" sudo grubby --update-kernel=ALL --remove-args="${keys% }"
}

# ================================================================ Module C ===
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

module_steam() {
    section "Steam et GE-Proton (module C)"
    run_step "Installation de Steam" sudo dnf install -y steam
    run_step "Dernière version stable de GE-Proton" ge_install
    SUMMARY+=("Steam installé, GE-Proton : $(cat "$DATA_DIR/ge-tag" 2>/dev/null || echo '?')")

    box "GTA V : le mode histoire fonctionne ; GTA Online reste BLOQUÉ sous Linux" \
        "car Rockstar n'a pas activé BattlEye pour Proton." \
        "La ligne hosts bloque la télémétrie Rockstar : ne comptez pas sur elle" \
        "pour débloquer GTA Online."
    if ((WANT_GTA_HOSTS)); then
        gta_hosts
        SUMMARY+=("hosts : télémétrie Rockstar bloquée (GTA Online non garanti)")
    fi
    box "Dans Steam, installez 'Proton BattlEye Runtime' (steam://install/1161040)" \
        "et 'Proton EasyAntiCheat Runtime' (steam://install/1826330)."
    TODO_USER+=("Steam : installer Proton BattlEye Runtime (steam://install/1161040)")
}

# ================================================================ Module D ===
write_shortcut_tool() {
    mkdir -p "$DATA_DIR"
    cat >"$DATA_DIR/steam_shortcuts.py" <<'PYEOF'
#!/usr/bin/env python3
"""Gère les raccourcis non-Steam. Usage : add|switch <racine_steam> <dossier_launchers> [outil]"""
import os
import shutil
import sys
import time
import zlib
from pathlib import Path

import vdf

APPS = {
    "Rockstar Games Launcher": ("Rockstar-Games-Launcher.exe",
        "pfx/drive_c/Program Files/Rockstar Games/Launcher/Launcher.exe"),
    "Ubisoft Connect": ("UbisoftConnectInstaller.exe",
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


def add(entries, launchers):
    appids, changed = [], False
    for name, (installer, _) in APPS.items():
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
    for name, (_, relative) in APPS.items():
        entry = find(entries, name)
        if entry is None:
            print(f"{name} : raccourci absent, relancez le script principal.")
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
            ids, changed = add(entries, launchers)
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

module_launchers() {
    section "Rockstar Games Launcher et Ubisoft Connect (module D)"
    run_step "Installateur Rockstar" fetch_installer "$ROCKSTAR_URL" "$LAUNCHERS_DIR/Rockstar-Games-Launcher.exe"
    run_step "Installateur Ubisoft Connect" fetch_installer "$UBISOFT_URL" "$LAUNCHERS_DIR/UbisoftConnectInstaller.exe"
    write_shortcut_tool
    run_step "Environnement Python (vdf)" setup_venv
    write_companion
    SUMMARY+=("Installateurs et script compagnon : $LAUNCHERS_DIR")

    if ! has_userdata && is_tty && command -v steam >/dev/null; then
        if confirm "Aucun profil Steam. Lancer Steam maintenant pour vous connecter ?" yes; then
            nohup steam >>"$LOG_FILE" 2>&1 &
            box "Connectez-vous à Steam, attendez la bibliothèque, puis revenez ici."
            while ! has_userdata; do confirm "Profil créé, vérifier à nouveau ?" yes || break; done
        fi
    fi
    if has_userdata && close_steam; then
        run_step "Injection des raccourcis non-Steam" "$DATA_DIR/venv/bin/python" \
            "$DATA_DIR/steam_shortcuts.py" add "$(steam_root)" "$LAUNCHERS_DIR" "$(ge_tool_name)"
        [[ -n $(ge_tool_name) ]] || warn "GE-Proton absent : relancez avec le module Steam."
        SUMMARY+=("Raccourcis Rockstar / Ubisoft ajoutés à Steam")
        TODO_USER+=("Steam : lancer une fois chaque installateur, puis quitter le launcher")
        TODO_USER+=("Exécuter : $LAUNCHERS_DIR/switch-to-installed.sh")
    else
        warn "Raccourcis non injectés (profil Steam absent ou Steam ouvert)."
        TODO_USER+=("Se connecter à Steam, le quitter, puis relancer : $0 --launchers")
    fi
}

# ================================================================ Module E ===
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

epic_install() {
    local app="$HOME/.local/bin/EpicGamesLauncher.AppImage"
    local icon="$HOME/.local/share/icons/epic-games-launcher.png"
    local apps="$HOME/.local/share/applications"
    local tmp src="" wmclass="" flags="" icon_value="applications-games"
    if [[ ! -f $app || $(head -c 4 "$app" | tail -c 3) != ELF ]]; then
        download "$EPIC_URL" "$app"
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
    update-desktop-database "$apps"
}

module_epic() {
    section "Epic Games Launcher natif (module E)"
    run_step "AppImage officielle, icône et lanceur GNOME" epic_install
    SUMMARY+=("Epic Games Launcher : ~/.local/bin/EpicGamesLauncher.AppImage")
}

# ====================================================================== CLI ===
usage() {
    cat <<EOF
fedora-gaming-setup.sh $SCRIPT_VERSION

Usage : ./fedora-gaming-setup.sh [options]   (sans option : menu interactif)

  --all            Dépôts, Steam, launchers, Epic (+ Nvidia si GPU détecté)
  --nvidia         Pilotes Nvidia signés Universal Blue
  --no-nvidia      Exclure Nvidia
  --base           Dépôts et dépendances
  --steam          Steam et GE-Proton
  --launchers      Rockstar et Ubisoft Connect
  --epic           Epic Games Launcher
  --eac            Options noyau Easy Anti-Cheat v2 (non inclus dans --all)
  --eac-revert     Retirer ces options
  --no-gta-hosts   Ne pas modifier /etc/hosts
  -h, --help       Cette aide

Variables : UBLUE_NVIDIA_IMAGE=<image OCI>  EPIC_NO_SANDBOX=1
Journal   : $LOG_FILE
EOF
}

parse_args() {
    while (($#)); do
        case "$1" in
            --all) WANT_ALL=1 CLI_MODE=1 ;;
            --nvidia) NVIDIA_CHOICE=yes CLI_MODE=1 ;;
            --no-nvidia) NVIDIA_CHOICE=no ;;
            --base) MODULES+=(base) CLI_MODE=1 ;;
            --steam) MODULES+=(steam) CLI_MODE=1 ;;
            --launchers) MODULES+=(launchers) CLI_MODE=1 ;;
            --epic) MODULES+=(epic) CLI_MODE=1 ;;
            --eac) WANT_EAC=1 CLI_MODE=1 ;;
            --eac-revert) WANT_EAC_REVERT=1 CLI_MODE=1 ;;
            --no-gta-hosts) WANT_GTA_HOSTS=0 ;;
            -h|--help) usage; exit 0 ;;
            *) usage >&2; echo "Option inconnue : $1" >&2; exit 2 ;;
        esac
        shift
    done
}

choose_modules() {
    local -a labels=(
        "Base : RPM Fusion et dépendances"
        "Nvidia : pilotes signés Universal Blue"
        "EAC v2 : options noyau (Fortnite)"
        "Steam et GE-Proton"
        "Launchers Rockstar et Ubisoft"
        "Epic Games Launcher natif")
    local -a keys=(base nvidia eac steam launchers epic)
    local -a defaults=("${labels[0]}" "${labels[3]}" "${labels[4]}" "${labels[5]}")
    gpu_has_nvidia && [[ $NVIDIA_CHOICE != no ]] && defaults+=("${labels[1]}")
    local picked="" i
    if ((HAS_GUM)); then
        local joined; joined="$(IFS=,; echo "${defaults[*]}")"
        picked="$(gum choose --no-limit --cursor.foreground "$ACCENT" --selected.foreground "$ACCENT" \
            --header "Espace : cocher — Entrée : valider" --selected="$joined" "${labels[@]}")" || die "Annulé."
    else
        for i in "${!labels[@]}"; do
            local def=no d
            for d in "${defaults[@]}"; do [[ $d == "${labels[i]}" ]] && def=yes; done
            if confirm "${labels[i]} ?" "$def"; then picked+="${labels[i]}"$'\n'; fi
        done
    fi
    for i in "${!labels[@]}"; do
        if grep -qxF "${labels[i]}" <<<"$picked"; then MODULES+=("${keys[i]}"); fi
    done
    [[ $NVIDIA_CHOICE == no ]] && MODULES=("${MODULES[@]/nvidia/}")
    return 0
}

resolve_modules() {
    ((WANT_ALL)) && MODULES+=(base steam launchers epic)
    if [[ $NVIDIA_CHOICE == yes ]] || { ((WANT_ALL)) && [[ $NVIDIA_CHOICE == auto ]] && gpu_has_nvidia; }; then
        MODULES+=(nvidia)
    fi
    ((WANT_EAC)) && MODULES+=(eac)
    return 0
}

selected() { [[ " ${MODULES[*]} " == *" $1 "* ]]; }

main() {
    parse_args "$@"
    setup_log
    trap 'on_error $? $LINENO "$BASH_COMMAND"' ERR
    trap cleanup EXIT
    trap 'exit 130' INT TERM
    preflight
    start_sudo
    install_gum

    box "FEDORA GAMING SETUP  v$SCRIPT_VERSION" "" \
        "Nvidia signé · Steam + GE-Proton · Rockstar · Ubisoft · Epic" \
        "Journal : $LOG_FILE"

    if ((WANT_EAC_REVERT)); then eac_revert; info "Redémarrez pour appliquer."; return 0; fi
    if ((CLI_MODE)); then resolve_modules; else choose_modules; fi
    [[ -n ${MODULES[*]:-} ]] || die "Aucun module sélectionné."

    # Les dépendances de base sont nécessaires à tous les autres modules.
    module_base
    if selected nvidia; then module_nvidia; fi
    if selected steam; then module_steam; fi
    if selected launchers; then module_launchers; fi
    if selected epic; then module_epic; fi
    if selected eac; then module_eac; fi

    section "Récapitulatif"
    box "${SUMMARY[@]}"
    if ((${#TODO_USER[@]})); then box "À faire :" "${TODO_USER[@]}"; fi
    info "Terminé. Redémarrez la machine. Journal : $LOG_FILE"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi