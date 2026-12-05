# 🔥 Fedora Game Forge

[![License: MIT](https://img.shields.io/badge/License-MIT-16ac77.svg)](LICENSE)
[![Fedora 43+](https://img.shields.io/badge/Fedora-43%2B-51a2da.svg?logo=fedora&logoColor=white)](https://fedoraproject.org/)
[![Bash](https://img.shields.io/badge/Bash-TUI%20%2F%20CLI-4eaa25.svg?logo=gnu-bash&logoColor=white)]()

**Fedora Game Forge** (`fedora-gaming-setup.sh`) est un script Bash moderne, idempotent et doté d'une interface terminal interactive (TUI) permettant de transformer une installation fraîche de **Fedora Workstation (43+)** en un environnement de jeu complet, sécurisé et prêt à l'emploi.

---

## ✨ Fonctionnalités

- 🎨 **Interface TUI Moderne & CLI :** Utilise [Gum](https://github.com/charmbracelet/gum) (avec repli automatique en Bash pur) pour une expérience visuelle soignée, des menus interactifs et des spinners animés, tout en supportant des flags CLI pour l'automatisation.
- 🟢 **Pilotes Nvidia Universal Blue & Secure Boot (Optionnel) :** Extraction et vérification cryptographique (`cosign`) des modules noyaux Nvidia pré-signés depuis les images OCI officielles `ghcr.io/ublue-os/akmods-nvidia-open` (GTX 16xx, RTX 20xx et plus récents), enrôlement de la clé MOK et verrouillage (`versionlock`) du couple noyau/pilote.
- 🛡️ **Support Anti-Triche (EAC Linux v2 & BattlEye) :** Configuration optionnelle des paramètres noyau requis pour Easy Anti-Cheat Linux v2 (`--eac`) et blocage de télémétrie Rockstar dans `/etc/hosts`.
- 🎮 **Steam & GE-Proton :** Installation native de Steam via DNF et téléchargement automatique de la dernière version stable de **GE-Proton** (avec vérification d'intégrité SHA-512).
- 🚀 **Intégration des Launchers Tiers :**
  - **Epic Games Launcher (Client Natif Linux) :** Téléchargement de l'AppImage officiel, extraction de l'icône et intégration complète au bureau GNOME (`.desktop`).
  - **Rockstar Games Launcher & Ubisoft Connect :** Téléchargement des installateurs officiels, injection automatique dans `shortcuts.vdf` en tant que jeux non-Steam pré-assignés à GE-Proton, et génération d'un script compagnon (`switch-to-installed.sh`) pour basculer automatiquement sur les exécutables installés.

---

## 📋 Prérequis

- **Système :** Fedora Workstation 43 ou supérieur (architecture `x86_64`). *Les éditions atomiques (Silverblue, Kinoite, Bazzite) ne sont pas prises en charge.*
- **Permissions :** Un compte utilisateur standard disposant des droits `sudo` (**ne jamais exécuter le script directement en `root`**).
- **Matériel (si option Nvidia activée) :** Carte graphique Nvidia architecture Turing ou supérieure (GTX 16xx, RTX 20xx, 30xx, 40xx, 50xx) et au moins 300 Mo d'espace libre sur `/boot`.

---

## 🚀 Installation et Utilisation

Clone le dépôt et rends le script exécutable :

```bash
git clone [https://github.com/misterPapaye/Fedora-Game-Forge.git](https://github.com/misterPapaye/Fedora-Game-Forge.git)
cd Fedora-Game-Forge
chmod +x fedora-gaming-setup.sh