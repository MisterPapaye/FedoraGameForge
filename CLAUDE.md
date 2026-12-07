# CLAUDE.md — Fedora Game Forge

## Le problème auquel répond ce dépôt

Une Fedora Workstation fraîche n'est pas prête pour le jeu : pas de RPM Fusion, donc pas de Steam ;
pas de GE-Proton ; les launchers Windows (Rockstar, Ubisoft, Epic) demandent un bricolage manuel ;
et, surtout, **les pilotes Nvidia de RPM Fusion sont compilés localement par akmods et signés par une clé
MOK locale**. Or Easy Anti-Cheat Linux v2 (Fortnite…) exige Secure Boot + kernel lockdown + des clés
MOK toutes reconnues : un module signé localement donne un écran noir ou un refus d'EAC.

`fedoragameforge.sh` automatise tout ça, de façon **relançable sans risque** :
- récupère des modules Nvidia **pré-signés** depuis l'image OCI Universal Blue
  (`ghcr.io/ublue-os/akmods-nvidia-open`), vérifie la signature (`cosign`) et l'empreinte de la clé MOK,
  installe au besoin le noyau exact qui correspond au module, puis **verrouille noyau + pilote**
  (`dnf versionlock`) ;
- applique les options noyau EAC v2 seulement si le module Nvidia est bien signé Universal Blue ;
- installe Steam, GE-Proton (vérifié en SHA-512), les installateurs Rockstar/Ubisoft comme raccourcis
  non-Steam avec GE-Proton pré-assigné, et l'AppImage Epic avec son `.desktop`.

Public : joueurs francophones sur Fedora 43+ x86_64, non experts. Le [README.md](README.md) est le
mode d'emploi utilisateur ; ce fichier-ci sert à travailler sur le code.

## Contenu du dépôt

- [fedoragameforge.sh](fedoragameforge.sh) : tout le produit, un seul fichier Bash (~930 lignes).
  Il embarque deux autres programmes en heredoc :
  - `steam_shortcuts.py` (dans `write_shortcut_tool`) : édite `shortcuts.vdf` (binaire) et
    `config.vdf` (texte) via le paquet `vdf`, installé dans un venv sous `DATA_DIR`.
  - `switch-to-installed.sh` (dans `write_companion`) : script compagnon généré dans
    `~/Games/Launchers/`, avec les chemins figés par `printf %q`.
- [README.md](README.md) : documentation utilisateur, en français. **Toute modification de
  comportement visible (option, fichier touché, garde-fou, limite) doit y être reportée**, en
  particulier les tableaux « Options » et « Fichiers créés et modifiés » et la section « Retour arrière ».
- Licence MIT.

## Architecture du script

Ordre d'exécution (`main`) : `parse_args` → `setup_log` → traps → `preflight` → `start_sudo` →
`install_gum` → choix des modules (`choose_modules` en TUI, `resolve_modules` en CLI) →
`module_base` (toujours) → `nvidia` → `steam` → `launchers` → `epic` → `eac` → récapitulatif.

Correspondance des modules (lettres historiques dans les commentaires) :

| Clé | Fonction | Lettre |
|---|---|---|
| `base` | `module_base` (RPM Fusion + dépendances) | B |
| `nvidia` | `module_nvidia` | A |
| `steam` | `module_steam` (+ `ge_install`, `gta_hosts`) | C |
| `launchers` | `module_launchers` | D |
| `epic` | `module_epic` | E |
| `eac` | `module_eac` / `eac_revert` | — |

Briques communes à réutiliser plutôt que réinventer :
- `run_step "<titre>" <cmd> [args]` : exécute dans un **sous-shell**, sortie vers le journal, spinner
  à l'écran, affiche les 15 dernières lignes du log en cas d'échec. Conséquence : une variable
  assignée dans une fonction lancée via `run_step` **ne remonte pas** au shell parent ; passer par un
  fichier dans `DATA_DIR` (comme `ge-tag` / `ge-dir`) ou appeler la fonction directement.
- `info` / `warn` / `err` / `die`, `box`, `section` : affichage avec gum, repli Bash pur sans gum.
- `confirm "<question>" yes|no` : **sans TTY, renvoie le défaut** sans poser la question. Le défaut
  doit donc toujours être le choix sûr, sauf quand l'utilisateur l'a demandé explicitement par option
  (cf. `NVIDIA_CHOICE == yes`).
- `download <url> <dest>` : atomique (`.part` puis `mv`), avec retries.
- `has_magic <fichier> <octets>` : contrôle du type de fichier (MZ, ELF, PNG).
- `steam_root`, `has_userdata`, `close_steam`, `gpu_has_nvidia`.
- `SUMMARY+=()` pour le récapitulatif, `TODO_USER+=()` pour les actions manuelles restantes.

## Invariants à respecter

1. **Idempotence.** Chaque étape vérifie l'état existant avant d'agir (`rpm -q`, tag GE-Proton déjà
   installé, ligne `hosts` déjà présente, installateur déjà téléchargé, raccourci déjà présent).
   Toute nouvelle étape doit pouvoir être relancée dix fois sans effet de bord.
