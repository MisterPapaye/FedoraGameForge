# CLAUDE.md — Fedora Game Forge

Ce fichier met un agent en situation sur le projet. **Mettez-le à jour à chaque avancée** (section
« État d'avancement » et « Journal des sessions ») : une nouvelle session doit pouvoir reprendre
sans rien redécouvrir.

## Le problème auquel répond ce dépôt

Une installation Linux fraîche n'est pas prête pour le jeu : pas de Steam (dépôts non libres),
pas de GE-Proton, des launchers Windows (Rockstar, Ubisoft) à bricoler dans Steam, et surtout
**Fortnite**, jouable sous Linux depuis le 2 décembre 2026 (bêta), mais seulement si la machine
satisfait **Easy Anti-Cheat Linux v2**. Avec une carte Nvidia c'est le point dur : les pilotes
compilés localement (akmods, DKMS) sont signés par une clé MOK locale, qu'EAC v2 refuse.

`fedoragameforge.sh` automatise tout cela par un **assistant à questions** (ou des options CLI),
de façon **relançable sans risque**. Fedora Workstation 43+ est la cible principale ; Ubuntu,
Debian, Arch et openSUSE sont pris en charge à des degrés divers (tableau plus bas).

Public : joueurs francophones, non experts. [README.md](README.md) est le mode d'emploi
utilisateur ; ce fichier-ci sert à travailler sur le code.

## Faits établis par la recherche (décembre 2026)

Vérifiés le 2026-12-07. Avant de modifier une partie qui en dépend, **re-vérifier par une
recherche web** : ces briques bougent vite (préversion Epic, bêta EAC).

### Easy Anti-Cheat Linux v2 / Fortnite
- Annoncé le 14/10/2026, en service depuis le 02/12/2026 avec Fortnite (Windows via Proton,
  installé depuis l'Epic Games Launcher, qui installe lui-même le service EAC). Pas de module
  noyau : eBPF + service systemd actif seulement pendant le jeu, vérification a posteriori du
  journal du démarrage mesuré (TPM).
- Exigences : Secure Boot, TPM 2.0, démarrage mesuré, IOMMU actif sans passthrough, noyau **et
  modules hors arbre** signés par une clé reconnue, lockdown `integrity`, kexec désactivé,
  BPF LSM actif. **Toutes les clés MOK enrôlées doivent être reconnues** (shim fait confiance
  aux MOK pour les modules).
- Clés reconnues : Canonical, Fedora, Universal Blue, Debian, openSUSE/SUSE, Rocky, Alma,
  Microsoft UEFI CA (shim). Les clés locales (akmods, DKMS, sbctl perso) ne le sont pas.
- Options noyau du guide Epic : `lockdown=integrity iommu.passthrough=0 intel_iommu=on
  sysctl.kernel.kexec_load_disabled=1` (`intel_iommu=on` exigé même sur AMD).
  Fedora : `grubby --update-kernel=ALL --args=…`. Debian/Ubuntu 26.10+ :
  `/etc/default/grub.d/eac.cfg` avec `GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT …"`
  puis `update-grub`. Ubuntu ≤ 26.04 : ajouter `lsm=landlock,lockdown,yama,integrity,apparmor,bpf`.
  Bazzite : `ujust check-anticheat --set-kargs`. CachyOS : noyau dédié `linux-cachyos-eac`,
  `sudo eac-setup` / `sudo eac-status` (ajoute aussi `module.sig_enforce=1`).
- Fedora 44/45 : `CONFIG_LSM="lockdown,yama,integrity,selinux,bpf,landlock,ipe"` → bpf déjà
  actif, pas besoin de `lsm=`. Vérifié sur la machine de l'utilisateur (Fedora 44, noyau 7.3).
- Contrôles : `cat /sys/kernel/security/lockdown` (`[integrity]`), `cat /sys/kernel/security/lsm`
  (contient `bpf`), `cat /proc/sys/kernel/kexec_load_disabled` (`1`),
  `cat /sys/class/tpm/tpm0/tpm_version_major` (`2`), `cat /sys/kernel/iommu_groups/*/type`
  (`DMA` ou `DMA-FQ`), `mokutil --sb-state`.
- Non pris en charge par Epic : Steam Deck / SteamOS (pas de Secure Boot), tournois.
- Distributions testées par Epic : Bazzite, CachyOS, Fedora, Omarchy, Ubuntu (26.04+ annoncé).

### Epic Games Launcher (Preview, natif Linux)
- Sorti le 14/10/2026, version 0.129.0 au 07/12/2026. Supporté : Ubuntu 22.04+, Debian 12+ (.deb),
  Fedora 43+ (AppImage). Source officielle : launcher.epicgames.com.
- URL stables (redirection 303 vers la dernière build) :
  `https://launcher-public-service-prod06.ol.epicgames.com/launcher/api/installer/download/EpicGamesLauncher-x86_64.AppImage`
  et `…/EpicGamesLauncher-x86_64.deb`.
- Les jeux Windows tournent avec un GE-Proton propre au launcher, téléchargé au premier
  lancement (`~/.local/share/com.epicgames.eglv2/compat/runtime/`). Pas de somme publiée.

### Universal Blue (pilotes Nvidia signés, Fedora)
- Image `ghcr.io/ublue-os/akmods-nvidia-open`, tags `main-43/44/45` (noyau Fedora) et
  `ogc-43/44/45` (noyau Open Gaming Collective signé ublue). Le script utilise `main-<fedora>`.
- Contenu vérifié (main-45, pilote 620.85.02) : `/rpms/kmods/kmod-nvidia-<kver>-….rpm`,
  `/rpms/nvidia/*.rpm` (pilote complet, **i686 compris**), `/rpms/ublue-os/`,
  `/kernel-rpms/kernel{,-core,-modules,-modules-core,-modules-extra,-devel}-<kver>.rpm`.
- Clé MOK : `certs/public_key.der` (= `KSIGN_20240711`), SHA-256
  `4E:5C:68:47:…:70:D1` (épinglée dans `UBLUE_KEY_SHA256`), expire en 2124.
- Signature : `cosign verify --key https://raw.githubusercontent.com/ublue-os/main/main/cosign.pub <image>@<digest>`.
- Les paquets userspace viennent de négativo17 (`[fedora-nvidia]`).

### Autres distributions (Nvidia)
- Ubuntu : `ubuntu-drivers install` n'installe par défaut que des modules **précompilés signés
  Canonical** (`linux-modules-nvidia-<branche>-<kver>`) → compatibles EAC. DKMS = non signé Canonical.
- Debian : `nvidia-driver` (DKMS, clé `/var/lib/dkms/mok.pub`) → incompatible EAC.
- Arch : `nvidia-open` (noyau `linux`) ou `nvidia-open-dkms` ; noyau Arch non signé par une clé
  reconnue → EAC impossible hors CachyOS.
- openSUSE Tumbleweed : dépôt `https://download.nvidia.com/opensuse/tumbleweed`,
  `nvidia-open-driver-G07-signed-kmp-meta` (G07 = 595, G06 = 550/580 legacy). Statut EAC non vérifié.

### URL vérifiées le 2026-12-07 (toutes répondent)
Rockstar et Ubisoft (installateurs .exe), GE-Proton (API GitHub ; assets
`GE-ProtonX-Y-x86_64.tar.gz` + `.sha512sum`, dossier racine `GE-ProtonX-Y-x86_64`),
RPM Fusion (`…-release-45`), négativo17, Valve `steam_latest.deb`, cosign.pub.

## Contenu du dépôt

- [fedoragameforge.sh](fedoragameforge.sh) : tout le produit, un seul fichier Bash (~1 400 lignes),
  pour rester utilisable en `git clone` + exécution. Il embarque en heredoc :
  - `steam_shortcuts.py` (`write_shortcut_tool`) : édite `shortcuts.vdf` (binaire) et
    `config.vdf` (texte) via le paquet PyPI `vdf`, dans un venv sous `DATA_DIR`.
    Usage : `add <racine> <launchers> <outil|""> [rockstar] [ubisoft]` / `switch <racine> <launchers>`.
  - `switch-to-installed.sh` (`write_companion`) : script compagnon dans `~/Games/Launchers/`.
- [README.md](README.md) : documentation utilisateur en français. **Toute modification visible
  (option, question, fichier touché, garde-fou, distribution) doit y être reportée** : tableaux
  « Distributions », « Options », « Pilotes Nvidia », « Fichiers créés et modifiés », « Retour arrière ».
- Licence MIT.

## Architecture du script

Ordre (`main`) : `parse_args` → `INTERACTIVE` figé → `setup_log` (journal + `RUN_DIR`) → traps →
`preflight` (dont `detect_distro`) → `detect_gpus` → [`--check` : rapport et sortie] →
`start_sudo` → `install_gum` → `wizard` (assistant) **ou** `resolve_cli` (options) →
`module_base` (toujours, hors isolation) → modules isolés par `run_module` :
`module_gpu` → `module_steam` → `module_launchers` → `module_epic` → `module_eac` → récapitulatif.

### Variables de choix
`GPU_VENDOR` (nvidia|amd|intel), `WANT_GPU_DRIVER`, `NVIDIA_CHOICE` (auto|yes|no),
`NVIDIA_MODE` (Fedora : signed|rpmfusion), `WANT_PERF`, `WANT_STEAM`, `WANT_GE`,
`WANT_ROCKSTAR`, `WANT_UBISOFT`, `WANT_GTA_HOSTS`, `WANT_EPIC`, `WANT_EAC`, `WANT_FORTNITE`,
`WANT_EAC_REVERT`, `WANT_CHECK`, `CLI_MODE`. L'assistant et `resolve_cli` ne font que remplir
ces variables ; les modules les lisent. Ajouter une question = une variable + `wizard` +
une option dans `parse_args`/`usage` + le README.

### Couche distribution
- `detect_distro` : `DISTRO_ID`, `DISTRO_VER`, `DISTRO_NAME`, `DISTRO_FAMILY`
  (fedora|debian|arch|suse, via `ID` puis `ID_LIKE`), `IS_UBUNTU` (Ubuntu et dérivées).
  Refuse SteamOS, les systèmes atomiques (`/run/ostree-booted`) et les RHEL-like (pas de `%fedora`).
- `pkg_install`, `pkg_installed`, `pkg_available`, `pkg_install_optional` (installe ce qui existe,
  ignore le reste ; Fedora : `dnf --skip-unavailable`). Toute logique par distribution passe par
  un `case "$DISTRO_FAMILY"`.
- Particularités : Debian/Ubuntu ajoutent l'arch i386 ; Arch active `multilib` (après
  confirmation, sauvegarde `/etc/pacman.conf.fgs-backup`) et fait `pacman -Syu` (pas de mise à
  jour partielle) ; Steam Debian/Ubuntu = `.deb` Valve (évite d'éditer les sources APT) ;
  Epic = `.deb` sur Debian/Ubuntu, AppImage ailleurs ; sur Arch, le fournisseur Vulkan 32 bits
  est installé avant Steam (sinon `--noconfirm` en choisit un au hasard).

### Briques communes
- `run_step "<titre>" <cmd> [args]` : sous-shell en arrière-plan, sortie vers le journal,
  spinner. Une variable assignée dedans **ne remonte pas** ; passer par un fichier.
- `run_module <nom> <fonction>` : exécute un module dans un sous-shell avec `set -e` et le trap
  ERR réarmés ; un échec est noté dans `FAILED` et la suite continue (Ctrl+C = arrêt total).
  D'où `summary_add` / `todo_add`, qui écrivent dans `RUN_DIR` au lieu de tableaux.
- `on_error` + `MODULE_LEVEL` : dans un sous-shell plus profond que le module (`$(…)`, `run_step`),
  l'erreur est seulement journalisée ; l'appelant l'affiche.
- `confirm "<question>" yes|no` : sans terminal, renvoie le défaut. `is_tty` lit `INTERACTIVE`
  (figé dans `main`), car dans un `$(…)` stdout n'est plus un terminal. Le défaut doit toujours
  être le choix sûr.
- `choose_one "<question>" "<défaut>" <options…>` : choix unique (gum ou liste numérotée).
- `yn "<question>" yes|no` : écrit 1/0 (pour `VAR="$(yn …)"`).
- `box`, `section`, `info`/`warn`/`err`/`die` : tout l'affichage va sur **stderr**.
- `download` (atomique), `has_magic` (MZ/ELF/PNG), `steam_root` (natif ou Flatpak),
  `detect_gpus` (sysfs, sans pciutils), `default_kver`, `nvidia_signer`, `signer_recognized`,
  `ubuntu_prebuilt_nvidia`, `secure_boot_enabled`.

### EAC v2 dans le script
- `eac_lsm_arg` : n'ajoute `lsm=` que si bpf manque ; construit la liste depuis `CONFIG_LSM`
  (`/boot/config-*` ou `/proc/config.gz`). **Ne jamais deviner une liste** : en conteneur,
  `/sys/kernel/security` est absent et l'ancienne logique ajoutait la liste Ubuntu (apparmor),
  ce qui aurait désactivé SELinux sur Fedora. La liste de repli ne sert que sur Ubuntu.
- `module_eac` : refuse si le module Nvidia est signé par une clé non reconnue ; Fedora → grubby ;
  Debian/Ubuntu → `eac.cfg` + `update-grub` (Pop!_OS : `kernelstub`) ; Arch/openSUSE → instructions.
  L'ajout de `lsm=` est noté dans `DATA_DIR/eac-lsm` pour que `eac_revert` le retire.
- `eac_report` (`--check`) : tableau [OK]/[!!] des prérequis, sans sudo.

## Invariants à respecter

1. **Idempotence.** Chaque étape vérifie l'état existant avant d'agir. Toute nouvelle étape
   doit pouvoir être relancée dix fois sans effet de bord.
2. **Jamais en root.** Le script appelle `sudo` lui-même ; les fichiers utilisateur ne doivent
   jamais appartenir à root.
3. **`set -Eeuo pipefail` + trap ERR.** Tout échec toléré doit être explicite (`|| true`, `if !`).
   Pièges déjà rencontrés :
   - `cmd | grep -q` sous `pipefail` échoue au hasard (SIGPIPE) → toujours `grep -q … <<<"$(cmd)"` ;
   - une fonction dont la dernière commande est `[[ … ]] && …` renvoie 1 → `return 0` explicite ;
   - `set -e` est ignoré dans tout ce qui est appelé depuis un `if`, `||`, `&&` : ne pas
     compter dessus dans `if ! ma_fonction`.
4. **Sauvegarde avant modification d'un fichier sensible** (`*.fgs-backup`, `*.bak-<date>`,
   instantané de paquets).
5. **Garde-fous de sécurité, à ne jamais affaiblir** : empreinte MOK Universal Blue épinglée ;
   `cosign` avec défaut **non** en cas d'échec ; aperçu `--assumeno` ; contrôle `modinfo -F signer`
   avant redémarrage ; `/boot` > 300 Mo ; EAC refusé si pilote Nvidia signé localement ;
   jamais `mokutil --reset` ; jamais de purge de `nvidia-gpu-firmware` ; liste LSM jamais devinée.
6. **Dépôts tiers désactivés par défaut** (négativo17 `enabled=0`) ; pas de dépôt tiers pour du
   confort (le dépôt Charm pour gum a été retiré en v2).
7. **Steam fermé** avant d'écrire ses VDF ; un choix de Proton manuel est respecté.
8. **`/etc/os-release` lu dans un sous-shell** (`os_field`) : il définit `VERSION`, `NAME`…
9. **Rien n'est modifié avant la confirmation du récapitulatif** dans l'assistant (seuls sudo et
   gum sont installés avant).

## Noms historiques : ne pas « corriger » à la légère

Le script s'appelait `fedora-gaming-setup.sh`. Ce nom survit dans `DATA_DIR`/`CACHE_DIR`
(`fedora-gaming-setup`), le journal `/tmp/fedora-gaming-setup.log`, le marqueur
`# fedora-gaming-setup` dans `/etc/hosts` et les fichiers `ge-tag`, `ge-dir`,
`locked-packages.txt`. Les machines déjà configurées en dépendent : un renommage doit continuer
à lire l'ancien emplacement et écrire le nouveau. Les textes affichés utilisent `SCRIPT_NAME`.

## Tester sans casser la machine

**Ne jamais lancer le script sur la machine de développement** : il modifie dépôts, paquets,
noyau, GRUB, MOK et `/etc/hosts`. La machine de l'utilisateur a déjà les options EAC actives.

Environnement : l'éditeur tourne dans un Flatpak ; les commandes de l'hôte passent par
`host-spawn` (podman, toolbox, distrobox présents sur l'hôte ; pas de shellcheck installé).
Le dossier temporaire du bac à sable n'est pas visible de l'hôte : utiliser `~/.cache/fgf-tests/`.

- Syntaxe : `bash -n fedoragameforge.sh`
- Lint (doit rester propre) :
  `host-spawn podman run --rm -v "$PWD:/mnt:Z,ro" docker.io/koalaman/shellcheck:stable -x -e SC1091,SC2024,SC2016 /mnt/fedoragameforge.sh`
  (exclusions voulues : os-release, redirection vers notre propre journal, `$GRUB_…` littéral).
- Fonction isolée (le script est sourçable) :
  `bash -c 'source ./fedoragameforge.sh; detect_distro; parse_args --all; resolve_cli; declare -p WANT_STEAM GPU_VENDOR'`
- **Tests en conteneurs** : `~/.cache/fgf-tests/run-tests.sh <dépôt> <dossier_journaux> [images…]`
  (hors dépôt). Pour chaque image, en série : crée un utilisateur sudo, lance
  `--gpu=amd --perf --epic`, `steam_install`, une relance (idempotence), `--check`, `eac_lsm_arg`.
  Images : `registry.fedoraproject.org/fedora:45`, `docker.io/library/ubuntu:26.04`,
  `docker.io/library/debian:13`, `docker.io/library/archlinux:latest`,
  `registry.opensuse.org/opensuse/tumbleweed:latest`. Si le harnais a disparu, le recréer sur ce
  modèle ; ne jamais lancer les conteneurs en parallèle.
- Non testable en conteneur : pilotes Nvidia, EAC réel, MOK, GRUB. Pour cela : VM jetable
  (Nvidia exige un GPU Turing+ en passthrough) ou machine de test.

## Conventions

- Tout le texte affiché, les commentaires et le README sont **en français** ; vouvoiement
  dans les messages.
- `do_*` / `*_install` pour le travail, `module_*` pour l'orchestration, `nvidia_<distro>` pour
  les variantes de pilote. `local` partout, tableaux pour les listes, `--` avant les chemins dans
  `rm -rf`.
- Tout téléchargement passe par `download`, puis contrôle d'intégrité (somme ou `has_magic`).
- Pousser `SCRIPT_VERSION` à chaque changement de comportement.
- Un commit par modification cohérente ; `git add` par chemin explicite.

## État d'avancement

**v2.0.1 (2026-12-07)**, réécriture depuis la v1 (Fedora seul, menu à cases à cocher) :
- ✅ Assistant par questions + récapitulatif ; options CLI rétrocompatibles (+ `--fortnite`,
  `--gpu=`, `--nvidia-driver=`, `--rockstar`, `--ubisoft`, `--perf`, `--check`).
- ✅ Couche multi-distribution ; Steam, GE-Proton, Epic, Mesa et GameMode/MangoHud par famille.
- ✅ Nvidia : Fedora signed/rpmfusion, Ubuntu, Debian, Arch, openSUSE (expérimental).
- ✅ EAC v2 : BPF LSM, Debian/Ubuntu, Pop!_OS, `--check`, garde-fou signataire élargi.
- ✅ Modules isolés (un échec n'arrête plus la suite).
- ✅ Bugs v1 corrigés : course `grep -q`/pipefail, GPU via sysfs (pciutils absent au départ),
  `update-desktop-database` non garanti, dépôt Charm ajouté sans raison, télémétrie GTA
  rattachée à Steam (désormais à Rockstar), anciens noms dans les messages.
- ✅ Conteneurs Fedora 45, Ubuntu 26.04, Debian 13, Arch, openSUSE Tumbleweed : `--gpu=amd --perf
  --epic`, `steam_install`, relance (idempotence), `--check` → tout OK, aucun module en échec.
  Bug trouvé ainsi : l'image Arch n'a aucun bloc `[multilib]` (même commenté) → le script
  l'ajoute désormais s'il est absent.
- Harnais : sur openSUSE, sudoers impose `targetpw` (mot de passe root) ; le harnais ajoute
  `Defaults:t !targetpw, verifypw=any`. Un vrai utilisateur openSUSE tape simplement le mot de
  passe root à la demande de sudo.

### Chantiers ouverts / idées
- Valider sur matériel réel : Fedora + Nvidia signé + Fortnite ; Ubuntu 26.04 + Nvidia ;
  Fedora RPM Fusion (`kmodgenca`, `akmods --force`).
- Signataire exact des modules Nvidia Ubuntu dans `modinfo` (non vérifié ; d'où le repli
  `ubuntu_prebuilt_nvidia`). openSUSE : signataire des KMP signés et compatibilité EAC.
- Fedora signed : si le noyau du module n'est pas dans l'image ni dans les dépôts (ancienne
  version retirée), la transaction échoue ; envisager le tag `ogc-<fedora>` en repli.
- Ctrl+C pendant `run_step` laisse la commande en arrière-plan (dnf continue).
- Pas de `--dry-run`, pas de désinstallation globale.
- Pas de somme pour Epic/Rockstar/Ubisoft ; clé cosign non épinglée.
- GPU pré-Turing : aucune prise en charge (branche 580 à proposer par distribution).

## Journal des sessions

- **2026-12-07 (session 1)** : premier CLAUDE.md (v1).
- **2026-12-07 (session 2)** : recherche web (EAC v2, Epic Preview, Universal Blue, pilotes par
  distribution), inspection de l'image `akmods-nvidia-open` dans le registre, audit, réécriture v2,
  README v2, tests en conteneurs des 5 familles (tous verts après correctif multilib Arch).
