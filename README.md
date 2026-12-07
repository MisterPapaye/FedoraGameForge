# 🔥 Fedora Game Forge

[![License: MIT](https://img.shields.io/badge/License-MIT-16ac77.svg)](LICENSE)
[![Fedora 43+](https://img.shields.io/badge/Fedora-43%2B-51a2da.svg?logo=fedora&logoColor=white)](https://fedoraproject.org/)
[![Bash](https://img.shields.io/badge/Bash-TUI%20%2F%20CLI-4eaa25.svg?logo=gnu-bash&logoColor=white)]()

**Fedora Game Forge** (`fedoragameforge.sh`) est un script Bash relançable sans risque, avec une interface terminal interactive (TUI) et des options CLI, qui prépare une installation fraîche de **Fedora Workstation 43+** pour le jeu : Steam, GE-Proton, launchers tiers et, en option, pilotes Nvidia pré-signés compatibles Secure Boot.

> ⚠️ **À lire avant de lancer le script.** Le module Nvidia **remplace le noyau Fedora** par celui qui correspond aux modules signés d'une image communautaire, puis **verrouille le noyau et le pilote** (`versionlock`). Tant que vous ne relancez pas `--nvidia`, vous ne recevez plus les mises à jour de sécurité du noyau. C'est un choix assumé, mais c'est un vrai compromis : voir [Module Nvidia](#-module-nvidia--à-lire-attentivement). Tous les autres modules sont bien moins intrusifs.

---

## 📑 Sommaire

- [Fonctionnalités](#-fonctionnalités)
- [Prérequis](#-prérequis)
- [Installation](#-installation)
- [Utilisation](#-utilisation)
- [Détail des modules](#-détail-des-modules)
- [Module Nvidia](#-module-nvidia--à-lire-attentivement)
- [Anti-triche (EAC)](#-anti-triche-eac-linux-v2)
- [Launchers Rockstar et Ubisoft](#-launchers-rockstar-et-ubisoft-connect)
- [Fichiers créés et modifiés](#-fichiers-créés-et-modifiés)
- [Retour arrière](#-retour-arrière)
- [Dépannage](#-dépannage)
- [Sécurité et limites connues](#-sécurité-et-limites-connues)
- [Licence](#-licence)

---

## ✨ Fonctionnalités

- 🎨 **Interface TUI et CLI :** [Gum](https://github.com/charmbracelet/gum) pour les menus et spinners, avec repli automatique en Bash pur. Toutes les actions sont aussi disponibles par options, y compris sans terminal interactif.
- 🔁 **Idempotent :** chaque étape vérifie l'état existant avant d'agir (paquets installés, version de GE-Proton, entrée `hosts`, installateurs déjà téléchargés). Relancer le script est sans danger.
- 🟢 **Pilotes Nvidia pré-signés (optionnel) :** extraction des modules noyau depuis l'image OCI `ghcr.io/ublue-os/akmods-nvidia-open`, vérification de la signature avec `cosign`, contrôle de l'empreinte de la clé MOK Universal Blue, enrôlement MOK et verrouillage du couple noyau/pilote. Pilote **open** uniquement : GTX 16xx, RTX 20xx et plus récents.
- 🛡️ **Options noyau pour Easy Anti-Cheat Linux v2 (optionnel) :** appliquées uniquement si le module Nvidia installé est bien signé, pour éviter un écran noir dû au kernel lockdown.
- 🎮 **Steam et GE-Proton :** Steam via DNF (RPM Fusion), dernière version stable de GE-Proton avec vérification SHA-512.
- 🚀 **Launchers tiers :**
  - **Rockstar Games Launcher et Ubisoft Connect :** téléchargement des installateurs officiels, ajout dans Steam comme jeux non-Steam avec GE-Proton pré-assigné, et script compagnon `switch-to-installed.sh` pour basculer vers les exécutables installés.
  - **Epic Games Launcher (AppImage, préversion) :** téléchargement, extraction de l'icône et entrée `.desktop` pour GNOME. Ce module dépend de la disponibilité de l'AppImage côté Epic : voir [limites connues](#-sécurité-et-limites-connues).
- 🧾 **Traçabilité :** journal complet dans `/tmp/fedora-gaming-setup.log`, sauvegardes avant chaque modification de fichier sensible.

---

## 📋 Prérequis

- **Système :** Fedora Workstation 43 ou supérieur, architecture `x86_64`. Les éditions atomiques (Silverblue, Kinoite, Bazzite) ne sont **pas** prises en charge.
- **Droits :** un compte utilisateur standard avec `sudo`. **Ne lancez jamais le script en root ni avec `sudo ./...`** : il refuse de démarrer et demande `sudo` lui-même quand c'est nécessaire.
- **Réseau :** accès à GitHub, RPM Fusion et, selon les modules, `ghcr.io` et les sites des éditeurs de launchers.
- **Module Nvidia :** carte Nvidia de génération Turing ou plus récente et au moins 300 Mo libres sur `/boot`.
- **EAC v2 :** Secure Boot, TPM 2.0 et IOMMU activés dans l'UEFI (voir [plus bas](#-anti-triche-eac-linux-v2)).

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

**Mode interactif** (menu avec cases à cocher) :

```bash
./fedoragameforge.sh
```

**Mode CLI** :

```bash
./fedoragameforge.sh --all                # Base, Steam, launchers, Epic (+ Nvidia si GPU détecté)
./fedoragameforge.sh --all --no-nvidia    # idem, sans Nvidia
./fedoragameforge.sh --steam --launchers  # modules précis
./fedoragameforge.sh --nvidia             # mettre à jour / réinstaller le pilote signé
```

| Option | Effet |
|---|---|
| `--all` | Dépôts, Steam + GE-Proton, launchers, Epic (+ Nvidia si un GPU Nvidia est détecté). N'inclut **pas** `--eac`. |
| `--nvidia` | Pilotes Nvidia signés Universal Blue. À relancer pour mettre à jour noyau et pilote ensemble. |
| `--no-nvidia` | Exclut Nvidia, y compris de `--all`. |
| `--base` | RPM Fusion Free/Non-Free et dépendances. |
| `--steam` | Steam et GE-Proton. |
| `--launchers` | Rockstar Games Launcher et Ubisoft Connect. |
| `--epic` | Epic Games Launcher (AppImage). |
| `--eac` | Options noyau pour Easy Anti-Cheat Linux v2. |
| `--eac-revert` | Retire ces options. |
| `--no-gta-hosts` | Ne modifie pas `/etc/hosts` (voir [ci-dessous](#-module-steam-et-ge-proton)). |
| `-h`, `--help` | Aide. |

**Variables d'environnement :**

- `UBLUE_NVIDIA_IMAGE=<image OCI>` : utiliser une autre image que `ghcr.io/ublue-os/akmods-nvidia-open:main-<version de Fedora>`.
- `EPIC_NO_SANDBOX=1` : ajouter `--no-sandbox` au lanceur Epic (affaiblit la sécurité, à n'utiliser que si nécessaire).

Le module « Base » (RPM Fusion et dépendances) est toujours exécuté, car les autres en dépendent.

---

## 🧩 Détail des modules

### 📦 Module Base

Installe RPM Fusion Free et Non-Free, puis `curl`, `wget`, `jq`, `unzip`, `python3`, `fuse`, `gamemode`, `mangohud`, `pciutils`, `mokutil`, `openssl`, `dnf5-plugins` (nécessaire à `versionlock`).

### 🎮 Module Steam et GE-Proton

- Installe Steam depuis RPM Fusion.
- Télécharge la dernière version stable de GE-Proton dans `compatibilitytools.d`, après vérification de la somme SHA-512 publiée avec l'archive.
- **Fichier `hosts` :** par défaut, le script ajoute `0.0.0.0 prod.telemetry.ros.rockstargames.com` à `/etc/hosts` (sauvegarde créée dans `/etc/hosts.fgs-backup`). Cette ligne bloque la télémétrie Rockstar ; elle **ne débloque pas GTA Online**. Passez `--no-gta-hosts` si vous ne voulez pas de cette modification.
- **GTA V :** le mode histoire fonctionne. GTA Online reste **bloqué sous Linux**, car Rockstar n'a pas activé BattlEye pour Proton.
- Installez à la main dans Steam les runtimes **Proton BattlEye Runtime** (`steam://install/1161040`) et **Proton EasyAntiCheat Runtime** (`steam://install/1826330`) : le script ne le fait pas à votre place.

### 🧰 Module Epic Games Launcher

Télécharge l'AppImage dans `~/.local/bin/`, en extrait l'icône et la classe de fenêtre, et crée une entrée `.desktop` pour GNOME. Voir les [limites connues](#-sécurité-et-limites-connues).

---

## 🟢 Module Nvidia : à lire attentivement

### Ce que fait le script

1. Télécharge l'image OCI Universal Blue correspondant à votre version de Fedora et **vérifie sa signature** avec `cosign`.
2. Extrait le module `kmod-nvidia`, les paquets pilotes et, si besoin, le **noyau correspondant** au module.
3. Affiche l'**aperçu de la transaction DNF** (dont les paquets supprimés) et vous demande confirmation avant de l'appliquer.
4. Installe, vérifie que le module est **bien signé par Universal Blue** (sinon il s'arrête avant le redémarrage), puis purge les akmods locaux.
5. Reconstruit l'initramfs, ajoute les options de démarrage Nvidia, définit le nouveau noyau par défaut.
6. **Verrouille** noyau et pilote avec `dnf versionlock`.
7. Importe la clé MOK Universal Blue (vous choisissez un mot de passe temporaire) et affiche un rapport Secure Boot.

### Ce que cela implique

- **Plus de mises à jour du noyau Fedora** tant que le verrou est actif. Pour mettre à jour noyau et pilote ensemble : relancez `./fedoragameforge.sh --nvidia`.
- Le noyau installé vient de l'image communautaire, qui peut être en retard sur celui des dépôts Fedora.
- Vous faites confiance à Universal Blue pour les modules et la clé MOK. Le script verrouille ce qu'il peut (signature de l'image, empreinte de la clé), mais ne supprime pas cette dépendance.
- Si la vérification de signature échoue, le script vous propose de continuer malgré tout : **répondez non**, sauf si vous savez exactement pourquoi.

### Au premier redémarrage

1. Dans MOK Manager : **Enroll MOK → Continue → Yes**, avec le mot de passe choisi (attention, clavier souvent en QWERTY à ce stade).
2. Vérifiez `nvidia-smi`.
3. Activez ensuite Secure Boot dans l'UEFI si ce n'était pas déjà fait.

Un instantané de la liste des paquets est enregistré avant la transaction dans `~/.local/share/fedora-gaming-setup/packages-before-nvidia-*.txt`.

---

## 🛡️ Anti-triche (EAC Linux v2)

```bash
./fedoragameforge.sh --eac
```

Ajoute à **tous** les noyaux : `lockdown=integrity iommu.passthrough=0 intel_iommu=on sysctl.kernel.kexec_load_disabled=1`.

- **Effets :** kernel lockdown (modules non signés refusés, hibernation bloquée).
- **Garde-fou :** si le module Nvidia installé n'est pas signé par Universal Blue, les options ne sont **pas** appliquées. Lancez d'abord `--nvidia`.
- **Clés MOK :** EAC v2 exige que toutes les clés MOK enrôlées soient reconnues. Le script affiche vos clés et la marche à suivre pour retirer une clé personnelle (jamais de `mokutil --reset`).
- **UEFI :** activez Secure Boot, TPM 2.0 (fTPM / PTT) et IOMMU.
- **Note :** `intel_iommu=on` n'a aucun effet sur un processeur AMD ; il est sans danger.
- **Annulation :** `./fedoragameforge.sh --eac-revert`, puis redémarrage.

Le script ne configure rien de spécifique pour BattlEye en dehors de la recommandation d'installer le runtime Steam.

---

## 🚀 Launchers Rockstar et Ubisoft Connect

Le flux se fait en trois temps :

1. Le script télécharge les installateurs dans `~/Games/Launchers`, puis les ajoute à Steam comme jeux non-Steam avec GE-Proton. Il faut qu'un profil Steam existe : lancez Steam et connectez-vous une fois, le script vous le propose si besoin. Steam est fermé le temps de la modification (avec votre accord).
2. Dans Steam, lancez **une fois** chaque installateur et menez l'installation à terme, puis quittez le launcher.
3. Exécutez `~/Games/Launchers/switch-to-installed.sh` pour que les raccourcis pointent vers les launchers installés (le même préfixe Wine est conservé).

Si le choix de Proton a été modifié à la main pour un raccourci, le script le respecte.

---

## 🗂️ Fichiers créés et modifiés

| Emplacement | Contenu |
|---|---|
| `/tmp/fedora-gaming-setup.log` | Journal d'exécution. |
| `~/.local/share/fedora-gaming-setup/` | Version de GE-Proton, liste des paquets verrouillés, instantanés des paquets, script `steam_shortcuts.py`, venv Python. |
| `~/.cache/fedora-gaming-setup/` | Fichiers temporaires. |
| `~/Games/Launchers/` | Installateurs Rockstar/Ubisoft et `switch-to-installed.sh`. |
| `<Steam>/compatibilitytools.d/` | GE-Proton. |
| `<Steam>/userdata/*/config/shortcuts.vdf` | Raccourcis non-Steam (copie `.bak-<date>` créée avant modification). |
| `<Steam>/config/config.vdf` | Association des raccourcis à GE-Proton (copie `.bak-<date>`). |
| `~/.local/bin/EpicGamesLauncher.AppImage` | Epic Games Launcher. |
| `~/.local/share/applications/epic-games-launcher.desktop` | Entrée de menu GNOME. |
| `/etc/hosts` | Ligne Rockstar (sauvegarde : `/etc/hosts.fgs-backup`). |
| `/etc/yum.repos.d/ublue-fedora-nvidia.repo` | Dépôt négativo17, **désactivé** par défaut. |
| `/etc/dracut.conf.d/99-ublue-nvidia.conf` | Pilotes Nvidia dans l'initramfs. |

---

## ↩️ Retour arrière

Il n'existe pas encore de commande de désinstallation globale. Voici ce qui est possible aujourd'hui :

- **Options EAC :** `./fedoragameforge.sh --eac-revert`, puis redémarrer.
- **Ligne `hosts` :** `sudo sed -i '/# fedora-gaming-setup/d' /etc/hosts` (ou restaurer `/etc/hosts.fgs-backup`).
- **Verrou noyau/pilote :** `sudo dnf versionlock list`, puis `sudo dnf versionlock delete <paquet>` pour chaque paquet de `~/.local/share/fedora-gaming-setup/locked-packages.txt`. Vous retrouvez alors les mises à jour normales de Fedora.
- **Raccourcis Steam :** restaurez les fichiers `shortcuts.vdf.bak-*` et `config.vdf.bak-*` (Steam fermé).
- **Epic :** supprimez l'AppImage et le fichier `.desktop`.
- **Clé MOK :** voir les instructions affichées par le script (`mokutil --delete`). Gardez les clés Fedora et Universal Blue.

---

## 🔧 Dépannage

- **Le script s'arrête sur une erreur :** les dernières lignes du journal sont affichées. Consultez `/tmp/fedora-gaming-setup.log` ; chaque étape y est détaillée.
- **« Empreinte de la clé Universal Blue inattendue » :** le script s'arrête volontairement. Ne contournez pas ce contrôle sans avoir vérifié l'origine de la clé.
- **« Espace insuffisant sur /boot » :** supprimez un ancien noyau (`sudo dnf remove kernel-core-<version>`), en conservant celui qui est en cours d'utilisation.
- **« Le module nvidia installé n'est pas signé par Universal Blue » :** ne redémarrez pas avec Secure Boot actif. Relancez `--nvidia` ou examinez le journal.
- **Aucun profil Steam :** lancez Steam, connectez-vous, attendez la bibliothèque, quittez Steam, puis relancez `./fedoragameforge.sh --launchers`.
- **Un téléchargement échoue (launchers, Epic) :** l'éditeur a probablement changé l'URL. L'échec arrête actuellement tout le script : relancez le module concerné seul une fois le problème réglé, ou ouvrez une issue.

---

## 🔒 Sécurité et limites connues

**Ce qui est vérifié :** signature de l'image Nvidia (`cosign`), empreinte de la clé MOK, SHA-512 de GE-Proton, signature du module installé avant redémarrage.

**Ce qui ne l'est pas :**

- Les installateurs Rockstar et Ubisoft ne sont contrôlés que par le type de fichier (exécutable Windows), pas par une somme de contrôle.
- L'AppImage Epic n'a pas de vérification d'intégrité et est **exécutée** pour en extraire l'icône.
- La clé de signature `cosign` est récupérée au moment de l'exécution depuis la branche principale du dépôt Universal Blue, sans empreinte épinglée.

**Autres limites :**

- Le module Epic dépend d'une AppImage en préversion dont l'URL peut changer ou disparaître.
- Un échec d'étape interrompt tout le script, y compris les modules suivants.
- Pas de mode `--dry-run` ni de désinstallation complète pour l'instant.
- Les messages et la documentation sont en français uniquement.

Les contributions et signalements sont les bienvenus via les issues.

---

## 📄 Licence

Distribué sous licence [MIT](LICENSE).