2. **Jamais en root.** Le script tourne en utilisateur et appelle `sudo` lui-même (ticket rafraîchi
   par `start_sudo`). Les fichiers utilisateur ne doivent jamais appartenir à root.
3. **`set -Eeuo pipefail` + trap ERR.** Toute commande dont l'échec est toléré doit le dire
   explicitement (`|| true`, `if !`, `|| warn …`). Attention aux `grep -q` dans des conditions
   composées et aux `((…))` qui valent 0.
4. **Sauvegarde avant modification d'un fichier sensible** : `/etc/hosts.fgs-backup`,
   `*.vdf.bak-<date>`, instantané `packages-before-nvidia-*.txt`.
5. **Garde-fous de sécurité Nvidia/EAC, à ne jamais affaiblir** :
   - empreinte SHA-256 de la clé MOK Universal Blue épinglée (`UBLUE_KEY_SHA256`) → `die` si différente ;
   - vérification `cosign` de l'image, et si elle échoue la confirmation a pour défaut **non** ;
   - aperçu `--assumeno` de la transaction DNF avant application ;
   - contrôle `modinfo -F signer` du module installé **avant** tout redémarrage ;
   - `/boot` > 300 Mo ;
   - EAC appliqué seulement si le module Nvidia est signé Universal Blue ;
   - jamais `mokutil --reset`, jamais de purge de `nvidia-gpu-firmware`.
6. **Dépôt négativo17 désactivé par défaut** (`enabled=0`), activé ponctuellement avec `--enablerepo`.
7. **Steam fermé** avant toute écriture dans ses fichiers VDF ; un choix de Proton fait à la main
   par l'utilisateur est respecté (`map_compat`).
8. **`/etc/os-release` lu dans un sous-shell** : il définit `VERSION`, `NAME`… qui entraient en conflit
   avec des variables `readonly` du script (bug corrigé en d3bdec5). Ne jamais le sourcer au niveau global.

## Noms historiques : ne pas « corriger » à la légère

Le script s'appelait `fedora-gaming-setup.sh`. Ce nom survit dans :
`DATA_DIR` / `CACHE_DIR` (`fedora-gaming-setup`), le journal `/tmp/fedora-gaming-setup.log`, le
marqueur `# fedora-gaming-setup` dans `/etc/hosts` (utilisé par la procédure de retour arrière du
README) et les fichiers `ge-tag`, `ge-dir`, `locked-packages.txt`.

Les machines déjà configurées dépendent de ces chemins (verrous à lever, version GE installée,
venv). Un renommage doit **continuer à lire l'ancien emplacement** (ou migrer) et écrire le nouveau.
En revanche, les mentions dans les textes affichés (`usage`, message de `module_eac`) sont de simples
coquilles et peuvent être alignées sur `fedoragameforge.sh`.

## Tester sans casser la machine

**Ne jamais lancer le script sur la machine de développement pour « voir si ça marche »** : il
modifie dépôts, paquets, noyau, GRUB, MOK et `/etc/hosts`.

- Syntaxe : `bash -n fedoragameforge.sh`
- Lint (shellcheck n'est pas installé sur l'hôte, passer par un conteneur) :
  `podman run --rm -v "$PWD:/mnt:Z,ro" docker.io/koalaman/shellcheck:stable /mnt/fedoragameforge.sh`
- Le script est **sourçable** (garde `BASH_SOURCE` en fin de fichier) : on peut tester une fonction
  isolée, par ex. `bash -c 'source ./fedoragameforge.sh; parse_args --all --no-nvidia; resolve_modules; echo "${MODULES[@]}"'`.
- `HOSTS_FILE` est surchargeable pour tester `gta_hosts` sur un fichier temporaire.
- `steam_shortcuts.py` se teste en extrayant le heredoc et en lui donnant une fausse racine Steam
  (`userdata/<id>/config/`, `config/config.vdf`) dans un dossier temporaire.
- Test de bout en bout : uniquement dans une VM Fedora 43+ jetable (le module Nvidia exige un vrai
  GPU Turing+ ; il ne se teste pas en VM sans passthrough).

## Conventions

- Tout le texte affiché, les commentaires et le README sont **en français**.
- Style : fonctions `do_*` / `*_install` pour le travail, `module_*` pour l'orchestration d'un module.
  Variables locales déclarées avec `local`, tableaux pour les listes de paquets et d'arguments,
  `--` avant les chemins dans `rm -rf`.
- Toute nouvelle option CLI : `parse_args`, `usage`, le tableau du README, et `choose_modules` si
  c'est un module.
- Tout nouveau téléchargement : passer par `download`, puis vérifier l'intégrité (somme de contrôle
  ou au minimum `has_magic`).
- Pousser `SCRIPT_VERSION` lors d'un changement de comportement.

## Limites connues (pistes de travail)

Documentées dans la section « Sécurité et limites connues » du README :
- installateurs Rockstar/Ubisoft et AppImage Epic sans somme de contrôle (l'AppImage est même
  exécutée pour extraire son icône) ;
- clé `cosign` récupérée depuis la branche `main` d'Universal Blue sans empreinte épinglée ;
- un échec d'étape interrompt tous les modules suivants ;
- pas de `--dry-run` ni de désinstallation globale ;
- URL Epic en préversion, susceptible de disparaître.
