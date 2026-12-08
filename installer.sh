#!/usr/bin/env bash
# =====================================================================
#  INSTALLATEUR — logiciel « Veille UM6P » sur Toubkal
# ---------------------------------------------------------------------
#  À lancer dans le Shell OnDemand (nœud de connexion : il a accès à
#  internet). Tout s'installe dans VOTRE espace, sous votre compte :
#
#     ~/veille/logiciel   le code          ~/veille/donnees    vos données
#     ~/veille/python     son Python       ~/veille/reglages   vos réglages
#     ~/veille/secrets.env vos clés (lisibles par vous seul)
#
#  Usage le plus simple :
#     bash installer.sh
#  puis répondre aux trois questions (nom, courriel, clé d'accès au dépôt).
#
#  Options :
#     --espace DOSSIER        autre emplacement que ~/veille
#     --depot URL             autre dépôt que celui de l'équipe
#     --depuis-paquet F       installer depuis un paquet git (.bundle) sans réseau GitHub
#     --branche NOM           branche suivie si le dépôt n'a pas de version publiée
#     --python CHEMIN         utiliser ce Python (≥ 3.9) au lieu d'en installer un
#     --nom "Prénom N."  --courriel adresse@um6p.ca   (sinon, questions)
#     --sans-slurm            ne pas interroger SLURM (essais hors cluster)
#
#  Relancer l'installateur sur un espace existant le RÉPARE : le code, les
#  réglages, les clés et les données en place sont conservés.
# =====================================================================
set -eo pipefail

# Remplacé à la publication du dépôt (outils/preparer_depot.sh).
DEPOT_DEFAUT="https://github.com/um6p-global-hubs-canada/veille-um6p.git"
MICROMAMBA_URL="https://github.com/mamba-org/micromamba-releases/releases/latest/download/micromamba-linux-64"

ESPACE="$HOME/veille"
DEPOT=""
BRANCHE="main"
PAQUET=""
PYTHON_EXISTANT=""
NOM="${VEILLE_NOM:-}"
COURRIEL="${VEILLE_COURRIEL:-}"
SANS_SLURM=""

while [ $# -gt 0 ]; do
    case "$1" in
        --espace) ESPACE="$2"; shift 2 ;;
        --depot) DEPOT="$2"; shift 2 ;;
        --branche) BRANCHE="$2"; shift 2 ;;
        --depuis-paquet) PAQUET="$(readlink -f "$2")"; shift 2 ;;
        --python) PYTHON_EXISTANT="$2"; shift 2 ;;
        --nom) NOM="$2"; shift 2 ;;
        --courriel) COURRIEL="$2"; shift 2 ;;
        --sans-slurm) SANS_SLURM="--sans-slurm"; shift ;;
        -h|--aide|--help) sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Option inconnue : $1 (voir --aide)"; exit 2 ;;
    esac
done

ESPACE="$(mkdir -p "$ESPACE" && cd "$ESPACE" && pwd)"
CODE="$ESPACE/logiciel"
PYDIR="$ESPACE/python"
etape() { printf '\n\033[1m[%s] %s\033[0m\n' "$1" "$2"; }
echec() { printf '\n\033[31mÉCHEC : %s\033[0m\n' "$1"; exit 1; }

