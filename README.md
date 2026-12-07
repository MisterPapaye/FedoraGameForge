# 🔥 Fedora Game Forge

[![License: MIT](https://img.shields.io/badge/License-MIT-16ac77.svg)](LICENSE)
[![Fedora 43+](https://img.shields.io/badge/Fedora-43%2B-51a2da.svg?logo=fedora&logoColor=white)](https://fedoraproject.org/)
[![Bash](https://img.shields.io/badge/Bash-TUI%20%2F%20CLI-4eaa25.svg?logo=gnu-bash&logoColor=white)]()

**Fedora Game Forge** (`fedoragameforge.sh`) prépare une installation Linux fraîche pour le jeu, en vous posant quelques questions : carte graphique, Fortnite ou non, Steam, GE-Proton, Ubisoft Connect, Rockstar, Epic Games Launcher. Rien n'est modifié avant le récapitulatif final, et le script peut être relancé sans risque.

Fedora Workstation 43+ est la plateforme principale. Ubuntu, Debian, Arch et openSUSE sont aussi pris en charge (voir [Distributions](#-distributions-prises-en-charge)).

> ⚠️ **À lire avant de lancer le script.** Pour jouer à **Fortnite avec une carte Nvidia sur Fedora**, le script **remplace le noyau** par celui qui correspond aux modules signés d'Universal Blue, puis **verrouille noyau et pilote** (`versionlock`). Tant que vous ne relancez pas `--nvidia`, vous ne recevez plus les mises à jour du noyau. Sans Fortnite, le pilote RPM Fusion classique est proposé par défaut, sans verrou. Voir [Pilotes Nvidia](#-pilotes-nvidia).

---

## 📑 Sommaire

- [Fonctionnalités](#-fonctionnalités)
- [Distributions prises en charge](#-distributions-prises-en-charge)
- [Installation](#-installation)
- [Utilisation](#-utilisation)
- [Fortnite et Easy Anti-Cheat Linux v2](#-fortnite-et-easy-anti-cheat-linux-v2)
- [Pilotes Nvidia](#-pilotes-nvidia)
- [Steam, GE-Proton et launchers](#-steam-ge-proton-et-launchers)
- [Epic Games Launcher](#-epic-games-launcher)
- [Fichiers créés et modifiés](#-fichiers-créés-et-modifiés)
- [Retour arrière](#-retour-arrière)
- [Dépannage](#-dépannage)
- [Sécurité et limites connues](#-sécurité-et-limites-connues)
- [Licence](#-licence)

---

## ✨ Fonctionnalités

- 💬 **Assistant par questions :** quelle carte graphique (Nvidia, AMD, Intel) ? Fortnite ? Steam ? GE-Proton ? Ubisoft Connect dans Steam ? Rockstar ? Epic ? Puis un récapitulatif à valider. Toutes les actions existent aussi en options, utilisables sans terminal interactif.
- 🎨 **Interface :** [Gum](https://github.com/charmbracelet/gum) quand il est disponible dans les dépôts officiels, sinon affichage Bash simple.
- 🔁 **Idempotent :** chaque étape vérifie l'état existant (paquets, version de GE-Proton, entrée `hosts`, installateurs, raccourcis Steam).
- 🧱 **Modules isolés :** si un module échoue (un launcher dont l'URL a changé, par exemple), les suivants s'exécutent quand même ; les échecs sont listés à la fin.
- 🎮 **Fortnite (EAC Linux v2) :** options de démarrage exigées par Epic, ajout automatique du BPF LSM s'il manque, pilote Nvidia signé par une clé reconnue, rapport de conformité (`--check`).
- 🟢 **Pilotes graphiques :** Nvidia selon la distribution (Universal Blue signé ou RPM Fusion sur Fedora, `ubuntu-drivers` sur Ubuntu…), Mesa/Vulkan 32 et 64 bits pour AMD et Intel.
- 🚀 **Steam, GE-Proton (vérifié en SHA-512), Rockstar et Ubisoft Connect** comme jeux non-Steam avec GE-Proton pré-assigné, **Epic Games Launcher** natif (AppImage ou `.deb` officiel).
- 🧾 **Traçabilité :** journal complet dans `/tmp/fedora-gaming-setup.log`, sauvegardes avant chaque modification de fichier sensible.

---

## 🐧 Distributions prises en charge

| Distribution | Steam / GE-Proton / launchers / Epic | Pilote Nvidia | Fortnite (EAC v2) |
|---|---|---|---|
| **Fedora Workstation 43+** | ✅ | ✅ Universal Blue signé ou RPM Fusion | ✅ automatique (AMD, Intel, Nvidia signé) |
| **Ubuntu 22.04+** (et dérivées : Mint, Pop!_OS…) | ✅ (Steam : `.deb` Valve ; Epic : `.deb`) | ✅ `ubuntu-drivers` (précompilé, signé Canonical) | ✅ automatique ; Epic annonce Ubuntu 26.04+ |
| **Debian 12+** | ✅ (Steam : `.deb` Valve ; Epic : `.deb`) | ⚠️ DKMS (`contrib non-free` requis) | ✅ AMD / Intel ; ❌ Nvidia (DKMS signé localement) |
| **Arch** (et dérivées) | ✅ (active `multilib`, `pacman -Syu`) | ⚠️ `nvidia-open` | ❌ noyau non signé par une clé reconnue ; CachyOS : `sudo eac-setup` |
| **openSUSE Tumbleweed** | ✅ | 🧪 expérimental (KMP signés G07) | ⚠️ instructions manuelles |
| Silverblue, Kinoite, Bazzite (atomiques) | ❌ | ❌ | Bazzite : `ujust check-anticheat --set-kargs` |
| SteamOS / Steam Deck | ❌ | — | ❌ refusé par Epic |

Les dérivées sont reconnues via `ID_LIKE` et prises en charge au mieux. Les familles autres que Fedora sont testées en conteneur ; elles n'ont pas encore été validées sur une vraie machine.

**Prérequis communs :** architecture `x86_64`, un compte utilisateur avec `sudo`. **Ne lancez jamais le script en root ni avec `sudo ./...`** : il refuse de démarrer et demande `sudo` lui-même quand c'est nécessaire.

---

## 🚀 Installation

```bash
git clone https://github.com/misterPapaye/FedoraGameForge.git
cd FedoraGameForge
chmod +x fedoragameforge.sh
```

Lisez le script avant de l'exécuter : il modifie le système (dépôts, paquets, éventuellement noyau et options de démarrage).

---

## 🕹️ Utilisation

**Mode assistant** (recommandé) :

```bash
./fedoragameforge.sh
```

Questions posées, dans l'ordre :

1. Quelle carte graphique utilisez-vous pour jouer ? (la carte détectée est proposée par défaut)
2. Voulez-vous jouer à Fortnite (EAC v2) ? (uniquement là où c'est faisable)
3. Quel pilote installer ? (sur Fedora avec Nvidia : RPM Fusion, Universal Blue signé, ou ne rien toucher)
4. GameMode et MangoHud ?
5. Steam ? puis GE-Proton, Ubisoft Connect dans Steam, Rockstar dans Steam (et blocage de la télémétrie Rockstar)
6. Epic Games Launcher ?
7. Récapitulatif, puis confirmation.

**Mode options** (scripts, réinstallations) :

```bash
./fedoragameforge.sh --all                  # tout sauf EAC (Nvidia après confirmation)
./fedoragameforge.sh --fortnite             # Epic + options EAC v2 (+ Nvidia signé si carte Nvidia)
./fedoragameforge.sh --steam --ubisoft      # modules précis
./fedoragameforge.sh --nvidia               # mettre à jour / réinstaller le pilote Nvidia
./fedoragameforge.sh --check                # état des prérequis EAC v2, sans rien modifier
```

| Option | Effet |
|---|---|
| `--all` | Steam, GE-Proton, Rockstar, Ubisoft, Epic, GameMode/MangoHud et pilotes de la carte détectée (Nvidia après confirmation). N'inclut **pas** EAC. |
| `--fortnite` | Epic Games Launcher et options EAC v2 ; avec une carte Nvidia, pilote signé reconnu. |
| `--gpu=nvidia\|amd\|intel` | Installe les pilotes de cette carte. |
| `--nvidia` | Pilotes Nvidia. Sur Fedora : modules signés Universal Blue (à relancer pour mettre à jour noyau et pilote ensemble). |
| `--nvidia-driver=signed\|rpmfusion` | Fedora : choisit le pilote Nvidia. |
| `--no-nvidia` | Exclut Nvidia, y compris de `--all` et `--fortnite`. |
| `--base` | Dépôts et dépendances seulement. |
| `--perf` | GameMode et MangoHud (toujours inclus en mode options). |
| `--steam` | Steam et GE-Proton. |
| `--launchers` | Rockstar Games Launcher et Ubisoft Connect dans Steam. |
| `--rockstar`, `--ubisoft` | Un seul des deux launchers. |
| `--epic` | Epic Games Launcher. |
| `--eac` | Options noyau Easy Anti-Cheat Linux v2. |
| `--eac-revert` | Retire ces options. |
| `--check` | Affiche l'état Secure Boot, TPM, IOMMU, lockdown, BPF LSM, kexec et clés MOK, puis quitte. |
| `--no-gta-hosts` | Ne modifie pas `/etc/hosts` avec Rockstar. |
| `-h`, `--help` | Aide. |

**Variables d'environnement :**

- `UBLUE_NVIDIA_IMAGE=<image OCI>` : utiliser une autre image que `ghcr.io/ublue-os/akmods-nvidia-open:main-<version de Fedora>`.
- `EPIC_NO_SANDBOX=1` : ajouter `--no-sandbox` au lanceur Epic AppImage (affaiblit la sécurité).

Le module de base (dépôts et dépendances) est toujours exécuté, car les autres en dépendent.

---

## 🛡️ Fortnite et Easy Anti-Cheat Linux v2

Depuis le 2 décembre 2026, Fortnite est jouable sous Linux (bêta), via Proton, grâce à **Easy Anti-Cheat Linux v2**. EAC v2 ne charge aucun module noyau : il s'appuie sur des fonctions de sécurité du noyau et vérifie a posteriori le journal du démarrage mesuré (TPM). Il exige :

- **Dans l'UEFI :** Secure Boot, TPM 2.0 (fTPM / PTT accepté), IOMMU (AMD-Vi / VT-d).
- **Un noyau et des modules signés par une clé reconnue par Epic** : Canonical, Fedora, Universal Blue, Debian, openSUSE/SUSE, Rocky, Alma, et l'autorité Microsoft qui signe le shim. **Toutes les clés MOK enrôlées doivent aussi être reconnues** : une clé locale (akmods, DKMS, VirtualBox) fait échouer EAC.
- **Des options de démarrage** : `lockdown=integrity iommu.passthrough=0 intel_iommu=on sysctl.kernel.kexec_load_disabled=1`, et le **BPF LSM** actif (`lsm=…,bpf` si besoin). `intel_iommu=on` est exigé même sur AMD.

Ce que fait le script (`--eac`, ou « oui » à la question Fortnite) :

- **Fedora :** ajoute les options à tous les noyaux avec `grubby`.
- **Ubuntu / Debian :** écrit `/etc/default/grub.d/eac.cfg` puis lance `update-grub` (Pop!_OS : `kernelstub`).
- **BPF LSM :** si `/sys/kernel/security/lsm` ne contient pas `bpf`, ajoute `lsm=<liste du noyau>,bpf`, construite à partir de `CONFIG_LSM`. Il n'invente jamais une liste : une liste fausse peut désactiver SELinux ou AppArmor.
- **Garde-fou Nvidia :** si le module Nvidia installé n'est pas signé par une clé reconnue, les options ne sont **pas** appliquées (le lockdown provoquerait un écran noir).
- **Arch, openSUSE :** affiche la marche à suivre (CachyOS : `sudo eac-setup`).

Ensuite : activez Secure Boot, TPM et IOMMU dans l'UEFI, redémarrez, lancez `./fedoragameforge.sh --check`, puis installez Fortnite depuis l'Epic Games Launcher et acceptez l'installation du service Easy Anti-Cheat.

- **Effets :** kernel lockdown (modules non signés refusés, hibernation bloquée), IOMMU strict (le passthrough de périphériques vers des VM peut en pâtir).
- **Annulation :** `./fedoragameforge.sh --eac-revert`, puis redémarrage.
- **Non pris en charge par Epic :** Steam Deck / SteamOS, tournois.

---

## 🟢 Pilotes Nvidia

| Distribution | Ce qu'installe le script | Compatible EAC v2 |
|---|---|---|
| Fedora : **Universal Blue signé** | Modules `kmod-nvidia` pré-signés extraits de `ghcr.io/ublue-os/akmods-nvidia-open`, avec le noyau correspondant ; noyau et pilote verrouillés | ✅ |
| Fedora : **RPM Fusion** | `akmod-nvidia` (compilé localement, suit les mises à jour du noyau), clé akmods enrôlée si Secure Boot est actif | ❌ |
| Ubuntu | `ubuntu-drivers install` (pilote recommandé, précompilé et signé par Canonical) + bibliothèques 32 bits | ✅ si précompilé |
| Debian | `nvidia-driver` (DKMS) + bibliothèques 32 bits | ❌ |
| Arch | `nvidia-open` (ou `nvidia-open-dkms` avec d'autres noyaux), `lib32-nvidia-utils` | ❌ |
| openSUSE Tumbleweed | Dépôt NVIDIA, `nvidia-open-driver-G07-signed-kmp-meta` (expérimental) | non vérifié |

Les modules « open » ne gèrent que les GTX 16xx, les RTX 20xx et les cartes plus récentes. Pour une carte plus ancienne, le script ne touche pas aux pilotes.

### Fedora + Universal Blue : ce que fait le script

1. Télécharge l'image OCI correspondant à votre version de Fedora et **vérifie sa signature** avec `cosign`.
2. Extrait le module `kmod-nvidia`, les paquets du pilote (dont les bibliothèques 32 bits) et, si besoin, le **noyau correspondant**.
3. Affiche l'**aperçu de la transaction DNF** (dont les paquets supprimés) et demande confirmation.
4. Installe, vérifie que le module est **bien signé par Universal Blue** (sinon il s'arrête avant le redémarrage), puis purge les akmods locaux.
5. Reconstruit l'initramfs, ajoute les options de démarrage Nvidia, définit le nouveau noyau par défaut.
6. **Verrouille** noyau et pilote avec `dnf versionlock`.
7. Importe la clé MOK Universal Blue (empreinte vérifiée ; vous choisissez un mot de passe temporaire) et affiche un rapport Secure Boot.

**Ce que cela implique :** plus de mises à jour du noyau Fedora tant que le verrou est actif (relancez `./fedoragameforge.sh --nvidia` pour mettre à jour noyau et pilote ensemble) ; vous faites confiance à Universal Blue pour les modules et la clé MOK. Si la vérification de signature échoue, **répondez non** à la question de poursuite.

**Au premier redémarrage :** dans MOK Manager, **Enroll MOK → Continue → Yes**, avec le mot de passe choisi (clavier souvent en QWERTY à ce stade). Vérifiez `nvidia-smi`, puis activez Secure Boot.

Un instantané de la liste des paquets est enregistré avant la transaction dans `~/.local/share/fedora-gaming-setup/packages-before-nvidia-*.txt`.

---

## 🎮 Steam, GE-Proton et launchers

- **Steam :** RPM Fusion (Fedora), paquet `.deb` officiel de Valve (Ubuntu, Debian ; l'architecture i386 est ajoutée), dépôt `multilib` (Arch, activé après confirmation), dépôt non-OSS (openSUSE).
- **GE-Proton :** dernière version stable dans `compatibilitytools.d`, après vérification de la somme SHA-512 publiée avec l'archive.
- Installez à la main dans Steam les runtimes **Proton BattlEye Runtime** (`steam://install/1161040`) et **Proton EasyAntiCheat Runtime** (`steam://install/1826330`).

### Rockstar Games Launcher et Ubisoft Connect

Chacun est proposé séparément. Le flux se fait en trois temps :

1. Le script télécharge les installateurs dans `~/Games/Launchers`, puis les ajoute à Steam comme jeux non-Steam avec GE-Proton. Il faut qu'un profil Steam existe : le script propose de lancer Steam pour vous connecter. Steam est fermé le temps de la modification (avec votre accord).
2. Dans Steam, lancez **une fois** chaque installateur et menez l'installation à terme, puis quittez le launcher.
3. Exécutez `~/Games/Launchers/switch-to-installed.sh` pour que les raccourcis pointent vers les launchers installés (le même préfixe Wine est conservé).

Un choix de Proton fait à la main pour un raccourci est respecté.

**GTA V :** le mode histoire fonctionne ; **GTA Online reste bloqué** sous Linux (BattlEye non activé pour Proton par Rockstar). Avec Rockstar, le script peut ajouter `0.0.0.0 prod.telemetry.ros.rockstargames.com` à `/etc/hosts` (sauvegarde dans `/etc/hosts.fgs-backup`). L'assistant vous le demande (non par défaut) ; en mode options, c'est fait sauf avec `--no-gta-hosts`. Cette ligne bloque la télémétrie et **ne débloque pas GTA Online**.

---

## 🧰 Epic Games Launcher

Epic distribue un launcher natif Linux (« Epic Games Launcher Preview ») depuis octobre 2026 : AppImage pour Fedora et les autres distributions, `.deb` pour Ubuntu et Debian. Le script prend le format adapté :

- **Ubuntu / Debian :** paquet `.deb` officiel installé avec `apt`.
- **Autres :** AppImage dans `~/.local/bin/`, icône et classe de fenêtre extraites, entrée `.desktop`.

Le launcher fait tourner les jeux Windows avec son propre Proton (téléchargé au premier lancement d'un jeu). Fortnite s'installe depuis le launcher, qui installe aussi le service Easy Anti-Cheat v2.

---

## 🗂️ Fichiers créés et modifiés

| Emplacement | Contenu |
|---|---|
| `/tmp/fedora-gaming-setup.log` | Journal d'exécution. |
| `~/.local/share/fedora-gaming-setup/` | Version de GE-Proton (`ge-tag`, `ge-dir`), paquets verrouillés, instantanés des paquets, `steam_shortcuts.py`, venv Python, `eac-lsm`, `epic-deb-pkg`. |
| `~/.cache/fedora-gaming-setup/` | Fichiers temporaires. |
| `~/Games/Launchers/` | Installateurs Rockstar/Ubisoft et `switch-to-installed.sh`. |
| `<Steam>/compatibilitytools.d/` | GE-Proton. |
| `<Steam>/userdata/*/config/shortcuts.vdf` | Raccourcis non-Steam (copie `.bak-<date>` avant modification). |
| `<Steam>/config/config.vdf` | Association des raccourcis à GE-Proton (copie `.bak-<date>`). |
| `~/.local/bin/EpicGamesLauncher.AppImage` | Epic Games Launcher (hors Ubuntu/Debian). |
| `~/.local/share/applications/epic-games-launcher.desktop` | Entrée de menu (AppImage). |
| `/etc/hosts` | Ligne Rockstar (sauvegarde : `/etc/hosts.fgs-backup`). |
| `/etc/yum.repos.d/ublue-fedora-nvidia.repo` | Fedora : dépôt négativo17, **désactivé** par défaut. |
| `/etc/dracut.conf.d/99-ublue-nvidia.conf` | Fedora : pilotes Nvidia dans l'initramfs. |
| `/etc/default/grub.d/eac.cfg` | Ubuntu/Debian : options EAC v2. |
| `/etc/pacman.conf` | Arch : `multilib` activé (sauvegarde : `/etc/pacman.conf.fgs-backup`). |

---

## ↩️ Retour arrière

Il n'existe pas encore de commande de désinstallation globale :

- **Options EAC :** `./fedoragameforge.sh --eac-revert`, puis redémarrer.
- **Ligne `hosts` :** `sudo sed -i '/# fedora-gaming-setup/d' /etc/hosts` (ou restaurer `/etc/hosts.fgs-backup`).
- **Verrou noyau/pilote (Fedora) :** `sudo dnf versionlock delete <paquet>` pour chaque paquet de `~/.local/share/fedora-gaming-setup/locked-packages.txt`.
- **Raccourcis Steam :** restaurez les fichiers `shortcuts.vdf.bak-*` et `config.vdf.bak-*` (Steam fermé).
- **Epic :** AppImage et `.desktop` à supprimer, ou `sudo apt remove <paquet>` (nom dans `epic-deb-pkg`).
- **Clé MOK :** voir les instructions affichées par le script (`mokutil --delete`). Gardez les clés de la distribution et d'Universal Blue.

---

## 🔧 Dépannage

- **Un module échoue :** les autres continuent ; le récapitulatif liste les modules en échec. Consultez `/tmp/fedora-gaming-setup.log`, puis relancez le module seul.
- **« Empreinte de la clé Universal Blue inattendue » :** arrêt volontaire. Ne contournez pas ce contrôle sans avoir vérifié l'origine de la clé.
- **« Espace insuffisant sur /boot » :** supprimez un ancien noyau (`sudo dnf remove kernel-core-<version>`), en gardant celui en cours d'utilisation.
- **« Le module nvidia installé n'est pas signé par Universal Blue » :** ne redémarrez pas avec Secure Boot actif. Relancez `--nvidia` ou examinez le journal.
- **Options EAC « NON appliquées » :** le pilote Nvidia est signé par une clé locale. Installez un pilote signé reconnu (Fedora : `--nvidia` ; Ubuntu : `ubuntu-drivers`).
- **Fortnite refuse de démarrer :** `./fedoragameforge.sh --check` ; chaque ligne doit être `[OK]`, et aucune clé MOK personnelle ne doit rester enrôlée.
- **Aucun profil Steam :** lancez Steam, connectez-vous, attendez la bibliothèque, quittez Steam, puis relancez `./fedoragameforge.sh --ubisoft` (ou `--rockstar`).
- **Debian, « nvidia-driver introuvable » :** ajoutez `contrib non-free` à vos sources APT.

---

## 🔒 Sécurité et limites connues

**Ce qui est vérifié :** signature de l'image Nvidia (`cosign`), empreinte de la clé MOK, SHA-512 de GE-Proton, signature du module installé avant redémarrage, signataire du pilote Nvidia avant les options EAC.

**Ce qui ne l'est pas :**

- Les installateurs Rockstar et Ubisoft ne sont contrôlés que par leur type de fichier (exécutable Windows).
- L'Epic Games Launcher (AppImage ou `.deb`) n'a pas de somme de contrôle publiée ; l'AppImage est **exécutée** pour en extraire l'icône.
- La clé `cosign` est récupérée depuis la branche principale du dépôt Universal Blue, sans empreinte épinglée.

**Autres limites :**

- Pas de `--dry-run` ni de désinstallation complète.
- Ubuntu, Debian, Arch et openSUSE : testés en conteneur seulement ; le pilote Nvidia openSUSE est expérimental.
- Le launcher Epic est en préversion : son URL peut changer.
- Messages et documentation en français uniquement.

Les contributions et signalements sont les bienvenus via les issues.

---

## 📄 Licence

Distribué sous licence [MIT](LICENSE).