# Clé collée : retire espaces et retours chariot, et ne garde qu'un exemplaire
# si le terminal (ou un collage répété, faute d'écho) l'a dupliquée.
nettoyer_cle() {
    local c="${1//[[:space:]]/}" n p
    n=${#c}
    for ((p = 1; p <= n / 2; p++)); do
        if (( n % p == 0 )); then
            local motif="${c:0:p}" rep=""
            while (( ${#rep} < n )); do rep+="$motif"; done
            if [ "$rep" = "$c" ]; then printf '%s' "$motif"; return; fi
        fi
    done
    printf '%s' "$c"
}

echo "Installation du logiciel Veille UM6P dans : $ESPACE"
[ "$(id -u)" -ne 0 ] || [ -n "${VEILLE_AUTORISER_ROOT:-}" ] || echec "ne pas lancer en administrateur (root)."
command -v git >/dev/null || echec "git introuvable sur cette machine."

# --------------------------------------------------------------- questions
etape 1 "Vos informations"
# Un nom qui ressemble à une commande (« source ~/.bashrc ») trahit des
# lignes collées d'un bloc : on le refuse et on redemande.
nom_valide() {
    [ -n "$1" ] && [ "${#1}" -le 60 ] && [[ "$1" != *[~/\$\`\\\;\|\<\>]* ]] \
        && [[ "$1" =~ [[:alpha:]] ]] && [[ "$1" != source\ * ]] && [[ "$1" != bash\ * ]]
}
essais=0
until nom_valide "$NOM"; do
    [ -n "$NOM" ] && echo "  « $NOM » ne ressemble pas à un nom (lignes collées d'un coup ?). Tapez votre nom."
    essais=$((essais + 1)); [ "$essais" -le 3 ] || echec "nom non reçu."
    read -r -p "  Votre nom, tel qu'il apparaîtra (ex. « Prénom N. ») : " NOM
done
essais=0
until [[ "$COURRIEL" == *@*.* && "$COURRIEL" != *[[:space:]]* ]]; do
    essais=$((essais + 1)); [ "$essais" -le 3 ] || echec "courriel non reçu."
    read -r -p "  Votre adresse courriel UM6P : " COURRIEL
done
echo "  Nom : $NOM — courriel : $COURRIEL"

# --------------------------------------------------------------- code
etape 2 "Code du logiciel"
ASKPASS_TMP=""
nettoyer() { if [ -n "$ASKPASS_TMP" ]; then rm -rf "$ASKPASS_TMP"; fi; }
trap nettoyer EXIT

if [ -d "$CODE/.git" ]; then
    echo "  Code déjà présent : conservé (mise à jour : « veille mettre-a-jour »)."
    if [ -n "$DEPOT" ]; then git -C "$CODE" remote set-url origin "$DEPOT"; fi
elif [ -n "$PAQUET" ]; then
    [ -f "$PAQUET" ] || echec "paquet introuvable : $PAQUET"
    git clone --quiet "$PAQUET" "$CODE" || echec "paquet illisible."
    git -C "$CODE" remote set-url origin "${DEPOT:-$DEPOT_DEFAUT}"
    echo "  Installé depuis le paquet $(basename "$PAQUET")."
else
    DEPOT="${DEPOT:-$DEPOT_DEFAUT}"
    [[ "$DEPOT" == *CHANGER-ORGANISATION* ]] && echec "dépôt de l'équipe non configuré dans cet installateur (préciser --depot)."
    if [[ "$DEPOT" == https://* ]] && [ -z "${VEILLE_DEPOT_JETON:-}" ]; then
        echo "  Le dépôt est privé : collez la clé d'accès fournie par l'administrateur,"
        echo "  UNE SEULE FOIS, puis Entrée (rien ne s'affiche pendant la saisie)."
        for essai in 1 2 3; do
            read -r -s -p "  Clé d'accès : " VEILLE_DEPOT_JETON; echo
            VEILLE_DEPOT_JETON="$(nettoyer_cle "$VEILLE_DEPOT_JETON")"
            if [[ "$VEILLE_DEPOT_JETON" == github_pat_* || "$VEILLE_DEPOT_JETON" == ghp_* ]]; then
                echo "  Clé reçue : ${#VEILLE_DEPOT_JETON} caractères, commence par ${VEILLE_DEPOT_JETON:0:11}."
                break
            fi
            if [ -z "$VEILLE_DEPOT_JETON" ]; then
                echo "  Rien n'a été reçu : le collage n'a pas pris (essayer Ctrl+Maj+V ou clic droit → Coller)."
            else
                echo "  Ce n'est pas une clé GitHub (elle commence par « github_pat_ »)."
            fi
            [ "$essai" = 3 ] && echec "clé d'accès non reçue."
        done
    fi
    export VEILLE_DEPOT_JETON
    ASKPASS_TMP="$(mktemp -d)"; chmod 700 "$ASKPASS_TMP"
    cat > "$ASKPASS_TMP/askpass" <<'FIN'
#!/bin/sh
case "$1" in Username*|username*) echo "x-access-token" ;; *) echo "${VEILLE_DEPOT_JETON:-}" ;; esac
FIN
    chmod 700 "$ASKPASS_TMP/askpass"
    GIT_TERMINAL_PROMPT=0 GIT_ASKPASS="$ASKPASS_TMP/askpass" \
        git clone --quiet "$DEPOT" "$CODE" \
        || echec "téléchargement refusé : vérifier la clé d'accès et le réseau."
    echo "  Téléchargé depuis $DEPOT."
fi
# Dernière version publiée (étiquette vX.Y.Z) plutôt que la tête de branche.
DERNIERE="$(git -C "$CODE" tag -l 'v*' | sort -V | tail -1)"
if [ -n "$DERNIERE" ] && [ -z "$(git -C "$CODE" -c core.fileMode=false status --porcelain --untracked-files=no)" ]; then
    git -C "$CODE" checkout --quiet --detach "$DERNIERE"
    echo "  Version $DERNIERE."
fi
chmod +x "$CODE/bin/"* "$CODE/hpc/"*.sh "$CODE/hpc/"*.sbatch 2>/dev/null || true

# --------------------------------------------------------------- Python
etape 3 "Python propre à votre espace"
PY="$PYDIR/env/bin/python"
mkdir -p "$PYDIR"
version_ok() { "$1" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' 2>/dev/null; }

if [ -x "$PY" ] && version_ok "$PY"; then
    echo "  Déjà installé : $("$PY" --version 2>&1)."
elif [ -n "$PYTHON_EXISTANT" ]; then
    version_ok "$PYTHON_EXISTANT" || echec "$PYTHON_EXISTANT : Python 3.9 au minimum."
    "$PYTHON_EXISTANT" -m venv "$PYDIR/env" || echec "création de l'environnement impossible."
else
    echo "  Téléchargement de micromamba (gestionnaire d'environnements, ~15 Mo)…"
    if curl -fsSL --retry 3 -o "$PYDIR/micromamba" "$MICROMAMBA_URL" && chmod +x "$PYDIR/micromamba" \
       && MAMBA_ROOT_PREFIX="$PYDIR/racine" "$PYDIR/micromamba" create -y -q \
            -p "$PYDIR/env" -c conda-forge python=3.11 pip >/dev/null; then
        echo "  Python installé par micromamba."
    else
        echo "  micromamba indisponible : repli sur le module Anaconda du cluster."
        rm -rf "$PYDIR/env"
        type module >/dev/null 2>&1 || source /etc/profile.d/lmod.sh 2>/dev/null \
            || source /etc/profile.d/modules.sh 2>/dev/null || true
        ( module load Anaconda3/2020.11 >/dev/null 2>&1 \
          && conda create -y -q -p "$PYDIR/env" python=3.11 pip >/dev/null ) \
          || echec "aucun moyen d'installer Python 3.11 (ni micromamba ni Anaconda)."
    fi
fi
version_ok "$PY" || echec "le Python de l'espace ne démarre pas."

echo "  Bibliothèques (quelques minutes la première fois)…"
"$PY" -m pip install -q --disable-pip-version-check --upgrade pip >/dev/null 2>&1 || true
"$PY" -m pip install -q --disable-pip-version-check -r "$CODE/requirements.txt" \
    || echec "installation des bibliothèques (pip) impossible."
echo "  $("$PY" --version 2>&1), bibliothèques en place."

# --------------------------------------------------------------- réglages
etape 4 "Réglages, clés, compte SLURM"
cd "$CODE"
VEILLE_DEPOT_JETON="${VEILLE_DEPOT_JETON:-}" PYTHONPATH="$CODE" "$PY" -m app.installation \
    --espace "$ESPACE" --nom "$NOM" --courriel "$COURRIEL" \
    --depot "$(git -C "$CODE" remote get-url origin)" --branche "$BRANCHE" $SANS_SLURM \
    || echec "création des réglages impossible."
unset VEILLE_DEPOT_JETON

# --------------------------------------------------------------- commande
etape 5 "Commande « veille »"
MARQUE="# >>> veille-um6p >>>"
if ! grep -qF "$MARQUE" "$HOME/.bashrc" 2>/dev/null; then
    {
        echo ""
        echo "$MARQUE"
        echo "export PATH=\"$CODE/bin:\$PATH\""
        echo "# <<< veille-um6p <<<"
    } >> "$HOME/.bashrc"
    echo "  Ajoutée à ~/.bashrc."
else
    echo "  Déjà présente dans ~/.bashrc."
fi

# --------------------------------------------------------------- vérification
etape 6 "Vérification"
VEILLE_ESPACE="$ESPACE" PYTHONPATH="$CODE" "$PY" -m app.autoverif || true

cat <<FIN

Installation terminée.

Pour ouvrir l'interface :
    source ~/.bashrc
    veille

La commande affiche un lien : ouvrez-le dans le navigateur où OnDemand est
ouvert. Commencez par la page « Clés et compte » pour saisir votre clé OpenAI.
FIN
